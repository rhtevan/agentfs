---
type: Reference
title: AgenticRun Token Usage
description: Measured LLM token consumption per AgenticRun step (analysis, re-analysis, verification) for budgeting demos and revise decisions.
tags: [openshift-lightspeed, agenticrun, tokens, cost]
timestamp: 2026-12-01T18:50:00-05:00
---

# AgenticRun Token Usage

Measurements come from an image-pull-failure remediation scenario on a
single-node cluster. Token counts are per step, as reported in the run
status.

| Run | Step | Input | Output |
|-----|------|------:|-------:|
| Approve path | analysis-1 | 77,662 | 6,268 |
| | analysis-2 (after revise) | 45,080 | 4,895 |
| | verification | 27,100 | 2,049 |
| | **total** | **200,235** | **14,782** |
| Deny path | analysis-1 | 65,913 | 6,930 |
| | analysis-2 (off-topic revise) | 61,109 | 6,144 |
| | **total** | **127,022** | **13,074** |
| Fresh run | analysis | 81,082 | 7,805 |
| CVO update advisory (`smart` agent) | analysis | 152,286 | 20,936 |

## Takeaways

- One analysis pass costs about 45–80k input tokens. **Every revise costs a
  full pass**, even when the feedback is off-topic or a no-op
  (see [revise semantics](../agentic-runs/revise-semantics.md)).
- A full approve → execute → verify cycle with one revise costs about 200k
  input tokens.
- A forgotten adapter keeps creating runs (and spending tokens) while the
  alert fires (see [alerts adapter behaviour](./alerts-adapter-behavior.md)).
