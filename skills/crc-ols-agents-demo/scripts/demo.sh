#!/usr/bin/env bash
# demo.sh — stage runner for the OpenShift Lightspeed agentic demo on CRC.
#
# The demo logic lives only in the public gist; this wrapper fetches the LATEST
# gist revision on every call (cache = fallback when GitHub is unreachable),
# maps a stage to the gist scripts, and adds waits + run selection.
# DEMO_SRC=<dir> replaces the fetch with a local directory (validation before publishing).
set -uo pipefail
# shellcheck source=/dev/null
source "$HOME/.agents/scripts/trace-lib.sh" 2>/dev/null || true
trace_init "crc-ols-agents-demo" "1.2.0" 2>/dev/null || true

GIST_ID=b17ecee75057f6bce03daf3fc78e5d3f
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/crc-ols-agents-demo"
export CTX="${CTX:-crc-admin}"
NS=openshift-lightspeed
oc_(){ oc --context "$CTX" "$@"; }

usage(){
  cat <<'EOF'
usage: demo.sh <stage> [args] [--dry-run]
  prep                      steps 00-04 (agents, provider, RBAC, approval policy, alerts adapter)
  trigger                   step 05 (broken workload + alert), waits for the alert-created run
  review   [RUN]            waits for Analyzed=True, lists options + verification checks
  approve  N [RUN]          approve option N (Execution), waits for the run to finish
  revise   "TEXT" [RUN]     set spec.revisionFeedback -> re-analysis
  deny     [RUN]            deny Execution (needs CONFIRM=yes)
  status   [RUN]            read-only run status
  reset                     step 98 (lists; CONFIRM=yes deletes)
  teardown                  step 99 (lists; CONFIRM=yes deletes)
  walk                      presenter guide: resets a finished earlier run / leftovers (prep stays),
                            then prints the guide + talking points + next signal (--dry-run: lists only)
  continue                  run the one safe next step for the current state, then print the next card
                            (never approve/revise/deny/reset/teardown; stops at the end of a run)
EOF
  exit 2
}

STAGE="${1:-}"; [[ -n "$STAGE" ]] || usage; shift
DRY=""; ARGS=()
for a in "$@"; do if [[ "$a" == "--dry-run" ]]; then DRY=1; else ARGS+=("$a"); fi; done

fail(){ echo "❌ $*"; trace_step 99 "fail" 1 "$*" 2>/dev/null || true; trace_end 2>/dev/null || true; exit 1; }
finish(){ trace_end 2>/dev/null || true; exit "${1:-0}"; }

