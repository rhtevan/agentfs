#!/usr/bin/env bash
# shellcheck disable=SC2015  # 'probe && plan "=…" || plan "+…"' is safe: plan() always returns 0
# setup.sh — Network Observability Operator (NOO) 2.x on CRC (OCP 5), wired
# into COO: flows stored in LokiStack 'loki' in 'netobserv' (MCG bucket), so
# korrel8r's fixed netflow store https://loki-gateway-http.netobserv.svc:8080
# resolves, and the Troubleshooting Panel can follow pod → network flows.
#
# Usage: setup.sh <stage> [--dry-run]
#   precheck       Cluster reachable, OVN-Kubernetes, MCG (NooBaa) Ready,
#                  Loki Operator Succeeded and watching all namespaces,
#                  memory requests ≤ MAX_MEM_PCT, ≥ MIN_FREE_GB disk free.
#   install        Namespace OP_NS + OperatorGroup (AllNamespaces) +
#                  Subscription netobserv-operator (redhat-operators/NOO_CHANNEL).
#   loki           Namespace 'netobserv', OBC + S3 Secret + service-CA ConfigMap,
#                  LokiStack 'loki' (size LOKI_SIZE, tenants openshift-network).
#   flowcollector  FlowCollector 'cluster' (LokiStack mode, eBPF FEATURES,
#                  privileged agent, sampling SAMPLING, NetworkPolicy that also
#                  admits the COO and Lightspeed namespaces).
#   all            install loki flowcollector.
#   verify         FlowCollector Ready, flows in Loki (tenant 'network'),
#                  korrel8r returns netflow neighbours for a pod, memory gate,
#                  AgenticRuns opened by NetObserv alerts.
#   status         Read-only state report.
#   teardown       Remove FlowCollector, LokiStack, bucket, operator and both
#                  namespaces (CRDs kept). Requires CONFIRM=yes.
#
# Options:
#   --dry-run   Report planned changes; prints DRY_RUN_RESULT=CONVERGED|PENDING.
#
# Environment (defaults):
#   NOO_CHANNEL=stable   OP_NS=openshift-netobserv-operator   LOKI_SIZE=1x.demo
#   RETENTION_DAYS=2     SAMPLING=50     CONSUMER_REPLICAS=1    MIN_FREE_GB=80
#   FEATURES=PacketDrop,DNSTracking,FlowRTT,PacketTranslation,UDNMapping,IPSec,TLSTracking
#   MAX_MEM_PCT=75       VERIFY_NS=openshift-console (pod used for korrel8r)
#   CONFIRM=yes          required by teardown
#
# Exit codes: 0 success · 1 error · 2 usage
#
# Verified: CRC 2.65.0 / OCP 5.0.0, network-observability-operator v2.0.1,
# loki-operator v6.7.0, COO v1.5.5, ODF MCG 5.0.0-rhodf.

set -euo pipefail

# shellcheck source=/dev/null  # optional trace library, may be absent

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-noo-config" "2.0.0" 2>/dev/null || true

OP_NS="${OP_NS:-openshift-netobserv-operator}"
NS="netobserv"                      # fixed: korrel8r netflow URL names it
PRIV_NS="netobserv-privileged"      # created by the operator for the eBPF agent
CHANNEL="${NOO_CHANNEL:-stable}"
SOURCE="redhat-operators"
PKG="netobserv-operator"
FC="cluster"
LOKI="loki"                         # fixed: gateway service loki-gateway-http
OBC="netobserv-loki-bucket"
S3_SECRET="loki-s3"
S3_CA="loki-s3-ca"
LOKI_SIZE="${LOKI_SIZE:-1x.demo}"
RETENTION_DAYS="${RETENTION_DAYS:-2}"
SC="${LOKI_STORAGECLASS:-crc-csi-hostpath-provisioner}"
SAMPLING="${SAMPLING:-50}"
CONSUMER_REPLICAS="${CONSUMER_REPLICAS:-1}"
# All GA features in v2.0.1 (NetworkEvents = Tech Preview, EbpfManager = unsupported: excluded).
FEATURES="${FEATURES:-PacketDrop,DNSTracking,FlowRTT,PacketTranslation,UDNMapping,IPSec,TLSTracking}"
MAX_MEM_PCT="${MAX_MEM_PCT:-75}"
MIN_FREE_GB="${MIN_FREE_GB:-80}"
CSV_TIMEOUT="${CSV_TIMEOUT:-600}"
COO_NS="openshift-cluster-observability-operator"
OLS_NS="openshift-lightspeed"
VERIFY_NS="${VERIFY_NS:-openshift-console}"
MANAGED_LABEL="app.kubernetes.io/managed-by=crc-noo-config"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '2,40p' "$0"; }
STAGE=""; DRY=false
for a in "$@"; do
  case "$a" in
    precheck|install|loki|flowcollector|all|verify|status|teardown)
      [[ -z "$STAGE" ]] || { usage >&2; exit 2; }; STAGE="$a" ;;
    --dry-run) DRY=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $a" >&2; usage >&2; exit 2 ;;
  esac
