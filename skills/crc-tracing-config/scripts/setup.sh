#!/usr/bin/env bash
# setup.sh — Distributed tracing on CRC: Tempo Operator + TempoMonolithic
# (multitenant, PV storage) + Red Hat build of OpenTelemetry collector,
# verification with test traces, status and teardown.
#
# Usage: setup.sh <stage> [--dry-run]
#   precheck    Cluster reachable, ≥ MIN_FREE_GB disk free.
#   operators   tempo-product (openshift-tempo-operator) and opentelemetry-product
#               (openshift-opentelemetry-operator), AllNamespaces, redhat-operators/stable.
#   tempo       TempoMonolithic 'platform' in openshift-tracing: multitenancy
#               mode openshift, tenant 'platform', PV backend TEMPO_SIZE,
#               block retention TEMPO_RETENTION. Name/namespace/tenant match the
#               korrel8r trace store URL hard-coded by COO.
#   collector   OpenTelemetryCollector 'otel' (Service otel-collector:4317/4318):
#               OTLP in → k8sattributes → batch → Tempo gateway (SA token,
#               tenant 'platform'). RBAC: trace writer + k8sattributes reader.
#   all         operators tempo collector.
#   verify      Send TRACES test traces from a one-shot pod in VERIFY_NS, read
#               them back by ID and by search through the Tempo gateway, check
#               k8s attributes, query korrel8r (informational). Cleans up the pod.
#   status      Read-only state report.
#   teardown    Remove everything above (and UIPlugin 'distributed-tracing').
#               Requires CONFIRM=yes.
#
# Options:
#   --dry-run   Report planned changes; prints DRY_RUN_RESULT=CONVERGED|PENDING.
#
# Environment (defaults):
#   TEMPO_SIZE=2Gi  TEMPO_RETENTION=48h  VERIFY_NS=goose  TRACES=5
#   TRACING_CHANNEL=stable  MIN_FREE_GB=80  CONFIRM=yes (teardown)
#
# Exit codes: 0 success · 1 error · 2 usage
#
# Verified: CRC 2.65.0 / OCP 5.0.0, tempo-operator v0.22.0-6,
# opentelemetry-operator v0.158.0.

set -euo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-tracing-config" "1.1.0" 2>/dev/null || true
SKILL_NAME="crc-tracing-config"
NOISE_ALERT="GoogleCloudExporterDeprecationWarning"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPO_OP_NS="openshift-tempo-operator"
OTEL_OP_NS="openshift-opentelemetry-operator"
TRACE_NS="openshift-tracing"
CHANNEL="${TRACING_CHANNEL:-stable}"
SOURCE="redhat-operators"
MIN_FREE_GB="${MIN_FREE_GB:-80}"
CSV_TIMEOUT="${CSV_TIMEOUT:-600}"
TEMPO="platform"
TENANT="platform"
TENANT_ID="5636f2d7-7cce-51a6-87a8-7d983c2b57a3"   # uuid5(DNS, platform.tempo.crc) — stable across re-runs
TEMPO_SIZE="${TEMPO_SIZE:-2Gi}"
TEMPO_RETENTION="${TEMPO_RETENTION:-48h}"
SC="${TEMPO_STORAGECLASS:-crc-csi-hostpath-provisioner}"
GATEWAY="tempo-${TEMPO}-gateway"
OTEL="otel"
OTEL_SA="otel-collector"            # operator-created SA/Service name: <name>-collector
VERIFY_NS="${VERIFY_NS:-goose}"
TRACES="${TRACES:-5}"
TRACEGEN_IMAGE="${TRACEGEN_IMAGE:-registry.access.redhat.com/ubi9/python-312:latest}"

usage() { sed -n '2,33p' "$0"; }
STAGE=""; DRY=false
for a in "$@"; do
  case "$a" in
    precheck|operators|tempo|collector|all|verify|status|teardown)
      [[ -z "$STAGE" ]] || { usage >&2; exit 2; }; STAGE="$a" ;;
    --dry-run) DRY=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $a" >&2; usage >&2; exit 2 ;;
  esac
