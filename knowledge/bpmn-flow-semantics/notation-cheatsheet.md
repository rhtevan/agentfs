---
type: Reference
title: BPMN Flow Notation Cheat Sheet
description: Compact visual reference for BPMN 2.0 events, gateways, connectors, flow markers, task types and activity markers used in process-flow diagrams.
tags: [bpmn, notation, cheatsheet, events, gateways, sequence-flow, markers]
timestamp: 2026-12-07T12:05:00-05:00
---

# BPMN Flow Notation Cheat Sheet

## Events

| Position | Border | Catch marker | Throw marker |
|----------|--------|--------------|--------------|
| Start | Single **thin** circle | Unfilled (catch only) | — |
| Intermediate | **Double** thin circle | Unfilled | **Filled** |
| End | Single **thick** circle | — | Filled (throw only) |
| Boundary, interrupting | Double circle, **solid** | Unfilled | — |
| Boundary, non-interrupting | Double circle, **dashed** | Unfilled | — |

| Trigger marker | Meaning |
|----------------|---------|
| (none) | None — start/end, or intermediate "change of state" (Table 10.89) |
| ✉ envelope | Message |
| ◷ clock | Timer |
| ≣ page | Conditional |
| △ triangle | Signal |
| ⚡ zigzag | Error |
| ⬆ arrowhead | Escalation |
| ⏪ double rewind | Compensation |
| ✕ | Cancel (transaction) |
| ➔ arrow | Link (goto within a level) |
| ⬠ pentagon | Multiple (any one) |
| ✚ outlined plus | Parallel Multiple (all) |
| ● filled circle (end only) | Terminate |

## Gateways

| Marker | Type | Detail |
|--------|------|--------|
| ✕ or blank | Exclusive | [Fork as Fan-Out](./gateway-fork-fanout.md) |
| ◯ | Inclusive | [Join Blocking and Combine](./gateway-join-blocking.md) |
| ✚ | Parallel | |
| ✱ | Complex | |
| ◎⬠ | Event-based | [Event-Based Gateway](./event-based-gateway.md) |

## Connectors

| Connector | Line | Carries |
|-----------|------|---------|
| Sequence Flow | Solid, filled arrowhead | Tokens (control) within a pool |
| Conditional flow from an activity | Solid, **mini-diamond** at source | Token if condition true |
| Default flow | Solid, **slash** at source | Token if all others false |
| Message Flow | **Dashed**, open circle at source, open arrowhead | Messages between pools; no tokens |
| Association | **Dotted** | Annotations, data, compensation link; no tokens |
| Data Association | Dotted with arrowhead | Data in/out of activities; no tokens |

## Task type markers (top-left icon)

| Icon | Type |
|------|------|
| Filled envelope | Send |
| Unfilled envelope | Receive |
| Person | User |
| Gears | Service |
| Script page | Script |
| Hand | Manual |
| Table | Business Rule |

## Activity markers (bottom-centre)

| Marker | Meaning |
|--------|---------|
| ⊞ | Collapsed sub-process |
| ↻ | Standard loop |
| ‖‖‖ (vertical bars) | Parallel multi-instance |
| ☰ (horizontal bars) | Sequential multi-instance |
| ⏪ | Compensation activity |
| ~ | Ad-hoc sub-process |

## Containers

| Shape | Meaning |
|-------|---------|
| Rounded rectangle, thin | Sub-process (expanded) |
| Rounded rectangle, **double** border | Transaction sub-process |
| Rounded rectangle, **dotted** border | Event sub-process (no sequence flows in/out) |
| Rounded rectangle, **thick** border | Call activity |
| Pool / lane | Participant / role partition |

Related: [Boundary Events](./boundary-events.md),
[Condition Placement](./condition-placement.md).

# Citations

[1] [OMG BPMN 2.0.2, formal/2013-12-09](https://www.omg.org/spec/BPMN/2.0.2/PDF) — §7.3 (BPMN Elements, basic and extended modeling elements), §8.4.13 (Sequence Flow markers), §10.2 (Activities, task types and markers), §10.5 (Events, Tables 10.89–10.90), §10.6 (Gateways)
