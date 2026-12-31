#!/usr/bin/env bash
# Prepare per-node packages for a manually deployed multi-machine run.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
protocol=${1:-}; ips=${2:-}; output=${3:-}; block=${4:-10}
case "$protocol" in
    FlashOrder) executable=flashorder-P; key=flashorder-P ;;
    libhotstuff) executable=libhotstuff; key=libhotstuff ;;
    themis) executable=themis; key=themis ;;
    rashnu) executable=hotstuff; key=hotstuff ;;
    FairDAG) executable=fairdag-rl; key=fairdag-rl ;;
    Auncle) executable=auncel; key=libhotstuff ;;
    DoD) executable=dod-hs; key=dod-hs ;;
    *) echo 'Usage: bash scripts/prepare_distributed.sh PROTOCOL IPS_FILE NEW_OUTPUT_DIR [BLOCK_SIZE]' >&2; exit 2 ;;
esac
[[ -n "$ips" && -n "$output" && -f "$ips" ]] || { echo 'Provide an existing IP file and a new output directory.' >&2; exit 2; }
[[ "$block" =~ ^[1-9][0-9]*$ ]] || { echo 'Block size must be a positive integer.' >&2; exit 2; }
ips=$(realpath "$ips")
[[ $(grep -cve '^[[:space:]]*$' "$ips") -ge 4 ]] || { echo 'Provide at least four replica IPs, one per line.' >&2; exit 2; }
[[ ! -e "$output" ]] || { echo "Output already exists: $output" >&2; exit 2; }
src="$root/$protocol"
for binary in "$src/$key-keygen" "$src/$key-tls-keygen" "$src/examples/$executable-app" "$src/examples/$executable-client"; do
    [[ -x "$binary" ]] || { echo "Missing executable: $binary" >&2; exit 1; }
done
umask 077
mkdir -p "$output"
out=$(cd "$output" && pwd)
mkdir "$out/config"
cd "$out/config"
python3 "$root/DoD/scripts/gen_conf.py" --prefix hotstuff --ips "$ips" \
    --keygen "$src/$key-keygen" --tls-keygen "$src/$key-tls-keygen" \
    --nodes nodes.txt --block-size "$block" --pace-maker rr \
    --nworker "${NWORKER:-4}" --repnworker "${REPNWORKER:-4}" \
    --clinworker "${CLINWORKER:-4}" --repburst "${REPBURST:-1000}" \
    --cliburst "${CLIBURST:-1000}" --sb-users "${SB_USERS:-20}" \
    --sb-prob-choose_mtx "${SB_PROB:-0.9}" --sb-skew-factor "${SB_SKEW:-0.1}"
if [[ ${NODE_SCALING_PROFILE:-0} == 1 ]]; then
    printf 'base-timeout = 10.0\nimp-timeout = 60.0\n' >> hotstuff.conf
    if [[ $protocol == FlashOrder ]]; then
        printf 'fairness-parameter = %s\n' "${FAIRNESS_PARAMETER:-1.0}" >> hotstuff.conf
    fi
fi
n=$(grep -c '^replica =' hotstuff.conf)
expected=$(grep -cve '^[[:space:]]*$' "$ips")
[[ "$n" -eq "$expected" ]] || { echo 'Configuration generation failed.' >&2; exit 1; }
for ((i=0; i<n; i++)); do
    mkdir "$out/replica-$i"
    cp hotstuff.conf "hotstuff-sec$i.conf" "$out/replica-$i/"
    cp "$src/examples/$executable-app" "$out/replica-$i/replica"
done
mkdir "$out/client"
cp hotstuff.conf "$out/client/"
cp "$src/examples/$executable-client" "$out/client/client"
printf 'protocol=%s\nreplicas=%s\nblock_size=%s\nsb_users=%s\nsb_prob=%s\nsb_skew=%s\nnworker=%s\nrepnworker=%s\nclinworker=%s\nrepburst=%s\ncliburst=%s\n' \
    "$protocol" "$n" "$block" "${SB_USERS:-20}" "${SB_PROB:-0.9}" "${SB_SKEW:-0.1}" \
    "${NWORKER:-4}" "${REPNWORKER:-4}" "${CLINWORKER:-4}" \
    "${REPBURST:-1000}" "${CLIBURST:-1000}" > "$out/run-info.txt"
echo "Prepared $n replica directories and one client directory in $out"
echo 'Each replica directory contains its private test key. Transfer it only to its assigned host.'
