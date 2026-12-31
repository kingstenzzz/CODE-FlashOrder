#!/usr/bin/env python3
"""Run a deployed FlashOrder experiment and collect its logs over direct SSH."""

import argparse
import gzip
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime, timezone
import json
from pathlib import Path, PurePosixPath
import shlex
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[2]

# Remote commands run in the deployment directory so the binaries can find
# hotstuff.conf. The per-invocation directory holds only logs and process state.
REMOTE = r'''
set -euo pipefail
umask 077
cd -P -- "$1"
action=$2
run=$3
shift 3

fingerprint() {
    local stat
    local -a fields
    IFS= read -r stat < "/proc/$1/stat" || return 1
    read -ra fields <<< "${stat##*) }"
    [[ ${fields[0]} != Z ]] || return 1
    printf '%s\n' "${fields[19]}"
}

ours() {
    [[ -f $run/process ]] && read -r pid stamp < "$run/process" &&
        [[ $pid =~ ^[1-9][0-9]*$ && $stamp =~ ^[0-9]+$ ]] &&
        [[ $(fingerprint "$pid" 2>/dev/null) == "$stamp" ]] &&
        [[ $(readlink "/proc/$pid/cwd") == "$PWD" ]]
}

case $action in
    start|client)
        mkdir -- "$run"
        exec 9>.experiment.lock
        if ! flock -n 9; then
            echo 'Another experiment is using this deployment directory' >&2
            exit 1
        fi
        limit=$1
        shift
        # timeout owns this invocation's process group and forwards stop signals.
        nohup timeout --signal=INT --kill-after=5s "$limit" "$@" \
            > "$run/process.log" 2>&1 < /dev/null &
        pid=$!
        if ! stamp=$(fingerprint "$pid" 2>/dev/null); then
            echo 'Process exited during startup' >&2
            exit 1
        fi
        printf '%s %s\n' "$pid" "$stamp" > "$run/process"
        if [[ $action == client ]]; then
            rc=0
            wait "$pid" || rc=$?
            printf '%s\n' "$rc"
        fi
        ;;
    check)
        ours || { echo 'Replica did not stay up; inspect its log' >&2; exit 1; }
        ;;
    stop)
        if ours; then
            kill -INT "$pid" 2>/dev/null || true
            for attempt in {1..12}; do
                if ! ours; then exit 0; fi
                sleep 0.5
            done
            echo "Process $pid is still up after SIGINT" >&2
            exit 1
        fi
        ;;
    fetch)
        if [[ -f $run/process.log ]]; then gzip -c -- "$run/process.log"; else exit 3; fi
        ;;
    *) exit 2 ;;
esac
'''


@dataclass(frozen=True)
class Target:
    name: str
    ssh_host: str
    directory: PurePosixPath
    index: int | None = None


