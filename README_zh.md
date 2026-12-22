# FlashOrder 实验代码

本仓库包含 FlashOrder 及若干相关实现：`FlashOrder/`、`libhotstuff/`、`themis/`、`rashnu/`、`FairDAG/`、`Auncle/` 和 `DoD/`。下文介绍如何在一台 Linux 机器上编译并运行各实现。`DoD/` 是基于 HotStuff 的比较实现，其适用范围见 [DoD/README.md](DoD/README.md)。

## 仓库目录

| 路径 | 内容 |
| --- | --- |
| `FlashOrder/` | FlashOrder 实现和本地运行脚本 |
| `libhotstuff/`、`themis/`、`rashnu/` | HotStuff、Themis 和 Rashnu 实现 |
| `FairDAG/`、`Auncle/`、`DoD/` | 其他比较实现，适用范围见各目录说明 |
| `scripts/protocol_smoke.sh` | 对选定实现运行 4 副本本地检查 |
| `scripts/prepare_distributed.sh` | 生成配置和多机手动部署所需目录 |

# FlashOrder 简介

FlashOrder 是面向区块链交易排序的实现。本仓库还包含若干比较实现。下文先介绍单机安装和运行，再介绍多机实验的准备、部署和结果收集。

本地流程启动 4 个副本和 1 个 SmallBank 客户端，用于基本运行检查。论文评估包含最多 101 个副本以及 21 副本的 block size 扫描；当前仓库尚未提供全部图表对应的代码版本、配置、原始数据和绘图流程，因此不能仅凭本说明完整复现论文结果。

# FlashOrder 安装

## 环境要求

以下命令曾在 Ubuntu 22.04.5 LTS、GCC 11.4、CMake、OpenSSL 3.0.2 和 libuv 环境下检查。在 Ubuntu 上安装编译工具和依赖：

```bash
sudo apt-get update
sudo apt-get install -y git cmake make g++ pkg-config autoconf automake libtool libssl-dev libuv1-dev python3 python3-numpy
```

本地 TCP 端口 10000–10003 和 20000–20003 必须空闲。运行时生成的私钥仅用于本地测试。

## 获取代码并编译

```bash
git clone https://github.com/kingstenzzz/CODE-FlashOrder.git
cd CODE-FlashOrder/FlashOrder
chmod +x secp256k1/autogen.sh
cmake -S . -B . -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED=ON -DHOTSTUFF_PROTO_LOG=ON
cmake --build . --target flashorder-P-app flashorder-P-client flashorder-P-keygen flashorder-P-tls-keygen -j 4
```

曾检查的 FlashOrder 代码为提交 `7c71b7494d78773afbd6a705fc961762c1b0b2c6`，并包含此处介绍的文档和本地检查脚本变更。目前使用源码目录内构建，因为目录外构建无法找到生成的配置头文件。显式指定构建目标可避开一个无关的默认构建错误：`test_sorting_3way` 引用了 `Auncel/include`，而仓库目录名为 `Auncle/`。编译时可能出现 OpenSSL 3 弃用警告。

# 复现实验

## 本地运行

### 本地运行 FlashOrder

在 `CODE-FlashOrder/FlashOrder` 目录下运行：

```bash
bash scripts/local_smoke.sh /tmp/flashorder-smoke
python3 scripts/thr_hist.py < /tmp/flashorder-smoke/client.log
```

`thr_hist.py` 输出按秒统计的数量，以及两种平均延迟（毫秒）：所有观测值的平均延迟和按四分位距去除异常值后的平均延迟。这些是本地检查结果，并非论文中的报告值。

### 安装并运行其他实现

以下命令在仓库根目录下运行，仅构建本地运行所需的程序。构建会在各源码目录写入生成文件和二进制文件，其中一些路径受 Git 跟踪，因此构建后 `git status` 可能显示变更。各协议使用相同端口，请逐个运行。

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

使用对应目录名运行所需实现：

```bash
bash scripts/protocol_smoke.sh libhotstuff /tmp/flashorder-libhotstuff
bash scripts/protocol_smoke.sh themis /tmp/flashorder-themis
bash scripts/protocol_smoke.sh rashnu /tmp/flashorder-rashnu
bash scripts/protocol_smoke.sh FairDAG /tmp/flashorder-fairdag
bash scripts/protocol_smoke.sh Auncle /tmp/flashorder-auncle
bash scripts/protocol_smoke.sh DoD /tmp/flashorder-dod
```

