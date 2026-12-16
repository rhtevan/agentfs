#!/usr/bin/env bash
# setup.sh — OpenShift GitOps + OpenShift Pipelines on CRC: Subscriptions (Automatic), console plugins
# enabled, optional infra placement (GitopsService runOnInfra, TektonConfig nodeSelector) and its revert.
#
# Usage: setup.sh [--check|--dry-run] [--infra-placement|--revert-placement]
#   --check, --dry-run   Report state, print DRY_RUN_RESULT=CONVERGED|PENDING, change nothing
#   --infra-placement    Also place operator and operand pods on infra nodes (SOP PL-08 / PL-09 test bed)
#   --revert-placement   Undo the infra placement; removes the node label only when no pod selects it
# Env: GITOPS_CHANNEL / PIPELINES_CHANNEL (default: package default channel)
# Exit: 0 ok · 1 failure (see ❌ lines) · 2 usage
set -uo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-gitops-pipelines-config" "1.0.0" 2>/dev/null || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
G_NS=openshift-gitops-operator; G_PKG=openshift-gitops-operator
P_NS=openshift-operators;       P_PKG=openshift-pipelines-operator-rh
PLUGINS=(gitops-plugin pipelines-console-plugin)
INFRA_KEY="node-role.kubernetes.io/infra"
AUDIT_NS=(openshift-gitops openshift-pipelines openshift-gitops-operator)
TOL_JSON='[{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]'
SEL_JSON='{"node-role.kubernetes.io/infra":""}'
CHECK=false; PLACEMENT=keep; FAIL=0; PENDING=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check|--dry-run) CHECK=true; shift ;;
    --infra-placement) PLACEMENT=infra; shift ;;
    --revert-placement) PLACEMENT=revert; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Usage: setup.sh [--check|--dry-run] [--infra-placement|--revert-placement]" >&2; exit 2 ;;
  esac
done
command -v jq >/dev/null 2>&1 || { echo "❌ jq not found (dnf install jq)"; exit 1; }
if ! command -v oc >/dev/null 2>&1 && command -v crc >/dev/null 2>&1; then eval "$(crc oc-env 2>/dev/null)"; fi

echo "=== CRC GitOps + Pipelines configuration (placement: $PLACEMENT) ==="
if ! oc whoami >/dev/null 2>&1; then
  echo "❌ Cannot connect to the cluster. Run: eval \$(crc oc-env); oc login -u kubeadmin https://api.crc.testing:6443"
  trace_end 2>/dev/null || true; exit 1
fi
echo "✅ Connected as $(oc whoami) — $(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null)"

state() { if [[ "$1" == ok ]]; then echo "   ✅ $2"; else echo "   ⏳ $2"; PENDING=1; fi; }
fail()  { echo "   ❌ $1"; FAIL=1; }

