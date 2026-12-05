#!/usr/bin/env bash
# setup.sh — AI integration for COO observability on CRC: cluster-health MCP
# server (supported COO image, 'mcp' mode), korrel8r MCP, OpenShift Lightspeed
# wiring (OLSConfig mcpServers / featureGates / tool approval), probes,
# status and teardown.
#
# Usage: setup.sh <stage> [--dry-run]
#   mcp-servers  Namespace observability-mcp: cluster-health-mcp Deployment
#                (image = COO health-analyzer image, digest-pinned by COO),
#                Service with service-CA serving cert, SA + auth-delegator,
#                and a 'filter' sidecar (scripts/mcp-filter.py via ConfigMap)
#                that strips <INSTRUCTIONS> blocks so OLS tool-result
#                inspection does not reject get_incidents (Service → :8443 filter
#                → 127.0.0.1:8085 analyzer).
#   probe        MCP initialize/tools/list against korrel8r and cluster-health
#                (port-forwards, your token) and one get_incidents call.
#   olsconfig    Merge-patch OLSConfig 'cluster': featureGates MCPServer,
#                mcpServers korrel8r + cluster-health (type kubernetes = chatting user's token),
#                ols.introspectionEnabled, ols.toolsApprovalConfig.approvalType.
#                --dry-run prints the spec diff. Apply needs CONFIRM=yes
#                (global: affects every Lightspeed user).
#   status       Read-only state report.
#   teardown     Restore OLSConfig from the recorded previous values, delete
#                the observability-mcp namespace and its ClusterRoleBinding.
#                Requires CONFIRM=yes.
#
# Options:
#   --dry-run   Report planned changes; prints DRY_RUN_RESULT=CONVERGED|PENDING.
#
# Environment (defaults):
#   APPROVAL=tool_annotations  ols.toolsApprovalConfig.approvalType (never|always|tool_annotations);
#                           tool_annotations = prompt unless the tool declares readOnlyHint=true
#   BYOK_RAG_ONLY=false     true disables OKP (built-in OCP docs RAG) for ALL users
#   TOOL_FILTERING=false    true adds featureGate ToolFiltering
#   INCIDENT_HOURS=24       probe: get_incidents time window
#   CONFIRM=yes             required by olsconfig (apply) and teardown
#   FILTER_IMAGE=<ubi9/python-312-minimal@sha256:...>  sidecar image (digest-pinned)
#
# Exit codes: 0 success · 1 error · 2 usage
#
# Verified: CRC 2.65.0 / OCP 5.0.0, COO v1.5.5, lightspeed-operator v2.0.1.

set -euo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-coo-ai" "0.4.2" 2>/dev/null || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COO_NS="openshift-cluster-observability-operator"
MCP_NS="observability-mcp"
CHM="cluster-health-mcp"
CHM_PORT=8443          # Service port → filter sidecar :8443 → analyzer 127.0.0.1:8085
FILTER_IMAGE="${FILTER_IMAGE:-registry.access.redhat.com/ubi9/python-312-minimal@sha256:d6a5232a1befc70acdb93ccdcc97202eeef53701bcbb90c5398f7006c68ca318}"
CHM_AUTH_HEADER=kubernetes-authorization   # CHA mcp reads this header, not Authorization
K8R_URL="https://korrel8r.$COO_NS.svc.cluster.local:9443/mcp"
CHM_URL="https://$CHM.$MCP_NS.svc.cluster.local:$CHM_PORT/mcp"
PROM_URL="https://thanos-querier.openshift-monitoring.svc.cluster.local:9091/"
AM_URL="https://alertmanager-main.openshift-monitoring.svc.cluster.local:9094"
APPROVAL="${APPROVAL:-tool_annotations}"
BYOK_RAG_ONLY="${BYOK_RAG_ONLY:-false}"
TOOL_FILTERING="${TOOL_FILTERING:-false}"
INCIDENT_HOURS="${INCIDENT_HOURS:-24}"

usage() { sed -n '2,34p' "$0"; }
STAGE=""; DRY=false
for a in "$@"; do
  case "$a" in
    mcp-servers|probe|olsconfig|status|teardown)
      [[ -z "$STAGE" ]] || { usage >&2; exit 2; }; STAGE="$a" ;;
    --dry-run) DRY=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $a" >&2; usage >&2; exit 2 ;;
  esac
