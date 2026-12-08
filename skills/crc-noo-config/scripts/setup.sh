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
#                  admits the COO and Lightspeed namespaces, optional Loki
#                  flow filter FLOW_NAMESPACES on FLOW_TARGETS).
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
#   MAX_MEM_PCT=75       CONFIRM=yes (required by teardown)
#   VERIFY_NS            pod namespace for the korrel8r check (default: the
#                        FLOW_NAMESPACES entry with the most stored flows and a
#                        running pod, else openshift-console)
#   FLOW_NAMESPACES      flow filter (processor.filters): unset = keep the
#                        current filter · all = no filter · ns1,ns2 = keep only
#                        flows to/from these namespaces.
#   FLOW_TARGETS         outputs the filter applies to: Loki (stored flows:
#                        Network Traffic table, korrel8r) · Metrics (netobserv_*
#                        metrics: Network Health, Overview/Topology, NetObserv
#                        alerts) · Loki,Metrics. Unset = keep the current
#                        targets, else Loki. One filter entry per target.
#                        status/verify always report the live filter.
#
# Exit codes: 0 success · 1 error · 2 usage
#
# Verified: CRC 2.65.0 / OCP 5.0.0, network-observability-operator v2.0.1,
# loki-operator v6.7.0, COO v1.5.5, ODF MCG 5.0.0-rhodf.

set -euo pipefail

# shellcheck source=/dev/null  # optional trace library, may be absent

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-noo-config" "2.2.0" 2>/dev/null || true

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
VERIFY_NS="${VERIFY_NS:-}"          # empty → resolved in stage_verify
FLOW_NAMESPACES="${FLOW_NAMESPACES:-}"
FLOW_TARGETS="${FLOW_TARGETS:-}"
MANAGED_LABEL="app.kubernetes.io/managed-by=crc-noo-config"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '2,52p' "$0"; }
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
if [[ -n "$FLOW_NAMESPACES" && "$FLOW_NAMESPACES" != all ]]; then
  IFS=',' read -ra _fl <<<"$FLOW_NAMESPACES"
  for _n in "${_fl[@]}"; do
    [[ "$_n" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]] || { echo "FLOW_NAMESPACES: '$_n' is not a namespace name (use 'all' or ns1,ns2)" >&2; exit 2; }
  done
fi
case "$FLOW_TARGETS" in
  ""|Loki|Metrics|Loki,Metrics) ;;
  Metrics,Loki) FLOW_TARGETS="Loki,Metrics" ;;
  *) echo "FLOW_TARGETS: '$FLOW_TARGETS' — use Loki, Metrics or Loki,Metrics" >&2; exit 2 ;;