done
[[ -n "$STAGE" ]] || { usage >&2; exit 2; }
[[ "$SAMPLING" =~ ^[0-9]+$ && "$CONSUMER_REPLICAS" =~ ^[1-9][0-9]*$ && "$MAX_MEM_PCT" =~ ^[0-9]+$ ]] \
  || { echo "SAMPLING, CONSUMER_REPLICAS and MAX_MEM_PCT must be integers" >&2; exit 2; }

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

exists()    { oc get "$@" >/dev/null 2>&1; }
cond()      { oc get "$1" -n "$2" -o jsonpath="{.status.conditions[?(@.type==\"$3\")].status}" 2>/dev/null || true; }
sub_csv()   { oc get subscription "$PKG" -n "$OP_NS" -o jsonpath='{.status.installedCSV}' 2>/dev/null || true; }
sub_src()   { oc get subscription "$PKG" -n "$OP_NS" -o jsonpath='{.spec.source}/{.spec.channel}' 2>/dev/null || true; }
csv_phase() { local c; c=$(sub_csv); [[ -n "$c" ]] && oc get csv "$c" -n "$OP_NS" -o jsonpath='{.status.phase}' 2>/dev/null || true; }
csv_ok()    { [[ "$(csv_phase)" == "Succeeded" ]]; }
other_sub() { oc get subscription -A -o jsonpath='{range .items[?(@.spec.name=="netobserv-operator")]}{.metadata.namespace}{"\n"}{end}' 2>/dev/null | grep -vx "$OP_NS" || true; }
mem_pct()   { oc describe node 2>/dev/null | awk '/Allocated resources/{f=1} f&&$1=="memory"{gsub(/[()%]/,"",$3); print $3; exit}'; }
disk_free_gb() {
  crc status -o json 2>/dev/null | python3 -c 'import sys,json; d=json.load(sys.stdin); print(int((d["diskSize"]-d["diskUsage"])/1e9))' 2>/dev/null || echo ""
}