按上述步骤编译后，脚本也接受 `FlashOrder` 作为参数。脚本使用 `DoD/scripts/gen_conf.py` 生成配置；Rashnu 和 FairDAG 在当前检出版本中的原配置生成器缺失或是无效链接，因此也使用该生成器。本地配置使用 4 个副本、轮询式 pacemaker、block size 10（DoD 为 100），以及最多 120 个并发请求的客户端。DoD 的本地运行关闭副本传输的 TLS。这些配置用于本地检查，并非论文的对齐实验。每次请使用新的输出目录，同名配置和日志会被覆盖。运行时间、日志、端口要求和分析方式见上文；也可使用 `FlashOrder/scripts/thr_hist.py` 分析客户端日志。

## 远程多机运行

远程实验环境使用 CloudLab，节点运行 Ubuntu 22.04。请先在 CloudLab 分配机器并配置实验网络，然后准备节点的登录地址和各节点可互相访问的实验内网地址。

以下是本仓库的手动多机运行流程。它提供生成配置、准备程序和启动实验的步骤；参数并不自动匹配论文图表。

### 第一步：环境和依赖

#### 本地与远程环境

以下手动流程使用本仓库的脚本生成配置并准备副本和客户端目录。将这些目录传输到对应机器后，启动进程并收集客户端日志。该流程不会自动连接远程机器。该流程已在 CloudLab 的 Ubuntu 22.04 环境下以 FlashOrder、21 个副本和 block size 100 运行过一次。该次使用一个客户端、`--max-async 120` 和 20 秒时限，仅完成 100 笔交易，平均延迟约 8061.5 毫秒；该结果不构成性能或论文图表的复现。相同配置下，HotStuff、Themis、FairDAG、Auncel 和本仓库的 DoD 实现也各有一次运行完成交易；Rashnu 在 20 秒内未完成交易，尚未通过此项检查。这些单次结果不代表论文性能。

首先按照上文编译所选实现。远程机器需要兼容的 Linux 架构、共享库和网络连接。副本主机必须允许连接生成的副本间端口和客户端端口（默认从 10000 和 20000 开始）；客户端主机必须能连接每个副本的客户端端口。具体地址和端口见生成的 `config/` 目录中的 `nodes.txt` 和 `hotstuff.conf`。

在编译程序的机器上创建文本文件，每行填写一个副本可访问的 IP 地址，不要包含空行。行顺序决定副本编号：第 1 行对应副本 0。请使用副本和客户端都能访问的实际地址；分布在不同机器上时不要使用 `127.0.0.1`。如果使用公网地址进行 SSH、使用内网地址传输实验数据，请在该文件中填写可互相访问的内网地址；传输文件或通过 SSH 登录时再单独使用公网地址。示例至少需要 4 个副本。

例如，将 21 个副本分配到 4 台机器时，第一台机器的地址写 6 行，其余每台写 5 行。请替换成所有副本和客户端均可访问的实验内网 IP：

```bash
python3 - > /tmp/replica-ips.txt <<'PYIPS'
hosts = ["10.0.0.1", "10.0.0.2", "10.0.0.3", "10.0.0.4"]  # 请替换
for host, count in zip(hosts, [6, 5, 5, 5]):
    for _ in range(count):
        print(host)
PYIPS
```

重复 IP 表示在同一台机器上放置多个副本进程；配置生成器根据副本编号分配端口。客户端可以运行在另一台机器上。以上地址仅为示例，并非当前有效的 CloudLab 地址。

### 第二步：生成部署配置

在仓库根目录选择一个**尚不存在**的输出目录，然后运行：

```bash
# 使用上一步生成的 IP 文件；100 是 block size。
bash scripts/prepare_distributed.sh FlashOrder /tmp/replica-ips.txt /tmp/flashorder-distributed 100
```

第一个参数也可以是 `libhotstuff`、`themis`、`rashnu`、`FairDAG`、`Auncle` 或 `DoD`。输出包括 `replica-0/`、`replica-1/` 等副本目录、`client/` 目录以及 `config/` 下的生成配置。

每个副本目录包含该副本的测试私钥；`config/` 包含**所有**副本的密钥。请保护输出目录，仅将各副本目录传输到分配给它的机器，并将 `client/` 传输到客户端机器。生成的可执行文件使用构建环境中的共享库，目标机器也必须具备这些库。

### 第三步：运行实验

