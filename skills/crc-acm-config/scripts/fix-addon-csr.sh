#!/usr/bin/env bash
# fix-addon-csr.sh — Detect and fix the ACM addon CSR-cap deadlock: an addon agent pod stuck in
# ContainerCreating because its <addon>-hub-kubeconfig Secret is missing, and the klusterlet refuses to
# request a new client cert ("Stop creating CSR ... too many CSRs created already on the hub").
# Root cause and evidence: references/addon-csr-deadlock.md
#
# Usage: fix-addon-csr.sh [--check|--dry-run] [--addon NAME] [--cluster NAME] [--wait-secs N]
#   --check, --dry-run   Diagnose only, print DRY_RUN_RESULT=CONVERGED|PENDING|UNKNOWN, change nothing
#   --addon NAME         ManagedClusterAddOn name (default hypershift-addon)
#   --cluster NAME       Managed cluster namespace (default local-cluster)
#   --wait-secs N        Max wait for the new Secret + agent rollout after the fix (default 300)
# Env: CSR_CAP (10, klusterlet per-addon CSR limit) · MGR_NS (multicluster-engine)
# Exit: 0 healthy/fixed · 1 not fixed, still in progress, or not this failure mode · 2 usage
set -uo pipefail

source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-acm-config/fix-addon-csr" "1.2.0" 2>/dev/null || true

ADDON=hypershift-addon; CLUSTER=local-cluster; WAIT_SECS=300; CHECK=false
CSR_CAP="${CSR_CAP:-10}"; MGR_NS="${MGR_NS:-multicluster-engine}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check|--dry-run) CHECK=true; shift ;;
    --addon) ADDON="${2:-}"; shift 2 ;;
    --cluster) CLUSTER="${2:-}"; shift 2 ;;
    --wait-secs) WAIT_SECS="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "Usage: fix-addon-csr.sh [--check|--dry-run] [--addon NAME] [--cluster NAME] [--wait-secs N]" >&2; exit 2 ;;
  esac
done
[[ "$WAIT_SECS" =~ ^[0-9]+$ ]] || { echo "Invalid --wait-secs: $WAIT_SECS" >&2; exit 2; }
[[ -n "$ADDON" && -n "$CLUSTER" ]] || { echo "--addon and --cluster need a value" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "❌ jq not found (dnf install jq)"; exit 1; }

finish() { trace_end 2>/dev/null || true; exit "$1"; }
result() { $CHECK && echo "DRY_RUN_RESULT=$1"; }

echo "=== ACM addon CSR check: $CLUSTER/$ADDON ==="
if ! oc whoami >/dev/null 2>&1; then
  echo "❌ Cannot connect to the cluster. Run: eval \$(crc oc-env); oc login -u kubeadmin https://api.crc.testing:6443"
  result UNKNOWN; finish 1
fi

SEL="open-cluster-management.io/cluster-name=${CLUSTER},open-cluster-management.io/addon-name=${ADDON}"

# ── read-only probes ──────────────────────────────────────────────────
MCA=$(oc get managedclusteraddon -n "$CLUSTER" "$ADDON" -o json 2>/dev/null) \
  || { echo "   ❌ ManagedClusterAddOn $CLUSTER/$ADDON not found"; result UNKNOWN; finish 1; }
