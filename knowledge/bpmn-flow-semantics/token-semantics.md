---
type: Reference
title: BPMN Token and Data Semantics
description: A token marks position in the flow; gateway conditions evaluate process data in scope when the token arrives; a join synchronizes tokens and never merges data.
tags: [bpmn, token, data-object, scope, gateway, condition, join]
timestamp: 2026-12-07T12:05:00-05:00
---

# BPMN Token and Data Semantics

## One-line model

> A **token marks position** (where control is). **Conditions evaluate
> process data in scope** at the moment the token arrives. A **join
> synchronizes tokens; it never merges data**.

## What a token is

- The BPMN 2.0.2 spec defines a token as a *theoretical concept* used to
  describe execution behavior. Tools are **not required** to implement
  tokens at all (§7.2).
- A Start Event produces a token that must eventually be consumed by an
  End Event (which may be implicit).
- Tokens travel only along **Sequence Flows**. They never travel along
  Message Flows or Data Associations.

## Where data lives

| Holder | Lifecycle / visibility | Spec |
|--------|------------------------|------|
| Data Object | Tied to the lifecycle of its parent Process or Sub-Process | §10.4.1 |
| Data Input / Output | Bound to an Activity's I/O specification | §10.4.1 |
| Scope (Process, Sub-Process, Activity, multi-instance body) | Defines visibility of Data Objects, event resolution, start/stop of token execution | §10.5.7 |
| Data Association | Moves data in/out of activities; **tokens do not flow along it** and it has no direct effect on control flow | §10.4.1 |

Data is attached to a **scope**, not to a token.

## How conditions work if tokens carry no data

A gateway condition (`conditionExpression`) is a boolean expression
evaluated **against the data visible in the scope** when the token
reaches the gateway. The token is only placed on that outgoing flow if
the expression is true (Table 8.69).

The spec contrasts this with the Event-Based Gateway, which routes
"based on Events that occur, rather than the evaluation of Expressions
using Process data (as with an Exclusive or Inclusive Gateway)"
(§10.6.6). That sentence names Process data, not token payload, as the
input to Exclusive/Inclusive conditions.

```
 [Assess risk] ──writes──▶ (riskScore)          ← data object in scope
       │
       ▼  token
      ◇✕  riskScore > 70 ? ──▶ [Manual review]  ← condition reads scope data
         default         ──▶ [Auto approve]
```

## Engine caveat (non-normative)

Execution engines such as Camunda, Flowable and Zeebe let an execution
(a runtime "token") hold **local variables**. That is an engine feature
layered on top of BPMN, not a spec concept. Portable models should keep
routing data in Data Objects / process variables in scope.

## Joins synchronize; they do not merge data

- A Parallel or Inclusive join **consumes tokens and emits one** — that
  is token synchronization only.
- If two parallel branches write the *same* variable, the result is a
  last-write-wins race. The join does not reconcile them.
- To combine branch results:
  - each branch writes its **own** data object (e.g. `quoteA`,
    `quoteB`), then an **aggregation task after the join** reads both; or
  - use a **multi-instance activity** with an output collection, then
    an aggregation task.

See [Join Blocking and Combine](./gateway-join-blocking.md) for the token
rules of each join.

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §7.2 (token concept), Table 8.69 (`conditionExpression`), §10.4.1 (Data Objects, Data Associations), §10.5.7 (Scopes), §10.6.6 (Event-Based Gateway)
