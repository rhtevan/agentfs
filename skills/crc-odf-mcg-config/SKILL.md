---
name: crc-odf-mcg-config
description: >
  install mcg, odf mcg standalone, object storage crc, noobaa
user-invocable: true
metadata:
  version: "1.4.0"
  model-tier: T3
  tags: [openshift, crc, odf, mcg, noobaa, object-storage, s3, obc]
---

# ODF Multicloud Object Gateway (MCG) Standalone on CRC

Provide supported S3-compatible object storage on single-node OpenShift Local
(CRC) by installing ODF and creating an MCG-only (NooBaa) StorageCluster.
Consumers (e.g. LokiStack in `crc-logging-config`) request buckets with an
ObjectBucketClaim on StorageClass `openshift-storage.noobaa.io`.

Verified on CRC 2.65.0 / OCP 5.0.0 with odf-operator v5.0.0-rhodf.

## Specification

| ID | Requirement | Verified by |
|----|-------------|-------------|
| S1 | `precheck` refuses when the CRC VM has < `MIN_FREE_GB` (80) GB free | `precheck` output |
| S2 | ODF installs with an **OwnNamespace** OperatorGroup in `openshift-storage` (odf-operator supports no AllNamespaces mode) from `redhat-operators/stable-5.0`; all non-copied CSVs `Succeeded` | `install --dry-run` CONVERGED |
| S3 | The `CSISnapshot` capability is enabled **only** with `CONFIRM=yes` (irreversible) | `snapshot-capability` exit 1 without CONFIRM |
| S4 | `mcg` refuses to run while `snapshot.storage.k8s.io` CRDs are missing, and never modifies a non-standalone StorageCluster | `mcg --dry-run` `!` line |
| S5 | StorageCluster `ocs-storagecluster` has `multiCloudGateway.reconcileStrategy: standalone`; NooBaa, BackingStore(s), StorageCluster all `Ready` | `mcg` output |
| S5a | NooBaa `spec.disableCoreHA: true` (one core pod) unless `MCG_CORE_HA=true` | `mcg --dry-run` shows `= NooBaa disableCoreHA=true` |
| S5b | `mcg` creates an idempotent 1-year Alertmanager silence for `ODFNodeMTULessThan9000` (`createdBy: crc-odf-mcg-config`; jumbo frames are irrelevant on single-node CRC); `teardown` expires only its own silence | `mcg --dry-run` `= silence` line |
| S5c | `mcg` replaces `ODFCorePodRestarted` (fires 24h after every VM boot) with `ODFCorePodCrashLooping` (same pods, `changes(restarts[1h]) > 2` for 10m): AlertRelabelConfig `odf-drop-core-pod-restarted` drops the original, AlertingRule `odf-core-pod-crashloop` adds the replacement, and a 1-year silence marks the original Silenced in the console; `teardown` removes all three | `mcg --dry-run` `= AlertRelabelConfig … + AlertingRule …` and `= silence ODFCorePodRestarted` lines |
| S6 | `obc-test` proves S3 PUT/GET/LIST/DELETE through an OBC and leaves no namespace behind | `obc-test` output |
| S7 | Every apply stage supports `--dry-run` with `DRY_RUN_RESULT=CONVERGED\|PENDING`; second runs are CONVERGED | dry-run after apply |
| S8 | `teardown` refuses while any OBC exists or without `CONFIRM=yes`; deletes Retained PVs | `teardown --dry-run` |
| S9 | `console-plugin` adds `odf-console` exactly once to `consoles.operator.openshift.io/cluster` `spec.plugins` with a `test`-guarded JSON patch (every existing plugin kept); never enables `odf-client-console`; waits for console rollout and clusteroperator `console` Available / not Degraded; `teardown` removes it | `console-plugin --dry-run` CONVERGED |

## Rules

1. Run `--dry-run` before every apply stage (AGENTS.md Rule 7).
2. `snapshot-capability` is **irreversible** (OpenShift cannot disable a
   capability; only `crc delete` resets it). Get explicit user approval, then
   run with `CONFIRM=yes`.
3. `teardown` deletes all bucket data. Get explicit approval; remove bucket
   consumers (LokiStack) first.
4. ODF is covered by an OpenShift Platform Plus / ODF subscription — using it
   is the user's call.
5. Report script output verbatim. Do NOT invent bucket names, CSV phases or
   status values that the script did not print.