# ── Stage: precheck ───────────────────────────────────────────────────
stage_precheck() {
  echo "1. Pre-checks..."
  oc whoami >/dev/null 2>&1 || die "Cannot connect to the cluster."
  echo "   ✅ Connected as $(oc whoami); OCP $(oc get clusterversion version -o jsonpath='{.status.desired.version}')"
  [[ "$STAGE" == "status" || "$STAGE" == "teardown" || "$STAGE" == "verify" ]] && return 0
  local net nb lsub lcsv og_t mem free
  net=$(oc get network.config.openshift.io cluster -o jsonpath='{.status.networkType}' 2>/dev/null || true)
  [[ "$net" == "OVNKubernetes" ]] || die "Network type '$net' — NOO eBPF features need OVNKubernetes."
  echo "   ✅ Network: $net"
  nb=$(oc get noobaa noobaa -n openshift-storage -o jsonpath='{.status.phase}' 2>/dev/null || true)
  [[ "$nb" == "Ready" ]] || die "MCG/NooBaa not Ready (phase='$nb'). Run the crc-odf-mcg-config skill first."
  echo "   ✅ MCG (NooBaa) Ready"
  lsub=$(oc get subscription loki-operator -n openshift-operators-redhat -o jsonpath='{.status.installedCSV}' 2>/dev/null || true)
  lcsv=$([[ -n "$lsub" ]] && oc get csv "$lsub" -n openshift-operators-redhat -o jsonpath='{.status.phase}' 2>/dev/null || true)
  [[ "$lcsv" == "Succeeded" ]] || die "Loki Operator not installed/Succeeded. Run crc-logging-config 'operators' first."
  og_t=$(oc get operatorgroup -n openshift-operators-redhat -o jsonpath='{.items[0].spec.targetNamespaces}' 2>/dev/null || true)
  [[ -z "$og_t" ]] || die "Loki Operator is namespace-scoped ($og_t); a LokiStack in '$NS' would be ignored. Ask the user before changing its OperatorGroup."
  echo "   ✅ Loki Operator $lsub (all namespaces)"
  mem=$(mem_pct)
  [[ -n "$mem" ]] || die "Cannot read node memory requests."
  (( mem <= MAX_MEM_PCT )) || die "Memory requests ${mem}% > ${MAX_MEM_PCT}%. Free resources or raise MAX_MEM_PCT with user approval."
  echo "   ✅ Memory requests ${mem}% (limit ${MAX_MEM_PCT}%)"
  free=$(disk_free_gb)
  [[ -n "$free" ]] || die "Cannot read VM disk usage (crc status -o json)."
  (( free >= MIN_FREE_GB )) || die "Only ${free} GB free on the CRC VM disk; need ≥ ${MIN_FREE_GB} GB."
  echo "   ✅ VM disk free: ${free} GB"
  trace_step 1 "precheck" 0 "" 2>/dev/null || true
}

# ── Stage: install ────────────────────────────────────────────────────
stage_install() {
  echo ""; echo "== install =="
  local src other; src=$(sub_src); other=$(other_sub)
  if $DRY; then
    [[ -z "$other" ]] || plan "! Subscription $PKG also exists in: $other — apply will stop"
    exists ns "$OP_NS" && plan "= namespace $OP_NS" || plan "+ namespace $OP_NS (cluster-monitoring label)"
    [[ "$(oc get operatorgroup -n "$OP_NS" -o name 2>/dev/null | wc -l)" -ge 1 ]] && plan "= OperatorGroup in $OP_NS" || plan "+ OperatorGroup in $OP_NS (AllNamespaces)"
    if [[ "$src" == "$SOURCE/$CHANNEL" ]]; then plan "= Subscription $PKG ($src)"
    elif [[ -n "$src" ]]; then plan "! Subscription $PKG uses $src (expected $SOURCE/$CHANNEL) — apply will stop"
    else plan "+ Subscription $PKG ($SOURCE/$CHANNEL)"; fi
    csv_ok && plan "= CSV $(sub_csv) Succeeded" || plan "… wait CSV Succeeded"
    return
  fi
  [[ -z "$other" ]] || die "Subscription $PKG already exists in: $other (old crc-noo-config v1 used openshift-operators). Remove it with user approval first."
  [[ -z "$src" || "$src" == "$SOURCE/$CHANNEL" ]] || die "Subscription $PKG uses $src, expected $SOURCE/$CHANNEL."
  oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $OP_NS
  labels:
    openshift.io/cluster-monitoring: "true"
    app.kubernetes.io/managed-by: crc-noo-config
EOF
  if [[ "$(oc get operatorgroup -n "$OP_NS" -o name 2>/dev/null | wc -l)" -eq 0 ]]; then
    oc apply -f - >/dev/null <<EOF
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: $OP_NS
  namespace: $OP_NS
spec:
  upgradeStrategy: Default
EOF
  fi
  oc apply -f - >/dev/null <<EOF
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: $PKG
  namespace: $OP_NS
spec:
  channel: $CHANNEL
  installPlanApproval: Automatic
  name: $PKG
  source: $SOURCE
  sourceNamespace: openshift-marketplace
EOF
  wait_for "CSV Succeeded" "$CSV_TIMEOUT" csv_ok || die "CSV not Succeeded (phase='$(csv_phase)')."
  echo "   ✅ Installed $(sub_csv)"
  wait_for "CRD flowcollectors.flows.netobserv.io present" 120 exists crd flowcollectors.flows.netobserv.io || die "FlowCollector CRD missing."
  trace_step 2 "install" 0 "$(sub_csv)" 2>/dev/null || true
}

