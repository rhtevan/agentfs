#!/usr/bin/env bash
# SN-03 — Whereabouts IP reconciler (GAP-04, M3) + ODF public NetworkAttachmentDefinition (strategy §6.1B, §6.1C).
# Type: 🔧 (cluster, no reboot).  --dry-run supported.
# The reconciler frees Whereabouts IPs leaked by deleted pods; without it the ODF range slowly runs dry.
# CNO only deploys it when an additionalNetwork uses Whereabouts IPAM, hence the dummy "whereabouts-shim" entry.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars ODF_VLAN ODF_PUBLIC_CIDR ODF_SHIM_CIDR
ev=$(evidence SN-03); man=$OPP_HOME/manifests/SN-03; mkdir -p "$man"
NAD_NAME=odf-public-net; NAD_NS=openshift-storage

jq -n '{name:"whereabouts-shim", namespace:"default", type:"Raw",
        rawCNIConfig:({name:"whereabouts-shim", cniVersion:"0.3.1", type:"bridge", ipam:{type:"whereabouts"}} | tojson)}' \
  >"$man/10-cno-whereabouts-shim.json"
cfg=$(jq -n --arg m "bond1.${ODF_VLAN}" --arg r "$ODF_PUBLIC_CIDR" --arg s "$ODF_SHIM_CIDR" \
  '{cniVersion:"0.3.1", type:"macvlan", master:$m, mode:"bridge", ipam:{type:"whereabouts", range:$r, routes:[{dst:$s}]}}')
{ cat <<EOF
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: $NAD_NAME
  namespace: $NAD_NS
spec:
  config: |
EOF
  sed 's/^/    /' <<<"$cfg"; } >"$man/20-nad-$NAD_NAME.yaml"
info "rendered $man/10-cno-whereabouts-shim.json and $man/20-nad-$NAD_NAME.yaml"
dry_check SN-03
need_pass SN-02

# 1. Add the shim entry to CNO additionalNetworks without replacing existing entries (JSON patch, append).
cur=$(oc get network.operator.openshift.io cluster -o json | jq -c '.spec.additionalNetworks // null')
entry=$(jq -c . "$man/10-cno-whereabouts-shim.json")
if [[ $cur != null ]] && jq -e 'any(.[]; .name=="whereabouts-shim")' <<<"$cur" >/dev/null; then
  ok "CNO additionalNetworks already has whereabouts-shim"
else
  if [[ $cur == null ]]; then patch="[{\"op\":\"add\",\"path\":\"/spec/additionalNetworks\",\"value\":[$entry]}]"
  else patch="[{\"op\":\"add\",\"path\":\"/spec/additionalNetworks/-\",\"value\":$entry}]"; fi
  if oc patch network.operator.openshift.io cluster --type json -p "$patch" >/dev/null; then ok "CNO additionalNetworks += whereabouts-shim"
  else bad "patch network.operator cluster"; fi
fi

# 2. Reconciler DaemonSet on every node.
want=$(wc -w <<<"$NODES"); deadline=$((SECONDS + 600))
while :; do
  read -r des rdy < <(oc get ds whereabouts-reconciler -n openshift-multus -o jsonpath='{.status.desiredNumberScheduled} {.status.numberReady}' 2>/dev/null)
  [[ ${des:-0} == "$want" && ${rdy:-0} == "$want" ]] && break
  ((SECONDS < deadline)) || break; sleep 10
done
if [[ ${des:-0} == "$want" && ${rdy:-0} == "$want" ]]; then ok "whereabouts-reconciler ready on $rdy/$want nodes"
else bad "whereabouts-reconciler desired=${des:-0} ready=${rdy:-0} (want $want) — oc get pods -n openshift-multus"; fi

# 3. ODF public NAD.
if oc apply -f "$man/20-nad-$NAD_NAME.yaml" >"$ev/apply.txt" 2>&1; then ok "NAD $NAD_NS/$NAD_NAME applied"; else bad "apply NAD (see $ev/apply.txt)"; fi
live=$(oc get network-attachment-definitions.k8s.cni.cncf.io "$NAD_NAME" -n "$NAD_NS" -o jsonpath='{.spec.config}' 2>/dev/null)
if jq -e --arg m "bond1.${ODF_VLAN}" --arg r "$ODF_PUBLIC_CIDR" '.type=="macvlan" and .master==$m and .ipam.type=="whereabouts" and .ipam.range==$r' <<<"$live" >/dev/null 2>&1; then
  ok "NAD config: macvlan on bond1.${ODF_VLAN}, whereabouts $ODF_PUBLIC_CIDR"
else bad "NAD config does not match the render: $live"; fi
oc get network.operator.openshift.io cluster -o json | jq '.spec.additionalNetworks' >"$ev/additionalNetworks.json" 2>&1
finish SN-03
