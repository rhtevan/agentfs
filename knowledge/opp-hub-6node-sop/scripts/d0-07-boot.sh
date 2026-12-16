#!/usr/bin/env bash
# D0-07 — ⛔ boot all 6 nodes from the agent ISO. The installer OVERWRITES the root disk on all 6 nodes,
# and Ignition WIPES Disk 3 on the masters (and on the workers in lso-partitions mode).
# Type: ⛔ IRREVERSIBLE — asks for the cluster name.  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-07
need_pass D0-06
source "$EVIDENCE_DIR/D0-06/iso.env"; age=$(( $(date +%s) - ISO_CREATED_AT ))
if (( age < 20*3600 )); then ok "ISO age $((age/60)) min"; else bad "ISO is $((age/3600)) h old (limit 20 h). Start again at D0-01."; finish D0-07; fi
approve D0-07 "erase the root disk on all 6 nodes and Disk 3 on the masters for cluster $CLUSTER_NAME"
bash "$SOP_DIR/redfish-vmedia.sh" boot agent.x86_64.iso || bad "virtual media boot failed on at least one node (use the iLO web console for that node)"
finish D0-07
