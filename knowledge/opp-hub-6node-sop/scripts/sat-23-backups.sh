#!/usr/bin/env bash
# SAT-23 — backup set off the cluster + clock skew (strategy Rev 8.2 §12 SAT-23, §11.3).
# Saves the oc-reachable items to ~/opp-hub/backup/<UTC>/ on the bastion (mode 700):
#   hub etcd snapshot + static resources (cluster-backup.sh on node 1), hosted etcd snapshot (etcd-0 of
#   clusters-<GUEST_NAME>, copied out with `cat`), <GUEST_NAME>-etcd-encryption-key, every ODF OSD encryption-key
#   Secret, Quay PostgreSQL pg_dump + quay-config-bundle.
# Checks the two items that need an outside target: ACS Central backup (roxctl, if on PATH) and an Enabled
# RHACM BackupSchedule (OADP, external S3). Clock skew < 0.05 s on all 6 nodes (chronyc tracking).
# ⚠ The folder holds Secrets and the hub etcd snapshot holds the aesgcm keys (D1-04): treat it as a secret.
#   Copy it to the site backup store afterwards. NooBaa on this hub is not a valid target.
# Type: 🔧 (writes on the bastion; temporary files on node 1 and in etcd-0 are removed after the copy). --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
ev=$(evidence SAT-23)
need_pass VZ-06
require_vars GUEST_NAME OSD_PER_NODE
dry_check SAT-23
ts=$(date -u +%Y%m%dT%H%M%SZ); B=$OPP_HOME/backup/$ts
(umask 077; mkdir -p "$B") && chmod 700 "$OPP_HOME/backup" || { bad "cannot create $B"; finish SAT-23; }
HNS=clusters-$GUEST_NAME; M1=$(nv 1 NAME)

# 1. Hub etcd (node 1). The node copy is removed only after the bastion copy is verified.
nd=/home/core/backup/sat23-$ts
if oc debug "node/$M1" --quiet -- chroot /host /usr/local/bin/cluster-backup.sh "$nd" </dev/null >"$ev/cluster-backup.txt" 2>&1 \
   && oc debug "node/$M1" --quiet -- chroot /host bash -c "tar czf - -C $nd . | base64 -w0" </dev/null 2>/dev/null | base64 -d >"$B/hub-etcd.tar.gz" \
   && tar tzf "$B/hub-etcd.tar.gz" 2>/dev/null | grep -q 'snapshot_.*\.db$'; then
  ok "hub etcd snapshot + static resources from $M1"
  oc debug "node/$M1" --quiet -- chroot /host rm -rf "$nd" </dev/null >/dev/null 2>&1
else bad "hub etcd backup from $M1 (see $ev/cluster-backup.txt; node copy kept in $nd)"; fi

