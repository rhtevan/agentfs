---
type: Reference
title: AgenticRun Lifecycle
description: How an OpenShift Lightspeed AgenticRun moves through analysis, approval, execution and verification, and which resources and conditions record each step.
tags: [openshift-lightspeed, agenticrun, lifecycle, crd, v1alpha1]
timestamp: 2026-12-01T18:50:00-05:00
---

# AgenticRun Lifecycle

`AgenticRun` (`agentic.openshift.io/v1alpha1`, shipped by the OpenShift
Lightspeed operator 2.0.x) is a run-to-completion resource, similar to a Job.
An LLM agent analyses a problem, a human approves one remediation option,
an agent executes it, and an agent verifies the result.

## Spec fields

| Field | Mutable | Meaning |
|-------|---------|---------|
| `request` | no | Alert text or user request. This is the primary input to the analysis agent. |
| `analysis.agent` | no | `Agent` resource used for analysis (required). |
| `analysisOutput` | no | `mode: Default` (all built-in properties) or `Minimal` (title only), plus an optional adapter `schema`, which is injected as `components`. |
| `execution` | no | Execution agent. **Omit it to skip execution** (advisory runs). |
| `verification` | no | Verification agent. Omit it to skip verification. |
| `tools` | no | Skills images, MCP servers and secrets for all steps. |
| `targetCluster` | no | Spoke cluster name. Empty means the local (hub) cluster. |
| `revisionFeedback` | **yes** | Free-text change request. It triggers a re-analysis (see [revise semantics](./revise-semantics.md)). |
| `terminalTTL` | yes, until terminal | Days to keep the run once it is terminal. The value is capped by the cluster ceiling and the result is recorded in `status.deleteAfter`. |

All other spec fields are immutable through CEL rules. To change the request,
create a new run.

## Step flow

```
request ─▶ Analysis ─▶ AnalysisResult <run>-analysis-N (status.options[])
              ▲                     │
              │ revisionFeedback    ▼
              └──────────── AgenticRunApproval <run>  (human: Approve option / Deny)
                                    │
                                    ▼
                            Execution ─▶ Verification ─▶ Completed
```

- Each analysis pass creates an `AnalysisResult` named `<run>-analysis-N`.
  N increases with each re-analysis.
- `status.options[]` in the AnalysisResult holds the remediation options.
  Each option has a title, steps, and its own verification checks.
- The approval lives in a sibling `AgenticRunApproval` with the same name
  as the run (see [approval and deny](./approval-and-deny.md)).
- An `ApprovalPolicy` can auto-approve stages. Without one, a stage waits
  until a human adds it to `spec.stages`.

## Conditions and terminal states

| Condition | Typical values |
|-----------|----------------|
| `Analyzed` | `True` once the analysis exists. `observedGeneration` follows re-analyses. |
| `Executed` | `True`, or `True (Skipped)` with "Execution step not configured" for advisory runs. |
| `Verified` | `True`, or `True (Skipped)` when no verification is configured. |
| `Denied` | `True (UserDenied)` with "Execution denied by user". |

Terminal phases: `Completed`, `Failed`, `Denied`, `Escalated`,
`EmergencyStopped`. The operator sets `status.terminalTime` when a run
becomes terminal.

## Behaviours observed in practice

- A run that fails workflow resolution (for example `WorkflowResolutionFailed`,
  `Agent "default" not found`) is **not retried** when the missing Agent is
  created later. Delete it and let the source recreate it.
- Option numbering: the console shows "plan 1, plan 2…" (1-based), while the
  API `option` index is 0-based. Console plan 2 is `option: 1`.
- The analysis step regenerates every option and every verification check
  on each pass. Nothing from the previous pass is pinned.

## Related

- [Approval and deny](./approval-and-deny.md)
- [Revise semantics](./revise-semantics.md)
- [CVO update advisories](./cvo-ota-advisories.md)
- [Alerts adapter behaviour](../operations/alerts-adapter-behavior.md)
- [Sandbox execution environment](../operations/sandbox-execution.md)

# Citations

[1] `oc explain agenticrun.spec` and `oc explain agenticrunapproval.spec` — lightspeed-operator.v2.0.1
