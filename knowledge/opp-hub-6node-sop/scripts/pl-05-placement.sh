#!/usr/bin/env bash
# PL-05 — SAT-08 placement audit (strategy Rev 8.2 §12 SAT-08, §6.2D, §6.5, §8). Read-only.
# Type: 🔍 (read-only). Runs LAST in Part 8 (after PL-10). Re-run after Part 9 (VZ-06 does): it then also covers the
# ACM / MCE / HyperShift namespaces.
# Model 1 (Rev 8.2), both directions:
#   * on Nodes 1-3: routers, monitoring, LokiStack, Quay, LVMS, ACS Central, GitOps, Pipelines controllers, NHC/SNR
#     controllers, ACM/MCE hub + HyperShift operator;
#   * openshift-storage (DEC-16): EVERY ODF pod on Nodes 4-6, except the Ceph-CSI RBD node plugin, which runs on all
#     six nodes (DEC-17). No Ceph daemon, operator, CSI controller or CephFS plugin on Nodes 1-3.
#   * RBD on the masters (strategy §6.5, RISK-11): only pods in RBD_MASTER_NS_ALLOW may mount an RBD-backed PVC on
#     Nodes 1-3.
# The CNV / HCP half (workers) is audited by VZ-06. SAT-15 / SAT-22 are not used in Model 1.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-05)
need_pass PL-04 PL-06 PL-07 PL-08 PL-09 PL-10
LNS=${LVMS_NAMESPACE:-openshift-lvm-storage}
ALLOW=" ${RBD_MASTER_NS_ALLOW:-quay-enterprise open-cluster-management stackrox} "
# Namespaces whose non-DaemonSet pods must all run on Nodes 1-3.
INFRA_NS="openshift-ingress openshift-monitoring quay-enterprise $LNS stackrox rhacs-operator openshift-logging
openshift-operators-redhat openshift-gitops-operator openshift-gitops openshift-pipelines openshift-workload-availability"
LATER_NS="open-cluster-management open-cluster-management-hub multicluster-engine hypershift open-cluster-management-agent open-cluster-management-agent-addon"
# The only ODF pod allowed on the masters: the RBD node plugin (CSI-operator name | pre-4.20 name; never the provisioner).
RBD_NP_RE='^(openshift-storage\.rbd\.csi\.ceph\.com-nodeplugin|csi-rbdplugin)-[a-z0-9]+$'
# Never audited here: workloads that belong on the workers (VZ-06 checks them) or keep default placement (rule 3).
WORKER_NS_RE='^(openshift-cnv|metallb-system|openshift-nmstate|openshift-local-storage|clusters(-.*)?|local-cluster)$'

audited=0; skipped=""; : >"$ev/off-masters.txt"
for ns in $INFRA_NS $LATER_NS; do
  if ! oc get ns "$ns" >/dev/null 2>&1; then skipped+="$ns "; continue; fi
  audited=$((audited + 1)); off=$(off_masters "$ns" | paste -sd' ')
  if [[ -z $off ]]; then ok "SAT-08 $ns: all pods on Nodes 1-3"
  else bad "SAT-08 $ns: off the masters: $off"; echo "$ns $off" >>"$ev/off-masters.txt"; fi
done
[[ -z $skipped ]] || info "not present yet (re-run after Part 9): ${skipped% }"

# openshift-storage (DaemonSet pods included): all on workers except the RBD node plugin, which must cover all nodes.
if oc get pods -n openshift-storage -o json >"$ev/odf-pods.json" 2>/dev/null; then
  audited=$((audited + 1))
  jq -r '.items[] | select(.status.phase=="Running" or .status.phase=="Pending")
    | "\(.metadata.name) \(.spec.nodeName // "-")"' "$ev/odf-pods.json" >"$ev/odf-pods.txt"
  m_bad=""; nw=0; rbd_nodes=""
  while read -r pod node; do
    [[ -n $pod ]] || continue
    if [[ $pod =~ $RBD_NP_RE ]]; then rbd_nodes+="$node "; continue; fi
    if [[ $WORKER_NAMES == *" $node "* ]]; then nw=$((nw + 1)); else m_bad+="$pod@$node "; fi
  done <"$ev/odf-pods.txt"
  [[ -z $m_bad ]] && ok "SAT-08 openshift-storage: $nw ODF pod(s) on Nodes 4-6, none on Nodes 1-3 apart from the RBD node plugin (DEC-16)" \
    || bad "SAT-08 openshift-storage: ODF pod(s) off the workers: ${m_bad% } — DEC-16 (all ODF on Nodes 4-6)"
  ((nw > 0)) || bad "SAT-08 openshift-storage: no ODF pod found on the workers — StorageCluster missing?"
  miss=""; for n in $NODES; do nm=$(nv "$n" NAME); [[ " $rbd_nodes " == *" $nm "* ]] || miss+="$nm "; done
  [[ -z $miss ]] && ok "SAT-08 RBD node plugin on all $(wc -w <<<"$NODES") nodes (DEC-17)" || bad "SAT-08 RBD node plugin missing on: ${miss% } (OD-04)"
