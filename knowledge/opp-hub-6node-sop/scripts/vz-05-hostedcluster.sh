#!/usr/bin/env bash
# VZ-05 — HostedCluster + NodePool on KubeVirt (strategy §9.3; OQ-1: control plane on Nodes 4-6;
# D6 secretEncryption aescbc; DEC-09 run-time release image; DEC-14 hosted etcd on ODF RBD HCP_ETCD_SC).
# Type: 🔧 (cluster; creates a hosted cluster: 3 hosted etcd RBD PVCs on ODF + NodePool VMs).  --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
require_vars GUEST_NAME GUEST_API_FQDN CLUSTER_NAME BASE_DOMAIN PULL_SECRET_FILE SSH_PUBKEY_FILE HCP_ETCD_SC HCP_ETCD_SIZE \
  CLUSTER_CIDR SERVICE_CIDR MACHINE_CIDR
G=$GUEST_NAME; HC_NS=clusters; HCP_NS=$HC_NS-$G
G_CLUSTER_CIDR=${GUEST_CLUSTER_CIDR:-10.132.0.0/14}; G_SERVICE_CIDR=${GUEST_SERVICE_CIDR:-172.31.0.0/16}
NP_REPLICAS=${GUEST_NODEPOOL_REPLICAS:-2}; VM_CORES=${GUEST_VM_CORES:-8}; VM_MEM=${GUEST_VM_MEMORY:-32Gi}; ROOT=${GUEST_ROOT_SIZE:-64Gi}
VIRT_SC=ocs-storagecluster-ceph-rbd-virtualization
KEYFILE=$INPUT_DIR/$G-etcd-encryption.key
ev=$(evidence VZ-05); man=$OPP_HOME/manifests/VZ-05; mkdir -p "$man"

# 1. Guest networks must not overlap the hub or the ODF networks.
if out=$(python3 - "$G_CLUSTER_CIDR" "$G_SERVICE_CIDR" "$CLUSTER_CIDR" "$SERVICE_CIDR" "$MACHINE_CIDR" "${ODF_PUBLIC_CIDR:-}" "${ODF_SHIM_CIDR:-}" 2>&1 <<'PY'
import ipaddress, sys
names = ["GUEST_CLUSTER_CIDR", "GUEST_SERVICE_CIDR", "CLUSTER_CIDR", "SERVICE_CIDR", "MACHINE_CIDR", "ODF_PUBLIC_CIDR", "ODF_SHIM_CIDR"]
nets = {n: ipaddress.ip_network(v, strict=False) for n, v in zip(names, sys.argv[1:]) if v}
err = [f"{g} {nets[g]} overlaps {o} {nets[o]}" for i, g in enumerate(names[:2]) for o in names[i + 1:] if o in nets and nets[g].overlaps(nets[o])]
print("; ".join(err) if err else "ok"); sys.exit(1 if err else 0)
PY
); then ok "guest networks $G_CLUSTER_CIDR / $G_SERVICE_CIDR do not overlap the hub or ODF"
else bad "guest networks: $out"; finish VZ-05; fi

# 2. Release image: the hub's own release unless GUEST_RELEASE_IMAGE is set (DEC-09).
REL=${GUEST_RELEASE_IMAGE:-}; REL_VER=""
if [[ -z $REL ]]; then
  REL=$(oc get clusterversion version -o jsonpath='{.status.desired.image}' 2>/dev/null)
  REL_VER=$(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null)
  if [[ -z $REL ]]; then
    if ((DRY_RUN)); then REL=RESOLVED-AT-RUN-TIME; info "cluster not reachable — rendering with a placeholder release image"
    else echo "STOP: cannot read the hub release image (oc get clusterversion)" >&2; exit 1; fi
  fi
fi

# 3. Render (Secrets are never rendered to disk).
cat >"$man/hostedcluster.yaml" <<EOF
apiVersion: hypershift.openshift.io/v1beta1
kind: HostedCluster
metadata:
  name: $G
  namespace: $HC_NS
