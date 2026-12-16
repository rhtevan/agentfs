---
type: Decision Record
title: OPP hub 6-node SOP — design decisions
description: Decisions that shape the SOP, with the source position, what changed and why (DEC-01…DEC-23). Aligned with strategy.md Rev 8.2 (Model 1, hybrid master storage) — DEC-01/02 superseded by DEC-13/14, DEC-15 superseded in part by DEC-17/18, D3 superseded by DEC-19.
tags: [adr, openshift, odf, hcp, lvms, abi, sop, model-1, acs, logging, fencing]
timestamp: 2026-12-15T17:45:00-05:00
---

# Design decisions

Every entry has three parts: **decision**, **why**, and **consequences in the SOP**.

**Guiding design: [strategy.md](./strategy.md) Rev 8.2 (Model 1).** It
replaces "Rev 6" (the earlier signed-off design, OCP 5.0 baseline, two
volumes, Model 2) as the source the SOP is derived from. Rev 6 is still
quoted where a decision or finding came from it. A place where the SOP adds to
or differs from Rev 8.2 is listed in
[SOP Appendix B — deviations](./sop.md#appendix-b--deviations-from-the-guiding-design).

| ID | Decision | Status | Date |
|---|---|---|---|
| DEC-01 | Model 2 converged topology, gated by 7 mandatory gates | **Superseded by DEC-13** | 2026-12-14 |
| DEC-02 | The hardware spec is authoritative over Rev 6 storage text. Hosted etcd uses LVMS first, LSO partitions as fallback | **Superseded by DEC-14** | 2026-12-14 |
| DEC-03 | Agent-Based Installer, connected | Accepted (user) | 2026-12-14 |
| DEC-04 | Target is OCP 4.22. Forward-compatibility with OCP 5 is built into the seams | Accepted (user) | 2026-12-14 |
| DEC-05 | SOP is the master copy. The skill is derived from it | Accepted | 2026-12-14 |
| DEC-06 | Dedicated test hardware plus a reset phase. "Done" means two clean passes in a row | Accepted (user) | 2026-12-14 |
| DEC-07 | Missing referenced sections are written new and marked as such | Accepted (user) | 2026-12-14 |
| DEC-08 | All site values live in one params file outside the bundle | Accepted | 2026-12-14 |
| DEC-09 | Versions and CSVs are looked up at run time, never pinned in the SOP | Accepted (fix B6) | 2026-12-14 |
| DEC-10 | Master KubeletConfig and chrony are applied by Day-0 manifests, not left to defaults. Master KubeletConfig has a Day-1 fallback | Accepted (fix H9). Amended 2026-12-15 (strategy §5.3C, OI-01) | 2026-12-14 |
| DEC-11 | Copy-paste execution contract | Accepted | 2026-12-14 |
| DEC-12 | Wildcard routes on the hub ingress. Routers stay on Nodes 1–3 | Accepted (owner) | 2026-12-15 |
| DEC-13 | Model 1 topology: Nodes 1–3 master + infra, Nodes 4–6 worker + hypervisor + storage + HCP | Accepted (owner, strategy Rev 8.1). Amended by DEC-16, DEC-17, DEC-19 (Rev 8.2) | 2026-12-15 |
| DEC-14 | Hosted etcd on ODF RBD (`ocs-storagecluster-ceph-rbd`), gated by SAT-24, with a local-disk fallback | Accepted (owner, strategy §9.2, App. I). Reaffirmed in Rev 8.2; fallback target is now the reserved worker Disk 3 (DEC-19) | 2026-12-15 |
| DEC-15 | Master infra PVCs on LVMS (`lvms-infra`, master Disks 4+), cluster default StorageClass | Accepted (owner D2, strategy §6.3). **Superseded in part by DEC-17 and DEC-18** | 2026-12-15 |
| DEC-16 | All of ODF on Nodes 4–6, operators included (option W) | Accepted (owner + reviewer, strategy Rev 8.2 §6.2D) | 2026-12-15 |
| DEC-17 | Hybrid master storage: single-replica databases on ODF RBD, replicated/TSDB data on LVMS. Masters are RBD consumers | Accepted (owner + reviewer, strategy §6.4, §6.5). OI-11 closed as owner-accepted risk (RISK-11) | 2026-12-15 |
| DEC-18 | Cluster default StorageClass is `ocs-storagecluster-ceph-rbd`. `lvms-infra` is used only when named | Accepted (strategy §6.2E) | 2026-12-15 |
| DEC-19 | Worker Disk 3 reserved (hosted-etcd fallback). OSDs on Disks 4+ through `LocalVolume` by path. Supersedes D3 | Accepted (owner A1, strategy §3.2, §6.2B) | 2026-12-15 |
| DEC-20 | Live migration on `bond1.230` (`migration-network`) with a per-node bandwidth cap | Accepted (owner B, strategy §6.1D, §8.5) | 2026-12-15 |
| DEC-21 | Fencing with NodeHealthCheck + Self Node Remediation; manual out-of-service runbook as fallback | Accepted (owner C, strategy §8.10) | 2026-12-15 |
| DEC-22 | New platform services on the masters: ACS Central, LokiStack, GitOps, Pipelines controllers | Accepted (owner E2–E8, strategy §8.6–§8.9) | 2026-12-15 |
| DEC-23 | Topology name back to "Model 1" (Rev 8.1 label "Model 1-CI" retired) | Accepted (owner) | 2026-12-15 |

---

## DEC-01 — Model 2 converged topology

> **Superseded by DEC-13 (2026-12-15).** Kept as history. Masters no longer
> run Ceph, the SAT-01 support waiver (G-01 Gate 3 below) is retired, and
> the gate list is restated under DEC-13.

**Decision.** Nodes 1–3 are master + infra + ODF storage and keep the
`node-role.kubernetes.io/master:NoSchedule` taint. Nodes 4–6 are worker +
hypervisor + HCP (hosted control plane pods run on the workers, Option A).

**Why.** Rev 6 chose it. Six servers, and the hub needs both ODF and
virtualization capacity.

**Consequences.** The 7 mandatory gates are hard stops in the SOP:

| Gate | SOP step |
|---|---|
| 1. etcd on a dedicated disk at install time | D0-04 (Butane 98-var-lib-etcd) |
| 2. Hardware path validation on all 6 nodes | G-02 |
| 3. Written Red Hat validation (SAT-01) | G-01, a hard stop before ISO generation (H8) |
| 4. Hosted etcd storage | Part 9 (see DEC-02) |
| 5. ≤ 60 % committed requests on masters | Part 10 SAT-18 + Part 4 KubeletConfig |
| 6. Master-taint tolerations on everything placed on masters | Parts 4–8, audited in Part 5 (gap fill GAP-08) |
| 7. MTU 9000 host / 8900 OVN | D0-03, SAT-03, SAT-10 |

Model 1 (separate infra) is the supported default and the fallback if G-01 is denied.

## DEC-02 — Hardware spec is authoritative over Rev 6 storage text

> **Superseded by DEC-14 (2026-12-15).** Kept as history. Hosted etcd no
> longer uses worker Disk 3: under strategy D3 every worker data disk, Disk 3
> included, is an ODF OSD, and hosted etcd uses ODF RBD. `lvms-etcd`,
> `local-sc-etcd`, `HCP_ETCD_MODE`, `HCP_ETCD_SLOTS` and the
> `hcp-etcd-N` partitions are removed from the SOP. The "measured by-path"
> rule (row "Controller mode") still applies.

**Decision (user, 2026-12-14).** Where the hardware spec and Rev 6
conflict, the hardware spec wins:

| Topic | Rev 6 said | SOP now uses (hardware spec) |
|---|---|---|
| Hosted etcd storage | LSO `LocalVolume` `local-sc-etcd`, whole Disk 3 | **LVMS** on worker Disk 3, `deviceClass: etcd` → StorageClass **`lvms-etcd`**. Fallback: LSO on Disk 3 **partitions** |
| HA hosted clusters supported | "Maximum of one" (RISK-03) | Limited by Disk 3 capacity (LVMS) or by `HCP_ETCD_SLOTS` (fallback) |
| OSDs per master | "Exactly 2 free NVMe/node" (SAT-11) | `OSD_PER_NODE` = number of identical JBOD disks in Bays 4–8+ |
| Controller mode | NVMe by-path `…-nvme-1` | Mixed/HBA tri-mode. Paths are measured in G-02 and may be `…-scsi-…` |

**Spec text correction.** The spec says `--etcd-storage-class=lvm-storageclass`.
LVMS names its StorageClass `lvms-<deviceClassName>`, so a class called
`lvm-storageclass` never exists. The SOP uses device class `etcd`, which gives
StorageClass `lvms-etcd`.

**Why a "number of hosted clusters" matters only for the fallback.**
Hosted etcd is local storage. One HA HostedCluster needs **3 PVs, one
on each of the 3 workers**, because its 3 etcd members are spread across
nodes.

* **LVMS (primary):** PVs are carved from a volume group on Disk 3 when
  a claim needs one. You do not need to know how many hosted clusters
  will exist. Each extra HA cluster takes `HCP_ETCD_SIZE` per worker
  until Disk 3 is full.
* **LSO (fallback):** LSO creates **one PV per block device** and
  cannot split a disk. A whole Disk 3 gives 1 PV per worker, which is
  3 PVs, which is **exactly one** HA hosted cluster (Rev 6 RISK-03).
  To host more, Disk 3 must be pre-cut into `HCP_ETCD_SLOTS` partitions
  per worker. The cut is fixed when it is made: it is first-boot
  Ignition only, or a destructive manual repartition later.
  So the fallback needs a planned maximum.
* **Default when no number is planned:** `HCP_ETCD_SLOTS=4` (one
  production guest, one upgrade/test guest, and two spare). Partition
  size = `floor(Disk3 / 4)`. Change it before Day-0 if the plan changes.

**Both options pin nodes.** A local PV binds the etcd member to that
node. If a worker is lost, its etcd member stays Pending until the PVC
is deleted and re-bound (SOP Part 11 runbook). LVMS fixes the **number** of
PVs, not node pinning.

**Go/no-go.** LVMS coexisting with ODF on the same cluster on 4.22
must be confirmed as supported in G-01. If it is denied, use the
fallback.

## DEC-03 — Agent-Based Installer, connected

**Decision.** The install uses `openshift-install agent create image`
with `install-config.yaml`, `agent-config.yaml` and `openshift/` extra
manifests. The cluster has direct registry access, so no mirror is needed.

**Consequences.** The agent ISO certificates are valid for 24 h, so you
must boot and install within 24 h of generating the ISO. Do not power
off the whole cluster in its first 24 h (M8). `openshift-install`
**consumes** the input files, so the SOP copies them first. Gate G-01
must pass before the ISO is generated.

## DEC-04 — OCP 4.22 target, OCP 5 seams

**Decision.** All commands, APIs and channels are checked against 4.22.
Things that could change in OCP 5 are collected in
[ocp5-compat-seams.md](./ocp5-compat-seams.md) and are parameterised
or written to handle both versions. The SOP claims "validated against
4.22 docs, built to carry forward". It does not claim to be
"OCP 5 compatible".

## DEC-05 — SOP is the master copy

**Decision.** [sop.md](./sop.md) is the single source of truth for the
**procedure**. [strategy.md](./strategy.md) is the source for the **design**:
a design change goes into the strategy first, then the SOP is rebased onto it.
Procedure fixes go into the SOP first, then the skill is regenerated. Every step uses
the fixed step format (Type, Preconditions, Action, Verify, Timeout,
On failure, Rollback), so steps can be turned mechanically into skill
steps with a `--dry-run` check-then-act pair (`DRY_RUN_RESULT=CONVERGED|PENDING`).

## DEC-06 — Dedicated test hardware and reset phase

**Decision (user).** The skill is tested on dedicated hardware with the
same design. Status moves Draft → Skill-tested on target (run n, date,
SAT result) → Field-validated. A run is "clean" only if every SAT passes.
**Two clean passes in a row**, each followed by the reset phase, are
needed before the status is raised.

**Reset safety.** Reset wipes the data disks: master Disk 3 (etcd) and
master Disks 4+ (LVMS volume group), and worker Disk 3 and Disks 4+ (OSDs,
including the Ceph BlueStore and LUKS headers left by `encryption.clusterWide`). Each run
needs ⛔ approval, plus a check that the cluster-name marker matches
`CLUSTER_NAME`.

## DEC-07 — Gap fill for missing referenced sections

**Decision (user: "fix the gap").** Rev 6 refers to 13 sections that
are in neither volume. They are written in the SOP, and each is marked
**`NEW — not in signed-off source`**. They are listed in
[review-findings.md § Gap register](./review-findings.md#gap-register-gap-01gap-13)
and SOP Appendix B. Each is treated as unreviewed until it has passed a
test run.

## DEC-08 — One params file, outside the bundle

**Decision.** The bundle is USER-scoped and shared, so it holds only
placeholders (`example.com`, RFC 1918, fake MACs). Real values go into
`${SITE_PARAMS}` (default `./opp-hub.params.env` in the project
workspace). Secrets (pull secret, kubeadmin password, kubeconfig, iLO
credentials) are read from files that the params file points to, and
are never copied into the bundle.

## DEC-09 — Run-time version lookup

**Decision.** Operator channels are parameters. CSVs are resolved at
run time with
`oc get packagemanifest <pkg> -n openshift-marketplace -o jsonpath='{.status.channels[?(@.name=="<ch>")].currentCSV}'`.
With `installPlanApproval: Manual`, the SOP approves only the
InstallPlan whose CSV list matches the expected set (gap fill GAP-07).

## DEC-10 — Explicit chrony and master KubeletConfig

**Decision.** Ceph tolerates only 0.05 s of clock skew, so chrony is
set by MachineConfig at Day-0 (H9). Master `systemReserved` (cpu 16000m,
memory 24Gi) is a **Day-0** KubeletConfig manifest in `openshift/`
(strategy §5.3C), which avoids a master reboot on Day-1.

**Amended 2026-12-15.** Before strategy Rev 8.1 this was a Day-1 step. It
is now Day-0 with a Day-1 fallback: if ABI on 4.22 does not render an
install-time KubeletConfig (OI-01), D1-03 applies the same object on the
empty cluster before any infra workload. D1-03 always applies the worker
`worker-auto-reserved` KubeletConfig (strategy §5.3D).

## DEC-11 — Copy-paste execution contract

**Decision.** A person runs the SOP by reading a step and pasting one
line, `bash ~/opp-hub/sop/<script>.sh`, into a terminal. All logic lives
in [`scripts/`](./scripts-catalog.md). Templates live in `templates/`.
`sop.md` only links to them.

**Rules.** Scripts find `~/opp-hub` from their own path and read only
`opp-hub.params.env`. They are run with `bash` and never sourced, so a
failure cannot close the user's shell. Every script ends with
`==> PASS <ID>` or `==> FAIL <ID>`. Mutating steps support `--dry-run`
(`DRY_RUN_RESULT=PENDING|CONVERGED`). Steps check that the steps they
depend on have passed (`need_pass`). ⛔ steps ask the user to type the
cluster name. An agent may set `SOP_APPROVE='<step>:<cluster>'` only
after explicit consent.

**Why.** Inline blocks that use `exit` close the user's terminal when
pasted. Scripts can also be linted (shellcheck) and tested by
themselves. The skill calls the same scripts, so the human and the agent
run the same code.

## DEC-12 — Wildcard routes on the hub ingress

**Decision.** Keep Rev 6 `routeAdmission.wildcardPolicy: WildcardsAllowed`
on the hub `default` IngressController (PL-01). Hosted clusters on the
KubeVirt platform publish their default ingress through a wildcard
route on the hub (`*.apps.<guest>.apps.<hub>`), and that route is
refused without this policy.

**Risk (M13).** Any user who can create a Route in any hub namespace
can claim a wildcard host under the hub apps domain and take traffic
meant for other hosts. Wildcard routes are admitted per host by the
oldest claimant, so this is a tenancy risk only if non-admins can
create Routes on the hub.

**Mitigation.** The hub has no tenants: only platform administrators
get route-create rights on it. Tenants work inside their hosted
clusters. Revisit this decision if the hub ever gets tenant namespaces,
or if the sharded guest IngressController (H4) is adopted: then only
that shard needs `WildcardsAllowed`.

**H4 outcome (owner, 2026-12-15): option A.** The routers stay on Nodes
1–3 as in Rev 6. Guest application traffic (passthrough routes) crosses
the masters' `bond0` together with etcd raft; this is an accepted risk.
The sharded guest IngressController on Nodes 4–6 (option B) is not
adopted. PL-01 proves the ingress VIP follows the routers. Revisit if
SAT-14 (etcd fdatasync) or master `bond0` utilisation shows contention.

## DEC-13 — Model 1 topology

> **Amended by DEC-16, DEC-17 and DEC-19 (Rev 8.2, 2026-12-15).** The ODF
> management controllers left the masters (DEC-16). The masters now carry
> `bond1.220` + `odf-pub-shim` and the Ceph-CSI RBD node plugin (DEC-17).
> Worker Disk 3 is reserved (DEC-19). The gate table below is the current
> list; the "Other consequences" paragraph records the Rev 8.2 state.
> Rev 8.1 called this topology "Model 1-CI" (DEC-23).

**Decision (owner, strategy Rev 8.1).** Nodes 1–3 are **master + infra** and
keep the `node-role.kubernetes.io/master:NoSchedule` taint. They run the
control plane, routers, monitoring, logging, Quay, the RHACM/MCE hub, ACS
Central, the GitOps and Pipelines controllers, LVMS, the NHC/SNR controllers
and the Ceph-CSI RBD node plugin (Rev 8.2). Nodes 4–6 are **worker +
hypervisor + storage**. They run all of ODF (operators, every Ceph daemon,
NooBaa, CSI controllers, OSDs), OpenShift Virtualization, the hosted control
planes (including hosted etcd), MetalLB and the guest VMs.

**Why.** The owner clarified that Rev 8.0 had wrongly stripped infra from
the masters. Taking Ceph off the masters makes master maintenance Ceph-free
(D1). The workers already carry the storage network. The masters are
subscription-exempt only while they run control plane plus permitted infra
(OI-07).

**Consequences — the gates (replaces the DEC-01 list).**

| Gate | SOP step |
|---|---|
| 1. etcd on a dedicated master disk at install time | D0-04 (Butane 98-master-var-lib-etcd) |
| 2. Hardware path discovery on all 6 nodes. Worker OSD disks all the same model and size | G-02 (SAT-02) |
| 3. Written confirmation of the open items that change the build: OI-02 (LVMS + ODF on one cluster), OI-07 (subscription exemption), OI-10 (hosted etcd storage position) | G-01, a hard stop before ISO generation (H8). Replaces the retired SAT-01 support waiver |
| 4. Hosted etcd storage: ODF RBD, p99 WAL fsync < 10 ms | VZ-03 (pre-check), Part 10 SAT-24 (DEC-14) |
| 5. ≤ 60 % committed requests and p95 usage on masters | Part 10 SAT-18 + Day-0 KubeletConfig |
| 6. Dual-key (`master` + `control-plane`) tolerations on everything placed on masters | Parts 4–9, audited by OP-04 and PL-05 (SAT-08) |
| 7. MTU 9000 host / 8900 OVN. `bond1.220` + shim on all 6 nodes, `bond1.230` on the workers only (Rev 8.2) | D0-03, SN-02, SN-05 (SAT-03, SAT-10) |

Other consequences (Rev 8.2): the RBD node plugin runs 6/6, the CephFS node
plugin 3/3 on the workers (SAT-12, OD-04). The `bond1` NNCP and the shim exist
on all six nodes (SN-02). `openshift-storage` is no longer split: every ODF pod
runs on the workers (DEC-16, OI-06 closed). Quay PostgreSQL and Clair
PostgreSQL are single replicas on RBD and move to another master on drain or
after fencing (DEC-17, RISK-07 narrowed).

*Rev 8.1 text, superseded:* no Ceph-CSI on the masters (SAT-12 = 3/3 workers,
0 masters); shim and `bond1` on the workers only; ODF management controllers
on masters through Subscription `config` (OI-06); Quay databases pinned to one
master's LVMS disk.

## DEC-14 — Hosted etcd on ODF RBD

**Decision (owner, strategy §9.2 and Appendix I).** Hosted etcd runs as the
3-member StatefulSet in `clusters-<guest>` on Nodes 4–6. Each member has a PVC
on `ocs-storagecluster-ceph-rbd` (`HCP_ETCD_SC`, default 8 Gi). No hostPath,
LocalVolume or LVMS volume is used for hosted etcd.

**Why.** It provisions dynamically and needs no per-disk planning. The number
of hosted clusters is limited by Ceph capacity and latency, not by disk count.
Member data survives node replacement. (Rev 8.1 also cited D3, "every worker
data disk is an OSD"; D3 is superseded by DEC-19.)

**Conditions and risks.**
* Valid only on all-NVMe OSDs with a dedicated 25/100G Ceph network.
* KCS 6970988 says Ceph is not recommended for etcd. Reading it as
  hub-only is not stated in the KCS. Until OI-10 closes, ODF RBD is this
  design's choice, **not** a stated Red Hat recommendation.
* Shared fate: a Ceph outage takes down every hosted control plane (RISK-03).
* With 3 workers and HA anti-affinity, a drained worker leaves hosted etcd
  at 2/3. There is no mobility benefit.

**Gate and fallback.** SAT-24: p99 WAL fsync < 10 ms on all 3 members under
load, plus the `HostedEtcdFsyncLatencyHigh` alert (PL-03). Fallback trigger:
SAT-24 fails or the alert is sustained after `bond1` and Ceph congestion are
ruled out. Fallback target (Rev 8.2): a second LVMS device class `hcp-etcd`
on the **reserved worker Disk 3** (`WORKER_RESERVED_DISK_PATH`, DEC-19), so no
OSD has to be removed. The fallback is not scripted in this SOP. *Rev 8.1:*
the fallback took one OSD out of every worker.

## DEC-15 — LVMS on the masters for infra PVCs

> **Superseded in part (Rev 8.2, 2026-12-15).** LVMS on master Disks 4+
> stays for Prometheus, Alertmanager and LokiStack. Superseded: `lvms-infra`
> as cluster default (→ DEC-18, `default: false`), Quay PostgreSQL and Clair
> PostgreSQL on LVMS (→ DEC-17, RBD), "masters stay off the storage network"
> (→ DEC-17). The text below is the Rev 8.1 record.

**Decision (owner D2, strategy §6.3).** Master Disks 4+ (`MASTER_LVMS_PATHS`,
measured in G-02) form LVMS device class `infra` in LVMCluster `lvms-infra`,
in namespace `openshift-lvm-storage`. The device class has
`default: true`, `thinPoolConfig` 90 % with `overprovisionRatio` 4, and the
master tolerations. StorageClass `lvms-infra` is the **only** cluster default.
`ocs-storagecluster-ceph-rbd-virtualization` is the only default virt class.

**Why.** Masters stay off the storage network and need no Ceph-CSI. Infra
I/O stays on local NVMe.

**Consequences.**
* Prometheus 2 × 100 Gi and Alertmanager 2 × 20 Gi are on `lvms-infra`.
  Each replica is pinned to its master.
* Quay PostgreSQL and Clair PostgreSQL are single replicas on one master's
  disk (RISK-07). SAT-20 prefers a master that does not host them.
* A PVC that names no class lands on a master, so worker workloads must name
  an ODF class.
* LVMS and ODF together on one 4.22 cluster need confirmation (OI-02, G-01).
  The fallback is LSO `LocalVolume` on master Disks 4+ (RISK-10). It is not
  scripted.
* OD-05 creates the LVMCluster and enforces exactly one default of each kind.

## DEC-16 — All of ODF on Nodes 4–6

**Decision (owner + reviewer, strategy §6.2D).** Every ODF pod runs on the
workers: `odf-operator`, `ocs-operator`, `odf-console`, `noobaa-operator`,
`rook-ceph-operator`, MON/MGR/MDS/RGW, NooBaa, the CSI controller plugins,
the CephFS node plugin and the OSDs. The only ODF-owned pod on the masters is
the Ceph-CSI RBD node plugin (DEC-17). The ODF Subscription carries no `config`.

**Why.** Splitting Ceph MON/MGR onto the masters (option B) is not documented
by Red Hat and gains no availability: with 3 OSD hosts and replica 3, two
workers down stops I/O whatever runs on the masters. Keeping the four ODF
management operators on the masters (option K) adds a placement exception for
about 3–4 % of worker capacity. Option W is the default ODF placement.

**Consequences.**
* OP-02 drops the ODF `config` (and the `op_worker_side` split). OI-06 is closed.
* `openshift-storage` keeps `openshift.io/node-selector: ""` (B-07). The SOP sets
  a cluster-wide default node selector, and the RBD node plugin must reach the masters.
* PL-05 / OP-04 expect **0** ODF pods on Nodes 1–3 apart from `csi-rbdplugin`.

## DEC-17 — Hybrid master storage

**Decision (owner + reviewer, strategy §6.4, §6.5).**

| Data | Where |
|---|---|
| Hub etcd | Master Disk 3 (unchanged) |
| Prometheus, Alertmanager, LokiStack (all PVCs) | `lvms-infra` (Filesystem, XFS), master Disks 4+ |
| Quay PostgreSQL, Clair PostgreSQL | `ocs-storagecluster-ceph-rbd` (cluster default) |
| ACS Central DB, ACS Scanner V4 DB | `ocs-storagecluster-ceph-rbd` |
| RHACM search database (`Search` CR `spec.dbStorage`) | `ocs-storagecluster-ceph-rbd` |
| Quay blobs, Loki chunks | NooBaa S3 (OBC) |
| Tenant VM disks | `ocs-storagecluster-ceph-rbd-virtualization` |
| Hosted etcd | `ocs-storagecluster-ceph-rbd`, 8 Gi (DEC-14) |

The masters become **RBD consumers**: the RBD node plugin runs there through
the `Driver` CR `spec.nodePlugin.tolerations` (KCS 7144083; OI-13 closed), and `odf-pub-shim` on
`bond1.220` gives the host a path to the Ceph public network
(`NODE1..3_SHIM_IP`, 192.168.252.1–.3). No CephFS on the masters.

**Why.** Single-replica databases on a local disk die with their node
(RISK-07). On RBD they move to another master on drain or after fencing.
Replicated and TSDB data gains nothing from Ceph and adds write load.

**Risks and conditions.**
* ODF documents ODF PVCs on control-plane nodes as *"not recommended"* and
  asks for a support exception for Multus deviations. Accepted as **RISK-11**
  (krbd D-state on a master, DaemonSet footprint). Masters as Multus clients
  have no explicit Red Hat statement; the owner accepts this under RISK-11
  (**OI-11** closed 2026-12-15, owner-accepted — not a Red Hat confirmation).
* Evidence for the node plugin on masters: a Red Hat KCS procedure (KCS 6110221;
  on ODF 4.19+ the per-driver `Driver` CR, KCS 7144083 and 6408481). OI-13 closed.
* Mitigations: hub etcd on its own disk, TSDB on LVMS, namespace allowlist for
  RBD on masters (`quay-enterprise`, `open-cluster-management`, `stackrox`),
  alert `MasterIOPressureHigh`, fencing (DEC-21), SAT-26.
* The master `bond1` must be cabled (G-05 N4, G-02).
* Rejected alternatives: masters as ODF storage nodes; pure LVMS (Option 2);
  CephFS plugin on masters; LokiStack compactor on RBD (LokiStack takes one
  `storageClassName` for all its PVCs).

## DEC-18 — Default StorageClass is ODF RBD

**Decision (strategy §6.2E).** `ocs-storagecluster-ceph-rbd` is the only
cluster default. `ocs-storagecluster-ceph-rbd-virtualization` is the only
default virt class. The LVMS device class has `default: false`.

**Why.** The Quay operator's managed PostgreSQL/Clair PVCs always take the
cluster default at creation. Rev 8.1 also had a latent bug: with `lvms-infra`
as default, a classless PVC on a worker would bind to a master-only class and
never schedule.

**Consequences.** OD-05 creates the LVMCluster with `default: false`. OD-04
sets and checks the defaults. The default must be RBD **before** PL-04 creates
the `QuayRegistry`. SAT-11 checks exactly one default of each kind.

## DEC-19 — Worker Disk 3 reserved

**Decision (owner A1, strategy §3.2, §6.2B).** Worker Disk 3
(`WORKER_RESERVED_DISK_PATH`) stays raw. OSDs use Disks 4+ only, listed by
by-path in `WORKER_OSD_PATHS` and claimed by a `LocalVolume` (`local-nvme-osd`,
StorageClass `localblock`). Supersedes owner decision D3.

**Why.** It gives the hosted-etcd fallback (DEC-14) a disk without removing an
OSD from a running Ceph cluster. A `LocalVolumeSet` selects by type and size
and would claim Disk 3.

**Consequences.** `OSD_PER_NODE` = number of Disks 4+. OD-02 creates a
`LocalVolume` (one per worker if the by-paths differ). SAT-11 checks that Disk 3
is unclaimed. Usable Ceph capacity drops by one disk per worker.

## DEC-20 — Live-migration network and cap

**Decision (owner B, strategy §6.1D, §8.5).** `bond1.230` on the workers,
NAD `migration-network` (macvlan, whereabouts `MIGRATION_CIDR`) in
`openshift-cnv`, `HyperConverged.spec.liveMigrationConfig.network`.
Cap: `bandwidthPerMigration` × `parallelOutboundMigrationsPerNode` ≤ 40 % of
one `bond1` member link (512Mi × 2 ≈ 8.6 Gbit/s on 25G).

**Why.** A VLAN separates addressing, not bandwidth; migration shares the
`bond1` links with Ceph (RISK-12). SAT-25 checks Ceph latency during migration.
A third network on its own bond is the future option (OI-12).

## DEC-21 — Fencing

**Decision (owner C, strategy §8.10).** Node Health Check + Self Node
Remediation in `openshift-workload-availability`: `nhc-masters`
(control-plane selector) and `nhc-workers` (hypervisor selector), `minHealthy`
51 %, `Ready` False/Unknown for 300 s, template
`self-node-remediation-automatic-strategy-template`. Manual fallback:
`oc adm taint node <node> node.kubernetes.io/out-of-service=nodeshutdown:NoExecute`
after the node is confirmed powered off.

**Why.** RWO RBD volumes stay attached to a crashed node until it is fenced,
so DEC-17 databases and VMs would not move. Automated remediation is itself a
risk (RISK-13): NHC is paused during planned maintenance (SAT-20/21). SNR
tolerations, watchdog and NHC control-plane behaviour are open (OI-15).

## DEC-22 — New platform services on the masters

**Decision (owner E2–E8, strategy §8.6–§8.9).** ACS Central (DBs on RBD),
LokiStack `1x.small` (all PVCs on `lvms-infra`, chunks on NooBaa S3; no
Elasticsearch), GitOps (`runOnInfra`), Pipelines controllers (TaskRuns on
workers). Subscriptions: `rhacs-operator`, `loki-operator`, `cluster-logging`,
`openshift-gitops-operator`, `openshift-pipelines-operator-rh`,
`node-healthcheck-operator`, `self-node-remediation` (Manual approval).
Package and channel names were checked against the 4.22 index (OI-14 closed, 2026-12-15); OP-01 re-checks them on the day.

**Why.** Use the master capacity for OPP services and keep the workers for
tenants. The subscription guide lists these as infrastructure workloads;
the conditions stay under OI-07.

## DEC-23 — Name back to "Model 1"

**Decision (owner).** The topology is called **Model 1**. The Rev 8.1 label
"Model 1-CI" was coined by the author and is retired. It still appears only in
history notes. DEC-14 (hosted etcd on RBD on the workers) is reaffirmed.

## Open question OQ-1 — where do hosted control planes run

**Status: RESOLVED 2026-12-14 by the owner. No design change.**

| Question | Answer |
|---|---|
| Where do the hosted control-plane pods run? | On the hub **worker** nodes 4–6 (Rev 6 Option A) |
| What is OVE? | OpenShift Virtualization installed **on the hub** (Nodes 4–6). Not a separate cluster |
| Hosted etcd location | ~~Worker Disk 3 (DEC-02)~~ → ODF RBD PVCs in `clusters-<guest>` (DEC-14, 2026-12-15) |

The flow is HUB → OpenShift Virtualization on the hub workers →
hosted cluster: control-plane pods and KubeVirt worker VMs both run on
Nodes 4–6. Model 1 (DEC-13) keeps this answer.
