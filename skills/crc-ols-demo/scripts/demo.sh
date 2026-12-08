#!/usr/bin/env bash
# demo.sh — stage runner for the OpenShift Lightspeed troubleshooting + NL dashboard demo on CRC.
#
# Scenario (namespace ols-demo): workload "cache" adds 1 MiB entries; trigger
# sets CACHE_MAX_ENTRIES=0 (eviction off) → memory grows until the 128Mi limit
# OOMKills it, repeatedly → alert OlsDemoCacheOOMKilled (warning) → incident.
#   Act 1: the presenter asks Lightspeed for the root cause (get_incidents →
#          korrel8r → logs) in the console chat.
#   Act 2: the presenter asks for a chart (show_timeseries) and clicks
#          "Add to dashboard"; dashboard-check finds the saved dashboard via
#          the Perses API (console saves are not PersesDashboard CRs). prep
#          creates Perses project ols-demo + an empty starter dashboard: the
#          button appears only once a dashboard exists.
#   fix sets a bound again; the alert resolves.
# rehearse runs both prompts through the OLS API (costs Opus tokens; tool
# approvals are denied, never approved). OLS providers/models are never touched.
set -uo pipefail
# shellcheck source=/dev/null
source "$HOME/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-ols-demo" "1.1.0" 2>/dev/null || true

export CTX="${CTX:-crc-admin}"
oc_(){ oc --context "$CTX" "$@"; }
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TALK="$(dirname "$DIR")/references/talk-track.md"
LOG_SKILL="$HOME/.agents/skills/crc-logging-config/scripts/setup.sh"
OLSTEST="$HOME/.agents/skills/crc-coo-ai/scripts/olstest.py"

NS=ols-demo
OTHER_DEMO_NS=incident-demo            # crc-incident-demo — shares goose-loggen (D-D5)
LOG_NS=openshift-logging
OLS_NS=openshift-lightspeed
MCP_NS=observability-mcp
RULE=ols-demo-alerts
A_OOM=OlsDemoCacheOOMKilled
IMAGE="registry.access.redhat.com/ubi9/python-312-minimal@sha256:d6a5232a1befc70acdb93ccdcc97202eeef53701bcbb90c5398f7006c68ca318"
GOOD_MAX=32
TRIGGER_TIMEOUT="${TRIGGER_TIMEOUT:-180}"
INCIDENT_TIMEOUT="${INCIDENT_TIMEOUT:-600}"
RESOLVE_TIMEOUT="${RESOLVE_TIMEOUT:-600}"
OPORT="${OPORT:-19465}"
PPORT="${PPORT:-19466}"                # local port for svc/perses (Perses API)
PERSES_NS=openshift-cluster-observability-operator
STARTER=ols-demo-starter               # empty Perses dashboard in project ols-demo (enables "Add to dashboard")
RUNS="${RUNS:-1}"
REHEARSE_ACT="${ACT:-all}"   # rehearse knob ACT=1|2, captured before detect() reuses ACT for the act mark
ACT1_Q="Investigate the current incident in the ols-demo namespace: find the incident, correlate the related objects and logs, and tell me the likely root cause."
ACT1_RE='(?s)(?=.*(oom|out of memory|memory limit))(?=.*(cache_max_entries|unbounded|evict))'
ACT2_Q="Chart the memory working set of the cache pod in namespace ols-demo over the last 30 minutes."

usage(){
  cat <<'EOF'
usage: demo.sh <stage> [--dry-run]
  prep             check prerequisites (COO plugins, UWM, CLF includes ols-demo, OLS MCP servers),
                   deploy the healthy cache + alert rule, Perses project ols-demo + empty starter
                   dashboard, run crc-logging-config loggen + verify
  trigger          CACHE_MAX_ENTRIES=0 → cache OOMKilled repeatedly (CRITICAL=yes: alert critical → AgenticRun)
  act2             mark Act 1 done (annotation only) → the card switches to the dashboard act
  dashboard-check  read-only: Perses dashboards (API) with panels saved since the trigger
  fix              CACHE_MAX_ENTRIES back to 32 (and warning severity); waits for a steady pod
  rehearse         read-only on the cluster: Act 1 + Act 2 prompts via the OLS API (RUNS=n; costs
                   Opus tokens; tool approvals are denied). ACT=1|2 runs one act only
  status           read-only: state, pod, alert, incident map, dashboards, AgenticRuns
  reset            back to "ready" (namespace kept; saved dashboards in Perses project ols-demo deleted,
                   starter emptied); CONFIRM=yes applies
  teardown         delete namespace ols-demo, Perses project ols-demo (+ goose-loggen unless
                   incident-demo is prepared); CONFIRM=yes applies
  walk             presenter guide: start card + the card for the current state (read-only)
  continue         run the one safe next step for the current state, then print the next card
EOF
  exit 2
}

