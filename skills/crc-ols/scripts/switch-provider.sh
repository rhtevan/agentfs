#!/usr/bin/env bash
# switch-provider.sh — Switch the active OLS provider and model
# Usage: bash switch-provider.sh PROVIDER MODEL [--context CONTEXT]
# The target provider and model must already be configured in OLSConfig.
# Exit: 0 = success, 1 = failure (incl. not Ready / rollout not finished within the timeout), 2 = usage error
# Env:  SWITCH_TIMEOUT=<seconds> (default 240) for reconcile + app-server rollout
set -euo pipefail

# Trace instrumentation
# shellcheck source=~/.agents/scripts/trace-lib.sh
source "${HOME}/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-ols" "3.10.1" 2>/dev/null || true

PROVIDER=""
MODEL=""
OC_CONTEXT_ARG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --context) OC_CONTEXT_ARG="--context $2"; shift 2 ;;
    *)
      if [[ -z "$PROVIDER" ]]; then
        PROVIDER="$1"
      elif [[ -z "$MODEL" ]]; then
        MODEL="$1"
      fi
      shift ;;
  esac
done

if [[ -z "$PROVIDER" || -z "$MODEL" ]]; then
  echo "Usage: switch-provider.sh PROVIDER MODEL [--context CONTEXT]" >&2
  echo "" >&2
  echo "Available providers and models:" >&2
  # shellcheck disable=SC2086
  oc ${OC_CONTEXT_ARG} get olsconfig cluster \
    -o jsonpath='{range .spec.llm.providers[*]}{"  "}{.name}{": "}{range .models[*]}{.name}{", "}{end}{"\n"}{end}' 2>/dev/null >&2 || true
  exit 2
fi

OC_CONTEXT="${OC_CONTEXT_ARG:-$([ -n "${CRC_OC_CONTEXT:-}" ] && echo "--context $CRC_OC_CONTEXT" || echo "")}"

# Verify provider exists
# shellcheck disable=SC2086
PROVIDERS=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.spec.llm.providers[*].name}')
if ! echo "$PROVIDERS" | tr ' ' '\n' | grep -qx "$PROVIDER"; then
  echo "❌ Provider '$PROVIDER' not found in OLSConfig." >&2
  echo "   Available: $PROVIDERS" >&2
  exit 1
fi

# Verify model exists under the target provider
# shellcheck disable=SC2086
PROVIDER_MODELS=$(oc ${OC_CONTEXT} get olsconfig cluster \
  -o jsonpath="{range .spec.llm.providers[?(@.name=='$PROVIDER')].models[*]}{.name}{'\n'}{end}")
if ! echo "$PROVIDER_MODELS" | grep -qx "$MODEL"; then
  echo "❌ Model '$MODEL' not found under provider '$PROVIDER'." >&2
  echo "   Available models for $PROVIDER:" >&2
  echo "$PROVIDER_MODELS" | sed 's/^/     /' >&2
  exit 1
fi

# Get current defaults
# shellcheck disable=SC2086
CURRENT_PROVIDER=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.spec.ols.defaultProvider}')
# shellcheck disable=SC2086
CURRENT_MODEL=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.spec.ols.defaultModel}')

if [[ "$CURRENT_PROVIDER" == "$PROVIDER" && "$CURRENT_MODEL" == "$MODEL" ]]; then
  echo "⏭️  Already active: provider=$PROVIDER model=$MODEL"
  exit 0
fi

NS=openshift-lightspeed
DEPLOY=lightspeed-app-server
TIMEOUT="${SWITCH_TIMEOUT:-240}"
# shellcheck disable=SC2086
DEPLOY_GEN_BEFORE=$(oc ${OC_CONTEXT} -n "$NS" get deploy "$DEPLOY" -o jsonpath='{.metadata.generation}' 2>/dev/null || echo "")

echo "Switching OLS default:"
echo "  From: provider=$CURRENT_PROVIDER model=$CURRENT_MODEL"
echo "  To:   provider=$PROVIDER model=$MODEL"

# Patch
# shellcheck disable=SC2086
oc ${OC_CONTEXT} patch olsconfig cluster --type=merge -p "{
  \"spec\": {
    \"ols\": {
      \"defaultProvider\": \"$PROVIDER\",
      \"defaultModel\": \"$MODEL\"
    }
  }
}" || { echo "❌ Patch failed"; exit 1; }

