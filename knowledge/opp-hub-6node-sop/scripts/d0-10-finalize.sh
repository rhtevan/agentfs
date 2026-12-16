#!/usr/bin/env bash
# D0-10 — lock down credentials, record the cluster ID, eject virtual media.  Type: 🔧 (bastion).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-10
need_pass D0-09
chmod 600 "$INSTALL_DIR"/auth/* && ok "auth/ files are mode 0600"
CLUSTER_ID=$(oc get clusterversion version -o jsonpath='{.spec.clusterID}')
if [[ -n $CLUSTER_ID ]]; then
  printf 'CLUSTER_NAME=%s\nCLUSTER_ID=%s\nINSTALLED_AT=%s\n' "$CLUSTER_NAME" "$CLUSTER_ID" "$(date -Is)" >"$OPP_HOME/cluster-marker"
  ok "cluster-marker written (CLUSTER_ID=$CLUSTER_ID)"
else bad "could not read the cluster ID"; fi
p=$(oc get csr --no-headers 2>/dev/null | awk '$NF ~ /Pending/' | wc -l); if ((p==0)); then ok "no pending CSRs"; else bad "$p pending CSRs (oc get csr)"; fi
bash "$SOP_DIR/redfish-vmedia.sh" eject || info "eject the virtual media by hand where it failed"
info "back up $INSTALL_DIR/auth to the team secret store now; no full-cluster power-off for 24 h"
finish D0-10