## Prerequisites

- CRC running, logged in as `kubeadmin`, ≥ 80 GB free VM disk.
- Sizing (measured): **+4.6 cores / +10.5 GiB requests** with core HA disabled
  (+5.3 / +12 GiB with HA); actual use ≈ 0.1 core / 1.9 GiB.

## Workflow

Script: `bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh <stage> [--dry-run]`

| Stage | Does |
|-------|------|
| `precheck` | Connectivity, VM free disk ≥ `MIN_FREE_GB`, catalog entry |
| `install` | `openshift-storage` namespace, OwnNamespace OperatorGroup, `odf-operator` Subscription; waits for all CSVs (~2 min) |
| `snapshot-capability` | Enables `CSISnapshot` (CRC lacks it; ocs-operator crash-loops without it). `CONFIRM=yes` |
| `mcg` | MCG-standalone StorageCluster; waits NooBaa / BackingStore / StorageCluster Ready (~2 min); disables core HA (`MCG_CORE_HA=true` keeps it) |
| `console-plugin` | Enables the `odf-console` ConsolePlugin (Storage → Data Foundation, Storage cluster, Object storage pages); console pods roll out (~1 min) |
| `obc-test` | Temporary OBC + S3 round trip (`scripts/s3probe.py`), then cleanup |
| `status` | Read-only report |
| `teardown` | Removes `odf-console` from `spec.plugins`, MCG + ODF + namespace + Retained PVs. `CONFIRM=yes` |

### Step 1 — Pre-check

```bash
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh precheck
```

Done when: exit 0 with `✅ VM disk free: N GB (threshold 80 GB)` and `✅ Catalog: …`.
Non-zero exit → STOP. Report the output.

### Step 2 — Install ODF

```bash
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh install --dry-run
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh install
```

- Dry-run `CONVERGED` → skip the apply. `PENDING` → run the apply.
- Done when: `✅ CSVs Succeeded:` and the CSV table.

### Step 3 — Enable the snapshot capability (approval required)

```bash
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh snapshot-capability --dry-run
```

- `CONVERGED` → go to Step 4.
- `PENDING` → tell the user the change is irreversible (Rule 2). Ask for
  approval. After approval run:
  `CONFIRM=yes bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh snapshot-capability`

### Step 4 — Create the MCG

```bash
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh mcg --dry-run
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh mcg
```

Done when: exit 0 with NooBaa, BackingStore and StorageCluster `Ready`.

### Step 5 — Prove S3 and confirm convergence

```bash
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh obc-test
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh mcg --dry-run
```

Done when: `✅ S3 round trip (PUT/GET/LIST/DELETE) …`,
`✅ OBC and test namespace deleted` and `DRY_RUN_RESULT=CONVERGED`.

### Step 6 — Enable the ODF console plugin

```bash
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh console-plugin --dry-run
bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh console-plugin
```

- Dry-run `CONVERGED` → skip the apply. `PENDING` → run the apply.
- Tell the user the console pods roll out (a brief console outage) and to reload the browser.
- Done when: `✅ console rollout complete`, `✅ clusteroperator console Available, not Degraded/Progressing`
  and a second `--dry-run` prints `= console plugin odf-console enabled` / `DRY_RUN_RESULT=CONVERGED`.
- NEVER enable `odf-console` with `oc patch --type=merge` and a `plugins:` list — a merge patch
  replaces the whole list and disables every other console plugin.

## Consuming a bucket

```yaml
apiVersion: objectbucket.io/v1alpha1
kind: ObjectBucketClaim
metadata:
  name: loki-bucket
  namespace: openshift-logging
spec:
  generateBucketName: loki-bucket
  storageClassName: openshift-storage.noobaa.io
```

The OBC creates a ConfigMap (`BUCKET_HOST=s3.openshift-storage.svc`,
`BUCKET_PORT=443`, `BUCKET_NAME`) and a Secret (`AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`) with the OBC's name. The endpoint uses the service CA.

## Notes

- **CRC lacks the `CSISnapshot` capability** (`baselineCapabilitySet: None`).
  Without the `snapshot.storage.k8s.io` CRDs, ocs-operator times out syncing its
  `VolumeSnapshotClass` cache, exits 1 and crash-loops; noobaa-operator then stays
  at 0 replicas and NooBaa never appears.
- ODF 5.0 has **no StorageSystem**; operator Deployments stay at 0 replicas until
  a StorageCluster exists.
