---
type: Reference
title: Gateway Pattern Table (Fork × Join Use Cases)
description: One-grid summary of every BPMN gateway type against four behaviours — multi-path fork, single-path fork, blocking join, pass-through join — marking best use, supported, and unsupported cells, with the hazard of each join.
tags: [bpmn, gateway, fork, join, pattern-table, exclusive, inclusive, parallel, event-based, complex, deadlock, multi-merge, workflow-patterns]
timestamp: 2026-12-22T12:35:00-05:00
---

# Gateway Pattern Table

A decision grid: pick the row for the gateway, the column for the
behaviour you need. Spec limits (❌) are normative; best-use and
supported marks (✅ 🟡) are non-normative conventions from this bundle.

## Column definitions

| Group | Column | Meaning |
|:--|:--|:--|
| **Fork (Outbound)** | **Multi-path (Concurrent)** | One token in, several tokens out at the same time |
| | **Single-path (Choice)** | One token in, one token out on exactly one branch |
| **Join (Inbound)** | **Blocking (Synchronizing)** | Waits for the tokens it needs (all, active, or M of N), takes them, and sends out **one** |
| | **Non-blocking (Pass-through)** | Each token that arrives goes straight on: one in, one out, every time |

Forks never wait for several tokens; the only fork that waits at all is
the event-based gateway (for an event), and it sends out one token. So
"blocking" describes joins only.

## Legend

| Icon | Meaning |
|:--:|:--|
| ✅ | Best use case |
| 🟡 | Supported, but another gateway usually fits better |
| ❌ | Not supported by the spec |
| ⚠️ | Best use, but has a known hazard (see the note) |

## Table

| Gateway | Fork (Outbound) | | Join (Inbound) | |
|:--|:--:|:--:|:--:|:--:|
| | **Multi-path (Concurrent)** | **Single-path (Choice)** | **Blocking (Synchronizing)** | **Non-blocking (Pass-through)** |
| ✕ Exclusive | ❌ | ✅ ¹ | ❌ | ✅⚠️ ² |
| ◯ Inclusive | ✅ ³ | 🟡 ⁴ | ✅⚠️ ⁵ | ❌ |
| ✚ Parallel | ✅ ⁶ | ❌ | ✅⚠️ ⁷ | ❌ |
| Event-based (exclusive) | ❌ ⁸ | ✅ ⁹ | ❌ | 🟡 ¹⁴ |
| Event-based (parallel, instantiating) | 🟡 ¹⁰ | ❌ | ❌ | ❌ |
| ✱ Complex | 🟡 ¹¹ | 🟡 ¹¹ | ✅ ¹² | ❌ ¹³ |

## Notes