def positive(value):
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError('must be a positive integer')
    return number


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('deployment', type=Path, help='local output directory from gen_all.py')
    parser.add_argument('--duration', type=positive, default=30, help='client window in seconds (default: 30)')
    parser.add_argument('--max-async', type=positive, default=1000, help='maximum in-flight requests (default: 1000)')
    parser.add_argument('--startup-wait', type=positive, default=30, help='replica startup wait in seconds (default: 30)')
    parser.add_argument('--notls', action='store_true', help='disable replica TLS')
    parser.add_argument('--fetch-timeout', type=positive, default=180, help='seconds per compressed log transfer')
    parser.add_argument('--max-iter', type=positive, help='limit submitted requests, as in the node scaling benchmark')
    parser.add_argument('--client-idx', type=int, default=0, help='client replica index')
    parser.add_argument('--client-id', type=int, help='explicit client identity')
    args = parser.parse_args()
    base = args.deployment.resolve()
    settings = json.loads((base / 'settings.json').read_text())
    inventory = json.loads(subprocess.check_output(
        ['ansible-inventory', '-i', str(base / 'inventory.ini'), '--list'], text=True))
    hosts = inventory['_meta']['hostvars']
    directory = PurePosixPath(settings['remote_run_dir'])
    if not directory.is_absolute() or directory in (PurePosixPath('/'), PurePosixPath('/tmp')) or '..' in directory.parts:
        raise ValueError('remote_run_dir must be a dedicated absolute path')
    replicas = []
    for name in inventory['replicas']['hosts']:
        index = int(hosts[name]['replica_index'])
        replicas.append(Target(name, hosts[name]['ansible_host'], directory / f'replica-{index}', index))
    if len(replicas) < 4 or sorted(t.index for t in replicas) != list(range(len(replicas))):
        raise ValueError('expected at least four replicas with contiguous indices starting at zero')
    if not 0 <= args.client_idx < len(replicas) or (args.client_id is not None and args.client_id < 0):
        raise ValueError('invalid client index or identity')
    client_name, = inventory['clients']['hosts']
    client = Target(client_name, hosts[client_name]['ansible_host'], directory / 'client')
    targets = [*replicas, client]
    key = Path(settings['ansible_ssh_private_key_file'])
    if not key.is_absolute() or not key.is_file():
        raise ValueError('the configured SSH key must be an existing absolute path')
    sockets = TemporaryDirectory(prefix='fo-ssh-')
    ssh = ['ssh', '-T', '-C', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8',
           '-o', 'ControlMaster=auto', '-o', 'ControlPersist=60s',
           '-o', f'ControlPath={sockets.name}/%C',
           '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=2',
           '-o', 'ProxyCommand=none', '-o', 'ProxyJump=none',
           '-i', str(key), '-l', settings['ansible_user']]
    run = datetime.now(timezone.utc).strftime('run-%Y%m%dT%H%M%SZ-') + uuid4().hex[:8]
    output = base / 'results' / run
    output.mkdir(mode=0o700, parents=True)
    print(f'Results: {output}', flush=True)

    def remote(target, action, *arguments, stdout=subprocess.PIPE, timeout=25):
        command = shlex.join(['bash', '-s', '--', str(target.directory), action, run, *map(str, arguments)])
        attempts = 3 if action in ('check', 'stop', 'fetch') else 1
        for attempt in range(attempts):
            if attempt and stdout != subprocess.PIPE:
                stdout.seek(0)
                stdout.truncate()
            try:
                result = subprocess.run([*ssh, '--', target.ssh_host, command], input=REMOTE.encode(),
                                        stdout=stdout, stderr=subprocess.PIPE, timeout=timeout)
            except subprocess.TimeoutExpired:
                if attempt + 1 == attempts:
                    raise
            else:
                if result.returncode != 255 or attempt + 1 == attempts:
                    break
            time.sleep(attempt + 1)
        if result.returncode and not (action == 'fetch' and result.returncode == 3):
            reason = result.stderr.decode(errors='replace').strip() or f'exit {result.returncode}'
            raise RuntimeError(f'{target.name} ({action}): {reason}')
        return result

    def parallel(nodes, operation):
        errors = []
        with ThreadPoolExecutor(max_workers=min(16, len(nodes))) as pool:
            calls = [(node, pool.submit(operation, node)) for node in nodes]
            for node, call in calls:
                try:
                    call.result()
                except (OSError, EOFError, RuntimeError, subprocess.TimeoutExpired) as exc:
                    errors.append(f'{node.name}: {exc}')
        return errors

    def start(target):
        flags = ['--notls'] if args.notls or settings['protocol'] == 'DoD' else []
        # Bound the lifetime even if the control machine loses SSH access.
        lease = args.startup_wait + args.duration + 90 + 25 * ((len(replicas) + 15) // 16)
        remote(target, 'start', lease, './replica', '--conf', f'hotstuff-sec{target.index}.conf', *flags)

    def fetch(target):
        name = 'client' if target == client else f'replica-{target.index}'
        path = output / f'{name}.log'
        compressed = output / f'{name}.log.gz.partial'
        partial = path.with_suffix('.partial')
        with compressed.open('wb') as log:
            result = remote(target, 'fetch', stdout=log, timeout=args.fetch_timeout)
        if result.returncode == 3:
            compressed.unlink()
            raise RuntimeError('no remote log')
        with gzip.open(compressed, 'rb') as src, partial.open('wb') as dst:
            shutil.copyfileobj(src, dst)
        partial.replace(path)
        compressed.unlink()

    errors = []
    client_status = None
    masters = []
    try:
        # Establish one SSH master per physical host before launching replicas.
        # Otherwise simultaneous connections to replicas on the same machine
        # can race to create the same control socket or exceed SSH startup limits.
        for host in dict.fromkeys(target.ssh_host for target in targets):
            result = subprocess.run([*ssh, '-MNf', '--', host], stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, timeout=25)
            if result.returncode:
                raise RuntimeError(f'SSH connection to {host}: '
                                   f'{result.stderr.decode(errors="replace").strip()}')
            masters.append(host)
        print(f'Starting {len(replicas)} replicas', flush=True)
        errors.extend(parallel(replicas, start))
        if not errors:
            time.sleep(args.startup_wait)
            errors.extend(parallel(replicas, lambda target: remote(target, 'check')))
        if not errors:
            print(f'Running client for {args.duration}s', flush=True)
            client_id = ['--cid', args.client_id] if args.client_id is not None else []
            result = remote(client, 'client', args.duration, './client', '--idx', args.client_idx, *client_id,
                            '--iter', args.max_iter if args.max_iter else -1,
                            '--max-async', args.max_async, timeout=args.duration + 30)
            client_status = int(result.stdout.strip())
            if client_status != 124 and not (args.max_iter and client_status == 0):
                errors.append(f'Client exited with status {client_status}; full measurement window not confirmed')
    except (KeyboardInterrupt, OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as exc:
        errors.append(str(exc) or 'Interrupted')
    finally:
        print('Stopping this run and collecting logs', flush=True)
        errors.extend(parallel([client], lambda target: remote(target, 'stop')))
        errors.extend(parallel(replicas, lambda target: remote(target, 'stop')))
        errors.extend(parallel(targets, fetch))
        for host in masters:
            try:
                subprocess.run([*ssh, '-O', 'exit', '--', host], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, timeout=10, check=False)
            except (OSError, subprocess.TimeoutExpired):
                pass
        sockets.cleanup()

    (output / 'run.json').write_text(json.dumps({
        'protocol': settings['protocol'], 'replicas': len(replicas), 'duration': args.duration,
        'max_async': args.max_async, 'max_iter': args.max_iter, 'client_idx': args.client_idx,
        'client_id': args.client_id,
        'replica_tls': not (args.notls or settings['protocol'] == 'DoD'),
        'client_exit': client_status, 'errors': errors,
    }, indent=2) + '\n')
    if errors:
        print('\n'.join(errors), file=sys.stderr)
        return 1
    if args.max_iter:
        print('Request-limited run: use node_scaling_summary.py for completion-span metrics.')
        return 0
    with (output / 'summary.txt').open('w') as summary:
        report = subprocess.run([sys.executable, str(ROOT / 'scripts/analyze_client_log.py'),
                                 str(output / 'client.log'), '--duration', str(args.duration)],
                                stdout=summary, stderr=subprocess.STDOUT)
    print((output / 'summary.txt').read_text(), end='')
    return report.returncode


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f'Cannot run experiment: {exc}')
