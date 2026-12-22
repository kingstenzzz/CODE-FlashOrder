#!/usr/bin/env bash
# Run only the processes started by this script; keep configuration and logs.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-"$src/smoke-output"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
for binary in "$src/flashorder-P-keygen" "$src/flashorder-P-tls-keygen" "$src/examples/flashorder-P-app" "$src/examples/flashorder-P-client"; do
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
python3 "$src/scripts/gen_conf.py" --prefix hotstuff --ips ips.txt \
    --keygen "$src/flashorder-P-keygen" --tls-keygen "$src/flashorder-P-tls-keygen" \
    --nodes nodes.txt --block-size 10 --pace-maker rr
if [[ $(grep -c '^replica =' hotstuff.conf) -ne 4 ]]; then
    echo 'Configuration generation failed.' >&2; exit 1
fi
for i in {0..3}; do
    "$src/examples/flashorder-P-app" --conf "hotstuff-sec${i}.conf" >"replica${i}.log" 2>&1 &
    pids+=("$!")
done
sleep 8
for pid in "${pids[@]}"; do
    if ! kill -0 "$pid" 2>/dev/null; then
        echo "A replica exited; inspect $out/replica*.log" >&2; exit 1
    fi
done
set +e
timeout --signal=INT --kill-after=5s 20s "$src/examples/flashorder-P-client" --idx 0 --iter -1 --max-async 100 >client.log 2>&1
status=$?
set -e
if [[ $status -ne 0 && $status -ne 124 ]]; then
    echo "Client failed (exit $status); inspect $out/client.log" >&2; exit 1
fi
if ! grep -Eq '\[hotstuff info\] [0-9]+\.[0-9]+$' client.log; then
    echo "No completed transaction records; inspect $out/client.log and replica logs" >&2; exit 1
fi
echo "Completed transaction records: $(grep -Ec '\[hotstuff info\] [0-9]+\.[0-9]+$' client.log)"
echo "Logs: $out"
