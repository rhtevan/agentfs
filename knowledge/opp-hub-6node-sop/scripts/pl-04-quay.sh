#!/usr/bin/env bash
# PL-04 — Red Hat Quay on the hub (strategy §8.2; M10, M15). Config bundle secret is a gap fill (the strategy names it, never creates it).
# Type: 🔧 (cluster; creates PVCs on the cluster default ocs-storagecluster-ceph-rbd — DEC-17/18, OD-05 — and an object
# bucket on NooBaa).  --dry-run supported. The Quay operator's managed PVCs always take the cluster default at creation,
# so PL-04 refuses to run unless the default is RBD (a database on RBD moves with its pod to another master).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-04); man=$OPP_HOME/manifests/PL-04; mkdir -p "$man"
NS=quay-enterprise; QR=quay-enterprise; SU=${QUAY_SUPERUSER:-quayadmin}
cat >"$man/10-config-bundle.yaml" <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: quay-config-bundle
  namespace: $NS
type: Opaque
stringData:
  config.yaml: |
    FEATURE_USER_INITIALIZE: true
    SUPER_USERS:
    - $SU
EOF
cat >"$man/20-quayregistry.yaml" <<EOF
apiVersion: quay.redhat.com/v1
kind: QuayRegistry
metadata:
  name: $QR
  namespace: $NS
spec:
  configBundleSecret: quay-config-bundle
  components:
  - kind: quay
    managed: true
  - kind: objectstorage
    managed: true
  - kind: route
    managed: true
  - kind: mirror
    managed: true
  - kind: horizontalpodautoscaler
    managed: false
  - kind: tls
    managed: true
  - kind: postgres
    managed: true
  - kind: clair
    managed: true
  - kind: clairpostgres
    managed: true
  - kind: redis
    managed: true
  - kind: monitoring
    managed: false
EOF
info "rendered $man/10-config-bundle.yaml and $man/20-quayregistry.yaml"
dry_check PL-04
need_pass PL-03

# 1. Config bundle: create only if absent (never overwrite a bundle someone edited).
if oc get secret quay-config-bundle -n "$NS" >/dev/null 2>&1; then info "secret quay-config-bundle exists — kept as is"
elif oc apply -f "$man/10-config-bundle.yaml" >"$ev/apply-bundle.txt" 2>&1; then ok "secret quay-config-bundle created (superuser name: $SU)"
else bad "create quay-config-bundle (see $ev/apply-bundle.txt)"; finish PL-04; fi

# 1b. DEC-18 precondition: the cluster default StorageClass is ocs-storagecluster-ceph-rbd (set by OD-05).
defs=$(oc get sc -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name] | join(" ")')
[[ $defs == ocs-storagecluster-ceph-rbd ]] && ok "cluster default StorageClass is $defs (Quay databases land on RBD)" \
  || { bad "cluster default StorageClass is '${defs:-none}' (want ocs-storagecluster-ceph-rbd only) — re-run OD-05 before creating the QuayRegistry"; finish PL-04; }

# 2. QuayRegistry → Available (≤ 30 min: Postgres, Clair, object bucket, TLS).
oc apply -f "$man/20-quayregistry.yaml" >"$ev/apply.txt" 2>&1 && ok "QuayRegistry $QR applied" || { bad "apply QuayRegistry (see $ev/apply.txt)"; finish PL-04; }
avail() { oc get quayregistry "$QR" -n "$NS" -o json 2>/dev/null | jq -r '.status.conditions[]? | select(.type=="Available") | .status'; }
deadline=$((SECONDS + 1800)); until [[ $(avail) == True ]]; do ((SECONDS < deadline)) || break; sleep 30; done
oc get quayregistry "$QR" -n "$NS" -o json >"$ev/quayregistry.json" 2>/dev/null
if [[ $(avail) == True ]]; then ok "QuayRegistry Available"
else bad "QuayRegistry not Available after 30 min: $(jq -r '[.status.conditions[]? | select(.status!="True" and .type!="RolloutBlocked") | "\(.type): \(.message // .reason)"] | join("; ")' "$ev/quayregistry.json")"; fi

# 3. Health endpoint from this host (through the hub routers).
ep=$(jq -r '.status.registryEndpoint // empty' "$ev/quayregistry.json")
code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 "$ep/health/instance" 2>/dev/null)
[[ -n $ep && $code == 200 ]] && ok "$ep/health/instance → 200" || bad "health check ${ep:-<no registryEndpoint>}/health/instance → ${code:-no answer}"

# 4. Storage: every PVC Bound, the object bucket Bound.
pvc=$(oc get pvc -n "$NS" -o json 2>/dev/null | jq -r '.items[] | "\(.metadata.name) \(.status.phase) \(.spec.storageClassName)"')
nb=$(grep -vc ' Bound ' <<<"$pvc" || true)
[[ -n $pvc && $nb == 0 ]] && ok "$(grep -c . <<<"$pvc") Quay PVCs Bound ($(awk '{print $3}' <<<"$pvc" | sort -u | paste -sd,))" || bad "Quay PVCs not all Bound: $(paste -sd';' <<<"$pvc")"
nrbd=$(awk '$3!="ocs-storagecluster-ceph-rbd"' <<<"$pvc" | grep -c . || true)
[[ $nrbd == 0 ]] && ok "every Quay PVC is on ocs-storagecluster-ceph-rbd (DEC-17)" || bad "Quay PVC(s) not on RBD: $(awk '$3!="ocs-storagecluster-ceph-rbd"{print $1"="$3}' <<<"$pvc" | paste -sd' ')"
obc=$(oc get objectbucketclaim -n "$NS" -o json 2>/dev/null | jq -r '[.items[] | "\(.metadata.name)=\(.status.phase)"] | join(" ")')
[[ $obc == *=Bound && $obc != *=[!B]* ]] && ok "object bucket claim(s): $obc" || bad "object bucket claim(s): '${obc:-none}' (want Bound — NooBaa healthy? OD-03)"

# 5. M15: placement comes from the namespace annotations (D1-02); verify every Quay pod is on Nodes 1-3.
off=$(off_masters "$NS" | paste -sd' ')
[[ -z $off ]] && ok "M15: all $NS pods on Nodes 1-3" || bad "M15: $NS pods off the masters: $off"
info "next (✋): create the first user '$SU' in the Quay UI ($ep) — FEATURE_USER_INITIALIZE allows it once"
info "M10: the mirror component pulls from the internet (connected install); no hub-to-itself mirroring loop is configured"
finish PL-04