- ODF 5.0 defaults (not configurable through StorageCluster): default backing
  store **pv-pool 3 × 50Gi**, **2** noobaa-core replicas, **2** CNPG Postgres
  instances. On the hostpath StorageClass PVC sizes are not enforced (every PVC
  reports 239Gi) — disk use equals stored data.
- **Core HA standby is never Ready.** ODF 5.0 runs noobaa-core as 2 replicas
  with leader election (lease `noobaa-core-lease`); the standby does not open
  port 8080, fails its TCP readiness probe and makes
  `KubeStatefulSetReplicasMismatch` fire — noise for Incident Detection.
  `disableCoreHA: true` on the NooBaa CR survives ocs-operator reconciles
  (verified) and drops to one core pod.
- `PodDisruptionBudgetAtLimit` pends and then fires for PDB
  `noobaa-db-pg-cluster-primary` (CNPG, minAvailable 1 with one primary). This
  is by design, and **noobaa-operator silences it itself** (until year 3000,
  `createdBy: noobaa-operator`).
- `ODFNodeMTULessThan9000` (info) fires on CRC. The `mcg` stage silences it
  for 1 year. It stays in `cluster_health_components_map` with
  `silenced="true"`.
- `ODFCorePodRestarted` counts **any** container restart in a 24h window. Each `crc start` restarts every pod (`ContainerStatusUnknown`, exit 137), so with daily restarts it fires all the time, once per matching pod (`odf-operator-controller-manager`, `ocs-metrics-exporter`; MCG-only has no rook-ceph pods). The `mcg` stage replaces it with `ODFCorePodCrashLooping`: a boot adds 1 restart per container, a crash loop adds many. The rule uses `changes()`, because `increase()` extrapolates and can read 2 restarts as > 2. Backtest over a day with 2 boots: peak 1. Trade-off: slow restarts (about 1 per hour or slower) no longer alert.
- Use the fully qualified `alertingrules.monitoring.openshift.io` with `oc`. Loki also defines `AlertingRule`, and the bare short name resolves to `loki.grafana.com`.
- OBC cleanup: delete the OBC and wait for its Secret before deleting the
  namespace. Deleting the namespace first races the provisioner and orphans
  `objectbucket.io/finalizer` on the Secret.
- UBI9 `curl` 7.76.1 `--aws-sigv4` gets HTTP 403 from NooBaa (no
  `x-amz-content-sha256`); `s3probe.py` implements SigV4 with the Python stdlib.
- **ODF console pages are hidden after a CLI install.** OLM only registers ConsolePlugins
  (`odf-console` from odf-operator, `odf-client-console` from ocs-client-operator); only the
  OperatorHub UI install page adds a plugin to `spec.plugins`. odf-operator does not self-enable
  (unlike NetObserv, COO UIPlugins or Lightspeed). The `console-plugin` stage enables `odf-console`.
- **Enable `odf-console` only.** `odf-client-console` is for ODF *client* clusters (consuming a remote
  provider via StorageClient; none exists in MCG standalone) and registers the same nav ids
  (`odfdashboard`, `storage-object`) and `/odf/object-storage` routes — enabling both clashes.
  The stage warns if it finds `odf-client-console` enabled.

## Tests

| Test | Spec | Command (`setup.sh` = `bash ~/.agents/skills/crc-odf-mcg-config/scripts/setup.sh`) | Expected |
|:----:|:----:|---------|----------|
| T1 | S1 | `MIN_FREE_GB=100000 setup.sh precheck` | exit 1 (disk threshold refusal) |
| T2 | S2 | `setup.sh install --dry-run` after apply | OwnNamespace OperatorGroup `=`, `DRY_RUN_RESULT=CONVERGED` |
| T3 | S3 | `setup.sh snapshot-capability` without `CONFIRM` (capability missing) | exit 1, capability unchanged |
| T4 | S4 | `setup.sh mcg --dry-run` without snapshot CRDs | `!` line, no StorageCluster change |
| T5 | S5, S5a, S5b, S5c | `setup.sh mcg --dry-run` after apply | `= NooBaa disableCoreHA=true`, `= silence ODFNodeMTULessThan9000`, `= AlertRelabelConfig odf-drop-core-pod-restarted + AlertingRule odf-core-pod-crashloop …`, `= silence ODFCorePodRestarted`, `DRY_RUN_RESULT=CONVERGED` |
| T6 | S6 | `setup.sh obc-test` | `✅ S3 round trip …`, `✅ OBC and test namespace deleted` |
| T7 | S7 | every apply stage `--dry-run` after apply | `DRY_RUN_RESULT=CONVERGED` |
| T8 | S8 | `setup.sh teardown` with an OBC present, or without `CONFIRM` | exit 1, nothing deleted |
| T9 | S9 | `setup.sh console-plugin --dry-run` after apply; `oc get consoles.operator.openshift.io cluster -o jsonpath='{.spec.plugins}'` | `= console plugin odf-console enabled`, `DRY_RUN_RESULT=CONVERGED`; `odf-console` once, all prior plugins present |

