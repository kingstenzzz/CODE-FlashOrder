# FlashOrder experiment code

This repository provides FlashOrder and related comparison implementations, along with scripts for local runs, remote deployment, and experiments.

Local tests check whether the programs run. Remote tests include manual deployment, node scaling, and Condorcet workloads. Their configuration and execution steps are described below.

## Repository layout

| Path | Contents |
| --- | --- |
| `FlashOrder/` | FlashOrder implementation and local run script |
| `libhotstuff/`, `themis/`, `rashnu/` | HotStuff, Themis, and Rashnu implementations |
| `FairDAG/`, `Auncle/`, `DoD/` | Additional comparison implementations; see each directory for its scope |
| `scripts/protocol_local_test.sh` | Nine-replica local run for a selected implementation |
| `scripts/prepare_distributed.sh` | Generate configuration and per-node packages |
| `deploy/ansible/` | Ansible inventory template and package deployment playbook |
| `deploy/remote/` | Node-scaling and Condorcet workload test scripts |

## Environment setup

The commands below were checked on Ubuntu 22.04.5 LTS with GCC 11.4, CMake,
OpenSSL 3.0.2, and libuv. On Ubuntu, install the build tools and dependencies:

```bash
sudo apt-get update
sudo apt-get install -y git cmake make g++ pkg-config autoconf automake libtool libssl-dev libuv1-dev python3 python3-numpy
```

Local TCP ports 10000–10008 and 20000–20008 must be free. The run creates
private test keys; use them only for this local test.

## Get the code and build FlashOrder

```bash
git clone https://github.com/kingstenzzz/CODE-FlashOrder.git
cd CODE-FlashOrder/FlashOrder
chmod +x secp256k1/autogen.sh
cmake -S . -B . -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED=ON -DHOTSTUFF_PROTO_LOG=ON
cmake --build . --target flashorder-P-app flashorder-P-client flashorder-P-keygen flashorder-P-tls-keygen -j 4
cd ..
```

## Local tests

### Run FlashOrder

From the repository root:

```bash
bash FlashOrder/scripts/local_test.sh /tmp/flashorder-local-test
python3 FlashOrder/scripts/thr_hist.py < /tmp/flashorder-local-test/client.log
```

The script uses a block size of 100 and at most 1000 in-flight requests. It starts nine replicas, waits 8 seconds, and runs the client for up to 20 seconds. Use a new or empty output directory; files with the same names are overwritten. The directory contains generated configuration, test keys, `replica0.log` through `replica8.log`, and the client log.

`thr_hist.py` prints per-second counts and two mean latencies in milliseconds: the mean of all observations and the mean after IQR-based outlier removal. These are local test results, not values reported in the paper.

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

## Manual remote deployment and testing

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
2. If needed, adjust workload and protocol settings in `gen_all.sh`; see the script for this manual deployment workflow’s defaults. SSH user, private key and paths are supplied by the environment variables above and read by `group_vars/all.yml`.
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

## Performance testing

Run the following command from the repository root. `deploy/remote/remote-test.sh` uses this repository's binaries to test remote node scaling, block sizes, fairness parameters, and workloads. First build the protocols to be tested as described above, and install Ansible, the `ansible.posix` collection, and NumPy. Then edit `deploy/remote/replicas.example.txt`, `clients.example.txt`, and `settings.example.json`. Each replica line contains `SSH_HOST LAN_IP`, and the client file contains SSH hosts. Set the SSH user, absolute private-key path, and dedicated remote directory in the JSON. Example addresses are comments, and placeholder settings cannot be used directly; check host keys, network connectivity, and shared-library compatibility before running.

```bash
# Select the protocols to test; the output directory must not already exist.
PROTOCOLS="FlashOrder themis rashnu" bash deploy/remote/remote-test.sh \
  deploy/remote/replicas.example.txt deploy/remote/clients.example.txt \
  deploy/remote/settings.example.json "21" results-node-scaling
```

A 21-node test requires at least 21 valid replica entries; one server can appear on multiple lines. Multiple sizes can be specified as `"9 13 21"`. After the output directory, optional arguments specify block size, fairness, number of accounts, modifying-transaction probability, and Zipf skew, in that order. The script currently writes the specified fairness value only to the FlashOrder configuration; Themis, Rashnu, and FairDAG use their default value of 1.0. Fairness also affects these protocols' client confirmation thresholds.

`PROTOCOLS` accepts one or more of `FlashOrder`, `libhotstuff`, `themis`, `rashnu`, `FairDAG`, `Auncle`, and `DoD`; when unset, the script tests all protocols in sequence. The script deploys precompiled binaries and runs the selected protocols, with each client running for at most 60 seconds. Each protocol and node-count subdirectory contains configuration, logs, and `node_scaling_summary.csv`.

## Condorcet workload test

The script [`deploy/remote/run_condorcet_wan.sh`](deploy/remote/run_condorcet_wan.sh) uses existing remote builds; it does not compile or deploy the protocols.

1. **Prepare the servers.** Use four replica servers and one client server, and ensure the control machine can log in to each using an SSH key. All replica servers must use the same LAN interface name and allow non-interactive `sudo tc`; the script requires the interface's root queue to be the default `mq`. Run `ip -br addr` on each replica server to find the interface associated with its LAN IP.

2. **Prepare remote files.** Make a shared project directory available at the same path on all five servers. The script generates configuration on the first replica server, and the other servers and client also need access to it. By default, the directory contains `flashorder`, `themis`, and `rashnu` protocol subdirectories. Each must provide `scripts/gen_conf.py`, key generators under `build/`, and replica and client programs under `build/examples/`. Remote dependency libraries and `mock_time.so` on the client are also required. The script does not deploy these files.

3. **Configure and run.** From the repository root, replace the placeholders below with actual addresses and paths. Public and LAN IPs must correspond in server order; the same server addresses can be used as in the performance test. List each of the four replica servers once.

   ```bash
   SERVER_IPS="<replica1-public-IP> <replica2-public-IP> <replica3-public-IP> <replica4-public-IP>" \
   REPLICA_IPS="<replica1-LAN-IP> <replica2-LAN-IP> <replica3-LAN-IP> <replica4-LAN-IP>" \
   CLIENT_IP="<client-public-IP>" SSH_USER="<username>" SSH_KEY="<local-private-key-absolute-path>" \
   PROJ="<shared-project-directory>" REMOTE_LIB="<remote-library-directory>" \
   MOCK_TIME="<mock_time.so-path-on-client>" NET_IFACE="<replica-LAN-interface>" \
   NODES=21 ALGORITHMS="flashorder themis rashnu" \
   GAMMAS_OVERRIDE="0.6 1.0" CYCLES_OVERRIDE="3 10 20" \
   bash deploy/remote/run_condorcet_wan.sh
   ```

   The example runs the three protocols with two γ values and three cycle lengths, plus a baseline. If the remote protocol subdirectories have different names, set `FLASHORDER_REMOTE_DIR`, `THEMIS_REMOTE_DIR`, and `RASHNU_REMOTE_DIR` as needed.

4. **View the results.** The script creates `r1-result/` automatically and saves summary CSV files and client logs there. The measurement window includes time before attack injection. If execution is interrupted, check each server for remaining test processes and network delay settings.

## Other notes and reproduction scope

Hardware, network conditions, and system load may differ across hosts or servers, so test results may vary. Record the actual environment when comparing results.
