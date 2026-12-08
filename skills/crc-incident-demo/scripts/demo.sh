#!/usr/bin/env bash
# demo.sh — stage runner for the Incident Detection + Troubleshooting Panel demo on CRC.
#
# Scenario (namespace incident-demo): frontend calls backend every second.
# trigger pushes a bad DATABASE_URL to the backend ConfigMap and restarts it
# (strategy Recreate) → backend crash-loops, frontend logs 502 → three UWM
# alerts (warning) fire: crash loop and frontend 5xx (app metrics) plus a
# NetObserv network health alert (frontend → backend traffic not delivered)
# → the COO health analyzer groups them into one incident (Observe → Alerting
# → Incidents) → the Troubleshooting Panel walks from the alert to the pod,
# its logs (Loki), traces (Tempo), network flows (NOO) and metrics; the
# network alert also shows on Observe → Network Health, the app on a Perses
# dashboard. fix restores the config; the alerts resolve.
#
# Everything the demo deploys is generated here from scripts/app/*.py —
# no external source. Prerequisites are checked, never installed.
set -uo pipefail
# shellcheck source=/dev/null
source "$HOME/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-incident-demo" "1.1.1" 2>/dev/null || true

export CTX="${CTX:-crc-admin}"
oc_(){ oc --context "$CTX" "$@"; }
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TALK="$(dirname "$DIR")/references/talk-track.md"
LOG_SKILL="$HOME/.agents/skills/crc-logging-config/scripts/setup.sh"

NS=incident-demo
OTHER_DEMO_NS=ols-demo                 # crc-ols-demo — shares goose-loggen (D-D5)
COO_NS=openshift-cluster-observability-operator
LOG_NS=openshift-logging
OLS_NS=openshift-lightspeed
RULE=incident-demo-alerts
A_CRASH=IncidentDemoBackendCrashLooping
A_5XX=IncidentDemoFrontendErrors
A_NET=IncidentDemoBackendTrafficUndelivered     # NetObserv metrics, label netobserv="true" → Network Health
ALERT_RE="$A_CRASH|$A_5XX|$A_NET"
OTEL_NS=openshift-tracing                      # crc-tracing-config: collector 'otel', TempoMonolithic 'platform'
OTEL_EP="http://otel-collector.$OTEL_NS.svc:4318"
DASH=incident-demo                             # PersesDashboard (Observe → Dashboards (Perses))
IMAGE="registry.access.redhat.com/ubi9/python-312-minimal@sha256:d6a5232a1befc70acdb93ccdcc97202eeef53701bcbb90c5398f7006c68ca318"
GOOD_URL="postgres://orders@db.incident-demo.svc:5432/orders"
BAD_URL="postgres//orders@db.incident-demo.svc:5432/orders"   # missing ':' — the "bad config push"
TRIGGER_TIMEOUT="${TRIGGER_TIMEOUT:-180}"
INCIDENT_TIMEOUT="${INCIDENT_TIMEOUT:-600}"
RESOLVE_TIMEOUT="${RESOLVE_TIMEOUT:-600}"
LPORT="${LPORT:-19461}"; KPORT="${KPORT:-19462}"; NPORT="${NPORT:-19463}"; TPORT="${TPORT:-19464}"
PPORT="${PPORT:-19467}"                        # svc/perses (Perses API) — teardown removes the leftover project

usage(){
  cat <<'EOF'
usage: demo.sh <stage> [--dry-run]
  prep       check prerequisites (COO plugins incl. Perses, UWM, CLF includes incident-demo, FlowCollector +
             flow filters, tracing collector), deploy the healthy app (traced) + 3 alert rules + Perses
             dashboard, run crc-logging-config loggen + verify
  trigger    bad DATABASE_URL → backend crash-loops, frontend 502s (CRITICAL=yes: crash alert critical
             → creates an OLS AgenticRun); waits until the crash loop is visible
  fix        restore the config (and warning severity); waits until the frontend gets 200s again
  status     read-only: state, pods, alerts, incident map, AgenticRuns from this demo
  evidence   read-only: Loki ERROR / 502 lines, Tempo error spans, SYN-only flows, network health alert,
             korrel8r neighbours of the frontend pod (log, trace, netflow)
  reset      back to "ready" (healthy, namespace kept); lists — CONFIRM=yes applies
  teardown   delete namespace incident-demo, then its leftover Perses project (+ goose-loggen unless
             ols-demo is prepared); CONFIRM=yes
  walk       presenter guide: start card + the card for the current state (read-only)
  continue   run the one safe next step for the current state, then print the next card
EOF
  exit 2
}

STAGE="${1:-}"; [[ -n "$STAGE" ]] || usage; shift
DRY=""
for a in "$@"; do case "$a" in --dry-run) DRY=1 ;; *) usage ;; esac; done
PENDING=0; ERR=0

fail(){ echo "❌ $*"; trace_step 99 "fail" 1 "$*" 2>/dev/null || true; trace_end 2>/dev/null || true; exit 1; }
finish(){ trace_end 2>/dev/null || true; exit "${1:-0}"; }
plan(){ echo "  $*"; case "${1:0:1}" in "=") ;; "!") ERR=1 ;; *) PENDING=1 ;; esac; }
signal_of(){ grep -o 'DRY_RUN_RESULT=[A-Z]*' <<<"$1" | tail -1 | cut -d= -f2; }
dry_result(){
  echo
  if (( ERR )); then echo "DRY_RUN_RESULT=UNKNOWN"; finish 1; fi
  (( PENDING )) && echo "DRY_RUN_RESULT=PENDING" || echo "DRY_RUN_RESULT=CONVERGED"
  finish 0
}
self(){ bash "${BASH_SOURCE[0]}" "$@"; }
now_iso(){ date -u +%Y-%m-%dT%H:%M:%SZ; }
age_of(){ local s; s=$(( $(date +%s) - $(date -d "$1" +%s 2>/dev/null || date +%s) )); printf '%dm%02ds' $((s/60)) $((s%60)); }

