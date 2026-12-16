#!/usr/bin/env bash
# setup.sh — CRC post-setup configuration (orchestrates the skill's helper scripts)
#
# Parts:
#   1 monitoring — crc config flag, drop ClusterVersion monitoring overrides,
#                  retention config (../apply-monitoring-config.sh), wait for rollout
#   2 kubelet    — system-reserved MachineConfig (../apply-system-reserved.sh) and KubeletConfig
#                  crc-max-pods (../apply-max-pods.sh), applied while the master pool is paused so
#                  both share ONE MCD reboot; then wait for the MachineConfigPool. kubelet/crio are
#                  disabled at boot on this CRC image: if the API stays down >5 min after the reboot,
#                  exit 3 and the USER runs crcstop && crcstart (agents never run them themselves)
#   3 alerts     — dev-irrelevant silences (../silence-alerts.sh; needs Part 1) and
#                  AlertRelabelConfig drops + replacement AlertingRule (../alert-relabel-configs.yaml)
#   4 banner     — delete the "OpenShift Local … DON'T use it for production" console banner
#
# Usage: setup.sh [--part N] [--max-pods N] [--system-reserved-memory NGi] [--check|--dry-run]
#   --part N            Run only part N (1-4)
#   --max-pods N        Kubelet maxPods for Part 2 (default 350, range 100-500; env MAX_PODS)
#   --system-reserved-memory NGi
#                       Kubelet systemReserved memory for Part 2 (default 2Gi, range 1Gi-8Gi;
#                       env SR_MEMORY). 1Gi fires SystemMemoryExceedsReservation at ~270 pods
#   --check, --dry-run  Report per-part state, print DRY_RUN_RESULT=CONVERGED|PENDING, change nothing
#
# Prerequisites: oc logged in to the CRC cluster (eval $(crc oc-env))
# Exit: 0 ok · 1 cluster unreachable or a part failed · 2 usage · 3 API down after the Part 2 reboot
#       (ask the user to run crcstop && crcstart, then re-run --part 2)
set -uo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-post-setup-config" "1.9.1" 2>/dev/null || true

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PART=""; CHECK=false; FAIL=0; PENDING=0
BANNER="security-notice"
MC="99-z-crc-system-reserved-override"
KC="crc-max-pods"
MAX_PODS="${MAX_PODS:-350}"
SR_MEMORY="${SR_MEMORY:-2Gi}"
API_DOWN_MAX="${API_DOWN_MAX:-300}"   # seconds the API may stay down after the Part 2 reboot
PAUSED_BY_US=false; API_DOWN=false; REBOOTED=false
RENDER_BEFORE=""
# keep ARCS/RULE in sync with alert-relabel-configs.yaml and SILENCED_ALERTS with silence-alerts.sh
ARCS=("sno-drop-high-overall-cp-memory|HighOverallControlPlaneMemory" "sno-drop-etcd-high-fragmentation|etcdDatabaseHighFragmentationRatio")
RULE="sno-etcd-fragmentation-large"
SILENCED_ALERTS=(AlertmanagerReceiversNotConfigured HighOverallControlPlaneMemory etcdDatabaseHighFragmentationRatio)

while [[ $# -gt 0 ]]; do
  case "$1" in
    --part) PART="${2:-}"; shift 2 ;;
    --max-pods) MAX_PODS="${2:-}"; shift 2 ;;
    --system-reserved-memory) SR_MEMORY="${2:-}"; shift 2 ;;
    --check|--dry-run) CHECK=true; shift ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "Usage: setup.sh [--part N] [--max-pods N] [--system-reserved-memory NGi] [--check|--dry-run]" >&2; exit 2 ;;
  esac
done
[[ -z "$PART" || "$PART" =~ ^[1-4]$ ]] || { echo "Unknown part: $PART (use 1-4)" >&2; exit 2; }
[[ "$MAX_PODS" =~ ^[0-9]+$ ]] && (( MAX_PODS >= 100 && MAX_PODS <= 500 )) \
  || { echo "Invalid --max-pods: $MAX_PODS (use 100-500; CRC's /23 pod CIDR holds ~510 IPs)" >&2; exit 2; }
