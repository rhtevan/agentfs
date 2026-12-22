---
type: Framework
title: The Three Overs — Framework
description: Over-thinking, over-engineering and over-reacting as layer-scoped failures of proportion, each anchored on one quality (Value, Efficiency, Effectiveness) with an Under counterpart.
tags: [three-overs, over-thinking, over-engineering, over-reacting, proportionality, agent-behavior]
timestamp: 2026-12-21T21:08:00-05:00
---

# The Three Overs — Framework

Each "Over" is a failure of proportion at **exactly one layer** of the
delivery lifecycle. Each layer is judged by one quality. Each Over has
an **Under** counterpart on the other side of a balance point. The
focus is the Over side. The Under side is defined so that a correction
for an Over does not overshoot into its opposite.

| Over | Layer (only) | Anchor quality | Core question | Balance point |
|---|---|---|---|---|
| [Over-thinking](./over-thinking.md) | Design and specification | **Value** | Does this decision serve a core value? | Keep only decisions that trace to a core value |
| [Over-engineering](./over-engineering.md) | Implementation | **Efficiency** | Is this the simplest alternative that satisfies the spec? | Compare alternatives, pick the simplest (KISS) |
| [Over-reacting](./over-reacting.md) | Operations | **Effectiveness** | Does this action remove the root cause? | Investigate to the root cause, then act on it |

## Scope discipline

- The three Overs do not overlap. A spec gap is an over/under-thinking
  issue even when it surfaces during implementation. The implementer
  does not compensate for it by adding unspecified handling, because
  that would be over-engineering.
- The specification is the contract between layers: design decides
  *what* (Value), implementation decides *how* (Efficiency), operations
  keeps it *working* (Effectiveness).

## Over / Under axis

| Layer | Under (too little) | Balance | Over (too much) |
|---|---|---|---|
| Design | Under-thinking: core capability or acceptance criteria missing | Value-aligned spec | Over-thinking: decisions without a core value |
| Implementation | Under-engineering: spec requirements unmet | Simplest alternative meeting the spec | Over-engineering: complexity beyond the spec |
| Operations | Under-reacting: delay or inaction once the cause is known | Root cause found, effective action | Over-reacting: fixing what you see without investigating |

## Relevance to agents

Frontier (T4) models tend toward the Over side at every layer. AgentFS
is an operations-focused agent framework, so its principle work targets
**over-reacting** first. See the Principle Factory candidates in
[principles-test-catalogue](../agentfs-engineering-evolution/principles-test-catalogue.md)
("Proportionate response" targets over-reacting; "Smallest sufficient
change" targets over-engineering).
