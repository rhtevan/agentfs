#!/usr/bin/env bash
# shellcheck disable=SC2015  # 'probe && plan "=…" || plan "+…"' is safe: plan() always returns 0
# setup.sh — OpenShift Logging 6.x on CRC: Loki Operator + LokiStack on MCG
# object storage, Cluster Logging Operator + ClusterLogForwarder scoped to
# selected namespaces, a test log generator, verification and teardown.
#
# Usage: setup.sh <stage> [--dry-run]
#   precheck    Cluster reachable, MCG (NooBaa) Ready, ≥ MIN_FREE_GB disk free.
#   operators   loki-operator (openshift-operators-redhat, AllNamespaces) and
#               cluster-logging (openshift-logging), both redhat-operators/stable-6.7.
#   storage     ObjectBucketClaim + LokiStack S3 Secret + service-CA ConfigMap.
#   lokistack   LokiStack 'logging-loki' (name/namespace expected by korrel8r),
#               size LOKI_SIZE, retention RETENTION_DAYS, tenants openshift-logging.
#   forwarder   ServiceAccount + ClusterRoleBindings + ClusterLogForwarder
#               'collector': application logs from LOG_NAMESPACES only → LokiStack.
#   loggen      Test workload 'goose-loggen' in LOGGEN_NS (PSA restricted,
#               one numbered line per second).
#   loggen-remove  Delete only the 'goose-loggen' Deployment (namespace and
#               logging stack kept). Requires CONFIRM=yes.
#   all         operators storage lokistack forwarder loggen.
#               NOTE: 'all' re-applies the forwarder with the current
#               LOG_NAMESPACES — pass the same list every time.
#   verify      Loki completeness for goose-loggen (sequence gaps/duplicates,
#               cross-check with oc logs) and namespace isolation.
#   status      Read-only state report.
#   teardown    Remove everything above (and UIPlugin 'logging'); keeps the
#               namespace LOGGEN_NS itself. Requires CONFIRM=yes.
#
# Options:
#   --dry-run   Report planned changes; prints DRY_RUN_RESULT=CONVERGED|PENDING.
#
# Environment (defaults):
#   LOG_NAMESPACES=goose      comma-separated namespaces to collect (globs allowed)
#   LOG_RATE=100              per-container max records/s (excess dropped silently)
#   LOKI_SIZE=1x.demo         RETENTION_DAYS=2
#   LOGGEN_NS=goose           LOG_CHANNEL=stable-6.7     MIN_FREE_GB=80
#   CONFIRM=yes               required by teardown
#
# Exit codes: 0 success · 1 error · 2 usage
#
# Verified: CRC 2.65.0 / OCP 5.0.0, loki-operator v6.7.0, cluster-logging v6.7.0,
# ODF MCG 5.0.0-rhodf.

set -euo pipefail

# shellcheck source=/dev/null  # optional trace library, may be absent

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-logging-config" "1.1.0" 2>/dev/null || true

LOKI_NS="openshift-operators-redhat"
LOG_NS="openshift-logging"
CHANNEL="${LOG_CHANNEL:-stable-6.7}"
SOURCE="redhat-operators"
MIN_FREE_GB="${MIN_FREE_GB:-80}"
CSV_TIMEOUT="${CSV_TIMEOUT:-600}"
LOKI="logging-loki"
OBC="logging-loki-bucket"
S3_SECRET="logging-loki-s3"
S3_CA="logging-loki-s3-ca"
LOKI_SIZE="${LOKI_SIZE:-1x.demo}"
RETENTION_DAYS="${RETENTION_DAYS:-2}"
SC="${LOKI_STORAGECLASS:-crc-csi-hostpath-provisioner}"
SA="logcollector"
CLF="collector"
LOG_NAMESPACES="${LOG_NAMESPACES:-goose}"
LOG_RATE="${LOG_RATE:-100}"
LOGGEN_NS="${LOGGEN_NS:-goose}"
LOGGEN="goose-loggen"
LOGGEN_IMAGE="${LOGGEN_IMAGE:-registry.access.redhat.com/ubi9/ubi-minimal:latest}"
MANAGED_LABEL="app.kubernetes.io/managed-by=crc-logging-config"

