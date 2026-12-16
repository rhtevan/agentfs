#!/usr/bin/env bash
# G-07 — go/no-go: all gates passed, params complete. Writes the GO record that Day-0 requires.  Type: 🔍 then 🔧
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass G-00 G-01 G-02 G-03 G-04 G-05 G-06
source "$EVIDENCE_DIR/G-01/decision.env"
if [[ "$G01_MASTERS_EXEMPT" == "$MASTERS_EXEMPT" ]]; then ok "MASTERS_EXEMPT=$MASTERS_EXEMPT matches G-01"; else bad "MASTERS_EXEMPT changed since G-01 ($G01_MASTERS_EXEMPT -> $MASTERS_EXEMPT); redo G-01 and G-06"; fi
[[ $G01_OUTCOME == DENIED ]] && bad "G-01 outcome is DENIED"
require_vars ETCD_DEVICE_PATH MASTER_LVMS_PATHS WORKER_OSD_PATHS WORKER_RESERVED_DISK_PATH OSD_PER_NODE CORES_PER_NODE BOND1_LINK_GBPS
read -ra _op <<<"$WORKER_OSD_PATHS"; ((${#_op[@]} == OSD_PER_NODE)) && ok "OSD_PER_NODE=$OSD_PER_NODE = WORKER_OSD_PATHS entries" || bad "WORKER_OSD_PATHS has ${#_op[@]} entries, OSD_PER_NODE=$OSD_PER_NODE"
[[ " $WORKER_OSD_PATHS " == *" $WORKER_RESERVED_DISK_PATH "* ]] && bad "WORKER_OSD_PATHS contains the reserved Disk 3 (DEC-19)" || ok "reserved Disk 3 not in WORKER_OSD_PATHS (DEC-19)"
case ${G01_OI11:-} in
  ACCEPTED)  ok "OI-11 (Model 1 hybrid) owner-accepted (RISK-11)" ;;
  CONFIRMED) ok "OI-11 (Model 1 hybrid) confirmed by Red Hat" ;;
  *)         info "OI-11 '${G01_OI11:-unset}' — record ACCEPTED or CONFIRMED at G-01 before sign-off" ;;
esac
if grep -v '^[[:space:]]*#' "$SITE_PARAMS" | grep -q 'REPLACE-'; then bad "a REPLACE- placeholder is still in $SITE_PARAMS: $(grep -v '^[[:space:]]*#' "$SITE_PARAMS" | grep 'REPLACE-' | cut -d= -f1 | paste -sd' ')"; else ok "no placeholders left"; fi
finish G-07
((FAILS==0)) && echo "GO: Day-0 may start (Model 1, OSD_PER_NODE=$OSD_PER_NODE → $((3 * OSD_PER_NODE)) OSDs on Nodes 4-6, MASTERS_EXEMPT=$MASTERS_EXEMPT)"
