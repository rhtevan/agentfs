#!/usr/bin/env bash
# Offline harness for demo.sh walk (auto-reset) + continue — no cluster needed (tests T12, T13).
# fixtures/bin/oc fakes the cluster per scenario (STUB_DIR files: missing, workload, run(s).json,
# approval.json, unreachable) and logs every call; any change is logged as MUTATION.
# fixtures/gist/ replaces the gist (DEMO_SRC); its 98-reset.sh deletes the fixture only with CONFIRM=yes.
# Usage: bash tests/walk-continue-harness.sh   → "walk/continue harness: N pass, 0 fail" (exit 1 on any fail)
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
D="$HERE/../scripts/demo.sh"
export PATH="$HERE/fixtures/bin:$PATH" DEMO_SRC="$HERE/fixtures/gist"
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/crc-ols-demo-harness.XXXX"); trap 'rm -rf "$SCRATCH"' EXIT
pass=0; fail=0; R=webserverimagepullfailure-web-app-abc
run(){ jq -n --argjson g "$1" --argjson c "$2" --arg t "${3:-}" --arg r "$R" --argjson tok "${4:-null}" \
   '{metadata:{name:$r,generation:$g,creationTimestamp:"2026-12-03T19:53:52Z",labels:{"agentic.openshift.io/source":"alertmanager"}},
     status:({conditions:$c} + (if $t=="" then {} else {terminalTime:$t} end) + (if $tok==null then {} else {tokenUsage:$tok} end))}'; }
mk(){ S=$(mktemp -d "$SCRATCH/fx.XXXX"); export STUB_DIR=$S; : > "$S/calls.log"; }
setrun(){ echo "$1" > "$S/run.json"; jq -n --argjson r "$1" '{items:[$r]}' > "$S/runs.json"; }
appr(){ jq -n --arg d "${1:-}" '{spec:{stages:[{type:"Analysis"}] + (if $d=="none" then [] elif $d=="" then [{type:"Execution",execution:{option:0}}] else [{type:"Execution",decision:$d}] end)}}' > "$S/approval.json"; }
A1='[{"type":"Analyzed","status":"True","reason":"Succeeded","observedGeneration":1}]'
ok(){ echo "PASS $1"; pass=$((pass+1)); }; ko(){ echo "FAIL $1 :: $2"; fail=$((fail+1)); }
nomut(){ grep -q MUTATION "$S/calls.log" && ko "$1" "mutation: $(grep MUTATION "$S/calls.log" | tr '\n' ' ')"; }
# no-reset state: walk --dry-run = card + CONVERGED; walk = same card, no mutation; continue --dry-run action/signal
plain(){  # plain <label> <state> <action> <dry-signal>
  local w c
  w=$(bash $D walk --dry-run 2>&1)
  [[ "$w" == *"How this walk-through works"* && "$w" == *"WALK_STATE=$2"* && "$w" == *"DRY_RUN_RESULT=CONVERGED"* ]] && ok "$1 walk --dry-run=$2/CONVERGED" || ko "$1 walk dry" "$(echo "$w" | grep -E 'walk:|WALK_STATE|DRY|❌' | tr '\n' ' ')"
  w=$(bash $D walk 2>&1)
  [[ "$w" == *"WALK_STATE=$2"* && "$w" != *DRY_RUN_RESULT* && "$w" != *resetting* ]] && ok "$1 walk=$2, no reset" || ko "$1 walk" "$(echo "$w" | tail -3)"
  c=$(bash $D continue --dry-run 2>&1)
  [[ "$c" == *"CONTINUE_ACTION=$3"* && "$(echo "$c" | grep -o 'DRY_RUN_RESULT=[A-Z]*' | tail -1)" == "DRY_RUN_RESULT=$4" ]] && ok "$1 continue --dry-run=$3/$4" || ko "$1 continue" "$(echo "$c" | grep -E 'CONTINUE|DRY|❌' | tr '\n' ' ')"
  nomut "$1"
}
# reset state: continue stops with the real card; walk --dry-run lists; walk resets, then shows <after> card
resets(){  # resets <label> <continue-card-state> <after-state>
  local w c
  c=$(bash $D continue --dry-run 2>&1)
  [[ "$c" == *"CONTINUE_ACTION=none"* && "$c" == *"WALK_STATE=$2"* && "$c" == *"DRY_RUN_RESULT=CONVERGED"* ]] && ok "$1 continue stops with $2 card" || ko "$1 continue" "$(echo "$c" | grep -E 'CONTINUE|WALK_STATE|DRY' | tr '\n' ' ')"
  w=$(bash $D walk --dry-run 2>&1)
  [[ "$w" == *"walk would reset it"* && "$w" == *"WOULD DELETE"* && "$w" == *"DRY_RUN_RESULT=PENDING"* ]] && ok "$1 walk --dry-run lists the reset" || ko "$1 walk dry" "$(echo "$w" | tail -3)"
  nomut "$1 (dry runs)"
  w=$(bash $D walk 2>&1)
  grep -q "MUTATION reset" "$S/calls.log" && [[ "$w" == *"resetting (prep stays)"* && "$w" == *"How this walk-through works"* && "$w" == *"WALK_STATE=$3"* ]] \
    && ok "$1 walk resets, then shows $3" || ko "$1 walk apply" "$(echo "$w" | grep -E '🧹|WALK_STATE|❌' | tr '\n' ' ')"
}
mk; printf 'llmprovider\nagent\napprovalpolicy\nadapter\n' > $S/missing;  plain prep prep prep PENDING
mk;                                                                         plain ready ready trigger PENDING
mk; touch $S/workload;                                                      plain waiting waiting wait-run PENDING
mk; jq -n '{items:[{metadata:{name:"ota-5-0-0-to-5-0-1",creationTimestamp:"2026-12-03T00:00:00Z",labels:{"agentic.openshift.io/source":"cluster-version-operator"}}}]}' > $S/runs.json
                                                                            plain ota-only ready trigger PENDING