STAGE="${1:-}"; [[ -n "$STAGE" ]] || usage; shift
DRY=""
for a in "$@"; do case "$a" in --dry-run) DRY=1 ;; *) usage ;; esac; done
PENDING=0; ERR=0
PBODY=$(mktemp); PFS=()
# shellcheck disable=SC2329  # invoked by the EXIT trap
cleanup(){ local p; for p in "${PFS[@]}"; do kill "$p" 2>/dev/null || true; done; rm -f "$PBODY"; }
trap cleanup EXIT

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
rule_yaml(){  # rule_yaml <severity>
  cat <<EOF
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: $RULE
  namespace: $NS
  labels: {app.kubernetes.io/part-of: ols-demo, crc.agentfs/purpose: ols-demo}
spec:
  groups:
  - name: $RULE
    rules:
    - alert: $A_OOM
      # lastState.terminated persists while the pod lives: stable under the 2 min kube-state-metrics scrape
      expr: (max by (namespace, pod, container) (kube_pod_container_status_last_terminated_reason{namespace="$NS",container="cache",reason="OOMKilled"}) == 1) and on (namespace, pod, container) (max by (namespace, pod, container) (kube_pod_container_status_restarts_total{namespace="$NS",container="cache"}) >= 2)
      for: 1m
      labels: {severity: $1, demo: ols-demo}
      annotations:
        summary: Cache container is repeatedly OOMKilled (ols-demo)
        description: Pod {{ \$labels.pod }} in $NS was OOMKilled and restarted repeatedly — its memory grows until it hits the container limit.
EOF
}
app_yaml(){  # the healthy state (bounded cache, warning severity)
  cat <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $NS
  labels: {pod-security.kubernetes.io/enforce: restricted, crc.agentfs/purpose: ols-demo}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: ols-demo-app
  namespace: $NS
  labels: {app.kubernetes.io/part-of: ols-demo, crc.agentfs/purpose: ols-demo}
data:
  cache.py: |
$(indent "$DIR/app/cache.py")
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: cache-config
  namespace: $NS
  labels: {app.kubernetes.io/part-of: ols-demo, crc.agentfs/purpose: ols-demo}
data:
  CACHE_MAX_ENTRIES: "$GOOD_MAX"
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: cache
  namespace: $NS
  labels: {app: cache, app.kubernetes.io/part-of: ols-demo, crc.agentfs/purpose: ols-demo}
spec:
  replicas: 1
  strategy: {type: Recreate}
  selector: {matchLabels: {app: cache}}
  template:
    metadata:
      labels: {app: cache, app.kubernetes.io/part-of: ols-demo}
      # code hash: a cache.py change rolls the pod (a ConfigMap update alone does not)
      annotations: {demo.agentfs/config: bounded, demo.agentfs/code: "$(sha256sum "$DIR/app/cache.py" | cut -c1-12)"}
    spec:
      securityContext: {runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
      containers:
      - name: cache
        image: $IMAGE
        command: [python3, /app/cache.py]
        env:
        - {name: PYTHONUNBUFFERED, value: "1"}
        - name: CACHE_MAX_ENTRIES
          valueFrom: {configMapKeyRef: {name: cache-config, key: CACHE_MAX_ENTRIES}}
        ports: [{name: http, containerPort: 8080}]
        readinessProbe: {httpGet: {path: /healthz, port: http}, periodSeconds: 5}
        resources: {requests: {cpu: 10m, memory: 64Mi}, limits: {cpu: 200m, memory: 128Mi}}
        securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
        volumeMounts: [{name: app, mountPath: /app, readOnly: true}]
      volumes: [{name: app, configMap: {name: ols-demo-app}}]
---
EOF
  rule_yaml warning
}
app_diff(){
  local out rc=0 objs
  if ! oc_ get ns "$NS" >/dev/null 2>&1; then
    if app_yaml | oc_ apply --dry-run=client -f - >/dev/null 2>&1; then
      plan "+ namespace $NS: ConfigMaps ols-demo-app + cache-config (CACHE_MAX_ENTRIES=$GOOD_MAX), Deployment cache (limit 128Mi), PrometheusRule $RULE ($A_OOM — warning)"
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
prom(){
  [[ -n "$TOKEN" ]] || TOKEN=$(oc_ whoami -t 2>/dev/null) || return 1
  [[ -n "$THANOS" ]] || THANOS=$(oc_ -n openshift-monitoring get route thanos-querier -o jsonpath='{.spec.host}' 2>/dev/null)
  [[ -n "$THANOS" ]] || return 1
  curl -sk --max-time 20 -G -H "Authorization: Bearer $TOKEN" "https://$THANOS/api/v1/query" \
    --data-urlencode "query=$1" 2>/dev/null | jq -ce '.data.result'
}
alerts_now(){ prom "ALERTS{namespace=\"$NS\",alertname=\"$A_OOM\"}" \
  | jq -r '[.[] | "\(.metric.alertname)=\(.metric.alertstate)(\(.metric.severity))"] | unique | join(" ")'; }
mapped_now(){ prom "cluster_health_components_map{src_namespace=\"$NS\"}" \
  | jq -r '[.[] | "\(.metric.src_alertname)(layer=\(.metric.layer),component=\(.metric.component),group=\((.metric.group_id // "?")[0:8]))"] | unique | join(" ")'; }
demo_runs(){ oc_ -n "$OLS_NS" get agenticrun -o name 2>/dev/null | grep -E '/olsdemo' | sed 's#.*/##' | tr '\n' ' ' | sed 's/ $//'; }
cm_field(){ oc_ -n "$NS" get cm cache-config -o jsonpath="$1" 2>/dev/null; }
rule_sev(){ oc_ -n "$NS" get prometheusrule "$RULE" -o jsonpath='{.spec.groups[0].rules[0].labels.severity}' 2>/dev/null; }
clf_ns(){ oc_ -n "$LOG_NS" get clusterlogforwarder collector -o jsonpath='{range .spec.inputs[*].application.includes[*]}{.namespace}{","}{end}' 2>/dev/null | sed 's/,$//'; }
cache_pod_state(){ oc_ -n "$NS" get pod -l app=cache -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}/{.items[0].status.containerStatuses[0].lastState.terminated.reason}' 2>/dev/null; }
since_iso(){  # since_iso <iso> — "newer than" filter for jq
  date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "9999"
}
# Perses API (port-forward svc/perses). Console and Lightspeed "Add to dashboard"
# saves live only in the Perses database, not as PersesDashboard CRs; Perses
# projects outlive their namespace. Call perses_up in the parent shell (not
# inside $(...)) so the forward is tracked and killed on exit.
perses(){  # perses <METHOD> <path> [json] -> prints the HTTP code (000: no connection); body in $PBODY
  local d=(); [[ -n "${3:-}" ]] && d=(--data "$3")
  curl -sk --max-time 15 -o "$PBODY" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' "${d[@]}" "https://localhost:$PPORT$2" 2>/dev/null || true
}
perses_up(){  # reuse a forward on $PPORT or start one; returns 1 when the API is unreachable
  [[ -n "$TOKEN" ]] || TOKEN=$(oc_ whoami -t 2>/dev/null) || return 1
  [[ "$(perses GET /api/v1/projects)" == 200 ]] && return 0
  # plain oc, not oc_: a backgrounded function makes $! the subshell, and killing it orphans oc
  oc --context "$CTX" -n "$PERSES_NS" port-forward svc/perses "$PPORT:8080" >/dev/null 2>&1 & PFS+=("$!")
  for _ in $(seq 1 20); do sleep 0.5; [[ "$(perses GET /api/v1/projects)" == 200 ]] && return 0; done
  return 1
}
dash_json(){ [[ "$(perses GET /api/v1/dashboards)" == 200 ]] && cat "$PBODY"; }
# shellcheck disable=SC2016  # jq program, not shell
DASH_JQ='def panels: (.spec.panels // {} | length);
  def mine: .metadata.project == $ns or (.spec.panels // {} | tostring | test($ns));
  def ts: ((.metadata.updatedAt // .metadata.createdAt // "")[0:19] + "Z");'
saved_dashboards(){  # saved_dashboards <since-iso> -> "project/name" of demo dashboards with panels, updated since
  dash_json | jq -r --arg ns "$NS" --arg s "$(since_iso "$1")" "$DASH_JQ"'
    .[] | select(mine and panels > 0 and ts >= $s) | "\(.metadata.project)/\(.metadata.name)"'
}
project_dashboards(){  # "name panels" lines for every dashboard in Perses project ols-demo
  dash_json | jq -r --arg ns "$NS" "$DASH_JQ"'.[] | select(.metadata.project == $ns) | "\(.metadata.name) \(panels)"'
}
foreign_dashboards(){  # "project/name" of dashboards in OTHER projects whose panels mention ols-demo (never deleted)
  dash_json | jq -r --arg ns "$NS" "$DASH_JQ"'.[] | select(.metadata.project != $ns and mine) | "\(.metadata.project)/\(.metadata.name)"'
}
project_exists(){ [[ "$(perses GET "/api/v1/projects/$NS")" == 200 ]]; }
starter_json(){
  jq -cn --arg ns "$NS" --arg n "$STARTER" \
    '{kind:"Dashboard",metadata:{name:$n,project:$ns},spec:{display:{name:"OLS demo"},duration:"30m",panels:{},layouts:[]}}'
}
starter_plan(){  # plan lines for the Perses starter; sets STARTER_TODO (project and/or dashboard)
  local code; STARTER_TODO=""
  perses_up || { plan "! cannot reach the Perses API (svc/perses in $PERSES_NS)"; return; }
  code=$(perses GET "/api/v1/projects/$NS")
  case "$code" in
    200) ;;
    404) STARTER_TODO=project ;;
    *) plan "! Perses API GET project $NS gave HTTP $code"; return ;;
  esac
  if [[ -z "$STARTER_TODO" ]]; then code=$(perses GET "/api/v1/projects/$NS/dashboards/$STARTER"); else code=404; fi
  case "$code" in
    200) plan "= Perses project $NS with dashboard $STARTER (the \"Add to dashboard\" button needs a dashboard)" ;;
    404) STARTER_TODO+=" dashboard"
         [[ "$STARTER_TODO" == *project* ]] && plan "+ Perses project $NS"
         plan "+ Perses dashboard $NS/$STARTER (empty; the \"Add to dashboard\" button appears only once a dashboard exists)" ;;
    *) plan "! Perses API GET dashboard $NS/$STARTER gave HTTP $code" ;;
  esac
}
starter_apply(){  # creates what starter_plan found missing
  local code
  if [[ "$STARTER_TODO" == *project* ]]; then
    code=$(perses POST /api/v1/projects "$(jq -cn --arg ns "$NS" '{kind:"Project",metadata:{name:$ns},spec:{display:{name:$ns}}}')")
    [[ "$code" =~ ^2 ]] || { echo "  ❌ Perses project $NS: HTTP $code $(head -c 200 "$PBODY")"; return 1; }
    echo "  ✅ Perses project $NS created"
  fi
  if [[ "$STARTER_TODO" == *dashboard* ]]; then
    code=$(perses POST "/api/v1/projects/$NS/dashboards" "$(starter_json)")
    [[ "$code" =~ ^2 ]] || { echo "  ❌ Perses dashboard $NS/$STARTER: HTTP $code $(head -c 200 "$PBODY")"; return 1; }
    echo "  ✅ Perses dashboard $NS/$STARTER created (empty)"
  fi
  return 0
}
console(){ oc_ whoami --show-console 2>/dev/null; }

