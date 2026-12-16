---
type: Hardware Specification
title: HPE DL385 Gen11 6-node OPP hub — hardware spec (parameterised)
description: Per-node hardware spec, slot map, derived sizing values and the Gate 2 fill-in table for the 6-node OPP hub, aligned with strategy.md Rev 8.2 (Model 1) — master Disks 4+ on LVMS, master bond1.220 shim for RBD, worker Disk 3 reserved, worker Disks 4+ ODF OSDs, migration VLAN on worker bond1.
tags: [hpe, dl385-gen11, openshift, odf, lvms, hardware, sizing, model-1]
timestamp: 2026-12-15T17:50:00-05:00
---

# Hardware specification — 6-node OPP hub

> **Authority.** [strategy.md](./strategy.md) Rev 8.2 (Model 1) is the
> guiding design ([DEC-13](./design-decisions.md#dec-13--model-1-topology),
> [DEC-17](./design-decisions.md#dec-17--hybrid-master-storage),
> [DEC-19](./design-decisions.md#dec-19--worker-disk-3-reserved)).
> This file is its parameterised hardware view. Where they disagree, the
> strategy wins and this file is out of date.
> The rule from the superseded DEC-02 that by-paths are **measured, never
> assumed** still holds.
> **No real site values here.** Values marked `<Gate 2>` are measured
> on the target during [SOP Part 2 G-02](./sop.md#25-g-02--hardware-path--nic-discovery-sat-02).
> Record them in the project-local params file, not in this bundle.

## 1. Platform (all 6 nodes)

| Item | Spec | SOP parameter | Notes |
|---|---|---|---|
| Server | HPE ProLiant DL385 Gen11 | — | Same model on all 6 nodes |
| CPU | 2× AMD EPYC 9654 (96c each, 192 cores per node) — **confirm against the BOM** | `CORES_PER_NODE` `<Gate 2>` | Drives subscription math (§4.1) |
| SMT | Enabled | — | BIOS |
| Virtualisation | AMD-V + IOMMU enabled | — | Required for OpenShift Virtualization on Nodes 4–6. G-02 checks the `svm` flag and AMD-Vi |
| SR-IOV | Only if needed | — | Not used by this SOP |
| RAM — Nodes 1–3 | 512–768 GB | `MASTER_RAM_GB` `<Gate 2>` | Control plane + infra (routers, monitoring, LokiStack, Quay, RHACM/MCE, ACS Central, GitOps/Pipelines controllers, LVMS, NHC/SNR, Ceph-CSI RBD node plugin). No Ceph daemons |
| RAM — Nodes 4–6 | 768 GB – 1.5 TB+ | `WORKER_RAM_GB` `<Gate 2>` | All of ODF (operators, Ceph daemons, NooBaa) + CNV + hosted control planes + guest VMs. Must absorb a drained peer (RISK-09) |
| BMC | HPE iLO 6 (Redfish) | `NODEn_BMC` | Virtual media boot of the agent ISO |
| Storage controller | Broadcom MR416i-p (tri-mode) in **mixed / HBA mode** | — | ⚠️ NVMe behind a tri-mode controller can show as **SCSI** (`sdX`, by-path `…-scsi-…`), not `nvme…`. G-02 decides the real paths |

## 2. Network

| Bond | Ports | Speed | Nodes | Use | MTU | Parameters |
|---|---|---|---|---|---|---|
| `bond0` | `ens1f0`, `ens1f1` (SFP28) | 10/25 GbE | 1–6 | Machine network, API/ingress VIPs, OVN, etcd raft (masters), hosted-cluster traffic (workers) | host 9000 / OVN 8900 | `BOND0_NIC_A/B`, `HOST_MTU`, `OVN_MTU` |
| `bond1` → `bond1.220` | `ens2f0`, `ens2f1` (QSFP28) | 25/100 GbE | **1–6** | ODF public network: Ceph pods via Multus (workers), host RBD traffic via `odf-pub-shim` (all nodes) | 9000 | `BOND1_NIC_A/B`, `ODF_VLAN` |
| `bond1` → `bond1.230` | same ports as `bond1` | 25/100 GbE | **4–6 only** | Live migration (`migration-network`, DEC-20). Shares the links with Ceph, so migration is capped | 9000 | `MIGRATION_VLAN_ID`, `MIGRATION_CIDR`, `MIGRATION_BW_PER_MIGRATION` |

Bond mode: 802.3ad, `lacp_rate=fast`, `miimon=100`,
`xmit_hash_policy=layer3+4`. The `xmit_hash_policy` on bond0 is review fix M17.
**Master `bond1` cabling gate (Rev 8.2).** The masters mount RBD volumes
(DEC-17), so their `bond1` ports **must be cabled** to the storage switch pair
with the ODF VLAN tagged (G-05 N4). G-02 records the master `bond1` MACs and
link speed. Without it the masters cannot reach Ceph and the RBD-backed
databases (Quay, ACS, RHACM search) cannot start there.

Bandwidth cap for live migration (DEC-20):
`MIGRATION_BW_PER_MIGRATION` × `MIGRATION_PARALLEL_NODE` ≤ 40 % of one `bond1`
member link. 25G: 512Mi × 2 ≈ 8.6 Gbit/s. 100G: may be raised after SAT-25.

ODF shim IPs (macvlan `odf-pub-shim` on `bond1.220`), **all six nodes**:

| Node | Role | Shim IP parameter | Example |
|---|---|---|---|
| Node 1–3 | master + infra (RBD client only) | `NODE1..3_SHIM_IP` | 192.168.252.1–.3/23 |
| Node 4–6 | worker + hypervisor + ODF + HCP | `NODE4..6_SHIM_IP` | 192.168.252.4–.6/23 |

## 3. Disk layout and front-bay slot map

| Bay | Disk | Nodes 1–3 (master + infra) | Nodes 4–6 (worker + hypervisor + storage) | Parameter |
|---|---|---|---|---|
| 1–2 | Disk 1+2 — NVMe, **HW RAID-1** (one logical drive) | RHCOS root | RHCOS root (`/var/lib/rook`, Ceph MON data, lives here) | `NODEn_ROOT_DEVICE_PATH` |
| 3 | Disk 3 — NVMe | `/var/lib/etcd` (partitioned by Ignition, first boot only) | **Reserved**, left raw — hosted-etcd fallback (DEC-19). Never an OSD | `ETCD_DEVICE_PATH` (masters) / `WORKER_RESERVED_DISK_PATH` (workers) |
| 4–8+ | Disks 4…8+ — JBOD, identical, 1.92 TB or 3.84 TB U.3 | **LVMS** device class `infra` → StorageClass `lvms-infra` (not default) | **ODF OSDs** (`LocalVolume` `local-nvme-osd` → `localblock`) | `MASTER_LVMS_PATHS` / `WORKER_OSD_PATHS`, `OSD_PER_NODE` |

Rules derived from this layout:

1. **Master Disk 3** must be named by `/dev/disk/by-path` in the Butane
   etcd config. Ignition runs on first boot only, so replacing it is a
   manual Day-2 procedure (H6).
2. **Master Disks 4+** are the only devices LVMS may use. Set
   `LVMCluster.spec.storage.deviceClasses[].deviceSelector.paths` to
   `MASTER_LVMS_PATHS` and the `infra` node selector. Without them, LVMS
   claims **every** free disk it can see.
3. **Worker OSD disks** (Disks 4+) must be the same model and size on every
   worker, `ROTA=0`, and inside the G-02 size window (§4.3). `OSD_PER_NODE` =
   number of entries in `WORKER_OSD_PATHS`. It feeds
   `StorageCluster.storageDeviceSets[].count`, the OSD count
   (3 × `OSD_PER_NODE`) and SAT-11/SAT-13.
4. **Worker Disk 3** (`WORKER_RESERVED_DISK_PATH`) is never listed in
   `WORKER_OSD_PATHS`. It does not have to match the OSD model. SAT-11 checks
   that it stays unclaimed.
5. The `LocalVolume` lists `WORKER_OSD_PATHS` explicitly (`devicePaths`) and
   uses the storage label, which only the workers carry. If the by-paths differ
   between workers, create one `LocalVolume` per worker. A `LocalVolumeSet` is
   not used: it selects by type and size and would claim Disk 3.

## 4. Derived values (compute from Gate 2 results)

### 4.1 Subscriptions

An OPP bare-metal subscription covers 1–2 sockets and up to 64 cores.

```
subs_per_node = ceil(CORES_PER_NODE / 64)
worker_subs   = 3 × subs_per_node
master_subs   = 0   # masters run control plane + permitted infra only (OI-07, confirmed in G-01)
                    # else 3 × subs_per_node  (MASTERS_EXEMPT=no)
```

| CPU (2 sockets) | Cores/node | Subs/node | Workers | + Masters if not exempt |
|---|---|---|---|---|
| 2× 9654 (96c) | 192 | 3 | **9** | +9 = 18 |
| 2× 64c SKU | 128 | 2 | 6 | +6 = 12 |
| 2× 32c SKU | 64 | 1 | 3 | +3 = 6 |

### 4.2 ODF usable capacity

With `OSD_PER_NODE = N` on each worker, 3 hosts, replica 3 and failure domain `host`:

```
raw_per_host    = N × OSD_SIZE
usable (logical)= raw_per_host                 # replica 3 across 3 hosts
safe_fill       = full_ratio(0.85) × (N-1)/N   # OSD-loss self-heal headroom
```

| N | safe fill of usable | Comment |
|---|---|---|
| 2 | 42.5 % | |
| 3 | 56.7 % | Strategy example: Disks 4, 5, 6 → 9 OSDs |
| 5 | 68.0 % | Disks 4–8 |
| 6+ | ≥ 70.8 % | |

⚠️ With 3 hosts and replica 3, Ceph **cannot** self-heal after it loses
a whole node. It runs degraded until the node comes back (RISK-04).
Hosted etcd (DEC-14) and every guest VM disk share this pool.

### 4.3 OSD size sanity window (G-02)

OSDs are selected by path (§3 rule 5), not by size. G-02 still checks every
`WORKER_OSD_PATHS` disk against `OSD_SIZE_MIN_TIB` / `OSD_SIZE_MAX_TIB`
(default 1–4 Ti) to catch a wrong path.

| Drive | Decimal | Binary | In 1–4 Ti window? |
|---|---|---|---|
| 1.92 TB | 1.92 TB | 1.75 TiB | ✅ |
| 3.84 TB | 3.84 TB | 3.49 TiB | ✅ |
| 7.68 TB | 7.68 TB | 6.98 TiB | ❌ G-02 fails. Raise `OSD_SIZE_MAX_TIB` |

G-02 also checks that `ROTA=0` on every OSD disk. Some controllers
report rotational=1 for SSDs; Ceph then tunes the OSD as an HDD.

### 4.4 LVMS capacity on the masters

```
vg_size_per_master   = sum(MASTER_LVMS_PATHS sizes)
thin_pool            = 0.90 × vg_size_per_master
provisionable        = thin_pool × overprovisionRatio(4)
worst-case master    = Prometheus 100Gi + Alertmanager 20Gi + LokiStack PVCs on that master
                       (LokiStack 1x.small PVC sizes are operator defaults — read them after PL-07)
                       Quay, ACS and RHACM search databases are on ODF RBD (DEC-17), not here
```

Size against the **written** data, not the provisionable figure.
Overprovisioning only defers the point where the thin pool fills.

## 5. Gate 2 fill-in table (copy to the project params file)

Fill one row per node from the G-02 discovery report. Every master
must have the same by-path in each column, and so must every worker.

| Node | Role | Cores | RAM GB | Root LD by-path | Disk 3 by-path | Disk 3 model/size | Disks 4+ by-path (list) | Size/ROTA | bond0 MACs | bond1 MACs + speed | svm/IOMMU |
|---|---|---|---|---|---|---|---|---|---|---|---|
| node-1 | master | | | | (etcd) | | (LVMS) | | | (cabled) | n/a |
| node-2 | master | | | | (etcd) | | (LVMS) | | | (cabled) | n/a |
| node-3 | master | | | | (etcd) | | (LVMS) | | | (cabled) | n/a |
| node-4 | worker | | | | (reserved) | | (OSD) | | | | |
| node-5 | worker | | | | (reserved) | | (OSD) | | | | |
| node-6 | worker | | | | (reserved) | | (OSD) | | | | |

Pass criteria are in [SOP G-02](./sop.md#25-g-02--hardware-path--nic-discovery-sat-02).
