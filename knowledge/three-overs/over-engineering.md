---
type: Definition
title: Over-engineering (Implementation)
description: Not selecting the simplest implementation that satisfies the specification — the opposite of KISS; anchored on Efficiency — weigh alternatives, pick the simplest.
tags: [three-overs, over-engineering, under-engineering, implementation, kiss, efficiency]
timestamp: 2026-12-21T21:08:00-05:00
---

# Over-engineering — Implementation

**Scope:** implementation only. **Anchor:** Efficiency.

## Definition

Over-engineering is **not selecting the simplest implementation that
satisfies the specification**. It is the opposite of KISS (Keep It
Simple, Stupid). Efficiency requires **having alternatives and picking
the simplest one** that meets the spec. The spec is the only judge of
what is required.

## Failure modes (Over)

| Mode | Description |
|---|---|
| Corner-case polishing | Handling inputs or states the spec does not require |
| Speculative generality | Abstractions, config knobs or extension points with a single use |
| Gold-plating | Unrequested features, refactors or side fixes |
| Heavy mechanism | A framework, layer or tool where plain code meets the spec |
| Single-option build | Implementing the first design that comes to mind without weighing a simpler alternative |

## Observable signal

Complexity that traces to no spec requirement: an abstraction with one
implementation, handling for an unspecified case, or a diff touching
files outside the task.

## Balance point

1. Identify at least two alternatives that satisfy the spec.
2. Pick the simplest.
3. Implement exactly what the spec requires.

## Not over-engineering

Anything the spec requires, including error handling, security
controls and non-functional requirements. If a needed behaviour is
missing from the spec, raise it as a spec gap
([under-thinking](./over-thinking.md)) instead of adding it silently.

## Under-engineering (opposite failure)

An implementation simpler than the spec allows, so spec requirements
go unmet: missing required behaviour, skipped required error handling,
or shortcuts that break stated constraints.

## Related

- [Framework](./three-overs-framework.md)
- [Over-thinking](./over-thinking.md): the spec this layer is bound by
