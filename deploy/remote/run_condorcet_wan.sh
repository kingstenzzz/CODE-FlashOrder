#!/bin/bash
# ============================================================
# run_condorcet_wan.sh
# Condorcet Attack Robustness, WAN 50ms
# Following FlashOrder paper §6.6 / Fig.8
# ============================================================
set -eo pipefail

# Local and remote builds must correspond to the same protocol revision.
read -r -a ALGOS <<< "${ALGORITHMS:-flashorder themis rashnu}"
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

NODES=${NODES:-21}
BLOCK_SIZE=200
DURATION=60
STARTUP_WAIT=40
MAX_ASYNC=1000
SB_USERS=100000
SB_PROB=0.9
SB_SKEW=0.5
read -r -a GAMMAS <<< "${GAMMAS_OVERRIDE:-0.6 1.0}"
read -r -a CYCLES <<< "${CYCLES_OVERRIDE:-3 10 20}"
WAN_DELAY_MS=25
NET_IFACE=${NET_IFACE:-enp65s0f0np0}

read -r -a SRV_IPS <<< "${SERVER_IPS:-128.110.219.142 128.110.219.129 128.110.219.140 128.110.219.117}"
[[ ${#SRV_IPS[@]} -eq 4 ]] || { echo "SERVER_IPS must contain four addresses" >&2; exit 1; }
read -r -a REPLICA_IPS <<< "${REPLICA_IPS:-10.10.1.1 10.10.1.2 10.10.1.3 10.10.1.5}"
[[ ${#REPLICA_IPS[@]} -eq 4 ]] || { echo "REPLICA_IPS must contain four addresses" >&2; exit 1; }
CLIENT_IP=${CLIENT_IP:-128.110.219.139}
SSH_KEY=${SSH_KEY:-$HOME/.ssh/id_rsa}
USER=${SSH_USER:-kingsten}
PROJ=${PROJ:-/proj/a2234-PG0}
CLIENT_JUMP=${CLIENT_JUMP:-}
CLIENT_SOCKET=${CLIENT_SOCKET:-}
ssh() {
    local arg
    for arg in "$@"; do
        if [[ "${REPLICA_SOCKETS:-0}" == 1 && "$arg" == "$USER@128.110.219."* ]]; then
            command ssh -S "/tmp/condorcet-${arg#*@}.sock" "$@"
            return $?
        fi
        if [[ -n "$CLIENT_JUMP" && "$arg" == "$USER@$CLIENT_IP" ]]; then
            if [[ -n "$CLIENT_SOCKET" ]]; then
                command ssh -S "$CLIENT_SOCKET" "$@"
            else
                command ssh -J "$USER@$CLIENT_JUMP" "$@"
            fi
            return $?
        fi
    done
    command ssh "$@"
}
REMOTE_LIB=${REMOTE_LIB:-$PROJ/ccof-scaling/rashnu-blocksize-20261219/openssl11/usr/lib/x86_64-linux-gnu}
MOCK_TIME=${MOCK_TIME:-/proj/a2234-PG0/auncel/mock_time.so}
# Override remote directories if the deployment uses different names.
FLASHORDER_REMOTE_DIR=${FLASHORDER_REMOTE_DIR:-flashorder}
THEMIS_REMOTE_DIR=${THEMIS_REMOTE_DIR:-themis}
RASHNU_REMOTE_DIR=${RASHNU_REMOTE_DIR:-rashnu}

select_protocol() {
    ALGO=$1
    case "$ALGO" in
        flashorder) REMOTE_DIR=$FLASHORDER_REMOTE_DIR; LOCAL_AUNCEL="$ROOT_DIR/flashorder_tx"; PREFIX=flashorder ;;
        themis) REMOTE_DIR=$THEMIS_REMOTE_DIR; LOCAL_AUNCEL="$ROOT_DIR/Themis_tx"; PREFIX=themis ;;
        rashnu) REMOTE_DIR=$RASHNU_REMOTE_DIR; LOCAL_AUNCEL="$ROOT_DIR/Rashnu"; PREFIX=hotstuff ;;
    esac
    APP_BIN="${PREFIX}-app"; CLIENT_BIN="${PREFIX}-client"
    REMOTE_WORK="$PROJ/$REMOTE_DIR/condorcet-runs/$TIMESTAMP/$ALGO"
    KEYGEN="$PROJ/$REMOTE_DIR/build/${PREFIX}-keygen"
    TLS_KEYGEN="$PROJ/$REMOTE_DIR/build/${PREFIX}-tls-keygen"

}

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
RESULT_DIR="$ROOT_DIR/r1-result"
mkdir -p "$RESULT_DIR"
CSV_FILE="$RESULT_DIR/condorcet_n${NODES}_wan_${TIMESTAMP}.csv"
echo "algorithm,gamma,cycle_len,tps_span,lat_avg_ms,total_txs,ack_span_s,tps_per_60s" > "$CSV_FILE"

kill_all_nodes() {
    local failed=0
    for ip in "${SRV_IPS[@]}"; do
        ssh -i "$SSH_KEY" -o ConnectTimeout=8 "$USER@$ip" "if [ -f /tmp/condorcet_${TIMESTAMP}_${ALGO}.pids ]; then while read -r p; do if [ \"\$(readlink /proc/\$p/cwd 2>/dev/null)\" = '$REMOTE_WORK' ] && [ \"\$(readlink /proc/\$p/exe 2>/dev/null)\" = '$PROJ/$REMOTE_DIR/build/examples/$APP_BIN' ]; then kill -KILL \"\$p\" 2>/dev/null || exit 1; fi; done < /tmp/condorcet_${TIMESTAMP}_${ALGO}.pids; rm -f /tmp/condorcet_${TIMESTAMP}_${ALGO}.pids; fi" || { echo "Replica cleanup failed on $ip; refusing next measurement" >&2; failed=1; }
    done
    return "$failed"
}

DELAY_APPLIED=()
add_wan_delay() {
    for ip in "${SRV_IPS[@]}"; do
        # Only replace the kernel-default mq qdisc; refuse an existing custom setup.
        ssh -i "$SSH_KEY" -o ConnectTimeout=8 "$USER@$ip" "tc qdisc show dev $NET_IFACE | head -1 | grep -q 'qdisc mq 0: root' && sudo -n tc qdisc replace dev $NET_IFACE root netem delay ${WAN_DELAY_MS}ms"
        DELAY_APPLIED+=("$ip")
    done
}
remove_wan_delay() {
    for ip in "${DELAY_APPLIED[@]}"; do
        ssh -i "$SSH_KEY" -o ConnectTimeout=3 "$USER@$ip" "sudo -n tc qdisc del dev $NET_IFACE root" || echo "Warning: could not remove netem on $ip" >&2
    done
}

generate_configs() {
    local gamma=$1
    ssh -i "$SSH_KEY" -o ConnectTimeout=10 "$USER@${SRV_IPS[0]}" bash -s -- \
        "$REMOTE_WORK" "$PROJ/$REMOTE_DIR" "$KEYGEN" "$TLS_KEYGEN" "$gamma" "$NODES" "$REMOTE_LIB" "$ALGO" \
        "${REPLICA_IPS[0]}" "${REPLICA_IPS[1]}" "${REPLICA_IPS[2]}" "${REPLICA_IPS[3]}" <<'REMOTE'
set -euo pipefail
work=$1; src=$2; keygen=$3; tlskeygen=$4; gamma=$5; nodes=$6; export LD_LIBRARY_PATH=$7; algo=$8; shift 8
mkdir -p "$work"
cd "$work"
: > _ips.txt
for idx in 0 1 2 3; do
    count=$((nodes / 4)); ((idx >= nodes % 4)) || count=$((count + 1))
    for ((i=0; i<count; i++)); do printf '%s\n' "${@:idx+1:1}" >> _ips.txt; done
done
extra=()
if [[ "$algo" != rashnu ]]; then extra=(--fairness-parameter "$gamma" --base-timeout 10.0 --imp-timeout 60.0); fi
python3 "$src/scripts/gen_conf.py" --prefix hotstuff --ips _ips.txt \
    --keygen "$keygen" --tls-keygen "$tlskeygen" --block-size 200 \
    --nworker 8 --repnworker 8 --clinworker 4 --sb-users 100000 \
    --sb-prob-choose_mtx 0.9 --sb-skew-factor 0.5 \
    --pace-maker rr "${extra[@]}"
if [[ "$algo" == rashnu ]]; then printf "fairness-parameter = %s\nbase-timeout = 10.0\nimp-timeout = 60.0\n" "$gamma" >> hotstuff.conf; fi
for f in hotstuff-sec*.conf; do sed -i '/^tls-privkey/d; /^tls-cert/d' "$f"; done
mkdir -p attack_client
python3 - "$nodes" <<'PYEOF'
import sys
lines = open('hotstuff.conf').readlines()
head = [line for line in lines if not line.startswith('replica =')]
reps = [line for line in lines if line.startswith('replica =')]
assert len(reps) == int(sys.argv[1]), f'Unexpected replica count: {len(reps)}'
gs = len(reps) // 3
for i in range(3):
    with open(f'attack_client/group{i+1}.conf', 'w') as f:
        f.writelines(head + (reps[i*gs:(i+1)*gs] if i < 2 else reps[i*gs:]))
PYEOF
REMOTE
}

start_all_nodes() {
    local start=0 end count idx pid ok=1 alive
    local -a launch_pids=()
    for idx in 0 1 2 3; do
        count=$((NODES / 4)); ((idx >= NODES % 4)) || count=$((count + 1))
        end=$((start + count - 1))
        ssh -i $SSH_KEY -o ConnectTimeout=5 $USER@${SRV_IPS[$idx]} "
cd $REMOTE_WORK
export LD_LIBRARY_PATH=$REMOTE_LIB
for i in \$(seq $start $end); do
    nohup $PROJ/$REMOTE_DIR/build/examples/$APP_BIN --conf hotstuff-sec\${i}.conf > /tmp/condorcet_${TIMESTAMP}_${ALGO}_${CASE_ID}_r\${i}.log 2>&1 < /dev/null & echo \$! >> /tmp/condorcet_${TIMESTAMP}_${ALGO}.pids
done" &
        launch_pids+=("$!")
        start=$((end + 1))
    done
    for pid in "${launch_pids[@]}"; do
        wait "$pid" || ok=0
    done
    [[ $ok == 1 ]] || { echo "Replica launch failed; refusing measurement" >&2; return 1; }
    echo "  Waiting ${STARTUP_WAIT}s for bootstrap..."
    sleep "$STARTUP_WAIT"
    for idx in 0 1 2 3; do
        count=$((NODES / 4)); ((idx >= NODES % 4)) || count=$((count + 1))
        alive=$(ssh -i "$SSH_KEY" -o ConnectTimeout=8 "$USER@${SRV_IPS[$idx]}" "n=0; while read -r p; do if [ \"\$(readlink /proc/\$p/cwd 2>/dev/null)\" = '$REMOTE_WORK' ] && [ \"\$(readlink /proc/\$p/exe 2>/dev/null)\" = '$PROJ/$REMOTE_DIR/build/examples/$APP_BIN' ]; then n=\$((n+1)); fi; done < /tmp/condorcet_${TIMESTAMP}_${ALGO}.pids; echo \"\$n\"") || return 1
        [[ "$alive" == "$count" ]] || { echo "Replica startup failed on ${SRV_IPS[$idx]}: $alive/$count alive" >&2; return 1; }
    done
}

parse_tps() {
    local log=$1 gamma=$2 label=$3
    python3 - "$log" "$gamma" "$label" "$ALGO" "$DURATION" <<'PYEOF'
import sys, re, datetime
log_file, gamma, label, algo, duration = sys.argv[1:]
pat = re.compile(r'^(\S+ \S+) \[hotstuff info\] (\d+\.\d+)$')
lats = []
for line in open(log_file, errors='ignore'):
    m = pat.match(line.strip())
    if m:
        try:
            ts = datetime.datetime.strptime(m.group(1), '%Y-%m-%d %H:%M:%S.%f')
            lats.append((ts, float(m.group(2))))
        except: pass
if lats:
    lats.sort()
    span = (lats[-1][0] - lats[0][0]).total_seconds()
    total = len(lats)
    tps = total / span if span > 0 else 0
    avg = sum(l[1] for l in lats) / total * 1000
    print(f"{algo},{gamma},{label},{tps:.2f},{avg:.2f},{total},{span:.2f},{total / int(duration):.2f}")
else:
    print(f"{algo},{gamma},{label},,,0,,0.00")
    print("No client acknowledgments; inspect the client log", file=sys.stderr)
PYEOF
}

run_measure_client() {
    local log=$1 remote_log="/tmp/condorcet_${TIMESTAMP}_${ALGO}_${CASE_ID}_client.log"
    local -a client_ssh_opts=(-i "$SSH_KEY" -o ConnectTimeout=10 -o BatchMode=yes)
    if [[ "${REPLICA_SOCKETS:-0}" == 1 ]]; then
        client_ssh_opts+=(-S "/tmp/condorcet-${CLIENT_IP}.sock")
    elif [[ -n "$CLIENT_SOCKET" ]]; then
        client_ssh_opts+=(-S "$CLIENT_SOCKET")
    elif [[ -n "$CLIENT_JUMP" ]]; then
        client_ssh_opts+=(-J "$USER@$CLIENT_JUMP")
    fi
    # The benchmark client prints acknowledgments at shutdown. Save locally on
    # the client first, then transfer and verify, so SSH streaming cannot cut
    # off the output while the client is still flushing it.
    timeout $((DURATION + 150)) ssh "${client_ssh_opts[@]}" "$USER@$CLIENT_IP" \
        "cd '$REMOTE_WORK' || exit 1; export LD_LIBRARY_PATH='$REMOTE_LIB'; start=\$(date +%s%N); timeout -k 90s '${DURATION}s' '$PROJ/$REMOTE_DIR/build/examples/$CLIENT_BIN' --idx 0 --iter -1 --max-async '$MAX_ASYNC' > '$remote_log' 2>&1; status=\$?; end=\$(date +%s%N); printf '%s %s %s\\n' \"\$status\" \"\$start\" \"\$end\" > '$remote_log.meta'; sha256sum '$remote_log' | cut -d ' ' -f 1 > '$remote_log.sha256'" || { echo "Measurement command or SSH failed; remote log: $remote_log" >&2; return 1; }
    ssh "${client_ssh_opts[@]}" "$USER@$CLIENT_IP" "cat '$remote_log'" > "$log" || return 1
    ssh "${client_ssh_opts[@]}" "$USER@$CLIENT_IP" "cat '$remote_log.meta' '$remote_log.sha256'" > "${log%.log}.meta" || return 1
    local expected actual status start end
    read -r status start end < "${log%.log}.meta"
    expected=$(tail -1 "${log%.log}.meta")
    actual=$(sha256sum "$log" | cut -d ' ' -f 1)
    [[ "$expected" == "$actual" ]] || { echo "Client log checksum mismatch: $log" >&2; return 1; }
    [[ "$status" == 124 ]] || { echo "Unexpected client status $status: $log" >&2; return 1; }
    (( end - start >= DURATION * 1000000000 )) || { echo "Client measurement ended before the requested duration: $log" >&2; return 1; }
    printf '%s\n' "$status" > "${log%.log}.exit_status"
}

run_baseline() {
    local gamma=$1 log="$RESULT_DIR/${TIMESTAMP}_${ALGO}_baseline_g${1}.log"
    run_measure_client "$log"
    parse_tps "$log" "$gamma" "baseline" >> "$CSV_FILE"
    echo "  Baseline: $(tail -1 $CSV_FILE)"
}

run_attack() {
    local gamma=$1 cycle=$2
    local tps_log="$RESULT_DIR/${TIMESTAMP}_${ALGO}_attack_g${gamma}_c${cycle}.log"
    # Start throughput client in background
    run_measure_client "$tps_log" &
    local cpid=$!
    sleep 5
    # Run attack
    ssh -i $SSH_KEY -o ConnectTimeout=10 $USER@$CLIENT_IP \
        "cd $REMOTE_WORK && export LD_LIBRARY_PATH='$REMOTE_LIB' MOCK_TIME='$MOCK_TIME' && python3 /tmp/generate_condorcet_attack_remote.py '$cycle' '$REMOTE_WORK' '$PROJ/$REMOTE_DIR/build/examples/$CLIENT_BIN'" 2>&1 | tee "$RESULT_DIR/${TIMESTAMP}_${ALGO}_inject_g${gamma}_c${cycle}.log"
    wait "$cpid" || { echo "Measurement failed: $tps_log" >&2; return 1; }
    parse_tps "$tps_log" "$gamma" "$cycle" >> "$CSV_FILE"
    echo "  Attack c=$cycle: $(tail -1 $CSV_FILE)"
}


# Main
# Preflight before modifying traffic control or starting processes.
for ALGO in "${ALGOS[@]}"; do
    select_protocol "$ALGO"
    ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=8 "$USER@${SRV_IPS[0]}" "test -x '$KEYGEN' && test -x '$TLS_KEYGEN' && test -r '$PROJ/$REMOTE_DIR/scripts/gen_conf.py'" || { echo "Missing remote configuration tools for $ALGO" >&2; exit 1; }
    for ip in "${SRV_IPS[@]}" "$CLIENT_IP"; do
        ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 "$USER@$ip"             "test -x '$PROJ/$REMOTE_DIR/build/examples/$APP_BIN' && test -x '$PROJ/$REMOTE_DIR/build/examples/$CLIENT_BIN'" || { echo "Missing remote binaries or SSH access: $ALGO $ip" >&2; exit 1; }
    done
done
ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 "$USER@$CLIENT_IP"     "test -r '$MOCK_TIME'" || { echo "Missing mock_time.so on client: $MOCK_TIME" >&2; exit 1; }
# Deploy remote attack script
echo "Deploying attack script..."
ssh -i $SSH_KEY -o ConnectTimeout=5 $USER@$CLIENT_IP 'cat > /tmp/generate_condorcet_attack_remote.py << "PYSCRIPT"
#!/usr/bin/env python3
import subprocess, os, sys, time
def run_attack(cycle_len):
    nd = sys.argv[2]
    mt = os.environ.get("MOCK_TIME", "/proj/a2234-PG0/auncel/mock_time.so")
    cb = sys.argv[3]
    cfgs = [os.path.join(nd, f"attack_client/group{i+1}.conf") for i in range(3)]
    gc = os.path.join(nd, "hotstuff.conf")
    bt = 1000; procs = []
    child_log = open(os.path.join(nd, "attack_clients.log"), "ab", buffering=0)
    for c in range(10):
        for g in range(3):
            for tx in [(i + g) % cycle_len for i in range(cycle_len)]:
                env = os.environ.copy()
                env["LD_PRELOAD"] = mt; env["FAKE_TIME"] = str(bt + tx)
                p = subprocess.Popen([cb,"--conf",cfgs[g],"--idx","0","--cid",str(200+tx),"--iter","1","--max-async","1"],env=env,stdout=child_log,stderr=child_log)
                procs.append(p); time.sleep(0.05)
        bt += cycle_len + 5
        env = os.environ.copy(); env["LD_PRELOAD"] = mt; env["FAKE_TIME"] = str(bt)
        p = subprocess.Popen([cb,"--conf",gc,"--idx","0","--cid","100","--iter","27","--max-async","10"],env=env,stdout=child_log,stderr=child_log)
        procs.append(p); bt += 30; time.sleep(1.0)
        print(f"  Injected {c+1}/10 cycles (len={cycle_len})")
    start = time.time()
    for p in procs:
        try: p.communicate(timeout=max(0, 15 - (time.time() - start)))
        except: p.kill()
if __name__ == "__main__":
    run_attack(int(sys.argv[1]) if len(sys.argv) > 1 else 3)
PYSCRIPT'


cleanup() { kill_all_nodes || true; remove_wan_delay || true; }
trap cleanup EXIT
add_wan_delay

for ALGO in "${ALGOS[@]}"; do
select_protocol "$ALGO"
for GAMMA in "${GAMMAS[@]}"; do
    echo ""; echo "====== $ALGO Gamma=$GAMMA ======"
    kill_all_nodes; generate_configs "$GAMMA"; CASE_ID="g${GAMMA}_baseline"; start_all_nodes
    run_baseline $GAMMA
    for CYCLE in "${CYCLES[@]}"; do
        kill_all_nodes; CASE_ID="g${GAMMA}_c${CYCLE}"; start_all_nodes
        run_attack $GAMMA $CYCLE
    done
done
kill_all_nodes
done

echo ""; echo "====== Results ======"; column -s, -t < "$CSV_FILE"