spec:
  release:
    image: $REL
  pullSecret:
    name: $G-pull-secret
  sshKey:
    name: $G-ssh-key
  secretEncryption:
    type: aescbc
    aescbc:
      activeKey:
        name: $G-etcd-encryption-key
  dns:
    baseDomain: apps.$CLUSTER_NAME.$BASE_DOMAIN
  networking:
    networkType: OVNKubernetes
    clusterNetwork:
    - cidr: $G_CLUSTER_CIDR
      hostPrefix: 23
    serviceNetwork:
    - cidr: $G_SERVICE_CIDR
  controllerAvailabilityPolicy: HighlyAvailable
  nodeSelector:
    hypershift.openshift.io/control-plane: "true"
  etcd:
    managementType: Managed
    managed:
      storage:
        type: PersistentVolume
        persistentVolume:
          storageClassName: $HCP_ETCD_SC
          size: $HCP_ETCD_SIZE
  platform:
    type: KubeVirt
    kubevirt:
      baseDomainPassthrough: true
  services:
  - service: APIServer
    servicePublishingStrategy:
      type: LoadBalancer
      loadBalancer:
        hostname: $GUEST_API_FQDN
  - service: OAuthServer
    servicePublishingStrategy:
      type: Route
  - service: Ignition
    servicePublishingStrategy:
      type: Route
  - service: Konnectivity
    servicePublishingStrategy:
      type: Route
EOF
cat >"$man/nodepool.yaml" <<EOF
apiVersion: hypershift.openshift.io/v1beta1
kind: NodePool
metadata:
  name: $G-workers
  namespace: $HC_NS
spec:
  clusterName: $G
  replicas: $NP_REPLICAS
  management:
    autoRepair: true
    upgradeType: Replace
  release:
    image: $REL
  platform:
    type: KubeVirt
    kubevirt:
      compute:
        cores: $VM_CORES
        memory: $VM_MEM
      rootVolume:
        type: Persistent
        persistent:
          size: $ROOT
          storageClass: $VIRT_SC
EOF
info "rendered $man/hostedcluster.yaml and $man/nodepool.yaml (release ${REL_VER:-override} $REL)"
dry_check VZ-05
need_pass VZ-04

# 4. Pre-flight: storage classes, inputs, HyperShift support for the release.
for sc in "$HCP_ETCD_SC" "$VIRT_SC"; do oc get sc "$sc" >/dev/null 2>&1 && ok "StorageClass $sc present" || bad "StorageClass $sc missing (OD-03 / VZ-01)"; done
for f in "$PULL_SECRET_FILE" "$SSH_PUBKEY_FILE"; do [[ -s $f ]] || bad "input file $f missing or empty"; done
if [[ -n $REL_VER ]]; then
  sup=$(oc get cm supported-versions -n hypershift -o jsonpath='{.data.supported-versions}' 2>/dev/null | jq -r '.versions // [] | join(" ")' 2>/dev/null)
  if [[ -z $sup ]]; then info "ConfigMap hypershift/supported-versions not readable — release support not checked"
  elif [[ " $sup " == *" ${REL_VER%.*} "* ]]; then ok "HyperShift supports ${REL_VER%.*} (supported: $sup)"
  else bad "HyperShift does not list ${REL_VER%.*} (supported: $sup) — upgrade MCE or set GUEST_RELEASE_IMAGE"; fi
else info "GUEST_RELEASE_IMAGE override in use — support matrix not checked"; fi
((FAILS == 0)) || finish VZ-05

