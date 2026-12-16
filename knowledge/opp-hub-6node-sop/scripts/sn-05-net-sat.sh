#!/usr/bin/env bash
# SN-05 — network acceptance: SAT-03 (bond0 + OVN overlay MTU, all 6 nodes) and
#         SAT-10 (storage network MTU matrix — strategy SAT matrix; GAP-03). Fixes D5 (namespace node-selector "").
# Rev 8.2: odf-pub-shim exists on all 6 nodes (masters are RBD clients, DEC-17), so the host shim mesh is 6×5 and every
# worker storage pod pings all 6 shims (3×6). Storage probe pods (net1) stay on Nodes 4-6: Ceph pods run only there.
# Type: 🔧 (cluster; temporary namespace sat-net, deleted at the end).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars HOST_MTU OVN_MTU ODF_VLAN ODF_PUBLIC_CIDR ODF_SHIM_CIDR PULL_SECRET_FILE
for n in $NODES; do require_vars "NODE${n}_NAME" "NODE${n}_IP"; done
for n in $NODES; do require_vars "NODE${n}_SHIM_IP"; done
ev=$(evidence SN-05); man=$OPP_HOME/manifests/SN-05; mkdir -p "$man"
TNS=sat-net; HOST_PS=$((HOST_MTU - 28)); OVL_PS=$((OVN_MTU - 28)); N=$(wc -w <<<"$NODES"); W=$(wc -w <<<"$WORKERS")
BOND0_IPS=$(for n in $NODES; do printf '%s ' "$(nv "$n" IP)"; done)
SHIM_IPS=$(for n in $NODES; do printf '%s ' "$(nv "$n" SHIM_IP)"; done)

# Test image: network-tools from the running release (override with SAT_NET_IMAGE for a mirror).
img=${SAT_NET_IMAGE:-$(oc adm release info --image-for=network-tools --registry-config "$PULL_SECRET_FILE" 2>/dev/null)}
if [[ -z $img ]]; then
  if ((DRY_RUN)); then img=NETWORK-TOOLS-IMAGE-RESOLVED-AT-RUN; else echo "STOP: cannot resolve the network-tools image (oc adm release info)." >&2; exit 1; fi
fi
cfg=$(jq -n --arg m "bond1.${ODF_VLAN}" --arg r "$ODF_PUBLIC_CIDR" --arg s "$ODF_SHIM_CIDR" \
  '{cniVersion:"0.3.1", type:"macvlan", master:$m, mode:"bridge", ipam:{type:"whereabouts", range:$r, routes:[{dst:$s}]}}')
{ cat <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $TNS
  labels:
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/audit: privileged
    pod-security.kubernetes.io/warn: privileged
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: use-privileged-scc
  namespace: $TNS
rules:
- apiGroups: [security.openshift.io]
  resources: [securitycontextconstraints]
  resourceNames: [privileged]
  verbs: [use]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: use-privileged-scc
  namespace: $TNS
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: use-privileged-scc
subjects:
- kind: ServiceAccount
  name: default
  namespace: $TNS
---
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: sat-odf-net
  namespace: $TNS
spec:
  config: |
EOF
  sed 's/^/    /' <<<"$cfg"
  cat <<EOF
---
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: net-probe
  namespace: $TNS
spec:
  selector:
    matchLabels:
      app: net-probe
  template:
    metadata:
      labels:
        app: net-probe
    spec:
      tolerations:
      - operator: Exists
      containers:
      - name: tester
        image: $img
        command: ["sleep", "7200"]
        securityContext:
          capabilities:
            add: ["NET_RAW"]
---
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: net-probe-stor
  namespace: $TNS
spec:
  selector:
    matchLabels:
      app: net-probe-stor
  template:
    metadata:
      labels:
        app: net-probe-stor
      annotations:
        k8s.v1.cni.cncf.io/networks: sat-odf-net
    spec:
      nodeSelector:
        cluster.ocs.openshift.io/openshift-storage: ""
      containers:
      - name: tester
        image: $img
        command: ["sleep", "7200"]
        securityContext:
          capabilities:
            add: ["NET_RAW"]
EOF
} >"$man/sat-net.yaml"
info "rendered $man/sat-net.yaml (same Whereabouts range as odf-public-net → same IP pool)"
dry_check SN-05
need_pass SN-03

