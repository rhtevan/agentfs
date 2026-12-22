---
type: Definition
title: Over-thinking (Design and Specification)
description: Design or specification decisions that do not align with a core value; anchored on Value — every decision traces to a core value or is eliminated.
tags: [three-overs, over-thinking, under-thinking, design, specification, value]
timestamp: 2026-12-21T21:08:00-05:00
---

# Over-thinking — Design and Specification

**Scope:** design and specification only. **Anchor:** Value.

## Definition

Over-thinking is making design or specification decisions that do not
align with a core value. **Every design and specification decision must
trace to a core value. A decision that does not should be eliminated.**

## Failure modes (Over)

| Mode | Description |
|---|---|
| Scope dilution | Low-value features specified with the same depth as the capabilities that deliver the core value |
| Speculative requirements | Designing for future users, scale or needs that no stakeholder has stated |
| Analysis paralysis | Continuing to compare options after the value criteria already select one |
| Premature detail | Fixing implementation choices that the design does not need to fix |

## Observable signal

Spec content (requirement, section, option, open question) that traces
to no stated core value or acceptance criterion.

## Balance point

The smallest set of capabilities that delivers the core value, each
traceable to it. Decide as soon as the value criteria select an option.

## Not over-thinking

- Resolving an ambiguity whose readings lead to different products.
- Analysing a risk that threatens the core value.
- Non-functional requirements stated by stakeholders.

## Under-thinking (opposite failure)

Core capabilities missing, ambiguities left open that change the
product, no acceptance criteria, or risks to the core value ignored.
A failure mode that matters but is missing from the spec is
under-thinking. It is fixed in the spec, not in the implementation.

## Related

- [Framework](./three-overs-framework.md)
- [Over-engineering](./over-engineering.md): the next layer, bound by this spec
