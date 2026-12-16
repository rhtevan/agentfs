#!/usr/bin/env bash
# setup.sh — ACM + MCE on CRC: Subscription (Automatic), MultiClusterHub (Basic), Search DB on a PVC,
# optional infra placement (node label, nodeSelectors, AddOnDeploymentConfigs) and its revert.
#
# Usage: setup.sh [--check|--dry-run] [--infra-placement|--revert-placement] [--wait-secs N]
#   --check, --dry-run   Report state, print DRY_RUN_RESULT=CONVERGED|PENDING, change nothing
#   --infra-placement    Also place ACM/MCE/addon pods on infra nodes (SOP test bed)
#   --revert-placement   Undo the infra placement; removes the node label only when no pod selects it
#   --wait-secs N        Max wait for MultiClusterHub Running (default 1500)
# Env: ACM_CHANNEL (default: package default channel) · SEARCH_SIZE (10Gi) · MIN_FREE_PODS (70)
#      PSI_MAX (10, % full avg60) · ZRAM_MAX_GIB (25)
# Exit: 0 ok · 1 failure or still in progress (see ⏳/❌ lines) · 2 usage
set -uo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-acm-config" "1.0.0" 2>/dev/null || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS=open-cluster-management; PKG=advanced-cluster-management; MCH=multiclusterhub
CSV_SEL="operators.coreos.com/${PKG}.${NS}"
INFRA_KEY="node-role.kubernetes.io/infra"
ADC_NS=multicluster-engine; ADC=crc-infra-placement; HS_ADC=hypershift-addon-deploy-config
ACM_NAMESPACES=(open-cluster-management multicluster-engine open-cluster-management-hub open-cluster-management-agent
                open-cluster-management-agent-addon hypershift hive local-cluster)
# Jobs finish and keep no placement; reported as info, not as gaps. (multicluster-engine-operator gets the MCH
# nodeSelector via the MCE Subscription on the MCH 5-min reconcile; hcp-cli-download has no placement API, so the
# multicluster-engine namespace gets the infra node-selector instead — R11, 2026-12-16.)
EXPECTED_GAPS='Job/'
MCE_NS_SEL="${INFRA_KEY}="
TOL_JSON='[{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]'
SEL_JSON='{"node-role.kubernetes.io/infra":""}'
SEARCH_SIZE="${SEARCH_SIZE:-10Gi}"; ACM_CHANNEL="${ACM_CHANNEL:-}"; WAIT_SECS=1500
MIN_FREE_PODS="${MIN_FREE_PODS:-70}"; PSI_MAX="${PSI_MAX:-10}"; ZRAM_MAX_GIB="${ZRAM_MAX_GIB:-25}"
CHECK=false; PLACEMENT=keep; FAIL=0; PENDING=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check|--dry-run) CHECK=true; shift ;;
    --infra-placement) PLACEMENT=infra; shift ;;
    --revert-placement) PLACEMENT=revert; shift ;;
    --wait-secs) WAIT_SECS="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "Usage: setup.sh [--check|--dry-run] [--infra-placement|--revert-placement] [--wait-secs N]" >&2; exit 2 ;;
  esac
done
[[ "$WAIT_SECS" =~ ^[0-9]+$ ]] || { echo "Invalid --wait-secs: $WAIT_SECS" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "❌ jq not found (dnf install jq)"; exit 1; }
if ! command -v oc >/dev/null 2>&1 && command -v crc >/dev/null 2>&1; then eval "$(crc oc-env 2>/dev/null)"; fi

echo "=== CRC ACM configuration (placement: $PLACEMENT) ==="
if ! oc whoami >/dev/null 2>&1; then
  echo "❌ Cannot connect to the cluster. Run: eval \$(crc oc-env); oc login -u kubeadmin https://api.crc.testing:6443"
  trace_end 2>/dev/null || true; exit 1
fi
echo "✅ Connected as $(oc whoami) — $(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null)"