# pinger LABEL SIZE IFACE(-|name) SKIP DST... → prints "OK|FAIL LABEL dst" per destination (runs remotely)
pinger() { local l=$1 s=$2 i=$3 skip=$4; shift 4
  printf 'for d in %s; do [ "$d" = "%s" ] && continue; if ping %s -c 3 -w 5 -M do -s %s "$d" >/dev/null 2>&1; then echo "OK %s $d"; else echo "FAIL %s $d"; fi; done; ' \
    "$*" "$skip" "$([[ $i == - ]] || echo "-I $i")" "$s" "$l" "$l"; }
count() { grep -c "^OK $1 " "$2" || true; }
fails() { awk -v l="$1" '$2=="FAIL" && $3==l {printf "%s→%s ", $1, $4}' "$2"; }   # from the node-prefixed log

# 1. SAT-03a: OVN overlay MTU.
mtu=$(oc get network.config cluster -o jsonpath='{.status.clusterNetworkMTU}')
if [[ $mtu == "$OVN_MTU" ]]; then ok "SAT-03 OVN cluster network MTU $mtu"; else bad "SAT-03 OVN cluster network MTU '$mtu' (want $OVN_MTU)"; fi

# 2. Host meshes: bond0 from every node (SAT-03b), odf-pub-shim between all six nodes (SAT-10c).
: >"$ev/host-mesh.log"
for n in $NODES; do
  node=$(nv "$n" NAME)
  shimping=$(pinger shim "$HOST_PS" odf-pub-shim "$(nv "$n" SHIM_IP)" $SHIM_IPS)
  script="$(pinger bond0 "$HOST_PS" - "$(nv "$n" IP)" $BOND0_IPS)${shimping}echo MESH_DONE"
  out=$(oc debug "node/$node" --quiet -- chroot /host bash -c "$script" </dev/null 2>&1)
  sed "s/^/$node /" <<<"$out" >>"$ev/host-mesh.log"
  grep -q MESH_DONE <<<"$out" || bad "$node: host mesh did not complete (oc debug)"
done
sed -E 's/^[^ ]+ //' "$ev/host-mesh.log" >"$ev/host-mesh.res"

