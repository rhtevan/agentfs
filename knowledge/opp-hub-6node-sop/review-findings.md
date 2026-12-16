---
type: Review Register
title: OPP hub 6-node — review findings and gap register
description: Findings from the walkthrough of signed-off Rev 6 (B/H/M/S/D) and the 13-section gap register, re-assessed against the guiding strategy Rev 8.2 (Model 1), each mapped to the SOP step that fixes it and tracked open → fixed-in-SOP → verified-on-target.
tags: [review, risk, openshift, odf, hcp, sat, sop]
timestamp: 2026-12-15T17:30:00-05:00
---

# Review findings

**Status values:** `open` → `fixed-in-SOP` (the fix is written in
[sop.md](./sop.md)) → `verified-on-target` (a test run passed; record
the run number). Severity: **B** blocker, **H** high, **M** medium,
**S** script defect in 3F/3G, **D** defect in Appendix E/C or SAT
scripts, **GAP** referenced section that is missing from the source.

> SOP Parts 1–9 are written and aligned to [strategy.md](./strategy.md)
> Rev 8.2 (Model 1, SOP v0.5). The findings were raised against Rev 6
> (Model 2: Ceph on the masters) and re-assessed at the v0.4 rebase
> (Rev 8.1, then called "Model 1-CI") and again for Rev 8.2; each row
> states how it stands under Rev 8.2 Model 1. `retired` = the finding no longer applies to the
> design. A finding whose fix is in Part 10, 11 or R stays `open` until
> that section is drafted. No row is `verified-on-target` yet.

## Blockers (B)

| ID | Finding | Fix | SOP step | Status |
|---|---|---|---|---|
| B1 | Hosted etcd on whole Disk 3 via LSO gives 3 PVs, so only **one** HA hosted cluster, pinned to nodes | Resolved by design: hosted etcd on ODF RBD `ocs-storagecluster-ceph-rbd`, 3 × 8 Gi PVCs per HA hosted cluster, limited by Ceph capacity and latency (strategy §9.2, Appendix I; DEC-14 supersedes DEC-02) | Part 9 | fixed-in-SOP (VZ-03 RBD readiness probe; VZ-05 `HCP_ETCD_SC`; VZ-06 SAT-16 PVCs; SAT-24 gate pending in Part 10) |
| B2 | The Scheduler `defaultNodeSelector` manifest is missing. Namespaces created by ACM/MCE (`hypershift`, `open-cluster-management-hub`, `open-cluster-management-agent`, `…-agent-addon`, `local-cluster`) lack `openshift.io/node-selector: ""`, so infra pods stay Pending | Day-1 Scheduler patch, namespace annotation step, and a post-ACM sweep | Part 4, Part 9 | fixed-in-SOP (D1-02 in Part 4, re-run in §5.4; VZ-04 annotates ACM/MCE namespaces during the install and recycles Pending pods) |
| B3 | Node labels are never applied. NodeRestriction stops kubelets from setting `node-role.kubernetes.io/*` on themselves | Day-1 `oc label` step (gap fill GAP-05) | Part 4 | fixed-in-SOP |
| B4 | The CSI nodeplugin must tolerate the master taint because Prometheus/Quay PVCs mount on masters. StorageCluster `csi-plugin` placement may be ignored | Rev 8.1 reversed it (all master PVCs on `lvms-infra`). **Rev 8.2 reinstates it, narrowed (DEC-17):** the single-replica databases on the masters use RBD, so only the **RBD** node plugin tolerates the masters, set on the Driver CR `spec.nodePlugin.tolerations` (not StorageCluster `csi-plugin` placement); CephFS and every controller stay on the workers. SAT-12 = RBD 6/6, CephFS 3/3 | Part 7 | fixed-in-SOP (OD-04: Driver patch + hold-and-recheck, master + worker smoke test; PL-05 SAT-08 allowlist). Knob confirmed: KCS 7144083 / 6408481 (OI-13 closed); on-target proof SAT-12 |
| B5 | No default StorageClass. Quay-managed Postgres/Clair and CNV need one | Exactly one cluster default `lvms-infra` and one virt default `ocs-storagecluster-ceph-rbd-virtualization` (strategy §6.2E); hosted etcd names its class explicitly | Part 7, Part 9 | fixed-in-SOP (OD-05 sets and checks both, SAT-11; VZ-01 re-checks after CNV; VZ-03 checks the default is still `lvms-infra`) |
| B6 | Pinned `startingCSV` names are likely wrong, and `Manual` approval has no InstallPlan approval step | No `startingCSV` (strategy §7.2 rule 1), run-time CSV lookup (DEC-09) and an allowlist approval loop (GAP-07) | Part 5 | fixed-in-SOP (OP-01, OP-02, OP-03; see N2) |
| B7 | Steps run in the wrong order: NNCP needs the NMState CR, and the monitoring CM references a StorageClass before it exists | SOP order Part 4→Part 9 (monitoring after OD-05 `lvms-infra`) | Part 1 order table (§1.6) | fixed-in-SOP |

