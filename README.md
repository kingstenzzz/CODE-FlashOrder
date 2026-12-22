# FlashOrder artifact

This repository contains FlashOrder and several related implementations:
`FlashOrder/`, `libhotstuff/`, `themis/`, `rashnu/`, `FairDAG/`, `Auncle/`,
and `DoD/`. The instructions below build and run each implementation on one Linux machine. The `DoD/` implementation is a HotStuff-based
comparison, with the limitations described in [DoD/README.md](DoD/README.md).

## Repository layout

| Path | Contents |
| --- | --- |
| `FlashOrder/` | FlashOrder implementation and local run script |
| `libhotstuff/`, `themis/`, `rashnu/` | HotStuff, Themis, and Rashnu implementations |
| `FairDAG/`, `Auncle/`, `DoD/` | Additional comparison implementations; see each directory for its scope |
| `scripts/protocol_smoke.sh` | Four-replica local run for a selected implementation |
| `scripts/prepare_distributed.sh` | Generate configuration and packages for manual multi-machine deployment |

# FlashOrder motivation

FlashOrder implements transaction ordering for blockchain systems. This repository also includes comparison implementations. The instructions below describe installation and a local run, followed by preparation, deployment, and result collection for a multi-machine experiment.

The local workflow starts four replicas and one SmallBank client as a basic check. The paper evaluates up to 101 replicas and a 21-replica block-size sweep. This repository does not yet provide the code revisions, configurations, raw data, and plotting workflow for every figure, so these instructions alone do not reproduce all paper results.

# FlashOrder installation

## Requirements

The commands below were checked on Ubuntu 22.04.5 LTS with GCC 11.4, CMake,
OpenSSL 3.0.2, and libuv. On Ubuntu, install the build tools and dependencies:

```bash
sudo apt-get update
sudo apt-get install -y git cmake make g++ pkg-config autoconf automake libtool libssl-dev libuv1-dev python3 python3-numpy
```

Local TCP ports 10000–10003 and 20000–20003 must be free. The run creates
private test keys; use them only for this local test.

## Get and build the code

```bash
git clone https://github.com/kingstenzzz/CODE-FlashOrder.git
cd CODE-FlashOrder/FlashOrder
chmod +x secp256k1/autogen.sh
cmake -S . -B . -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED=ON -DHOTSTUFF_PROTO_LOG=ON
cmake --build . --target flashorder-P-app flashorder-P-client flashorder-P-keygen flashorder-P-tls-keygen -j 4
```

The FlashOrder checkout tested was commit `7c71b7494d78773afbd6a705fc961762c1b0b2c6` plus
the documentation and smoke-test changes described here. The build is in the
source directory because an out-of-source build currently fails to find generated
configuration headers. The explicit targets avoid an unrelated default build
failure: `test_sorting_3way` references `Auncel/include`, while this repository
uses `Auncle/`. OpenSSL 3 deprecation warnings can appear during compilation.

# Reproducing the results

## Local runs

### Run FlashOrder locally

From `CODE-FlashOrder/FlashOrder`:

```bash
bash scripts/local_smoke.sh /tmp/flashorder-smoke
python3 scripts/thr_hist.py < /tmp/flashorder-smoke/client.log
```

The script writes generated configuration, test keys, four replica logs, and a
client log to the selected output directory. Use a new or empty output directory:
it overwrites files with the same names there. It starts four replicas, waits
8 seconds, runs the client for up to 20 seconds, and stops the processes it
started. On success it prints a completion summary and the log directory. If the script
exits with an error, inspect `replica0.log` through `replica3.log` and
`client.log` in that directory. Ports already in use can prevent startup.

`thr_hist.py` prints counts in one-second intervals and two mean latencies in
milliseconds: first for all observations, then after its IQR-based outlier removal. These values are local
smoke-test observations, not the paper's reported results.

### Install and run other implementations

The following commands are run from the repository root. They build only the
programs needed for each local run. The builds write generated files and binaries
inside the source trees; some paths are tracked in this checkout, so `git status`
may show changes after building. Each local run uses the same ports, so run the
protocols one at a time.

