#!/usr/bin/env bash
# Adapted from Order-Fairness/Rashnu/scripts/deploy/gen_all.sh.
set -euo pipefail
root=${PROJECT_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}
case ${PROTOCOL:-FlashOrder} in
  FlashOrder) project=FlashOrder; key=flashorder-P; fairness=(--fairness-parameter 1.0 --base-timeout 10.0 --imp-timeout 60.0);;
  libhotstuff) project=libhotstuff; key=libhotstuff; fairness=();;
  *) echo 'Set PROTOCOL to FlashOrder or libhotstuff' >&2; exit 2;;
esac
for f in replicas.txt clients.txt; do [[ -s $f ]] || { echo "Missing or empty $f" >&2; exit 1; }; done
for f in "$root/$project/$key-keygen" "$root/$project/$key-tls-keygen"; do [[ -x $f ]] || { echo "Build first: $f" >&2; exit 1; }; done
umask 077
python3 "$(dirname "$0")/gen_inventory.py" --prefix hotstuff.gen > nodes.ini
awk 'NF {print $2}' replicas.txt > replicas_inter.txt
python3 "$root/$project/scripts/gen_conf.py" --ips replicas_inter.txt --iter 1 --prefix hotstuff.gen \
  --keygen "$root/$project/$key-keygen" --tls-keygen "$root/$project/$key-tls-keygen" \
  --sb-users 100000 --sb-prob-choose_mtx 0.9 --sb-skew-factor 0.5 \
  --block-size 200 --pace-maker rr --clinworker 4 --nworker 8 --repnworker 8 \
  --repburst 1000 --cliburst 1000 "${fairness[@]}"
if [[ $project == libhotstuff ]]; then
  printf 'base-timeout = 10.0\nimp-timeout = 60.0\n' >> hotstuff.gen.conf
fi
