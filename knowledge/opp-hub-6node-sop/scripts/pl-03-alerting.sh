#!/usr/bin/env bash
# PL-03 — hub + hosted early-warning AlertingRule (strategy §10.1: 5 rules — Rev 8.2 adds MasterIOPressureHigh for
# RISK-11, RBD on the masters; S6) and optional external Watchdog receiver (M9). SAT-19 is not used in Model 1: the rule
# check here is the §10.1 early-warning check.
# Type: 🔧 (cluster; adds an AlertingRule; with WATCHDOG_WEBHOOK_URL set, replaces the STOCK Alertmanager config).
# --dry-run supported.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/pl-lib.sh"
ev=$(evidence PL-03); man=$OPP_HOME/manifests/PL-03; mkdir -p "$man"
NS=openshift-monitoring; RULES='^(EtcdFsyncLatencyHighEarlyWarning|EtcdBackendCommitLatencyHighEarlyWarning|HostedEtcdFsyncLatencyHigh|MasterCPUPressureHigh|MasterIOPressureHigh)$'
cat >"$man/alertingrule.yaml" <<'EOF'
apiVersion: monitoring.openshift.io/v1
kind: AlertingRule
metadata:
  name: hub-early-warning-rules
  namespace: openshift-monitoring
spec:
  groups:
  - name: hub.latency.rules
    rules:
    - alert: EtcdFsyncLatencyHighEarlyWarning
      expr: |
        histogram_quantile(0.99, sum by (instance, le) (
          rate(etcd_disk_wal_fsync_duration_seconds_bucket{job="etcd", namespace="openshift-etcd"}[5m])
        )) > 0.01
      for: 10m
      labels:
        severity: warning
      annotations:
        summary: "Hub etcd WAL fsync p99 exceeded 10ms threshold on {{ $labels.instance }}"
        description: "High disk write latency detected on dedicated master etcd NVMe drive. Review controller queue depth."
    - alert: EtcdBackendCommitLatencyHighEarlyWarning
      expr: |
        histogram_quantile(0.99, sum by (instance, le) (
          rate(etcd_disk_backend_commit_duration_seconds_bucket{job="etcd", namespace="openshift-etcd"}[5m])
        )) > 0.025
      for: 10m
      labels:
        severity: warning
      annotations:
        summary: "Hub etcd backend commit p99 exceeded 25ms threshold on {{ $labels.instance }}"
        description: "Hub etcd database commit latency is elevated. Check database size or competing I/O."
    - alert: HostedEtcdFsyncLatencyHigh
      expr: |
        histogram_quantile(0.99, sum by (namespace, pod, le) (
          rate(etcd_disk_wal_fsync_duration_seconds_bucket{namespace=~"clusters-.*"}[5m])
        )) > 0.01
      for: 10m
      labels:
        severity: warning
      annotations:
        summary: "Hosted etcd WAL fsync p99 exceeded 10ms in {{ $labels.namespace }}/{{ $labels.pod }}"
        description: "Hosted etcd runs on ODF RBD. Check Ceph latency and bond1 utilisation."
    - alert: MasterCPUPressureHigh
      expr: |
        rate(node_pressure_cpu_waiting_seconds_total[5m])
          * on(instance) group_left()
        label_replace(kube_node_role{role="master"}, "instance", "$1", "node", "(.+)")
        > 0.2
      for: 10m
      labels:
        severity: warning
      annotations:
        summary: "Master node CPU PSI stall exceeds 20% waiting threshold on {{ $labels.instance }}"
        description: "Processes on master node experiencing CPU starvation. Check secondary infra workloads against 40% headroom."
    - alert: MasterIOPressureHigh
      expr: |
        rate(node_pressure_io_stalled_seconds_total[5m])
          * on(instance) group_left()
        label_replace(kube_node_role{role="master"}, "instance", "$1", "node", "(.+)")
        > 0.1
      for: 10m
      labels:
        severity: warning
      annotations:
        summary: "Master I/O PSI full stall above 10% on {{ $labels.instance }}"
        description: "Tasks on a master are stalled on I/O. Check RBD mounts on the master and Ceph health (RISK-11)."
EOF
if [[ -n ${WATCHDOG_WEBHOOK_URL:-} ]]; then
  # OCP 4.x stock Alertmanager config + Watchdog → external webhook every 5 min (dead-man's switch, M9).
  ( umask 077; cat >"$man/alertmanager.yaml" <<EOF
global:
  resolve_timeout: 5m
inhibit_rules:
- equal: [namespace, alertname]
  source_matchers: ["severity = critical"]
  target_matchers: ["severity =~ warning|info"]
- equal: [namespace, alertname]
  source_matchers: ["severity = warning"]
  target_matchers: ["severity = info"]
- equal: [namespace]
  source_matchers: ["alertname = InfoInhibitor"]
  target_matchers: ["severity = info"]
receivers:
- name: Default
- name: Watchdog
- name: Critical
- name: "null"
- name: external-watchdog
  webhook_configs:
  - url: "$WATCHDOG_WEBHOOK_URL"
    send_resolved: false
route:
  group_by: [namespace]
  group_interval: 5m
  group_wait: 30s
  receiver: Default
  repeat_interval: 12h
  routes:
  - matchers: ["alertname = Watchdog"]
    receiver: external-watchdog
    repeat_interval: 5m
  - matchers: ["alertname = InfoInhibitor"]
    receiver: "null"
  - matchers: ["severity = critical"]
    receiver: Critical
EOF
  )
  info "rendered $man/alertingrule.yaml and $man/alertmanager.yaml (mode 0600: holds the webhook URL)"