[[ "$SR_MEMORY" =~ ^[1-8]Gi$ ]] \
  || { echo "Invalid --system-reserved-memory: $SR_MEMORY (use 1Gi-8Gi)" >&2; exit 2; }
# keep in sync with apply-system-reserved.sh (cpu and ephemeral-storage are fixed there)
SR_WANT=("SYSTEM_RESERVED_MEMORY=$SR_MEMORY" "SYSTEM_RESERVED_CPU=500m" "SYSTEM_RESERVED_ES=1Gi")

command -v crc >/dev/null 2>&1 || [[ ! -x "$HOME/.local/bin/crc" ]] || export PATH="$HOME/.local/bin:$PATH"
if ! command -v oc >/dev/null 2>&1 && command -v crc >/dev/null 2>&1; then eval "$(crc oc-env 2>/dev/null)"; fi

echo "=== CRC Post-Setup Configuration ==="
if ! oc whoami >/dev/null 2>&1; then
  echo "❌ Cannot connect to the cluster. Run: eval \$(crc oc-env); oc login -u kubeadmin https://api.crc.testing:6443"
  trace_step 1 "check_connectivity" 1 "" 2>/dev/null || true; trace_end 2>/dev/null || true
  exit 1
fi
echo "✅ Connected as $(oc whoami) — $(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null)"
trace_step 1 "check_connectivity" 0 "" 2>/dev/null || true

state() { if [[ "$1" == ok ]]; then echo "   ✅ $2"; else echo "   ⏳ $2"; PENDING=1; fi; }