## High (H)

| ID | Finding | Fix | SOP step | Status |
|---|---|---|---|---|
| H1 | OCP 5 may replace the `master` taint key with `control-plane` | Tolerate both keys everywhere | all, seams | fixed-in-SOP (pattern §4.0) |
| H2 | Worker N+1 headroom | Keep worker committed requests ≤ 60 % (strategy RISK-09). Pause the worker MCP during master rollout | Part 10, Part 11 | open |
| H3 | Live migration shares worker `bond0` with other traffic | Hosted etcd now rides `bond1` via Ceph, but migration still shares `bond0` with OVN pod traffic, guest ingress and hosted API traffic. Strategy §8.5 defaults (1 Gi, 5 per cluster, 2 per node) ≈ 17 Gbit/s per node — more than one 10G link (see N4) | Part 9 | fixed-in-SOP (VZ-01: strategy defaults + hazard note; optional `bond1` VLAN NAD via `MIGRATION_VLAN_ID`; tune after SAT-21) |
| H4 | Hub routers on masters carry guest passthrough traffic on the same bond0 as etcd raft | Consider a sharded IngressController on workers. Verify the ingress VIP follows the routers | Part 8 | decided: option A (owner, 2026-12-15) — routers stay on the masters, accepted risk; PL-01 VIP check; no shard |
| H5 | Backup gaps: hub etcd schedule, ACM backup/OADP, hosted etcd, ODF encryption keys, Quay DB | Strategy §11.3 now defines the backup set and SAT-23 checks it | Part 10, Part 11 | open (design fixed in strategy §11.3; SOP Part 10/11 scripts not written) |
| H6 | Disk 3 replacement is manual because Ignition runs on first boot only. by-path can change after firmware updates | Applies to **master** Disk 3 (hub etcd) only; worker Disk 3 is an ODF OSD (strategy D3) and is replaced through ODF. Part 11 runbook | Part 11 | open |
| H7 | The tri-mode controller presents NVMe as SCSI, so `…-nvme-1` paths are wrong | Paths are measured in G-02 and passed as parameters | G-02, D0-04 | fixed-in-SOP |
| H8 | Gate 3 (Red Hat written validation) must be a hard stop before the ISO is generated | G-01 records the written confirmations (OI-02 LVMS + ODF, OI-07 master subscription exemption, OI-10 hosted etcd position) and the OI-11 state (Rev 8.2 hybrid; closed as owner-accepted risk, recorded as `OI11=ACCEPTED`); OI-02 DENIED stops the build | G-01, D0-06 | fixed-in-SOP |
| H9 | No chrony MachineConfig, and Ceph allows only 0.05 s skew | Day-0 chrony MCs | D0-04 | fixed-in-SOP |

## Medium (M)

