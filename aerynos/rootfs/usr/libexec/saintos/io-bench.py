#!/usr/bin/env python3
"""Disk scheduler benchmark for `saintctl io tune`: one run on the current scheduler.

What a game feels like: small reads (asset streaming) timed one at a time, first alone, then while another process
writes big chunks (a Steam download, an update, a build). Plus read throughput with 8 readers at once (loading
screens). Direct I/O throughout, so the page cache doesn't hide the disk.

io-bench.py DIR [--size-mb N] [--seconds S]     prints one JSON line
"""
import json, mmap, os, random, sys, threading, time

def arg(name, default):
    return type(default)(sys.argv[sys.argv.index(name) + 1]) if name in sys.argv else default

DIR = sys.argv[1]
SIZE = arg("--size-mb", 2048) * 1024 * 1024
SECS = arg("--seconds", 6.0)
BS_SMALL, BS_BIG = 4096, 1 << 20
DATA = os.path.join(DIR, "read.bin")
SCRATCH = os.path.join(DIR, "write.bin")

def make_file():
    """The read file, filled with random data (so compression can't shortcut it), made once and reused."""
    if os.path.exists(DATA) and os.path.getsize(DATA) == SIZE:
        return
    chunk = os.urandom(BS_BIG)
    with open(DATA, "wb") as f:
        for i in range(SIZE // BS_BIG):
            f.write(chunk[i % 251:] + chunk[:i % 251])   # vary the chunks a little
        f.flush(); os.fsync(f.fileno())

def aligned(n):
    return mmap.mmap(-1, n)   # page-aligned, as O_DIRECT needs

def small_reads(stop_at, out):
    fd = os.open(DATA, os.O_RDONLY | os.O_DIRECT)
    buf, blocks, lat = aligned(BS_SMALL), SIZE // BS_SMALL, []
    try:
        while time.perf_counter() < stop_at:
            off = random.randrange(blocks) * BS_SMALL
            t = time.perf_counter()
            os.preadv(fd, [buf], off)
            lat.append(time.perf_counter() - t)
    finally:
        os.close(fd)
    out.extend(lat)

def big_reads(stop_at, counter, lock):
    fd = os.open(DATA, os.O_RDONLY | os.O_DIRECT)
    buf, blocks, n = aligned(BS_BIG // 8), SIZE // (BS_BIG // 8), 0
    try:
        while time.perf_counter() < stop_at:
            n += os.preadv(fd, [buf], random.randrange(blocks) * (BS_BIG // 8))
    finally:
        os.close(fd)
    with lock:
        counter[0] += n

def writer(stop_file):
    """Child process: write in bursts until told to stop (the stop file disappears): 256 MB flat out, a short
    pause, again. That is how background writes reach a disk (page-cache flushes, downloads, updates), and it keeps
    the drive's fast write cache from filling, which would make later runs look worse than earlier ones."""
    fd = os.open(SCRATCH, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_DIRECT, 0o600)
    buf = aligned(BS_BIG * 4)
    buf.write(os.urandom(BS_BIG * 4))
    off, limit, burst = 0, SIZE, 0
    try:
        while os.path.exists(stop_file):
            os.pwritev(fd, [buf], off)
            off = (off + BS_BIG * 4) % limit
            burst += BS_BIG * 4
            if burst >= 256 << 20:
                burst = 0
                time.sleep(0.4)
    finally:
        os.close(fd)
    os._exit(0)

def pct(lat, p):
    s = sorted(lat)
    return s[min(len(s) - 1, int(len(s) * p))] * 1000 if s else 0.0

def main():
    os.makedirs(DIR, exist_ok=True)
    make_file()
    res = {}
    # 1. small reads alone
    lat = []; small_reads(time.perf_counter() + SECS, lat)
    res["idle_p50_ms"], res["idle_p99_ms"] = pct(lat, .5), pct(lat, .99)
    # 2. small reads while another process writes
    stop = os.path.join(DIR, "writing")
    open(stop, "w").close()
    pid = os.fork()
    if pid == 0:
        writer(stop)
    time.sleep(1.0)   # let the writer fill the queue
    lat = []; small_reads(time.perf_counter() + SECS, lat)
    os.unlink(stop); os.waitpid(pid, 0)
    res["busy_p50_ms"], res["busy_p99_ms"], res["busy_p999_ms"] = pct(lat, .5), pct(lat, .99), pct(lat, .999)
    res["busy_reads"] = len(lat)
    try:
        os.unlink(SCRATCH)
    except OSError:
        pass
    # 3. throughput: 8 readers at once
    counter, lock, stop_at = [0], threading.Lock(), time.perf_counter() + SECS
    ts = [threading.Thread(target=big_reads, args=(stop_at, counter, lock)) for _ in range(8)]
    t0 = time.perf_counter()
    for t in ts: t.start()
    for t in ts: t.join()
    res["read_mbs"] = counter[0] / (time.perf_counter() - t0) / 1e6
    print(json.dumps({k: round(v, 3) if isinstance(v, float) else v for k, v in res.items()}))

if __name__ == "__main__":
    main()