T3 and T4 apply only on a cluster where the capability is still missing.
The capability is irreversible, so they are not repeatable on this CRC.

## Error Handling

| Situation | Script behaviour | Agent action |
|-----------|------------------|--------------|
| Not logged in, < `MIN_FREE_GB` free, or catalog entry missing | exit 1 at `precheck` | Report it |
| CSV or NooBaa / StorageCluster timeout | exit 1 with the failing condition | Report the `❌` line verbatim |
| `snapshot-capability` / `teardown` without `CONFIRM=yes` | exit 1, nothing changed | Get approval. Re-run with `CONFIRM=yes` |
| `teardown` while OBCs exist | exit 1, nothing deleted | Tear down the consumers first (crc-logging-config) |
| Alertmanager unreachable while silencing | `⚠️ could not create silence …`, stage continues | Report the warning; re-run `mcg` later |
| Re-run of any apply stage | Idempotent (`=` lines, `DRY_RUN_RESULT=CONVERGED`) | None |
| `console-plugin`: ConsolePlugin `odf-console` missing | exit 1 at the stage | Run `install` first |
| `console-plugin`: patch rejected (`test` op failed) | exit 1, list unchanged (another actor changed `spec.plugins` meanwhile) | Re-run the stage |
| `console-plugin`: rollout / clusteroperator timeout | exit 1 with the conditions | Report the `❌` line; inspect `oc get pods -n openshift-console` |
| Unknown stage | exit 2 (usage) | Fix the command |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| `ocs-operator` CrashLoopBackOff; `noobaa-operator` at 0 replicas | CRC lacks the `CSISnapshot` capability | Step 3 (approval required) |
| `noobaa-core-1` 0/1 Ready; `KubeStatefulSetReplicasMismatch` | The core-HA standby never opens port 8080 | `mcg` sets `disableCoreHA: true` (default) |
| `PodDisruptionBudgetAtLimit` for `noobaa-db-pg-cluster-primary` | CNPG design (minAvailable 1, one primary) | noobaa-operator silences it itself |
| `ODFNodeMTULessThan9000` firing | Jumbo frames check on single-node CRC | `mcg` silences it; re-run `mcg` |
| `ODFCorePodRestarted` firing (one per pod) after every `crc start` | The rule counts any restart in 24h; a VM boot restarts every pod | `mcg` replaces it with `ODFCorePodCrashLooping`; re-run `mcg` |
| `ODFCorePodCrashLooping` firing | An ODF core pod restarted more than 2 times in 1h (a real crash loop) | `oc logs -n openshift-storage <pod> --previous`; check events |
| `curl --aws-sigv4` gets HTTP 403 | UBI9 curl 7.76.1 omits `x-amz-content-sha256` | Use `scripts/s3probe.py` |
| No Storage → Data Foundation menu after install | `odf-console` not in `spec.plugins` (CLI install) | Step 6 (`console-plugin`); reload the browser |
| Duplicate "Data Foundation" / "Object storage" entries | `odf-client-console` enabled alongside `odf-console` | Remove `odf-client-console` from `spec.plugins` with a JSON patch (user approval) |
| Namespace stuck `Terminating`; Secret has `objectbucket.io/finalizer` | The namespace was deleted before its OBC | Delete the OBC first and wait for its Secret. Remove the finalizer only with user approval |

## Supporting Files

- scripts/setup.sh → stages `precheck`, `install`, `snapshot-capability`, `mcg`, `console-plugin`, `obc-test`, `status`, `teardown` (apply stages support `--dry-run`)
- scripts/s3probe.py → stdlib SigV4 S3 client used by `obc-test` (PUT/GET/LIST/DELETE)

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