done
[[ -n "$STAGE" ]] || { usage >&2; exit 2; }
[[ "$APPROVAL" =~ ^(never|always|tool_annotations)$ ]] || { echo "APPROVAL must be never|always|tool_annotations" >&2; exit 2; }

die()  { echo "   ❌ $*"; trace_end 2>/dev/null || true; exit 1; }
PENDING=0
plan() { echo "   $*"; [[ "${1:0:1}" == "=" ]] || PENDING=1; }
exists() { oc get "$@" >/dev/null 2>&1; }
apply_obj() {  # description (manifest on stdin): '+' missing, '=' same, '~' drift
  local desc=$1 y; y=$(cat)
  if $DRY; then
    if ! oc get -f - <<<"$y" >/dev/null 2>&1; then plan "+ $desc"
    elif oc diff -f - <<<"$y" >/dev/null 2>&1; then plan "= $desc"
    else plan "~ $desc (differs; apply will update)"; fi
  else
    oc apply -f - <<<"$y" >/dev/null || die "apply failed: $desc"
  fi
}

precheck() {
  echo "1. Pre-checks..."
  oc whoami >/dev/null 2>&1 || die "Cannot connect to the cluster."
  echo "   ✅ Connected as $(oc whoami); OCP $(oc get clusterversion version -o jsonpath='{.status.desired.version}')"
  [[ "$STAGE" == status || "$STAGE" == teardown ]] && return 0
  exists deploy health-analyzer -n "$COO_NS" || die "COO health-analyzer missing — run crc-coo-config (monitoring UIPlugin with clusterHealthAnalyzer)."
  exists svc korrel8r -n "$COO_NS" || die "korrel8r missing — run crc-coo-config (troubleshooting-panel UIPlugin)."
  echo "   ✅ COO health-analyzer and korrel8r present"
  if [[ "$STAGE" == olsconfig ]]; then exists olsconfig cluster || die "OLSConfig 'cluster' not found — run the crc-ols skill first."; echo "   ✅ OLSConfig cluster present"; fi
}

# ── Stage: mcp-servers ────────────────────────────────────────────────
chm_image() {
  local img="${CHM_IMAGE:-}"
  [[ -n "$img" ]] || img=$(oc get deploy health-analyzer -n "$COO_NS" -o jsonpath='{.spec.template.spec.containers[0].image}')
  [[ "$img" == *@sha256:* ]] || die "cluster-health-analyzer image '$img' is not digest-pinned; set CHM_IMAGE=<image@sha256:...>."
  echo "$img"
}

stage_mcp_servers() {
  echo ""; echo "== mcp-servers =="
  local img; img=$(chm_image)
  apply_obj "namespace $MCP_NS" <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $MCP_NS
  labels:
    app.kubernetes.io/managed-by: crc-coo-ai
    pod-security.kubernetes.io/enforce: restricted
EOF
  if $DRY && ! exists ns "$MCP_NS"; then
    plan "+ ServiceAccount/ClusterRoleBinding (system:auth-delegator), ConfigMap $CHM-filter, Service :$CHM_PORT (serving cert), Deployment $CHM ($img + filter sidecar)"
    return 0
  fi
  apply_obj "ServiceAccount $CHM + ClusterRoleBinding $CHM-auth-delegator (TokenReview/SAR)" <<EOF
apiVersion: v1
kind: ServiceAccount
metadata:
  name: $CHM
  namespace: $MCP_NS
  labels: {app.kubernetes.io/managed-by: crc-coo-ai}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: $CHM-auth-delegator
  labels: {app.kubernetes.io/managed-by: crc-coo-ai}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: system:auth-delegator}
subjects:
- {kind: ServiceAccount, name: $CHM, namespace: $MCP_NS}
EOF
  [[ "$FILTER_IMAGE" == *@sha256:* ]] || die "FILTER_IMAGE '$FILTER_IMAGE' is not digest-pinned."
  local fsha; fsha=$(sha256sum "$SCRIPT_DIR/mcp-filter.py" | cut -c1-16)
  { cat <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: $CHM-filter
  namespace: $MCP_NS
  labels: {app: $CHM, app.kubernetes.io/managed-by: crc-coo-ai}
data:
  mcp-filter.py: |
EOF
    sed 's/^/    /' "$SCRIPT_DIR/mcp-filter.py"; } | apply_obj "ConfigMap $CHM-filter (mcp-filter.py sha $fsha)"
  apply_obj "Service $CHM :$CHM_PORT → filter :8443 (service-CA serving cert $CHM-tls)" <<EOF
