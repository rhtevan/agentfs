#!/usr/bin/env bash
# setup.sh — ODF Multicloud Object Gateway (MCG / NooBaa) standalone on CRC.
#
# Usage: setup.sh <stage> [--dry-run]
#   precheck    Cluster reachable, ≥ MIN_FREE_GB free VM disk, catalog has odf-operator.
#   install     Namespace openshift-storage, OwnNamespace OperatorGroup,
#               odf-operator Subscription (stable-5.0); waits for all CSVs.
#   snapshot-capability
#               Enable the OCP 'CSISnapshot' capability (CRC ships without it;
#               ocs-operator crash-loops without the snapshot.storage.k8s.io
#               CRDs). IRREVERSIBLE — capabilities cannot be disabled.
#               Requires CONFIRM=yes.
#   mcg         StorageCluster 'ocs-storagecluster' with
#               multiCloudGateway.reconcileStrategy=standalone (no Ceph); waits
#               for StorageCluster Ready, NooBaa Ready, default BackingStore Ready;
#               then sets NooBaa spec.disableCoreHA=true (single core pod — the
#               HA standby is never Ready on CRC and fires
#               KubeStatefulSetReplicasMismatch). MCG_CORE_HA=true keeps HA.
#   console-plugin
#               Enable the 'odf-console' ConsolePlugin in
#               consoles.operator.openshift.io/cluster spec.plugins. OLM never
#               enables plugins (only the OperatorHub UI install does), so a
#               CLI install leaves Storage → Data Foundation hidden. Appends
#               with a JSON patch guarded by a 'test' op — never replaces the
#               list. Does NOT enable 'odf-client-console' (same nav ids and
#               routes; for ODF client clusters only).
#   obc-test    Create namespace mcg-obc-test + ObjectBucketClaim, run an S3
#               put/get/list/delete round trip (scripts/s3probe.py, stdlib SigV4, UBI9 python pod,
#               PSA restricted), then delete the test namespace it created.
#   status      Read-only state report.
#   teardown    Remove 'odf-console' from console spec.plugins, delete
#               StorageCluster (MCG), ODF Subscription + CSVs,
#               OperatorGroup, namespace, Retained PVs. Refuses while any
#               ObjectBucketClaim exists. Requires CONFIRM=yes. Does NOT revert
#               the CSISnapshot capability (impossible) nor delete ODF CRDs.
#
# Options:
#   --dry-run   Report planned changes; prints DRY_RUN_RESULT=CONVERGED|PENDING.
#
# Environment:
#   MIN_FREE_GB   Disk pre-check threshold (default 80).
#   ODF_CHANNEL   Subscription channel (default stable-5.0).
#   ODF_CONSOLE_PLUGIN  ConsolePlugin to enable (default odf-console).
#
# Exit codes: 0 success · 1 error · 2 usage
#
# Verified: CRC 2.65.0 / OCP 5.0.0, odf-operator v5.0.0-rhodf.

set -euo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-odf-mcg-config" "1.4.0" 2>/dev/null || true
SKILL_NAME="crc-odf-mcg-config"
NOISE_ALERT="ODFNodeMTULessThan9000"
NOISE_COMMENT="Jumbo frames (MTU 9000) are irrelevant on single-node CRC (crc-odf-mcg-config)"
# ODFCorePodRestarted counts ANY restart in 24h, so every daily `crc start` keeps it
# firing. Drop it and replace it with a crash-loop rule a single VM boot cannot trip.
RESTART_ALERT="ODFCorePodRestarted"
RESTART_COMMENT="Replaced by ODFCorePodCrashLooping: VM boots restart every pod on CRC (crc-odf-mcg-config)"
RESTART_ARC="odf-drop-core-pod-restarted"
RESTART_RULE="odf-core-pod-crashloop"

NS="openshift-storage"
PKG="odf-operator"
CHANNEL="${ODF_CHANNEL:-stable-5.0}"
SOURCE="redhat-operators"
MIN_FREE_GB="${MIN_FREE_GB:-80}"
SC_NAME="ocs-storagecluster"
DB_SC="${DB_STORAGECLASS:-crc-csi-hostpath-provisioner}"
MCG_TIMEOUT="${MCG_TIMEOUT:-900}"
MCG_CORE_HA="${MCG_CORE_HA:-false}"
CSV_TIMEOUT="${CSV_TIMEOUT:-900}"
CONSOLE_PLUGIN="${ODF_CONSOLE_PLUGIN:-odf-console}"
CONSOLE_TIMEOUT="${CONSOLE_TIMEOUT:-600}"

