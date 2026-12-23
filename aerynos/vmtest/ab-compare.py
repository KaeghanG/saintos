#!/usr/bin/env python3
"""Compare the interleaved kernel A/B (results/ab-interleaved.txt: one bench-extra.py run per boot, the kernels
alternating boot by boot, so both see the same host conditions).

    python3 vmtest/ab-compare.py vmtest/results/ab-interleaved.txt

For each metric: both kernels' medians, and in how many rounds the second kernel did better than the first one
booted right before it. A kernel that is really better wins (nearly) every round; noise splits them."""
import json, re, statistics, sys

METRICS = [  # key, label, higher is better
    ("timer_idle.p50", "1 ms sleep overshoot, idle, median (us)", False),
    ("timer_idle.p99", "1 ms sleep overshoot, idle, 99% (us)", False),
    ("timer_loaded.p50", "1 ms sleep overshoot, busy, median (us)", False),
    ("timer_loaded.p99", "1 ms sleep overshoot, busy, 99% (us)", False),
    ("spawn_us", "Start a program, idle (us)", False),
    ("spawn_loaded_us", "Start a program, busy (us)", False),
    ("fault_ns_per_page", "Fresh memory, per 4 KiB page (ns)", False),
    ("memcopy_gbs", "Memory copy (GB/s)", True),
]


def flat(d):
    out = {}
    for k, v in d.items():
        if isinstance(v, dict):
            out.update({"%s.%s" % (k, s): x for s, x in v.items()})
        else:
            out[k] = v
    return out


def main():
    if len(sys.argv) != 2:
        sys.exit((__doc__ or "").split("\n\n")[1].strip())
    runs, hung, stalled = {}, [], []
    for line in open(sys.argv[1], encoding="utf-8"):
        m = re.match(r"round=(\d+) want=(\S+) kernel=(\S+) \S+ (\{.*\})\s*$", line)
        if m:
            runs.setdefault(int(m.group(1)), {})[m.group(2)] = (m.group(3), flat(json.loads(m.group(4))))
        elif "didn't happen" in line:
            stalled.append(line.strip())
        elif "HUNG" in line or "NO ANSWER" in line or "didn't come back" in line:
            hung.append(line.strip())
    kernels = []
    for r in sorted(runs):
        for k in runs[r]:
            if k not in kernels:
                kernels.append(k)
    if len(kernels) != 2:
        sys.exit("need two kernels, found %s" % kernels)
    a, b = kernels
    pairs = [r for r in sorted(runs) if a in runs[r] and b in runs[r]]
    names = {k: next(runs[r][k][0] for r in runs if k in runs[r]) for k in kernels}
    print("%s (%s) vs %s (%s): %d rounds, booted alternately" % (a, names[a], b, names[b], len(pairs)))
    print("  %-42s %10s %10s %8s  %s" % ("", a, b, "change", "rounds %s did better" % b))
    for key, label, higher in METRICS:
        xa = [runs[r][a][1][key] for r in pairs if key in runs[r][a][1]]
        xb = [runs[r][b][1][key] for r in pairs if key in runs[r][b][1]]
        if not xa or len(xa) != len(xb):
            continue
        ma, mb = statistics.median(xa), statistics.median(xb)
        wins = sum(((y > x) if higher else (y < x)) for x, y in zip(xa, xb))
        print("  %-42s %10.1f %10.1f %+7.1f%%  %d of %d" % (label, ma, mb, (mb - ma) / ma * 100 if ma else 0, wins, len(xa)))
    print("No answer after a reboot request (power-cycled): %d%s" % (len(hung), "".join("\n  " + h for h in hung)))
    print("Reboot requests lost to a VM stall (asked again): %d" % len(stalled))


if __name__ == "__main__":
    main()