usage() { sed -n '2,42p' "$0"; }

# LOG_NAMESPACES: accept commas and/or spaces; store comma-joined (the form
# clf_ns() returns, so the dry-run comparison is exact). Names are DNS labels;
# '*' globs are allowed (CLF includes).
LOG_NAMESPACES=$(tr ' ' ',' <<<"$LOG_NAMESPACES" | tr -s ',' | sed 's/^,//; s/,$//')
IFS=',' read -r -a _NS_LIST <<<"$LOG_NAMESPACES"
(( ${#_NS_LIST[@]} > 0 )) || { echo "LOG_NAMESPACES is empty" >&2; exit 2; }
for _n in "${_NS_LIST[@]}"; do
  [[ "$_n" =~ ^[a-z0-9*]([-a-z0-9*]{0,61}[a-z0-9*])?$ ]] || { echo "Invalid namespace in LOG_NAMESPACES: '$_n'" >&2; exit 2; }
done

STAGE=""; DRY=false
for a in "$@"; do
  case "$a" in
    precheck|operators|storage|lokistack|forwarder|loggen|loggen-remove|all|verify|status|teardown)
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
  until "$@"; do
    (( $(date +%s) < deadline )) || return 1
    sleep 10
  done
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

stage_precheck() {
  echo "1. Pre-checks..."
  oc whoami >/dev/null 2>&1 || die "Cannot connect to the cluster."
  echo "   ✅ Connected as $(oc whoami); OCP $(oc get clusterversion version -o jsonpath='{.status.desired.version}')"
  [[ "$STAGE" == "status" || "$STAGE" == "teardown" || "$STAGE" == "loggen-remove" ]] && return 0
  local nb; nb=$(oc get noobaa noobaa -n openshift-storage -o jsonpath='{.status.phase}' 2>/dev/null || true)
  [[ "$nb" == "Ready" ]] || die "MCG/NooBaa not Ready (phase='$nb'). Run the crc-odf-mcg-config skill first."
  echo "   ✅ MCG (NooBaa) Ready"
  local free; free=$(disk_free_gb)
  [[ -n "$free" ]] || die "Cannot read VM disk usage (crc status -o json)."
  (( free >= MIN_FREE_GB )) || die "Only ${free} GB free on the CRC VM disk; need ≥ ${MIN_FREE_GB} GB."
  echo "   ✅ VM disk free: ${free} GB"
  trace_step 1 "precheck" 0 "" 2>/dev/null || true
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
  # source is pinned: 'loki-operator' also exists in community-operators.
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
  ensure_operator "$LOKI_NS" loki-operator
  ensure_operator "$LOG_NS" cluster-logging
  trace_step 2 "operators" 0 "" 2>/dev/null || true
}

# ── Stage: storage ────────────────────────────────────────────────────
obc_bound() { [[ "$(oc get obc "$OBC" -n "$LOG_NS" -o jsonpath='{.status.phase}' 2>/dev/null)" == "Bound" ]]; }
ca_ready()  { [[ -n "$(oc get cm "$S3_CA" -n "$LOG_NS" -o jsonpath='{.data.service-ca\.crt}' 2>/dev/null)" ]]; }

stage_storage() {
  echo ""; echo "== storage =="
  if $DRY; then
    obc_bound && plan "= ObjectBucketClaim $OBC Bound" || plan "+ ObjectBucketClaim $OBC (openshift-storage.noobaa.io)"
    exists secret "$S3_SECRET" -n "$LOG_NS" && plan "= Secret $S3_SECRET" || plan "+ Secret $S3_SECRET (s3: endpoint, bucketnames, keys)"
    ca_ready && plan "= ConfigMap $S3_CA (service CA injected)" || plan "+ ConfigMap $S3_CA (service CA injection)"
    return
  fi
  exists ns "$LOG_NS" || die "Namespace $LOG_NS missing — run 'operators' first."
  oc apply -f - >/dev/null <<EOF
apiVersion: objectbucket.io/v1alpha1
kind: ObjectBucketClaim
metadata:
  name: $OBC
  namespace: $LOG_NS
  labels:
    app.kubernetes.io/managed-by: crc-logging-config
spec:
  generateBucketName: $OBC
  storageClassName: openshift-storage.noobaa.io
EOF
  wait_for "OBC $OBC Bound" 300 obc_bound || die "OBC not Bound: $(oc get obc "$OBC" -n "$LOG_NS" -o jsonpath='{.status}')"
  local host port bucket region ak sk
  host=$(oc get cm "$OBC" -n "$LOG_NS" -o jsonpath='{.data.BUCKET_HOST}')
  port=$(oc get cm "$OBC" -n "$LOG_NS" -o jsonpath='{.data.BUCKET_PORT}')
  bucket=$(oc get cm "$OBC" -n "$LOG_NS" -o jsonpath='{.data.BUCKET_NAME}')
  region=$(oc get cm "$OBC" -n "$LOG_NS" -o jsonpath='{.data.BUCKET_REGION}')
  ak=$(oc get secret "$OBC" -n "$LOG_NS" -o jsonpath='{.data.AWS_ACCESS_KEY_ID}' | base64 -d)
  sk=$(oc get secret "$OBC" -n "$LOG_NS" -o jsonpath='{.data.AWS_SECRET_ACCESS_KEY}' | base64 -d)
  [[ -n "$host" && -n "$bucket" && -n "$ak" && -n "$sk" ]] || die "OBC ConfigMap/Secret incomplete."
  oc create secret generic "$S3_SECRET" -n "$LOG_NS" \
    --from-literal=endpoint="https://${host}:${port:-443}" \
    --from-literal=bucketnames="$bucket" \
    --from-literal=access_key_id="$ak" \
    --from-literal=access_key_secret="$sk" \
    --from-literal=region="${region:-us-east-1}" \
    --dry-run=client -o yaml | oc label --local -f - "$MANAGED_LABEL" -o yaml | oc apply -f - >/dev/null
  echo "   ✅ Secret $S3_SECRET → https://${host}:${port:-443} bucket $bucket"
  oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: $S3_CA
  namespace: $LOG_NS
  labels:
    app.kubernetes.io/managed-by: crc-logging-config
  annotations:
    service.beta.openshift.io/inject-cabundle: "true"
EOF
  wait_for "ConfigMap $S3_CA has service-ca.crt" 120 ca_ready || die "Service CA not injected into $S3_CA."
  trace_step 3 "storage" 0 "" 2>/dev/null || true
}

# ── Stage: lokistack ──────────────────────────────────────────────────
loki_ready() { [[ "$(cond lokistack/$LOKI "$LOG_NS" Ready)" == "True" ]]; }
loki_spec()  { oc get lokistack "$LOKI" -n "$LOG_NS" -o jsonpath='{.spec.size}/{.spec.limits.global.retention.days}/{.spec.tenants.mode}' 2>/dev/null || true; }

stage_lokistack() {
  echo ""; echo "== lokistack =="
  local want="$LOKI_SIZE/$RETENTION_DAYS/openshift-logging"
  if $DRY; then
    exists secret "$S3_SECRET" -n "$LOG_NS" || plan "! Secret $S3_SECRET missing — run 'storage' first"
    if [[ "$(loki_spec)" == "$want" ]]; then plan "= LokiStack $LOKI ($want)"
    elif exists lokistack "$LOKI" -n "$LOG_NS"; then plan "~ LokiStack $LOKI $(loki_spec) → $want"
    else plan "+ LokiStack $LOKI (size $LOKI_SIZE, retention ${RETENTION_DAYS}d, tenants openshift-logging)"; fi
    loki_ready && plan "= LokiStack Ready" || plan "… wait LokiStack Ready"
    return
  fi
  exists secret "$S3_SECRET" -n "$LOG_NS" || die "Secret $S3_SECRET missing — run 'storage' first."
  oc apply -f - >/dev/null <<EOF
apiVersion: loki.grafana.com/v1
kind: LokiStack
metadata:
  name: $LOKI
  namespace: $LOG_NS
spec:
  size: $LOKI_SIZE
  storageClassName: $SC
  storage:
    schemas:
    - version: v13
      effectiveDate: "2024-10-25"
    secret:
      name: $S3_SECRET
      type: s3
    tls:
      caName: $S3_CA
      caKey: service-ca.crt
  limits:
    global:
      retention:
        days: $RETENTION_DAYS
  tenants:
    mode: openshift-logging
EOF
  wait_for "LokiStack $LOKI Ready" 900 loki_ready || {
    oc get lokistack "$LOKI" -n "$LOG_NS" -o jsonpath='{range .status.conditions[*]}      {.type}={.status} {.reason}: {.message}{"\n"}{end}' | cut -c1-250
    oc get pods -n "$LOG_NS" --no-headers | grep -v Running | sed 's/^/      /'
    die "LokiStack not Ready."; }
  trace_step 4 "lokistack" 0 "" 2>/dev/null || true
}

# ── Stage: forwarder ──────────────────────────────────────────────────
includes_yaml() {
  local IFS=','; local n
  for n in $LOG_NAMESPACES; do printf '        - namespace: %s\n' "$n"; done
}
clf_ready() { [[ "$(cond clusterlogforwarder/$CLF "$LOG_NS" Ready)" == "True" ]]; }
clf_ns()    { oc get clusterlogforwarder "$CLF" -n "$LOG_NS" -o jsonpath='{range .spec.inputs[*].application.includes[*]}{.namespace}{","}{end}' 2>/dev/null | sed 's/,$//'; }
clf_rate()  { oc get clusterlogforwarder "$CLF" -n "$LOG_NS" -o jsonpath='{.spec.inputs[0].application.tuning.rateLimitPerContainer.maxRecordsPerSecond}' 2>/dev/null || true; }

stage_forwarder() {
  echo ""; echo "== forwarder =="
  if $DRY; then
    loki_ready || plan "! LokiStack $LOKI not Ready — run 'lokistack' first"
    exists sa "$SA" -n "$LOG_NS" && plan "= ServiceAccount $SA" || plan "+ ServiceAccount $SA + ClusterRoleBindings (collect-application-logs, logging-collector-logs-writer)"
    if [[ "$(clf_ns)" == "$LOG_NAMESPACES" && "$(clf_rate)" == "$LOG_RATE" ]]; then plan "= ClusterLogForwarder $CLF (namespaces: $LOG_NAMESPACES, ${LOG_RATE}/s per container)"
    elif exists clusterlogforwarder "$CLF" -n "$LOG_NS"; then plan "~ ClusterLogForwarder $CLF namespaces '$(clf_ns)' rate '$(clf_rate)' → '$LOG_NAMESPACES' ${LOG_RATE}/s"
    else plan "+ ClusterLogForwarder $CLF (application logs from: $LOG_NAMESPACES → LokiStack $LOKI)"; fi
    clf_ready && plan "= ClusterLogForwarder Ready" || plan "… wait ClusterLogForwarder Ready + collector rollout"
    return
  fi
  loki_ready || die "LokiStack $LOKI not Ready — run 'lokistack' first."
  oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ServiceAccount
metadata:
  name: $SA
  namespace: $LOG_NS
  labels:
    app.kubernetes.io/managed-by: crc-logging-config
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: $SA-collect-application-logs
  labels:
    app.kubernetes.io/managed-by: crc-logging-config
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: collect-application-logs
subjects:
- kind: ServiceAccount
  name: $SA
  namespace: $LOG_NS
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: $SA-logs-writer
  labels:
    app.kubernetes.io/managed-by: crc-logging-config
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: logging-collector-logs-writer
subjects:
- kind: ServiceAccount
  name: $SA
  namespace: $LOG_NS
---
apiVersion: observability.openshift.io/v1
kind: ClusterLogForwarder
metadata:
  name: $CLF
  namespace: $LOG_NS
spec:
  serviceAccount:
    name: $SA
  inputs:
  - name: selected-apps
    type: application
    application:
      includes:
$(includes_yaml)
      tuning:
        rateLimitPerContainer:
          maxRecordsPerSecond: $LOG_RATE
  outputs:
  - name: default-lokistack
    type: lokiStack
    lokiStack:
      target:
        name: $LOKI
        namespace: $LOG_NS
      authentication:
        token:
          from: serviceAccount
    tls:
      ca:
        key: service-ca.crt
        configMapName: openshift-service-ca.crt
  pipelines:
  - name: selected-apps-to-loki
    inputRefs:
    - selected-apps
    outputRefs:
    - default-lokistack
EOF
  wait_for "ClusterLogForwarder $CLF Ready" 300 clf_ready || {
    oc get clusterlogforwarder "$CLF" -n "$LOG_NS" -o jsonpath='{range .status.conditions[*]}      {.type}={.status} {.reason}: {.message}{"\n"}{end}' | cut -c1-250
    die "ClusterLogForwarder not Ready."; }
  wait_for "collector DaemonSet created" 120 exists daemonset "$CLF" -n "$LOG_NS" || die "collector DaemonSet not created."
  oc rollout status daemonset/"$CLF" -n "$LOG_NS" --timeout=300s >/dev/null || die "collector DaemonSet did not roll out."
  echo "   ✅ collector DaemonSet rolled out (namespaces: $LOG_NAMESPACES)"
  trace_step 5 "forwarder" 0 "" 2>/dev/null || true
}

# ── Stage: loggen ─────────────────────────────────────────────────────
stage_loggen() {
  echo ""; echo "== loggen =="
  if $DRY; then
    exists ns "$LOGGEN_NS" || plan "! namespace $LOGGEN_NS missing — apply will stop"
    if exists deploy "$LOGGEN" -n "$LOGGEN_NS" && [[ "$(oc get deploy "$LOGGEN" -n "$LOGGEN_NS" -o jsonpath='{.status.readyReplicas}')" == "1" ]]; then
      plan "= Deployment $LOGGEN in $LOGGEN_NS (1/1)"
    else plan "+ Deployment $LOGGEN in $LOGGEN_NS (1 numbered line/s, PSA restricted)"; fi
    return
  fi
  exists ns "$LOGGEN_NS" || die "Namespace $LOGGEN_NS does not exist (this skill does not create it)."
  oc apply -f - >/dev/null <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $LOGGEN
  namespace: $LOGGEN_NS
  labels:
    app: $LOGGEN
    app.kubernetes.io/managed-by: crc-logging-config
spec:
  replicas: 1
  selector:
    matchLabels:
      app: $LOGGEN
  template:
    metadata:
      labels:
        app: $LOGGEN
    spec:
      securityContext:
        runAsNonRoot: true
        seccompProfile:
          type: RuntimeDefault
      containers:
      - name: loggen
        image: $LOGGEN_IMAGE
        command: ["/bin/bash", "-c"]
        args:
        - 'i=0; while true; do i=\$((i+1)); echo "goose-loggen seq=\$i ts=\$(date -u +%Y-%m-%dT%H:%M:%SZ) host=\$HOSTNAME"; sleep 1; done'
        resources:
          requests: {cpu: 5m, memory: 16Mi}
          limits: {cpu: 50m, memory: 32Mi}
        securityContext:
          allowPrivilegeEscalation: false
          capabilities:
            drop: ["ALL"]
EOF
  oc rollout status deploy/"$LOGGEN" -n "$LOGGEN_NS" --timeout=180s >/dev/null || die "$LOGGEN did not roll out."
  echo "   ✅ $LOGGEN running in $LOGGEN_NS"
  trace_step 6 "loggen" 0 "" 2>/dev/null || true
}

# ── Stage: loggen-remove ──────────────────────────────────────────────
loggen_pods() { oc get pods -n "$LOGGEN_NS" -l app="$LOGGEN" --no-headers 2>/dev/null | wc -l; }
stage_loggen_remove() {
  echo ""; echo "== loggen-remove =="
  if $DRY; then
    if exists deploy "$LOGGEN" -n "$LOGGEN_NS"; then plan "- Deployment $LOGGEN in $LOGGEN_NS (namespace and logging stack kept)"
    elif (( $(loggen_pods) > 0 )); then plan "… wait for $(loggen_pods) terminating $LOGGEN pod(s)"
    else plan "= no Deployment $LOGGEN in $LOGGEN_NS"; fi
    return
  fi
  if ! exists deploy "$LOGGEN" -n "$LOGGEN_NS" && (( $(loggen_pods) == 0 )); then
    echo "   ✅ $LOGGEN not present in $LOGGEN_NS (nothing to remove)"; return 0
  fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "loggen-remove deletes Deployment $LOGGEN. Re-run with CONFIRM=yes after user approval."
  oc delete deploy "$LOGGEN" -n "$LOGGEN_NS" --ignore-not-found --wait=true --timeout=120s >/dev/null
  wait_for "$LOGGEN pods gone from $LOGGEN_NS" 120 bash -c "(( \$(oc get pods -n $LOGGEN_NS -l app=$LOGGEN --no-headers 2>/dev/null | wc -l) == 0 ))" \
    || die "$LOGGEN pods still present after 120 s."
  echo "   ✅ $LOGGEN removed (namespace $LOGGEN_NS and logging stack kept; 'verify' needs 'loggen' again)"
  trace_step 7 "loggen-remove" 0 "" 2>/dev/null || true
}

# ── Stage: verify ─────────────────────────────────────────────────────
stage_verify() {
  echo ""; echo "== verify =="
  loki_ready || die "LokiStack not Ready."
  exists deploy "$LOGGEN" -n "$LOGGEN_NS" || die "$LOGGEN not deployed — run 'loggen' first."
  local port=18080 pf
  oc port-forward -n "$LOG_NS" svc/"$LOKI"-gateway-http "$port":8080 >/dev/null 2>&1 & pf=$!
  trap 'kill $pf 2>/dev/null || true' RETURN
  sleep 3
  local pod start age; pod=$(oc get pod -n "$LOGGEN_NS" -l app="$LOGGEN" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}')
  [[ -n "$pod" ]] || die "No running $LOGGEN pod."
  start=$(date -d "$(oc get pod "$pod" -n "$LOGGEN_NS" -o jsonpath='{.status.startTime}')" +%s)
  age=$(( $(date +%s) - start ))
  if (( age < 180 )); then
    echo "   … $LOGGEN pod is ${age}s old; waiting $((180 - age))s so the query window (ends 60 s ago) has data"
    sleep $((180 - age))
  fi
  oc logs -n "$LOGGEN_NS" "$pod" -c loggen --since=20m > /tmp/crc-logging-verify-ocl.txt 2>/dev/null || true
  TOKEN="$(oc whoami -t)" PORT="$port" NS="$LOGGEN_NS" COLLECTED="$LOG_NAMESPACES" OCL=/tmp/crc-logging-verify-ocl.txt POD="$pod" PODSTART="$start" python3 - <<'PY'
import json, os, re, ssl, sys, time, urllib.parse, urllib.request
ctx = ssl._create_unverified_context()   # localhost port-forward; cert is for the service name
base = f"https://localhost:{os.environ['PORT']}/api/logs/v1/application/loki/api/v1"
hdr = {"Authorization": "Bearer " + os.environ["TOKEN"]}
def get(path, **q):
    url = base + path + "?" + urllib.parse.urlencode(q)
    with urllib.request.urlopen(urllib.request.Request(url, headers=hdr), context=ctx, timeout=60) as r:
        return json.load(r)
now = time.time(); end = now - 60; start = max(end - 600, float(os.environ['PODSTART']))   # <=10-min window ending 60 s ago
sel = '{kubernetes_namespace_name="%s",kubernetes_pod_name="%s"}' % (os.environ["NS"], os.environ["POD"])
res = get("/query_range", query=sel, start=int(start*1e9), end=int(end*1e9), limit=5000, direction="forward")
seqs = []
for stream in res["data"]["result"]:
    for _, line in stream["values"]:
        m = re.search(r"seq=(\d+)", line)
        if m: seqs.append(int(m.group(1)))
fail = False
if not seqs:
    print("   ❌ Loki returned no goose-loggen lines in the window"); sys.exit(1)
lo, hi, n, uniq = min(seqs), max(seqs), len(seqs), len(set(seqs))
gaps = (hi - lo + 1) - uniq; dups = n - uniq
print(f"   Loki window: seq {lo}..{hi}, lines={n}, unique={uniq}, gaps={gaps}, duplicates={dups}")
ocl = set(int(m.group(1)) for m in re.finditer(r"seq=(\d+)", open(os.environ["OCL"]).read()))
in_range = {s for s in ocl if lo <= s <= hi}
print(f"   oc logs same range: {len(in_range)} lines; missing in Loki: {len(in_range - set(seqs))}")
if gaps or dups or (in_range - set(seqs)): fail = True
iso = get("/query", query='sum by (kubernetes_namespace_name) (count_over_time({log_type="application"}[1h]))')
nss = sorted(r["metric"].get("kubernetes_namespace_name", "?") for r in iso["data"]["result"])
allowed = [p.strip() for p in os.environ["COLLECTED"].split(",")]
import fnmatch
bad = [x for x in nss if not any(fnmatch.fnmatch(x, a) for a in allowed)]
print(f"   Namespaces in Loki (last 1h): {nss}")
if bad: print(f"   ❌ Unexpected namespaces: {bad}"); fail = True
print("   ✅ Loki completeness and namespace isolation verified" if not fail else "   ❌ Verification failed")
sys.exit(1 if fail else 0)
PY
  local rc=$?
  rm -f /tmp/crc-logging-verify-ocl.txt
  [[ $rc -eq 0 ]] || die "verify failed."
  trace_step 7 "verify" 0 "" 2>/dev/null || true
}

# ── Stage: status ─────────────────────────────────────────────────────
stage_status() {
  echo ""; echo "== status =="
  echo "   loki-operator:   $(sub_src loki-operator "$LOKI_NS") $(sub_csv loki-operator "$LOKI_NS") $(csv_phase loki-operator "$LOKI_NS")"
  echo "   cluster-logging: $(sub_src cluster-logging "$LOG_NS") $(sub_csv cluster-logging "$LOG_NS") $(csv_phase cluster-logging "$LOG_NS")"
  echo "   OBC:             $(oc get obc "$OBC" -n "$LOG_NS" -o jsonpath='{.status.phase}' 2>/dev/null)"
  echo "   LokiStack:       $(loki_spec) Ready=$(cond lokistack/$LOKI "$LOG_NS" Ready)"
  echo "   CLF:             namespaces=$(clf_ns) rate=$(clf_rate) Ready=$(cond clusterlogforwarder/$CLF "$LOG_NS" Ready)"
  echo "   Loggen:          $(oc get deploy "$LOGGEN" -n "$LOGGEN_NS" -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null)"
  echo "   UIPlugin logging: $(oc get uiplugin logging -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null)"
  oc get pods -n "$LOG_NS" --no-headers 2>/dev/null | awk '{printf "   Pod:             %s %s %s\n",$1,$2,$3}'
  return 0
}

# ── Stage: teardown ───────────────────────────────────────────────────
stage_teardown() {
  echo ""; echo "== teardown =="
  local pvs csvs
  pvs=$(oc get pv -o jsonpath="{range .items[?(@.spec.claimRef.namespace==\"$LOG_NS\")]}{.metadata.name}{\"\\n\"}{end}" 2>/dev/null || true)
  csvs="$(sub_csv cluster-logging "$LOG_NS") $(sub_csv loki-operator "$LOKI_NS")"
  if $DRY; then
    exists uiplugin logging && plan "- UIPlugin logging"
    exists deploy "$LOGGEN" -n "$LOGGEN_NS" && plan "- Deployment $LOGGEN ($LOGGEN_NS; namespace kept)"
    exists clusterlogforwarder "$CLF" -n "$LOG_NS" && plan "- ClusterLogForwarder $CLF, SA $SA, ClusterRoleBindings"
    exists lokistack "$LOKI" -n "$LOG_NS" && plan "- LokiStack $LOKI + PVCs"
    exists obc "$OBC" -n "$LOG_NS" && plan "- ObjectBucketClaim $OBC (bucket and all log data)"
    for s in loki-operator:$LOKI_NS cluster-logging:$LOG_NS; do exists subscription "${s%%:*}" -n "${s##*:}" && plan "- Subscription/CSV ${s%%:*}"; done
    exists ns "$LOG_NS" && plan "- namespace $LOG_NS"
    exists ns "$LOKI_NS" && plan "- namespace $LOKI_NS"
    for v in $pvs; do plan "- PV $v (Retain)"; done
    return
  fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "teardown deletes all collected logs. Re-run with CONFIRM=yes after user approval."
  oc delete uiplugin logging --ignore-not-found --wait=true --timeout=120s
  oc delete deploy "$LOGGEN" -n "$LOGGEN_NS" --ignore-not-found
  oc delete clusterlogforwarder "$CLF" -n "$LOG_NS" --ignore-not-found --wait=true --timeout=120s
  oc delete clusterrolebinding "$SA-collect-application-logs" "$SA-logs-writer" --ignore-not-found
  oc delete sa "$SA" -n "$LOG_NS" --ignore-not-found
  oc delete lokistack "$LOKI" -n "$LOG_NS" --ignore-not-found --wait=true --timeout=300s
  oc delete pvc -n "$LOG_NS" -l app.kubernetes.io/instance="$LOKI" --ignore-not-found --wait=true --timeout=300s
  # OBC before namespace: avoids the objectbucket.io/finalizer race on the Secret.
  if exists obc "$OBC" -n "$LOG_NS"; then
    oc delete obc "$OBC" -n "$LOG_NS" --wait=true --timeout=300s
    wait_for "OBC Secret released" 120 bash -c "! oc get secret $OBC -n $LOG_NS >/dev/null 2>&1" || die "OBC Secret $OBC still present (finalizer)."
  fi
  oc delete secret "$S3_SECRET" -n "$LOG_NS" --ignore-not-found
  oc delete cm "$S3_CA" -n "$LOG_NS" --ignore-not-found
  oc delete subscription cluster-logging -n "$LOG_NS" --ignore-not-found
  oc delete subscription loki-operator -n "$LOKI_NS" --ignore-not-found
  for c in $csvs; do
    [[ -n "$c" ]] || continue
    oc delete csv "$c" -n "$LOG_NS" --ignore-not-found; oc delete csv "$c" -n "$LOKI_NS" --ignore-not-found
  done
  oc delete ns "$LOG_NS" "$LOKI_NS" --ignore-not-found --wait=true --timeout=300s
  for v in $pvs; do oc delete pv "$v" --ignore-not-found; done
  echo "   ✅ Teardown complete (CRDs kept; namespace $LOGGEN_NS kept)"
  trace_step 8 "teardown" 0 "" 2>/dev/null || true
}

echo "=== OpenShift Logging: stage=$STAGE$($DRY && echo ' (dry-run)') ==="
stage_precheck
case "$STAGE" in
  precheck)  ;;
  operators) stage_operators ;;
  storage)   stage_storage ;;
  lokistack) stage_lokistack ;;
  forwarder) stage_forwarder ;;
  loggen)    stage_loggen ;;
  loggen-remove) stage_loggen_remove ;;
  all)       stage_operators; stage_storage; stage_lokistack; stage_forwarder; stage_loggen ;;
  verify)    stage_verify ;;
  status)    stage_status ;;
  teardown)  stage_teardown ;;
esac
if $DRY; then echo ""; [[ "$PENDING" -eq 0 ]] && echo "DRY_RUN_RESULT=CONVERGED" || echo "DRY_RUN_RESULT=PENDING"; fi
echo ""; echo "=== Done ==="
trace_end 2>/dev/null || true
