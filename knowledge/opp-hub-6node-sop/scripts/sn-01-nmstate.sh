#!/usr/bin/env bash
# SN-01 — NMState CR (strategy §7.3) + bond1 NIC pre-check on ALL six nodes (M4; Rev 8.2: the masters carry bond1.220
# + odf-pub-shim for RBD, DEC-17 — their bond1 ports must be cabled, G-05 N4).
# Type: 🔧 (cluster, no reboot).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars BOND1_NIC_A BOND1_NIC_B HOST_MTU
ev=$(evidence SN-01); man=$OPP_HOME/manifests/SN-01; mkdir -p "$man"
# The handler DaemonSet runs on all 6 nodes (NodeNetworkState for every node), so it tolerates both control-plane
# taint keys (OCP 5 seam 1; SOP addition, Appendix B). The webhook / metrics / console-plugin deployments keep the
# default placement, Nodes 4-6 (strategy §7.2 rule 3).
cat >"$man/nmstate.yaml" <<'EOF'
apiVersion: nmstate.io/v1
kind: NMState
metadata:
  name: nmstate
spec:
  tolerations:
  - key: node-role.kubernetes.io/master
    operator: Exists
    effect: NoSchedule
  - key: node-role.kubernetes.io/control-plane
    operator: Exists
    effect: NoSchedule
EOF
info "rendered $man/nmstate.yaml"
dry_check SN-01
need_pass OP-04

# 1. NMState CR → handler on every node.
if oc apply -f "$man/nmstate.yaml" >"$ev/apply.txt" 2>&1; then ok "NMState nmstate applied"; else bad "apply NMState (see $ev/apply.txt)"; finish SN-01; fi
deadline=$((SECONDS + 600)); want=$(wc -w <<<"$NODES")
while :; do
  read -r des rdy < <(oc get ds nmstate-handler -n openshift-nmstate -o jsonpath='{.status.desiredNumberScheduled} {.status.numberReady}' 2>/dev/null)
  [[ ${des:-0} == "$want" && ${rdy:-0} == "$want" ]] && break
  ((SECONDS < deadline)) || break; sleep 10
done
if [[ ${des:-0} == "$want" && ${rdy:-0} == "$want" ]]; then ok "nmstate-handler ready on $rdy/$want nodes"
else bad "nmstate-handler desired=${des:-0} ready=${rdy:-0} (want $want) — check tolerations / namespace annotation"; fi

# 2. NodeNetworkState per node (masters included): both bond1 NICs present, ethernet, jumbo-capable, link up, not in another bond.
for n in $NODES; do
  node=$(nv "$n" NAME); oc get nns "$node" -o json >"$ev/nns-$node.json" 2>/dev/null || { bad "$node: no NodeNetworkState"; continue; }
  for nic in "$BOND1_NIC_A" "$BOND1_NIC_B"; do
    row=$(jq -r --arg i "$nic" '.status.currentState.interfaces[] | select(.name==$i) | "\(.type) \(.state) \(."max-mtu" // "unknown") \(.controller // .master // "-")"' "$ev/nns-$node.json")
    if [[ -z $row ]]; then bad "$node: NIC $nic not found (set BOND1_NIC_A/B from the G-02 report)"; continue; fi
    read -r typ state maxmtu ctl <<<"$row"
    [[ $typ == ethernet ]] || { bad "$node: $nic type '$typ'"; continue; }
    if [[ $maxmtu != unknown ]] && ((maxmtu < HOST_MTU)); then bad "$node: $nic max-mtu $maxmtu < $HOST_MTU"; continue; fi
    if [[ $ctl != - && $ctl != bond1 ]]; then bad "$node: $nic already belongs to '$ctl'"; continue; fi
    [[ $state == up ]] || { bad "$node: $nic state '$state' — not cabled or switch port down (G-05 N4)"; continue; }
    ok "$node: $nic ethernet state=$state max-mtu=$maxmtu"
  done
done
finish SN-01
