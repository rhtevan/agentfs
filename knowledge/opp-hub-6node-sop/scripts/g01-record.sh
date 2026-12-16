#!/usr/bin/env bash
# G-01 — record the written Red Hat confirmations for the Model 1 open items (strategy App. G):
#   OI-02 LVMS + ODF on one 4.22 cluster (DEC-15)   OI-07 master subscription exemption (MASTERS_EXEMPT)
#   OI-10 Red Hat position on hosted etcd storage (DEC-14)
#   OI-11 Rev 8.2 hybrid (masters as RBD clients on Multus, DEC-17) — optional 2nd argument. Closed 2026-12-15 as
#         owner-accepted risk (RISK-11): default ACCEPTED. CONFIRMED = Red Hat in writing. PENDING = INFO only.
# Replaces the retired Rev 6 SAT-01 converged-storage support waiver.  Type: ✋ then 🔧 (writes evidence).
# Usage: bash g01-record.sh APPROVED|CONDITIONAL|DENIED [OI11=ACCEPTED|CONFIRMED|PENDING]
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars SUPPORT_CASE_ID MASTERS_EXEMPT
outcome=${1:-}
[[ $outcome =~ ^(APPROVED|CONDITIONAL|DENIED)$ ]] || { echo "usage: bash $0 APPROVED|CONDITIONAL|DENIED" >&2; exit 2; }
oi11=${2:-OI11=ACCEPTED}; oi11=${oi11#OI11=}
[[ $oi11 =~ ^(ACCEPTED|CONFIRMED|PENDING)$ ]] || { echo "usage: bash $0 APPROVED|CONDITIONAL|DENIED [OI11=ACCEPTED|CONFIRMED|PENDING]" >&2; exit 2; }
[[ $MASTERS_EXEMPT =~ ^(yes|no)$ ]] || { echo "STOP: MASTERS_EXEMPT must be yes or no (OI-07 answer)" >&2; exit 1; }
d=$(evidence G-01); shopt -s nullglob; files=("$d"/*.pdf "$d"/*.eml "$d"/*.msg "$d"/*.txt)
if ((${#files[@]})); then ok "written evidence: ${#files[@]} file(s) in $d"; else bad "no written replies in $d (save the PDF or e-mail export there first)"; fi
printf 'G01_OUTCOME=%s\nG01_CASE=%s\nG01_DATE=%s\nG01_MASTERS_EXEMPT=%s\nG01_OI11=%s\n' \
  "$outcome" "$SUPPORT_CASE_ID" "$(date -Is)" "$MASTERS_EXEMPT" "$oi11" >"$d/decision.env"
[[ $oi11 == ACCEPTED ]] && info "OI-11 recorded as owner-accepted risk (RISK-11) — keep the signed acceptance in $d"
[[ $oi11 == PENDING ]] && info "OI-11 PENDING — record ACCEPTED (owner) or CONFIRMED (Red Hat) before sign-off"
[[ $outcome == DENIED ]] && bad "OI-02 denied: LVMS + ODF is not supported — the RISK-10 fallback (LSO LocalVolume on master Disks 4+) is not scripted; stop and re-plan (SOP G-01 'If denied')"
[[ $outcome == CONDITIONAL ]] && info "conditions must be written into the run record before G-07"
finish G-01
