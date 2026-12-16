#!/usr/bin/env bash
# G-05 — check the signed network attestation.  Type: ✋ then 🔍
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
f=$(evidence G-05)/attestation.md
if [[ ! -f $f ]]; then
  cp "$OPP_HOME/templates/g05-attestation.md.tmpl" "$f" && echo "Created $f from the template. Ask the network team to fill it in and sign it, then rerun this script."
  exit 1
fi
for i in 1 2 3 4 5 6 7 8; do
  if grep -q "^- \[x\] N$i " "$f"; then ok "N$i attested"; else bad "N$i not ticked ([x]) in $f"; fi; done
if grep -Eq '^Signed-by: *[^ ]' "$f" && grep -Eq '^Date: *[0-9]' "$f"; then ok "signed and dated"; else bad "Signed-by / Date missing in $f"; fi
finish G-05
