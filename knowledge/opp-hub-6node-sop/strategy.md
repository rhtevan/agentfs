---
type: Source Design
title: 6-node OPP hub cluster strategy — Rev 8.2 (Model 1, hybrid master storage)
description: Guiding design for the whole bundle. Model 1 — Nodes 1–3 master + infra (control plane and OPP platform services; local LVMS for replicated/TSDB data, ODF RBD consumers for single-replica databases), Nodes 4–6 worker + hypervisor + all of ODF + hosted control planes (hosted etcd on ODF RBD) + tenant workloads. Rev 8.2 records the 2026-12-15 placement and storage review.
tags: [source-design, openshift, odf, hcp, lvms, acs, logging, model-1, rev8]
timestamp: 2026-12-16T16:10:00-05:00
---

# 6-Node OpenShift Platform Plus (OPP) Hub Cluster Strategy

## OpenShift 4.22 (EUS) Baseline, Built to Carry Forward to OpenShift 5.0

**Document Revision:** 8.2 (Model 1 — Master/Infra + Worker/Hypervisor/Storage, hybrid master storage)

**Status:** **DRAFT — pending re-sign-off.** Rev 8.0 was signed off but contained
build-blocking defects and a topology error (Appendix H). Rev 8.1 fixed them.
Rev 8.2 records the 2026-12-15 placement and storage review (Appendix J). Rev 8.2
must be signed off before field execution. OI-11 is closed (2026-12-15): the CSI
node plugin on masters follows Red Hat KCS procedures (OI-13), and the owner
accepts the Multus client part as risk (**RISK-11**); it no longer blocks sign-off.

**Role in the bundle:** This document is the guiding design. The design
decisions, hardware spec, review findings, SOP and scripts in this bundle are
derived from it. Where they disagree with it, they are out of date until rebased.

### Revision History

| Rev | Date | Change |
| --- | --- | --- |
| 8.0 | 2026-12-15 | Received as signed off. Model 1 with Nodes 1–3 as pure control plane |
| 8.1 | 2026-12-15 | Owner clarification: Nodes 1–3 are **master + infra**. Hosted etcd on **ODF RBD**. Ceph daemons on workers (D1). Master infra PVCs on **local disks** via LVMS (D2). **All** worker data disks, Disk 3 included, are ODF OSDs (D3). Review defects X1–X8 fixed. Full list in Appendix H. Hosted etcd storage investigation and its fallback criteria added (Appendix I). Carried-over review findings fixed: hub etcd encryption (§5.6), exactly one default StorageClass (§6.2E), backup set (§11.3), `etcd-perf` without `:Z` (SAT-14) |
| 8.2 | 2026-12-15 | Placement and storage review (Appendix J). Name back to **Model 1**. **All of ODF on Nodes 4–6** (operators included). **Hybrid master storage:** single-replica databases on ODF RBD, replicated/TSDB data on LVMS; masters become **RBD consumers** (CSI RBD node plugin + `odf-pub-shim`). Cluster default StorageClass → `ocs-storagecluster-ceph-rbd`. Worker **Disk 3 reserved** (hosted-etcd fallback), OSDs on Disks 4+ (supersedes D3). Live-migration VLAN `bond1.230` with a bandwidth cap. Fencing (NHC + SNR). New platform services on masters: ACS, Logging (LokiStack), GitOps, Pipelines. SAT-25 and SAT-26 added. HCP and hosted etcd on ODF RBD on the workers reaffirmed. Same-day errata: OI-13 closed (KCS 6110221, 7144083, 6408481); OI-11 closed as owner-accepted risk under RISK-11 (Multus client part) — no longer blocks sign-off; OI-14 closed (4.22 index + bundle CRD check; Loki/Logging channel `stable-6.7`) |
| 8.2 errata | 2026-12-16 | Corrections from CRC (OCP 5.0) read-back tests; no design change. **R11** §7.1, §8.4: hub add-on agents need an `AddOnDeploymentConfig` with the master tolerations, and the `multicluster-engine` namespace needs the infra node selector (`hcp-cli-download`). **R12** §8.8, §8.9: CLI installs do not enable the GitOps / Pipelines console plugins; enable them. **R13** §8.8: `GitopsService` also needs `spec.nodeSelector` (`runOnInfra` does not place `gitops-plugin`). **R15** Appendix A query 4 aggregates per node (`avg by (instance)`). Abbreviations spelled out at first use, Appendix K added. Pod-count note (masters, §2). New open items OI-16 (RHACM backup S3 target) and OI-17 (SAT-24 load profile). SOP-only findings (R14 dependency allowlist, R16 data-disk wipe on repeated installs) need no strategy change. Validation limits recorded in Appendix J.1 |

### Naming

**Model 1** is the name of this topology: Nodes 1–3 master + infra, Nodes 4–6
worker + hypervisor + storage. Rev 8.1 used the label "Model 1-CI"; Rev 8.2 drops it.
Model 1 here is not the "Model 1 — separate infra" of the earlier Rev 6 decision
record (DEC-01), and it is not the Rev 8.0 text, which removed infra from the masters.

---

## Executive Summary & Architecture Decisions

1. **Topology (Model 1):** Nodes 1–3 are **master + infra** nodes. They run the
   OpenShift control plane plus the OPP (OpenShift Platform Plus) platform services: Ingress routers,
   platform monitoring, platform logging (LokiStack), Red Hat Quay, the RHACM (Red Hat Advanced Cluster Management for Kubernetes)/MCE (multicluster engine for Kubernetes)
   hub, ACS (Red Hat Advanced Cluster Security for Kubernetes) Central, the OpenShift GitOps and Pipelines controllers, LVMS (Logical Volume Manager Storage) and the
   NHC (Node Health Check)/SNR (Self Node Remediation) controllers. Nodes 4–6 are **worker + hypervisor + storage** nodes. They
   run **all of ODF** (OpenShift Data Foundation; operators, every Ceph daemon, NooBaa, CSI (Container Storage Interface) controllers, OSDs (Ceph object storage daemons)),
   OpenShift Virtualization, the Hosted Control Planes, MetalLB and the tenant
   workloads (hosted-cluster VMs (virtual machines) and direct pods).
2. **Masters are ODF consumers, never storage nodes:** No Ceph daemon or OSD runs
   on Nodes 1–3, so the old co-located-storage waiver (SAT-01 (Site Acceptance Test) / RISK-01 (Risk Register entry, Appendix D)) stays
   retired. The masters run only the **Ceph-CSI RBD (RADOS Block Device) node plugin** and the
   `odf-pub-shim` host interface, so they can mount RBD volumes. ODF documents
   ODF PVCs (persistent volume claims) on control-plane nodes as *"not recommended"*. This design accepts
   that as **RISK-11** with mitigations (§6.5). Running the CSI node plugin on
   masters follows a Red Hat KCS (Knowledge-Centered Service article) procedure (KCS 6110221; on ODF 4.19+ through the
   per-driver `Driver` CR (custom resource), KCS 7144083 and 6408481). Masters as clients on the
   Multus public network have no explicit Red Hat statement; the owner accepts
   that as part of RISK-11 (**OI-11** (open item, Appendix G) closed, owner-accepted).
3. **Hub etcd protection:** `/var/lib/etcd` on Nodes 1–3 sits on a dedicated
   NVMe (Non-Volatile Memory Express; Disk 3), partitioned at Day-0, shared with nothing else and never on Ceph.
4. **Hybrid master storage (§6.4):** Data that the application already replicates,
   or TSDB (time-series database) churn, stays on **local LVMS** (`lvms-infra`, master Disks 4+):
   Prometheus, Alertmanager, LokiStack. **Single-replica databases** use **ODF RBD**
   so they can move to another master: Quay PostgreSQL, Clair PostgreSQL, ACS
   Central DB (database), ACS Scanner V4 DB and the RHACM search database. Object data
   (Quay blobs, Loki chunks) uses NooBaa S3 (Amazon S3-compatible object storage API). The cluster default StorageClass is
   `ocs-storagecluster-ceph-rbd`. `lvms-infra` is used only when named.
5. **Hosted etcd on ODF:** Each hosted cluster's etcd runs as pods in its hosted
   control-plane namespace (`clusters-<guest>`) on Nodes 4–6, with PVCs on ODF
   Ceph RBD (`ocs-storagecluster-ceph-rbd`). SAT-24 gates its latency. The
   fallback is LVMS on the **reserved worker Disk 3** (§9.2, Appendix I).
6. **Subscriptions:** The Red Hat Self-managed OpenShift subscription guide lists
   Quay, ODF, RHACM, ACS, GitOps, Pipelines, OpenShift Observability and hosted
   control planes as infrastructure workloads. Consuming ODF storage does not change
   what a workload is, so Nodes 1–3 need no subscription, **provided** they run no
   tenant pods and the infra services serve cluster operations (OI-07). Nodes 4–6
   carry **9 OPP bare-metal subscriptions** (3 × 192-core servers).
7. **Master maintenance has no Ceph daemon handling:** No `noout` or MON (Ceph monitor daemon) timeout
   step is needed for a master (SAT-20). Draining a master moves its RBD-backed
   databases to another master. LVMS-backed replicas run at 1/2 until it returns.
8. **Worker maintenance is Ceph-aware:** Draining a worker puts Ceph into
   `active+degraded` (2/3 replicas). The ODF/Rook disruption manager sets a
   scoped `noout` on the drained host (SAT-21). Live migration uses a dedicated
   VLAN (virtual LAN; `bond1.230`) with a bandwidth cap, because it shares `bond1` with Ceph
   (RISK-12, SAT-25).
9. **Fencing for unplanned failures:** A crashed node keeps its RWO (ReadWriteOnce access mode) RBD volumes
   attached until it is fenced. NodeHealthCheck + Self Node Remediation apply the
   out-of-service taint so the volumes re-attach elsewhere (§8.10, SAT-26). A manual
   out-of-service runbook is the fallback.

---

# PART 1 OF 10: Architecture & Deployment Topology

## 1. Executive Summary & Architecture Overview

This document specifies the deployment architecture and Site Acceptance Test
(SAT) protocol for a **6-node OpenShift Platform Plus (OPP) Hub Cluster** on
bare-metal **HPE (Hewlett Packard Enterprise) ProLiant DL385 Gen11** servers (dual-socket AMD EPYC 9654,
192 physical cores per server, all-NVMe storage).

The cluster is an enterprise **Infrastructure, Virtualization, and Management Hub**:

* **Core OpenShift Container Platform (OCP):** resilient control plane and base orchestration.
* **OpenShift Data Foundation (ODF) Essentials:** block (Ceph RBD), shared file
  (CephFS) and object (NooBaa) storage. All ODF components run on Nodes 4–6.
  Nodes 1–3 consume RBD only.
* **LVM (Logical Volume Manager) Storage (LVMS):** local volumes for replicated and TSDB data on Nodes 1–3.
* **OpenShift Virtualization:** KubeVirt virtual machines on the Nodes 4–6 hypervisors.
* **RHACM / Multicluster Engine (MCE):** fleet management and Hosted Control
  Planes (HCP (hosted control planes) / HyperShift) on the KubeVirt platform.
* **Red Hat Quay:** enterprise private container image registry.
* **Red Hat Advanced Cluster Security (ACS):** Central on Nodes 1–3, secured-cluster
  agents on every node.
* **OpenShift Logging (LokiStack):** platform logs. Index and WAL (write-ahead log) on LVMS, chunks on NooBaa S3.
* **OpenShift GitOps and OpenShift Pipelines:** platform automation. Controllers on Nodes 1–3.
* **Node Health Check + Self Node Remediation:** fencing for unplanned node loss.

### Software Stack Baseline

Versions are targets. Operator CSVs (ClusterServiceVersions) are **looked up at run time** from the
catalog, never pinned (§7.2).

* **Platform:** OCP **4.22.z (EUS, Extended Update Support)**. Built to carry forward to OCP 5.0. The
  upgrade is allowed only after the Appendix F readiness gate passes and Red Hat
  publishes a supported 4.22 → 5.0 path.
* **Host OS:** RHCOS (Red Hat Enterprise Linux CoreOS) 9 on the 4.22 install. The dual AMD EPYC 9654 meets the
  RHCOS 10 CPU baseline (`x86-64-v3`) for post-5.0 transitions.
* **Container runtime:** `crun` (default). `runc` overrides are prohibited.
* **Storage:** ODF **4.22** (`stable-4.22`) on Nodes 4–6. LVMS **4.22** (`stable-4.22`) on Nodes 1–3.
* **Virtualization:** OpenShift Virtualization **4.22** (`stable`).
* **Fleet management:** RHACM **2.16** / MCE **2.11**.
* **Registry:** Red Hat Quay **3.16** (`stable-3.16`).
* **Security:** ACS (`stable`), Logging 6 + Loki Operator (`stable-6.7`),
  GitOps (`latest`), Pipelines (`latest`), NHC and SNR (`stable`). Channel names
  were checked against the 4.22 index (OI-14 closed); the SAT-06 catalog lookup re-checks them.
* **Install mode:** Agent-Based Installer, **connected**. Disconnected
  mirroring (`oc-mirror` v2) is out of scope for this build.

---

## 2. Cluster Topology & Node Allocation

```text
MODEL 1: Master/Infra + Worker/Hypervisor/Storage
┌──────────────────────────────────────────┐   ┌──────────────────────────────────────────┐
│ Nodes 1, 2, 3: Master + Infra            │   │ Nodes 4, 5, 6: Worker + Hypervisor + ODF │
│ • Core OCP control plane (API, etcd)     │   │ • All of ODF: operators, CSI controllers │
│ • Hub etcd on dedicated Disk 3           │   │ • Ceph OSD/MON/MGR/MDS/RGW + NooBaa      │
│ • Ingress routers (default controller)   │   │ • OpenShift Virtualization (KubeVirt)    │
│ • Monitoring + LokiStack   (LVMS)        │   │ • Hosted control planes (etcd on RBD)    │
│ • Quay app, Quay/Clair DB  (RBD)         │   │ • Tenant VMs and direct tenant pods      │
│ • RHACM / MCE hub, search DB (RBD)       │   │ • MetalLB controller + speakers          │
│ • ACS Central + DBs        (RBD)         │   │ • Live migration on bond1.230            │
│ • GitOps / Pipelines controllers         │   │                                          │
│ • RBD consumer: CSI node plugin + shim   │   │                                          │
│ • Subscription-exempt (OI-07)            │   │ • 9 OPP bare-metal subscriptions         │
└──────────────────────────────────────────┘   └──────────────────────────────────────────┘
```

### Node Specification Matrix

