---
type: Reference
title: Gateway Fork as Conditional Fan-Out
description: Diverging gateways are fan-out with a cardinality rule — Parallel all, Inclusive one-or-more, Exclusive exactly one, Event-based exactly one by event race; never zero.
tags: [bpmn, gateway, fork, fan-out, exclusive, inclusive, parallel, default-flow]
timestamp: 2026-12-07T12:05:00-05:00
---

# Gateway Fork as Conditional Fan-Out

Every diverging gateway is a fan-out. The type decides **how many**
outgoing flows receive a token and **how** they are chosen.

## Fan-out cardinality

| Gateway | Tokens produced | Selection rule | No condition true |
|---------|-----------------|----------------|-------------------|
| Parallel ✚ | **all** N | Unconditional (no conditions allowed) | n/a |
| Inclusive ◯ | **1..N** | Evaluate **all** conditions (any order); every true flow gets a token | Default flow, else **exception** |
| Exclusive ✕ | **exactly 1** | Evaluate conditions **in order**; first true wins | Default flow, else **exception** |
| Complex ✱ | 0..N (per phase) | Conditions, may reference gateway state | Default flow; no exception on reset |
| Event-based | **exactly 1** | First event to occur wins (race) | n/a — waits |

A regular fork never produces **zero** tokens: either a default flow
fires or the engine throws an exception (Tables 13.2, 13.3).

## Overlapping conditions

Given `amount > 100` and `amount > 1000` with `amount = 5000`:

| Gateway | Result |
|---------|--------|
| Exclusive | Only the first listed true flow fires |
| Inclusive | Both flows fire (two parallel tokens) |

Exclusive order is a model property. Diagrams don't show it, so write
conditions that are **mutually exclusive** to avoid hidden
order dependence.

## Default flow

- Drawn with a **slash marker** at the source end.
- Allowed from Exclusive, Inclusive, Complex gateways and from Activities.
- Taken only if all other outgoing conditions are false (§8.4.13).
- Should not itself carry a `conditionExpression`.

## Data used by conditions

Conditions read process data in scope, not token payload. See
[Token and Data Semantics](./token-semantics.md).

Related: [Gateway Direction](./gateway-direction.md),
[Condition Placement](./condition-placement.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §8.4.13 (Sequence Flow, default flow), Table 13.1 (Parallel), Table 13.2 (Exclusive), Table 13.3 (Inclusive), Table 13.4 (Event-Based), Table 13.5 (Complex)
