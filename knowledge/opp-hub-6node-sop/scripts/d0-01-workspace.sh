#!/usr/bin/env bash
# D0-01 — create the Day-0 workspace.  Type: 🔧 (bastion).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-01
need_pass G-07
if [[ -e $INSTALL_DIR/.openshift_install_state.json || -e $INSTALL_DIR/agent.x86_64.iso ]]; then
  echo "STOP: $INSTALL_DIR holds a previous run. If it is NOT the auth/ of a running cluster, archive it with:" >&2
  echo "  mv $INSTALL_DIR $INSTALL_DIR.$(date +%Y%m%d-%H%M%S)" >&2; exit 1; fi
mkdir -p "$INPUT_DIR/openshift" "$INPUT_DIR/butane" "$INSTALL_DIR" && chmod 700 "$OPP_HOME" && ok "workspace $OPP_HOME"
finish D0-01