# ---------------------------------------------------------------- state
card_of(){ awk -v s="## $1" '$0==s{f=1;next} f&&/^## /{exit} f' "$TALK" | sed -e '/^[[:space:]]*$/d'; }
detect(){  # sets STATE WHY MAX FIXED_AT TRIG_AT ACT SEV ALERTS_NOW MAPPED_NOW DASH
  [[ -f "$TALK" ]] || fail "talk track not found: $TALK"
  oc_ whoami >/dev/null 2>&1 || fail "cluster not reachable with context $CTX — cannot tell the demo state"
  local missing=() o
  MAX=""; FIXED_AT=""; TRIG_AT=""; ACT=""; SEV=""; ALERTS_NOW=""; MAPPED_NOW=""; DASH=""
  if oc_ get ns "$NS" -o name >/dev/null 2>&1; then
    for o in deploy/cache cm/cache-config cm/ols-demo-app "prometheusrule/$RULE"; do
      oc_ -n "$NS" get "$o" -o name >/dev/null 2>&1 || missing+=("$o")
    done
  else missing+=("namespace/$NS"); fi
  if (( ${#missing[@]} )); then STATE=prep; WHY="missing: ${missing[*]}"; return 0; fi
  MAX=$(cm_field '{.data.CACHE_MAX_ENTRIES}')
  FIXED_AT=$(cm_field '{.metadata.annotations.demo\.agentfs/fixed-at}')
  TRIG_AT=$(cm_field '{.metadata.annotations.demo\.agentfs/triggered-at}')
  ACT=$(cm_field '{.metadata.annotations.demo\.agentfs/act}')
  SEV=$(rule_sev)
  ALERTS_NOW=$(alerts_now) || fail "cannot query thanos-querier (route thanos-querier in openshift-monitoring) — state unknown"
  MAPPED_NOW=$(mapped_now) || fail "cannot query thanos-querier for cluster_health_components_map — state unknown"
  if [[ "$MAX" == 0 ]]; then
    if [[ "$ACT" == 2 ]]; then
      perses_up || fail "cannot reach the Perses API (svc/perses in $PERSES_NS) — cannot tell act2 from saved"
      DASH=$(saved_dashboards "$TRIG_AT" | tr '\n' ' ' | sed 's/ $//')
      if [[ -n "$DASH" ]]; then STATE=saved; WHY="Act 2: dashboard saved since the trigger"
      else STATE=act2; WHY="Act 2: waiting for Add to dashboard"; fi
    elif [[ "$ALERTS_NOW" == *"$A_OOM=firing"* && "$MAPPED_NOW" == *"$A_OOM("* ]]; then
      STATE=incident; WHY="cache unbounded; $A_OOM firing and grouped by the health analyzer"
    else STATE=triggered; WHY="cache unbounded; waiting for $A_OOM to fire and be grouped"; fi
  elif [[ -n "$ALERTS_NOW" ]]; then STATE=fixing; WHY="bound restored; $A_OOM still active"
  elif [[ -n "$FIXED_AT" ]]; then STATE=resolved; WHY="bound restored at $FIXED_AT; no demo alert active"
  else STATE=ready; WHY="prepared and healthy (CACHE_MAX_ENTRIES=$MAX); no demo alert active"; fi
}
show_state(){
  local runs c card
  echo "🧭 $1: $STATE — $WHY"
  case "$STATE" in triggered|incident|act2|saved|fixing|resolved) [[ -n "$TRIG_AT" ]] && echo "   since trigger: $(age_of "$TRIG_AT")" ;; esac
  [[ -n "$ALERTS_NOW" ]] && echo "   alerts: $ALERTS_NOW"
  [[ -n "$MAPPED_NOW" ]] && echo "   incident map: $MAPPED_NOW"
  [[ -n "$DASH" ]] && echo "   new dashboards: $DASH"
  [[ "$SEV" == critical ]] && echo "   ⚠️  CRITICAL=yes is active: $A_OOM is critical → OLS alerts adapter creates an AgenticRun"
  runs=$(demo_runs); [[ -n "$runs" ]] && echo "   AgenticRuns from this demo: $runs"
  echo
  card=$(card_of "$STATE"); [[ -n "$card" ]] || fail "no card for state '$STATE' in $TALK"
  echo "$card"
  c=$(console)
  [[ -n "$c" && "$STATE" != prep ]] && { echo; echo "🖥️  Lightspeed: console header ✨ icon · Incidents: $c/monitoring/incidents · Dashboards: $c/monitoring/v2/dashboards · Pods: $c/k8s/ns/$NS/pods"; }
  echo; echo "WALK_STATE=$STATE"
}

# ---------------------------------------------------------------- prep
prep_checks(){
  local bad=0 cur incl
  cur=$(oc config current-context 2>/dev/null)
  if [[ "$cur" == "$CTX" ]]; then echo "  ✅ oc current context $CTX (crc-logging-config uses it)"
  else echo "  ❌ oc current context is '$cur', expected $CTX — run: oc config use-context $CTX"; bad=1; fi
  if oc_ -n openshift-monitoring get cm cluster-monitoring-config -o jsonpath='{.data.config\.yaml}' 2>/dev/null | grep -qE '^enableUserWorkload:[[:space:]]*true' \
     && oc_ -n openshift-user-workload-monitoring get pod thanos-ruler-user-workload-0 >/dev/null 2>&1; then
    echo "  ✅ User Workload Monitoring enabled (thanos-ruler-user-workload-0)"
  else echo "  ❌ User Workload Monitoring off — crc-post-setup-config (ENABLE_UWM=true … --part 1)"; bad=1; fi
  if [[ "$(oc_ get uiplugin monitoring -o jsonpath='{.spec.monitoring.clusterHealthAnalyzer.enabled}/{.spec.monitoring.perses.enabled}' 2>/dev/null)" == true/true ]] \
     && oc_ get persesglobaldatasource -o name 2>/dev/null | grep -q .; then
    echo "  ✅ UIPlugin monitoring: clusterHealthAnalyzer + Perses, global datasource present"
  else echo "  ❌ monitoring UIPlugin (clusterHealthAnalyzer, perses) or PersesGlobalDatasource missing — crc-coo-config plugins + datasource"; bad=1; fi
  incl=$(clf_ns)
  if [[ ",$incl," == *",$NS,"* ]]; then echo "  ✅ ClusterLogForwarder collector includes $NS ($incl)"
  else echo "  ❌ ClusterLogForwarder collector does not include $NS (now: '${incl:-none}') — crc-logging-config: LOG_NAMESPACES=\"${incl:+$incl,}$NS\" … forwarder (this demo never edits the CLF)"; bad=1; fi
  if [[ "$(oc_ get olsconfig cluster -o jsonpath='{.spec.mcpServers[*].name}' 2>/dev/null)" == *korrel8r*cluster-health* ]] \
     && [[ "$(oc_ -n "$MCP_NS" get deploy cluster-health-mcp -o jsonpath='{.status.availableReplicas}' 2>/dev/null)" -ge 1 ]] 2>/dev/null; then
    echo "  ✅ OLS MCP servers korrel8r + cluster-health (get_incidents)"
  else echo "  ❌ OLS MCP servers korrel8r / cluster-health missing — crc-coo-ai"; bad=1; fi
  if [[ "$(oc_ -n "$OLS_NS" get deploy lightspeed-app-server -o jsonpath='{.status.availableReplicas}' 2>/dev/null)" -ge 1 ]] 2>/dev/null; then
    echo "  ✅ Lightspeed app server available (default model: $(oc_ get olsconfig cluster -o jsonpath='{.spec.ols.defaultModel}' 2>/dev/null))"
  else echo "  ❌ lightspeed-app-server not available — crc-ols"; bad=1; fi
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
    echo "== Perses starter"; starter_plan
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
  echo "== Perses starter"
  starter_plan; (( ERR )) && fail "Perses API check failed — starter not created"
  starter_apply || fail "creating the Perses starter failed"
  echo "== logging pipeline check (crc-logging-config, LOG_NAMESPACES=$(clf_ns))"
  out=$(log_skill loggen --dry-run 2>&1); sig=$(signal_of "$out")
  case "$sig" in
    CONVERGED) echo "  = goose-loggen already running" ;;
    PENDING)   log_skill loggen || fail "crc-logging-config loggen failed" ;;
    *)         echo "$out"; fail "crc-logging-config loggen dry run gave '${sig:-no signal}' — not applied" ;;
  esac
  log_skill verify || fail "logging pipeline verify failed — fix logging before demoing logs"
  echo "== waiting for the demo app"
  oc_ -n "$NS" rollout status deploy/cache --timeout=180s || fail "cache not ready"
  trace_step 3 "prep_done" 0 "" 2>/dev/null || true
  echo "PREP_RESULT=OK"
}