| ID | Finding | Fix | SOP step | Status |
|---|---|---|---|---|
| M1 | Nested guest MTU must be ≤ 8800 | NodePool / guest network MTU note | Part 9 | fixed-in-SOP (VZ-01 hub MTU = `OVN_MTU`; VZ-06 hosted pod MTU ≤ `OVN_MTU` − 100) |
| M2 | PMTUD needs ICMP frag-needed allowed. Switch MTU 9216 | G-05 network attestation | G-05 | fixed-in-SOP |
| M3 | The Whereabouts reconciler manifest is missing | CNO `additionalNetworks` / reconciler step (GAP-04) | Part 6 | fixed-in-SOP (SN-03) |
| M4 | ODF Multus validation tool. Shim IPs must be unique. NNCP NIC names | G-02 checks NIC names. Part 6 runs the validation tool | G-02, Part 6 | fixed-in-SOP (G-02, SN-01, SN-02, SN-04) |
| M5 | LVS size window vs drive SKU | `OSD_SIZE_MIN/MAX` parameters + G-02 check; all worker OSD disks (Disks 4+; Disk 3 reserved, DEC-19) the same model and size (SAT-02). Rev 8.2 replaces the LocalVolumeSet by a by-path `LocalVolume` | G-02, Part 7 | fixed-in-SOP (G-02 check + OD-01 SAT-11 `WORKER_OSD_PATHS` gate on Nodes 4–6; OD-02 LocalVolume) |
| M6 | Ceph capacity math | hardware-spec §4.2 (3 workers × `OSD_PER_NODE`, replica 3, N−1 safe fill) | — | fixed-in-SOP |
| M7 | restorecon on `/var/lib/etcd`. Butane variant version | restorecon unit + `BUTANE_VARIANT_VERSION` | D0-04 | fixed-in-SOP |
| M8 | ABI 24 h certificate window | D0-06/D0-08 timers, no full power-off in the first 24 h | D0-06 | fixed-in-SOP |
| M9 | Monitoring on the hub needs an external dead-man's switch | Monitoring now stores on `lvms-infra` (not Ceph), but a dead hub still silences itself. Alertmanager Watchdog to an external receiver | Part 8 | fixed-in-SOP (PL-03, optional `WATCHDOG_WEBHOOK_URL`; if unset, accepted risk in the run record) |
| M10 | Quay mirroring itself causes a cold-start loop | Low risk: the install is connected | Part 8 note | fixed-in-SOP (PL-04 note) |
| M11 | MetalLB has a single `/32`. DNS for `api.guest1` is missing | G-03 DNS check. Pool size parameter | G-03, Part 9 | fixed-in-SOP (DNS in G-03; VZ-02 address + free-address checks; one `/32` per guest) |
| M12 | Worker `autoSizingReserved` has no manifest | Day-1 KubeletConfig | Part 4 | fixed-in-SOP |
| M13 | `WildcardsAllowed` tenancy risk | Security note + decision record | Part 8 | fixed-in-SOP (DEC-12) |
| M14 | Hub etcd encryption at rest | APIServer `encryption.type: aesgcm` Day-1 — now in strategy §5.6 | Part 4 | fixed-in-SOP (D1-04) |
| M15 | Quay pods get tolerations from the namespace annotation (verify) | Verify step | Part 8 | fixed-in-SOP (PL-04 placement check) |
| M16 | Child subscriptions that ODF creates automatically land on workers | Patch only the management children to the masters; the Ceph-facing children (`rook-ceph-operator`, `cephcsi-operator`, `odf-csi-addons-operator`) stay on the workers (strategy §6.2D, OI-06) | Part 5 | fixed-in-SOP (OP-04 `op_worker_side`; PL-05 audits the split) |
| M17 | `bond0` has no `xmit_hash_policy` | `layer3+4` in agent-config NMState | D0-03 | fixed-in-SOP |

> Low findings L1–L4 from the first walkthrough were not carried into
> this register. Re-derive them while drafting Parts 4–11.

## Script defects — Part 3F/3G (S)

