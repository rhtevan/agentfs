#!/usr/bin/env bash
# D0-06 — generate the agent ISO. STARTS THE 24 h CLOCK.  Type: 🔧 (bastion; consumes copies of the inputs).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
dry_check D0-06
need_pass G-01 G-07 D0-05
require_vars ISO_HTTP_DIR
if ( cd "$INPUT_DIR" && sha256sum -c --quiet "$EVIDENCE_DIR/D0-05/inputs.sha256" ); then ok "inputs unchanged since D0-05"; else bad "inputs changed after D0-05; rerun D0-05"; finish D0-06; fi
cp -a "$INPUT_DIR"/install-config.yaml "$INPUT_DIR"/agent-config.yaml "$INPUT_DIR"/openshift "$INSTALL_DIR/"
if openshift-install agent create image --dir "$INSTALL_DIR" --log-level info; then ok "agent ISO created"; else bad "ISO creation failed (see $INSTALL_DIR/.openshift_install.log)"; finish D0-06; fi
if [[ -s $INSTALL_DIR/auth/kubeconfig ]]; then ok "auth/kubeconfig present"; else bad "auth/kubeconfig missing"; fi
mkdir -p "$ISO_HTTP_DIR" && cp -f "$INSTALL_DIR/agent.x86_64.iso" "$ISO_HTTP_DIR/" && ok "ISO copied to $ISO_HTTP_DIR"
echo "ISO_CREATED_AT=$(date +%s)" >"$(evidence D0-06)/iso.env"
info "boot all nodes within 20 h (certificates in the ISO last ~24 h)"
finish D0-06
