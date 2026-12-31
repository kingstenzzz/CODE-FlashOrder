# FlashOrder artifact

This repository contains FlashOrder and comparison implementations: `libhotstuff/`, `themis/`, `rashnu/`, `FairDAG/`, `Auncle/`, and `DoD/`.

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

FlashOrder is a fair transaction ordering system for blockchains.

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

# Reproducing the results

## Local runs

### Run FlashOrder locally

From `CODE-FlashOrder/FlashOrder`:

```bash
bash scripts/local_test.sh /tmp/flashorder-local-test
python3 scripts/thr_hist.py < /tmp/flashorder-local-test/client.log
```

The script runs nine replicas with block size 100 and a client for up to 20 seconds. Use a new or empty output directory; matching files are overwritten. It writes configuration, test keys, and logs. On failure, inspect `replica0.log`–`replica8.log` and `client.log`. `thr_hist.py` reports per-second completions and mean latency before and after IQR filtering. These are local test observations.

### Install and run other implementations

From the repository root, build the programs needed for local runs. Builds write into the source trees and may change tracked files.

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

The script also accepts `FlashOrder` after building it above. It uses `DoD/scripts/gen_conf.py`, nine replicas, a round-robin pacemaker, block size 100, and at most 1000 in-flight requests. DoD disables replica transport TLS. Use a fresh output directory; `FlashOrder/scripts/thr_hist.py` analyzes client logs.

### Example local results

Single local runs: nine replicas, block size 100, one client, `--max-async 1000`, and 20 seconds, without a separate warm-up. Counts are per second; the two latencies are means before and after IQR filtering.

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

## remote-test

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

The nine-replica check used Ubuntu 22.04 on CloudLab. Each host needs the build dependencies above and SSH access. Allow the generated replica ports (starting at TCP 10000) and client ports (starting at TCP 20000).

### Step 2 - Generate the Deployment Setup

1. Create and edit `replicas.txt` and `clients.txt` from the examples:

   ```bash
   cp replicas.example.txt replicas.txt
   cp clients.example.txt clients.txt
   ```

   Remove the example comments. Each replica line contains `SSH_HOST LAN_IP`; each client line contains one SSH host. Repeat a host to place multiple processes on the same machine, although sharing replica machines affects performance.
2. If needed, adjust workload and protocol settings in `gen_all.sh`; the default profile is described in the performance-testing section below. SSH user, private key and paths are supplied by the environment variables above and read by `group_vars/all.yml`.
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

Run the protocols sequentially. For HotStuff, set `PROTOCOL=libhotstuff`, regenerate the configuration and run setup for that protocol, then use new run names.

### Other Notes

- Each `new` command creates a local run directory containing its state and, after fetching, its logs. Use a new run name for each experiment and preserve the output.
- `./run.sh check myrun1` checks the recorded replica processes. Stop the client and replicas before starting another run; the script does not detect all other runs using the same ports.
- If a launch or stop fails, inspect the output and `state.json`, retry stopping recorded processes, and verify every affected host. A connection failure can leave a process running without a recorded PID. `reset` can remove the run's remote configuration and logs; collect any needed results before using it.

## Performance testing: node count, block size, fairness, and workload

`deploy/remote/remote-test.sh` runs remote performance tests with configurable node count, block size, fairness, and SmallBank workload parameters.

Install Ansible and NumPy, then prepare copies of `deploy/remote/replicas.example.txt`, `clients.example.txt`, and `settings.example.json` (the fields and host requirements are explained below). The replica file has one `SSH_HOST LAN_IP` pair per replica, in order; the client file has one SSH host. Set the SSH user, absolute private-key path, and a dedicated absolute `remote_run_dir` in the JSON.

```bash
# Use your own edited input files and an output path that does not yet exist.
bash deploy/remote/remote-test.sh \
  /path/to/replicas.txt /path/to/clients.txt /path/to/settings.json \
  "21" /path/to/new-node-scaling-results 200 1.0 100000 0.9 0.5
# After the output directory: block size, fairness, accounts, modifying probability, Zipf skew.
# These numbers can be omitted from right to left; defaults are 200, 1.0, 100000, 0.9, 0.5.
# Multiple sizes can be specified as "9 13 21".
```

For example, `"21" /path/to/another-new-output 100 0.8 10000 0.5 0.9` uses 21 replicas, block size 100, FlashOrder fairness 0.8, 10000 accounts, 50% modifying transactions and Zipf skew 0.9. Block size must be a positive integer, fairness in `(0.5, 1]`, accounts an integer of at least 10, modifying-transaction probability in `[0, 1]`, and Zipf skew in `(0, 1)`. The workload is SmallBank.

Each protocol/size directory contains configuration, inventory, deployment package, `results/run-*/` logs, and `node_scaling_summary.csv`. Store the included test keys privately.

## Condorcet workload test

The Condorcet workload script is [`deploy/remote/run_condorcet_wan.sh`](deploy/remote/run_condorcet_wan.sh). It uses existing remote FlashOrder, Themis, and Rashnu builds; it does not build or deploy this repository's implementations.

Prepare several replica hosts and a separate client host with SSH access, the required remote builds and configuration tools, and the attack script's `mock_time.so` dependency. Configure the SSH user, key, remote project and library paths, and network interface for the deployment. The script temporarily applies network delay to replica interfaces and requires passwordless `sudo` for `tc`; check the existing network configuration before running.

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

Set remote-directory overrides if needed. The remote build must match the script's expected paths and executable names. Results are written to `r1-result/`.
