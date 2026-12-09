---
type: Reference
title: Tuning Platform Alerts on Single-Node OpenShift (CRC)
description: Why some OpenShift platform alerts misfire on single-node clusters (HA-sized thresholds, restart counters across VM boots), the four tuning mechanisms (edit rule, silence, AlertRelabelConfig, AlertingRule) and where each acts, persistence, PromQL pitfalls (changes vs increase), and the oc AlertingRule short-name clash with Loki.
tags: [crc, single-node, sno, alerts, alertrelabelconfig, alertingrule, silences, promql, prometheus, alertmanager]
timestamp: 2026-12-08T22:25:00-05:00
---

# Tuning Platform Alerts on Single-Node OpenShift (CRC)

Measured on CRC 2.65.0 (OCP 5.0.0, single node, 48 GiB VM) on 2026-12-08.
For which alerts fire on CRC and who handles each one, see
[CRC Baseline Alerts](./crc-baseline-alerts.md).

## 1. Two ways platform alerts misfire on one node

### 1a. Thresholds sized for a 3-node control plane

Several platform rules assume three control-plane nodes. Check the topology
before treating such an alert as a capacity problem:

```bash
oc get infrastructure cluster -o jsonpath='{.status.controlPlaneTopology}'   # SingleReplica on CRC
```

`HighOverallControlPlaneMemory` (machine-config-operator rules, severity
warning) is the reference case:

| Property | Value |
|----------|-------|
| Condition | `(1 - (MemFree + Buffers + Cached) / MemTotal) * 100 > 60` over master nodes, `for: 1h` |
| Rationale (rule description) | With 3 masters, usage must stay near 2/3 so the survivors absorb one failed node (N-1 headroom) |
| On one node | No N-1 case exists: the node is master and worker, so all workloads count as "control plane" |
| Accounting bias | `SReclaimable` slab is counted as used: the rule read ~68 % while MemAvailable-based use was ~60 % |
| Real guard | `ExtremelyHighIndividualControlPlaneMemory`: same formula per instance, `> 90` for 45 m. On one node it measures the same thing as the overall rule |

Upstream state (checked 2026-12-08): the rule in
`openshift/machine-config-operator` `main` has no single-node condition.
Red Hat KB 6990527 notes that OCP 4.11+ control-plane components use more
memory, so the alert fires more often. KB 7059500 covers tuning it for false
positives. OCPBUGS-35831 (release-4.16) reports the sibling
`HighOverallControlPlaneCPU` as misleading on SNO. Whether it was fixed was
not verified.

Making the alert clear by itself would need ≥ 53 GiB of VM memory at the
measured 32 GiB use (more for peaks). Usually that is not practical on a
laptop host. See [CRC Host Memory & zram](../../crc-host-memory-zram/index.md).

### 1b. Restart counters across VM boots

A CRC VM boot restarts every container in place: the pod objects survive and
the kubelet starts new containers. The signature:

| Field | Value after a boot |
|-------|--------------------|
| `lastState.terminated.reason` | `ContainerStatusUnknown` |
| `exitCode` | `137` |
| `finishedAt` | empty |
| Spread | Cluster-wide (58 of 62 namespaces on the measured cluster) |

A crash shows `Error` / `OOMKilled` with a timestamp instead. Confirm boots
with `changes(node_boot_time_seconds[24h])`.

Because pod names persist, `kube_pod_container_status_restarts_total` keeps
the same series and steps +1 per boot. Prometheus keeps its TSDB across
boots, so the samples from before shutdown remain. A rule like
`changes(restarts[24h]) > 0` (`ODFCorePodRestarted`) therefore fires after
every boot. The duration below follows from the window arithmetic. It was
not measured over several days:

| Usage pattern | Alert duration after `crc start` |
|---------------|----------------------------------|
| Restarted without a long stop | ~24 h, renewed by the next restart → effectively permanent |
| Stopped overnight (downtime `D`) | ~`24 h − D`: clears around the time of the previous day's stop |
| Off for > 24 h | Does not fire: the sample from before shutdown is outside the window |

The alert is emitted **once per matching pod** (`sum by (pod, namespace)`),
so one boot can raise several identical-looking alerts.

## 2. The four tuning mechanisms