# 5. Namespace + Secrets. The encryption key is created once and never replaced (D6).
oc get ns "$HC_NS" >/dev/null 2>&1 || oc create ns "$HC_NS" >/dev/null
: >"$ev/secrets.txt"; : >"$ev/apply.txt"
sec() { oc create secret generic "$@" -n "$HC_NS" --dry-run=client -o yaml | oc apply -f - >>"$ev/secrets.txt" 2>&1; }
sec "$G-pull-secret" --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson="$PULL_SECRET_FILE" && ok "Secret $G-pull-secret" || bad "Secret $G-pull-secret (see $ev/secrets.txt)"
sec "$G-ssh-key" --from-file=id_rsa.pub="$SSH_PUBKEY_FILE" && ok "Secret $G-ssh-key" || bad "Secret $G-ssh-key (see $ev/secrets.txt)"
if oc get secret "$G-etcd-encryption-key" -n "$HC_NS" >/dev/null 2>&1; then
  info "Secret $G-etcd-encryption-key exists — kept (never rotated by this step)"
  [[ -f $KEYFILE ]] || info "no local copy at $KEYFILE — back it up: oc extract secret/$G-etcd-encryption-key -n $HC_NS --to=- (D6)"
else
  if [[ ! -f $KEYFILE ]]; then (umask 077; head -c 32 /dev/urandom >"$KEYFILE"); fi
  sec "$G-etcd-encryption-key" --from-file=key="$KEYFILE" && ok "Secret $G-etcd-encryption-key created (local copy $KEYFILE, mode 600)" || bad "Secret $G-etcd-encryption-key (see $ev/secrets.txt)"
fi
klen=$(oc get secret "$G-etcd-encryption-key" -n "$HC_NS" -o jsonpath='{.data.key}' 2>/dev/null | base64 -d 2>/dev/null | wc -c)
[[ $klen == 32 ]] && ok "encryption key is 32 bytes (AES-256-CBC)" || bad "encryption key is ${klen:-0} bytes (want 32)"
((FAILS == 0)) || finish VZ-05

# 6. HostedCluster + NodePool.
for f in hostedcluster nodepool; do
  if oc apply -f "$man/$f.yaml" >>"$ev/apply.txt" 2>&1; then ok "$f applied"; else bad "apply $f (see $ev/apply.txt)"; finish VZ-05; fi
done
HC="hostedcluster/$G"
hc_av() { [[ $(cond "$HC" "$HC_NS" Available) == True ]]; }
if wait_until 1800 30 hc_av; then ok "HostedCluster $G Available (control plane up in $HCP_NS)"
else bad "HostedCluster $G not Available after 30 min — oc get $HC -n $HC_NS -o jsonpath='{.status.conditions}'; oc get pods -n $HCP_NS"; finish VZ-05; fi
np_cur() { oc get nodepool "$G-workers" -n "$HC_NS" -o jsonpath='{.status.replicas}' 2>/dev/null; }
np_ok() { [[ $(np_cur) == "$NP_REPLICAS" ]]; }
if wait_until 1800 30 np_ok; then ok "NodePool $G-workers: $NP_REPLICAS/$NP_REPLICAS nodes"
else bad "NodePool $G-workers: $(np_cur)/$NP_REPLICAS nodes after 30 min — oc get vmi -n $HCP_NS; oc get nodepool $G-workers -n $HC_NS -o yaml"; fi
ver_ok() { [[ $(oc get "$HC" -n "$HC_NS" -o jsonpath='{.status.version.history[0].state}' 2>/dev/null) == Completed ]]; }
if wait_until 1800 30 ver_ok; then ok "hosted cluster version $(oc get "$HC" -n "$HC_NS" -o jsonpath='{.status.version.history[0].version}' 2>/dev/null) Completed"
else bad "hosted cluster version not Completed after 30 min — oc get $HC -n $HC_NS -o jsonpath='{.status.version}'"; fi
enc=$(oc get "$HC" -n "$HC_NS" -o jsonpath='{.spec.secretEncryption.type}/{.spec.secretEncryption.aescbc.activeKey.name}' 2>/dev/null)
[[ $enc == "aescbc/$G-etcd-encryption-key" ]] && ok "secretEncryption $enc (D6, SAT-23)" || bad "secretEncryption '$enc'"
oc get "$HC" -n "$HC_NS" -o yaml >"$ev/hostedcluster.yaml" 2>/dev/null
finish VZ-05
