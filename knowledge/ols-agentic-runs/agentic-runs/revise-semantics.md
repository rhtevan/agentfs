---
type: Reference
title: AgenticRun Revise (revisionFeedback) Semantics
description: What patching spec.revisionFeedback does, why it regenerates the whole analysis, its cost and visibility gaps, and how to phrase safe revise text.
tags: [openshift-lightspeed, agenticrun, revise, revisionfeedback, prompt]
timestamp: 2026-12-01T18:50:00-05:00
---

# AgenticRun Revise (revisionFeedback) Semantics

`spec.revisionFeedback` is the only way to ask the analysis agent for
changes to an existing [AgenticRun](./agenticrun-lifecycle.md) before
approval.

## Mechanism

```bash
oc -n openshift-lightspeed patch agenticrun "$RUN" --type=merge \
  -p '{"spec":{"revisionFeedback":"<text>"}}'
```

1. The patch bumps `metadata.generation`.
2. The operator sees generation > observedGeneration and re-runs the analysis,
   with the feedback **appended to the original request**.
3. A new `AnalysisResult` `<run>-analysis-N` appears, and the `Analyzed`
   condition's `observedGeneration` updates.
4. The console follows the newest analysis (new options, new "Created" time).

Patching the same text again does not change the generation, so identical
feedback cannot be re-sent.

## Behaviour to expect

| Observation | Consequence |
|-------------|-------------|
| The **whole** analysis is regenerated, not only the part named in the feedback. | Options can disappear (e.g. two options become one) and unrelated checks get renamed or rewritten. |
| Off-topic feedback (e.g. a weather question) is declined in the option summary... | ...but the checks still changed, and the pass cost a full analysis (~61k input tokens). |
| A revise that asks for something already present is effectively a no-op that still costs a full analysis. | Read the current checks before writing revise text. |
| The console shows neither the feedback text nor who sent it. The Analysis request shows only the alert. | There is no audit trail of revisions. |
| The console has no revise action. | Revise is CLI/API only. |
| `agentic-run-approver` cannot patch AgenticRuns. | Approvers cannot revise (see [approval and deny](./approval-and-deny.md)). |

## Writing safe revise text

Name the exact item to change and state explicitly that everything else is
kept:

```text
Change only verification step '<name>': <what it must check>.
Keep all options and all other checks exactly as they are.
```

Then review the new analysis completely, since all options and checks may
differ. Do not assume that only the named check changed.

## Alternative when revise is not wanted

Recreate the triggering condition instead, for example by resetting the
workload so a new alert fingerprint produces a fresh run (see
[alerts adapter behaviour](../operations/alerts-adapter-behavior.md)).

## Related

- [Token usage](../operations/token-usage.md)
- [AgenticRun lifecycle](./agenticrun-lifecycle.md)
