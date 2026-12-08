#!/usr/bin/env bash
# shellcheck disable=SC2015  # 'probe && plan "=…" || plan "+…"' is safe: plan() always returns 0
# setup.sh — Cluster Observability Operator (COO) on CRC: operator install,
# UIPlugins (Monitoring, TroubleshootingPanel, Logging, DistributedTracing),
# status and teardown.
#
# Usage: setup.sh <stage> [--dry-run] [options]
#   install     Namespace, AllNamespaces OperatorGroup, Subscription, wait CSV.
#   plugins     UIPlugin 'monitoring' (perses + clusterHealthAnalyzer) and
#               'troubleshooting-panel' (korrel8r); 'logging' only when a
#               LokiStack exists; 'distributed-tracing' only when a Tempo
#               instance exists. Waits for Available AND workload rollout.
#   datasource  Default PersesGlobalDatasource 'thanos-querier-datasource'
#               (needed by Lightspeed show_timeseries and Perses dashboards);
#               verifies a query through the Perses proxy and restarts the
#               perses StatefulSet once if it hits the x509 CA race.
#   all         install + plugins + datasource (default when no stage is given).
#   status      Print current state (read-only).
#   incident-simulate  Simulated incident in INCIDENT_NS (default goose): a
#               crash-looping Deployment + a user PrometheusRule (needs User
#               Workload Monitoring). Waits until the alerts fire and appear in
#               cluster_health_components_map; queries korrel8r. CONFIRM=yes.
#   incident-clear     Delete the simulation objects. CONFIRM=yes.
#   teardown    Delete UIPlugins, Subscription, CSV, OperatorGroup, namespace
#               and the Retained Perses PV. Requires CONFIRM=yes.
#
# Options:
#   --dry-run               Report planned changes; prints
#                           DRY_RUN_RESULT=CONVERGED|PENDING (Rule 7 gate).
#   --no-troubleshooting    plugins: skip the troubleshooting-panel plugin.
#   --agent-navigation      plugins: set enableAgentNavigation=true (Dev Preview).
#   --check                 Alias for 'status' (v1.x compatibility).
#
# Environment:
#   LOKISTACK=<ns>/<name>   Logging plugin target (default: auto-detect first LokiStack).
#   COO_CHANNEL             Subscription channel (default: stable).
#   CONFIRM=yes             Required by 'teardown', 'incident-simulate', 'incident-clear'.
#   INCIDENT_NS=goose       Namespace for the incident simulation.
#
# Exit codes:
#   0 — success
#   1 — error (not connected, monitoring unavailable, timeout, OLM conflict,
#       teardown without CONFIRM=yes)
#   2 — usage error
#
# Verified: CRC 2.65.0 / OCP 5.0.0, COO v1.5.5 (AllNamespaces install mode only).

set -euo pipefail

# shellcheck source=/dev/null  # optional trace library, may be absent

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-coo-config" "2.2.5" 2>/dev/null || true

NS="openshift-cluster-observability-operator"
PKG="cluster-observability-operator"
CHANNEL="${COO_CHANNEL:-stable}"
SOURCE="redhat-operators"
CSV_TIMEOUT="${CSV_TIMEOUT:-300}"
PLUGIN_TIMEOUT="${PLUGIN_TIMEOUT:-300}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-300}"
GDS="thanos-querier-datasource"
THANOS_URL="https://thanos-querier.openshift-monitoring.svc.cluster.local:9091"
INCIDENT_NS="${INCIDENT_NS:-goose}"
INCIDENT_APP="goose-crashloop"
INCIDENT_RULE="goose-incident-test"
INCIDENT_TIMEOUT="${INCIDENT_TIMEOUT:-600}"

usage() { sed -n '2,45p' "$0"; }

STAGE=""; DRY=false; TSHOOT=true; AGENTNAV=false
for a in "$@"; do
  case "$a" in
    install|plugins|datasource|all|status|teardown|incident-simulate|incident-clear) [[ -z "$STAGE" ]] || { usage >&2; exit 2; }; STAGE="$a" ;;
    --check)              STAGE="status" ;;
    --dry-run)            DRY=true ;;
    --no-troubleshooting) TSHOOT=false ;;
    --agent-navigation)   AGENTNAV=true ;;
    -h|--help)            usage; exit 0 ;;
    *)                    echo "Unknown argument: $a" >&2; usage >&2; exit 2 ;;
  esac
done
STAGE="${STAGE:-all}"

