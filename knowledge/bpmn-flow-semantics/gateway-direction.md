---
type: Reference
title: Gateway Types and Direction (Fork, Join, Mixed)
description: Which BPMN 2.0 gateway types support diverging (fork), converging (join) and mixed use, and what gatewayDirection constrains.
tags: [bpmn, gateway, fork, join, mixed, gatewayDirection]
timestamp: 2026-12-07T12:05:00-05:00
---

# Gateway Types and Direction

## The five gateway types

| Gateway | Marker | Fork routes by | Join waits for |
|---------|--------|----------------|----------------|
| Exclusive | ✕ (or blank diamond) | Ordered conditions, first true wins | Nothing — each token passes |
| Inclusive | ◯ | All conditions, every true flow | Tokens that can still arrive |
| Parallel | ✚ | Unconditional — all flows | One token on every incoming flow |
| Event-based | Pentagon in a double circle | First event to occur | — (diverging only) |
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
| Event-based | ✅ only | ❌ | ❌ |

Event-based gateways must have two or more outgoing flows, and those
flows carry no conditions (§10.6.6). The instantiating variant has
**no** incoming flow. See [Event-Based Gateway](./event-based-gateway.md).

## Why avoid Mixed

- A mixed gateway's join semantics and fork semantics are the **same type**.
  You can't express "AND-join then XOR-split" in one shape.
- The Common Executable conformance sub-class (Table 2.3) lists
  `exclusiveGateway` and `parallelGateway` with gatewayDirection
  **"only converging and diverging"**. Executable-portable models should
  not use Mixed.
- Style convention: draw a **join gateway followed by a fork gateway**.

```
   ──▶◇✚──▶◇✕──▶ A        join (AND) then split (XOR):
   ──▶╯      ╰──▶ B        two shapes, unambiguous
```

Related: [Fork as Fan-Out](./gateway-fork-fanout.md),
[Join Blocking and Combine](./gateway-join-blocking.md),
[Pairing Pitfalls](./gateway-pairing-pitfalls.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — Table 2.3 (Common Executable sub-class), Table 8.46 (Gateway attributes), §10.6.1 (Sequence Flow considerations), §10.6.6 (Event-Based Gateway)