usage() { awk 'NR > 1 && /^#/ {print; next} NR > 1 {exit}' "$0"; }
STAGE=""; DRY=false
for a in "$@"; do
  case "$a" in
    precheck|install|snapshot-capability|mcg|console-plugin|obc-test|status|teardown) [[ -z "$STAGE" ]] || { usage >&2; exit 2; }; STAGE="$a" ;;
    --dry-run) DRY=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $a" >&2; usage >&2; exit 2 ;;
  esac
done
[[ -n "$STAGE" ]] || { usage >&2; exit 2; }

die()  { echo "   ❌ $*"; trace_end 2>/dev/null || true; exit 1; }
PENDING=0
plan() { echo "   $*"; [[ "${1:0:1}" == "=" ]] || PENDING=1; }

ns_ok()     { [[ "$(oc get ns "$NS" -o jsonpath='{.metadata.labels.openshift\.io/cluster-monitoring}' 2>/dev/null)" == "true" ]]; }
og_ok()     { [[ "$(oc get operatorgroup -n "$NS" -o jsonpath='{.items[*].spec.targetNamespaces[*]}' 2>/dev/null)" == "$NS" ]]; }
og_count()  { oc get operatorgroup -n "$NS" -o name 2>/dev/null | wc -l; }
sub_ok()    { oc get subscription "$PKG" -n "$NS" >/dev/null 2>&1; }
csv_name()  { oc get subscription "$PKG" -n "$NS" -o jsonpath='{.status.installedCSV}' 2>/dev/null || true; }
csv_table() { oc get csv -n "$NS" -l '!olm.copiedFrom' -o jsonpath='{range .items[*]}{.metadata.name}={.status.phase}{"\n"}{end}' 2>/dev/null || true; }
csvs_ok()   { local t; t=$(csv_table); [[ -n "$t" ]] && ! grep -qv '=Succeeded$' <<<"$t" && grep -q '^mcg-operator' <<<"$t" && grep -q '^ocs-operator' <<<"$t"; }

disk_free_gb() {
  crc status -o json 2>/dev/null | python3 -c 'import sys,json; d=json.load(sys.stdin); print(int((d["diskSize"]-d["diskUsage"])/1e9))' 2>/dev/null || echo ""
}

stage_precheck() {
  echo "1. Pre-checks..."
  oc whoami >/dev/null 2>&1 || die "Cannot connect to the cluster."
  echo "   ✅ Connected as $(oc whoami); OCP $(oc get clusterversion version -o jsonpath='{.status.desired.version}')"
  local free; free=$(disk_free_gb)
  [[ -n "$free" ]] || die "Cannot read VM disk usage (crc status -o json)."
  (( free >= MIN_FREE_GB )) || die "Only ${free} GB free on the CRC VM disk; need ≥ ${MIN_FREE_GB} GB."
  echo "   ✅ VM disk free: ${free} GB (threshold ${MIN_FREE_GB} GB)"
  local modes
  modes=$(oc get packagemanifest -n openshift-marketplace -l catalog="$SOURCE" \
    -o jsonpath="{range .items[?(@.metadata.name==\"$PKG\")]}{.status.channels[?(@.name==\"$CHANNEL\")].currentCSV}{end}" 2>/dev/null || true)
  [[ -n "$modes" ]] || die "$PKG channel $CHANNEL not found in $SOURCE."
  echo "   ✅ Catalog: $modes"
  trace_step 1 "precheck" 0 "" 2>/dev/null || true
}

stage_install() {
  echo ""; echo "== install =="
  if $DRY; then
    if ns_ok; then plan "= namespace $NS (labelled)"; else plan "+ namespace $NS (openshift.io/cluster-monitoring=true)"; fi
    if [[ "$(og_count)" -gt 1 ]]; then plan "! $(og_count) OperatorGroups in $NS — apply will stop"
    elif og_ok; then plan "= OperatorGroup (OwnNamespace $NS)"; else plan "+ OperatorGroup openshift-storage-operatorgroup (OwnNamespace)"; fi
    if sub_ok; then plan "= Subscription $PKG"; else plan "+ Subscription $PKG ($SOURCE/$CHANNEL)"; fi
    if csvs_ok; then plan "= CSVs Succeeded: $(csv_table | tr '\n' ' ')"; else plan "… wait for odf-operator + dependency CSVs Succeeded"; fi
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
  [[ "$(og_count)" -le 1 ]] || die "More than one OperatorGroup in $NS."
  if [[ "$(og_count)" -eq 0 ]]; then
    oc apply -f - <<EOF
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: openshift-storage-operatorgroup
  namespace: $NS
spec:
  targetNamespaces:
  - $NS
EOF
  fi
  og_ok || die "Existing OperatorGroup in $NS does not target only $NS."
  oc apply -f - <<EOF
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
  echo "   Waiting for odf-operator and dependency CSVs (up to ${CSV_TIMEOUT}s)..."
  local deadline=$(( $(date +%s) + CSV_TIMEOUT ))
  until csvs_ok; do
    (( $(date +%s) < deadline )) || die "CSVs not all Succeeded: $(csv_table | tr '\n' ' ')"
    sleep 10
  done
  echo "   ✅ CSVs Succeeded:"; csv_table | sed 's/^/      /'
  trace_step 2 "install" 0 "" 2>/dev/null || true
}

