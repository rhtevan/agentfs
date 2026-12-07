---
type: Convention
title: Task 1-in / 1-out with Explicit Gateways
description: BPMN allows activities with many incoming/outgoing flows (implicit XOR merge, implicit AND/OR split); the style convention restricts every task to exactly one unconditioned in and out, with all routing in explicit gateways — plus a gate-check script.
tags: [bpmn, task, activity, convention, uncontrolled-flow, implicit-split, gateway, lint]
timestamp: 2026-12-07T12:05:00-05:00
---

# Task 1-in / 1-out with Explicit Gateways

## What the spec allows (normative)

| Shape | Spec meaning | Spec |
|-------|--------------|------|
| Activity with **many incoming** flows | *Uncontrolled flow*. Each arriving token starts a separate activity instance. "behaves as an exclusive gateway" (implicit XOR merge) | §10.2.2, §13.3 |
| Activity with **many outgoing, unconditioned** flows | All receive a token on completion — "behaves as a parallel split" (implicit AND split) | §10.2.2, §13.3 |
| Activity with **many outgoing, conditioned** flows | "behaves as an inclusive split" (implicit OR split); mini-diamond markers; ≥1 other outgoing flow required | §8.4.13, §13.3 |
| Mixed conditioned + unconditioned | Combination of parallel and inclusive split (Figure 13.1) | §13.3 |
| Activity `default` flow | Allowed (slash marker) | §8.4.13 |

So the spec does **not** restrict a task to 1 in / 1 out.

## The convention (non-normative)

Style guides, notably Bruce Silver's *BPMN Method and Style*, require:

1. **Exactly one** incoming sequence flow per task.
2. **Exactly one** outgoing sequence flow per task.
3. **No condition and no default** on a task's outgoing flow.
4. Every merge and every split is an **explicit gateway**.

Exceptions that do **not** break the rule:
- **Boundary events** carry their own outgoing exception flow. The task
  itself stays 1:1. See [Boundary Events](./boundary-events.md).
- **Event sub-processes** have no sequence flows.

### Why

| Implicit form | Hidden hazard |
|---------------|---------------|
| Two flows into a task | Reader assumes "wait for both"; spec runs the task **twice** |
| Two plain flows out of a task | Reader assumes "either/or"; spec runs **both** in parallel |
| Conditional flows out of a task | Overlapping conditions fire several paths (OR, not XOR) |

### Before / after

```
 Implicit (legal, ambiguous)        Explicit (convention)

 ──▶┐                               ──▶◇✕──▶ [Approve] ──▶◇✕─ Allow ─▶
    [Approve] ──◆ Allow ──▶         ──▶╯                    ╰─ Deny  ─▶
 ──▶┘         ──◆ Deny  ──▶
```

## Gate check (standard `.bpmn` XML)

A maintained version that also handles draw.io BPMN diagrams and
checks event merge/split rules ships as the `bpmn-lint` skill
(`bash ~/.agents/skills/bpmn-lint/scripts/lint.sh FILE...`). The
minimal standalone script below is kept for reference.

```python
#!/usr/bin/env python3
"""Fail if any BPMN activity has !=1 incoming, !=1 outgoing, or a conditional outgoing flow."""
import sys
import xml.etree.ElementTree as ET

NS = {"b": "http://www.omg.org/spec/BPMN/20100524/MODEL"}
ACTIVITIES = ("task", "userTask", "serviceTask", "scriptTask", "sendTask",
              "receiveTask", "manualTask", "businessRuleTask", "subProcess",
              "callActivity")

root = ET.parse(sys.argv[1]).getroot()
flows = root.findall(".//b:sequenceFlow", NS)
bad = 0
for tag in ACTIVITIES:
    for act in root.findall(f".//b:{tag}", NS):
        if act.get("triggeredByEvent") == "true":
            continue  # event sub-processes have no sequence flows
        aid = act.get("id")
        inc = [f for f in flows if f.get("targetRef") == aid]
        out = [f for f in flows if f.get("sourceRef") == aid]
        cond = [f.get("id") for f in out
                if f.find("b:conditionExpression", NS) is not None]
        if len(inc) != 1 or len(out) != 1 or cond or act.get("default"):
            bad += 1
            print(f"FAIL {tag} {aid}: in={len(inc)} out={len(out)} "
                  f"conditional={cond} default={act.get('default')}")
print("PASS" if bad == 0 else f"{bad} violation(s)")
sys.exit(1 if bad else 0)
```

Usage: `python3 check_task_1in1out.py model.bpmn` → exit 0 = conformant.
Sample failure output:

```
FAIL task t1: in=1 out=2 conditional=['f2'] default=None
1 violation(s)
```

For draw.io diagrams (not BPMN XML), apply the same counts to `mxCell`
edges by `source` / `target` id over the cells styled as tasks.

Related: [Condition Placement](./condition-placement.md),
[Gateway Pairing Pitfalls](./gateway-pairing-pitfalls.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §8.4.13 (conditional / default flows from Activities), §10.2.2 (Activity Sequence Flow connections, uncontrolled-flow note), §13.3 (Activities execution semantics, Figure 13.1)
[2] Bruce Silver, *BPMN Method and Style*, 2nd ed., Cody-Cassidy Press, 2011 — style rules (non-normative)
