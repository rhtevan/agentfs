#!/usr/bin/env bash
# D1-03 — KubeletConfigs: master systemReserved CHECK + Day-1 FALLBACK (strategy §5.3C, DEC-10, OI-01) and
# worker autoSizingReserved (strategy §5.3D, M12).
# The master object is a Day-0 manifest (D0-04). If ABI rendered it, the master pool does not roll here; if not
# (OI-01 answered "no"), this step applies the same object and the masters reboot once.
# Type: 🔧 (cluster) — the MCO reboots each affected node ONCE, one node per pool at a time.  --dry-run supported.
# Run it on an empty cluster (before Part 5) so the reboots cost nothing.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars MASTER_SYSRES_CPU MASTER_SYSRES_MEM
ev=$(evidence D1-03); man=$OPP_HOME/manifests/D1-03; mkdir -p "$man"
cat >"$man/master-system-reserved.yaml" <<EOF
apiVersion: machineconfiguration.openshift.io/v1
kind: KubeletConfig
metadata:
  name: master-system-reserved
spec:
  autoSizingReserved: false
  machineConfigPoolSelector:
    matchLabels:
      pools.operator.machineconfiguration.openshift.io/master: ""
  kubeletConfig:
    systemReserved:
      cpu: "$MASTER_SYSRES_CPU"
      memory: "$MASTER_SYSRES_MEM"
EOF
cat >"$man/worker-auto-reserved.yaml" <<'EOF'
apiVersion: machineconfiguration.openshift.io/v1
kind: KubeletConfig
metadata:
  name: worker-auto-reserved
spec:
  autoSizingReserved: true
  machineConfigPoolSelector:
    matchLabels:
      pools.operator.machineconfiguration.openshift.io/worker: ""
EOF
info "rendered $man/master-system-reserved.yaml and $man/worker-auto-reserved.yaml"
dry_check D1-03
need_pass D1-02

# OI-01 evidence: did the Day-0 manifest arrive at install time?
if oc get kubeletconfig master-system-reserved >/dev/null 2>&1; then
  info "OI-01: KubeletConfig master-system-reserved exists after install — Day-0 rendering works on this ABI build"; echo "OI-01=day0-rendered" >"$ev/oi-01.txt"
else
  info "OI-01: KubeletConfig master-system-reserved NOT present after install — applying the Day-1 fallback (masters roll once)"; echo "OI-01=day1-fallback" >"$ev/oi-01.txt"
fi
# Apply only what differs; remember which pools must roll.
roll=()
for f in master-system-reserved:master worker-auto-reserved:worker; do
  file=$man/${f%%:*}.yaml pool=${f##*:}
  if oc diff -f "$file" >"$ev/${f%%:*}.diff" 2>&1; then ok "${f%%:*} already applied"; continue; fi
  before=$(oc get mcp "$pool" -o jsonpath='{.spec.configuration.name}')
  if oc apply -f "$file" >/dev/null; then ok "${f%%:*} applied"; roll+=("$pool:$before"); else bad "oc apply $file"; fi
done

# Wait for each pool: new rendered config appears, then Updated=True (1 node at a time; 15-30 min per node).
for r in "${roll[@]}"; do pool=${r%%:*} before=${r##*:}
  for _ in $(seq 60); do now=$(oc get mcp "$pool" -o jsonpath='{.spec.configuration.name}'); [[ $now != "$before" ]] && break; sleep 10; done
  if [[ $now == "$before" ]]; then bad "mcp/$pool: no new rendered config after 10 min"; continue; fi
  info "mcp/$pool rolling to $now — waiting up to 3 h"
  if oc wait mcp/"$pool" --for=condition=Updated=True --timeout=3h >/dev/null; then ok "mcp/$pool updated"; else bad "mcp/$pool not updated (oc get mcp; oc get nodes)"; fi
done

for k in master-system-reserved worker-auto-reserved; do
  s=$(oc get kubeletconfig "$k" -o jsonpath='{.status.conditions[?(@.type=="Success")].status}')
  if [[ $s == True ]]; then ok "kubeletconfig/$k Success"; else bad "kubeletconfig/$k Success='$s'"; fi
done
# Verify the live kubelet config on every master (configz shows what the kubelet actually runs with).
for n in $MASTERS; do name=$(nv "$n" NAME)
  got=$(oc get --raw "/api/v1/nodes/$name/proxy/configz" | jq -r '.kubeletconfig.systemReserved | "\(.cpu) \(.memory)"')
  if [[ $got == "$MASTER_SYSRES_CPU $MASTER_SYSRES_MEM" ]]; then ok "$name systemReserved $got"; else bad "$name systemReserved '$got'"; fi
done
oc get nodes -o custom-columns=NAME:.metadata.name,CPU:.status.capacity.cpu,ALLOC_CPU:.status.allocatable.cpu,MEM:.status.capacity.memory,ALLOC_MEM:.status.allocatable.memory >"$ev/allocatable.txt"
info "capacity vs allocatable saved to $ev/allocatable.txt (input for SAT-18, Gate 5)"
finish D1-03