# ── read-only probes ──────────────────────────────────────────────────
csv_phase() { oc get csv -n "$1" -l "operators.coreos.com/$2.$1" -o jsonpath='{.items[0].status.phase}' 2>/dev/null; }   # <ns> <pkg>
csv_name()  { oc get csv -n "$1" -l "operators.coreos.com/$2.$1" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
sub_sel()   { oc get sub "$2" -n "$1" -o json 2>/dev/null | jq -e --arg k "$INFRA_KEY" '(.spec.config.nodeSelector // {}) | has($k)' >/dev/null; }
plugin_on() { oc get consoles.operator.openshift.io cluster -o json 2>/dev/null | jq -e --arg p "$1" '(.spec.plugins // []) | index($p) != null' >/dev/null; }
run_on_infra() { [[ "$(oc get gitopsservice cluster -o jsonpath='{.spec.runOnInfra}' 2>/dev/null)" == true ]]; }
gitops_sel()   { oc get gitopsservice cluster -o json 2>/dev/null | jq -e --arg k "$INFRA_KEY" '(.spec.nodeSelector // {}) | has($k)' >/dev/null; }
tekton_sel()   { oc get tektonconfig config -o json 2>/dev/null | jq -e --arg k "$INFRA_KEY" '(.spec.config.nodeSelector // {}) | has($k)' >/dev/null; }
tekton_ready() { [[ "$(oc get tektonconfig config -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == True ]]; }
label_present() { [[ -n "$(oc get nodes -l "$INFRA_KEY" -o name 2>/dev/null)" ]]; }
gaps() {   # placement gaps of the operands plus the pipelines operator pods in openshift-operators
  { bash "$SCRIPT_DIR/placement-audit.sh" "${AUDIT_NS[@]}"
    bash "$SCRIPT_DIR/placement-audit.sh" "$P_NS" | grep -E '/(openshift-pipelines-operator|tekton-operator-webhook)'; } \
    | grep -E 'sel=n|tol-master=n|tol-cp=n' | grep -v 'Job/'
}
infra_selector_users() {
  oc get pods -A -o json 2>/dev/null | jq -r --arg k "$INFRA_KEY" \
    '[.items[]|select(.status.phase=="Running" or .status.phase=="Pending")|select((.spec.nodeSelector // {})|has($k))|.metadata.namespace]|unique|join(" ")'
}

# ── check ─────────────────────────────────────────────────────────────
run_check() {
  local p g pl
  echo; echo "=== Install ==="
  p=$(csv_phase "$G_NS" "$G_PKG"); [[ "$p" == Succeeded ]] && state ok "GitOps CSV $(csv_name "$G_NS" "$G_PKG") Succeeded" || state no "GitOps CSV ${p:-absent}"
  p=$(csv_phase "$P_NS" "$P_PKG"); [[ "$p" == Succeeded ]] && state ok "Pipelines CSV $(csv_name "$P_NS" "$P_PKG") Succeeded" || state no "Pipelines CSV ${p:-absent}"
  tekton_ready && state ok "TektonConfig config Ready" || state no "TektonConfig config not Ready"
  for pl in "${PLUGINS[@]}"; do plugin_on "$pl" && state ok "console plugin $pl enabled" || state no "console plugin $pl not enabled (no menu in the console)"; done
  echo; echo "=== Placement ($PLACEMENT) ==="
  case "$PLACEMENT" in
    infra)
      label_present && state ok "node label $INFRA_KEY" || state no "no node has $INFRA_KEY"
      sub_sel "$G_NS" "$G_PKG" && state ok "GitOps Subscription nodeSelector" || state no "GitOps Subscription without infra nodeSelector"
      sub_sel "$P_NS" "$P_PKG" && state ok "Pipelines Subscription nodeSelector" || state no "Pipelines Subscription without infra nodeSelector"
      run_on_infra && state ok "GitopsService runOnInfra" || state no "GitopsService runOnInfra not true"
      gitops_sel && state ok "GitopsService nodeSelector (gitops-plugin)" || state no "GitopsService without infra nodeSelector (gitops-plugin)"
      tekton_sel && state ok "TektonConfig nodeSelector" || state no "TektonConfig without infra nodeSelector"
      g=$(gaps); [[ -z "$g" ]] && state ok "placement audit: no gaps" || { state no "placement audit gaps:"; sed 's/^/      /' <<<"$g"; } ;;
    revert)
      sub_sel "$G_NS" "$G_PKG" && state no "GitOps Subscription still has the infra nodeSelector" || state ok "GitOps Subscription without infra nodeSelector"
      sub_sel "$P_NS" "$P_PKG" && state no "Pipelines Subscription still has the infra nodeSelector" || state ok "Pipelines Subscription without infra nodeSelector"
      run_on_infra && state no "GitopsService runOnInfra still true" || state ok "GitopsService runOnInfra off"
      gitops_sel && state no "GitopsService still has the infra nodeSelector" || state ok "GitopsService without infra nodeSelector"
      tekton_sel && state no "TektonConfig still has the infra nodeSelector" || state ok "TektonConfig without infra nodeSelector"
      label_present && echo "   ℹ️  node label $INFRA_KEY kept while pods select it: $(infra_selector_users)" ;;
    keep)
      run_on_infra && echo "   ℹ️  infra placement is ON (check it with --infra-placement --check)" || echo "   ℹ️  infra placement is off" ;;
  esac
}

# ── apply ─────────────────────────────────────────────────────────────
ensure_sub() {   # <ns> <pkg> <channel-override>
  local ns=$1 pkg=$2 ch=$3 cfg
  if [[ "$PLACEMENT" == infra ]]; then cfg="{\"tolerations\":$TOL_JSON,\"nodeSelector\":$SEL_JSON}"; else cfg="{\"tolerations\":$TOL_JSON}"; fi
  if ! oc get sub "$pkg" -n "$ns" >/dev/null 2>&1; then
    ch="${ch:-$(oc get packagemanifest "$pkg" -n openshift-marketplace -o jsonpath='{.status.defaultChannel}' 2>/dev/null)}"
    [[ -n "$ch" ]] || { fail "no channel for $pkg (packagemanifest missing?)"; return 1; }
    jq -n --arg ns "$ns" --arg pkg "$pkg" --arg ch "$ch" --argjson cfg "$cfg" \
      '{apiVersion:"operators.coreos.com/v1alpha1",kind:"Subscription",metadata:{name:$pkg,namespace:$ns},
        spec:{channel:$ch,name:$pkg,source:"redhat-operators",sourceNamespace:"openshift-marketplace",installPlanApproval:"Automatic",config:$cfg}}' \
      | oc apply -f - >/dev/null || { fail "Subscription $pkg create failed"; return 1; }
    echo "   ✅ Subscription $pkg created (channel $ch, Automatic)"
  else
    case "$PLACEMENT" in
      infra)  oc patch sub "$pkg" -n "$ns" --type merge -p "{\"spec\":{\"config\":$cfg}}" >/dev/null && echo "   ✅ Subscription $pkg: infra nodeSelector + tolerations" || fail "Subscription $pkg patch failed" ;;
      revert) oc patch sub "$pkg" -n "$ns" --type merge -p '{"spec":{"config":{"nodeSelector":null}}}' >/dev/null && echo "   ✅ Subscription $pkg: nodeSelector removed" || fail "Subscription $pkg patch failed" ;;
      *)      echo "   ✅ Subscription $pkg present (channel $(oc get sub "$pkg" -n "$ns" -o jsonpath='{.spec.channel}'), kept)" ;;
    esac
  fi
}
wait_csv() {   # <ns> <pkg>
  local p=""
  for _ in $(seq 1 120); do p=$(csv_phase "$1" "$2"); [[ "$p" == Succeeded ]] && break; sleep 5; done
  [[ "$p" == Succeeded ]] && echo "   ✅ CSV $(csv_name "$1" "$2") Succeeded" || fail "$2 CSV not Succeeded after 600s (phase: ${p:-absent})"
}
ensure_operators() {
  local n
  oc get ns "$G_NS" >/dev/null 2>&1 || { oc create namespace "$G_NS" >/dev/null && echo "   ✅ namespace $G_NS created"; } || { fail "namespace $G_NS"; return 1; }
  n=$(oc get operatorgroup -n "$G_NS" --no-headers 2>/dev/null | wc -l)
  if (( n == 0 )); then
    printf 'apiVersion: operators.coreos.com/v1\nkind: OperatorGroup\nmetadata:\n  name: openshift-gitops-operator-group\n  namespace: %s\nspec: {}\n' "$G_NS" \
      | oc apply -f - >/dev/null && echo "   ✅ OperatorGroup openshift-gitops-operator-group created (AllNamespaces)" || { fail "OperatorGroup create failed"; return 1; }
  elif (( n > 1 )); then
    fail "$n OperatorGroups in $G_NS (TooManyOperatorGroups); ask the user which to delete"; return 1
  fi
  # Pipelines installs into openshift-operators and uses its existing global OperatorGroup; never add one there.
  n=$(oc get operatorgroup -n "$P_NS" --no-headers 2>/dev/null | wc -l)
  (( n == 1 )) || { fail "$P_NS has $n OperatorGroups (expected the single global-operators)"; return 1; }
  ensure_sub "$G_NS" "$G_PKG" "${GITOPS_CHANNEL:-}"
  ensure_sub "$P_NS" "$P_PKG" "${PIPELINES_CHANNEL:-}"
  [[ $FAIL -eq 0 ]] || return 1
  wait_csv "$G_NS" "$G_PKG"; wait_csv "$P_NS" "$P_PKG"
}
wait_operands() {
  local ok=false
  for _ in $(seq 1 60); do oc get gitopsservice cluster >/dev/null 2>&1 && { ok=true; break; }; sleep 5; done
  $ok && echo "   ✅ GitopsService cluster present" || fail "GitopsService cluster not created after 300s"
  for _ in $(seq 1 60); do tekton_ready && break; sleep 10; done
  tekton_ready && echo "   ✅ TektonConfig config Ready" || fail "TektonConfig config not Ready after 600s"
}
ensure_plugins() {
  local pl ops='[]'
  for pl in "${PLUGINS[@]}"; do
    for _ in $(seq 1 30); do oc get consoleplugin "$pl" >/dev/null 2>&1 && break; sleep 10; done
    oc get consoleplugin "$pl" >/dev/null 2>&1 || { fail "ConsolePlugin $pl not created after 300s"; continue; }
    plugin_on "$pl" && { echo "   ✅ console plugin $pl already enabled"; continue; }
    ops=$(jq -c --arg p "$pl" '. + [{"op":"add","path":"/spec/plugins/-","value":$p}]' <<<"$ops")
  done
  [[ "$ops" == '[]' ]] && return 0
  # JSON-patch append keeps every other enabled plugin; a merge patch would replace the whole list.
  if [[ "$(oc get consoles.operator.openshift.io cluster -o jsonpath='{.spec.plugins}' 2>/dev/null)" == "" ]]; then
    ops=$(jq -c '[{"op":"add","path":"/spec/plugins","value":[]}] + .' <<<"$ops")
  fi
  oc patch consoles.operator.openshift.io cluster --type=json -p "$ops" >/dev/null \
    && echo "   ✅ console plugins enabled: $(jq -r '[.[].value|strings]|join(", ")' <<<"$ops") (reload the browser)" \
    || fail "console plugin patch failed"
}
apply_placement() {
  case "$PLACEMENT" in
    infra)
      oc patch gitopsservice cluster --type merge -p "{\"spec\":{\"runOnInfra\":true,\"nodeSelector\":$SEL_JSON,\"tolerations\":$TOL_JSON}}" >/dev/null \
        && echo "   ✅ GitopsService runOnInfra + nodeSelector + tolerations" || fail "GitopsService patch failed"
      oc patch tektonconfig config --type merge -p "{\"spec\":{\"config\":{\"nodeSelector\":$SEL_JSON,\"tolerations\":$TOL_JSON}}}" >/dev/null \
        && echo "   ✅ TektonConfig nodeSelector + tolerations" || fail "TektonConfig patch failed" ;;
    revert)
      oc patch gitopsservice cluster --type merge -p '{"spec":{"runOnInfra":false,"nodeSelector":null,"tolerations":null}}' >/dev/null \
        && echo "   ✅ GitopsService runOnInfra off" || fail "GitopsService patch failed"
      oc patch tektonconfig config --type merge -p '{"spec":{"config":{"nodeSelector":null,"tolerations":null}}}' >/dev/null \
        && echo "   ✅ TektonConfig nodeSelector removed" || fail "TektonConfig patch failed" ;;
  esac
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