1. **Exclusive Choice (WCP-4).** Conditions are checked in order, and the first true one wins. Write conditions that can't overlap, because the order isn't shown on the diagram.
2. **Simple Merge (WCP-5).** Use it only where at most one token can arrive: after a ✕ fork, at a loop entry, or in a single-token state machine. ⚠️ **Duplicate work:** after a ✚ or ◯ fork, everything after the merge runs once per arriving token (Multi-Merge, WCP-8). The spec lists Multi-Merge as a supported pattern (Table 13.2), so it's a hazard only when you didn't intend it.
3. **Multi-Choice (WCP-6).** Every flow whose condition is true gets a token. If no condition is true, the default flow is taken. If there's no default flow, the engine throws an exception.
4. This happens only when one condition turns out true at runtime. If it's always exactly one, use ✕.
5. **Synchronizing Merge (WCP-7; the spec also lists WCP-37 and WCP-38).** Waits only for **active** incoming flows. "Active" is this bundle's word, not the spec's. The rule in Table 13.3 is: an empty input is waited for while some token could still reach it **and** that same token can't reach an input that already has a token. Paths through the gateway itself don't count. Use it to close a ◯ fork. ⚠️ **Surprises in loops and unstructured flow** *(inference, not stated in the spec)*. The rule looks at where a token *could* go, not where it will go. So it waits on a token that may never come this way until that token moves on, and forever if that token is stuck. It also doesn't wait for a token that could reach a filled input too, so that token may arrive after the gateway has fired and make it fire again. Prefer a ✕ merge at loop entries.
6. **Parallel Split (WCP-2).** Every branch gets a token. Conditions aren't allowed.
7. **Synchronization (WCP-3).** Waits for a token on **every** incoming flow. Use it to close a ✚ fork. ⚠️ **Deadlock:** if any incoming flow can end up with no token, the join waits forever. This happens after a ✕ fork, after a ◯ fork whenever a condition is false (it depends on the data, so happy-path tests can miss it), or at a loop entry. *(That it hangs silently, with no error, is an inference: the spec defines no timeout for a waiting join.)*
8. Exclusive in both forms. A mid-process event gateway must be exclusive (Table 10.127), and the exclusive instantiating variant also picks exactly one path.
9. **Deferred Choice (WCP-16).** The first event to occur wins. This is the **only fork that waits**: it holds the token until an event arrives. Its outgoing flows carry no conditions.
10. Only at process start, with no incoming flow. The first event starts the instance, and the other events are still expected before it completes normally. Not Single-path: no path is ruled out.
11. Conditions work like ◯ (0..N tokens per phase). Use ◯ unless you need the gateway's own state.
12. **Partial join / Discriminator (WCP-9, 28, 30, 31).** Fires once its `activationExpression` is true, for example 2 of 3 tokens. On reset it takes the remaining tokens and checks its outgoing conditions again, so it may fire a second time in the same cycle.
13. With a 1-of-N setting it fires on the first token, but it holds back the later ones until reset. It doesn't let each token through.
14. The spec gives the event-based gateway **pass-through** merging: "pass-through semantics for a set of incoming branches (merging behavior)" (§13.4.4, Figure 13.6). It still needs two or more outgoing flows (§10.6.6), so it can never be a plain join. With several incoming flows it's a Mixed gateway. A separate ✕ merge in front of it is clearer.

## How to read it

- **❌ marks a spec limit.** The gateway cannot behave that way (Tables 13.1–13.5, 10.127).
- **✅ and 🟡 are judgement**, based on this bundle's conventions. The spec doesn't rank uses.
- **Pairing rule:** close a ✅ fork with the ✅ join in the **same row**.

| Join | Hazard | Trigger | Note |
|:--|:--|:--|:--:|
| ✕ Exclusive | **Duplicate work** | Upstream ✚ or ◯ fork | 2 |
| ◯ Inclusive | **Waits on a token that never comes, or fires again for a late token** *(inference)* | Loops, unstructured flow | 5 |
| ✚ Parallel | **Deadlock** | Upstream ✕ or ◯ fork, or a loop entry | 7 |

- **Joins never merge data.** They only line up tokens. If parallel branches write the same variable, the last write wins. Have each branch write its own data object, then combine them in a task after the join. See [Token and Data Semantics](./token-semantics.md).
- **Mixed gateways** (many in and many out) aren't in this grid, except for note 14. They're discouraged: draw a join followed by a fork instead. See [Gateway Direction](./gateway-direction.md).

Related: [Fork as Fan-Out](./gateway-fork-fanout.md),
[Join Blocking and Combine](./gateway-join-blocking.md),
[Pairing Pitfalls](./gateway-pairing-pitfalls.md),
[Event-Based Gateway](./event-based-gateway.md),
[Common Misconceptions](./common-misconceptions.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — Tables 13.1–13.5 (gateway execution semantics and Workflow Patterns Support rows), Table 10.127 (Event-Based Gateway attributes), §10.6.6 (Event-Based Gateway), §13.4.4 (Event-Based Gateway merging)
[2] [Workflow Patterns — Control-Flow Patterns](http://www.workflowpatterns.com/patterns/control/) — WCP definitions
[3] Note 5 was checked against Table 13.3 of formal/2013-12-09 on 2026-12-22. The rule matches; the verbatim text is in [Join Blocking and Combine](./gateway-join-blocking.md). Note 14 was checked against §13.4.4 and §10.6.6.
