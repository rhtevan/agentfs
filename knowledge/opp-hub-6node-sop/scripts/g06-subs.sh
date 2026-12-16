#!/usr/bin/env bash
# G-06 — subscription count.  Type: ✋ + 🔍
# Usage: bash g06-subs.sh                    # prints what is required
#        bash g06-subs.sh <entitled-count>   # records what the Red Hat portal shows and checks it
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass G-01 G-02
require_vars CORES_PER_NODE MASTERS_EXEMPT
spn=$(( (CORES_PER_NODE + 63) / 64 )); req=$((3*spn)); [[ $MASTERS_EXEMPT == yes ]] || req=$((6*spn))
info "cores/node=$CORES_PER_NODE  subs/node=$spn  masters_exempt=$MASTERS_EXEMPT  required=$req"
ent=${1:-}
if [[ ! $ent =~ ^[0-9]+$ ]]; then echo "Check the entitlement in the Red Hat customer portal, then run: bash $0 <entitled-count>"; exit 1; fi
echo "required=$req entitled=$ent checked=$(date -Is)" >"$(evidence G-06)/subs.txt"
if ((ent >= req)); then ok "entitled $ent >= required $req"; else bad "entitled $ent < required $req"; fi
finish G-06
