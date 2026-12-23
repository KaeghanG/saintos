#!/usr/bin/env python3
"""SaintOS Performance guard: the measurements behind `saintctl guard`, and the comparison.

  guard-bench.py cpu [--runs N]              CPU probes, as JSON
  guard-bench.py frames DIR                  average FPS and 1% low from MangoHud logs in DIR, as JSON
  guard-bench.py packages                    "name version-release" of every package in the active moss state
  guard-bench.py compare BASE_DIR NEW_DIR    table of changes; exit 0 same or faster, 3 slower
Only the standard library, so it runs on any SaintOS install.
"""
import csv
import glob
import json
import multiprocessing as mp
import os
import random
import sqlite3
import statistics
import sys
import time
import zlib

# name: (label, unit, higher is better, smallest change that counts, in %)
METRICS = {
    "cpu1": ("CPU, one core", "MB/s", True, 4.0),
    "cpuN": ("CPU, all cores", "MB/s", True, 6.0),
    "lat": ("Wake-up delay under load (99%)", "us", False, 20.0),
    "gpu_avg": ("GPU, average FPS", "FPS", True, 8.0),
    "gpu_low": ("GPU, 1% low FPS", "FPS", True, 12.0),
}


# ── CPU probes ───────────────────────────────────────────────────────────────
def sample(size=8 << 20):
    """Text-like data (a 4096-word vocabulary used with natural word frequencies) that compresses about 3:1,
    the same bytes on every run and machine."""
    rng = random.Random(1209)
    letters = "etaoinshrdlcumwfgypbvkjxqz"
    vocab = ["".join(rng.choices(letters, k=rng.randint(2, 10))).encode() for _ in range(4096)]
    weights = [1 / (i + 1) for i in range(len(vocab))]
    out = b" ".join(rng.choices(vocab, weights=weights, k=size // 5))
    return out[:size]


def compress_for(data, seconds):
    """Compress 1 MiB slices with zlib for about `seconds`; return MB/s of input."""
    chunk, done, n = 1 << 20, 0, len(data)
    start = time.perf_counter()
    end = start + seconds
    i = 0
    while time.perf_counter() < end:
        zlib.compress(data[i:i + chunk], 6)
        done += chunk
        i = (i + chunk) % (n - chunk)
    return done / (time.perf_counter() - start) / 1e6


def _all_core_worker(args):
    barrier, seconds = args
    data = sample(4 << 20)
    barrier.wait()
    return compress_for(data, seconds)


def cpu_all(seconds=3.0):
    n = os.cpu_count() or 1
    ctx = mp.get_context("fork")
    with ctx.Manager() as manager:
        barrier = manager.Barrier(n)
        with ctx.Pool(n) as pool:
            return sum(pool.map(_all_core_worker, [(barrier, seconds)] * n))


def _spin(seconds):
    end = time.perf_counter() + seconds
    x = 0
    while time.perf_counter() < end:
        x += 1


def _echo(rfd, wfd):
    while True:
        b = os.read(rfd, 1)
        if not b or b == b"q":
            return
        os.write(wfd, b)


def wake_latency(rounds=4000):
    """Round trips through a pipe to another process while half the CPUs are busy: the 99th percentile in µs.
    That is how long a game's thread waits to run after it is woken, which the scheduler and kernel decide."""
    ctx = mp.get_context("fork")
    busy = [ctx.Process(target=_spin, args=(30,), daemon=True) for _ in range(max(1, (os.cpu_count() or 2) // 2))]
    for p in busy:
        p.start()
    a_r, a_w = os.pipe()
    b_r, b_w = os.pipe()
    echo = ctx.Process(target=_echo, args=(a_r, b_w), daemon=True)
    echo.start()
    try:
        time.sleep(0.3)
        times = []
        for i in range(rounds + 300):
            t0 = time.perf_counter_ns()
            os.write(a_w, b"x")
            os.read(b_r, 1)
            if i >= 300:
                times.append(time.perf_counter_ns() - t0)
        times.sort()
        return times[int(len(times) * 0.99)] / 1000
    finally:
        os.write(a_w, b"q")
        echo.join(2)
        for p in busy:
            p.terminate()


def cmd_cpu(runs):
    data = sample()
    out = {"cpu1": [], "cpuN": [], "lat": []}
    compress_for(data, 0.5)  # warm up clocks and caches
    for _ in range(runs):
        out["cpu1"].append(round(compress_for(data, 2.5), 2))
        out["cpuN"].append(round(cpu_all(3.0), 2))
        out["lat"].append(round(wake_latency(), 1))
    print(json.dumps(out))


# ── frame logs ───────────────────────────────────────────────────────────────
def frametimes(path):
    rows = list(csv.reader(open(path, newline="", errors="replace")))
    head = next((i for i, r in enumerate(rows) if r and r[0].strip() == "fps"), None)
    if head is None:
        return []
    cols = [c.strip() for c in rows[head]]
    if "frametime" not in cols:
        return []
    k = cols.index("frametime")
    fts = []
    for r in rows[head + 1:]:
        try:
            ft = float(r[k])
        except (ValueError, IndexError):
            continue
        if ft > 0:
            fts.append(ft)
    return fts


def cmd_frames(d):
    fts = []
    for path in sorted(glob.glob(os.path.join(d, "*.csv"))):
        if path.endswith("_summary.csv"):
            continue
        fts += frametimes(path)
    if len(fts) < 200:
        print(json.dumps({}))
        return
    fts = fts[len(fts) // 20:]  # the first 5%: the window settling in
    s = sorted(fts)
    avg = 1000 * len(s) / sum(s)
    low = 1000 / s[min(len(s) - 1, int(len(s) * 0.99))]
    print(json.dumps({"gpu_avg": round(avg, 1), "gpu_low": round(low, 1), "frames": len(s)}))


# ── installed packages ──────────────────────────────────────────────────────
def cmd_packages():
    def db(name):
        return sqlite3.connect("file:/.moss/db/%s?mode=ro" % name, uri=True)
    state = int(open("/usr/.stateID").read().strip())
    ids = [r[0] for r in db("state").execute("select package_id from state_selections where state_id = ?", (state,))]
    meta, rows = db("install"), set()
    for i in range(0, len(ids), 500):
        part = ids[i:i + 500]
        q = "select name, version_identifier, source_release from meta where package in (%s)" % ",".join("?" * len(part))
        rows.update(meta.execute(q, part))
    for name, ver, rel in sorted(rows):
        print(f"{name} {ver}-{rel}")


# ── comparison ──────────────────────────────────────────────────────────────
def load(d):
    with open(os.path.join(d, "result.json")) as f:
        return json.load(f)


def spread(vals):
    m = statistics.median(vals)
    return (max(vals) - min(vals)) / m * 100 if len(vals) > 1 and m else 0.0


def package_changes(base_dir, new_dir, limit=12):
    def read(d):
        try:
            return dict(l.split(" ", 1) for l in open(os.path.join(d, "packages.txt")).read().split("\n") if " " in l)
        except OSError:
            return {}
    a, b = read(base_dir), read(new_dir)
    changed = [f"{n} {a[n]} -> {b[n]}" for n in sorted(a.keys() & b.keys()) if a[n] != b[n]]
    changed += [f"{n} new ({b[n]})" for n in sorted(b.keys() - a.keys())]
    changed += [f"{n} removed" for n in sorted(a.keys() - b.keys())]
    # The ones most likely to move performance first.
    hot = ("linux", "nvidia", "mesa", "vulkan", "scx", "systemd", "glibc", "niri", "gamemode", "mangohud", "llvm", "wine", "proton")
    changed.sort(key=lambda s: (not s.startswith(hot), s))
    return changed[:limit], len(changed)


def cmd_compare(base_dir, new_dir):
    base, new = load(base_dir), load(new_dir)
    slower, faster = [], []
    print(f"{'':32} {'reference':>10} {'now':>10} {'change':>8}  verdict")
    for key, (label, unit, higher, floor) in METRICS.items():
        b, n = base["probes"].get(key), new["probes"].get(key)
        if not b or not n:
            continue
        bm, nm = statistics.median(b), statistics.median(n)
        change = (nm / bm - 1) * 100 if bm else 0.0
        better = change if higher else -change
        noise = max(floor, 2 * max(spread(b), spread(n)))
        verdict = "same (within noise)"
        if better < -noise:
            verdict = "SLOWER"
            slower.append(f"{label} {change:+.0f}%")
        elif better > noise:
            verdict = "faster"
            faster.append(f"{label} {change:+.0f}%")
        print(f"{label:32} {bm:10.1f} {nm:10.1f} {change:+7.1f}%  {verdict} (noise +/-{noise:.0f}%) {unit}")
    for key in ("kernel", "mode", "power"):
        if base.get(key) != new.get(key):
            print(f"Note: {key} was {base.get(key)!r} for the reference, now {new.get(key)!r}.")
    changes, total = package_changes(base_dir, new_dir)
    if changes:
        print(f"\nPackages changed since the reference ({total}):")
        for c in changes:
            print("  " + c)
        if total > len(changes):
            print(f"  ... and {total - len(changes)} more")
    print()
    if slower:
        print("VERDICT=slower: " + ", ".join(slower))
        sys.exit(3)
    print("VERDICT=ok" + (": faster in " + ", ".join(faster) if faster else ""))


def main(argv):
    if len(argv) >= 1 and argv[0] == "cpu":
        runs = int(argv[argv.index("--runs") + 1]) if "--runs" in argv else 3
        cmd_cpu(runs)
    elif len(argv) == 2 and argv[0] == "frames":
        cmd_frames(argv[1])
    elif argv == ["packages"]:
        cmd_packages()
    elif len(argv) == 3 and argv[0] == "compare":
        cmd_compare(argv[1], argv[2])
    else:
        print((__doc__ or "").strip(), file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main(sys.argv[1:])
