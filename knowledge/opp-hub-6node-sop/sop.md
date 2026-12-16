---
type: Standard Operating Procedure
title: SOP — 6-node HPE DL385 Gen11 OpenShift Platform Plus hub (OCP 4.22, ABI, Model 1)
description: Copy-paste procedure to build, accept and operate the 6-node OPP hub (Model 1 — Nodes 1–3 master+infra, Nodes 4–6 worker+hypervisor+ODF+HCP) on OCP 4.22 with the Agent-Based Installer. Follows the guiding design strategy.md Rev 8.2 (hybrid master storage, all of ODF on the workers); every step is a paste-ready command backed by a script in scripts/.
tags: [sop, openshift, ocp-4.22, abi, odf, lvms, cnv, hcp, acm, quay, acs, logging, gitops, pipelines, fencing, hpe]
timestamp: 2026-12-15T18:30:00-05:00
status: draft
---

# 6-Node OpenShift Platform Plus (OPP) Hub — Standard Operating Procedure (OpenShift 4.22 Baseline, OpenShift 5 Compatible)
## Volume 1: Conventions, Go/No-Go Gates, & Day-0 Bootstrap

| Field | Value |
| :--- | :--- |
| **Document Status** | Draft v0.5 — **never run on hardware**. Updated to [strategy.md](./strategy.md) Rev 8.2 (Model 1: hybrid master storage, all of ODF on Nodes 4–6, fencing, new platform services). Parts 1–9 written; Part 10 lists SAT-25/26 (harness not scripted); Parts 11, R and Appendix D partly pending |
| **Target** | OCP 4.22.z · connected · Agent-Based Installer (ABI) · bare metal · Model 1 |
| **Source** | Guiding design [strategy.md](./strategy.md) Rev 8.2 (DRAFT, pending re-sign-off; OI-11 closed as owner-accepted risk) + [hardware-spec.md](./hardware-spec.md). Deviations: [Appendix B](#appendix-b--deviations-from-the-guiding-design) |
| **Scripts** | [scripts-catalog.md](./scripts-catalog.md) — one script per step, templates in `templates/` |
| **Decisions / Findings** | [design-decisions.md](./design-decisions.md) · [review-findings.md](./review-findings.md) |
| **Test Record** | v0.5 (Rev 8.2, 2026-12-15): `bash -n` and `shellcheck -S warning` on all 61 scripts (see the [scripts-catalog](./scripts-catalog.md) test note); `--dry-run` renders of every changed or new 🔧 script parsed as YAML in a scratch `~/opp-hub` (SN-02, OD-02, OD-04, OD-05, PL-06…PL-10, VZ-01, VZ-04). Still no fake-`oc` or cluster run. v0.4 (rebase to Model 1, then called "Model 1-CI", 2026-12-15): `bash -n` and `shellcheck -S warning` on all 56 scripts — only the 9 notices v0.3 also had (6 library-scope SC2034 unused-variable, 3 SC1090 non-constant `source`). VZ-02 was corrected after the first v0.4 pass (MetalLB controller on Nodes 4–6). **The fake-`oc` logic tests have NOT been re-run after the rebase** (no harness in the bundle). v0.3 record (Model 2, 2026-12-14, superseded): G-05 → G-07 → D0-01…D0-04 `PASS` in a scratch `~/opp-hub`; `--dry-run` PENDING → CONVERGED; Butane v2.28.0 rendered all MachineConfigs (Ignition 3.5.0 — ⚠️ MCO acceptance unverified); Parts 4–9 logic `PASS` against a fake `oc` incl. negative paths. Never run: `openshift-install`, Redfish, live-ISO network script on real NICs, any real OLM |

---

# Part 1 — Conventions & Bastion Setup
**Status:** Draft — updated to Rev 8.2 (Model 1)

## 1.1. Deployment Scope (Model 1, [DEC-13](./design-decisions.md#dec-13--model-1-topology), Rev 8.2)
```text
┌──────────────────────────────────────┐   ┌──────────────────────────────────────────┐
│ Nodes 1, 2, 3: Master + Infra        │   │ Nodes 4, 5, 6: Worker/Hypervisor/Storage │
│ • Core control plane                 │   │ • ODF: all Ceph daemons (MON/MGR/MDS/RGW │
│ • Disk 3: /var/lib/etcd (dedicated)  │   │   /OSD), NooBaa, rook + ocs operators,   │
│ • Disks 4+: LVMS lvms-infra          │   │   Ceph-CSI controllers + node plugins    │
│   (Prometheus, Alertmanager, Loki)   │   │ • Disk 3: RESERVED, raw (DEC-19)         │
│ • Ingress, Monitoring, LokiStack,    │   │ • Disks 4+: ODF OSDs (LocalVolume)       │
│   Quay, RHACM/MCE hub, ACS Central,  │   │ • bond1.220 Ceph public + bond1.230      │
│   GitOps/Pipelines controllers,      │   │   live migration (capped, DEC-20)        │
│   LVMS, NHC/SNR controllers          │   │ • OpenShift Virtualization (CNV) VMs     │
│ • RBD CLIENTS only: Ceph-CSI RBD     │   │ • HCP pods incl. hosted etcd (ODF RBD)   │
│   node plugin + odf-pub-shim on      │   │ • Hosted cluster worker VMs, MetalLB     │
│   bond1.220 (DB PVCs on ODF RBD)     │   │ • Pipelines TaskRuns                     │
│ • Taint master:NoSchedule kept       │   │ • OPP subscriptions                      │
│ • No Ceph daemon, no OSD, no CephFS  │   │                                          │
└──────────────────────────────────────┘   └──────────────────────────────────────────┘
        HUB  ──►  OpenShift Virtualization on Nodes 4–6  ──►  Hosted Cluster
```
* Infra workloads reach the masters only through explicit `master` + `control-plane` (+ `infra`) tolerations (strategy §5.5).
* **Hybrid master storage** ([DEC-17](./design-decisions.md#dec-17--hybrid-master-storage)): metrics and logs on local `lvms-infra`; the stateful databases (Quay PG/Clair PG, ACS Central DB + Scanner V4 DB, ACM search-postgres) on ODF RBD (`ocs-storagecluster-ceph-rbd`, the cluster default — [DEC-18](./design-decisions.md#dec-18--default-storageclass-is-odf-rbd)), so they follow their pod to another master.
* **Fencing** ([DEC-21](./design-decisions.md#dec-21--fencing)): NodeHealthCheck + Self Node Remediation on all six nodes; manual `out-of-service` taint as the fallback runbook.
* **Out of scope:** Model 2 (Ceph on the masters, superseded — DEC-01), Ceph MON/MGR on the masters (DEC-16), disconnected install, guest workload onboarding, ACM Observability (optional), ACS SecuredCluster (✋ follow-up after PL-06), the LVMS → LSO fallback (RISK-10), the hosted-etcd fallback on the reserved Disk 3 (Appendix I) — both not scripted — and the SAT-24/25/26 harnesses.

## 1.2. Step Conventions ([DEC-11](./design-decisions.md#dec-11--copy-paste-execution-contract))

| Element | Meaning |
| :--- | :--- |
| **Step line** | `Step` ID · `Type` · `Needs` · `Time` · `Undo` |
| **Type** | 🔍 read-only · 🔧 changes the bastion or the cluster (reversible) · ✋ human action outside the terminal · ⛔ destroys data on servers (type the cluster name to confirm) |
| **A. Run** | Paste as is. Only `<angle-bracket>` values are typed |
| **B. Reference Output** | What the generated file looks like (example values from the params template) |
| **C. Pass Criteria** | Every script ends with `==> PASS <ID>` or `==> FAIL <ID>` |
| **D. Failure Modes** | FAIL line → action |
| **Re-run** | Always safe. 🔧 steps accept `--dry-run` → `DRY_RUN_RESULT=PENDING` / `CONVERGED` |
| **Order** | A script refuses to start if a step it needs has not passed: `STOP: step X has not passed yet` |
| **Progress** | `cat ~/opp-hub/sop-state.log` |

## 1.3. Bastion Directory Layout
```text
~/opp-hub/
├── opp-hub.params.env        # THE ONLY FILE YOU EDIT — all site values
├── sop/                      # scripts (copied from bundle scripts/)
├── templates/                # templates (copied from bundle templates/)
├── bin/                      # openshift-install extracted for OCP_VERSION (G-00)
├── www/                      # ISOs served to the iLOs (serve-iso.sh)
├── inputs/                   # install-config, agent-config, openshift/ (Day-0)
├── manifests/<STEP>/         # Day-1+ manifests rendered by each step before it applies them
├── install/                  # installer working dir, auth/kubeconfig
├── evidence/<STEP>/          # everything each step collected
├── sop-state.log             # PASS / FAIL / APPROVED, one line per step
└── cluster-marker            # CLUSTER_ID after D0-10
~/.secrets/
├── pull-secret.json          # 0600
└── ilo.netrc                 # 0600 — machine <ilo-ip> login <user> password <pw>
```

## 1.4. One-Time Bastion Setup

### A. S-01 Copy the Scripts
```bash
BUNDLE=~/.agents/knowledge/opp-hub-6node-sop   # change if the bundle lives elsewhere
mkdir -p ~/opp-hub/sop ~/opp-hub/templates
cp "$BUNDLE"/scripts/*.sh ~/opp-hub/sop/
cp "$BUNDLE"/templates/* ~/opp-hub/templates/
ls ~/opp-hub/sop | wc -l          # expect: 61
```
* Upgrading a bastion that ran v0.3: remove `~/opp-hub/sop/pl-05-sat15.sh` (replaced by `pl-05-placement.sh`).
* Upgrading from v0.4: re-copy all scripts **and** the params template; merge the new parameters (`WORKER_RESERVED_DISK_PATH`, `NODE1..3_SHIM_IP`, the migration block, `CH_ACS` … `CH_SNR`, `LOKI_*`, `RBD_MASTER_NS_ALLOW`, `NHC_UNHEALTHY_SEC`) into your params file. `MIGRATION_BANDWIDTH` is obsolete (now `MIGRATION_BW_PER_MIGRATION`). Remove `~/opp-hub/sop/od-02-lvs.sh` (renamed `od-02-localvolume.sh`), otherwise the count is 62.

### B. S-02 Params File & Secrets
```bash
cp -n ~/opp-hub/templates/opp-hub.params.env.example ~/opp-hub/opp-hub.params.env
chmod 600 ~/opp-hub/opp-hub.params.env
mkdir -p ~/.secrets && chmod 700 ~/.secrets
touch ~/.secrets/ilo.netrc ~/.secrets/pull-secret.json
chmod 600 ~/.secrets/ilo.netrc ~/.secrets/pull-secret.json
```
* Paste the pull secret (console.redhat.com) into `~/.secrets/pull-secret.json`.
* One line per iLO in `~/.secrets/ilo.netrc`: `machine 10.10.20.21 login <user> password <pw>`.
* Edit `~/opp-hub/opp-hub.params.env`. Disk paths stay `REPLACE-…` until G-02.

### C. S-03 Terminal Session
```bash
tmux new -s opp
```

## 1.5. Late-Filled Parameters ([full list](./templates/opp-hub.params.env.example))

| Parameter | Filled At | Source |
| :--- | :--- | :--- |
| `SUPPORT_CASE_ID`, `MASTERS_EXEMPT` | G-01 | Red Hat written confirmations (OI-02, OI-07, OI-10; OI-11 recorded as owner-accepted) |
| `ETCD_DEVICE_PATH`, `MASTER_LVMS_PATHS`, `WORKER_RESERVED_DISK_PATH`, `WORKER_OSD_PATHS`, `OSD_PER_NODE`, `NODEn_ROOT_DEVICE_PATH`, `CORES_PER_NODE`, `BOND1_LINK_GBPS` | G-02 | Discovery reports (SAT-02) |

## 1.6. Execution Order (replaces Rev 6 "Phase 1…13" — GAP-13)
> **SOP addition.** Follows strategy §7.4 except where [Appendix B](#appendix-b--deviations-from-the-guiding-design) says otherwise (OD-05 after ODF; in Part 8 NHC/SNR (PL-10) runs after Quay and the other platform services, and the PL-05 audit runs last).

| Phase | Part | Content | SAT Evidence (strategy §12) |
| :--- | :--- | :--- | :--- |
| 0 | 2 | Gates G-00…G-07 (G-01 = written confirmations OI-02/OI-07/OI-10; OI-11 recorded) | SAT-02 |
| 1 | 3 | Day-0 install D0-01…D0-10 (etcd disk, master KubeletConfig, chrony, PSI) | — |
| 2 | 4 | Day-1 base: labels, scheduler fencing, namespace annotations, KubeletConfigs, hub etcd encryption | SAT-04, SAT-05 |
| 3 | 5 | Operators: CSV lookup, subscriptions (no `startingCSV`), InstallPlan allowlist, placement audit | SAT-06, SAT-07, SAT-08 (operators) |
| 4 | 6 | Storage network on **all six nodes**: NMState → NNCPs (bond1.220 + shim on 1–6, bond1.230 on 4–6) → Whereabouts → NAD → Multus check → MTU mesh | SAT-03, SAT-10 |
| 5 | 7 | ODF on workers: LSO → LocalVolume (Disks 4+) → StorageCluster → CSI (RBD 6/6, CephFS 3/3) → LVMS on masters + StorageClass defaults (RBD default) | SAT-11, SAT-12, SAT-13 |
| 6 | 8 | Ingress, monitoring (lvms-infra) + 5 alerts, Quay (RBD), ACS, LokiStack/Logging, GitOps, Pipelines, fencing (NHC/SNR, ⛔), placement audit last | SAT-08 (infra + ODF split) |
| 7 | 9 | Virt + HCP: CNV (migration network + cap) → MetalLB → hosted etcd RBD readiness → ACM/MCE (search DB on RBD) → HostedCluster | SAT-08 (hub, CNV), SAT-11 re-check, SAT-16, SAT-17 |
| 8 | 10 | SAT matrix (strategy §12) incl. SAT-24, SAT-25, SAT-26, SAT-18, SAT-23, SAT-14, SAT-20, SAT-21 | all |
| 9 | 11 | Day-2 runbooks | — |
| R | R | Reset (test hardware only) | — |

SAT-01, SAT-09, SAT-15, SAT-19 and SAT-22 are not used in Model 1 (strategy §12).

---

# Part 2 — Go/No-Go Gates
**Status:** Draft — updated to Rev 8.2 (Model 1)

## 2.0. Gate Order
```text
G-00 tools ─► G-01 Red Hat (start first, weeks) ─► G-05 network ─► G-03 DNS
     ─► G-02 hardware (live ISO) ─► G-04 NTP ─► G-06 subscriptions ─► G-07 GO
                                                              Day-0 requires G-07
```

---

## 2.1. G-00 — Bastion Tools & Installer Binary
**Step:** G-00 · **Type:** 🔧 · **Needs:** S-01…S-03 · **Time:** 5–15 min · **Undo:** `rm -rf ~/opp-hub/bin`

### A. Run ([g00-tools.sh](./scripts/g00-tools.sh))
```bash
bash ~/opp-hub/sop/g00-tools.sh
```

### B. Pass Criteria
* Tools present: `oc` `butane` `nmstatectl` `jq` `curl` `dig` `podman` `ssh` `tmux` `python3` `base64` `roxctl` (SAT-23 ACS backup).
* `curl` ≥ 7.76 (`--fail-with-body`); `butane` supports `BUTANE_VARIANT_VERSION`.
* Secret files mode `0600`.
* `~/opp-hub/bin/openshift-install` extracted for exactly `OCP_VERSION`.
* `==> PASS G-00`

### C. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `tool nmstatectl missing` | `sudo dnf install -y nmstate` |
| `tool roxctl missing` | Install the ACS CLI `roxctl` matching the ACS version that PL-06 installs (Red Hat Advanced Cluster Security docs, "Installing the roxctl CLI"); needed by SAT-23 |
| `tool butane missing` | `sudo dnf install -y butane` |
| `mode 0600 …` | Run the printed `chmod 600` |
| `butane does not support variant…` | Upgrade butane, or lower `BUTANE_VARIANT_VERSION` and record in [Appendix B](#appendix-b--deviations-from-the-guiding-design) (OI-09) |
| `release extract failed` | `oc adm release info quay.io/openshift-release-dev/ocp-release:<version>-x86_64` |

---

## 2.2. G-01 — Written Red Hat Confirmations (OI-02, OI-07, OI-10, OI-11; DEC-13 Gate 3)
> **SOP addition.** Replaces the retired SAT-01 converged-storage waiver (Model 1 puts no Ceph daemon on the masters). **Hard stop** (H8): no ISO without it.

**Step:** G-01 · **Type:** ✋ then 🔧 · **Needs:** — · **Time:** weeks of lead time · **Undo:** n/a

### A. Questions to Red Hat (support case / TAM, written answer for OCP 4.22)

| # | Open item (strategy App. G) | Question to Red Hat | If denied |
|---|---|---|---|
| OI-02 | LVMS + ODF | Is **LVMS** (`openshift-lvm-storage`, `deviceSelector.paths` = master Disks 4+) supported in the same 4.22 cluster as ODF (OSDs on the workers)? | **STOP.** The RISK-10 fallback (LSO `LocalVolume` on master Disks 4+) is **not scripted** — re-plan OD-05 and PL-02/PL-04 before Day-0 |
| OI-07 | Subscriptions | Are the masters exempt from OPP subscriptions while they run the control plane plus these infra workloads (routers, monitoring, LokiStack, Quay, RHACM/MCE hub, ACS Central, GitOps/Pipelines controllers, LVMS, NHC/SNR controllers, the Ceph-CSI RBD node plugin)? The design treats them as "exempt subject to OI-07". Are hosted OCP clusters on KubeVirt and RHEL guest VMs covered by OPP on the workers? | Set `MASTERS_EXEMPT=no` → G-06 requires 3 × `subs_per_node` more. Getting this wrong after install means reinstalling |
| OI-10 | Hosted etcd storage | What is Red Hat's documented position on hosted etcd storage for HCP on KubeVirt / bare metal (ODF RBD vs LVMS), and how does KCS 6970988 apply to hosted etcd? | Not a stop: ODF RBD stays this design's choice, gated by SAT-24. Record the answer; a negative answer triggers the Appendix I fallback decision (LVMS on the reserved worker Disk 3) on test hardware |
| OI-11 | Hybrid support (**closed: owner-accepted**, RISK-11) | Masters (Nodes 1–3) as Ceph **public-network clients on Multus** (`odf-pub-shim` on `bond1.220`), all Ceph daemons and OSDs on Nodes 4–6: does Red Hat require a support exception? The CSI node plugin on masters itself is a Red Hat KCS procedure (KCS 6110221, 7144083; OI-13 closed) | **Closed 2026-12-15 by owner risk acceptance.** Record `OI11=ACCEPTED` (the default) and keep the owner's signed RISK-11 acceptance with the G-01 evidence. Use `OI11=CONFIRMED` only if Red Hat later confirms in writing. If Red Hat asks for an exception, the fallback is the Rev 8.1 layout (databases on `lvms-infra`) |

* Also confirm, if the case allows: the hub is the **HCP management cluster** with hosted control planes on bare-metal workers that also run OpenShift Virtualization; the ODF Multus public network with a macvlan host shim on `bond1.220` on all six nodes (masters as RBD clients); Day-0 `/var/lib/etcd` on a dedicated disk via Butane.

### B. Record (`<outcome>` = `APPROVED` | `CONDITIONAL` | `DENIED`) ([g01-record.sh](./scripts/g01-record.sh))
```bash
mkdir -p ~/opp-hub/evidence/G-01
# 1. save the written replies (PDF / e-mail export) into ~/opp-hub/evidence/G-01/
# 2. set SUPPORT_CASE_ID and MASTERS_EXEMPT (OI-07 answer: yes|no) in opp-hub.params.env
bash ~/opp-hub/sop/g01-record.sh <outcome> OI11=ACCEPTED    # default; OI11=CONFIRMED if Red Hat confirms in writing
```
* `<outcome>` is the OI-02 answer. G-07 refuses `DENIED` and checks that `MASTERS_EXEMPT` still equals the recorded value.
* G-07 prints `PASS OI-11 (Model 1 hybrid) owner-accepted (RISK-11)` (or `… confirmed by Red Hat`). `OI11=PENDING` is still accepted and prints an INFO.

### C. Pass Criteria
* `PASS written evidence: N file(s)`
* `==> PASS G-01`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `no written replies` | Put the files into `~/opp-hub/evidence/G-01/` |
| `OI-02 denied: LVMS + ODF is not supported …` | Follow the "If denied" column — stop |
| `STOP: MASTERS_EXEMPT must be yes or no` | Fill in the OI-07 answer |

---

## 2.3. G-05 — Switch & Network Attestation
**Step:** G-05 · **Type:** ✋ (network team) then 🔍 · **Needs:** — · **Time:** days of lead time · **Undo:** n/a

### A. Run ([g05-record.sh](./scripts/g05-record.sh))
```bash
bash ~/opp-hub/sop/g05-record.sh   # 1st run: creates ~/opp-hub/evidence/G-05/attestation.md
# send attestation.md to the network team; they tick [x] N1..N8, fill Signed-by: and Date:
# put the signed file back in the same place, then run it again:
bash ~/opp-hub/sop/g05-record.sh
```

### B. Attestation Items ([template](./templates/g05-attestation.md.tmpl))

| Item | Requirement |
| :--- | :--- |
| N1 | `bond0` LACP active/fast per node (MLAG) |
| N2 | Switch MTU ≥ 9216 |
| N3 | Machine network native (untagged) on `bond0` |
| N4 | `bond1` cabled and LACP + MTU ≥ 9216 on **all six nodes**; ODF VLAN 220 tagged on Nodes 1–6; migration VLAN 230 tagged on Nodes 4–6 (master bond1 cabling gate, DEC-17/20) |
| N5 | ICMP frag-needed allowed (M2) |
| N6 | Edge / portfast |
| N7 | MetalLB IP excluded from DHCP |
| N8 | Bandwidth plan (H3/H4): `bond0` — hub etcd peers on 1–3, OVN + guest ingress on 4–6; `bond1` — Ceph public/cluster + master RBD clients + capped live migration (≤ 40 % of one member link, DEC-20; hosted etcd rides `bond1` via Ceph) |

* N1 and N2 are re-checked on the wire in G-02.

### C. Pass Criteria
* `PASS N1 attested` … `PASS N8 attested`, `PASS signed and dated`
* `==> PASS G-05`

---

## 2.4. G-03 — DNS Records
**Step:** G-03 · **Type:** 🔍 · **Needs:** G-00 · **Time:** 1 min · **Undo:** n/a

### A. Run ([g03-dns.sh](./scripts/g03-dns.sh))
```bash
bash ~/opp-hub/sop/g03-dns.sh
```

### B. Pass Criteria (on every DNS server)
* `api` and `api-int` → `API_VIP`; `*.apps` wildcard → `INGRESS_VIP`
* `GUEST_API_FQDN` → MetalLB IP (M11)
* Forward + reverse for all 6 nodes
* `==> PASS G-03`

### C. Failure Modes
* Each FAIL line prints name, returned value, expected value → fix DNS, run again.

---

## 2.5. G-02 — Hardware Path & NIC Discovery (SAT-02)
> **SOP addition (GAP-02)** implementing strategy SAT-02. Covers H7: the tri-mode controller can present NVMe as SCSI. `bond1` NICs (MAC + link speed) are checked on **all six nodes** (master bond1 cabling gate); worker Disk 3 is checked as **reserved** (DEC-19).

**Step:** G-02 · **Type:** ✋/🔧 power-cycles all 6 nodes into a live ISO — **disks untouched** · **Needs:** G-00, G-05 · **Time:** 1–2 h · **Undo:** eject media, reboot

```text
bastion ──HTTP──► iLO VirtualMedia ──► RHCOS live ISO (embedded Ignition)
                                        ├─ SSH key
                                        └─ g02-net.service: find own NICs by MAC,
                                           build temporary bond0 (802.3ad, MTU), NODEn_IP
bastion ──SSH──► g02-hw-discovery.sh (read-only) ──► evidence/G-02/g02-nodeN.txt
                 jumbo mesh ping -M do -s 8972 ──► evidence/G-02/g02-jumbo.txt
```

### A. Start the ISO Web Server (own tmux window, leave running) ([serve-iso.sh](./scripts/serve-iso.sh))
```bash
tmux new-window -t opp -n www 'bash ~/opp-hub/sop/serve-iso.sh'
```

### B. Build the Discovery ISO ([g02-build-live-iso.sh](./scripts/g02-build-live-iso.sh))
```bash
bash ~/opp-hub/sop/g02-build-live-iso.sh   # 1st run downloads the RHCOS live ISO (~1 GB)
```
* Pass: `==> PASS G-02-iso`

### C. Boot All Nodes & Wait for SSH ([g02-boot.sh](./scripts/g02-boot.sh))
```bash
bash ~/opp-hub/sop/g02-boot.sh
```
* Pass: `PASS nodeN … SSH up` ×6, `==> PASS G-02-boot`
* Refuses if `API_VIP:6443` answers (protects a running cluster).
* Node without SSH → iLO console, paste its block from `~/opp-hub/evidence/G-02/console-fallback.txt`.

### D. Collect & Compare ([g02-collect.sh](./scripts/g02-collect.sh))
```bash
bash ~/opp-hub/sop/g02-collect.sh
```
* 1st run **fails by design** on disk paths (`REPLACE-…`). Read the real paths:
```bash
grep -E '^(CPU|BLK|BYPATH|SIG)' ~/opp-hub/evidence/G-02/g02-node1.txt
grep -E '^(CPU|BLK|BYPATH|SIG|NIC)' ~/opp-hub/evidence/G-02/g02-node4.txt
```

| Report Line | Parameter |
| :--- | :--- |
| `BYPATH <name> sdX` | Use `/dev/disk/by-path/<name>` |
| Master Disk 3 | `ETCD_DEVICE_PATH` |
| Master Disks 4+ | `MASTER_LVMS_PATHS` (LVMS `lvms-infra`, OD-05) |
| Worker Disk 3 | `WORKER_RESERVED_DISK_PATH` — reserved, left raw, never an OSD (DEC-19; Appendix I fallback) |
| Worker Disks 4+ | `WORKER_OSD_PATHS`, count → `OSD_PER_NODE` (ODF OSDs, LocalVolume `local-nvme-osd`) |
| `NIC <bond1 NIC> … <speed>` | `BOND1_LINK_GBPS` (Mb/s ÷ 1000; used by the VZ-01 migration cap) |
| RAID-1 LD | `NODEn_ROOT_DEVICE_PATH` |
| `CPU` | `CORES_PER_NODE` |

* Edit the params file, re-run `g02-collect.sh` until it passes.

### D2. Repeated Install Only: Wipe Leftover Data Disks (⛔) ([g02-wipe-disks.sh](./scripts/g02-wipe-disks.sh))
Only when `g02-collect.sh` reports `… not clean` on hardware that held an earlier install. Why and the manual steps: [Part R](#part-r--reset-for-repeated-test-installs-dedicated-hardware-only).
```bash
bash ~/opp-hub/sop/g02-wipe-disks.sh --dry-run   # read-only scan: CONVERGED (all clean) or PENDING
bash ~/opp-hub/sop/g02-wipe-disks.sh             # ⛔ asks for the cluster name; wipes only the data disks that are not clean
bash ~/opp-hub/sop/g02-collect.sh                # then compare again
```
* Pass: `PASS nodeN: data disks clean after the wipe`, `==> PASS G-02-wipe`. The root disk is never touched.

### E. Pass Criteria
* Only `PASS` in `evidence/G-02/g02-check.txt` and `evidence/G-02/g02-jumbo.txt`
* `PASS SAT-02 worker OSD disks: 3×OSD_PER_NODE disks, one model/size` — strategy SAT-02: **all worker OSD disks (Disks 4+) the same model and size**; the reserved Disk 3 is excluded
* `==> PASS G-02`
* **Keep the nodes in the live ISO for G-04.**

### F. Failure Modes

| FAIL Line | Likely Cause | Action |
| :--- | :--- | :--- |
| `Disk 3 … not found`, a `…-scsi-…` path exists | Tri-mode controller presents NVMe as SCSI (H7) | Use that by-path |
| Same role, different by-path | Different slot / controller layout | Fix slots, or per-node values ([Appendix B](#appendix-b--deviations-from-the-guiding-design), B-02) |
| `LACP partner not negotiated` | Port-channel not LACP active/fast | Network team (G-05 N1) |
| `jumbo nodeX->nodeY` | Switch MTU < 9216 on a path | G-05 N2 |
| `… not clean` | Leftover Ceph / LUKS / LVM / xfs from an earlier install | 2.5 D2 wipe (⛔), or the manual steps in Part R |
| `ROTA=1` / `outside …Ti (G-02 sanity window)` | SSD reported rotational / size outside the G-02 sanity window | Hardware-spec §4.3, `OSD_SIZE_MAX_TIB` |
| `osd disks differ on this node` / `SAT-02 worker OSD disks: … combination(s)` | One of Disks 4+ differs in model/size, or nodes differ | Replace the disk, or drop it from `WORKER_OSD_PATHS` and lower `OSD_PER_NODE` (record in App B) |
| `WORKER_OSD_PATHS contains the reserved Disk 3` | Disk 3 listed as an OSD | Remove it — worker Disk 3 is reserved (DEC-19) |
| `reserved disk … not found` / `… not clean` | `WORKER_RESERVED_DISK_PATH` wrong, or leftovers | Fix the by-path; leftovers: 2.5 D2 wipe or Part R |
| `BOND1_NIC_A missing` on a master | Master `bond1` not cabled / NIC absent | Master bond1 cabling gate (G-05 N4) — masters are RBD clients in Rev 8.2 |
| `BOND1_NIC_A link … Mb/s < BOND1_LINK_GBPS` | Slower link than planned | Fix the cabling/optics, or lower `BOND1_LINK_GBPS` **and** re-check the VZ-01 cap |
| `MASTER_LVMS_PATHS contains the etcd disk` | Disk 3 listed for LVMS | Remove it — Disk 3 is etcd only |
| `AMD-V` / `IOMMU off` | BIOS | Enable SVM and IOMMU |

---

## 2.6. G-04 — NTP from the Machine Network
**Step:** G-04 · **Type:** 🔍 · **Needs:** G-02 (nodes still in live ISO) · **Time:** 3 min · **Undo:** n/a

### A. Run ([g04-ntp.sh](./scripts/g04-ntp.sh))
```bash
bash ~/opp-hub/sop/g04-ntp.sh
bash ~/opp-hub/sop/redfish-vmedia.sh eject     # after PASS: release the live ISO
```

### B. Pass Criteria
* `PASS nodeN -> <server> (wrong by … seconds)` for every node/server pair
* `==> PASS G-04`

### C. Failure Modes
* UDP/123 blocked or wrong NTP server. Ceph tolerates ≤ 0.05 s skew (H9).

---

## 2.7. G-06 — Subscriptions
**Step:** G-06 · **Type:** ✋ + 🔍 · **Needs:** G-01, G-02 · **Time:** 15 min · **Undo:** n/a

* Strategy Exec #6: 3 workers × 3 = **9 OPP bare-metal subscriptions**; masters exempt only if OI-07 confirms it (G-01).

### A. Run ([g06-subs.sh](./scripts/g06-subs.sh))
```bash
bash ~/opp-hub/sop/g06-subs.sh                    # prints the required count
# check the entitled count in the Red Hat customer portal, then:
bash ~/opp-hub/sop/g06-subs.sh <entitled-count>
```

### B. Rule
```text
subs_per_node = ceil(CORES_PER_NODE / 64)
required      = 3 × subs_per_node                  (workers 4–6)
              + 3 × subs_per_node  if MASTERS_EXEMPT=no (OI-07)
Example: 2 × EPYC 9654 = 192 cores → 3 per node → 9 (masters exempt)
```

### C. Pass Criteria
* `PASS entitled N >= required M`
* `==> PASS G-06`

---

## 2.8. G-07 — Go/No-Go
**Step:** G-07 · **Type:** 🔍 then 🔧 (writes GO record) · **Needs:** G-00…G-06 · **Time:** seconds · **Undo:** delete the `G-07 PASS` line in `sop-state.log`

### A. Run ([g07-go.sh](./scripts/g07-go.sh))
```bash
bash ~/opp-hub/sop/g07-go.sh
```

### B. Pass Criteria
* `PASS reserved Disk 3 not in WORKER_OSD_PATHS (DEC-19)`
* `PASS OI-11 (Model 1 hybrid) owner-accepted (RISK-11)` or `PASS OI-11 (Model 1 hybrid) confirmed by Red Hat`
* `GO: Day-0 may start (Model 1, OSD_PER_NODE=… → … OSDs on Nodes 4-6, MASTERS_EXEMPT=…)`
* `==> PASS G-07`

### C. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `a REPLACE- placeholder is still in …: <VARS>` | Fill the named parameters |
| `MASTERS_EXEMPT changed since G-01` | Redo G-01 and G-06 |
| `G-01 outcome is DENIED` | OI-02 denied — stop (G-01 "If denied") |
| `WORKER_OSD_PATHS has N entries, OSD_PER_NODE=M` | Make them agree (G-02) |

---

# Part 3 — Day-0 Bare-Metal Bootstrap (Agent-Based Installer)
**Status:** Draft — D0-01…D0-04 Layer-1 checked; D0-05…D0-10 untested

> **24-hour rule (M8).** Agent ISO certificates are valid ~24 h. Run D0-06 → D0-07 the same day; D0-07 refuses an ISO older than 20 h. No full-cluster power-off in the first 24 h.

## 3.0. Agent-Based Installer Directory Layout & Pipeline
```text
~/opp-hub/inputs/                         # generated by D0-02…D0-04, frozen by D0-05
├── install-config.yaml                   # topology, VIPs, networking (0600: pull secret)
├── agent-config.yaml                     # 6 hosts, rendezvousIP, by-path root, bond0, NTP
├── butane/*.bu                           # Butane sources (kept for audit)
└── openshift/
    ├── cluster-network-03-config.yaml    # OVN MTU 8900 (Gate 7)
    ├── 98-master-var-lib-etcd.yaml       # master Disk 3 → /var/lib/etcd (Gate 1)
    ├── 99-master-kubelet-reserved.yaml   # master systemReserved, Day-0 (strategy §5.3C, OI-01)
    ├── 99-master-chrony.yaml             # time sync for Ceph (H9)
    ├── 99-worker-chrony.yaml
    ├── 99-master-psi.yaml                # psi=1
    └── 99-worker-psi.yaml

D0-05 validate (scratch copy) ─► D0-06 agent create image (consumes a copy) ─► ~/opp-hub/www/agent.x86_64.iso
                                 ─► D0-07 ⛔ Redfish boot ×6 ─► D0-08 wait ─► D0-09 verify ─► D0-10 finalize
```
* Master KubeletConfig (`systemReserved` 16000m / 24Gi) is rendered at Day-0 (strategy §5.3C). If ABI does not apply it at bootstrap (OI-01), D1-03 applies the same object on Day-1 — [DEC-10](./design-decisions.md#dec-10--explicit-chrony-and-master-kubeletconfig) (amended).
* Workers get no Day-0 disk changes: worker Disk 3 is reserved and stays raw (DEC-19); Disks 4+ become OSDs in Part 7. D0-04 deletes leftover `98-worker-hcp-etcd-partitions` files of a v0.3 (Model 2) run.

---

## 3.1. D0-01 — Workspace
**Step:** D0-01 · **Type:** 🔧 · **Needs:** G-07 · **Time:** seconds · **Undo:** `rm -rf ~/opp-hub/inputs`

### A. Run ([d0-01-workspace.sh](./scripts/d0-01-workspace.sh))
```bash
bash ~/opp-hub/sop/d0-01-workspace.sh
```

### B. Pass Criteria
* `==> PASS D0-01`

### C. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `holds a previous run` | Run the printed `mv` (archives the old dir) — only if it is **not** the `auth/` of a cluster still in use |

---

## 3.2. D0-02 — Cluster Installation Configuration (`install-config.yaml`)
**Step:** D0-02 · **Type:** 🔧 · **Needs:** D0-01 · **Time:** seconds · **Undo:** run again

### A. Run ([d0-02-install-config.sh](./scripts/d0-02-install-config.sh))
```bash
bash ~/opp-hub/sop/d0-02-install-config.sh
```

### B. Reference Output (`~/opp-hub/inputs/install-config.yaml`, mode 0600)
```yaml
apiVersion: v1
baseDomain: example.com
metadata:
  name: ocp-hub
fips: false
compute:
- name: worker
  architecture: amd64
  hyperthreading: Enabled
  replicas: 3
controlPlane:
  name: master
  architecture: amd64
  hyperthreading: Enabled
  replicas: 3
networking:
  networkType: OVNKubernetes
  clusterNetwork:
  - cidr: 10.128.0.0/14
    hostPrefix: 23
  machineNetwork:
  - cidr: 10.10.10.0/24
  serviceNetwork:
  - 172.30.0.0/16
platform:
  baremetal:
    apiVIPs:
    - 10.10.10.10
    ingressVIPs:
    - 10.10.10.11
pullSecret: '{"auths":{...}}'
sshKey: 'ssh-ed25519 AAAA... admin@bastion'
```

### C. Pass Criteria
* `==> PASS D0-02`
* `compute.replicas: 3` keeps the masters unschedulable for ordinary pods.

---

## 3.3. D0-03 — Agent Host & Interface Configuration (`agent-config.yaml`)
**Step:** D0-03 · **Type:** 🔧 · **Needs:** D0-02 · **Time:** seconds · **Undo:** run again

### A. Run ([d0-03-agent-config.sh](./scripts/d0-03-agent-config.sh))
```bash
bash ~/opp-hub/sop/d0-03-agent-config.sh
```

### B. Reference Output (`~/opp-hub/inputs/agent-config.yaml`, node 1 of 6)
```yaml
apiVersion: v1beta1
kind: AgentConfig
metadata:
  name: ocp-hub
rendezvousIP: 10.10.10.21
additionalNTPSources:
- 10.10.10.1
- 10.10.10.2
hosts:
- hostname: node-1
  role: master
  rootDeviceHints:
    deviceName: /dev/disk/by-path/pci-0000:01:00.0-scsi-0:2:0:0
  interfaces:
  - name: ens1f0
    macAddress: b4:96:91:aa:01:00
  - name: ens1f1
    macAddress: b4:96:91:aa:01:01
  networkConfig:
    interfaces:
    - name: ens1f0
      type: ethernet
      state: up
      mtu: 9000
      ipv4: {enabled: false}
      ipv6: {enabled: false}
    - name: ens1f1
      type: ethernet
      state: up
      mtu: 9000
      ipv4: {enabled: false}
      ipv6: {enabled: false}
    - name: bond0
      type: bond
      state: up
      mtu: 9000
      ipv4:
        enabled: true
        dhcp: false
        address:
        - ip: 10.10.10.21
          prefix-length: 24
      ipv6: {enabled: false}
      link-aggregation:
        mode: 802.3ad
        options:
          miimon: "100"
          lacp_rate: fast
          xmit_hash_policy: layer3+4
        port:
        - ens1f0
        - ens1f1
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
# node-2 … node-6: same block; hostname, role (4–6 = worker), MAC, IP and
# rootDeviceHints come from NODEn_* in opp-hub.params.env
```

### C. Pass Criteria
* `PASS RENDEZVOUS_IP is a master`
* `==> PASS D0-03`

---

## 3.4. D0-04 — Install-Time Manifests (`openshift/`)
**Step:** D0-04 · **Type:** 🔧 · **Needs:** D0-03 · **Time:** 1 min · **Undo:** run again

### A. Run ([d0-04-manifests.sh](./scripts/d0-04-manifests.sh))
```bash
bash ~/opp-hub/sop/d0-04-manifests.sh
```

### B. Reference Output — OVN MTU Override (`openshift/cluster-network-03-config.yaml`)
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

### C. Reference Output — Dedicated etcd Disk, Butane Source (`butane/98-master-var-lib-etcd.bu`)
```yaml
variant: openshift
version: 4.22.0
metadata:
  name: 98-master-var-lib-etcd
  labels:
    machineconfiguration.openshift.io/role: master
storage:
  disks:
  - device: /dev/disk/by-path/pci-0000:41:00.0-nvme-1   # ETCD_DEVICE_PATH (from G-02)
    wipe_table: true
    partitions:
    - number: 1
      label: var-lib-etcd
      start_mib: 0
      size_mib: 0
  filesystems:
  - device: /dev/disk/by-partlabel/var-lib-etcd
    path: /var/lib/etcd
    format: xfs
    mount_options: [defaults, prjquota]
    with_mount_unit: true
systemd:
  units:
  - name: restorecon-var-lib-etcd.service
    enabled: true
    contents: |
      [Unit]
      Description=Restore SELinux labels on /var/lib/etcd
      Requires=var-lib-etcd.mount
      After=var-lib-etcd.mount
      Before=kubelet.service
      ConditionPathIsMountPoint=/var/lib/etcd
      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=/usr/sbin/restorecon -R /var/lib/etcd
      [Install]
      WantedBy=multi-user.target
```

### D. Reference Output — Chrony, Butane Source (`butane/99-master-chrony.bu`; worker identical with `role: worker`)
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

### E. Reference Output — PSI (`openshift/99-master-psi.yaml`; worker identical with `role: worker`)
```yaml
apiVersion: machineconfiguration.openshift.io/v1
kind: MachineConfig
metadata:
  name: 99-master-psi
  labels:
    machineconfiguration.openshift.io/role: master
spec:
  kernelArguments:
  - psi=1
```

### F. Reference Output — Master KubeletConfig (`openshift/99-master-kubelet-reserved.yaml`, strategy §5.3C)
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
      cpu: "16000m"      # MASTER_SYSRES_CPU
      memory: "24Gi"     # MASTER_SYSRES_MEM
```
* Masters carry infra workloads in Model 1, so their reserves must exist before the first infra pod (DEC-13 Gate 5, SAT-18).

### G. Pass Criteria
* `PASS rendered …` ×3 (Butane: etcd disk, 2 × chrony)
* `PASS manifests: 7 in …` (network, etcd disk, 2 chrony, 2 PSI, master KubeletConfig)
* `==> PASS D0-04`

### H. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `butane failed on …` | Variant version — see G-00 (OI-09) |
| `manifests: N in … (want 7 …)` | A leftover or missing file in `inputs/openshift/` — re-run D0-04 after `rm -rf ~/opp-hub/inputs/openshift` |

---

## 3.5. D0-05 — Validate & Freeze Inputs
**Step:** D0-05 · **Type:** 🔍 + 🔧 (checksum file) · **Needs:** D0-04 · **Time:** 2 min · **Undo:** n/a

### A. Run ([d0-05-validate.sh](./scripts/d0-05-validate.sh))
```bash
bash ~/opp-hub/sop/d0-05-validate.sh
```

### B. Pass Criteria
* `openshift-install agent create cluster-manifests` on a scratch copy succeeds
* `PASS installer accepted the inputs`
* `==> PASS D0-05`

### C. Failure Modes
* The installer names the field at fault (usually NMState interface name/MAC or root device path) → fix params → re-run D0-02 → D0-05.

---

## 3.6. D0-06 — Generate Agent ISO (starts the 24 h clock)
**Step:** D0-06 · **Type:** 🔧 · **Needs:** D0-05, G-01 (re-checked) · **Time:** 5 min · **Undo:** archive `~/opp-hub/install`, restart at D0-01

### A. Run ([d0-06-create-iso.sh](./scripts/d0-06-create-iso.sh)) — only when all 6 nodes can boot today
```bash
bash ~/opp-hub/sop/d0-06-create-iso.sh
```

### B. Pass Criteria
* `PASS agent ISO created`, `PASS ISO copied to …/www`
* `==> PASS D0-06`

### C. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `inputs changed after D0-05` | Re-run D0-05 |
| other | `~/opp-hub/install/.openshift_install.log` |

---

## 3.7. D0-07 — ⛔ Boot All 6 Nodes from the Agent ISO
**Step:** D0-07 · **Type:** ⛔ **IRREVERSIBLE** — overwrites root disk on all 6 nodes, wipes master Disk 3 · **Needs:** D0-06 < 20 h ago, ISO web server running (2.5 A) · **Time:** 10 min · **Undo:** none — Part R + reinstall

### A. Run ([d0-07-boot.sh](./scripts/d0-07-boot.sh)) — prompts for the cluster name; anything else aborts
```bash
bash ~/opp-hub/sop/d0-07-boot.sh
```

### B. Pass Criteria
* Per node ×6: `PASS nodeN media inserted`, `PASS nodeN next boot: CD (once)`, `PASS nodeN ForceRestart` (or `On`)
* `==> PASS D0-07`

### C. Failure Modes
* Failed node → iLO web console: mount `$ISO_HTTP_BASE/agent.x86_64.iso`, boot once from virtual CD.
* Media slot check:
```bash
bash ~/opp-hub/sop/redfish-vmedia.sh status
```

---

## 3.8. D0-08 — Wait for Install Completion
**Step:** D0-08 · **Type:** 🔍 · **Needs:** D0-07 · **Time:** 1–3 h · **Undo:** Part R + Day-0

### A. Run ([d0-08-wait.sh](./scripts/d0-08-wait.sh))
```bash
bash ~/opp-hub/sop/d0-08-wait.sh
```

### B. Pass Criteria
* `PASS bootstrap complete`, `PASS install complete` (console URL printed)
* `==> PASS D0-08`

### C. Failure Modes (diagnostics saved to `~/opp-hub/evidence/D0-08/`)

| Symptom | Usual Cause |
| :--- | :--- |
| Host never registers | NMState / MAC mismatch |
| Host never becomes ready | Wrong root device path |
| Console operator degraded | Missing `*.apps` wildcard |
| Certificate errors | ISO older than 24 h |

---

## 3.9. D0-09 — Post-Install Verification
**Step:** D0-09 · **Type:** 🔍 · **Needs:** D0-08 · **Time:** 5 min · **Undo:** n/a

### A. Run ([d0-09-verify.sh](./scripts/d0-09-verify.sh))
```bash
bash ~/opp-hub/sop/d0-09-verify.sh
```

### B. Pass Criteria
* **Cluster:** version = `OCP_VERSION`, 6 Ready nodes / 3 masters, all ClusterOperators available, MCPs updated, cluster MTU 8900
* **Every node:** `psi=1`, `bond0` MTU / hash policy / 2 links, clock skew < 0.05 s
* **Masters:** `/var/lib/etcd` xfs + `prjquota` + correct SELinux label
* `==> PASS D0-09`

### C. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `/var/lib/etcd mount` | Ignition did not find `ETCD_DEVICE_PATH` → fix and **reinstall** (Ignition runs on first boot only) |
| Clock skew | Chrony MachineConfigs, G-04 |

---

## 3.10. D0-10 — Lock Down Credentials & Record Cluster ID
**Step:** D0-10 · **Type:** 🔧 · **Needs:** D0-09 · **Time:** 1 min · **Undo:** n/a

### A. Run ([d0-10-finalize.sh](./scripts/d0-10-finalize.sh))
```bash
bash ~/opp-hub/sop/d0-10-finalize.sh
export KUBECONFIG=~/opp-hub/install/auth/kubeconfig   # for your own oc session
```

### B. Pass Criteria
* `PASS cluster-marker written (CLUSTER_ID=…)`, `PASS no pending CSRs`, media ejected
* `==> PASS D0-10`

### C. Follow-Up
* Copy `~/opp-hub/install/auth/` to the team secret store.
* No full-cluster power-off for 24 h.

---

# Part 4 — Day-1 Base Configuration
**Status:** Draft — updated to Rev 8.2 (Model 1; fake-`oc` tests not re-run)

> Run on the empty cluster straight after Part 3. Order: **D1-01 → D1-02 → D1-03 → D1-04**. D1-03 applies the worker KubeletConfig (one worker reboot each) and, only if Day-0 rendering failed (OI-01), the master fallback — cheapest now, before any operator or VM exists.

## 4.0. Placement Patterns (used by every later Part; H1, OCP 5 seam 1; strategy §5.5)

### A. Infra Placement — Nodes 1–3 (pod spec / operator CR)
* Strategy §5.5 requires the two taint keys (`master`, `control-plane`). The SOP adds a third, `infra`, as a harmless superset so a later dedicated-infra taint does not strand pods ([Appendix B](#appendix-b--deviations-from-the-guiding-design)).
```yaml
nodeSelector:
  node-role.kubernetes.io/infra: ""
tolerations:
  - key: node-role.kubernetes.io/master          # OCP 4.x taint key
    operator: Exists
    effect: NoSchedule
  - key: node-role.kubernetes.io/control-plane   # OCP 5 taint key
    operator: Exists
    effect: NoSchedule
  - key: node-role.kubernetes.io/infra
    operator: Exists
    effect: NoSchedule
```

### B. Infra Placement — Namespace Form (pods without their own placement)
```yaml
metadata:
  annotations:
    openshift.io/node-selector: "node-role.kubernetes.io/infra="
    scheduler.alpha.kubernetes.io/defaultTolerations: '[{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]'
```

### C. Hypervisor / Storage / HCP Placement — Nodes 4–6
```yaml
nodeSelector:
  node-role.kubernetes.io/hypervisor: ""        # VMs, CNV workloads
# ODF / Ceph (Part 7):                          cluster.ocs.openshift.io/openshift-storage: ""  — NO master toleration
# HostedCluster control-plane pods (Part 9):    hypershift.openshift.io/control-plane: "true"
```
* Ceph daemons, OSDs, NooBaa, the rook/ocs operators, the Ceph-CSI controllers and the CephFS node plugin never get a master toleration. Their absence keeps Ceph off Nodes 1–3 (strategy §6.2D, DEC-16).
* **One exception (DEC-17):** the Ceph-CSI **RBD node plugin** DaemonSet gets `master`, `control-plane` and `infra` tolerations through the ODF Driver CR (OD-04), so infra databases on the masters can mount RBD volumes. Only RBD PVCs of the allowlisted namespaces (`RBD_MASTER_NS_ALLOW`) may run on the masters (PL-05).

### D. Rules
* Every namespace whose pods must reach Nodes 1–3 carries `openshift.io/node-selector` (`""` or the infra selector) — otherwise D1-02's cluster default adds `node-role.kubernetes.io/worker=` and the pods stay `Pending`.
* Namespaces created later: Part 5 operators → D1-02 already lists them. Part 9 ACM/MCE (`hypershift`, `open-cluster-management-hub`, `open-cluster-management-agent`, `open-cluster-management-agent-addon`, `hive`, `local-cluster`) → VZ-04 annotates them while the MultiClusterHub installs (B2).

---

## 4.1. D1-01 — Node Role Labels & Taint Audit (SAT-04, SAT-05; strategy §5.4)
> **SOP addition (GAP-05)** implementing strategy §5.4. Fixes B3: kubelets cannot label themselves `node-role.kubernetes.io/*` (NodeRestriction).

**Step:** D1-01 · **Type:** 🔧 cluster, no reboot · **Needs:** D0-10 · **Time:** 1 min · **Undo:** `oc label node <node> <key>-`

### A. Run ([d1-01-labels.sh](./scripts/d1-01-labels.sh))
```bash
bash ~/opp-hub/sop/d1-01-labels.sh
```

### B. Reference Output — Commands Applied (`~/opp-hub/evidence/D1-01/labels.cmds`)
```bash
oc label node node-1 node-role.kubernetes.io/infra= --overwrite
oc label node node-2 node-role.kubernetes.io/infra= --overwrite
oc label node node-3 node-role.kubernetes.io/infra= --overwrite
oc label node node-4 node-role.kubernetes.io/hypervisor= cluster.ocs.openshift.io/openshift-storage= hypershift.openshift.io/control-plane=true --overwrite
oc label node node-5 node-role.kubernetes.io/hypervisor= cluster.ocs.openshift.io/openshift-storage= hypershift.openshift.io/control-plane=true --overwrite
oc label node node-6 node-role.kubernetes.io/hypervisor= cluster.ocs.openshift.io/openshift-storage= hypershift.openshift.io/control-plane=true --overwrite
```

### C. Pass Criteria

| Check | Expected |
| :--- | :--- |
| SAT-04 `node-role.kubernetes.io/infra` | Exactly Nodes 1–3 |
| SAT-05 `cluster.ocs.openshift.io/openshift-storage` | Exactly Nodes 4–6 |
| SAT-04 `node-role.kubernetes.io/hypervisor` | Exactly Nodes 4–6 |
| SAT-04 `hypershift.openshift.io/control-plane=true` | Exactly Nodes 4–6 |
| SAT-04 overlap | None of master×hypervisor, master×storage, infra×worker (SOP addition) |
| Taints | Nodes 1–3 `master` (or `control-plane`) `:NoSchedule`; Nodes 4–6 no `NoSchedule`/`NoExecute` |
| Scheduler | `mastersSchedulable` not `true` |

* `==> PASS D1-01`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `got '…', want '…'` | A node name in params differs from `oc get nodes` → fix `NODEn_NAME`. A v0.3 (Model 2) cluster still has the storage label on masters → `oc label node <master> cluster.ocs.openshift.io/openshift-storage-` |
| `SAT-04 role overlap on: …` | Remove the wrong label from that node |
| `unexpected taint` on a worker | `node.kubernetes.io/unschedulable` during a rollout → wait, re-run |
| `mastersSchedulable=true` | `oc patch scheduler cluster --type=merge -p '{"spec":{"mastersSchedulable":false}}'` |

---

## 4.2. D1-02 — Workload Fencing: Namespaces & Default Node Selector (strategy §7.1 + SOP scheduler default)
> Fixes B2. Strategy §7.1 namespaces are created here so they exist **before** the cluster default is set. The scheduler `defaultNodeSelector` and the `openshift.io/node-selector: ""` annotations are **SOP additions** ([Appendix B](#appendix-b--deviations-from-the-guiding-design)).

**Step:** D1-02 · **Type:** 🔧 cluster, no reboot · **Needs:** D1-01 · **Time:** 2 min · **Undo:** `oc patch scheduler cluster --type=merge -p '{"spec":{"defaultNodeSelector":""}}'`

```text
1. apply strategy §7.1 namespaces (annotated)
2. sweep: every openshift-* / kube-* namespace + every namespace with a DaemonSet
          → add openshift.io/node-selector="" where missing (never overwrites)
3. Scheduler defaultNodeSelector = node-role.kubernetes.io/worker=   (user namespaces → Nodes 4–6)
4. probes: oc run --dry-run=server in a fresh user namespace, openshift-storage, quay-enterprise
```
* Rev 8.2 adds the namespaces of the new platform services (ACS, Loki/Logging, GitOps, NHC/SNR); the operators place their own pods (OP-04 subscription config, PL-06…PL-10 CRs).

### A. Run ([d1-02-fencing.sh](./scripts/d1-02-fencing.sh))
```bash
bash ~/opp-hub/sop/d1-02-fencing.sh
```

### B. Reference Output — Platform Namespaces (`~/opp-hub/manifests/D1-02/10-namespaces.yaml`)
```yaml
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-nmstate
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-local-storage
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-storage
  labels:
    openshift.io/cluster-monitoring: "true"
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: open-cluster-management
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: multicluster-engine
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: quay-enterprise
  annotations:
    openshift.io/node-selector: "node-role.kubernetes.io/infra="
    scheduler.alpha.kubernetes.io/defaultTolerations: '[{"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},{"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]'
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-cnv
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: metallb-system
  annotations:
    openshift.io/node-selector: ""
---                                   # LVMS for the master infra PVCs (DEC-15)
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-lvm-storage         # LVMS_NAMESPACE
  labels:
    openshift.io/cluster-monitoring: "true"
  annotations:
    openshift.io/node-selector: ""
---                                   # Rev 8.2 platform services (DEC-22)
apiVersion: v1
kind: Namespace
metadata:
  name: rhacs-operator
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: stackrox
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-operators-redhat
  labels:
    openshift.io/cluster-monitoring: "true"
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-logging
  labels:
    openshift.io/cluster-monitoring: "true"
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-gitops-operator
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: Namespace
metadata:
  name: openshift-workload-availability
  annotations:
    openshift.io/node-selector: ""
```

* `openshift-storage` gets `openshift.io/node-selector: ""` only to cancel the cluster default (`worker=`) — **no tolerations**. Strategy §6.2D forbids namespace tolerations that would pull Ceph onto the masters. The empty selector does not: the tainted masters still repel every Ceph pod, and the ODF Subscription has **no** infra config (DEC-16) — every ODF controller stays on Nodes 4–6. The only ODF pod that reaches the masters is the RBD node plugin, through its own DaemonSet tolerations from the Driver CR (OD-04). Without the empty selector that DaemonSet would get `worker=` injected and never land on the masters (B-07).

### C. Reference Output — Cluster Default (`~/opp-hub/manifests/D1-02/20-scheduler.yaml`, applied as a merge patch)
```yaml
apiVersion: config.openshift.io/v1
kind: Scheduler
metadata:
  name: cluster
spec:
  defaultNodeSelector: node-role.kubernetes.io/worker=
```

### D. Pass Criteria
* `PASS platform namespaces applied`
* `INFO sweep annotated N namespace(s)` — list in `~/opp-hub/evidence/D1-02/annotated.txt`
* `PASS all N platform/DaemonSet namespaces carry openshift.io/node-selector`
* `PASS defaultNodeSelector = node-role.kubernetes.io/worker=`
* `PASS user namespace pod gets worker selector`, `PASS openshift-storage pod is not fenced to workers`, `PASS quay-enterprise pod gets infra selector`
* `==> PASS D1-02`

### E. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `still unannotated: …` | `oc annotate ns <ns> openshift.io/node-selector=` and re-run |
| `user namespace pod selector: ''` | Scheduler patch not effective — `oc get scheduler cluster -o yaml` |
| `quay-enterprise pod selector` | Namespace annotation overwritten — re-run D1-02 |
| Platform pods `Pending` later with `node-role.kubernetes.io/worker` in their selector | Their namespace was created after D1-02 → re-run D1-02 (sweep) and delete the pending pods |

---

## 4.3. D1-03 — KubeletConfigs: Master Check / Day-1 Fallback & Worker Auto-Reserved (Gate 5)
> Strategy §5.3C renders the master KubeletConfig at Day-0 (D0-04). D1-03 checks it exists; if ABI did not apply it (OI-01), D1-03 applies the same object as the Day-1 fallback ([DEC-10](./design-decisions.md#dec-10--explicit-chrony-and-master-kubeletconfig), amended). Worker `autoSizingReserved` (strategy §5.3D) fixes M12.

**Step:** D1-03 · **Type:** 🔧 cluster — **reboots every worker once** (and every master once, only on the OI-01 fallback), one per pool at a time · **Needs:** D1-02 · **Time:** 1–3 h · **Undo:** `oc delete kubeletconfig worker-auto-reserved` (another rolling reboot); never delete `master-system-reserved` while infra workloads run

### A. Run ([d1-03-kubeletconfig.sh](./scripts/d1-03-kubeletconfig.sh))
```bash
bash ~/opp-hub/sop/d1-03-kubeletconfig.sh
```

### B. Reference Output — Master (`~/opp-hub/manifests/D1-03/master-system-reserved.yaml`; applied only on the OI-01 fallback — identical to D0-04 §F)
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

### C. Reference Output — Worker (`~/opp-hub/manifests/D1-03/worker-auto-reserved.yaml`)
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

### D. Pass Criteria
* `INFO OI-01: KubeletConfig master-system-reserved exists after install — Day-0 rendering works …` (or `… NOT present … applying the Day-1 fallback`) — recorded in `~/opp-hub/evidence/D1-03/oi-01.txt` as `day0-rendered` / `day1-fallback`. Report the value to close OI-01
* `PASS mcp/worker updated` (and `PASS mcp/master updated` on the fallback)
* `PASS kubeletconfig/master-system-reserved Success`, `PASS kubeletconfig/worker-auto-reserved Success`
* Per master: `PASS node-N systemReserved 16000m 24Gi` (live kubelet `configz`)
* `INFO capacity vs allocatable saved to …/evidence/D1-03/allocatable.txt` — input for SAT-18 (Gate 5)
* `==> PASS D1-03`

### E. Watch the Rollout (second tmux window, optional)
```bash
watch -n 30 'oc --kubeconfig ~/opp-hub/install/auth/kubeconfig get mcp,nodes'
```

### F. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `no new rendered config after 10 min` | `oc describe kubeletconfig <name>` — usually a selector typo |
| `mcp/<pool> not updated` | `oc get mcp <pool> -o yaml` → `Degraded` reason; a node stuck draining → find the blocking PDB |
| `systemReserved '…'` | Pool not finished on that node — re-run after `mcp/master` is `Updated` |

---

## 4.4. D1-04 — Hub etcd Encryption at Rest
> Fixes M14. Implements strategy §5.6 (Day-1, `aesgcm`).

**Step:** D1-04 · **Type:** 🔧 cluster, no reboot (API servers roll) · **Needs:** D1-03 · **Time:** 20–60 min · **Undo:** set `type: identity` (decrypts; same duration)

### A. Run ([d1-04-etcd-encryption.sh](./scripts/d1-04-etcd-encryption.sh))
```bash
bash ~/opp-hub/sop/d1-04-etcd-encryption.sh
```

### B. Reference Output (`~/opp-hub/manifests/D1-04/apiserver-encryption.yaml`, applied as a merge patch)
```yaml
apiVersion: config.openshift.io/v1
kind: APIServer
metadata:
  name: cluster
spec:
  encryption:
    type: aesgcm          # ETCD_ENCRYPTION_TYPE
```

### C. Pass Criteria
* `PASS openshiftapiserver/cluster EncryptionCompleted`
* `PASS kubeapiserver/cluster EncryptionCompleted`
* `PASS authentication.operator.openshift.io/cluster EncryptionCompleted`
* `==> PASS D1-04`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `Encrypted reason 'EncryptionInProgress' after 60 min` | Still migrating — re-run (idempotent) |
| other reason | `oc get kubeapiserver cluster -o yaml` → `Encrypted` condition message |

* ⚠️ From here on the etcd backup (strategy §11.3, SAT-23) contains the encryption keys — store backups as secrets, off the cluster (RISK-14).

---

# Part 5 — Operators & OLM
**Status:** Written — updated to Rev 8.2 (fake-`oc` tests not re-run); not yet run on a cluster

> Strategy §7.2: 15 operators, Manual approval with an allowlist, **no `startingCSV`** (rule 1 — the CSV is resolved at run time), infra config on LVMS, ACM, Quay and the Rev 8.2 platform services (ACS, Loki, Logging, GitOps, Pipelines, NHC, SNR) — **not** on ODF (rule 3, DEC-16). §5.1–5.5 add the convergence and placement checks (SAT-06, SAT-07, SAT-08): GAP-06, GAP-07, GAP-08, GAP-09, B6, M16.

## 5.0. Operator Set & Order

| Key | Package | Namespace | Channel Parameter | Placement | OperatorGroup | Subscription Name |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| nmstate | `kubernetes-nmstate-operator` | `openshift-nmstate` | `CH_NMSTATE` | — | own namespace | `kubernetes-nmstate-operator` |
| lso | `local-storage-operator` | `openshift-local-storage` | `CH_LSO` | — | own namespace | `local-storage-operator` |
| lvms | `lvms-operator` | `LVMS_NAMESPACE` | `CH_LVMS` | infra | own namespace | `lvms-operator` (master infra PVCs, DEC-15) |
| odf | `odf-operator` | `openshift-storage` | `CH_ODF` | — (all of ODF on Nodes 4–6, DEC-16) | own namespace | `odf-operator` |
| acm | `advanced-cluster-management` | `open-cluster-management` | `CH_ACM` | infra | own namespace | `advanced-cluster-management` |
| quay | `quay-operator` | `quay-enterprise` | `CH_QUAY` | infra | own namespace | `quay-operator` |
| cnv | `kubevirt-hyperconverged` | `openshift-cnv` | `CH_CNV` | — | own namespace | `hco-operatorhub` |
| metallb | `metallb-operator` | `metallb-system` | `CH_METALLB` | — | AllNamespaces (`spec: {}`) | `metallb-operator` |
| acs | `rhacs-operator` | `rhacs-operator` | `CH_ACS` | infra | AllNamespaces | `rhacs-operator` |
| loki | `loki-operator` | `openshift-operators-redhat` | `CH_LOKI` | infra | AllNamespaces | `loki-operator` |
| logging | `cluster-logging` | `openshift-logging` | `CH_LOGGING` | infra | own namespace | `cluster-logging` |
| gitops | `openshift-gitops-operator` | `openshift-gitops-operator` | `CH_GITOPS` | infra | AllNamespaces | `openshift-gitops-operator` |
| pipelines | `openshift-pipelines-operator-rh` | `openshift-operators` | `CH_PIPELINES` | infra | existing `global-operators` | `openshift-pipelines-operator-rh` |
| nhc | `node-healthcheck-operator` | `openshift-workload-availability` | `CH_NHC` | infra | AllNamespaces, shared `workload-availability-group` | `node-healthcheck-operator` |
| snr | `self-node-remediation` | `openshift-workload-availability` | `CH_SNR` | infra | (shared with nhc) | `self-node-remediation-operator` |

* The table lives in [op-lib.sh](./scripts/op-lib.sh) (`op_rows`). MCE is not subscribed here; the MultiClusterHub installs it (Part 9).
* "infra" = pattern §4.0 A in `Subscription.spec.config`: Nodes 1–3, with tolerations for both taint keys. "—" = no config, so the pods go to Nodes 4–6 (strategy §7.2 rule 3: NMState, LSO, CNV, MetalLB keep the default placement).
* ODF is **not split** in Rev 8.2 (DEC-16, OI-06 closed): the ODF Subscription has no config, so every ODF operator and controller stays on Nodes 4–6. The Rev 8.1 `op_worker_side` split was removed from [op-lib.sh](./scripts/op-lib.sh). The masters only get the Ceph-CSI RBD node plugin, via the Driver CR (OD-04).
* Package names and channels were checked against the 4.22 index of 2026-12-15 (OI-14 closed); OP-01 re-checks them, and the shared OperatorGroup, against the live catalog. Pipelines uses the existing `openshift-operators` / `global-operators` OperatorGroup; OP-02 keeps an existing OperatorGroup and never creates a second one. The rendered `<key>-10-operatorgroup.yaml` files are OP-02 inputs only: never `oc apply` them by hand (a second OperatorGroup in `openshift-operators` stops every CSV there with `TooManyOperatorGroups`).
* The NMState CR (strategy §7.3) is created in Part 6 (SN-01).

```text
OP-01 catalog snapshot → resolve channel → currentCSV        (🔍, writes evidence/OP-01/csv.env)
OP-02 OperatorGroup + Subscription (Manual, no startingCSV)    (nothing installs yet)
OP-03 approve InstallPlans whose CSVs match the OP-01 snapshot → CSVs Succeeded
D1-02 re-run → namespace sweep (new operator namespaces)
OP-04 patch infra Subscriptions (ACM children included; ODF none) → SAT-08 audit → SAT-08 persistence (restart + hold)
```

---

## 5.1. OP-01 — Catalog Assert & Run-Time CSV Lookup (SAT-06)
> Fixes GAP-06. Implements strategy §7.2 rule 1 (run-time `packagemanifest` CSV lookup, [DEC-09](./design-decisions.md#dec-09--run-time-version-lookup)).

**Step:** OP-01 · **Type:** 🔍 (writes only `~/opp-hub/evidence/OP-01/`) · **Needs:** D1-04 · **Time:** 1 min · **Undo:** —

### A. Run ([op-01-catalog.sh](./scripts/op-01-catalog.sh))
```bash
bash ~/opp-hub/sop/op-01-catalog.sh
```

### B. Reference Output (`~/opp-hub/evidence/OP-01/csv-table.txt`, Layer-1 values — real CSV names come from the catalog)
```text
KEY      PACKAGE                        CHANNEL          CSV
nmstate  kubernetes-nmstate-operator    stable           kubernetes-nmstate-operator.4.22.0-202612
lso      local-storage-operator         stable           local-storage-operator.v4.22.0-202612
lvms     lvms-operator                  stable-4.22      lvms-operator.v4.22.0
odf      odf-operator                   stable-4.22      odf-operator.v4.22.0-rhodf
acm      advanced-cluster-management    release-2.16     advanced-cluster-management.v2.16.0
quay     quay-operator                  stable-3.16      quay-operator.v3.16.0
cnv      kubevirt-hyperconverged        stable           kubevirt-hyperconverged-operator.v4.22.0
metallb  metallb-operator               stable           metallb-operator.v4.22.0-202612
acs      rhacs-operator                 stable           rhacs-operator.v4.9.0
loki     loki-operator                  stable-6.7       loki-operator.v6.7.0
logging  cluster-logging                stable-6.7       cluster-logging.v6.7.0
gitops   openshift-gitops-operator      latest           openshift-gitops-operator.v1.19.0
pipelines openshift-pipelines-operator-rh latest         openshift-pipelines-operator-rh.v1.21.0
nhc      node-healthcheck-operator      stable           node-healthcheck-operator.v0.11.0
snr      self-node-remediation          stable           self-node-remediation.v0.11.0
```
* The versions above are illustrative; OP-01 records the real catalog heads.

### C. Pass Criteria
* `PASS CatalogSource redhat-operators is READY`
* One `PASS <key>: <package> @ <channel> → <csv>` line per row of §5.0
* `INFO resolved CSVs written to …/evidence/OP-01/csv.env`
* `==> PASS OP-01`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `channel 'X' (CH_…) not found … Available: … (default: …)` | Pick the channel for 4.22 from the list, set `CH_…` in `opp-hub.params.env`, re-run |
| `package … not in catalog` | Wrong `OP_CATALOG`, or a disconnected mirror is missing the package |
| `CatalogSource … state 'TRANSIENT_FAILURE'` | `oc get pods -n openshift-marketplace`; check pull-secret / proxy |

* ⚠️ The CSVs are frozen in `csv.env` for OP-03's allowlist. OP-02 sets no `startingCSV`, so OLM resolves the channel head at subscribe time. If the catalog moves between OP-01 and OP-02, the InstallPlan names a newer CSV and OP-03 refuses it (fail-closed): re-run OP-01, then OP-03.

---

## 5.2. OP-02 — OperatorGroups & Subscriptions (Manual Approval)
> Strategy §7.2: `installPlanApproval: Manual`, **no `startingCSV`** (rule 1), infra config on LVMS, ACM, Quay, ACS, Loki, Logging, GitOps, Pipelines, NHC, SNR (rule 3), both taint keys in tolerations (H1, §5.5). ODF gets **no** config (DEC-16).

**Step:** OP-02 · **Type:** 🔧 cluster · **Needs:** OP-01, D1-02 · **Time:** 2–15 min · **Undo:** `oc delete subscription.operators.coreos.com <name> -n <ns>` (before OP-03 nothing is installed)

### A. Run ([op-02-subscribe.sh](./scripts/op-02-subscribe.sh))
```bash
bash ~/opp-hub/sop/op-02-subscribe.sh
```

### B. Reference Output — ODF and ACS (`~/opp-hub/manifests/OP-02/odf-*.yaml`, `acs-*.yaml`; LVMS, ACM, Quay, Loki, Logging, GitOps, Pipelines, NHC, SNR have the ACS form)
```yaml
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: openshift-storage-group
  namespace: openshift-storage
spec:
  targetNamespaces:
  - openshift-storage
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: odf-operator
  namespace: openshift-storage
spec:
  channel: stable-4.22
  name: odf-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  installPlanApproval: Manual           # no config: all of ODF on Nodes 4-6 (DEC-16)
---
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: rhacs-operator-group
  namespace: rhacs-operator
spec: {}
---
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: rhacs-operator
  namespace: rhacs-operator
spec:
  channel: stable
  name: rhacs-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  installPlanApproval: Manual
  config:
    nodeSelector:
      node-role.kubernetes.io/infra: ""
    tolerations:
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/infra
      operator: Exists
      effect: NoSchedule
```
* `openshift-workload-availability` gets one OperatorGroup `workload-availability-group` shared by NHC and SNR. Pipelines in `openshift-operators` gets no new OperatorGroup (`INFO … already has OperatorGroup 'global-operators' — keeping it`).
* The OperatorGroup names other than `workload-availability-group` come from `op_og_name` in [op-lib.sh](./scripts/op-lib.sh); the rendered files are the reference.

### C. Reference Output — CNV and MetalLB (`cnv-20-subscription.yaml`, `metallb-10-operatorgroup.yaml`; no placement config — NMState and LSO have the same form)
```yaml
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: hco-operatorhub
  namespace: openshift-cnv
spec:
  channel: stable
  name: kubevirt-hyperconverged
  source: redhat-operators
  sourceNamespace: openshift-marketplace
  installPlanApproval: Manual
---
apiVersion: operators.coreos.com/v1
kind: OperatorGroup
metadata:
  name: metallb-system-group
  namespace: metallb-system
spec: {}
```

### D. Pass Criteria
* Per operator: `PASS <key>: OperatorGroup <name>` and `PASS <key>: Subscription <name>`
* Per operator: `PASS <key>: InstallPlan install-xxxxx (state UpgradePending)`. Nothing is installed yet
* `==> PASS OP-02`

### E. Failure Modes

| FAIL / INFO Line | Action |
| :--- | :--- |
| `namespace … missing — re-run D1-02` | Run `bash ~/opp-hub/sop/d1-02-fencing.sh`, then OP-02 again |
| `INFO … already has OperatorGroup 'X' — keeping it` | Check that `oc get operatorgroup X -n <ns> -o yaml` targets the right namespaces (own namespace, or `{}` for MetalLB, ACS, Loki, GitOps, NHC/SNR). `global-operators` in `openshift-operators` is expected (Pipelines). If it doesn't match, delete it and re-run |
| `no InstallPlan after 15 min` | `oc describe subscription.operators.coreos.com <sub> -n <ns>`: look for `ResolutionFailed` (wrong channel → fix `CH_…`, re-run OP-01 and OP-02) |

---

## 5.3. OP-03 — Strict InstallPlan Approval (SAT-07)
> Fixes GAP-07, B6. Implements strategy §7.2 rule 2 (allowlist approval).

**Step:** OP-03 · **Type:** 🔧 cluster · **Needs:** OP-02 · **Time:** 5–30 min · **Undo:** uninstall the operator (delete the Subscription and the CSV). Approval itself cannot be undone

```text
for each operator namespace, each InstallPlan with spec.approved=false:
  every CSV in the plan ∈ {expected head CSVs from OP-01}  or  prefix(CSV) ∈ OP_DEP_ALLOW  → approve
  otherwise                                                                                  → leave unapproved, report
repeat until every head CSV is Succeeded (timeout OP_APPROVE_TIMEOUT_MIN, default 30)
then: no CSV outside the allowlist in any operator namespace; all dependency CSVs Succeeded
```

### A. Run ([op-03-approve.sh](./scripts/op-03-approve.sh))
```bash
bash ~/opp-hub/sop/op-03-approve.sh
```

### B. Reference Output (`~/opp-hub/manifests/OP-03/allowlist.txt`)
```text
# namespace | expected head CSVs
openshift-nmstate | kubernetes-nmstate-operator.4.22.0-202612
openshift-local-storage | local-storage-operator.v4.22.0-202612
openshift-lvm-storage | lvms-operator.v4.22.0
openshift-storage | odf-operator.v4.22.0-rhodf
open-cluster-management | advanced-cluster-management.v2.16.0
quay-enterprise | quay-operator.v3.16.0
openshift-cnv | kubevirt-hyperconverged-operator.v4.22.0
metallb-system | metallb-operator.v4.22.0-202612
rhacs-operator | rhacs-operator.v4.9.0
openshift-operators-redhat | loki-operator.v6.4.0
openshift-logging | cluster-logging.v6.4.0
openshift-gitops-operator | openshift-gitops-operator.v1.19.0
openshift-operators | openshift-pipelines-operator-rh.v1.21.0
openshift-workload-availability | node-healthcheck-operator.v0.11.0 self-node-remediation.v0.11.0
# dependency prefixes (OP_DEP_ALLOW): ocs-operator mcg-operator odf-csi-addons-operator cephcsi-operator rook-ceph-operator odf-prometheus-operator recipe odf-dependencies ocs-client-operator odf-external-snapshotter-operator ocs-tls-profiles
```

### C. Pass Criteria
* `PASS <ns>/install-xxxxx approved: <csv> …`. The ODF plan lists `odf-operator…` plus its dependencies
* `PASS <ns>: <head csv> Succeeded` for every row of §5.0
* No `unexpected CSV installed` line
* `==> PASS OP-03`. The CSV summary is saved in `~/opp-hub/evidence/OP-03/csv-summary.txt` (SAT-07 evidence)

### D. Failure Modes

| FAIL / INFO Line | Action |
| :--- | :--- |
| `INFO <ns>/<plan> NOT approved — CSVs outside the allowlist: X` with X a newer head CSV of the same package | The channel moved after OP-01 (no `startingCSV`). Re-run OP-01, then OP-03 |
| `INFO <ns>/<plan> NOT approved — CSVs outside the allowlist: X` followed by `rejected plan(s) block the install` | **Do not approve by hand.** Find out what X is (`oc get installplan <plan> -n <ns> -o yaml`). If it is a genuine dependency of that operator in 4.22, add the prefix of X (the text before the first `.`) to `OP_DEP_ALLOW` and re-run. Record it in App B |
| `<csv> phase 'Installing' after 30 min` | `oc get csv <csv> -n <ns> -o yaml`, check `status.conditions`. Re-run (idempotent) |
| `unexpected CSV installed: X` | Something outside this SOP installed X. Stop and find out who |
| `INFO left unapproved (not needed …)` | A newer upgrade plan appeared after install. Leave it alone; upgrades are Part 11 |

* ⚠️ The allowlist matches dependency CSVs by **name prefix**, so any version of an allowlisted dependency passes. Head CSVs must match exactly.
* ⚠️ `openshift-operators` is shared. A CSV installed there earlier by someone else (not Copied) is reported as `unexpected CSV installed` — find its owner before continuing. If the Pipelines plan pulls in a dependency CSV (4.22 catalog), add its prefix to `OP_DEP_ALLOW` and record it in App B.

---

## 5.4. D1-02 (re-run) — Namespace Sweep after the Operators
> B2. OLM and the operators create namespaces (for example ODF and ACM helper namespaces). Without the annotation their pods would be fenced to Nodes 4–6.

**Step:** D1-02 · **Type:** 🔧 cluster · **Needs:** OP-03 · **Time:** 2 min · **Undo:** —

### A. Run ([d1-02-fencing.sh](./scripts/d1-02-fencing.sh))
```bash
bash ~/opp-hub/sop/d1-02-fencing.sh
```

### B. Pass Criteria
* Same as §4.2 D. `INFO sweep annotated N namespace(s)` lists the namespaces that are new since Part 4
* `==> PASS D1-02`. OP-04 refuses to run unless this PASS is newer than the OP-03 PASS

---

## 5.5. OP-04 — Operator Placement Audit & Restart Persistence (SAT-08, operator half)
> Fixes GAP-08, GAP-09, M16. Pattern §4.0 A. Implements strategy §7.2 rule 3. Rev 8.2: `openshift-storage` is **not** an infra namespace any more (DEC-16) — no ODF Subscription is patched. The v0.3 SAT-09 restart check is kept as "SAT-08 persistence" (SAT-09 is not used in Model 1).

**Step:** OP-04 · **Type:** 🔧 cluster (operator pods restart, no node reboot) · **Needs:** OP-03, D1-02 re-run · **Time:** 10–20 min · **Undo:** `oc patch subscription.operators.coreos.com <sub> -n <ns> --type json -p '[{"op":"remove","path":"/spec/config"}]'`

```text
1. every Subscription in the infra namespaces (LVMS, ACM + its OLM-created child subscriptions, Quay, ACS, Loki,
   Logging, GitOps, Pipelines, NHC, SNR) → spec.config = infra nodeSelector + master/control-plane/infra tolerations
   (merge patch, only if different)
2. wait for rollouts → SAT-08: infra operator Deployment pods on Nodes 1–3 (one rollout restart for stragglers)
   + every infra Deployment spec carries the nodeSelector and both taint keys
3. SAT-08 persistence: rollout restart ALL infra Deployments → hold OP_SAT09_HOLD_SEC (120 s) → re-audit pods, specs, Subscription config
4. no Pending pods in any operator namespace; placement saved to evidence/OP-04/placement.txt
```

### A. Run ([op-04-placement.sh](./scripts/op-04-placement.sh))
```bash
bash ~/opp-hub/sop/op-04-placement.sh
```

### B. Reference Output (`~/opp-hub/manifests/OP-04/subscription-config-patch.json`)
```json
{
  "spec": {
    "config": {
      "nodeSelector": {
        "node-role.kubernetes.io/infra": ""
      },
      "tolerations": [
        { "key": "node-role.kubernetes.io/master", "operator": "Exists", "effect": "NoSchedule" },
        { "key": "node-role.kubernetes.io/control-plane", "operator": "Exists", "effect": "NoSchedule" },
        { "key": "node-role.kubernetes.io/infra", "operator": "Exists", "effect": "NoSchedule" }
      ]
    }
  }
}
```

### C. Pass Criteria
* `PASS <ns>/<sub> patched with the infra config` for each infra Subscription, OLM-created ACM children included (GAP-09, M16); `already has the infra config` for the rest
* `PASS SAT-08: infra Deployments in [openshift-lvm-storage open-cluster-management quay-enterprise rhacs-operator openshift-operators-redhat openshift-logging openshift-gitops-operator openshift-operators openshift-workload-availability] on Nodes 1-3`
* `PASS every infra Deployment has the infra nodeSelector + master and control-plane tolerations`
* `PASS SAT-08 persistence: placement and tolerations stable 120s after the restart`
* `PASS <ns>: no Pending pods` for all 14 operator namespaces
* `==> PASS OP-04`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `STOP: re-run the D1-02 namespace sweep after OP-03 first` | Do §5.4 |
| `SAT-08: infra Deployments off Nodes 1-3: ns/deploy` | `oc get deploy <deploy> -n <ns> -o yaml`. An infra Deployment without the infra `nodeSelector` does not come from a patched Subscription → record it in App B or raise a support case. In `openshift-operators`, a Deployment of another (pre-existing) global operator also shows up here: decide with its owner, record in App B |
| `Deployments without infra placement` | Same check as the row above. OLM only injects `spec.config` into Deployments that belong to a CSV |
| `SAT-08 persistence: … specs reverted` / `Subscription config changed after the restart` | Something reconciles the placement away (operator or GitOps) → find the owner before you continue |
| `<ns>: Pending: pod/…` | `oc describe pod`: masters full (SAT-18 budget) or the toleration is missing |

* ⚠️ After this Part, NMState, LSO, CNV (HCO), MetalLB and **all ODF** operator pods run on Nodes 4–6 by design (strategy §7.2 rule 3, DEC-16).
* ⚠️ OP-04 patches **every** Subscription in `openshift-operators`, because Pipelines lives there. Another global operator installed in that namespace later inherits the infra placement — check with its owner.

---

# Part 6 — Secondary Storage Network (Multus, All Six Nodes)
**Status:** Written — updated to Rev 8.2 (fake-`oc` tests not re-run); not yet run on a cluster

> Strategy §6.1 A–D, §7.3. Rev 8.2 (DEC-17, DEC-20): **all six nodes** carry `bond1`, the ODF VLAN and `odf-pub-shim` — the masters are Ceph **RBD clients** (the kernel RBD client in the RBD node plugin reaches the Ceph public network through the host shim); no Ceph daemon runs there. The workers also carry `bond1.230` for live migration (no host IP; the CNV NAD is created in VZ-01). Gap fills: GAP-03 (storage MTU matrix), GAP-04 (Whereabouts reconciler), M3, M4 (validation tool and NIC/shim checks), D5 (SAT namespace annotation).
> **Master bond1 cabling gate:** G-02 and SN-01 refuse to continue if a master has no `bond1` NICs with link (G-05 N4).

## 6.0. Network Layout & Order

| Interface | On | MTU | Addressing | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| `bond0` → `br-ex` | all 6 | `HOST_MTU` (9000) | Machine network (Day-0) | API, etcd raft, OVN overlay (`OVN_MTU` 8900). Not touched by this Part |
| `bond1` (`BOND1_NIC_A/B`, LACP `layer3+4`) | all 6 | 9000 | none | Storage uplink (Ceph + master RBD clients + capped migration) |
| `bond1.<ODF_VLAN>` | all 6 | 9000 | none | ODF public VLAN 220 |
| `odf-pub-shim` (macvlan bridge on `bond1.220`) | all 6 | 9000 | `NODE1..6_SHIM_IP` (192.168.252.1–.6) in `ODF_SHIM_CIDR` (/23) + route `ODF_PUBLIC_CIDR` | Lets the **host** (kernel RBD/CephFS clients, CSI) reach Ceph pods on the VLAN |
| `bond1.<MIGRATION_VLAN_ID>` | Nodes 4–6 | 9000 | none on the host; pods get Whereabouts `MIGRATION_CIDR` via NAD `migration-network` (VZ-01) | Live migration VLAN 230 (DEC-20) |
| Pod `net1` (NAD `openshift-storage/odf-public-net`) | Ceph pods (Nodes 4–6) | 9000 | Whereabouts from `ODF_PUBLIC_CIDR` (/21) + route `ODF_SHIM_CIDR` | Ceph public network (Part 7 `StorageCluster.spec.network`) |

```text
SN-01 NMState CR → handler on all 6 → bond1 NIC + link check (all 6, master cabling gate)
SN-02 6 × NNCP bond1-net-<node> (bond1 → bond1.220 → odf-pub-shim; + bond1.230 on workers) → live-state check
SN-03 Whereabouts reconciler (CNO) → NAD odf-public-net
SN-04 Rook Multus validation tool (storage-nodes + rbd-client-masters; before any StorageCluster exists)
SN-05 SAT-03 (bond0 + overlay MTU, all 6) and SAT-10 (storage MTU: worker pods → all 6 shims, shim mesh on all 6)
```
* Strategy §7.4 creates the LVMCluster before this Part; the SOP creates it in OD-05 ([Appendix B](#appendix-b--deviations-from-the-guiding-design)). The two do not interact (masters vs workers, different disks).

---

## 6.1. SN-01 — NMState Instance & bond1 NIC Check
> Strategy §7.3 (NMState CR with handler tolerations — required in Rev 8.2 because SN-02 targets the masters). The bond1 NIC + link check on **all six nodes** is an SOP addition (M4, master bond1 cabling gate, OCP 5 seam 1). The webhook / cert-manager / metrics pods keep the default placement (workers, strategy §7.2 rule 3).

**Step:** SN-01 · **Type:** 🔧 cluster, no reboot · **Needs:** OP-04 · **Time:** 2–10 min · **Undo:** `oc delete nmstate nmstate` (only before SN-02)

### A. Run ([sn-01-nmstate.sh](./scripts/sn-01-nmstate.sh))
```bash
bash ~/opp-hub/sop/sn-01-nmstate.sh
```

### B. Reference Output (`~/opp-hub/manifests/SN-01/nmstate.yaml`)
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

### C. Pass Criteria
* `PASS nmstate-handler ready on 6/6 nodes`
* 12 lines of `PASS node-N: ens2f0|ens2f1 ethernet state=up max-mtu=…`, two per node (Nodes 1–6); link must be `up`
* `==> PASS SN-01`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `nmstate-handler desired=3 ready=3` | Handler is not on the masters: check `spec.tolerations` and the `openshift-nmstate` annotation (D1-02) |
| `NIC ens2f1 not found` | NIC names differ on this node. Use the G-02 report, fix `BOND1_NIC_A/B` (they must be the same on all six nodes), re-run |
| `… state=down` on a master | Master `bond1` not cabled or switch port shut — master bond1 cabling gate (G-05 N4). Do not continue: the masters need the shim for RBD (DEC-17) |
| `max-mtu 1500 < 9000` | Wrong NIC (onboard 1 GbE?) or firmware. Check the G-02 report |
| `already belongs to 'X'` | The NIC is already in a bond. Find out who configured it before you continue |

---

## 6.2. SN-02 — Storage Bond, VLAN & Host Shim (NNCP per Node)
> Strategy §6.1A (one NNCP per node, **all six**; workers add `bond1.230`). Values come from parameters, `nodeSelector` uses `NODEn_NAME`, shim `ipv6: enabled: false`, NNCP name `bond1-net-<node>` ([Appendix B](#appendix-b--deviations-from-the-guiding-design), B-01). Pre-checks are SOP additions (M4).

**Step:** SN-02 · **Type:** 🔧 cluster (host networking on `bond1` only) · **Needs:** SN-01 · **Time:** 5–15 min · **Undo:** in each NNCP set `state: absent` for `odf-pub-shim`, `bond1.230` (workers), `bond1.220` and `bond1` (in that order), wait for Available, then `oc delete nncp <name>`. Deleting an NNCP on its own leaves the interfaces on the host

```text
1. address plan: 6 shim IPs unique, inside ODF_SHIM_CIDR, ODF_SHIM_CIDR ∩ ODF_PUBLIC_CIDR = ∅, VLANs 1–4094,
   MIGRATION_VLAN_ID ≠ ODF_VLAN
2. render 6 NNCPs (Nodes 1–6; bond1.230 only on 4–6) → nmstatectl gc (offline schema check)     ← runs in --dry-run too
3. apply → oc wait nncp --for=condition=Available (NMState rolls a node back if it loses the API)
4. NodeNetworkState: interfaces up at MTU 9000 (bond1.230 on workers), bond1 ports, shim IP, route ODF_PUBLIC_CIDR via odf-pub-shim
```

### A. Run ([sn-02-nncp.sh](./scripts/sn-02-nncp.sh))
```bash
bash ~/opp-hub/sop/sn-02-nncp.sh
```

### B. Reference Output — Node 4 (`~/opp-hub/manifests/SN-02/nncp-node-4.yaml`; Nodes 5–6 differ only in name, hostname and shim IP; Nodes 1–3 have no `bond1.230` block and shim IPs .1–.3)
```yaml
apiVersion: nmstate.io/v1
kind: NodeNetworkConfigurationPolicy
metadata:
  name: bond1-net-node-4
spec:
  nodeSelector:
    kubernetes.io/hostname: node-4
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
          xmit_hash_policy: layer3+4
          lacp_rate: fast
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
    - name: bond1.230               # workers only — live migration (DEC-20)
      type: vlan
      state: up
      mtu: 9000
      vlan:
        base-iface: bond1
        id: 230                     # MIGRATION_VLAN_ID
      ipv4:
        enabled: false
      ipv6:
        enabled: false
    - name: odf-pub-shim
      description: Host macvlan shim interface for ODF storage traffic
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
        - ip: 192.168.252.4         # NODE4_SHIM_IP
          prefix-length: 23
      ipv6:
        enabled: false
    routes:
      config:
      - destination: 192.168.240.0/21
        next-hop-interface: odf-pub-shim
```

### C. Pass Criteria
* `PASS address plan: 6 unique shim IPs (masters + workers) in 192.168.252.0/23 (/23), no overlap with 192.168.240.0/21`
* `PASS nmstatectl gc accepts nncp-node-N.yaml` × 6
* `PASS bond1-net-node-N Available` × 6
* Per master: `PASS node-N: bond1.220:up:9000 bond1:up:9000 odf-pub-shim:up:9000`; per worker the same plus `bond1.230:up:9000`
* Per node: `bond1 ports ens2f0,ens2f1`, `odf-pub-shim has <ip>`, `route 192.168.240.0/21 via odf-pub-shim`
* `==> PASS SN-02`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `address plan: …` | Fix the parameter it names. Nothing has been applied yet |
| `nmstatectl gc rejects …` | Read `~/opp-hub/evidence/SN-02/nncp-node-N.gc.err` |
| `… not Available` | `oc get nnce` → `FailedToConfigure`: read the message. LACP not up = switch side (G-05 attestation N-items) |
| `bond1 ports ''` / interface `down` | Cabling or switch port-channel. Compare with the G-02 LLDP report |
| `interfaces '…' (want … bond1.230:up:9000)` on a worker | VLAN 230 not tagged on the worker ports (G-05 N4) or `MIGRATION_VLAN_ID` wrong |
| Old `ceph-public-net-shim-node-N` NNCPs exist (v0.4 cluster) | They configure the same interfaces. Delete them **after** `bond1-net-node-N` is Available (deleting an NNCP leaves the interfaces in place) |

---

## 6.3. SN-03 — Whereabouts Reconciler & ODF Public NAD
> Strategy §6.1B (NAD) and §6.1C (reconciler; fixes GAP-04 and M3). The reconciler DaemonSet runs on all 6 nodes (CNO default); only Ceph pods on the workers ever hold an `odf-public-net` address (the masters use their static shim IP).

**Step:** SN-03 · **Type:** 🔧 cluster, no reboot · **Needs:** SN-02 · **Time:** 2–5 min · **Undo:** `oc delete net-attach-def odf-public-net -n openshift-storage`. Remove the `whereabouts-shim` entry from `network.operator cluster` `spec.additionalNetworks`

```text
CNO additionalNetworks += whereabouts-shim   (JSON patch "add …/-": existing entries are kept, never replaced)
→ CNO deploys DaemonSet openshift-multus/whereabouts-reconciler (frees IPs leaked by deleted pods)
→ NAD openshift-storage/odf-public-net
```

### A. Run ([sn-03-whereabouts-nad.sh](./scripts/sn-03-whereabouts-nad.sh))
```bash
bash ~/opp-hub/sop/sn-03-whereabouts-nad.sh
```

### B. Reference Output — CNO Entry (`~/opp-hub/manifests/SN-03/10-cno-whereabouts-shim.json`)
```json
{
  "name": "whereabouts-shim",
  "namespace": "default",
  "type": "Raw",
  "rawCNIConfig": "{\"name\":\"whereabouts-shim\",\"cniVersion\":\"0.3.1\",\"type\":\"bridge\",\"ipam\":{\"type\":\"whereabouts\"}}"
}
```

### C. Reference Output — NAD (`~/opp-hub/manifests/SN-03/20-nad-odf-public-net.yaml`)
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
          {
            "dst": "192.168.252.0/23"
          }
        ]
      }
    }
```

### D. Pass Criteria
* `PASS CNO additionalNetworks += whereabouts-shim` (re-run: `already has whereabouts-shim`)
* `PASS whereabouts-reconciler ready on 6/6 nodes`
* `PASS NAD config: macvlan on bond1.220, whereabouts 192.168.240.0/21`
* `==> PASS SN-03`

### E. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `whereabouts-reconciler desired=0` | `oc get network.operator cluster -o yaml` should list `whereabouts-shim`. `oc logs -n openshift-network-operator deploy/network-operator` |
| `whereabouts-reconciler desired=3` | `openshift-multus` lost its `openshift.io/node-selector: ""` annotation, so the pods are fenced to workers → re-run D1-02 |
| `NAD config does not match the render` | Someone else owns the NAD. Delete it and re-run |

---

## 6.4. SN-04 — Multus Validation Tool (M4)
> Fixes M4. Upstream Rook `multus validation` (ODF 4.22 architecture guide, Appendix A "Multus prerequisite validation"). SOP addition.

**Step:** SN-04 · **Type:** 🔧 cluster (temporary test pods, removed at the end) · **Needs:** SN-03 · **Time:** 10–30 min · **Undo:** automatic (`rook multus validation cleanup`). The ServiceAccount stays for later host-check runs

```text
refuse if a StorageCluster exists → tool present in deploy/rook-ceph-operator?
→ SA multus-validation-test (SCC hostnetwork-v2) → config streamed into the pod → run → cleanup (always)
node types: storage-nodes = Nodes 4–6 (OSD_PER_NODE OSDs + 20 other daemons: MON/MGR/MDS/RGW/NooBaa/CSI/exporters)
            rbd-client-masters = Nodes 1–3 (0 OSDs, 2 clients: RBD node plugin + one DB pod; tolerates master/control-plane)
```

### A. Run ([sn-04-multus-validate.sh](./scripts/sn-04-multus-validate.sh))
```bash
bash ~/opp-hub/sop/sn-04-multus-validate.sh
```

### B. Reference Output (`~/opp-hub/manifests/SN-04/20-validation-config.yaml`; `10-validation-sa.yaml` is the Rook OpenShift example)
```yaml
namespace: openshift-storage
serviceAccountName: multus-validation-test
publicNetwork: openshift-storage/odf-public-net
clusterNetwork: ""
resourceTimeout: 3m0s
flakyThreshold: 30s
hostCheckOnly: false
nginxImage: quay.io/nginx/nginx-unprivileged:stable-alpine
nodeTypes:
  storage-nodes:
    osdsPerNode: 3            # OSD_PER_NODE
    otherDaemonsPerNode: 20
    placement:
      nodeSelector:
        cluster.ocs.openshift.io/openshift-storage: ""
  rbd-client-masters:         # Rev 8.2: masters are RBD clients (DEC-17)
    osdsPerNode: 0
    otherDaemonsPerNode: 2
    placement:
      nodeSelector:
        node-role.kubernetes.io/master: ""
      tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
```
* The `rbd-client-masters` node type is an SOP addition (strategy §6.1: "include the masters as client nodes in the validation").
* `otherDaemonsPerNode: 20` is an SOP sizing choice (every non-OSD Ceph/CSI/NooBaa pod now lands on a worker); the strategy gives no value ([Appendix B](#appendix-b--deviations-from-the-guiding-design)).

### C. Pass Criteria
* `PASS rook multus validation tool found in deploy/rook-ceph-operator`
* `PASS Multus validation passed for openshift-storage/odf-public-net (storage-nodes = Nodes 4-6, rbd-client-masters = Nodes 1-3)`
* `==> PASS SN-04`. Full log in `~/opp-hub/evidence/SN-04/validation.log`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `Multus validation failed` | The last lines of the log hold the tool's suggestions (shim, VLAN, MTU, flaky clients). Fix, then re-run |
| `'rook multus validation' not available` | This ODF build does not ship the tool in the operator image → use the Red Hat KB "OpenShift Data Foundation – Multus prerequisite validation tool" with the same config file |
| `a StorageCluster already exists` | Full mode would disturb Ceph. After Part 7, run it by hand with `hostCheckOnly: true` in the config |
| `nginxImage` pull errors | Mirror the image and set `MULTUS_VALIDATION_NGINX_IMAGE` |

* ⚠️ Unverified on ODF 4.22: that the operator image contains `rook multus validation` and accepts this config file. The script checks the first point and stops cleanly if the tool is missing.

---

## 6.5. SN-05 — Network Acceptance: SAT-03 & SAT-10
> SAT-03 (strategy §12: bond0 full mesh + pod overlay on all 6; fixes D5: the test namespace carries `openshift.io/node-selector: ""`). SAT-10 (strategy §12, Rev 8.2: worker Ceph-side pods → **all six** host shims, shim mesh on all six on `bond1.220`; GAP-03). The probe is split into two DaemonSets: `net-probe` (all 6, overlay) and `net-probe-stor` (storage label, `net1`) — SOP choice, [Appendix B](#appendix-b--deviations-from-the-guiding-design).

**Step:** SN-05 · **Type:** 🔧 cluster (temporary namespace `sat-net`, deleted at the end) · **Needs:** SN-03 · **Time:** 5–10 min · **Undo:** automatic (`oc delete ns sat-net`)

| Check | From → To | Pairs | Ping |
| :--- | :--- | :--- | :--- |
| SAT-03a | `network.config` `status.clusterNetworkMTU` | — | = `OVN_MTU` |
| SAT-03b | host bond0 → host bond0 (`oc debug node`) | 30 | `-M do -s 8972` |
| SAT-03c | pod eth0 → pod eth0 (overlay) | 30 | `-M do -s 8872` |
| SAT-10a | worker pod `net1` → every `odf-pub-shim` on Nodes 1–6 (3×6, own node included) | 18 | `-M do -s 8972` |
| SAT-10b | worker pod `net1` → worker pod `net1` | 6 | `-M do -s 8972` |
| SAT-10c | host shim → host shim, all 6 nodes (master ↔ worker included) | 30 | `-M do -s 8972` |

### A. Run ([sn-05-net-sat.sh](./scripts/sn-05-net-sat.sh))
```bash
bash ~/opp-hub/sop/sn-05-net-sat.sh
```

### B. Reference Output — Test Namespace & Storage Probe (`~/opp-hub/manifests/SN-05/sat-net.yaml`, excerpt; the file also has a Role/RoleBinding for the `privileged` SCC, NAD `sat-odf-net` with the §6.3 config, and DaemonSet `net-probe` — same container, no `networks` annotation, tolerates everything → all 6 nodes)
```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: sat-net
  labels:
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/audit: privileged
    pod-security.kubernetes.io/warn: privileged
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: net-probe-stor
  namespace: sat-net
spec:
  selector:
    matchLabels:
      app: net-probe-stor
  template:
    metadata:
      labels:
        app: net-probe-stor
      annotations:
        k8s.v1.cni.cncf.io/networks: sat-odf-net
    spec:
      nodeSelector:
        cluster.ocs.openshift.io/openshift-storage: ""
      containers:
      - name: tester
        image: quay.io/openshift-release-dev/ocp-v4.0-art-dev@sha256:…   # network-tools of the running release
        command: ["sleep", "7200"]
        securityContext:
          capabilities:
            add: ["NET_RAW"]
```

### C. Pass Criteria
* `PASS SAT-03 OVN cluster network MTU 8900`
* `PASS D5: overlay probes on 6/6 nodes, storage probes on 3/3 workers, SCC privileged`
* `PASS SAT-03: bond0 30/30 pairs at -s 8972, overlay 30/30 pairs at -s 8872`
* `PASS SAT-10: pod→shim 18/18, pod↔pod 6/6 (workers), shim↔shim 30/30 (all nodes) at -s 8972 (MTU 9000, DF set)`
* `==> PASS SN-05`. Evidence: `~/opp-hub/evidence/SN-05/host-mesh.log`, `pod-mesh.log`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `SAT-10: … Failed: node-5→192.168.252.1 …` (all sources fail one target) | That node's shim or switch port: `oc get nns node-1`, switch VLAN 220 / MTU on its ports (a master target = master bond1 gate) |
| One source fails to every target | That node's bond1 or VLAN. Check its NNCE and LACP state |
| Only `-s 8972` fails, small pings pass | A switch hop is not at MTU 9216. Network team (G-05 N-items) |
| `D5: overlay probes on 3/6 nodes …` | `sat-net` lost `openshift.io/node-selector: ""`, or the SCC binding is missing |
| `storage probe pods on non-workers: …` | A master carries the storage label → D1-01 |
| `some storage probe pods have no net1 address` | Whereabouts or NAD problem → `oc describe pod` in `sat-net`. Check SN-03 |
| `SAT-03 OVN cluster network MTU '1400'` | The Day-0 MTU manifest was not applied (D0-04). Changing the MTU after install is a separate, disruptive procedure |

---

# Part 7 — ODF StorageCluster (Nodes 4–6) & LVMS (Nodes 1–3)
**Status:** Written — updated to Rev 8.2 (fake-`oc` tests not re-run); not yet run on a cluster

> Strategy §6.2 A–E, §6.3, SAT-11, SAT-12, SAT-13. Model 1 Rev 8.2: every Ceph daemon, OSD, NooBaa, ODF operator and Ceph-CSI controller runs on the workers (DEC-16). **The only ODF pod on the masters is the Ceph-CSI RBD node plugin** (Driver CR tolerations, OD-04; DEC-17). The masters also get local LVMS storage for metrics and logs (OD-05). The cluster default StorageClass is ODF RBD (DEC-18). Worker Disk 3 is reserved (DEC-19). Gap fills: B5 (exactly one default StorageClass, strategy §6.2E), M5 (SAT-11 disk gate by slot).

## 7.0. Disk Layout & Order

| Node | Disk | Use | Claimed by |
| :--- | :--- | :--- | :--- |
| 1–3 | Disk 3 (`ETCD_DEVICE_PATH`) | `/var/lib/etcd` (Day-0, D0-04) | MachineConfig. Nothing else touches it |
| 1–3 | Disks 4+ (`MASTER_LVMS_PATHS`) | Infra PVCs: Prometheus, Alertmanager, LokiStack (all components) | LVMS `LVMCluster lvms-infra` → StorageClass `lvms-infra`, **not** default (OD-05, DEC-15/17) |
| 4–6 | Disk 3 (`WORKER_RESERVED_DISK_PATH`) | **Reserved**, raw — hosted-etcd fallback (Appendix I) | Nothing. OD-01 and OD-02 prove it stays unclaimed (DEC-19) |
| 4–6 | Disks 4+ (`WORKER_OSD_PATHS`, `OSD_PER_NODE` = 3 in the example) | Ceph OSDs, JBOD | LSO `LocalVolume local-nvme-osd` (by path) → `localblock` PVs → `StorageCluster` |

```text
OD-01 LocalVolumeDiscovery (workers) → SAT-11: WORKER_OSD_PATHS usable, reserved Disk 3 present + raw, root LD not free
OD-02 LocalVolume (WORKER_OSD_PATHS by path) → 3 × OSD_PER_NODE localblock PVs on Nodes 4-6, none on Disk 3
OD-03 StorageCluster (no tolerations) → Ready, HEALTH_OK, 3 × OSD_PER_NODE OSDs + 3 MONs on Nodes 4-6, Multus public network
OD-04 Driver CR: RBD node plugin tolerations (hold + re-check) → SAT-12 RBD 6/6, CephFS 3/3 → RBD smoke test on a worker AND a master
OD-05 LVMCluster lvms-infra (default: false) on masters → exactly one default StorageClass (ocs-storagecluster-ceph-rbd) + virt default → smoke tests
```

* ⚠️ After OD-03 the OSD disks (Disks 4+) hold Ceph data; after OD-05 the master Disks 4+ hold LVM metadata. Worker Disk 3 stays raw. Going back means the teardown in Part R (⛔), not a simple delete.
* Hosted etcd is **not** on a local disk: it uses ODF RBD PVCs (strategy §9.2, DEC-14). Part 9 VZ-03 checks readiness.

---

## 7.1. OD-01 — Disk Discovery & SAT-11 Gate
> Strategy §6.2A and SAT-11 (worker half). **No tolerations** — discovery runs on the storage-labelled workers only. The by-path ↔ discovery comparison is an SOP addition (M5): it proves each planned OSD disk is usable and that the reserved Disk 3 is present, raw and not in the OSD set (DEC-19).

**Step:** OD-01 · **Type:** 🔧 cluster (discovery reads the disks, writes nothing) · **Needs:** SN-04, SN-05 · **Time:** 2–10 min · **Undo:** `oc delete localvolumediscovery auto-discover-devices -n openshift-local-storage`

```text
1. WORKER_OSD_PATHS has OSD_PER_NODE entries; WORKER_RESERVED_DISK_PATH is set and not one of them
2. apply LVD → one LocalVolumeDiscoveryResult per worker (≤ 10 min), none on a master
3. per worker: readlink -f <by-path> on the node (oc debug) → kernel name
4. SAT-11: every WORKER_OSD_PATHS disk is Available, NonRotational, inside the G-02 size window
           reserved Disk 3 resolves, is NOT an OSD device, and is Available (= raw)
           root LD (NODEn_ROOT_DEVICE_PATH) is not Available
```

### A. Run ([od-01-lvd.sh](./scripts/od-01-lvd.sh))
```bash
bash ~/opp-hub/sop/od-01-lvd.sh
```

### B. Reference Output (`~/opp-hub/manifests/OD-01/localvolumediscovery.yaml`)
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

### C. Pass Criteria
* `PASS discovery results for 3/3 workers`, `PASS no discovery result outside Nodes 4-6`
* 9 lines of `PASS SAT-11 node-N: …`, three per worker: `all 3 WORKER_OSD_PATHS disks Available, NonRotational, in window (…)`, `reserved Disk 3 /dev/… present and raw (DEC-19)` and `root LD /dev/… is NotAvailable (excluded)`
* `==> PASS OD-01`. Evidence: `~/opp-hub/evidence/OD-01/lvd-results.json`, `bypath-map.txt`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `SAT-11 node-5: usable OSD disks '/dev/nvme1n1 /dev/nvme2n1', expected '…'` | A planned OSD disk is not free: partitions or an old signature, rotational, or outside the size window. Check `lvd-results.json`. Wipe it only after you confirm the slot (⛔, `wipefs -a` through `oc debug`) |
| `reserved Disk 3 … state 'NotAvailable'` | Disk 3 has a signature or partitions (e.g. a v0.3 hosted-etcd layout, or a v0.4 OSD). Confirm the slot, then wipe it (⛔) — it must stay raw for the Appendix I fallback |
| `reserved Disk 3 resolves to an OSD device` / `WORKER_RESERVED_DISK_PATH is listed in WORKER_OSD_PATHS` | The params file mixes Disk 3 into the OSD set. Fix it (G-02) |
| `root LD /dev/sda is Available` | Discovery mis-reads the RAID-1 LD. STOP — compare with the G-02 report before ODF |
| `N discovery results (want 3) — storage label on a master?` | A master carries `cluster.ocs.openshift.io/openshift-storage` → remove it (D1-01), delete its `LocalVolumeDiscoveryResult` |
| `could not resolve the by-path names` | Wrong path in the params file (compare with the G-02 report), or `oc debug` failed. See `bypath-map.txt` |
| `discovery results for 2/3 workers` | The discovery pod is not running on that worker: `oc get pods -n openshift-local-storage -o wide`. Check the storage label (D1-01) and the namespace annotation (D1-02) |

* ⚠️ LSO sizes are binary: `1Ti` = 2⁴⁰ bytes. A "3.84 TB" NVMe is 3.49 TiB, so it falls inside the 1–4 Ti window. The window is only a G-02 sanity check now — the LocalVolume selects disks by path.

---

## 7.2. OD-02 — LocalVolume → localblock PVs (Disks 4+ by Path)
> Strategy §6.2B (Rev 8.2, DEC-19): one LSO `LocalVolume` lists `WORKER_OSD_PATHS` by path, so the reserved Disk 3 can never be claimed. A `LocalVolumeSet` (Rev 8.1) selects by type and size and would take Disk 3. A single `LocalVolume` for all three workers relies on the same by-paths on every worker, which G-02 proves (B-02). **No tolerations** (workers only). The script was renamed from `od-02-lvs.sh` to `od-02-localvolume.sh` in v0.5.

**Step:** OD-02 · **Type:** 🔧 cluster (LSO claims the disks as block PVs; it does not wipe them) · **Needs:** OD-01 · **Time:** 2–15 min · **Undo (before OD-03 only):** `oc delete localvolume local-nvme-osd -n openshift-local-storage`, delete the `localblock` PVs, then remove `/mnt/local-storage/localblock/*` on each worker

### A. Run ([od-02-localvolume.sh](./scripts/od-02-localvolume.sh))
```bash
bash ~/opp-hub/sop/od-02-localvolume.sh
```

### B. Reference Output (`~/opp-hub/manifests/OD-02/localvolume.yaml`)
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
    devicePaths:                         # WORKER_OSD_PATHS — Disks 4+, never Disk 3
    - /dev/disk/by-path/pci-0000:c1:00.0-nvme-4
    - /dev/disk/by-path/pci-0000:c1:00.0-nvme-5
    - /dev/disk/by-path/pci-0000:c1:00.0-nvme-6
```

### C. Pass Criteria
* `PASS 9/9 localblock PVs` (3 × `OSD_PER_NODE`)
* `PASS node-4: 3 PVs`, `PASS node-5: 3 PVs`, `PASS node-6: 3 PVs`
* `PASS no localblock PV outside Nodes 4-6 (master disks untouched)`
* `PASS no localblock PV on the reserved Disk 3 (…)`
* `PASS StorageClass localblock (WaitForFirstConsumer)`
* `==> PASS OD-02`. Evidence: `~/opp-hub/evidence/OD-02/pvs.txt`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `8 localblock PVs, want 9` + `node-6: 2 PVs (want 3)` | The disk manager on node-6 skipped a disk. Read its pod log (`oc get pods -n openshift-local-storage -o wide`). Most often the disk has an old signature (OD-01 should have caught it), or the by-path differs on that worker (B-02) |
| `a LocalVolumeSet exists in openshift-local-storage …` | A v0.4 (Rev 8.1) cluster. Before OD-03 only: delete the LocalVolumeSet and its PVs, then re-run. After OD-03 its OSD on Disk 3 must be drained first — Part R or a support-guided OSD replacement |
| `a localblock PV points at the reserved Disk 3` | Someone claimed Disk 3. Delete that PV before OD-03 |
| `localblock PVs outside Nodes 4-6: …@node-2` | A master has the storage label `cluster.ocs.openshift.io/openshift-storage`. Fix the label (D1-01), delete that PV, re-run. ⚠️ Check it is not one of the `MASTER_LVMS_PATHS` disks before OD-05 |
| `StorageClass localblock volumeBindingMode 'Immediate'` | Someone created `localblock` before LSO. Delete the StorageClass; LSO re-creates it |

---

## 7.3. OD-03 — StorageCluster (Ceph on Nodes 4–6, Public Network on Multus)
> Strategy §6.2C (D1: every Ceph daemon and NooBaa on the workers). `count` = `OSD_PER_NODE`. **No tolerations anywhere** in the StorageCluster and no `csi-plugin` entry: without a master toleration nothing from Ceph can land on Nodes 1–3. SOP addition: the storage-node `nodeAffinity` is repeated on `mds`, `rgw`, `csi-provisioner`, `noobaa-core` (a component key may replace `all` instead of merging with it — Appendix B). The checks after apply are **NEW**.

**Step:** OD-03 · **Type:** 🔧 cluster (Ceph takes the worker OSD disks proven by SAT-11) · **Needs:** OD-02 · **Time:** 20–60 min · **Undo:** ODF teardown in Part R (⛔ destroys all Ceph data)

```text
1. apply → StorageCluster phase Ready (≤ 60 min)
2. Ceph HEALTH_OK (≤ 20 min more) and CephCluster network provider multus
3. OSD pods Running = 3 × OSD_PER_NODE, OSD_PER_NODE per worker, every OSD on odf-public-net
4. mon / mgr / osd / mds / rgw / crashcollector / exporter / noobaa pods only on Nodes 4-6
   3 MONs on 3 distinct workers
   CSI controller pods → INFO only (placement audited in Part 8, PL-05 / SAT-08)
```

### A. Run ([od-03-storagecluster.sh](./scripts/od-03-storagecluster.sh))
```bash
bash ~/opp-hub/sop/od-03-storagecluster.sh
```

### B. Reference Output (`~/opp-hub/manifests/OD-03/storagecluster.yaml`, `OSD_PER_NODE=3`)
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
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
          - matchExpressions:
            - key: cluster.ocs.openshift.io/openshift-storage
              operator: Exists
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
        - labelSelector:
            matchExpressions:
            - key: app
              operator: In
              values: ["rook-ceph-mds"]
          topologyKey: kubernetes.io/hostname
    rgw:
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
          - matchExpressions:
            - key: cluster.ocs.openshift.io/openshift-storage
              operator: Exists
      podAntiAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
        - labelSelector:
            matchExpressions:
            - key: app
              operator: In
              values: ["rook-ceph-rgw"]
          topologyKey: kubernetes.io/hostname
    csi-provisioner:
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
          - matchExpressions:
            - key: cluster.ocs.openshift.io/openshift-storage
              operator: Exists
    noobaa-core:
      nodeAffinity:
        requiredDuringSchedulingIgnoredDuringExecution:
          nodeSelectorTerms:
          - matchExpressions:
            - key: cluster.ocs.openshift.io/openshift-storage
              operator: Exists
  storageDeviceSets:
  - name: ocs-deviceset
    count: 3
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

### C. Pass Criteria
* `PASS StorageCluster phase Ready`
* `PASS Ceph HEALTH_OK` and `PASS CephCluster network provider multus`
* `PASS 9/9 OSD pods Running`, then `PASS node-N: 3 OSDs` for each worker (numbers scale with `OSD_PER_NODE`)
* `PASS every OSD pod has an interface on openshift-storage/odf-public-net`
* `PASS mon/mgr/osd/mds/rgw/noobaa pods all on Nodes 4-6`
* `PASS 3 MONs on 3 distinct workers`
* `==> PASS OD-03`. Evidence: `~/opp-hub/evidence/OD-03/cephcluster.json`, `pods.json`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `StorageCluster phase 'Progressing' after 60 min` | `oc get storagecluster -n openshift-storage -o yaml` (conditions) and `oc get pods -n openshift-storage \| grep -v Running`. Usual causes: an OSD prepare job failed (old disk signature), Multus attach failed (pod event `failed to add network`), workers short of CPU or memory (`resourceProfile: balanced`) |
| `Ceph HEALTH_WARN after 20 min: …` | The line shows the Ceph checks. Clock skew → G-04 NTP. Slow ops or OSDs flapping → storage network MTU (re-run SN-05). For `ceph health detail`, enable the toolbox: `oc patch ocsinitialization ocsinit -n openshift-storage --type json -p '[{"op":"replace","path":"/spec/enableCephTools","value":true}]'` |
| `CephCluster network provider 'none'` | The `network` section was not applied. It cannot be changed after creation: Part R teardown, then redo OD-03 |
| `8 OSD pods Running (want 9)` + `node-5: 2 OSDs (want 3)` | Read the `rook-ceph-osd-prepare-…` pod log for that node. Check that OD-02 created `OSD_PER_NODE` PVs on that worker |
| `some OSD pods are not on odf-public-net` | NAD name or namespace mismatch with SN-03 (`openshift-storage/odf-public-net`) |
| `Ceph/NooBaa pods outside Nodes 4-6: rook-ceph-mds-…@node-2` | A master toleration reached that component. `oc get storagecluster,cephcluster -n openshift-storage -o yaml \| grep -n -A3 tolerations` must show nothing for the Ceph components. Also check that no master carries the `cluster.ocs.openshift.io/openshift-storage` label (D1-01) |
| `MONs '3 2' (want '3 3' …)` | Two MONs share a worker: one worker is not schedulable or lost its storage label. `oc get pods -n openshift-storage -l app=rook-ceph-mon -o wide` |

* ⚠️ `encryption.clusterWide: true` keeps the keys in-cluster (no KMS). The keys live in `openshift-storage`. They are part of the backup set in strategy §11.3 (SAT-23, Part 10).
* ⚠️ `network.provider` and the `public` selector cannot be changed after creation.
* ⚠️ Worker maintenance now takes one Ceph failure domain down (N−1). Set `noout` if the window is longer than 10 min (OI-05, Part 11).
* No `csi-plugin` placement is set: it would apply to both node plugins. The RBD-only master tolerations come from the Driver CR in OD-04.

---

## 7.4. OD-04 — RBD Node Plugin on All Nodes, CephFS on Workers (SAT-12) & PVC Smoke Tests
> Strategy §6.2D (Rev 8.2, DEC-17). The **RBD** node plugin runs on all six nodes: the masters mount RBD volumes for the single-replica infra databases. Its master tolerations go on the ODF CSI-operator Driver CR `openshift-storage.rbd.csi.ceph.com` (`drivers.csi.ceph.io`, `spec.nodePlugin.tolerations`; KCS 7144083, KCS 6408481 — OI-13 closed). The **CephFS** node plugin and every CSI controller stay on Nodes 4–6. The step adds tolerations only (no `nodePlugin` nodeAffinity), merges them into any list already in the Driver CR (a merge patch replaces lists), then holds `OD_SAT12_HOLD_SEC` (120 s) and re-checks as on-target proof (SAT-12). ⚠️ Never use the pre-4.19 `rook-ceph-operator-config` `CSI_PLUGIN_TOLERATIONS` patch shown in KCS 6110221: 4.22 ignores it. The master smoke test is an SOP addition. Default StorageClasses are enforced by OD-05.

**Step:** OD-04 · **Type:** 🔧 cluster (patches the RBD Driver CR; creates and deletes a temporary namespace) · **Needs:** OD-03 · **Time:** 5–15 min · **Undo:** restore the saved list (only before any master pod mounts an RBD volume): `oc patch drivers.csi.ceph.io openshift-storage.rbd.csi.ceph.com -n openshift-storage --type merge -p "$(jq -c '{spec:{nodePlugin:{tolerations:.spec.nodePlugin.tolerations}}}' ~/opp-hub/evidence/OD-04/driver-rbd-before.json)"`

```text
1. Driver CR openshift-storage.rbd.csi.ceph.com present?   no → FAIL (this ODF build does not use the CSI operator)
   RBD node plugin not 6/6 → merge patch nodePlugin.tolerations = existing ∪ (master, control-plane, infra)
   → wait → hold 120 s → tolerations still in the Driver CR?
2. SAT-12: RBD node-plugin DaemonSet 6/6 Ready, CephFS node-plugin DaemonSet 3/3 Ready
   on the masters: ONLY RBD node-plugin pods (no CephFS plugin, controller, Ceph or NooBaa pod)
3. StorageClass ocs-storagecluster-ceph-rbd exists; current defaults → INFO (OD-05 enforces them)
4. PVC smoke tests in namespace sat-odf: 1 Gi RBD PVC + pod on NODE4 (worker) and on NODE1 (master, infra tolerations)
   → write, read → namespace deleted
```

### B0. Reference Output — Driver Patch (`~/opp-hub/manifests/OD-04/driver-tolerations-patch.json`; at apply time the script adds any tolerations already in the Driver CR and applies `driver-tolerations-patch.merged.json`)
```json
{"spec":{"nodePlugin":{"tolerations":[
  {"key":"node-role.kubernetes.io/master","operator":"Exists","effect":"NoSchedule"},
  {"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"},
  {"key":"node-role.kubernetes.io/infra","operator":"Exists","effect":"NoSchedule"}]}}}
```

### A. Run ([od-04-csi-sc.sh](./scripts/od-04-csi-sc.sh))
```bash
bash ~/opp-hub/sop/od-04-csi-sc.sh
```

### B. Reference Output — Smoke Test (`~/opp-hub/manifests/OD-04/smoke-test.yaml`, worker half; the master half `pvc-master` / `probe-master` pins `node-1` and adds the three infra tolerations)
```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: sat-odf
  annotations:
    openshift.io/node-selector: ""
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: pvc-worker
  namespace: sat-odf
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: ocs-storagecluster-ceph-rbd
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: probe-worker
  namespace: sat-odf
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: node-4
  securityContext:
    runAsNonRoot: true
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: probe
    image: registry.access.redhat.com/ubi9/ubi-minimal:latest
    command: ["/bin/sh", "-c", "echo sop-od04-worker >/data/probe && sync && cat /data/probe"]
    securityContext:
      allowPrivilegeEscalation: false
      capabilities: {drop: ["ALL"]}
    volumeMounts:
    - {name: data, mountPath: /data}
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: pvc-worker
```

### C. Pass Criteria
* `PASS Driver openshift-storage.rbd.csi.ceph.com patched (nodePlugin.tolerations: master, control-plane, infra)` (first run) or `PASS RBD node plugin already 6/6`
* `PASS Driver openshift-storage.rbd.csi.ceph.com keeps the master tolerations after the hold`
* `PASS SAT-12 openshift-storage.rbd.csi.ceph.com-nodeplugin 6/6 Ready` and `PASS SAT-12 openshift-storage.cephfs.csi.ceph.com-nodeplugin 3/3 Ready`
* `PASS SAT-12 only the RBD node plugin runs on Nodes 1-3 (3 pod(s)); CephFS plugin, CSI controllers, Ceph and NooBaa on Nodes 4-6`
* `PASS StorageClass ocs-storagecluster-ceph-rbd exists`
* `PASS PVC smoke test on node-4: RBD volume bound, mounted, written, read` and the same for `node-1`
* `==> PASS OD-04`. Evidence: `~/opp-hub/evidence/OD-04/ds.txt`, `pods.json`, `storageclasses.json`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `Driver CR openshift-storage.rbd.csi.ceph.com not found …` | This ODF build does not run Ceph-CSI through the CSI operator. **Stop** — do not improvise with `rook-ceph-operator-config` or a StorageCluster `csi-plugin` placement (that would also put CephFS on the masters). KCS 7144083 assumes ODF 4.19+ with the CSI operator: check the ODF version (`oc get csv -n openshift-storage`) and open a support case |
| `Driver … lost the master tolerations …` | Not expected: the Driver CR is the source of truth (KCS 7144083, OI-13 closed). `oc get drivers.csi.ceph.io openshift-storage.rbd.csi.ceph.com -n openshift-storage --show-managed-fields -o yaml` shows who rewrote it (ODF upgrade, a GitOps app). Re-run OD-04; if it recurs, open a support case citing KCS 7144083 |
| `SAT-12 …rbd…-nodeplugin 3/6 Ready (want 6/6)` | The masters still repel the plugin: check `spec.nodePlugin.tolerations` in the Driver CR and that `openshift-storage` keeps `openshift.io/node-selector: ""` (D1-02, B-07) |
| `SAT-12 …cephfs…-nodeplugin 6/6 Ready (want 3/3)` | A master toleration reached the CephFS driver (its Driver CR, `rook-ceph-operator-config`, or a `csi-plugin` placement). Remove it — CephFS stays on the workers |
| `SAT-12 ODF pod(s) on the masters other than the RBD node plugin: …@node-1` | A controller, the CephFS plugin or a Ceph pod reached a master. `oc get drivers.csi.ceph.io -n openshift-storage -o yaml \| grep -n -A6 tolerations`; check the storage label on the masters (D1-01) — DEC-16 |
| `SAT-12 found 1 RBD/CephFS node-plugin DaemonSets (want 2)` | One driver is not deployed: `oc get drivers.csi.ceph.io -n openshift-storage`. Check that every CSV in `openshift-storage` is `Succeeded` (OP-03) |
| `StorageClass ocs-storagecluster-ceph-rbd not found` | The StorageCluster is not fully reconciled. Re-check OD-03 |
| `PVC smoke test on node-4 failed` / `… on node-1 failed` | Read `smoke-worker.txt` / `smoke-master.txt`. `MountDevice failed … timed out` → that node cannot reach the mons: shim route (SN-02, SAT-10; on a master = master bond1 gate). `ErrImagePull` → set `SAT_PVC_IMAGE` to a reachable copy of UBI minimal |

* ⚠️ The smoke test deletes namespace `sat-odf` at the start and at the end of each run. Keep nothing else in it.

---

## 7.5. OD-05 — LVMS on the Masters (lvms-infra) & Exactly One Default StorageClass (SAT-11)
> Strategy §6.3 (LVMCluster), §6.2E (one cluster default, one virt default), DEC-15, DEC-17, DEC-18. Master Disks 4+ (`MASTER_LVMS_PATHS`, measured in SAT-02) back the **replicated or log/metric** infra PVCs on Nodes 1–3: Prometheus, Alertmanager, LokiStack. They name `lvms-infra` explicitly; the device class is `default: false`. The **cluster default is `ocs-storagecluster-ceph-rbd`** (DEC-18): PVCs created without a class (Quay PG/Clair PG, ACS DBs, tenant PVCs on the workers) land on RBD and can follow their pod to another node. Only the listed paths are claimed — without `deviceSelector.paths` LVMS would take every free disk it sees. Strategy §7.4 creates the LVMCluster before the storage network; the SOP runs it after OD-04 so one step enforces both defaults (Appendix B). LVMS + ODF on one cluster needs the OI-02 confirmation from G-01. **OD-05 must pass before PL-04 (Quay)**: Quay's managed PVCs take the default at creation.

**Step:** OD-05 · **Type:** 🔧 cluster (creates the LVMCluster, annotates StorageClasses) · **Needs:** OD-04, OP-04 · **Time:** 5–20 min · **Undo:** `oc delete lvmcluster lvms-infra -n openshift-lvm-storage` (only before any infra PVC exists — ⛔ deletes the volume groups on the master disks); default flags: the INFO lines give the undo for each cleared StorageClass

```text
1. every MASTER_LVMS_PATHS entry is a measured /dev/disk/by-path path (no REPLACE) → else STOP
2. another LVMCluster exists → FAIL (LVMS supports one per cluster)
3. apply LVMCluster lvms-infra (deviceClass infra, default: false) → state Ready (≤ 15 min)
   deviceClass infra Ready on each master with all MASTER_LVMS_PATHS devices, on masters only
   vg-manager DaemonSet 3/3, pods on Nodes 1-3 only
   StorageClass lvms-infra: topolvm.io, WaitForFirstConsumer
4. defaults (strategy §6.2E, DEC-18):
   ocs-storagecluster-ceph-rbd missing → FAIL
   clear every other is-default-class=true → set ocs-storagecluster-ceph-rbd true
   ocs-storagecluster-ceph-rbd-virtualization present → only virt default; absent → INFO (VZ-01 re-checks)
5. smoke tests in namespace sat-lvms: PVC on lvms-infra + pod on NODE1 (master tolerations) → write, read;
   PVC with NO storageClassName → must get ocs-storagecluster-ceph-rbd → namespace deleted
```

### A. Run ([od-05-lvms.sh](./scripts/od-05-lvms.sh))
```bash
bash ~/opp-hub/sop/od-05-lvms.sh
```

### B. Reference Output (`~/opp-hub/manifests/OD-05/lvmcluster.yaml`, two master data disks)
```yaml
apiVersion: lvm.topolvm.io/v1alpha1
kind: LVMCluster
metadata:
  name: lvms-infra
  namespace: openshift-lvm-storage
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
      default: false          # DEC-18: RBD is the cluster default; lvms-infra is used only when named
      fstype: xfs
      nodeSelector:
        nodeSelectorTerms:
        - matchExpressions:
          - key: node-role.kubernetes.io/infra
            operator: Exists
      deviceSelector:
        paths:
        - /dev/disk/by-path/pci-0000:41:00.0-scsi-0:3:0:0
        - /dev/disk/by-path/pci-0000:41:00.0-scsi-0:4:0:0
      thinPoolConfig:
        name: thin-pool-1
        sizePercent: 90
        overprovisionRatio: 4
```

The by-path values above are examples. Use the values measured in SAT-02 (`MASTER_LVMS_PATHS`). The same paths must exist on all three masters (strategy §6.3; a per-node difference is a G-02 deviation).

### B2. Reference Output — Smoke Test (`~/opp-hub/manifests/OD-05/smoke-test.yaml`, excerpt)
```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: pvc-lvms
  namespace: sat-lvms        # namespace carries openshift.io/node-selector: ""
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: lvms-infra
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: pvc-default
  namespace: sat-lvms
spec:
  accessModes: ["ReadWriteOnce"]   # no storageClassName: proves the default (must be ODF RBD)
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: probe-master
  namespace: sat-lvms
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: node-1
  tolerations:
  - {key: node-role.kubernetes.io/master, operator: Exists, effect: NoSchedule}
  - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
  # container as in OD-04, message sop-od05, volume = pvc-lvms
```

### C. Pass Criteria
* `PASS LVMCluster lvms-infra state Ready`
* `PASS SAT-11 LVMS deviceClass infra Ready on node-N (2 device(s))` for each master
* `PASS LVMS deviceClass infra on masters only`
* `PASS vg-manager DaemonSet 3/3 Ready` and `PASS vg-manager pods on Nodes 1-3 only`
* `PASS StorageClass lvms-infra: provisioner topolvm.io, WaitForFirstConsumer`
* `PASS SAT-11 exactly one default StorageClass: ocs-storagecluster-ceph-rbd`
* `PASS SAT-11 exactly one virt default StorageClass: ocs-storagecluster-ceph-rbd-virtualization` **or** `INFO StorageClass ocs-storagecluster-ceph-rbd-virtualization not present yet …` (VZ-01 re-checks)
* `PASS smoke test on node-1: lvms-infra PVC bound, mounted, written, read`
* `PASS classless PVC was given the default ocs-storagecluster-ceph-rbd (DEC-18)`
* `==> PASS OD-05`. Evidence: `~/opp-hub/evidence/OD-05/lvmcluster.json`, `nodestatus.txt`, `storageclasses.json`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `STOP: MASTER_LVMS_PATHS entry '…' is not a measured /dev/disk/by-path path` | Fill `MASTER_LVMS_PATHS` from the SAT-02 output (G-02) |
| `another LVMCluster exists (…)` | LVMS supports one LVMCluster. Find who created it. Remove it only if it holds no PVCs |
| `LVMCluster lvms-infra not Ready after 15 min` | `oc describe lvmcluster lvms-infra -n openshift-lvm-storage` and the `vg-manager` pod logs. Usual cause: a listed disk still has a signature or partitions (SAT-11 should have caught it), or a path does not exist on one master |
| `SAT-11 LVMS deviceClass infra on node-2: status 'absent', 0 device(s)` | `vg-manager` is not running on that master (tolerations) or the node lacks `node-role.kubernetes.io/infra` (D1-01) |
| `LVMS deviceClass infra also on: node-4` | A worker carries the `infra` role label. Remove it (D1-01). LVMS must not touch worker disks — they are ODF OSDs or the reserved Disk 3 |
| `StorageClass ocs-storagecluster-ceph-rbd not found` | OD-03/OD-04 not complete |
| `SAT-11 default StorageClass(es): 'lvms-infra ocs-storagecluster-ceph-rbd'` | LVMS re-set its default (device class `default: true` from a v0.4 LVMCluster?) or an operator did. Check `oc get lvmcluster lvms-infra -o yaml`, re-run OD-05. If it comes back, find the owner (`managedFields`) |
| `classless PVC got class 'lvms-infra' (want ocs-storagecluster-ceph-rbd …)` | The default was not effective when the PVC was created. Re-run OD-05 — and do **not** start PL-04 until it passes |
| `smoke test on node-1 failed` | Read `smoke.txt`. `Pending` → `sat-lvms` lost `openshift.io/node-selector: ""` or the topolvm node pod is not on node-1 |

* ⚠️ LVMS volumes are node-local. A PVC on `lvms-infra` stays on the master where it was first bound: the pod cannot move to another master. Only replicated or rebuildable consumers use it (Prometheus, Alertmanager, LokiStack). The single-replica databases are on RBD (DEC-17), which narrows RISK-07.
* ⚠️ A v0.4 cluster had `lvms-infra` as the default and Quay PG on LVMS. Moving those PVCs to RBD is a data migration (backup/restore) — not scripted (Appendix B, B-33).
* ⚠️ If OI-02 (LVMS + ODF on one cluster) is DENIED, G-01 already stopped the build. The RISK-10 fallback (LSO `LocalVolume` on the master disks) is not scripted.
* ⚠️ Clearing a foreign default StorageClass changes the cluster default. The INFO line names each one and gives the undo.

---

# Part 8 — Platform Services Placement
**Status:** Written — updated to Rev 8.2 (fake-`oc` tests not re-run; PL-06…PL-10 are new and never run); not yet run on a cluster

> Strategy §8.1–8.3, §8.6–8.10 and §10.1. MultiClusterHub, the HyperShift add-on (§8.4) and HyperConverged (§8.5) move to Part 9, where they are used. **Hybrid master storage (DEC-17):** metrics and logs on `lvms-infra` (master Disks 4+, named explicitly); the single-replica databases (Quay PG/Clair PG, ACS Central DB, Scanner V4 DB) on ODF RBD, the cluster default (DEC-18). Gap fills: H1 (`control-plane` toleration), H4 (ingress VIP check), M9 (external Watchdog), M10 (note), M13 (DEC-12), M15 (Quay placement check), S6 (PSI series check), GAP-11 (SAT-08 placement audit script).

## 8.0. What Runs Where After This Part

| Service | Pods on | Storage | Step |
| :--- | :--- | :--- | :--- |
| Routers (`default` IngressController, 3 replicas) + ingress VIP | Nodes 1–3 | — | PL-01 |
| Prometheus, Alertmanager, Thanos Querier, other monitoring deployments | Nodes 1–3 (node-exporter: all 6) | `lvms-infra`: 2 × 100 Gi + 2 × 20 Gi | PL-02 |
| `hub-early-warning-rules` (5 alerts, strategy §10.1) + optional external Watchdog | — | — | PL-03 |
| Quay, Clair, Postgres, Redis, mirror workers | Nodes 1–3 (namespace annotation, D1-02) | Quay PG + Clair PG on **ODF RBD** (default); blobs on a NooBaa bucket | PL-04 |
| ACS Central, Central DB, Scanner, Scanner V4 | Nodes 1–3 | Central DB 100 Gi + Scanner V4 DB on **ODF RBD** | PL-06 |
| LokiStack (all components) + collector (all 6) | Nodes 1–3 (collector DaemonSet: all 6) | all LokiStack PVCs on `lvms-infra`; chunks on a NooBaa bucket | PL-07 |
| GitOps default Argo CD instance | Nodes 1–3 | — | PL-08 |
| Pipelines controllers (TaskRun pods: Nodes 4–6) | Nodes 1–3 | — | PL-09 |
| NHC + SNR controllers; SNR agents (all 6); NodeHealthChecks `nhc-masters`, `nhc-workers` | Nodes 1–3 (agents: all 6) | — | PL-10 ⛔ |
| SAT-08 audit, infra half + `openshift-storage` (all ODF on workers, RBD node plugin everywhere) + §6.5 RBD allowlist | — | — | PL-05 (last) |

```text
PL-01 IngressController → routers 3/3 on masters → ingress VIP on a master → console 200
PL-02 cluster-monitoring-config → Prometheus / Alertmanager on lvms-infra PVCs → replicas on 2 distinct masters
PL-03 AlertingRule → §10.1 check (5 rules, literal $1) → PSI cpu + io series 3/3 (S6) → Watchdog webhook (M9, optional)
PL-04 default SC = RBD? → Quay config bundle → QuayRegistry → Available → /health/instance 200 → PVCs on RBD → pods on masters (M15)
PL-06 Central (server dry-run) → Deployed → DB PVCs on RBD → pods on masters
PL-07 OBC → S3 Secret → LokiStack (lvms-infra) → collector SA + CRBs → ClusterLogForwarder → collector 6/6
PL-08 GitopsService runOnInfra + tolerations → Argo CD on masters
PL-09 TektonConfig placement → controllers on masters; user namespaces default to workers
PL-10 SNR agents 6/6 + template + watchdog → ⛔ approve → NodeHealthChecks → Enabled
PL-05 SAT-08 audit + §6.5 RBD allowlist (runs LAST; re-run after Part 9)
```
* **Order (SOP choice, Appendix B):** strategy §7.4 installs NHC/SNR before Quay; the SOP runs PL-10 after the other platform services so automated remediation is armed only once the masters carry their final load. There is no hard dependency either way. PL-05 runs last so its audit covers every new service.

* ⚠️ **H4 is a decision, not a fix.** The strategy (§8.1) puts the routers on the masters. Hosted-cluster application traffic (passthrough routes `*.apps.<guest>.apps.<hub>`) then crosses the masters' `bond0`, which also carries etcd raft. **Owner decision 2026-12-15: option A** — keep the strategy placement (routers on the masters, accepted risk); PL-01 proves the VIP follows the routers. Option B (a second, sharded IngressController on Nodes 4–6 for guest routes) is not adopted. See [DEC-12](./design-decisions.md#dec-12--wildcard-routes-on-the-hub-ingress).

---

## 8.1. PL-01 — IngressController on Nodes 1–3
> Strategy §8.1. Changes: the patch is a rendered file; `control-plane` toleration added (H1). VIP and reachability checks are **NEW** (H4). `WildcardsAllowed`: see [DEC-12](./design-decisions.md#dec-12--wildcard-routes-on-the-hub-ingress) (M13).

**Step:** PL-01 · **Type:** 🔧 cluster (routers move; `*.apps` blips while the VIP follows them) · **Needs:** OD-05 · **Time:** 5–10 min · **Undo:** `oc patch ingresscontroller.operator.openshift.io default -n openshift-ingress-operator --type json -p '[{"op":"remove","path":"/spec/nodePlacement"}]'`

```text
1. patch → spec check (replicas 3, WildcardsAllowed, infra nodeSelector, master + control-plane tolerations)
2. router-default rollout → 3 Ready pods on 3 distinct masters
3. ingress VIP: exactly one holder, a master (checked with oc debug on all 6 nodes, up to 3 min)
4. https://console-openshift-console.apps.<cluster>.<domain> → 200, through the VIP and through DNS
5. ClusterOperator ingress Available=True Degraded=False
```

### A. Run ([pl-01-ingress.sh](./scripts/pl-01-ingress.sh))
```bash
bash ~/opp-hub/sop/pl-01-ingress.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-01/ingresscontroller-patch.yaml`)
```yaml
spec:
  replicas: 3
  routeAdmission:
    wildcardPolicy: WildcardsAllowed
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
    - key: node-role.kubernetes.io/infra
      operator: Exists
      effect: NoSchedule
```

### C. Pass Criteria
* `PASS spec: replicas 3, WildcardsAllowed, infra nodeSelector, master + control-plane tolerations`
* `PASS 3 routers on 3 distinct masters: node-1 node-2 node-3`
* `PASS ingress VIP 10.10.10.11 held by master node-N`
* `PASS https://console-… via 10.10.10.11 → 200` and `… via DNS → 200`
* `==> PASS PL-01`. Evidence: `~/opp-hub/evidence/PL-01/ingresscontroller.json`, `vip-holder.txt`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `routers: 2 distinct node(s) [node-1 node-1 node-2]` | Two routers on one master: a master is unschedulable or full. `oc get pods -n openshift-ingress -o wide`, `oc describe pod` on the Pending one |
| `ingress VIP … held by 'node-4'` | keepalived did not move the VIP. `oc logs -n openshift-kni-infra keepalived-node-4 -c keepalived`. The VIP moves only to a node whose router answers its health check |
| `ingress VIP … held by 'node-1 node-2'` | Split brain: VRRP between masters is blocked. Check multicast/VRRP on the `bond0` VLAN (network team) |
| `via 10.10.10.11 → 503` | Routers are up but the console is not: `oc get co console` |
| `via DNS → …` but the VIP check passes | `*.apps` DNS does not point to `INGRESS_VIP`. Re-run G-03 |
| `IngressController spec '3 WildcardsAllowed true false'` | The patch did not land: see `patch.txt` |

---

## 8.2. PL-02 — Platform Monitoring on Nodes 1–3 with LVMS Storage
> Strategy §8.3, §6.3, DEC-17. Prometheus and Alertmanager PVCs name `lvms-infra` explicitly (it is not the default any more; set `MON_SC` only to override). Changes: `control-plane` toleration on every component (H1); label `opp-hub.sop/step: PL-02` so a re-run never overwrites someone else's ConfigMap. Checks are **NEW**, including the distinct-master check: each local PV pins its replica to one master, so the 2 replicas — not the volume — give availability.

**Step:** PL-02 · **Type:** 🔧 cluster (Prometheus and Alertmanager restart onto new PVCs; metrics collected before this step are lost) · **Needs:** PL-01 · **Time:** 5–15 min · **Undo:** `oc delete cm cluster-monitoring-config -n openshift-monitoring` (the PVCs stay; delete them by hand)

### A. Run ([pl-02-monitoring.sh](./scripts/pl-02-monitoring.sh))
```bash
bash ~/opp-hub/sop/pl-02-monitoring.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-02/cluster-monitoring-config.yaml`, excerpt; `thanosQuerier`, `prometheusOperator`, `prometheusOperatorAdmissionWebhook`, `kubeStateMetrics`, `openshiftStateMetrics`, `telemeterClient`, `metricsServer`, `monitoringPlugin` follow with the same `nodeSelector` and `tolerations`)
```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: cluster-monitoring-config
  namespace: openshift-monitoring
  labels:
    opp-hub.sop/step: PL-02
data:
  config.yaml: |
    prometheusK8s:
      retention: 15d
      retentionSize: 80Gi
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/infra
        operator: Exists
        effect: NoSchedule
      volumeClaimTemplate:
        spec:
          storageClassName: lvms-infra
          resources:
            requests:
              storage: 100Gi
    alertmanagerMain:
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/infra
        operator: Exists
        effect: NoSchedule
      volumeClaimTemplate:
        spec:
          storageClassName: lvms-infra
          resources:
            requests:
              storage: 20Gi
```

### C. Pass Criteria
* `PASS prometheus-k8s 2/2 Ready` and `PASS alertmanager-main 2/2 Ready`
* 4 lines of `PASS PVC …: Bound lvms-infra …`
* `PASS prometheus-k8s replicas on 2 distinct masters (local PVs)` and the same for `alertmanager-main`
* `PASS all openshift-monitoring pods (except node-exporter DaemonSet) on Nodes 1-3`
* `PASS ClusterOperator monitoring Available=True Degraded=False`
* `==> PASS PL-02`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `cluster-monitoring-config exists and was not written by this SOP` | Someone configured monitoring already. Open the saved `…before.json`, copy its extra settings into the rendered file, add the label, `oc apply -f` it, re-run. Or delete it if it is not needed |
| `PVC …: 'Pending …'` | LVMS provisioning: `oc describe pvc -n openshift-monitoring <name>`. `WaitForFirstConsumer` binds only when the pod is scheduled. Re-check OD-05 (LVMCluster Ready, thin-pool space) |
| `prometheus-k8s 1/2 Ready` | `oc describe pod` on the missing replica. A local PV pins it to one master: if that master is down or full, the pod waits for it |
| `prometheus-k8s replicas on 1 distinct node(s) (want 2 …)` | Both replicas and their local volumes landed on one master. Delete one replica pod **and its PVC** while the other master has room; the StatefulSet recreates it elsewhere (anti-affinity is soft) |
| `openshift-monitoring pods off the masters: thanos-querier-…@node-5` | That component is missing from the ConfigMap, or its key is misspelled. Fix the render input and re-run |
| `ClusterOperator monitoring '… Degraded=True'` | `oc get co monitoring -o yaml` → condition message. A bad key in `config.yaml` shows up here |

* ⚠️ Prometheus keeps 15 days or 80 Gi on a 100 Gi volume. SAT-HOLD (24 h soak), SAT-18 and SAT-24 (Part 10) read from it.
* ⚠️ Local volumes do not follow a pod: replacing a master disk or node loses that replica's history. The other replica keeps serving.

---

## 8.3. PL-03 — Early-Warning Alerts (Strategy §10.1), PSI Data (S6) & External Watchdog (M9)
> Strategy §10.1: 5 early-warning rules — 2 hub etcd, 1 hosted etcd, 1 master CPU pressure, 1 master I/O pressure (`MasterIOPressureHigh`, Rev 8.2: RBD mounts on the masters, RISK-11). The rule check runs here, before the 24 h soak, so the soak runs with the alerts active (SAT-19 is not used in Model 1; this is the §10.1 check). PSI series check (S6). The Watchdog receiver is **NEW** (M9) and optional.

**Step:** PL-03 · **Type:** 🔧 cluster (adds an AlertingRule; with `WATCHDOG_WEBHOOK_URL`, replaces the **stock** Alertmanager config) · **Needs:** PL-02 · **Time:** 2–10 min · **Undo:** `oc delete alertingrule hub-early-warning-rules -n openshift-monitoring`; Alertmanager: the `undo:` command in the PASS line

```text
1. AlertingRule → generated PrometheusRule keeps the literal "$1" → 5 rules health=ok in Prometheus (≤ 5 min)
   HostedEtcdFsyncLatencyHigh has no series until a hosted cluster exists (Part 9) → INFO
2. S6: PSI cpu-waiting AND io-stalled queries return one series per master (psi=1 from D0-04, node-exporter pressure collector)
3. M9 (only if WATCHDOG_WEBHOOK_URL is set):
   stock config → replace it (backup in evidence) │ customised config → FAIL, merge by hand
   → config reloaded → Watchdog delivered to the webhook, 0 failures (≤ 7 min)
```

### A. Run ([pl-03-alerting.sh](./scripts/pl-03-alerting.sh))
```bash
bash ~/opp-hub/sop/pl-03-alerting.sh
```
With the external dead-man's switch (set it in the params file, or for one run):
```bash
WATCHDOG_WEBHOOK_URL='https://<your-heartbeat-service>/<token>' bash ~/opp-hub/sop/pl-03-alerting.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-03/alertingrule.yaml`)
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
        summary: "Hub etcd WAL fsync p99 exceeded 10ms threshold on {{ $labels.instance }}"
        description: "High disk write latency detected on dedicated master etcd NVMe drive. Review controller queue depth."
    - alert: EtcdBackendCommitLatencyHighEarlyWarning
      expr: |
        histogram_quantile(0.99, sum by (instance, le) (
          rate(etcd_disk_backend_commit_duration_seconds_bucket{job="etcd", namespace="openshift-etcd"}[5m])
        )) > 0.025
      for: 10m
      labels:
        severity: warning
      annotations:
        summary: "Hub etcd backend commit p99 exceeded 25ms threshold on {{ $labels.instance }}"
        description: "Hub etcd database commit latency is elevated. Check database size or competing I/O."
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
        summary: "Master node CPU PSI stall exceeds 20% waiting threshold on {{ $labels.instance }}"
        description: "Processes on master node experiencing CPU starvation. Check secondary infra workloads against 40% headroom."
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

### B2. Reference Output — Watchdog (`~/opp-hub/manifests/PL-03/alertmanager.yaml`, mode 0600, only with `WATCHDOG_WEBHOOK_URL`; excerpt)
```yaml
receivers:
- name: Default
- name: Watchdog
- name: Critical
- name: "null"
- name: external-watchdog
  webhook_configs:
  - url: "https://<your-heartbeat-service>/<token>"
    send_resolved: false
route:
  group_by: [namespace]
  group_interval: 5m
  group_wait: 30s
  receiver: Default
  repeat_interval: 12h
  routes:
  - matchers: ["alertname = Watchdog"]
    receiver: external-watchdog
    repeat_interval: 5m
  - matchers: ["alertname = InfoInhibitor"]
    receiver: "null"
  - matchers: ["severity = critical"]
    receiver: Critical
```

### C. Pass Criteria
* `PASS generated PrometheusRule 'hub-early-warning-rules' keeps the literal $1`
* `PASS §10.1: exactly 5 early-warning rules loaded with health ok`
* `INFO HostedEtcdFsyncLatencyHigh has no series until a hosted cluster exists (Part 9) …`
* `PASS PSI node_pressure_cpu_waiting_seconds_total series present for 3/3 masters` and the same for `node_pressure_io_stalled_seconds_total`
* Watchdog set: `PASS Alertmanager reloaded the config` and `PASS M9: Watchdog delivered to the external webhook (sent=N, failed=0)`. Not set: `INFO M9 not configured …` — write the accepted risk in the run record
* `==> PASS PL-03`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `generated PrometheusRule missing or $1 was expanded` | The `$1` in `label_replace` was eaten by a shell. Apply the rendered file only with `oc apply -f`, never through an unquoted heredoc |
| `§10.1: 4/5 early-warning rules loaded with health ok` | `oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus -- curl -s localhost:9090/api/v1/rules` → the rule's `lastError` |
| `PSI … series for 0/3 masters — … can never fire` | `psi=1` missing (D0-09 checks it) or node-exporter has no pressure collector on 4.22. Without it `MasterCPUPressureHigh` / `MasterIOPressureHigh` never fire: record it (S6) |
| `Alertmanager config is customised` | Copy the `external-watchdog` receiver and the Watchdog route from the rendered file into the live config by hand |
| `M9: webhook sent=0 failed=3` | URL wrong, or the masters have no egress to it. `oc logs -n openshift-monitoring alertmanager-main-0 -c alertmanager \| grep -i webhook` |

* ⚠️ The external service must alert when the heartbeats **stop** (every 5 min). Configuring that side is out of scope (✋ operations team).
* ⚠️ `HostedEtcdFsyncLatencyHigh` only fires if platform Prometheus scrapes the hosted etcd pods in `clusters-*` namespaces (OI-04). VZ-06 / SAT-24 confirm that series exist.

---

## 8.4. PL-04 — Red Hat Quay
> Strategy §8.2, DEC-17/18. Changes: the `quay-config-bundle` secret is created (the strategy names it but never creates it; Appendix B) and never overwritten. The managed Quay PG / Clair PG PVCs take the **cluster default at creation**, so the step refuses to create the QuayRegistry unless the default is exactly `ocs-storagecluster-ceph-rbd` (OD-05). The object bucket stays a NooBaa OBC served from the workers. Checks are **NEW**; placement check closes M15.

**Step:** PL-04 · **Type:** 🔧 cluster (PVCs on ODF RBD, a NooBaa bucket) · **Needs:** PL-03 · **Time:** 10–30 min · **Undo:** `oc delete quayregistry quay-enterprise -n quay-enterprise` (⛔ deletes the registry data with its PVCs and bucket)

### A. Run ([pl-04-quay.sh](./scripts/pl-04-quay.sh))
```bash
bash ~/opp-hub/sop/pl-04-quay.sh
```

### B. Reference Output — Config Bundle (`~/opp-hub/manifests/PL-04/10-config-bundle.yaml`)
```yaml
apiVersion: v1
kind: Secret
metadata:
  name: quay-config-bundle
  namespace: quay-enterprise
type: Opaque
stringData:
  config.yaml: |
    FEATURE_USER_INITIALIZE: true
    SUPER_USERS:
    - quayadmin
```

### B2. Reference Output — QuayRegistry (`~/opp-hub/manifests/PL-04/20-quayregistry.yaml`)
```yaml
apiVersion: quay.redhat.com/v1
kind: QuayRegistry
metadata:
  name: quay-enterprise
  namespace: quay-enterprise
spec:
  configBundleSecret: quay-config-bundle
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
```

### C. Pass Criteria
* `PASS secret quay-config-bundle created` (first run) or `INFO … exists — kept as is`
* `PASS cluster default StorageClass is ocs-storagecluster-ceph-rbd (Quay databases land on RBD)`
* `PASS QuayRegistry Available`
* `PASS https://quay-enterprise-quay-quay-enterprise.apps.<cluster>.<domain>/health/instance → 200`
* `PASS N Quay PVCs Bound`, `PASS every Quay PVC is on ocs-storagecluster-ceph-rbd (DEC-17)` and `PASS object bucket claim(s): …=Bound`
* `PASS M15: all quay-enterprise pods on Nodes 1-3`
* `==> PASS PL-04`. Then ✋ create the first user (`QUAY_SUPERUSER`, default `quayadmin`) in the Quay UI

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `cluster default StorageClass is '…' (want ocs-storagecluster-ceph-rbd only)` | Re-run OD-05, then PL-04. Nothing was created yet |
| `Quay PVC(s) not on RBD: …` | The QuayRegistry was created while another class was the default (v0.4 cluster or a skipped OD-05). Moving the databases is a backup/restore — not scripted; record in App B |
| `QuayRegistry not Available after 30 min: …` | The line lists the components that are not ready. `oc get pods -n quay-enterprise`; a Pending Postgres or Clair pod usually means a PVC problem |
| `object bucket claim(s): '…=Pending'` | NooBaa is not healthy: `oc get noobaa -n openshift-storage`, `oc get backingstore -n openshift-storage` |
| `health check … → 503` | Quay pods are still starting or crash-looping: `oc logs -n quay-enterprise deploy/quay-enterprise-quay-app` |
| `M15: quay-enterprise pods off the masters: clair-app-…@node-4` | The namespace lost its annotations. Re-run D1-02, then delete the misplaced pod |
| `Quay PVCs not all Bound: …` | RBD provisioning: `oc describe pvc -n quay-enterprise <name>`; Ceph health (OD-03) and the RBD node plugin on the master (OD-04) |

* ⚠️ M10: the mirror workers pull from the internet. Do not point Quay at itself as an upstream: that loops on cold start.
* ⚠️ RISK-07 (narrowed, Rev 8.2): Quay PostgreSQL is still a single replica, but its volume is on RBD (3 copies on the workers). A master loss means a reschedule to another master (minutes, SAT-26), not a restore. The §11.3 backup set (SAT-23) still covers logical corruption.

---

## 8.5. PL-06 — Red Hat Advanced Cluster Security (Central on Nodes 1–3)
> Strategy §8.6, DEC-17, DEC-22. Central and its databases run on the masters; Central DB (`ACS_CENTRAL_DB_SIZE`, default 100 Gi) and Scanner V4 DB are single replicas on RBD. The Central CR is checked against the installed CRD by a server dry-run (OI-14). SOP addition: the classic StackRox Scanner (`scanner.analyzer`, `scanner.db`) gets the same placement — the strategy CR omits it and `stackrox` has no namespace placement (Appendix B). **SecuredCluster** (Sensor, Admission Control, Collector) needs an init bundle from Central: ✋ follow-up, not scripted.

**Step:** PL-06 · **Type:** 🔧 cluster (creates the Central CR and two RBD PVCs) · **Needs:** OD-05, OP-04 (run after PL-04) · **Time:** 10–20 min · **Undo:** `oc delete central stackrox-central-services -n stackrox` (⛔ the PVCs and the ACS data stay until deleted by hand)

```text
1. render Central → oc apply --dry-run=server (OI-14 field check) → apply
2. Central condition Deployed → every Deployment rolled out
3. PVCs central-db and scanner-v4-db Bound on ocs-storagecluster-ceph-rbd
4. every stackrox pod on Nodes 1-3
```

### A. Run ([pl-06-acs.sh](./scripts/pl-06-acs.sh))
```bash
bash ~/opp-hub/sop/pl-06-acs.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-06/central.yaml`, excerpt — every component carries the same `nodeSelector` + three tolerations)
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
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/infra
      operator: Exists
      effect: NoSchedule
    db:
      persistence:
        persistentVolumeClaim:
          claimName: central-db
          storageClassName: ocs-storagecluster-ceph-rbd
          size: 100Gi                       # ACS_CENTRAL_DB_SIZE
  scanner:                                  # SOP addition (classic scanner placement)
    analyzer: {}                            # nodeSelector + tolerations as above
    db: {}                                  # nodeSelector + tolerations as above
  scannerV4:
    db:
      persistence:
        persistentVolumeClaim:
          claimName: scanner-v4-db
          storageClassName: ocs-storagecluster-ceph-rbd
    indexer: {}                             # nodeSelector + tolerations as above
    matcher: {}                             # nodeSelector + tolerations as above
```

### C. Pass Criteria
* `PASS Central CR accepted by the API (server dry-run, OI-14)`
* `PASS Central stackrox-central-services applied` and `PASS Central stackrox-central-services Deployed`
* `PASS <deployment> rolled out` for each Deployment in `stackrox`
* `PASS PVC central-db Bound on ocs-storagecluster-ceph-rbd` and the same for `scanner-v4-db`
* `PASS all stackrox pods on Nodes 1-3`
* `==> PASS PL-06`. Then ✋ generate an init bundle in Central and create the SecuredCluster (its Collector DaemonSet needs master tolerations)

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `Central CR rejected by the server dry-run …` | A field name differs in this ACS version (OI-14). Read the error, fix the render in `pl-06-acs.sh`, record in App B |
| `Central … not Deployed after …` | `oc get central -n stackrox -o yaml` (conditions); `oc get pods -n stackrox` |
| `PVC central-db … (want ocs-storagecluster-ceph-rbd)` | The CR's `storageClassName` was dropped (field name, OI-14) and the PVC took another class. Delete the Central and its PVC before data exists, fix, re-run |
| `stackrox pods off the masters: …` | A component without placement in the CR (new ACS component?). Add it to the render, record in App B |

---

## 8.6. PL-07 — OpenShift Logging: LokiStack & ClusterLogForwarder
> Strategy §8.7, DEC-17, DEC-22. LokiStack only (no Elasticsearch). All LokiStack components run on the masters; **all** LokiStack PVCs use `lvms-infra` (the LokiStack CR has one `storageClassName`, so the compactor cannot go to RBD — E3). Chunks go to a NooBaa S3 bucket. The collector DaemonSet runs on all six nodes and forwards `infrastructure` + `audit` logs. SOP additions (Appendix B): `storage.tls` uses the namespace service-CA ConfigMap so Loki trusts the NooBaa endpoint; the collector ServiceAccount + three ClusterRoleBindings (Logging 6 requires them).

**Step:** PL-07 · **Type:** 🔧 cluster (OBC, Secret, LokiStack, ServiceAccount, ClusterLogForwarder) · **Needs:** OD-05, OP-04, PL-02 · **Time:** 10–20 min · **Undo:** `oc delete clusterlogforwarder collector -n openshift-logging; oc delete lokistack logging-loki -n openshift-logging` (then the OBC — ⛔ deletes the log chunks)

```text
1. OBC loki-bucket (openshift-storage.noobaa.io) → Bound → Secret logging-loki-s3 (bucket, https endpoint, keys)
2. LokiStack logging-loki (LOKI_SIZE, schema v13 from LOKI_SCHEMA_EFFECTIVE_DATE, lvms-infra) → Ready
   every LokiStack PVC Bound on lvms-infra
3. SA logcollector + CRBs collect-infrastructure-logs / collect-audit-logs / logging-collector-logs-writer
   → ClusterLogForwarder collector (tolerations: master, control-plane, infra) → collector DaemonSet 6/6
4. every non-DaemonSet openshift-logging pod on Nodes 1-3
```

### A. Run ([pl-07-logging.sh](./scripts/pl-07-logging.sh))
```bash
bash ~/opp-hub/sop/pl-07-logging.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-07/30-lokistack.yaml`, excerpt — all eight `template` components carry the infra `nodeSelector` + three tolerations)
```yaml
apiVersion: loki.grafana.com/v1
kind: LokiStack
metadata:
  name: logging-loki
  namespace: openshift-logging
spec:
  size: 1x.small                    # LOKI_SIZE
  storage:
    schemas:
    - version: v13
      effectiveDate: "2026-01-01"   # LOKI_SCHEMA_EFFECTIVE_DATE
    secret:
      name: logging-loki-s3
      type: s3
    tls:                            # SOP addition: trust the NooBaa S3 endpoint
      caName: openshift-service-ca.crt
      caKey: service-ca.crt
  storageClassName: lvms-infra
  tenants:
    mode: openshift-logging
  template:
    compactor:
      nodeSelector:
        node-role.kubernetes.io/infra: ""
      tolerations:
      - key: node-role.kubernetes.io/master
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/control-plane
        operator: Exists
        effect: NoSchedule
      - key: node-role.kubernetes.io/infra
        operator: Exists
        effect: NoSchedule
    # distributor, gateway, indexGateway, ingester, querier, queryFrontend, ruler: same placement
```

### B2. Reference Output — Forwarder (`~/opp-hub/manifests/PL-07/40-forwarder.yaml`, excerpt; the file also has the ServiceAccount and three ClusterRoleBindings)
```yaml
apiVersion: observability.openshift.io/v1
kind: ClusterLogForwarder
metadata:
  name: collector
  namespace: openshift-logging
spec:
  serviceAccount:
    name: logcollector
  collector:
    tolerations:
    - key: node-role.kubernetes.io/master
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/control-plane
      operator: Exists
      effect: NoSchedule
    - key: node-role.kubernetes.io/infra
      operator: Exists
      effect: NoSchedule
  outputs:
  - name: default-lokistack
    type: lokiStack
    lokiStack:
      target:
        name: logging-loki
        namespace: openshift-logging
      authentication:
        token:
          from: serviceAccount
    tls:
      ca:
        configMapName: openshift-service-ca.crt
        key: service-ca.crt
  pipelines:
  - name: default-logstore
    inputRefs: [infrastructure, audit]
    outputRefs: [default-lokistack]
```

### C. Pass Criteria
* `PASS OBC loki-bucket Bound` and `PASS Secret logging-loki-s3 created from OBC loki-bucket (endpoint https://…)`
* `PASS LokiStack logging-loki applied` and `PASS LokiStack logging-loki Ready`
* `PASS N LokiStack PVC(s) Bound on lvms-infra`
* `PASS ServiceAccount, ClusterRoleBindings, ClusterLogForwarder applied`
* `PASS collector DaemonSet 6/6 Ready (masters included)`
* `PASS all non-DaemonSet openshift-logging pods on Nodes 1-3`
* `==> PASS PL-07`. Then read the master worst case (hardware-spec §4.4): LokiStack PVC sizes on `lvms-infra`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `OBC loki-bucket not Bound` | NooBaa health: `oc get noobaa,backingstore -n openshift-storage` |
| `LokiStack logging-loki not Ready …` | `oc get lokistack logging-loki -n openshift-logging -o yaml` (conditions). `storage secret` errors → the Secret keys or the S3 endpoint; TLS errors → the `openshift-service-ca.crt` ConfigMap |
| `LokiStack PVC … not on lvms-infra` / Pending | thin-pool space (OD-05) or the pod is not on a master (template placement) |
| `LokiStack … invalid: Cannot retroactively add schema` / `Cannot remove schema` | A LokiStack already exists with another schema date: `LOKI_SCHEMA_EFFECTIVE_DATE` changed after the first PL-07, or the LokiStack was created outside the SOP. Set the parameter back to the date in `oc get lokistack logging-loki -n openshift-logging -o jsonpath='{.spec.storage.schemas}'`. Never edit the schemas of a LokiStack that holds data (R9) |
| `collector DaemonSet 3/6 Ready` | The collector misses master tolerations: check `spec.collector.tolerations` in the forwarder |
| `apply … ClusterLogForwarder` rejected | Field names differ in this Logging version (OI-14). Read the error, fix the render, record in App B |

---

## 8.7. PL-08 — OpenShift GitOps (Default Argo CD on Nodes 1–3)
> Strategy §8.8, DEC-22. The `GitopsService cluster` gets `runOnInfra: true`, the infra `nodeSelector` and the three tolerations. Rev 8.2 (R13): `runOnInfra` alone leaves the `gitops-plugin` Deployment (namespace `openshift-gitops-operator`) without the infra selector, so it could run on Nodes 4–6; `spec.nodeSelector` reaches it (tested on CRC, GitOps 1.23). The default instance manages **cluster configuration only** (OI-07: tenant application delivery on the masters would break the master exemption).
> Rev 8.2 (R12): the script also enables the `gitops-plugin` console plugin. OLM never enables console plugins on a CLI install (only the OperatorHub UI asks), so without this step the console has no GitOps menu. The script appends the plugin to `consoles.operator.openshift.io/cluster` `spec.plugins` with a JSON patch; a merge patch would replace the list.

**Step:** PL-08 · **Type:** 🔧 cluster (Argo CD pods restart) · **Needs:** OP-04 · **Time:** 2–10 min · **Undo:** `oc patch gitopsservice cluster --type json -p '[{"op":"remove","path":"/spec/runOnInfra"},{"op":"remove","path":"/spec/nodeSelector"},{"op":"remove","path":"/spec/tolerations"}]'`

### A. Run ([pl-08-gitops.sh](./scripts/pl-08-gitops.sh))
```bash
bash ~/opp-hub/sop/pl-08-gitops.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-08/gitopsservice-patch.json`)
```json
{
  "spec": {
    "runOnInfra": true,
    "nodeSelector": { "node-role.kubernetes.io/infra": "" },
    "tolerations": [
      { "key": "node-role.kubernetes.io/master", "operator": "Exists", "effect": "NoSchedule" },
      { "key": "node-role.kubernetes.io/control-plane", "operator": "Exists", "effect": "NoSchedule" },
      { "key": "node-role.kubernetes.io/infra", "operator": "Exists", "effect": "NoSchedule" }
    ]
  }
}
```

### C. Pass Criteria
* `PASS GitopsService cluster: runOnInfra + infra nodeSelector + master tolerations`
* `PASS all openshift-gitops pods on Nodes 1-3`
* `PASS R13: gitops-plugin Deployment has the infra nodeSelector`
* `PASS console plugin gitops-plugin enabled (console pods restart)` or `PASS console plugin gitops-plugin already enabled`
* `==> PASS PL-08`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `R13: gitops-plugin Deployment without the infra nodeSelector` | `oc get gitopsservice cluster -o jsonpath='{.spec.nodeSelector}'` must show the infra key; the operator re-renders the Deployment within a minute. Still missing → record in App B (operator version) |
| `GitopsService cluster … not found` | The operator has not created it yet: `oc get csv -n openshift-gitops-operator`; re-run |
| `openshift-gitops pods off the masters: …` | `runOnInfra` uses the `infra` role label: check D1-01; wait for the rollout and re-run |
| `ConsolePlugin gitops-plugin not found …` / `enable console plugin gitops-plugin …` | `oc get consoleplugin`; the CSV annotation `console.openshift.io/plugins` names the plugin. If the name differs in this version, record it in App B and enable it from Installed Operators → Details → Console plugin |

---

## 8.8. PL-09 — OpenShift Pipelines (Controllers on Nodes 1–3, TaskRuns on Nodes 4–6)
> Strategy §8.9, DEC-22. `TektonConfig config` gets `spec.config.nodeSelector` + tolerations for the controllers. TaskRun pods run in user namespaces, which carry the cluster default selector `worker=` (D1-02), so builds never run on the masters (OI-07).
> Rev 8.2 (R12): the script also enables the `pipelines-console-plugin` console plugin (JSON-patch append, as in PL-08). Without it the console has no Pipelines menu.

**Step:** PL-09 · **Type:** 🔧 cluster (Pipelines controllers restart) · **Needs:** OP-04, D1-02 · **Time:** 5–15 min · **Undo:** `oc patch tektonconfig config --type json -p '[{"op":"remove","path":"/spec/config"}]'`

### A. Run ([pl-09-pipelines.sh](./scripts/pl-09-pipelines.sh))
```bash
bash ~/opp-hub/sop/pl-09-pipelines.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-09/tektonconfig-patch.json`)
```json
{
  "spec": {
    "config": {
      "nodeSelector": { "node-role.kubernetes.io/infra": "" },
      "tolerations": [
        { "key": "node-role.kubernetes.io/master", "operator": "Exists", "effect": "NoSchedule" },
        { "key": "node-role.kubernetes.io/control-plane", "operator": "Exists", "effect": "NoSchedule" },
        { "key": "node-role.kubernetes.io/infra", "operator": "Exists", "effect": "NoSchedule" }
      ]
    }
  }
}
```

### C. Pass Criteria
* `PASS TektonConfig config: infra nodeSelector + master tolerations` and `PASS TektonConfig Ready`
* `PASS all openshift-pipelines pods on Nodes 1-3`
* `PASS user namespaces default to Nodes 4-6 (node-role.kubernetes.io/worker=) — TaskRun pods cannot land on the masters`
* `PASS console plugin pipelines-console-plugin enabled (console pods restart)` or `… already enabled`
* `==> PASS PL-09`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `TektonConfig not Ready …` | `oc get tektonconfig config -o yaml` (conditions); an add-on component may still be installing — re-run |
| `openshift-pipelines pods off the masters: …` | A component ignores `spec.config` (version difference, OI-14). Record it in App B |
| `scheduler defaultNodeSelector …` | D1-02 was undone. Re-run D1-02 |
| `ConsolePlugin pipelines-console-plugin not found …` / `enable console plugin …` | As in PL-08: `oc get consoleplugin`, check the CSV annotation `console.openshift.io/plugins`, record a different name in App B |

---

## 8.9. PL-10 — Fencing: Self Node Remediation & NodeHealthCheck (⛔ Approval)
> Strategy §8.10, DEC-21, RISK-13. SNR agents run on all six nodes; two NodeHealthChecks (`nhc-masters`: control-plane selector; `nhc-workers`: hypervisor selector) with `minHealthy: 51%` remediate a node that is `Ready=False/Unknown` for `NHC_UNHEALTHY_SEC` (300 s) by an SNR reboot. **From here on an unhealthy node is rebooted automatically** — hence the ⛔ approval. Fallback when SNR cannot act: the manual `out-of-service` taint runbook (Part 11). Open: SNR DaemonSet tolerations on the masters, watchdog per node, NHC behaviour for control-plane nodes (OI-15).

**Step:** PL-10 · **Type:** ⛔ approval, then 🔧 cluster (creates two NodeHealthChecks) · **Needs:** OP-04, OD-05 (run after PL-09) · **Time:** 5–10 min · **Undo:** `oc delete nhc nhc-masters nhc-workers` (disarms automated remediation)

```text
1. SNR agent DaemonSet N/N? no → patch SelfNodeRemediationConfig customDsTolerations (master, control-plane, infra) → wait
2. SelfNodeRemediationTemplate self-node-remediation-automatic-strategy-template present
3. per node: /dev/watchdog present? (INFO if absent — SNR falls back to a software reboot; hpwdt/softdog, OI-15)
4. ⛔ type the cluster name → apply nhc-masters + nhc-workers → phase Enabled, 3/3 healthy each
```

### A. Run ([pl-10-fencing.sh](./scripts/pl-10-fencing.sh))
```bash
bash ~/opp-hub/sop/pl-10-fencing.sh
```

### B. Reference Output (`~/opp-hub/manifests/PL-10/nhc.yaml`, first of two; `nhc-workers` selects `node-role.kubernetes.io/hypervisor`)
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
  - type: Ready
    status: "False"
    duration: 300s                  # NHC_UNHEALTHY_SEC
  - type: Ready
    status: Unknown
    duration: 300s
```

### C. Pass Criteria
* `PASS SNR agent DaemonSet 6/6 Ready (masters included)`
* `PASS SelfNodeRemediationTemplate self-node-remediation-automatic-strategy-template present`
* `PASS node-N: watchdog device /dev/watchdog…` per node, or `INFO node-N: no /dev/watchdog …` (record it; OI-15)
* `APPROVED PL-10` in `sop-state.log`, then `PASS NodeHealthChecks applied`
* `PASS NHC nhc-masters Enabled, 3/3 healthy` and `PASS NHC nhc-workers Enabled, 3/3 healthy`
* `==> PASS PL-10`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `SNR agent DaemonSet 3/6 …` | The agents do not tolerate the masters even after the `customDsTolerations` patch (OI-15). `oc get selfnoderemediationconfig -n openshift-workload-availability -o yaml`; do not arm `nhc-masters` without agents on the masters |
| `SelfNodeRemediationTemplate … missing` | The SNR operator has not created it: CSV state (OP-03); the name differs in this version (OI-14) |
| `NHC … phase 'Disabled'` | Usually `minHealthy` not met or a conflicting MachineHealthCheck. `oc get nhc <name> -o yaml` (conditions) |

* ⚠️ Pause both NodeHealthChecks before planned disruption (SAT-20, SAT-21, upgrades): `oc patch nhc nhc-masters --type merge -p '{"spec":{"pauseRequests":["sat-20"]}}'`. Remove the pause afterwards (Part 11).

---

## 8.10. PL-05 — SAT-08 Placement Audit & RBD Allowlist (Runs Last)
> Strategy §12 SAT-08, §6.2D, §6.5, §8. Model 1 Rev 8.2 is audited in both directions: infra services on Nodes 1–3; **every ODF pod on Nodes 4–6 except the Ceph-CSI RBD node plugin**, which must be on all six (DEC-16/17); and only pods in `RBD_MASTER_NS_ALLOW` (`quay-enterprise open-cluster-management stackrox`) may mount an RBD-backed PVC on a master (§6.5, RISK-11). The audit script is **NEW** (GAP-11). It runs after PL-06…PL-10 so it covers the new services. The CNV / HCP half of SAT-08 runs in Part 9 (VZ-06 re-runs this script).

**Step:** PL-05 · **Type:** 🔍 read-only · **Needs:** PL-04, PL-06, PL-07, PL-08, PL-09, PL-10 · **Time:** 1 min · **Undo:** —

| Audit | Rule |
| :--- | :--- |
| `openshift-ingress`, `openshift-monitoring`, `quay-enterprise`, `LVMS_NAMESPACE`, `stackrox`, `rhacs-operator`, `openshift-logging`, `openshift-operators-redhat`, `openshift-gitops-operator`, `openshift-gitops`, `openshift-pipelines`, `openshift-workload-availability`. After Part 9 also: `open-cluster-management`, `open-cluster-management-hub`, `multicluster-engine`, `hypershift`, `open-cluster-management-agent`, `open-cluster-management-agent-addon` | every non-DaemonSet, non-static pod on Nodes 1–3 |
| `openshift-storage`, every pod except the RBD node plugin (Ceph daemons, OSDs, NooBaa, rook/ocs/odf operators, CSI controllers, CephFS node plugin; DaemonSet pods included) | on Nodes 4–6, none on Nodes 1–3 |
| `openshift-storage`, RBD node plugin (`openshift-storage.rbd.csi.ceph.com-nodeplugin-*` or `csi-rbdplugin-*`) | on **all six** nodes |
| Pods on Nodes 1–3 that mount a PVC whose StorageClass provisioner is `*rbd.csi.ceph.com` | namespace ∈ `RBD_MASTER_NS_ALLOW` |
| Not audited here: `openshift-cnv`, `metallb-system`, `openshift-nmstate`, `openshift-local-storage`, `clusters-*`, `local-cluster` | worker workloads or default placement (strategy §7.2 rule 3); VZ-06 checks CNV / HCP |

### A. Run ([pl-05-placement.sh](./scripts/pl-05-placement.sh))
```bash
bash ~/opp-hub/sop/pl-05-placement.sh
```

### B. Reference Output
* No manifest. Evidence: `~/opp-hub/evidence/PL-05/off-masters.txt` (failures), `odf-pods.txt`, `rbd-on-masters.txt`, `other-on-workers.txt` (context)

### C. Pass Criteria
* One `PASS SAT-08 <namespace>: all pods on Nodes 1-3` per infra namespace present (12 now)
* `PASS SAT-08 openshift-storage: N ODF pod(s) on Nodes 4-6, none on Nodes 1-3 apart from the RBD node plugin (DEC-16)`
* `PASS SAT-08 RBD node plugin on all 6 nodes (DEC-17)`
* `PASS SAT-08 §6.5: N RBD mount(s) on Nodes 1-3, all in the allowlist [quay-enterprise open-cluster-management stackrox]`
* `INFO not present yet (re-run after Part 9): …` is expected now
* `INFO other platform pods on workers (review, not audited): …` — read the list once. Upstream components without a placement setting (for example console `downloads`) are allowed
* `==> PASS PL-05`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `SAT-08 openshift-storage: ODF pod(s) off the workers: rook-ceph-…@node-1 — DEC-16` | A master toleration reached an ODF component other than the RBD node plugin, or a master carries the storage label. See the OD-03 / OD-04 failure rows (DEC-16) |
| `SAT-08 RBD node plugin missing on: node-1 … (OD-04)` | The Driver CR lost its tolerations — re-run OD-04 (see its failure rows) |
| `SAT-08 §6.5: RBD PVC(s) mounted on a master outside the allowlist: … (RISK-11)` | A pod outside `RBD_MASTER_NS_ALLOW` mounts RBD on a master (RISK-11). Move it to the workers, or — if it is a planned infra database — add its namespace to `RBD_MASTER_NS_ALLOW` and record it in App B |
| `SAT-08 <ns>: off the masters: <pod>@-` | Pending pod: masters full or a toleration missing. `oc describe pod -n <ns> <pod>`; the master budget is SAT-18 |
| `SAT-08 <ns>: off the masters: …-operator-…@node-5` | Subscription placement lost: re-run OP-04 |
| `SAT-08 openshift-lvm-storage: off the masters: …` | The LVMS subscription lost its infra `config` (OP-04) |
| `SAT-08 openshift-storage: no ODF pod found on the workers …` | The StorageCluster is missing. Re-check OD-03 |

---

# Part 9 — OpenShift Virtualization & Hosted Control Planes
**Status:** Written — updated to Rev 8.2 (fake-`oc` tests not re-run); not yet run on a cluster

> Strategy §8.4, §8.5 (moved here from Part 8), §9.1–9.3, §6.2E and SAT-08 (CNV / HCP half), SAT-11 (defaults re-check), SAT-16, SAT-17, plus SAT-HOLD T0 (SOP addition: soak start for SAT-18 / SAT-24). Gap fills: B1 (hosted etcd storage, resolved by DEC-14: ODF RBD), B2 (ACM/MCE namespace fencing), H1 (`control-plane` toleration), H3 (live-migration limits), M1 (MTU), D6 (`secretEncryption`), GAP-11 (CNV half), GAP-12 (SAT-16/17 audit).

## 9.0. What Runs Where After This Part

| Component | Pods on | Storage | Step |
| :--- | :--- | :--- | :--- |
| OpenShift Virtualization (HCO, virt-api, virt-controller, CDI, virt-handler); live migration on NAD `migration-network` (`bond1.230`) | Nodes 4–6 | — | VZ-01 |
| MetalLB controller + speakers (announce `METALLB_GUEST_API_IP` on `br-ex`) | Nodes 4–6 | — | VZ-02 |
| Hosted etcd storage readiness probe (temporary) | Nodes 4–6 | ODF RBD `HCP_ETCD_SC` | VZ-03 |
| RHACM + MCE hub, HyperShift operator, HyperShift add-on agent; search-postgres | Nodes 1–3 | search DB: 10 Gi **ODF RBD** PVC (DEC-17) | VZ-04 |
| Hosted control plane `clusters-guest1` (etcd × 3, kube-apiserver, …) | Nodes 4–6 | etcd: 3 × 8 Gi RBD PVCs on `HCP_ETCD_SC` | VZ-05 |
| Hosted worker VMs (NodePool `guest1-workers`, 2 × 8 vCPU / 32 Gi) | Nodes 4–6 | RBD virtualization, 64 Gi each | VZ-05 |

```text
VZ-01 migration plan + cap → NAD migration-network → HyperConverged → CNV on hypervisors (SAT-08 CNV half) → SAT-11 defaults (RBD + virt default) → hub MTU (M1)
VZ-02 MetalLB → controller + speakers on Nodes 4-6 → /32 pool for clusters-<guest> on br-ex
VZ-03 hosted etcd readiness on ODF RBD: SC, Ceph HEALTH_OK, HCP labels, sync-write probe per worker
VZ-04 MultiClusterHub → MCE → namespace fencing (B2) → HyperShift add-on on masters → search DB on RBD (SAT-08 hub half)
VZ-05 Secrets (pull, ssh, aescbc key) → HostedCluster (etcd on HCP_ETCD_SC) + NodePool → Available → version Completed
VZ-06 SAT-08 (both halves), SAT-16 (incl. HCP pod MTU), SAT-17, M1, VMs live-migratable over migration-network → SAT-HOLD T0
```

* **H4 decided (owner, 2026-12-15): option A.** Guest application routes use the hub routers on Nodes 1–3 (§8.0). No guest IngressController shard.
* ⚠️ **Unverified until a run on 4.22:**
  * Hosted etcd on ODF RBD meets p99 WAL fsync < 10 ms under load (SAT-24, OI-10, Appendix I).
  * A KubeVirt HostedCluster whose control plane runs on the same bare-metal workers as its VMs.
  * MetalLB `interfaces: [br-ex]`.
  * The add-on config name `hypershift-addon-deploy-config`.
  * The ACM/MCE namespace list in VZ-04.
* ⚠️ The namespace `clusters` and the hosted control plane namespace `clusters-<guest>` get the cluster default selector (`node-role.kubernetes.io/worker=`, D1-02). That is intended: hosted control-plane pods and VMs belong on Nodes 4–6.

---

## 9.1. VZ-01 — OpenShift Virtualization (HyperConverged) on Nodes 4–6
> Strategy §8.5, §6.1D, DEC-20. Live migration runs on the dedicated NAD `migration-network` (macvlan on `bond1.230`, Whereabouts `MIGRATION_CIDR`); `bond1.230` itself was created by SN-02. Migration shares the `bond1` links with Ceph, so the step enforces the **cap rule**: `MIGRATION_BW_PER_MIGRATION` × `MIGRATION_PARALLEL_NODE` ≤ 40 % of one `bond1` member link (`BOND1_LINK_GBPS`). Default 512Mi × 2 ≈ 8.6 Gbit/s ≤ 10 Gbit/s on 25G (RISK-12, SAT-25). Checks are **NEW**: CNV isolated (SAT-08 CNV half, GAP-11), SAT-11 defaults after CNV (strategy §6.2E: the virt default appears only now; the cluster default stays `ocs-storagecluster-ceph-rbd`), hub MTU (M1).

**Step:** VZ-01 · **Type:** 🔧 cluster · **Needs:** PL-05, SN-02 · **Time:** 10–20 min · **Undo:** `oc delete hyperconverged kubevirt-hyperconverged -n openshift-cnv` (only while no VM exists); `oc delete net-attach-def migration-network -n openshift-cnv`

```text
1. migration plan: VLAN ≠ ODF_VLAN, MIGRATION_CIDR overlaps nothing, cap rule holds   ← runs in --dry-run too
2. bond1.<MIGRATION_VLAN_ID> up on every worker (SN-02) → NAD openshift-cnv/migration-network
3. HyperConverged (liveMigrationConfig.network: migration-network) → Available, Degraded=False → spec check
4. virt-handler 3/3; kubevirt.io/schedulable=true on exactly Nodes 4-6
5. SAT-08 CNV half: every openshift-cnv pod (DaemonSets included) on Nodes 4-6
6. SAT-11: ocs-storagecluster-ceph-rbd-virtualization = the only virt default; ocs-storagecluster-ceph-rbd = the only cluster default
7. hub clusterNetworkMTU = OVN_MTU (guest VM NICs get it; nested guest pods get 100 less, M1)
```

| Parameter | Default | Meaning |
| :--- | :--- | :--- |
| `MIGRATION_VLAN_ID` / `MIGRATION_CIDR` | `230` / `192.168.230.0/24` | Migration VLAN on `bond1` (G-05 N4) and the Whereabouts range of `migration-network` — required |
| `MIGRATION_BW_PER_MIGRATION` | `512Mi` | Per migration, bytes/s — strategy §8.5 (replaces `MIGRATION_BANDWIDTH`) |
| `MIGRATION_PARALLEL_CLUSTER` / `MIGRATION_PARALLEL_NODE` | `5` / `2` | Concurrent migrations per cluster / outbound per node — strategy §8.5 |
| `BOND1_LINK_GBPS` | `25` | Speed of ONE `bond1` member link (G-02); the cap is 40 % of it |

### A. Run ([vz-01-hyperconverged.sh](./scripts/vz-01-hyperconverged.sh))
```bash
bash ~/opp-hub/sop/vz-01-hyperconverged.sh
```

### B. Reference Output — Migration NAD (`~/opp-hub/manifests/VZ-01/migration-network.yaml`)
```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: migration-network
  namespace: openshift-cnv
spec:
  config: '{"cniVersion":"0.3.1","name":"migration-network","type":"macvlan","master":"bond1.230","mode":"bridge","mtu":9000,"ipam":{"type":"whereabouts","range":"192.168.230.0/24"}}'
```

### B2. Reference Output — HyperConverged (`~/opp-hub/manifests/VZ-01/hyperconverged.yaml`)
```yaml
apiVersion: hco.kubevirt.io/v1beta1
kind: HyperConverged
metadata:
  name: kubevirt-hyperconverged
  namespace: openshift-cnv
spec:
  infra:
    nodePlacement:
      nodeSelector:
        node-role.kubernetes.io/hypervisor: ""
  workloads:
    nodePlacement:
      nodeSelector:
        node-role.kubernetes.io/hypervisor: ""
  liveMigrationConfig:
    network: migration-network
    bandwidthPerMigration: 512Mi      # MIGRATION_BW_PER_MIGRATION
    parallelMigrationsPerCluster: 5
    parallelOutboundMigrationsPerNode: 2
```
* ⚠️ **Shared links (RISK-12).** The VLAN separates addressing, not bandwidth: migration and Ceph share the `bond1` members. The cap keeps migration below the Ceph headroom; SAT-25 measures Ceph latency while migrations run. A dedicated third network (`backup-network` on a new bond) is open item OI-12. With 100G links the cap can be raised (change `BOND1_LINK_GBPS` and the per-migration value together).

### C. Pass Criteria
* `PASS migration plan: VLAN 230 on bond1, 192.168.230.0/24 (no overlap); outbound cap 512Mi × 2 = 8.6 Gbit/s <= 10.0 Gbit/s (40 % of one 25G link)`
* `PASS node-N: bond1.230 up (SN-02)` × 3 and `PASS NAD migration-network applied in openshift-cnv`
* `PASS HyperConverged Available` and `PASS HyperConverged Degraded=False`
* `PASS spec: infra + workloads on hypervisors; migration 512Mi, 5 per cluster, 2 per node, migration-network (bond1.230)`
* `PASS virt-handler DaemonSet 3/3 (Nodes 4-6 only)`
* `PASS kubevirt.io/schedulable=true on exactly: node-4 node-5 node-6`
* `PASS SAT-08 openshift-cnv: all pods on Nodes 4-6 (CNV isolated)`
* `PASS SAT-11 exactly one virt default StorageClass: ocs-storagecluster-ceph-rbd-virtualization`
* `PASS SAT-11 exactly one default StorageClass: ocs-storagecluster-ceph-rbd` (an `INFO cleared default flag …` line before it names any class that took the default after OD-05)
* `PASS hub pod MTU 8900 → guest VM NIC 8900, nested guest pods ≤ 8800 (M1)`
* `==> PASS VZ-01`. Evidence: `~/opp-hub/evidence/VZ-01/hyperconverged.json`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `HyperConverged not Available after 20 min` | `oc get pods -n openshift-cnv \| grep -v Running`. Pending pods → `oc describe pod`; worker capacity |
| `virt-handler DaemonSet '6 desired, 6 ready'` | Workloads placement lost (CR edited by hand). Re-run VZ-01 |
| `kubevirt.io/schedulable=true on 'node-4 node-5'` | virt-handler on the missing node is not ready, or CPU virtualization is off: `oc logs -n openshift-cnv ds/virt-handler`, BIOS settings (G-02 svm/IOMMU) |
| `SAT-08 openshift-cnv: virt-controller-…@node-2` | A CNV pod on a master: HCO `infra.nodePlacement` missing, or a master carries the hypervisor label (D1-01, SAT-04) |
| `StorageClass …-virtualization not created by ODF 10 min after CNV` | ODF adds it after it sees CNV: `oc rollout restart deploy/ocs-operator -n openshift-storage`, then re-run |
| `SAT-11 default StorageClass(es): '…' (want ocs-storagecluster-ceph-rbd only — OD-05)` | The annotate failed or something re-set a default during the run. Re-run VZ-01 |
| `hub clusterNetworkMTU '1400'` | Day-0 MTU not applied (D0-04, `OVN_MTU`). Stop: guest MTU would be wrong |
| `migration plan: … overlaps …` / `… equals ODF_VLAN` | Fix `MIGRATION_VLAN_ID` / `MIGRATION_CIDR` in the params file (and re-run SN-02 if the VLAN changed) |
| `migration plan: cap: 1Gi x 2 = 17.2 Gbit/s > 40% of 25G = 10.0 Gbit/s` | Lower `MIGRATION_BW_PER_MIGRATION` or `MIGRATION_PARALLEL_NODE` (DEC-20). Raise the cap only with faster links (`BOND1_LINK_GBPS`) |
| `node-N: bond1.230 'absent'` | SN-02 ran with an older params file, or VLAN 230 is not tagged on the worker ports. Re-run SN-02 |

---

## 9.2. VZ-02 — MetalLB L2 for the Hosted API
> Strategy §9.1. MetalLB is a worker workload in Model 1: the CR sets only `nodeSelector` (speakers on the hypervisors); the controller lands on Nodes 4–6 through the cluster default selector (`metallb-system` has no annotation, D1-02). Address checks (M11) and placement checks are **NEW**.

**Step:** VZ-02 · **Type:** 🔧 cluster · **Needs:** VZ-01 · **Time:** 5 min · **Undo:** `oc delete -f ~/opp-hub/manifests/VZ-02/l2-pool.yaml -f ~/opp-hub/manifests/VZ-02/metallb.yaml`

```text
1. address plan: METALLB_GUEST_API_IP is a host address in MACHINE_CIDR, not a VIP, not a node IP
2. free address: no Service holds it and it does not answer ping (skipped when the hosted API already holds it)
3. MetalLB CR → speakers 3/3 on Nodes 4-6, controller on Nodes 4-6
4. IPAddressPool (/32, only namespace clusters-<guest>) + L2Advertisement (br-ex, hypervisors)
```

### A. Run ([vz-02-metallb.sh](./scripts/vz-02-metallb.sh))
```bash
bash ~/opp-hub/sop/vz-02-metallb.sh
```

### B. Reference Output (`~/opp-hub/manifests/VZ-02/metallb.yaml`)
```yaml
apiVersion: metallb.io/v1beta1
kind: MetalLB
metadata:
  name: metallb
  namespace: metallb-system
spec:
  nodeSelector:
    node-role.kubernetes.io/hypervisor: ""
```

### B2. Reference Output (`~/opp-hub/manifests/VZ-02/l2-pool.yaml`)
```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: hcp-guest1-api
  namespace: metallb-system
spec:
  addresses:
  - 10.10.10.60/32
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

### C. Pass Criteria
* `PASS address plan: 10.10.10.60 in 10.10.10.0/24, not a VIP or node IP`
* `PASS 10.10.10.60 is free (no ping answer)`, or on a re-run `INFO 10.10.10.60 already assigned to Service clusters-guest1/kube-apiserver`
* `PASS speaker DaemonSet 3/3`, `PASS controller on Nodes 4-6`, `PASS speakers on Nodes 4-6 only`
* `PASS pool hcp-guest1-api: 10.10.10.60/32, only for namespace clusters-guest1`
* `PASS L2Advertisement hcp-guest1-l2: pool hcp-guest1-api on br-ex`
* `==> PASS VZ-02`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `… answers ping but no Service holds it` | Another host uses the address. Pick a free one; update `METALLB_GUEST_API_IP` and the DNS record (G-03) |
| `address plan: …` | Fix `METALLB_GUEST_API_IP` in the params file |
| `speaker DaemonSet not 3/3` | `oc get pods -n metallb-system -o wide`. A hypervisor is NotReady or the MetalLB CR `nodeSelector` is wrong |
| `controller off the workers: controller-…@node-2 …` | `metallb-system` got an `openshift.io/node-selector` annotation, or someone added controller placement to the MetalLB CR. Remove it (strategy §9.1) |
| `speakers off the hypervisors: speaker-…@node-1` | MetalLB CR `nodeSelector` missing. Re-run VZ-02 |

---

## 9.3. VZ-03 — Hosted etcd Storage Readiness on ODF RBD
> Strategy §9.2, Appendix I; DEC-14 (supersedes DEC-02). Hosted etcd runs as a 3-member StatefulSet in `clusters-<guest>` on Nodes 4–6, each member on an RBD PVC from `HCP_ETCD_SC` (`ocs-storagecluster-ceph-rbd`). No local disk, hostPath or LocalVolume is created. This step only proves that the class is usable from every worker and records an etcd-like sync-write latency (INFO). The real gate is SAT-24 (p99 WAL fsync < 10 ms under load, Part 10). The fallback (an LVMS device class on the reserved worker Disk 3, DEC-19, strategy Appendix I) is not scripted. Since Rev 8.2 the RBD class is also the cluster default (DEC-18), so the check no longer requires it to be non-default. Checks are **NEW**.

**Step:** VZ-03 · **Type:** 🔧 cluster (creates and deletes a temporary namespace with one probe PVC per worker) · **Needs:** VZ-02 · **Time:** 3–10 min · **Undo:** none needed

```text
1. StorageClass HCP_ETCD_SC: provisioner openshift-storage.rbd.csi.ceph.com (default state reported)
   cluster default is ocs-storagecluster-ceph-rbd (OD-05, DEC-18)
2. CephCluster HEALTH_OK (latency numbers are meaningless on a degraded cluster)
3. hypershift.openshift.io/control-plane=true on exactly Nodes 4-6 (D1-01; HighlyAvailable needs 3 workers)
4. per worker: 1 Gi RBD PVC + pod pinned to the worker → VZ03_PROBE_WRITES (2000) × 2300-byte dsync writes
   → average latency INFO; ⚠️ INFO if ≥ 10 ms → namespace sat-hcp-etcd deleted
```

| Parameter | Default | Meaning |
| :--- | :--- | :--- |
| `HCP_ETCD_SC` | `ocs-storagecluster-ceph-rbd` | StorageClass the HostedCluster names for etcd (VZ-05) |
| `HCP_ETCD_SIZE` | `8Gi` | Size of each hosted etcd PVC (3 per HA hosted cluster) |
| `VZ03_PROBE_WRITES` | `2000` | dsync writes per probe |

### A. Run ([vz-03-hcp-etcd-sc.sh](./scripts/vz-03-hcp-etcd-sc.sh))
```bash
bash ~/opp-hub/sop/vz-03-hcp-etcd-sc.sh
```

### B. Reference Output (`~/opp-hub/manifests/VZ-03/etcd-probe.yaml`, excerpt for node-4; the file repeats the PVC and pod for node-5 and node-6)
```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: etcd-probe-node4
  namespace: sat-hcp-etcd
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: ocs-storagecluster-ceph-rbd
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: etcd-probe-node4
  namespace: sat-hcp-etcd
spec:
  restartPolicy: Never
  nodeSelector:
    kubernetes.io/hostname: node-4
  securityContext:
    runAsNonRoot: true
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: probe
    image: registry.access.redhat.com/ubi9/ubi-minimal:latest
    # etcd-like WAL pattern: small sequential writes, each synced before the next (oflag=dsync).
    command: ["/bin/sh", "-c", "dd if=/dev/zero of=/data/wal bs=2300 count=2000 oflag=dsync 2>&1 | tail -1"]
    securityContext:
      allowPrivilegeEscalation: false
      capabilities: {drop: ["ALL"]}
    volumeMounts:
    - {name: data, mountPath: /data}
  volumes:
  - name: data
    persistentVolumeClaim:
      claimName: etcd-probe-node4
```

### C. Pass Criteria
* `PASS StorageClass ocs-storagecluster-ceph-rbd: openshift-storage.rbd.csi.ceph.com (cluster default: true, expansion: true)`
* `PASS cluster default StorageClass is ocs-storagecluster-ceph-rbd (DEC-18)`
* `PASS CephCluster health HEALTH_OK`
* `PASS hypershift.openshift.io/control-plane=true on exactly: node-4 node-5 node-6`
* `PASS RBD probe on node-N: PVC bound, 2000 sync writes done` and `INFO node-N average sync-write latency X ms …` for each worker
* `INFO hosted etcd: 3 × 8Gi RBD PVCs per HA hosted cluster on ocs-storagecluster-ceph-rbd …`
* `==> PASS VZ-03`. Evidence: `~/opp-hub/evidence/VZ-03/probe-node4.txt` … `probe-node6.txt`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `StorageClass ocs-storagecluster-ceph-rbd 'missing' (want provisioner openshift-storage.rbd.csi.ceph.com — DEC-14)` | ODF did not create the class or `HCP_ETCD_SC` names another one. Check OD-03 / OD-04; fix the parameter |
| `default StorageClass(es) '…' (want ocs-storagecluster-ceph-rbd only — OD-05)` | Another class is default (`lvms-infra` on a v0.4 cluster). Re-run OD-05 |
| `CephCluster health 'HEALTH_WARN'` | Fix Ceph first (OD-03 failure rows). Do not put hosted etcd on a degraded cluster |
| `hypershift.openshift.io/control-plane=true on 'node-4 node-5' …` | Label the missing worker (D1-01). Never label a master |
| `RBD probe on node-5 failed` | Read `probe-node5.txt`. `MountDevice … timed out` → that worker cannot reach the mons (SN-02 shim, SAT-10) |
| `INFO ⚠️ node-N average already ≥ 10 ms …` | Not a FAIL. Check `bond1` utilisation and Ceph OSD latency before Part 10. If SAT-24 then fails, the Appendix I fallback decision applies (LVMS on the reserved Disk 3; owner + Red Hat, OI-10) |

* ⚠️ `dd` with `oflag=dsync` approximates the etcd WAL pattern only. It is not the SAT-24 measurement (p99 `etcd_disk_wal_fsync_duration_seconds` under load).
* ⚠️ Shared fate (strategy §9.2): if Ceph is unavailable, every hosted control plane stops. The hub etcd (master Disk 3) is unaffected (RISK-03).

---

## 9.4. VZ-04 — RHACM MultiClusterHub, MCE & HyperShift Add-on on Nodes 1–3
> Strategy §8.4. Changes: `control-plane` toleration (H1). Namespace fencing during the install (B2) is **NEW**: it replaces the D1-02 re-run that §4.0 D planned. Checks are **NEW**, including the SAT-08 hub half (add-on agent + HyperShift operator on Nodes 1–3).
> Rev 8.2 (R11): the local-cluster add-on agents get the infra `nodeSelector` from the ManagedCluster but only the `infra` toleration (`managed-serviceaccount` gets neither), so on tainted masters they stay Pending. Step 1b applies AddOnDeploymentConfig `hub-addon-infra-placement` and points each local-cluster ManagedClusterAddOn at it (`spec.configs`), except `hypershift-addon`, which has its own ADC (step 4). Seen and fixed on CRC 5.0.0 (ACM 5.0.1). The setting survives the MCH reconcile. The `multicluster-engine-operator` needs no step: the MCH copies its `nodeSelector` and tolerations into the MCE Subscription on its 5-min reconcile. `hcp-cli-download` has tolerations but no `nodeSelector`, so VZ-04 gives namespace `multicluster-engine` the selector `node-role.kubernetes.io/infra=` (it replaces the empty value D1-02 set; any other value is kept) and recycles a `hcp-cli-download` pod that lacks it (step 3b). Tested on CRC 5.0.0, 2026-12-16.
> Rev 8.2 (DEC-17, E1): the RHACM **search database** (`search-postgres`, `emptyDir` by default) gets an RBD PVC through the Search CR `search-v2-operator` (`spec.dbStorage`, `SEARCH_DB_SIZE` default 10 Gi), so it survives a move between masters. The field names are read back (OI-14). Only search is on RBD; ACM Observability is optional and not scripted.

**Step:** VZ-04 · **Type:** 🔧 cluster · **Needs:** VZ-03 · **Time:** 15–30 min · **Undo:** delete every HostedCluster first, then `oc delete multiclusterhub multiclusterhub -n open-cluster-management` (10+ min)

```text
1. MultiClusterHub → Running. Every 30 s: annotate new ACM/MCE namespaces with openshift.io/node-selector=""
   (never overwrite; multicluster-engine: unset or "" → node-role.kubernetes.io/infra=, R11) and delete Pending
   pods that got node-role.kubernetes.io/worker= (B2)
2. MCE Available; hypershift + hypershift-local-hosting enabled; ManagedCluster local-cluster Available
2b. R11: apply AddOnDeploymentConfig hub-addon-infra-placement (multicluster-engine); set spec.configs on every
   local-cluster ManagedClusterAddOn except hypershift-addon whose spec.configs is empty (others → addons-skipped.txt)
3. B2 check: all ACM/MCE namespaces annotated, no Pending pod in them (each poll also repeats 2b for late add-ons);
   every local-cluster add-on except hypershift-addon references hub-addon-infra-placement;
   namespace multicluster-engine carries node-role.kubernetes.io/infra=
3b. R11: delete each hcp-cli-download pod without the infra nodeSelector (once) → Running with the infra selector
4. §8.4A patch AddOnDeploymentConfig hypershift-addon-deploy-config → add-on Available → HyperShift operator available
5. Search CR search-v2-operator: merge-patch spec.dbStorage (RBD, SEARCH_DB_SIZE) + infra placement → read back
   → search PVC Bound on ocs-storagecluster-ceph-rbd → search-postgres Running on a master
6. SAT-08 (hub half): hypershift-addon-agent + HyperShift operator pods on Nodes 1-3; HostedCluster CRD present
```

### A. Run ([vz-04-acm-mce.sh](./scripts/vz-04-acm-mce.sh))
```bash
bash ~/opp-hub/sop/vz-04-acm-mce.sh
```

### B. Reference Output (`~/opp-hub/manifests/VZ-04/multiclusterhub.yaml`)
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
  - key: node-role.kubernetes.io/infra
    operator: Exists
    effect: NoSchedule
```

### B2. Reference Output (`~/opp-hub/manifests/VZ-04/hypershift-addon-placement-patch.yaml`)
```yaml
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
    - key: node-role.kubernetes.io/infra
      operator: Exists
      effect: NoSchedule
```

### B3. Reference Output (`~/opp-hub/manifests/VZ-04/search-storage-patch.yaml`)
```yaml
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
  - key: node-role.kubernetes.io/infra
    operator: Exists
    effect: NoSchedule
```

### B4. Reference Output (`~/opp-hub/manifests/VZ-04/hub-addon-placement-adc.yaml`)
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
    - key: node-role.kubernetes.io/infra
      operator: Exists
      effect: NoSchedule
```

Each local-cluster add-on then carries:
```yaml
spec:
  configs:
  - group: addon.open-cluster-management.io
    resource: addondeploymentconfigs
    namespace: multicluster-engine
    name: hub-addon-infra-placement
```

### C. Pass Criteria
* `PASS MultiClusterHub phase Running`, `PASS MultiClusterEngine Available`
* `PASS MCE components: hypershift-local-hosting=true hypershift=true`
* `PASS ManagedCluster local-cluster Available`
* `PASS AddOnDeploymentConfig hub-addon-infra-placement applied`
* `PASS B2: 8 ACM/MCE namespaces carry openshift.io/node-selector (newly annotated: 6, pods recycled: N)` (N ≥ 0, listed in `recycled.txt`)
* `PASS no Pending pods in the ACM/MCE namespaces`
* `PASS R11: namespace multicluster-engine has openshift.io/node-selector=node-role.kubernetes.io/infra=`
* `PASS R11: all local-cluster add-ons except hypershift-addon reference hub-addon-infra-placement (patched now: N)`
* `PASS R11: hcp-cli-download Running with the infra nodeSelector`
* `PASS add-on placement: infra nodeSelector + 3 tolerations`
* `PASS Search search-v2-operator patched (dbStorage ocs-storagecluster-ceph-rbd 10Gi)`
* `PASS Search spec.dbStorage reads back 'ocs-storagecluster-ceph-rbd 10Gi'`
* `PASS search database PVC Bound on ocs-storagecluster-ceph-rbd: <pvc>`
* `PASS search-postgres Running on master node-N (RBD client, allowlisted namespace)`
* `PASS SAT-08: hypershift-addon-agent + HyperShift operator pods on Nodes 1-3`
* `==> PASS VZ-04`. Evidence: `~/opp-hub/evidence/VZ-04/annotated.txt`, `recycled.txt`, `addons-placed.txt`, `addons-skipped.txt`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `MultiClusterHub phase 'Installing' after 30 min` | `oc get mch -n open-cluster-management -o yaml` → `status.components` names the stuck one. `oc get pods -A \| grep -E 'open-cluster\|multicluster' \| grep -v Running` |
| `MCE components '… hypershift=false'` | `oc edit mce multiclusterengine`: set `enabled: true` for `hypershift` and `hypershift-local-hosting` in `spec.overrides.components`. Do not replace the list with a merge patch |
| `B2: not annotated: …` | `oc annotate ns <ns> openshift.io/node-selector=` |
| `Pending pods remain: …` | `oc describe pod`. Both worker and infra selectors → delete the pod. `Insufficient cpu` → masters full (SAT-18 budget) |
| `apply AddOnDeploymentConfig hub-addon-infra-placement …` | `oc api-resources \| grep -i addondeploymentconfig`; the API version may differ in this MCE version. Report it; do not guess |
| `R11: add-ons without hub-addon-infra-placement: …` | An add-on listed as skipped already had `spec.configs`: `oc get managedclusteraddon <name> -n local-cluster -o yaml`. Add the ADC reference to its list by hand (JSON patch, keep the existing entries). Not listed as skipped → the add-on appeared after the last poll; re-run |
| Pending `managed-serviceaccount-addon-agent-…` or `*-addon-…` pod with `untolerated taint {node-role.kubernetes.io/master}` | R11: the add-on does not reference the ADC yet. Wait one poll or re-run; the pod is recreated with the tolerations right after the patch |
| `AddOnDeploymentConfig hypershift-addon-deploy-config missing …` | `oc get addondeploymentconfig -A`. The name may differ in this MCE version. Report it; do not guess |
| `Search search-v2-operator missing or patch failed …` | `oc get search -n open-cluster-management`. The CR appears a few minutes after the MCH is Running; re-run. Wrong API group/kind in this ACM version → OI-14 |
| `Search spec.dbStorage reads back '…' (want …; a pruned field means the CRD differs — OI-14)` | The CRD dropped the field. `oc explain search.spec` and report it; do not invent fields |
| `no Bound search PVC on ocs-storagecluster-ceph-rbd …` | `oc get pvc,pods -n open-cluster-management \| grep search`. Pending PVC → RBD health (OD-04); no PVC → the operator ignored `dbStorage` (OI-14) |
| `search-postgres not Running on a master (node: '…')` | On a worker: the Search CR placement did not apply. `ContainerCreating` on a master: the RBD node plugin there (OD-04, SAT-12) or the shim (SN-02) |
| `SAT-08: hypershift-addon-agent-…@node-5` | The agent did not pick up the placement: `oc delete pod -n open-cluster-management-agent-addon <pod>`, re-run |
| PL-05 (in VZ-06) shows `open-cluster-management-agent…@node-4` | Klusterlet agents ignore the MCH placement. Annotate ManagedCluster `local-cluster` with `open-cluster-management/nodeSelector` and `open-cluster-management/tolerations` (**unverified** for ACM 2.16; check the docs first). On CRC 5.0.0 (ACM 5.0.1) the MCH set this placement on `local-cluster` itself and the klusterlet agents followed it; only the add-on agents needed step 2b (R11) |
| `R11: namespace multicluster-engine has openshift.io/node-selector='<value>'` | A site value was there before VZ-04; it is never overwritten. Check it with the site owner, then `oc annotate --overwrite ns multicluster-engine openshift.io/node-selector=node-role.kubernetes.io/infra=` and re-run. Record it in App B |
| `R11: hcp-cli-download not Running with the infra selector` | Check the namespace annotation first (row above). Then `oc get pods -n multicluster-engine -o wide \| grep hcp-cli-download` and `oc describe pod` for scheduling events |
| PL-05 (in VZ-06) shows `multicluster-engine-operator-…@node-4` | The MCH copies its `nodeSelector` into the MCE Subscription on the next reconcile (up to 5 min). Re-run PL-05 after 5 min; still there → `oc get sub multicluster-engine -n multicluster-engine -o jsonpath='{.spec.config}'` and record it in App B |

---

## 9.5. VZ-05 — HostedCluster & NodePool
> Strategy §9.3. Changes:
> * Release image = the hub's own, read at run time (DEC-09); the strategy example pins a 4.22.0 image.
> * etcd StorageClass = `HCP_ETCD_SC` (`ocs-storagecluster-ceph-rbd`), size `HCP_ETCD_SIZE` (8 Gi) — DEC-14.
> * `secretEncryption` aescbc (D6, **NEW**; SAT-23 needs it).
> * Per-guest Secret names.
> * `nodeSelector` `hypershift.openshift.io/control-plane: "true"` (§4.0 C, OQ-1 Option A): the same Nodes 4–6 as the strategy's hypervisor label.
> * Network overlap and release support checks are **NEW**.

**Step:** VZ-05 · **Type:** 🔧 cluster (creates the hosted cluster) · **Needs:** VZ-04 · **Time:** 30–60 min · **Undo:** ⛔ `oc delete hostedcluster guest1 -n clusters` (destroys the hosted cluster, its VMs and its etcd PVCs)

```text
1. guest networks do not overlap the hub or ODF
2. release image: hub's own (clusterversion) unless GUEST_RELEASE_IMAGE; HyperShift supported-versions lists it
3. Secrets in namespace clusters: <guest>-pull-secret, <guest>-ssh-key, <guest>-etcd-encryption-key
   (32 random bytes, created once, local copy ~/opp-hub/inputs/<guest>-etcd-encryption.key, mode 600)
4. HostedCluster + NodePool → Available (≤ 30 min) → NodePool 2/2 → version Completed → secretEncryption check
```

| Parameter | Default | Meaning |
| :--- | :--- | :--- |
| `GUEST_CLUSTER_CIDR` / `GUEST_SERVICE_CIDR` | `10.132.0.0/14` / `172.31.0.0/16` | Hosted pod / service networks (strategy §9.3 values) |
| `GUEST_RELEASE_IMAGE` | empty | Empty = hub release. Set only to pin another release |
| `GUEST_NODEPOOL_REPLICAS`, `GUEST_VM_CORES`, `GUEST_VM_MEMORY`, `GUEST_ROOT_SIZE` | `2`, `8`, `32Gi`, `64Gi` | Hosted worker VMs (strategy values) |

### A. Run ([vz-05-hostedcluster.sh](./scripts/vz-05-hostedcluster.sh))
```bash
bash ~/opp-hub/sop/vz-05-hostedcluster.sh
```

### B. Reference Output (`~/opp-hub/manifests/VZ-05/hostedcluster.yaml`)
```yaml
apiVersion: hypershift.openshift.io/v1beta1
kind: HostedCluster
metadata:
  name: guest1
  namespace: clusters
spec:
  release:
    image: quay.io/openshift-release-dev/ocp-release@sha256:…
  pullSecret:
    name: guest1-pull-secret
  sshKey:
    name: guest1-ssh-key
  secretEncryption:
    type: aescbc
    aescbc:
      activeKey:
        name: guest1-etcd-encryption-key
  dns:
    baseDomain: apps.ocp-hub.example.com
  networking:
    networkType: OVNKubernetes
    clusterNetwork:
    - cidr: 10.132.0.0/14
      hostPrefix: 23
    serviceNetwork:
    - cidr: 172.31.0.0/16
  controllerAvailabilityPolicy: HighlyAvailable
  nodeSelector:
    hypershift.openshift.io/control-plane: "true"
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
        hostname: api.guest1.example.com
  - service: OAuthServer
    servicePublishingStrategy:
      type: Route
  - service: Ignition
    servicePublishingStrategy:
      type: Route
  - service: Konnectivity
    servicePublishingStrategy:
      type: Route
```
* `image:` holds the digest pull spec read from the hub at run time (`…` above).

### B2. Reference Output (`~/opp-hub/manifests/VZ-05/nodepool.yaml`)
```yaml
apiVersion: hypershift.openshift.io/v1beta1
kind: NodePool
metadata:
  name: guest1-workers
  namespace: clusters
spec:
  clusterName: guest1
  replicas: 2
  management:
    autoRepair: true
    upgradeType: Replace
  release:
    image: quay.io/openshift-release-dev/ocp-release@sha256:…
  platform:
    type: KubeVirt
    kubevirt:
      compute:
        cores: 8
        memory: 32Gi
      rootVolume:
        type: Persistent
        persistent:
          size: 64Gi
          storageClass: ocs-storagecluster-ceph-rbd-virtualization
```

### C. Pass Criteria
* `PASS guest networks 10.132.0.0/14 / 172.31.0.0/16 do not overlap the hub or ODF`
* `PASS HyperShift supports 4.22 (supported: …)`
* `PASS Secret guest1-etcd-encryption-key created (local copy …, mode 600)` (first run) and `PASS encryption key is 32 bytes (AES-256-CBC)`
* `PASS HostedCluster guest1 Available (control plane up in clusters-guest1)`
* `PASS NodePool guest1-workers: 2/2 nodes`
* `PASS hosted cluster version 4.22.x Completed`
* `PASS secretEncryption aescbc/guest1-etcd-encryption-key (D6, SAT-23)`
* `==> PASS VZ-05`. Evidence: `~/opp-hub/evidence/VZ-05/hostedcluster.yaml`

* ⚠️ Back up `~/opp-hub/inputs/guest1-etcd-encryption.key` offline, together with the hosted etcd backups (strategy §11.3, SAT-23). A restored etcd is unreadable without it. Never commit it.
* ⚠️ `GUEST_API_FQDN` must resolve to `METALLB_GUEST_API_IP` (G-03). The hosted kubeconfig uses that name.

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `HyperShift does not list 4.22` | MCE is older than the hub release. Upgrade ACM/MCE (channel), or set `GUEST_RELEASE_IMAGE` to a listed release |
| `guest networks: GUEST_CLUSTER_CIDR … overlaps …` | Change the `GUEST_*_CIDR` values |
| `input file … missing or empty` | S-02 inputs: pull secret / SSH public key |
| `encryption key is 16 bytes` | The Secret was made by hand. Only if no hosted cluster uses it: delete the Secret, re-run |
| `HostedCluster guest1 not Available after 30 min` | `oc get pods -n clusters-guest1`. etcd Pending → `oc describe pvc -n clusters-guest1` (RBD provisioning, Ceph health; VZ-03) or fewer than 3 schedulable workers (HighlyAvailable). `kube-apiserver` Service without an IP → VZ-02 pool namespace |
| `NodePool guest1-workers: 1/2 nodes` | `oc get vmi,dv -n clusters-guest1` (root disk import), worker capacity (8 vCPU / 32 Gi per VM) |
| `hosted cluster version not Completed` | Run VZ-06 for the hosted kubeconfig, then `oc --kubeconfig ~/opp-hub/install/guest1-kubeconfig get co`. Guest ingress needs the hub wildcard route (DEC-12) |

---

## 9.6. VZ-06 — Part 9 Acceptance: SAT-08, SAT-16, SAT-17 & SAT-HOLD T0
> Strategy §12 SAT-08, SAT-16, SAT-17. SAT-HOLD T0 is an SOP addition: it starts the soak that SAT-18 (24 h p95) and SAT-24 (load window) read in Part 10. The audit script is **NEW** (GAP-11, GAP-12). It also checks the hosted MTU (M1) and VM live migration (needed by SAT-21).

**Step:** VZ-06 · **Type:** 🔍 read-only (writes the hosted kubeconfig and the T0 stamp) · **Needs:** VZ-05 · **Time:** 2 min · **Undo:** —

| Check | SAT | Pass |
| :--- | :--- | :--- |
| Every `openshift-cnv` pod on Nodes 4–6 | SAT-08 (CNV half) | No pod elsewhere |
| PL-05 re-run, now including the ACM / MCE / HyperShift namespaces, `openshift-storage` (all on Nodes 4–6) and the RBD-on-masters allowlist | SAT-08 (infra half) | PL-05 PASS |
| `clusters-guest1` pods on Nodes 4–6; etcd 3 Running on 3 workers; 3/3 etcd PVCs Bound on `HCP_ETCD_SC`; HCP pod MTU ≤ 8800 | SAT-16 | All four (MTU: INFO if unreadable) |
| First SAT-16 pass writes `~/opp-hub/evidence/SAT-HOLD/t0.txt` (UTC) | SAT-HOLD | Kept on re-runs |
| LoadBalancer IP = `METALLB_GUEST_API_IP`; DNS resolves; `/readyz` → 200 via the VIP and via DNS | SAT-17 | All four |
| Hosted nodes Ready, ClusterOperators healthy, hosted pod MTU ≤ `OVN_MTU` − 100 | M1 | All three |
| NodePool VMIs Running, `LiveMigratable=True`, on Nodes 4–6 | Prep for SAT-21 | All |
| HCO `spec.liveMigrationConfig.network` = `migration-network` | DEC-20 (prep for SAT-21 / SAT-25) | Exact match |

### A. Run ([vz-06-audit.sh](./scripts/vz-06-audit.sh))
```bash
bash ~/opp-hub/sop/vz-06-audit.sh
```

### B. Reference Output
* No manifest. Evidence: `~/opp-hub/evidence/VZ-06/pl-05.txt`, `~/opp-hub/evidence/SAT-HOLD/t0.txt`, hosted kubeconfig `~/opp-hub/install/guest1-kubeconfig` (mode 600)

### C. Pass Criteria
* `PASS SAT-08 openshift-cnv: all pods on Nodes 4-6 (CNV isolated)`
* `PASS SAT-08 placement: PL-05 re-run PASS (N checks)`
* `PASS SAT-16 clusters-guest1: all N Running pods on Nodes 4-6`
* `PASS SAT-16 etcd: 3 Running on 3 distinct workers (node-4,node-5,node-6)`
* `PASS SAT-16 etcd PVCs: 3/3 Bound on ocs-storagecluster-ceph-rbd`
* `PASS SAT-16 HCP pod MTU 8800 ≤ 8800` or `INFO SAT-16 HCP pod MTU 'unreadable' …` (check by hand)
* `PASS SAT-HOLD T0 recorded: <UTC>` (first pass) or `INFO SAT-HOLD T0 already recorded: … (kept)`
* `PASS SAT-17 kube-apiserver LoadBalancer IP 10.10.10.60`
* `PASS SAT-17 DNS api.guest1.example.com → 10.10.10.60`
* `PASS SAT-17 https://api.guest1.example.com:6443/readyz via 10.10.10.60 → 200` and `… via DNS → 200`
* `PASS hosted cluster: 2/2 nodes Ready`, `PASS hosted cluster: all N ClusterOperators Available, none Degraded`
* `PASS M1 hosted pod MTU 8800 ≤ 8800`
* `PASS NodePool VMs: 2 Running, all LiveMigratable, all on Nodes 4-6`
* `PASS live migration network: migration-network (DEC-20)`
* `==> PASS VZ-06`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `SAT-08 placement: PL-05 re-run FAIL — SAT-08 open-cluster-management-agent-addon: off the masters: …@node-6` | See the VZ-04 failure rows (or PL-05 for `openshift-storage`). Fix, then re-run VZ-06 |
| `SAT-16 etcd: '3 2 node-4,node-4,node-5'` | Two etcd members on one worker: HA is lost. `oc get pods -n clusters-guest1 -l app=etcd -o wide`; check `controllerAvailabilityPolicy: HighlyAvailable` |
| `SAT-16 etcd PVCs: '3 2' …` | One PVC Pending: `oc describe pvc -n clusters-guest1` — RBD provisioning or Ceph health (VZ-03, OD-03) |
| `SAT-16 clusters-guest1: …@node-2` | A hosted control-plane pod on a master: HostedCluster `nodeSelector` missing |
| `SAT-17 kube-apiserver LoadBalancer IP '…'` | The pool did not serve the namespace: VZ-02 `serviceAllocation` |
| `SAT-17 DNS … → 'no answer'` | G-03 record for `GUEST_API_FQDN` |
| `SAT-17 /readyz via 10.10.10.60 → 503` or no answer | L2 announcement: `oc logs -n metallb-system ds/speaker`; on this host `ip neigh \| grep 10.10.10.60` |
| `M1 hosted pod MTU '8900' …` | The hosted OVN did not leave room for its overlay. Stop and open a support case: guest pod traffic fragments |
| `hosted cluster: 1/2 nodes Ready` / `ClusterOperators not healthy: console` | VZ-05 failure rows; `oc --kubeconfig ~/opp-hub/install/guest1-kubeconfig get co` |
| `live migration network 'pod network' (want migration-network — VZ-01)` | Re-run VZ-01. No value means migrations use the pod network on `bond0` (RISK-12) |
| `NodePool VMs '2 0 2' …` | Root volumes are not RWX: `oc get pvc -n clusters-guest1` access modes; StorageProfile of the virtualization class. SAT-21 would fail |

* T0 starts the SAT-HOLD soak (Part 10). Re-runs keep the first T0. Delete `t0.txt` only when Part 10 says to restart the hold.
* After this step `HostedEtcdFsyncLatencyHigh` (PL-03) should have series: `etcd_disk_wal_fsync_duration_seconds_bucket{namespace="clusters-guest1"}` in the console. No series → OI-04 (HyperShift metrics scraping) is open; record it before SAT-24.

---

# Part 10 — Site Acceptance Testing (SAT)
**Status:** Scripted, not yet run on the target: SAT-13, SAT-24, SAT-18, SAT-23, SAT-14 (dry-run, guard and parse tests with canned output, 2026-12-16). SAT-20, SAT-21, SAT-25 and SAT-26 are ✋ runbooks with evidence (Part 11); no harness yet.

* Order (strategy §12, Rev 8.2, Model 1): SAT-02, 03, 04, 05, 06, 07, 08, 10, 11, 12, 13, 16, 17, 24, 18, 23, 14, 20, 21, 25, 26. SAT-HOLD (SOP addition) starts at VZ-06 T0 and covers the SAT-18 24 h window and the SAT-24 load window.
* SAT-01, SAT-09, SAT-15, SAT-19 and SAT-22 are not used. Their former checks moved: SAT-01 → G-01 written confirmations (OI-02, OI-07, OI-10); SAT-09 → SAT-08 persistence (OP-04); SAT-15 / SAT-22b → SAT-08 (PL-05, VZ-04, VZ-06); SAT-22a → SAT-04 (D1-01); SAT-19 → strategy §10.1 rule check (PL-03).
* Already executed by earlier steps (Part 10 collects their evidence): SAT-02 (G-02), SAT-03 (G-02, SN-05), SAT-04 / SAT-05 (D1-01), SAT-06 / SAT-07 (OP-01, OP-03), SAT-08 (PL-05, VZ-06), SAT-10 (SN-05; the `bond1.230` mesh on the workers is checked by hand until SAT-25 has a harness), SAT-11 (OD-01 incl. worker Disk 3 unclaimed, OD-05, VZ-01), SAT-12 (OD-04: RBD node plugin 6/6, CephFS 3/3, master + worker smoke test), SAT-16 / SAT-17 (VZ-06).
* ✋ No script (runbook + evidence):
  * SAT-20 / SAT-21: run the Part 11 runbooks with evidence (NHC paused for the window).
  * SAT-25 (strategy §11.5, **NEW**): steady RBD write load on Nodes 4–6, then live-migrate VMs off one worker at the configured parallelism. Pass: migrations use `migration-network`; per-node outbound migration traffic within the VZ-01 cap; no OSD marked down; hosted etcd fsync p99 < 10 ms; Ceph client p99 latency within the limit the owner sets before the test.
  * SAT-26 (strategy §11.4, **NEW**): power off (no drain) the master that runs Quay PostgreSQL and the ACS Central DB. Pass: after `NHC_UNHEALTHY_SEC` (300 s) SNR fences it and the out-of-service taint is applied; the database pods start on another master with the same RBD volumes; Quay serves pulls and ACS Central answers; record power-off → Quay ready. Repeat once with NHC paused using the manual out-of-service runbook (Part 11). Needs PL-10.
* Fixes carried from the review: D1–D9, S2–S6 (S1 retired with the Model 2 mon-timeout).

## 10.1. SAT-13 — Ceph Health Record
> Strategy §12 SAT-13. Runs the ceph CLI inside the `rook-ceph-operator` pod (ODF KCS method, config and admin keyring under `/var/lib/rook/openshift-storage/`). No toolbox is deployed.

**Step:** SAT-13 · **Type:** 🔍 read-only · **Needs:** VZ-06 · **Time:** 1 min · **Undo:** —

### A. Run ([sat-13-ceph.sh](./scripts/sat-13-ceph.sh))
```bash
bash ~/opp-hub/sop/sat-13-ceph.sh
```

### B. Reference Output
* No manifest. Evidence (the SAT record): `~/opp-hub/evidence/SAT-13/ceph-status.txt`, `ceph-status.json`, `osd-tree.txt`, `osd-tree.json`

### C. Pass Criteria
* `PASS Ceph HEALTH_OK`
* `PASS OSDs: 9 total, 9 up, 9 in (3 × OSD_PER_NODE = 9)`
* `PASS node-4: 3 OSDs` (same for node-5, node-6)
* `==> PASS SAT-13`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `Ceph HEALTH_WARN: …` | The checks are listed in the line and in `ceph-status.txt`. Fix (OD-03 failure rows), then re-run |
| `OSDs: 9 total, 8 up, 8 in …` / `node-5: 2 OSDs …` | `osd-tree.txt` names the down OSD. Check its LSO PV and the node (OD-01, OD-02) |
| `ceph status failed in deploy/rook-ceph-operator …` | The CLI paths differ in this ODF release. Run `ceph status` by hand per the ODF KCS, save it as the record, fix the script |

## 10.2. SAT-24 — Hosted etcd WAL fsync Under Load
> Strategy §12 SAT-24, §9.2, Appendix I. The p99 is taken over **every** fsync in the window (histogram `increase` over T0 → now, at most 24 h, at least 1 h), per member. The script cannot see whether load ran: the window must include the hosted cluster's test load, and the owner states it in the SAT record. The load profile is open (strategy OI-17: proposal about 1 h of hosted-cluster API churn, for example kube-burner `cluster-density-v2`, plus a steady RBD write load on Nodes 4–6); until it is decided, a SAT-24 PASS has no agreed load behind it.

**Step:** SAT-24 · **Type:** 🔍 read-only · **Needs:** VZ-06, ≥ 1 h of SAT-HOLD with load · **Time:** 1 min · **Undo:** —

### A. Run ([sat-24-hosted-etcd.sh](./scripts/sat-24-hosted-etcd.sh))
```bash
bash ~/opp-hub/sop/sat-24-hosted-etcd.sh
```

### B. Reference Output
* No manifest. Evidence: `~/opp-hub/evidence/SAT-24/query.promql`, `p99-per-member.json`, `p99.txt`

### C. Pass Criteria
* `INFO load window: last 24h (SAT-HOLD T0 <UTC>) …`
* `PASS hosted etcd: 3 members Running in clusters-guest1`
* `PASS etcd-0: p99 WAL fsync 4.00 ms over 24h` (same for etcd-1, etcd-2)
* `==> PASS SAT-24`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `etcd-2: p99 WAL fsync 12.00 ms over 24h (want < 10 ms; Appendix I decision)` | Stop. Keep the evidence. The owner decides the strategy Appendix I fallback (LVMS device class on the reserved worker Disk 3, DEC-19). Not scripted |
| `hub Prometheus returned 0 hosted etcd series …` | `clusters-guest1` is not scraped by platform monitoring (OI-04, see the VZ-06 note). Record it; SAT-24 cannot pass until the series exist |
| `hosted etcd: 2 Running members …` | VZ-06 SAT-16 rows |
| `STOP: SAT-HOLD started less than 1 h ago …` | Wait, with the load running |

## 10.3. SAT-18 — Master Headroom
> Strategy §12 SAT-18, Appendix A (query 4 in the R15 form). Requests ≤ 60 % and p95 24 h usage ≤ 60 % (CPU and memory) on each master, **with** all platform services running. The script first checks the platform namespaces, then runs the four Appendix A gates and saves the per-master values.

**Step:** SAT-18 · **Type:** 🔍 read-only · **Needs:** VZ-06, ≥ 24 h since SAT-HOLD T0 · **Time:** 1 min · **Undo:** —

### A. Run ([sat-18-headroom.sh](./scripts/sat-18-headroom.sh))
```bash
bash ~/opp-hub/sop/sat-18-headroom.sh
```

### B. Reference Output
* No manifest. Evidence: `~/opp-hub/evidence/SAT-18/queries.promql` (the four gates as run), `q1-per-master.json` … `q4-per-master.json`

### C. Pass Criteria
* `INFO SAT-HOLD T0 <UTC> (N h ago)`
* `PASS stackrox: N pods Running/Completed` (also `openshift-logging`, `quay-enterprise`, `open-cluster-management`, `multicluster-engine`, `openshift-gitops`, `openshift-pipelines`)
* `PASS CPU requests ≤ 60 % on all 3 masters (node-1=43.1% node-2=52% node-3=59.99%)`
* `PASS memory requests …`, `PASS p95 24 h CPU usage …`, `PASS p95 24 h memory usage …`
* `==> PASS SAT-18`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `STOP: SAT-HOLD has run N h since T0 … (ready at <UTC>)` | Wait until the time shown |
| `stackrox: not Running: …` / `… no pods (platform service missing)` | SAT-18 only counts with every service up. Fix that service (its Part 8 step), then re-run |
| `p95 24 h memory usage: not ≤ 60 % on all 3 masters (node-2=61%)` | The masters exceed the strategy limit. Owner decision (move a service off the masters, or a written deviation). Do not change the query |
| `… (no series)` | Prometheus has no data for that metric: check the `kube-state-metrics` and `node-exporter` targets |

## 10.4. SAT-23 — Backup Set Off the Cluster + Clock Skew
> Strategy §12 SAT-23, §11.3. Saves the items `oc` can reach to `~/opp-hub/backup/<UTC>/` on the bastion (mode 700): hub etcd snapshot + static resources (`cluster-backup.sh` on node-1), hosted etcd snapshot (`etcd-0`, copied out with `cat`), `guest1-etcd-encryption-key`, every ODF OSD encryption-key Secret, Quay `pg_dump` + `quay-config-bundle`. Checks the two items that need an outside target: the ACS Central backup (`roxctl`, if on `PATH`) and an Enabled RHACM `BackupSchedule` (OADP, external S3). Clock skew < 0.05 s on all 6 nodes. ⚠ The folder holds Secrets, and the hub etcd snapshot holds the `aesgcm` keys (D1-04): treat it as a secret and copy it to the site backup store. NooBaa on this hub is not a valid target.

**Step:** SAT-23 · **Type:** 🔧 writes on the bastion (temporary files on node-1 and in `etcd-0` are removed after the copy) · **Needs:** VZ-06 · **Time:** 10 min · **Undo:** — (delete old backup folders by your retention rule)

### A. Run ([sat-23-backups.sh](./scripts/sat-23-backups.sh))
```bash
bash ~/opp-hub/sop/sat-23-backups.sh --dry-run   # DRY_RUN_RESULT=PENDING
bash ~/opp-hub/sop/sat-23-backups.sh
```

### B. Reference Output
* No manifest. Backup: `~/opp-hub/backup/<UTC>/` (`hub-etcd.tar.gz`, `hosted-etcd-guest1.db`, `guest1-etcd-encryption-key.yaml`, `odf-osd-encryption-keys.json`, `quay-db.sql.gz`, `quay-config-bundle.yaml`, ACS `*.zip`). Evidence (no secrets): `~/opp-hub/evidence/SAT-23/manifest.txt` (sha256), `chrony-<node>.txt`, command logs

### C. Pass Criteria
* `PASS hub etcd snapshot + static resources from node-1`
* `PASS hosted etcd snapshot from clusters-guest1/etcd-0 (…)`
* `PASS hosted secret encryption key guest1-etcd-encryption-key`
* `PASS ODF OSD encryption keys: 9 Secrets`
* `PASS Quay PostgreSQL pg_dump (…)`, `PASS quay-config-bundle Secret`
* `PASS ACS Central backup (….zip)`, `PASS RHACM BackupSchedule Enabled`
* `PASS node-1: clock offset 0.000012 s` (all 6 nodes)
* `==> PASS SAT-23`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `hub etcd backup from node-1 (…; node copy kept in /home/core/backup/sat23-…)` | Read `cluster-backup.txt`. Remove the node copy by hand after the fix (it holds the keys) |
| `hosted etcd snapshot from clusters-guest1/etcd-0 …` | Certificate paths differ in this release: `oc exec -n clusters-guest1 etcd-0 -c etcd -- ls /etc/etcd/tls`, fix the `etcdctl` flags in the script |
| `Quay pg_dump incomplete …` | Read `quay-pgdump.err`: database Deployment name (`quay-enterprise-quay-database`) or the `POSTGRESQL_DATABASE` variable |
| `roxctl not on PATH …` | G-00 checks it: install `roxctl` on the bastion and re-run, or take the backup by hand into the folder |
| `RHACM BackupSchedule absent …` | Needs an external S3 target that this SOP does not create (strategy OI-16). The owner provides it; enable `cluster-backup` in the MultiClusterHub and create the `BackupSchedule`. SAT-23 stays FAIL until then |
| `node-6: clock offset 0.0712 s (want < 0.05 s)` | `chrony-node-6.txt`; NTP sources (G-04) and the node's chrony config |

## 10.5. SAT-14 — Hub etcd Disk Latency Stress
> Strategy §12 SAT-14. `etcd-perf` (fio) runs on each master, one at a time, against a **test directory** on the Disk 3 filesystem (`/var/lib/etcd/sat14-etcd-perf`), removed afterwards. ⚠ Never mount the live `/var/lib/etcd` with `:Z` (it relabels etcd's data): the script mounts only the test directory and disables SELinux labelling for the test container (`--security-opt label=disable`). The test adds a short fsync load on a live etcd disk. Image: `ETCD_PERF_IMAGE` (pin it by digest).

**Step:** SAT-14 · **Type:** 🔧 creates and removes the test directory · **Needs:** VZ-06 · **Time:** 3 min per master · **Undo:** —

### A. Run ([sat-14-etcd-perf.sh](./scripts/sat-14-etcd-perf.sh))
```bash
bash ~/opp-hub/sop/sat-14-etcd-perf.sh --dry-run   # DRY_RUN_RESULT=PENDING
bash ~/opp-hub/sop/sat-14-etcd-perf.sh
```

### B. Reference Output
* No manifest. Evidence: `~/opp-hub/evidence/SAT-14/<node>.txt` (full `etcd-perf` output)

### C. Pass Criteria
* `PASS node-1: p99 fdatasync 2.31 ms` (same for node-2, node-3)
* `==> PASS SAT-14`

### D. Failure Modes

| FAIL Line | Action |
| :--- | :--- |
| `node-2: p99 fdatasync 14.20 ms (want < 10 ms)` | Disk 3 misses the etcd target. Check the drive and its controller mode (H6); owner decision before go-live |
| `node-1: no etcd-perf result (rc=3; …)` | `/var/lib/etcd` is not a mount: Disk 3 partition missing (D0-04) |
| `node-1: no etcd-perf result (rc=125; …)` | Image pull: mirror `ETCD_PERF_IMAGE` for a disconnected site; the pull uses the node's `/var/lib/kubelet/config.json` |

---

# Part 11 — Day-2 Runbooks
**Status:** Pending

* **NHC pause (PL-10, RISK-13):** before any planned master or worker outage, upgrade or MCP rollout, set `spec.pauseRequests` on `nhc-masters` or `nhc-workers` (`oc patch nhc nhc-masters --type merge -p '{"spec":{"pauseRequests":["SAT-20 node-1"]}}'`); remove it (`[]`) when the node is back and healthy. A paused NHC does not remediate anything — keep the window short.
* Master maintenance (strategy §11.1, SAT-20): masters run no Ceph, but their databases are on RBD, so the pre-check needs Ceph `HEALTH_OK` too. Pause `nhc-masters`; drain; expected during the outage: routers 2/3, Prometheus 1/2, Alertmanager 1/2, LokiStack ingesters 1/2 (LVMS local PVs pin them); Quay PG, Clair PG, ACS DBs and `search-postgres` **reschedule** to another master and re-attach their RBD volume (brief restart, allowlisted namespaces only — PL-05); ACM / ACS / GitOps / Pipelines controllers move. Uncordon at `Ready`, check etcd 3/3, remove the pause.
* Worker maintenance (strategy §11.2, SAT-21): pause `nhc-workers` and NodePool auto-repair; drain; check the Rook **host-scoped** `noout` (OI-05) — never a global `noout`; Ceph runs 2/3 and hosted etcd 2/3 for the whole window; VMs migrate over `migration-network` within the VZ-01 cap (watch `bond1` — RISK-12, SAT-25); restore, wait for `HEALTH_OK`, re-enable auto-repair, remove the pause.
* **Manual fencing fallback (strategy §8.10, out-of-service runbook)** — use when NHC/SNR is paused, absent or did not act, and a node is **confirmed powered off** (iLO): `oc adm taint node <node> node.kubernetes.io/out-of-service=nodeshutdown:NoExecute`. Pods with RBD volumes are force-deleted and their VolumeAttachments released, so they start elsewhere. ⛔ Never taint a node that may still be running: two writers on one RBD image corrupt the database. After the node is back and `Ready`: `oc adm taint node <node> node.kubernetes.io/out-of-service-`.
* Unplanned master failure (strategy §11.4, SAT-26): NHC + SNR fence the master after 300 s, then the RBD databases restart on another master. Check `oc get selfnoderemediation -A`, the out-of-service taint and the database pods; if nothing happens after ~10 min, use the manual fallback above.
* Backup set (strategy §11.3, SAT-23) on a schedule, off the cluster. NooBaa on this hub is not a valid target.
* Master Disk 3 replacement (hub etcd, H6); master LVMS disk loss (`lvms-infra` PVs: Prometheus / Alertmanager / LokiStack replicas rebuild from their peers — no database restore, the databases are on RBD); RBD database restore from the §11.3 backups (Quay `pg_dump`, ACS backup) after a Ceph loss; hosted etcd member / PVC recovery on ODF RBD; node replacement; MCP pause practice; worker N+1 headroom (RISK-09); 4.22 → 5.0 upgrade sequencing (strategy Appendix F, OI-08).

---

# Part R — Reset for Repeated Test Installs (Dedicated Hardware Only)
**Status:** Scripted as the G-02 wipe (2.5 D2, `g02-wipe-disks.sh`; fake-`ssh` tested 2026-12-16, never run on hardware). Manual steps below. A full reset script (wipe every disk, power off, archive) was dropped: the installer already rewrites the root disk, and D0-04 wipes master Disk 3 (R16).

## R.1. What Survives a Reinstall

| Disk | At the reinstall | If leftovers stay |
| :--- | :--- | :--- |
| Root disk, all 6 nodes | The Agent-based Installer writes RHCOS fresh and repartitions it (D0-07) | — |
| Other **bootable** disks | The installer zeroes their first 512 bytes so the host boots the install disk (ref 3) | — |
| Master Disk 3 (`ETCD_DEVICE_PATH`) | Wiped by the D0-04 MachineConfig (`wipe_table: true`) | G-02 still requires it clean |
| Worker OSD disks (`WORKER_OSD_PATHS`) + reserved Disk 3 | **Untouched** (not bootable). LSO does not wipe disks | OD-01 (`not Available`); Rook refuses a device "belonging to a different ceph cluster" (refs 1, 4, 5) |
| Master LVMS disks (`MASTER_LVMS_PATHS`) | **Untouched** | OD-05: LVMS uses only clean disks |

G-02 (`g02-check.sh`) reports leftovers as `… not clean` before Day-0.

## R.2. Wipe With the Script (Normal Path)
1. Archive the previous run by hand, before Part 2: `mkdir -p ~/opp-hub/archive/<date> && mv ~/opp-hub/{sop-state.log,install,evidence,cluster-marker} ~/opp-hub/archive/<date>/` (mode 700: it holds the kubeconfig). Then run Part 2 again from G-00.
2. Boot the nodes into the G-02 live ISO (2.5 C). Over a running cluster: `g02-boot.sh --force` (⛔ that cluster is gone).
3. `bash ~/opp-hub/sop/g02-collect.sh` → `… not clean` lines name the disks.
4. G-02 D2: `g02-wipe-disks.sh --dry-run`, then `g02-wipe-disks.sh` (⛔). Per disk it runs the Rook "Zapping Devices" steps (ref 2) and re-checks.
5. `g02-collect.sh` again until `==> PASS G-02`.

## R.3. Manual Wipe (If the Script Cannot Be Used)
On each node in the live ISO (`ssh core@<NODEn_IP>`, then `sudo -i`), for each data disk in R.1 — **never the root disk**:
```bash
DISK=$(readlink -f /dev/disk/by-path/<data-disk-by-path>)
readlink -f /dev/disk/by-path/<NODEn_ROOT_DEVICE_PATH>      # must NOT equal $DISK — stop if it does
lsblk -f "$DISK"; wipefs -n "$DISK"                         # what is on it now
for vg in $(pvs --noheadings -o vg_name "$DISK"* 2>/dev/null | sort -u); do vgchange -an "$vg"; done   # old LVM (LVMS disks)
wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
for g in 0 1 10 100 1000; do dd if=/dev/zero of="$DISK" bs=1K count=200 oflag=direct,dsync seek=$((g * 1024**2)); done   # skip offsets beyond the disk size
blkdiscard "$DISK"                                          # NVMe / SSD
partprobe "$DISK"
lsblk -f "$DISK"; wipefs -n "$DISK"                         # expect: no FSTYPE, no wipefs output
```
* On an installed node (not the live ISO), old Ceph device-mapper entries can hold the disk: `ls /dev/mapper/ceph-* | xargs -I% -- dmsetup remove %` (ref 2), or reboot.
* Then `g02-collect.sh` must show the disk as `clean`.

## R.4. ODF-Only or LVMS-Only Teardown (Keep the Cluster)
Used by the OD-03 / OD-05 undo notes and failure rows. ODF: follow the Red Hat "Uninstalling OpenShift Data Foundation" procedure for the installed version, then wipe each OSD disk with R.3 from `oc debug node/<worker>` → `chroot /host` (include the device-mapper step). LVMS: delete the LVMCluster (OD-05 undo), then R.3 on the master LVMS disks. ⛔ Both destroy the data on those disks.

## R.5. References (Public)
1. Rook, Prerequisites — OSD devices must be "Raw devices (no partitions or formatted filesystems)": <https://rook.io/docs/rook/latest/Getting-Started/Prerequisites/prerequisites/>
2. Rook, Cleanup — "Zapping Devices" (the R.3 commands): <https://rook.io/docs/rook/latest/Storage-Configuration/ceph-teardown/> (source: <https://github.com/rook/rook/blob/master/Documentation/Storage-Configuration/ceph-teardown.md>)
3. Assisted / Agent-based Installer formats only **bootable** disks (first 512 bytes): <https://github.com/openshift/assisted-installer/issues/268>; Red Hat KCS 6979307: <https://access.redhat.com/solutions/6979307>
4. Rook issue #15523 — a redeploy wipes only the boot device, so OSD disks from the old cluster are refused: <https://github.com/rook/rook/issues/15523>. Its result, the Rook option `wipeDevicesFromOtherClusters`, is **not** used here: not shown to be exposed by ODF, and a follow-up reports it skips encrypted (LUKS) devices, which these OSDs are.
5. Red Hat Customer Portal discussion — "failed to get device already provisioned by ceph-volume raw: osd.1: belonging to a different ceph cluster": <https://access.redhat.com/discussions/27a06121-f7a2-4b45-9b1f-369903663405>

---

# Appendix A — OCP 5 Compatibility Seams

* See [ocp5-compat-seams.md](./ocp5-compat-seams.md) and strategy Appendix F (4.22 → 5.0 readiness gate).

# Appendix B — Deviations from the Guiding Design

The guiding design is [strategy.md](./strategy.md) (Rev 8.2, Model 1). Rows are SOP additions or choices the strategy does not state. Nothing here changes Model 1 placement (Nodes 1–3 master + infra + RBD client, Nodes 4–6 worker / hypervisor / all of ODF). Superseded Model 2 deviations (Rev 6 B-01…B-29) are in the pre-rebase backup only.

| # | Strategy Rev 8.2 | This SOP | Why | Ref |
| :--- | :--- | :--- | :--- | :--- |
| B-01 | Example values (by-path paths, `OSD_PER_NODE`, sizes) | Parameters measured at G-02 (SAT-02); one params file | One source of truth; H7 (NVMe may show as SCSI by-path) | G-02, DEC-11 |
| B-02 | Same disk layout on every node of a role | A per-node difference in by-path or disk count is a G-02 deviation that stops the run until the owner accepts it | LVMS `deviceSelector.paths` and the single OSD `LocalVolume` (B-25) assume identical nodes | G-02, OD-01, OD-05 |
| B-03 | Embedded YAML and commands | Scripts in `scripts/`, one paste-ready line per step, `--dry-run`; generated files shown as Reference Output | Copy-paste execution | DEC-11 |
| B-04 | SAT-01 not used; OI-02 / OI-07 / OI-10 open items | G-01 records the three written Red Hat confirmations; OI-02 DENIED stops the build | The build depends on them | G-01, DEC-13 |
| B-05 | — | G-02 live-ISO discovery with automatic `bond0`, LACP / jumbo mesh, NTP from the nodes | Catch switch and disk issues before Day-0 (GAP-02) | G-02, G-04 |
| B-06 | Master KubeletConfig at Day-0 | Same file at Day-0 (D0-04) plus a D1-03 check with a Day-1 fallback and OI-01 evidence | Proves the reservation took effect | D0-04, D1-03 |
| B-07 | Namespaces in strategy §7.1 | Created in D1-02 with a cluster Scheduler `defaultNodeSelector: node-role.kubernetes.io/worker=` and `openshift.io/node-selector: ""` on platform namespaces, including `openshift-storage` (no default tolerations there, so Ceph cannot reach masters) | Anything without placement lands on the workers, never on the masters | D1-02, B2 |
| B-08 | Tolerations `master` + `control-plane` | SOP adds `node-role.kubernetes.io/infra` as a third key (`infra_tol`, `OP_INFRA_CONFIG`) | Harmless superset; covers a future infra taint | D1-02, OP-04, Part 8 |
| B-09 | NMState CR without spec | NMState CR tolerates `master` + `control-plane` so the handler runs on all 6 nodes | `whereabouts-shim` and NNCE status need a handler on every node | SN-01 |
| B-10 | StorageCluster `placement.all` node affinity | Storage-node `nodeAffinity` repeated on `mds`, `rgw`, `csi-provisioner`, `noobaa-core` | A component key may replace `all` instead of merging (not verified on 4.22) | OD-03 |
| B-11 | §7.4: LVMCluster before the storage network | OD-05 after OD-04 | One step enforces both default StorageClasses; disjoint nodes and disks, so the order is harmless | OD-05 |
| B-12 | Multus validation and SAT-10 named | SN-04 Rook `multus validation` with `otherDaemonsPerNode: 20`; SN-05 two probe DaemonSets for the 3 × 3 matrix | Gap fill (GAP-03, GAP-04) | SN-04, SN-05 |
| B-13 | SAT-04 role audit | D1-01 also fails on label overlap (a master with worker / storage / HCP labels, a worker with infra) | Catches mislabels before operators install | D1-01 |
| B-14 | — | SAT-HOLD T0 stamped at the first SAT-16 pass (VZ-06) | Fixes the start of the SAT-18 / SAT-24 soak | VZ-06 |
| B-15 | `quay-config-bundle` is a prerequisite | Minimal bundle (`SUPER_USERS`, `FEATURE_USER_INITIALIZE`) created only if absent, never overwritten | Without it the QuayRegistry fails | PL-04 |
| B-16 | MultiClusterHub, HyperShift add-on and HyperConverged in §8 | Applied in Part 9 where they are used | Order (B7) | VZ-01, VZ-04 |
| B-17 | — | VZ-04 annotates ACM / MCE namespaces as they appear and recycles Pending pods that got the worker selector | Namespaces created after the Scheduler default (B2) | VZ-04 |
| B-18 | HostedCluster example: pinned release, Secrets `pull-secret` / `ssh-key`, nodeSelector hypervisor | Hub release read at run time (or `GUEST_RELEASE_IMAGE`) + support check; `<guest>-pull-secret` / `<guest>-ssh-key`; nodeSelector `hypershift.openshift.io/control-plane: "true"` (same Nodes 4–6) | DEC-09; more than one guest; §4.0 C | VZ-05 |
| B-19 | §8.5 / §6.1D: `migration-network` on `bond1.230` with a cap (DEC-20) | SN-02 creates `bond1.230` (worker NNCP); VZ-01 only verifies it is up, creates the NAD and **refuses** a plan that breaks the cap rule (`MIGRATION_BW_PER_MIGRATION` × `MIGRATION_PARALLEL_NODE` ≤ 40 % of `BOND1_LINK_GBPS`) or overlaps a CIDR | One owner per interface; the cap is enforced, not just documented (RISK-12) | SN-02, VZ-01 |
| B-20 | External Watchdog recommended | PL-03 renders and verifies the receiver when `WATCHDOG_WEBHOOK_URL` is set | M9 | PL-03 |
| B-21 | Pass criteria only | Extra readiness probes: OD-04 / OD-05 PVC smoke tests, VZ-03 per-worker RBD sync-write probe (INFO) | Fail early, before the SAT gates | OD-04, OD-05, VZ-03 |
| B-22 | Rook Multus validation not detailed for client-only nodes | SN-04 adds a `rbd-client-masters` nodeType (masters: client daemons only, no OSDs) | The masters reach the public network as RBD clients | SN-04 |
| B-23 | §6.2D: Driver CR `spec.nodePlugin.tolerations` (KCS 7144083; OI-13 closed; the 4.22 cephcsi bundle CRD has the field and no `nodeAffinity`) | OD-04 merges the master tolerations into the existing list (a merge patch replaces lists), holds `OD_SAT12_HOLD_SEC` (120 s) and re-reads the Driver CR; adds an RBD smoke test that mounts on one master and one worker | On-target proof for SAT-12; keeps tolerations ODF already set | OD-04 |
| B-24 | One NNCP per node | NNCP name `bond1-net-<node>`; the worker NNCP also carries `bond1.230` | One object owns all of a node's `bond1` config | SN-02 |
| B-25 | §6.2B `LocalVolume` by path | One `LocalVolume` (`local-nvme-osd`) for all three workers; script renamed `od-02-lvs.sh` → `od-02-localvolume.sh` | Same by-paths proven at G-02 (B-02) | OD-02 |
| B-26 | §7.4: NHC/SNR before Quay | Part 8 order PL-01…PL-04, PL-06…PL-09, **PL-10**, then **PL-05 last** | Remediation is armed only once the masters carry their final load; the audit covers every service | Part 8 |
| B-27 | §7.4: LVMCluster before the storage network | OD-05 enforces `ocs-storagecluster-ceph-rbd` as the only default **after** LVMS and before PL-04; PL-04 refuses to create the QuayRegistry otherwise | Quay's managed PVCs take the default at creation (DEC-18) | OD-05, PL-04 |
| B-28 | §8.10 fencing | PL-10 is ⛔ approval-gated | SNR reboots nodes; arming it is an operator decision (RISK-13) | PL-10 |
| B-29 | §8.6 Central CR | Classic StackRox Scanner (`scanner.analyzer`, `scanner.db`) gets the infra placement; **SecuredCluster** not scripted (✋ init bundle) | The strategy CR omits the scanner; `stackrox` has no namespace placement | PL-06 |
| B-30 | §8.7 LokiStack + ClusterLogForwarder | `storage.tls` uses the `openshift-service-ca.crt` ConfigMap; collector ServiceAccount + three ClusterRoleBindings | Loki must trust the NooBaa endpoint; Logging 6 needs the SA and bindings | PL-07 |
| B-31 | §8.4 Search CR with `dbStorage` | VZ-04 merge-patches the operator-created `search-v2-operator` and reads `spec.dbStorage` back | The Search CRD is created by the MCH at run time, so the offline 4.22 bundle check (OI-14 closed) cannot cover it; VZ-04 reads it back | VZ-04 |
| B-32 | OI-11 closed as owner-accepted risk | G-01 takes an optional `OI11=ACCEPTED\|CONFIRMED\|PENDING` argument (default ACCEPTED); G-07 passes ACCEPTED or CONFIRMED, INFO on PENDING | The run record shows whether OI-11 rests on Red Hat or on the owner | G-01, G-07 |
| B-33 | — | Upgrading a v0.4 (Rev 8.1) cluster: moving Quay PG / Clair PG from `lvms-infra` to RBD and freeing worker Disk 3 from the LocalVolumeSet is **not scripted** (backup/restore, Part R) | Data migration, site-specific | OD-02, OD-05 |
| B-34 | §1 / §7.2 channels (OI-14 closed) | `CH_LOKI` / `CH_LOGGING` = `stable-6.7` (was the placeholder `stable-6.x`, which no catalog offers); rendered OperatorGroup files carry a "do not apply by hand" header; PL-07 failure row for the Loki schema webhook | Checked against `redhat-operator-index:v4.22` (2026-12-15) and the CRD schemas of its head bundles; OP-01 would have failed on `stable-6.x`. Webhook behaviour seen on CRC 5.0.0 (R9) | OP-01, OP-02, PL-07 |
| B-35 | §8.4 local-cluster add-ons; §8.8 / §8.9 console | VZ-04 step 2b: AddOnDeploymentConfig `hub-addon-infra-placement` referenced by every local-cluster add-on except `hypershift-addon` (R11). PL-08 / PL-09 enable `gitops-plugin` / `pipelines-console-plugin` (R12) | Add-on agents got the infra selector without the master tolerations, and CLI installs leave console plugins off; both seen on CRC 5.0.0 (ACM 5.0.1, GitOps / Pipelines `latest`). `hcp-cli-download` has no `nodeSelector`, so namespace `multicluster-engine` gets `node-role.kubernetes.io/infra=` (VZ-04 step 3b, R11) | VZ-04, PL-08, PL-09 |

# Appendix C — Risk Register

* Design risks: strategy Appendix D, RISK-02…RISK-13 (owners signed there). Most relevant to this SOP: RISK-03 (hosted etcd and now the master databases share fate with Ceph — SAT-24, alert, fallback not scripted), RISK-07 (**narrowed** in Rev 8.2: the single-replica databases are on RBD; left are Prometheus / Alertmanager / LokiStack at one replica less during a master outage, and RBD failover after a crash depends on fencing — SAT-26), RISK-08 (master `bond0` carries etcd raft, routers and Quay), RISK-10 (LVMS + ODF support, OI-02), **RISK-11** (`krbd` on masters that also run hub etcd and the API — mitigations: namespace allowlist in PL-05, `MasterIOPressureHigh` in PL-03; node-plugin procedure per KCS 6110221 / 7144083; Multus client part owner-accepted, OI-11 closed), **RISK-12** (Ceph public traffic and live migration share `bond1` — VZ-01 cap, SAT-25, OI-12), **RISK-13** (SNR may reboot a partitioned master — NHC pause, PL-10 approval, OI-15).
* SOP risks:
  * Live migration: the VZ-01 cap (512 Mi × 2 ≈ 8.6 Gbit/s on 25G) is a per-node outbound limit, not a reservation; Ceph and migration still compete on `bond1` (RISK-12).
  * Fencing (PL-10): SNR agent tolerations, watchdog on DL385 Gen11 RHCOS and NHC behaviour on control-plane nodes are unverified (OI-15); keep the manual out-of-service runbook (Part 11) ready.
  * Operator names, channels and CR fields for the seven new operators were checked offline against the 4.22 index and its bundle CRDs (OI-14 closed, 2026-12-15). Channel heads move: OP-01 re-checks on the day; the Search and AddOnDeploymentConfig patches are only checked by the VZ-04 read-back.
  * `LOKI_SCHEMA_EFFECTIVE_DATE` must not change after PL-07: the Loki webhook rejects schema edits on an existing LokiStack (R9).
  * OP-04 patches **every** Subscription in `openshift-operators` (Pipelines lives there), including pre-existing global operators.
  * Fallbacks are not scripted: hosted etcd on LVMS (Appendix I) and LSO `LocalVolume` for infra PVCs (RISK-10).
  * No `startingCSV` (strategy §7.2): if a channel head moves between OP-01 and OP-03, OP-03 refuses the InstallPlan (fail-closed). Re-run OP-01.
  * `HostedEtcdFsyncLatencyHigh` needs the hosted etcd pods scraped by platform Prometheus (OI-04).
  * Part 10 / 11 scripts (SAT-13 record, SAT-14, SAT-18, SAT-20, SAT-21, SAT-23, SAT-24, SAT-25, SAT-26) do not exist yet.
  * The scripts have not been re-run against a cluster or a fake-`oc` harness since the v0.4 rebase to Model 1; v0.5 changes were checked by `bash -n`, `shellcheck` and `--dry-run` renders only.

# Appendix D — Troubleshooting

* Pending. Day-0 items are under each step's Failure Modes.