done
[[ -n "$STAGE" ]] || { usage >&2; exit 2; }

die()  { echo "   ❌ $*"; trace_end 2>/dev/null || true; exit 1; }
PENDING=0
plan() { echo "   $*"; [[ "${1:0:1}" == "=" ]] || PENDING=1; }
wait_for() {  # description timeout command...
  local desc=$1 to=$2; shift 2
  local deadline=$(( $(date +%s) + to ))
  until "$@"; do (( $(date +%s) < deadline )) || return 1; sleep 10; done
  echo "   ✅ $desc"
}
disk_free_gb() {
  crc status -o json 2>/dev/null | python3 -c 'import sys,json; d=json.load(sys.stdin); print(int((d["diskSize"]-d["diskUsage"])/1e9))' 2>/dev/null || echo ""
}
sub_csv()   { oc get subscription "$1" -n "$2" -o jsonpath='{.status.installedCSV}' 2>/dev/null || true; }
csv_phase() { local c; c=$(sub_csv "$1" "$2"); [[ -n "$c" ]] && oc get csv "$c" -n "$2" -o jsonpath='{.status.phase}' 2>/dev/null || true; }
csv_ok()    { [[ "$(csv_phase "$1" "$2")" == "Succeeded" ]]; }
sub_src()   { oc get subscription "$1" -n "$2" -o jsonpath='{.spec.source}/{.spec.channel}' 2>/dev/null || true; }
cond()      { oc get "$1" -n "$2" -o jsonpath="{.status.conditions[?(@.type==\"$3\")].status}" 2>/dev/null || true; }
exists()    { oc get "$@" >/dev/null 2>&1; }

# apply_obj <description>  (manifest on stdin)
# dry-run: '+' missing, '=' no server-side diff, '~' drift. Apply: oc apply.
apply_obj() {
  local desc=$1 y; y=$(cat)
  if $DRY; then
    if ! oc get -f - <<<"$y" >/dev/null 2>&1; then plan "+ $desc"
    elif oc diff -f - <<<"$y" >/dev/null 2>&1; then plan "= $desc"
    else plan "~ $desc (differs; apply will update)"; fi
  else
    oc apply -f - <<<"$y" >/dev/null || die "apply failed: $desc"
  fi
}

stage_precheck() {
  echo "1. Pre-checks..."
  oc whoami >/dev/null 2>&1 || die "Cannot connect to the cluster."
  echo "   ✅ Connected as $(oc whoami); OCP $(oc get clusterversion version -o jsonpath='{.status.desired.version}')"
  [[ "$STAGE" == "status" || "$STAGE" == "teardown" ]] && return 0
  local free; free=$(disk_free_gb)
  [[ -n "$free" ]] || die "Cannot read VM disk usage (crc status -o json)."
  (( free >= MIN_FREE_GB )) || die "Only ${free} GB free on the CRC VM disk; need ≥ ${MIN_FREE_GB} GB."
  echo "   ✅ VM disk free: ${free} GB"
  trace_step 1 "precheck" 0 "" 2>/dev/null || true
}