state() { if [[ "$1" == ok ]]; then echo "   ✅ $2"; else echo "   ⏳ $2"; PENDING=1; fi; }
fail()  { echo "   ❌ $1"; FAIL=1; }

# ── read-only probes ──────────────────────────────────────────────────
guard() {   # host memory guard: PSI full avg60 and zram stored data (MemAvailable misleads on zram hosts)
  local full=0 zgib=0 b
  [[ -r /proc/pressure/memory ]] && full=$(awk '/^full/{split($3,a,"="); print a[2]}' /proc/pressure/memory)
  if [[ -r /sys/block/zram0/mm_stat ]]; then b=$(awk '{print $1}' /sys/block/zram0/mm_stat); zgib=$(( b / 1073741824 )); fi
  echo "   ℹ️  host memory: PSI full avg60 ${full}% (max ${PSI_MAX}) · zram data ${zgib} GiB (max ${ZRAM_MAX_GIB})"
  awk -v f="$full" -v m="$PSI_MAX" 'BEGIN{exit !(f<=m)}' && (( zgib <= ZRAM_MAX_GIB ))
}
csv_name()   { oc get csv -n "$NS" -l "$CSV_SEL" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
csv_phase()  { oc get csv -n "$NS" -l "$CSV_SEL" -o jsonpath='{.items[0].status.phase}' 2>/dev/null; }
mch_phase()  { oc get mch "$MCH" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null; }
node_name()  { oc get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
pod_headroom() {
  local n alloc used; n=$(node_name)
  alloc=$(oc get node "$n" -o jsonpath='{.status.allocatable.pods}' 2>/dev/null)
  used=$(oc get pods -A --field-selector="spec.nodeName=$n,status.phase!=Succeeded,status.phase!=Failed" --no-headers 2>/dev/null | wc -l)
  echo $(( ${alloc:-0} - used ))
}
default_sc() { oc get sc -o json 2>/dev/null | jq -r '[.items[]|select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true")|.metadata.name][0] // empty'; }
search_sc()  { oc get search search-v2-operator -n "$NS" -o jsonpath='{.spec.dbStorage.storageClassName}' 2>/dev/null; }
pvc_phase()  { oc get pvc "$1-search" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null; }
has_infra_sel() {   # has_infra_sel <jq path to a nodeSelector map> <oc get args…>
  local path=$1; shift
  oc get "$@" -o json 2>/dev/null | jq -e --arg k "$INFRA_KEY" "($path // {}) | has(\$k)" >/dev/null
}
label_present() { [[ -n "$(oc get nodes -l "$INFRA_KEY" -o name 2>/dev/null)" ]]; }
local_mcas()  { oc get managedclusteraddon -n local-cluster -o name 2>/dev/null | sed 's|.*/||' | grep -vx hypershift-addon; }
ns_sel()      { oc get ns "$1" -o json 2>/dev/null | jq -r '.metadata.annotations["openshift.io/node-selector"] // "<unset>"'; }
hcp_pods()    {   # hcp_pods with|without — hcp-cli-download pods with/without the infra nodeSelector
  oc get pods -n "$ADC_NS" -o json 2>/dev/null | jq -r --arg k "$INFRA_KEY" --arg w "$1" '.items[]
    | select(.metadata.name | startswith("hcp-cli-download")) | select(((.spec.nodeSelector // {}) | has($k)) == ($w == "with")) | .metadata.name'
}
mca_cfg()     { oc get managedclusteraddon "$1" -n local-cluster -o json 2>/dev/null | jq -r '[.spec.configs[]? | "\(.namespace)/\(.name)"] | join(",")'; }
gaps() {   # unexpected placement gaps in the ACM namespaces
  bash "$SCRIPT_DIR/placement-audit.sh" "${ACM_NAMESPACES[@]}" | grep -E 'sel=n|tol-master=n|tol-cp=n' | grep -Ev "$EXPECTED_GAPS"
}
infra_selector_users() {   # namespaces with live pods that select the infra label
  oc get pods -A -o json 2>/dev/null | jq -r --arg k "$INFRA_KEY" \
    '[.items[]|select(.status.phase=="Running" or .status.phase=="Pending")|select((.spec.nodeSelector // {})|has($k))|.metadata.namespace]|unique|join(" ")'
}

# ── check ─────────────────────────────────────────────────────────────
run_check() {
  local p sc dsc g u m c
  echo; echo "=== Install ==="
  p=$(csv_phase); [[ "$p" == Succeeded ]] && state ok "ACM CSV $(csv_name) Succeeded" || state no "ACM CSV ${p:-absent}"
  p=$(mch_phase); [[ "$p" == Running ]] && state ok "MultiClusterHub Running" || state no "MultiClusterHub ${p:-absent}"
  dsc=$(default_sc); sc=$(search_sc)
  if [[ -n "$dsc" && "$sc" == "$dsc" && "$(pvc_phase "$sc")" == Bound ]]; then state ok "Search DB on PVC $sc-search (Bound)"
  else state no "Search DB storage class '${sc:-emptyDir}' (want default '$dsc', PVC Bound)"; fi
  echo "   ℹ️  pod headroom on $(node_name): $(pod_headroom) (install needs ≥ $MIN_FREE_PODS)"
  guard || echo "   ⚠️  the host memory guard would stop an install right now"
  echo; echo "=== Placement ($PLACEMENT) ==="
  case "$PLACEMENT" in
    infra)
      label_present && state ok "node label $INFRA_KEY" || state no "no node has $INFRA_KEY"
      has_infra_sel .spec.config.nodeSelector sub "$PKG" -n "$NS" && state ok "Subscription config nodeSelector" || state no "Subscription config without infra nodeSelector"
      has_infra_sel .spec.nodeSelector mch "$MCH" -n "$NS" && state ok "MultiClusterHub nodeSelector" || state no "MultiClusterHub without infra nodeSelector"
      has_infra_sel .spec.nodePlacement.nodeSelector addondeploymentconfig "$HS_ADC" -n "$ADC_NS" && state ok "ADC $HS_ADC nodePlacement" || state no "ADC $HS_ADC without nodePlacement"
      oc get addondeploymentconfig "$ADC" -n "$ADC_NS" >/dev/null 2>&1 && state ok "ADC $ADC present" || state no "ADC $ADC missing"
      for m in $(local_mcas); do c=$(mca_cfg "$m"); [[ "$c" == "$ADC_NS/$ADC" ]] && state ok "addon $m → $ADC" || state no "addon $m configs '${c:-none}'"; done
      c=$(ns_sel "$ADC_NS"); [[ "$c" == "$MCE_NS_SEL" ]] && state ok "namespace $ADC_NS node-selector $MCE_NS_SEL" || state no "namespace $ADC_NS node-selector '$c'"
      g=$(gaps); [[ -z "$g" ]] && state ok "placement audit: no unexpected gaps" || { state no "placement audit gaps:"; sed 's/^/      /' <<<"$g"; } ;;
    revert)
      has_infra_sel .spec.config.nodeSelector sub "$PKG" -n "$NS" && state no "Subscription config still has the infra nodeSelector" || state ok "Subscription config without infra nodeSelector"
      has_infra_sel .spec.nodeSelector mch "$MCH" -n "$NS" && state no "MultiClusterHub still has the infra nodeSelector" || state ok "MultiClusterHub without infra nodeSelector"
      has_infra_sel .spec.nodePlacement.nodeSelector addondeploymentconfig "$HS_ADC" -n "$ADC_NS" && state no "ADC $HS_ADC still has nodePlacement" || state ok "ADC $HS_ADC without nodePlacement"
      oc get addondeploymentconfig "$ADC" -n "$ADC_NS" >/dev/null 2>&1 && state no "ADC $ADC still present" || state ok "ADC $ADC absent"
      [[ "$(ns_sel "$ADC_NS")" == "$MCE_NS_SEL" ]] && state no "namespace $ADC_NS still has node-selector $MCE_NS_SEL" || state ok "namespace $ADC_NS without the infra node-selector"
      u=$(infra_selector_users)
      if label_present; then echo "   ℹ️  node label $INFRA_KEY kept while pods select it: ${u:-none}"; fi ;;
    keep)
      has_infra_sel .spec.nodeSelector mch "$MCH" -n "$NS" && echo "   ℹ️  infra placement is ON (check it with --infra-placement --check)" \
        || echo "   ℹ️  infra placement is off" ;;
  esac
}

# ── apply ─────────────────────────────────────────────────────────────
wait_csv() {
  local p=""
  for _ in $(seq 1 120); do p=$(csv_phase); [[ "$p" == Succeeded ]] && break; sleep 5; done
  [[ "$p" == Succeeded ]] || { fail "ACM CSV not Succeeded after 600s (phase: ${p:-absent})"; return 1; }
  echo "   ✅ ACM CSV $(csv_name) Succeeded"
  oc wait --for=condition=Established crd/multiclusterhubs.operator.open-cluster-management.io --timeout=120s >/dev/null 2>&1 \
    || { fail "CRD multiclusterhubs not Established"; return 1; }
}
wait_mch() {   # the MCH operator re-evaluates its phase every 5 min, so Running can lag behind Ready pods
  local p="" last="" t=0
  while (( t <= WAIT_SECS )); do
    p=$(mch_phase); [[ "$p" != "$last" ]] && { echo "   … MultiClusterHub phase ${p:-absent} (${t}s)"; last=$p; }
    [[ "$p" == Running ]] && { echo "   ✅ MultiClusterHub Running"; return 0; }
    guard >/dev/null || { fail "host memory guard tripped while waiting: $(guard | tail -1 | sed 's/^ *//')"; return 1; }
    sleep 10; t=$(( t + 10 ))
  done
  echo "   ⏳ IN PROGRESS: MultiClusterHub phase ${p:-absent} after ${WAIT_SECS}s. Re-run setup.sh (idempotent) or --check."
  FAIL=1; return 1
}
ensure_operator() {
  local n ch cfg
  oc get ns "$NS" >/dev/null 2>&1 || { oc create namespace "$NS" >/dev/null && echo "   ✅ namespace $NS created"; } || { fail "namespace $NS"; return 1; }
  n=$(oc get operatorgroup -n "$NS" --no-headers 2>/dev/null | wc -l)
  if (( n == 0 )); then
    oc apply -f - >/dev/null <<EOF || { fail "OperatorGroup create failed"; return 1; }
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: open-cluster-management-group
  namespace: $NS
spec:
  targetNamespaces:
  - $NS
EOF
    echo "   ✅ OperatorGroup open-cluster-management-group created"
  elif (( n > 1 )); then
    fail "$n OperatorGroups in $NS (TooManyOperatorGroups stops every CSV there); delete the extra one with the user's OK"; return 1
  else
    echo "   ✅ OperatorGroup present (kept)"
  fi
  if [[ "$PLACEMENT" == infra ]]; then cfg="{\"tolerations\":$TOL_JSON,\"nodeSelector\":$SEL_JSON}"; else cfg="{\"tolerations\":$TOL_JSON}"; fi
  if ! oc get sub "$PKG" -n "$NS" >/dev/null 2>&1; then
    ch="${ACM_CHANNEL:-$(oc get packagemanifest "$PKG" -n openshift-marketplace -o jsonpath='{.status.defaultChannel}' 2>/dev/null)}"
    [[ -n "$ch" ]] || { fail "no channel for $PKG (packagemanifest missing? set ACM_CHANNEL)"; return 1; }
    jq -n --arg ns "$NS" --arg pkg "$PKG" --arg ch "$ch" --argjson cfg "$cfg" \
      '{apiVersion:"operators.coreos.com/v1alpha1",kind:"Subscription",metadata:{name:$pkg,namespace:$ns},
        spec:{channel:$ch,name:$pkg,source:"redhat-operators",sourceNamespace:"openshift-marketplace",installPlanApproval:"Automatic",config:$cfg}}' \
      | oc apply -f - >/dev/null || { fail "Subscription create failed"; return 1; }
    echo "   ✅ Subscription $PKG created (channel $ch, Automatic)"
  else
    case "$PLACEMENT" in
      infra)  oc patch sub "$PKG" -n "$NS" --type merge -p "{\"spec\":{\"config\":$cfg}}" >/dev/null && echo "   ✅ Subscription config: infra nodeSelector + tolerations" || fail "Subscription patch failed" ;;
      revert) oc patch sub "$PKG" -n "$NS" --type merge -p '{"spec":{"config":{"nodeSelector":null}}}' >/dev/null && echo "   ✅ Subscription config: nodeSelector removed" || fail "Subscription patch failed" ;;
      *)      echo "   ✅ Subscription $PKG present (channel $(oc get sub "$PKG" -n "$NS" -o jsonpath='{.spec.channel}'), kept)" ;;
    esac
  fi
  wait_csv
}
ensure_mch() {
  if ! oc get mch "$MCH" -n "$NS" >/dev/null 2>&1; then
    local spec="{\"tolerations\":$TOL_JSON,\"availabilityConfig\":\"Basic\"}"
    [[ "$PLACEMENT" == infra ]] && spec="{\"tolerations\":$TOL_JSON,\"availabilityConfig\":\"Basic\",\"nodeSelector\":$SEL_JSON}"
    jq -n --arg ns "$NS" --arg n "$MCH" --argjson spec "$spec" \
      '{apiVersion:"operator.open-cluster-management.io/v1",kind:"MultiClusterHub",metadata:{name:$n,namespace:$ns},spec:$spec}' \
      | oc apply -f - >/dev/null || { fail "MultiClusterHub create failed"; return 1; }
    echo "   ✅ MultiClusterHub created (Basic, master/control-plane/infra tolerations)"
  else
    case "$PLACEMENT" in
      infra)  has_infra_sel .spec.nodeSelector mch "$MCH" -n "$NS" || { oc patch mch "$MCH" -n "$NS" --type merge -p "{\"spec\":{\"nodeSelector\":$SEL_JSON}}" >/dev/null && echo "   ✅ MultiClusterHub nodeSelector set"; } || fail "MCH patch failed" ;;
      revert) ! has_infra_sel .spec.nodeSelector mch "$MCH" -n "$NS" || { oc patch mch "$MCH" -n "$NS" --type merge -p '{"spec":{"nodeSelector":null}}' >/dev/null && echo "   ✅ MultiClusterHub nodeSelector removed"; } || fail "MCH patch failed" ;;
      *)      echo "   ✅ MultiClusterHub present" ;;
    esac
  fi
  wait_mch
}
ensure_search() {
  local dsc sc p=""
  dsc=$(default_sc); [[ -n "$dsc" ]] || { fail "no default StorageClass"; return 1; }
  for _ in $(seq 1 30); do oc get search search-v2-operator -n "$NS" >/dev/null 2>&1 && break; sleep 10; done
  oc get search search-v2-operator -n "$NS" >/dev/null 2>&1 || { fail "Search CR search-v2-operator not created after 300s"; return 1; }
  sc=$(search_sc)
  if [[ "$sc" != "$dsc" ]]; then
    oc patch search search-v2-operator -n "$NS" --type merge \
      -p "{\"spec\":{\"dbStorage\":{\"storageClassName\":\"$dsc\",\"size\":\"$SEARCH_SIZE\"}}}" >/dev/null \
      || { fail "Search dbStorage patch failed"; return 1; }
    echo "   ✅ Search dbStorage → $dsc $SEARCH_SIZE (the index rebuilds from the collectors)"
  fi
  for _ in $(seq 1 36); do p=$(pvc_phase "$dsc"); [[ "$p" == Bound ]] && break; sleep 5; done
  [[ "$p" == Bound ]] && echo "   ✅ PVC $dsc-search Bound" || fail "PVC $dsc-search ${p:-absent} after 180s"
}
apply_infra_extras() {
  local m c
  for _ in $(seq 1 30); do oc get addondeploymentconfig "$HS_ADC" -n "$ADC_NS" >/dev/null 2>&1 && break; sleep 10; done
  oc patch addondeploymentconfig "$HS_ADC" -n "$ADC_NS" --type merge \
    -p "{\"spec\":{\"nodePlacement\":{\"nodeSelector\":$SEL_JSON,\"tolerations\":$TOL_JSON}}}" >/dev/null \
    && echo "   ✅ ADC $HS_ADC nodePlacement" || fail "ADC $HS_ADC patch failed"
  jq -n --arg ns "$ADC_NS" --arg n "$ADC" --argjson sel "$SEL_JSON" --argjson tol "$TOL_JSON" \
    '{apiVersion:"addon.open-cluster-management.io/v1alpha1",kind:"AddOnDeploymentConfig",metadata:{name:$n,namespace:$ns},
      spec:{nodePlacement:{nodeSelector:$sel,tolerations:$tol}}}' | oc apply -f - >/dev/null \
    && echo "   ✅ ADC $ADC applied" || { fail "ADC $ADC apply failed"; return 1; }
  # local-cluster addons take the infra nodeSelector from the ManagedCluster but not the master/control-plane
  # tolerations; an ADC referenced from each ManagedClusterAddOn adds them.
  for m in $(local_mcas); do
    c=$(mca_cfg "$m")
    if [[ -z "$c" || "$c" == "$ADC_NS/$ADC" ]]; then
      oc patch managedclusteraddon "$m" -n local-cluster --type merge \
        -p "{\"spec\":{\"configs\":[{\"group\":\"addon.open-cluster-management.io\",\"resource\":\"addondeploymentconfigs\",\"namespace\":\"$ADC_NS\",\"name\":\"$ADC\"}]}}" >/dev/null \
        && echo "   ✅ addon $m → $ADC" || fail "addon $m patch failed"
    else
      echo "   ⚠️  addon $m already references '$c'; left unchanged"
    fi
  done
  # R11: hcp-cli-download has tolerations but no nodeSelector; the namespace selector gives it one.
  c=$(ns_sel "$ADC_NS")
  if [[ "$c" == "<unset>" || -z "$c" ]]; then
    oc annotate --overwrite ns "$ADC_NS" "openshift.io/node-selector=$MCE_NS_SEL" >/dev/null \
      && echo "   ✅ namespace $ADC_NS node-selector $MCE_NS_SEL" || fail "namespace $ADC_NS annotate failed"
  elif [[ "$c" != "$MCE_NS_SEL" ]]; then
    echo "   ⚠️  namespace $ADC_NS node-selector is '$c'; left unchanged"
  fi
  for m in $(hcp_pods without); do
    oc delete pod "$m" -n "$ADC_NS" --wait=false >/dev/null && echo "   ✅ pod $m recycled (gets the infra selector)" || fail "pod $m delete failed"
  done
}
revert_infra_extras() {
  local m
  if [[ "$(ns_sel "$ADC_NS")" == "$MCE_NS_SEL" ]]; then
    oc annotate ns "$ADC_NS" openshift.io/node-selector- >/dev/null && echo "   ✅ namespace $ADC_NS node-selector removed" || fail "namespace $ADC_NS annotate failed"
    for m in $(hcp_pods with); do
      oc delete pod "$m" -n "$ADC_NS" --wait=false >/dev/null && echo "   ✅ pod $m recycled (drops the infra selector)" || fail "pod $m delete failed"
    done
  fi
  for m in $(local_mcas); do
    [[ "$(mca_cfg "$m")" == "$ADC_NS/$ADC" ]] || continue
    oc patch managedclusteraddon "$m" -n local-cluster --type merge -p '{"spec":{"configs":null}}' >/dev/null \
      && echo "   ✅ addon $m config removed" || fail "addon $m patch failed"
  done
  if oc get addondeploymentconfig "$ADC" -n "$ADC_NS" >/dev/null 2>&1; then
    oc delete addondeploymentconfig "$ADC" -n "$ADC_NS" >/dev/null && echo "   ✅ ADC $ADC deleted" || fail "ADC $ADC delete failed"
  fi
  if has_infra_sel .spec.nodePlacement.nodeSelector addondeploymentconfig "$HS_ADC" -n "$ADC_NS"; then
    oc patch addondeploymentconfig "$HS_ADC" -n "$ADC_NS" --type merge -p '{"spec":{"nodePlacement":null}}' >/dev/null \
      && echo "   ✅ ADC $HS_ADC nodePlacement removed" || fail "ADC $HS_ADC patch failed"
  fi
}
remove_label_if_unused() {
  local u=""
  for _ in $(seq 1 30); do u=$(infra_selector_users); [[ -z "$u" ]] && break; sleep 10; done
  if [[ -n "$u" ]]; then
    echo "   ⚠️  node label $INFRA_KEY kept: pods in [$u] still select it (removing it would leave them Pending on restart)"
  elif label_present; then
    oc label nodes --all "${INFRA_KEY}-" >/dev/null && echo "   ✅ node label $INFRA_KEY removed" || fail "label removal failed"
  fi
}