# ---------------------------------------------------------------- fetch (always latest)
fetch(){
  if [[ -n "${DEMO_SRC:-}" ]]; then
    [[ -f "$DEMO_SRC/07-approve-execution.sh" ]] || fail "DEMO_SRC=$DEMO_SRC does not contain the demo files"
    SRC="$DEMO_SRC"; echo "ℹ️  source: local directory $SRC (DEMO_SRC)"; return
  fi
  local meta rev when tmp ok=1
  # gh (authenticated, 5000 req/h) first; anonymous API (60 req/h) as fallback.
  meta=$(gh api "gists/$GIST_ID" 2>/dev/null) || meta=$(curl -sSf --max-time 20 "https://api.github.com/gists/$GIST_ID" 2>/dev/null) || ok=0
  if [[ $ok -eq 1 ]]; then
    rev=$(jq -r '.history[0].version' <<<"$meta"); when=$(jq -r '.history[0].committed_at' <<<"$meta")
    if [[ ! -d "$CACHE/$rev" ]]; then
      tmp=$(mktemp -d "$CACHE.tmp.XXXX" 2>/dev/null || { mkdir -p "$(dirname "$CACHE")"; mktemp -d "$CACHE.tmp.XXXX"; })
      while read -r f u; do
        curl -sSf --max-time 30 -o "$tmp/$f" "$u" || { rm -rf "$tmp"; ok=0; break; }
      done < <(jq -r '.files[] | "\(.filename) \(.raw_url)"' <<<"$meta")
      if [[ $ok -eq 1 ]]; then mkdir -p "$CACHE"; chmod +x "$tmp"/*.sh; mv "$tmp" "$CACHE/$rev"; fi
    fi
  fi
  if [[ $ok -eq 1 ]]; then
    ln -sfn "$rev" "$CACHE/latest"; SRC="$CACHE/$rev"
    echo "ℹ️  source: gist revision ${rev:0:8} ($when)"
  elif [[ -e "$CACHE/latest" ]]; then
    SRC=$(readlink -f "$CACHE/latest")
    echo "⚠️  GitHub unreachable — using cached gist revision $(basename "$SRC" | cut -c1-8)"
  else
    fail "cannot fetch gist $GIST_ID and no cached copy exists"
  fi
}

# ---------------------------------------------------------------- run helpers
latest_run(){
  oc_ -n "$NS" get agenticrun -o json 2>/dev/null | jq -r '[.items[]
    | select(.metadata.labels["agentic.openshift.io/source"] != "cluster-version-operator")
    | select((.metadata.labels["agentic.openshift.io/source"]=="alertmanager")
          or (.metadata.labels["demo"]=="ols-agents")
          or (.metadata.name|startswith("web-server-imagepull-")))]
    | sort_by(.metadata.creationTimestamp) | last | .metadata.name // ""'
}
resolve_run(){  # resolve_run <explicit-or-empty>
  RUN="${1:-}"; [[ -n "$RUN" ]] || RUN=$(latest_run)
  [[ -n "$RUN" ]] || fail "no demo AgenticRun found — run the trigger stage first"
  local src; src=$(oc_ -n "$NS" get agenticrun "$RUN" -o jsonpath='{.metadata.labels.agentic\.openshift\.io/source}' 2>/dev/null) \
    || fail "agenticrun/$RUN not found in $NS"
  if [[ "$src" == "cluster-version-operator" || "$RUN" == ota-* ]]; then
    echo "❌ $RUN is a cluster-version-operator run — not a demo run (CVO update advisory, analysis only) — this skill never acts on it"; finish 2
  fi
  echo "ℹ️  run: $RUN"
}
run_json(){ oc_ -n "$NS" get agenticrun "$RUN" -o json 2>/dev/null; }
conds(){ jq -r '[.status.conditions[]? | "\(.type)=\(.status)/\(.reason)"] | join(" ")' <<<"$1"; }
wait_until(){  # wait_until <timeout-s> <jq-predicate on run json> <label>
  local t="$1" pred="$2" label="$3" start=$SECONDS last="" j c
  echo "⏳ waiting up to ${t}s for: $label"
  while (( SECONDS - start < t )); do
    j=$(run_json) || { sleep 5; continue; }
    c=$(conds "$j"); [[ "$c" != "$last" ]] && { echo "   [$((SECONDS-start))s] ${c:-no conditions yet}"; last="$c"; }
    jq -e "$pred" <<<"$j" >/dev/null 2>&1 && return 0
    sleep 10
  done
  return 1
}
console_link(){ echo "🖥️  console: $(oc_ whoami --show-console 2>/dev/null)/lightspeed/runs/$NS/$RUN"; }

ydiff(){  # ydiff <file> -> prints state, sets PENDING/ERR
  local rc=0; oc_ diff -f "$1" >/dev/null 2>&1 || rc=$?
  case $rc in 0) echo "  unchanged     $(basename "$1")" ;; 1) echo "  WOULD APPLY   $(basename "$1")"; PENDING=1 ;;
    *) echo "  ❌ oc diff failed for $(basename "$1") (rc=$rc)"; ERR=1 ;; esac
}
need_dry(){  # need_dry <script> -- refuse to run a fetched script with --dry-run unless it implements it
  grep -q 'DRY_RUN_RESULT' "$SRC/$1" 2>/dev/null \
    || { echo "❌ $1 in this source has no --dry-run support — running it would apply for real"; echo "DRY_RUN_RESULT=UNKNOWN"; finish 1; }
}
need_confirm(){  # need_confirm <script> -- destructive scripts must gate on CONFIRM=yes themselves
  grep -q 'CONFIRM' "$SRC/$1" 2>/dev/null \
    || fail "$1 in this source has no CONFIRM=yes gate — refusing to run it"
}
signal_of(){ grep -o 'DRY_RUN_RESULT=[A-Z]*' <<<"$1" | tail -1 | cut -d= -f2; }
dry_result(){  # dry_result -> prints aggregate signal, exits
  echo
  if [[ ${ERR:-0} -ne 0 ]]; then echo "DRY_RUN_RESULT=UNKNOWN"; finish 1; fi
  [[ ${PENDING:-0} -eq 1 ]] && echo "DRY_RUN_RESULT=PENDING" || echo "DRY_RUN_RESULT=CONVERGED"
  finish 0
}

# ---------------------------------------------------------------- walk / continue (presenter guide)
# detect() reads where the demo is from cluster state only (oc get). walk marks a
# (re)start: a finished earlier run or leftovers are reset first (step 98 with
# CONFIRM=yes; prep stays) — [OVERRIDE] 2026-12-03, the presenter's standing yes —
# then it prints the "start" guide + the card for the new state. A run still in
# progress is never reset. continue runs the ONE safe next step (prep, trigger,
# review, or a read-only wait) and never deletes anything; at the end of a run it stops.
TALK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/references/talk-track.md"
card_of(){ awk -v s="## $1" '$0==s{f=1;next} f&&/^## /{exit} f' "$TALK" | sed -e '/^[[:space:]]*$/d'; }
detect(){  # sets STATE WHY RUN LEFTOVERS TOKENS
  [[ -f "$TALK" ]] || fail "talk track not found: $TALK"
  oc_ whoami >/dev/null 2>&1 || fail "cluster not reachable with context $CTX — cannot tell the demo state"
  local missing=() workload="" j ap
  LEFTOVERS=(); TOKENS=""
  oc_ get llmprovider vertex-anthropic -o name >/dev/null 2>&1 || missing+=("llmprovider/vertex-anthropic")
  oc_ get agent default -o name >/dev/null 2>&1                || missing+=("agent/default")
  oc_ get approvalpolicy cluster -o name >/dev/null 2>&1       || missing+=("approvalpolicy/cluster")
  oc_ -n "$NS" get deploy lightspeed-agentic-alerts-adapter -o name >/dev/null 2>&1 || missing+=("alerts-adapter")
  oc_ -n web-app get deploy web-server -o name >/dev/null 2>&1 && workload=1
  RUN=$(latest_run)
  if (( ${#missing[@]} )); then
    STATE=prep; WHY="missing: ${missing[*]}"
    [[ -n "$RUN" ]] && LEFTOVERS+=("agenticrun/$RUN")
    [[ -n "$workload" ]] && LEFTOVERS+=("deploy/web-server")
    (( ${#LEFTOVERS[@]} )) && STATE=leftovers
  elif [[ -z "$RUN" ]]; then
    if [[ -n "$workload" ]]; then STATE=waiting; WHY="incident workload present, no demo run yet"
    else STATE=ready; WHY="prepared, no incident"; fi
  else
    j=$(run_json) || fail "agenticrun/$RUN disappeared while reading it — run walk again"
    ap=$(oc_ -n "$NS" get agenticrunapproval "$RUN" -o json 2>/dev/null \
         | jq -r '[.spec.stages[]? | select(.type=="Execution") | (.decision // "Approved")] | first // ""')
    STATE=$(jq -r --arg ex "$ap" '
      def c(t): ([.status.conditions[]? | select(.type==t)] | first);
      (.metadata.generation) as $g | c("Analyzed") as $a
      | if   c("Denied").status == "True"    then "denied"
        elif c("Escalated").status == "True" then "escalated"
        elif .status.terminalTime != null then
             (if c("Verified").status == "True" and c("Executed").status == "True" then "completed" else "failed" end)
        elif $ex == "Denied"   then "denied"
        elif $ex == "Approved" then "executing"
        elif $a != null and (($a.observedGeneration // $g) >= $g) and $a.status == "False" then "failed"
        elif $a != null and (($a.observedGeneration // $g) >= $g) and $a.status == "True"  then "decision"
        elif $g > 1 then "reanalysing"
        else "analysing" end' <<<"$j")
    WHY="generation $(jq -r .metadata.generation <<<"$j"), execution decision: ${ap:-none}; $(conds "$j")"
    TOKENS=$(jq -r '(.status.tokenUsage // empty) | "in=\(.inputTokens // 0) out=\(.outputTokens // 0)"' <<<"$j")
  fi
}
show_state(){  # show_state <label> — state line, card, console link, WALK_STATE
  echo "🧭 $1: $STATE — $WHY"
  [[ -n "${RUN:-}" ]] && echo "   run: $RUN"
  case "$STATE" in completed|denied|escalated|failed) [[ -n "$TOKENS" ]] && echo "   tokens: $TOKENS" ;; esac
  (( ${#LEFTOVERS[@]} )) && echo "   ⚠️  leftovers from an earlier run: ${LEFTOVERS[*]}"
  echo
  local card; card=$(card_of "$STATE")
  [[ -n "$card" ]] || fail "no card for state '$STATE' in $TALK"
  echo "$card"
  [[ -n "${RUN:-}" ]] && { echo; console_link; }
  echo; echo "WALK_STATE=$STATE"
}
walk(){
  detect
  case "$STATE" in
    completed|denied|escalated|failed|leftovers)
      local old="$STATE${RUN:+ run $RUN}${TOKENS:+, tokens $TOKENS}"
      if [[ -n "$DRY" ]]; then
        echo "🧹 walk: earlier demo run found ($old) — walk would reset it (prep stays)"
        self reset --dry-run; finish $?
      fi
      echo "🧹 walk: earlier demo run found ($old) — resetting (prep stays)"
      CONFIRM=yes self reset || fail "reset failed — see above; run walk again or \`hey teardown agentic ols\`"
      trace_step 2 "walk_reset" 0 "$old" 2>/dev/null || true
      echo; detect ;;
  esac
  local intro; intro=$(card_of start); [[ -n "$intro" ]] && { echo "$intro"; echo; }
  show_state walk
  [[ -n "$DRY" ]] && echo "DRY_RUN_RESULT=CONVERGED"
  return 0
}
next_action(){  # the one safe step for $STATE, or none
  case "$STATE" in
    prep)    echo prep ;;
    ready)   echo trigger ;;
    waiting) echo wait-run ;;
    analysing|reanalysing|decision) echo review ;;
    executing) echo wait-end ;;
    *)       echo none ;;
  esac
}
self(){ bash "${BASH_SOURCE[0]}" "$@"; }
cont(){
  detect
  local act rc=0 t start; act=$(next_action)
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
      prep|trigger) self "$act" --dry-run; finish $? ;;
      review)   echo "   read-only: wait for the current analysis, list every option + check — changes nothing" ;;
      wait-run) echo "   read-only: wait up to ${TRIGGER_TIMEOUT:-600}s for the alert-created run (no re-trigger) — changes nothing" ;;
      wait-end) echo "   read-only: wait up to ${APPROVE_TIMEOUT:-900}s for run $RUN to end — changes nothing" ;;
    esac
    echo; echo "DRY_RUN_RESULT=PENDING"; finish 0
  fi
  case "$act" in
    prep|trigger|review) self "$act"; rc=$? ;;
    wait-run)
      t="${TRIGGER_TIMEOUT:-600}"; start=$SECONDS
      echo "⏳ waiting up to ${t}s for the alert-created run"
      while (( SECONDS - start < t )); do [[ -n "$(latest_run)" ]] && break; sleep 10; done
      [[ -n "$(latest_run)" ]] && echo "✅ run appeared after $((SECONDS-start))s" \
        || echo "⚠️  no run after ${t}s — alert not firing yet, or adapter postRunDelay (see Troubleshooting)" ;;
    wait-end)
      wait_until "${APPROVE_TIMEOUT:-900}" '.status.terminalTime != null
          or any(.status.conditions[]?; (.type=="Denied" or .type=="Escalated") and .status=="True")' "run $RUN ends" \
        || echo "⚠️  run not finished after ${APPROVE_TIMEOUT:-900}s — continue again to keep waiting" ;;
  esac
  trace_step 2 "continue_$act" "$rc" "state=$STATE" 2>/dev/null || true
  echo; [[ $rc -eq 0 ]] || echo "❌ continue: $act failed (exit $rc) — nothing else was run"
  echo "────────────────────────────────────────"
  detect; show_state continue
  finish "$rc"
}

# ---------------------------------------------------------------- stages
case "$STAGE" in
  walk)     walk; trace_step 1 "walk" 0 "" 2>/dev/null || true; finish 0 ;;
  continue) cont ;;
esac
fetch
trace_step 1 "fetch" 0 "src=$SRC" 2>/dev/null || true

case "$STAGE" in
prep)
  out=$("$SRC/00-prereq-check.sh" 2>&1); rc=$?; echo "$out"
  [[ $rc -eq 0 ]] || fail "prerequisite check failed (PREREQ_RESULT=FAIL) — fix the ❌ items above"
  trace_step 2 "prereq" 0 "" 2>/dev/null || true
  if [[ -n "$DRY" ]]; then
    PENDING=0; ERR=0
    for s in 01-agent-provider.sh 04-alerts-adapter.sh; do
      need_dry "$s"; echo "== $s --dry-run"; out=$("$SRC/$s" --dry-run 2>&1); rc=$?; echo "$out"
      case "$(signal_of "$out")" in PENDING) PENDING=1 ;; CONVERGED) ;; *) ERR=1 ;; esac
      [[ $rc -eq 0 ]] || ERR=1
    done
    echo "== 02/03 (oc diff)"; ydiff "$SRC/02-rbac.yaml"; ydiff "$SRC/03-approval-policy.yaml"
    dry_result
  fi
  "$SRC/01-agent-provider.sh" || fail "step 01 failed"
  oc_ apply -f "$SRC/02-rbac.yaml" || fail "step 02 failed"
  oc_ apply -f "$SRC/03-approval-policy.yaml" || fail "step 03 failed"
  "$SRC/04-alerts-adapter.sh" || fail "step 04 failed"
  trace_step 3 "apply_01_04" 0 "" 2>/dev/null || true
  echo "⏳ waiting for the alerts adapter Deployment (created by the operator)"
  for _ in $(seq 1 24); do oc_ -n "$NS" get deploy lightspeed-agentic-alerts-adapter >/dev/null 2>&1 && break; sleep 5; done
  oc_ -n "$NS" rollout status deploy/lightspeed-agentic-alerts-adapter --timeout=180s || fail "alerts adapter not ready after 180s"
  oc_ get agent -o custom-columns=AGENT:.metadata.name,MODEL:.spec.model --no-headers | sed 's/^/  agent: /'
  echo "PREP_RESULT=OK"
  ;;

trigger)
  if [[ -n "$DRY" ]]; then
    PENDING=0; ERR=0
    if oc_ get namespace web-app >/dev/null 2>&1; then
      ydiff "$SRC/05-trigger.yaml"
    elif oc_ apply --dry-run=client -f "$SRC/05-trigger.yaml" >/dev/null 2>&1; then
      # oc diff cannot diff namespaced objects before their namespace exists
      echo "  WOULD CREATE  05-trigger.yaml (namespace/web-app absent; client-side validation passed)"; PENDING=1
    else
      echo "  ❌ client-side validation failed for 05-trigger.yaml"; ERR=1
    fi
    dry_result
  fi
  before=$(oc_ -n "$NS" get agenticrun -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)
  oc_ apply -f "$SRC/05-trigger.yaml" || fail "step 05 failed"
  trace_step 2 "apply_05" 0 "" 2>/dev/null || true
  t="${TRIGGER_TIMEOUT:-600}"; start=$SECONDS
  echo "⏳ waiting up to ${t}s for the alert (for: 1m) and the adapter to create an AgenticRun"
  while (( SECONDS - start < t )); do
    RUN=$(latest_run)
    if [[ -n "$RUN" && " $before " != *" $RUN "* ]]; then
      echo "✅ AgenticRun created after $((SECONDS-start))s"; echo "RUN=$RUN"; console_link
      trace_step 3 "run_created" 0 "run=$RUN" 2>/dev/null || true; finish 0
    fi
    sleep 10
  done
  fail "no new AgenticRun after ${t}s — check the alert with the status stage and the adapter logs"
  ;;

review)
  resolve_run "${ARGS[0]:-}"
  wait_until "${REVIEW_TIMEOUT:-600}" '
    (.metadata.generation) as $g
    | ([.status.conditions[]? | select(.type=="Analyzed")] | first) as $a
    | ($a != null) and ($a.status != "Unknown") and (($a.observedGeneration // $g) == $g)
      or (.status.terminalTime != null)' "analysis finished (current revision)" \
    || fail "analysis not finished after ${REVIEW_TIMEOUT:-600}s — check with the status stage"
  j=$(run_json)
  if [[ $(jq -r '[.status.conditions[]? | select(.type=="Analyzed")][0].status' <<<"$j") != "True" ]]; then
    echo; "$SRC/08-verify.sh" "$RUN"; fail "analysis did not succeed — see the conditions above"
  fi
  trace_step 2 "analyzed" 0 "run=$RUN" 2>/dev/null || true
  "$SRC/07-approve-execution.sh" "$RUN" || fail "could not list the options"
  echo; console_link
  echo "Next — one of:  approve N  |  revise \"TEXT\"  |  deny   (approve/deny also in the console)"
  ;;

approve)
  N="${ARGS[0]:-}"; [[ "$N" =~ ^[0-9]+$ ]] || { echo "usage: demo.sh approve N [RUN]"; finish 2; }
  resolve_run "${ARGS[1]:-}"
  if [[ -n "$DRY" ]]; then need_dry 07-approve-execution.sh; "$SRC/07-approve-execution.sh" "$RUN" "$N" --dry-run | tail -4; finish "${PIPESTATUS[0]}"; fi
  "$SRC/07-approve-execution.sh" "$RUN" "$N" | tail -2 || fail "approval failed"
  trace_step 2 "approved" 0 "run=$RUN option=$N" 2>/dev/null || true
  wait_until "${APPROVE_TIMEOUT:-900}" '.status.terminalTime != null' "run reaches a terminal phase" \
    || echo "⚠️  run not terminal after ${APPROVE_TIMEOUT:-900}s — current state:"
  "$SRC/08-verify.sh" "$RUN"
  ;;

revise)
  TEXT="${ARGS[0]:-}"; [[ -n "$TEXT" ]] || { echo "usage: demo.sh revise \"TEXT\" [RUN]"; finish 2; }
  resolve_run "${ARGS[1]:-}"
  if [[ -n "$DRY" ]]; then need_dry 07-approve-execution.sh; "$SRC/07-approve-execution.sh" "$RUN" feedback "$TEXT" --dry-run; finish $?; fi
  "$SRC/07-approve-execution.sh" "$RUN" feedback "$TEXT" || fail "revision request failed"
  trace_step 2 "revised" 0 "run=$RUN" 2>/dev/null || true
  echo "✅ re-analysis requested — run the review stage to wait for the new options"
  ;;

deny)
  resolve_run "${ARGS[0]:-}"
  need_confirm 07-approve-execution.sh
  if [[ -n "$DRY" ]]; then need_dry 07-approve-execution.sh; "$SRC/07-approve-execution.sh" "$RUN" deny --dry-run | tail -4; finish "${PIPESTATUS[0]}"; fi
  out=$("$SRC/07-approve-execution.sh" "$RUN" deny 2>&1); rc=$?; echo "$out" | tail -4
  [[ $rc -eq 0 ]] || fail "deny failed"
  if [[ "${CONFIRM:-}" == "yes" ]]; then
    trace_step 2 "denied" 0 "run=$RUN" 2>/dev/null || true
    wait_until 120 '.status.terminalTime != null' "run reaches Denied" || true
    "$SRC/08-verify.sh" "$RUN"
  fi
  ;;

status)
  resolve_run "${ARGS[0]:-}"
  "$SRC/08-verify.sh" "$RUN"; console_link
  ;;

reset|teardown)
  s=98-reset.sh; [[ "$STAGE" == teardown ]] && s=99-cleanup.sh
  [[ -x "$SRC/$s" ]] || fail "$s not found in the gist revision — publish it first"
  need_confirm "$s"
  if [[ -n "$DRY" ]]; then need_dry "$s"; "$SRC/$s" --dry-run; finish $?; fi
  "$SRC/$s"; rc=$?
  trace_step 2 "$STAGE" "$rc" "confirm=${CONFIRM:-no}" 2>/dev/null || true
  finish "$rc"
  ;;

*) usage ;;
esac
finish 0