在每台副本机器上进入复制过去的对应副本目录并启动进程。例如副本 0：

```bash
cd /path/to/replica-0
./replica --conf hotstuff-sec0.conf > replica.log 2>&1 &
echo $! > replica.pid
```

对其他副本使用各自的编号和配置重复上述操作。DoD 需要在副本启动命令末尾添加 `--notls`，与本地运行保持一致。所有副本启动后，在客户端机器上运行：

```bash
cd /path/to/client
timeout --signal=INT --kill-after=5s 20s ./client --idx 0 --iter -1 --max-async 120 > client.log 2>&1
```

达到 20 秒时限后，`timeout` 返回状态码 124 属于预期情况。

### 收集结果并停止进程

将 `client.log` 复制回构建机器，在仓库根目录运行：

```bash
python3 FlashOrder/scripts/thr_hist.py < /path/to/client.log
```

输出包括每秒数量、平均延迟，以及按四分位距去除异常值后的估计值。可查看客户端和副本日志了解错误。在每个副本机器的对应目录中停止上面启动的进程：

```bash
kill "$(cat replica.pid)"
```

停止后应确认本次启动的进程已经退出、相关端口已释放；测试中曾发现部分进程没有响应停止信号，导致后续运行发生端口占用。确认进程身份后可针对残留的本次进程执行强制终止。

这是基本的部署流程，默认设置不是论文的完整实验配置。请为每次实验保存代码版本、主机规格、IP 和端口映射、参数及原始日志。

### Block size 和副本数量扫描

以下命令生成相互独立的**手动部署目录**，不会自动连接 CloudLab 或运行扫描。每次只运行一组，按上面的第三步部署，并在开始下一组前收集日志、停止进程。重复实验时为每次运行使用新的输出路径。编译其他实现后，也可将命令中的 `FlashOrder` 替换为受支持的目录名。

每组按照该组 IP 文件的顺序，将 `replica-*` 目录分发到对应主机，将 `client/` 发到客户端机器；启动所有副本、等待至少 30 秒并检查进程和日志。客户端运行 30 秒，使用 `--iter -1`，并把 `--max-async` 设为 block size 的 5 倍（例如 block size 为 200 时设为 1000）。可将上文客户端命令中的 `20s` 改为 `30s`、`120` 改为该组的并发数。DoD 副本按上文添加相应选项。

#### Block size 扫描

以下生成 21 副本、两种 LAN 负载共 10 组配置：block size 为 100、200、400、600、800；普通负载的写交易概率为 0.9、偏斜度为 0.5，高争用负载分别为 0.95、0.99。先按上文创建包含 21 个副本地址的文件。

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

#### 副本数量扫描

以下在高争用负载和 block size 200 下，生成 9、13、21、41、61、81、101 个副本的配置。示例将副本分配到 4 台物理机，客户端使用另一台机器。较大规模需要足够的 CPU、内存、网络和可用端口，请根据实际资源选择物理机。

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

#### 结果收集与适用范围

对于实际运行满 30 秒的客户端，可用完成数除以 30 计算窗口平均 TPS；使用该除数前应检查客户端退出状态、运行时间和日志。以下命令同时输出首尾完成记录的时间跨度，可用于识别可能提前停滞的实验。`thr_hist.py` 输出按秒统计和已完成交易的平均延迟，包括 IQR 过滤后的均值。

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

每组保留 `run-info.txt`、公开配置、客户端及副本日志、代码版本、机器规格、时间和网络设置；生成的副本私钥应妥善保管。重复测量并报告波动。完成记录跨度很短或没有完成交易时，应先排查，不要把短暂运行期间的速率当作持续 TPS。上述 30 秒窗口包含启动阶段，没有单独预热。这些示例不会设置 WAN 延迟、公平参数或协议专用超时，不能仅凭生成配置就声称复现论文图表。此前 CloudLab 测试中，Rashnu 在若干 100,000 账户配置下停止产生完成记录；生成部署目录不代表运行成功。本仓库的 DoD 是基于 HotStuff 的比较实现，并非官方 Rust DoD。

# 其他说明与复现范围

要复现论文评估，需要为每张图表提供对应的实现和版本、系统及工作负载参数、准确命令、机器和网络配置、原始输入输出，以及分析和绘图步骤。历史实验或模拟结果也需要对应的脚本和数据。补齐这些材料并独立运行之前，不应将仓库描述为能够完整复现论文。