INSTALL_NS=$(jq -r '.status.namespace // .spec.installNamespace // "open-cluster-management-agent-addon"' <<<"$MCA")
SECRET="${ADDON}-hub-kubeconfig"
ROT_STATUS=$(jq -r '[.status.conditions[]? | select(.type=="ClusterCertificateRotated")][0].status // "absent"' <<<"$MCA")
ROT_MSG=$(jq -r '[.status.conditions[]? | select(.type=="ClusterCertificateRotated")][0].message // ""' <<<"$MCA")
SUBJECT=$(jq -r '[.status.registrations[]? | (.kubeClient.subject.user // .subject.user // empty)][0] // "?"' <<<"$MCA")
SECRET_OK=false; oc get secret -n "$INSTALL_NS" "$SECRET" -o name >/dev/null 2>&1 && SECRET_OK=true
CSR_COUNT=$(oc get csr -l "$SEL" -o json 2>/dev/null | jq '.items | length')
CSR_COUNT=${CSR_COUNT:-0}
# Agent deployments that mount the hub-kubeconfig Secret, and whether their rollout is complete
DEPLOYS=$(oc get deploy -n "$INSTALL_NS" -o json 2>/dev/null | jq -r --arg s "$SECRET" '
  .items[] | select([.spec.template.spec.volumes[]?.secret.secretName] | index($s))
  | "\(.metadata.name) \(.status.updatedReplicas // 0) \(.status.readyReplicas // 0) \(.spec.replicas // 1)"')

echo "   ℹ️  install namespace: $INSTALL_NS · agent subject: ${SUBJECT##*:agent:} · CSRs for this addon: $CSR_COUNT (cap $CSR_CAP)"
$SECRET_OK && echo "   ✅ Secret $SECRET present" || echo "   ❌ Secret $SECRET missing"
echo "   ℹ️  ClusterCertificateRotated=$ROT_STATUS${ROT_MSG:+ — $ROT_MSG}"
ROLLOUT_OK=true
while read -r d upd rdy want; do
  [[ -z "$d" ]] && continue
  if [[ "$upd" -ge "$want" && "$rdy" -ge "$want" ]]; then echo "   ✅ Deployment $d rolled out ($rdy/$want ready)"
  else echo "   ⏳ Deployment $d not rolled out (updated $upd, ready $rdy of $want)"; ROLLOUT_OK=false; fi
done <<<"$DEPLOYS"

# ── classify ──────────────────────────────────────────────────────────
if $SECRET_OK && [[ "$ROT_STATUS" == True ]]; then
  echo "✅ Healthy — no CSR deadlock."
  # Healthy: never delete. Warn when a few more manager restarts (1 CSR each, more during an upgrade) would trip the cap.
  [[ "$CSR_COUNT" -ge $((CSR_CAP - 3)) ]] && echo "   ⚠️  $CSR_COUNT CSRs, close to the cap of $CSR_CAP. Optional pre-emptive clear (user-approved): oc delete csr -l $SEL"
  $ROLLOUT_OK || echo "   ⚠️  Rollout still in progress; re-check in a minute."
  result CONVERGED; finish 0
fi

CAP_HIT=false
[[ "$CSR_COUNT" -ge "$CSR_CAP" || "$ROT_MSG" == *"too many csr"* ]] && CAP_HIT=true
if ! $CAP_HIT; then
  echo "❌ Unhealthy, but not the CSR-cap deadlock (CSRs $CSR_COUNT < cap $CSR_CAP, no 'too many csr' condition)."
  echo "   Inspect: oc logs -n open-cluster-management-agent deploy/klusterlet-agent --since=30m | grep $ADDON"
  result UNKNOWN; finish 1
fi

# Guard: two hub-side managers during an upgrade rollout keep flipping the agent subject; deleting CSRs
# then only refills the cap. Wait until exactly one manager runs.
MGRS=$(oc get pods -n "$MGR_NS" -o json 2>/dev/null | jq --arg p "${ADDON}-manager-" \
  '[.items[] | select(.metadata.name | startswith($p)) | select(.status.phase=="Running")] | length')
MGRS=${MGRS:-0}
if [[ "$MGRS" -gt 1 ]]; then
  echo "   ⏳ $MGRS ${ADDON}-manager pods running in $MGR_NS (upgrade rollout in progress) — wait until one remains, then re-run."
  result PENDING; finish 1
fi
echo "   ⏳ CSR-cap deadlock: fix = delete the $CSR_COUNT CSRs labelled $SEL"

if $CHECK; then result PENDING; finish 0; fi

# ── fix ───────────────────────────────────────────────────────────────
echo "=== Fix ==="
oc delete csr -l "$SEL" 2>&1 | sed 's/^/   /'
echo "   ℹ️  waiting ≤ ${WAIT_SECS}s for a new CSR, the Secret and the agent rollout"
deadline=$(( $(date +%s) + WAIT_SECS ))
while :; do
  s=false; oc get secret -n "$INSTALL_NS" "$SECRET" -o name >/dev/null 2>&1 && s=true
  rot=$(oc get managedclusteraddon -n "$CLUSTER" "$ADDON" -o json 2>/dev/null \
        | jq -r '[.status.conditions[]? | select(.type=="ClusterCertificateRotated")][0].status // "absent"')
  pend=$(oc get deploy -n "$INSTALL_NS" -o json 2>/dev/null | jq --arg s "$SECRET" '
    [.items[] | select([.spec.template.spec.volumes[]?.secret.secretName] | index($s))
     | select((.status.updatedReplicas // 0) < (.spec.replicas // 1) or (.status.readyReplicas // 0) < (.spec.replicas // 1))] | length')
  if $s && [[ "$rot" == True && "${pend:-1}" == 0 ]]; then break; fi
  if (( $(date +%s) >= deadline )); then
    echo "   ❌ Not converged after ${WAIT_SECS}s (secret=$s, ClusterCertificateRotated=$rot, deployments pending=${pend:-?})"
    echo "   Inspect: oc logs -n open-cluster-management-agent deploy/klusterlet-agent --since=10m | grep $ADDON"
    finish 1
  fi
  sleep 10
done
NEW=$(oc get csr -l "$SEL" --no-headers 2>/dev/null | wc -l)
echo "   ✅ Secret $SECRET present · ClusterCertificateRotated=True · agent rollout complete · CSRs now: $NEW"
echo "✅ Done."
finish 0