# 2. Hosted etcd (one member is enough; paths from the hosted control planes backup procedure).
hx() { oc exec -n "$HNS" etcd-0 -c etcd </dev/null -- "$@"; }
ETCDCTL=(env ETCDCTL_API=3 /usr/bin/etcdctl --cacert /etc/etcd/tls/etcd-ca/ca.crt --cert /etc/etcd/tls/client/etcd-client.crt
         --key /etc/etcd/tls/client/etcd-client.key --endpoints=https://localhost:2379)
if hx "${ETCDCTL[@]}" snapshot save /var/lib/data/sat23.db >"$ev/hosted-etcd.txt" 2>&1 \
   && hx cat /var/lib/data/sat23.db >"$B/hosted-etcd-$GUEST_NAME.db" 2>>"$ev/hosted-etcd.txt" && [[ -s $B/hosted-etcd-$GUEST_NAME.db ]]; then
  hx "${ETCDCTL[@]}" -w table snapshot status /var/lib/data/sat23.db >>"$ev/hosted-etcd.txt" 2>&1
  ok "hosted etcd snapshot from $HNS/etcd-0 ($(du -h "$B/hosted-etcd-$GUEST_NAME.db" | cut -f1))"
else bad "hosted etcd snapshot from $HNS/etcd-0 (see $ev/hosted-etcd.txt)"; fi
hx rm -f /var/lib/data/sat23.db >/dev/null 2>&1

# 3. Keys.
oc get secret "$GUEST_NAME-etcd-encryption-key" -n clusters -o yaml >"$B/$GUEST_NAME-etcd-encryption-key.yaml" 2>/dev/null \
  && ok "hosted secret encryption key $GUEST_NAME-etcd-encryption-key" || bad "secret clusters/$GUEST_NAME-etcd-encryption-key not saved"
oc get secrets -n openshift-storage -o json 2>/dev/null \
  | jq '{apiVersion:"v1", kind:"List", items:[.items[] | select(.metadata.name | startswith("rook-ceph-osd-encryption-key"))]}' >"$B/odf-osd-encryption-keys.json" 2>/dev/null
k=$(jq '.items | length' "$B/odf-osd-encryption-keys.json" 2>/dev/null)
cw=$(oc get storagecluster -n openshift-storage -o jsonpath='{.items[0].spec.encryption.clusterWide}' 2>/dev/null)
if [[ $cw == true ]]; then
  ((${k:-0} >= 3 * OSD_PER_NODE)) && ok "ODF OSD encryption keys: $k Secrets" || bad "ODF OSD encryption keys: ${k:-0} Secrets (want ≥ $((3 * OSD_PER_NODE)))"
else info "StorageCluster clusterWide encryption is '${cw:-unset}': no OSD keys required (${k:-0} saved)"; fi

# 4. Quay PostgreSQL + config bundle.
if oc exec -n quay-enterprise deploy/quay-enterprise-quay-database </dev/null -- sh -c 'pg_dump -C "$POSTGRESQL_DATABASE"' \
     >"$B/quay-db.sql" 2>"$ev/quay-pgdump.err" && tail -5 "$B/quay-db.sql" | grep -q 'PostgreSQL database dump complete'; then
  gzip "$B/quay-db.sql"; ok "Quay PostgreSQL pg_dump ($(du -h "$B/quay-db.sql.gz" | cut -f1))"
else bad "Quay pg_dump incomplete (see $ev/quay-pgdump.err)"; fi
oc get secret quay-config-bundle -n quay-enterprise -o yaml >"$B/quay-config-bundle.yaml" 2>/dev/null \
  && ok "quay-config-bundle Secret" || bad "quay-config-bundle Secret not saved"

# 5. ACS Central (roxctl; the admin password stays in the environment, never on the command line or in evidence).
if command -v roxctl >/dev/null; then
  ep=$(oc get route central -n stackrox -o jsonpath='{.spec.host}' 2>/dev/null)
  if ROX_ADMIN_PASSWORD=$(oc get secret central-htpasswd -n stackrox -o jsonpath='{.data.password}' | base64 -d) \
       roxctl -e "$ep:443" central backup --output "$B/" >"$ev/acs-backup.txt" 2>&1 && compgen -G "$B/*.zip" >/dev/null; then
    ok "ACS Central backup ($(basename "$(compgen -G "$B/*.zip" | head -1)"))"
  else bad "ACS Central backup failed (see $ev/acs-backup.txt)"; fi
else bad "roxctl not on PATH: take the ACS Central backup by hand (roxctl central backup) or configure an ACS external backup integration (§11.3)"; fi

# 6. RHACM hub backup (needs an external S3 target; not created by this SOP).
bs=$(oc get backupschedule -n open-cluster-management-backup -o json 2>/dev/null | jq -r '.items[0].status.phase // empty')
[[ $bs == Enabled ]] && ok "RHACM BackupSchedule Enabled" \
  || bad "RHACM BackupSchedule ${bs:-absent}: enable cluster-backup in the MultiClusterHub and create a BackupSchedule with an external S3 target (§11.3)"

# 7. Clock skew on all 6 nodes.
for n in $NODES; do node=$(nv "$n" NAME)
  oc debug "node/$node" --quiet -- chroot /host chronyc tracking </dev/null >"$ev/chrony-$node.txt" 2>/dev/null
  s=$(awk -F: '/^System time/{split($2, a, " "); print a[1]}' "$ev/chrony-$node.txt")
  if [[ -n $s ]] && awk -v s="$s" 'BEGIN{exit !(s < 0.05)}'; then ok "$node: clock offset $s s"
  else bad "$node: clock offset ${s:-unknown} s (want < 0.05 s)"; fi
done

(cd "$B" && sha256sum -- * 2>/dev/null) >"$ev/manifest.txt"
info "backup folder $B ($(du -sh "$B" | cut -f1)); checksums in $ev/manifest.txt. Copy it to the site backup store."
finish SAT-23
