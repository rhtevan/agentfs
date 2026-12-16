#!/usr/bin/env bash
# PL-09 — OpenShift Pipelines: controllers on Nodes 1-3, TaskRun pods on Nodes 4-6 (strategy §8.9, DEC-22).
# Type: 🔧 (cluster; patches the TektonConfig; Pipelines controllers restart).  --dry-run supported.
# TaskRun pods run in user namespaces, which carry the cluster default node selector worker= (D1-02), so tenant
# builds never run on the masters (OI-07).
# R12: also enables the pipelines-console-plugin console plugin (CLI installs leave it off).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-09); man=$OPP_HOME/manifests/PL-09; mkdir -p "$man"
NS=openshift-pipelines
jq -n '{spec:{config:{nodeSelector:{"node-role.kubernetes.io/infra":""},tolerations:[
  {key:"node-role.kubernetes.io/master",operator:"Exists",effect:"NoSchedule"},
  {key:"node-role.kubernetes.io/control-plane",operator:"Exists",effect:"NoSchedule"},
  {key:"node-role.kubernetes.io/infra",operator:"Exists",effect:"NoSchedule"}]}}}' >"$man/tektonconfig-patch.json"
info "rendered $man/tektonconfig-patch.json"
dry_check PL-09
need_pass OP-04 D1-02

has() { oc get tektonconfig config >/dev/null 2>&1; }
wait_until 900 15 has || { bad "TektonConfig 'config' not found after 15 min — Pipelines operator installed? (OP-03)"; finish PL-09; }
oc patch tektonconfig config --type merge --patch-file "$man/tektonconfig-patch.json" >"$ev/patch.txt" 2>&1 \
  && ok "TektonConfig config: infra nodeSelector + master tolerations" || { bad "patch TektonConfig (see $ev/patch.txt)"; finish PL-09; }
ready() { [[ $(cond tektonconfig/config "" Ready) == True ]]; }
wait_until 1200 30 ready && ok "TektonConfig Ready" || bad "TektonConfig not Ready after 20 min"
settled() { [[ -z $(off_masters "$NS") ]]; }
wait_until 600 20 settled || true
off=$(off_masters "$NS" | paste -sd' ')
[[ -z $off ]] && ok "all $NS pods on Nodes 1-3" || bad "$NS pods off the masters: $off"
sel=$(oc get scheduler cluster -o jsonpath='{.spec.defaultNodeSelector}' 2>/dev/null)
[[ $sel == node-role.kubernetes.io/worker= ]] && ok "user namespaces default to Nodes 4-6 ($sel) — TaskRun pods cannot land on the masters" \
  || bad "scheduler defaultNodeSelector '$sel' — TaskRun pods could reach the masters (D1-02)"
# R12: OLM CLI installs never enable the operator's console plugin (the OperatorHub UI asks). Append it to
# consoles.operator.openshift.io/cluster with a JSON patch — a merge patch would replace the whole list.
PLUGIN=pipelines-console-plugin
pl_there() { oc get consoleplugin "$PLUGIN" >/dev/null 2>&1; }
pl_on() { oc get consoles.operator.openshift.io cluster -o json 2>/dev/null | jq -e --arg p "$PLUGIN" '(.spec.plugins // []) | index($p) != null' >/dev/null; }
if ! wait_until 600 15 pl_there; then bad "ConsolePlugin $PLUGIN not found after 10 min (R12)"
elif pl_on; then ok "console plugin $PLUGIN already enabled"
else
  ops='[{"op":"add","path":"/spec/plugins/-","value":"'"$PLUGIN"'"}]'
  oc get consoles.operator.openshift.io cluster -o json | jq -e '.spec.plugins' >/dev/null 2>&1 \
    || ops='[{"op":"add","path":"/spec/plugins","value":[]},'"${ops#[}"
  oc patch consoles.operator.openshift.io cluster --type json -p "$ops" >"$ev/plugin-patch.txt" 2>&1 \
    && pl_on && ok "console plugin $PLUGIN enabled (console pods restart)" || bad "enable console plugin $PLUGIN (see $ev/plugin-patch.txt)"
fi
finish PL-09
