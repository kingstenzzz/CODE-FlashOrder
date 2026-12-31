#!/usr/bin/env python3
"""Prepare per-replica packages and an Ansible inventory from address lists."""
import argparse
import ipaddress
import json
import math
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PROTOCOLS = {'FlashOrder', 'libhotstuff', 'themis', 'rashnu', 'FairDAG', 'Auncle', 'DoD'}

def rows(path, count):
    result = []
    for number, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.split('#', 1)[0].strip()
        if not line:
            continue
        fields = line.split()
        if len(fields) != count:
            raise ValueError(f'{path}:{number}: expected {count} fields')
        if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.:-]*', fields[0]):
            raise ValueError(f'{path}:{number}: invalid SSH host')
        if count == 2:
            ipaddress.ip_address(fields[1])
        result.append(fields)
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--replicas', required=True, type=Path)
    parser.add_argument('--clients', required=True, type=Path)
    parser.add_argument('--settings', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path, help='new output directory')
    args = parser.parse_args()
    replicas = rows(args.replicas, 2)
    clients = rows(args.clients, 1)
    settings = json.loads(args.settings.read_text())
    if len(replicas) < 4 or len(clients) != 1:
        raise ValueError('supply at least four replica lines and exactly one client line')
    if settings['protocol'] not in PROTOCOLS:
        raise ValueError('unknown protocol')
    if 'fairness_parameter' in settings:
        fairness = settings['fairness_parameter']
        if type(fairness) not in (int, float) or not math.isfinite(fairness) or not 0.5 < fairness <= 1:
            raise ValueError('fairness_parameter must be a number in (0.5, 1]')
    for key in ('block_size', 'sb_users', 'nworker', 'repnworker', 'clinworker', 'repburst', 'cliburst'):
        if type(settings[key]) is not int or settings[key] < 1:
            raise ValueError(f'{key} must be a positive integer')
    for key in ('sb_prob', 'sb_skew'):
        value = settings[key]
        if type(value) not in (int, float) or not 0 <= value <= 1:
            raise ValueError(f'{key} must be between 0 and 1')
    for key in ('ansible_user', 'ansible_ssh_private_key_file', 'remote_run_dir'):
        if not isinstance(settings[key], str) or not settings[key] or '\n' in settings[key]:
            raise ValueError(f'{key} must be a nonempty single-line string')
        if 'REPLACE_' in settings[key]:
            raise ValueError(f'replace the placeholder in {key}')
    for key in ('ansible_ssh_private_key_file', 'remote_run_dir'):
        if not Path(settings[key]).is_absolute():
            raise ValueError(f'{key} must be an absolute path')
    if settings['remote_run_dir'] in ('/', '/tmp') or '..' in Path(settings['remote_run_dir']).parts:
        raise ValueError('remote_run_dir must be a dedicated absolute path')
    out = args.output.absolute()
    old_umask = os.umask(0o077)
    try:
        out.mkdir(mode=0o700)
    finally:
        os.umask(old_umask)
    (out / 'replica-ips.txt').write_text(''.join(f'{ip}\n' for _, ip in replicas))
    (out / 'settings.json').write_text(json.dumps(settings, indent=2) + '\n')
    lines = ['[replicas]']
    lines += [f'replica{i} ansible_host={host} replica_index={i}' for i, (host, _) in enumerate(replicas)]
    lines += ['', '[clients]', f'client0 ansible_host={clients[0][0]}', '', '[all:vars]']
    for key in ('ansible_user', 'ansible_ssh_private_key_file', 'remote_run_dir'):
        lines.append(f'{key}={shlex.quote(settings[key])}')
    (out / 'inventory.ini').write_text('\n'.join(lines) + '\n')
    env = os.environ.copy()
    if settings.get('node_scaling_profile') is True:
        env['NODE_SCALING_PROFILE'] = '1'
        env['FAIRNESS_PARAMETER'] = str(settings.get('fairness_parameter', 1.0))
    for key in ('sb_users', 'sb_prob', 'sb_skew', 'nworker', 'repnworker', 'clinworker', 'repburst', 'cliburst'):
        env[key.upper()] = str(settings[key])
    subprocess.run(['bash', str(ROOT / 'scripts/prepare_distributed.sh'), settings['protocol'],
                    str(out / 'replica-ips.txt'), str(out / 'package'), str(settings['block_size'])],
                   env=env, check=True)
    print(f'Inventory: {out / "inventory.ini"}')
    print(f'Package: {out / "package"}')

if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        print(f'Preparation failed: {exc}', file=sys.stderr)
        sys.exit(1)