apiVersion: v1
kind: Service
metadata:
  name: $CHM
  namespace: $MCP_NS
  labels: {app: $CHM, app.kubernetes.io/managed-by: crc-coo-ai}
  annotations:
    service.beta.openshift.io/serving-cert-secret-name: $CHM-tls
spec:
  selector: {app: $CHM}
  ports:
  - {name: https, port: $CHM_PORT, targetPort: https}
EOF
  apply_obj "Deployment $CHM (cluster-health-analyzer mcp $img + filter $FILTER_IMAGE)" <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $CHM
  namespace: $MCP_NS
  labels: {app: $CHM, app.kubernetes.io/managed-by: crc-coo-ai}
spec:
  replicas: 1
  selector: {matchLabels: {app: $CHM}}
  template:
    metadata:
      labels: {app: $CHM}
      annotations: {crc.agentfs/filter-sha: "$fsha"}
    spec:
      serviceAccountName: $CHM
      securityContext: {runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
      containers:
      - name: mcp
        image: $img
        args:
        - mcp
        - --prom-url=$PROM_URL
        - --alertmanager-url=$AM_URL
        - --tls-cert-file=/etc/tls/private/tls.crt
        - --tls-private-key-file=/etc/tls/private/tls.key
        ports: [{name: upstream, containerPort: 8085}]
        readinessProbe: {tcpSocket: {port: 8085}, periodSeconds: 10}
        resources:
          requests: {cpu: 10m, memory: 64Mi}
          limits: {cpu: 200m, memory: 256Mi}
        securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
        volumeMounts: [{name: tls, mountPath: /etc/tls/private, readOnly: true}]
      - name: filter
        image: $FILTER_IMAGE
        command: [python3, /opt/filter/mcp-filter.py]
        env:
        - {name: LISTEN_PORT, value: "8443"}
        - {name: UPSTREAM_PORT, value: "8085"}
        - {name: STRIP_TAGS, value: INSTRUCTIONS}
        - {name: TLS_CERT, value: /etc/tls/private/tls.crt}
        - {name: TLS_KEY, value: /etc/tls/private/tls.key}
        ports: [{name: https, containerPort: 8443}]
        readinessProbe: {tcpSocket: {port: 8443}, periodSeconds: 10}
        resources:
          requests: {cpu: 10m, memory: 32Mi}
          limits: {cpu: 200m, memory: 128Mi}
        securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
        volumeMounts:
        - {name: tls, mountPath: /etc/tls/private, readOnly: true}
        - {name: filter, mountPath: /opt/filter, readOnly: true}
      volumes:
      - name: tls
        secret: {secretName: $CHM-tls}
      - name: filter
        configMap: {name: $CHM-filter}
EOF
  if $DRY; then return 0; fi
  oc rollout status deploy/"$CHM" -n "$MCP_NS" --timeout=180s >/dev/null || die "$CHM did not roll out. Inspect: oc logs -n $MCP_NS deploy/$CHM"
  echo "   ✅ $CHM running ($CHM_URL)"
  trace_step 2 "mcp_servers" 0 "" 2>/dev/null || true
}