```bash
for spec in 'libhotstuff libhotstuff libhotstuff' 'themis themis themis' \
            'rashnu hotstuff hotstuff' 'FairDAG fairdag-rl fairdag-rl' \
            'Auncle auncel libhotstuff' 'DoD dod-hs dod-hs'; do
    set -- $spec
    dir=$1; executable=$2; key=$3
    chmod +x "$dir/secp256k1/autogen.sh"
    cmake -S "$dir" -B "$dir" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED=ON -DHOTSTUFF_PROTO_LOG=ON || break
    cmake --build "$dir" --target "$executable-app" "$executable-client" "$key-keygen" "$key-tls-keygen" -j 4 || break
done
```

Run any one of the implementations using its directory name:

```bash
bash scripts/protocol_smoke.sh libhotstuff /tmp/flashorder-libhotstuff
bash scripts/protocol_smoke.sh themis /tmp/flashorder-themis
bash scripts/protocol_smoke.sh rashnu /tmp/flashorder-rashnu
bash scripts/protocol_smoke.sh FairDAG /tmp/flashorder-fairdag
bash scripts/protocol_smoke.sh Auncle /tmp/flashorder-auncle
bash scripts/protocol_smoke.sh DoD /tmp/flashorder-dod
```

The script also accepts `FlashOrder` after building it as described above. It
uses the configuration generator in `DoD/scripts/gen_conf.py`, including for
Rashnu and FairDAG, whose original generator is missing or an invalid link in
this checkout. The smoke configuration uses four local replicas, a round-robin
pacemaker, a block size of 10 (100 for DoD), and a client with at most 120
requests in flight. DoD's smoke run disables TLS on the replica transport. These
are local checks, not matched paper experiments. For each command use a fresh
output directory; generated configuration and logs with matching names are
overwritten. See the local-run section above for runtime, success checks, logs,
port requirements, and analysis. The same `FlashOrder/scripts/thr_hist.py` can
analyze the resulting client logs.

## Remote multi-machine runs

The remote experiment environment uses CloudLab nodes running Ubuntu 22.04. First allocate the machines and configure their experiment network in CloudLab; then prepare the login addresses and experiment-network addresses reachable by the nodes.

The following is this repository’s manual multi-machine workflow. It prepares configuration and programs and explains how to run an experiment; its defaults do not automatically match the paper figures.

### Step 1: Environment and dependencies

#### Local and remote environment

The following manual workflow uses this repository's scripts to generate
configuration and prepare replica and client packages. Transfer the packages
to the hosts, start the processes, and collect the client logs. It does not
automatically connect to remote hosts. The workflow was run once on CloudLab with Ubuntu 22.04, FlashOrder, 21
replicas, and block size 100. With one client, `--max-async 120`, and a
20-second limit, the run completed 100 transactions with mean latency of
about 8061.5 ms; it does not reproduce a paper performance result. The
same settings also completed transactions once for HotStuff, Themis, FairDAG,
Auncel, and this repository’s DoD implementation. Rashnu completed no
transactions within 20 seconds and has not passed this check. These single
runs do not establish paper performance.

Build the selected implementation first, as described above. The remote hosts
must have a compatible Linux architecture, shared libraries, and network access.
Replica hosts must accept connections on the generated peer and client ports
(defaults start at 10000 and 20000); the client host must reach every replica's
client port. See `nodes.txt` and `hotstuff.conf` in the generated `config/`
directory for the exact addresses and ports.

On the machine where you built the program, create a text file with one
replica-reachable IP address per line, without blank lines. The line order is
the replica index; for example, line 1 is replica 0. Use actual addresses
reachable from the replicas and client; do not use `127.0.0.1` for separate
machines. When public addresses are used for SSH and private addresses for
experiment traffic, put the reachable private addresses in this file; use
the public addresses separately when transferring files or connecting over SSH. A four-replica file is the smallest supported example.

For example, to place 21 replicas on four hosts, create an address file with
six lines for the first host and five lines for each remaining host. Substitute
the experiment-network IPs reachable from all replicas and the client:

```bash
python3 - > /tmp/replica-ips.txt <<'PYIPS'
hosts = ["10.0.0.1", "10.0.0.2", "10.0.0.3", "10.0.0.4"]  # replace
for host, count in zip(hosts, [6, 5, 5, 5]):
    for _ in range(count):
        print(host)
PYIPS
```

Repeated IPs place multiple replica processes on the same host; the generator
assigns ports by replica index. A separate machine can run the client. These
addresses are examples, not active CloudLab addresses.

### Step 2: Generate the deployment configuration

From the repository root, choose a **new** output directory and run:

```bash
# The IP file is the one created above; 100 is the block size.
bash scripts/prepare_distributed.sh FlashOrder /tmp/replica-ips.txt /tmp/flashorder-distributed 100
```

The first argument may also be `libhotstuff`, `themis`, `rashnu`, `FairDAG`,
`Auncle`, or `DoD`. The output contains `replica-0/`, `replica-1/`, and so on,
a `client/` directory, and the generated configuration under `config/`.
Each replica directory contains its own private test key; the `config/`
directory contains **all** replica keys. Protect the output directory and
transfer each replica directory only to its assigned machine. Transfer `client/`
to the client machine. The generated executable uses shared libraries from the
build environment, which must also be available on the destination.

### Step 3: Run the experiment

On each replica machine, enter its copied directory and start the corresponding
index. For replica 0, for example:

```bash
cd /path/to/replica-0
./replica --conf hotstuff-sec0.conf > replica.log 2>&1 &
echo $! > replica.pid
```

Repeat with the matching index and configuration on each other replica. For
DoD, append `--notls` to the replica command, matching its local smoke run.
After the replicas have started, run the client on the client machine:

```bash
cd /path/to/client
timeout --signal=INT --kill-after=5s 20s ./client --idx 0 --iter -1 --max-async 120 > client.log 2>&1
```

A `timeout` exit status of 124 is expected when the 20-second limit expires.

### Collect results and stop processes

Copy `client.log` back to the build machine and run:

```bash
python3 FlashOrder/scripts/thr_hist.py < /path/to/client.log
```

The output reports per-second counts and mean latency, including an estimate
after IQR-based outlier removal. Inspect the client and replica logs for errors.
On each replica, stop the process started above from its own directory:

```bash
kill "$(cat replica.pid)"
```

After stopping, confirm that the processes started for this run have exited
and their ports are free. During testing, some processes did not respond to
the stop signal and caused port conflicts in a subsequent run. After verifying
their identity, force-stop only the remaining processes from that run.

This is a basic deployment procedure; its defaults are not the paper's complete
experimental configuration. Save the code revision, host specifications, IP and
port mapping, parameters, and raw logs for every experiment.

### Block-size and replica-count sweeps

These commands prepare independent **manual deployment packages**; they do not run the scan or connect to CloudLab. Run one case at a time using Step 3 and the cleanup procedure above. Use a separate empty output path for every repetition. Select another implementation by replacing `FlashOrder` with a supported directory name, after building it.

For each case, transfer its `replica-*` directories to the hosts in the order specified by its IP file, transfer `client/` to the client host, start all replicas, wait at least 30 seconds, and check their logs and processes. Run the client for 30 seconds with `--iter -1` and `--max-async` set to five times the block size (for example, 1000 when block size is 200). Use the client command above with `20s` replaced by `30s` and `120` replaced by the case's maximum; collect logs and stop the processes before starting the next case. For DoD, use the replica option described above.

#### Block size

The following prepares 21 replicas for each of 10 LAN cases: block sizes 100, 200, 400, 600, and 800, under normal (write probability 0.9, skew 0.5) and heavy (0.95, 0.99) SmallBank loads. Set the 21-address file as described above first.