die()  { echo "   ❌ $*"; trace_end 2>/dev/null || true; exit 1; }
PENDING=0
plan() { echo "   $*"; [[ "${1:0:1}" == "=" ]] || PENDING=1; }

# ── State probes ──────────────────────────────────────────────────────
ns_exists(){ oc get ns "$NS" >/dev/null 2>&1; }
ns_ok()    { [[ "$(oc get ns "$NS" -o jsonpath='{.metadata.labels.openshift\.io/cluster-monitoring}' 2>/dev/null)" == "true" ]]; }
og_count() { oc get operatorgroup -n "$NS" -o name 2>/dev/null | wc -l; }
og_targets(){ oc get operatorgroup "$PKG" -n "$NS" -o jsonpath='{.spec.targetNamespaces}' 2>/dev/null || true; }
og_exists(){ oc get operatorgroup "$PKG" -n "$NS" >/dev/null 2>&1; }
sub_ok()   { oc get subscription "$PKG" -n "$NS" >/dev/null 2>&1; }
csv_name() { oc get subscription "$PKG" -n "$NS" -o jsonpath='{.status.installedCSV}' 2>/dev/null || true; }
csv_phase(){ local c; c=$(csv_name); [[ -n "$c" ]] && oc get csv "$c" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true; }
crd_ok()   { oc get crd uiplugins.observability.openshift.io >/dev/null 2>&1; }
p_cond()   { oc get uiplugin "$1" -o jsonpath="{.status.conditions[?(@.type==\"$2\")].status}" 2>/dev/null || true; }
p_field()  { oc get uiplugin "$1" -o jsonpath="$2" 2>/dev/null || true; }

detect_lokistack() {
  if [[ -n "${LOKISTACK:-}" ]]; then echo "$LOKISTACK"; return; fi
  # Prefer openshift-logging. Never pick NOO's netobserv LokiStack: it holds
  # flows (tenant network), not logs, and sorts first once NOO is installed.
  local all
  all=$(oc get lokistacks.loki.grafana.com -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null || true)
  grep -m1 '^openshift-logging/' <<<"$all" || { grep -v '^netobserv/' <<<"$all" | head -1; } || true
}
detect_tempo() {
  local t
  for k in tempomonolithics.tempo.grafana.com tempostacks.tempo.grafana.com; do
    t=$(oc get "$k" -A -o jsonpath='{range .items[0]}{.metadata.namespace}/{.metadata.name}{end}' 2>/dev/null || true)
    [[ -n "$t" ]] && { echo "$t"; return 0; }
  done
  return 0   # no Tempo found is not an error (set -e safe)
}

precheck() {
  echo "1. Checking cluster..."
  oc whoami >/dev/null 2>&1 || die "Cannot connect to the cluster (oc whoami failed)."
  echo "   ✅ Connected as $(oc whoami); OCP $(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null || echo unknown)"
  local mon; mon=$(oc get co monitoring -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null || echo unknown)
  [[ "$mon" == "True" ]] || die "Cluster monitoring Available=$mon. Enable it first (crc-post-setup-config skill)."
  echo "   ✅ Cluster monitoring Available"
  trace_step 1 "precheck" 0 "" 2>/dev/null || true
}

