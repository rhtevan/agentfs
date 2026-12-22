---
type: Reference
title: Gateway Types and Direction (Fork, Join, Mixed)
description: Which BPMN 2.0 gateway types support diverging (fork), converging (join) and mixed use, and what gatewayDirection constrains.
tags: [bpmn, gateway, fork, join, mixed, gatewayDirection]
timestamp: 2026-12-22T12:35:00-05:00
---

# Gateway Types and Direction

## The five gateway types

| Gateway | Marker | Fork routes by | Join waits for |
|---------|--------|----------------|----------------|
| Exclusive | ✕ (or blank diamond) | Ordered conditions, first true wins | Nothing — each token passes |
| Inclusive | ◯ | All conditions, every true flow | Active flows only (Table 13.3 path rule) |
| Parallel | ✚ | Unconditional — all flows | One token on every incoming flow |
| Event-based | Pentagon in a double circle | First event to occur | Nothing — pass-through merge (§13.4.4) |
| Complex | ✱ | Conditions (like Inclusive) | `activationExpression` (e.g. 2-of-3) |

## gatewayDirection attribute (Table 8.46)

| Value | Incoming | Outgoing |
|-------|----------|----------|
| `Unspecified` (default) | any | any |
| `Converging` (join) | many | **≤ 1** |
| `Diverging` (fork) | **≤ 1** | many |
| `Mixed` | **many** | **many** (both required, §10.6.1) |

## Support matrix

| Gateway | Fork (1→N) | Join (N→1) | Mixed (N→M) |
|---------|:---:|:---:|:---:|
| Exclusive | ✅ | ✅ | ✅ (discouraged) |
| Inclusive | ✅ | ✅ | ✅ (discouraged) |
| Parallel | ✅ | ✅ | ✅ (discouraged) |
| Complex | ✅ | ✅ | ✅ (discouraged) |
| Event-based | ✅ | ❌ (needs ≥ 2 outgoing) | ✅ (pass-through merge; discouraged) |

Event-based gateways must have two or more outgoing flows, and those
flows carry no conditions (§10.6.6). So it can never be a plain
N→1 join. It can merge, though: the spec gives it "pass-through
semantics for a set of incoming branches (merging behavior)"
(§13.4.4, Figure 13.6), and with several incoming flows it is Mixed.
The instantiating variant has **no** incoming flow. See [Event-Based Gateway](./event-based-gateway.md).

## Why avoid Mixed

- A mixed gateway's join semantics and fork semantics are the **same type**.
  You can't express "AND-join then XOR-split" in one shape.
- The Common Executable conformance sub-class (Table 2.3) lists
  `exclusiveGateway` and `parallelGateway` with gatewayDirection
  **"only converging and diverging"** (verbatim). Models aimed at
  tools that claim only this sub-class should not use Mixed for them
  *(judgement)*.

## Gateways in the conformance sub-classes (§2.2, Tables 2.1–2.3)

| Gateway | Descriptive (2.1) | Analytic (2.2) | Common Executable (2.3) |
|---------|:---:|:---:|:---:|
| Exclusive | ✅ | ✅ (adds `default`) | ✅ gatewayDirection only converging/diverging |
| Parallel | ✅ | ✅ | ✅ gatewayDirection only converging/diverging |
| Inclusive | — | ✅ | **—** |
| Event-based | — | ✅ | ✅ gatewayDirection not restricted |
| Complex | — | **—** | **—** |

Analytic contains all of Descriptive. Common Executable is a separate
list. Anything not in a sub-class is only in full Process Modeling
Conformance, which covers "all Gateway types" (§2.2.2). A tool that
claims only Common Executable doesn't have to support Inclusive or
Complex gateways (§2.2.2: "All the elements in the sub-class MUST be
supported"). Whether a given engine supports them is a product
question, not a spec one.

Spec quirks *(inference: these look like editorial errors)*:
Table 2.3 footnote d mentions an inclusive gateway, which the table
doesn't list. Footnotes a and b read "Multiple outgoing connections are
only allowed for converging Gateways" and "... for diverging Gateways",
which looks swapped. Table 2.2 gives `inclusiveGateway` the attribute
`eventGatewayType`.
- Style convention: draw a **join gateway followed by a fork gateway**.

```
   ──▶◇✚──▶◇✕──▶ A        join (AND) then split (XOR):
   ──▶╯      ╰──▶ B        two shapes, unambiguous
```

Related: [Fork as Fan-Out](./gateway-fork-fanout.md),
[Join Blocking and Combine](./gateway-join-blocking.md),
[Pairing Pitfalls](./gateway-pairing-pitfalls.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §2.2.1–2.2.2, Tables 2.1–2.3 (conformance sub-classes), Table 8.46 (Gateway attributes), §10.6.1 (Sequence Flow considerations), §10.6.6 (Event-Based Gateway), §13.4.4 (Event-Based Gateway merging), Table 13.3 (Inclusive)
