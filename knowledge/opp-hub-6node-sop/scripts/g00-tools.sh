#!/usr/bin/env bash
# G-00 — check bastion tools; extract openshift-install for OCP_VERSION.  Type: 🔧 (bastion only).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars OCP_VERSION OCP_RELEASE_IMAGE PULL_SECRET_FILE SSH_PUBKEY_FILE BMC_NETRC BUTANE_VARIANT_VERSION
echo "G-00 bastion tooling on $(hostname)"
for t in oc butane nmstatectl jq curl dig podman ssh tmux python3 base64 roxctl; do   # roxctl: SAT-23 ACS backup
  if command -v "$t" >/dev/null; then ok "tool $t"; else bad "tool $t missing"; fi; done
if date -d '@0' +%s >/dev/null 2>&1; then ok "GNU date"; else bad "GNU date -d not available"; fi
if curl --help all 2>/dev/null | grep -q -- --fail-with-body; then ok "curl --fail-with-body"; else bad "curl too old (need >= 7.76)"; fi
if jq -e '.auths|length>0' "$PULL_SECRET_FILE" >/dev/null 2>&1; then ok "pull secret JSON"; else bad "pull secret $PULL_SECRET_FILE missing or invalid"; fi
if [[ -s $SSH_PUBKEY_FILE ]]; then ok "ssh public key"; else bad "ssh key $SSH_PUBKEY_FILE missing"; fi
for f in "$PULL_SECRET_FILE" "$BMC_NETRC" "$SITE_PARAMS"; do
  if [[ "$(stat -c %a "$f" 2>/dev/null)" =~ ^[46]00$ ]]; then ok "mode 0600 $f"; else bad "$f must exist with mode 0600 (chmod 600 $f)"; fi; done
if printf 'variant: openshift\nversion: %s\nmetadata:\n  name: probe\n  labels:\n    machineconfiguration.openshift.io/role: worker\n' "$BUTANE_VARIANT_VERSION" | butane --strict >/dev/null 2>&1
then ok "butane supports openshift $BUTANE_VARIANT_VERSION"
else bad "butane does not support variant openshift $BUTANE_VARIANT_VERSION (upgrade butane, or lower BUTANE_VARIANT_VERSION and record it in App B)"; fi
have=$(openshift-install version 2>/dev/null | awk '/^openshift-install/{print $2}')
if [[ $have != "$OCP_VERSION" ]]; then
  ((DRY_RUN)) && dry_exit PENDING
  mkdir -p "$OPP_HOME/bin"; info "extracting openshift-install $OCP_VERSION from $OCP_RELEASE_IMAGE"
  oc adm release extract -a "$PULL_SECRET_FILE" --command=openshift-install --to="$OPP_HOME/bin" "$OCP_RELEASE_IMAGE" || bad "release extract failed"
  have=$(openshift-install version 2>/dev/null | awk '/^openshift-install/{print $2}')
fi
if [[ $have == "$OCP_VERSION" ]]; then ok "openshift-install $have"; else bad "openshift-install reports '$have', want $OCP_VERSION"; fi
if ((DRY_RUN)); then if ((FAILS)); then dry_exit PENDING; else dry_exit CONVERGED; fi; fi
finish G-00
