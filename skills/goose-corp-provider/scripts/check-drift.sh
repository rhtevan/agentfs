#!/usr/bin/env bash
# check-drift.sh — Compare the stored custom_corp.json model list with the live
# Corp catalog (read-only). The provider JSON is a snapshot taken by setup.sh;
# models get retired and added over time, so the snapshot drifts.
# Usage: bash check-drift.sh [--provider-file PATH]
# Env:   GOOSE_CONFIG_DIR (default ~/.config/goose)
# Exit:  0 = in sync, 1 = drift or endpoint unreachable, 2 = usage error
# Names are compared with . == - (the endpoint returns dotted/dashed aliases
# at random per call).
set -euo pipefail

# shellcheck source=/dev/null
source ~/.agents/scripts/trace-lib.sh 2>/dev/null || true
trace_init "goose-corp-provider" "check-drift" 2>/dev/null || true

CONFIG_DIR="${GOOSE_CONFIG_DIR:-$HOME/.config/goose}"
PROVIDER_FILE="$CONFIG_DIR/custom_providers/custom_corp.json"
CONFIG_FILE="$CONFIG_DIR/config.yaml"
ENDPOINT="https://models.corp.redhat.com/oai/v1/models"
CHAT_FILTER='embed|rerank|guardian|parse|diffusion'   # same filter as setup.sh

while [[ $# -gt 0 ]]; do
  case "$1" in
    --provider-file) PROVIDER_FILE="${2:?--provider-file needs a path}"; shift 2 ;;
    *) echo "Usage: check-drift.sh [--provider-file PATH]" >&2; exit 2 ;;
  esac
done

if [[ ! -f "$PROVIDER_FILE" ]]; then
  echo "❌ $PROVIDER_FILE not found — run setup.sh"
  trace_end 1 2>/dev/null || true
  exit 1
fi

norm() { sed 's/\./-/g' | sort -u; }

RESPONSE=$(curl -s --connect-timeout 10 "$ENDPOINT" 2>/dev/null || true)
LIVE=$(echo "$RESPONSE" | jq -r --arg f "$CHAT_FILTER" \
  '.data[]?.id | select(test($f; "i") | not)' 2>/dev/null | norm || true)
if [[ -z "$LIVE" ]]; then
  echo "❌ Corp endpoint unreachable or returned no chat models (VPN?) — drift unknown"
  trace_end 1 2>/dev/null || true
  exit 1
fi
STORED=$(jq -r '.models[].name' "$PROVIDER_FILE" | norm)

GONE=$(comm -23 <(echo "$STORED") <(echo "$LIVE"))
NEW=$(comm -13 <(echo "$STORED") <(echo "$LIVE"))

# Default model from config.yaml providers.custom_corp.model (if present)
DEFAULT=""
if [[ -f "$CONFIG_FILE" ]]; then
  DEFAULT=$(awk '/^  custom_corp:/{f=1;next} f&&/^  [^ ]/{f=0} f&&/^    model:/{print $2; exit}' \
    "$CONFIG_FILE" | tr -d '"'"'" || true)
fi

RC=0
if [[ -n "$DEFAULT" ]]; then
  if echo "$LIVE" | grep -qx -- "$(echo "$DEFAULT" | norm)"; then
    echo "✅ Default model '$DEFAULT' is live"
  else
    echo "❌ Default model '$DEFAULT' is NOT on the Corp endpoint — pick a live model (goose configure)"
    RC=1
  fi
fi

if [[ -z "$GONE" && -z "$NEW" ]]; then
  echo "✅ custom_corp.json in sync with live catalog ($(echo "$LIVE" | wc -l) chat models)"
else
  RC=1
  echo "⚠️  custom_corp.json has drifted from the live catalog"
  [[ -n "$GONE" ]] && echo "   Retired (in JSON, not live):" && echo "$GONE" | sed 's/^/     - /'
  [[ -n "$NEW"  ]] && echo "   New (live, not in JSON):"     && echo "$NEW"  | sed 's/^/     + /'
  echo "   Fix: bash ~/.agents/skills/goose-corp-provider/scripts/setup.sh --model ${DEFAULT:-MODEL_ID} --dry-run"
  echo "        then apply without --dry-run (backs up the JSON), restart goose"
fi

trace_end "$RC" 2>/dev/null || true
exit "$RC"
