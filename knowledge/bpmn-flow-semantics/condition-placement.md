---
type: Convention
title: Where Conditions Go in BPMN
description: Conditions live only on outgoing sequence flows of Exclusive, Inclusive and Complex gateways (or as mini-diamond conditional flows from activities) — never on incoming flows, never on Parallel or Event-based gateways; labels are not conditions.
tags: [bpmn, condition, conditionExpression, sequence-flow, gateway, convention]
timestamp: 2026-12-07T12:05:00-05:00
---

# Where Conditions Go in BPMN

## Rule

A condition (`conditionExpression`) is an attribute of an **outgoing
sequence flow**. It decides whether a token is placed on that flow.
Nothing evaluates a condition on an *incoming* flow.

## Allowed and forbidden placements

| Source of the flow | Condition allowed? | Notation | Spec |
|--------------------|:---:|----------|------|
| Exclusive ✕ gateway | ✅ | Plain line (no mini-diamond) | §8.4.13 |
| Inclusive ◯ gateway | ✅ | Plain line | §8.4.13 |
| Complex ✱ gateway | ✅ | Plain line | §8.4.13 |
| Parallel ✚ gateway | ❌ "A source Gateway MUST NOT be of type Parallel or Event" | — | §8.4.13 |
| Event-based gateway | ❌ outgoing flows "MUST NOT have a conditionExpression" | — | §10.6.6 |
| Activity | ✅ spec-legal, **discouraged** by convention | **Mini-diamond** at source end; needs ≥1 other outgoing flow | §8.4.13 |
| Any incoming flow | ❌ — no such concept | — | — |

## Related attributes that are not flow conditions

| Attribute | Lives on | Purpose |
|-----------|----------|---------|
| `default` | Exclusive / Inclusive / Complex gateway, Activity | Names the flow taken when all conditions are false (slash marker) |
| `activationCondition` / `activationExpression` | Complex gateway | Join-side trigger (e.g. 2-of-3) — gateway attribute, not a flow condition |
| Conditional Event | Catch event | Waits until a data condition becomes true — an *event*, not a routing condition |
| `name` (label) | Any flow | Display text only. A label like "approved" does **not** create a condition |

## Convention for clean models

1. Put every decision in an explicit ✕ / ◯ gateway.
2. Label each outgoing flow with the business outcome (`Allow`,
   `Deny`, `Ask`), and make the conditions mutually exclusive for ✕.
3. Mark one flow as default for ✕ / ◯ to avoid runtime exceptions.
4. Don't use conditional flows from activities. See
   [Task 1-in / 1-out](./task-one-in-one-out.md).

Related: [Fork as Fan-Out](./gateway-fork-fanout.md),
[Token and Data Semantics](./token-semantics.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §8.4.13 Sequence Flow (conditional and default flow rules, Figures 8.33–8.34), Table 8.69 (`conditionExpression`), §10.6.6 (Event-Based Gateway), Table 13.5 (Complex Gateway activation)