# ---------------------------------------------------------------- trigger / act2 / fix
stage_trigger(){
  detect
  case "$STATE" in
    prep) [[ -n "$DRY" ]] && { plan "! not prepared ($WHY) — run prep first"; dry_result; }; fail "not prepared ($WHY) — run prep first" ;;
    triggered|incident|act2|saved) echo "  = cache already unbounded (state $STATE) — not re-triggering"; [[ -n "$DRY" ]] && dry_result; finish 0 ;;
    fixing) [[ -n "$DRY" ]] && { plan "! $A_OOM still active after the fix — wait for resolved (continue), then trigger"; dry_result; }
            fail "$A_OOM still active after the fix — wait for resolved, then trigger" ;;
  esac
  if [[ -n "$DRY" ]]; then
    plan "~ ConfigMap cache-config CACHE_MAX_ENTRIES $MAX → 0 (eviction off: memory grows ~4 MiB/s to the 128Mi limit)"
    plan "~ Deployment cache restarted (reads the new value)"
    [[ "${CRITICAL:-}" == yes ]] && plan "~ PrometheusRule $RULE: $A_OOM severity warning → critical (OLS alerts adapter creates an AgenticRun)"
    dry_result
  fi
  local t start w
  oc_ -n "$NS" patch cm cache-config --type merge \
    -p "{\"data\":{\"CACHE_MAX_ENTRIES\":\"0\"},\"metadata\":{\"annotations\":{\"demo.agentfs/triggered-at\":\"$(now_iso)\",\"demo.agentfs/fixed-at\":null,\"demo.agentfs/act\":null}}}" >/dev/null \
    || fail "patching cache-config failed"
  if [[ "${CRITICAL:-}" == yes ]]; then
    rule_yaml critical | oc_ apply -f - >/dev/null || fail "setting $A_OOM critical failed"
    echo "  ⚠️  $A_OOM is critical for this run → an AgenticRun will appear in $OLS_NS (fix/reset set warning again)"
  fi
  oc_ -n "$NS" patch deploy cache -p '{"spec":{"template":{"metadata":{"annotations":{"demo.agentfs/config":"unbounded"}}}}}' >/dev/null \
    || fail "restarting cache failed"
  echo "  ✅ CACHE_MAX_ENTRIES=0 pushed, cache restarting"
  trace_step 2 "triggered" 0 "critical=${CRITICAL:-no}" 2>/dev/null || true
  t="$TRIGGER_TIMEOUT"; start=$SECONDS
  echo "⏳ waiting up to ${t}s for the first OOMKill"
  while (( SECONDS - start < t )); do
    w=$(cache_pod_state)   # "<restartCount>/<lastState.terminated.reason>"
    if [[ "${w%/*}" =~ ^[1-9] && "${w#*/}" == OOMKilled ]]; then
      echo "  ✅ after $((SECONDS - start))s: cache OOMKilled (restarts=${w%/*})"
      oc_ -n "$NS" logs -l app=cache --previous --tail=3 2>/dev/null | sed 's/^/  cache │ /'
      echo "TRIGGERED_AT=$(cm_field '{.metadata.annotations.demo\.agentfs/triggered-at}')"
      finish 0
    fi
    sleep 5
  done
  fail "no OOMKill after ${t}s — run status (cache restarts/last reason: ${w:-no pod})"
}
stage_act2(){
  detect
  [[ "$STATE" == incident ]] || { [[ -n "$DRY" ]] && { echo "  = act2 applies in state incident only (now: $STATE)"; dry_result; }; fail "act2 applies in state incident only (now: $STATE)"; }
  if [[ -n "$DRY" ]]; then plan "~ annotate cache-config demo.agentfs/act=2 (marker only; nothing else changes)"; dry_result; fi
  oc_ -n "$NS" annotate cm cache-config --overwrite demo.agentfs/act=2 >/dev/null || fail "annotating cache-config failed"
  echo "  ✅ Act 2 (dashboard) marked"
}
stage_fix(){
  detect
  [[ "$STATE" == prep ]] && { [[ -n "$DRY" ]] && { plan "! not prepared ($WHY)"; dry_result; }; fail "not prepared ($WHY)"; }
  if [[ -n "$DRY" ]]; then app_diff; dry_result; fi
  local out rc=0
  out=$(app_yaml | oc_ diff -f - 2>&1) || rc=$?
  if [[ $rc -eq 0 ]]; then echo "  = cache already bounded (nothing to fix)"; finish 0; fi
  [[ $rc -eq 1 ]] || fail "oc diff failed (rc=$rc): $(head -c 240 <<<"$out")"
  app_yaml | oc_ apply -f - >/dev/null || fail "restoring the healthy manifests failed"
  oc_ -n "$NS" annotate cm cache-config --overwrite "demo.agentfs/fixed-at=$(now_iso)" >/dev/null
  echo "  ✅ CACHE_MAX_ENTRIES=$GOOD_MAX restored, cache restarting, $A_OOM severity warning"
  oc_ -n "$NS" rollout status deploy/cache --timeout=180s | tail -1 | sed 's/^/  /' || fail "cache not ready after 180s"
  sleep 15
  oc_ -n "$NS" logs deploy/cache --tail=1 2>/dev/null | sed 's/^/  cache │ /'
  trace_step 2 "fixed" 0 "" 2>/dev/null || true
  echo "  ℹ️  the alert resolves once the old pod's series are gone (kube-state-metrics is scraped every 2 min)"
}

