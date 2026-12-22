---
type: Reference
title: Gateway Join — Blocking and Combine
description: Inbound token behavior of Exclusive, Inclusive, Parallel and Complex joins along two axes — timing (blocking vs non-blocking) and combine (merge into one token vs pass as-is) — with verbatim spec quotes.
tags: [bpmn, gateway, join, synchronization, blocking, merge, parallel, inclusive, exclusive, complex]
timestamp: 2026-12-22T12:35:00-05:00
---

# Gateway Join — Blocking and Combine

## Two axes

- **Timing**: does the gateway wait for other incoming tokens
  (blocking) or fire as soon as one arrives (non-blocking)?
- **Combine**: when it fires, does it consume several tokens and emit
  **one** (combine), or forward each token as-is?

## Summary table

| Gateway | Timing | Combine | Fires per arrival? |
|---------|--------|---------|--------------------|
| Exclusive ✕ | Non-blocking | Pass as-is | Yes — once per incoming token |
| Inclusive ◯ | Blocking on **active** branches only | Combine (consumes one token from each incoming flow that has one) | No |
| Parallel ✚ | Blocking on **all** incoming flows | Combine (consumes exactly one from each) | No |
| Complex ✱ | Blocking until `activationExpression` true | Combine; may **fire again** on reset | No (but up to twice per cycle) |

**Blocking always combines** in BPMN. The combination "blocking +
pass-as-is" does not exist in the spec.

"Combine" means token synchronization only. Data is never merged. See
[Token and Data Semantics](./token-semantics.md).

## Verbatim spec rules (Chapter 13)

**Parallel (Table 13.1)**
> The Parallel Gateway is activated if there is at least one token on
> each incoming Sequence Flow. The Parallel Gateway consumes exactly one
> token from each incoming Sequence Flow and produces exactly one token
> at each outgoing Sequence Flow. If there are excess tokens at an
> incoming Sequence Flow, these tokens remain at this Sequence Flow after
> execution of the Gateway.

**Exclusive (Table 13.2)**
> Each token arriving at any incoming Sequence Flows activates the
> gateway and is routed to exactly one of the outgoing Sequence Flows.

**Inclusive (Table 13.3)** — activation condition, verbatim:
> The Inclusive Gateway is activated if
> • At least one incoming Sequence Flow has at least one token and
> • For every directed path formed by sequence flow that
>   - starts with a Sequence Flow f of the diagram that has a token,
>   - ends with an incoming Sequence Flow of the inclusive gateway that has no token, and
>   - does not visit the Inclusive Gateway.
> • There is also a directed path formed by Sequence Flow that
>   - starts with f,
>   - ends with an incoming Sequence Flow of the inclusive gateway that has a token, and
>   - does not visit the Inclusive Gateway.

Plain reading: the gateway waits for an empty input only while some
token could still reach that input **and** the same token could not
reach an input that already has a token. Paths through the gateway
itself don't count. It does **not** wait until no more tokens can
arrive: a token that could reach both an empty and a filled input is
not waited for. "Active branch" is this bundle's shorthand. The spec
states the rule only in terms of paths.
> Upon execution, a token is consumed from each incoming Sequence Flow
> that has a token.

**Complex (Table 13.5)** — two phases:
1. *Waiting for start*: fires when `activationExpression` (e.g.
   `x1+x2+x3 >= 2`) becomes true; consumes the present tokens, evaluates
   outgoing conditions.
2. *Waiting for reset*: waits for the remaining expected tokens; on
   reset it consumes them and **evaluates outgoing conditions again**.
   That second evaluation may produce tokens, or none, and does not
   throw an exception.

## Common misreadings

| Misreading | Correct |
|------------|---------|
| A Parallel join duplicates each inbound token to every outbound flow | It **waits** for one token per inbound flow, emits one per outbound flow |
| Inclusive join does not merge | It **does** combine — it waits for all *active* branches |
| Complex join absorbs late tokens silently | On reset it re-evaluates outgoing conditions and can fire again |

Related: [Pairing Pitfalls](./gateway-pairing-pitfalls.md),
[Gateway Direction](./gateway-direction.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §13.4, Tables 13.1 (Parallel), 13.2 (Exclusive), 13.3 (Inclusive), 13.5 (Complex)
