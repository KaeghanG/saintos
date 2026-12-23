#!/usr/bin/env python3
"""Kernel-sensitive measurements for the SaintOS kernel comparison (run by bench.sh). Prints one JSON line.
timer_*: how late a 1 ms sleep wakes up, in µs (idle, then with every CPU busy): scheduler and timer latency.
spawn_*: µs to start /bin/true (fork + exec + exit), idle and loaded.
fault_ns_per_page: touching fresh anonymous memory, ns per 4 KiB (page faults; transparent huge pages cut these).
memcopy_gbs: best of five 256 MiB copies."""
import json, mmap, multiprocessing as mp, os, subprocess, time


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(len(xs) * p))]


def spin(sec):
    end = time.perf_counter() + sec
    while time.perf_counter() < end:
        pass


def timer(n=3000, period=0.001):
    over = []
    for _ in range(n):
        t0 = time.perf_counter_ns()
        time.sleep(period)
        over.append((time.perf_counter_ns() - t0) / 1000 - period * 1e6)
    return {"p50": round(pct(over, .5), 1), "p99": round(pct(over, .99), 1), "max": round(max(over), 1)}


def loaded(fn, *a):
    ctx = mp.get_context("fork")
    ps = [ctx.Process(target=spin, args=(120,), daemon=True) for _ in range(os.cpu_count() or 1)]
    for p in ps:
        p.start()
    time.sleep(0.5)
    try:
        return fn(*a)
    finally:
        for p in ps:
            p.terminate()
        for p in ps:
            p.join()


def spawn(n=400):
    t0 = time.perf_counter()
    for _ in range(n):
        subprocess.run(["/bin/true"])
    return round((time.perf_counter() - t0) / n * 1e6, 1)


def faults(mb=512):
    m = mmap.mmap(-1, mb << 20, flags=mmap.MAP_PRIVATE | mmap.MAP_ANONYMOUS)
    t0 = time.perf_counter()
    for off in range(0, mb << 20, 4096):
        m[off] = 1
    dt = time.perf_counter() - t0
    m.close()
    return round(dt / ((mb << 20) // 4096) * 1e9, 1)


def memcopy(mb=256, reps=5):
    a = bytearray(os.urandom(1 << 20)) * mb
    best = 0.0
    for _ in range(reps):
        t0 = time.perf_counter()
        b = bytes(a)
        dt = time.perf_counter() - t0
        del b
        best = max(best, mb / 1024 / dt)
    return round(best, 2)


print(json.dumps({"timer_idle": timer(), "timer_loaded": loaded(timer, 2000), "spawn_us": spawn(),
                  "spawn_loaded_us": loaded(spawn, 200), "fault_ns_per_page": faults(), "memcopy_gbs": memcopy()}))
