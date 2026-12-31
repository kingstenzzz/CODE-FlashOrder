#!/usr/bin/env bash
# Adapted from Order-Fairness-min/remote-test/run_remote_node_scaling_bench.sh.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
if [[ $# -lt 5 || $# -gt 10 ]]; then
    echo 'Usage: remote-test.sh REPLICAS CLIENTS SETTINGS "NODE_COUNTS" NEW_OUTPUT_DIR [BLOCK_SIZE [FAIRNESS [SB_USERS [SB_PROB [SB_SKEW]]]]]' >&2
    exit 2
fi
replicas=$(realpath "$1"); clients=$(realpath "$2"); settings=$(realpath "$3"); counts=$4
out=$5
block_size=${6:-200}
fairness=${7:-1.0}
sb_users=${8:-100000}
sb_prob=${9:-0.9}
sb_skew=${10:-0.5}
read -r -a protocols <<< "${PROTOCOLS:-FlashOrder libhotstuff themis rashnu FairDAG Auncle DoD}"
[[ ${#protocols[@]} -gt 0 ]] || { echo 'PROTOCOLS must not be empty' >&2; exit 2; }
declare -a binaries=()
for protocol in "${protocols[@]}"; do
    case "$protocol" in
        FlashOrder) executable=flashorder-P; key=flashorder-P ;;
        libhotstuff) executable=libhotstuff; key=libhotstuff ;;
        themis) executable=themis; key=themis ;;
        rashnu) executable=hotstuff; key=hotstuff ;;
        FairDAG) executable=fairdag-rl; key=fairdag-rl ;;
        Auncle) executable=auncel; key=libhotstuff ;;
        DoD) executable=dod-hs; key=dod-hs ;;
        *) echo "Unknown protocol: $protocol" >&2; exit 2 ;;
    esac
    for binary in "$root/$protocol/$key-keygen" "$root/$protocol/$key-tls-keygen" \
        "$root/$protocol/examples/$executable-app" "$root/$protocol/examples/$executable-client"; do
        [[ -x "$binary" ]] || { echo "Missing executable: $binary" >&2; exit 1; }
        binaries+=("$binary")
    done
done
python3 - "$block_size" "$fairness" "$sb_users" "$sb_prob" "$sb_skew" <<'PY'
import math, sys
if not sys.argv[1].isascii() or not sys.argv[1].isdigit() or int(sys.argv[1]) < 1:
    sys.exit('BLOCK_SIZE must be a positive integer')
try:
    fairness = float(sys.argv[2])
except ValueError:
    sys.exit('FAIRNESS must be a number in (0.5, 1]')
if not math.isfinite(fairness) or not 0.5 < fairness <= 1:
    sys.exit('FAIRNESS must be a number in (0.5, 1]')
if not sys.argv[3].isascii() or not sys.argv[3].isdigit() or int(sys.argv[3]) < 10:
    sys.exit('SB_USERS must be an integer of at least 10')
for label, raw, lower, upper, strict in (
    ('SB_PROB', sys.argv[4], 0, 1, False),
    ('SB_SKEW', sys.argv[5], 0, 1, True),
):
    try:
        value = float(raw)
    except ValueError:
        value = float('nan')
    if not math.isfinite(value) or not (lower < value < upper if strict else lower <= value <= upper):
        sys.exit(f'{label} must be a number in ' + ('(0, 1)' if strict else '[0, 1]'))
PY
[[ ! -e $out ]] || { echo "Output exists: $out" >&2; exit 2; }
mkdir -m 700 "$out"; out=$(realpath "$out")
cp "$replicas" "$out/replicas.input.txt"
cp "$clients" "$out/clients.input.txt"
cp "$settings" "$out/settings.input.json"
git -C "$root" rev-parse HEAD > "$out/source-revision.txt"
git -C "$root" status --short > "$out/source-status.txt"
sha256sum "${binaries[@]}" > "$out/binary-sha256.txt"
for count in $counts; do
    [[ $count =~ ^[0-9]+$ && $count -ge 4 ]] || { echo "Invalid node count: $count" >&2; exit 2; }
    python3 - "$replicas" "$count" "$out/replicas-$count.txt" <<'PY'
import sys
from pathlib import Path
rows = [line for line in Path(sys.argv[1]).read_text().splitlines() if line.split('#',1)[0].strip()]
n = int(sys.argv[2])
if len(rows) < n: sys.exit(f'Need {n} replica entries, got {len(rows)}')
Path(sys.argv[3]).write_text('\n'.join(rows[:n])+'\n')
PY
    for protocol in "${protocols[@]}"; do
        run="$out/$protocol-n$count"
        config="$out/$protocol-n$count.json"
        python3 - "$settings" "$config" "$protocol" "$count" "$block_size" "$fairness" "$sb_users" "$sb_prob" "$sb_skew" <<'PY'
import json, sys, uuid
from pathlib import Path
s=json.loads(Path(sys.argv[1]).read_text())
s.update(protocol=sys.argv[3], block_size=int(sys.argv[5]), fairness_parameter=float(sys.argv[6]), sb_users=int(sys.argv[7]), sb_prob=float(sys.argv[8]), sb_skew=float(sys.argv[9]), nworker=8, repnworker=8, clinworker=4, repburst=1000, cliburst=1000, node_scaling_profile=True)
s['remote_run_dir'] = s['remote_run_dir'].rstrip('/') + '/' + sys.argv[3] + '-n' + sys.argv[4] + '-' + uuid.uuid4().hex[:12]
Path(sys.argv[2]).write_text(json.dumps(s, indent=2)+'\n')
PY
        echo "Preparing $protocol with $count replicas"
        python3 "$root/deploy/remote/gen_all.py" --replicas "$out/replicas-$count.txt" --clients "$clients" --settings "$config" --output "$run"
        ansible-playbook -i "$run/inventory.ini" "$root/deploy/ansible/deploy.yml" -e "package_dir=$run/package"
        python3 "$root/deploy/remote/run_experiment.py" "$run" --duration 60 --startup-wait 60 --max-async 1000 --max-iter 200000 --client-idx 1 --client-id 0 --notls
        results=("$run"/results/run-*)
        [[ ${#results[@]} == 1 && -d ${results[0]} ]] || { echo 'Unexpected result directories' >&2; exit 1; }
        python3 "$root/deploy/remote/node_scaling_summary.py" "${results[0]}/client.log" --protocol "$protocol" --nodes "$count" --block-size "$block_size" --replica-logs "${results[0]}" > "$run/node_scaling_summary.csv"
        cat "$run/node_scaling_summary.csv"
    done
done