# 3. Test DaemonSets: net-probe on every node (eth0 overlay), net-probe-stor on every worker (eth0 + net1 storage).
trap 'oc delete ns "$TNS" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
oc apply -f "$man/sat-net.yaml" >"$ev/apply.txt" 2>&1 || { bad "apply $man/sat-net.yaml (see $ev/apply.txt)"; finish SN-05; }
for ds in net-probe net-probe-stor; do oc rollout status "ds/$ds" -n "$TNS" --timeout=5m >/dev/null 2>&1 || bad "$ds DaemonSet not ready in 5 min"; done
oc get pods -n "$TNS" -o json >"$ev/pods.json"
jq -r '.items[] | select(.metadata.labels.app=="net-probe") | "\(.metadata.name) \(.spec.nodeName) \(.status.podIP)"' "$ev/pods.json" >"$ev/pods-ovl.txt"
jq -r '.items[] | select(.metadata.labels.app=="net-probe-stor") | "\(.metadata.name) \(.spec.nodeName) \(.status.podIP)
  \(.metadata.annotations["k8s.v1.cni.cncf.io/network-status"] // "[]" | fromjson | map(select(.interface=="net1"))[0].ips[0] // "-")"' \
  "$ev/pods.json" | paste -d' ' - - >"$ev/pods-stor.txt"
np=$(awk '{print $2}' "$ev/pods-ovl.txt" | sort -u | wc -l); ns=$(awk '{print $2}' "$ev/pods-stor.txt" | sort -u | wc -l)
scc=$(jq -r '[.items[].metadata.annotations["openshift.io/scc"]] | unique | join(",")' "$ev/pods.json")
if [[ $np == "$N" && $ns == "$W" && $scc == privileged ]]; then ok "D5: overlay probes on $np/$N nodes, storage probes on $ns/$W workers, SCC privileged"
else bad "D5: overlay probes on $np/$N nodes, storage probes on $ns/$W workers, SCC '$scc' — check the sat-net namespace annotation, SCC binding and the storage label"; fi
stray=$(awk -v w=" $(for n in $WORKERS; do printf '%s ' "$(nv "$n" NAME)"; done)" 'index(w, " "$2" ")==0 {print $2}' "$ev/pods-stor.txt" | paste -sd' ')
[[ -z $stray ]] || bad "storage probe pods on non-workers: $stray (storage label on a master?)"
if grep -q ' -$' "$ev/pods-stor.txt"; then bad "some storage probe pods have no net1 address (Whereabouts / NAD) — see $ev/pods-stor.txt"; fi

# 4. Pod meshes: overlay between all 6 nodes (SAT-03c); on the workers pod↔pod net1 (SAT-10b) and
#    pod net1 → every shim, masters included (SAT-10a, 3×6).
POD_IPS=$(awk '{print $3}' "$ev/pods-ovl.txt" | paste -sd' '); NET1_IPS=$(awk '{print $4}' "$ev/pods-stor.txt" | paste -sd' ')
: >"$ev/pod-mesh.res"; : >"$ev/pod-mesh.log"
meshrun() { local pod=$1 node=$2 script=$3 out
  out=$(oc exec -n "$TNS" "$pod" -- bash -c "$script" </dev/null 2>&1)
  sed "s/^/$node /" <<<"$out" >>"$ev/pod-mesh.log"; grep -E '^(OK|FAIL) ' <<<"$out" >>"$ev/pod-mesh.res"
  grep -q MESH_DONE <<<"$out" || bad "$pod ($node): pod mesh did not complete"; }
while read -r pod node pip; do
  # shellcheck disable=SC2086
  meshrun "$pod" "$node" "$(pinger overlay "$OVL_PS" - "$pip" $POD_IPS)echo MESH_DONE"
done <"$ev/pods-ovl.txt"
while read -r pod node _ n1; do
  # shellcheck disable=SC2086
  meshrun "$pod" "$node" "$(pinger podnet1 "$HOST_PS" net1 "$n1" $NET1_IPS)$(pinger podshim "$HOST_PS" net1 none $SHIM_IPS)echo MESH_DONE"
done <"$ev/pods-stor.txt"

# 5. Verdicts.
P=$((N * (N - 1))); PW=$((W * (W - 1))); QW=$((W * N))
b=$(count bond0 "$ev/host-mesh.res"); o=$(count overlay "$ev/pod-mesh.res")
if [[ $mtu == "$OVN_MTU" && $b == "$P" && $o == "$P" ]]; then ok "SAT-03: bond0 $b/$P pairs at -s $HOST_PS, overlay $o/$P pairs at -s $OVL_PS"
else bad "SAT-03: bond0 $b/$P, overlay $o/$P. Failed: $(fails bond0 "$ev/host-mesh.log") $(fails overlay "$ev/pod-mesh.log")"; fi
s=$(count podshim "$ev/pod-mesh.res"); p=$(count podnet1 "$ev/pod-mesh.res"); h=$(count shim "$ev/host-mesh.res")
if [[ $s == "$QW" && $p == "$PW" && $h == "$P" ]]; then ok "SAT-10: pod→shim $s/$QW, pod↔pod $p/$PW (workers), shim↔shim $h/$P (all nodes) at -s $HOST_PS (MTU $HOST_MTU, DF set)"
else bad "SAT-10: pod→shim $s/$QW, pod↔pod $p/$PW, shim↔shim $h/$P. Failed: $(fails podshim "$ev/pod-mesh.log") $(fails podnet1 "$ev/pod-mesh.log") $(fails shim "$ev/host-mesh.log")"; fi
finish SN-05