| Parameter | Nodes 1, 2, 3: Master + Infra | Nodes 4, 5, 6: Worker + Hypervisor + Storage |
| --- | --- | --- |
| **Server hardware** | HPE ProLiant DL385 Gen11 (2× AMD EPYC 9654) | HPE ProLiant DL385 Gen11 (2× AMD EPYC 9654) |
| **Cluster roles** | `master`, `control-plane`, `infra` | `worker`, `hypervisor` |
| **Labels** | `node-role.kubernetes.io/master=""`<br>`node-role.kubernetes.io/control-plane=""`<br>`node-role.kubernetes.io/infra=""` | `node-role.kubernetes.io/worker=""`<br>`node-role.kubernetes.io/hypervisor=""`<br>`cluster.ocs.openshift.io/openshift-storage=""`<br>`hypershift.openshift.io/control-plane="true"` |
| **Taints** | `node-role.kubernetes.io/master:NoSchedule` (kept). Infra workloads tolerate **both** the `master` and `control-plane` keys | *None* |
| **Subscription status** | Exempt (control plane + permitted infra only, OI-07) | **9 OPP bare-metal subscriptions** (3 × 192 cores) |
| **Workloads** | API server, etcd, controller manager, scheduler; routers; monitoring; LokiStack; Quay; RHACM/MCE hub; ACS Central; GitOps/Pipelines controllers; LVMS; NHC/SNR controllers; Ceph-CSI **RBD node plugin** | All ODF pods (operators, Ceph daemons, NooBaa, CSI controllers and node plugins); OpenShift Virtualization; HCP pods incl. hosted etcd; tenant VMs and pods; MetalLB |
| **Network: primary** | 10/25G LACP (Link Aggregation Control Protocol) `bond0`, MTU (maximum transmission unit) 9000 (OVN (Open Virtual Network) MTU 8900) | 10/25G LACP `bond0`, MTU 9000 (OVN MTU 8900) |
| **Network: secondary** | 25/100G LACP `bond1.220`, MTU 9000: `odf-pub-shim` only (RBD client traffic). No Ceph pods | 25/100G LACP `bond1`: `bond1.220` Multus Ceph public network + `odf-pub-shim`; `bond1.230` live-migration network |
| **Disks 1 & 2** | HW (hardware) RAID (redundant array of independent disks)-1 (Broadcom MR416i-p): RHCOS root | HW RAID-1 (Broadcom MR416i-p): RHCOS root (holds `/var/lib/rook`) |
| **Disk 3** | Dedicated NVMe: `/var/lib/etcd` (partitioned at Day-0) | **Reserved**, left raw: hosted-etcd fallback (§9.2) or scratch. Not an OSD |
| **Disks 4+** | **LVMS** device class `infra` → StorageClass `lvms-infra` | **ODF OSDs** (raw, JBOD (just a bunch of disks, no RAID) pass-through, same model and size — SAT-02 gate) |
| **Kubelet reserves** | `autoSizingReserved: false`, `systemReserved` cpu 16000m / memory 24Gi | `autoSizingReserved: true` |

**Capacity note (masters):** Infra pod memory and CPU count against node
**allocatable** (capacity minus `systemReserved`), not against `systemReserved`.
The control is SAT-18: committed requests and p95 24-hour usage ≤ 60 % on every master.
Pod count is a separate limit (kubelet `maxPods`, 250 by default): RHACM + MCE in
`Basic` mode added about 60 pods on CRC (CodeReady Containers / OpenShift Local, a single-node test cluster) 5.0.0 (one node), so on three masters they
spread to roughly 20 per master.

---

# PART 2 OF 10: Hardware Segregation, Storage, & Licensing

## 3. Physical Hardware & Storage Blueprint

### 3.1. Master + Infra Nodes (Nodes 1–3)

* **Storage:**
  * Disks 1 & 2 are a hardware RAID-1 volume for the RHCOS root.
  * Disk 3 is a dedicated NVMe, partitioned on first boot by Butane/Ignition
    for `/var/lib/etcd` (§5.2). Ignition runs only on first boot, so replacing
    Disk 3 later is a manual Day-2 procedure.
  * Disks 4+ belong to LVMS (device class `infra`, by-path selectors only).
    They hold the replicated and TSDB PVCs:
    * Prometheus (2 × 100 Gi)
    * Alertmanager (2 × 20 Gi)
    * LokiStack ingester, index gateway, compactor and ruler PVCs
    * Optional: RHACM Observability (Thanos) PVCs
  * Single-replica databases use **ODF RBD** volumes served from Nodes 4–6
    (§6.4): Quay PostgreSQL, Clair PostgreSQL, ACS Central DB, ACS Scanner V4 DB,
    RHACM search DB.
  * No Ceph daemon runs on these nodes. Only the Ceph-CSI **RBD node plugin**
    DaemonSet runs here (§6.2D).
* **Network:** `bond0` carries the machine network, the API and Ingress VIPs (virtual IP addresses),
  etcd Raft (port 2380) and the router traffic. `bond1.220` carries only the
  host's RBD client traffic through `odf-pub-shim` (§6.1). The masters do not
  carry `bond1.230`.
* **Compute:** Control plane plus the infra workloads listed in §2. Everything
  else is kept off by the `NoSchedule` master taint. Do **not** create an `infra`
  MachineConfigPool. The masters stay in the `master` pool.

### 3.2. Worker + Hypervisor + Storage Nodes (Nodes 4–6)

* **Storage:**
  * Disks 1 & 2 are a hardware RAID-1 volume for the RHCOS root. Ceph MON
    data lives in `/var/lib/rook` on this volume.
  * **Disk 3 is reserved** and left raw (`WORKER_RESERVED_DISK_PATH`). It is
    the hosted-etcd fallback target (§9.2) or scratch space. It is never an OSD.
  * **Disks 4+ are raw ODF OSD devices.** `OSD_PER_NODE` = number of Disks 4+
    per worker. Example used in this document: Disks 4, 5, 6 → `OSD_PER_NODE=3`
    → 9 OSDs.
  * All OSD devices must be the **same model and size** on every worker,
    non-rotational, and listed by by-path in `WORKER_OSD_PATHS` (SAT-02).
* **Network:**
  * `bond0` (`br-ex`, MTU 9000 / OVN 8900) carries external routing, kubelet
    traffic and hosted-cluster traffic.
  * `bond1.220` (MTU 9000) carries Ceph public traffic via Multus. It is
    bridged to the host by `odf-pub-shim`, so host-network CSI mounts are stable.
  * `bond1.230` (MTU 9000) carries live migration (§6.1D, §8.5). It shares the
    `bond1` links with Ceph, so migration bandwidth is capped (RISK-12). A
    separate bond for a third network is a future option (OI-12).
* **Compute and licensing:** Dual EPYC 9654 = 192 cores (384 threads) per node.
  An OPP bare-metal subscription covers 1–2 sockets and up to 64 cores, so
  each worker needs ⌈192 / 64⌉ = 3 subscriptions. 3 workers × 3 =
  **9 OPP bare-metal subscriptions**.

### 3.3. ODF Capacity (replica 3, failure domain `host`, 3 hosts)

```text
usable (logical) = OSD_PER_NODE × OSD_SIZE          # one full copy per host
safe fill        = 0.85 × (OSD_PER_NODE − 1) / OSD_PER_NODE
                   (OSD_PER_NODE=3 → 56.7 % of usable)
```

With 3 hosts and replica 3, Ceph **cannot self-heal after it loses a whole
host**. It runs degraded until the host returns (RISK-04).

---

# PART 3A OF 10: Day-0 Bare-Metal Bootstrap & Core Manifests

## 5. Day-0 Agent-Based Installation (ABI)

### 5.0. Installer Directory Layout

```text
cluster-install-dir/
├── install-config.yaml                  # Topology, VIPs, base networking
├── agent-config.yaml                    # Hosts, rendezvous IP, root device hints, bond0
└── openshift/
    ├── 98-var-lib-etcd.yaml             # Rendered from Butane (§5.2): master Disk 3 → /var/lib/etcd
    ├── 99-master-chrony.yaml            # Rendered from Butane (§5.3): time sync, masters
    ├── 99-worker-chrony.yaml            # Rendered from Butane (§5.3): time sync, workers
    ├── 99-master-psi.yaml               # Kernel PSI, masters
    ├── 99-worker-psi.yaml               # Kernel PSI, workers
    ├── 99-master-kubelet-reserved.yaml  # Master systemReserved (see OI-01)
    └── cluster-network-03-config.yaml   # OVN MTU 8900
```

The ABI (Agent-Based Installer) certificates are valid for 24 hours. Boot and install within 24 hours of
generating the ISO (bootable disk image). Do not power off the whole cluster during its first 24 hours.

### 5.1. Core Installer Manifests

#### A. `install-config.yaml`

```yaml
apiVersion: v1
metadata:
  name: ocp-hub
baseDomain: example.com
controlPlane:
  architecture: amd64
  hyperthreading: Enabled
  name: master
  replicas: 3
compute:
  - architecture: amd64
    hyperthreading: Enabled
    name: worker
    replicas: 3
networking:
  networkType: OVNKubernetes
  clusterNetwork:
    - cidr: 10.128.0.0/14
      hostPrefix: 23
  serviceNetwork:
    - 172.30.0.0/16
  machineNetwork:
    - cidr: 10.10.10.0/24
platform:
  baremetal:
    provisioningNetwork: Disabled
    apiVIPs:
      - 10.10.10.10
    ingressVIPs:
      - 10.10.10.11
pullSecret: '{"auths":{...}}'
sshKey: 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... admin@mgmt'
```

#### B. `agent-config.yaml`

The host entry below is the template for every node. All six entries are
identical except for the per-host values in the table after it.
`rootDeviceHints.deviceName` is the by-path **measured in SAT-02**; the value
shown is an example.

```yaml
apiVersion: v1alpha1
kind: AgentConfig
metadata:
  name: ocp-hub
rendezvousIP: 10.10.10.21
hosts:
  - hostname: node-1.example.com          # per host
    role: master                          # per host
    rootDeviceHints:
      deviceName: "/dev/disk/by-path/pci-0000:01:00.0-scsi-0:2:0:0"   # SAT-02 measured
    interfaces:
      - name: ens1f0
        macAddress: "b4:96:91:aa:01:00"   # per host
      - name: ens1f1
        macAddress: "b4:96:91:aa:01:01"   # per host
    networkConfig:
      interfaces:
        - name: bond0
          type: bond
          state: up
          mtu: 9000
          link-aggregation:
            mode: 802.3ad
            options:
              miimon: "100"
              lacp_rate: "fast"
              xmit_hash_policy: "layer3+4"
            port:
              - ens1f0
              - ens1f1
          ipv4:
            enabled: true
            dhcp: false
            address:
              - ip: 10.10.10.21           # per host
                prefix-length: 24
          ipv6:
            enabled: false
      dns-resolver:
        config:
          server:
            - 10.10.10.1
            - 10.10.10.2
      routes:
        config:
          - destination: 0.0.0.0/0
            next-hop-address: 10.10.10.1
            next-hop-interface: bond0
  # … node-2 … node-6: same block with the per-host values below
```

| Host | Role | bond0 IP | ens1f0 MAC (media access control address) | ens1f1 MAC |
| --- | --- | --- | --- | --- |
| node-1.example.com | master | 10.10.10.21 | b4:96:91:aa:01:00 | b4:96:91:aa:01:01 |
| node-2.example.com | master | 10.10.10.22 | b4:96:91:aa:02:00 | b4:96:91:aa:02:01 |
| node-3.example.com | master | 10.10.10.23 | b4:96:91:aa:03:00 | b4:96:91:aa:03:01 |
| node-4.example.com | worker | 10.10.10.24 | b4:96:91:aa:04:00 | b4:96:91:aa:04:01 |
| node-5.example.com | worker | 10.10.10.25 | b4:96:91:aa:05:00 | b4:96:91:aa:05:01 |
| node-6.example.com | worker | 10.10.10.26 | b4:96:91:aa:06:00 | b4:96:91:aa:06:01 |

DNS servers (`10.10.10.1`, `10.10.10.2`) and the default gateway (`10.10.10.1`)
are the same on every host.

#### C. OVN MTU (`openshift/cluster-network-03-config.yaml`)

```yaml
apiVersion: operator.openshift.io/v1
kind: Network
metadata:
  name: cluster
spec:
  defaultNetwork:
    type: OVNKubernetes
    ovnKubernetesConfig:
      mtu: 8900
```

Switch ports must allow MTU ≥ 9216 and pass ICMP (Internet Control Message Protocol) "fragmentation needed" (PMTUD, Path MTU Discovery).

### 5.2. Hub etcd Disk (`openshift/98-var-lib-etcd.yaml`)

Write the Butane source below and render it with `butane` into the MachineConfig.
`version` is the highest stable `openshift` variant your `butane` supports for
4.22 (OI-09). `ETCD_DEVICE_PATH` is the master Disk 3 by-path **measured in
SAT-02**. Behind the tri-mode MR416i-p it may be a `…-scsi-…` path, not `…-nvme-…`.

```yaml
variant: openshift
version: 4.22.0
metadata:
  name: 98-var-lib-etcd
  labels:
    machineconfiguration.openshift.io/role: master
storage:
  disks:
    - device: /dev/disk/by-path/<ETCD_DEVICE_PATH>
      wipe_table: true
      partitions:
        - number: 1
          label: var-lib-etcd
          start_mib: 1
          size_mib: 0
  filesystems:
    - device: /dev/disk/by-partlabel/var-lib-etcd
      path: /var/lib/etcd
      format: xfs
      wipe_filesystem: true
      mount_options: [defaults, prjquota]
      with_mount_unit: true
systemd:
  units:
    - name: var-lib-etcd-restorecon.service
      enabled: true
      contents: |
        [Unit]
        Description=Restore SELinux labels on /var/lib/etcd
        Requires=var-lib-etcd.mount
        After=var-lib-etcd.mount
        Before=kubelet.service

        [Service]
        Type=oneshot
        RemainAfterExit=yes
        ExecStart=/usr/sbin/restorecon -R /var/lib/etcd

        [Install]
        WantedBy=multi-user.target
```

### 5.3. Time Sync, Kernel Tuning & Master Reserves

#### A. Chrony (`99-master-chrony.yaml`, `99-worker-chrony.yaml`)

Ceph allows only 0.05 s of clock skew. Render one per role (change `name` and
the `role` label for workers):