```bash
# Run from the repository root after building the chosen implementation.
# /tmp/replica-ips.txt must contain exactly 21 replica addresses.
mkdir /tmp/flashorder-block-sweep
for load in normal heavy; do
    if [ "$load" = normal ]; then prob=0.9; skew=0.5; else prob=0.95; skew=0.99; fi
    for block in 100 200 400 600 800; do
        env SB_USERS=100000 SB_PROB="$prob" SB_SKEW="$skew" \
            NWORKER=8 REPNWORKER=8 CLINWORKER=8 \
            bash scripts/prepare_distributed.sh FlashOrder /tmp/replica-ips.txt \
            "/tmp/flashorder-block-sweep/${load}-b${block}" "$block" || break 2
    done
done
```

#### Replica count

The following prepares block size 200 under heavy load for 9, 13, 21, 41, 61, 81, and 101 replicas. The example spreads replicas across four physical hosts and uses a separate client machine. Large configurations need sufficient CPU, memory, network capacity, and free ports; select physical hosts appropriate for the experiment.

```bash
# Replace these addresses with the replica hosts' experiment-network IPs.
mkdir /tmp/flashorder-node-sweep
for n in 9 13 21 41 61 81 101; do
    python3 - "$n" > "/tmp/flashorder-node-sweep/ips-${n}.txt" <<'PYIPS'
import sys
hosts = ["10.0.0.1", "10.0.0.2", "10.0.0.3", "10.0.0.4"]
n = int(sys.argv[1])
base, extra = divmod(n, len(hosts))
for i, host in enumerate(hosts):
    for _ in range(base + (i < extra)):
        print(host)
PYIPS
    env SB_USERS=100000 SB_PROB=0.95 SB_SKEW=0.99 \
        NWORKER=8 REPNWORKER=8 CLINWORKER=8 \
        bash scripts/prepare_distributed.sh FlashOrder \
        "/tmp/flashorder-node-sweep/ips-${n}.txt" \
        "/tmp/flashorder-node-sweep/n${n}" 200 || break
done
```

#### Result collection and limits

For a run that actually lasted the full 30 seconds, calculate completed transactions divided by 30 for the window-average TPS. Check the client exit status, timing and logs before using that denominator. The following also reports the span between the first and last recognized completion records; compare it with the 30-second window to detect possible early stalls. `thr_hist.py` reports per-second counts and average latency for completed transactions, including an IQR-filtered average.

```bash
# CLIENT_LOG is the collected client log for one completed 30-second run.
python3 FlashOrder/scripts/thr_hist.py < "$CLIENT_LOG"
python3 - "$CLIENT_LOG" <<'PYRESULT'
import datetime, re, sys
pattern = re.compile(r'^(\S+ \S+) \[hotstuff info\] (\d+\.\d+)\s*$')
times = []
with open(sys.argv[1], errors="replace") as f:
    for line in f:
        match = pattern.match(line)
        if match:
            times.append(datetime.datetime.strptime(match.group(1), "%Y-%m-%d %H:%M:%S.%f"))
span = (times[-1] - times[0]).total_seconds() if len(times) > 1 else 0
print(f"completed={len(times)}, completed_per_30s={len(times)/30:.2f}, completion_span_s={span:.3f}")
PYRESULT
```

Keep `run-info.txt`, the public configuration, the client and replica logs, the code revision, machine details, timing, and any network settings for each case. Generated replica keys are private. Repeat each case and report variability. A short completion span or zero completions requires investigation; do not present the active-period rate as sustained TPS. The 30-second window includes startup effects and has no separate warm-up. These examples do not configure WAN delay, fairness or protocol-specific timeouts and do not by themselves reproduce a paper figure. In prior CloudLab runs Rashnu stopped producing completions in several 100,000-account cases; a generated package is not evidence of a successful run. The repository's DoD is a HotStuff-based comparison, not the official Rust DoD implementation.

# Other notes and reproduction scope

To reproduce the paper's evaluation, the artifact needs, for each figure and
table: the matching implementation and revision, system and workload parameters,
exact commands and machine/network setup, raw inputs and outputs, and the
analysis and plotting steps. Any historical or simulation results also need
their matching scripts and data. Until those are supplied and independently run,
the repository should not be described as fully reproducing the paper.
