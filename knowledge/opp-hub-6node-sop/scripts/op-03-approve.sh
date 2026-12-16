#!/usr/bin/env bash
# OP-03 — strict InstallPlan approval (GAP-07, B6, SAT-07).
# Type: 🔧 (cluster).  --dry-run supported.
# A plan is approved only when EVERY CSV in it is an expected head CSV (from OP-01) or carries a name prefix
# listed in OP_DEP_ALLOW (ODF dependencies). Anything else stays unapproved and is reported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$SOP_DIR/op-lib.sh"
ev=$(evidence OP-03); man=$OPP_HOME/manifests/OP-03; mkdir -p "$man"
csvenv=$EVIDENCE_DIR/OP-01/csv.env
[[ -f $csvenv ]] && source "$csvenv"
TIMEOUT_MIN=${OP_APPROVE_TIMEOUT_MIN:-30}

# 1. Render the allowlist that will be enforced (per namespace: expected head CSVs; global: dependency prefixes).
heads_of() { local k; while IFS='|' read -r k _ n _ _ _ _; do [[ $n == "$1" ]] || continue; local v="CSV_${k^^}"; printf '%s ' "${!v:-RESOLVED-AT-OP-01}"; done < <(op_rows); }
{ echo "# namespace | expected head CSVs"; for ns in $(op_namespaces); do echo "$ns | $(heads_of "$ns")"; done
  echo "# dependency prefixes (OP_DEP_ALLOW): ${OP_DEP_ALLOW:-<none>}"; } >"$man/allowlist.txt"
info "allowlist: $man/allowlist.txt"
dry_check OP-03
need_pass OP-02
[[ -f $csvenv ]] || { echo "STOP: $csvenv missing. Run OP-01 first." >&2; exit 1; }

# 2. Approve / reject loop until every head CSV is Succeeded, a plan is rejected and blocks, or timeout.
: >"$ev/approved.txt"; : >"$ev/rejected.txt"; : >"$ev/rejected-detail.txt"
deadline=$((SECONDS + TIMEOUT_MIN*60))
all_heads_ok() { local ns c ph; for ns in $(op_namespaces); do for c in $(heads_of "$ns"); do
  ph=$(oc get csv "$c" -n "$ns" -o jsonpath='{.status.phase}' 2>/dev/null); [[ $ph == Succeeded ]] || return 1; done; done; }
while :; do
  for ns in $(op_namespaces); do
    heads=$(heads_of "$ns")
    while read -r ip csvs; do
      [[ -n $ip ]] || continue
      grep -qx "$ns $ip" "$ev/approved.txt" "$ev/rejected.txt" 2>/dev/null && continue
      # shellcheck disable=SC2086
      deny=$(op_plan_verdict "$heads" "${OP_DEP_ALLOW:-}" $csvs | paste -sd' ')
      if [[ -z $deny ]]; then
        if oc patch installplan "$ip" -n "$ns" --type merge -p '{"spec":{"approved":true}}' >/dev/null; then
          ok "$ns/$ip approved: $csvs"; echo "$ns $ip" >>"$ev/approved.txt"
        else bad "$ns/$ip: patch failed"; fi
      else
        info "$ns/$ip NOT approved — CSVs outside the allowlist: $deny"; echo "$ns $ip" >>"$ev/rejected.txt"
        echo "$ns $ip $deny" >>"$ev/rejected-detail.txt"
      fi
    done < <(oc get installplan -n "$ns" -o json 2>/dev/null |
             jq -r '.items[] | select(.spec.approved==false) | "\(.metadata.name) \(.spec.clusterServiceVersionNames | join(" "))"')
  done
  all_heads_ok && break
  ((SECONDS < deadline)) || break
  sleep 20
done

# 3. Verdict (SAT-07): every head CSV Succeeded; no CSV outside the allowlist installed in an operator namespace.
for ns in $(op_namespaces); do
  heads=$(heads_of "$ns")
  for c in $heads; do
    ph=$(oc get csv "$c" -n "$ns" -o jsonpath='{.status.phase}' 2>/dev/null)
    if [[ $ph == Succeeded ]]; then ok "$ns: $c Succeeded"; else bad "$ns: $c phase '${ph:-absent}' after ${TIMEOUT_MIN} min"; fi
  done
  while read -r c ph; do
    [[ -n $c ]] || continue
    if ! op_csv_allowed "$c" "$heads" "${OP_DEP_ALLOW:-}"; then bad "$ns: unexpected CSV installed: $c"; continue; fi
    [[ $ph == Succeeded ]] || bad "$ns: dependency $c phase '$ph'"
  done < <(oc get csv -n "$ns" -o json 2>/dev/null | jq -r '.items[] | select(.status.reason != "Copied") | "\(.metadata.name) \(.status.phase)"')
done
if [[ -s $ev/rejected.txt ]]; then
  if all_heads_ok; then info "left unapproved (not needed, e.g. a newer upgrade plan — Part 11): $(paste -sd';' "$ev/rejected-detail.txt")"
  else bad "rejected plan(s) block the install: $(paste -sd';' "$ev/rejected-detail.txt"). Review; if legitimate, add the prefix to OP_DEP_ALLOW and re-run"; fi
fi
oc get csv -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,PHASE:.status.phase,REASON:.status.reason >"$ev/csv-summary.txt" 2>&1
finish OP-03