```yaml
variant: openshift
version: 4.22.0
metadata:
  name: 99-master-chrony
  labels:
    machineconfiguration.openshift.io/role: master
storage:
  files:
    - path: /etc/chrony.conf
      mode: 0644
      overwrite: true
      contents:
        inline: |
          server 10.10.10.1 iburst
          server 10.10.10.2 iburst
          driftfile /var/lib/chrony/drift
          makestep 1.0 3
          rtcsync
          logdir /var/log/chrony
```

#### B. PSI (`99-master-psi.yaml`, `99-worker-psi.yaml`)

```yaml
apiVersion: machineconfiguration.openshift.io/v1
kind: MachineConfig
metadata:
  name: 99-master-psi            # 99-worker-psi for workers
  labels:
    machineconfiguration.openshift.io/role: master   # worker for workers
spec:
  kernelArguments:
    - psi=1
```

#### C. Master KubeletConfig (`99-master-kubelet-reserved.yaml`)

Day-0 in this design, which avoids a master reboot on Day-1. Before relying on
it, confirm that ABI on 4.22 renders install-time KubeletConfigs at bootstrap
(OI-01). If it does not, apply the same object on Day-1 before any infra
workload is installed.

```yaml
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
      cpu: "16000m"
      memory: "24Gi"
```

#### D. Worker KubeletConfig (Day-1)

```yaml
apiVersion: machineconfiguration.openshift.io/v1
kind: KubeletConfig
metadata:
  name: worker-auto-reserved
spec:
  autoSizingReserved: true
  machineConfigPoolSelector:
    matchLabels:
      pools.operator.machineconfiguration.openshift.io/worker: ""
```

### 5.4. Day-1 Node Labelling

Kubelets cannot set `node-role.kubernetes.io/*` labels on themselves
(NodeRestriction), so the labels are applied by an administrator right after install:

```bash
for n in node-1 node-2 node-3; do
  oc label node "$n.example.com" node-role.kubernetes.io/infra="" --overwrite
done
for n in node-4 node-5 node-6; do
  oc label node "$n.example.com" \
    node-role.kubernetes.io/hypervisor="" \
    cluster.ocs.openshift.io/openshift-storage="" \
    hypershift.openshift.io/control-plane="true" --overwrite
done
```

### 5.5. Shared Toleration Block

Every infra workload placed on Nodes 1–3 carries both tolerations, so it keeps
working if a later release changes the taint key from `master` to `control-plane`:

```yaml
tolerations:
  - key: node-role.kubernetes.io/master
    operator: Exists
    effect: NoSchedule
  - key: node-role.kubernetes.io/control-plane
    operator: Exists
    effect: NoSchedule
```

### 5.6. Hub etcd Encryption at Rest (Day-1)

Hub etcd is not encrypted by default. Turn on API-level encryption on Day-1,
on the empty cluster, so that the one-off re-encryption of every resource is
short:

```yaml
apiVersion: config.openshift.io/v1
kind: APIServer
metadata:
  name: cluster
spec:
  encryption:
    type: aesgcm
```

Apply it with `oc patch apiserver cluster --type merge -p '{"spec":{"encryption":{"type":"aesgcm"}}}'`.
Encryption is done when the `Encrypted` condition shows `EncryptionCompleted`
on all three API servers:

```bash
for r in openshiftapiserver kubeapiserver authentication.operator.openshift.io; do
  oc get "$r" cluster -o jsonpath='{range .status.conditions[?(@.type=="Encrypted")]}{.reason}{"\n"}{end}'
done
```

The encryption keys are in the `openshift-config-managed` namespace, and the
hub etcd backup (§11.3) includes them. Store the backup as a secret, because
anyone who has it can decrypt it.

---

# PART 3B OF 10: Storage Network, ODF & LVMS

## 6. Day-1 Storage

### 6.1. Secondary Networks (`bond1`, all 6 nodes)

`bond1` is configured on all six nodes. `bond1.220` (Ceph public network) and
`odf-pub-shim` exist on every node. Ceph pods attach only on the workers; the
masters use the shim only for host-side RBD traffic. `bond1.230` (live migration)
exists on the workers only.

| Node | `bond1.220` + `odf-pub-shim` | Shim IP (`/23`) | `bond1.230` |
| --- | --- | --- | --- |
| node-1 … node-3 | Yes (RBD client) | `192.168.252.1` … `.3` | No |
| node-4 … node-6 | Yes (Ceph pods + RBD) | `192.168.252.4` … `.6` | Yes |

#### A. `NodeNetworkConfigurationPolicy` (one per node)

Template for `node-4`. For node-5 and node-6 change the name, the hostname and
the shim IP (`.5`, `.6`). For **node-1 … node-3**, use the same policy **without**
the `bond1.230` interface and with shim IPs `.1` … `.3`. Shim IPs must be unique.
The NMState handler must run on the masters (§7.3).

```yaml
apiVersion: nmstate.io/v1
kind: NodeNetworkConfigurationPolicy
metadata:
  name: bond1-net-node-4
spec:
  nodeSelector:
    kubernetes.io/hostname: node-4.example.com
  desiredState:
    interfaces:
      - name: bond1
        type: bond
        state: up
        mtu: 9000
        link-aggregation:
          mode: 802.3ad
          options:
            miimon: "100"
            xmit_hash_policy: "layer3+4"
            lacp_rate: "fast"
          port:
            - ens2f0
            - ens2f1
        ipv4:
          enabled: false
        ipv6:
          enabled: false

      - name: bond1.220
        type: vlan
        state: up
        mtu: 9000
        vlan:
          base-iface: bond1
          id: 220
        ipv4:
          enabled: false
        ipv6:
          enabled: false

      - name: odf-pub-shim
        description: Host macvlan shim for ODF storage traffic
        type: mac-vlan
        state: up
        mtu: 9000
        mac-vlan:
          base-iface: bond1.220
          mode: bridge
          promiscuous: true
        ipv4:
          enabled: true
          dhcp: false
          address:
            - ip: 192.168.252.4
              prefix-length: 23

      - name: bond1.230            # workers only: live-migration VLAN
        type: vlan
        state: up
        mtu: 9000
        vlan:
          base-iface: bond1
          id: 230
        ipv4:
          enabled: false
        ipv6:
          enabled: false

    routes:
      config:
        - destination: 192.168.240.0/21
          next-hop-interface: odf-pub-shim
```

#### B. `NetworkAttachmentDefinition` (`odf-public-net`)

```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: odf-public-net
  namespace: openshift-storage
spec:
  config: |
    {
      "cniVersion": "0.3.1",
      "type": "macvlan",
      "master": "bond1.220",
      "mode": "bridge",
      "ipam": {
        "type": "whereabouts",
        "range": "192.168.240.0/21",
        "routes": [
          {"dst": "192.168.252.0/23"}
        ]
      }
    }
```

The route to `192.168.252.0/23` covers the shims of all six nodes, so Ceph pods
answer RBD clients on the masters as well as on the workers.

#### C. Whereabouts IP Reconciler

Whereabouts leaks IPs when pods die abnormally unless its reconciler runs.
Enable it through the Cluster Network Operator:

```bash
oc patch network.operator.openshift.io cluster --type merge -p '{
  "spec": {"additionalNetworks": [{
    "name": "whereabouts-shim", "namespace": "default", "type": "Raw",
    "rawCNIConfig": "{\"cniVersion\":\"0.3.0\",\"type\":\"bridge\",\"name\":\"cnitest0\",\"ipam\":{\"type\":\"whereabouts\",\"subnet\":\"192.0.2.0/24\"}}"
  }]}}'
```

Run the ODF Multus validation tool before creating the StorageCluster. Include
the masters as client nodes in the validation.

#### D. Live-Migration Network (`migration-network`, workers)

```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: migration-network
  namespace: openshift-cnv
spec:
  config: |
    {
      "cniVersion": "0.3.1",
      "name": "migration-network",
      "type": "macvlan",
      "master": "bond1.230",
      "mode": "bridge",
      "ipam": {
        "type": "whereabouts",
        "range": "192.168.230.0/24"
      }
    }
```

`HyperConverged` points live migration at this network (§8.5). The VLAN
separates addressing, not bandwidth: migration and Ceph share the `bond1`
links, so the §8.5 cap keeps migration below the Ceph headroom (RISK-12, SAT-25).

### 6.2. ODF on Nodes 4–6

#### A. `LocalVolumeDiscovery`

```yaml
apiVersion: local.storage.openshift.io/v1alpha1
kind: LocalVolumeDiscovery
metadata:
  name: auto-discover-devices
  namespace: openshift-local-storage
spec:
  nodeSelector:
    nodeSelectorTerms:
      - matchExpressions:
          - key: cluster.ocs.openshift.io/openshift-storage
            operator: Exists
```

#### B. `LocalVolume` (worker Disks 4+ by path)

Rev 8.2 reserves worker Disk 3, so the OSD devices are listed by path. A
`LocalVolumeSet` selects by type and size and would also claim Disk 3.
`WORKER_OSD_PATHS` are the Disks 4+ by-paths **measured in SAT-02**. If the
by-paths differ between workers, create one `LocalVolume` per worker with a
hostname node selector.

```yaml
apiVersion: local.storage.openshift.io/v1
kind: LocalVolume
metadata:
  name: local-nvme-osd
  namespace: openshift-local-storage
spec:
  nodeSelector:
    nodeSelectorTerms:
      - matchExpressions:
          - key: cluster.ocs.openshift.io/openshift-storage
            operator: Exists
  storageClassDevices:
    - storageClassName: localblock
      volumeMode: Block
      devicePaths:             # WORKER_OSD_PATHS (Disks 4+ only, never Disk 3)
        - /dev/disk/by-path/<WORKER_DISK4_PATH>
        - /dev/disk/by-path/<WORKER_DISK5_PATH>
        - /dev/disk/by-path/<WORKER_DISK6_PATH>
```

#### C. `StorageCluster`

Every Ceph daemon (OSD, MON, MGR (Ceph manager daemon), MDS (Ceph metadata server), RGW (Ceph RADOS Gateway)) and NooBaa runs on the storage-labelled
workers. The StorageCluster has no master tolerations. `count` = `OSD_PER_NODE`
(Disks 4+ only).

```yaml
apiVersion: ocs.openshift.io/v1
kind: StorageCluster
metadata:
  name: ocs-storagecluster
  namespace: openshift-storage
spec:
  manageNodes: false
  monDataDirHostPath: /var/lib/rook
  resourceProfile: balanced
  encryption:
    clusterWide: true
  network:
    provider: multus
    selectors:
      public: openshift-storage/odf-public-net
  placement:
    all:
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
            - matchExpressions:
                - key: cluster.ocs.openshift.io/openshift-storage
                  operator: Exists
    mds:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchExpressions:
                - key: app
                  operator: In
                  values:
                    - rook-ceph-mds
            topologyKey: "kubernetes.io/hostname"
    rgw:
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          - labelSelector:
              matchExpressions:
                - key: app
                  operator: In
                  values:
                    - rook-ceph-rgw
            topologyKey: "kubernetes.io/hostname"
  storageDeviceSets:
    - name: ocs-deviceset
      count: 3                 # OSD_PER_NODE
      replica: 3
      portable: false
      dataPVCTemplate:
        spec:
          accessModes:
            - ReadWriteOnce
          resources:
            requests:
              storage: "1"
          storageClassName: localblock
          volumeMode: Block
```

#### D. Where the ODF Pods Run

| ODF component | Nodes | How |
| --- | --- | --- |
| `odf-operator`, `ocs-operator`, `odf-console`, `noobaa-operator`, `rook-ceph-operator`, `ocs-metrics-exporter`, CSI controller/provisioner, Ceph daemons, NooBaa core/DB/endpoint | 4–6 | Default ODF placement. No Subscription `config` and no master tolerations |
| Ceph-CSI **CephFS** node plugin | 4–6 | Default. No master workload uses CephFS (PostgreSQL on CephFS is not supported by ODF) |
| Ceph-CSI **RBD** node plugin | **1–6** | Master tolerations on the RBD `Driver` CR (below) |

ODF on 4.22 runs Ceph-CSI through the CSI operator, so node-plugin tolerations
live on the `csi.ceph.io` `Driver` CRs (KCS 6110221 note for ODF 4.19+,
KCS 7144083, KCS 6408481; OI-13 closed). Do **not** use the pre-4.19
`rook-ceph-operator-config` `CSI_PLUGIN_TOLERATIONS` method: 4.22 ignores it.
Add tolerations only. A `nodePlugin` `nodeAffinity` would take the plugin off
the workers. Patch only the RBD driver (a merge patch replaces the list, so
keep any tolerations already in it):

```bash
oc patch drivers.csi.ceph.io openshift-storage.rbd.csi.ceph.com -n openshift-storage --type merge -p '
spec:
  nodePlugin:
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/infra, operator: Exists, effect: NoSchedule}
'
```

The `Driver` CR is the source of truth: the CSI operator propagates it to the
node-plugin DaemonSet and does not revert it (OI-13). Still hold for at least two
reconcile periods and check that the RBD node plugin DaemonSet is 6/6 as the
on-target proof (SAT-12).

Do not give the `openshift-storage` namespace a `defaultTolerations` annotation.
That would pull Ceph pods onto the masters. If a cluster-wide default node
selector is used, the namespace needs `openshift.io/node-selector: ""` so the RBD
node plugin can reach the masters (ODF docs).

#### E. StorageClass Defaults

| StorageClass | Default role |
| --- | --- |
| `ocs-storagecluster-ceph-rbd` | **Cluster default** (`storageclass.kubernetes.io/is-default-class: "true"`). Used by the Quay operator's managed PostgreSQL/Clair PVCs, which always use the cluster default, and by any PVC that names no class |
| `ocs-storagecluster-ceph-rbd-virtualization` | **Default virtualization class**: `oc annotate sc ocs-storagecluster-ceph-rbd-virtualization storageclass.kubevirt.io/is-default-virt-class=true` |
| `lvms-infra` | **Never default** (LVMS `default: false`). Named explicitly by monitoring, LokiStack and optional RHACM Observability |
| `ocs-storagecluster-cephfs`, `openshift-storage.noobaa.io` | Named explicitly (RWX (ReadWriteMany access mode), OBCs (ObjectBucketClaims)). Quay and Loki object storage use NooBaa |

A PVC that names no class gets RBD, which works on every node (masters
included, through the RBD node plugin).

**Exactly one default of each kind.** ODF, LVMS and OpenShift Virtualization can
annotate their own classes as default when they reconcile. Two cluster
defaults make PVC binding unpredictable. After LVMS and ODF are both up, and
again after OpenShift Virtualization is installed, clear any extra default flag
and check the result (SAT-11). Set the default **before** the QuayRegistry is
created, because Quay's managed PVCs take the default at creation.