# ── Stage: loki ───────────────────────────────────────────────────────
obc_bound()  { [[ "$(oc get obc "$OBC" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null)" == "Bound" ]]; }
ca_ready()   { [[ -n "$(oc get cm "$S3_CA" -n "$NS" -o jsonpath='{.data.service-ca\.crt}' 2>/dev/null)" ]]; }
loki_ready() { [[ "$(cond lokistack/$LOKI "$NS" Ready)" == "True" ]]; }
loki_spec()  { oc get lokistack "$LOKI" -n "$NS" -o jsonpath='{.spec.size}/{.spec.limits.global.retention.days}/{.spec.tenants.mode}' 2>/dev/null || true; }
stage_loki() {
  echo ""; echo "== loki =="
  local want="$LOKI_SIZE/$RETENTION_DAYS/openshift-network"
  if $DRY; then
    exists ns "$NS" && plan "= namespace $NS" || plan "+ namespace $NS (cluster-monitoring label)"
    obc_bound && plan "= ObjectBucketClaim $OBC Bound" || plan "+ ObjectBucketClaim $OBC (openshift-storage.noobaa.io)"
    exists secret "$S3_SECRET" -n "$NS" && plan "= Secret $S3_SECRET" || plan "+ Secret $S3_SECRET (s3: endpoint, bucketnames, keys)"
    ca_ready && plan "= ConfigMap $S3_CA (service CA injected)" || plan "+ ConfigMap $S3_CA (service CA injection)"
    if [[ "$(loki_spec)" == "$want" ]]; then plan "= LokiStack $LOKI ($want)"
    elif exists lokistack "$LOKI" -n "$NS"; then plan "~ LokiStack $LOKI $(loki_spec) → $want"
    else plan "+ LokiStack $LOKI (size $LOKI_SIZE, retention ${RETENTION_DAYS}d, tenants openshift-network)"; fi
    loki_ready && plan "= LokiStack Ready (gateway $LOKI-gateway-http.$NS.svc:8080)" || plan "… wait LokiStack Ready"
    return
  fi
  oc apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $NS
  labels:
    openshift.io/cluster-monitoring: "true"
    app.kubernetes.io/managed-by: crc-noo-config
---
apiVersion: objectbucket.io/v1alpha1
kind: ObjectBucketClaim
metadata:
  name: $OBC
  namespace: $NS
  labels:
    app.kubernetes.io/managed-by: crc-noo-config
spec:
  generateBucketName: $OBC
  storageClassName: openshift-storage.noobaa.io
EOF
  wait_for "OBC $OBC Bound" 300 obc_bound || die "OBC not Bound: $(oc get obc "$OBC" -n "$NS" -o jsonpath='{.status}')"
  local host port bucket region ak sk
  host=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_HOST}')
  port=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_PORT}')
  bucket=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_NAME}')
  region=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_REGION}')
  ak=$(oc get secret "$OBC" -n "$NS" -o jsonpath='{.data.AWS_ACCESS_KEY_ID}' | base64 -d)
  sk=$(oc get secret "$OBC" -n "$NS" -o jsonpath='{.data.AWS_SECRET_ACCESS_KEY}' | base64 -d)
  [[ -n "$host" && -n "$bucket" && -n "$ak" && -n "$sk" ]] || die "OBC ConfigMap/Secret incomplete."
  oc create secret generic "$S3_SECRET" -n "$NS" \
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
  namespace: $NS
  labels:
    app.kubernetes.io/managed-by: crc-noo-config
  annotations:
    service.beta.openshift.io/inject-cabundle: "true"
EOF
  wait_for "ConfigMap $S3_CA has service-ca.crt" 120 ca_ready || die "Service CA not injected into $S3_CA."
  oc apply -f - >/dev/null <<EOF
