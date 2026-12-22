#!/usr/bin/env bash
# Run a four-replica local smoke test for one implementation.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
protocol=${1:-}
case "$protocol" in
    FlashOrder) executable=flashorder-P; key=flashorder-P; block=10 ;;
    libhotstuff) executable=libhotstuff; key=libhotstuff; block=10 ;;
    themis) executable=themis; key=themis; block=10 ;;
    rashnu) executable=hotstuff; key=hotstuff; block=10 ;;
    FairDAG) executable=fairdag-rl; key=fairdag-rl; block=10 ;;
    Auncle) executable=auncel; key=libhotstuff; block=10 ;;
    DoD) executable=dod-hs; key=dod-hs; block=100 ;;
    *) echo "Usage: bash scripts/protocol_smoke.sh {FlashOrder|libhotstuff|themis|rashnu|FairDAG|Auncle|DoD} [output-directory]" >&2; exit 2 ;;
esac
src="$root/$protocol"
out=${2:-"$src/smoke-output"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
for binary in "$src/$key-keygen" "$src/$key-tls-keygen" "$src/examples/$executable-app" "$src/examples/$executable-client"; do
    if [[ ! -x "$binary" ]]; then echo "Missing executable: $binary" >&2; exit 1; fi
done
cd "$out"
pids=()
cleanup() {
    if ((${#pids[@]})); then
        kill "${pids[@]}" 2>/dev/null || true
        wait "${pids[@]}" 2>/dev/null || true
    fi
}
trap cleanup EXIT
printf '127.0.0.1\n%.0s' {1..4} > ips.txt
# DoD's generator writes the shared configuration format and is present in the checkout.
python3 "$root/DoD/scripts/gen_conf.py" --prefix hotstuff --ips ips.txt \
    --keygen "$src/$key-keygen" --tls-keygen "$src/$key-tls-keygen" \
    --nodes nodes.txt --block-size "$block" --pace-maker rr
if [[ $(grep -c '^replica =' hotstuff.conf) -ne 4 ]]; then
    echo 'Configuration generation failed.' >&2; exit 1
fi
app_args=()
if [[ "$protocol" = DoD ]]; then app_args+=(--notls); fi
for i in {0..3}; do
    "$src/examples/$executable-app" --conf "hotstuff-sec${i}.conf" "${app_args[@]}" >"replica${i}.log" 2>&1 &
    pids+=("$!")
done
sleep 8
for pid in "${pids[@]}"; do
    if ! kill -0 "$pid" 2>/dev/null; then
        echo "A replica exited; inspect $out/replica*.log" >&2; exit 1
    fi
done
set +e
timeout --signal=INT --kill-after=5s 20s "$src/examples/$executable-client" --idx 0 --iter -1 --max-async 120 >client.log 2>&1
status=$?
set -e
if [[ $status -ne 0 && $status -ne 124 ]]; then
    echo "Client failed (exit $status); inspect $out/client.log" >&2; exit 1
fi
count=$(grep -Ec '\[hotstuff info\] [0-9]+\.[0-9]+$' client.log || true)
if [[ "$count" -eq 0 ]]; then
    echo "No completed transaction records; inspect $out/client.log and replica logs" >&2; exit 1
fi
echo "$protocol: $count completed transaction records"
echo "Logs: $out"