# ── Stage: install ────────────────────────────────────────────────────
stage_install() {
  echo ""; echo "== install =="
  local modes
  modes=$(oc get packagemanifest -n openshift-marketplace -l catalog="$SOURCE" \
    -o jsonpath="{range .items[?(@.metadata.name==\"$PKG\")]}{.status.channels[?(@.name==\"$CHANNEL\")].currentCSVDesc.installModes[?(@.supported==true)].type}{end}" 2>/dev/null || true)
  [[ -n "$modes" ]] || die "Package $PKG channel $CHANNEL not found in catalog $SOURCE."
  [[ "$modes" == *AllNamespaces* ]] || die "Channel $CHANNEL lacks AllNamespaces (modes: $modes); script needs an update."
  echo "   Catalog $SOURCE/$CHANNEL install modes: $modes"

  if $DRY; then
    if ns_ok; then plan "= namespace $NS (labelled)"; else plan "+ namespace $NS (openshift.io/cluster-monitoring=true)"; fi
    if [[ "$(og_count)" -gt 1 ]]; then plan "! $(og_count) OperatorGroups in $NS — apply will stop"
    elif og_exists && [[ -z "$(og_targets)" ]]; then plan "= OperatorGroup $PKG (AllNamespaces)"
    elif og_exists; then plan "~ OperatorGroup $PKG: remove targetNamespaces '$(og_targets)'"
    else plan "+ OperatorGroup $PKG (AllNamespaces)"; fi
    if sub_ok; then plan "= Subscription $PKG"; else plan "+ Subscription $PKG ($SOURCE/$CHANNEL)"; fi
    if [[ "$(csv_phase)" == "Succeeded" ]]; then plan "= CSV $(csv_name) Succeeded"; else plan "… wait for CSV Succeeded"; fi
    return
  fi

  oc apply -f - <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $NS
  labels:
    openshift.io/cluster-monitoring: "true"
EOF
  local others
  others=$(oc get operatorgroup -n "$NS" -o name 2>/dev/null | grep -v "/$PKG\$" || true)
  [[ -z "$others" ]] || die "Other OperatorGroup(s) in $NS: $others — OLM needs exactly one. Remove them manually."
  if [[ -n "$(og_targets)" ]]; then
    echo "   ~ Removing targetNamespaces from OperatorGroup (COO supports AllNamespaces only)"
    oc patch operatorgroup "$PKG" -n "$NS" --type=json -p '[{"op":"remove","path":"/spec/targetNamespaces"}]'
  fi
  oc apply -f - <<EOF
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: $PKG
  namespace: $NS
spec:
  upgradeStrategy: Default
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: $PKG
  namespace: $NS
spec:
  channel: $CHANNEL
  installPlanApproval: Automatic
  name: $PKG
  source: $SOURCE
  sourceNamespace: openshift-marketplace
EOF
  echo "   Waiting for CSV (up to ${CSV_TIMEOUT}s)..."
  local deadline csv="" remain
  deadline=$(( $(date +%s) + CSV_TIMEOUT ))
  until [[ -n "$csv" ]] && oc get csv "$csv" -n "$NS" >/dev/null 2>&1; do
    (( $(date +%s) < deadline )) || die "Subscription never reported an installed CSV. Inspect: oc get subscription $PKG -n $NS -o yaml"
    sleep 5; csv=$(csv_name)
  done
  remain=$(( deadline - $(date +%s) )); (( remain > 10 )) || remain=10
  oc wait --for=jsonpath='{.status.phase}'=Succeeded csv/"$csv" -n "$NS" --timeout="${remain}s" >/dev/null \
    || die "CSV $csv phase=$(csv_phase). Inspect: oc get csv $csv -n $NS -o jsonpath='{.status.message}'"
  oc wait --for=condition=Established crd/uiplugins.observability.openshift.io --timeout=60s >/dev/null \
    || die "CRD uiplugins.observability.openshift.io not established."
  echo "   ✅ CSV $csv Succeeded"
  trace_step 2 "install" 0 "" 2>/dev/null || true
}

# ── Stage: plugins ────────────────────────────────────────────────────
# Desired plugin list: "name|type|yaml-spec-body"
desired_plugins() {
  echo "monitoring|Monitoring"
  $TSHOOT && echo "troubleshooting-panel|TroubleshootingPanel"
  local ls tp
  ls=$(detect_lokistack); [[ -n "$ls" ]] && echo "logging|Logging|$ls"
  tp=$(detect_tempo);     [[ -n "$tp" ]] && echo "distributed-tracing|DistributedTracing|$tp"
  return 0
}

plugin_yaml() {  # name type [target]
  local name=$1 type=$2 target=${3:-}
  cat <<EOF
apiVersion: observability.openshift.io/v1alpha1
kind: UIPlugin
metadata:
  name: $name
spec:
  type: $type
EOF
  case "$type" in
    Monitoring) cat <<'EOF'
  monitoring:
    perses:
      enabled: true
    clusterHealthAnalyzer:
      enabled: true
EOF
    ;;
    TroubleshootingPanel) cat <<EOF
  troubleshootingPanel:
    enableAgentNavigation: $AGENTNAV
EOF
    ;;
    Logging) cat <<EOF
  logging:
    lokiStack:
      namespace: ${target%%/*}
      name: ${target##*/}
EOF
    ;;
  esac
}

