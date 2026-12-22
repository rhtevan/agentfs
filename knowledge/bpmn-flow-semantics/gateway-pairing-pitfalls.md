---
type: Troubleshooting
title: Gateway Pairing Pitfalls (Deadlock, Multi-Merge, Loops)
description: Mismatched fork/join gateway pairs cause deadlock or duplicate execution; how to spot and fix them, with workflow-pattern names.
tags: [bpmn, gateway, deadlock, multi-merge, loop, workflow-patterns, troubleshooting]
timestamp: 2026-12-22T12:35:00-05:00
---

# Gateway Pairing Pitfalls

Rule of thumb: **close a split with a join of the same type**, unless
you know why you are breaking the rule.

## Symptom → cause → fix

| Symptom | Cause | Fix |
|---------|-------|-----|
| Instance hangs forever at a join | **XOR fork → AND join**: only one branch carries a token; the parallel join waits for all | Close with an XOR merge (or match the fork type) |
| Downstream activity runs N times | **AND fork → XOR join**: the exclusive merge forwards every token (Multi-Merge, WCP8) | Close with an AND join |
| Downstream runs 1..N times unpredictably | **OR fork → XOR join** | Close with an OR join |
| OR join in a loop waits on a token that never comes, or fires again when a late token arrives | The Table 13.3 rule decides from where tokens *could* go, not where they will go. It waits for a token that could reach an empty input, and not for one that could also reach a filled input. In loops and unstructured flow those differ from what actually happens *(inference; the spec itself lists WCP-37/38 support)* | Use an **XOR merge** at loop entry; keep OR joins outside loops |
| Activity starts twice after a parallel section | Several incoming flows into a task = uncontrolled flow (implicit XOR merge) | Add an explicit join gateway before the task |
| Non-interrupting boundary path rejoins and duplicates work | The boundary path is a parallel token | End it with its own End Event, or join deliberately (§10.5.6) |

## Loop entry pattern

```
   start ──▶◇✕──▶ [Work] ──▶◇✕── done ──▶ end
             ▲               │
             └──── retry ────┘
```

The loop-entry merge is **Exclusive**: each token passes immediately.
A Parallel join there deadlocks, because the retry flow never has a
token on the first pass.

## Single-token systems

If at most one token is ever alive (e.g. a re-entrant state machine
where each pass picks exactly one handler), every merge can safely be
an **XOR merge**. See [Event-as-State](./event-as-state.md).

## Workflow-pattern vocabulary

Pattern names come from van der Aalst et al. (Workflow Patterns
initiative). The BPMN spec itself lists the supported patterns in the
"Workflow Patterns Support" row of each gateway table (Tables 13.1–13.5):

| Pattern | Name | BPMN (spec table) |
|---------|------|------|
| WCP-2 | Parallel Split | ✚ fork (13.1) |
| WCP-3 | Synchronization | ✚ join (13.1) |
| WCP-4 | Exclusive Choice | ✕ fork (13.2) |
| WCP-5 | Simple Merge | ✕ join (13.2) |
| WCP-8 | Multi-Merge | ✕ join after parallel paths (13.2) |
| WCP-6 | Multi-Choice | ◯ fork (13.3) |
| WCP-7 / 37 / 38 | Structured / Acyclic / General Synchronizing Merge | ◯ join (13.3) |
| WCP-16 | Deferred Choice | Event-based gateway (13.4) |
| WCP-9 / 28 | Structured / Blocking Discriminator | ✱ join, 1-of-N (13.5) |
| WCP-30 / 31 | Structured / Blocking Partial Join | ✱ join, M-of-N (13.5) |

Related: [Join Blocking and Combine](./gateway-join-blocking.md),
[Task 1-in / 1-out](./task-one-in-one-out.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §10.5.6 (non-interrupting boundary merge warning), §13.3 (uncontrolled flow), §13.4 Tables 13.1–13.5 (Workflow Patterns Support rows)
[2] [Workflow Patterns — Control-Flow Patterns](http://www.workflowpatterns.com/patterns/control/) — pattern definitions
