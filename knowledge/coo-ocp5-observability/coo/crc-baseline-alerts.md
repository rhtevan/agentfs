---
type: Procedure
title: CRC Baseline Alerts and etcd Defragmentation on Single Node
description: Which alerts fire on a healthy CRC (OCP 5.0) with COO, logging, tracing and MCG installed, which are already silenced and by whom, and how to clear etcdDatabaseHighFragmentationRatio with a manual defrag (the etcd operator does not defragment single-node clusters).
tags: [crc, alerts, alertmanager, silences, etcd, defrag, single-node, triage]
timestamp: 2026-12-08T17:25:00-05:00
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
| `ODFCorePodRestarted` | warning | `ocs-metrics-exporter` and `odf-operator-controller-manager` restart (`ContainerStatusUnknown`) on each CRC stop/start; the rule counts restarts over **24 h** | Delivered; clears ~24 h after the last restart |
| `etcdDatabaseHighFragmentationRatio` | warning | See below | Delivered; needs a manual defrag |

Silences live in the `alertmanager-main-db` **emptyDir** (1 replica).
They survive a CRC stop/start (the pod object stays, 15 days old here),
but are lost when the pod is re-created, for example by a monitoring
upgrade. The owning skills re-create their silences when re-run.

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
  stop/start. The cause of the jump during stop/start was not isolated.
- Impact: disk waste only (quota 8 GiB, DB 3.6% of it). No urgency.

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
container restart. The alert left `ALERTS` within a minute. On a single
member the defrag blocks etcd reads and writes while it runs, so avoid
running it during a demo stage. Expect the alert to return after heavy
churn; repeat the defrag then.

`etcd-crc` shows `restarts=50` on OCP 5 CRC: that is 10 per container ×
5 containers, one per CRC boot, not a defrag effect. Check
`.status.containerStatuses[].state.running.startedAt` before blaming a
change.