# ── state probes (read-only) ───────────────────────────────────────────
monitoring_overrides() {   # prints the overrides list without the two monitoring entries, or NONE
  oc get clusterversion version -o json 2>/dev/null | python3 -c '
import sys, json
ov = json.load(sys.stdin).get("spec", {}).get("overrides", []) or []
kept = [o for o in ov if not (o.get("name") == "cluster-monitoring-operator"
        or (o.get("kind") == "ClusterOperator" and o.get("name") == "monitoring"))]
print(json.dumps(kept) if len(kept) < len(ov) else "NONE")' 2>/dev/null || echo NONE
}
flag_on()       { crc config get enable-cluster-monitoring 2>/dev/null | grep -qx 'true\|.*: true'; }
retention_set() { oc get cm cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}' 2>/dev/null | grep -q 'retention: 24h'; }
uwm_live()      { oc get cm cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}' 2>/dev/null | grep -qE '^enableUserWorkload:[[:space:]]*true'; }
mc_ok()         {   # MC exists and writes the desired system-reserved values
  local body w
  body=$(oc get mc "$MC" -o json 2>/dev/null | python3 -c '
import json, sys, base64, urllib.parse
src = json.load(sys.stdin)["spec"]["config"]["storage"]["files"][0]["contents"]["source"]
h, d = src.split(",", 1)
print(base64.b64decode(d).decode() if ";base64" in h else urllib.parse.unquote(d))' 2>/dev/null) || return 1
  for w in "${SR_WANT[@]}"; do grep -qx "$w" <<<"$body" || return 1; done
}
kc_ok()         { [[ "$(oc get kubeletconfig "$KC" -o jsonpath='{.spec.kubeletConfig.maxPods}' 2>/dev/null)" == "$MAX_PODS" ]]; }
node_name()     { oc get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
live_max_pods() {   # the running kubelet's maxPods (configz), empty if unreadable
  oc get --raw "/api/v1/nodes/$(node_name)/proxy/configz" --request-timeout=15s 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["kubeletconfig"]["maxPods"])' 2>/dev/null
}
live_sr_memory() {  # the running kubelet's systemReserved memory (configz), empty if unreadable
  oc get --raw "/api/v1/nodes/$(node_name)/proxy/configz" --request-timeout=15s 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["kubeletconfig"]["systemReserved"]["memory"])' 2>/dev/null
}
mem_fit()       {   # prints "<requests Mi> <allocatable-after Mi>"; exit 1 if requests > 95% of allocatable after the change
  local node; node=$(node_name)
  { oc get node "$node" -o json; oc get pods -A --field-selector="spec.nodeName=$node,status.phase!=Succeeded,status.phase!=Failed" -o json; } 2>/dev/null \
    | python3 -c '
import json, sys, re
U = {"Ki": 2**10, "Mi": 2**20, "Gi": 2**30, "Ti": 2**40, "k": 1e3, "M": 1e6, "G": 1e9, "T": 1e12, "m": 1e-3, "": 1}
def q(v):
    n, u = re.fullmatch(r"([0-9.]+)([A-Za-z]*)", str(v)).groups(); return float(n) * U[u]
dec = json.JSONDecoder(); s = sys.stdin.read().lstrip(); node, i = dec.raw_decode(s); pods = dec.raw_decode(s[i:].lstrip())[0]
req = 0
for p in pods["items"]:
    c = sum(q(x.get("resources", {}).get("requests", {}).get("memory", 0)) for x in p["spec"]["containers"])
    ic = max([q(x.get("resources", {}).get("requests", {}).get("memory", 0)) for x in p["spec"].get("initContainers", [])] or [0])
    req += max(c, ic)
after = q(node["status"]["capacity"]["memory"]) - q(sys.argv[1]) - 100 * 2**20
print(int(req / 2**20), int(after / 2**20)); sys.exit(0 if req <= 0.95 * after else 1)' "$SR_MEMORY"
}
kc_mc_name()    {   # MachineConfig generated from the KubeletConfig
  oc get mc -o json 2>/dev/null | python3 -c '
import json, sys
for m in json.load(sys.stdin)["items"]:
    if any(o.get("kind") == "KubeletConfig" and o.get("name") == sys.argv[1] for o in m["metadata"].get("ownerReferences", [])):
        print(m["metadata"]["name"]); break' "$KC" 2>/dev/null
}
kc_mc_ok()      {   # generated MC already carries maxPods N
  local name; name=$(kc_mc_name); [[ -n "$name" ]] || return 1
  oc get mc "$name" -o json 2>/dev/null | python3 -c '
import json, sys, base64, urllib.parse
for f in json.load(sys.stdin)["spec"]["config"]["storage"]["files"]:
    if f["path"] == "/etc/kubernetes/kubelet.conf":
        h, d = f["contents"]["source"].split(",", 1)
        t = base64.b64decode(d).decode() if ";base64" in h else urllib.parse.unquote(d)
        sys.exit(0 if any(l.strip() in ("maxPods: " + sys.argv[1], "\"maxPods\": " + sys.argv[1] + ",") for l in t.splitlines()) else 1)
sys.exit(1)' "$MAX_PODS"
}
mcp_updated()   {
  local spec st upd
  spec=$(oc get mcp master -o jsonpath='{.spec.configuration.name}' --request-timeout=10s 2>/dev/null)
  st=$(oc get mcp master -o jsonpath='{.status.configuration.name}' --request-timeout=10s 2>/dev/null)
  upd=$(oc get mcp master -o jsonpath='{.status.conditions[?(@.type=="Updated")].status}' --request-timeout=10s 2>/dev/null)
  [[ -n "$spec" && "$spec" == "$st" && "$upd" == True ]]
}
unpause()       {
  $PAUSED_BY_US || return 0
  if oc patch mcp master --type merge -p '{"spec":{"paused":false}}' >/dev/null 2>&1; then
    echo "   ✅ MachineConfigPool master unpaused"
  else
    echo "   ❌ could not unpause MachineConfigPool master: oc patch mcp master --type merge -p '{\"spec\":{\"paused\":false}}'"; FAIL=1
  fi
  PAUSED_BY_US=false
}
trap unpause EXIT
trap 'unpause; exit 130' INT TERM
silenced()      {   # silenced <alertname>
  oc exec -n openshift-monitoring alertmanager-main-0 -c alertmanager -- curl -s 'http://localhost:9093/api/v2/silences' 2>/dev/null \
    | python3 -c 'import json,sys; a=sys.argv[1]; sys.exit(0 if any(s["status"]["state"]=="active" and any(m["name"]=="alertname" and m["value"]==a for m in s["matchers"]) for s in json.load(sys.stdin)) else 1)' "$1" 2>/dev/null
}
arc_set()       { oc get alertrelabelconfigs.monitoring.openshift.io "$1" -n openshift-monitoring >/dev/null 2>&1; }   # arc_set <name>
# Fully qualified: Loki also defines an AlertingRule kind; the short name may resolve to loki.grafana.com.
rule_set()      { oc get alertingrules.monitoring.openshift.io "$RULE" -n openshift-monitoring >/dev/null 2>&1; }
banner_present() { oc get consolenotification "$BANNER" >/dev/null 2>&1; }

