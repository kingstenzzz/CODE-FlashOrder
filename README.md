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
| `scripts/protocol_local_test.sh` | Nine-replica local run for a selected implementation |
| `scripts/prepare_distributed.sh` | Generate configuration and per-node packages |
| `deploy/ansible/` | Ansible inventory template and package deployment playbook |
| `deploy/remote/` | Generate deployment packages and run remote experiments |

# FlashOrder motivation

FlashOrder implements transaction ordering for blockchain systems. This repository also includes comparison implementations. The instructions below describe installation and a local run, followed by preparation, deployment, and result collection for a multi-machine experiment.

The local workflow starts nine replicas and one SmallBank client as a basic check. The paper evaluates up to 101 replicas and a 21-replica block-size sweep. This repository does not yet provide the code revisions, configurations, raw data, and plotting workflow for every figure, so these instructions alone do not reproduce all paper results.

# FlashOrder installation

## Requirements

The commands below were checked on Ubuntu 22.04.5 LTS with GCC 11.4, CMake,
OpenSSL 3.0.2, and libuv. On Ubuntu, install the build tools and dependencies:

```bash
sudo apt-get update
sudo apt-get install -y git cmake make g++ pkg-config autoconf automake libtool libssl-dev libuv1-dev python3 python3-numpy
```

Local TCP ports 10000–10008 and 20000–20008 must be free. The run creates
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
the documentation and local-test changes described here. The build is in the
source directory because an out-of-source build currently fails to find generated
configuration headers. The explicit targets avoid an unrelated default build
failure: `test_sorting_3way` references `Auncel/include`, while this repository
uses `Auncle/`. OpenSSL 3 deprecation warnings can appear during compilation.

# Reproducing the results

## Local runs

### Run FlashOrder locally

From `CODE-FlashOrder/FlashOrder`:

```bash
bash scripts/local_test.sh /tmp/flashorder-local-test
python3 scripts/thr_hist.py < /tmp/flashorder-local-test/client.log
```

The script uses a block size of 100 and writes generated configuration, test keys, nine replica logs, and a
client log to the selected output directory. Use a new or empty output directory:
it overwrites files with the same names there. It starts nine replicas, waits
8 seconds, runs the client for up to 20 seconds, and stops the processes it
started. On success it prints a completion summary and the log directory. If the script
exits with an error, inspect `replica0.log` through `replica8.log` and
`client.log` in that directory. Ports already in use can prevent startup.

