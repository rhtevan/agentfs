#!/usr/bin/env bash
# D1-04 — hub etcd encryption at rest (M14).  Type: 🔧 (cluster, no reboot; API servers roll).  --dry-run supported.
# Encrypts Secrets, ConfigMaps, Routes, OAuth tokens. Takes 20-60 min on an empty cluster.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars ETCD_ENCRYPTION_TYPE
ev=$(evidence D1-04); man=$OPP_HOME/manifests/D1-04; mkdir -p "$man"
cat >"$man/apiserver-encryption.yaml" <<EOF
apiVersion: config.openshift.io/v1
kind: APIServer
metadata:
  name: cluster
spec:
  encryption:
    type: $ETCD_ENCRYPTION_TYPE
EOF
info "rendered $man/apiserver-encryption.yaml"
dry_check D1-04
need_pass D1-03
case $ETCD_ENCRYPTION_TYPE in aesgcm|aescbc) ;; *) echo "STOP: ETCD_ENCRYPTION_TYPE must be aesgcm or aescbc" >&2; exit 1;; esac

if oc patch apiserver cluster --type=merge -p "{\"spec\":{\"encryption\":{\"type\":\"$ETCD_ENCRYPTION_TYPE\"}}}" >/dev/null; then ok "encryption type $ETCD_ENCRYPTION_TYPE requested"; else bad "patch apiserver"; fi

# Each API server operator reports Encrypted=True / reason EncryptionCompleted when its resources are rewritten.
for op in openshiftapiserver/cluster kubeapiserver/cluster authentication.operator.openshift.io/cluster; do
  r=""; for _ in $(seq 120); do
    r=$(oc get "$op" -o jsonpath='{.status.conditions[?(@.type=="Encrypted")].reason}' 2>/dev/null)
    [[ $r == EncryptionCompleted ]] && break; sleep 30; done
  if [[ $r == EncryptionCompleted ]]; then ok "$op EncryptionCompleted"; else bad "$op Encrypted reason '$r' after 60 min"; fi
  oc get "$op" -o jsonpath='{.status.conditions[?(@.type=="Encrypted")].message}{"\n"}' >>"$ev/encrypted.txt" 2>&1
done
info "the etcd backup (Part 11) now contains the encryption keys: store backups as secrets"
finish D1-04