# ── Stage: probe ──────────────────────────────────────────────────────
stage_probe() {
  echo ""; echo "== probe =="
  exists deploy "$CHM" -n "$MCP_NS" || die "$CHM not deployed — run 'mcp-servers' first."
  local pf1 pf2 out
  oc port-forward -n "$COO_NS" svc/korrel8r 19447:9443 >/dev/null 2>&1 & pf1=$!
  oc port-forward -n "$MCP_NS" svc/"$CHM" 19448:"$CHM_PORT" >/dev/null 2>&1 & pf2=$!
  trap 'kill $pf1 $pf2 2>/dev/null || true' RETURN
  sleep 3
  export MCP_TOKEN; MCP_TOKEN=$(oc whoami -t); export MCP_INSECURE=1
  out=$(python3 "$SCRIPT_DIR/mcpprobe.py" https://localhost:19447/mcp list) || die "korrel8r MCP: $out"
  echo "   ✅ korrel8r MCP:       ${out#TOOLS }"
  out=$(MCP_AUTH_HEADER=$CHM_AUTH_HEADER python3 "$SCRIPT_DIR/mcpprobe.py" https://localhost:19448/mcp list) || die "cluster-health MCP: $out"
  echo "   ✅ cluster-health MCP: ${out#TOOLS }"
  out=$(MCP_AUTH_HEADER=$CHM_AUTH_HEADER python3 "$SCRIPT_DIR/mcpprobe.py" https://localhost:19448/mcp call get_incidents "{\"time_range\": $INCIDENT_HOURS, \"min_severity\": \"info\"}" 2>&1) \
    || die "get_incidents failed: ${out:0:400}"
  grep -q "<INSTRUCTIONS>" <<<"$out" && die "get_incidents still contains <INSTRUCTIONS> — filter sidecar not in the path (check: oc logs -n $MCP_NS deploy/$CHM -c filter)"
  echo "   ✅ get_incidents (last ${INCIDENT_HOURS}h, <INSTRUCTIONS> stripped):"
  echo "$out" | head -c 1500 | sed 's/^/      /'; echo
  trace_step 3 "probe" 0 "" 2>/dev/null || true
}

# ── Stage: olsconfig ──────────────────────────────────────────────────
servers_json() {
  cat <<EOF
[{"name": "korrel8r", "url": "$K8R_URL", "timeout": 60,
  "headers": [{"name": "Authorization", "valueFrom": {"type": "kubernetes"}}]},
 {"name": "cluster-health", "url": "$CHM_URL", "timeout": 60,
  "headers": [{"name": "$CHM_AUTH_HEADER", "valueFrom": {"type": "kubernetes"}}]}]
EOF
}

# spec_diff <current-json-file> <new-json-file> → unified diff of .spec (YAML)
spec_diff() {
  python3 - "$1" "$2" <<'PY'
import difflib, json, sys, yaml
a, b = (json.load(open(f)).get("spec", {}) for f in sys.argv[1:3])
ya = yaml.safe_dump(a, sort_keys=True).splitlines()
yb = yaml.safe_dump(b, sort_keys=True).splitlines()
print("\n".join(difflib.unified_diff(ya, yb, "OLSConfig/cluster spec (current)", "OLSConfig/cluster spec (after)", n=2, lineterm="")))
PY
}

olsconfig_patch() {  # mode → prints patch JSON
  oc get olsconfig cluster -o json | SERVERS="$(servers_json)" APPROVAL="$APPROVAL" BYOK_RAG_ONLY="$BYOK_RAG_ONLY" \
    TOOL_FILTERING="$TOOL_FILTERING" python3 "$SCRIPT_DIR/olsconfig.py" "$1"
}

stage_olsconfig() {
  echo ""; echo "== olsconfig =="
  local patch cur new d
  cur=$(mktemp); new=$(mktemp); trap 'rm -f "$cur" "$new"' RETURN
  oc get olsconfig cluster -o json > "$cur"
  patch=$(olsconfig_patch apply)
  oc patch olsconfig cluster --type=merge -p "$patch" --dry-run=server -o json > "$new" || die "server-side dry-run of the OLSConfig patch failed."
  d=$(spec_diff "$cur" "$new")
  if $DRY; then
    if [[ -z "$d" ]]; then plan "= OLSConfig cluster (MCP servers, featureGates, approvalType=$APPROVAL, byokRAGOnly=$BYOK_RAG_ONLY)"
    else plan "~ OLSConfig cluster — spec diff:"; echo "$d" | sed 's/^/      /'; fi
    [[ "$BYOK_RAG_ONLY" == true ]] && echo "   ⚠️  BYOK_RAG_ONLY=true disables OKP (built-in OCP documentation RAG) for every Lightspeed user"
    return 0
  fi
  if [[ -z "$d" ]]; then echo "   ✅ OLSConfig already configured"; return 0; fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "OLSConfig is cluster-global (affects every Lightspeed user). Review 'olsconfig --dry-run', then re-run with CONFIRM=yes."
  oc patch olsconfig cluster --type=merge -p "$patch" >/dev/null || die "OLSConfig patch failed."
  echo "   ✅ OLSConfig patched"
  sleep 10
  oc rollout status deploy/lightspeed-app-server -n openshift-lightspeed --timeout=300s >/dev/null || die "lightspeed-app-server did not roll out."
  echo "   ✅ lightspeed-app-server rolled out"
  trace_step 4 "olsconfig" 0 "" 2>/dev/null || true
}

# ── Stage: status ─────────────────────────────────────────────────────
stage_status() {
  echo ""; echo "== status =="
  echo "   $CHM:      $(oc get deploy "$CHM" -n "$MCP_NS" -o jsonpath='{.status.readyReplicas}/{.spec.replicas} ready{range .spec.template.spec.containers[*]}{"\n      "}{.name}: {.image}{end}' 2>/dev/null || echo 'not deployed')"
  local stripped; stripped=$(oc logs deploy/"$CHM" -n "$MCP_NS" -c filter 2>/dev/null | grep -c '^stripped ' || true)
  echo "   filter:    ${stripped:-0} result(s) stripped since pod start"
  echo "   korrel8r:  $(oc get deploy korrel8r -n "$COO_NS" -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null || echo 'not found') ($K8R_URL)"
  if exists olsconfig cluster; then
    oc get olsconfig cluster -o json | python3 -c '
import json, sys
s = json.load(sys.stdin)["spec"]; o = s.get("ols", {})
print("   OLS featureGates:", s.get("featureGates"))
print("   OLS mcpServers:  ", [m["name"] for m in s.get("mcpServers", [])])
print("   OLS approvalType:", (o.get("toolsApprovalConfig") or {}).get("approvalType", "(unset = never)"),
      " introspection:", o.get("introspectionEnabled", "(default true)"), " byokRAGOnly:", o.get("byokRAGOnly", "(unset)"))'
  fi
  return 0
}

# ── Stage: teardown ───────────────────────────────────────────────────
stage_teardown() {
  echo ""; echo "== teardown =="
  local patch cur new d
  if exists olsconfig cluster; then
    cur=$(mktemp); new=$(mktemp)
    oc get olsconfig cluster -o json > "$cur"
    patch=$(olsconfig_patch teardown)
    oc patch olsconfig cluster --type=merge -p "$patch" --dry-run=server -o json > "$new" 2>/dev/null || true
    d=$(spec_diff "$cur" "$new"); rm -f "$cur" "$new"
  fi
  if $DRY; then
    [[ -n "${d:-}" ]] && { plan "~ OLSConfig cluster restore — spec diff:"; echo "$d" | sed 's/^/      /'; }
    exists ns "$MCP_NS" && plan "- namespace $MCP_NS ($CHM)"
    exists clusterrolebinding "$CHM-auth-delegator" && plan "- ClusterRoleBinding $CHM-auth-delegator"
    return 0
  fi
  [[ "${CONFIRM:-}" == "yes" ]] || die "teardown changes the global OLSConfig and deletes the MCP server. Re-run with CONFIRM=yes."
  if [[ -n "${d:-}" ]]; then oc patch olsconfig cluster --type=merge -p "$patch" >/dev/null && echo "   ✅ OLSConfig restored"; fi
  oc delete clusterrolebinding "$CHM-auth-delegator" --ignore-not-found
  oc delete ns "$MCP_NS" --ignore-not-found --timeout=180s
  echo "   ✅ crc-coo-ai removed"
}

echo "=== COO AI integration: stage=$STAGE$($DRY && echo ' (dry-run)') ==="
precheck
case "$STAGE" in
  mcp-servers) stage_mcp_servers ;;
  probe) stage_probe ;;
  olsconfig) stage_olsconfig ;;
  status) stage_status ;;
  teardown) stage_teardown ;;
esac
if $DRY; then echo ""; (( PENDING )) && echo "DRY_RUN_RESULT=PENDING" || echo "DRY_RUN_RESULT=CONVERGED"; fi
echo ""; echo "=== Done ==="
trace_end 2>/dev/null || true