`thr_hist.py` prints counts in one-second intervals and two mean latencies in
milliseconds: first for all observations, then after its IQR-based outlier removal. These values are local
local-test observations, not the paper's reported results.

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
bash scripts/protocol_local_test.sh libhotstuff /tmp/flashorder-libhotstuff
bash scripts/protocol_local_test.sh themis /tmp/flashorder-themis
bash scripts/protocol_local_test.sh rashnu /tmp/flashorder-rashnu
bash scripts/protocol_local_test.sh FairDAG /tmp/flashorder-fairdag
bash scripts/protocol_local_test.sh Auncle /tmp/flashorder-auncle
bash scripts/protocol_local_test.sh DoD /tmp/flashorder-dod
```

The script also accepts `FlashOrder` after building it as described above. It
uses the configuration generator in `DoD/scripts/gen_conf.py`, including for
Rashnu and FairDAG, whose original generator is missing or an invalid link in
this checkout. The local-test configuration uses nine local replicas, a round-robin
pacemaker, a block size of 100, and a client with at most 1000 requests in
flight. DoD's local test disables TLS on the replica transport. These
are local checks, not matched paper experiments. For each command use a fresh
output directory; generated configuration and logs with matching names are
overwritten. See the local-run section above for runtime, success checks, logs,
port requirements, and analysis. The same `FlashOrder/scripts/thr_hist.py` can
analyze the resulting client logs.

### Example local results

The following are single runs on one Linux machine with nine local replicas,
block size 100, one client, `--max-async 1000`, and a 20-second client window.
TPS is the completed-record count divided by 20 seconds; latency is the mean
of completed requests. No separate warm-up was used. These are local checks,
not paper results or statistically validated comparisons.

The analysis script outputs one-second completion counts and two mean latencies: all records, then after IQR-based outlier removal. The final interval may be partial.

**FlashOrder**

```text
[27300, 29710, 27590, 24200, 27679, 22021, 25046, 28287, 27367, 26311, 27783, 28006, 27700, 31000, 30100, 30211, 29289, 28900, 27749, 27851]
lat = 36.014ms
lat = 35.240ms
```

**HotStuff**

```text
[32396, 30058, 28721, 28079, 29700, 32051, 31349, 31400, 32358, 29542, 28000, 25238, 26162, 23997, 26003, 27775, 29725, 28500, 26182, 25318]
lat = 29.743ms
lat = 29.252ms
```

These runs used repository commit `8e4c71cdc655739fd144e49199026a22506dca88`
with local test-script changes.

## Remote experiments using the Order-Fairness steps

This workflow follows the structure of Order-Fairness's `Rashnu/scripts/deploy/` using this repository's FlashOrder and HotStuff source code. The deployment files are ordinary files, not Git submodules. Before redistributing MiniRun, see `scripts/deploy/UPSTREAM.md`.

### Step 1 - Environment and Dependencies

#### Local Environment

Complete these steps on the control computer:

- Install [Ansible](https://docs.ansible.com/ansible/latest/installation_guide/intro_installation.html), the `ansible.posix` collection, rsync, Python 3 and NumPy. For example, after installing Ansible, run `ansible-galaxy collection install ansible.posix`. The Ubuntu dependencies above include NumPy.
- Configure SSH access and verify the host keys for all machines. If needed, create the SSH directory with `mkdir -p ~/.ssh && chmod 700 ~/.ssh`. Use an existing authorized private key, or create and authorize a new one.
- Clone this repository and build the selected protocol's key generators, following the build instructions above. FlashOrder uses `FlashOrder/flashorder-P-keygen` and `FlashOrder/flashorder-P-tls-keygen`; HotStuff uses `libhotstuff/libhotstuff-keygen` and `libhotstuff/libhotstuff-tls-keygen`.
- From the repository root, set the configuration and enter the deployment directory:

```bash
export PROJECT_ROOT="$PWD"
export PROTOCOL=FlashOrder             # or libhotstuff
export DEPLOY_SSH_USER=YOUR_USER
export DEPLOY_SSH_KEY=/absolute/path/to/private_key
export DEPLOY_REMOTE_BASE=/absolute/path/to/new/experiment
cd scripts/deploy
```

The remote base must be a dedicated absolute path. Setup refuses to replace an existing protocol source directory. Keep these variables set for every command in the same run.

#### Remote Environment

The nine-replica check used CloudLab machines with Ubuntu 22.04. Each host needs Python 3, C++ build tools, CMake, OpenSSL, libuv and their development dependencies, plus SSH access from the control computer. The Ubuntu dependency command in the installation section is a starting point.

Configure the experiment network so replicas can reach one another on the generated peer ports (starting at TCP 10000), and the client can reach all replica client ports (starting at TCP 20000). Allow SSH from the control computer. Use the actual generated ports, especially when multiple replicas share one machine; make firewall changes appropriate to your environment without interrupting SSH access.

### Step 2 - Generate the Deployment Setup

1. Create and edit `replicas.txt` and `clients.txt` from the examples:

   ```bash
   cp replicas.example.txt replicas.txt
   cp clients.example.txt clients.txt
   ```

   Remove the example comments. Each replica line contains `SSH_HOST LAN_IP`; each client line contains one SSH host. Repeat a host to place multiple processes on the same machine, although sharing replica machines affects performance.
2. If needed, adjust workload and protocol settings in `gen_all.sh`; the default profile is described in the node-scaling section below. SSH user, private key and paths are supplied by the environment variables above and read by `group_vars/all.yml`.
3. Generate `nodes.ini` and `hotstuff.gen.*.conf`, then copy the selected source and build the replica and client on all remote hosts:

   ```bash
   ./gen_all.sh
   ./run.sh setup
   ```

Generated configuration contains test private keys. Keep the deployment directory and run copies on storage accessible only to the experiment owner.

### Step 3 - Run the Experiment

Optionally adjust `hotstuff.gen.conf` and `group_vars/clients.yml` before starting. With nine replica lines and one client line, the following follows the tested sequence:

```bash
./run.sh new myrun1
# Wait 60 seconds for the replicas to settle.
./run.sh check myrun1
./run_cli.sh new myrun1_cli
# Wait up to 60 seconds, or until the submitted requests complete.
./run_cli.sh stop myrun1_cli
./run_cli.sh fetch myrun1_cli
./run.sh fetch myrun1
./run.sh stop myrun1
cat myrun1_cli/remote/*/log/stderr | python3 "$PROJECT_ROOT/FlashOrder/scripts/thr_hist.py"
```

Run the protocols sequentially. For HotStuff, set `PROTOCOL=libhotstuff`, regenerate the configuration and run setup for that protocol, then use new run names. Never run experiments using the same ports at the same time.

### Other Notes

- Each `new` command creates a local run directory containing its state and, after fetching, its logs. Use a new run name for each experiment and preserve the output.
- `./run.sh check myrun1` checks the recorded replica processes. Stop the client and replicas before starting another run; the script does not detect all other runs using the same ports.
- If a launch or stop fails, inspect the output and `state.json`, retry stopping recorded processes, and verify every affected host. A connection failure can leave a process running without a recorded PID. `reset` can remove the run's remote configuration and logs; collect any needed results before using it.
- This adaptation changes paths, configuration generation, remote build targets, Ansible compatibility and process cleanup. It is not a claim that the two repositories' protocol implementations or historical results are identical.

## Node scaling: FlashOrder and HotStuff

The node-scaling script is included in this repository at `deploy/remote/remote-test.sh` and uses this repository's `FlashOrder/` and `libhotstuff/` source trees. Behavioral equivalence with historical experiment implementations has not been established.

From the repository root, build FlashOrder and libhotstuff as described above. Install Ansible and NumPy, then prepare copies of `deploy/remote/replicas.example.txt`, `clients.example.txt`, and `settings.example.json` (the fields and host requirements are explained below). The replica file has one `SSH_HOST LAN_IP` pair per replica, in order; the client file has one SSH host. Set the SSH user, absolute private-key path, and a dedicated absolute `remote_run_dir` in the JSON. The key must already be authorized on every machine. Check SSH host keys and network reachability before running. Use machines with compatible shared libraries; the deployment checks them with `ldd`.

```bash
# Use your own edited input files and an output path that does not yet exist.
bash deploy/remote/remote-test.sh \
  /path/to/replicas.txt /path/to/clients.txt /path/to/settings.json \
  "21" /path/to/new-node-scaling-results 200 1.0 100000 0.9 0.5
# After the output directory: block size, fairness, accounts, modifying probability, Zipf skew.
# These numbers can be omitted from right to left; defaults are 200, 1.0, 100000, 0.9, 0.5.
# Multiple sizes can be specified as "9 13 21" (provide at least 21 replica rows).
```

For example, `"21" /path/to/another-new-output 100 0.8 10000 0.5 0.9` uses 21 replicas, block size 100, FlashOrder fairness 0.8, 10000 accounts, 50% modifying transactions and Zipf skew 0.9. Block size must be a positive integer, fairness in `(0.5, 1]`, accounts an integer of at least 10, modifying-transaction probability in `[0, 1]`, and Zipf skew in `(0, 1)`. The workload is SmallBank; these parameters adjust its distribution rather than select a different workload.

Fairness is written to the FlashOrder replica and client configurations; HotStuff does not use it. Changing fairness also changes the FlashOrder client's reply threshold, so record it when comparing results. Script arguments override block size, fairness, and SmallBank parameters in the JSON; omitted arguments use script defaults. The script deploys existing binaries and does not change compile-time benchmark or logging options.

Each size uses the first N replica rows, with one client, and runs FlashOrder then libhotstuff. The remaining profile sets workers 8/8/4, burst limits 1000, round-robin pacemaker, timeouts 10/60, 1000 in-flight requests, at most 200000 requests, client index 1 and client ID 0. Replica TLS is disabled as in the reference configuration. Replicas settle for 60 seconds and the client is stopped after at most 60 seconds. This is a bounded request experiment, not a guaranteed 30-second steady-state window; `DURATION=30` in the reference script is not used to stop its client.

Each protocol/size directory retains its generated configuration, inventory, local deployment package, `results/run-*/` logs and `node_scaling_summary.csv`. Test keys are included: keep the output on a filesystem that enforces private permissions. Some mounted filesystems ignore mode 0700; verify access before storing the output there. `tps_real` and `tps_span` are both completed records divided by the time between the first and last completion; `tps_burst` averages the one-second completion bins, including the last partial bin. `lat_avg_ms` uses the original IQR-filtered mean; `lat_p95_ms` uses all completion latencies. An order time of zero can mean no matching instrumentation, not necessarily zero work. One run is only a smoke test; repeat independently for performance conclusions.

Adaptations: binaries are built on the control host and copied to each host instead of building remotely; processes and logs are isolated by run instead of using global `killall` and deleting existing logs. The client is bounded by a process timeout and logs are fetched after stopping replicas. These differences, build flags, TLS configuration, source revisions and host placement should be recorded when comparing to historical experiments.

## Condorcet workload test guide

The Condorcet workload script is [`deploy/remote/run_condorcet_wan.sh`](deploy/remote/run_condorcet_wan.sh). It uses existing remote FlashOrder, Themis, and Rashnu builds; it does not build or deploy this repository's implementations. Equivalence with this repository's implementations has not been established.

Prepare four replica hosts and a separate client host with SSH access, the required remote builds and configuration tools, and the attack script's `mock_time.so` dependency. Configure the SSH user, key, remote project and library paths, and network interface for the deployment. The script temporarily applies network delay to replica interfaces and requires passwordless `sudo` for `tc`; check the existing network configuration before running.

From the repository root, replace the placeholders with your authorized hosts and settings:

```bash
SERVER_IPS="<replica1> <replica2> <replica3> <replica4>" \
REPLICA_IPS="<lan1> <lan2> <lan3> <lan4>" CLIENT_IP="<client>" \
SSH_USER="<user>" SSH_KEY="<absolute-key-path>" PROJ="<remote-project-path>" \
REMOTE_LIB="<remote-library-path>" MOCK_TIME="<remote-mock-time-so>" \
NET_IFACE="<replica-lan-interface>" NODES=21 \
ALGORITHMS="flashorder themis rashnu" GAMMAS_OVERRIDE="0.6 1.0" \
CYCLES_OVERRIDE="3 10 20" bash deploy/remote/run_condorcet_wan.sh
```

Set the protocol remote-directory overrides if the defaults do not match the deployment. Remote builds must have the directory layout and executable names expected by the script; the build instructions above do not by themselves supply those remote artifacts. The script runs a baseline and the selected attack configurations and automatically creates `r1-result/` for client logs and CSV files; no advance directory setup is needed. It cleans up the processes and network delay it started. If interrupted or a host becomes unreachable, verify cleanup on each host. Its fixed-window TPS and confirmed-request latency are not attack-only steady-state metrics; replica receive-order traces are needed to verify the intended cycle.

# Other notes and reproduction scope

To reproduce the paper's evaluation, the artifact needs, for each figure and
table: the matching implementation and revision, system and workload parameters,
exact commands and machine/network setup, raw inputs and outputs, and the
analysis and plotting steps. Any historical or simulation results also need
their matching scripts and data. Until those are supplied and independently run,
the repository should not be described as fully reproducing the paper.
