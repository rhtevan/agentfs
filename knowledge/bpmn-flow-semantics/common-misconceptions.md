---
type: Lesson
title: Common BPMN Flow Misconceptions
description: Frequently held but wrong beliefs about BPMN tasks, gateways, tokens and events, each with the correction and the spec clause that settles it.
tags: [bpmn, misconceptions, lesson, gateway, token, task, event-based-gateway, complex-gateway]
timestamp: 2026-12-22T12:35:00-05:00
---

# Common BPMN Flow Misconceptions

Each row: the belief, why it's wrong, and where to check.

## Tasks

| Misconception | Correction | Source |
|---------------|-----------|--------|
| The spec restricts a task to 1 incoming and 1 outgoing flow | The spec allows many of each. Many-in = uncontrolled flow (implicit XOR merge, task runs once per token). Many-out = implicit AND split, or OR split if conditioned. 1:1 is a **style convention** | §10.2.2, §13.3; [Task 1-in / 1-out](./task-one-in-one-out.md) |
| Two flows out of a task mean "either/or" | Unconditioned outgoing flows **all** fire (parallel split) | §13.3 Figure 13.1 |
| A boundary event breaks the task's 1:1 rule | The exception flow leaves the **event**, not the task | §10.5.6; [Boundary Events](./boundary-events.md) |
| Every boundary trigger can be non-interrupting | Error and Cancel are interrupting only. Compensation is neither (it runs after completion) | Table 10.90 |

## Gateways — joins

| Misconception | Correction | Source |
|---------------|-----------|--------|
| A Parallel join duplicates each inbound token to all outbound flows | It **waits** for one token on **every** inbound flow, consumes one from each, and emits one per outbound flow | Table 13.1 |
| Exclusive and Inclusive joins both pass tokens through un-merged | Exclusive passes each token (non-blocking). Inclusive **blocks** on active branches and **combines** | Tables 13.2, 13.3 |
| A blocking join may still pass tokens as-is | In BPMN every blocking join combines; "blocking + pass-as-is" does not exist | Tables 13.1, 13.3, 13.5; [Join Blocking](./gateway-join-blocking.md) |
| A Complex gateway silently absorbs late tokens after firing | On reset it consumes the remaining tokens and **re-evaluates outgoing conditions**, so it may fire again | Table 13.5 |
| A join merges branch data | Joins synchronize **tokens** only; concurrent writes to one variable race | §10.4.1; [Token and Data](./token-semantics.md) |
| An Exclusive merge is always safe: it never waits, so it can't deadlock or duplicate work | It can't deadlock, but it forwards **every** arriving token. After a ✚ or ◯ fork, the next activity runs once per token (Multi-Merge, WCP-8). Safe only where at most one token can arrive | Table 13.2; [Pairing Pitfalls](./gateway-pairing-pitfalls.md), [Pattern Table](./gateway-pattern-table.md) |
| An Inclusive join waits until no more tokens can arrive | It waits for an empty input only while some token could reach it **and** that token could not reach a filled input. A token that could reach both is not waited for | Table 13.3 (verbatim in [Join Blocking](./gateway-join-blocking.md)) |
| A Parallel join is safe anywhere, as long as it closes a parallel section | At a **loop entry** the loop-back flow has no token on the first pass, so the join waits forever. Use an ✕ merge at loop entries | Table 13.1; [Pairing Pitfalls](./gateway-pairing-pitfalls.md), [Pattern Table](./gateway-pattern-table.md) |

## Gateways — forks and conditions

| Misconception | Correction | Source |
|---------------|-----------|--------|
| Conditions can sit on a gateway's incoming flows | Conditions exist only on **outgoing** sequence flows | §8.4.13 |
| A Parallel or Event-based gateway can have conditional outflows | Forbidden for both | §8.4.13, §10.6.6 |
| A flow label is a condition | `name` is display text; the condition is `conditionExpression` | Table 8.69 |
| An exclusive fork with no true condition just stops | It takes the default flow, or **throws an exception** if there is none | Table 13.2 |
| Exclusive and Inclusive behave the same when conditions overlap | ✕ takes only the first true flow (in order); ◯ takes **all** true flows | Tables 13.2, 13.3; [Fork as Fan-Out](./gateway-fork-fanout.md) |

## Tokens and data

| Misconception | Correction | Source |
|---------------|-----------|--------|
| Tokens carry the data that conditions test | Conditions evaluate **process data in scope**. Tokens are a theoretical position marker that tools need not implement | §7.2, §10.6.6 |
| Data is never per-execution | Correct for the spec. But engines (Camunda, Flowable, Zeebe) add execution-local variables as an extension | Engine docs (non-normative) |

## Event-based gateway

| Misconception | Correction | Source |
|---------------|-----------|--------|
| Its icon is a plain pentagon in a diamond | Pentagon inside a **double circle** (catch Multiple Intermediate). The instantiating variant has a single circle | §10.6.6 Fig. 10.115–10.119; [Event-Based Gateway](./event-based-gateway.md) |
| The parallel instantiating variant waits for all events before starting | It instantiates on the **first** event; the others stay active and are expected before normal completion | §10.6.6 |
| A mid-process event gateway can be parallel | A non-instantiating event gateway must be **Exclusive** | §10.6.6, Table 10.127 |
| An event gateway is diverging only; it can never merge | The spec gives it "pass-through semantics for a set of incoming branches (merging behavior)". It needs ≥ 2 outgoing flows, so a multi-in event gateway is Mixed | §13.4.4 Fig. 13.6, §10.6.6; [Event-Based Gateway](./event-based-gateway.md) |

## Modelling state machines

| Misconception | Correction | Source |
|---------------|-----------|--------|
| A UML state diagram is the only fit for a state machine | BPMN can model it with events as states and tasks as handlers. That also shows priority dispatch and persistence | [Event-as-State](./event-as-state.md) |
| Common Executable conformance covers every gateway type | Table 2.3 lists only `exclusiveGateway`, `parallelGateway` and `eventBasedGateway`. **Inclusive and Complex are absent.** Inclusive is in Analytic (Table 2.2); Complex is in no sub-class, only full Process Modeling Conformance | §2.2.1–2.2.2, Tables 2.1–2.3; [Gateway Direction](./gateway-direction.md) |
| A mixed gateway is a neat way to join-then-split | Mixed applies one type to both sides. Common Executable conformance excludes Mixed for ✕/✚. Draw a join followed by a split | Table 2.3, §10.6.1; [Gateway Direction](./gateway-direction.md) |

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §7.2, §2.2, Tables 2.1–2.3, §8.4.13, Table 8.69, §10.2.2, §10.4.1, §10.5.6, Table 10.90, §10.6.1, §10.6.6, Table 10.127, §13.3, §13.4.4, Tables 13.1–13.5
