#!/usr/bin/env bash
# D0-05 — validate the inputs with the installer (scratch copy) and freeze them with checksums.  Type: 🔍 + 🔧 (checksum file).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
need_pass D0-04
S=$(mktemp -d); trap 'rm -rf "$S"' EXIT
cp -a "$INPUT_DIR"/install-config.yaml "$INPUT_DIR"/agent-config.yaml "$INPUT_DIR"/openshift "$S/"
if openshift-install agent create cluster-manifests --dir "$S" --log-level warn; then ok "installer accepted the inputs"; else bad "installer rejected the inputs (see the messages above)"; fi
( cd "$INPUT_DIR" && find install-config.yaml agent-config.yaml openshift -type f -print0 | sort -z | xargs -0 sha256sum ) >"$(evidence D0-05)/inputs.sha256"
info "froze $(wc -l <"$(evidence D0-05)/inputs.sha256") input files in evidence/D0-05/inputs.sha256"
finish D0-05
