#!/usr/bin/env bash
# PL-10 — fencing: Self Node Remediation agents on all six nodes + NodeHealthCheck per role (strategy §8.10, DEC-21).
# Type: 🔧 (cluster; creates two NodeHealthChecks — from here on an unhealthy node is rebooted automatically).
# --dry-run supported. ⛔ approval: automated remediation can reboot a node (RISK-13).
# Open (OI-15): SNR DaemonSet tolerations on the masters, watchdog per node, NHC control-plane behaviour.
# Pause NHC during planned maintenance (Part 11): oc patch nhc <name> --type merge -p '{"spec":{"pauseRequests":["sat-20"]}}'
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-10); man=$OPP_HOME/manifests/PL-10; mkdir -p "$man"
NS=openshift-workload-availability; TPL=self-node-remediation-automatic-strategy-template
DUR=${NHC_UNHEALTHY_SEC:-300}s
nhc() { printf -- '---\napiVersion: remediation.medik8s.io/v1alpha1\nkind: NodeHealthCheck\nmetadata:\n  name: %s\nspec:\n' "$1"
  printf '  selector:\n    matchExpressions:\n    - key: %s\n      operator: Exists\n  minHealthy: 51%%\n' "$2"
  printf '  remediationTemplate:\n    apiVersion: self-node-remediation.medik8s.io/v1alpha1\n    kind: SelfNodeRemediationTemplate\n    namespace: %s\n    name: %s\n' "$NS" "$TPL"
  printf '  unhealthyConditions:\n  - type: Ready\n    status: "False"\n    duration: %s\n  - type: Ready\n    status: Unknown\n    duration: %s\n' "$DUR" "$DUR"; }
{ nhc nhc-masters node-role.kubernetes.io/control-plane; nhc nhc-workers node-role.kubernetes.io/hypervisor; } >"$man/nhc.yaml"
jq -n '{spec:{customDsTolerations:[
  {key:"node-role.kubernetes.io/master",operator:"Exists",effect:"NoSchedule"},
  {key:"node-role.kubernetes.io/control-plane",operator:"Exists",effect:"NoSchedule"},
  {key:"node-role.kubernetes.io/infra",operator:"Exists",effect:"NoSchedule"}]}}' >"$man/snr-config-patch.json"
info "rendered $man/nhc.yaml (Ready False/Unknown for $DUR) and $man/snr-config-patch.json"
dry_check PL-10
need_pass OP-04 OD-05
N=$(wc -w <<<"$NODES")

# 1. SNR agents on all six nodes (patch the SelfNodeRemediationConfig tolerations only if needed, OI-15).
snr_ds() { oc get ds -n "$NS" -o json 2>/dev/null | jq -r '.items[] | select(.metadata.name | test("self-node-remediation")) | "\(.status.numberReady // 0)/\(.status.desiredNumberScheduled // 0)"' | head -1; }
snr_ok() { [[ $(snr_ds) == "$N/$N" ]]; }
snr_any() { [[ -n $(snr_ds) ]]; }
wait_until 600 15 snr_any || true
if ! snr_ok; then
  cfg=$(oc get selfnoderemediationconfig -n "$NS" -o name 2>/dev/null | head -1)
  if [[ -n $cfg ]] && oc patch "$cfg" -n "$NS" --type merge --patch-file "$man/snr-config-patch.json" >"$ev/snr-patch.txt" 2>&1; then
    info "SNR DaemonSet was '$(snr_ds)'; patched customDsTolerations on $cfg (OI-15)"
  else bad "SNR DaemonSet '$(snr_ds)' and no patchable SelfNodeRemediationConfig (see $ev/snr-patch.txt)"; fi
  wait_until 600 15 snr_ok || true
fi
snr_ok && ok "SNR agent DaemonSet $N/$N Ready (masters included)" || bad "SNR agent DaemonSet '$(snr_ds)' (want $N/$N) — OI-15"
oc get selfnoderemediationtemplate "$TPL" -n "$NS" >/dev/null 2>&1 && ok "SelfNodeRemediationTemplate $TPL present" || bad "SelfNodeRemediationTemplate $TPL missing in $NS"
# Watchdog per node (HPE iLO hpwdt or softdog). Without one SNR falls back to a software reboot (less reliable).
for n in $NODES; do node=$(nv "$n" NAME)
  wd=$(oc debug "node/$node" --quiet -- chroot /host bash -c 'ls /dev/watchdog* 2>/dev/null | head -1' </dev/null 2>/dev/null)
  [[ -n $wd ]] && ok "$node: watchdog device $wd" || info "$node: no /dev/watchdog — SNR uses software reboot; enable hpwdt or softdog (OI-15)"
done

# 2. ⛔ NodeHealthChecks (from here an unhealthy node is fenced automatically).
approve PL-10 "create NodeHealthChecks nhc-masters and nhc-workers (automatic reboot of a node NotReady for $DUR, RISK-13)"
oc apply -f "$man/nhc.yaml" >"$ev/apply.txt" 2>&1 && ok "NodeHealthChecks applied" || { bad "apply NodeHealthChecks (see $ev/apply.txt)"; finish PL-10; }
nhc_st() { oc get nhc "$1" -o jsonpath='{.status.phase} {.status.observedNodes} {.status.healthyNodes}' 2>/dev/null; }
for h in nhc-masters:"$(wc -w <<<"$MASTERS")" nhc-workers:"$(wc -w <<<"$WORKERS")"; do
  name=${h%%:*}; want=${h#*:}
  enabled() { [[ $(nhc_st "$name") == Enabled\ * ]]; }
  wait_until 300 15 enabled || true
  read -r ph obs hl <<<"$(nhc_st "$name")"
  [[ $ph == Enabled && $obs == "$want" && $hl == "$want" ]] && ok "NHC $name Enabled, $hl/$obs healthy" \
    || bad "NHC $name: phase '${ph:-none}', observed ${obs:-0}, healthy ${hl:-0} (want Enabled $want/$want)"
done
info "manual fallback (node confirmed powered off via iLO): oc adm taint node <node> node.kubernetes.io/out-of-service=nodeshutdown:NoExecute"
oc get nhc -o yaml >"$ev/nhc.yaml" 2>&1
finish PL-10