# wait_rendered — while the pool is paused, wait until its target config holds both changes.
wait_rendered() {   # a NEW rendered config (≠ RENDER_BEFORE) that holds both changes
  local src gen name
  for _ in $(seq 1 60); do
    gen=$(kc_mc_name)
    src=$(oc get mcp master -o jsonpath='{.spec.configuration.source[*].name}' --request-timeout=10s 2>/dev/null)
    name=$(oc get mcp master -o jsonpath='{.spec.configuration.name}' --request-timeout=10s 2>/dev/null)
    if [[ -n "$gen" && -n "$name" && "$name" != "$RENDER_BEFORE" ]] && grep -qw -- "$MC" <<<"$src" && grep -qw -- "$gen" <<<"$src" && kc_mc_ok; then return 0; fi
    sleep 5
  done
  return 1
}

# wait_mcp — the MCD applies the new rendered config with a node reboot. On this CRC image kubelet
# and crio are disabled at boot (only a cold `crc start` starts them; `crc start` does nothing on a
# running VM), so the API does not come back by itself: after API_DOWN_MAX seconds of continuous
# downtime, stop with exit 3 and let the USER run crcstop && crcstart. Short API gaps are normal.
wait_mcp() {
  local down_since="" now
  echo "   ⏳ waiting for MachineConfigPool master (the MCD reboots the node; do NOT crcstop now; up to 20 min)…"
  for _ in $(seq 1 240); do
    if ! oc get --raw /readyz --request-timeout=10s >/dev/null 2>&1; then
      now=$(date +%s); down_since=${down_since:-$now}
      if (( now - down_since >= API_DOWN_MAX )); then
        echo "   ❌ API down for $(( now - down_since ))s (limit ${API_DOWN_MAX}s) after the MachineConfig reboot."
        echo "      This CRC image starts kubelet/crio only on a cold start. Ask the user to run: crcstop && crcstart"
        echo "      (agents: never run crcstart/crcstop yourself), then re-run: setup.sh --part 2"
        API_DOWN=true; FAIL=1; return 1
      fi
      sleep 5; continue
    fi
    down_since=""
    if mcp_updated; then
      echo "   ✅ MachineConfigPool master updated ($(oc get mcp master -o jsonpath='{.status.configuration.name}' 2>/dev/null))"
      return 0
    fi
    sleep 5
  done
  echo "   ❌ MachineConfigPool master not updated after 20 min (oc get mcp master; oc get node)"; FAIL=1
}