| ID | Finding | Fix | Status |
|---|---|---|---|
| S1 | 3G patches `CephCluster…mon.timeout=30m`. ocs-operator probably reverts it, so the script aborts by design and SAT-20 never runs | Masters run no Ceph in Model 1: SAT-20 does not touch Ceph (strategy §11.1); SAT-21 checks the Rook host-scoped `noout` instead (OI-05) | retired |
| S2 | Interactive power-on prompts (`read -p`) | iLO Redfish power-on (⛔) or a ✋ pause with a state file | open |
| S3 | Hard-coded `HUB_API_HOST`, `GUEST_API_HOST`, `guest1`, `EXPECTED_OSD_COUNT=6` | Use parameters (`OSD_PER_NODE` → 3 × `OSD_PER_NODE` OSDs, 9 in the example) | open |
| S4 | The Ceph toolbox stays enabled after SAT | Disable it at the end of SAT | open |
| S5 | `rados bench` into the production pool + `osd out 0` | Mark ⛔ (allowed on dedicated hardware) | open |
| S6 ⚠️ | The PSI check needs the node-exporter pressure collector. The etcd-perf image may be out of date. Do not use `:Z` on the live `/var/lib/etcd` | Verify the collector. Pin the image as a parameter. Strategy SAT-14 now says: test directory on master Disk 3, never `:Z` on the live data | partly fixed (PL-03 checks the PSI series; SAT-14 script in Part 10) |

## Defects — Appendix C/E and SAT scripts (D)

| ID | Finding | Effect | Fix | Status |
|---|---|---|---|---|
| D1 | E.1 greps `Draining master node:`, but 3G logs `Starting master node drain at …` | E.1: `STOP: Could not parse drained master node` | 3G echoes `Draining master node: $FIRST_MASTER` | open (Part 10/11 rewrite) |
| D2 | E.1 `awk '{print $4}'` on `Original mon timeout: X. Patching…` keeps the trailing `.` | Invalid patch. `<unset>` never matches | No mon-timeout patch in Model 1 (see S1) | retired |
| D3 | E.2 greps `Draining hypervisor:`, but 3G logs `Draining hypervisor $VM_NODE (timeout…` | E.2: `STOP: Could not parse drained hypervisor` | Echo `Draining hypervisor: $VM_NODE` | open |
| D4 | E.1 greps `DEBUG_NS=`, which 3G never logs | Debug namespace leaks | Log `DEBUG_NS=` | open |
| D5 | The SAT-03 namespace has no `openshift.io/node-selector: ""` | The DaemonSet lands on 3 of 6 nodes, so `FAIL: … not admitted` | Annotate every SAT namespace | fixed-in-SOP (SN-05) |
| D6 ⚠️ | SAT-23 needs `secretEncryption.aescbc.activeKey`, but the 3E HostedCluster does not set it | `FAIL: guest1 … no aescbc activeKey` | Add `secretEncryption` to the HostedCluster manifest | fixed-in-SOP (VZ-05: aescbc key Secret created once, `secretEncryption` set and checked) |
| D7 ⚠️ | `oc cp` from the hosted etcd container needs `tar` | The copy fails | Fall back to `oc exec … cat` | open |
| D8 | Rev 6 vs the hardware spec on hosted etcd / OSD count | Conflicting gates | DEC-02 is superseded by DEC-14: the strategy (hosted etcd on ODF RBD, every worker disk an OSD) is authoritative | fixed-in-SOP (decision) |
| D9 | E.1/E.2/3G prompt interactively and hard-code `guest1` / 6 OSDs | An agent cannot run them | Same as S2 + S3 | open |

## Gap register (GAP-01…GAP-13)

Rev 6 refers to these sections, but neither volume contains them.
DEC-07: they are written as **`NEW — not in signed-off source`**.
SAT IDs follow strategy Rev 8.2 §12 (SAT-01, -09, -15, -19, -22 are not used; SAT-24, -25, -26 are new).