```bash
oc annotate sc ocs-storagecluster-ceph-rbd storageclass.kubernetes.io/is-default-class=true --overwrite
for sc in $(oc get sc -o name); do
  [ "$sc" = storageclass.storage.k8s.io/ocs-storagecluster-ceph-rbd ] && continue
  oc annotate "$sc" storageclass.kubernetes.io/is-default-class=false --overwrite
done
oc get sc -o json | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name] | join(" ")'
# expect: ocs-storagecluster-ceph-rbd
oc get sc -o json | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubevirt.io/is-default-virt-class"]=="true") | .metadata.name] | join(" ")'
# expect: ocs-storagecluster-ceph-rbd-virtualization
```

### 6.3. LVMS on Nodes 1–3 (master Disks 4+)

`MASTER_LVMS_PATHS` are the master Disks 4+ by-paths **measured in SAT-02**.
Only those paths are used. Without `deviceSelector.paths`, LVMS would claim
every free disk it can see. The thin pool is
capped so XFS metadata and snapshots keep headroom.

```yaml
apiVersion: lvm.topolvm.io/v1alpha1
kind: LVMCluster
metadata:
  name: lvms-infra
  namespace: openshift-lvm-storage        # LVMS 4.22 namespace — verify (OI-02)
spec:
  tolerations:
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
  storage:
    deviceClasses:
      - name: infra
        default: false          # RBD is the cluster default (§6.2E)
        fstype: xfs
        nodeSelector:
          nodeSelectorTerms:
            - matchExpressions:
                - key: node-role.kubernetes.io/infra
                  operator: Exists
        deviceSelector:
          paths:
            - /dev/disk/by-path/<MASTER_DISK4_PATH>
            - /dev/disk/by-path/<MASTER_DISK5_PATH>
        thinPoolConfig:
          name: thin-pool-1
          sizePercent: 90
          overprovisionRatio: 4
```

This gives StorageClass **`lvms-infra`** (`volumeBindingMode: WaitForFirstConsumer`).
LVMS on the same cluster as ODF must be confirmed as supported on 4.22 (OI-02, RISK-10).

**Consequence: local PVs (persistent volumes) pin pods to a master.** Only workloads that replicate
their own data, or can lose a replica's data, use `lvms-infra`.

| Workload | Replicas | Behaviour when its master is down |
| --- | --- | --- |
| Prometheus | 2 | The other replica keeps serving. Its TSDB is lost only if that master's disk is lost |
| Alertmanager | 2 | Same as Prometheus |
| LokiStack ingesters | 2 (replication factor 2) | The other ingester keeps writing. Flushed chunks are in NooBaa S3 |
| LokiStack compactor / index gateway / ruler | per size | Compactor work pauses until its master returns. Its PVC holds working state only; data is in S3 |

### 6.4. Storage Matrix by Workload

| Workload | Nodes | Storage | StorageClass / access | Why |
| --- | --- | --- | --- | --- |
| Hub etcd | 1–3 | Dedicated NVMe (Disk 3) | `/var/lib/etcd` partition | p99 WAL fsync < 10 ms (SAT-14). Never on Ceph |
| Prometheus, Alertmanager | 1–3 | LVMS | `lvms-infra` (RWO, Filesystem, XFS) | 2 replicas. TSDB churn stays off the storage network |
| LokiStack (all PVCs) | 1–3 | LVMS | `lvms-infra` (RWO, Filesystem, XFS) | Ingesters replicate (factor 2). Chunks go to S3. LokiStack takes one class for all components |
| Loki chunks | 1–3 (client) | NooBaa S3 | OBC on `openshift-storage.noobaa.io` | Durable object store on Nodes 4–6 |
| Quay PostgreSQL, Clair PostgreSQL | 1–3 | **ODF RBD** | `ocs-storagecluster-ceph-rbd` (cluster default, RWO) | Single replica. Moves to another master on drain or after fencing |
| Quay image blobs | 1–3 (client) | NooBaa S3 | `objectstorage: managed` | Shared by all Quay replicas |
| RHACM search DB | 1–3 | **ODF RBD** | `ocs-storagecluster-ceph-rbd` (RWO) | Single replica. Policies and subscriptions themselves live in hub etcd |
| RHACM Observability (optional) | 1–3 | LVMS + NooBaa S3 | `lvms-infra` + OBC | Thanos components replicate or keep only cache state. Metrics in S3 |
| ACS Central DB, Scanner V4 DB | 1–3 | **ODF RBD** | `ocs-storagecluster-ceph-rbd` (RWO) | Single replica. Moves to another master |
| Tenant VM disks | 4–6 | ODF RBD | `ocs-storagecluster-ceph-rbd-virtualization` (virt default) | Live migration and snapshots |
| Hosted etcd | 4–6 | ODF RBD | `ocs-storagecluster-ceph-rbd` (RWO) | PVC survives node replacement. SAT-24 gate (§9.2) |
| Tenant pods | 4–6 | ODF RBD / CephFS | named class or the RBD default | — |

### 6.5. RBD on the Masters: Guardrails (RISK-11)

ODF documents ODF PVCs on control-plane nodes as *"not recommended"*. A mapped
`krbd` device whose Ceph backend is unreachable can leave processes in
uninterruptible I/O wait, and drain or reboot can hang on unmount. The master
kernel also runs hub etcd and the API server. Mitigations:

1. Hub etcd stays on Disk 3 and never on Ceph. Prometheus and Loki stay on LVMS.
2. Only the namespaces in the §6.4 RBD rows may run RBD-backed pods on the
   masters: `quay-enterprise`, `open-cluster-management` (search DB) and
   `stackrox` (ACS). SAT-08 fails on any other RBD PVC mounted on a master.
3. `MasterIOPressureHigh` (§10.1) alerts on I/O stalls on the masters.
4. Fencing (§8.10) lets RBD volumes move off a failed master.
5. The node plugin on masters follows a Red Hat KCS procedure (KCS 6110221,
   7144083). The Multus client part is owner-accepted risk (OI-11 closed). If
   Red Hat later asks for a support exception, raise it on the support case and
   keep the Rev 8.1 fallback (databases on `lvms-infra`) available.

---

# PART 3C OF 10: Namespaces, Operators & OLM

## 7. Day-1 Operator Lifecycle (OCP 4.22)

### 7.1. Namespaces

Namespaces without annotations schedule on Nodes 4–6, because the masters are
tainted. Infra components reach Nodes 1–3 only through explicit placement (CR
fields or Subscription `config`), or through namespace annotations where noted.
`openshift-storage` has no placement annotation (§6.2D).

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-nmstate
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-local-storage
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-storage
  labels:
    openshift.io/cluster-monitoring: "true"
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-lvm-storage
  labels:
    openshift.io/cluster-monitoring: "true"
---
apiVersion: v1
kind: Namespace
metadata:
  name: open-cluster-management
---
apiVersion: v1
kind: Namespace
metadata:
  name: multicluster-engine
  annotations:
    # hcp-cli-download has master tolerations but no node selector (R11, §8.4)
    openshift.io/node-selector: "node-role.kubernetes.io/infra="
---
apiVersion: v1
kind: Namespace
metadata:
  name: quay-enterprise
  annotations:
    # Quay + its PostgreSQL/Clair/Redis on masters (verify behaviour, OI-03)
    openshift.io/node-selector: "node-role.kubernetes.io/infra="
    scheduler.alpha.kubernetes.io/defaultTolerations: >-
      [{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},
       {"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"}]
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-cnv
---
apiVersion: v1
kind: Namespace
metadata:
  name: metallb-system
---
apiVersion: v1
kind: Namespace
metadata:
  name: rhacs-operator
---
apiVersion: v1
kind: Namespace
metadata:
  name: stackrox
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-operators-redhat
  labels:
    openshift.io/cluster-monitoring: "true"
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-logging
  labels:
    openshift.io/cluster-monitoring: "true"
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-gitops-operator
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-workload-availability
```

OpenShift Pipelines installs into the existing `openshift-operators` namespace.

### 7.2. OperatorGroups & Subscriptions

**Rules:**

1. **No `startingCSV`.** Resolve the CSV at run time:
   ```bash
   oc get packagemanifest <package> -n openshift-marketplace \
     -o jsonpath='{.status.channels[?(@.name=="<channel>")].currentCSV}'
   ```
2. **`installPlanApproval: Manual` with an allowlist.** Approve an InstallPlan
   only when its `spec.clusterServiceVersionNames` exactly matches the resolved
   CSV set for that namespace:
   ```bash
   oc patch installplan <ip> -n <ns> --type merge -p '{"spec":{"approved":true}}'
   ```
3. **Infra placement through Subscription `config`** for operators that belong
   on Nodes 1–3. The Subscriptions for ACM (Advanced Cluster Management), Quay, LVMS, ACS, Loki, Logging,
   GitOps, Pipelines, NHC and SNR carry:
   ```yaml
   config:
     nodeSelector:
       node-role.kubernetes.io/infra: ""
     tolerations:                 # §5.5 block
       - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
       - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
   ```
   Patch the same `config` into the **child subscriptions** that ACM creates
   automatically, so its operators do not drift to the workers. **ODF and its
   child subscriptions keep the default placement (Nodes 4–6, §6.2D).**
   NMState, Local Storage, OpenShift Virtualization and MetalLB operators also
   keep the default placement (Nodes 4–6).
4. **Shared namespaces.** Pipelines lives in `openshift-operators`. Manual
   approval there applies to every operator in that namespace; keep the
   allowlist exact.

```yaml
# 1. NMState
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-nmstate-group, namespace: openshift-nmstate}
spec: {targetNamespaces: [openshift-nmstate]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: kubernetes-nmstate-operator, namespace: openshift-nmstate}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: kubernetes-nmstate-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
---
# 2. Local Storage
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: local-storage-group, namespace: openshift-local-storage}
spec: {targetNamespaces: [openshift-local-storage]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: local-storage-operator, namespace: openshift-local-storage}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: local-storage-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
---
# 3. LVM Storage (masters)
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-lvm-storage-group, namespace: openshift-lvm-storage}
spec: {targetNamespaces: [openshift-lvm-storage]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: lvms-operator, namespace: openshift-lvm-storage}
spec:
  channel: "stable-4.22"
  installPlanApproval: Manual
  name: lvms-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 4. OpenShift Data Foundation
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-storage-group, namespace: openshift-storage}
spec: {targetNamespaces: [openshift-storage]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: odf-operator, namespace: openshift-storage}
spec:
  channel: "stable-4.22"
  installPlanApproval: Manual
  name: odf-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  # no config: ODF keeps default placement on Nodes 4–6 (§6.2D)
---
# 5. Red Hat Advanced Cluster Management
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: open-cluster-management-group, namespace: open-cluster-management}
spec: {targetNamespaces: [open-cluster-management]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: advanced-cluster-management, namespace: open-cluster-management}
spec:
  channel: "release-2.16"
  installPlanApproval: Manual
  name: advanced-cluster-management
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 6. Red Hat Quay
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: quay-enterprise-group, namespace: quay-enterprise}
spec: {targetNamespaces: [quay-enterprise]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: quay-operator, namespace: quay-enterprise}
spec:
  channel: "stable-3.16"
  installPlanApproval: Manual
  name: quay-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 7. OpenShift Virtualization
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-cnv-group, namespace: openshift-cnv}
spec: {targetNamespaces: [openshift-cnv]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: hco-operatorhub, namespace: openshift-cnv}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: kubevirt-hyperconverged
  source: redhat-operators
  sourceNamespace: openshift-marketplace
---
# 8. MetalLB
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: metallb-system-group, namespace: metallb-system}
spec: {}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: metallb-operator, namespace: metallb-system}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: metallb-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
---
# 9. Advanced Cluster Security
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: rhacs-operator-group, namespace: rhacs-operator}
spec: {}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: rhacs-operator, namespace: rhacs-operator}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: rhacs-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 10. Loki Operator
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-operators-redhat-group, namespace: openshift-operators-redhat}
spec: {}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: loki-operator, namespace: openshift-operators-redhat}
spec:
  channel: "stable-6.7"
  installPlanApproval: Manual
  name: loki-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 11. OpenShift Logging
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-logging-group, namespace: openshift-logging}
spec: {targetNamespaces: [openshift-logging]}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: cluster-logging, namespace: openshift-logging}
spec:
  channel: "stable-6.7"
  installPlanApproval: Manual
  name: cluster-logging
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 12. OpenShift GitOps
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: openshift-gitops-operator-group, namespace: openshift-gitops-operator}
spec: {}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: openshift-gitops-operator, namespace: openshift-gitops-operator}
spec:
  channel: "latest"
  installPlanApproval: Manual
  name: openshift-gitops-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 13. OpenShift Pipelines (global OperatorGroup in openshift-operators)
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: openshift-pipelines-operator-rh, namespace: openshift-operators}
spec:
  channel: "latest"
  installPlanApproval: Manual
  name: openshift-pipelines-operator-rh
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 14. Node Health Check
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata: {name: workload-availability-group, namespace: openshift-workload-availability}
spec: {}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: node-healthcheck-operator, namespace: openshift-workload-availability}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: node-healthcheck-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
---
# 15. Self Node Remediation (same namespace and OperatorGroup as NHC)
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata: {name: self-node-remediation-operator, namespace: openshift-workload-availability}
spec:
  channel: "stable"
  installPlanApproval: Manual
  name: self-node-remediation
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  config:
    nodeSelector: {node-role.kubernetes.io/infra: ""}
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
```

Package and channel names for entries 9–15 were checked against the 4.22 index of 2026-12-15 (OI-14 closed); SAT-06 re-checks them on the day.

### 7.3. NMState Instance

Create it before any `NodeNetworkConfigurationPolicy`. The handler must run on
all six nodes, because `bond1` is configured on the masters too:

```yaml
apiVersion: nmstate.io/v1
kind: NMState
metadata:
  name: nmstate