apiVersion: loki.grafana.com/v1
kind: LokiStack
metadata:
  name: $LOKI
  namespace: $NS
  labels:
    app.kubernetes.io/managed-by: crc-noo-config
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
    mode: openshift-network
EOF
  wait_for "LokiStack $LOKI Ready" 900 loki_ready || {
    oc get lokistack "$LOKI" -n "$NS" -o jsonpath='{range .status.conditions[*]}      {.type}={.status} {.reason}: {.message}{"\n"}{end}' | cut -c1-250
    oc get pods -n "$NS" --no-headers | grep -v Running | sed 's/^/      /'
    die "LokiStack not Ready."; }
  exists svc "$LOKI-gateway-http" -n "$NS" || die "Service $LOKI-gateway-http missing in $NS (korrel8r netflow URL needs it)."
  echo "   ✅ Gateway $LOKI-gateway-http.$NS.svc:8080 (korrel8r netflow store)"
  trace_step 3 "loki" 0 "" 2>/dev/null || true
}

# ── Stage: flowcollector ──────────────────────────────────────────────
features_yaml() { local IFS=','; local f; for f in $FEATURES; do printf '        - %s\n' "$f"; done; }
fc_yaml() {
  cat <<EOF
apiVersion: flows.netobserv.io/v1beta2
kind: FlowCollector
metadata:
  name: $FC
  labels:
    app.kubernetes.io/managed-by: crc-noo-config
spec:
  namespace: $NS
  deploymentModel: Service
  agent:
    type: eBPF
    ebpf:
      sampling: $SAMPLING
      privileged: true
      features:
$(features_yaml)
  processor:
    consumerReplicas: $CONSUMER_REPLICAS
  loki:
    enable: true
    mode: LokiStack
    lokiStack:
      name: $LOKI
  consolePlugin:
    enable: true
    portNaming:
      enable: true
    quickFilters:
    - name: Applications
      filter:
        src_namespace!: "openshift-,netobserv"
        dst_namespace!: "openshift-,netobserv"
      default: true
    - name: Infrastructure
      filter:
        src_namespace: "openshift-,netobserv"
        dst_namespace: "openshift-,netobserv"
    - name: Pods network
      filter:
        src_kind: Pod
        dst_kind: Pod
      default: true
  networkPolicy:
    enable: true
    additionalNamespaces:
    - $COO_NS
    - $OLS_NS
EOF
}
fc_ready() { [[ "$(oc get flowcollector "$FC" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" == "True" ]]; }
fc_sig()   { oc get flowcollector "$FC" -o jsonpath='{.spec.loki.mode}/{.spec.loki.lokiStack.name}/{.spec.agent.ebpf.sampling}/{.spec.agent.ebpf.privileged}/{.spec.agent.ebpf.features}/{.spec.processor.consumerReplicas}/{.spec.networkPolicy.additionalNamespaces}' 2>/dev/null || true; }
want_sig() {
  local feats ans
  feats=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1].split(","),separators=(",",":")))' "$FEATURES")
  ans=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:],separators=(",",":")))' "$COO_NS" "$OLS_NS")
  echo "LokiStack/$LOKI/$SAMPLING/true/$feats/$CONSUMER_REPLICAS/$ans"
}
stage_flowcollector() {
  echo ""; echo "== flowcollector =="
  if $DRY; then
    exists crd flowcollectors.flows.netobserv.io || { plan "! FlowCollector CRD missing — run 'install' first"; return; }
    loki_ready || plan "! LokiStack $LOKI not Ready — run 'loki' first"
    local err; err=$(fc_yaml | oc apply --dry-run=server -f - 2>&1 >/dev/null | tr -s '\n ' ' ') || plan "! FlowCollector rejected by the API server: ${err:0:240}"
    if [[ "$(fc_sig)" == "$(want_sig)" ]]; then plan "= FlowCollector $FC (LokiStack $LOKI, sampling $SAMPLING, features $FEATURES)"
    elif exists flowcollector "$FC"; then plan "~ FlowCollector $FC $(fc_sig) → $(want_sig)"
    else plan "+ FlowCollector $FC (LokiStack $LOKI, privileged eBPF, sampling $SAMPLING, features $FEATURES, NetworkPolicy + $COO_NS,$OLS_NS)"; fi
    fc_ready && plan "= FlowCollector Ready" || plan "… wait FlowCollector Ready"
    return
  fi
  exists crd flowcollectors.flows.netobserv.io || die "FlowCollector CRD missing — run 'install' first."
  loki_ready || die "LokiStack $LOKI not Ready — run 'loki' first."
  fc_yaml | oc apply -f - >/dev/null
  wait_for "FlowCollector $FC Ready" 600 fc_ready || {
    oc get flowcollector "$FC" -o jsonpath='{range .status.conditions[*]}      {.type}={.status} {.reason}: {.message}{"\n"}{end}' | cut -c1-250
    die "FlowCollector not Ready."; }
  wait_for "eBPF agent DaemonSet ready in $PRIV_NS" 300 bash -c "[[ \$(oc get ds netobserv-ebpf-agent -n $PRIV_NS -o jsonpath='{.status.numberReady}' 2>/dev/null) -ge 1 ]]" \
    || die "eBPF agent not ready in $PRIV_NS."
  echo "   ✅ Pods in $NS: $(oc get pods -n "$NS" --no-headers 2>/dev/null | awk '$3=="Running"{n++} END{print n+0}') running"
  trace_step 4 "flowcollector" 0 "" 2>/dev/null || true
}