if [[ "$PLACEMENT" == infra ]] && ! label_present; then
  oc label nodes --all "${INFRA_KEY}=" --overwrite >/dev/null && echo "   ✅ node label $INFRA_KEY set" || fail "node label failed"
fi
echo; echo "=== Operators ==="; ensure_operators; trace_step 1 "operators" "$FAIL" "" 2>/dev/null || true
if [[ $FAIL -eq 0 ]]; then echo; echo "=== Operands ==="; wait_operands; trace_step 2 "operands" "$FAIL" "" 2>/dev/null || true; fi
if [[ $FAIL -eq 0 ]]; then echo; echo "=== Console plugins ==="; ensure_plugins; trace_step 3 "console_plugins" "$FAIL" "" 2>/dev/null || true; fi
if [[ $FAIL -eq 0 && "$PLACEMENT" != keep ]]; then
  echo; echo "=== Placement ($PLACEMENT) ==="; apply_placement
  echo "   … waiting 90s for the pods to roll"; sleep 90
  if [[ "$PLACEMENT" == infra ]]; then
    g=$(gaps); [[ -z "$g" ]] && echo "   ✅ placement audit: no gaps" || { fail "placement audit gaps:"; sed 's/^/      /' <<<"$g"; }
  else
    remove_label_if_unused
  fi
  trace_step 4 "placement" "$FAIL" "" 2>/dev/null || true
fi

echo
[[ $FAIL -eq 0 ]] && echo "✅ Done." || echo "❌ Not complete (see ❌ lines). Re-run is safe."
trace_end 2>/dev/null || true
exit "$FAIL"
