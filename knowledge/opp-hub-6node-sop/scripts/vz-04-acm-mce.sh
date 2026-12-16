#!/usr/bin/env bash
# VZ-04 — RHACM MultiClusterHub → MCE → HyperShift add-on, all on Nodes 1-3 (strategy §8.4; H1, B2, SAT-08 hub half).
# Rev 8.2 (DEC-17, E1): the search database (Search CR search-v2-operator, emptyDir by default) gets an RBD PVC
# (SEARCH_DB_SIZE, default 10Gi) so it survives a pod move between masters. Field names: OI-14 (read back below).
# Type: 🔧 (cluster).  --dry-run supported.
# B2: ACM/MCE create namespaces (hypershift, open-cluster-management-hub, -agent, -agent-addon, hive, local-cluster)
# AFTER D1-02 set the cluster default selector. This step annotates them as they appear and recycles pods that
# went Pending because they got node-role.kubernetes.io/worker= added.
# R11: the local-cluster add-on agents (application-manager, cert-policy-controller, cluster-proxy, config-policy-
# controller, governance-policy-framework, klusterlet-addon-workmgr, managed-serviceaccount) get the infra
# nodeSelector from the ManagedCluster but only infra tolerations (managed-serviceaccount gets neither), so they stay
# Pending on the tainted masters. AddOnDeploymentConfig hub-addon-infra-placement fixes them (seen on CRC 5.0.0).
# R11 (cont.): the multicluster-engine-operator gets its nodeSelector from the MCH (it copies the MCH nodeSelector
# and tolerations into the MCE Subscription on its 5-min reconcile). hcp-cli-download (owned by
# hypershift-addon-manager) has tolerations but no nodeSelector, so multicluster-engine gets the namespace selector
# node-role.kubernetes.io/infra= instead of the empty one (tested on CRC 5.0.0, 2026-12-16).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence VZ-04); man=$OPP_HOME/manifests/VZ-04; mkdir -p "$man"
LC=local-cluster; RBD_SC=ocs-storagecluster-ceph-rbd; SEARCH_DB_SIZE=${SEARCH_DB_SIZE:-10Gi}
ACM_NS="open-cluster-management multicluster-engine open-cluster-management-hub open-cluster-management-agent open-cluster-management-agent-addon hypershift hive $LC"
{ cat <<'EOF'
apiVersion: operator.open-cluster-management.io/v1
kind: MultiClusterHub
metadata:
  name: multiclusterhub
  namespace: open-cluster-management
spec:
  nodeSelector:
    node-role.kubernetes.io/infra: ""
  tolerations:
EOF
  infra_tol "  "; } >"$man/multiclusterhub.yaml"
{ cat <<'EOF'
spec:
  nodePlacement:
    nodeSelector:
      node-role.kubernetes.io/infra: ""
    tolerations:
EOF
  infra_tol "    "; } >"$man/hypershift-addon-placement-patch.yaml"
{ cat <<EOF
spec:
  dbStorage:
    storageClassName: $RBD_SC
    size: $SEARCH_DB_SIZE
  nodeSelector:
    node-role.kubernetes.io/infra: ""
  tolerations:
EOF
  infra_tol "  "; } >"$man/search-storage-patch.yaml"
{ cat <<'EOF'
apiVersion: addon.open-cluster-management.io/v1alpha1
kind: AddOnDeploymentConfig
metadata:
  name: hub-addon-infra-placement
  namespace: multicluster-engine
spec:
  nodePlacement:
    nodeSelector:
      node-role.kubernetes.io/infra: ""
    tolerations:
EOF
  infra_tol "    "; } >"$man/hub-addon-placement-adc.yaml"
info "rendered $man/multiclusterhub.yaml, hypershift-addon-placement-patch.yaml, search-storage-patch.yaml and hub-addon-placement-adc.yaml"
dry_check VZ-04
need_pass VZ-03

