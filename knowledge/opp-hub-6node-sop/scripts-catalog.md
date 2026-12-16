---
type: Script Catalog
title: OPP hub SOP — scripts and templates
status: draft
description: Every script in scripts/ (67) and template in templates/, mapped to its SOP step, type and --dry-run support — Model 1 (strategy Rev 8.2).
---

# Scripts and templates

Each SOP step runs exactly one script with one paste-ready line:
`bash ~/opp-hub/sop/<script>.sh`. The execution contract is
[DEC-11](./design-decisions.md#dec-11--copy-paste-execution-contract).
Guiding design: [strategy.md](./strategy.md) Rev 8.2, Model 1 (SOP v0.5). 67 scripts in `scripts/`.

| Rule | Meaning |
|---|---|
| Location | Copied once to `~/opp-hub/sop/` (SOP step S-01). Scripts find `~/opp-hub` from their own path |
| Input | Only `~/opp-hub/opp-hub.params.env` (plus `~/.secrets/`) |
| Run with `bash` | Never `source` them. A failure ends the script, not your terminal |
| Result line | Last line is `==> PASS <ID>` or `==> FAIL <ID>` |
| Manifests | Day-1+ steps render to `~/opp-hub/manifests/<ID>/` first, then apply |
| `--dry-run` | Mutating steps print `DRY_RUN_RESULT=PENDING` or `CONVERGED` and change nothing |
| ⛔ steps | Ask you to type the cluster name before any destructive action |
| State | `~/opp-hub/sop-state.log`. Evidence: `~/opp-hub/evidence/<ID>/` |

Types: 🔍 read-only check · 🔧 changes the bastion or the cluster (reversible) · ✋ needs a human
outside the terminal · ⛔ destroys data on servers.

## Gates (Part 2)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [g00-tools.sh](./scripts/g00-tools.sh) | G-00 | 🔧 | yes | Checks bastion tools (incl. `roxctl` for SAT-23) and extracts `openshift-install` |
| [g01-record.sh](./scripts/g01-record.sh) | G-01 | ✋ 🔧 | no | `g01-record.sh APPROVED\|CONDITIONAL\|DENIED [OI11=ACCEPTED\|CONFIRMED\|PENDING]`. Records the written Red Hat confirmations OI-02 (LVMS + ODF), OI-07 (`MASTERS_EXEMPT`), OI-10 (hosted etcd position) and the OI-11 state (default ACCEPTED = owner-accepted risk; CONFIRMED = Red Hat in writing). DENIED on OI-02 stops the build |
| [g05-record.sh](./scripts/g05-record.sh) | G-05 | ✋ 🔍 | no | Checks the signed network attestation |
| [g03-dns.sh](./scripts/g03-dns.sh) | G-03 | 🔍 | no | Forward and reverse DNS on every server |
| [serve-iso.sh](./scripts/serve-iso.sh) | G-02, D0-07 | 🔧 | no | HTTP server for virtual media. Run it in its own tmux window |
| [g02-build-live-iso.sh](./scripts/g02-build-live-iso.sh) | G-02 (1) | 🔧 | no | RHCOS live ISO with embedded SSH key and auto-bond |
| [g02-boot.sh](./scripts/g02-boot.sh) | G-02 (2) | ✋ | no | Power-cycles all 6 nodes into the live ISO. Refuses if a cluster API answers |
| [g02-collect.sh](./scripts/g02-collect.sh) | G-02 (3) | 🔍 | no | Reports, jumbo/LACP mesh, comparison with params, SAT-02 worker OSD disk (Disks 4+) uniformity |
| [g02-hw-discovery.sh](./scripts/g02-hw-discovery.sh) | G-02 | 🔍 | no | Runs on the node (sent by `g02-collect.sh`). Do not run it on the bastion |
| [g02-check.sh](./scripts/g02-check.sh) | G-02 | 🔍 | no | `g02-check.sh <node> <report>`. Called by `g02-collect.sh`. Rev 8.2: `bond1` ports on **all** nodes (speed ≥ `BOND1_LINK_GBPS`), worker Disk 3 (`WORKER_RESERVED_DISK_PATH`) present and not in `WORKER_OSD_PATHS` |
| [g02-wipe-disks.sh](./scripts/g02-wipe-disks.sh) | G-02 D2, Part R | ⛔ | yes (scan) | Repeated installs only. From the live ISO: Rook "Zapping Devices" steps on data disks that are not clean (master Disk 3 + LVMS, worker reserved + OSD); never the root disk; refuses while an API answers (R16) |
| [g04-ntp.sh](./scripts/g04-ntp.sh) | G-04 | 🔍 | no | NTP from every node while it is in the live ISO |
| [g06-subs.sh](./scripts/g06-subs.sh) | G-06 | ✋ 🔍 | no | `g06-subs.sh` prints the required count (3 workers × 3 = 9 OPP subscriptions; masters per OI-07). `g06-subs.sh <entitled>` checks it |
| [g07-go.sh](./scripts/g07-go.sh) | G-07 | 🔍 🔧 | no | Writes the GO record that Day-0 requires. Checks the reserved worker Disk 3 is not an OSD path; OI-11 ACCEPTED or CONFIRMED is PASS, PENDING is INFO |

## Day-0 (Part 3)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [d0-01-workspace.sh](./scripts/d0-01-workspace.sh) | D0-01 | 🔧 | yes | Workspace directories |
| [d0-02-install-config.sh](./scripts/d0-02-install-config.sh) | D0-02 | 🔧 | yes | `install-config.yaml` (mode 0600) |
| [d0-03-agent-config.sh](./scripts/d0-03-agent-config.sh) | D0-03 | 🔧 | yes | `agent-config.yaml`, 6 hosts, static bond0 |
| [d0-04-manifests.sh](./scripts/d0-04-manifests.sh) | D0-04 | 🔧 | yes | Butane → MachineConfigs (master etcd Disk 3 + restorecon, chrony, PSI, MTU) + master `systemReserved` KubeletConfig at Day-0 (7 manifests). No worker disk changes (worker Disk 3 stays raw, reserved — DEC-19) |
| [d0-05-validate.sh](./scripts/d0-05-validate.sh) | D0-05 | 🔍 🔧 | no | Installer validation on a scratch copy, then checksums |
| [d0-06-create-iso.sh](./scripts/d0-06-create-iso.sh) | D0-06 | 🔧 | yes | Agent ISO. Starts the 24 h certificate clock (SOP limit is 20 h) |
| [d0-07-boot.sh](./scripts/d0-07-boot.sh) | D0-07 | ⛔ | yes | Boots all 6 nodes from the agent ISO. Overwrites the root disks |
| [d0-08-wait.sh](./scripts/d0-08-wait.sh) | D0-08 | 🔍 | no | Waits for install. Runs `agent-gather` if it fails |
| [d0-09-verify.sh](./scripts/d0-09-verify.sh) | D0-09 | 🔍 | no | Post-install checks |
| [d0-10-finalize.sh](./scripts/d0-10-finalize.sh) | D0-10 | 🔧 | yes | Cluster marker, CSRs, ejects virtual media |

## Day-1 base (Part 4)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [d1-01-labels.sh](./scripts/d1-01-labels.sh) | D1-01 | 🔧 | yes | Model 1 role labels: masters master + infra, workers worker / hypervisor / storage / HCP; overlap and taint audit (SAT-04, SAT-05) |
| [d1-02-fencing.sh](./scripts/d1-02-fencing.sh) | D1-02 | 🔧 | yes | Platform namespaces, namespace sweep, Scheduler `defaultNodeSelector`, admission probes. Re-run as a sweep after Parts 5 and 9 |
| [d1-03-kubeletconfig.sh](./scripts/d1-03-kubeletconfig.sh) | D1-03 | 🔧 | yes | Master `systemReserved` check (Day-0 object) with Day-1 fallback (OI-01); worker `worker-auto-reserved`. **Reboots each node once** when it applies anything |
| [d1-04-etcd-encryption.sh](./scripts/d1-04-etcd-encryption.sh) | D1-04 | 🔧 | yes | APIServer encryption `aesgcm` (strategy §5.6), waits for `EncryptionCompleted`. Keys go into the §11.3 backup set |

## Operators (Part 5)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [op-01-catalog.sh](./scripts/op-01-catalog.sh) | OP-01 | 🔍 | — | CatalogSource READY, catalog snapshot, channel → `currentCSV` per operator → `evidence/OP-01/csv.env` (SAT-06) |
| [op-02-subscribe.sh](./scripts/op-02-subscribe.sh) | OP-02 | 🔧 | yes | OperatorGroups (`<ns>-group`) + Subscriptions, `Manual`, **no `startingCSV`** (strategy §7.2 rule 1), infra `spec.config` on LVMS / ACM / Quay / ACS / Loki / Logging / GitOps / NHC / SNR (Pipelines keeps `global-operators`); **ODF has no config** (DEC-16). Never adds a second OperatorGroup |
| [op-03-approve.sh](./scripts/op-03-approve.sh) | OP-03 | 🔧 | yes | Approves only InstallPlans whose CSVs are expected heads or `OP_DEP_ALLOW` prefixes; waits for `Succeeded` (SAT-07). Fail-closed if a channel head moved after OP-01 → re-run OP-01 |
| [op-04-placement.sh](./scripts/op-04-placement.sh) | OP-04 | 🔧 | yes | Patches infra Subscriptions (ACM children included; ODF and its children untouched — all on Nodes 4–6); SAT-08 operator half + restart persistence. ⚠️ Patches **every** Subscription in `openshift-operators` (Pipelines lives there). Requires the D1-02 re-run after OP-03 |

## Storage network (Part 6)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [sn-01-nmstate.sh](./scripts/sn-01-nmstate.sh) | SN-01 | 🔧 | yes | NMState CR (handler tolerates both taint keys), handler 6/6, `BOND1_NIC_A/B` check on **all six** nodes (master cabling gate, G-05 N4) |
| [sn-02-nncp.sh](./scripts/sn-02-nncp.sh) | SN-02 | 🔧 | yes | Address-plan check, 6 NNCPs `bond1-net-<node>` (`bond1` → `bond1.<ODF_VLAN>` → `odf-pub-shim`; workers also `bond1.<MIGRATION_VLAN_ID>`), `nmstatectl gc`, live-state check. Master shims `NODE1..3_SHIM_IP` (RBD clients) |
| [sn-03-whereabouts-nad.sh](./scripts/sn-03-whereabouts-nad.sh) | SN-03 | 🔧 | yes | CNO `whereabouts-shim` (append-only JSON patch), reconciler 6/6, NAD `openshift-storage/odf-public-net` |
| [sn-04-multus-validate.sh](./scripts/sn-04-multus-validate.sh) | SN-04 | 🔧 | yes | Rook `multus validation run --config` in `deploy/rook-ceph-operator` with a `rbd-client-masters` nodeType; refuses when a StorageCluster exists; always cleans up |
| [sn-05-net-sat.sh](./scripts/sn-05-net-sat.sh) | SN-05 | 🔧 | yes | SAT-03 (OVN MTU, bond0 mesh, overlay mesh on all 6) + SAT-10 (worker pods → all 6 shims 18, pod↔pod 6, shim↔shim mesh on all 6: 30) with two probe DaemonSets in temporary namespace `sat-net` |

## ODF & LVMS (Part 7)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [od-01-lvd.sh](./scripts/od-01-lvd.sh) | OD-01 | 🔧 | yes | LocalVolumeDiscovery on Nodes 4–6; SAT-11 ODF half: free disks = `WORKER_OSD_PATHS` (Disks 4+), reserved Disk 3 present but never an OSD, root LD not free |
| [od-02-localvolume.sh](./scripts/od-02-localvolume.sh) | OD-02 | 🔧 | yes | **LocalVolume** `local-nvme-osd` listing `WORKER_OSD_PATHS` by path (no tolerations) → 3 × `OSD_PER_NODE` `localblock` PVs, none outside Nodes 4–6, none on Disk 3; refuses a leftover v0.4 LocalVolumeSet. Renamed from `od-02-lvs.sh` in v0.5 |
| [od-03-storagecluster.sh](./scripts/od-03-storagecluster.sh) | OD-03 | 🔧 | yes | StorageCluster (Multus public network, **no tolerations**, `count: OSD_PER_NODE`) → Ready, HEALTH_OK, OSD count per worker, OSDs on `odf-public-net`, every Ceph daemon + NooBaa on Nodes 4–6, 3 MONs on 3 workers |
| [od-04-csi-sc.sh](./scripts/od-04-csi-sc.sh) | OD-04 | 🔧 | yes | Merges master tolerations into the RBD Driver CR `spec.nodePlugin.tolerations` (KCS 7144083), holds `OD_SAT12_HOLD_SEC` and re-checks; SAT-12 RBD node plugin 6/6, CephFS 3/3 on workers, CSI controllers on Nodes 4–6; RBD PVC smoke test on a worker **and** a master |
| [od-05-lvms.sh](./scripts/od-05-lvms.sh) | OD-05 | 🔧 | yes | LVMCluster `lvms-infra` (`default: false`) on master `MASTER_LVMS_PATHS` → Ready, vg-manager 3/3 on masters; SAT-11: `ocs-storagecluster-ceph-rbd` the only default (DEC-18), `…-ceph-rbd-virtualization` the only virt default; classless PVC lands on RBD; `lvms-infra` smoke test on a master. Must pass before PL-04 |

## Platform services (Part 8)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [pl-01-ingress.sh](./scripts/pl-01-ingress.sh) | PL-01 | 🔧 | yes | Default IngressController on masters (3 taint keys, `WildcardsAllowed`); routers 3/3 on distinct masters; ingress VIP on one master; console 200 via VIP and DNS |
| [pl-02-monitoring.sh](./scripts/pl-02-monitoring.sh) | PL-02 | 🔧 | yes | `cluster-monitoring-config` (labelled; refuses a foreign ConfigMap); 4 PVCs Bound on `lvms-infra`; replicas on 2 distinct masters; monitoring pods on masters |
| [pl-03-alerting.sh](./scripts/pl-03-alerting.sh) | PL-03 | 🔧 | yes | AlertingRule, strategy §10.1 check (literal `$1`, 5 rules ok incl. `HostedEtcdFsyncLatencyHigh` and `MasterIOPressureHigh`, RISK-11), PSI series 3/3 (S6); optional Watchdog webhook (M9) replacing only a stock Alertmanager config |
| [pl-04-quay.sh](./scripts/pl-04-quay.sh) | PL-04 | 🔧 | yes | Refuses unless the cluster default is `ocs-storagecluster-ceph-rbd` (OD-05); config bundle (only if absent) + QuayRegistry → Available, `/health/instance` 200, Quay PG / Clair PG PVCs on RBD + OBC Bound, pods on masters (M15) |
| [pl-06-acs.sh](./scripts/pl-06-acs.sh) | PL-06 | 🔧 | yes | ACS Central CR (server dry-run field check, OI-14) on masters; Central DB (`ACS_CENTRAL_DB_SIZE`) + Scanner V4 DB on RBD; classic scanner placement. SecuredCluster ✋ not scripted |
| [pl-07-logging.sh](./scripts/pl-07-logging.sh) | PL-07 | 🔧 | yes | NooBaa OBC + S3 Secret → LokiStack (`LOKI_SIZE`, all PVCs on `lvms-infra`, `storage.tls` service CA) → collector SA + 3 CRBs → ClusterLogForwarder (infrastructure + audit) → collector 6/6 |
| [pl-08-gitops.sh](./scripts/pl-08-gitops.sh) | PL-08 | 🔧 | yes | GitopsService placement → default Argo CD pods on masters |
| [pl-09-pipelines.sh](./scripts/pl-09-pipelines.sh) | PL-09 | 🔧 | yes | TektonConfig controller placement on masters; TaskRun pods stay on workers (cluster default selector) |
| [pl-10-fencing.sh](./scripts/pl-10-fencing.sh) | PL-10 | 🔧 ⛔ | yes | ⛔ approval. SNR config (`customDsTolerations`), agents 6/6; NodeHealthChecks `nhc-masters` / `nhc-workers` (51 %, `NHC_UNHEALTHY_SEC`) with the automatic-strategy SNR template (RISK-13, OI-15) |
| [pl-05-placement.sh](./scripts/pl-05-placement.sh) | PL-05 | 🔍 | — | **Runs last in Part 8.** SAT-08: infra namespaces (incl. ACS, Logging, GitOps, Pipelines, NHC/SNR) on Nodes 1–3; every `openshift-storage` pod on Nodes 4–6 except the RBD node plugin (6/6); RBD PVCs on masters only in `RBD_MASTER_NS_ALLOW` (RISK-11); re-run by VZ-06. Replaces `pl-05-sat15.sh` |

## Virtualization & hosted control planes (Part 9)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [vz-01-hyperconverged.sh](./scripts/vz-01-hyperconverged.sh) | VZ-01 | 🔧 | yes | Migration plan check (VLAN, CIDR overlap, cap ≤ 40 % of `BOND1_LINK_GBPS`); `bond1.230` up on workers (SN-02); NAD `migration-network`; HyperConverged on hypervisors with live migration 512Mi / 5 / 2 over `migration-network` (DEC-20); virt-handler 3/3; SAT-08 CNV half; SAT-11 defaults re-check; hub MTU (M1) |
| [vz-02-metallb.sh](./scripts/vz-02-metallb.sh) | VZ-02 | 🔧 | yes | Address plan + free-address check; MetalLB CR (controller + speakers on Nodes 4–6, strategy §9.1); `/32` pool for `clusters-<guest>` + L2Advertisement on `br-ex` |
| [vz-03-hcp-etcd-sc.sh](./scripts/vz-03-hcp-etcd-sc.sh) | VZ-03 | 🔧 | yes | Hosted etcd readiness on ODF RBD (DEC-14): `HCP_ETCD_SC` provisioner (it is also the cluster default, DEC-18), Ceph HEALTH_OK, HCP labels on Nodes 4–6, per-worker RBD sync-write probe (latency INFO; SAT-24 is the gate) |
| [vz-04-acm-mce.sh](./scripts/vz-04-acm-mce.sh) | VZ-04 | 🔧 | yes | MultiClusterHub → MCE; fences new ACM/MCE namespaces during the install (B2); HyperShift add-on placement patch; Search CR `dbStorage` on RBD + read-back (DEC-17, OI-14), `search-postgres` on a master; SAT-08 hub half |
| [vz-05-hostedcluster.sh](./scripts/vz-05-hostedcluster.sh) | VZ-05 | 🔧 | yes | Guest network overlap check; hub release image + HyperShift support check; Secrets incl. aescbc key created once (D6); HostedCluster (etcd 3 × `HCP_ETCD_SIZE` on `HCP_ETCD_SC`) + NodePool → Available, 2/2, version Completed |
| [vz-06-audit.sh](./scripts/vz-06-audit.sh) | VZ-06 | 🔍 | — | SAT-08 (CNV half + PL-05 re-run), SAT-16 (incl. HCP pod MTU), SAT-17, hosted MTU (M1), VMs live-migratable, live migration network = `migration-network` (DEC-20); stamps SAT-HOLD T0 |

## Site acceptance (Part 10)

| Script | Step | Type | `--dry-run` | Notes |
|---|---|---|---|---|
| [sat-13-ceph.sh](./scripts/sat-13-ceph.sh) | SAT-13 | 🔍 | no | `ceph status` / `osd tree` via the `rook-ceph-operator` pod: `HEALTH_OK`, 3 × `OSD_PER_NODE` up and in, `OSD_PER_NODE` per worker |
| [sat-24-hosted-etcd.sh](./scripts/sat-24-hosted-etcd.sh) | SAT-24 | 🔍 | no | Hosted etcd p99 WAL fsync < 10 ms per member over the SAT-HOLD window (≥ 1 h, ≤ 24 h). FAIL → Appendix I decision |
| [sat-18-headroom.sh](./scripts/sat-18-headroom.sh) | SAT-18 | 🔍 | no | Platform namespaces Running, then the four strategy Appendix A gates with per-master values. Needs ≥ 24 h since T0 |
| [sat-23-backups.sh](./scripts/sat-23-backups.sh) | SAT-23 | 🔧 | yes | §11.3 backup set to `~/opp-hub/backup/<UTC>/` (mode 700); checks ACS (`roxctl`) and the RHACM `BackupSchedule`; clock skew < 0.05 s |
| [sat-14-etcd-perf.sh](./scripts/sat-14-etcd-perf.sh) | SAT-14 | 🔧 | yes | `ETCD_PERF_IMAGE` on each master against `/var/lib/etcd/sat14-etcd-perf`, no `:Z`; p99 fdatasync < 10 ms |

SAT-20, SAT-21, SAT-25 and SAT-26 have no script: ✋ runbooks with evidence (Part 11).

## Shared helpers

| Script | Used by | Notes |
|---|---|---|
| [sop-lib.sh](./scripts/sop-lib.sh) | every script | Loads params, state, evidence, `approve`, `redfish`. Do not run it on its own |
| [op-lib.sh](./scripts/op-lib.sh) | OP-01…OP-04, PL-05 | Operator table (`op_rows`), InstallPlan allowlist (`op_csv_allowed`, `op_plan_verdict`), infra `spec.config` (ODF: none, DEC-16), OperatorGroup names (`op_og_name`, incl. the shared `workload-availability-group`). Pure functions, unit-testable |
| [pl-lib.sh](./scripts/pl-lib.sh) | OD-04, OD-05, pl-01…pl-10, vz-01…vz-06, SAT-18, SAT-24 | `infra_tol`, `off_masters` / `off_workers` (fail-closed pod placement checks), `cond` (condition status), `wait_until` (poll with timeout), `prom_query` / `prom_json` (in-cluster Prometheus: first value / full result) |
| [redfish-vmedia.sh](./scripts/redfish-vmedia.sh) | G-02, D0-07, D0-10 | `status`, `boot <iso> [nodes]`, `eject [nodes]`. `boot` power-cycles servers |

## Templates

| File | Used by | Notes |
|---|---|---|
| [opp-hub.params.env.example](./templates/opp-hub.params.env.example) | S-02 | Copy to `~/opp-hub/opp-hub.params.env` and fill it in. Placeholders only |
| [g05-attestation.md.tmpl](./templates/g05-attestation.md.tmpl) | G-05 | Network team ticks N1–N8 and signs |

Part 11 runbooks have no scripts.

## Test note (2026-12-16)

* Read-only `oc` shim against a live CRC (OCP 5.0) for OP-01…OP-04, SN-01, PL-07…PL-09, VZ-04: found R13, R14 and a cosmetic VZ-04 defect, all fixed. Strategy Appendix A queries parsed on CRC (R15).
* [scripts/tests/sop-lib-gates.test.sh](./scripts/tests/sop-lib-gates.test.sh): 16/16 gate cases, no cluster.
* Part 10 scripts and `g02-wipe-disks.sh`: `bash -n`, `shellcheck`, `--dry-run` (SAT-14, SAT-23 → `PENDING`; G-02 wipe → `PENDING` / `CONVERGED` with a fake `ssh`, plus the wipe and not-live-ISO paths), the `need_pass`, T0 and placeholder-path guards, and a canned-output `oc` for the SAT-13 / SAT-18 / SAT-23 / SAT-24 parsing (PASS and FAIL cases). Not run on a cluster.

## Test note (v0.5, 2026-12-15)

* `bash -n` on all 61 scripts; `shellcheck -S warning` reports only the 9 notices v0.3/v0.4 also had (6 library-scope SC2034, 3 SC1090).
* `--dry-run` renders of every changed or new 🔧 script in a scratch `~/opp-hub`, every rendered YAML parsed: SN-02, OD-02, OD-04, OD-05, PL-06…PL-10, VZ-01, VZ-04. VZ-01 negative case: a 1Gi cap is refused (17.2 Gbit/s > 10 Gbit/s on 25G).
* Two latent defects found and fixed in `vz-03-hcp-etcd-sc.sh` during the Rev 8.2 pass: the default-class check expected `lvms-infra`, and the RBD class check required it **not** to be the default — both would have failed under DEC-18.
* Still not run: a fake-`oc` logic harness or a real cluster.
