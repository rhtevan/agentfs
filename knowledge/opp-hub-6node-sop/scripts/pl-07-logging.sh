#!/usr/bin/env bash
# PL-07 — OpenShift Logging: LokiStack on Nodes 1-3 (all PVCs on lvms-infra), chunks on NooBaa S3, ClusterLogForwarder
# for infrastructure + audit logs (strategy §8.7, DEC-17, DEC-22). No Elasticsearch.
# Type: 🔧 (cluster; creates an OBC, a Secret, the LokiStack, a ServiceAccount and the ClusterLogForwarder).  --dry-run supported.
# SOP additions (Appendix B): storage.tls uses the namespace service-CA ConfigMap so Loki trusts the NooBaa S3 endpoint;
# the collector ServiceAccount and its ClusterRoleBindings (Logging 6 requires them).
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-07); man=$OPP_HOME/manifests/PL-07; mkdir -p "$man"
NS=openshift-logging; LS=logging-loki; OBC=loki-bucket; SEC=logging-loki-s3; SA=logcollector; SC=lvms-infra
printf 'apiVersion: objectbucket.io/v1alpha1\nkind: ObjectBucketClaim\nmetadata:\n  name: %s\n  namespace: %s\nspec:\n  generateBucketName: %s\n  storageClassName: openshift-storage.noobaa.io\n' \
  "$OBC" "$NS" "$OBC" >"$man/10-obc.yaml"
{ printf 'apiVersion: loki.grafana.com/v1\nkind: LokiStack\nmetadata:\n  name: %s\n  namespace: %s\nspec:\n  size: %s\n' "$LS" "$NS" "${LOKI_SIZE:-1x.small}"
  printf '  storage:\n    schemas:\n    - version: v13\n      effectiveDate: "%s"\n' "${LOKI_SCHEMA_EFFECTIVE_DATE:-2026-01-01}"
  printf '    secret:\n      name: %s\n      type: s3\n    tls:\n      caName: openshift-service-ca.crt\n      caKey: service-ca.crt\n' "$SEC"
  printf '  storageClassName: %s\n  tenants:\n    mode: openshift-logging\n  template:\n' "$SC"
  for c in compactor distributor gateway indexGateway ingester querier queryFrontend ruler; do
    printf '    %s:\n      nodeSelector:\n        node-role.kubernetes.io/infra: ""\n      tolerations:\n' "$c"; infra_tol "      "
  done; } >"$man/30-lokistack.yaml"
{ printf 'apiVersion: v1\nkind: ServiceAccount\nmetadata:\n  name: %s\n  namespace: %s\n' "$SA" "$NS"
  for r in collect-infrastructure-logs collect-audit-logs logging-collector-logs-writer; do
    printf -- '---\napiVersion: rbac.authorization.k8s.io/v1\nkind: ClusterRoleBinding\nmetadata:\n  name: %s-%s\nroleRef:\n  apiGroup: rbac.authorization.k8s.io\n  kind: ClusterRole\n  name: %s\nsubjects:\n- kind: ServiceAccount\n  name: %s\n  namespace: %s\n' \
      "$SA" "$r" "$r" "$SA" "$NS"
  done
  printf -- '---\napiVersion: observability.openshift.io/v1\nkind: ClusterLogForwarder\nmetadata:\n  name: collector\n  namespace: %s\nspec:\n  serviceAccount:\n    name: %s\n  collector:\n    tolerations:\n' "$NS" "$SA"
  infra_tol "    "
  printf '  outputs:\n  - name: default-lokistack\n    type: lokiStack\n    lokiStack:\n      target:\n        name: %s\n        namespace: %s\n' "$LS" "$NS"
  printf '      authentication:\n        token:\n          from: serviceAccount\n    tls:\n      ca:\n        configMapName: openshift-service-ca.crt\n        key: service-ca.crt\n'
  printf '  pipelines:\n  - name: default-logstore\n    inputRefs: [infrastructure, audit]\n    outputRefs: [default-lokistack]\n'
} >"$man/40-forwarder.yaml"
info "rendered $man/10-obc.yaml, 30-lokistack.yaml, 40-forwarder.yaml (the S3 Secret is built from the OBC at run time)"
dry_check PL-07
need_pass OD-05 OP-04 PL-02