# ── Stage: verify ─────────────────────────────────────────────────────
stage_verify() {
  echo ""; echo "== verify =="
  fc_ready || die "FlowCollector $FC not Ready."
  echo "   ✅ FlowCollector $FC Ready"
  local port=18090 kport=19449 pf kpf token pod fail=0 created mem
  token=$(oc whoami -t)
  oc port-forward -n "$NS" svc/"$LOKI"-gateway-http "$port":8080 >/dev/null 2>&1 & pf=$!
  oc port-forward -n "$COO_NS" svc/korrel8r "$kport":9443 >/dev/null 2>&1 & kpf=$!
  trap 'kill $pf $kpf 2>/dev/null || true' RETURN
  sleep 4
  pod=$(oc get pods -n "$VERIFY_NS" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
  [[ -n "$pod" ]] || die "No running pod in $VERIFY_NS for the korrel8r check."
  TOKEN="$token" PORT="$port" KPORT="$kport" VNS="$VERIFY_NS" VPOD="$pod" python3 "$SCRIPT_DIR/noo_verify.py" || fail=1
  mem=$(mem_pct)
  if [[ -n "$mem" ]] && (( mem <= MAX_MEM_PCT )); then echo "   ✅ Memory requests ${mem}% (≤ ${MAX_MEM_PCT}%)"
  else echo "   ❌ Memory requests ${mem:-?}% > ${MAX_MEM_PCT}%"; fail=1; fi
  created=$(oc get flowcollector "$FC" -o jsonpath='{.metadata.creationTimestamp}')
  local runs; runs=$(oc get agenticrun -n "$OLS_NS" -o json 2>/dev/null | CREATED="$created" python3 -c '
import json,os,sys
d=json.load(sys.stdin); c=os.environ["CREATED"]
names=[i["metadata"]["name"] for i in d.get("items",[]) if i["metadata"].get("labels",{}).get("agentic.openshift.io/source")=="alertmanager" and i["metadata"]["creationTimestamp"]>=c and ("netobserv" in i["metadata"]["name"] or "packetdrop" in i["metadata"]["name"].lower())]
print(" ".join(names))' 2>/dev/null || true)
  [[ -z "$runs" ]] && echo "   ✅ No AgenticRun opened by NetObserv alerts since $created" || echo "   ⚠️  AgenticRuns from NetObserv alerts: $runs (critical alerts → receiver Critical → alerts adapter)"
  (( fail == 0 )) || die "verify failed."
  echo "   ✅ Network Observability verified (flows in Loki, korrel8r netflow, memory gate)"
  trace_step 5 "verify" 0 "" 2>/dev/null || true
}

# ── Stage: status ─────────────────────────────────────────────────────
stage_status() {
  echo ""; echo "== status =="
  echo "   Operator:      $(sub_src) $(sub_csv) $(csv_phase)"
  echo "   Other subs:    $(other_sub | tr '\n' ' ')"
  echo "   OBC:           $(oc get obc "$OBC" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null)"
  echo "   LokiStack:     $(loki_spec) Ready=$(cond lokistack/$LOKI "$NS" Ready)"
  echo "   FlowCollector: $(fc_sig) Ready=$(oc get flowcollector "$FC" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)"
  echo "   eBPF agent:    $(oc get ds netobserv-ebpf-agent -n "$PRIV_NS" -o jsonpath='{.status.numberReady}/{.status.desiredNumberScheduled}' 2>/dev/null)"
  echo "   Memory req:    $(mem_pct)%"
  oc get pods -n "$NS" --no-headers 2>/dev/null | awk '{printf "   Pod:           %s %s %s\n",$1,$2,$3}'
  return 0
}

# ── Stage: teardown ───────────────────────────────────────────────────
stage_teardown() {
  echo ""; echo "== teardown =="
  local pvs csv; csv=$(sub_csv)
  pvs=$(oc get pv -o jsonpath="{range .items[?(@.spec.claimRef.namespace==\"$NS\")]}{.metadata.name}{\"\\n\"}{end}" 2>/dev/null || true)
  if $DRY; then
    exists flowcollector "$FC" && plan "- FlowCollector $FC (agent, processor, plugin, $PRIV_NS)"
    exists lokistack "$LOKI" -n "$NS" && plan "- LokiStack $LOKI + PVCs"
    exists obc "$OBC" -n "$NS" && plan "- ObjectBucketClaim $OBC (bucket and all flow data)"
    exists subscription "$PKG" -n "$OP_NS" && plan "- Subscription/CSV $PKG"
    exists ns "$NS" && plan "- namespace $NS"
    exists ns "$OP_NS" && plan "- namespace $OP_NS"
    for v in $pvs; do plan "- PV $v (Retain)"; done
    return
  fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "teardown deletes all flow data. Re-run with CONFIRM=yes after user approval."
  oc delete flowcollector "$FC" --ignore-not-found --wait=true --timeout=300s
  oc delete lokistack "$LOKI" -n "$NS" --ignore-not-found --wait=true --timeout=300s
  oc delete pvc -n "$NS" -l app.kubernetes.io/instance="$LOKI" --ignore-not-found --wait=true --timeout=300s
  if exists obc "$OBC" -n "$NS"; then
    oc delete obc "$OBC" -n "$NS" --wait=true --timeout=300s
    wait_for "OBC Secret released" 120 bash -c "! oc get secret $OBC -n $NS >/dev/null 2>&1" || die "OBC Secret $OBC still present (finalizer)."
  fi
  oc delete secret "$S3_SECRET" -n "$NS" --ignore-not-found
  oc delete cm "$S3_CA" -n "$NS" --ignore-not-found
  oc delete subscription "$PKG" -n "$OP_NS" --ignore-not-found
  [[ -n "$csv" ]] && oc delete csv "$csv" -n "$OP_NS" --ignore-not-found
  oc delete ns "$NS" "$OP_NS" --ignore-not-found --wait=true --timeout=300s
  for v in $pvs; do oc delete pv "$v" --ignore-not-found; done
  echo "   ✅ Teardown complete (CRDs kept)"
  trace_step 8 "teardown" 0 "" 2>/dev/null || true
}

echo "=== Network Observability: stage=$STAGE$($DRY && echo ' (dry-run)') ==="
stage_precheck
case "$STAGE" in
  precheck)      ;;
  install)       stage_install ;;
  loki)          stage_loki ;;
  flowcollector) stage_flowcollector ;;
  all)           stage_install; stage_loki; stage_flowcollector ;;
  verify)        stage_verify ;;
  status)        stage_status ;;
  teardown)      stage_teardown ;;
esac
if $DRY; then echo ""; [[ "$PENDING" -eq 0 ]] && echo "DRY_RUN_RESULT=CONVERGED" || echo "DRY_RUN_RESULT=PENDING"; fi
echo ""; echo "=== Done ==="
trace_end 2>/dev/null || true