cap_enabled() { oc get clusterversion version -o jsonpath='{.status.capabilities.enabledCapabilities}' 2>/dev/null | grep -q '"CSISnapshot"'; }
snap_crds_ok() { oc get crd volumesnapshotclasses.snapshot.storage.k8s.io volumesnapshots.snapshot.storage.k8s.io volumesnapshotcontents.snapshot.storage.k8s.io >/dev/null 2>&1; }

stage_snapshot_capability() {
  echo ""; echo "== snapshot-capability =="
  if $DRY; then
    if cap_enabled; then plan "= capability CSISnapshot enabled"; else plan "+ enable capability CSISnapshot (IRREVERSIBLE; needs CONFIRM=yes)"; fi
    if snap_crds_ok; then plan "= snapshot.storage.k8s.io CRDs present"; else plan "… wait for snapshot.storage.k8s.io CRDs"; fi
    return
  fi
  if ! cap_enabled; then
    [[ "${CONFIRM:-}" == "yes" ]] || die "Enabling CSISnapshot is irreversible. Re-run with CONFIRM=yes after user approval."
    if oc get clusterversion version -o jsonpath='{.spec.capabilities.additionalEnabledCapabilities}' | grep -q '"CSISnapshot"'; then
      echo "   (CSISnapshot already requested in spec; waiting for CVO)"
    else
      oc patch clusterversion version --type=json \
        -p '[{"op":"add","path":"/spec/capabilities/additionalEnabledCapabilities/-","value":"CSISnapshot"}]'
    fi
  fi
  wait_for "capability CSISnapshot enabled" 600 cap_enabled || die "CVO did not enable CSISnapshot. Inspect: oc get clusterversion version -o yaml"
  wait_for "snapshot.storage.k8s.io CRDs present" 600 snap_crds_ok || die "Snapshot CRDs not created."
  wait_for "clusteroperator csi-snapshot-controller Available" 600 bash -c \
    "[[ \"\$(oc get co csi-snapshot-controller -o jsonpath='{.status.conditions[?(@.type==\"Available\")].status}' 2>/dev/null)\" == True ]]" \
    || die "csi-snapshot-controller not Available."
  trace_step 4 "snapshot_capability" 0 "" 2>/dev/null || true
}

mcg_diag() {
  echo "   Diagnostics:"
  oc get deploy ocs-operator noobaa-operator -n "$NS" -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas --no-headers 2>/dev/null | sed 's/^/      /'
  oc get pods -n "$NS" --no-headers 2>/dev/null | awk '$4>0{printf "      restarts: %s %s %s\n",$1,$3,$4}'
  oc get storagecluster "$SC_NAME" -n "$NS" -o jsonpath='{range .status.conditions[*]}      {.type}={.status} {.message}{"\n"}{end}' 2>/dev/null | cut -c1-200
}

sc_phase()  { oc get storagecluster "$SC_NAME" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true; }
nb_phase()  { oc get noobaa noobaa -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true; }
bs_table()  { oc get backingstore -n "$NS" -o jsonpath='{range .items[*]}{.metadata.name}({.spec.type})={.status.phase}{"\n"}{end}' 2>/dev/null || true; }
core_ha_disabled() { oc get noobaa noobaa -n "$NS" -o jsonpath='{.spec.disableCoreHA}' 2>/dev/null || true; }
bs_ok()     { local t; t=$(bs_table); [[ -n "$t" ]] && ! grep -qv '=Ready$' <<<"$t"; }