spec:
  tolerations:
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
```

### 7.4. Install Order

1. Day-0 install, then node labels (§5.4) and the worker KubeletConfig.
2. NMState, LSO (Local Storage Operator), LVMS operators → NMState instance → LVMCluster (`lvms-infra`, not default).
3. `bond1` networks on all six nodes (§6.1A) → ODF operator → LocalVolumeDiscovery
   and `LocalVolume` (Disks 4+) → StorageCluster.
4. RBD node plugin tolerations (§6.2D) → StorageClass defaults (§6.2E). Both
   must be done before any master workload asks for an RBD volume.
5. Monitoring config, Ingress placement (§8.1, §8.3).
6. NHC and SNR (§8.10).
7. Quay, RHACM/MCE (+ search storage), ACS, Logging, GitOps, Pipelines.
8. OpenShift Virtualization with the migration network (§6.1D, §8.5), MetalLB.
9. Hosted cluster (§9).

---

# PART 3D OF 10: Workload Placement

## 8. Platform Workload Placement

Infra workloads go to Nodes 1–3 with `node-role.kubernetes.io/infra: ""` and the
§5.5 tolerations. Virtualization and HCP go to Nodes 4–6.

### 8.1. IngressController (Nodes 1–3)

Hosted clusters on KubeVirt publish their default ingress through a wildcard
route on the hub, which needs `WildcardsAllowed`. Only platform administrators
may create Routes on the hub. The ingress VIP (keepalived) follows the router
pods onto the masters.

```bash
oc patch ingresscontroller.operator.openshift.io default -n openshift-ingress-operator --type=merge --patch '
spec:
  replicas: 3
  routeAdmission:
    wildcardPolicy: "WildcardsAllowed"
  nodePlacement:
    nodeSelector:
      matchLabels:
        node-role.kubernetes.io/infra: ""
    tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
'
```

### 8.2. Red Hat Quay (`QuayRegistry`, Nodes 1–3)

* **Placement** comes from the `quay-enterprise` namespace annotations (§7.1).
  If they do not take effect (OI-03), use the per-component `overrides`
  (affinity/tolerations) that Quay 3.16 supports.
* **Storage:** PostgreSQL and Clair PostgreSQL PVCs use the cluster default,
  `ocs-storagecluster-ceph-rbd` (§6.2E). They follow their pods to another master
  on drain, and after fencing on an unplanned failure (§8.10). Object storage is
  ODF NooBaa (`objectstorage: managed`), reached over the pod network.
* **Prerequisite:** create `quay-config-bundle` first.

```yaml
apiVersion: quay.redhat.com/v1
kind: QuayRegistry
metadata:
  name: quay-enterprise
  namespace: quay-enterprise
spec:
  components:
    - kind: quay
      managed: true
    - kind: objectstorage
      managed: true
    - kind: route
      managed: true
    - kind: mirror
      managed: true
    - kind: horizontalpodautoscaler
      managed: false
    - kind: tls
      managed: true
    - kind: postgres
      managed: true
    - kind: clair
      managed: true
    - kind: clairpostgres
      managed: true
    - kind: redis
      managed: true
    - kind: monitoring
      managed: false
  configBundleSecret: quay-config-bundle
```

### 8.3. Platform Monitoring (`cluster-monitoring-config`, Nodes 1–3)

Prometheus and Alertmanager data sit on **local LVMS volumes**, so monitoring
does not depend on Ceph health.

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-monitoring-config
  namespace: openshift-monitoring
data:
  config.yaml: |
    prometheusK8s:
      retention: 15d
      retentionSize: 80Gi
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
      volumeClaimTemplate:
        spec:
          storageClassName: lvms-infra
          resources:
            requests:
              storage: 100Gi
    alertmanagerMain:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
      volumeClaimTemplate:
        spec:
          storageClassName: lvms-infra
          resources:
            requests:
              storage: 20Gi
    thanosQuerier:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    prometheusOperator:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    prometheusOperatorAdmissionWebhook:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    kubeStateMetrics:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    openshiftStateMetrics:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    telemeterClient:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    metricsServer:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    monitoringPlugin:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
```

Send the Alertmanager `Watchdog` alert to an **external** dead-man's-switch
receiver, so a total hub failure is still noticed.

### 8.4. RHACM `MultiClusterHub` (Nodes 1–3)

```yaml
apiVersion: operator.open-cluster-management.io/v1
kind: MultiClusterHub
metadata:
  name: multiclusterhub
  namespace: open-cluster-management
spec:
  nodeSelector:
    node-role.kubernetes.io/infra: ""
  tolerations:
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
```

Hosted control-plane pods are **not** hub components. They run on Nodes 4–6 (§9).

**Hub add-on agents (R11).** The `local-cluster` add-on agents (application-manager,
policy controllers, cluster-proxy, work manager, managed-serviceaccount) inherit the
infra node selector but not the master tolerations, so they stay Pending on the
tainted masters. An `AddOnDeploymentConfig` with the full placement, referenced from
each `local-cluster` `ManagedClusterAddOn` (`spec.configs`), places them:

```yaml
apiVersion: addon.open-cluster-management.io/v1alpha1
kind: AddOnDeploymentConfig
metadata:
  name: hub-addon-infra-placement
  namespace: multicluster-engine
spec:
  nodePlacement:
    nodeSelector:
      node-role.kubernetes.io/infra: ""
    tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
```

`hcp-cli-download` (HyperShift add-on) has the tolerations but no node selector. It
gets one from its namespace: `multicluster-engine` carries
`openshift.io/node-selector: node-role.kubernetes.io/infra=` (§7.1). The MCE
operator itself is placed by the `MultiClusterHub` `nodeSelector` above.

**Search database on RBD.** Policies, placements and subscriptions are hub etcd
objects. The only RHACM hub state on a PVC is the search database, which is
emptyDir by default. Give it an RBD volume so it survives a pod move (field
names: OI-14):

```yaml
apiVersion: search.open-cluster-management.io/v1alpha1
kind: Search
metadata:
  name: search-v2-operator
  namespace: open-cluster-management
spec:
  dbStorage:
    storageClassName: ocs-storagecluster-ceph-rbd
    size: 10Gi
  nodeSelector:
    node-role.kubernetes.io/infra: ""
  tolerations:
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
```

**RHACM Observability (optional, not enabled by the SOP (standard operating procedure)).** If enabled, the
`MultiClusterObservability` CR uses `storageConfig.storageClass: lvms-infra`,
a NooBaa OBC for `metricObjectStorage`, and the infra node selector and
tolerations.

### 8.5. OpenShift Virtualization (`HyperConverged`, Nodes 4–6)

Live migration runs on the dedicated `migration-network` (`bond1.230`, §6.1D).
It shares the `bond1` links with Ceph, so outbound migration per node is capped:

`bandwidthPerMigration` × `parallelOutboundMigrationsPerNode` ≤ 40 % of one
`bond1` member link (`MIGRATION_BW_PER_MIGRATION`). With 25G links:
512 MiB/s × 2 ≈ 8.6 Gbit/s. With 100G links the cap can be raised. SAT-25
checks Ceph latency while migrations run.

```yaml
apiVersion: hco.kubevirt.io/v1beta1
kind: HyperConverged
metadata:
  name: kubevirt-hyperconverged
  namespace: openshift-cnv
spec:
  workloads:
    nodePlacement:
      nodeSelector:
        node-role.kubernetes.io/hypervisor: ""
  infra:
    nodePlacement:
      nodeSelector:
        node-role.kubernetes.io/hypervisor: ""
  liveMigrationConfig:
    network: migration-network
    parallelMigrationsPerCluster: 5
    parallelOutboundMigrationsPerNode: 2
    bandwidthPerMigration: 512Mi      # MIGRATION_BW_PER_MIGRATION
```

### 8.6. Red Hat Advanced Cluster Security (`Central`, Nodes 1–3)

Central and its databases run on the masters. The Central DB and the Scanner V4
DB are single replicas on RBD (§6.4). Secured-cluster agents (Sensor, Admission
Control, Collector) follow in the `SecuredCluster` CR: Sensor and Admission
Control on the masters, Collector on every node (`perNode.taintToleration:
TolerateTaints`). Field names: OI-14.

```yaml
apiVersion: platform.stackrox.io/v1alpha1
kind: Central
metadata:
  name: stackrox-central-services
  namespace: stackrox
spec:
  central:
    nodeSelector:
      node-role.kubernetes.io/infra: ""
    tolerations:
      - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    db:
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
      persistence:
        persistentVolumeClaim:
          claimName: central-db
          storageClassName: ocs-storagecluster-ceph-rbd
          size: 100Gi
  scannerV4:
    db:
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
      persistence:
        persistentVolumeClaim:
          claimName: scanner-v4-db
          storageClassName: ocs-storagecluster-ceph-rbd
    indexer:
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    matcher:
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
```

**Subscription boundary (OI-07):** the guide's infra rule excludes components
used to manage other applications. Confirm that ACS covering tenant workloads
on the hub and on hosted clusters stays within the infra entitlement.

### 8.7. OpenShift Logging (`LokiStack`, Nodes 1–3)

LokiStack takes one StorageClass for all of its PVCs, so all of them use
`lvms-infra`. Ingesters replicate (factor 2) and flushed chunks live in NooBaa
S3, so a lost master loses no committed logs. Create an OBC on
`openshift-storage.noobaa.io` and the `logging-loki-s3` Secret from it first.

```yaml
apiVersion: loki.grafana.com/v1
kind: LokiStack
metadata:
  name: logging-loki
  namespace: openshift-logging
spec:
  size: 1x.small
  storage:
    schemas:
      - version: v13
        effectiveDate: "2026-01-01"
    secret:
      name: logging-loki-s3
      type: s3
  storageClassName: lvms-infra
  tenants:
    mode: openshift-logging
  template:
    compactor:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    distributor:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    gateway:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    indexGateway:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    ingester:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    querier:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    queryFrontend:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
    ruler:
      nodeSelector: {node-role.kubernetes.io/infra: ""}
      tolerations:
        - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
        - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
```

The `ClusterLogForwarder` collects `infrastructure` and `audit` logs, and its
collector DaemonSet tolerates the master taint. Collecting tenant `application`
logs is a subscription question (OI-07).

### 8.8. OpenShift GitOps (Nodes 1–3)

```bash
oc patch gitopsservice cluster --type merge -p '{"spec":{"runOnInfra":true,
  "nodeSelector":{"node-role.kubernetes.io/infra":""},"tolerations":[
  {"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},
  {"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"}]}}'
# Console plugin: CLI installs do not enable it. A JSON patch keeps the existing list
# (create /spec/plugins first if it is absent).
oc patch consoles.operator.openshift.io cluster --type json \
  -p '[{"op":"add","path":"/spec/plugins/-","value":"gitops-plugin"}]'
```

`runOnInfra` places the `openshift-gitops` pods but not the `gitops-plugin`
Deployment in `openshift-gitops-operator`; `spec.nodeSelector` places it (R13).
The console plugin is listed in the CSV but only the OperatorHub UI enables it (R12).
The default Argo CD instance manages cluster configuration only.

### 8.9. OpenShift Pipelines (controllers on Nodes 1–3)

```bash
oc patch tektonconfig config --type merge -p '{"spec":{"config":{
  "nodeSelector":{"node-role.kubernetes.io/infra":""},
  "tolerations":[
    {"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},
    {"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"}]}}}'
# Console plugin (R12), same JSON patch as §8.8:
oc patch consoles.operator.openshift.io cluster --type json \
  -p '[{"op":"add","path":"/spec/plugins/-","value":"pipelines-console-plugin"}]'
```

TaskRun pods run in user namespaces and therefore on Nodes 4–6. Tenant builds
must never run on the masters (subscription boundary, OI-07).

### 8.10. Fencing: Node Health Check + Self Node Remediation

When a node crashes, its RWO RBD volumes stay attached and the replacement pods
wait. NHC detects the failure and SNR fences the node: the node reboots itself
through its watchdog, and the out-of-service taint lets the volumes re-attach
elsewhere. Use one NodeHealthCheck per role. NHC remediates at most one
control-plane node at a time.

```yaml
apiVersion: remediation.medik8s.io/v1alpha1
kind: NodeHealthCheck
metadata:
  name: nhc-masters
spec:
  selector:
    matchExpressions:
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
  minHealthy: 51%
  remediationTemplate:
    apiVersion: self-node-remediation.medik8s.io/v1alpha1
    kind: SelfNodeRemediationTemplate
    namespace: openshift-workload-availability
    name: self-node-remediation-automatic-strategy-template
  unhealthyConditions:
    - {type: Ready, status: "False", duration: 300s}
    - {type: Ready, status: Unknown, duration: 300s}
---
apiVersion: remediation.medik8s.io/v1alpha1
kind: NodeHealthCheck
metadata:
  name: nhc-workers
spec:
  selector:
    matchExpressions:
      - key: node-role.kubernetes.io/hypervisor
        operator: Exists
  minHealthy: 51%
  remediationTemplate:
    apiVersion: self-node-remediation.medik8s.io/v1alpha1
    kind: SelfNodeRemediationTemplate
    namespace: openshift-workload-availability
    name: self-node-remediation-automatic-strategy-template
  unhealthyConditions:
    - {type: Ready, status: "False", duration: 300s}
    - {type: Ready, status: Unknown, duration: 300s}
```

* The SNR agent DaemonSet must run on all six nodes, and each node needs a
  working watchdog (hardware or `softdog`). Verify both (OI-15).
* Pause NHC (`spec.pauseRequests`) during planned maintenance (SAT-20, SAT-21)
  and remove the pause afterwards.
* **Manual fallback:** after confirming through iLO that the node is powered off,
  `oc adm taint node <node> node.kubernetes.io/out-of-service=nodeshutdown:NoExecute`.
  Remove the taint once the node is back and `Ready`.


---

# PART 3E OF 10: Hosted Control Planes

## 9. Hosted Control Plane (HCP) Infrastructure & Guest Workloads

### 9.1. Hosted API Ingress (MetalLB L2, Nodes 4–6)

Use one `/32` per hosted cluster. Each needs a DNS A record
(`api.guest1.example.com → 10.10.10.60`) that resolves from the bastion (SAT-17).

```yaml
apiVersion: metallb.io/v1beta1
kind: MetalLB
metadata:
  name: metallb
  namespace: metallb-system
spec:
  nodeSelector:
    node-role.kubernetes.io/hypervisor: ""
---
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: hcp-guest1-api
  namespace: metallb-system
spec:
  addresses:
    - "10.10.10.60/32"
  autoAssign: true
  serviceAllocation:
    namespaces:
      - clusters-guest1
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: hcp-guest1-l2
  namespace: metallb-system
spec:
  ipAddressPools:
    - hcp-guest1-api
  interfaces:
    - br-ex
  nodeSelectors:
    - matchLabels:
        node-role.kubernetes.io/hypervisor: ""
```

### 9.2. Hosted etcd Storage (ODF RBD)

Hosted etcd runs as a 3-member StatefulSet in `clusters-<guest>` on Nodes 4–6.
Each member has an RBD PVC from `ocs-storagecluster-ceph-rbd`. The design uses
no local disk, hostPath or LocalVolume for hosted etcd.