plugin_converged() {  # name type [target]
  local name=$1 type=$2 target=${3:-}
  [[ "$(p_cond "$name" Available)" == "True" ]] || return 1
  case "$type" in
    Monitoring) [[ "$(p_field "$name" '{.spec.monitoring.perses.enabled}/{.spec.monitoring.clusterHealthAnalyzer.enabled}')" == "true/true" ]] ;;
    TroubleshootingPanel) [[ "$(p_field "$name" '{.spec.troubleshootingPanel.enableAgentNavigation}')" == "$AGENTNAV" ]] \
                          || { [[ "$AGENTNAV" == false ]] && [[ -z "$(p_field "$name" '{.spec.troubleshootingPanel.enableAgentNavigation}')" ]]; } ;;
    Logging) [[ "$(p_field "$name" '{.spec.logging.lokiStack.namespace}/{.spec.logging.lokiStack.name}')" == "$target" ]] ;;
    *) return 0 ;;
  esac
}

wait_rollouts() {
  # UIPlugin Available=True is reported before its pods are Ready (observed on
  # COO v1.5.5), so also wait for every workload in the namespace.
  local w
  for w in $(oc get deploy,sts -n "$NS" -o name 2>/dev/null); do
    oc rollout status "$w" -n "$NS" --timeout="${ROLLOUT_TIMEOUT}s" >/dev/null \
      || die "$w did not roll out. Inspect: oc describe $w -n $NS"
  done
  echo "   ✅ All workloads in $NS rolled out"
}

stage_plugins() {
  echo ""; echo "== plugins =="
  if ! crd_ok; then
    if $DRY; then plan "… UIPlugin CRD appears after install"; else die "UIPlugin CRD missing — run the 'install' stage first."; fi
  fi
  local name type target
  local ls tp; ls=$(detect_lokistack); tp=$(detect_tempo)
  [[ -n "$ls" ]] || echo "   (logging plugin skipped: no LokiStack found — crc-logging-config)"
  [[ -n "$tp" ]] || echo "   (distributed-tracing plugin skipped: no Tempo instance found — crc-tracing-config)"
  $TSHOOT || echo "   (troubleshooting-panel skipped: --no-troubleshooting; an existing one is left untouched)"

  while IFS='|' read -r name type target; do
    [[ -n "$name" ]] || continue
    if $DRY; then
      if crd_ok && plugin_converged "$name" "$type" "$target"; then plan "= UIPlugin $name ($type) Available"
      else plan "+ UIPlugin $name ($type${target:+ → $target})"; fi
      continue
    fi
    echo "   Applying UIPlugin $name ($type${target:+ → $target})"
    plugin_yaml "$name" "$type" "$target" | oc apply -f - >/dev/null
    oc wait --for=condition=Available uiplugin/"$name" --timeout="${PLUGIN_TIMEOUT}s" >/dev/null \
      || die "UIPlugin $name not Available: $(p_field "$name" '{range .status.conditions[*]}{.type}={.status}({.reason}) {end}')"
    [[ "$(p_cond "$name" Degraded)" != "True" ]] || die "UIPlugin $name Degraded=True."
    echo "   ✅ $name Available, Degraded=$(p_cond "$name" Degraded)"
  done < <(desired_plugins)

  if ! $DRY; then
    wait_rollouts
    local cp; cp=$(oc get console.operator.openshift.io cluster -o jsonpath='{.spec.plugins}' 2>/dev/null)
    # Console plugins created by COO are owned by a UIPlugin (names vary, e.g. logging-view-plugin)
    for name in $(oc get consoleplugin -o jsonpath='{range .items[?(@.metadata.ownerReferences[0].kind=="UIPlugin")]}{.metadata.name}{"\n"}{end}' 2>/dev/null || true); do
      [[ "$cp" == *"\"$name\""* ]] && echo "   ✅ console plugin $name enabled" || echo "   ⚠️  console plugin $name not enabled in console.operator"
    done
  fi
  trace_step 3 "plugins" 0 "" 2>/dev/null || true
}

# ── Stage: status ─────────────────────────────────────────────────────
# ── Stage: datasource ─────────────────────────────────────────────────
gds_yaml() {
  cat <<EOF
apiVersion: perses.dev/v1alpha2
kind: PersesGlobalDatasource
metadata:
  name: $GDS
  labels:
    app.kubernetes.io/managed-by: crc-coo-config
spec:
  config:
    default: true
    display:
      name: Thanos Querier (cluster)
    plugin:
      kind: PrometheusDatasource
      spec:
        proxy:
          kind: HTTPProxy
          spec:
            url: $THANOS_URL
            secret: $GDS-secret
  client:
    tls:
      enable: true
      caCert:
        type: file
        certPath: /ca/service-ca.crt
EOF
}
gds_available() { [[ "$(oc get persesglobaldatasource "$GDS" -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null)" == "True" ]]; }

