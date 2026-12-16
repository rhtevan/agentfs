#!/usr/bin/env bash
# OP-01 — catalog assert + run-time CSV lookup (GAP-06, DEC-09, SAT-06).
# Type: 🔍 (reads the cluster; writes only evidence/OP-01/ on the bastion).
# For every operator in op-lib.sh it reads the currentCSV of the configured channel from the catalog
# and writes evidence/OP-01/csv.env. OP-03 approves only InstallPlans whose CSVs match these values (no startingCSV, strategy §7.2).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$SOP_DIR/op-lib.sh"
require_vars OP_CATALOG
need_pass D1-04
ev=$(evidence OP-01)

# 1. CatalogSource healthy.
state=$(oc get catalogsource "$OP_CATALOG" -n openshift-marketplace -o jsonpath='{.status.connectionState.lastObservedState}' 2>/dev/null)
if [[ $state == READY ]]; then ok "CatalogSource $OP_CATALOG is READY"; else bad "CatalogSource $OP_CATALOG state '${state:-missing}'"; fi

# 2. One snapshot of the catalog, so every lookup sees the same content.
if oc get packagemanifests -n openshift-marketplace -l "catalog=$OP_CATALOG" -o json >"$ev/packagemanifests.json" 2>"$ev/packagemanifests.err"; then
  ok "catalog snapshot: $(jq '.items | length' "$ev/packagemanifests.json") packages ($ev/packagemanifests.json)"
else
  bad "oc get packagemanifests failed (see $ev/packagemanifests.err)"; finish OP-01
fi

# 3. Resolve each operator: package present, channel present, currentCSV non-empty.
: >"$ev/csv.env.tmp"
printf '%-8s %-30s %-16s %s\n' KEY PACKAGE CHANNEL CSV >"$ev/csv-table.txt"
while IFS='|' read -r key pkg ns chvar _ _ _; do
  ch=${!chvar:-}
  if [[ -z $ch ]]; then bad "$key: parameter $chvar is empty"; continue; fi
  if ! jq -e --arg p "$pkg" '.items[] | select(.metadata.name==$p)' "$ev/packagemanifests.json" >/dev/null; then
    bad "$key: package $pkg not in catalog $OP_CATALOG"; continue
  fi
  csv=$(jq -r --arg p "$pkg" --arg c "$ch" \
        '.items[] | select(.metadata.name==$p) | .status.channels[] | select(.name==$c) | .currentCSV' "$ev/packagemanifests.json" | head -1)
  if [[ -z $csv || $csv == null ]]; then
    avail=$(jq -r --arg p "$pkg" '.items[] | select(.metadata.name==$p) | [.status.channels[].name] | join(" ")' "$ev/packagemanifests.json")
    dflt=$(jq -r --arg p "$pkg" '.items[] | select(.metadata.name==$p) | .status.defaultChannel' "$ev/packagemanifests.json")
    bad "$key: channel '$ch' ($chvar) not found for $pkg. Available: $avail (default: $dflt)"; continue
  fi
  ok "$key: $pkg @ $ch → $csv  (namespace $ns)"
  printf '%-8s %-30s %-16s %s\n' "$key" "$pkg" "$ch" "$csv" >>"$ev/csv-table.txt"
  echo "CSV_${key^^}=$csv" >>"$ev/csv.env.tmp"
done < <(op_rows)

if ((FAILS==0)); then
  mv "$ev/csv.env.tmp" "$ev/csv.env"
  info "resolved CSVs written to $ev/csv.env — OP-03 approves only InstallPlans that match these values"
else
  rm -f "$ev/csv.env.tmp"
fi
finish OP-01