| ID | Referenced as | Used by | SOP location | Status |
|---|---|---|---|---|
| GAP-01 | 3B §6.0 support concession | SAT-01 | Part 2 G-01 | retired (no Ceph on the masters, no waiver needed); G-01 now records OI-02 / OI-07 / OI-10 |
| GAP-02 | 3A §5.0 hardware path discovery procedure | SAT-02 | Part 2 G-02 | fixed-in-SOP |
| GAP-03 | 3B §6.2C 6×6 storage MTU ping script (number clashes with §6.2C StorageCluster) | SAT-10 | Part 6 (renumbered) | fixed-in-SOP (SN-05; Rev 8.2: worker pods → all 6 shims, shim mesh on all 6 — the masters are RBD clients on `bond1.220`) |
| GAP-04 | 3B Whereabouts CNO manifest + Ceph-CSI tolerations | App B | Part 6, Part 7 | fixed-in-SOP (Whereabouts SN-03; Ceph-CSI RBD node plugin master tolerations via the Driver CR — OD-04, KCS 7144083) |
| GAP-05 | 3C §7.0 node labelling | SAT-04/05 | Part 4 | fixed-in-SOP |
| GAP-06 | 3C "Phase 3" catalog CSV assert script | SAT-06 | Part 5 | fixed-in-SOP (OP-01) |
| GAP-07 | 3C §7.4A strict InstallPlan allowlist loop | SAT-07 | Part 5 | fixed-in-SOP (OP-03) |
| GAP-08 | 3C §7.4B operator placement audit + rollout restart | SAT-08 (incl. former SAT-09 persistence) | Part 5 | fixed-in-SOP (OP-04) |
| GAP-09 | 3C ODF child-subscription patch | App B | Part 5 | fixed-in-SOP (OP-04) |
| GAP-10 | 3D §8.0 hypervisor label audit | SAT-04 (was SAT-22a) | Part 4 | fixed-in-SOP (D1-01: hypervisor labels + zero master overlap) |
| GAP-11 | 3D §8.6 placement audit | SAT-08 (was SAT-15 / SAT-22b) | Part 8, Part 9 | fixed-in-SOP (PL-05 `pl-05-placement.sh` infra half + all of `openshift-storage` on Nodes 4–6 except the RBD node plugin + RBD namespace allowlist; VZ-01 / VZ-06 CNV half; VZ-04 hub half; VZ-06 re-runs PL-05) |
| GAP-12 | 3E §9.4 HCP placement audit + bastion curl | SAT-16/17 | Part 9 | fixed-in-SOP (VZ-06: SAT-16 incl. RBD etcd PVCs and HCP pod MTU, SAT-17, SAT-HOLD T0) |
| GAP-13 | "Phase 1…13" execution sequence (App A refers to "Phase 13 / SAT-16") | App A | Part 1 order table (§1.6) (replaces it) | fixed-in-SOP |

Also: Vol 2 §11.0 says "Refer to Volume 1 overview and timings", but
Volume 1 has no such content. The SOP uses the fuller §11.0 (timing
budget `BOOT_BUDGET_SECS=720`, a response window of 360 s minus drain
time, and abort if the drain takes more than 240 s).

## New findings from the v0.4 rebase to Model 1 (N)

Raised at the Rev 8.1 rebase (then called "Model 1-CI"); status updated for Rev 8.2.