wait_for() {  # description timeout command...
  local desc=$1 to=$2; shift 2
  local deadline=$(( $(date +%s) + to ))
  until "$@"; do
    (( $(date +%s) < deadline )) || return 1
    sleep 10
  done
  echo "   ✅ $desc"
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

# ── ODFCorePodRestarted → ODFCorePodCrashLooping (reboot-proof) ────────
# A VM boot adds exactly 1 restart per container; a crash loop adds many.
# changes() counts integer counter steps (increase() extrapolates and can
# read 2 restarts as 2.0x > 2). Pod regex is copied from the ODF rule.
restart_alert_manifest() {
  cat <<EOF
apiVersion: monitoring.openshift.io/v1
kind: AlertRelabelConfig
metadata:
  name: $RESTART_ARC
  namespace: openshift-monitoring
  labels: {app.kubernetes.io/managed-by: $SKILL_NAME}
spec:
  configs:
  - sourceLabels: [alertname]
    regex: $RESTART_ALERT
    action: Drop
---
apiVersion: monitoring.openshift.io/v1
kind: AlertingRule
metadata:
  name: $RESTART_RULE
  namespace: openshift-monitoring
  labels: {app.kubernetes.io/managed-by: $SKILL_NAME}
spec:
  groups:
  - name: odf-core-pod-crashloop.rules
    rules:
    - alert: ODFCorePodCrashLooping
      expr: |
        sum by (pod, namespace) (
          changes(
            kube_pod_container_status_restarts_total{
              pod=~"rook-ceph-osd-.*|rook-ceph-mon-.*|rook-ceph-mgr-.*|odf-operator-.*|ocs-metrics-exporter-.*"
            }[1h]
          )
        ) > 2
      for: 10m
      labels:
        severity: warning
        component: odf
      annotations:
        summary: ODF core pod is crash-looping
        description: Pod {{ \$labels.pod }} in namespace {{ \$labels.namespace }} restarted {{ \$value | humanize }} times in the last hour. A VM boot adds only 1 restart, so this is a real crash loop.
EOF
}
ensure_restart_alert_tuning() {
  local rc=0 out
  if $DRY; then
    restart_alert_manifest | oc diff -f - >/dev/null 2>&1 || rc=$?
    case $rc in
      0) plan "= AlertRelabelConfig $RESTART_ARC + AlertingRule $RESTART_RULE ($RESTART_ALERT → ODFCorePodCrashLooping)" ;;
      1) plan "~ AlertRelabelConfig $RESTART_ARC + AlertingRule $RESTART_RULE ($RESTART_ALERT → ODFCorePodCrashLooping)" ;;
      *) plan "! oc diff failed (rc=$rc) for $RESTART_ARC / $RESTART_RULE" ;;
    esac
  else
    out=$(restart_alert_manifest | oc apply -f - 2>&1) || die "restart alert tuning apply failed: $out"
    sed 's/^/   ✅ /' <<<"$out"
  fi
  ensure_silence "$RESTART_ALERT" "$RESTART_COMMENT"
}
remove_restart_alert_tuning() {
  local k n
  # Fully qualified: Loki also defines an AlertingRule kind, and the bare short name resolves to loki.grafana.com.
  for k in alertrelabelconfigs.monitoring.openshift.io/$RESTART_ARC alertingrules.monitoring.openshift.io/$RESTART_RULE; do
    oc get "$k" -n openshift-monitoring >/dev/null 2>&1 || continue
    if $DRY; then plan "- $k (openshift-monitoring)"; else
      n=$(oc delete "$k" -n openshift-monitoring --ignore-not-found 2>&1) && echo "   ✅ $n"; fi
  done
  expire_silences "$RESTART_ALERT"
}

