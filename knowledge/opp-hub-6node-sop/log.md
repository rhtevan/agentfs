# Directory Update Log

<!-- Append-only. Newest entries at top. -->

## 2026-12-23 19:21
- Removed stale log.md.lock (locks now in /tmp/agentfs-locks-$UID, agentfs-setup f927358) (knowledge/opp-hub-6node-sop/log.md.lock)

## 2026-12-16 16:15
- strategy Rev 8.2 errata: Appendix J.1 validation status (known limits) (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-16 16:09
- Catalog: G-00 roxctl (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- roxctl wording (knowledge/opp-hub-6node-sop/sop.md)
- G-00 roxctl; SAT-23 OI-16, SAT-24 OI-17 references (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-16 16:08
- G-00 checks roxctl (SAT-23) (knowledge/opp-hub-6node-sop/scripts/g00-tools.sh)
- Errata row names §7.1 (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-16 16:07
- Errata: multicluster-engine annotation in §7.1 (knowledge/opp-hub-6node-sop/strategy.md)
- Rev 8.2 errata: R11/R12/R13 text, OI-16/OI-17, revision row (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-16 16:03
- index: findings R1-R16 (knowledge/opp-hub-6node-sop/index.md)
- R16: data-disk leftovers on repeated installs (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-16 16:02
- Catalog: g02-wipe-disks replaces r-01-reset (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- G-02 D2 wipe step; Part R rewritten: manual wipe + public references (R16) (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-16 16:00
- New G-02 wipe (⛔ opt-in, Rook zap steps) for repeated installs (knowledge/opp-hub-6node-sop/scripts/g02-wipe-disks.sh)

## 2026-12-16 15:59
- Removed R-01 reset (installer + G-02 wipe replace it) (knowledge/opp-hub-6node-sop/scripts/r-01-reset.sh)

## 2026-12-16 15:40
- index: Parts 1-10 + R written, 67 scripts (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-16 15:39
- Catalog: Part 10 + Part R scripts, 67 total (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- Part 10 SAT-13/24/18/23/14 steps + Part R R-01 (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-16 15:37
- SAT-23: key count display (knowledge/opp-hub-6node-sop/scripts/sat-23-backups.sh)

## 2026-12-16 15:36
- SAT-18: 2-decimal percentages (knowledge/opp-hub-6node-sop/scripts/sat-18-headroom.sh)

## 2026-12-16 15:35
- R-01: SC2087 intent comment (knowledge/opp-hub-6node-sop/scripts/r-01-reset.sh)
- New R-01 reset script (Part R, ⛔) (knowledge/opp-hub-6node-sop/scripts/r-01-reset.sh)

## 2026-12-16 15:33
- Add ETCD_PERF_IMAGE (SAT-14) to params example (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- New SAT-14 hub etcd-perf script (test dir, no :Z) (knowledge/opp-hub-6node-sop/scripts/sat-14-etcd-perf.sh)

## 2026-12-16 15:32
- New SAT-23 backup set + clock skew script (knowledge/opp-hub-6node-sop/scripts/sat-23-backups.sh)

## 2026-12-16 15:31
- New SAT-18 master headroom script (App A PromQL) (knowledge/opp-hub-6node-sop/scripts/sat-18-headroom.sh)

## 2026-12-16 15:30
- New SAT-24 hosted etcd p99 WAL fsync script (knowledge/opp-hub-6node-sop/scripts/sat-24-hosted-etcd.sh)
- New SAT-13 Ceph health record script (knowledge/opp-hub-6node-sop/scripts/sat-13-ceph.sh)
- pl-lib: prom_json helper for SAT evidence (knowledge/opp-hub-6node-sop/scripts/pl-lib.sh)

## 2026-12-16 15:23
- dir moved to scripts/tests (knowledge/opp-hub-6node-sop/tests)

## 2026-12-16 15:22
- new dir: gate unit test (knowledge/opp-hub-6node-sop/scripts/tests)
- index: gate test entry (knowledge/opp-hub-6node-sop/index.md)
- gate unit test, 16 cases (milestone step 3) (knowledge/opp-hub-6node-sop/scripts/tests/sop-lib-gates.test.sh)

## 2026-12-16 15:21
- moved to scripts/tests/ (knowledge/opp-hub-6node-sop/tests/sop-lib-gates.test.sh)

## 2026-12-16 15:20
- gate unit test, 16 cases (milestone step 3) (knowledge/opp-hub-6node-sop/tests/sop-lib-gates.test.sh)
- index: gate test entry (knowledge/opp-hub-6node-sop/index.md)
- gate unit test, 16 cases (milestone step 3) (knowledge/opp-hub-6node-sop/tests/sop-lib-gates.test.sh)

## 2026-12-16 15:19
- index: gate test entry (knowledge/opp-hub-6node-sop/index.md)
- gate unit test, 16 cases (milestone step 3) (knowledge/opp-hub-6node-sop/tests/sop-lib-gates.test.sh)

## 2026-12-16 15:12
- R1–R15 (knowledge/opp-hub-6node-sop/index.md)
- R15 App A Q4 per-node aggregation (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-16 15:11
- App A Q4: avg by (instance) (CRC PromQL check, R15) (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-16 15:04
- R14: ocs-tls-profiles in OP_DEP_ALLOW (CRC-JSON finding F1) (knowledge/opp-hub-6node-sop/index.md)
- R14: ocs-tls-profiles in OP_DEP_ALLOW (CRC-JSON finding F1) (knowledge/opp-hub-6node-sop/review-findings.md)
- R14: ocs-tls-profiles in OP_DEP_ALLOW (CRC-JSON finding F1) (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-16 15:03
- R14: ocs-tls-profiles in OP_DEP_ALLOW (CRC-JSON finding F1) (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)

## 2026-12-16 14:59
- strategy: spell out abbreviations at first use + Appendix K Abbreviations (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-16 14:55
- R13: GitopsService nodeSelector reaches gitops-plugin (CRC-JSON check finding) (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-16 14:54
- R13: GitopsService nodeSelector reaches gitops-plugin (CRC-JSON check finding) (knowledge/opp-hub-6node-sop/review-findings.md)
- R13: GitopsService nodeSelector reaches gitops-plugin (CRC-JSON check finding) (knowledge/opp-hub-6node-sop/sop.md)
- R13: GitopsService nodeSelector reaches gitops-plugin (CRC-JSON check finding) (knowledge/opp-hub-6node-sop/scripts/pl-08-gitops.sh)

## 2026-12-16 14:46
- VZ-04: init addons-skipped.txt (F3, CRC JSON check) (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)

## 2026-12-16 13:51
- R11 fixed-in-SOP: MCE operator correction, hcp-cli-download namespace selector (knowledge/opp-hub-6node-sop/review-findings.md)
- VZ-04 R11: multicluster-engine infra selector, hcp-cli-download step 3b, failure rows, B-35 (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-16 13:50
- VZ-04 R11: multicluster-engine namespace infra selector + hcp-cli-download check (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)

## 2026-12-15 22:53
- R11/R12 findings, seam 9 MCE 5.0 v1beta1, ACM pod-count note, index R1-R12 (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-15 22:52
- R11/R12 findings, seam 9 MCE 5.0 v1beta1, ACM pod-count note, index R1-R12 (knowledge/opp-hub-6node-sop/strategy.md)
- R11/R12 findings, seam 9 MCE 5.0 v1beta1, ACM pod-count note, index R1-R12 (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)

## 2026-12-15 22:51
- R11/R12 findings, seam 9 MCE 5.0 v1beta1, ACM pod-count note, index R1-R12 (knowledge/opp-hub-6node-sop/review-findings.md)
- SOP: VZ-04 step 2b add-on placement ADC (R11), PL-08/PL-09 console plugins (R12), App B B-35 (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 22:50
- PL-09: R12 enable pipelines-console-plugin console plugin (JSON-patch append) (knowledge/opp-hub-6node-sop/scripts/pl-09-pipelines.sh)

## 2026-12-15 22:49
- PL-08: R12 enable gitops-plugin console plugin (JSON-patch append) (knowledge/opp-hub-6node-sop/scripts/pl-08-gitops.sh)
- VZ-04: R11 add-on placement ADC hub-addon-infra-placement + spec.configs on local-cluster add-ons before B2 check (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)

## 2026-12-15 20:36
- OI-14 closed; findings R1-R10 (knowledge/opp-hub-6node-sop/index.md)
- DEC-22 note: names/channels checked vs 4.22 index (OI-14 closed) (knowledge/opp-hub-6node-sop/design-decisions.md)
- R6 fixed (OI-14 closed); R9 Loki schema webhook; R10 OperatorGroup by-hand hazard (knowledge/opp-hub-6node-sop/review-findings.md)
- CRC 5.0.0 observations: seams 3/7/8/10 updated, seam 12 OLM v0 still served (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)

## 2026-12-15 20:35
- OI-14 closed: OP-01 notes, stable-6.7 reference output, OG by-hand warning, PL-07 Loki schema failure row, B-23/B-31 updated, B-34 added, App C (knowledge/opp-hub-6node-sop/sop.md)
- OI-14 closed (4.22 index + bundle CRD check); stable-6.7; OI-13 schema evidence; 8.2 errata (knowledge/opp-hub-6node-sop/strategy.md)
- Comment: op_rows names/channels checked vs 4.22 index (OI-14 closed) (knowledge/opp-hub-6node-sop/scripts/op-lib.sh)
- Rendered OperatorGroup files carry a 'never oc apply by hand' header (TooManyOperatorGroups, R10) (knowledge/opp-hub-6node-sop/scripts/op-02-subscribe.sh)

## 2026-12-15 20:34
- OI-14 closed: CH_LOKI/CH_LOGGING stable-6.7 (was placeholder stable-6.x); channels checked vs 4.22 index; LOKI_SCHEMA_EFFECTIVE_DATE never-change note (R9) (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)

## 2026-12-15 19:30
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/scripts/g07-go.sh)
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/scripts/g01-record.sh)

## 2026-12-15 19:29
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/index.md)
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-15 19:28
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/design-decisions.md)
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/sop.md)
- OI-11 closed as owner-accepted risk (Option A, RISK-11); G-01 OI11=ACCEPTED default (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 19:18
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/scripts/pl-05-placement.sh)

## 2026-12-15 19:17
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/scripts/od-03-storagecluster.sh)
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-15 19:16
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/design-decisions.md)
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/sop.md)
- OI-13 closed, OI-11 narrowed to the Multus client part (KCS 6110221, 7144083, 6408481); OD-04 merges existing Driver tolerations (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 18:59
- references updated for od-02-localvolume.sh rename (knowledge/opp-hub-6node-sop/review-findings.md)
- references updated for od-02-localvolume.sh rename (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- references updated for od-02-localvolume.sh rename (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 18:58
- renamed to od-02-localvolume.sh (knowledge/opp-hub-6node-sop/scripts/od-02-lvs.sh)
- OD-02 script renamed from od-02-lvs.sh (creates a LocalVolume) (knowledge/opp-hub-6node-sop/scripts/od-02-localvolume.sh)

## 2026-12-15 17:57
- bundle index: v0.5, Rev 8.2 Model 1, DEC-16..23 (knowledge/opp-hub-6node-sop/index.md)
- ocp5 seams: Driver CR and fencing seams, Rev 8.2 (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)

## 2026-12-15 17:56
- review-findings Rev 8.2: B4/N3/N4/N5/N8 updated, R1-R8 added (knowledge/opp-hub-6node-sop/review-findings.md)
- scripts-catalog v0.5: 61 scripts, PL-06..PL-10, Rev 8.2 descriptions, test note (knowledge/opp-hub-6node-sop/scripts-catalog.md)

## 2026-12-15 17:54
- SOP v0.5 for strategy Rev 8.2 (Model 1): hybrid master storage, ODF on workers, RBD default, migration network, fencing, PL-06..PL-10, SAT-25/26, App B/C (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 17:41
- Rev 8.2 Model 1: vz-03-hcp-etcd-sc.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/vz-03-hcp-etcd-sc.sh)
- Rev 8.2 Model 1: vz-02-metallb.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/vz-02-metallb.sh)
- Rev 8.2 Model 1: d1-01-labels.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/d1-01-labels.sh)
- Rev 8.2 Model 1: d0-04-manifests.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/d0-04-manifests.sh)

## 2026-12-15 17:40
- Rev 8.2 Model 1: g01-record.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/g01-record.sh)
- Rev 8.2 Model 1: g07-go.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/g07-go.sh)
- Rev 8.2 Model 1: g02-collect.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/g02-collect.sh)
- Rev 8.2 Model 1: g02-check.sh (reserved Disk 3 / master bond1 / OI-11 / RBD default) (knowledge/opp-hub-6node-sop/scripts/g02-check.sh)

## 2026-12-15 17:38
- VZ-06: DEC-20 migration network read-back (knowledge/opp-hub-6node-sop/scripts/vz-06-audit.sh)
- VZ-04 Rev 8.2: Search CR dbStorage on RBD + search-postgres checks (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)

## 2026-12-15 17:37
- VZ-01 Rev 8.2: migration-network NAD on bond1.230, required VLAN, cap check, RBD default (knowledge/opp-hub-6node-sop/scripts/vz-01-hyperconverged.sh)

## 2026-12-15 17:34
- Rev 8.2 new step pl-10-fencing.sh (knowledge/opp-hub-6node-sop/scripts/pl-10-fencing.sh)

## 2026-12-15 17:33
- Rev 8.2 new step pl-09-pipelines.sh (knowledge/opp-hub-6node-sop/scripts/pl-09-pipelines.sh)
- Rev 8.2 new step pl-08-gitops.sh (knowledge/opp-hub-6node-sop/scripts/pl-08-gitops.sh)
- Rev 8.2 new step pl-07-logging.sh (knowledge/opp-hub-6node-sop/scripts/pl-07-logging.sh)
- Rev 8.2 new step pl-06-acs.sh (knowledge/opp-hub-6node-sop/scripts/pl-06-acs.sh)

## 2026-12-15 17:30
- Rev 8.2 SAT-08: ODF on workers, RBD-on-master allowlist (knowledge/opp-hub-6node-sop/scripts/pl-05-placement.sh)

## 2026-12-15 17:28
- Rev 8.2 rename (knowledge/opp-hub-6node-sop/scripts/pl-02-monitoring.sh)
- Rev 8.2 MasterIOPressureHigh / Quay on RBD (knowledge/opp-hub-6node-sop/scripts/pl-04-quay.sh)
- Rev 8.2 MasterIOPressureHigh / Quay on RBD (knowledge/opp-hub-6node-sop/scripts/pl-03-alerting.sh)

## 2026-12-15 17:27
- Rev 8.2 RBD default, LVMS default false (knowledge/opp-hub-6node-sop/scripts/od-05-lvms.sh)
- Rev 8.2 RBD default, LVMS default false (knowledge/opp-hub-6node-sop/scripts/od-03-storagecluster.sh)

## 2026-12-15 17:26
- simplify master pod filter (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)
- Rev 8.2 RBD node plugin 6/6 via Driver CR, master smoke test (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)

## 2026-12-15 17:25
- Rev 8.2 Disk 3 reserved, LocalVolume by path (knowledge/opp-hub-6node-sop/scripts/od-02-lvs.sh)

## 2026-12-15 17:24
- Rev 8.2 Disk 3 reserved, LocalVolume by path (knowledge/opp-hub-6node-sop/scripts/od-01-lvd.sh)

## 2026-12-15 17:23
- Rev 8.2 masters as RBD clients (knowledge/opp-hub-6node-sop/scripts/sn-05-net-sat.sh)
- Rev 8.2 masters as RBD clients (knowledge/opp-hub-6node-sop/scripts/sn-04-multus-validate.sh)

## 2026-12-15 17:22
- Rev 8.2 bond1 on all nodes (knowledge/opp-hub-6node-sop/scripts/sn-02-nncp.sh)
- Rev 8.2 bond1 on all nodes (knowledge/opp-hub-6node-sop/scripts/sn-01-nmstate.sh)

## 2026-12-15 17:21
- Rev 8.2 operators/namespaces (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)
- Rev 8.2 operators/namespaces (knowledge/opp-hub-6node-sop/scripts/op-04-placement.sh)
- Rev 8.2 operators/namespaces (knowledge/opp-hub-6node-sop/scripts/op-02-subscribe.sh)

## 2026-12-15 17:20
- Rev 8.2 operators/namespaces (knowledge/opp-hub-6node-sop/scripts/op-lib.sh)

## 2026-12-15 17:19
- Rev 8.2: master bond1 cabling, VLAN 230 (knowledge/opp-hub-6node-sop/templates/g05-attestation.md.tmpl)

## 2026-12-15 17:18
- Rev 8.2 params: shims 1-3, reserved Disk 3, migration VLAN + cap, new channels (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- Rev 8.2: master bond1 shim, worker Disk 3 reserved, LocalVolume by path, migration VLAN (knowledge/opp-hub-6node-sop/hardware-spec.md)

## 2026-12-15 17:17
- Move OQ-1 after DEC-23 (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-15 17:16
- Rev 8.2: DEC-16..23, DEC-13/14/15 amended (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-15 16:43
- Rev 8.2: hybrid master storage, ODF on workers, Disk 3 reserved, migration VLAN, fencing, new platform services (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 02:54
- sop.md test record: shellcheck baseline wording (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 02:53
- bundle index: v0.4 Model 1-CI status, file descriptions (knowledge/opp-hub-6node-sop/index.md)
- ocp5 seams: fix SOP §4.0 anchor, link strategy App F (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)

## 2026-12-15 02:52
- review-findings re-assessed for Model 1-CI (B1/B4/B5 etc., new N1-N8) (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-15 02:51
- scripts-catalog rebased to Model 1-CI (od-05, pl-05-placement, 56 scripts) (knowledge/opp-hub-6node-sop/scripts-catalog.md)

## 2026-12-15 02:50
- sop.md rebased to strategy Rev 8.1 Model 1-CI (Parts 7-11, R, Appendices A-C) (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 02:46
- sop.md rebase: Part 7 OD-03..OD-05, Part 8 (in progress) (knowledge/opp-hub-6node-sop/sop.md)
- VZ-02: MetalLB controller on workers per strategy §9.1 (Model 1-CI) (knowledge/opp-hub-6node-sop/scripts/vz-02-metallb.sh)

## 2026-12-15 02:43
- Rebase sop.md to strategy Rev 8.1 Model 1-CI (Parts 1-7.2, in progress) (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 02:38
- SN-02 NNCP count message workers only (knowledge/opp-hub-6node-sop/scripts/sn-02-nncp.sh)

## 2026-12-15 02:34
- G-05 attestation: bond1 workers only, bond0 plan per Model 1-CI (knowledge/opp-hub-6node-sop/templates/g05-attestation.md.tmpl)

## 2026-12-15 02:33
- Rev 6 refs → strategy Rev 8.1 sections (knowledge/opp-hub-6node-sop/scripts/sn-03-whereabouts-nad.sh)
- Rev 6 refs → strategy Rev 8.1 sections (knowledge/opp-hub-6node-sop/scripts/op-lib.sh)
- Rev 6 refs → strategy Rev 8.1 sections (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)

## 2026-12-15 02:32
- rebase to strategy Rev 8.1 Model 1-CI (SAT-08, DEC-14) (knowledge/opp-hub-6node-sop/scripts/vz-06-audit.sh)
- rebase to strategy Rev 8.1 Model 1-CI (SAT-08, DEC-14) (knowledge/opp-hub-6node-sop/scripts/vz-05-hostedcluster.sh)
- rebase to strategy Rev 8.1 Model 1-CI (SAT-08, DEC-14) (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)
- rebase to strategy Rev 8.1 Model 1-CI (SAT-08, DEC-14) (knowledge/opp-hub-6node-sop/scripts/vz-02-metallb.sh)

## 2026-12-15 02:31
- VZ-03 hosted etcd ODF RBD readiness + dsync probe (DEC-14) (knowledge/opp-hub-6node-sop/scripts/vz-03-hcp-etcd-sc.sh)

## 2026-12-15 02:30
- VZ-01 migration defaults 1Gi/5/2, SAT-08, default SC re-check (knowledge/opp-hub-6node-sop/scripts/vz-01-hyperconverged.sh)
- new PL-05 SAT-08 placement audit (Model 1-CI, both directions) (knowledge/opp-hub-6node-sop/scripts/pl-05-placement.sh)
- renamed to pl-05-placement.sh (SAT-15 not used in Model 1-CI) (knowledge/opp-hub-6node-sop/scripts/pl-05-sat15.sh)

## 2026-12-15 02:29
- rebase to strategy Rev 8.1 Model 1-CI (lvms-infra, 4 alerts, OD-05) (knowledge/opp-hub-6node-sop/scripts/pl-04-quay.sh)

## 2026-12-15 02:28
- rebase to strategy Rev 8.1 Model 1-CI (lvms-infra, 4 alerts, OD-05) (knowledge/opp-hub-6node-sop/scripts/pl-03-alerting.sh)
- rebase to strategy Rev 8.1 Model 1-CI (lvms-infra, 4 alerts, OD-05) (knowledge/opp-hub-6node-sop/scripts/pl-02-monitoring.sh)
- rebase to strategy Rev 8.1 Model 1-CI (lvms-infra, 4 alerts, OD-05) (knowledge/opp-hub-6node-sop/scripts/pl-01-ingress.sh)

## 2026-12-15 02:27
- new OD-05 LVMS lvms-infra on masters + default StorageClasses (knowledge/opp-hub-6node-sop/scripts/od-05-lvms.sh)

## 2026-12-15 02:26
- OD-04 SAT-12 3/3 workers, no Driver patch (Model 1-CI) (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)
- check (knowledge/opp-hub-6node-sop/scripts/od-03-storagecluster.sh)

## 2026-12-15 02:25
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/od-03-storagecluster.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/od-02-lvs.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/od-01-lvd.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/sn-05-net-sat.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/sn-04-multus-validate.sh)

## 2026-12-15 02:24
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/sn-02-nncp.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/sn-01-nmstate.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/op-04-placement.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/op-02-subscribe.sh)

## 2026-12-15 02:23
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/op-01-catalog.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/op-lib.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/d1-03-kubeletconfig.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/d1-01-labels.sh)

## 2026-12-15 02:22
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/d0-09-verify.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/d0-04-manifests.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/g07-go.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/g02-collect.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/g02-check.sh)

## 2026-12-15 02:21
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/scripts/g01-record.sh)
- rebase to strategy Rev 8.1 Model 1-CI (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)

## 2026-12-15 02:13
- hardware-spec: rebase to Model 1-CI slot map (master Disks 4+ LVMS, worker Disk 3+ OSDs, shim on workers only) (knowledge/opp-hub-6node-sop/hardware-spec.md)

## 2026-12-15 02:12
- design-decisions: rebase to Model 1-CI — DEC-13/14/15, DEC-01/02 superseded, DEC-10 Day-0 amended (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-15 02:11
- strategy Rev 8.1: add hub etcd encryption §5.6, default-SC enforcement §6.2E, backup set §11.3, SAT-11/14/23 criteria (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 02:01
- Index: strategy.md is now Rev 8.1 guiding design; other files pending rebase (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-15 02:00
- strategy.md Rev 8.1: added Appendix I hosted etcd storage investigation with review notes, §9.2 fallback trigger, RISK-03 mitigation, OI-10 (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 01:59
- Rewrote strategy.md as Rev 8.1 (Model 1-CI): master+infra on N1-3 with LVMS local PVCs, all Ceph + hosted etcd (ODF RBD) on N4-6, all worker data disks as OSDs, X1-X8 fixed (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 01:29
- Linked strategy.md (Rev 8.0, as-is, not reconciled) in bundle index (knowledge/opp-hub-6node-sop/index.md)
- Added strategy.md: Rev 8.0 (Model 1) source design, stored as-is, not yet reconciled (knowledge/opp-hub-6node-sop/strategy.md)
- Added strategy.md: Rev 8.0 (Model 1) source design, stored as-is, not yet reconciled (knowledge/opp-hub-6node-sop/strategy.md)

## 2026-12-15 01:09
- index: status Parts 1-9 (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-15 01:08
- scripts-catalog: Part 9 VZ scripts + pl-lib helpers (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- DEC-12: record H4 owner decision (option A) (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-15 01:07
- review-findings: Part 9 fixes (B1 B2 B5 H3 M1 M11 D6 GAP-10..12), H4 decided A (knowledge/opp-hub-6node-sop/review-findings.md)
- SOP Part 9 (VZ-01…VZ-06) written; H4 decided A; App B B-25…B-29; status/test record/S-01 (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 01:03
- params: Part 9 hosted cluster + migration parameters (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)

## 2026-12-15 00:53
- VZ-01: fix migration network message (knowledge/opp-hub-6node-sop/scripts/vz-01-hyperconverged.sh)

## 2026-12-15 00:52
- VZ-06: fix jq VMI node binding bug (knowledge/opp-hub-6node-sop/scripts/vz-06-audit.sh)
- VZ-03: message spacing (knowledge/opp-hub-6node-sop/scripts/vz-03-hcp-etcd-sc.sh)

## 2026-12-15 00:51
- VZ-01: message spacing (knowledge/opp-hub-6node-sop/scripts/vz-01-hyperconverged.sh)

## 2026-12-15 00:49
- VZ-05: reset evidence per run (knowledge/opp-hub-6node-sop/scripts/vz-05-hostedcluster.sh)
- VZ-06 Part 9 acceptance audit script (knowledge/opp-hub-6node-sop/scripts/vz-06-audit.sh)

## 2026-12-15 00:48
- VZ-05 HostedCluster script (Part 9) (knowledge/opp-hub-6node-sop/scripts/vz-05-hostedcluster.sh)

## 2026-12-15 00:47
- VZ-04: drop stray line (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)

## 2026-12-15 00:46
- VZ-04 ACM/MCE script (Part 9) (knowledge/opp-hub-6node-sop/scripts/vz-04-acm-mce.sh)

## 2026-12-15 00:45
- VZ-03: reset capacity evidence per run (knowledge/opp-hub-6node-sop/scripts/vz-03-hcp-etcd-sc.sh)
- VZ-03 hosted etcd storage script (Part 9) (knowledge/opp-hub-6node-sop/scripts/vz-03-hcp-etcd-sc.sh)

## 2026-12-15 00:44
- VZ-02 MetalLB script (Part 9) (knowledge/opp-hub-6node-sop/scripts/vz-02-metallb.sh)

## 2026-12-15 00:43
- VZ-01 HyperConverged script (Part 9) (knowledge/opp-hub-6node-sop/scripts/vz-01-hyperconverged.sh)

## 2026-12-15 00:42
- checkpoint recorded before Part 9 edits (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 00:41
- pl-lib: add WORKER_NAMES, off_workers, cond, wait_until for Part 9 (knowledge/opp-hub-6node-sop/scripts/pl-lib.sh)

## 2026-12-15 00:14
- params: WATCHDOG_WEBHOOK_URL, QUAY_SUPERUSER (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- findings: H4 partly, M9, M10, M13, M15, GAP-11 partly, S6 partly (Part 8) (knowledge/opp-hub-6node-sop/review-findings.md)
- catalog: Platform services (Part 8) + pl-lib (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- index: Parts 1-8, DEC-12 (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-15 00:13
- DEC-12 wildcard routes on hub ingress (M13) (knowledge/opp-hub-6node-sop/design-decisions.md)
- SOP Part 8 platform services (PL-01..PL-05), App B B-22..B-24, SN-01/OD-03 refs (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-15 00:11
- PL-05: fix jq context bug in other-pods listing (knowledge/opp-hub-6node-sop/scripts/pl-05-sat15.sh)

## 2026-12-15 00:10
- PL-03: drop stale alertmanager.yaml render when no webhook (knowledge/opp-hub-6node-sop/scripts/pl-03-alerting.sh)

## 2026-12-15 00:08
- PL-05 SAT-15 placement audit (knowledge/opp-hub-6node-sop/scripts/pl-05-sat15.sh)
- PL-04 Quay registry, config bundle, M15 placement (knowledge/opp-hub-6node-sop/scripts/pl-04-quay.sh)

## 2026-12-15 00:07
- PL-03 AlertingRule SAT-19, PSI S6, Watchdog M9 (knowledge/opp-hub-6node-sop/scripts/pl-03-alerting.sh)

## 2026-12-15 00:06
- PL-02 monitoring placement + RBD PVCs (knowledge/opp-hub-6node-sop/scripts/pl-02-monitoring.sh)

## 2026-12-15 00:05
- PL-01 IngressController placement, VIP, reachability (knowledge/opp-hub-6node-sop/scripts/pl-01-ingress.sh)
- pl-lib.sh: Part 8 placement helpers (knowledge/opp-hub-6node-sop/scripts/pl-lib.sh)

## 2026-12-15 00:04
- OD-03: storage-node affinity on mds/rgw/csi-provisioner/noobaa-core (knowledge/opp-hub-6node-sop/scripts/od-03-storagecluster.sh)
- SN-01: NMState infraNodeSelector/infraTolerations (SAT-15) (knowledge/opp-hub-6node-sop/scripts/sn-01-nmstate.sh)

## 2026-12-15 00:03
- Gate 5 budget maps to SAT-18 (confirm) (knowledge/opp-hub-6node-sop/design-decisions.md)
- SN-01: NMState infraNodeSelector/infraTolerations (SAT-15) (knowledge/opp-hub-6node-sop/scripts/sn-01-nmstate.sh)

## 2026-12-14 23:59
- index: Parts 1-7 written (knowledge/opp-hub-6node-sop/index.md)
- catalog: ODF (Part 7) scripts (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- params: optional SAT_PVC_IMAGE, OD_SAT12_HOLD_SEC (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- findings: B4, B5, GAP-04, M5 fixed in Part 7 (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-14 23:58
- D1-03: allocatable is input for SAT-18 (was mislabelled SAT-12) (knowledge/opp-hub-6node-sop/scripts/d1-03-kubeletconfig.sh)
- SOP Part 7 ODF StorageCluster (OD-01..OD-04), App B B-20/B-21, SAT-18 relabel (knowledge/opp-hub-6node-sop/sop.md)
- Gate 5 budget maps to SAT-18 (was SAT-12) (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-14 23:55
- OD-01: reset bypath-map evidence per run (knowledge/opp-hub-6node-sop/scripts/od-01-lvd.sh)
- OD-04: patch Driver only when a DS is short of 6/6; reset evidence (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)

## 2026-12-14 23:54
- OD-04 SAT-12 CSI nodeplugins, default SCs, PVC smoke test (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)

## 2026-12-14 23:53
- OD-04 SAT-12 CSI nodeplugins, default SCs, PVC smoke test (knowledge/opp-hub-6node-sop/scripts/od-04-csi-sc.sh)

## 2026-12-14 23:49
- OPP SOP Part 7: od-03 StorageCluster + health/OSD/placement checks (knowledge/opp-hub-6node-sop/scripts/od-03-storagecluster.sh)

## 2026-12-14 23:48
- OPP SOP Part 7: od-02 LocalVolumeSet + PV check (knowledge/opp-hub-6node-sop/scripts/od-02-lvs.sh)
- OPP SOP Part 7: od-01 LVD + SAT-11 disk gate (knowledge/opp-hub-6node-sop/scripts/od-01-lvd.sh)

## 2026-12-14 23:44
- OPP SOP index: status Parts 1-6 (knowledge/opp-hub-6node-sop/index.md)
- OPP SOP findings: M3, M4, D5, GAP-03 fixed; GAP-04 partial (knowledge/opp-hub-6node-sop/review-findings.md)
- OPP SOP catalog: Part 6 storage network scripts (knowledge/opp-hub-6node-sop/scripts-catalog.md)

## 2026-12-14 23:43
- OPP SOP: Part 6 Secondary Storage Network written (SN-01..SN-05), App B B-18/B-19 (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 23:41
- OPP SOP Part 6: sn-05 failure lines name src→dst (knowledge/opp-hub-6node-sop/scripts/sn-05-net-sat.sh)

## 2026-12-14 23:40
- OPP SOP Part 6: Multus validation image param (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- OPP SOP Part 6: sn-05 SAT-03 + SAT-10 network acceptance (knowledge/opp-hub-6node-sop/scripts/sn-05-net-sat.sh)

## 2026-12-14 23:39
- OPP SOP Part 6: sn-04 Rook/ODF Multus validation tool (knowledge/opp-hub-6node-sop/scripts/sn-04-multus-validate.sh)

## 2026-12-14 23:38
- OPP SOP Part 6: sn-03 Whereabouts reconciler + ODF public NAD (knowledge/opp-hub-6node-sop/scripts/sn-03-whereabouts-nad.sh)
- OPP SOP Part 6: sn-02 per-node NNCPs bond1/VLAN/odf-pub-shim (knowledge/opp-hub-6node-sop/scripts/sn-02-nncp.sh)

## 2026-12-14 23:37
- OPP SOP Part 6: sn-01 NMState CR + bond1 NIC check (knowledge/opp-hub-6node-sop/scripts/sn-01-nmstate.sh)

## 2026-12-14 23:32
- OPP SOP seams: seam 1 points at SOP 4.0 (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)
- OPP SOP index: status Parts 1-5 (knowledge/opp-hub-6node-sop/index.md)

## 2026-12-14 23:31
- OPP SOP findings: GAP-06..09, B6, M16 fixed in Part 5 (knowledge/opp-hub-6node-sop/review-findings.md)
- OPP SOP catalog: Part 5 operator scripts + op-lib (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- OPP SOP: fix DEC-09 anchor (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 23:30
- OPP SOP: Part 5 Operators & OLM written (OP-01..OP-04), App B B-15..B-17, S-01 count 34 (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 23:28
- OPP SOP Part 5: op-04 offenders() fails closed (knowledge/opp-hub-6node-sop/scripts/op-04-placement.sh)
- OPP SOP Part 5: op-04 fix jq scoping in offenders() (knowledge/opp-hub-6node-sop/scripts/op-04-placement.sh)

## 2026-12-14 23:26
- OPP SOP: d1-02 adds LVMS namespace in lvms mode (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)
- OPP SOP Part 5: operator params (catalog, channels, dep allowlist, LVMS namespace) (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- OPP SOP Part 5: op-04-placement.sh subscription config patch, SAT-08/09 audit (knowledge/opp-hub-6node-sop/scripts/op-04-placement.sh)

## 2026-12-14 23:25
- OPP SOP Part 5: op-03 reset rejected-detail per run (knowledge/opp-hub-6node-sop/scripts/op-03-approve.sh)

## 2026-12-14 23:24
- OPP SOP Part 5: op-03-approve.sh strict InstallPlan allowlist (knowledge/opp-hub-6node-sop/scripts/op-03-approve.sh)
- OPP SOP Part 5: op-02-subscribe.sh OperatorGroups + Manual Subscriptions (knowledge/opp-hub-6node-sop/scripts/op-02-subscribe.sh)

## 2026-12-14 23:23
- OPP SOP Part 5: op-01-catalog.sh catalog assert + CSV lookup (knowledge/opp-hub-6node-sop/scripts/op-01-catalog.sh)

## 2026-12-14 23:22
- OPP SOP Part 5: op-lib.sh operator table + InstallPlan allowlist (knowledge/opp-hub-6node-sop/scripts/op-lib.sh)

## 2026-12-14 23:15
- review-findings: B3, H1, M12, M14, GAP-05 fixed-in-SOP; B2 partial (knowledge/opp-hub-6node-sop/review-findings.md)
- sop.md: S-01 expects 29 scripts (knowledge/opp-hub-6node-sop/sop.md)
- index: Parts 1–4 written (knowledge/opp-hub-6node-sop/index.md)
- scripts-catalog: Part 4 Day-1 scripts (knowledge/opp-hub-6node-sop/scripts-catalog.md)

## 2026-12-14 23:14
- sop.md: Part 4 Day-1 base (D1-01..D1-04, placement patterns) (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 23:13
- params template: ETCD_ENCRYPTION_TYPE (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)

## 2026-12-14 23:12
- Added D1-04 etcd encryption script (knowledge/opp-hub-6node-sop/scripts/d1-04-etcd-encryption.sh)
- Added D1-03 KubeletConfigs script (master systemReserved, worker autoSizing) (knowledge/opp-hub-6node-sop/scripts/d1-03-kubeletconfig.sh)

## 2026-12-14 23:11
- d1-02: simplify annotation check (has_sel) (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)
- d1-02: simplify annotation check (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)
- d1-02: reuse has_sel for the missing check (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)
- Added D1-02 namespace fencing + scheduler defaultNodeSelector script (knowledge/opp-hub-6node-sop/scripts/d1-02-fencing.sh)

## 2026-12-14 23:10
- Added D1-01 node labels + taint audit script (knowledge/opp-hub-6node-sop/scripts/d1-01-labels.sh)

## 2026-12-14 22:56
- index: Parts 1–11 (knowledge/opp-hub-6node-sop/index.md)
- scripts-catalog: Part numbers 1–11 (knowledge/opp-hub-6node-sop/scripts-catalog.md)
- ocp5-compat-seams: SOP references renumbered (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)
- hardware-spec: G-02 link to SOP Part 2 (knowledge/opp-hub-6node-sop/hardware-spec.md)
- design-decisions: SOP references renumbered to Parts 1–11 (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-14 22:55
- review-findings: SOP references renumbered to Parts 1–11; H1 reopened (knowledge/opp-hub-6node-sop/review-findings.md)
- sop.md: Parts renumbered 1–11 (was 0–10) (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 22:50
- sop.md: appendix headings at Part level (knowledge/opp-hub-6node-sop/sop.md)
- sop.md: replaced ==== part banners with clean '# Part N — Title' headings (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 22:46
- index.md v0.3: Part format, OQ-1 resolved (knowledge/opp-hub-6node-sop/index.md)
- OQ-1 resolved: HCP on workers, OVE = OpenShift Virtualization on hub (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-14 22:45
- sop.md: G-00 tool list matches g00-tools.sh (knowledge/opp-hub-6node-sop/sop.md)
- sop.md v0.3: Rev 6 Part/section/block format, Reference Output blocks, OQ-1 closed (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 22:43
- hardware-spec.md: G-02 anchor for Part-format sop.md (knowledge/opp-hub-6node-sop/hardware-spec.md)

## 2026-12-14 22:29
- d0-06: if/then instead of A&&B||C (SC2015) (knowledge/opp-hub-6node-sop/scripts/d0-06-create-iso.sh)
- index.md v0.2: layout, scripts-catalog, OQ-1 (knowledge/opp-hub-6node-sop/index.md)
- hardware-spec.md: fixed G-02 anchor (knowledge/opp-hub-6node-sop/hardware-spec.md)
- Added DEC-11 (copy-paste contract) and OQ-1 (HCP placement, open) (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-14 22:28
- Added scripts-catalog.md (scripts + templates per step) (knowledge/opp-hub-6node-sop/scripts-catalog.md)

## 2026-12-14 22:27
- Rewrote sop.md v0.2: copy-paste steps linking scripts/ (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 22:23
- g07-go.sh: list offending parameter names (knowledge/opp-hub-6node-sop/scripts/g07-go.sh)
- Fix g07-go.sh: placeholder check ignores comments, matches REPLACE- only (knowledge/opp-hub-6node-sop/scripts/g07-go.sh)

## 2026-12-14 22:22
- Added templates/opp-hub.params.env.example (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/templates/opp-hub.params.env.example)
- Added templates/g05-attestation.md.tmpl (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/templates/g05-attestation.md.tmpl)
- Added scripts/d0-10-finalize.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-10-finalize.sh)

## 2026-12-14 22:21
- Added scripts/d0-09-verify.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-09-verify.sh)
- Added scripts/d0-08-wait.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-08-wait.sh)
- Added scripts/d0-07-boot.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-07-boot.sh)
- Added scripts/d0-06-create-iso.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-06-create-iso.sh)
- Added scripts/d0-05-validate.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-05-validate.sh)

## 2026-12-14 22:20
- Added scripts/d0-04-manifests.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-04-manifests.sh)
- Added scripts/d0-03-agent-config.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-03-agent-config.sh)
- Added scripts/d0-02-install-config.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-02-install-config.sh)
- Added scripts/d0-01-workspace.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/d0-01-workspace.sh)
- Added scripts/g03-dns.sh (copy-paste execution restructure) (knowledge/opp-hub-6node-sop/scripts/g03-dns.sh)

## 2026-12-14 22:18
- Added scripts/sop-lib.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/sop-lib.sh)
- Added scripts/serve-iso.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/serve-iso.sh)
- Added scripts/redfish-vmedia.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/redfish-vmedia.sh)

## 2026-12-14 22:17
- Added scripts/g07-go.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g07-go.sh)
- Added scripts/g06-subs.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g06-subs.sh)
- Added scripts/g05-record.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g05-record.sh)
- Added scripts/g04-ntp.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g04-ntp.sh)
- Added scripts/g02-hw-discovery.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g02-hw-discovery.sh)

## 2026-12-14 22:16
- Added scripts/g02-collect.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g02-collect.sh)
- Added scripts/g02-check.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g02-check.sh)
- Added scripts/g02-build-live-iso.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g02-build-live-iso.sh)
- Added scripts/g02-boot.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g02-boot.sh)
- Added scripts/g01-record.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g01-record.sh)

## 2026-12-14 22:15
- Added scripts/g00-tools.sh (SOP gate script, copy-paste execution) (knowledge/opp-hub-6node-sop/scripts/g00-tools.sh)

## 2026-12-14 21:57
- Rewrote bundle index.md (5 concepts, status, I.K.E.A. mapping) (knowledge/opp-hub-6node-sop/index.md)
- Added Layer-1 static test record to sop.md status table (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 21:56
- Rewrote bundle index.md (5 concepts, status, I.K.E.A. mapping) (knowledge/opp-hub-6node-sop/index.md)
- Updated gap references to GAP-xx (knowledge/opp-hub-6node-sop/design-decisions.md)
- Renamed gap register to GAP-01..GAP-13 (avoid clash with gate IDs); M13 fix text (knowledge/opp-hub-6node-sop/review-findings.md)
- Created sop.md: §0 conventions/params/order, §1 gates G-00..G-07 (GAP-01/GAP-02 filled), §2 Day-0 ABI D0-01..D0-10; §3+ stubs; App B deviations (knowledge/opp-hub-6node-sop/sop.md)

## 2026-12-14 21:46
- Created ocp5-compat-seams.md (9 seams) (knowledge/opp-hub-6node-sop/ocp5-compat-seams.md)
- Created review-findings.md (B/H/M/S/D register + G-01..G-13 gap register) (knowledge/opp-hub-6node-sop/review-findings.md)

## 2026-12-14 21:45
- Created design-decisions.md (DEC-01..DEC-10; DEC-02 hardware spec authority, LVMS primary / LSO partition fallback) (knowledge/opp-hub-6node-sop/design-decisions.md)

## 2026-12-14 21:44
- Re-run link check for hardware-spec.md (knowledge/opp-hub-6node-sop/hardware-spec.md)

## 2026-12-14 21:43
- Created hardware-spec.md (parameterised DL385 Gen11 spec, slot map, derived sizing, Gate 2 table) (knowledge/opp-hub-6node-sop/hardware-spec.md)
- Created OKF knowledge bundle structure.