if $CHECK; then
  run_check
  echo; [[ $PENDING -eq 0 ]] && echo "DRY_RUN_RESULT=CONVERGED" || echo "DRY_RUN_RESULT=PENDING"
  trace_end 2>/dev/null || true; exit 0
fi

echo; echo "=== Preflight ==="
guard || { fail "host memory guard tripped; free memory before installing ACM"; trace_end 2>/dev/null || true; exit 1; }
if [[ "$(mch_phase)" != Running ]]; then
  hr=$(pod_headroom)
  if (( hr < MIN_FREE_PODS )); then
    fail "pod headroom $hr < $MIN_FREE_PODS. Raise maxPods first: crc-post-setup-config (setup.sh --part 2 [--max-pods N])"
    trace_end 2>/dev/null || true; exit 1
  fi
  echo "   ✅ pod headroom $hr"
fi
trace_step 1 "preflight" "$FAIL" "" 2>/dev/null || true

if [[ "$PLACEMENT" == infra ]] && ! label_present; then
  oc label nodes --all "${INFRA_KEY}=" --overwrite >/dev/null && echo "   ✅ node label $INFRA_KEY set" || fail "node label failed"
fi
if [[ "$PLACEMENT" == revert ]]; then echo; echo "=== Revert addon placement ==="; revert_infra_extras; fi