| ID | Finding | Fix | SOP step | Status |
|---|---|---|---|---|
| N1 | LVMS and ODF on one 4.22 cluster is not yet confirmed as supported (strategy OI-02, RISK-10) | Written Red Hat confirmation at G-01; DENIED stops the build. The LSO `LocalVolume` fallback for master Disks 4+ is not scripted | G-01, OD-05 | open (needs the confirmation) |
| N2 | Without `startingCSV`, OLM resolves the channel head at subscribe time; if the catalog moves between OP-01 and OP-02/03 the InstallPlan names a CSV outside the allowlist | OP-03 is fail-closed: it refuses the plan; re-run OP-01, then OP-03 | OP-01, OP-03 | fixed-in-SOP (documented hazard) |
| N3 | Several operators set themselves as default StorageClass; more than one default makes PVC binding unpredictable | OD-05 clears every other default and checks exactly one of each kind; VZ-01 and VZ-03 re-check. Rev 8.2: the one default is `ocs-storagecluster-ceph-rbd` (DEC-18); OD-05 also checks a classless PVC lands on RBD, and PL-04 refuses to start otherwise | OD-05, PL-04, VZ-01, VZ-03 | fixed-in-SOP (the VZ-03 checks were corrected in v0.5 — R1) |
| N4 | Strategy §8.5 migration defaults: 2 outbound × 1 Gi/s ≈ 17 Gbit/s per worker, more than one 10G `bond0` link | Rev 8.2 (DEC-20): migration on `bond1.230` `migration-network`, 512Mi × 2 ≈ 8.6 Gbit/s; VZ-01 refuses a plan above 40 % of `BOND1_LINK_GBPS`. Ceph still shares `bond1` (RISK-12) | SN-02, VZ-01, SAT-25 | fixed-in-SOP (cap enforced); measure in SAT-25 (harness not written); third network: OI-12 |
| N5 | Hosted etcd on ODF RBD shares fate with Ceph and depends on `bond1` latency (strategy RISK-03) | VZ-03 readiness probe (INFO), `HostedEtcdFsyncLatencyHigh` alert (PL-03), SAT-24 p99 < 10 ms gate; fallback (LVMS on the reserved worker Disk 3, DEC-19, Appendix I) not scripted; G-02 / OD-01 / OD-02 keep Disk 3 unclaimed so the fallback stays possible | VZ-03, PL-03, Part 10 | open (SAT-24 not written) |
| N6 | `HostedEtcdFsyncLatencyHigh` only fires if platform Prometheus scrapes hosted etcd in `clusters-*` (OI-04) | VZ-06 note: confirm the series exist before SAT-24 | PL-03, VZ-06 | open |
| N7 | MetalLB controller was pinned to the masters in the v0.3 scripts; the strategy makes MetalLB a worker workload | VZ-02 renders no controller placement and checks the controller on Nodes 4–6 | VZ-02 | fixed-in-SOP (unchanged in Rev 8.2) |
| N8 | Prometheus / Alertmanager / Quay DB volumes are node-local on `lvms-infra`: a pod cannot move to another master (strategy RISK-07) | Rev 8.2 (DEC-17) moves Quay PG / Clair PG, ACS DBs and ACM search to RBD — they follow their pod. Left on `lvms-infra`: Prometheus / Alertmanager (PL-02 checks 2 distinct masters) and LokiStack. RBD failover after a crash needs fencing (PL-10, SAT-26) | PL-02, PL-04, PL-06, VZ-04, PL-10, Part 11 | partly fixed (RISK-07 narrowed; SAT-26 harness not written) |

## Findings from the Rev 8.2 pass (R)

