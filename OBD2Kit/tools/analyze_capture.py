#!/usr/bin/env python3
"""Summarise a SavvyCAN capture of DD 90 (combo PID) polling so adapters can be compared.

Usage:
    python3 -I OBD2Kit/tools/analyze_capture.py capture.csv [more.csv ...] [--log console.txt]

Input is a SavvyCAN "Save frames" CSV (columns: Time Stamp, ID, Extended, Dir, Bus, LEN, D1..D8,
timestamps in microseconds) captured unfiltered while the app polls with DD 90. Only the Python
standard library is used.

For each capture it prints:
  * how many DD 90 exchanges are exactly  request, First Frame, Flow Control, Consecutive Frame
  * every other pattern seen (extra Flow Control, duplicate Consecutive Frame, no Flow Control, ...)
  * the Flow Control bytes and timing, and the request interval
  * a verdict, to compare against the reference numbers below

--log takes the Xcode console text. Lines such as
    [combo] malformed reply ignored (DD 90 reply #213): 00D0:62DD90...
are matched to the Nth DD 90 request in the capture. This needs the capture to start at (or before)
the app's first DD 90 request and the console to come from the same launch.

Reference measurements (same MCU and firmware, 500 kbit/s):
    Panlong BL-B04      30 00 00, First Frame to Flow Control 0.3 ms, ~90 ms per request, 0 odd exchanges
    ELM327 mini clone   30 0F 02, First Frame to Flow Control ~10 ms, ~150 ms per request, 4-6% odd exchanges
"""
import csv
import re
import statistics as st
import sys
from collections import Counter

DD90 = [0x22, 0xDD, 0x90]


def load(path):
    rows = []
    with open(path, newline="") as f:
        reader = csv.reader(f)
        next(reader, None)
        for ln, x in enumerate(reader, start=2):
            if len(x) < 14:
                continue
            try:
                rows.append((ln, int(x[0]), int(x[1], 16), [int(b, 16) for b in x[6:14] if b != ""]))
            except ValueError:
                continue
    rows.sort(key=lambda r: r[1])
    return rows


def kind(can_id, data):
    if can_id == 0x7DF:
        return "REQ"
    if can_id == 0x7E0:
        return "FC"
    if can_id == 0x7E8 and data:
        return {0x10: "FF", 0x21: "CF"}.get(data[0], "SF")
    return "OTHER"


def exchanges(rows):
    """Group frames after each 22 DD 90 request. Returns (dd90_exchanges, other_request_count)."""
    out, cur, other = [], None, 0
    for ln, ts, can_id, data in rows:
        if can_id == 0x7DF:
            if data[1:4] == DD90:
                cur = []
                out.append(cur)
            else:
                cur = None
                other += 1
        if cur is not None:
            cur.append((ln, ts, can_id, data, kind(can_id, data)))
    return out, other


def pattern(ex):
    return " ".join(x[4] for x in ex)


def first(ex, k):
    return next((x for x in ex if x[4] == k), None)


def ms(a, b):
    return (b[1] - a[1]) / 1000.0


def fmt_range(vals):
    return "n/a" if not vals else "median %.2f ms  (min %.2f, max %.2f)" % (st.median(vals), min(vals), max(vals))


def analyze(path, log_path=None):
    rows = load(path)
    if not rows:
        print(path, ": no frames read")
        return
    ex, other = exchanges(rows)
    n = len(ex)
    secs = (rows[-1][1] - rows[0][1]) / 1e6
    print("=" * 72)
    print(path)
    print("  %d frames over %.1f s; %d DD 90 requests; %d other single-frame requests" % (len(rows), secs, n, other))
    if n == 0:
        print("  no DD 90 requests found (is the app polling with DD 90, and is the filter off?)")
        return

    pats = Counter(pattern(e) for e in ex)
    clean = pats.get("REQ FF FC CF", 0)
    print("  exchange patterns:")
    for p, c in pats.most_common():
        label = "   <- normal" if p == "REQ FF FC CF" else ""
        print("    %6d  %5.1f%%  %s%s" % (c, 100.0 * c / n, p, label))

    fc = Counter(" ".join("%02X" % b for b in x[3][:3]) for r in ex for x in r if x[4] == "FC")
    print("  Flow Control bytes:", dict(fc) if fc else "none seen")

    cl = [e for e in ex if pattern(e) == "REQ FF FC CF"]
    print("  First Frame -> Flow Control:", fmt_range([ms(first(e, "FF"), first(e, "FC")) for e in cl]))
    print("  request -> Flow Control:    ", fmt_range([ms(e[0], first(e, "FC")) for e in cl]))
    reqs = [r[1] for r in rows if r[2] == 0x7DF]
    iv = [(b - a) / 1000.0 for a, b in zip(reqs, reqs[1:])]
    if iv:
        print("  request interval:            median %.0f ms  (min %.0f, max %.0f)" % (st.median(iv), min(iv), max(iv)))

    ff_only = sum(c for p, c in pats.items() if p in ("REQ FF", "REQ FF FC"))
    pct = 100.0 * clean / n
    if pct >= 99.5:
        verdict = "CLEAN: matches the Panlong reference."
    elif ff_only >= 0.9 * n:
        verdict = "NO MULTI-FRAME: First Frame but no Consecutive Frame; the app will show the adapter-limitation alert."
    else:
        verdict = "ODD EXCHANGES: %.1f%% differ from the normal pattern (clone-style extra frames); the app skips those updates." % (100 - pct)
    print("  verdict:", verdict)

    if log_path:
        correlate(ex, log_path)


def correlate(ex, log_path):
    bad = {}
    for line in open(log_path, errors="replace"):
        m = re.search(r"reply #(\d+)\): (\S+)", line)
        if m:
            bad[int(m.group(1))] = m.group(2)
    anomalous = {i for i, e in enumerate(ex, 1) if pattern(e) != "REQ FF FC CF"}
    print("  console: %d malformed-reply lines; bus: %d exchanges with an odd pattern" % (len(bad), len(anomalous)))
    if not bad:
        return
    best = max(range(-50, 51), key=lambda s: len({b + s for b in bad} & anomalous))
    hit = len({b + best for b in bad} & anomalous)
    mism = 0
    for b, text in bad.items():
        idx = b + best
        m = re.match(r"00D0:62DD90E101([0-9A-F]{2})", text)
        if 1 <= idx <= len(ex) and m:
            ff = first(ex[idx - 1], "FF")
            if ff is None or ff[3][7] != int(m.group(1), 16):
                mism += 1
    print("  best alignment offset %+d: %d of %d log lines land on an odd bus exchange; %d First Frame byte mismatches"
          % (best, hit, len(bad), mism))
    if hit < 0.8 * len(bad):
        print("  (poor match: the console and the capture are probably from different runs)")


if __name__ == "__main__":
    args = sys.argv[1:]
    log = None
    if "--log" in args:
        i = args.index("--log")
        log = args[i + 1] if i + 1 < len(args) else None
        del args[i:i + 2]
    if not args:
        print(__doc__)
        sys.exit(1)
    for p in args:
        analyze(p, log)