else bad "cannot list pods in openshift-storage"; fi

# RBD on the masters (strategy §6.5): every pod on Nodes 1-3 that mounts an RBD-backed PVC must be in the allowlist.
rbd_sc=$(oc get sc -o json 2>/dev/null | jq -c '[.items[] | select(.provisioner | test("rbd\\.csi\\.ceph\\.com$")) | .metadata.name]')
if [[ -n $rbd_sc ]] && oc get pvc -A -o json >"$ev/pvcs.json" 2>/dev/null && oc get pods -A -o json >"$ev/all-pods.json" 2>/dev/null; then
  jq -r --arg m "$MASTER_NAMES" --argjson rbd "$rbd_sc" --slurpfile pvc "$ev/pvcs.json" '
    ($pvc[0].items | map({key: "\(.metadata.namespace)/\(.metadata.name)", value: (.spec.storageClassName // "")}) | from_entries) as $sc
    | .items[] | select(.status.phase=="Running" or .status.phase=="Pending")
    | (.spec.nodeName // "-") as $node | select($m | contains(" " + $node + " "))
    | .metadata.namespace as $ns | .metadata.name as $pod
    | .spec.volumes[]? | select(.persistentVolumeClaim) | .persistentVolumeClaim.claimName as $c
    | ($sc["\($ns)/\($c)"] // "") as $cls | select($rbd | index($cls))
    | "\($ns) \($pod) \($c) \($cls) \($node)"' "$ev/all-pods.json" >"$ev/rbd-on-masters.txt" 2>/dev/null || bad "RBD-on-master query failed"
  viol=$(awk -v a="$ALLOW" 'index(a, " " $1 " ")==0 {print $1"/"$2"("$3")@"$5}' "$ev/rbd-on-masters.txt" | paste -sd' ')
  nr=$(grep -c . "$ev/rbd-on-masters.txt" || true)
  [[ -z $viol ]] && ok "SAT-08 §6.5: $nr RBD mount(s) on Nodes 1-3, all in the allowlist [${ALLOW# }]" \
    || bad "SAT-08 §6.5: RBD PVC(s) mounted on a master outside the allowlist: $viol (RISK-11)"
else bad "cannot read StorageClasses / PVCs / pods for the §6.5 RBD-on-master check"; fi

# Context for the reviewer: other platform pods on the workers (not a FAIL — many upstream components float).
if ! oc get pods -A -o json 2>/dev/null | jq -r --arg m "$MASTER_NAMES" --arg re "$WORKER_NS_RE" --arg a " ${INFRA_NS//$'\n'/ } $LATER_NS openshift-storage " '.items[]
  | .metadata.namespace as $ns | (.spec.nodeName // "-") as $node
  | select($ns | test("^(openshift|kube)(-|$)")) | select($ns | test($re) | not)
  | select($a | contains(" " + $ns + " ") | not)
  | select(.status.phase=="Running") | select([.metadata.ownerReferences[]?.kind] | any(.=="DaemonSet" or .=="Node") | not)
  | select($m | contains(" " + $node + " ") | not) | "\($ns) \(.metadata.name) \($node)"' >"$ev/other-on-workers.txt"; then
  info "could not list the other platform pods (query failed) — not part of the audit"
elif [[ -s $ev/other-on-workers.txt ]]; then
  info "other platform pods on workers (review, not audited): $(awk '{c[$1]++} END {for (n in c) printf "%s=%d ", n, c[n]}' "$ev/other-on-workers.txt")— list: $ev/other-on-workers.txt"
fi
((audited > 0)) || bad "no infra namespace found — wrong cluster?"
finish PL-05