| Property | Effect |
| --- | --- |
| PVC is not tied to a node | The member's data survives node replacement and the volume re-attaches. With `HighlyAvailable` on 3 workers there is **no spare worker**, so while one worker is drained or failed hosted etcd runs at **2/3** |
| Latency | Every fsync is a 3-way Ceph replicated write over `bond1`. This is gated by SAT-24 (p99 < 10 ms) and alerted on (§10.1) |
| Shared fate | If Ceph is unavailable, every hosted control plane goes down with it. The hosted-cluster VMs depend on Ceph anyway, so this adds little new coupling. The hub's own etcd (master Disk 3) is unaffected (RISK-03) |
| Number of hosted clusters | Limited by Ceph capacity and latency, not by disk count |

**Rationale and fallback:** See Appendix I.
* ODF RBD is chosen because it provisions dynamically, needs no per-disk
  planning, scales to many hosted clusters, and keeps member data when a
  failed node is replaced.
* This is valid only on all-NVMe OSDs with a dedicated 25/100G Ceph network,
  both of which this design has.
* **Fallback trigger:** SAT-24 p99 WAL fsync ≥ 10 ms under load, or a
  sustained `HostedEtcdFsyncLatencyHigh` alert, after `bond1` and Ceph
  congestion have been ruled out.
* **Fallback target:** LVMS on the **reserved worker Disk 3**
  (`WORKER_RESERVED_DISK_PATH`): a second LVMS device class (`hcp-etcd`) with a
  worker node selector and that path only. No OSD is removed. Decide it on the
  dedicated test hardware before production.

### 9.3. `HostedCluster` & `NodePool`

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: clusters
---
apiVersion: v1
kind: Secret
metadata:
  name: pull-secret
  namespace: clusters
stringData:
  .dockerconfigjson: '{"auths":{...}}'
type: kubernetes.io/dockerconfigjson
---
apiVersion: v1
kind: Secret
metadata:
  name: ssh-key
  namespace: clusters
stringData:
  id_rsa.pub: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... admin@mgmt"
type: Opaque
---
apiVersion: v1
kind: Secret
metadata:
  name: guest1-etcd-encryption-key
  namespace: clusters
type: Opaque
data:
  key: <base64 of 32 random bytes>      # openssl rand -base64 32 — generate once, back up
---
apiVersion: hypershift.openshift.io/v1beta1
kind: HostedCluster
metadata:
  name: guest1
  namespace: clusters
spec:
  release:
    image: quay.io/openshift-release-dev/ocp-release:4.22.0-x86_64   # HCP_RELEASE_IMAGE
  pullSecret:
    name: pull-secret
  sshKey:
    name: ssh-key
  dns:
    baseDomain: apps.ocp-hub.example.com    # = hub ingress domain (baseDomainPassthrough)
  networking:
    networkType: OVNKubernetes
    clusterNetwork:
      - cidr: 10.132.0.0/14
        hostPrefix: 23
    serviceNetwork:
      - cidr: 172.31.0.0/16
  controllerAvailabilityPolicy: HighlyAvailable
  nodeSelector:
    node-role.kubernetes.io/hypervisor: ""
  secretEncryption:
    type: aescbc
    aescbc:
      activeKey:
        name: guest1-etcd-encryption-key
  etcd:
    managementType: Managed
    managed:
      storage:
        type: PersistentVolume
        persistentVolume:
          storageClassName: ocs-storagecluster-ceph-rbd
          size: 8Gi
  platform:
    type: KubeVirt
    kubevirt:
      baseDomainPassthrough: true
  services:
    - service: APIServer
      servicePublishingStrategy:
        type: LoadBalancer
        loadBalancer:
          hostname: api.guest1.example.com   # DNS A record → MetalLB /32
    - service: OAuthServer
      servicePublishingStrategy:
        type: Route
    - service: Ignition
      servicePublishingStrategy:
        type: Route
    - service: Konnectivity
      servicePublishingStrategy:
        type: Route
---
apiVersion: hypershift.openshift.io/v1beta1
kind: NodePool
metadata:
  name: guest1-workers
  namespace: clusters
spec:
  clusterName: guest1
  replicas: 2
  release:
    image: quay.io/openshift-release-dev/ocp-release:4.22.0-x86_64
  management:
    autoRepair: true
    upgradeType: Replace
  platform:
    type: KubeVirt
    kubevirt:
      compute:
        cores: 8
        memory: 32Gi
      rootVolume:
        type: PersistentVolume
        persistentVolume:
          storageClass: ocs-storagecluster-ceph-rbd-virtualization
          size: 64Gi
```

**Nested MTU:** guest VMs sit on the hub OVN network (MTU 8900), so the hosted
cluster's own pod network MTU must be ≤ 8800. Verify this in SAT-16.

---

# PART 3F OF 10: Observability & Baseline Benchmarks

## 10. Observability

### 10.1. Early-Warning Alerts (`AlertingRule`)

```yaml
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
            summary: "Hub etcd WAL fsync p99 exceeded 10ms on {{ $labels.instance }}"
            description: "High write latency on the dedicated master etcd disk."

        - alert: EtcdBackendCommitLatencyHighEarlyWarning
          expr: |
            histogram_quantile(0.99, sum by (instance, le) (
              rate(etcd_disk_backend_commit_duration_seconds_bucket{job="etcd", namespace="openshift-etcd"}[5m])
            )) > 0.025
          for: 10m
          labels:
            severity: warning
          annotations:
            summary: "Hub etcd backend commit p99 exceeded 25ms on {{ $labels.instance }}"
            description: "Hub etcd database commit latency is elevated."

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
            summary: "Master CPU PSI stall above 20% on {{ $labels.instance }}"
            description: "Processes on a master/infra node are starved of CPU."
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
```

**Prerequisites:**
* The hosted-etcd alert needs the hub to scrape hosted etcd with the disk
  histograms kept. Verify the HyperShift metrics set (OI-04).
* The PSI (Pressure Stall Information) alerts need the `node_pressure_*` series from node-exporter.
  Check that the series exists before SAT-18 (S6).

---

# PART 3G OF 10: Disruption Testing & Recovery Runbooks

## 11. Disruption Testing

The SOP provides each runbook as a script that ends with `PASS`/`FAIL`. The
steps below are the design intent.

### 11.1. Master Maintenance (SAT-20)

Masters run no Ceph daemons, so no Ceph flag is involved. Their RBD-backed
databases move with the drain.

1. **Pre-check:** every ClusterOperator is `Available=True`, `Degraded=False`.
   etcd is 3/3 healthy. Ceph is `HEALTH_OK`, because the master databases are on RBD.
2. **Pause NHC** for the masters (`spec.pauseRequests` on `nhc-masters`).
3. **Drain:**
   ```bash
   oc adm cordon node-1.example.com
   oc adm drain node-1.example.com --ignore-daemonsets --delete-emptydir-data --force --timeout=10m
   ```
   Expect the following. LVMS-backed replicas go Pending because local PVs pin them:

   | Component | State during the outage |
   | --- | --- |
   | Routers | 2/3; one stays Pending (host-network anti-affinity) |
   | Prometheus, Alertmanager | 1/2 |
   | LokiStack ingesters | 1/2 |
   | Quay PostgreSQL, Clair PostgreSQL, ACS DBs, RHACM search DB | Rescheduled to another master. RBD volume re-attached. Brief restart only |
   | ACM, ACS Central, GitOps, Pipelines controllers | Rescheduled onto the other masters |
4. **Power off** for 600 s and check `etcdctl endpoint health --cluster` shows
   2/3 healthy. The API and ingress VIPs stay reachable. Quay serves pulls.
5. **Power on** via iLO and allow the boot budget (RISK-06). Uncordon at
   `Ready`. Check that etcd is 3/3, routers 3/3, Prometheus 2/2 and every
   ClusterOperator is healthy. Remove the NHC pause.

### 11.2. Worker Maintenance & VM Live Migration (SAT-21)

1. **Pre-check:** Ceph `HEALTH_OK`
   (`oc exec -n openshift-storage deploy/rook-ceph-tools -- ceph status`).
   The HostedCluster is `Available`.
2. **Pause NHC** for the workers (`spec.pauseRequests` on `nhc-workers`), then
   **pause NodePool auto-repair:**
   ```bash
   oc patch nodepool guest1-workers -n clusters --type merge -p '{"spec":{"management":{"autoRepair":false}}}'
   ```
3. **Drain:**
   ```bash
   oc adm drain node-4.example.com --ignore-daemonsets --delete-emptydir-data --timeout=20m
   ```
4. **Ceph:**
   * Check that the ODF/Rook disruption manager set a **host-scoped** `noout`
     (`ceph health detail` shows the drained host's OSDs flagged `noout`) (OI-05).
   * Do not set global `ceph osd set noout` by hand.
   * Ceph is `active+degraded` (2/3) for the whole window.
   * Keep the window within the ODF OSD maintenance timeout.
5. **Guests:**
   * VMs live-migrate to node-5/node-6 over `migration-network` with zero
     reboots (`/proc/uptime`).
   * Hosted etcd and kube-apiserver run at 2/3.
   * The HostedCluster stays `Available`.
6. **Restore:**
   * Uncordon node-4.
   * Wait for Ceph `HEALTH_OK` (no degraded or misplaced PGs (Ceph placement groups)).
   * Check hosted etcd is back to 3/3.
   * Set `autoRepair: true` again and remove the NHC pause.

### 11.3. Backup Set (SAT-23)

Before any planned outage (SAT-20, SAT-21) and on a schedule afterwards, keep
these items **off the cluster**. NooBaa on this hub is not a valid target,
because it is lost together with the hub.

| Item | How | Why it matters here |
| --- | --- | --- |
| Hub etcd | `oc debug node/<master> -- chroot /host /usr/local/bin/cluster-backup.sh /home/core/backup`, then copy the snapshot and static resources off the node | Only path back from a lost hub control plane. Contains the §5.6 encryption keys, so protect it as a secret |
| Hosted etcd (per hosted cluster) | `etcdctl snapshot save` in one `etcd-N` pod of `clusters-<guest>`, copied out with `oc exec … cat` (the image may not include `tar`) | Hosted etcd shares fate with Ceph (RISK-03). Losing the RBD pool loses every hosted control plane |
| Hosted secret encryption key | `oc get secret guest1-etcd-encryption-key -n clusters -o yaml` | Without it, a hosted etcd snapshot cannot be decrypted |
| ODF OSD encryption keys | Every Secret in `openshift-storage` that holds an OSD encryption key (`clusterWide: true` without a KMS (key management service)) | Without them, the OSD data cannot be read after a rebuild (RISK-02) |
| Quay PostgreSQL | `pg_dump` from the Quay database pod, plus the `quay-config-bundle` Secret | Single replica on RBD. Shares fate with Ceph |
| ACS Central | ACS backup (`roxctl central backup`, or a scheduled external backup integration) | Single-replica Central DB on RBD |
| RHACM hub | RHACM cluster-backup operator (OADP, OpenShift API for Data Protection) with an external S3 target (OI-16) | Restores managed-cluster and policy state on a new hub |

### 11.4. Unplanned Master Failure and Database Failover (SAT-26)

1. **Pre-check:** NHC is not paused. Note the master that runs Quay PostgreSQL
   and the ACS Central DB.
2. **Fail it:** power that master off through iLO without draining it.
3. **Expect:** after the NHC duration (300 s) SNR fences it and the
   out-of-service taint is applied. The database pods start on another master
   with the same RBD volumes. Quay serves pulls again and ACS Central is reachable.
   Record the time from power-off to Quay ready.
4. **Restore:** power on, wait for `Ready`, check the taint is removed and etcd is 3/3.
5. **Fallback check:** repeat once with NHC paused and use the manual
   out-of-service runbook (§8.10).

### 11.5. Live Migration under Ceph Load (SAT-25)

1. Start a steady RBD write load on Nodes 4–6 (`fio` in test pods) and record
   Ceph client latency and the hosted etcd fsync p99 as a baseline.
2. Live-migrate VMs off one worker at the configured parallelism.
3. **Pass:** migrations complete over `migration-network`; per-node outbound
   migration traffic stays within the §8.5 cap; no OSD is marked down; hosted
   etcd fsync p99 stays < 10 ms; Ceph client p99 latency stays within the limit
   set in the SOP.

---

# PART 3H OF 10: SAT Matrix & Appendices

## 12. Site Acceptance Test (SAT) Matrix

| Order | SAT | Item | Method | Pass criteria | Result |
| --- | --- | --- | --- | --- | --- |
| 1 | **SAT-02** | Hardware path & disk discovery | Live-ISO discovery on all 6 hosts | Root LD (logical drive), master Disk 3, master LVMS disks, worker reserved Disk 3 and worker OSD disks (Disks 4+) found by by-path. **All worker OSD disks the same model and size**, ROTA=0. `bond1` cabled with LACP up on **all 6 nodes** | `[ ]` |
| 2 | **SAT-03** | bond0 MTU | Full-mesh ping + pod overlay | 0 % loss at MTU 9000 host / 8900 pod | `[ ]` |
| 3 | **SAT-04** | Role audit | `oc get nodes --show-labels` | Nodes 1–3: master, control-plane, infra only. Nodes 4–6: worker, hypervisor, storage, HCP labels. No overlap | `[ ]` |
| 4 | **SAT-05** | Storage labels | `oc get nodes -l cluster.ocs.openshift.io/openshift-storage` | Exactly Nodes 4–6 | `[ ]` |
| 5 | **SAT-06** | Catalog CSV lookup | packagemanifest lookup per package/channel | Every CSV resolves for 4.22, including ACS, Loki, Logging, GitOps, Pipelines, NHC and SNR | `[ ]` |
| 6 | **SAT-07** | InstallPlan allowlist | Approval loop | Only allowlisted CSVs, all `Succeeded` | `[ ]` |
| 7 | **SAT-08** | Placement audit | Pod → node and PVC → node audit | Routers, monitoring, LokiStack, Quay, ACM/MCE hub, ACS Central, GitOps/Pipelines controllers, LVMS, NHC/SNR controllers on 1–3. **Every ODF pod** (operators, Ceph daemons, NooBaa, CSI controllers, CephFS node plugin) on 4–6. Only the RBD node plugin runs on both. RBD PVCs mounted on masters only in `quay-enterprise`, `open-cluster-management`, `stackrox` | `[ ]` |
| 8 | **SAT-10** | Storage networks MTU | Ping at MTU 9000 on `bond1.220` shims (all 6 nodes) and on `bond1.230` (workers) | All pairs 0 % loss at MTU 9000 | `[ ]` |
| 9 | **SAT-11** | Local disk & StorageClass gate | `LocalVolume` status, `lvmcluster` status, `oc get sc` | `OSD_PER_NODE` OSD disks (Disks 4+) claimed on each worker; worker Disk 3 unclaimed. LVMS `Ready` on 3 masters, using only `MASTER_LVMS_PATHS`. Exactly one default StorageClass (`ocs-storagecluster-ceph-rbd`) and one default virt class (§6.2E) | `[ ]` |
| 10 | **SAT-12** | Ceph-CSI reach | `oc get ds -n openshift-storage` after the §6.2D hold | RBD node plugin 6/6 (masters and workers), CephFS node plugin 3/3 on workers. A test RBD PVC mounts on one master and one worker | `[ ]` |
| 11 | **SAT-13** | Ceph health | `ceph status` | `HEALTH_OK`, 3 × `OSD_PER_NODE` OSDs up and in | `[ ]` |
| 12 | **SAT-16** | HCP placement & health | Pod/PVC audit in `clusters-guest1` | HCP pods on 4–6. 3/3 hosted etcd PVCs `Bound` on `ocs-storagecluster-ceph-rbd`, on 3 different workers. Hosted pod MTU ≤ 8800 | `[ ]` |
| 13 | **SAT-17** | External API reach | From the bastion: `curl -sk https://api.guest1.example.com:6443/readyz` | DNS resolves to the MetalLB `/32`. HTTP 200 | `[ ]` |
| 14 | **SAT-24** | Hosted etcd latency | Hosted etcd fsync histogram under load (load profile: OI-17) | p99 WAL fsync < 10 ms on all 3 members | `[ ]` |
| 15 | **SAT-18** | Master headroom | PromQL (App A) | Requests ≤ 60 % and p95 24 h usage ≤ 60 % (CPU and memory) on every master, with all platform services running | `[ ]` |
| 16 | **SAT-23** | Pre-outage safety baseline | Backups (§11.3), operator health, chrony | Every §11.3 item saved off the cluster: hub etcd, hosted etcd, `guest1-etcd-encryption-key`, ODF encryption keys, Quay DB, ACS backup, RHACM backup. Clock skew < 0.05 s | `[ ]` |
| 17 | **SAT-14** | Hub etcd latency stress | `etcd-perf` (image pinned as a parameter) against a test directory on master Disk 3. Never mount the live `/var/lib/etcd` with `:Z`, which relabels etcd's data | p99 fdatasync < 10 ms on all masters | `[ ]` |
| 18 | **SAT-20** | Master maintenance outage | §11.1 | All §11.1 checks pass | `[ ]` |
| 19 | **SAT-21** | Worker drain & VM migration | §11.2 | All §11.2 checks pass | `[ ]` |
| 20 | **SAT-25** | Migration under Ceph load (NEW) | §11.5 | All §11.5 checks pass | `[ ]` |
| 21 | **SAT-26** | Master crash & DB failover (NEW) | §11.4 | All §11.4 checks pass | `[ ]` |

