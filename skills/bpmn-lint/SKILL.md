---
name: bpmn-lint
description: >
  lint bpmn, lint bpmn drawio
argument-hint: "<file.bpmn|file.drawio> [more files]"
compatibility: "python3 (standard library only)"
metadata:
  author: agentfs
  version: "1.0.0"
  model-tier: T3
  tags: [bpmn, drawio, lint, diagram, gateway, convention]
user-invocable: true
disable-model-invocation: false
---

# BPMN Lint

Check BPMN diagrams against the explicit-gateway style rules. Every
task has exactly one incoming and one outgoing sequence flow. No task
outflow carries a condition. Events neither merge nor split flows. The
BPMN spec allows implicit merges and splits on tasks and events, but
readers misread them. Two flows into a task make the task run twice.
Two plain flows out of a task start a parallel split. Use this skill
on a standard `.bpmn` XML file or a draw.io BPMN diagram before you
commit it. Also use it as a regression gate for generated diagrams.

## Overview

| Property | Value |
|----------|-------|
| **Version** | 1.0.0 |
| **Trigger** | `lint bpmn`, `lint bpmn drawio`, or a request to check a BPMN diagram |
| **Inputs** | One or more `.bpmn` (BPMN 2.0 XML) or `.drawio` files |
| **Dependencies** | `python3` (stdlib only), `~/.agents/scripts/trace-lib.sh` (optional) |
| **Background** | Knowledge bundle `~/.agents/knowledge/bpmn-flow-semantics/` |

## Specification

| ID | Capability | Verifiable By |
|:--:|-----------|---------------|
| S1 | Lint BPMN 2.0 XML files for rules T1, T2, E1, E2, E3 | `scripts/test.sh` T1, T2 |
| S2 | Lint draw.io BPMN diagrams (`mxgraph.bpmn.*` shapes) for the same rules | `scripts/test.sh` T3, T4 |
| S3 | Return exit 0 when all files conform, 1 on any violation, 2 on usage or parse error | `scripts/test.sh` T5, T6, T7 |
| S4 | Print one `PASS`/`FAIL` line per file, plus one line per violation with its rule ID | `scripts/test.sh` T2, T4 output |

### Rules checked

| Rule | Check | Fix |
|:----:|-------|-----|
| T1 | Every task has exactly 1 incoming and 1 outgoing sequence flow | Insert an ✕ join before the task or an ✕ split after it |
| T2 | No task outflow has a condition (`.bpmn`: `conditionExpression` or `default`; `.drawio`: an edge label) | Move the decision into an ✕/◯ gateway after the task |
| E1 | No start or intermediate event has more than 1 incoming flow | Insert an ✕ join before the event |
| E2 | No event has more than 1 outgoing flow | Insert a gateway after the event |
| E3 | Start and boundary events have no incoming flow | Reconnect the flow to an intermediate event or a gateway |

Exemptions: end events may have several incoming flows, because each
token simply ends. Event sub-processes have no sequence flows, so T1
does not apply to them.

## Rules

Do NOT fabricate, generate, or invent lint results. Every PASS, FAIL
or rule hit in your report MUST come from the script output.

Do NOT edit the diagram to make it pass unless the user asks for the
fix. Report the findings first.

Do NOT label a decision flow on a task to explain a fix. Labels on task
outflows are T2 violations in `.drawio` files.

## Prerequisites

- `python3` on PATH.
- For `.drawio`: the diagram uses draw.io BPMN shapes (`shape=mxgraph.bpmn.task2`,
  `mxgraph.bpmn.event`, `mxgraph.bpmn.gateway2`), and sequence flows use
  `endArrow=block`.

## Workflow

### Step 1 — Lint the files

Run the wrapper with every file to check:

```bash
bash ~/.agents/skills/bpmn-lint/scripts/lint.sh docs/model.bpmn docs/model.drawio
```

### Step 2 — Report the result

Copy the script output into your reply verbatim.

If the exit code is 1, add a table with one row per violation. List the
rule ID, the element name, and the fix from the Rules checked table.

### Step 3 — Fix on request

Apply fixes only when the user asks. Edit the diagram source. For a
generated diagram, edit the generator, not the `.drawio` output. Re-run
Step 1 until the exit code is 0.

## Output Contract

```
✅ PASS <path> [<bpmn|drawio>]: tasks=<n> events=<n> gateways=<n> flows=<n>
❌ FAIL <path> [<bpmn|drawio>]: tasks=<n> events=<n> gateways=<n> flows=<n>
   <RULE> <element kind> '<element name>' <detail>
```

Example:

```
❌ FAIL bad.bpmn [bpmn]: tasks=2 events=4 gateways=0 flows=6
   T1 task 'Review' in=1 out=2
   T2 task 'Review' outgoing f2: conditionExpression
```

## Tests

| Test | Spec | Command | Expected Result |
|:----:|:----:|---------|----------------|
| T1 | S1 | `bash scripts/test.sh` → `tests/good.bpmn` | exit 0 |
| T2 | S1, S4 | `tests/bad.bpmn` | exit 1, hits T1 T2 E1 E2 |
| T3 | S2 | `tests/good.drawio` | exit 0 |
| T4 | S2, S4 | `tests/bad.drawio` | exit 1, hits T1 T2 E1 |
| T5 | S3 | no arguments | exit 2 |
| T6 | S3 | non-XML file | exit 2 |
| T7 | S3 | one passing and one failing file | exit 1 |

Run all tests: `bash ~/.agents/skills/bpmn-lint/scripts/test.sh` → `Results: 7 passed, 0 failed`.

## Error Handling

| Script | Idempotent | On Failure |
|--------|:----------:|------------|
| `lint.sh` | ✅ (read-only) | Exit 1: report the violations. Exit 2: fix the arguments, retry once, then ask the user. |
| `bpmn_lint.py` | ✅ (read-only) | Called by `lint.sh`; same exit contract. |
| `test.sh` | ✅ (read-only) | Exit 1: present the full output to the user. Do not edit the fixtures to make tests pass. |

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| exit 2 + `not a BPMN 2.0 XML or draw.io file` | Wrong file, or a compressed draw.io file | In draw.io, turn off File → Properties → Compressed, then save again |
| `.drawio` reports `flows=0` | Edges do not use `endArrow=block`, or edges are not connected to shapes | Connect the edges to the shapes. Use the BPMN sequence-flow style. |
| A task-shaped container fails T1 with `in=0 out=0` | It contains no flow nodes, so it is not detected as an event sub-process | Put the event sub-process start event inside the container |
| A gateway decision label is reported as T2 | The label sits on the task outflow, not on the gateway outflow | Move the label to the flow that leaves the gateway |

## Gotchas

- In `.drawio` files, any label on a task outflow counts as a condition.
  draw.io has no separate condition attribute.
- Several flows into an end event are legal and not reported.
- Message flows, data associations and annotation links are ignored.
- The spec allows implicit merges and splits. A FAIL means the diagram
  breaks the style convention, not the BPMN spec.

## References

- Knowledge: `~/.agents/knowledge/bpmn-flow-semantics/task-one-in-one-out.md`
- Knowledge: `~/.agents/knowledge/bpmn-flow-semantics/event-as-state.md`

## Changelog

> See [CHANGELOG.md](./CHANGELOG.md) for version history.
