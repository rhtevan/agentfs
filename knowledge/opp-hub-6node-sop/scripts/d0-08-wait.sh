#!/usr/bin/env bash
# D0-08 — wait for bootstrap and install to complete; collect diagnostics on failure.  Type: 🔍
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass D0-07
gather() { local d; d=$(evidence D0-08)
  ssh "${SSH_OPTS[@]}" core@"$RENDEZVOUS_IP" 'sudo journalctl -u assisted-service -u agent --no-pager | tail -300' >"$d/rendezvous-journal.txt" 2>&1
  ssh "${SSH_OPTS[@]}" core@"$RENDEZVOUS_IP" 'sudo agent-gather -O' >"$d/agent-gather.tar.xz" 2>/dev/null
  info "diagnostics saved in $d"; }
if openshift-install agent wait-for bootstrap-complete --dir "$INSTALL_DIR" --log-level info; then ok "bootstrap complete"; else bad "bootstrap did not complete"; gather; finish D0-08; fi
if openshift-install agent wait-for install-complete --dir "$INSTALL_DIR" --log-level info; then ok "install complete"; else bad "install did not complete"; gather; fi
finish D0-08