SAT-01 (support waiver), SAT-09, SAT-15, SAT-19 and SAT-22 are not used in Model 1.

---

## Appendix A: Master Headroom PromQL (SAT-18)

```promql
# 1. Committed CPU requests per master <= 60 %
count(
  (sum(cluster:namespace:pod_cpu:active:kube_pod_container_resource_requests{resource="cpu"}
  * on(node) group_left() kube_node_role{role="master"}) by (node)
    / sum(kube_node_status_allocatable{resource="cpu"}
  * on(node) group_left() kube_node_role{role="master"}) by (node)) <= 0.60
) == 3

# 2. Committed memory requests per master <= 60 %
count(
  (sum(cluster:namespace:pod_memory:active:kube_pod_container_resource_requests{resource="memory"}
  * on(node) group_left() kube_node_role{role="master"}) by (node)
    / sum(kube_node_status_allocatable{resource="memory"}
  * on(node) group_left() kube_node_role{role="master"}) by (node)) <= 0.60
) == 3

# 3. p95 CPU usage over 24 h per master <= 60 %
count(
  quantile_over_time(0.95,
    (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])))[24h:5m])
  * on(instance) group_left()
  label_replace(kube_node_role{role="master"}, "instance", "$1", "node", "(.+)")
  <= 0.60
) == 3

# 4. p95 memory usage over 24 h per master <= 60 %
count(
  quantile_over_time(0.95,
    (1 - avg by (instance) (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes))[24h:5m])
  * on(instance) group_left()
  label_replace(kube_node_role{role="master"}, "instance", "$1", "node", "(.+)")
  <= 0.60
) == 3
```

---

## Appendix D: Known Limitations & Risk Register

| Risk ID | Area | Behaviour / constraint | Owner |
| --- | --- | --- | --- |
| **RISK-02** | ODF encryption | `clusterWide: true` stores OSD keys in Kubernetes Secrets. Back them up (SAT-23). Moving to a KMS is recommended | `[ ________ ]` |
| **RISK-03** | Hosted etcd on ODF | Hosted etcd shares fate with Ceph. A Ceph outage takes down every hosted control plane. fsync latency depends on Ceph and `bond1` (SAT-24, alert). Replaces the Rev 8.0 "one HA (high availability) hosted cluster per Disk 3" limit. Mitigation: SAT-24 gate, alert, and the local-disk fallback with its trigger (§9.2, Appendix I) | `[ ________ ]` |
| **RISK-04** | Ceph N−1 | With 3 hosts and replica 3, losing or draining a worker leaves 2/3 replicas. Ceph cannot self-heal until the host returns. Keep usage under the §3.3 safe-fill level | `[ ________ ]` |
| **RISK-05** | NodePool auto-repair | Guest workers go unready during worker maintenance. Pause auto-repair (SAT-21) | `[ ________ ]` |
| **RISK-06** | Boot budget | DL385 Gen11 POST (power-on self-test) can take up to 12 min (`BOOT_BUDGET_SECS=720`). Size BMC (baseboard management controller) reboot windows to match | `[ ________ ]` |
| **RISK-07** | Local infra PVs | Rev 8.2 moves the single-replica databases (Quay, Clair, ACS, RHACM search) to RBD. Remaining: Prometheus, Alertmanager and LokiStack run with one replica less while a master is out, and LokiStack's single-instance components pause. RBD database failover after a crash depends on fencing (§8.10, SAT-26) | `[ ________ ]` |
| **RISK-08** | Master bond0 | Router traffic and Quay pulls share master `bond0` with etcd Raft. Watch SAT-14 and bond0 utilisation. A sharded worker IngressController is the fallback | `[ ________ ]` |
| **RISK-09** | Worker N+1 | Two workers must absorb the VMs, HCP pods and Ceph I/O of the third. Keep worker committed requests ≤ 60 % | `[ ________ ]` |
| **RISK-10** | LVMS + ODF | LVMS and ODF together on one 4.22 cluster must be confirmed as supported (OI-02). Fallback: LSO `LocalVolume` on master Disks 4+ (one PV per disk) | `[ ________ ]` |
| **RISK-11** | RBD on masters | ODF calls ODF PVCs on control-plane nodes *"not recommended"*. A stalled `krbd` device can block tasks and unmounts on a master that also runs hub etcd and the API. Mitigations in §6.5. The node-plugin procedure is Red Hat-documented (KCS 6110221, 7144083). The Multus client part has no explicit Red Hat statement and is **accepted by the owner** (OI-11 closed 2026-12-15) | `[ ________ ]` |
| **RISK-12** | Shared `bond1` | Ceph public traffic and live migration share the `bond1` links. A VLAN does not reserve bandwidth. Mitigation: migration cap (§8.5), SAT-25. Future: a third network on its own bond (OI-12) | `[ ________ ]` |
| **RISK-13** | Automated remediation | SNR reboots a node it judges unhealthy, including a master that is only partitioned. NHC remediates one control-plane node at a time. Pause NHC during planned work (§8.10) | `[ ________ ]` |

---

## Appendix F: 4.22 (EUS) → 5.0 Upgrade Readiness Gate

Run and sign off all checks before changing the channel from `stable-4.22` to
`stable-5.0`. The upgrade is allowed only once Red Hat publishes a supported
4.22 → 5.0 path.

1. **Removed APIs:**
   ```bash
   oc get apirequestcounts -o custom-columns=NAME:.metadata.name,REMOVED:.status.removedInRelease,REQUESTS:.status.requestCount | grep -v '<none>'
   ```
2. **Container runtime:** `crun` on every pool, with no `runc` overrides.
3. **Taint keys:** every infra workload tolerates both `master` and
   `control-plane` (§5.5). Check with SAT-08.
4. **Operator order:** move ODF, LVMS, CNV (Container-native Virtualization, now OpenShift Virtualization), RHACM, Quay, ACS, Logging/Loki,
   GitOps, Pipelines, NHC and SNR to their 5.0-compatible streams before the
   cluster payload upgrade.

---

## Appendix G: Open Items (verify before re-sign-off)

| ID | Item | Where |
| --- | --- | --- |
| OI-01 | ABI on 4.22 renders an install-time KubeletConfig at bootstrap. If not, apply it on Day-1 | §5.3C |
| OI-02 | LVMS 4.22 namespace (`openshift-lvm-storage`) and support for LVMS + ODF on one cluster | §6.3, RISK-10 |
| OI-03 | `quay-enterprise` namespace node-selector/defaultTolerations take effect on 4.22. Otherwise use QuayRegistry overrides | §7.1, §8.2 |
| OI-04 | HyperShift metrics set keeps the hosted etcd disk histograms that the hub scrapes | §10.1 |
| OI-05 | ODF 4.22 sets a host-scoped `noout` on drain, and the OSD maintenance timeout value | §11.2 |
| OI-06 | **Closed in Rev 8.2:** all ODF operators run on the workers (default placement), so the question no longer applies | §6.2D |
| OI-07 | Subscription exemption on masters. The current Self-managed OpenShift subscription guide lists Quay, ODF, RHACM, ACS, GitOps, Pipelines, OpenShift Observability and hosted control planes as infrastructure workloads. Confirm the conditions: no tenant pods on masters; ACS, Logging and Pipelines serving tenant workloads; ODF entitlement counted on the worker cores only | Exec #6, §8.6–8.9 |
| OI-08 | Red Hat publishes a supported 4.22 → 5.0 upgrade path | Appendix F |
| OI-09 | Highest stable Butane `openshift` variant for 4.22 | §5.2, §5.3 |
| OI-10 | Red Hat's documented position on hosted etcd storage for HCP on KubeVirt/bare metal (ODF RBD vs LVMS), and how KCS 6970988 applies to hosted etcd. Until it closes, ODF RBD is this design's choice, **not** a stated Red Hat recommendation | §9.2, Appendix I |
| OI-11 | **Closed 2026-12-15 — owner-accepted risk (RISK-11), not a Red Hat confirmation.** *Evidence part:* running the Ceph-CSI RBD node plugin on masters so they mount ODF PVCs is a Red Hat KCS procedure (KCS 6110221; ODF 4.19+ via the `Driver` CR, KCS 7144083). *Accepted part:* masters as Ceph **public-network clients on Multus** (`odf-pub-shim` on `bond1.220`, no Ceph pods) have no explicit Red Hat statement; the Multus reference architecture asks for a support exception for deviations and assumes control-plane nodes run no ODF-backed applications. The owner accepts this under RISK-11 with the §6.5 mitigations | Exec #2, §6.1, §6.5, RISK-11 |
| OI-12 | Third network on a separate bond (backup or migration traffic) to take migration off `bond1` | §3.2, RISK-12 |
| OI-13 | **Closed 2026-12-15.** ODF 4.19+ moved Ceph-CSI settings from `rook-ceph-operator-config` to the per-driver `Driver` CRs (KCS 6110221 note, KCS 6408481). Supported knob: `drivers.csi.ceph.io` `openshift-storage.rbd.csi.ceph.com`, `spec.nodePlugin.tolerations`, tolerations only (KCS 7144083). The `Driver` CR is the source of truth and is not reverted (owner review of KCS 7144083 / 6408481). The 4.22 `cephcsi-operator` bundle CRD (custom resource definition) has `spec.nodePlugin.tolerations` and no `nodeAffinity` field (schema check, 2026-12-15). On-target proof stays SAT-12 (§6.2D hold) | §6.2D, SAT-12 |
| OI-14 | **Closed 2026-12-15.** Package names and channels (ACS, Loki, Logging, GitOps, Pipelines, NHC, SNR) checked against `redhat-operator-index:v4.22` (snapshot 2026-12-15): all present; the Loki/Logging channel was the placeholder `stable-6.x` and is now `stable-6.7`. CR fields used in §8.4 and §8.6–8.10 validated against the CRD schemas of the 4.22 head bundles (Central, LokiStack, ClusterLogForwarder, GitopsService, TektonConfig, NodeHealthCheck, SelfNodeRemediationConfig, MultiClusterHub). Not checkable offline (CRDs created at run time): the AddOnDeploymentConfig and Search patches, which VZ-04 reads back. SAT-06 / OP-01 still re-check channels on the day | §1, §7.2, §8 |
| OI-15 | SNR agent tolerations on the masters, watchdog availability on DL385 Gen11 RHCOS, and NHC behaviour for control-plane nodes | §8.10, SAT-26 |
| OI-16 | External S3 target (endpoint, bucket, credentials) for the RHACM cluster-backup operator (OADP). Owner supplies it; SAT-23 stays open until it exists and a `BackupSchedule` is Enabled | §11.3, SAT-23 |
| OI-17 | SAT-24 load profile: what load, how long, measured over which window (proposal: about 1 h of hosted-cluster API churn, for example kube-burner `cluster-density-v2`, plus a steady RBD write load on Nodes 4–6). Owner decides; until then the SAT-24 result has no agreed load behind it | §9.2, SAT-24 |

---

## Appendix H: Changes from Rev 8.0