| Mechanism | Acts at | Persists | Can change threshold | Console shows |
|-----------|---------|----------|----------------------|---------------|
| Edit the shipped `PrometheusRule` | Prometheus rule | **No**: release-manifest-managed, reverted | — | — |
| Alertmanager silence | Alertmanager | Until `endsAt`, or until the `alertmanager-main-db` emptyDir is lost (pod re-created) | No | Silenced (expected; not verified in the UI) |
| `AlertRelabelConfig` (Drop) | Prometheus → Alertmanager hand-off | Cluster object in etcd: survives pod re-creation and stop/start; lost on `crc delete` | No (drops or relabels only) | **Still firing**: Prometheus evaluates the rule |
| `AlertingRule` | New Prometheus rule | Cluster object in etcd (as above) | **Yes**: write your own expression | Normal alert |

Notes:

- `AlertRelabelConfig` and `AlertingRule` (`monitoring.openshift.io/v1`)
  are accepted only in `openshift-monitoring`.
- cluster-monitoring-operator renders `AlertRelabelConfig`s into the secret
  `openshift-monitoring/alert-relabel-configs` (key `config.yaml`). The
  `prometheus k8s` CR references it through `additionalAlertRelabelConfigs`.
  Verify with `/api/v1/status/config` (`alert_relabel_configs`) and
  `/api/v1/status/runtimeinfo` (`reloadConfigSuccess`).
- Each `AlertingRule` is rendered into a `PrometheusRule` named
  `<name>-<hash>` in `openshift-monitoring`.
- Relabel regexes are fully anchored: a Drop on `ODFCorePodRestarted` does
  not match `ODFCorePodCrashLooping`.
- After a Drop, an alert that is already firing leaves Alertmanager within
  ~5 min (its last `endsAt`).
- Red Hat docs: when replacing a platform rule with an `AlertingRule`,
  silence the original to avoid conflicting alerts.

### Recommended combinations

| Situation | Combination |
|-----------|-------------|
| Rule meaningless on SNO, and a stronger guard already exists (`HighOverallControlPlaneMemory`) | Drop + 1-year silence (the silence only tidies the console) |
| Rule still catches real faults, but misfires on SNO (`ODFCorePodRestarted`) | Drop + replacement `AlertingRule` + silence |
| Temporary noise (one restart window, a demo) | Short silence only |

The CRC skills apply these: `crc-post-setup-config` Part 3 and
`crc-odf-mcg-config` `mcg` (see [CRC Baseline Alerts](./crc-baseline-alerts.md)).

## 3. Writing a reboot-proof restart rule

```promql
sum by (pod, namespace) (
  changes(kube_pod_container_status_restarts_total{pod=~"<pods>"}[1h])
) > 2          # for: 10m
```

- A boot adds exactly 1 restart per container; a crash loop adds several per
  hour. Two boots in under an hour (host reboot, then `crc start`) still
  stay ≤ 2. Backtest over a day with 2 boots: peak 1.
- Use `changes()`, not `increase()`. `increase()` extrapolates to the window
  edges, so 2 restarts can read as 2.0x and cross `> 2`. `changes()` counts
  whole counter steps.
- Backtest before applying:
  `max_over_time((<expr without threshold>)[24h:1m])`.
- Trade-off: slow restarts (about one per hour or slower) no longer alert.

## 4. Pitfall: `oc` short-name clash for AlertingRule

With the Loki operator installed, two `AlertingRule` kinds exist
(`loki.grafana.com/v1` and `monitoring.openshift.io/v1`). The bare
`oc get alertingrule/<name>` resolves to **Loki** and returns NotFound for a
platform rule. In scripts, use the fully qualified
`alertingrules.monitoring.openshift.io` (the same applies to
`alertrelabelconfigs.monitoring.openshift.io`). A teardown that used the bare
name silently skipped the rule.

# Citations

[1] [HighOverallControlPlaneMemory runbook](https://github.com/openshift/runbooks/blob/master/alerts/machine-config-operator/HighOverallControlPlaneMemory.md)
[2] [MCO prometheus rules (main)](https://github.com/openshift/machine-config-operator/blob/main/install/0000_90_machine-config_01_prometheus-rules.yaml)
[3] [openshift-docs: Modifying core platform alerting rules](https://github.com/openshift/openshift-docs/blob/main/modules/monitoring-modifying-core-platform-alerting-rules.adoc)
[4] [openshift-docs: Creating new alerting rules](https://github.com/openshift/openshift-docs/blob/main/modules/monitoring-creating-new-alerting-rules.adoc)
[5] [Red Hat KB 6990527](https://access.redhat.com/solutions/6990527), [KB 7059500](https://access.redhat.com/solutions/7059500) (subscriber content)
[6] [OCPBUGS-35831](https://redhat.atlassian.net/browse/OCPBUGS-35831)
