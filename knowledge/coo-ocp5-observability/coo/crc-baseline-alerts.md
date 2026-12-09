---
type: Procedure
title: CRC Baseline Alerts and etcd Defragmentation on Single Node
description: Which alerts fire on a healthy CRC (OCP 5.0) with COO, logging, tracing and MCG installed, which are silenced, dropped or replaced and by which skill, what to re-run after a new CRC cluster, why every CRC boot fragments etcd (etcdDatabaseHighFragmentationRatio, replaced on CRC by a >1 GiB variant) and how to defrag manually (the etcd operator does not defragment single-node clusters).
tags: [crc, alerts, alertmanager, silences, alertrelabelconfig, alertingrule, etcd, defrag, single-node, triage, new-cluster]
timestamp: 2026-12-09T14:55:00-05:00
---

# CRC Baseline Alerts and etcd Defragmentation on Single Node

Measured on CRC 2.65.0 (OCP 5.0.0, single node) on 2026-12-08, after a
CRC stop/start, with COO 1.5.5, Logging 6.7, the OpenTelemetry/Tempo
stack and ODF MCG standalone installed.

## Triage: check Alertmanager, not only Prometheus

Prometheus `ALERTS{}` lists an alert as `firing` even when an
Alertmanager silence suppresses it. Check what is actually delivered
before you add silences:

```bash
A="oc -n openshift-monitoring exec alertmanager-main-0 -c alertmanager -- amtool --alertmanager.url=http://localhost:9093"
$A alert query              # delivered (not silenced)
$A alert query --silenced   # suppressed
$A silence query            # who silenced what, until when
```

A triage that skipped this step added 4 duplicate silences on
2026-12-08 (expired the same day; the originals in the table below
remained).

## Baseline: alerts that fire on a healthy CRC

| Alert | Severity | Cause | State on CRC |
|-------|----------|-------|--------------|
| `Watchdog` | none | Always fires to prove the alert pipeline works | Delivered, expected |
| `AlertmanagerReceiversNotConfigured` | warning | CRC ships no Alertmanager receivers | Silenced (`goose`, 1 year) |
| `GoogleCloudExporterDeprecationWarning` | warning | Fixed notice: `csv_succeeded{name=~"opentelemetry-operator.*"} > 0` fires whenever the OTel operator is installed, whatever the collector exports | Silenced (`crc-tracing-config`, 1 year) |
| `ODFNodeMTULessThan9000` | info | 1500 MTU NIC; the check targets Ceph, CRC runs MCG only | Silenced (`crc-odf-mcg-config`, 1 year) |
| `PodDisruptionBudgetAtLimit` (`noobaa-db-pg-cluster-primary`) | warning | Single-replica NooBaa CNPG primary: `minAvailable: 1` → 0 allowed disruptions | Silenced by **noobaa-operator** itself (until year 3000) |
| `ClusterNotUpgradeable` | info | `Upgradeable=False`, reason `ClusterVersionOverrides`: CRC disables some operators through ClusterVersion overrides | Delivered, expected |
| `UpdateAvailable` | info | The update service recommends a newer OCP | Delivered, informational |
| `HighOverallControlPlaneMemory` | warning | `> 60 %` for 1 h, sized for 3 masters (N-1 headroom); measured 55–69 % on CRC with the stacks above. `ExtremelyHighIndividualControlPlaneMemory` (`> 90 %`) is the real guard | Dropped (AlertRelabelConfig `sno-drop-high-overall-cp-memory`) + silenced 1 year (`goose`) by `crc-post-setup-config` ≥ 1.6.0 Part 3 |
| `ODFCorePodRestarted` | warning | One alert per pod (`ocs-metrics-exporter`, `odf-operator-controller-manager`): each CRC boot restarts them (`ContainerStatusUnknown`), and the rule counts any restart over **24 h**. With daily restarts it fires every working day | Dropped (AlertRelabelConfig `odf-drop-core-pod-restarted`) + silenced 1 year, and replaced by `ODFCorePodCrashLooping` (> 2 restarts in 1 h, AlertingRule `odf-core-pod-crashloop`) by `crc-odf-mcg-config` ≥ 1.3.0 `mcg` |
| `etcdDatabaseHighFragmentationRatio` | warning | Each CRC boot fragments etcd; no auto-defrag on single node (see below) | Dropped (AlertRelabelConfig `sno-drop-etcd-high-fragmentation`) + silenced 1 year, and replaced by `etcdDatabaseHighFragmentationLarge` (< 50 % in use **and** DB file > 1 GiB, 10m; AlertingRule `sno-etcd-fragmentation-large`) by `crc-post-setup-config` ≥ 1.7.0 Part 3 |

Silences live in the `alertmanager-main-db` **emptyDir** (1 replica).
They survive a CRC stop/start (the pod object stays, 15 days old here),
but are lost when the pod is re-created, for example by a monitoring
upgrade. The owning skills re-create their silences when re-run.
`AlertRelabelConfig` and `AlertingRule` objects live in etcd: they survive
pod re-creation and stop/start, and are lost only on `crc delete`. When a
silence is lost, its Drop still stops delivery; only the console label
changes. Mechanisms and trade-offs:
[Tuning Platform Alerts on Single-Node OpenShift](./sno-alert-tuning.md).