# B2 helpers: annotate (never overwrite a value; multicluster-engine: unset or empty -> MCE_SEL, R11), then delete
# Pending pods that carry the worker selector (their controller recreates them without it).
MCE_SEL='node-role.kubernetes.io/infra='
has_sel() { oc get ns "$1" -o json 2>/dev/null | jq -e '(.metadata.annotations // {}) | has("openshift.io/node-selector")' >/dev/null; }
ns_sel() { oc get ns "$1" -o json 2>/dev/null | jq -r '.metadata.annotations["openshift.io/node-selector"] // "<unset>"'; }
fence_acm() { local n p v
  for n in $ACM_NS; do
    oc get ns "$n" >/dev/null 2>&1 || continue
    if [[ $n == multicluster-engine ]]; then
      v=$(ns_sel "$n")
      if [[ $v == "<unset>" || -z $v ]]; then
        oc annotate --overwrite ns "$n" "openshift.io/node-selector=$MCE_SEL" >/dev/null && echo "$n ($MCE_SEL)" >>"$ev/annotated.txt"
      fi
    elif ! has_sel "$n"; then
      oc annotate ns "$n" openshift.io/node-selector= >/dev/null && echo "$n" >>"$ev/annotated.txt"
    fi
    for p in $(oc get pods -n "$n" -o json 2>/dev/null | jq -r '.items[] | select(.status.phase=="Pending")
                | select((.spec.nodeSelector // {}) | has("node-role.kubernetes.io/worker")) | .metadata.name'); do
      oc delete pod "$p" -n "$n" --wait=false >/dev/null 2>&1 && echo "$n/$p" >>"$ev/recycled.txt"
    done
  done; }
: >"$ev/annotated.txt"; : >"$ev/recycled.txt"

# R11 helper: point every local-cluster add-on except hypershift-addon (it has its own ADC, step 3) at the
# placement ADC. Only empty spec.configs are set; an add-on that already references another config is recorded
# in addons-skipped.txt and left alone.
ADC_REF='{"spec":{"configs":[{"group":"addon.open-cluster-management.io","resource":"addondeploymentconfigs","namespace":"multicluster-engine","name":"hub-addon-infra-placement"}]}}'
place_addons() { local a
  oc get addondeploymentconfig hub-addon-infra-placement -n multicluster-engine >/dev/null 2>&1 || return 0
  for a in $(oc get managedclusteraddons -n "$LC" -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name != "hypershift-addon")
              | select((.spec.configs // []) | length == 0) | .metadata.name'); do
    oc patch managedclusteraddon "$a" -n "$LC" --type merge -p "$ADC_REF" >/dev/null 2>&1 && echo "$a" >>"$ev/addons-placed.txt"
  done
  oc get managedclusteraddons -n "$LC" -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name != "hypershift-addon")
    | select([.spec.configs[]? | select(.resource=="addondeploymentconfigs" and .name=="hub-addon-infra-placement")] | length == 0)
    | select((.spec.configs // []) | length > 0) | .metadata.name' >"$ev/addons-skipped.txt"; }
: >"$ev/addons-placed.txt"; : >"$ev/addons-skipped.txt"

# 1. MultiClusterHub → Running, fencing new namespaces on every poll.
if oc apply -f "$man/multiclusterhub.yaml" >"$ev/apply.txt" 2>&1; then ok "MultiClusterHub applied"
else bad "apply MultiClusterHub (see $ev/apply.txt)"; finish VZ-04; fi
mch_running() { fence_acm; [[ $(oc get multiclusterhub multiclusterhub -n open-cluster-management -o jsonpath='{.status.phase}' 2>/dev/null) == Running ]]; }
if wait_until 1800 30 mch_running; then ok "MultiClusterHub phase Running"
else bad "MultiClusterHub phase '$(oc get multiclusterhub multiclusterhub -n open-cluster-management -o jsonpath='{.status.phase}' 2>/dev/null)' after 30 min — oc get mch -n open-cluster-management -o yaml (status.components)"; fi
fence_acm
mce=$(oc get multiclusterengine multiclusterengine -o json 2>/dev/null)
ph=$(jq -r '.status.phase // "missing"' <<<"$mce" 2>/dev/null)
[[ $ph == Available ]] && ok "MultiClusterEngine Available" || bad "MultiClusterEngine phase '${ph:-missing}'"
comp=$(jq -r '[.spec.overrides.components[]? | select(.name=="hypershift" or .name=="hypershift-local-hosting") | "\(.name)=\(.enabled)"] | sort | join(" ")' <<<"$mce" 2>/dev/null)
[[ $comp == "hypershift-local-hosting=true hypershift=true" ]] && ok "MCE components: $comp" \
  || bad "MCE components '${comp:-none}' (want hypershift + hypershift-local-hosting enabled) — oc patch mce multiclusterengine --type=merge (Failure Modes)"
lc=$(cond "managedcluster/$LC" "" ManagedClusterConditionAvailable)
[[ $lc == True ]] && ok "ManagedCluster $LC Available" || bad "ManagedCluster $LC Available=$lc"

# 1b. R11: add-on placement ADC + spec.configs on the local-cluster add-ons, before the B2 no-Pending check.
if oc apply -f "$man/hub-addon-placement-adc.yaml" >"$ev/adc-apply.txt" 2>&1; then ok "AddOnDeploymentConfig hub-addon-infra-placement applied"
else bad "apply AddOnDeploymentConfig hub-addon-infra-placement (see $ev/adc-apply.txt)"; fi
place_addons

# 2. B2: every ACM/MCE namespace carries the annotation; nothing is Pending there after the recycle.
missing=""; present=0
for n in $ACM_NS; do oc get ns "$n" >/dev/null 2>&1 || continue; present=$((present + 1)); has_sel "$n" || missing+="$n "; done
[[ -z $missing ]] && ok "B2: $present ACM/MCE namespaces carry openshift.io/node-selector (newly annotated: $(wc -l <"$ev/annotated.txt"), pods recycled: $(wc -l <"$ev/recycled.txt"))" \
  || bad "B2: not annotated: ${missing% }"
mce_v=$(ns_sel multicluster-engine)
[[ $mce_v == "$MCE_SEL" ]] && ok "R11: namespace multicluster-engine has openshift.io/node-selector=$MCE_SEL" \
  || bad "R11: namespace multicluster-engine has openshift.io/node-selector='$mce_v' (want '$MCE_SEL'; a site value is never overwritten, App B)"
no_pending() { fence_acm; place_addons; local n
  for n in $ACM_NS; do [[ $(oc get pods -n "$n" -o json 2>/dev/null | jq '[.items[] | select(.status.phase=="Pending")] | length') == 0 ]] || return 1; done; }
if wait_until 600 30 no_pending; then ok "no Pending pods in the ACM/MCE namespaces"
else bad "Pending pods remain: $(for n in $ACM_NS; do oc get pods -n "$n" -o json 2>/dev/null | jq -r --arg n "$n" '.items[] | select(.status.phase=="Pending") | "\($n)/\(.metadata.name)"'; done | paste -sd' ')"; fi
unref=$(oc get managedclusteraddons -n "$LC" -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.name != "hypershift-addon")
  | select([.spec.configs[]? | select(.resource=="addondeploymentconfigs" and .name=="hub-addon-infra-placement")] | length == 0)
  | .metadata.name] | join(" ")')
[[ -z $unref ]] && ok "R11: all local-cluster add-ons except hypershift-addon reference hub-addon-infra-placement (patched now: $(wc -l <"$ev/addons-placed.txt"))" \
  || bad "R11: add-ons without hub-addon-infra-placement: $unref (skipped because spec.configs was not empty: $(paste -sd' ' "$ev/addons-skipped.txt"))"

# 2c. R11: a hcp-cli-download pod created before the namespace selector got the D1-02 worker selector and runs on a
# worker (not Pending, so the fence does not catch it). Recycle it once; the new pod gets the infra selector.
hcp_bad() { oc get pods -n multicluster-engine -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name | startswith("hcp-cli-download"))
  | select(((.spec.nodeSelector // {}) | has("node-role.kubernetes.io/infra")) | not) | .metadata.name'; }
for p in $(hcp_bad); do oc delete pod "$p" -n multicluster-engine --wait=false >/dev/null 2>&1 && echo "multicluster-engine/$p" >>"$ev/recycled.txt"; done
hcp_ok() { local c; c=$(oc get pods -n multicluster-engine -o json 2>/dev/null | jq '[.items[] | select(.metadata.name | startswith("hcp-cli-download"))
  | select(.status.phase=="Running") | select((.spec.nodeSelector // {}) | has("node-role.kubernetes.io/infra"))] | length')
  [[ ${c:-0} -ge 1 && -z $(hcp_bad) ]]; }
if wait_until 300 15 hcp_ok; then ok "R11: hcp-cli-download Running with the infra nodeSelector"
else bad "R11: hcp-cli-download not Running with the infra selector (without it: $(hcp_bad | paste -sd' '))"; fi

# 3. §8.4A HyperShift add-on placement → add-on agent + HyperShift operator on Nodes 1-3.
ADC=(addondeploymentconfig hypershift-addon-deploy-config -n multicluster-engine)
adc_there() { oc get "${ADC[@]}" >/dev/null 2>&1; }
if wait_until 600 30 adc_there && oc patch "${ADC[@]}" --type merge --patch-file "$man/hypershift-addon-placement-patch.yaml" >"$ev/patch.txt" 2>&1; then
  ok "AddOnDeploymentConfig hypershift-addon-deploy-config patched"
else bad "AddOnDeploymentConfig hypershift-addon-deploy-config missing or patch failed (see $ev/patch.txt)"; fi
got=$(oc get "${ADC[@]}" -o json 2>/dev/null | jq -r '[(.spec.nodePlacement.nodeSelector["node-role.kubernetes.io/infra"] != null), ([.spec.nodePlacement.tolerations[]?.key] | length)] | map(tostring) | join(" ")')
[[ $got == "true 3" ]] && ok "add-on placement: infra nodeSelector + 3 tolerations" || bad "add-on placement '$got' (want 'true 3')"
addon=""; addon_ok() { addon=$(cond "managedclusteraddon/hypershift-addon" "$LC" Available); [[ $addon == True ]]; }
wait_until 900 30 addon_ok && ok "ManagedClusterAddOn hypershift-addon Available" || bad "ManagedClusterAddOn hypershift-addon Available=$addon"
op_ok() { [[ $(oc get deploy operator -n hypershift -o jsonpath='{.status.availableReplicas}' 2>/dev/null) -ge 1 ]]; }
wait_until 600 30 op_ok && ok "HyperShift operator available" || bad "HyperShift operator (deploy/operator -n hypershift) not available"

# 4. Search database on RBD (strategy §8.4, DEC-17). The search-postgres pod restarts onto the new PVC.
SRCH=(search search-v2-operator -n open-cluster-management)
srch_there() { oc get "${SRCH[@]}" >/dev/null 2>&1; }
if wait_until 600 30 srch_there && oc patch "${SRCH[@]}" --type merge --patch-file "$man/search-storage-patch.yaml" >"$ev/search-patch.txt" 2>&1; then
  ok "Search search-v2-operator patched (dbStorage $RBD_SC $SEARCH_DB_SIZE)"
else bad "Search search-v2-operator missing or patch failed (see $ev/search-patch.txt) — field names: OI-14"; fi
got=$(oc get "${SRCH[@]}" -o json 2>/dev/null | jq -r '"\(.spec.dbStorage.storageClassName // "-") \(.spec.dbStorage.size // "-")"')
[[ $got == "$RBD_SC $SEARCH_DB_SIZE" ]] && ok "Search spec.dbStorage reads back '$got'" \
  || bad "Search spec.dbStorage reads back '$got' (want '$RBD_SC $SEARCH_DB_SIZE'; a pruned field means the CRD differs — OI-14)"
spvc=""; spvc_ok() { spvc=$(oc get pvc -n open-cluster-management -o json 2>/dev/null | jq -r --arg sc "$RBD_SC" \
  '[.items[] | select(.metadata.name | test("search")) | select(.spec.storageClassName==$sc and .status.phase=="Bound") | .metadata.name] | join(" ")'); [[ -n $spvc ]]; }
if wait_until 600 30 spvc_ok; then ok "search database PVC Bound on $RBD_SC: $spvc"
else bad "no Bound search PVC on $RBD_SC in open-cluster-management — oc get pvc,pods -n open-cluster-management | grep search"; fi
spod=""; spod_ok() { spod=$(oc get pods -n open-cluster-management -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.name | startswith("search-postgres")) | select(.status.phase=="Running") | .spec.nodeName] | join(" ")'); [[ -n $spod && " $MASTER_NAMES " == *" ${spod%% *} "* ]]; }
if wait_until 600 30 spod_ok; then ok "search-postgres Running on master ${spod%% *} (RBD client, allowlisted namespace)"
else bad "search-postgres not Running on a master (node: '${spod:-none}')"; fi

# 5. SAT-08 (hub half): add-on agent pods (and the operator they install) run on Nodes 1-3. Pods move after the patch.
off22=""
sat22b() { local n agents
  agents=$(oc get pods -n open-cluster-management-agent-addon -o json 2>/dev/null | jq '[.items[] | select(.metadata.name | startswith("hypershift-addon-agent")) | select(.status.phase=="Running")] | length')
  off22=$(for n in open-cluster-management-agent-addon hypershift; do off_masters "$n"; done | paste -sd' ')
  [[ ${agents:-0} -ge 1 && -z $off22 ]]; }
if wait_until 900 30 sat22b; then ok "SAT-08: hypershift-addon-agent + HyperShift operator pods on Nodes 1-3"
else bad "SAT-08: ${off22:-no Running hypershift-addon-agent pod}"; fi
oc get crd hostedclusters.hypershift.openshift.io >/dev/null 2>&1 && ok "CRD hostedclusters.hypershift.openshift.io present" || bad "HostedCluster CRD missing"
finish VZ-04