# ── parts ──────────────────────────────────────────────────────────────
run_part1() {
  echo; echo "=== Part 1: Enable Cluster Monitoring ==="
  if $CHECK; then
    flag_on && state ok "crc config enable-cluster-monitoring=true" || state no "crc config enable-cluster-monitoring not true"
    [[ "$(monitoring_overrides)" == NONE ]] && state ok "no ClusterVersion monitoring overrides" || state no "ClusterVersion still has the monitoring overrides (unmanaged)"
    retention_set && state ok "cluster-monitoring-config retention 24h" || state no "cluster-monitoring-config missing or without retention"
    if [[ "${ENABLE_UWM:-}" == true ]]; then
      uwm_live && state ok "User Workload Monitoring enabled" || state no "User Workload Monitoring requested (ENABLE_UWM=true) but not enabled"
    elif [[ "${ENABLE_UWM:-}" == false ]]; then
      uwm_live && state no "User Workload Monitoring enabled but ENABLE_UWM=false" || state ok "User Workload Monitoring disabled"
    else
      echo "   ℹ️  User Workload Monitoring: $(uwm_live && echo enabled || echo disabled) (preserved; set ENABLE_UWM=true|false to change)"
    fi
    return 0
  fi
  crc config set enable-cluster-monitoring true >/dev/null && echo "   ✅ crc config enable-cluster-monitoring=true" || { echo "   ❌ crc config set failed"; FAIL=1; }
  local kept; kept="$(monitoring_overrides)"
  if [[ "$kept" != NONE ]]; then
    oc patch clusterversion version --type=json -p "[{\"op\":\"replace\",\"path\":\"/spec/overrides\",\"value\":$kept}]" >/dev/null \
      && echo "   ✅ monitoring overrides removed" || { echo "   ❌ ClusterVersion patch failed"; FAIL=1; return 0; }
  else
    echo "   ✅ no monitoring overrides to remove"
  fi
  oc wait --for=jsonpath='{.status.phase}'=Active namespace/openshift-monitoring --timeout=300s >/dev/null || { echo "   ❌ openshift-monitoring not Active"; FAIL=1; return 0; }
  bash "$SKILL_DIR/apply-monitoring-config.sh" | sed 's/^/   /' || { echo "   ❌ apply-monitoring-config.sh failed"; FAIL=1; return 0; }
  echo "   ⏳ waiting for the monitoring stack (up to 15 min)…"
  for _ in $(seq 1 60); do oc get deploy/cluster-monitoring-operator -n openshift-monitoring >/dev/null 2>&1 && break; sleep 5; done
  oc rollout status deployment/cluster-monitoring-operator -n openshift-monitoring --timeout=300s >/dev/null 2>&1 \
    && echo "   ✅ cluster-monitoring-operator rolled out" || { echo "   ❌ cluster-monitoring-operator not ready"; FAIL=1; return 0; }
  for _ in $(seq 1 60); do oc get pod -l app.kubernetes.io/name=prometheus -n openshift-monitoring -o name 2>/dev/null | grep -q . && break; sleep 10; done
  oc wait --for=condition=Ready pod -l app.kubernetes.io/name=prometheus -n openshift-monitoring --timeout=600s >/dev/null 2>&1 \
    && echo "   ✅ prometheus Ready" || { echo "   ❌ prometheus pods not Ready"; FAIL=1; }
  for _ in $(seq 1 60); do oc get pod alertmanager-main-0 -n openshift-monitoring >/dev/null 2>&1 && break; sleep 10; done
  oc wait --for=condition=Ready pod/alertmanager-main-0 -n openshift-monitoring --timeout=300s >/dev/null 2>&1 \
    && echo "   ✅ alertmanager-main-0 Ready" || { echo "   ❌ alertmanager-main-0 not Ready"; FAIL=1; }
  if uwm_live; then
    for _ in $(seq 1 60); do oc get pod -l app.kubernetes.io/name=prometheus -n openshift-user-workload-monitoring -o name 2>/dev/null | grep -q . && break; sleep 10; done
    oc wait --for=condition=Ready pod -l app.kubernetes.io/name=prometheus -n openshift-user-workload-monitoring --timeout=600s >/dev/null 2>&1 \
      && echo "   ✅ User Workload Monitoring prometheus Ready" || { echo "   ❌ User Workload Monitoring prometheus not Ready"; FAIL=1; }
  fi
  trace_step 2 "enable_monitoring" "$FAIL" "" 2>/dev/null || true
}