stage_mcg() {
  echo ""; echo "== mcg =="
  if $DRY; then
    if ! oc get crd storageclusters.ocs.openshift.io >/dev/null 2>&1; then plan "… StorageCluster CRD appears after install"; fi
    snap_crds_ok || plan "! snapshot.storage.k8s.io CRDs missing — run 'snapshot-capability' first; apply will stop"
    local strat; strat=$(oc get storagecluster "$SC_NAME" -n "$NS" -o jsonpath='{.spec.multiCloudGateway.reconcileStrategy}' 2>/dev/null || true)
    if [[ "$strat" == "standalone" ]]; then plan "= StorageCluster $SC_NAME (MCG standalone)"
    elif [[ -n "$strat" ]] || oc get storagecluster "$SC_NAME" -n "$NS" >/dev/null 2>&1; then plan "! StorageCluster $SC_NAME exists but is not MCG standalone (strategy='$strat') — apply will stop"
    else plan "+ StorageCluster $SC_NAME (multiCloudGateway standalone, db SC $DB_SC)"; fi
    [[ "$(sc_phase)" == "Ready" ]] && plan "= StorageCluster phase Ready" || plan "… wait StorageCluster Ready"
    [[ "$(nb_phase)" == "Ready" ]] && plan "= NooBaa phase Ready" || plan "… wait NooBaa Ready"
    bs_ok && plan "= BackingStores Ready: $(bs_table | tr '\n' ' ')" || plan "… wait BackingStore Ready"
    if [[ "$MCG_CORE_HA" != "true" ]]; then
      [[ "$(core_ha_disabled)" == "true" ]] && plan "= NooBaa disableCoreHA=true (single core)" || plan "~ NooBaa disableCoreHA=true (drop HA standby core)"
    fi
    ensure_silence "$NOISE_ALERT" "$NOISE_COMMENT"
    ensure_restart_alert_tuning
    return
  fi
  oc get crd storageclusters.ocs.openshift.io >/dev/null 2>&1 || die "StorageCluster CRD missing — run 'install' first."
  snap_crds_ok || die "snapshot.storage.k8s.io CRDs missing (CRC ships without the CSISnapshot capability); ocs-operator would crash-loop. Run the 'snapshot-capability' stage first (irreversible, needs approval)."
  if oc get storagecluster "$SC_NAME" -n "$NS" >/dev/null 2>&1; then
    [[ "$(oc get storagecluster "$SC_NAME" -n "$NS" -o jsonpath='{.spec.multiCloudGateway.reconcileStrategy}')" == "standalone" ]] \
      || die "StorageCluster $SC_NAME exists but is not MCG standalone; refusing to modify it."
  fi
  oc apply -f - <<EOF
apiVersion: ocs.openshift.io/v1
kind: StorageCluster
metadata:
  name: $SC_NAME
  namespace: $NS
spec:
  multiCloudGateway:
    reconcileStrategy: standalone
    dbStorageClassName: $DB_SC
EOF
  echo "   Waiting for StorageCluster / NooBaa / BackingStore (up to ${MCG_TIMEOUT}s each)..."
  wait_for "NooBaa Ready" "$MCG_TIMEOUT" bash -c "[[ \"\$(oc get noobaa noobaa -n $NS -o jsonpath='{.status.phase}' 2>/dev/null)\" == Ready ]]" \
    || { mcg_diag; die "NooBaa phase=$(nb_phase). Inspect: oc get noobaa noobaa -n $NS -o yaml"; }
  wait_for "BackingStores Ready" "$MCG_TIMEOUT" bs_ok \
    || die "BackingStores: $(bs_table | tr '\n' ' ')"
  wait_for "StorageCluster Ready" "$MCG_TIMEOUT" bash -c "[[ \"\$(oc get storagecluster $SC_NAME -n $NS -o jsonpath='{.status.phase}' 2>/dev/null)\" == Ready ]]" \
    || die "StorageCluster phase=$(sc_phase). Inspect: oc get storagecluster $SC_NAME -n $NS -o jsonpath='{.status.conditions}'"
  bs_table | sed 's/^/      BackingStore: /'
  if [[ "$MCG_CORE_HA" != "true" && "$(core_ha_disabled)" != "true" ]]; then
    # ocs-operator does not reconcile this field (verified: survives a forced
    # StorageCluster reconcile on ODF 5.0.0-rhodf).
    oc patch noobaa noobaa -n "$NS" --type=merge -p '{"spec":{"disableCoreHA":true}}' >/dev/null
    wait_for "noobaa-core scaled to 1/1 (core HA disabled)" 300 bash -c \
      "[[ \"\$(oc get sts noobaa-core -n $NS -o jsonpath='{.spec.replicas}/{.status.readyReplicas}')\" == 1/1 ]]" \
      || die "noobaa-core not 1/1 after disableCoreHA: $(oc get sts noobaa-core -n $NS -o jsonpath='{.spec.replicas}/{.status.readyReplicas}')"
    wait_for "NooBaa Ready after core HA change" 300 bash -c "[[ \"\$(oc get noobaa noobaa -n $NS -o jsonpath='{.status.phase}')\" == Ready ]]" \
      || die "NooBaa not Ready after disableCoreHA."
  fi
  ensure_silence "$NOISE_ALERT" "$NOISE_COMMENT"
  ensure_restart_alert_tuning
  trace_step 3 "mcg" 0 "" 2>/dev/null || true
}

# ── Console plugin ─────────────────────────────────────────────────────
# OLM only registers ConsolePlugins; the OperatorHub UI install page is what
# adds them to spec.plugins. A CLI install therefore leaves the ODF pages
# hidden. Patches are JSON patches guarded by a 'test' op on the current list:
# a merge patch would REPLACE the list and disable every other plugin.
CONSOLE_OP="consoles.operator.openshift.io/cluster"
plugins_json()      { oc get "$CONSOLE_OP" -o jsonpath='{.spec.plugins}' 2>/dev/null || true; }
plugin_registered() { oc get consoleplugin "$1" >/dev/null 2>&1; }
plugin_count() {  # name → occurrences in spec.plugins
  plugins_json | python3 -c 'import json, sys; r = sys.stdin.read().strip(); print((json.loads(r) if r else []).count(sys.argv[1]))' "$1"
}
plugin_enabled() { [[ "$(plugin_count "$1")" -gt 0 ]]; }
plugin_patch() {  # add|remove name → guarded JSON patch
  plugins_json | python3 -c '
import json, sys
op, name = sys.argv[1], sys.argv[2]
r = sys.stdin.read().strip()
cur = json.loads(r) if r else None
if op == "add":
    p = ([{"op": "add", "path": "/spec/plugins", "value": [name]}] if cur is None else
         [{"op": "test", "path": "/spec/plugins", "value": cur},
          {"op": "add", "path": "/spec/plugins/-", "value": name}])
else:
    idx = sorted((i for i, v in enumerate(cur or []) if v == name), reverse=True)
    p = [{"op": "test", "path": "/spec/plugins", "value": cur}] + [{"op": "remove", "path": "/spec/plugins/%d" % i} for i in idx]
print(json.dumps(p))' "$@"
}
console_co_ok() {  # clusteroperator console Available=True Degraded=False Progressing=False
  [[ "$(oc get co console -o jsonpath='{.status.conditions[?(@.type=="Available")].status}/{.status.conditions[?(@.type=="Degraded")].status}/{.status.conditions[?(@.type=="Progressing")].status}' 2>/dev/null)" == "True/False/False" ]]
}