echo; echo "=== Operator ==="; ensure_operator; trace_step 2 "operator" "$FAIL" "" 2>/dev/null || true
if [[ $FAIL -eq 0 ]]; then echo; echo "=== MultiClusterHub ==="; ensure_mch; trace_step 3 "multiclusterhub" "$FAIL" "" 2>/dev/null || true; fi
if [[ $FAIL -eq 0 ]]; then echo; echo "=== Search DB ==="; ensure_search; trace_step 4 "search" "$FAIL" "" 2>/dev/null || true; fi
if [[ $FAIL -eq 0 && "$PLACEMENT" == infra ]]; then
  echo; echo "=== Infra placement ==="; apply_infra_extras
  echo "   … waiting 60s for the addon agents to roll"; sleep 60
  g=$(gaps); [[ -z "$g" ]] && echo "   ✅ placement audit: no unexpected gaps" || { fail "placement audit gaps:"; sed 's/^/      /' <<<"$g"; }
  trace_step 5 "infra_placement" "$FAIL" "" 2>/dev/null || true
fi
if [[ $FAIL -eq 0 && "$PLACEMENT" == revert ]]; then
  echo; echo "=== Node label ==="; remove_label_if_unused; trace_step 5 "revert_placement" "$FAIL" "" 2>/dev/null || true
fi

echo
[[ $FAIL -eq 0 ]] && echo "✅ Done." || echo "❌ Not complete (see ❌/⏳ lines). Re-run is safe."
trace_end 2>/dev/null || true
exit "$FAIL"