# perses_query → prints the HTTP body of vector(1) through the global datasource proxy
perses_query() {
  local port=18083 pf out
  oc port-forward -n "$NS" svc/perses "$port":8080 >/dev/null 2>&1 & pf=$!
  sleep 3
  out=$(curl -sk --max-time 30 -H "Authorization: Bearer $(oc whoami -t)" \
    "https://localhost:$port/proxy/globaldatasources/$GDS/api/v1/query?query=vector(1)" 2>&1 || true)
  kill "$pf" 2>/dev/null || true
  echo "$out"
}

stage_datasource() {
  echo ""; echo "== datasource =="
  if ! oc get perses perses -n "$NS" >/dev/null 2>&1; then
    $DRY && { plan "+ PersesGlobalDatasource $GDS (after 'plugins' creates the Perses instance)"; return 0; }
    die "Perses instance not found — run 'plugins' first (monitoring UIPlugin with perses.enabled)."
  fi
  local others; others=$(oc get persesglobaldatasource -o jsonpath="{range .items[?(@.spec.config.default==true)]}{.metadata.name}{'\n'}{end}" 2>/dev/null | grep -vx "$GDS" || true)
  [[ -z "$others" ]] || echo "   ⚠️  other default PersesGlobalDatasource(s): $others — Perses picks one arbitrarily"
  if $DRY; then
    if ! oc get persesglobaldatasource "$GDS" >/dev/null 2>&1; then plan "+ PersesGlobalDatasource $GDS (default → thanos-querier)"
    elif gds_yaml | oc diff -f - >/dev/null 2>&1; then plan "= PersesGlobalDatasource $GDS"
    else plan "~ PersesGlobalDatasource $GDS (differs; apply will update)"; fi
    gds_available && plan "= $GDS Available" || plan "… wait $GDS Available + proxy query"
    return 0
  fi
  gds_yaml | oc apply -f - >/dev/null || die "apply PersesGlobalDatasource failed."
  for _ in $(seq 1 30); do gds_available && break; sleep 5; done
  gds_available || die "$GDS not Available. Inspect: oc get persesglobaldatasource $GDS -o yaml"
  echo "   ✅ PersesGlobalDatasource $GDS Available (default)"
  local body; body=$(perses_query)
  if [[ "$body" == *x509* ]]; then
    # Known race: perses mounted the service CA before it was populated.
    echo "   ⚠️  x509 error through the proxy — restarting statefulset/perses once"
    oc rollout restart statefulset/perses -n "$NS" >/dev/null
    oc rollout status statefulset/perses -n "$NS" --timeout="${ROLLOUT_TIMEOUT}s" >/dev/null || die "perses did not roll out."
    body=$(perses_query)
  fi
  [[ "$body" == *'"status":"success"'* ]] || die "Query through Perses proxy failed: ${body:0:300}"
  echo "   ✅ Query vector(1) through /proxy/globaldatasources/$GDS succeeded"
  trace_step 5 "datasource" 0 "" 2>/dev/null || true
}

stage_status() {
  echo ""; echo "== status =="
  echo "   Namespace:      $(ns_exists && echo present || echo 'not found') (cluster-monitoring label: $(ns_ok && echo yes || echo no))"
  echo "   OperatorGroups: $(og_count) (targetNamespaces: '$(og_targets)')"
  echo "   Subscription:   $(sub_ok && echo present || echo 'not found')"
  echo "   CSV:            $(csv_name) phase=$(csv_phase)"
  if crd_ok; then
    oc get uiplugin -o jsonpath='{range .items[*]}   UIPlugin:       {.metadata.name} ({.spec.type}) Available={.status.conditions[?(@.type=="Available")].status} Degraded={.status.conditions[?(@.type=="Degraded")].status}{"\n"}{end}'
  else echo "   UIPlugin CRD:   not installed"; fi
  echo "   LokiStack:      $(detect_lokistack || true)"
  echo "   Tempo:          $(detect_tempo || true)"
  echo "   Global datasource: $(oc get persesglobaldatasource "$GDS" -o jsonpath='{.metadata.name} default={.spec.config.default} Available={.status.conditions[?(@.type=="Available")].status}' 2>/dev/null || echo 'not found')"
  ns_exists && oc get pods -n "$NS" --no-headers 2>/dev/null | awk '{printf "   Pod:            %s %s %s\n",$1,$2,$3}'
  return 0
}

