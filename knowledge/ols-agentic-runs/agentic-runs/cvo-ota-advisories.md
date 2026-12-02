---
type: Reference
title: CVO Update-Advisory AgenticRuns (ota-*)
description: AgenticRuns created by the cluster-version-operator for available updates are analysis-only advisories that cannot upgrade the cluster; how to recognise and handle them.
tags: [openshift-lightspeed, agenticrun, cluster-version-operator, upgrade, advisory]
timestamp: 2026-12-01T18:50:00-05:00
---

# CVO Update-Advisory AgenticRuns (ota-*)

When an OpenShift update is available and Lightspeed agentic features are
enabled, the cluster-version-operator (CVO) creates an
[AgenticRun](./agenticrun-lifecycle.md) such as `ota-5-0-0-to-5-0-1`.

## Identification

| Property | Value |
|----------|-------|
| Label | `agentic.openshift.io/source=cluster-version-operator` |
| Name | `ota-<from>-to-<to>` |
| Spec | only `analysis: {agent: smart}`, with **no** `execution` and no `verification` |
| `analysisOutput` | `mode: Minimal` plus an upgrade-readiness schema: `decision` (recommend / caution / block / escalate), `ota_finding`, `ota_olm_operator_status` |

## Semantics

- These runs are **advisories**. With no execution step, approving one cannot
  upgrade the cluster.
- A completed run ends with `Analyzed=True`,
  `Executed=True (Skipped)` "Execution step not configured", and
  `Verified=True (Skipped)`.
- The run needs an Agent named in the spec (`smart`). If the Agent is
  missing, the run fails with `WorkflowResolutionFailed` and is **not**
  retried when the Agent appears later.
- If the run is deleted, the CVO recreates it in about 4 minutes while
  the update is still available.
- One observed analysis (Claude Haiku via the `smart` agent) used
  ~152k input / ~21k output tokens.

## Handling in tooling

- Demo, reset and cleanup tooling should **exclude** these runs by label.
  Delete them only on explicit opt-in. Deleting is pointless anyway,
  because they come back.
- Leftover checks should ignore them, so they are not reported as stale
  demo runs.
- Tools that approve or deny runs should refuse CVO runs. They are not
  remediation workflows.

```bash
oc -n openshift-lightspeed get agenticrun -l 'agentic.openshift.io/source!=cluster-version-operator'
```

## Related

- [AgenticRun lifecycle](./agenticrun-lifecycle.md)
- [Demo troubleshooting](../operations/demo-troubleshooting.md)