| Ref | Rev 8.0 | Rev 8.1 |
| --- | --- | --- |
| Topology | Nodes 1–3 pure control plane. All infra on workers | Nodes 1–3 **master + infra** (owner clarification) |
| D1 | Ceph daemon placement implied | **All** Ceph daemons and NooBaa on Nodes 4–6. Master maintenance is Ceph-free |
| D2 | Monitoring PVCs on Ceph RBD | Master infra PVCs on **LVMS local** Disks 4+ (`lvms-infra`, cluster default). Masters off the storage network |
| D3 | Worker Disk 3 = LSO `local-sc-etcd`. OSDs on Disks 4–5 | **All** worker data disks, Disk 3 included, are OSDs. `OSD_PER_NODE`. Same-size gate in SAT-02 |
| Hosted etcd | LSO `LocalVolume` on worker Disk 3 | Pods in `clusters-<guest>` on **ODF RBD**. §9.2 LocalVolume removed. RISK-03 rewritten. SAT-24 and alert added |
| X1 | node-6 DNS `10.10.2` | Agent-config template + per-host table. DNS `10.10.10.2` everywhere |
| X2 | No labelling step | §5.4 Day-1 labelling (adds the `infra` role on masters) |
| X3 | Hardcoded `…-nvme-1` by-paths | Paths measured in SAT-02, used as parameters |
| X4 | LVS (LocalVolumeSet) could race the etcd LocalVolume for Disk 3 | Disk 3 is now an OSD, so there is no race. `maxDeviceCount` = `OSD_PER_NODE` |
| X5 | Pinned `startingCSV`, no approval step | Run-time CSV lookup and InstallPlan allowlist (§7.2) |
| X6 | No default StorageClass | `lvms-infra` cluster default, RBD-virtualization default virt class (§6.2E) |
| X7 | HostedCluster without `secretEncryption` | aescbc key Secret + `secretEncryption` |
| X8 | SATs referenced missing scripts and appendices | Runbooks are design intent. The SOP provides PASS/FAIL scripts. Missing appendices are not referenced |
| Network | bond0 without hash policy. No Whereabouts reconciler | `xmit_hash_policy: layer3+4`, `lacp_rate: fast`. Reconciler §6.1C |
| Day-0 | No chrony. Butane 4.21. No restorecon | Chrony MCs (MachineConfigs), Butane source on the 4.22 variant, restorecon unit |
| Placement | Infra components with worker nodeSelectors | `infra` nodeSelector + dual-key tolerations. Subscription `config` for operators |
| Runbooks | SAT-21 implied manual `noout` | Rook host-scoped `noout` checked. Quay-DB-aware master choice in SAT-20 |
| SAT order | SAT-13 after SAT-16 | SAT-13 before SAT-16. SAT-24 added. SAT-12 = 3/3 workers, 0 masters |
| Stack claims | "Direct upgrade compatibility to 5.0". RHCOS 10 `x86-64-v4`. oc-mirror listed | "Built to carry forward" + gate. `x86-64-v3`. Connected install, oc-mirror out of scope |
| Status | "Approved & signed off for field execution" | Draft — pending re-sign-off |
| Hub etcd encryption | Not covered | `aesgcm` on Day-1 (§5.6) |
| Default StorageClass | Not enforced | Exactly one cluster default and one virt default, checked in SAT-11 (§6.2E) |
| Backups | SAT-23 listed items without a procedure | Backup set with methods, kept off the cluster, RHACM backup added (§11.3) |
| SAT-14 | `etcd-perf` could relabel live `/var/lib/etcd` | Test directory only, no `:Z` |

---

## Appendix J: Changes from Rev 8.1 (Rev 8.2)

Source: the 2026-12-15 placement and storage review with an external reviewer.

| Ref | Rev 8.1 | Rev 8.2 |
| --- | --- | --- |
| Name | "Model 1-CI" | **Model 1** (Naming note) |
| ODF placement | `odf-operator`, `ocs-operator`, `odf-console`, `noobaa-operator` on masters | **All ODF pods on Nodes 4–6** (default placement). OI-06 closed |
| Ceph control daemons on masters | Rejected | Still rejected: no availability gain (I/O stops at 2 workers down anyway), adds master/storage coupling, masters would become ODF storage nodes |
| Masters as ODF storage nodes | Not considered | Rejected (support confirmation, Ceph network, OSD load next to hub etcd, master maintenance no longer Ceph-free) |
| Master storage | All infra PVCs on LVMS. Masters off the storage network | **Hybrid:** single-replica DBs (Quay, Clair, ACS, RHACM search) on RBD; Prometheus, Alertmanager, LokiStack on LVMS. Masters are RBD consumers: RBD node plugin + `odf-pub-shim` on `bond1.220` (§6.4, §6.5) |
| Default StorageClass | `lvms-infra` | `ocs-storagecluster-ceph-rbd`. `lvms-infra` named only. Also fixes worker PVCs without a class landing on a master-only class |
| CSI node plugins | 3/3 workers, 0 masters | RBD 6/6, CephFS 3/3 workers. `Driver` CR tolerations (KCS 7144083; OI-13 closed) |
| Worker Disk 3 | ODF OSD (D3) | **Reserved** (hosted-etcd fallback). OSDs on Disks 4+ via `LocalVolume` by path |
| Hosted control planes | Workers, hosted etcd on RBD | Unchanged (reaffirmed). Fallback now uses the reserved Disk 3 without OSD removal |
| Live migration | `bond0`, 1 GiB/s × 2 per node (≈ 17 Gbit/s) | `bond1.230` `migration-network`, 512 MiB/s × 2 per node. SAT-25 |
| Fencing | None | NHC + SNR, manual out-of-service runbook. SAT-26 |
| Platform services | Routers, monitoring, Quay, RHACM | Adds ACS Central, LokiStack, GitOps, Pipelines controllers on masters |
| Subscriptions | Exemption to be cited (OI-07) | Guide list cited; conditions remain under OI-07 |
| Alerts | 4 rules | Adds `MasterIOPressureHigh` (RISK-11) |
| Risks / OIs | RISK-02…10, OI-01…10 | RISK-07 narrowed; RISK-11, 12, 13 added; OI-11, OI-12…15 added; OI-11 (owner-accepted) and OI-13 closed |
| Not adopted from the review | — | CephFS node plugin on masters (no master CephFS use; PostgreSQL on CephFS unsupported). LokiStack compactor on RBD (LokiStack takes one class for all PVCs) |

### J.1. Validation Status at Rev 8.2 (Known Limits)

Rev 8.2 and its SOP were tested only as far as a single-node CodeReady
Containers (CRC, OCP 5.0) cluster allows. Nothing has run on the 6-node target.

| Area | Tested how | Not yet verified |
| --- | --- | --- |
| Placement, operator and read-back checks | Live on CRC, read-only `oc` shim | 6-node behaviour (taints, 3-node quorum, ODF, CNV, HCP) |
| SOP gate library | Automated test, 16/16 pass | — |
| Part 10 SAT scripts (SAT-13, 14, 18, 23, 24) | Dry-run and parsing against canned output | The real commands: Ceph CLI paths (rook-ceph-operator pod), hosted etcdctl certificate paths, Quay `pg_dump` command (written from memory), etcd-perf output format |
| G-02 data-disk wipe | Fake SSH output | Real wipe on the live ISO |
| Revert steps | Written, marked not run | Live revert tests |

Still open, outside this revision: Part 11 runbook scripts, SOP Appendix D,
owner items OI-16 and OI-17, and the owner sign-offs (G-01, G-03, G-05, G-06,
RISK-02 … RISK-13). The first real check of all items above is the 6-node run.

## Appendix I: Hosted etcd Storage — Investigation (2026-12-15)

Owner investigation, recorded with review notes. Claims marked ⚠ are not yet
verified against Red Hat HCP documentation (OI-10).

### I.1. Position

Hosted control-plane components, including hosted etcd, run as pods in
`clusters-<guest>` on the hub. This design backs hosted etcd with ODF Ceph RBD
(`ocs-storagecluster-ceph-rbd`). The investigation holds that this is the
standard HCP pattern on bare-metal management clusters ⚠. Its precondition is
all-NVMe Ceph with dedicated 25G+ storage networking, which this design meets
(§3.2: NVMe OSDs, 25/100G `bond1.220`).

### I.2. Why ODF RBD

* **Dynamic provisioning:** hosted etcd is a 3-replica StatefulSet that needs
  dynamic RWO volumes. Ceph RBD is the cluster's native dynamic block provider.
* **Portability:** an RBD volume can re-attach on another worker, so a member is
  not tied to one node's disk.
* **Scale:** many hosted control planes share one Ceph pool. Whole-disk LSO
  gives one HA hosted cluster per disk set unless disks are partitioned in advance.

### I.3. Latency Nuance

* Every etcd write needs a synchronous `fdatasync`. The working target is
  **p99 WAL fsync < 10 ms**.
* **Ceph multiplier:** each fsync goes client → primary OSD → 2 replica OSDs →
  acknowledgement, all over the network.
* KCS 6970988 states that Ceph is not recommended for etcd. The investigation
  reads this as aimed mainly at the hub's own control-plane etcd ⚠ (the KCS does
  not say this). In this design the hub's etcd is on a dedicated local NVMe
  (master Disk 3), which is consistent with either reading.
* The investigation expects RBD to meet < 10 ms under normal load on all-NVMe
  Ceph with 25/100G networking. This design **proves** it with SAT-24 and does
  not assume it.

### I.4. Comparison

| Criterion | ODF Ceph RBD (chosen) | LSO whole disk (Rev 8.0) | LVMS on one worker disk (review addition) |
| --- | --- | --- | --- |
| Status in this design | Primary | Rejected | Preferred fallback |
| Red Hat position | ⚠ Claimed standard; verify (OI-10) | Workaround | ⚠ Used in Red Hat HCP examples (`lvm-storageclass`); verify (OI-10) |
| Failover mobility | Volume re-attaches on any worker. **With 3 workers and HA anti-affinity there is no spare node**, so a failed worker still leaves 2/3 | None: the member waits for its node | None: the member waits for its node |
| Scalability | Bounded by Ceph capacity and latency | One HA hosted cluster per disk set (old RISK-03) | Bounded by the disk's capacity. No repartitioning |
| Write performance | Network + 3-way replication. Needs all-NVMe and 25G+ | Raw local NVMe | Raw local NVMe (thin LV (logical volume)) |
| Effect on ODF (Rev 8.2: worker Disk 3 reserved) | None | None (uses the reserved Disk 3) | None (uses the reserved Disk 3) |

### I.5. Review Notes

1. **Recommendation claim ⚠.** The cited KCS argues against Ceph for etcd in
   general terms. Treat ODF RBD as this design's choice until OI-10 closes.
2. **Mobility in this topology.** The portability benefit appears only with
   ≥ 4 hypervisor workers. With 3, the benefits today are scale, no disk
   planning, and member data surviving node replacement.
3. **Thresholds ⚠.** The claim that 20–30 ms fsync "triggers leader elections"
   is not from the cited source. Elections are driven by etcd's heartbeat and
   election timeouts. This design gates and alerts at 10 ms p99.
4. **Fallback cost.** Under Rev 8.1 (D3) the fallback removed one OSD per
   worker. Rev 8.2 reserves worker Disk 3, so the fallback needs no OSD removal.
   Make the call on the dedicated test hardware run, before production.
5. **Fallback trigger.** SAT-24 p99 ≥ 10 ms under load, or a sustained
   `HostedEtcdFsyncLatencyHigh` alert, with `bond1` and Ceph congestion ruled out.

**Sources**
- [Red Hat OpenShift Life Cycle Policy](https://access.redhat.com/support/policy/updates/openshift)
- [Should I use Ceph or ODF to back etcd for my OpenShift cluster? (KCS 6970988)](https://access.redhat.com/articles/6970988)

---

## Appendix K: Abbreviations

Each abbreviation is spelled out at its first use from the Executive Summary on. Identifiers such as
`SAT-08`, `RISK-11`, `OI-14` and `DEC-17` use the prefixes below. Row IDs in the change tables (D1–D3,
X1–X8) are only labels.

| Abbreviation | Meaning |
| --- | --- |
| ABI | Agent-Based Installer |
| ACM | Advanced Cluster Management |
| ACS | Red Hat Advanced Cluster Security for Kubernetes |
| API | Application programming interface |
| BMC | Baseboard management controller |
| CD | Continuous delivery (as in Argo CD) |
| CNV | Container-native Virtualization, now OpenShift Virtualization |
| CPU | Central processing unit |
| CR | Custom resource |
| CRC | CodeReady Containers / OpenShift Local, a single-node test cluster |
| CRD | Custom resource definition |
| CSI | Container Storage Interface |
| CSV | ClusterServiceVersion, the OLM install record of an operator version |
| DB | Database |
| DEC | Design decision |
| DNS | Domain Name System |
| EUS | Extended Update Support |
| HA | High availability |
| HCP | Hosted control planes |
| HPE | Hewlett Packard Enterprise |
| HTTP | Hypertext Transfer Protocol |
| HW | Hardware |
| ICMP | Internet Control Message Protocol |
| ID | Identifier |
| IP | Internet Protocol |
| ISO | Bootable disk image |
| JBOD | Just a bunch of disks, no RAID |
| KCS | Knowledge-Centered Service article |
| KMS | Key management service |
| LACP | Link Aggregation Control Protocol |
| LD | Logical drive |
| LSO | Local Storage Operator |
| LV | Logical volume |
| LVM | Logical Volume Manager |
| LVMS | Logical Volume Manager Storage |
| LVS | LocalVolumeSet |
| MAC | Media access control address |
| MC | MachineConfig |
| MCE | Multicluster engine for Kubernetes |
| MDS | Ceph metadata server |
| MGR | Ceph manager daemon |
| MON | Ceph monitor daemon |
| MTU | Maximum transmission unit |
| NHC | Node Health Check |
| NVMe | Non-Volatile Memory Express |
| OADP | OpenShift API for Data Protection |
| OBC | ObjectBucketClaim |
| OCP | OpenShift Container Platform |
| OD | SOP step prefix: ODF / storage steps |
| ODF | OpenShift Data Foundation |
| OI | Open item, Appendix G |
| OLM | Operator Lifecycle Manager |
| OP | SOP step prefix: operator install steps (Part 5) |
| OPP | OpenShift Platform Plus |
| OS | Operating system |
| OSD | Ceph object storage daemon |
| OVN | Open Virtual Network |
| PG | Ceph placement group |
| PL | SOP step prefix: platform service placement (Part 8) |
| PMTUD | Path MTU Discovery |
| POST | Power-on self-test |
| PSI | Pressure Stall Information |
| PV | Persistent volume |
| PVC | Persistent volume claim |
| RAID | Redundant array of independent disks |
| RBD | RADOS Block Device |
| RGW | Ceph RADOS Gateway |
| RHACM | Red Hat Advanced Cluster Management for Kubernetes |
| RHCOS | Red Hat Enterprise Linux CoreOS |
| RISK | Risk Register entry, Appendix D |
| RWO | ReadWriteOnce access mode |
| RWX | ReadWriteMany access mode |
| S3 | Amazon S3-compatible object storage API |
| SAT | Site Acceptance Test |
| SN | SOP step prefix: secondary storage network (Part 6) |
| SNR | Self Node Remediation |
| SOP | Standard operating procedure |
| TSDB | Time-series database |
| VIP | Virtual IP address |
| VLAN | Virtual LAN |
| VM | Virtual machine |
| VZ | SOP step prefix: virtualization and hosted control planes (Part 9) |
| WAL | Write-ahead log |
