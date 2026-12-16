#!/usr/bin/env bash
# D0-09 — post-install verification.  Type: 🔍
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass D0-08
echo "Cluster-level checks"
v=$(oc get clusterversion version -o jsonpath='{.status.desired.version}'); if [[ $v == "$OCP_VERSION" ]]; then ok "version $v"; else bad "version '$v' want $OCP_VERSION"; fi
r=$(oc get nodes --no-headers | awk '$2=="Ready"' | wc -l); if [[ $r == 6 ]]; then ok "6 nodes Ready"; else bad "$r nodes Ready"; fi
m=$(oc get nodes -l node-role.kubernetes.io/master --no-headers | wc -l); if [[ $m == 3 ]]; then ok "3 masters"; else bad "$m masters"; fi
notok=$(oc get co --no-headers | awk '$3!="True" || $5=="True" {print $1}' | paste -sd,)
if [[ -z $notok ]]; then ok "all ClusterOperators Available, none Degraded"; else bad "ClusterOperators not healthy: $notok"; fi
notup=$(oc get mcp --no-headers | awk '$3!="True" {print $1}' | paste -sd,)
if [[ -z $notup ]]; then ok "MachineConfigPools updated"; else bad "MachineConfigPools not updated: $notup"; fi
mtu=$(oc get network.config cluster -o jsonpath='{.status.clusterNetworkMTU}'); if [[ $mtu == "$OVN_MTU" ]]; then ok "cluster network MTU $mtu"; else bad "cluster network MTU '$mtu' want $OVN_MTU"; fi
echo "Node-level checks"
for n in $NODES; do name=$(nv "$n" NAME) role=$(nv "$n" ROLE)
  out=$(oc debug -q node/"$name" -- chroot /host bash -c '
    echo "PSI $(grep -o "psi=1" /proc/cmdline)"
    echo "MTU $(cat /sys/class/net/bond0/mtu)"
    echo "HASH $(awk -F": " "/Transmit Hash Policy/{print \$2}" /proc/net/bonding/bond0)"
    echo "MIIUP $(grep -c "MII Status: up" /proc/net/bonding/bond0)"
    echo "SKEW $(chronyc -n tracking | awk "/System time/{print \$4}")"
    echo "ETCDMNT $(findmnt -n -o FSTYPE,OPTIONS /var/lib/etcd 2>/dev/null)"
    echo "ETCDLBL $(matchpathcon -V /var/lib/etcd 2>&1)"' 2>/dev/null)
  g() { awk -v k="$1" '$1==k{$1=""; sub(/^ /,""); print}' <<<"$out"; }
  if [[ -z $out ]]; then bad "$name: oc debug returned nothing"; continue; fi
  if [[ "$(g PSI)" == psi=1 ]]; then ok "$name psi=1"; else bad "$name psi=1 missing"; fi
  if [[ "$(g MTU)" == "$HOST_MTU" ]]; then ok "$name bond0 MTU $HOST_MTU"; else bad "$name bond0 MTU '$(g MTU)'"; fi
  if [[ "$(g HASH)" == layer3+4* ]]; then ok "$name bond0 hash layer3+4"; else bad "$name bond0 hash '$(g HASH)'"; fi
  if (( $(g MIIUP)+0 >= 3 )); then ok "$name bond0 + both links up"; else bad "$name bond0 MII up count '$(g MIIUP)' (want 3)"; fi
  if awk -v s="$(g SKEW)" 'BEGIN{exit !(s != "" && s+0 < 0.05)}'; then ok "$name clock skew $(g SKEW)s"; else bad "$name clock skew '$(g SKEW)'s (Ceph needs < 0.05)"; fi
  if [[ $role == master ]]; then
    if [[ "$(g ETCDMNT)" == xfs*prjquota* ]]; then ok "$name /var/lib/etcd xfs prjquota"; else bad "$name /var/lib/etcd mount '$(g ETCDMNT)'"; fi
    if [[ "$(g ETCDLBL)" == *verified* ]]; then ok "$name /var/lib/etcd SELinux label"; else bad "$name SELinux: $(g ETCDLBL)"; fi
  fi
done
finish D0-09
