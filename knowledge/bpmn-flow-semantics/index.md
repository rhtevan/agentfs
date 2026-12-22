# BPMN Flow Semantics

13 concepts on BPMN 2.0.2 control-flow semantics: tokens vs data, gateway fork/join behavior (fan-out cardinality, blocking and combine, a fork × join pattern table), condition placement, the task 1-in/1-out convention, boundary events, the event-based gateway, and the event-as-state pattern for modelling re-entrant state machines. Normative claims are checked against OMG BPMN 2.0.2 (formal/2013-12-09); style conventions are labelled non-normative.

| Concept | Type | Description |
|---------|------|-------------|
| [BPMN Token and Data Semantics](token-semantics.md) | Reference | A token marks position; conditions evaluate scope data; joins synchronize tokens, never merge data |
| [Gateway Types and Direction](gateway-direction.md) | Reference | Which gateway types support fork, join and mixed; gatewayDirection constraints |
| [Gateway Fork as Conditional Fan-Out](gateway-fork-fanout.md) | Reference | Parallel all, Inclusive 1..N, Exclusive exactly 1, Event-based exactly 1 by race; never zero |
| [Gateway Join — Blocking and Combine](gateway-join-blocking.md) | Reference | Timing × combine behavior of joins with verbatim spec Tables 13.1–13.5 |
| [Gateway Pairing Pitfalls](gateway-pairing-pitfalls.md) | Troubleshooting | Deadlock, multi-merge, OR-join loops; workflow-pattern (WCP) vocabulary |
| [Gateway Pattern Table](gateway-pattern-table.md) | Reference | Every gateway × multi-path/single-path fork and blocking/pass-through join: best use, supported, unsupported, and each join's hazard |
| [Where Conditions Go in BPMN](condition-placement.md) | Convention | Conditions only on outgoing flows of ✕/◯/✱ gateways; labels are not conditions |
| [Task 1-in / 1-out with Explicit Gateways](task-one-in-one-out.md) | Convention | Spec allows implicit merge/split on tasks; convention forbids it; includes a lint script |
| [Boundary Events on Tasks](boundary-events.md) | Reference | Interrupting vs non-interrupting, trigger support table, boundary vs event sub-process |
| [Event-Based Gateway (Deferred Choice)](event-based-gateway.md) | Reference | Icon variants, configuration rules, race and instantiating semantics |
| [BPMN Flow Notation Cheat Sheet](notation-cheatsheet.md) | Reference | Events, gateways, connectors, markers at a glance |
| [Event-as-State BPMN Modelling](event-as-state.md) | Pattern | Intermediate events as durable states, tasks as command handlers (oi-kit, AgenticRun) |
| [Common BPMN Flow Misconceptions](common-misconceptions.md) | Lesson | Wrong beliefs about tasks, gateways, tokens and events, with corrections and spec citations |

Related bundles: [OLS Agentic Runs](../ols-agentic-runs/index.md)
