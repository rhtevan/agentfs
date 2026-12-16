#!/usr/bin/env bash
# PL-08 — OpenShift GitOps: default Argo CD instance on Nodes 1-3 (strategy §8.8, DEC-22).
# Type: 🔧 (cluster; patches the GitopsService; Argo CD pods restart).  --dry-run supported.
# The default instance manages cluster configuration only (OI-07).
# R12: also enables the gitops-plugin console plugin (CLI installs leave it off).
# R13: runOnInfra puts the infra selector on the openshift-gitops pods but not on the gitops-plugin Deployment
# (openshift-gitops-operator namespace); spec.nodeSelector reaches it too (tested on CRC, GitOps 1.23, 2026-12-16).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-08); man=$OPP_HOME/manifests/PL-08; mkdir -p "$man"
NS=openshift-gitops
jq -n '{spec:{runOnInfra:true,nodeSelector:{"node-role.kubernetes.io/infra":""},tolerations:[
  {key:"node-role.kubernetes.io/master",operator:"Exists",effect:"NoSchedule"},
  {key:"node-role.kubernetes.io/control-plane",operator:"Exists",effect:"NoSchedule"},
  {key:"node-role.kubernetes.io/infra",operator:"Exists",effect:"NoSchedule"}]}}' >"$man/gitopsservice-patch.json"
info "rendered $man/gitopsservice-patch.json"
dry_check PL-08
need_pass OP-04

has() { oc get gitopsservice cluster >/dev/null 2>&1; }
wait_until 600 15 has || { bad "GitopsService 'cluster' not found after 10 min — openshift-gitops-operator installed? (OP-03)"; finish PL-08; }
oc patch gitopsservice cluster --type merge --patch-file "$man/gitopsservice-patch.json" >"$ev/patch.txt" 2>&1 \
  && ok "GitopsService cluster: runOnInfra + infra nodeSelector + master tolerations" || { bad "patch GitopsService (see $ev/patch.txt)"; finish PL-08; }
settled() { [[ -z $(off_masters "$NS") ]] && [[ -z $(oc get pods -n "$NS" --field-selector=status.phase=Pending -o name 2>/dev/null) ]]; }
wait_until 900 20 settled || true
for d in $(oc get deploy -n "$NS" -o name 2>/dev/null); do
  oc rollout status "$d" -n "$NS" --timeout=10m >/dev/null 2>&1 || bad "$NS/${d#*/} not rolled out"
done
off=$(off_masters "$NS" | paste -sd' ')
[[ -z $off ]] && ok "all $NS pods on Nodes 1-3" || bad "$NS pods off the masters: $off"
plugin_sel() { oc get deploy gitops-plugin -n openshift-gitops-operator -o json 2>/dev/null \
  | jq -e '(.spec.template.spec.nodeSelector // {}) | has("node-role.kubernetes.io/infra")' >/dev/null; }
wait_until 300 15 plugin_sel && ok "R13: gitops-plugin Deployment has the infra nodeSelector" \
  || bad "R13: gitops-plugin Deployment without the infra nodeSelector (oc get deploy gitops-plugin -n openshift-gitops-operator -o yaml)"
# R12: OLM CLI installs never enable the operator's console plugin (the OperatorHub UI asks). Append it to
# consoles.operator.openshift.io/cluster with a JSON patch — a merge patch would replace the whole list.
PLUGIN=gitops-plugin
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
oc get gitopsservice cluster -o yaml >"$ev/gitopsservice.yaml" 2>&1
finish PL-08