mk; touch $S/workload; setrun "$(run 1 '[]')";                              plain analysing analysing review PENDING
mk; touch $S/workload; setrun "$(run 1 "$A1")"; appr none;                  plain decision decision review PENDING
mk; touch $S/workload; setrun "$(run 2 "$A1")"; appr none;                  plain reanalysing reanalysing review PENDING
mk; touch $S/workload; setrun "$(run 1 "$A1")"; appr "";                    plain executing executing wait-end PENDING
mk; touch $S/workload; setrun "$(run 1 '[{"type":"Analyzed","status":"True"},{"type":"Executed","status":"True"},{"type":"Verified","status":"True"}]' 2026-12-03T20:01:00Z '{"inputTokens":162679,"outputTokens":11615}')"; appr ""
  o=$(bash $D walk --dry-run 2>&1); [[ "$o" == *"completed run $R, tokens in=162679 out=11615"* ]] && ok "completed: reset line names run + tokens" || ko "completed tokens" "$(echo "$o" | head -1)"
                                                                            resets completed completed ready
mk; touch $S/workload; setrun "$(run 1 '[{"type":"Denied","status":"True"}]' 2026-12-03T20:01:00Z)"; appr Denied; resets denied denied ready
mk; touch $S/workload; setrun "$(run 1 "$A1")"; appr Denied;                resets denied-not-terminal denied ready
mk; setrun "$(run 1 '[{"type":"Escalated","status":"True"}]' 2026-12-03T20:01:00Z)"; resets escalated escalated ready
mk; setrun "$(run 1 '[{"type":"Analyzed","status":"False","reason":"SandboxFailed","observedGeneration":1}]')"; resets analysis-failed failed ready
mk; setrun "$(run 1 '[{"type":"Analyzed","status":"True"},{"type":"EmergencyStopped","status":"True"}]' 2026-12-03T20:01:00Z)"; resets emergency-stopped failed ready
mk; printf 'agent\n' > $S/missing; touch $S/workload; setrun "$(run 1 "$A1")"; resets leftovers leftovers prep
mk; touch $S/unreachable; o=$(bash $D walk 2>&1); rc=$?; [[ $rc -eq 1 && "$o" == *"cluster not reachable"* ]] && ok "unreachable walk exit 1" || ko unreachable "rc=$rc"
# continue apply paths never delete
mk; touch $S/workload; setrun "$(run 1 "$A1")"; appr none
o=$(bash $D continue 2>&1); [[ $? -eq 0 && "$o" == *"STUB options for $R"* && "$o" == *"WALK_STATE=decision"* ]] && ok "continue decision→review→decision card" || ko "continue decision" ""; nomut "continue decision"
mk; touch $S/workload; setrun "$(run 1 "$A1")"; appr ""
o=$(APPROVE_TIMEOUT=1 bash $D continue 2>&1); [[ "$o" == *"run not finished after 1s"* && "$o" == *"WALK_STATE=executing"* ]] && ok "continue executing→wait-end timeout" || ko "continue executing" ""
mk; touch $S/workload; o=$(TRIGGER_TIMEOUT=1 bash $D continue 2>&1); [[ "$o" == *"no run after 1s"* && "$o" == *"WALK_STATE=waiting"* ]] && ok "continue waiting→wait-run timeout" || ko "continue waiting" ""
mk; setrun "$(run 1 '[{"type":"Denied","status":"True"}]' 2026-12-03T20:01:00Z)"; o=$(CONFIRM=yes bash $D continue 2>&1)
[[ "$o" == *"continue stops here"* && "$o" == *"WALK_STATE=denied"* ]] && ok "continue at end stops (even with CONFIRM=yes)" || ko "continue end" ""; nomut "continue end"
mk; printf 'agent\n' > $S/missing; touch $S/workload; setrun "$(run 1 "$A1")"; o=$(CONFIRM=yes bash $D continue 2>&1)
[[ "$o" == *"CONTINUE_ACTION=none"* && "$o" == *"WALK_STATE=leftovers"* ]] && ok "continue at leftovers stops (even with CONFIRM=yes)" || ko "continue leftovers" ""; nomut "continue leftovers"
mk; printf 'llmprovider\n' > $S/missing; o=$(bash $D continue --dry-run 2>&1); [[ "$o" == *"WOULD APPLY stub-01-agent-provider.sh"* ]] && ok "continue prep dry run passthrough" || ko "prep passthrough" ""
echo "walk/continue harness: $pass pass, $fail fail"
((fail == 0))
