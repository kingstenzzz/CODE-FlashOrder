#!/usr/bin/env python3
"""Summarize a client log from a timed local or remote experiment."""
import argparse
import datetime
from pathlib import Path
import re
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('client_log', type=Path, help='path to the collected client log')
parser.add_argument('--duration', type=float, default=30, help='client window in seconds (default: 30)')
args = parser.parse_args()
if args.duration <= 0:
    parser.error('--duration must be positive')
pattern = re.compile(r'^(\S+ \S+) \[hotstuff info\] (\d+\.\d+)\s*$')
count = 0
first = last = None
try:
    with args.client_log.open(errors='replace') as log:
        for line in log:
            match = pattern.match(line)
            if match:
                timestamp = datetime.datetime.strptime(match.group(1), '%Y-%m-%d %H:%M:%S.%f')
                first = timestamp if first is None else min(first, timestamp)
                last = timestamp if last is None else max(last, timestamp)
                count += 1
except (OSError, ValueError) as exc:
    print(f'Cannot read client log: {exc}', file=sys.stderr)
    sys.exit(1)
if count == 0:
    print('No completed transaction records found in client log.', file=sys.stderr)
    sys.exit(1)
script = Path(__file__).resolve().parent.parent / 'FlashOrder/scripts/thr_hist.py'
with args.client_log.open('rb') as log:
    result = subprocess.run([sys.executable, str(script)], stdin=log, check=False)
if result.returncode:
    sys.exit(result.returncode)
span = (last - first).total_seconds()
print(f'completed={count}, window_seconds={args.duration:g}, '
      f'completed_per_second={count / args.duration:.2f}, completion_span_s={span:.3f}')
print('Verify that the client actually ran for the specified window before interpreting TPS.')