## After `crc delete` + `crc start` (new cluster)

A new cluster has none of the tuning above. Re-run the owning skills (each is
idempotent and supports `--check` / `--dry-run`):

| Skill | Restores |
|-------|----------|
| `crc-post-setup-config` (all parts) | Monitoring and retention, system-reserved, console banner; Part 3: `AlertmanagerReceiversNotConfigured` silence, the `HighOverallControlPlaneMemory` Drop + silence, and the `etcdDatabaseHighFragmentationRatio` Drop + silence + `etcdDatabaseHighFragmentationLarge` rule |
| `crc-tracing-config` | `GoogleCloudExporterDeprecationWarning` silence |
| `crc-odf-mcg-config mcg` | `ODFNodeMTULessThan9000` silence; `ODFCorePodRestarted` Drop + silence + `ODFCorePodCrashLooping` rule |
| — | noobaa-operator re-creates its own `PodDisruptionBudgetAtLimit` silence |

After each daily boot (no re-run needed): `cnpg-controller-manager`
(NooBaa Postgres operator) exits 1 a few times with `unable to detect
OpenShift Security Context Constraints presence … the server is currently
unable to handle the request`. It starts before the API server is ready, then
recovers by itself. It is not covered by any ODF alert.

## etcdDatabaseHighFragmentationRatio

Rule: `in_use / db_total < 0.5` **and** `in_use > 100 MiB`, for 10 min.
etcd never shrinks its file by itself: deleted and superseded revisions
leave free pages until a defrag.

- The etcd operator's DefragController starts on CRC but logged no
  defrag, with `controlPlaneTopology: SingleReplica` and 59% of the file
  unused. On HA clusters it defragments at ≥45% fragmentation and
  ≥100 MB. That it skips single-node clusters (a defrag blocks the only
  member) is from code memory; the empty log is consistent with it.
- Growth measured: 197 MiB (50–58% in use) on 2026-12-07 after demo
  churn (namespaces created and deleted) → 292 MiB (38–40%) after a CRC
  stop/start.
- Impact: disk waste only (quota 8 GiB, DB 3.6% of it). No urgency.

### Why every CRC boot fragments etcd

A boot rewrites pod status, leases, endpoints, operator conditions and
events in a burst. etcd keeps each superseded revision until the
kube-apiserver compacts (every 5 min), so the in-use size spikes, the
file grows to hold the spike, and after compaction the file keeps its
size. Prometheus (`etcd_mvcc_db_total_size_in_bytes` and `…_in_use_…`,
30-min samples):

| Time | File (MiB) | In use (MiB) | Event |
|------|-----------:|-------------:|-------|
| 12-08 17:44 | 117 | 117 | Right after a manual defrag |
| 12-08 18:14–22:14 | 120 | 103–108 | 4 h of normal running: stable, no regrowth |
| 12-09 14:14 | 227 | 227 | 6 min after the next CRC start: boot burst |
| 12-09 14:44 | 250–263 | 118–124 | Compaction done → 47 % in use; alert active at 14:24 |

The same spike appears after the 12-08 start (in use 204 MiB, then
113). So the stock alert fires after nearly every boot, while churn
during a running session reuses the free pages. On CRC,
`crc-post-setup-config` ≥ 1.7.0 drops it and alerts only when the file
also exceeds 1 GiB (`etcdDatabaseHighFragmentationLarge`);
`etcdDatabaseQuotaLowSpace` (≥ 65 % of quota) and
`etcdExcessiveDatabaseGrowth` stay unchanged. A manual defrag is
optional: it reclaims about 130 MiB until the next boot.

### Manual defrag (measured)

```bash
oc -n openshift-etcd exec etcd-crc -c etcdctl -- sh -c '
  unset ETCDCTL_ENDPOINTS
  etcdctl --endpoints=https://localhost:2379 endpoint status -w table
  etcdctl --command-timeout=60s --endpoints=https://localhost:2379 defrag
  etcdctl --endpoints=https://localhost:2379 endpoint status -w table
  etcdctl --endpoints=https://localhost:2379 alarm list'
oc get --raw /readyz
```

Result on 2026-12-08: defrag **533 ms**, DB **306 MB → 115 MB** (in use
119 → 115 MB, not in use 62% → 1%), no alarms, `/readyz` ok, no etcd
container restart. Repeat on 2026-12-09, 40 min after a CRC start:
**617 ms**, **263 MB → 128 MB** (not in use 51% → 1%), no alarms,
`/readyz` ok, no container restart. The alert left `ALERTS` within a minute. On a single
member the defrag blocks etcd reads and writes while it runs, so avoid
running it during a demo stage. Without the CRC tuning, expect the alert after
every boot and after heavy churn; repeat the defrag then.

`etcd-crc` shows `restarts=50` on OCP 5 CRC: that is 10 per container ×
5 containers, one per CRC boot, not a defrag effect. Check
`.status.containerStatuses[].state.running.startedAt` before blaming a
change. The boot restart signature (`ContainerStatusUnknown`, exit 137) is
described in [Tuning Platform Alerts on Single-Node OpenShift](./sno-alert-tuning.md).