# Wait until the operator has observed the new OLSConfig generation and reports Ready.
# The status is usually already "Ready" before the patch, so a plain Ready check proves nothing.
# shellcheck disable=SC2086
WANT_GEN=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.metadata.generation}')
echo "Waiting for OLS to reconcile generation $WANT_GEN (timeout ${TIMEOUT}s)..."
START=$SECONDS; RECONCILED=""
while (( SECONDS - START < TIMEOUT )); do
  # shellcheck disable=SC2086
  J=$(oc ${OC_CONTEXT} get olsconfig cluster -o json 2>/dev/null || echo '{}')
  if jq -e --argjson g "$WANT_GEN" '
      ([.status.conditions[]? | select(.type=="ApiReady")] | first) as $a
      | $a != null and ($a.observedGeneration // 0) >= $g and $a.status == "True"
      and .status.overallStatus == "Ready"' <<<"$J" >/dev/null; then
    RECONCILED=1; break
  fi
  sleep 5
done
[[ -n "$RECONCILED" ]] && echo "  ✅ OLSConfig generation $WANT_GEN reconciled (ApiReady=True)" \
                       || echo "  ❌ OLSConfig generation $WANT_GEN not reconciled within ${TIMEOUT}s"

# Wait for the app-server rollout if the operator changed the Deployment (e.g. force-reload annotation).
ROLLED="n/a"
# shellcheck disable=SC2086
DEPLOY_GEN_AFTER=$(oc ${OC_CONTEXT} -n "$NS" get deploy "$DEPLOY" -o jsonpath='{.metadata.generation}' 2>/dev/null || echo "")
if [[ -n "$DEPLOY_GEN_BEFORE" && "$DEPLOY_GEN_AFTER" != "$DEPLOY_GEN_BEFORE" ]]; then
  LEFT=$(( TIMEOUT - (SECONDS - START) )); (( LEFT < 30 )) && LEFT=30
  echo "  ⏳ $DEPLOY changed (generation $DEPLOY_GEN_BEFORE → $DEPLOY_GEN_AFTER); waiting for rollout (${LEFT}s)"
  # shellcheck disable=SC2086
  if oc ${OC_CONTEXT} -n "$NS" rollout status deploy/"$DEPLOY" --timeout="${LEFT}s" >/dev/null 2>&1; then
    ROLLED="yes"; echo "  ✅ $DEPLOY rolled out"
  else
    ROLLED="no"; echo "  ❌ $DEPLOY rollout not finished"
  fi
else
  echo "  ℹ️  $DEPLOY unchanged (generation ${DEPLOY_GEN_AFTER:-?}); no rollout needed"
fi
# Verify
# shellcheck disable=SC2086
NEW_PROVIDER=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.spec.ols.defaultProvider}')
# shellcheck disable=SC2086
NEW_MODEL=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.spec.ols.defaultModel}')
# shellcheck disable=SC2086
FINAL_STATUS=$(oc ${OC_CONTEXT} get olsconfig cluster -o jsonpath='{.status.overallStatus}' 2>/dev/null || echo "Unknown")

echo ""
echo "=== Result ==="
echo "Provider: $NEW_PROVIDER"
echo "Model:    $NEW_MODEL"
echo "Status:   $FINAL_STATUS"

echo "Rollout:  $ROLLED"

if [[ "$NEW_PROVIDER" == "$PROVIDER" && "$NEW_MODEL" == "$MODEL" && "$FINAL_STATUS" == "Ready" \
      && -n "$RECONCILED" && "$ROLLED" != "no" ]]; then
  echo "✅ Switch complete"
  trace_step 1 "switch" 0 "provider=$PROVIDER model=$MODEL rollout=$ROLLED" 2>/dev/null || true
  trace_end 2>/dev/null || true
  exit 0
else
  echo "❌ Switch applied to the spec, but OLS is not confirmed serving it (status=$FINAL_STATUS, reconciled=${RECONCILED:-no}, rollout=$ROLLED)."
  echo "   Check: oc -n $NS get pods; oc get olsconfig cluster -o yaml. Re-run this script to re-check."
  trace_step 1 "switch" 1 "status=$FINAL_STATUS reconciled=${RECONCILED:-no} rollout=$ROLLED" 2>/dev/null || true
  trace_end 2>/dev/null || true
  exit 1
fi
