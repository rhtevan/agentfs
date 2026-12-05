---
type: Reference
title: Cluster Observability Operator 1.5.x on OCP 5.0
description: Install facts for COO v1.5.5 on OpenShift 5.0 (CRC 2.65.0) — AllNamespaces-only install mode, owned CRDs and API versions, compatibility matrix, and install-script pitfalls.
tags: [coo, cluster-observability-operator, ocp5, crc, olm, operatorgroup]
timestamp: 2026-12-04T19:40:00-05:00
---

# Cluster Observability Operator 1.5.x on OCP 5.0

Verified on CRC 2.65.0 / OCP 5.0.0 (Kubernetes v1.36.5), 2026-12.

## Catalog facts

| Item | Value |
|------|-------|
| Package | `cluster-observability-operator` in `redhat-operators` |
| Channels | `stable`, `fast` → `cluster-observability-operator.v1.5.5` |
| Install modes | **AllNamespaces only** |
| Upstream tags | No `v1.5.5` tag upstream; newest is `v1.5.2` (read the `main` branch for current behaviour) |
| Compatibility | The plugin compatibility matrix on `main` sets `MinClusterVersion v4.22` with no maximum for every plugin type, so OCP 5.0 is in range |

## Owned CRDs

- `uiplugins.observability.openshift.io` — v1alpha1
- `observabilityinstallers.observability.openshift.io` — v1alpha1 (TechPreview)
- `monitoringstacks`, `thanosqueriers` (`monitoring.rhobs`)
- Perses: `perses`, `persesdashboards`, `persesdatasources` (v1alpha1 + v1alpha2),
  `persesglobaldatasources` (**v1alpha2 only**). Write new manifests against
  `perses.dev/v1alpha2`.

## Install pitfalls

| Pitfall | Effect | Fix |
|---------|--------|-----|
| OperatorGroup with `targetNamespaces: [openshift-cluster-observability-operator]` (OwnNamespace) | OLM refuses the CSV because v1.5.5 supports AllNamespaces only | OperatorGroup with no `targetNamespaces` (only `upgradeStrategy: Default`) |
| `oc wait csv -l …` right after creating the Subscription | Returns immediately with "no matching resources" because the CSV does not exist yet | Poll until the CSV exists, then wait for `phase=Succeeded` |
| jsonpath filter `?(@.metadata.name contains "…")` | Not valid jsonpath; the loop never matches | Use the label `operators.coreos.com/<pkg>.<ns>` or `grep` |
| Waiting on `status.conditions[0].reason` of a UIPlugin | Fragile; condition order is not guaranteed | `oc wait uiplugin/<name> --for=condition=Available` |

## Namespace

`openshift-cluster-observability-operator` labelled
`openshift.io/cluster-monitoring: "true"`.

## Docs access

`docs.redhat.com` returned "Access Denied" from this environment, so the
facts above come from the cluster CSV/CRDs and upstream GitHub source
(`rhobs/observability-operator`).