# ── Stages: incident-simulate / incident-clear ────────────────────────
uwm_enabled() {
  oc get cm cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}' 2>/dev/null | grep -qE '^enableUserWorkload:[[:space:]]*true' \
    && oc get pod thanos-ruler-user-workload-0 -n openshift-user-workload-monitoring >/dev/null 2>&1
}
incident_yaml() {
  cat <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $INCIDENT_APP
  namespace: $INCIDENT_NS
  labels: {app: $INCIDENT_APP, app.kubernetes.io/managed-by: crc-coo-config, crc.agentfs/purpose: incident-simulation}
spec:
  replicas: 1
  selector: {matchLabels: {app: $INCIDENT_APP}}
  template:
    metadata:
      labels: {app: $INCIDENT_APP}
    spec:
      securityContext: {runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
      containers:
      - name: app
        image: registry.access.redhat.com/ubi9/ubi-minimal:latest
        command: ["/bin/sh", "-c"]
        args:
        - |
          echo "goose-crashloop starting ts=\$(date -u +%Y-%m-%dT%H:%M:%SZ) host=\$HOSTNAME"
          echo "ERROR connecting to database db.goose.svc:5432: connection refused (simulated by crc-coo-config)"
          sleep 5
          exit 1
        resources:
          requests: {cpu: 5m, memory: 16Mi}
          limits: {cpu: 50m, memory: 32Mi}
        securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: ["ALL"]}}
---
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: $INCIDENT_RULE
  namespace: $INCIDENT_NS
  labels: {app.kubernetes.io/managed-by: crc-coo-config, crc.agentfs/purpose: incident-simulation}
spec:
  groups:
  - name: $INCIDENT_RULE
    rules:
    - alert: GooseCrashLooping
      # restarts + never ready: kube-state-metrics is scraped every 2 min on OCP 5 and the pod alternates
      # terminated/Error and waiting/CrashLoopBackOff, so waiting_reason series are not captured
      expr: (max by (namespace, pod, container) (kube_pod_container_status_restarts_total{namespace="$INCIDENT_NS",container="app",pod=~"$INCIDENT_APP-.*"}) >= 2) and on (namespace, pod, container) (max by (namespace, pod, container) (kube_pod_container_status_ready{namespace="$INCIDENT_NS",container="app",pod=~"$INCIDENT_APP-.*"}) == 0)
      for: 2m
      labels: {severity: warning}
      annotations:
        summary: Pod is crash looping (simulated incident)
        description: Pod {{ \$labels.pod }} container {{ \$labels.container }} in $INCIDENT_NS restarted {{ \$value }}+ times and never became ready (CrashLoopBackOff).
    - alert: GooseDeploymentUnavailable
      expr: max by (namespace, deployment) (kube_deployment_status_replicas_unavailable{namespace="$INCIDENT_NS",deployment="$INCIDENT_APP"}) > 0
      for: 2m
      labels: {severity: critical}
      annotations:
        summary: Deployment has no available replicas (simulated incident)
        description: Deployment {{ \$labels.deployment }} in $INCIDENT_NS has {{ \$value }} unavailable replica(s).
EOF
}

# thanos_q <promql> → JSON result list (via port-forward to thanos-querier, user token)
thanos_q() {
  curl -sk --max-time 30 -G -H "Authorization: Bearer $(oc whoami -t)" \
    "https://localhost:19091/api/v1/query" --data-urlencode "query=$1" 2>/dev/null \
    | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["data"]["result"]))' 2>/dev/null || echo "[]"
}

# Python helpers kept in quoted heredocs (no shell escaping inside).
read -r -d '' PY_MAPPED <<'PY' || true
import json, sys
for r in json.load(sys.stdin):
    m = r["metric"]
    print("%s(sev=%s,layer=%s,component=%s,group=%s,silenced=%s)" % (m["src_alertname"], m.get("src_severity"),
          m.get("layer"), m.get("component"), m.get("group_id"), m.get("silenced")))
PY
read -r -d '' PY_K8R <<'PY' || true
import json, sys
try:
    g = json.load(sys.stdin)
    print("   korrel8r neighbours of GooseCrashLooping (depth 2): " +
          ", ".join("%s=%s" % (n["class"], n.get("count")) for n in g.get("nodes", [])))
except Exception as e:
    print("   ⚠️  korrel8r query failed: %s (informational)" % e)
PY