# ── Alertmanager silences (idempotent; createdBy=$SKILL_NAME) ─────────
am_api() { oc exec -n openshift-monitoring alertmanager-main-0 -c alertmanager -- curl -s "$@" 2>/dev/null; }
silence_id() {  # alertname [createdBy] → ids of active exact-match silences
  am_api http://localhost:9093/api/v2/silences | python3 -c '
import json, sys
a = sys.argv[1]; by = sys.argv[2] if len(sys.argv) > 2 else ""
for s in json.load(sys.stdin):
    if s["status"]["state"] == "active" and (not by or s.get("createdBy") == by) and any(
            m["name"] == "alertname" and m["value"] == a and not m.get("isRegex") for m in s["matchers"]):
        print(s["id"])' "$@" 2>/dev/null || true
}
ensure_silence() {  # alertname comment
  local a=$1 c=$2 id body
  id=$(silence_id "$a" | head -1)
  if $DRY; then [[ -n "$id" ]] && plan "= silence $a ($id)" || plan "+ silence $a (1 year: $c)"; return 0; fi
  if [[ -n "$id" ]]; then echo "   ✅ silence $a already active ($id)"; return 0; fi
  body=$(python3 -c 'import json, sys, datetime as d
n = d.datetime.now(d.timezone.utc)
print(json.dumps({"matchers": [{"name": "alertname", "value": sys.argv[1], "isRegex": False, "isEqual": True}],
                  "startsAt": n.isoformat(), "endsAt": (n + d.timedelta(days=365)).isoformat(),
                  "createdBy": sys.argv[2], "comment": sys.argv[3]}))' "$a" "$SKILL_NAME" "$c")
  id=$(am_api -X POST -H 'Content-Type: application/json' -d "$body" http://localhost:9093/api/v2/silences \
       | python3 -c 'import json, sys; print(json.load(sys.stdin).get("silenceID", ""))' 2>/dev/null || true)
  [[ -n "$id" ]] && echo "   ✅ silence $a created ($id, 1 year)" || echo "   ⚠️  could not create silence for $a (Alertmanager unreachable?)"
}
expire_silences() {  # alertname — only silences created by this skill
  local id
  for id in $(silence_id "$1" "$SKILL_NAME"); do
    if $DRY; then plan "- silence $1 ($id)"; else am_api -X DELETE "http://localhost:9093/api/v2/silence/$id" >/dev/null && echo "   ✅ expired silence $1 ($id)"; fi
  done
}

# ── Stage: operators ──────────────────────────────────────────────────
ensure_operator() {  # ns pkg
  local ns=$1 pkg=$2 src
  src=$(sub_src "$pkg" "$ns")
  if $DRY; then
    exists ns "$ns" && plan "= namespace $ns" || plan "+ namespace $ns (cluster-monitoring label)"
    [[ "$(oc get operatorgroup -n "$ns" -o name 2>/dev/null | wc -l)" -ge 1 ]] && plan "= OperatorGroup in $ns" || plan "+ OperatorGroup in $ns (AllNamespaces)"
    if [[ "$src" == "$SOURCE/$CHANNEL" ]]; then plan "= Subscription $pkg ($src)"
    elif [[ -n "$src" ]]; then plan "! Subscription $pkg uses $src (expected $SOURCE/$CHANNEL) — apply will stop"
    else plan "+ Subscription $pkg ($SOURCE/$CHANNEL)"; fi
    csv_ok "$pkg" "$ns" && plan "= CSV $(sub_csv "$pkg" "$ns") Succeeded" || plan "… wait CSV $pkg Succeeded"
    return
  fi
  [[ -z "$src" || "$src" == "$SOURCE/$CHANNEL" ]] || die "Subscription $pkg in $ns uses $src, expected $SOURCE/$CHANNEL."
  oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $ns
  labels:
    openshift.io/cluster-monitoring: "true"
EOF
  if [[ "$(oc get operatorgroup -n "$ns" -o name 2>/dev/null | wc -l)" -eq 0 ]]; then
    oc apply -f - >/dev/null <<EOF
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: $pkg
  namespace: $ns
spec:
  upgradeStrategy: Default
EOF
  fi
  oc apply -f - >/dev/null <<EOF
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: $pkg
  namespace: $ns
spec:
  channel: $CHANNEL
  installPlanApproval: Automatic
  name: $pkg
  source: $SOURCE
  sourceNamespace: openshift-marketplace
EOF
  wait_for "CSV $pkg Succeeded" "$CSV_TIMEOUT" csv_ok "$pkg" "$ns" \
    || die "CSV $pkg phase='$(csv_phase "$pkg" "$ns")'. Inspect: oc get subscription $pkg -n $ns -o yaml"
}

stage_operators() {
  echo ""; echo "== operators =="
  ensure_operator "$TEMPO_OP_NS" tempo-product
  ensure_operator "$OTEL_OP_NS" opentelemetry-product
  # The OTel operator's own PrometheusRule fires this whenever its CSV is
  # installed (csv_succeeded > 0), regardless of exporter use.
  ensure_silence "$NOISE_ALERT" "Fires whenever the OTel operator is installed; Google Cloud exporter unused on CRC (crc-tracing-config)"
  trace_step 2 "operators" 0 "" 2>/dev/null || true
}

# ── Stage: tempo ──────────────────────────────────────────────────────
tempo_ready() { [[ "$(cond tempomonolithic/$TEMPO "$TRACE_NS" Ready)" == "True" ]]; }

stage_tempo() {
  echo ""; echo "== tempo =="
  csv_ok tempo-product "$TEMPO_OP_NS" || { $DRY && plan "! tempo-product not installed — run 'operators' first"; $DRY || die "tempo-product not installed — run 'operators' first."; return 0; }
  apply_obj "namespace $TRACE_NS" <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $TRACE_NS
EOF
  $DRY && ! exists ns "$TRACE_NS" && { plan "+ TempoMonolithic $TEMPO (pv $TEMPO_SIZE, retention $TEMPO_RETENTION, tenant $TENANT)"; return 0; }
  apply_obj "TempoMonolithic $TEMPO (pv $TEMPO_SIZE, retention $TEMPO_RETENTION, tenant $TENANT)" <<EOF
apiVersion: tempo.grafana.com/v1alpha1
kind: TempoMonolithic
metadata:
  name: $TEMPO
  namespace: $TRACE_NS
spec:
  storage:
    traces:
      backend: pv
      size: $TEMPO_SIZE
      storageClassName: $SC
  multitenancy:
    enabled: true
    mode: openshift
    authentication:
    - tenantName: $TENANT
      tenantId: "$TENANT_ID"
  extraConfig:
    tempo:
      compactor:
        compaction:
          block_retention: $TEMPO_RETENTION
EOF
  if $DRY; then
    tempo_ready && plan "= TempoMonolithic $TEMPO Ready" || plan "… wait TempoMonolithic $TEMPO Ready"
    return 0
  fi
  wait_for "TempoMonolithic $TEMPO Ready" 600 tempo_ready \
    || die "TempoMonolithic not Ready. Inspect: oc get tempomonolithic $TEMPO -n $TRACE_NS -o yaml"
  # korrel8r (COO) hard-codes https://tempo-platform-gateway.openshift-tracing.svc.cluster.local:8080/api/traces/v1/platform/...
  local ports; ports=$(oc get svc "$GATEWAY" -n "$TRACE_NS" -o jsonpath='{range .spec.ports[*]}{.name}={.port} {end}' 2>/dev/null || true)
  [[ " $ports" == *"=8080 "* ]] || die "Service $GATEWAY:8080 not found (ports: '${ports:-none}') — korrel8r trace store URL would not resolve."
  echo "   ✅ Service $GATEWAY ports: $ports(matches korrel8r trace store)"
  trace_step 3 "tempo" 0 "" 2>/dev/null || true
}

# ── Stage: collector ──────────────────────────────────────────────────
gw_grpc_port() { oc get svc "$GATEWAY" -n "$TRACE_NS" -o jsonpath='{.spec.ports[?(@.name=="otlp-grpc")].port}' 2>/dev/null || true; }
otel_ready() { [[ "$(oc get deploy "$OTEL_SA" -n "$TRACE_NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" == "1" ]]; }

stage_collector() {
  echo ""; echo "== collector =="
  csv_ok opentelemetry-product "$OTEL_OP_NS" || { $DRY && plan "! opentelemetry-product not installed — run 'operators' first"; $DRY || die "opentelemetry-product not installed."; return 0; }
  if ! tempo_ready; then $DRY && { plan "+ RBAC + OpenTelemetryCollector $OTEL (after tempo)"; return 0; }; die "Tempo not Ready — run 'tempo' first."; fi
  local gport; gport=$(gw_grpc_port); [[ -n "$gport" ]] || die "No otlp-grpc port on Service $GATEWAY."
  apply_obj "ClusterRole tempo-$TENANT-traces-write + binding to SA $OTEL_SA" <<EOF
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: tempo-$TENANT-traces-write
  labels: {app.kubernetes.io/managed-by: crc-tracing-config}
rules:
- apiGroups: [tempo.grafana.com]
  resources: [$TENANT]
  resourceNames: [traces]
  verbs: [create]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: tempo-$TENANT-traces-write
  labels: {app.kubernetes.io/managed-by: crc-tracing-config}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: tempo-$TENANT-traces-write}
subjects:
- {kind: ServiceAccount, name: $OTEL_SA, namespace: $TRACE_NS}
EOF
  apply_obj "ClusterRole otel-k8sattributes + binding to SA $OTEL_SA" <<EOF
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: otel-k8sattributes
  labels: {app.kubernetes.io/managed-by: crc-tracing-config}
rules:
- apiGroups: [""]
  resources: [pods, namespaces]
  verbs: [get, list, watch]
- apiGroups: [apps]
  resources: [replicasets]
  verbs: [get, list, watch]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: otel-k8sattributes
  labels: {app.kubernetes.io/managed-by: crc-tracing-config}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: otel-k8sattributes}
subjects:
- {kind: ServiceAccount, name: $OTEL_SA, namespace: $TRACE_NS}
EOF
  apply_obj "OpenTelemetryCollector $OTEL (OTLP → Tempo gateway :$gport, tenant $TENANT)" <<EOF
apiVersion: opentelemetry.io/v1beta1
kind: OpenTelemetryCollector
metadata:
  name: $OTEL
  namespace: $TRACE_NS
spec:
  mode: deployment
  replicas: 1
  config:
    extensions:
      bearertokenauth:
        filename: /var/run/secrets/kubernetes.io/serviceaccount/token
    receivers:
      otlp:
        protocols:
          grpc: {endpoint: "0.0.0.0:4317"}
          http: {endpoint: "0.0.0.0:4318"}
    processors:
      memory_limiter: {check_interval: 1s, limit_percentage: 75, spike_limit_percentage: 15}
      k8s_attributes: {}
      batch: {}
    exporters:
      otlp_grpc/tempo:
        endpoint: "$GATEWAY.$TRACE_NS.svc.cluster.local:$gport"
        tls:
          ca_file: /var/run/secrets/kubernetes.io/serviceaccount/service-ca.crt
        auth:
          authenticator: bearertokenauth
        headers:
          X-Scope-OrgID: $TENANT
    service:
      extensions: [bearertokenauth]
      pipelines:
        traces:
          receivers: [otlp]
          processors: [memory_limiter, k8s_attributes, batch]
          exporters: [otlp_grpc/tempo]
EOF
  if $DRY; then
    otel_ready && plan "= collector deployment $OTEL_SA ready" || plan "… wait collector deployment $OTEL_SA ready"
    return 0
  fi
  wait_for "collector $OTEL_SA ready (Service $OTEL_SA:4317/4318)" 300 otel_ready \
    || die "Collector not ready. Inspect: oc logs -n $TRACE_NS deploy/$OTEL_SA"
  oc rollout status deploy/"$OTEL_SA" -n "$TRACE_NS" --timeout=180s >/dev/null \
    || die "Collector rollout did not complete."
  trace_step 4 "collector" 0 "" 2>/dev/null || true
}

# ── Stage: verify ─────────────────────────────────────────────────────
verify_cleanup() {
  oc delete pod goose-tracegen -n "$VERIFY_NS" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  oc delete cm tracegen -n "$VERIFY_NS" --ignore-not-found >/dev/null 2>&1 || true
  [[ -n "${PF_TEMPO:-}" ]] && kill "$PF_TEMPO" 2>/dev/null || true
  [[ -n "${PF_K8R:-}" ]] && kill "$PF_K8R" 2>/dev/null || true
}

stage_verify() {
  echo ""; echo "== verify =="
  tempo_ready || die "Tempo not Ready."
  otel_ready || die "Collector not ready."
  exists ns "$VERIFY_NS" || die "Namespace $VERIFY_NS missing."
  trap verify_cleanup EXIT
  oc delete pod goose-tracegen -n "$VERIFY_NS" --ignore-not-found >/dev/null 2>&1
  oc create configmap tracegen -n "$VERIFY_NS" --from-file=tracegen.py="$SCRIPT_DIR/tracegen.py" \
    --dry-run=client -o yaml | oc apply -f - >/dev/null
  oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: goose-tracegen
  namespace: $VERIFY_NS
  labels: {app: goose-tracegen, app.kubernetes.io/managed-by: crc-tracing-config}
spec:
  restartPolicy: Never
  securityContext: {runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
  containers:
  - name: tracegen
    image: $TRACEGEN_IMAGE
    command: [python3, /tracegen/tracegen.py]
    env:
    - {name: OTLP_ENDPOINT, value: "http://$OTEL_SA.$TRACE_NS.svc:4318"}
    - {name: TRACES, value: "$TRACES"}
    resources:
      requests: {cpu: 10m, memory: 32Mi}
      limits: {cpu: 200m, memory: 128Mi}
    securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
    volumeMounts: [{name: tracegen, mountPath: /tracegen}]
  volumes: [{name: tracegen, configMap: {name: tracegen}}]
EOF
  oc wait pod/goose-tracegen -n "$VERIFY_NS" --for=jsonpath='{.status.phase}'=Succeeded --timeout=180s >/dev/null \
    || { oc logs goose-tracegen -n "$VERIFY_NS" 2>/dev/null | tail -3; die "goose-tracegen did not succeed."; }
  local out ids; out=$(oc logs goose-tracegen -n "$VERIFY_NS")
  echo "   ✅ $(grep SENT_OK <<<"$out")"
  ids=$(grep -o 'TRACE_ID=[0-9a-f]*' <<<"$out" | cut -d= -f2 | paste -sd,)
  echo "   … waiting 20 s for batch + ingest"; sleep 20

  oc port-forward -n "$TRACE_NS" svc/"$GATEWAY" 18082:8080 >/dev/null 2>&1 & PF_TEMPO=$!
  local k8r_ns=openshift-cluster-observability-operator
  if exists svc korrel8r -n "$k8r_ns"; then oc port-forward -n "$k8r_ns" svc/korrel8r 19444:9443 >/dev/null 2>&1 & PF_K8R=$!; fi
  sleep 3
  TOKEN="$(oc whoami -t)" IDS="$ids" TENANT="$TENANT" NS="$VERIFY_NS" K8R="${PF_K8R:+1}" python3 - <<'PY'
import json, os, ssl, sys, time, urllib.parse, urllib.request
ctx = ssl._create_unverified_context()   # localhost port-forward; certs are for service names
hdr = {"Authorization": "Bearer " + os.environ["TOKEN"]}
base = f"https://localhost:18082/api/traces/v1/{os.environ['TENANT']}/tempo"
def get(url, data=None):
    h = dict(hdr); 
    if data is not None: h["Content-Type"] = "application/json"
    with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=h), context=ctx, timeout=60) as r:
        return json.load(r)
ids = os.environ["IDS"].split(",")
fail = False; spans_total = 0; pod_attr = set()
for tid in ids:
    try:
        t = get(f"{base}/api/traces/{tid}")
    except Exception as e:
        print(f"   ❌ trace {tid}: {e}"); fail = True; continue
    for b in t.get("batches", t.get("resourceSpans", [])):
        attrs = {a["key"]: list(a["value"].values())[0] for a in b["resource"]["attributes"]}
        pod_attr.add(attrs.get("k8s.pod.name", "-"))
        for ss in b.get("scopeSpans", b.get("instrumentationLibrarySpans", [])):
            spans_total += len(ss["spans"])
print(f"   By ID: {len(ids)} traces requested, {spans_total} spans returned")
end = int(time.time()); q = urllib.parse.urlencode({"tags": "service.name=goose-tracegen", "limit": 100, "start": end - 900, "end": end})
found = {t["traceID"].rjust(32, "0") for t in get(f"{base}/api/search?{q}").get("traces", [])}
missing = [i for i in ids if i not in found]
print(f"   Search (korrel8r path /api/search): {len(ids) - len(missing)}/{len(ids)} found")
if missing: fail = True
print(f"   k8s.pod.name on spans: {sorted(pod_attr)}")
if pod_attr != {"goose-tracegen"}: print("   ⚠️  k8sattributes did not tag spans with the pod name (korrel8r pod↔trace links need it)")
if os.environ.get("K8R"):
    try:
        q = 'k8s:Pod.v1.:{"namespace":"%s","name":"goose-tracegen"}' % os.environ["NS"]
        g = get("https://localhost:19444/api/v1alpha1/graphs/neighbours", json.dumps({"start": {"queries": [q]}, "depth": 1}).encode())
        cls = {n["class"]: n.get("count") for n in g.get("nodes", [])}
        tr = {k: v for k, v in cls.items() if k.startswith("trace:")}
        print(f"   korrel8r neighbours of goose-tracegen: trace={tr or 'none'} (informational)")
    except Exception as e:
        print(f"   ⚠️  korrel8r query failed: {e} (informational)")
print("   ✅ Traces stored and queryable through the Tempo gateway" if not fail else "   ❌ Verification failed")
sys.exit(1 if fail else 0)
PY
  local rc=$?
  [[ $rc -eq 0 ]] || die "verify failed."
  trace_step 5 "verify" 0 "" 2>/dev/null || true
}

# ── Stage: status ─────────────────────────────────────────────────────
stage_status() {
  echo ""; echo "== status =="
  echo "   tempo-product:         $(sub_src tempo-product "$TEMPO_OP_NS") $(sub_csv tempo-product "$TEMPO_OP_NS") $(csv_phase tempo-product "$TEMPO_OP_NS")"
  echo "   opentelemetry-product: $(sub_src opentelemetry-product "$OTEL_OP_NS") $(sub_csv opentelemetry-product "$OTEL_OP_NS") $(csv_phase opentelemetry-product "$OTEL_OP_NS")"
  echo "   TempoMonolithic:       $TEMPO Ready=$(cond tempomonolithic/$TEMPO "$TRACE_NS" Ready) size=$(oc get tempomonolithic $TEMPO -n $TRACE_NS -o jsonpath='{.spec.storage.traces.size}' 2>/dev/null)"
  echo "   Gateway service:       $(oc get svc "$GATEWAY" -n "$TRACE_NS" -o jsonpath='{range .spec.ports[*]}{.name}={.port} {end}' 2>/dev/null)"
  echo "   Collector:             $(oc get deploy "$OTEL_SA" -n "$TRACE_NS" -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null) (OTLP http://$OTEL_SA.$TRACE_NS.svc:4318, grpc :4317)"
  echo "   UIPlugin distributed-tracing: $(oc get uiplugin distributed-tracing -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null)"
  oc get pods -n "$TRACE_NS" --no-headers 2>/dev/null | awk '{printf "   Pod:                   %s %s %s\n",$1,$2,$3}'
  return 0
}

# ── Stage: teardown ───────────────────────────────────────────────────
stage_teardown() {
  echo ""; echo "== teardown =="
  local pvs csvs
  pvs=$(oc get pv -o jsonpath="{range .items[?(@.spec.claimRef.namespace==\"$TRACE_NS\")]}{.metadata.name}{\"\\n\"}{end}" 2>/dev/null || true)
  csvs="$(sub_csv tempo-product "$TEMPO_OP_NS") $(sub_csv opentelemetry-product "$OTEL_OP_NS")"
  if $DRY; then
    exists uiplugin distributed-tracing && plan "- UIPlugin distributed-tracing"
    exists opentelemetrycollector "$OTEL" -n "$TRACE_NS" && plan "- OpenTelemetryCollector $OTEL"
    exists clusterrole tempo-$TENANT-traces-write && plan "- ClusterRoles/Bindings tempo-$TENANT-traces-write, otel-k8sattributes"
    exists tempomonolithic "$TEMPO" -n "$TRACE_NS" && plan "- TempoMonolithic $TEMPO + PVC (all stored traces)"
    exists ns "$TRACE_NS" && plan "- namespace $TRACE_NS"
    exists subscription tempo-product -n "$TEMPO_OP_NS" && plan "- Subscription/CSV tempo-product"
    exists subscription opentelemetry-product -n "$OTEL_OP_NS" && plan "- Subscription/CSV opentelemetry-product"
    exists ns "$TEMPO_OP_NS" && plan "- namespace $TEMPO_OP_NS"
    exists ns "$OTEL_OP_NS" && plan "- namespace $OTEL_OP_NS"
    for pv in $pvs; do plan "- PV $pv (Retain)"; done
    expire_silences "$NOISE_ALERT"
    return 0
  fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "teardown deletes all stored traces. Re-run with CONFIRM=yes after user approval."
  expire_silences "$NOISE_ALERT"
  oc delete uiplugin distributed-tracing --ignore-not-found
  oc delete opentelemetrycollector "$OTEL" -n "$TRACE_NS" --ignore-not-found 2>/dev/null || true
  oc delete clusterrolebinding,clusterrole tempo-$TENANT-traces-write otel-k8sattributes --ignore-not-found
  oc delete tempomonolithic "$TEMPO" -n "$TRACE_NS" --ignore-not-found --wait=true 2>/dev/null || true
  oc delete pvc --all -n "$TRACE_NS" --ignore-not-found 2>/dev/null || true
  oc delete ns "$TRACE_NS" --ignore-not-found --timeout=300s || true
  oc delete subscription tempo-product -n "$TEMPO_OP_NS" --ignore-not-found
  oc delete subscription opentelemetry-product -n "$OTEL_OP_NS" --ignore-not-found
  for c in $csvs; do
    oc delete csv "$c" -n "$TEMPO_OP_NS" --ignore-not-found 2>/dev/null || true
    oc delete csv "$c" -n "$OTEL_OP_NS" --ignore-not-found 2>/dev/null || true
  done
  oc delete ns "$TEMPO_OP_NS" "$OTEL_OP_NS" --ignore-not-found --timeout=300s || true
  for pv in $pvs; do oc delete pv "$pv" --ignore-not-found; done
  echo "   ✅ Tracing removed (CRDs kept)"
}

echo "=== Distributed tracing: stage=$STAGE$($DRY && echo ' (dry-run)') ==="
stage_precheck
case "$STAGE" in
  precheck) ;;
  operators) stage_operators ;;
  tempo) stage_tempo ;;
  collector) stage_collector ;;
  all) stage_operators; stage_tempo; stage_collector ;;
  verify) stage_verify ;;
  status) stage_status ;;
  teardown) stage_teardown ;;
esac
if $DRY; then echo ""; (( PENDING )) && echo "DRY_RUN_RESULT=PENDING" || echo "DRY_RUN_RESULT=CONVERGED"; fi
echo ""; echo "=== Done ==="
trace_end 2>/dev/null || true
