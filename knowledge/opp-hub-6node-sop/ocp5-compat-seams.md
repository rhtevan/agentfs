---
type: Compatibility Notes
title: OCP 4.22 → OCP 5 compatibility seams
description: Places where the 4.22 SOP is parameterised or written for both versions so it can move to OCP 5 without a rewrite.
tags: [openshift, ocp5, compatibility, upgrade]
timestamp: 2026-12-15T17:30:00-05:00
---

# OCP 5 compatibility seams

The SOP is **validated against 4.22** and **built to carry forward**.
Each seam below is either a parameter or a pattern written for both
versions. When OCP 5 arrives, check every row again. Do not assume.

| # | Seam | 4.22 behaviour | Possible OCP 5 change | How the SOP handles it |
|---|---|---|---|---|
| 1 | Control-plane taint key | `node-role.kubernetes.io/master:NoSchedule` | `node-role.kubernetes.io/control-plane` only | Every toleration lists **both** keys ([SOP §4.0](./sop.md#40-placement-patterns-used-by-every-later-part-h1-ocp-5-seam-1-strategy-55); OP-04 audits it) |
| 2 | Butane variant | `variant: openshift`, `version: 4.22.0` (if this butane supports it) | `5.x.0` | `BUTANE_VARIANT_VERSION` parameter. D0-04 renders and validates it with the matching butane |
| 3 | Operator channels / CSVs | e.g. `stable-4.22`, `release-2.x` | New channel names. **Seen on CRC 5.0.0 (2026-12-15):** ACM, MCE, Quay, ODF and LVMS default to version-aligned channels (`release-5.0`, `stable-5.0`) and ACS adds `rhacs-5.0`; the 4.22 index already offers `release-5.0` (ACM) and `stable-5.0` (Quay, MCE) | Channels are parameters. CSVs are looked up at run time (DEC-09). Re-pick every `CH_*` for OCP 5 |
| 4 | RHCOS base | RHEL 9.x | RHEL 10 base possible | G-02 rechecks NIC names, by-path and kernel args on each new release |
| 5 | Deprecated tooling | oc-mirror v1, runC | Removed | Not used. The install is connected (no mirror). Default crun |
| 6 | Release image refs | `quay.io/openshift-release-dev/ocp-release:4.22.z-x86_64` | Same pattern | `OCP_RELEASE_IMAGE` parameter |
| 7 | `machineconfiguration` APIs | `machineconfiguration.openshift.io/v1` | Expected stable; v1 served on CRC 5.0.0 | Only v1 APIs are used |
| 8 | Monitoring rule CRD | `AlertingRule` `monitoring.openshift.io/v1` | Expected stable; served on CRC 5.0.0 and the PL-03 rule passes a server dry-run | Fallback: `PrometheusRule` |
| 9 | HostedCluster API | `hypershift.openshift.io/v1beta1` | Possibly v1. **Seen on CRC 5.0.0 (2026-12-15):** MCE 5.0 still serves only `v1beta1` | The API version is a parameter in the SOP Part 9 manifests |
| 10 | Ceph-CSI master tolerations (Rev 8.2) | ODF ≥ 4.20 runs Ceph-CSI through the CSI operator; RBD node plugin tolerations on the Driver CR `openshift-storage.rbd.csi.ceph.com` (`drivers.csi.ceph.io`), `spec.nodePlugin.tolerations` | Knob confirmed for ODF 4.19+ (KCS 7144083; OI-13 closed). The 4.22 bundle CRD and ODF 5.0.2 on CRC 5.0.0 both carry `spec.nodePlugin.tolerations`; a Driver built from the OD-04 patch passes a 5.0 server dry-run | OD-04 patches, holds and re-reads the Driver CR; PL-05 re-checks RBD 6/6 |
| 11 | Fencing operators (Rev 8.2) | NHC + SNR in `openshift-workload-availability`, `SelfNodeRemediationTemplate` automatic strategy | Template / CR names may change | Names and channels are parameters; OP-01 looks them up at run time (OI-14, OI-15) |
| 12 | Operator Lifecycle Manager | OLM v0: `Subscription`, `InstallPlan`, `OperatorGroup`, `CSV`, `CatalogSource`, `PackageManifest` | OLM v1 (`ClusterCatalog`, `ClusterExtension`) replaces v0 | **CRC 5.0.0 (2026-12-15) still serves every OLM v0 API; `ClusterCatalog` is absent.** Part 5 (OP-01…OP-04) works unchanged at the API level; recheck on the real 5.x |

Rows 3, 7, 8, 9, 10 and 12 were observed on CRC 5.0.0 (single node, 2026-12-15): API presence and server dry-runs only, not behaviour.

Aligned to strategy Rev 8.2 (Model 1, SOP v0.5). Related: [design-decisions.md DEC-04](./design-decisions.md#dec-04--ocp-422-target-ocp-5-seams), [strategy.md](./strategy.md) Appendix F (4.22 EUS → 5.0 readiness gate) and OI-08 / OI-09.