stage_incident_simulate() {
  echo ""; echo "== incident-simulate =="
  local ok=true
  uwm_enabled || { ok=false; $DRY && plan "! User Workload Monitoring not enabled — run: ENABLE_UWM=true bash ~/.agents/skills/crc-post-setup-config/scripts/setup.sh --part 1"; }
  oc get ns "$INCIDENT_NS" >/dev/null 2>&1 || { ok=false; $DRY && plan "! namespace $INCIDENT_NS missing"; }
  oc get deploy health-analyzer -n "$NS" >/dev/null 2>&1 || { ok=false; $DRY && plan "! health-analyzer missing — run 'plugins' (monitoring UIPlugin clusterHealthAnalyzer)"; }
  if $DRY; then
    oc get deploy "$INCIDENT_APP" -n "$INCIDENT_NS" >/dev/null 2>&1 && plan "= Deployment $INCIDENT_APP (crash-looping)" || plan "+ Deployment $INCIDENT_APP in $INCIDENT_NS (exits 1 every start)"
    oc get prometheusrule "$INCIDENT_RULE" -n "$INCIDENT_NS" >/dev/null 2>&1 && plan "= PrometheusRule $INCIDENT_RULE" || plan "+ PrometheusRule $INCIDENT_RULE (GooseCrashLooping warning, GooseDeploymentUnavailable critical; for 2m)"
    plan "… wait alerts firing + present in cluster_health_components_map (up to ${INCIDENT_TIMEOUT}s)"
    return 0
  fi
  $ok || die "Prerequisites missing (User Workload Monitoring, namespace $INCIDENT_NS, health-analyzer). Run with --dry-run for details."
  [[ "${CONFIRM:-}" == "yes" ]] || die "incident-simulate creates firing alerts (one critical). Re-run with CONFIRM=yes after user approval."
  incident_yaml | oc apply -f - >/dev/null || die "apply simulation objects failed."
  echo "   ✅ Deployment $INCIDENT_APP + PrometheusRule $INCIDENT_RULE applied in $INCIDENT_NS"
  local pf; oc port-forward -n openshift-monitoring svc/thanos-querier 19091:9091 >/dev/null 2>&1 & pf=$!
  trap 'kill $pf 2>/dev/null || true' RETURN
  sleep 3
  echo "   … waiting for alerts to fire (rule for: 2m; CrashLoopBackOff needs ~1–2 restarts first)"
  local deadline=$(( $(date +%s) + INCIDENT_TIMEOUT )) firing="" mapped=""
  while (( $(date +%s) < deadline )); do
    firing=$(thanos_q 'ALERTS{alertstate="firing",alertname=~"GooseCrashLooping|GooseDeploymentUnavailable"}' \
      | python3 -c 'import json,sys; print(" ".join(sorted({r["metric"]["alertname"] for r in json.load(sys.stdin)})))')
    mapped=$(thanos_q 'cluster_health_components_map{src_alertname=~"GooseCrashLooping|GooseDeploymentUnavailable"}' \
      | python3 -c "$PY_MAPPED")
    [[ "$firing" == *GooseCrashLooping* && "$firing" == *GooseDeploymentUnavailable* && "$mapped" == *GooseCrashLooping* && "$mapped" == *GooseDeploymentUnavailable* ]] && break
    sleep 20
  done
  echo "   Firing:  ${firing:-none}"
  echo "   Mapped:  ${mapped:-none}" | sed '2,$s/^/            /'
  [[ "$firing" == *GooseCrashLooping* && "$firing" == *GooseDeploymentUnavailable* ]] || die "Alerts did not fire within ${INCIDENT_TIMEOUT}s. Inspect: oc get prometheusrule -n $INCIDENT_NS; thanos-ruler-user-workload logs."
  [[ "$mapped" == *GooseCrashLooping* && "$mapped" == *GooseDeploymentUnavailable* ]] || die "Alerts fire but are not in cluster_health_components_map (health-analyzer does not see them)."
  echo "   ✅ Simulated incident detected by the health analyzer (Observe → Alerting → Incidents)"
  if oc get svc korrel8r -n "$NS" >/dev/null 2>&1; then
    local kpf; oc port-forward -n "$NS" svc/korrel8r 19445:9443 >/dev/null 2>&1 & kpf=$!
    sleep 3
    curl -sk --max-time 60 -H "Authorization: Bearer $(oc whoami -t)" -H 'Content-Type: application/json' \
      https://localhost:19445/api/v1alpha1/graphs/neighbours \
      -d '{"start":{"queries":["alert:alert:{\"alertname\":\"GooseCrashLooping\"}"]},"depth":2}' 2>/dev/null \
      | python3 -c "$PY_K8R"
    kill "$kpf" 2>/dev/null || true
  fi
  echo "   Clear with: CONFIRM=yes bash $0 incident-clear"
  trace_step 6 "incident_simulate" 0 "" 2>/dev/null || true
}