stage_console_plugin() {
  echo ""; echo "== console-plugin =="
  local other="odf-client-console"
  if plugin_enabled "$other"; then
    echo "   ⚠️  $other is also enabled — it registers the same Storage nav ids and /odf routes as $CONSOLE_PLUGIN; disable it unless this is an ODF client cluster"
  fi
  if $DRY; then
    plugin_registered "$CONSOLE_PLUGIN" || plan "! ConsolePlugin $CONSOLE_PLUGIN not found — run 'install' first; apply will stop"
    if plugin_enabled "$CONSOLE_PLUGIN"; then plan "= console plugin $CONSOLE_PLUGIN enabled"
    else plan "+ console plugin $CONSOLE_PLUGIN (append to $CONSOLE_OP spec.plugins; console pods roll out)"; fi
    return
  fi
  plugin_registered "$CONSOLE_PLUGIN" || die "ConsolePlugin $CONSOLE_PLUGIN not found — run 'install' first."
  if plugin_enabled "$CONSOLE_PLUGIN"; then
    echo "   ✅ console plugin $CONSOLE_PLUGIN already enabled"
  else
    local before gen0 patch out
    before=$(plugins_json)
    gen0=$(oc get deploy console -n openshift-console -o jsonpath='{.metadata.generation}' 2>/dev/null || echo 0)
    patch=$(plugin_patch add "$CONSOLE_PLUGIN") || die "Could not build the plugins patch."
    out=$(oc patch "$CONSOLE_OP" --type=json -p "$patch" 2>&1) \
      || die "Patch failed (plugins list changed concurrently? re-run): $out"
    echo "   ✅ $CONSOLE_PLUGIN appended to spec.plugins (before: $before)"
    wait_for "console deployment updated by console-operator" 180 bash -c \
      "[[ \"\$(oc get deploy console -n openshift-console -o jsonpath='{.metadata.generation}')\" != \"$gen0\" ]]" \
      || echo "   ⚠️  console deployment generation unchanged after 180s (operator may apply it later)"
  fi
  wait_for "console rollout complete" "$CONSOLE_TIMEOUT" bash -c \
    "oc rollout status deploy/console -n openshift-console --timeout=60s >/dev/null 2>&1" \
    || die "console deployment did not finish rolling out. Inspect: oc get pods -n openshift-console"
  wait_for "clusteroperator console Available, not Degraded/Progressing" "$CONSOLE_TIMEOUT" console_co_ok \
    || die "clusteroperator console not healthy: $(oc get co console -o jsonpath='{range .status.conditions[*]}{.type}={.status} {end}')"
  [[ "$(plugin_count "$CONSOLE_PLUGIN")" -eq 1 ]] || die "$CONSOLE_PLUGIN appears $(plugin_count "$CONSOLE_PLUGIN") times in spec.plugins."
  if [[ "$(oc get deploy odf-console -n "$NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" -ge 1 ]] 2>/dev/null; then
    echo "   ✅ plugin backend deploy/odf-console ready"
  else
    echo "   ⚠️  plugin backend deploy/odf-console not ready — the Data Foundation pages will fail to load"
  fi
  echo "   ✅ Reload the browser: Storage → Data Foundation / Storage cluster / Object storage"
  trace_step 7 "console_plugin" 0 "" 2>/dev/null || true
}

TEST_NS="mcg-obc-test"
TEST_IMAGE="${TEST_IMAGE:-registry.access.redhat.com/ubi9/python-312:latest}"

stage_obc_test() {
  echo ""; echo "== obc-test =="
  if $DRY; then
    [[ "$(nb_phase)" == "Ready" ]] || plan "! NooBaa not Ready — test will fail"
    plan "+ namespace $TEST_NS, OBC test-bucket, S3 round-trip pod (temporary; deleted afterwards)"
    return
  fi
  [[ "$(nb_phase)" == "Ready" ]] || die "NooBaa not Ready — run 'mcg' first."
  oc get ns "$TEST_NS" >/dev/null 2>&1 && die "Namespace $TEST_NS already exists (leftover?). Inspect and delete it first."
  oc create ns "$TEST_NS" >/dev/null
  trap 'oc delete obc test-bucket -n "$TEST_NS" --wait=true --timeout=120s >/dev/null 2>&1; oc delete ns "$TEST_NS" --wait=false >/dev/null 2>&1 || true' EXIT
  oc apply -n "$TEST_NS" -f - >/dev/null <<EOF
apiVersion: objectbucket.io/v1alpha1
kind: ObjectBucketClaim
metadata:
  name: test-bucket
spec:
  generateBucketName: test-bucket
  storageClassName: openshift-storage.noobaa.io
EOF
  wait_for "OBC Bound" 180 bash -c "[[ \"\$(oc get obc test-bucket -n $TEST_NS -o jsonpath='{.status.phase}')\" == Bound ]]" \
    || die "OBC not Bound: $(oc get obc test-bucket -n $TEST_NS -o jsonpath='{.status}')"
  oc create configmap s3probe -n "$TEST_NS" --from-file=s3probe.py="$(dirname "$0")/s3probe.py" >/dev/null
  oc apply -n "$TEST_NS" -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: s3-test
spec:
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    seccompProfile:
      type: RuntimeDefault
  containers:
  - name: s3-test
    image: $TEST_IMAGE
    command: ["python3", "/probe/s3probe.py"]
    envFrom:
    - configMapRef:
        name: test-bucket
    - secretRef:
        name: test-bucket
    volumeMounts:
    - name: probe
      mountPath: /probe
    securityContext:
      allowPrivilegeEscalation: false
      capabilities:
        drop: ["ALL"]
  volumes:
  - name: probe
    configMap:
      name: s3probe
EOF
  wait_for "S3 test pod finished" 300 bash -c "[[ \"\$(oc get pod s3-test -n $TEST_NS -o jsonpath='{.status.phase}')\" =~ ^(Succeeded|Failed)$ ]]" \
    || die "S3 test pod did not finish: $(oc get pod s3-test -n $TEST_NS -o jsonpath='{.status.phase}')"
  local out; out=$(oc logs s3-test -n "$TEST_NS" 2>&1)
  echo "$out" | sed 's/^/      /'
  grep -q DELETE_OK <<<"$out" && grep -q GET_OK <<<"$out" && grep -q LIST_OK <<<"$out" || die "S3 round trip failed."
  echo "   ✅ S3 round trip (PUT/GET/LIST/DELETE) via $(oc get cm test-bucket -n $TEST_NS -o jsonpath='{.data.BUCKET_HOST}')"
  # Delete the OBC first and wait: deleting the namespace directly races the
  # provisioner ("object has been modified" on the Secret) and orphans
  # objectbucket.io/finalizer on the Secret, leaving the namespace Terminating.
  oc delete obc test-bucket -n "$TEST_NS" --wait=true --timeout=180s >/dev/null \
    || die "OBC test-bucket not deleted; inspect: oc get obc,secret -n $TEST_NS -o yaml"
  wait_for "OBC Secret released" 120 bash -c "! oc get secret test-bucket -n $TEST_NS >/dev/null 2>&1" \
    || die "Secret test-bucket still present (finalizer objectbucket.io/finalizer)."
  oc delete ns "$TEST_NS" --wait=true --timeout=180s >/dev/null \
    || die "Namespace $TEST_NS stuck Terminating; inspect: oc get ns $TEST_NS -o yaml"
  echo "   ✅ OBC and test namespace deleted (bucket reclaimed)"
  trap - EXIT
  trace_step 5 "obc_test" 0 "" 2>/dev/null || true
}

stage_teardown() {
  echo ""; echo "== teardown =="
  local obcs csvs pvs
  obcs=$(oc get obc -A --no-headers 2>/dev/null | awk '{print $1"/"$2}' || true)
  csvs=$(oc get csv -n "$NS" -l '!olm.copiedFrom' -o name 2>/dev/null || true)
  pvs=$(oc get pv -o jsonpath="{range .items[?(@.spec.claimRef.namespace==\"$NS\")]}{.metadata.name}{\"\\n\"}{end}" 2>/dev/null || true)
  if $DRY; then
    for o in $obcs; do plan "! ObjectBucketClaim $o exists — teardown will refuse (delete consumers first, e.g. crc-logging-config teardown)"; done
    oc get storagecluster "$SC_NAME" -n "$NS" >/dev/null 2>&1 && plan "- StorageCluster $SC_NAME (NooBaa, buckets, backing stores)"
    sub_ok && plan "- Subscription $PKG"
    for c in $csvs; do plan "- $c"; done
    oc get operatorgroup -n "$NS" -o name 2>/dev/null | while read -r g; do echo "   - $g"; done
    oc get ns "$NS" >/dev/null 2>&1 && plan "- namespace $NS"
    for v in $pvs; do plan "- PV $v (Retain)"; done
    if plugin_enabled "$CONSOLE_PLUGIN"; then plan "- console plugin $CONSOLE_PLUGIN (from $CONSOLE_OP spec.plugins)"; fi
    expire_silences "$NOISE_ALERT"
    remove_restart_alert_tuning
    echo "   (kept: CSISnapshot capability — cannot be disabled; ODF CRDs)"
    return
  fi
  [[ -z "$obcs" ]] || die "ObjectBucketClaims still exist: $obcs — remove their consumers first."
  [[ "${CONFIRM:-}" == "yes" ]] || die "teardown deletes MCG and all bucket data. Re-run with CONFIRM=yes after user approval."
  if plugin_enabled "$CONSOLE_PLUGIN"; then
    local pout
    # Remove before the ConsolePlugin disappears with the operator (a dangling name makes the console report a failed plugin).
    pout=$(oc patch "$CONSOLE_OP" --type=json -p "$(plugin_patch remove "$CONSOLE_PLUGIN")" 2>&1) \
      && echo "   ✅ console plugin $CONSOLE_PLUGIN removed from spec.plugins" \
      || echo "   ⚠️  could not remove console plugin $CONSOLE_PLUGIN: $pout"
  fi
  expire_silences "$NOISE_ALERT"
  remove_restart_alert_tuning
  if oc get storagecluster "$SC_NAME" -n "$NS" >/dev/null 2>&1; then
    oc delete storagecluster "$SC_NAME" -n "$NS" --wait=true --timeout=600s || { mcg_diag; die "StorageCluster deletion stuck."; }
  fi
  wait_for "NooBaa removed" 600 bash -c "! oc get noobaa -n $NS -o name 2>/dev/null | grep -q ." || die "NooBaa CR still present."
  sub_ok && oc delete subscription "$PKG" -n "$NS"
  for c in $csvs; do oc delete "$c" -n "$NS" --ignore-not-found; done
  oc delete operatorgroup --all -n "$NS" --ignore-not-found
  oc delete ns "$NS" --wait=true --timeout=600s || die "Namespace $NS stuck Terminating; inspect: oc get ns $NS -o yaml"
  for v in $pvs; do oc delete pv "$v" --ignore-not-found; done
  [[ -z "$pvs" ]] || echo "   ⚠️  hostpath data for deleted PVs may remain on the CRC VM disk"
  echo "   ✅ Teardown complete (CSISnapshot capability and ODF CRDs kept)"
  trace_step 6 "teardown" 0 "" 2>/dev/null || true
}

stage_status() {
  echo ""; echo "== status =="
  echo "   VM disk free:  $(disk_free_gb) GB"
  echo "   Namespace:     $(oc get ns "$NS" -o name 2>/dev/null || echo 'not found')"
  echo "   Subscription:  $(sub_ok && echo "present ($(csv_name))" || echo 'not found')"
  csv_table | sed 's/^/   CSV:           /'
  echo "   StorageCluster: $(sc_phase)  NooBaa: $(nb_phase)"
  bs_table | sed 's/^/   BackingStore:  /'
  echo "   Console plugin: $CONSOLE_PLUGIN $(plugin_enabled "$CONSOLE_PLUGIN" && echo enabled || echo 'disabled (run console-plugin)')"
  oc get pvc -n "$NS" --no-headers 2>/dev/null | awk '{printf "   PVC:           %s %s %s\n",$1,$2,$4}'
  oc get pods -n "$NS" --no-headers 2>/dev/null | awk '{printf "   Pod:           %s %s %s\n",$1,$2,$3}'
  return 0
}

echo "=== ODF MCG standalone: stage=$STAGE$($DRY && echo ' (dry-run)') ==="
stage_precheck
case "$STAGE" in
  precheck) ;;
  install)  stage_install ;;
  snapshot-capability) stage_snapshot_capability ;;
  mcg)      stage_mcg ;;
  console-plugin) stage_console_plugin ;;
  obc-test) stage_obc_test ;;
  teardown) stage_teardown ;;
  status)   stage_status ;;
esac
if $DRY; then echo ""; [[ "$PENDING" -eq 0 ]] && echo "DRY_RUN_RESULT=CONVERGED" || echo "DRY_RUN_RESULT=PENDING"; fi
echo ""; echo "=== Done ==="
trace_end 2>/dev/null || true