# ---------------------------------------------------------------- read-only stages
stage_dashboard_check(){
  detect
  [[ "$STATE" == prep ]] && fail "not prepared ($WHY)"
  perses_up || fail "cannot reach the Perses API (svc/perses in $PERSES_NS)"
  local list d
  list=$(saved_dashboards "${TRIG_AT:-9999}")
  echo "== Perses dashboards with panels saved since the trigger (${TRIG_AT:-no trigger yet}; project $NS or queries mentioning $NS)"
  if [[ -z "$list" ]]; then
    echo "  none yet — in the Lightspeed chart click \"Add to dashboard\" (pick $STARTER or a new dashboard), then continue again"
    echo "  ℹ️  no button? the console shows it only once a dashboard exists — run status (Perses project line), reset recreates $STARTER"
    echo "DASHBOARD_RESULT=NONE"; return 0
  fi
  for d in $list; do
    [[ "$(perses GET "/api/v1/projects/${d%/*}/dashboards/${d#*/}")" == 200 ]] || { echo "  ⚠️  $d: read failed"; continue; }
    jq -r --arg d "$d" \
      '"  ✅ \($d) — display \"\(.spec.display.name // "-")\", panels \(.spec.panels // {} | length), updated \(.metadata.updatedAt // "-" | .[0:19])Z, queries: \([.. | .query? // empty | strings] | unique | join(" | ") | .[0:200])"' "$PBODY"
  done
  echo "  🖥️  $(console)/monitoring/v2/dashboards"
  echo "DASHBOARD_RESULT=FOUND"
}
stage_rehearse(){
  detect
  case "$STATE" in incident|act2|saved) ;; *) fail "rehearse needs the incident (state incident/act2/saved; now: $STATE) — trigger first" ;; esac
  [[ -f "$OLSTEST" ]] || fail "olstest.py not found at $OLSTEST (crc-coo-ai)"
  local pf rc=0 r
  oc --context "$CTX" -n "$OLS_NS" port-forward svc/lightspeed-app-server "$OPORT:8443" >/dev/null 2>&1 & pf=$!
  PFS+=("$pf")   # killed by cleanup on exit
  for _ in $(seq 1 20); do curl -sk -o /dev/null "https://localhost:$OPORT/readiness" && break; sleep 0.5; done
  echo "== rehearse via the OLS API (default model $(oc_ get olsconfig cluster -o jsonpath='{.spec.ols.defaultModel}'); costs tokens; approvals denied)"
  export OLS_URL="https://localhost:$OPORT" OLS_TOKEN; OLS_TOKEN="$(oc_ whoami -t)"; export OLS_INSECURE=1
  if [[ "$REHEARSE_ACT" != 2 ]]; then
    echo "-- Act 1 (root cause), runs=$RUNS: \"$ACT1_Q\""
    python3 "$OLSTEST" --deny --runs "$RUNS" --query "$ACT1_Q" --expect get_incidents --answer-regex "$ACT1_RE" ${SHOW:+--show-answer}; r=$?
    (( r )) && rc=1
  fi
  if [[ "$REHEARSE_ACT" != 1 ]]; then
    echo "-- Act 2 (chart), runs=1: \"$ACT2_Q\""
    python3 "$OLSTEST" --deny --runs 1 --query "$ACT2_Q" --expect show_timeseries ${SHOW:+--show-answer}; r=$?
    (( r )) && rc=1
  fi
  [[ $rc -eq 0 ]] && echo "REHEARSE_RESULT=PASS" || echo "REHEARSE_RESULT=FAIL"
  trace_step 2 "rehearse" "$rc" "runs=$RUNS act=$REHEARSE_ACT" 2>/dev/null || true
  finish "$rc"
}
stage_status(){
  detect
  echo "STATE=$STATE — $WHY"
  [[ "$STATE" == prep ]] && finish 0
  oc_ -n "$NS" get pods --no-headers 2>/dev/null | awk '{printf "  pod %-30s %-18s restarts=%s\n", $1, $3, $4}'
  echo "  CACHE_MAX_ENTRIES: $MAX $([[ "$MAX" == 0 ]] && echo '(UNBOUNDED)' || echo '(bounded)') · restarts/last termination: $(cache_pod_state | sed 's#/$#/none#')"
  echo "  $A_OOM severity: ${SEV:-?} · act: ${ACT:-1}"
  echo "  alerts: ${ALERTS_NOW:-none}"
  echo "  incident map: ${MAPPED_NOW:-none}"
  if perses_up; then
    if project_exists; then echo "  Perses project $NS (name panels): $(project_dashboards | paste -sd, - | sed 's/,/, /g' | grep . || echo "no dashboards — reset recreates $STARTER")"
    else echo "  Perses project $NS: absent — \"Add to dashboard\" may not show; reset or prep creates $STARTER"; fi
    echo "  dashboards in other projects mentioning $NS (kept): $(foreign_dashboards | tr '\n' ' ' | grep . || echo none)"
  else echo "  Perses API: unreachable (svc/perses in $PERSES_NS)"; fi
  echo "  AgenticRuns from this demo: $(demo_runs | grep . || echo none)"
  echo "  goose-loggen: $(oc_ -n goose get deploy goose-loggen -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null || echo 'not deployed')"
  [[ -n "$TRIG_AT" ]] && echo "  triggered at: $TRIG_AT ($(age_of "$TRIG_AT") ago)"
  [[ -n "$FIXED_AT" ]] && echo "  fixed at: $FIXED_AT"
  return 0
}

