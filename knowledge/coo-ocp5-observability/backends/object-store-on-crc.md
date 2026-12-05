---
type: Decision
title: Object Storage for Loki on Single-Node CRC (MCG Standalone)
description: Options evaluated for S3-compatible storage on OpenShift Local (MinIO, MinIO AIStor, SeaweedFS/Garage, full ODF Ceph, MCG standalone), why ODF Multicloud Object Gateway standalone was chosen, and its resource and disk cost.
tags: [odf, mcg, noobaa, object-storage, minio, crc, capacity, decision, csisnapshot, obc]
timestamp: 2026-12-04T20:55:00-05:00
---

# Object Storage for Loki on Single-Node CRC (MCG Standalone)

## Options

| Option | Verdict | Reason |
|--------|---------|--------|
| MinIO community | Rejected | Repo says "THIS REPOSITORY IS NO LONGER MAINTAINED"; the community edition is distributed as source only |
| MinIO AIStor (`minio-object-store-operator`, Certified) | Rejected | Commercial licence |
| SeaweedFS / Garage | Rejected | Not supported by Red Hat |
| Full ODF (Ceph) | Not feasible | Monitor count enum is 3 or 5, the cluster is a single node, and there is no spare raw block device |
| **ODF MCG standalone** | **Chosen** | Supported S3 (NooBaa) on a PV-pool backing store; `mcg-operator` / `odf-operator` v5.0.0-rhodf (`stable-5.0`) |

ODF packages require a subscription (OpenShift Platform Plus / ODF
Essentials / ODF Advanced). Entitlement is the user's call.

## MCG standalone requests (upstream main; estimates)

| Pod | Request |
|-----|---------|
| noobaa-core | 999m / 4Gi (+100m / 256Mi sidecar) |
| noobaa-db (Postgres, CNPG in newer ODF) | 500m / 4Gi + **50Gi PVC** |
| noobaa-endpoint | 999m / 2Gi |
| pv-pool backing store agent | 999m / 1Gi each |
| metrics/blackbox/provider exporters | ~70m / ~430Mi |
| operators | ~1 CPU / 2–3Gi (estimate) |
| **Total** | **~4.6 cores / ~14 GiB** |

## CRC capacity (cpus 40, memory 48Gi, disk 240G)

Before MCG: requests 5.3 cores (13%) / 15Gi (32%). After MCG (projected):
~10 cores (25%) / ~29Gi (63%). **Disk is the tight constraint.** The VM had
65 GB of 257 GB used. The hostpath StorageClass does not enforce PVC size,
and its reclaim policy is `Retain`, so PV data stays on disk after
deletion. Teardown must remove PVs explicitly.

## Agreed parameters

PV-pool backing store 25Gi, an ObjectBucketClaim for Loki, and a hard
pre-check of **≥ 80 GB free VM disk** before installing ODF or Loki.

## Measured on CRC (ODF 5.0.0-rhodf, 2026-12-04)

| Item | Result |
|------|--------|
| Install path | `odf-operator` Subscription (OwnNamespace) → StorageCluster `multiCloudGateway.reconcileStrategy: standalone`. There is no StorageSystem in 5.0, and operator Deployments stay at 0 replicas until a StorageCluster exists |
| Blocker | CRC has `baselineCapabilitySet: None` without **CSISnapshot**. ocs-operator times out waiting for its `VolumeSnapshotClass` cache, exits 1 and crash-loops, and noobaa-operator stays at 0. Fix: enable the CSISnapshot capability (irreversible), which took about 40 s |
| Defaults | Default backing store is pv-pool **3 × 50Gi**, with **2** noobaa-core and **2** CNPG Postgres instances. StorageCluster cannot change them |
| Requests | **+5.3 cores / +12.0 GiB** (node 14%→27% CPU, 33%→59% memory) |
| Actual use | ≈ 0.12 core / 1.9 GiB |
| Disk | 66.5 → 75.5 GB. Hostpath PVCs all report 239Gi, so the planned 25Gi cap is not enforceable |
| S3 | `s3.openshift-storage.svc:443` (service CA); OBC StorageClass `openshift-storage.noobaa.io` |

### Gotchas

- **OBC finalizer race:** deleting the namespace that holds an OBC can
  orphan `objectbucket.io/finalizer` on the OBC Secret (the provisioner hits
  "object has been modified" and the OBC then vanishes). Delete the OBC
  first, wait for its Secret to go, then delete the namespace.
- UBI9 `curl` 7.76.1 `--aws-sigv4` gets **HTTP 403** from NooBaa because it
  does not send `x-amz-content-sha256` (added in curl 7.86). A Python
  stdlib SigV4 client works.
- **noobaa-core HA standby is never Ready:** ODF 5.0 runs 2 core replicas
  with leader election (lease `noobaa-core-lease`). The standby keeps port
  8080 closed, so its TCP readiness probe fails and
  `KubeStatefulSetReplicasMismatch` fires, which shows up as a permanent
  storage incident in Incident Detection. Fix: `NooBaa.spec.disableCoreHA:
  true`, which survives ocs-operator reconciles. It leaves one core pod and
  saves about 0.7 core / 1.5 GiB of requests.
- `PodDisruptionBudgetAtLimit` pends and then fires for the CNPG PDB
  `noobaa-db-pg-cluster-primary` (minAvailable 1, one primary). This is by
  design and expected noise.
