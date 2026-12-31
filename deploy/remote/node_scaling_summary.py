#!/usr/bin/env python3
"""Summarize completed client records using the original node-scaling metrics."""
import argparse
import csv
from datetime import datetime
from pathlib import Path
import re
import sys
import numpy as np

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('client_log', type=Path)
p.add_argument('--protocol', required=True)
p.add_argument('--nodes', required=True, type=int)
p.add_argument('--block-size', type=int, default=200)
p.add_argument('--replica-logs', type=Path)
a = p.parse_args()
pattern = re.compile(r'^([^\[]+) \[hotstuff info\] ([0-9.]+)$')
times, lats = [], []
for line in a.client_log.read_text(errors='replace').splitlines():
    m = pattern.match(line.strip())
    if m:
        try:
            times.append(datetime.strptime(m.group(1).strip(), '%Y-%m-%d %H:%M:%S.%f'))
            lats.append(float(m.group(2)))
        except ValueError:
            continue
if not times:
    sys.exit('No valid completed transaction records')
times.sort()
span = (times[-1] - times[0]).total_seconds()
# The original histogram includes the final (potentially partial) second.
bins = [0] * (int(span) + 1)
for t in times:
    bins[int((t - times[0]).total_seconds())] += 1
q1, q3 = np.percentile(lats, [25, 75])
filtered = [v for v in lats if q1 - 1.5 * (q3-q1) <= v <= q3 + 1.5 * (q3-q1)]
order = []
if a.replica_logs:
    logs = list(a.replica_logs.glob('replica-*.log'))
    if logs:
        best = max(logs, key=lambda path: path.read_text(errors='replace').count('[perf]'))
        order = [float(x) for x in re.findall(r'\[perf\] flashorder_propose:.*total_ms=([0-9.]+)', best.read_text(errors='replace'))]
fields = ['algorithm','nodes','block_size','clients','tps_real','tps_span','tps_burst','lat_avg_ms','lat_p95_ms','total_txs','order_avg_ms']
tps = len(times) / span if span else 0
values = [a.protocol, a.nodes, a.block_size, 1, f'{tps:.2f}', f'{tps:.2f}', f'{sum(bins)/len(bins):.2f}', f'{np.mean(filtered)*1000:.3f}', f'{np.percentile(lats,95)*1000:.3f}', len(times), f'{np.mean(order):.3f}' if order and a.protocol == 'FlashOrder' else '0']
w = csv.writer(sys.stdout); w.writerow(fields); w.writerow(values)