# 1. OBC on NooBaa → Secret logging-loki-s3 (values never printed).
oc apply -f "$man/10-obc.yaml" >"$ev/apply.txt" 2>&1 || { bad "apply OBC (see $ev/apply.txt)"; finish PL-07; }
obc_bound() { [[ $(oc get obc "$OBC" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null) == Bound ]]; }
wait_until 600 15 obc_bound && ok "OBC $OBC Bound" || { bad "OBC $OBC not Bound after 10 min (NooBaa healthy? OD-03)"; finish PL-07; }
bucket=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_NAME}'); host=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_HOST}')
port=$(oc get cm "$OBC" -n "$NS" -o jsonpath='{.data.BUCKET_PORT}')
ak=$(oc get secret "$OBC" -n "$NS" -o jsonpath='{.data.AWS_ACCESS_KEY_ID}' | base64 -d); sk=$(oc get secret "$OBC" -n "$NS" -o jsonpath='{.data.AWS_SECRET_ACCESS_KEY}' | base64 -d)
if [[ -n $bucket && -n $host && -n $ak && -n $sk ]] && oc create secret generic "$SEC" -n "$NS" --dry-run=client -o yaml \
     --from-literal=bucketnames="$bucket" --from-literal=endpoint="https://$host:${port:-443}" \
     --from-literal=access_key_id="$ak" --from-literal=access_key_secret="$sk" --from-literal=region=us-east-1 | oc apply -f - >/dev/null 2>&1; then
  ok "Secret $SEC created from OBC $OBC (endpoint https://$host:${port:-443})"
else bad "could not build Secret $SEC from OBC $OBC"; fi
unset ak sk

# 2. LokiStack → Ready; every LokiStack PVC on lvms-infra; pods on Nodes 1-3.
oc apply -f "$man/30-lokistack.yaml" >>"$ev/apply.txt" 2>&1 && ok "LokiStack $LS applied" || { bad "apply LokiStack (see $ev/apply.txt)"; finish PL-07; }
ready() { [[ $(cond "lokistack/$LS" "$NS" Ready) == True ]]; }
wait_until 1200 30 ready && ok "LokiStack $LS Ready" || bad "LokiStack $LS not Ready after 20 min (oc get lokistack $LS -n $NS -o yaml)"
pvc=$(oc get pvc -n "$NS" -l "app.kubernetes.io/instance=$LS" -o json 2>/dev/null | jq -r '.items[] | "\(.metadata.name) \(.status.phase) \(.spec.storageClassName)"')
nbad=$(awk -v s="$SC" '$2!="Bound" || $3!=s' <<<"$pvc" | grep -c . || true)
[[ -n $pvc && $nbad == 0 ]] && ok "$(grep -c . <<<"$pvc") LokiStack PVCs Bound on $SC (DEC-17)" || bad "LokiStack PVCs not all Bound on $SC: $(paste -sd';' <<<"$pvc")"

# 3. ClusterLogForwarder → collector DaemonSet on all six nodes.
oc apply -f "$man/40-forwarder.yaml" >>"$ev/apply.txt" 2>&1 && ok "ServiceAccount, ClusterRoleBindings, ClusterLogForwarder applied" || bad "apply forwarder (see $ev/apply.txt)"
n=$(wc -w <<<"$NODES")
ds_now() { oc get ds collector -n "$NS" -o jsonpath='{.status.numberReady}/{.status.desiredNumberScheduled}' 2>/dev/null; }
ds_ok() { [[ $(ds_now) == "$n/$n" ]]; }
wait_until 600 15 ds_ok && ok "collector DaemonSet $n/$n Ready (masters included)" || bad "collector DaemonSet '$(ds_now)' (want $n/$n)"
off=$(off_masters "$NS" | paste -sd' ')
[[ -z $off ]] && ok "all non-DaemonSet $NS pods on Nodes 1-3" || bad "$NS pods off the masters: $off"
info "application (tenant) logs are NOT forwarded — subscription question OI-07"
finish PL-07
