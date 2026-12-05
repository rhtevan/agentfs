#!/bin/bash
# apply-monitoring-config.sh
# Apply cluster-monitoring-config with disk-saving Prometheus retention tuning for CRC.
# Safe to run repeatedly — oc apply is idempotent.
#
# enableUserWorkload (User Workload Monitoring) is always written explicitly:
#   ENABLE_UWM=true|false  sets it;
#   unset                  preserves the live value (so a re-run never turns
#                          UWM off behind another skill's back).

set -euo pipefail

LIVE=$(oc get cm cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}' 2>/dev/null || true)
UWM="${ENABLE_UWM:-}"
if [[ -z "$UWM" ]]; then
  grep -qE '^enableUserWorkload:[[:space:]]*true' <<<"$LIVE" && UWM=true || UWM=false
fi
[[ "$UWM" == true || "$UWM" == false ]] || { echo "ENABLE_UWM must be true or false" >&2; exit 2; }

echo "Applying cluster-monitoring-config with retention tuning..."

cat <<EOF | oc apply -f -
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-monitoring-config
  namespace: openshift-monitoring
data:
  config.yaml: |
    enableUserWorkload: $UWM
    prometheusK8s:
      retention: 24h
      retentionSize: "4GB"
      volumeClaimTemplate:
        spec:
          resources:
            requests:
              storage: 5Gi
      resources:
        requests:
          cpu: 100m
          memory: 512Mi
    alertmanagerMain:
      resources:
        requests:
          cpu: 10m
          memory: 64Mi
EOF

echo "✅ cluster-monitoring-config applied"
echo ""
echo "Settings:"
echo "  Prometheus retention:      24h  (default: 15d)"
echo "  Prometheus retentionSize:  4GB  (hard cap on TSDB disk usage)"
echo "  Prometheus PVC request:    5Gi"
echo "  Prometheus CPU request:    100m"
echo "  Prometheus memory request: 512Mi"
echo "  Alertmanager CPU request:  10m"
echo "  Alertmanager memory:       64Mi"
echo "  User Workload Monitoring:  $UWM"