run_part2() {
  echo; echo "=== Part 2: Tune Kubelet (system-reserved memory $SR_MEMORY + maxPods $MAX_PODS) ==="
  local live node pods paused fit
  if $CHECK; then
    mc_ok && state ok "MachineConfig $MC present (memory $SR_MEMORY, cpu 500m, ephemeral-storage 1Gi)" \
      || state no "MachineConfig $MC missing or not memory $SR_MEMORY, cpu 500m, ephemeral-storage 1Gi"
    kc_ok && state ok "KubeletConfig $KC maxPods $MAX_PODS" || state no "KubeletConfig $KC missing or maxPods ≠ $MAX_PODS"
    live=$(live_max_pods)
    [[ "$live" == "$MAX_PODS" ]] && state ok "kubelet configz maxPods $live" || state no "kubelet configz maxPods ${live:-unreadable} (want $MAX_PODS)"
    live=$(live_sr_memory)
    [[ "$live" == "$SR_MEMORY" ]] && state ok "kubelet configz systemReserved memory $live" \
      || state no "kubelet configz systemReserved memory ${live:-unreadable} (want $SR_MEMORY)"
    if fit=$(mem_fit); then echo "   ℹ️  memory requests ${fit% *}Mi fit in allocatable ${fit#* }Mi at systemReserved $SR_MEMORY"
    else echo "   ⚠️  memory requests ${fit% *}Mi exceed 95% of allocatable ${fit#* }Mi at systemReserved $SR_MEMORY (apply would refuse)"; fi
    return 0
  fi
  node=$(node_name)
  pods=$(oc get pods -A --field-selector="spec.nodeName=$node,status.phase!=Succeeded,status.phase!=Failed" --no-headers 2>/dev/null | wc -l)
  if (( MAX_PODS < pods + 20 )); then
    echo "   ❌ maxPods $MAX_PODS < $pods pods on $node + 20 headroom: pods would stay Pending after the reboot. Use a larger --max-pods."
    FAIL=1; return 0
  fi
  if ! mc_ok && ! fit=$(mem_fit); then
    echo "   ❌ memory requests ${fit% *}Mi > 95% of allocatable ${fit#* }Mi at systemReserved $SR_MEMORY: pods would stay Pending after the reboot. Use a smaller --system-reserved-memory."
    FAIL=1; return 0
  fi
  if mc_ok && kc_ok; then
    echo "   ✅ MachineConfig $MC and KubeletConfig $KC (maxPods $MAX_PODS) already as desired (no reboot)"
    live=$(live_max_pods)
    if mcp_updated && [[ "$live" == "$MAX_PODS" && "$(live_sr_memory)" == "$SR_MEMORY" ]]; then
      echo "   ✅ kubelet configz maxPods $live, systemReserved memory $SR_MEMORY"
    else wait_mcp; fi
    trace_step 3 "tune_kubelet" "$FAIL" "" 2>/dev/null || true
    return 0
  fi
  paused=$(oc get mcp master -o jsonpath='{.spec.paused}' 2>/dev/null)
  if [[ "$paused" == true ]]; then
    echo "   ❌ MachineConfigPool master is already paused (not by this skill). Unpause it first: oc patch mcp master --type merge -p '{\"spec\":{\"paused\":false}}'"
    FAIL=1; return 0
  fi
  oc patch mcp master --type merge -p '{"spec":{"paused":true}}' >/dev/null \
    || { echo "   ❌ could not pause MachineConfigPool master"; FAIL=1; return 0; }
  PAUSED_BY_US=true; echo "   ✅ MachineConfigPool master paused (both changes → one reboot)"
  RENDER_BEFORE=$(oc get mcp master -o jsonpath='{.spec.configuration.name}' 2>/dev/null)
  bash "$SKILL_DIR/apply-system-reserved.sh" "$SR_MEMORY" | sed 's/^/   /' || { echo "   ❌ apply-system-reserved.sh failed"; FAIL=1; unpause; return 0; }
  bash "$SKILL_DIR/apply-max-pods.sh" "$MAX_PODS" | sed 's/^/   /' || { echo "   ❌ apply-max-pods.sh failed"; FAIL=1; unpause; return 0; }
  if wait_rendered; then
    echo "   ✅ new rendered config holds $MC (memory $SR_MEMORY) and maxPods $MAX_PODS"
  else
    echo "   ❌ rendered config did not pick up both changes within 5 min (unpausing; a second reboot is possible)"; FAIL=1
  fi
  unpause; REBOOTED=true
  wait_mcp
  trace_step 3 "tune_kubelet" "$FAIL" "" 2>/dev/null || true
}