else rm -f "$man/alertmanager.yaml"; info "rendered $man/alertingrule.yaml (WATCHDOG_WEBHOOK_URL empty: no external Watchdog)"; fi
dry_check PL-03
need_pass PL-02

# 1. AlertingRule → generated PrometheusRule with a literal "$1" → 5 rules healthy in Prometheus (≤ 5 min). Strategy §10.1.
oc apply -f "$man/alertingrule.yaml" >"$ev/apply.txt" 2>&1 && ok "AlertingRule hub-early-warning-rules applied" || { bad "apply AlertingRule (see $ev/apply.txt)"; finish PL-03; }
syntax=false; loaded=0; deadline=$((SECONDS + 300))
while :; do
  pr=$(oc get alertingrule hub-early-warning-rules -n "$NS" -o jsonpath='{.status.prometheusRule.name}' 2>/dev/null)
  if [[ -n $pr ]] && oc get prometheusrule "$pr" -n "$NS" -o json 2>/dev/null \
       | jq -e '.spec.groups[].rules[] | select(.alert=="MasterCPUPressureHigh") | .expr | contains("\"$1\"")' >/dev/null; then
    syntax=true
    loaded=$(oc exec -n "$NS" prometheus-k8s-0 -c prometheus </dev/null -- curl -s http://localhost:9090/api/v1/rules 2>/dev/null \
      | jq --arg r "$RULES" '[.data.groups[].rules[] | select(.health=="ok") | select(.name | test($r))] | length' 2>/dev/null)
    [[ ${loaded:-0} == 5 ]] && break
  fi
  ((SECONDS < deadline)) || break; sleep 15
done
[[ $syntax == true ]] && ok "generated PrometheusRule '$pr' keeps the literal \$1" || bad "generated PrometheusRule missing or \$1 was expanded (pr='${pr:-none}')"
[[ ${loaded:-0} == 5 ]] && ok "§10.1: exactly 5 early-warning rules loaded with health ok" || bad "§10.1: ${loaded:-0}/5 early-warning rules loaded with health ok"
info "HostedEtcdFsyncLatencyHigh has no series until a hosted cluster exists (Part 9); SAT-24 measures it under load (Part 10)"

# 2. S6: both PSI rules have data for every master (psi=1 from D0-04 + node-exporter pressure collector).
for m in cpu_waiting:MasterCPUPressureHigh io_stalled:MasterIOPressureHigh; do
  q="count(node_pressure_${m%%:*}_seconds_total * on(instance) group_left() label_replace(kube_node_role{role=\"master\"},\"instance\",\"\$1\",\"node\",\"(.+)\"))"
  c=$(prom_query "$q")
  [[ ${c:-0} == 3 ]] && ok "PSI ${m%%:*} series present for 3/3 masters" || bad "PSI ${m%%:*} series for ${c:-0}/3 masters — ${m#*:} can never fire"
done

# 3. M9: external Watchdog (optional).
if [[ -z ${WATCHDOG_WEBHOOK_URL:-} ]]; then
  info "M9 not configured: no external dead-man's switch. If the hub (and its monitoring) dies, nothing outside notices — record this as an accepted risk or set WATCHDOG_WEBHOOK_URL"
else
  oc extract secret/alertmanager-main -n "$NS" --keys=alertmanager.yaml --to=- >"$ev/alertmanager.before.yaml" 2>/dev/null; chmod 600 "$ev/alertmanager.before.yaml"
  if cmp -s "$ev/alertmanager.before.yaml" "$man/alertmanager.yaml"; then info "Alertmanager config already equals the rendered file"
  elif grep -q '_configs:' "$ev/alertmanager.before.yaml"; then
    bad "Alertmanager config is customised (has receivers with *_configs) — merge the external-watchdog receiver and route from $man/alertmanager.yaml by hand. Backup: $ev/alertmanager.before.yaml"
  elif oc set data secret/alertmanager-main -n "$NS" --from-file=alertmanager.yaml="$man/alertmanager.yaml" >/dev/null 2>"$ev/set-data.txt"; then
    ok "Alertmanager config replaced (undo: oc set data secret/alertmanager-main -n $NS --from-file=alertmanager.yaml=$ev/alertmanager.before.yaml)"
  else bad "oc set data secret/alertmanager-main (see $ev/set-data.txt)"; fi
  if grep -q external-watchdog <(oc extract secret/alertmanager-main -n "$NS" --keys=alertmanager.yaml --to=- 2>/dev/null); then
    deadline=$((SECONDS + 420)); sent=0
    while :; do
      rl=$(prom_query 'min(alertmanager_config_last_reload_successful{namespace="openshift-monitoring"})')
      sent=$(prom_query 'sum(alertmanager_notifications_total{namespace="openshift-monitoring",integration="webhook"})')
      [[ $rl == 1 && ${sent%.*} -gt 0 ]] 2>/dev/null && break
      ((SECONDS < deadline)) || break; sleep 30
    done
    failed=$(prom_query 'sum(alertmanager_notifications_failed_total{namespace="openshift-monitoring",integration="webhook"})')
    [[ ${rl:-0} == 1 ]] && ok "Alertmanager reloaded the config" || bad "Alertmanager config reload not successful (alertmanager_config_last_reload_successful=${rl:-none})"
    if [[ ${sent%.*} -gt 0 && ${failed%.*} == 0 ]] 2>/dev/null; then ok "M9: Watchdog delivered to the external webhook (sent=${sent%.*}, failed=0)"
    else bad "M9: webhook sent=${sent:-0} failed=${failed:-?} — check the URL and egress from Nodes 1-3"; fi
  fi
fi
finish PL-03