# ---------------------------------------------------------------- reset / teardown
wait_resolved(){
  local t="$1" start=$SECONDS a
  while (( SECONDS - start < t )); do
    a=$(alerts_now) || { echo "  ⚠️  thanos-querier unreachable"; return 1; }
    [[ -z "$a" ]] && { echo "  ✅ no demo alert active ($((SECONDS - start))s)"; return 0; }
    echo "  ⏳ [$((SECONDS - start))s] active: $a"; sleep 20
  done
  return 1
}
perses_reset_plan(){  # plan lines; sets P_DEL (dashboards to delete in project ols-demo) and STARTER_TODO
  local n c f; P_DEL=""; STARTER_TODO=""
  perses_up || { plan "! cannot reach the Perses API (svc/perses in $PERSES_NS)"; return; }
  if project_exists; then
    while read -r n c; do
      [[ -z "$n" ]] && continue
      if [[ "$n" == "$STARTER" ]]; then
        [[ "$c" -gt 0 ]] && { STARTER_TODO=refill; plan "~ Perses dashboard $NS/$STARTER emptied (panels $c → 0)"; }
      else P_DEL+="$n "; plan "- Perses dashboard $NS/$n (panels $c; saved during the demo)"; fi
    done < <(project_dashboards)
    [[ -z "$STARTER_TODO" ]] && [[ "$(perses GET "/api/v1/projects/$NS/dashboards/$STARTER")" == 404 ]] && starter_plan
  else starter_plan; fi
  f=$(foreign_dashboards | tr '\n' ' ' | sed 's/ $//')
  [[ -n "$f" ]] && plan "= kept: dashboards in other Perses projects mentioning $NS: $f (delete in the console if wanted)"
  P_DEL="${P_DEL% }"
}
perses_reset_apply(){
  local n code
  for n in $P_DEL; do
    code=$(perses DELETE "/api/v1/projects/$NS/dashboards/$n")
    if [[ "$code" =~ ^2 ]]; then echo "  ✅ Perses dashboard $NS/$n deleted"; else echo "  ⚠️  Perses dashboard $NS/$n: HTTP $code"; fi
  done
  if [[ "$STARTER_TODO" == refill ]]; then
    code=$(perses DELETE "/api/v1/projects/$NS/dashboards/$STARTER")
    [[ "$code" =~ ^2 ]] || { echo "  ⚠️  emptying $NS/$STARTER: HTTP $code"; return 1; }
    STARTER_TODO=dashboard
  fi
  [[ -n "$STARTER_TODO" ]] && { starter_apply || return 1; }
  return 0
}
stage_reset(){
  detect
  [[ "$STATE" == prep ]] && { echo "  = not prepared ($WHY) — nothing to reset"; [[ -n "$DRY" ]] && dry_result; finish 0; }
  local runs; runs=$(demo_runs)
  echo "== reset → ready (namespace $NS, app, rule, goose-loggen and the empty Perses starter stay)"
  app_diff
  [[ -n "$FIXED_AT$TRIG_AT$ACT" ]] && plan "~ clear the trigger/act/fix marks on cache-config"
  [[ -n "$ALERTS_NOW" ]] && plan "… wait up to ${RESOLVE_TIMEOUT}s for the active alert to resolve: $ALERTS_NOW"
  perses_reset_plan
  [[ -n "$runs" ]] && plan "- AgenticRun(s) in $OLS_NS (CRITICAL=yes): $runs"
  [[ -n "$DRY" ]] && dry_result
  (( ERR )) && fail "a check above failed (!) — nothing changed"
  (( PENDING )) || { echo "  ✅ already ready"; finish 0; }
  local what="restores the healthy app"
  [[ -n "$P_DEL" ]] && what+=", deletes Perses dashboard(s) $P_DEL in project $NS"
  [[ "$STARTER_TODO" == refill ]] && what+=", empties $STARTER"
  [[ -n "$runs" ]] && what+=", deletes AgenticRun(s) $runs"
  [[ "${CONFIRM:-}" == yes ]] || { echo; echo "❌ reset $what. Re-run with CONFIRM=yes after user approval."; finish 1; }
  app_yaml | oc_ apply -f - >/dev/null || fail "restoring the healthy manifests failed"
  oc_ -n "$NS" annotate cm cache-config demo.agentfs/fixed-at- demo.agentfs/triggered-at- demo.agentfs/act- >/dev/null 2>&1 || true
  oc_ -n "$NS" rollout status deploy/cache --timeout=180s | tail -1 | sed 's/^/  /'
  wait_resolved "$RESOLVE_TIMEOUT" || echo "  ⚠️  alert still active after ${RESOLVE_TIMEOUT}s — walk shows 'fixing' until it resolves"
  perses_reset_apply || fail "Perses cleanup failed — run reset --dry-run to see what is left"
  runs=$(demo_runs)
  # shellcheck disable=SC2086
  [[ -n "$runs" ]] && oc_ -n "$OLS_NS" delete agenticrun $runs | sed 's/^/  /'
  trace_step 2 "reset" 0 "" 2>/dev/null || true
  echo "  ✅ reset done"
}
stage_teardown(){
  local runs loggen=keep out sig pdel="" f
  runs=$(demo_runs)
  echo "== teardown"
  if oc_ get ns "$NS" >/dev/null 2>&1; then
    plan "- namespace $NS (cache, alert rule; its logs become unqueryable — Loki authorises per existing namespace)"
    [[ "$(rule_sev)" == critical || -n "$runs" ]] && plan "… first restore warning severity and wait for the alert to resolve (else the adapter re-creates the run)"
  else plan "= namespace $NS absent"; fi
  if perses_up; then
    if project_exists; then
      pdel=yes; plan "- Perses project $NS with its dashboards: $(project_dashboards | awk '{printf "%s%s(panels %s)", (NR>1?", ":""), $1, $2}' | grep . || echo none) (Perses projects outlive the namespace)"
    else plan "= Perses project $NS absent"; fi
    f=$(foreign_dashboards | tr '\n' ' ' | sed 's/ $//')
    [[ -n "$f" ]] && plan "= kept: dashboards in other Perses projects mentioning $NS: $f (delete in the console if wanted)"
  else plan "! cannot reach the Perses API (svc/perses in $PERSES_NS)"; fi
  [[ -n "$runs" ]] && plan "- AgenticRun(s) in $OLS_NS: $runs"
  if oc_ get ns "$OTHER_DEMO_NS" >/dev/null 2>&1; then
    plan "= goose-loggen kept (namespace $OTHER_DEMO_NS exists — crc-incident-demo still prepared)"
  else
    out=$(LOG_NAMESPACES="$(clf_ns)" bash "$LOG_SKILL" loggen-remove --dry-run 2>&1); sig=$(signal_of "$out")
    case "$sig" in
      PENDING) loggen=remove; plan "- Deployment goose-loggen in goose (crc-logging-config loggen-remove; no other demo prepared)" ;;
      CONVERGED) plan "= goose-loggen not deployed" ;;
      *) plan "! crc-logging-config loggen-remove dry run gave '${sig:-no signal}'" ;;
    esac
  fi
  plan "= kept: OLS config and providers, MCP servers, COO plugins, logging stack, CLF list (owned by their skills)"
  [[ -n "$DRY" ]] && dry_result
  (( ERR )) && fail "a check above failed (!) — nothing changed"
  (( PENDING )) || { echo "  ✅ nothing to tear down"; finish 0; }
  local what="namespace $NS"
  [[ -n "$pdel" ]] && what+=", Perses project $NS (all its dashboards)"
  [[ -n "$runs" ]] && what+=", AgenticRun(s) $runs"
  [[ "$loggen" == remove ]] && what+=", Deployment goose-loggen"
  [[ "${CONFIRM:-}" == yes ]] || { echo; echo "❌ teardown deletes $what. Re-run with CONFIRM=yes after user approval."; finish 1; }
  if oc_ get ns "$NS" >/dev/null 2>&1 && [[ "$(rule_sev)" == critical || -n "$runs" ]]; then
    app_yaml | oc_ apply -f - >/dev/null
    wait_resolved "$RESOLVE_TIMEOUT" || echo "  ⚠️  alert still active — continuing"
    runs=$(demo_runs)
  fi
  # shellcheck disable=SC2086
  [[ -n "$runs" ]] && oc_ -n "$OLS_NS" delete agenticrun $runs | sed 's/^/  /'
  oc_ delete ns "$NS" --ignore-not-found --wait=true --timeout=180s | sed 's/^/  /' || fail "namespace $NS not deleted within 180s"
  if [[ -n "$pdel" ]]; then   # after the namespace: the perses-operator would recreate a project for a live namespace with CR dashboards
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
# walk is read-only (D-D4). continue runs the ONE safe step for the state:
# prep, trigger, a read-only wait/check, the act2 marker, or fix. It never
# resets, deletes, runs rehearse (tokens), or touches OLS.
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
    incident) echo act2 ;; act2) echo dashboard-check ;; saved) echo fix ;;
    fixing) echo wait-resolved ;; *) echo none ;;
  esac
}
wait_state(){
  local t="$1" start=$SECONDS last="" s; shift
  echo "⏳ waiting up to ${t}s for: $*"
  while (( SECONDS - start < t )); do
    detect
    [[ "$STATE: $ALERTS_NOW $MAPPED_NOW" != "$last" ]] && { echo "  [$((SECONDS - start))s] $STATE — ${ALERTS_NOW:-no demo alert}${MAPPED_NOW:+ · mapped}"; last="$STATE: $ALERTS_NOW $MAPPED_NOW"; }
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
      prep|trigger|fix|act2) self "$act" --dry-run; finish $? ;;
      wait-incident) echo "  read-only: wait up to ${INCIDENT_TIMEOUT}s until $A_OOM fires and the health analyzer groups it — changes nothing" ;;
      dashboard-check) echo "  read-only: list Perses dashboards (API) with panels saved since the trigger — changes nothing" ;;
      wait-resolved) echo "  read-only: wait up to ${RESOLVE_TIMEOUT}s until $A_OOM resolves — changes nothing" ;;
    esac
    echo; echo "DRY_RUN_RESULT=PENDING"; finish 0
  fi
  case "$act" in
    prep|trigger|fix|act2|dashboard-check) self "$act"; rc=$? ;;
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
  prep)            stage_prep ;;
  trigger)         stage_trigger ;;
  act2)            stage_act2 ;;
  fix)             stage_fix ;;
  dashboard-check) [[ -z "$DRY" ]] || usage; stage_dashboard_check ;;
  rehearse)        [[ -z "$DRY" ]] || usage; stage_rehearse ;;
  status)          [[ -z "$DRY" ]] || usage; stage_status ;;
  reset)           stage_reset ;;
  teardown)        stage_teardown ;;
  walk)            walk ;;
  continue)        cont ;;
  *)               usage ;;
esac
trace_step 1 "$STAGE" 0 "" 2>/dev/null || true
finish 0
