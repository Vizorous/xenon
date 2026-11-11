#!/usr/bin/env python3
"""Median / p90 per metric from XENON-BENCH log lines. Usage: summary.py <dir>"""
import sys, glob, re, collections, statistics
d = sys.argv[1]
def pct(v, p):
    v = sorted(v); k = (len(v) - 1) * p
    f = int(k); c = min(f + 1, len(v) - 1)
    return v[f] + (v[c] - v[f]) * (k - f)
data = collections.defaultdict(lambda: collections.defaultdict(list))
for path in glob.glob(d + "/*.log"):
    name = path.split("/")[-1]
    mode = name.split("-")[0]
    kind = "warm" if "warm" in name else "cold" if "cold" in name else "full"
    for line in open(path, errors="ignore"):
        m = re.match(r"XENON-BENCH (\S+) (-?[\d.]+)$", line.strip())
        if m:
            key = m.group(1)
            if kind != "full" and key.startswith("startup"):
                key += "_" + kind
            data[key][mode].append(float(m.group(2)))
for key in sorted(data):
    row = [key]
    for mode in ("xenon", "stock"):
        v = [x for x in data[key][mode] if x >= 0]
        row.append(f"{statistics.median(v):.1f} / {pct(v,0.9):.1f} (n={len(v)})" if v else "-")
    print(" | ".join(row))