# ---------------------------------------------------------------- manifests
indent(){ sed 's/^/    /' "$1"; }
rule_yaml(){  # rule_yaml <severity of the crash-loop alert>
  cat <<EOF
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: $RULE
  namespace: $NS
  labels: {app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
spec:
  groups:
  - name: $RULE
    rules:
    - alert: $A_CRASH
      # restarts + never ready: stable under the 2 min kube-state-metrics scrape on CRC/OCP 5
      # (waiting_reason CrashLoopBackOff alternates with terminated/Error and is missed)
      expr: (max by (namespace, pod, container) (kube_pod_container_status_restarts_total{namespace="$NS",container="backend"}) >= 2) and on (namespace, pod, container) (max by (namespace, pod, container) (kube_pod_container_status_ready{namespace="$NS",container="backend"}) == 0)
      for: 1m
      labels: {severity: $1, demo: incident-demo}
      annotations:
        summary: Backend pod is crash looping (incident demo)
        description: Pod {{ \$labels.pod }} in $NS restarted {{ \$value }}+ times and never became ready — check its logs for the startup error.
    - alert: $A_5XX
      expr: (sum by (namespace, pod) (rate(incident_demo_frontend_requests_total{namespace="$NS",code="502"}[1m])) / sum by (namespace, pod) (rate(incident_demo_frontend_requests_total{namespace="$NS"}[1m]))) > 0.5
      for: 1m
      labels: {severity: warning, demo: incident-demo}
      annotations:
        summary: Frontend returns 5xx for most calls (incident demo)
        description: Pod {{ \$labels.pod }} in $NS answers {{ \$value | humanizePercentage }} of calls with 502 (backend unreachable).
    - alert: $A_NET
      # NetObserv flow metrics. Their 'namespace' label is the flow's namespace, so UWM's enforced
      # namespace="$NS" keeps them. % of frontend → backend Service bytes that reach no backend pod:
      # measured ~0 % healthy (pod ingress ≥ Service egress), 100 % in the outage (pod ingress 0).
      expr: 100 * clamp_min(1 - ((sum by (DstK8S_Namespace) (rate(netobserv_workload_ingress_bytes_total{namespace="$NS",SrcK8S_OwnerName="frontend",DstK8S_OwnerName="backend",DstK8S_Type="Pod"}[2m])) or 0 * sum by (DstK8S_Namespace) (rate(netobserv_workload_egress_bytes_total{namespace="$NS",SrcK8S_OwnerName="frontend",DstK8S_OwnerName="backend",DstK8S_Type="Service"}[2m]))) / sum by (DstK8S_Namespace) (rate(netobserv_workload_egress_bytes_total{namespace="$NS",SrcK8S_OwnerName="frontend",DstK8S_OwnerName="backend",DstK8S_Type="Service"}[2m]))), 0) > 50
      for: 1m
      labels: {severity: warning, demo: incident-demo, netobserv: "true"}
      annotations:
        summary: Frontend traffic to the backend Service reaches no backend pod (incident demo)
        description: '{{ \$value | printf "%.0f" }}% of frontend → backend Service traffic in $NS is not delivered to a backend pod (NetObserv flows: SYN without reply).'
        netobserv_io_network_health: '{"namespaceLabels":["DstK8S_Namespace"],"threshold":"50","unit":"%","upperBound":"100","trafficLink":{"backAndForth":true}}'
EOF
}
dash_yaml(){  # PersesDashboard; panels use the default global datasource (Thanos Querier)
  local f='SrcK8S_OwnerName="frontend",DstK8S_OwnerName="backend"'
  cat <<EOF
apiVersion: perses.dev/v1alpha2
kind: PersesDashboard
metadata:
  name: $DASH
  namespace: $NS
  labels: {app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
spec:
  config:
    display: {name: "Incident demo — app and network"}
    duration: 30m
    refreshInterval: 15s
    layouts:
    - kind: Grid
      spec:
        display: {title: "Application (UWM metrics)"}
        items:
        - {x: 0, y: 0, width: 8, height: 7, content: {\$ref: "#/spec/panels/calls"}}
        - {x: 8, y: 0, width: 8, height: 7, content: {\$ref: "#/spec/panels/errors"}}
        - {x: 16, y: 0, width: 8, height: 7, content: {\$ref: "#/spec/panels/latency"}}
        - {x: 0, y: 7, width: 24, height: 6, content: {\$ref: "#/spec/panels/restarts"}}
    - kind: Grid
      spec:
        display: {title: "Network (NetObserv flow metrics)"}
        items:
        - {x: 0, y: 0, width: 12, height: 7, content: {\$ref: "#/spec/panels/netbytes"}}
        - {x: 12, y: 0, width: 12, height: 7, content: {\$ref: "#/spec/panels/undelivered"}}
    panels:
$(dash_panel calls "Frontend calls/s by code" "sum by (code) (rate(incident_demo_frontend_requests_total{namespace=\"$NS\"}[1m]))" "{{code}}")
$(dash_panel errors "Frontend 5xx ratio (%) — alert > 50" "100 * sum(rate(incident_demo_frontend_requests_total{namespace=\"$NS\",code=\"502\"}[1m])) / sum(rate(incident_demo_frontend_requests_total{namespace=\"$NS\"}[1m]))" "5xx %")
$(dash_panel latency "Backend call latency p95 (s)" "histogram_quantile(0.95, sum by (le, code) (rate(incident_demo_frontend_request_duration_seconds_bucket{namespace=\"$NS\"}[2m])))" "p95 {{code}}")
$(dash_panel restarts "Backend restarts (crash loop alert: ≥ 2 and never ready)" "max by (pod) (kube_pod_container_status_restarts_total{namespace=\"$NS\",container=\"backend\"})" "{{pod}}")
$(dash_panel netbytes "Frontend → backend bytes/s: sent to Service vs received by pods" "sum by (DstK8S_Type) (rate(netobserv_workload_egress_bytes_total{namespace=\"$NS\",$f,DstK8S_Type=\"Service\"}[1m])) or sum by (DstK8S_Type) (rate(netobserv_workload_ingress_bytes_total{namespace=\"$NS\",$f,DstK8S_Type=\"Pod\"}[1m]))" "{{DstK8S_Type}}")
$(dash_panel undelivered "Undelivered to backend pods (%) — network health alert > 50" "100 * clamp_min(1 - ((sum(rate(netobserv_workload_ingress_bytes_total{namespace=\"$NS\",$f,DstK8S_Type=\"Pod\"}[2m])) or 0 * sum(rate(netobserv_workload_egress_bytes_total{namespace=\"$NS\",$f,DstK8S_Type=\"Service\"}[2m]))) / sum(rate(netobserv_workload_egress_bytes_total{namespace=\"$NS\",$f,DstK8S_Type=\"Service\"}[2m]))), 0)" "undelivered %")
EOF
}
dash_panel(){  # dash_panel <id> <title> <promql> <legend>
  cat <<EOF
      $1:
        kind: Panel
        spec:
          display: {name: "$2"}
          plugin: {kind: TimeSeriesChart, spec: {}}
          queries:
          - kind: TimeSeriesQuery
            spec:
              plugin:
                kind: PrometheusTimeSeriesQuery
                spec: {query: '$3', seriesNameFormat: '$4'}
EOF
}
deploy_yaml(){  # deploy_yaml <name> <extra env yaml> <strategy> <template annotation>
  cat <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $1
  namespace: $NS
  labels: {app: $1, app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
spec:
  replicas: 1
  strategy: {type: $3}
  selector: {matchLabels: {app: $1}}
  template:
    metadata:
      labels: {app: $1, app.kubernetes.io/part-of: incident-demo}
      # code hash: a change to scripts/app/<name>.py rolls the pod (a ConfigMap update alone does not)
      annotations: {demo.agentfs/code: "$(cat "$DIR/app/$1.py" "$DIR/app/otlp.py" | sha256sum | cut -c1-12)"${4:+, $4}}
    spec:
      securityContext: {runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
      containers:
      - name: $1
        image: $IMAGE
        command: [python3, /app/$1.py]
        env:
        - {name: PYTHONUNBUFFERED, value: "1"}
        - {name: OTEL_EXPORTER_OTLP_ENDPOINT, value: "$OTEL_EP"}
        - {name: OTEL_SERVICE_NAME, value: "$1"}
        - name: POD_NAMESPACE
          valueFrom: {fieldRef: {fieldPath: metadata.namespace}}
$2
        ports: [{name: http, containerPort: 8080}]
        readinessProbe: {httpGet: {path: /healthz, port: http}, periodSeconds: 5}
        resources: {requests: {cpu: 10m, memory: 32Mi}, limits: {cpu: 200m, memory: 96Mi}}
        securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
        volumeMounts: [{name: app, mountPath: /app, readOnly: true}]
      volumes: [{name: app, configMap: {name: incident-demo-app}}]
---
apiVersion: v1
kind: Service
metadata:
  name: $1
  namespace: $NS
  labels: {app: $1, app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
spec:
  selector: {app: $1}
  ports: [{name: http, port: 8080, targetPort: http}]
EOF
}
app_yaml(){  # the healthy state (crash-loop alert severity: warning)
  cat <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $NS
  labels: {pod-security.kubernetes.io/enforce: restricted, crc.agentfs/purpose: incident-demo}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: incident-demo-app
  namespace: $NS
  labels: {app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
data:
  backend.py: |
$(indent "$DIR/app/backend.py")
  frontend.py: |
$(indent "$DIR/app/frontend.py")
  otlp.py: |
$(indent "$DIR/app/otlp.py")
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: backend-config
  namespace: $NS
  labels: {app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
data:
  DATABASE_URL: "$GOOD_URL"
---
EOF
  deploy_yaml backend "        - name: DATABASE_URL
          valueFrom: {configMapKeyRef: {name: backend-config, key: DATABASE_URL}}" Recreate "demo.agentfs/config: good"
  echo "---"
  deploy_yaml frontend "        - {name: BACKEND_URL, value: \"http://backend:8080/api/orders\"}" RollingUpdate ""
  cat <<EOF
---
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: frontend
  namespace: $NS
  labels: {app.kubernetes.io/part-of: incident-demo, crc.agentfs/purpose: incident-demo}
spec:
  selector: {matchLabels: {app: frontend}}
  endpoints: [{port: http, path: /metrics, interval: 15s}]
---
EOF
  dash_yaml
  echo "---"
  rule_yaml warning
}
app_diff(){  # plan lines for app_yaml vs the cluster
  local out rc=0 objs
  if ! oc_ get ns "$NS" >/dev/null 2>&1; then
    if app_yaml | oc_ apply --dry-run=client -f - >/dev/null 2>&1; then
      plan "+ namespace $NS: ConfigMaps incident-demo-app + backend-config, Deployments/Services frontend + backend (traces → $OTEL_EP), ServiceMonitor frontend, PersesDashboard $DASH, PrometheusRule $RULE ($A_CRASH, $A_5XX, $A_NET — warning)"
    else plan "! client-side validation of the demo manifests failed"; fi
    return
  fi
  out=$(app_yaml | oc_ diff -f - 2>&1) || rc=$?
  case $rc in
    0) plan "= demo app in $NS (healthy, matches the manifests)" ;;
    1) objs=$(grep -oE '^diff -u -N [^ ]*LIVE-[0-9]+/[^ ]+' <<<"$out" | sed 's#.*/##' | sort -u)
       for o in $objs; do plan "~ $o (back to the healthy manifest)"; done ;;
    *) plan "! oc diff failed (rc=$rc): $(head -c 240 <<<"$out")" ;;
  esac
}

# ---------------------------------------------------------------- cluster reads
TOKEN=""; THANOS=""
prom(){  # prom <promql> -> JSON result array; non-zero when thanos-querier is unreachable
  [[ -n "$TOKEN" ]] || TOKEN=$(oc_ whoami -t 2>/dev/null) || return 1
  [[ -n "$THANOS" ]] || THANOS=$(oc_ -n openshift-monitoring get route thanos-querier -o jsonpath='{.spec.host}' 2>/dev/null)
  [[ -n "$THANOS" ]] || return 1
  curl -sk --max-time 20 -G -H "Authorization: Bearer $TOKEN" "https://$THANOS/api/v1/query" \
    --data-urlencode "query=$1" 2>/dev/null | jq -ce '.data.result'
}
# Perses API: perses-operator creates a Perses project per namespace with CR
# dashboards; deleting the namespace removes the dashboard but not the project.
PBODY=""; PF_PERSES=""
perses(){  # perses <METHOD> <path> -> prints the HTTP code (000: no connection); body in $PBODY
  curl -sk --max-time 15 -o "$PBODY" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $TOKEN" \
    "https://localhost:$PPORT$2" 2>/dev/null || true
}
perses_up(){  # call in the parent shell; returns 1 when the API is unreachable
  [[ -n "$TOKEN" ]] || TOKEN=$(oc_ whoami -t 2>/dev/null) || return 1
  [[ -n "$PBODY" ]] || { PBODY=$(mktemp); trap 'kill "$PF_PERSES" 2>/dev/null; rm -f "$PBODY"' EXIT; }
  [[ "$(perses GET /api/v1/projects)" == 200 ]] && return 0
  # plain oc, not oc_: a backgrounded function makes $! the subshell, and killing it orphans oc
  oc --context "$CTX" -n "$COO_NS" port-forward svc/perses "$PPORT:8080" >/dev/null 2>&1 & PF_PERSES=$!
  for _ in $(seq 1 20); do sleep 0.5; [[ "$(perses GET /api/v1/projects)" == 200 ]] && return 0; done
  return 1
}
alerts_now(){ prom "ALERTS{namespace=\"$NS\",alertname=~\"$ALERT_RE\"}" \
  | jq -r '[.[] | "\(.metric.alertname)=\(.metric.alertstate)(\(.metric.severity))"] | unique | join(" ")'; }
mapped_now(){ prom "cluster_health_components_map{src_namespace=\"$NS\"}" \
  | jq -r '[.[] | "\(.metric.src_alertname)(layer=\(.metric.layer),component=\(.metric.component),group=\((.metric.group_id // "?")[0:8]))"] | unique | join(" ")'; }
demo_runs(){ oc_ -n "$OLS_NS" get agenticrun -o name 2>/dev/null | grep -E '/incidentdemo' | sed 's#.*/##' | tr '\n' ' ' | sed 's/ $//'; }
cm_field(){ oc_ -n "$NS" get cm backend-config -o jsonpath="$1" 2>/dev/null; }
rule_sev(){ oc_ -n "$NS" get prometheusrule "$RULE" -o jsonpath='{.spec.groups[0].rules[0].labels.severity}' 2>/dev/null; }
clf_ns(){ oc_ -n "$LOG_NS" get clusterlogforwarder collector -o jsonpath='{range .spec.inputs[*].application.includes[*]}{.namespace}{","}{end}' 2>/dev/null | sed 's/,$//'; }
frontend_pod(){ oc_ -n "$NS" get pod -l app=frontend --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
backend_restarts(){ oc_ -n "$NS" get pod -l app=backend -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}/{.items[0].status.containerStatuses[0].ready}' 2>/dev/null; }
console(){ oc_ whoami --show-console 2>/dev/null; }

# ---------------------------------------------------------------- state (walk / continue / status)
card_of(){ awk -v s="## $1" '$0==s{f=1;next} f&&/^## /{exit} f' "$TALK" | sed -e '/^[[:space:]]*$/d'; }
detect(){  # sets STATE WHY URL FIXED_AT TRIG_AT SEV ALERTS_NOW MAPPED_NOW
  [[ -f "$TALK" ]] || fail "talk track not found: $TALK"
  oc_ whoami >/dev/null 2>&1 || fail "cluster not reachable with context $CTX — cannot tell the demo state"
  local missing=() o firing=0 mapped=0 a
  URL=""; FIXED_AT=""; TRIG_AT=""; SEV=""; ALERTS_NOW=""; MAPPED_NOW=""
  if oc_ get ns "$NS" -o name >/dev/null 2>&1; then
    for o in deploy/frontend deploy/backend cm/backend-config cm/incident-demo-app servicemonitor/frontend "prometheusrule/$RULE" "persesdashboard/$DASH"; do
      oc_ -n "$NS" get "$o" -o name >/dev/null 2>&1 || missing+=("$o")
    done
  else missing+=("namespace/$NS"); fi
  if (( ${#missing[@]} )); then STATE=prep; WHY="missing: ${missing[*]}"; return 0; fi
  URL=$(cm_field '{.data.DATABASE_URL}')
  FIXED_AT=$(cm_field '{.metadata.annotations.demo\.agentfs/fixed-at}')
  TRIG_AT=$(cm_field '{.metadata.annotations.demo\.agentfs/triggered-at}')
  SEV=$(rule_sev)
  ALERTS_NOW=$(alerts_now) || fail "cannot query thanos-querier (route thanos-querier in openshift-monitoring) — state unknown"
  MAPPED_NOW=$(mapped_now) || fail "cannot query thanos-querier for cluster_health_components_map — state unknown"
  for a in "$A_CRASH" "$A_5XX" "$A_NET"; do
    [[ "$ALERTS_NOW" == *"$a=firing"* ]] && firing=$((firing + 1))
    [[ "$MAPPED_NOW" == *"$a("* ]] && mapped=$((mapped + 1))
  done
  if [[ "$URL" != "$GOOD_URL" ]]; then
    if (( firing == 3 && mapped == 3 )); then STATE=incident; WHY="backend config broken; all 3 alerts firing and grouped by the health analyzer"
    else STATE=triggered; WHY="backend config broken; alerts firing $firing/3, in the incident map $mapped/3"; fi
  elif [[ -n "$ALERTS_NOW" ]]; then STATE=fixing; WHY="config restored; demo alerts still active"
  elif [[ -n "$FIXED_AT" ]]; then STATE=resolved; WHY="config restored at $FIXED_AT; no demo alert active"
  else STATE=ready; WHY="prepared and healthy; no demo alert active"; fi
}
show_state(){  # show_state <label>
  local runs c card
  echo "🧭 $1: $STATE — $WHY"
  case "$STATE" in triggered|incident|fixing|resolved) [[ -n "$TRIG_AT" ]] && echo "   since trigger: $(age_of "$TRIG_AT")" ;; esac
  [[ -n "$ALERTS_NOW" ]] && echo "   alerts: $ALERTS_NOW"
  [[ -n "$MAPPED_NOW" ]] && echo "   incident map: $MAPPED_NOW"
  [[ "$SEV" == critical ]] && echo "   ⚠️  CRITICAL=yes is active: $A_CRASH is critical → OLS alerts adapter creates an AgenticRun"
  runs=$(demo_runs); [[ -n "$runs" ]] && echo "   AgenticRuns from this demo: $runs"
  echo
  card=$(card_of "$STATE"); [[ -n "$card" ]] || fail "no card for state '$STATE' in $TALK"
  echo "$card"
  c=$(console)
  [[ -n "$c" && "$STATE" != prep ]] && { echo; echo "🖥️  Incidents: $c/monitoring/incidents · Alerts: $c/monitoring/alerts · Dashboards (Perses): $c/monitoring/v2/dashboards · Traces: $c/observe/traces"
    echo "    Network Traffic: $c/netflow-traffic · Network Health: $c/network-health · Pods: $c/k8s/ns/$NS/pods"; }
  echo; echo "WALK_STATE=$STATE"
}

# ---------------------------------------------------------------- prep
prep_checks(){  # prints ✅/❌; returns 1 when anything is missing
  local bad=0 cur incl
  cur=$(oc config current-context 2>/dev/null)
  if [[ "$cur" == "$CTX" ]]; then echo "  ✅ oc current context $CTX (crc-logging-config uses it)"
  else echo "  ❌ oc current context is '$cur', expected $CTX — run: oc config use-context $CTX"; bad=1; fi
  if oc_ -n openshift-monitoring get cm cluster-monitoring-config -o jsonpath='{.data.config\.yaml}' 2>/dev/null | grep -qE '^enableUserWorkload:[[:space:]]*true' \
     && oc_ -n openshift-user-workload-monitoring get pod thanos-ruler-user-workload-0 >/dev/null 2>&1; then
    echo "  ✅ User Workload Monitoring enabled (thanos-ruler-user-workload-0)"
  else echo "  ❌ User Workload Monitoring off — crc-post-setup-config (ENABLE_UWM=true … --part 1)"; bad=1; fi
  if [[ "$(oc_ get uiplugin monitoring -o jsonpath='{.spec.monitoring.clusterHealthAnalyzer.enabled}' 2>/dev/null)" == true ]] \
     && [[ "$(oc_ -n "$COO_NS" get deploy health-analyzer -o jsonpath='{.status.availableReplicas}' 2>/dev/null)" -ge 1 ]] 2>/dev/null; then
    echo "  ✅ UIPlugin monitoring with clusterHealthAnalyzer (Observe → Alerting → Incidents)"
  else echo "  ❌ Incident Detection missing — crc-coo-config plugins (UIPlugin monitoring, clusterHealthAnalyzer)"; bad=1; fi
  if oc_ get uiplugin troubleshooting-panel >/dev/null 2>&1 && oc_ -n "$COO_NS" get svc korrel8r >/dev/null 2>&1; then
    echo "  ✅ UIPlugin troubleshooting-panel + korrel8r"
  else echo "  ❌ Troubleshooting Panel missing — crc-coo-config plugins"; bad=1; fi
  if [[ "$(oc_ get uiplugin monitoring -o jsonpath='{.spec.monitoring.perses.enabled}' 2>/dev/null)" == true ]] && oc_ get crd persesdashboards.perses.dev >/dev/null 2>&1; then
    echo "  ✅ Perses dashboards enabled (UIPlugin monitoring perses, CRD persesdashboards.perses.dev)"
  else echo "  ❌ Perses dashboards missing — crc-coo-config plugins (UIPlugin monitoring perses.enabled)"; bad=1; fi
  if oc_ -n "$OTEL_NS" get svc otel-collector >/dev/null 2>&1 && [[ "$(oc_ -n "$OTEL_NS" get tempomonolithic platform -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == True ]]; then
    echo "  ✅ Tracing: collector otel-collector.$OTEL_NS:4318 + TempoMonolithic platform Ready (Observe → Traces)"
  else echo "  ❌ Tracing missing — crc-tracing-config all (collector otel + TempoMonolithic platform in $OTEL_NS)"; bad=1; fi
  incl=$(clf_ns)
  if [[ ",$incl," == *",$NS,"* ]]; then echo "  ✅ ClusterLogForwarder collector includes $NS ($incl)"
  else echo "  ❌ ClusterLogForwarder collector does not include $NS (now: '${incl:-none}') — crc-logging-config: LOG_NAMESPACES=\"${incl:+$incl,}$NS\" … forwarder (this demo never edits the CLF)"; bad=1; fi
  if [[ "$(oc_ get flowcollector cluster -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == True ]]; then
    echo "  ✅ FlowCollector cluster Ready (network flows for the Troubleshooting Panel)"
  else echo "  ❌ FlowCollector cluster not Ready — crc-noo-config"; bad=1; fi
  # Flow filters (crc-noo-config FLOW_NAMESPACES/FLOW_TARGETS): entries for '' (all), Loki or Metrics must keep $NS
  local fl t sel
  fl=$(oc_ get flowcollector cluster -o jsonpath='{range .spec.processor.filters[*]}{.outputTarget}|{.query}{"\n"}{end}' 2>/dev/null || true)
  for t in Loki Metrics; do
    sel=$(grep -E "^($t)?\|" <<<"$fl" || true)
    if [[ -z "$sel" ]]; then echo "  ✅ $t: flows kept for all namespaces (no $t flow filter)"
    elif grep -q "K8S_Namespace=\"$NS\"" <<<"$sel"; then echo "  ✅ $t flow filter keeps $NS"
    else echo "  ❌ $t flow filter drops $NS — crc-noo-config: FLOW_NAMESPACES=<current list>,$NS … flowcollector (this demo never edits the FlowCollector)"; bad=1; fi
  done
  [[ -f "$LOG_SKILL" ]] || { echo "  ❌ crc-logging-config not found at $LOG_SKILL"; bad=1; }
  return $bad
}
log_skill(){ LOG_NAMESPACES="$(clf_ns)" bash "$LOG_SKILL" "$@"; }
stage_prep(){
  echo "== prep: prerequisites (checked, never installed)"
  prep_checks || { [[ -n "$DRY" ]] && { echo; echo "DRY_RUN_RESULT=UNKNOWN"; finish 1; }; fail "prerequisites missing — fix the ❌ items above (other skills), then prep again"; }
  local out sig
  if [[ -n "$DRY" ]]; then
    echo "== demo app (namespace $NS)"; app_diff
    echo "== logging pipeline check: crc-logging-config loggen --dry-run"
    out=$(log_skill loggen --dry-run 2>&1); sig=$(signal_of "$out")
    grep -E '^\s+[=+~!-] ' <<<"$out" | sed 's/^ */  /'
    case "$sig" in PENDING) PENDING=1 ;; CONVERGED) ;; *) plan "! crc-logging-config loggen dry run gave '${sig:-no signal}'" ;; esac
    echo "  … then crc-logging-config verify (read-only; waits until goose-loggen is 3 min old)"
    dry_result
  fi
  echo "== demo app (namespace $NS)"
  app_yaml | oc_ apply -f - | sed 's/^/  /' || fail "applying the demo manifests failed"
  trace_step 2 "app_applied" 0 "" 2>/dev/null || true
  echo "== logging pipeline check (crc-logging-config, LOG_NAMESPACES=$(clf_ns))"
  out=$(log_skill loggen --dry-run 2>&1); sig=$(signal_of "$out")
  case "$sig" in
    CONVERGED) echo "  = goose-loggen already running" ;;
    PENDING)   log_skill loggen || fail "crc-logging-config loggen failed" ;;
    *)         echo "$out"; fail "crc-logging-config loggen dry run gave '${sig:-no signal}' — not applied" ;;
  esac
  log_skill verify || fail "logging pipeline verify failed — fix logging before demoing logs"
  echo "== waiting for the demo app"
  oc_ -n "$NS" rollout status deploy/backend --timeout=180s || fail "backend not ready"
  oc_ -n "$NS" rollout status deploy/frontend --timeout=180s || fail "frontend not ready"
  trace_step 3 "prep_done" 0 "" 2>/dev/null || true
  echo "PREP_RESULT=OK"
}

# ---------------------------------------------------------------- trigger / fix
stage_trigger(){
  detect
  case "$STATE" in
    prep) [[ -n "$DRY" ]] && { plan "! not prepared ($WHY) — run prep first"; dry_result; }; fail "not prepared ($WHY) — run prep first" ;;
    triggered|incident) echo "  = backend config already broken (state $STATE) — not re-triggering"; [[ -n "$DRY" ]] && dry_result; finish 0 ;;
    fixing) [[ -n "$DRY" ]] && { plan "! demo alerts still active after the fix — wait for resolved (continue), then trigger"; dry_result; }
            fail "demo alerts still active after the fix — wait for resolved, then trigger" ;;
  esac
  if [[ -n "$DRY" ]]; then
    plan "~ ConfigMap backend-config DATABASE_URL → '$BAD_URL' (missing ':' — a bad config push)"
    plan "~ Deployment backend restarted (strategy Recreate → healthy pod stops first: real outage)"
    [[ "${CRITICAL:-}" == yes ]] && plan "~ PrometheusRule $RULE: $A_CRASH severity warning → critical (Alertmanager receiver Critical → OLS alerts adapter creates an AgenticRun)"
    dry_result
  fi
  local t start w
  oc_ -n "$NS" patch cm backend-config --type merge \
    -p "{\"data\":{\"DATABASE_URL\":\"$BAD_URL\"},\"metadata\":{\"annotations\":{\"demo.agentfs/triggered-at\":\"$(now_iso)\",\"demo.agentfs/fixed-at\":null}}}" >/dev/null \
    || fail "patching backend-config failed"
  if [[ "${CRITICAL:-}" == yes ]]; then
    rule_yaml critical | oc_ apply -f - >/dev/null || fail "setting $A_CRASH critical failed"
    echo "  ⚠️  $A_CRASH is critical for this run → an AgenticRun will appear in $OLS_NS (fix/reset set warning again)"
  fi
  oc_ -n "$NS" patch deploy backend -p '{"spec":{"template":{"metadata":{"annotations":{"demo.agentfs/config":"broken"}}}}}' >/dev/null \
    || fail "restarting backend failed"
  echo "  ✅ bad DATABASE_URL pushed, backend restarting"
  trace_step 2 "triggered" 0 "critical=${CRITICAL:-no}" 2>/dev/null || true
  t="$TRIGGER_TIMEOUT"; start=$SECONDS
  echo "⏳ waiting up to ${t}s for the backend crash loop and frontend 502s"
  while (( SECONDS - start < t )); do
    w=$(backend_restarts)   # "<restartCount>/<ready>"
    if [[ "${w%/*}" =~ ^[1-9] && "${w#*/}" == false ]] && oc_ -n "$NS" logs deploy/frontend --since=20s 2>/dev/null | grep -q -- '-> 502'; then
      echo "  ✅ after $((SECONDS - start))s: backend restarting (restarts=${w%/*}, never ready), frontend logging 502"
      oc_ -n "$NS" logs -l app=backend --previous --tail=1 2>/dev/null | sed 's/^/  backend │ /'
      oc_ -n "$NS" logs deploy/frontend --since=20s 2>/dev/null | grep -- '-> 502' | tail -1 | sed 's/^/  frontend│ /'
      echo "TRIGGERED_AT=$(cm_field '{.metadata.annotations.demo\.agentfs/triggered-at}')"
      finish 0
    fi
    sleep 5
  done
  fail "no crash loop after ${t}s — run status (backend restarts/ready: ${w:-no pod})"
}
stage_fix(){
  detect
  [[ "$STATE" == prep ]] && { [[ -n "$DRY" ]] && { plan "! not prepared ($WHY)"; dry_result; }; fail "not prepared ($WHY)"; }
  if [[ -n "$DRY" ]]; then app_diff; dry_result; fi
  local out rc=0 start
  out=$(app_yaml | oc_ diff -f - 2>&1) || rc=$?
  if [[ $rc -eq 0 ]]; then echo "  = backend already healthy (nothing to fix)"; finish 0; fi
  [[ $rc -eq 1 ]] || fail "oc diff failed (rc=$rc): $(head -c 240 <<<"$out")"
  app_yaml | oc_ apply -f - >/dev/null || fail "restoring the healthy manifests failed"
  oc_ -n "$NS" annotate cm backend-config --overwrite "demo.agentfs/fixed-at=$(now_iso)" >/dev/null
  echo "  ✅ DATABASE_URL restored ($GOOD_URL), backend restarting, $A_CRASH severity warning"
  oc_ -n "$NS" rollout status deploy/backend --timeout=180s | tail -1 | sed 's/^/  /' || fail "backend not ready after 180s"
  start=$SECONDS
  while (( SECONDS - start < 60 )); do
    oc_ -n "$NS" logs deploy/frontend --since=15s 2>/dev/null | grep -q -- '-> 200' && break; sleep 5
  done
  oc_ -n "$NS" logs deploy/frontend --tail=2 2>/dev/null | sed 's/^/  frontend│ /'
  trace_step 2 "fixed" 0 "" 2>/dev/null || true
  echo "  ℹ️  alerts resolve ~0.5–2 min after the fix (measured 35–102 s; kube-state-metrics is scraped every 2 min; the network alert follows its 2 min flow-rate window)"
}

# ---------------------------------------------------------------- status / evidence
stage_status(){
  detect
  echo "STATE=$STATE — $WHY"
  [[ "$STATE" == prep ]] && finish 0
  oc_ -n "$NS" get pods -o wide --no-headers 2>/dev/null | awk '{printf "  pod %-34s %-18s restarts=%s\n", $1, $3, $4}'
  echo "  DATABASE_URL: $URL $([[ "$URL" == "$GOOD_URL" ]] && echo '(good)' || echo '(BROKEN)')"
  echo "  $A_CRASH severity: ${SEV:-?}"
  echo "  alerts: ${ALERTS_NOW:-none}"
  echo "  incident map: ${MAPPED_NOW:-none}"
  echo "  AgenticRuns from this demo: $(demo_runs | grep . || echo none)"
  echo "  goose-loggen: $(oc_ -n goose get deploy goose-loggen -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null || echo 'not deployed')"
  [[ -n "$TRIG_AT" ]] && echo "  triggered at: $TRIG_AT ($(age_of "$TRIG_AT") ago)"
  [[ -n "$FIXED_AT" ]] && echo "  fixed at: $FIXED_AT"
  return 0
}
stage_evidence(){
  local pod pids=() rc
  pod=$(frontend_pod); [[ -n "$pod" ]] || fail "no running frontend pod in $NS — run prep"
  oc --context "$CTX" -n "$LOG_NS" port-forward svc/logging-loki-gateway-http "$LPORT:8080" >/dev/null 2>&1 & pids+=($!)
  oc --context "$CTX" -n "$COO_NS" port-forward svc/korrel8r "$KPORT:9443" >/dev/null 2>&1 & pids+=($!)
  oc --context "$CTX" -n netobserv port-forward svc/loki-gateway-http "$NPORT:8080" >/dev/null 2>&1 & pids+=($!)
  oc --context "$CTX" -n "$OTEL_NS" port-forward svc/tempo-platform-gateway "$TPORT:8080" >/dev/null 2>&1 & pids+=($!)
  # shellcheck disable=SC2064
  trap "kill ${pids[*]} 2>/dev/null || true" EXIT
  local p; for p in "$LPORT" "$KPORT" "$NPORT" "$TPORT"; do
    for _ in $(seq 1 20); do curl -sk -o /dev/null "https://localhost:$p" && break; sleep 0.5; done
  done
  [[ -n "$THANOS" ]] || THANOS=$(oc_ -n openshift-monitoring get route thanos-querier -o jsonpath='{.spec.host}' 2>/dev/null)
  echo "== evidence (what the Troubleshooting Panel, Traces, Network Traffic and Network Health show, measured)"
  TOKEN="$(oc_ whoami -t)" LPORT="$LPORT" KPORT="$KPORT" NPORT="$NPORT" TPORT="$TPORT" THANOS="$THANOS" A_NET="$A_NET" \
    NS="$NS" POD="$pod" WINDOW="${WINDOW:-30}" python3 "$DIR/evidence.py"; rc=$?
  [[ $rc -eq 0 ]] && echo "EVIDENCE_RESULT=PASS" || echo "EVIDENCE_RESULT=FAIL"
  finish "$rc"
}

# ---------------------------------------------------------------- reset / teardown
wait_resolved(){  # wait_resolved <timeout>
  local t="$1" start=$SECONDS a
  while (( SECONDS - start < t )); do
    a=$(alerts_now) || { echo "  ⚠️  thanos-querier unreachable"; return 1; }
    [[ -z "$a" ]] && { echo "  ✅ no demo alert active ($((SECONDS - start))s)"; return 0; }
    echo "  ⏳ [$((SECONDS - start))s] active: $a"; sleep 20
  done
  return 1
}
stage_reset(){
  detect
  [[ "$STATE" == prep ]] && { echo "  = not prepared ($WHY) — nothing to reset"; [[ -n "$DRY" ]] && dry_result; finish 0; }
  local runs; runs=$(demo_runs)
  echo "== reset → ready (namespace $NS, app, rules and goose-loggen stay)"
  app_diff
  [[ -n "$FIXED_AT$TRIG_AT" ]] && plan "~ clear the trigger/fix marks on backend-config"
  [[ -n "$ALERTS_NOW" ]] && plan "… wait up to ${RESOLVE_TIMEOUT}s for active alerts to resolve: $ALERTS_NOW"
  [[ -n "$runs" ]] && plan "- AgenticRun(s) in $OLS_NS (CRITICAL=yes): $runs"
  [[ -n "$DRY" ]] && dry_result
  (( PENDING )) || { echo "  ✅ already ready"; finish 0; }
  [[ "${CONFIRM:-}" == yes ]] || { echo; echo "❌ reset restores the healthy app${runs:+ and deletes AgenticRun(s) $runs}. Re-run with CONFIRM=yes after user approval."; finish 1; }
  app_yaml | oc_ apply -f - >/dev/null || fail "restoring the healthy manifests failed"
  oc_ -n "$NS" annotate cm backend-config demo.agentfs/fixed-at- demo.agentfs/triggered-at- >/dev/null 2>&1 || true
  oc_ -n "$NS" rollout status deploy/backend --timeout=180s | tail -1 | sed 's/^/  /'
  wait_resolved "$RESOLVE_TIMEOUT" || echo "  ⚠️  alerts still active after ${RESOLVE_TIMEOUT}s — walk shows 'fixing' until they resolve"
  runs=$(demo_runs)   # delete after the alerts resolve, else the adapter re-creates the run
  # shellcheck disable=SC2086
  [[ -n "$runs" ]] && oc_ -n "$OLS_NS" delete agenticrun $runs | sed 's/^/  /'
  trace_step 2 "reset" 0 "" 2>/dev/null || true
  echo "  ✅ reset done"
}
stage_teardown(){
  local runs loggen=keep out sig pdel=""
  runs=$(demo_runs)
  echo "== teardown"
  if oc_ get ns "$NS" >/dev/null 2>&1; then
    plan "- namespace $NS (app, alert rules, ServiceMonitor, Perses dashboard; its logs become unqueryable — Loki authorises per existing namespace)"
    [[ "$(rule_sev)" == critical || -n "$runs" ]] && plan "… first restore warning severity and wait for the demo alerts to resolve (else the adapter re-creates the run)"
  else plan "= namespace $NS absent"; fi
  [[ -n "$runs" ]] && plan "- AgenticRun(s) in $OLS_NS: $runs"
  if perses_up; then
    case "$(perses GET "/api/v1/projects/$NS")" in
      200) pdel=yes; plan "- Perses project $NS (left by perses-operator for the CR dashboard; it outlives the namespace)" ;;
      404) plan "= Perses project $NS absent" ;;
      *)   plan "! Perses API GET project $NS failed" ;;
    esac
  else plan "! cannot reach the Perses API (svc/perses in $COO_NS)"; fi
  if oc_ get ns "$OTHER_DEMO_NS" >/dev/null 2>&1; then
    plan "= goose-loggen kept (namespace $OTHER_DEMO_NS exists — crc-ols-demo still prepared)"
  else
    out=$(LOG_NAMESPACES="$(clf_ns)" bash "$LOG_SKILL" loggen-remove --dry-run 2>&1); sig=$(signal_of "$out")
    case "$sig" in
      PENDING) loggen=remove; plan "- Deployment goose-loggen in goose (crc-logging-config loggen-remove; no other demo prepared)" ;;
      CONVERGED) plan "= goose-loggen not deployed" ;;
      *) plan "! crc-logging-config loggen-remove dry run gave '${sig:-no signal}'" ;;
    esac
  fi
  plan "= kept: COO plugins, logging stack, CLF namespaces list, NOO (owned by their skills)"
  [[ -n "$DRY" ]] && dry_result
  (( ERR )) && fail "a check above failed (!) — nothing changed"
  (( PENDING )) || { echo "  ✅ nothing to tear down"; finish 0; }
  local what="namespace $NS"
  [[ -n "$pdel" ]] && what+=", Perses project $NS"
  [[ -n "$runs" ]] && what+=", AgenticRun(s) $runs"
  [[ "$loggen" == remove ]] && what+=", Deployment goose-loggen"
  [[ "${CONFIRM:-}" == yes ]] || { echo; echo "❌ teardown deletes $what. Re-run with CONFIRM=yes after user approval."; finish 1; }
  if oc_ get ns "$NS" >/dev/null 2>&1 && [[ "$(rule_sev)" == critical || -n "$runs" ]]; then
    app_yaml | oc_ apply -f - >/dev/null
    wait_resolved "$RESOLVE_TIMEOUT" || echo "  ⚠️  alerts still active — continuing"
    runs=$(demo_runs)
  fi
  # shellcheck disable=SC2086
  [[ -n "$runs" ]] && oc_ -n "$OLS_NS" delete agenticrun $runs | sed 's/^/  /'
  oc_ delete ns "$NS" --ignore-not-found --wait=true --timeout=180s | sed 's/^/  /' || fail "namespace $NS not deleted within 180s"
  if [[ -n "$pdel" ]]; then   # after the namespace: perses-operator recreates the project while the CR dashboard exists
    sleep 5   # let the operator drop the CR dashboard first
    out=$(perses DELETE "/api/v1/projects/$NS")
    if [[ "$out" =~ ^2 ]]; then echo "  ✅ Perses project $NS deleted (HTTP $out)"; else fail "deleting Perses project $NS gave HTTP $out"; fi
  fi
  if [[ "$loggen" == remove ]]; then
    CONFIRM=yes LOG_NAMESPACES="$(clf_ns)" bash "$LOG_SKILL" loggen-remove || fail "loggen-remove failed"
  fi
  trace_step 2 "teardown" 0 "" 2>/dev/null || true
  echo "  ✅ teardown done"
}