esac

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
# Flow filter: one FLP query keeping flows whose source OR destination
# namespace is listed (filtering.md: =, or, case-insensitive), repeated once per
# output target (Loki, Metrics) so future Exporters stay unfiltered.
flow_query() { local IFS=','; local n q=""; for n in $1; do q+="${q:+ or }SrcK8S_Namespace=\"$n\" or DstK8S_Namespace=\"$n\""; done; echo "$q"; }
filters_yaml() {
  if [[ "$FLOW_NS_EFF" == all ]]; then echo "    filters: []"; return; fi
  local q t; q=$(flow_query "$FLOW_NS_EFF")
  echo "    filters:"
  for t in ${FLOW_TGT_EFF//,/ }; do printf '    - outputTarget: %s\n      query: %s\n' "$t" "'$q'"; done
}
# Live filter as "all", "custom" (not written by this skill) or "ns1,ns2@targets"
# (targets: Loki, Metrics, Loki,Metrics, or AllOutputs for an outputTarget '' entry).
fc_flow_state() {
  local j; j=$(oc get flowcollector "$FC" -o json 2>/dev/null) || { echo all; return; }
  python3 -c '
import json,re,sys
try: f=(json.load(sys.stdin).get("spec",{}).get("processor",{}) or {}).get("filters") or []
except ValueError: print("all"); sys.exit()
if not f: print("all"); sys.exit()
qs={(x.get("query") or "").strip() for x in f}
q=qs.pop() if len(qs)==1 else ""
ns=list(dict.fromkeys(re.findall(r"SrcK8S_Namespace=\"([^\"]+)\"",q)))
want=" or ".join(f"SrcK8S_Namespace=\"{n}\" or DstK8S_Namespace=\"{n}\"" for n in ns)
tg=[x.get("outputTarget") or "" for x in f]
ok=(ns and q==want and len(set(tg))==len(tg) and set(tg)<={"","Loki","Metrics"}
    and ("" not in tg or len(tg)==1) and not any(x.get("sampling") for x in f))
if not ok: print("custom"); sys.exit()
t="AllOutputs" if tg==[""] else ",".join(x for x in ("Loki","Metrics") if x in tg)
print(",".join(ns)+"@"+t)' <<<"$j"
}
flow_state() { [[ "$FLOW_NS_EFF" == all || "$FLOW_NS_EFF" == custom ]] && echo "$FLOW_NS_EFF" || echo "$FLOW_NS_EFF@$FLOW_TGT_EFF"; }
flow_desc() {
  case "$FLOW_NS_EFF" in
    all) echo "all namespaces (no processor.filters)" ;;
    custom) echo "custom processor.filters (not written by this skill)" ;;
    *) echo "$FLOW_NS_EFF on $FLOW_TGT_EFF$([[ "$FLOW_TGT_EFF" == Loki ]] && echo '; netobserv_* metrics cluster-wide')" ;;
  esac
}
flow_metrics() { [[ "$FLOW_NS_EFF" != all && "$FLOW_NS_EFF" != custom && ( "$FLOW_TGT_EFF" == *Metrics* || "$FLOW_TGT_EFF" == AllOutputs ) ]]; }
flow_loki()    { [[ "$FLOW_NS_EFF" != all && "$FLOW_NS_EFF" != custom && ( "$FLOW_TGT_EFF" == *Loki* || "$FLOW_TGT_EFF" == AllOutputs ) ]]; }
# Sets FLOW_NS_EFF/FLOW_TGT_EFF. status/verify: always the live filter.
# flowcollector/all: env overrides; unset keeps the live namespaces/targets (default targets Loki).
resolve_flow() {
  local live live_ns live_tgt=""
  live=$(fc_flow_state); live_ns="${live%%@*}"; [[ "$live" != *@* ]] || live_tgt="${live#*@}"
  if [[ "$STAGE" == status || "$STAGE" == verify ]]; then
    FLOW_NS_EFF="$live_ns"; FLOW_TGT_EFF="$live_tgt"
    [[ -z "$FLOW_NAMESPACES$FLOW_TARGETS" ]] || echo "   ℹ️  $STAGE reports the live FlowCollector filter — FLOW_NAMESPACES/FLOW_TARGETS apply only to the flowcollector stage"
    return 0
  fi
  FLOW_NS_EFF="${FLOW_NAMESPACES:-$live_ns}"
  [[ "$FLOW_NS_EFF" != custom ]] || die "FlowCollector $FC has processor.filters not written by this skill — set FLOW_NAMESPACES=all or ns1,ns2 to replace them."
  if [[ "$FLOW_NS_EFF" == all ]]; then
    FLOW_TGT_EFF=""
    [[ -z "$FLOW_TARGETS" ]] || echo "   ℹ️  FLOW_TARGETS=$FLOW_TARGETS ignored — no namespace filter (set FLOW_NAMESPACES=ns1,ns2)"
    return 0
  fi
  [[ "$live_tgt" != AllOutputs ]] || live_tgt="Loki,Metrics"
  FLOW_TGT_EFF="${FLOW_TARGETS:-${live_tgt:-Loki}}"
}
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
$(filters_yaml)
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
fc_sig()   { oc get flowcollector "$FC" -o jsonpath='{.spec.loki.mode}/{.spec.loki.lokiStack.name}/{.spec.agent.ebpf.sampling}/{.spec.agent.ebpf.privileged}/{.spec.agent.ebpf.features}/{.spec.processor.consumerReplicas}/{.spec.networkPolicy.additionalNamespaces}' 2>/dev/null || true; echo "/flows=$(fc_flow_state)"; }
want_sig() {
  local feats ans
  feats=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1].split(","),separators=(",",":")))' "$FEATURES")
  ans=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:],separators=(",",":")))' "$COO_NS" "$OLS_NS")
  echo "LokiStack/$LOKI/$SAMPLING/true/$feats/$CONSUMER_REPLICAS/$ans/flows=$(flow_state)"
}
stage_flowcollector() {
  echo ""; echo "== flowcollector =="
  if $DRY; then
    exists crd flowcollectors.flows.netobserv.io || { plan "! FlowCollector CRD missing — run 'install' first"; return; }
    loki_ready || plan "! LokiStack $LOKI not Ready — run 'loki' first"
    local err; err=$(fc_yaml | oc apply --dry-run=server -f - 2>&1 >/dev/null | tr -s '\n ' ' ') || plan "! FlowCollector rejected by the API server: ${err:0:240}"
    if [[ "$(fc_sig)" == "$(want_sig)" ]]; then plan "= FlowCollector $FC (LokiStack $LOKI, sampling $SAMPLING, features $FEATURES, flow filter: $(flow_desc))"
    elif exists flowcollector "$FC"; then plan "~ FlowCollector $FC $(fc_sig) → $(want_sig)"
    else plan "+ FlowCollector $FC (LokiStack $LOKI, privileged eBPF, sampling $SAMPLING, features $FEATURES, NetworkPolicy + $COO_NS,$OLS_NS, flow filter: $(flow_desc))"; fi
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
  local port=18090 kport=19449 pport=19091 pf kpf ppf="" token pod="" fail=0 created mem
  token=$(oc whoami -t)
  oc port-forward -n "$NS" svc/"$LOKI"-gateway-http "$port":8080 >/dev/null 2>&1 & pf=$!
  oc port-forward -n "$COO_NS" svc/korrel8r "$kport":9443 >/dev/null 2>&1 & kpf=$!
  if flow_metrics; then oc port-forward -n openshift-monitoring svc/thanos-querier "$pport":9091 >/dev/null 2>&1 & ppf=$!; fi
  trap 'kill $pf $kpf $ppf 2>/dev/null || true' RETURN
  sleep 4
  running_pod() { oc get pods -n "$1" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true; }
  local vns="$VERIFY_NS" n flow_ns="" ftg=""
  if [[ "$FLOW_NS_EFF" == custom ]]; then
    echo "   ⚠️  FlowCollector has a custom processor.filters query — flow scope not checked"
  elif [[ "$FLOW_NS_EFF" != all ]]; then
    flow_ns="$FLOW_NS_EFF"; ftg="$FLOW_TGT_EFF"
    echo "   ℹ️  Flow filter: only flows to/from $flow_ns reach $ftg$([[ "$ftg" == Loki ]] && echo ' (netobserv_* metrics stay cluster-wide)')"
    if [[ -z "$vns" ]]; then
      # Rank listed namespaces by stored flows (a log-only pod such as goose-loggen has none).
      local ranked; ranked=$(TOKEN="$token" PORT="$port" FLOW_NS="$flow_ns" python3 "$SCRIPT_DIR/noo_verify.py" --rank 2>/dev/null || true)
      for n in $ranked; do [[ -n "$(running_pod "$n")" ]] && { vns="$n"; break; }; done
      if [[ -n "$vns" ]]; then echo "   ℹ️  korrel8r check namespace: $vns (most stored flows among the filtered namespaces)"
      else echo "   ⚠️  No filtered namespace ($flow_ns) has both a running pod and stored flows in the last 10 min — start a workload there (e.g. crc-incident-demo prep) or set VERIFY_NS to one of them"; vns="-"; fi
    elif [[ ",$FLOW_NS_EFF," != *",$vns,"* ]]; then
      echo "   ⚠️  VERIFY_NS=$vns is outside the flow filter — korrel8r finds no netflow for its pods"
    fi
  fi
  vns="${vns:-openshift-console}"
  if [[ "$vns" != - ]]; then
    pod=$(running_pod "$vns")
    [[ -n "$pod" ]] || echo "   ⚠️  No running pod in $vns for the korrel8r check"
  fi
  TOKEN="$token" PORT="$port" KPORT="$kport" PPORT="$pport" VNS="$vns" VPOD="$pod" FLOW_NS="$flow_ns" FLOW_TARGETS="$ftg" \
    python3 "$SCRIPT_DIR/noo_verify.py" || fail=1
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
  echo "   Flow filter:   $(flow_desc)"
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
FLOW_NS_EFF=all
FLOW_TGT_EFF=""
case "$STAGE" in flowcollector|all|verify|status) resolve_flow ;; esac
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