run_part3() {
  echo; echo "=== Part 3: Silence Dev-Irrelevant Alerts ==="
  local a e out
  if $CHECK; then
    for a in "${SILENCED_ALERTS[@]}"; do
      silenced "$a" && state ok "$a silenced" || state no "$a not silenced (needs Part 1)"
    done
    for e in "${ARCS[@]}"; do
      arc_set "${e%%|*}" && state ok "AlertRelabelConfig ${e%%|*} present" || state no "AlertRelabelConfig ${e%%|*} missing (drops ${e##*|})"
    done
    rule_set && state ok "AlertingRule $RULE present" || state no "AlertingRule $RULE missing (etcdDatabaseHighFragmentationLarge: <50% in use and DB > 1 GiB)"
    return 0
  fi
  if ! oc get pod alertmanager-main-0 -n openshift-monitoring >/dev/null 2>&1; then
    echo "   ❌ alertmanager-main-0 not found — run Part 1 first"; FAIL=1; return 0
  fi
  if out=$(oc apply -f "$SKILL_DIR/alert-relabel-configs.yaml" 2>&1); then
    while IFS= read -r a; do echo "   ✅ $a"; done <<<"$out"
  else
    echo "   ❌ alert-relabel-configs.yaml apply failed: $out"; FAIL=1
  fi
  bash "$SKILL_DIR/silence-alerts.sh" | sed 's/^/   /' || { echo "   ❌ silence-alerts.sh failed"; FAIL=1; }
  trace_step 4 "silence_alerts" "$FAIL" "" 2>/dev/null || true
}

run_part4() {
  echo; echo "=== Part 4: Remove Console Banner ==="
  if $CHECK; then
    banner_present && state no "consolenotification $BANNER present (would delete)" || state ok "no $BANNER banner"
    return 0
  fi
  if banner_present; then
    oc delete consolenotification "$BANNER" >/dev/null && echo "   ✅ consolenotification $BANNER deleted" || { echo "   ❌ delete failed"; FAIL=1; }
  else
    echo "   ✅ no $BANNER banner"
  fi
  trace_step 5 "remove_banner" "$FAIL" "" 2>/dev/null || true
}

if [[ -z "$PART" ]]; then
  run_part1; run_part2
  if $API_DOWN; then echo; echo "⏭️  Parts 3-4 skipped: the API is down."; else run_part3; run_part4; fi
else
  "run_part$PART"
fi

echo
if $CHECK; then
  [[ $PENDING -eq 0 ]] && echo "DRY_RUN_RESULT=CONVERGED" || echo "DRY_RUN_RESULT=PENDING"
else
  if $API_DOWN; then
    echo "⏸️  Waiting for the user: run crcstop && crcstart (agents never run them), then: setup.sh --part 2"
    trace_end 2>/dev/null || true
    exit 3
  elif [[ $FAIL -eq 0 ]]; then
    if $REBOOTED; then echo "✅ Done (Part 2 rebooted the node once)."; else echo "✅ Done."; fi
  else
    echo "❌ One or more parts failed (see above). Re-run is safe."
  fi
fi
trace_end 2>/dev/null || true
exit "$FAIL"