# ---------------------------------------------------------------- walk / continue
# walk is read-only (D-D4: it never resets; the resolved card names reset/teardown,
# which ask first). continue runs the ONE safe step for the state: prep, trigger,
# a read-only wait, or fix (the demo's own remediation); it never resets or deletes.
walk(){
  detect
  local intro; intro=$(card_of start); [[ -n "$intro" ]] && { echo "$intro"; echo; }
  show_state walk
  [[ -n "$DRY" ]] && echo "DRY_RUN_RESULT=CONVERGED"
  return 0
}
next_action(){
  case "$STATE" in
    prep) echo prep ;; ready) echo trigger ;; triggered) echo wait-incident ;;
    incident) echo fix ;; fixing) echo wait-resolved ;; *) echo none ;;
  esac
}
wait_state(){  # wait_state <timeout> <target-state...>
  local t="$1" start=$SECONDS last=""; shift
  echo "⏳ waiting up to ${t}s for: $*"
  while (( SECONDS - start < t )); do
    detect
    [[ "$STATE: $WHY $ALERTS_NOW" != "$last" ]] && { echo "  [$((SECONDS - start))s] $STATE — ${ALERTS_NOW:-no demo alert}"; last="$STATE: $WHY $ALERTS_NOW"; }
    for s in "$@"; do [[ "$STATE" == "$s" ]] && { echo "  ✅ $STATE after $((SECONDS - start))s"; return 0; }; done
    sleep 15
  done
  echo "  ⚠️  not there after ${t}s — continue again to keep waiting"; return 0
}
cont(){
  detect
  local act rc=0; act=$(next_action)
  if [[ "$act" == none ]]; then
    show_state continue
    echo "⏸️  continue stops here — the next step is the presenter's call (see Next above)"
    echo "CONTINUE_ACTION=none"
    [[ -n "$DRY" ]] && echo "DRY_RUN_RESULT=CONVERGED"
    finish 0
  fi
  echo "🧭 continue: $STATE → $act"
  echo "CONTINUE_ACTION=$act"
  if [[ -n "$DRY" ]]; then
    case "$act" in
      prep|trigger|fix) self "$act" --dry-run; finish $? ;;
      wait-incident) echo "  read-only: wait up to ${INCIDENT_TIMEOUT}s until both alerts fire and the health analyzer groups them — changes nothing" ;;
      wait-resolved) echo "  read-only: wait up to ${RESOLVE_TIMEOUT}s until the demo alerts resolve — changes nothing" ;;
    esac
    echo; echo "DRY_RUN_RESULT=PENDING"; finish 0
  fi
  case "$act" in
    prep|trigger|fix) self "$act"; rc=$? ;;
    wait-incident) wait_state "$INCIDENT_TIMEOUT" incident ;;
    wait-resolved) wait_state "$RESOLVE_TIMEOUT" resolved ready ;;
  esac
  trace_step 2 "continue_$act" "$rc" "state=$STATE" 2>/dev/null || true
  echo; [[ $rc -eq 0 ]] || echo "❌ continue: $act failed (exit $rc) — nothing else was run"
  echo "────────────────────────────────────────"
  detect; show_state continue
  finish "$rc"
}

# ---------------------------------------------------------------- dispatch
case "$STAGE" in
  prep)     stage_prep ;;
  trigger)  stage_trigger ;;
  fix)      stage_fix ;;
  status)   [[ -z "$DRY" ]] || usage; stage_status ;;
  evidence) [[ -z "$DRY" ]] || usage; stage_evidence ;;
  reset)    stage_reset ;;
  teardown) stage_teardown ;;
  walk)     walk ;;
  continue) cont ;;
  *)        usage ;;
esac
trace_step 1 "$STAGE" 0 "" 2>/dev/null || true
finish 0