| ID | Finding | Fix | SOP step | Status |
|---|---|---|---|---|
| R1 | `vz-03-hcp-etcd-sc.sh` (latent): the default-class check expected `lvms-infra`, and the `HCP_ETCD_SC` check required the RBD class **not** to be the default. Both would FAIL under DEC-18 | Default check expects `ocs-storagecluster-ceph-rbd`; the class check tests the provisioner only and reports the default state | VZ-03 | fixed-in-SOP |
| R2 | A LocalVolumeSet selects disks by type and size, so it would claim the reserved worker Disk 3 (DEC-19) | OD-02 renders a by-path `LocalVolume` (`WORKER_OSD_PATHS`) and refuses a leftover LocalVolumeSet; G-02 / G-07 refuse a reserved path inside `WORKER_OSD_PATHS` | G-02, G-07, OD-02 | fixed-in-SOP (script renamed `od-02-localvolume.sh`) |
| R3 | Quay's managed PostgreSQL PVCs take the cluster default **at creation**; a QuayRegistry created before the default flips lands on `lvms-infra` | OD-05 enforces RBD as the only default; PL-04 refuses to create the QuayRegistry otherwise | OD-05, PL-04 | fixed-in-SOP |
| R4 | OpenShift Pipelines installs into `openshift-operators`, so OP-04 patches every Subscription there, including pre-existing global operators; OP-03 may flag their CSVs | Documented hazard in OP-03 / OP-04; decide with the owner and record in SOP Appendix B | OP-03, OP-04 | open (site-dependent) |
| R5 | The RBD Driver CR toleration knob may be reverted by the ODF operator (OI-13). Also: a merge patch **replaces** `nodePlugin.tolerations`, dropping any toleration already in the Driver CR | KCS 7144083 / 6408481: the `Driver` CR is the supported knob for 4.19+ and is not reverted (OI-13 closed). OD-04 now merges the master tolerations into the existing list, keeps the hold-and-recheck as on-target proof; PL-05 re-checks RBD 6/6 | OD-04, PL-05 | fixed-in-SOP (verify at SAT-12) |
| R6 | Package names, channels and CR fields of the seven new operators are not confirmed for 4.22 (OI-14) | Checked offline 2026-12-15: every package and channel is in `redhat-operator-index:v4.22`; the Loki/Logging placeholder `stable-6.x` is corrected to `stable-6.7`; CR fields validated against the 4.22 head-bundle CRDs. OP-01, the PL-06 dry-run and the VZ-04 read-back stay as run-time checks | OP-01, PL-06, VZ-04 | fixed (OI-14 closed) |
| R7 | SNR reboots a node it judges unhealthy, including a partitioned master (RISK-13); master tolerations / watchdog unverified (OI-15) | PL-10 ⛔ approval, NHC pause in Part 11, manual out-of-service runbook | PL-10, Part 11 | open (OI-15, SAT-26) |
| R8 | A v0.4 (Rev 8.1) cluster has Quay PG on `lvms-infra` and an OSD on worker Disk 3 | Not scripted: backup/restore or Part R (SOP Appendix B, B-33) | OD-02, OD-05 | open (by design) |
| R9 | The Loki webhook rejects any schema change on an existing LokiStack (`Cannot retroactively add schema`, `Cannot remove schema`); seen on CRC 5.0.0 when re-applying with another `effectiveDate` | Params comment: never change `LOKI_SCHEMA_EFFECTIVE_DATE` after PL-07; PL-07 failure row | PL-07 | fixed-in-SOP |
| R10 | A rendered `pipelines-10-operatorgroup.yaml` applied by hand would add a second OperatorGroup to `openshift-operators` (`TooManyOperatorGroups` stops every CSV there) | OP-02 already skips it when an OperatorGroup exists; the rendered files now carry a "do not apply by hand" header | OP-02 | fixed-in-SOP |
| R11 | The local-cluster add-on agents (application-manager, cert-policy-controller, cluster-proxy, config-policy-controller, governance-policy-framework, klusterlet-addon-workmgr) get the infra `nodeSelector` from the ManagedCluster but only the `infra` toleration, so they stay Pending on the tainted masters; `managed-serviceaccount` gets neither selector nor tolerations. Seen on CRC 5.0.0 (ACM 5.0.1). `hcp-cli-download` (owned by `hypershift-addon-manager`) has tolerations but no `nodeSelector`, so it can land on Nodes 4–6. Correction 2026-12-16: `multicluster-engine-operator` is fine; the MCH copies its `nodeSelector` into the MCE Subscription on its 5-min reconcile (managedFields show it), and the first audit ran before that reconcile | VZ-04 step 2b: AddOnDeploymentConfig `hub-addon-infra-placement` referenced in `spec.configs` of every local-cluster add-on except `hypershift-addon` (it has its own ADC); proven on CRC (pods recreated with the tolerations, survives the MCH reconcile). VZ-04 also sets namespace `multicluster-engine` to `openshift.io/node-selector=node-role.kubernetes.io/infra=` and recycles a `hcp-cli-download` pod without it (step 3b); tested on CRC 2026-12-16 (new pod got the selector, 0 Pending, annotation survives the MCH reconcile) | VZ-04, PL-05 | fixed-in-SOP |
| R12 | OLM CLI installs never enable an operator's console plugin (the CSV annotation `console.openshift.io/plugins` lists it; only the OperatorHub UI offers Enable). After OP-02 the console shows no GitOps or Pipelines menu. Seen on CRC 5.0.0 | PL-08 / PL-09 append `gitops-plugin` / `pipelines-console-plugin` to `consoles.operator.openshift.io/cluster` `spec.plugins` with a JSON patch (a merge patch would replace the list) and read it back | PL-08, PL-09 | fixed-in-SOP |
| R13 | `GitopsService` `runOnInfra: true` puts the infra `nodeSelector` on the `openshift-gitops` pods but not on the `gitops-plugin` Deployment in `openshift-gitops-operator`, which gets only the tolerations; with the D1-02 empty namespace selector it can run on Nodes 4–6 and OP-04 / PL-05 flag it. Found by the CRC-JSON read-back run (GitOps 1.23, 2026-12-16) | PL-08 also sets `spec.nodeSelector: {node-role.kubernetes.io/infra: ""}`; tested on CRC (Deployment re-rendered with the selector, pod Running, openshift-gitops pods unchanged) and checked by the R13 pass line | PL-08 | fixed-in-SOP |
| R14 | ODF pulls in `ocs-tls-profiles` as a dependency CSV (same InstallPlan as `odf-dependencies`), but `OP_DEP_ALLOW` did not list it, so OP-03 would leave the ODF InstallPlan unapproved and block the ODF install. Seen on CRC (ODF 5.0.2 InstallPlan); the package is also in `stable-4.22`, so 4.22 very likely needs it too (not rendered from the 4.22 bundle) | `ocs-tls-profiles` added to `OP_DEP_ALLOW` in the params template and the OP-03 reference output | OP-03 | fixed-in-SOP |
| R15 | Strategy App A query 4 (SAT-18 p95 memory) did not aggregate per node: the result kept the node-exporter `pod`/`container` labels, so a node-exporter restart inside the 24 h window gives one master two series and `count(...) == 3` fails falsely. Found by running all four App A queries on CRC Prometheus (OCP 5.0): all parse, all metrics exist; only Q4 had extra labels (restart case reasoned, not reproduced) | Q4 uses `avg by (instance)` inside the subquery, like Q3; re-run on CRC returns one series `{instance="crc"}` | SAT-18 | fixed-in-strategy |
| R16 | A repeated install on the same hardware fails late: the Agent-based Installer rewrites only the root disk (and zeroes 512 B of other bootable disks), D0-04 wipes master Disk 3, but worker OSD / reserved disks and master LVMS disks keep old Ceph BlueStore / LUKS / LVM signatures. LSO and LVMS do not wipe; Rook refuses OSD devices from another Ceph cluster (Rook prerequisites, rook/rook#15523, Red Hat discussion). G-02 already detected it (`… not clean`) but pointed to an unwritten Part R; a first full-reset script (R-01) was over-built and dropped | `g02-wipe-disks.sh` (G-02 D2, ⛔ opt-in, live ISO only, data disks only, Rook zap steps); Part R rewritten with the manual commands, ODF/LVMS-only teardown and public references | G-02, Part R | fixed-in-SOP |

## SAT procedure coverage (source)

| Coverage | SATs |
|---|---|
| Fully scripted in Rev 6 | 03, 13, 14, 18, 19, 20, 21, 23 |
| Inline command is enough | 01, 11, 12, HOLD |
| No procedure; gap fill needed | 02, 04, 05, 06, 07, 08, 09, 10, 15, 16, 17, 22a, 22b (audit part) |

Rev 6 numbering. Under strategy Rev 8.2 the SOP covers SAT-02…08,
10…12, 16, 17 in Parts 2–9; SAT-13, 14, 18, 20, 21, 23 and the new
SAT-24, SAT-25 and SAT-26 are Part 10/11 work.
