#!/usr/bin/env python3
"""Compare two kernels' benchmark runs (bench.sh results, results/bench-TAG-N.txt).

    python3 vmtest/bench-compare.py vmtest/results stock saintos

Each metric's samples are pooled over the runs (guard-bench: 3 a run, the others 1) and compared by median. A change
counts as "clear" only when the two kernels' ranges don't overlap at all; otherwise it is within the noise. In a VM
that is the honest bar: timers and scheduling there pass through the host's hypervisor."""
import glob, json, os, statistics, sys

# metric: (label, higher is better)
METRICS = {
    "cpu1": ("CPU, one core (MB/s)", True),
    "cpuN": ("CPU, all cores (MB/s)", True),
    "lat": ("Wake-up delay under load, 99% (us)", False),
    "timer_idle.p50": ("1 ms sleep overshoot, idle, median (us)", False),
    "timer_idle.p99": ("1 ms sleep overshoot, idle, 99% (us)", False),
    "timer_loaded.p50": ("1 ms sleep overshoot, busy, median (us)", False),
    "timer_loaded.p99": ("1 ms sleep overshoot, busy, 99% (us)", False),
    "spawn_us": ("Start a program, idle (us)", False),
    "spawn_loaded_us": ("Start a program, busy (us)", False),
    "fault_ns_per_page": ("Fresh memory, per 4 KiB page (ns)", False),
    "memcopy_gbs": ("Memory copy (GB/s)", True),
}


def runs(folder, tag):
    """{mode: {metric: [samples]}} and the kernel names, from every results/bench-TAG-N.txt"""
    out, kernels = {}, set()
    for path in sorted(glob.glob(os.path.join(folder, "bench-%s-*.txt" % tag))):
        for line in open(path, encoding="utf-8", errors="replace"):
            key, _, val = line.strip().partition("=")
            if key == "kernel":
                kernels.add(val)
            elif key.startswith(("guard_", "extra_")) and val.startswith("{"):
                mode = key.split("_", 1)[1]
                got = out.setdefault(mode, {})
                for name, v in json.loads(val).items():
                    if isinstance(v, dict):
                        for sub, x in v.items():
                            got.setdefault("%s.%s" % (name, sub), []).append(x)
                    elif isinstance(v, list):
                        got.setdefault(name, []).extend(v)
                    else:
                        got.setdefault(name, []).append(v)
    return out, kernels


def main():
    if len(sys.argv) != 4:
        sys.exit((__doc__ or "").split("\n\n")[1].strip())
    folder, a, b = sys.argv[1:]
    ra, ka = runs(folder, a)
    rb, kb = runs(folder, b)
    if not ra or not rb:
        sys.exit("no results for %s" % (a if not ra else b))
    print("%s: %s    %s: %s" % (a, ", ".join(sorted(ka)), b, ", ".join(sorted(kb))))
    clear_better = clear_worse = 0
    for mode in sorted(set(ra) & set(rb)):
        print("\n%s mode" % mode)
        print("  %-42s %12s %12s %8s  %s" % ("", a, b, "change", ""))
        for key, (label, higher) in METRICS.items():
            xa, xb = ra[mode].get(key), rb[mode].get(key)
            if not xa or not xb:
                continue
            ma, mb = statistics.median(xa), statistics.median(xb)
            pct = (mb - ma) / ma * 100 if ma else 0.0
            better = (mb > ma) == higher
            if (min(xb) > max(xa)) or (max(xb) < min(xa)):
                verdict = "clear: %s" % ("better" if better else "worse")
                clear_better += better
                clear_worse += not better
            else:
                verdict = "within the noise"
            print("  %-42s %12.1f %12.1f %+7.1f%%  %s" % (label, ma, mb, pct, verdict))
    print("\nClear changes: %d better, %d worse (the rest overlap: the VM's noise is bigger than the difference)"
          % (clear_better, clear_worse))


if __name__ == "__main__":
    main()