stage_incident_clear() {
  echo ""; echo "== incident-clear =="
  local objs; objs=$(oc get deploy,prometheusrule -n "$INCIDENT_NS" -l crc.agentfs/purpose=incident-simulation -o name 2>/dev/null || true)
  if $DRY; then
    for o in $objs; do plan "- $o ($INCIDENT_NS)"; done
    return 0
  fi
  [[ -n "$objs" ]] || { echo "   ✅ Nothing to clear"; return 0; }
  [[ "${CONFIRM:-}" == "yes" ]] || die "incident-clear deletes the simulation objects. Re-run with CONFIRM=yes."
  for o in $objs; do oc delete "$o" -n "$INCIDENT_NS" --ignore-not-found >/dev/null && echo "   ✅ deleted $o"; done
  echo "   (alerts resolve within ~1–5 min; the incident stays in Observe → Alerting → Incidents history)"
  trace_step 7 "incident_clear" 0 "" 2>/dev/null || true
}

# ── Stage: teardown ───────────────────────────────────────────────────
stage_teardown() {
  echo ""; echo "== teardown =="
  local pvs plugins csv
  plugins=$(crd_ok && oc get uiplugin -o name 2>/dev/null || true)
  csv=$(csv_name)
  pvs=$(oc get pv -o jsonpath="{range .items[?(@.spec.claimRef.namespace==\"$NS\")]}{.metadata.name}{\"\\n\"}{end}" 2>/dev/null || true)
  if $DRY; then
    oc get persesglobaldatasource "$GDS" >/dev/null 2>&1 && plan "- PersesGlobalDatasource $GDS (cluster-scoped)"
    for p in $plugins; do plan "- $p"; done
    sub_ok && plan "- Subscription $PKG"
    [[ -n "$csv" ]] && plan "- CSV $csv"
    og_exists && plan "- OperatorGroup $PKG"
    ns_exists && plan "- namespace $NS"
    for v in $pvs; do plan "- PV $v (Retain; claimed from $NS)"; done
    crd_ok && echo "   (COO CRDs are kept: deleting them would delete every Perses/UIPlugin CR cluster-wide)"
    return
  fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "teardown deletes COO, its UIPlugins and Perses data. Re-run with CONFIRM=yes."
  oc delete persesglobaldatasource "$GDS" --ignore-not-found 2>/dev/null || true
  for p in $plugins; do oc delete "$p" --wait=true --timeout=120s; done
  sub_ok && oc delete subscription "$PKG" -n "$NS"
  [[ -n "$csv" ]] && oc delete csv "$csv" -n "$NS" --ignore-not-found
  og_exists && oc delete operatorgroup "$PKG" -n "$NS"
  ns_exists && oc delete ns "$NS" --wait=true --timeout=300s
  for v in $pvs; do oc delete pv "$v" --ignore-not-found; done
  [[ -z "$pvs" ]] || echo "   ⚠️  hostpath data for deleted PVs may remain under /var/lib/csi-hostpath-data on the CRC VM"
  echo "   ✅ Teardown complete (CRDs kept)"
  trace_step 4 "teardown" 0 "" 2>/dev/null || true
}

# ── Main ──────────────────────────────────────────────────────────────
echo "=== COO setup: stage=$STAGE$($DRY && echo ' (dry-run)') ==="
precheck
case "$STAGE" in
  status)   stage_status ;;
  install)  stage_install ;;
  plugins)  stage_plugins ;;
  datasource) stage_datasource ;;
  all)      stage_install; stage_plugins; stage_datasource ;;
  teardown) stage_teardown ;;
  incident-simulate) stage_incident_simulate ;;
  incident-clear)    stage_incident_clear ;;
esac

if $DRY; then
  echo ""
  if [[ "$PENDING" -eq 0 ]]; then echo "DRY_RUN_RESULT=CONVERGED"; else echo "DRY_RUN_RESULT=PENDING"; fi
fi
echo ""
echo "=== Done ==="
trace_end 2>/dev/null || true
