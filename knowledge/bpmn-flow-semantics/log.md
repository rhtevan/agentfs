# Directory Update Log

<!-- Append-only. Newest entries at top. -->

## 2026-12-23 19:17
- Removed stale log.md.lock (locks now in /tmp/agentfs-locks-$UID, agentfs-setup f927358) (knowledge/bpmn-flow-semantics/log.md.lock)

## 2026-12-22 12:33
- Add 3 spec-verified rows: Inclusive join rule, event gateway merging, Common Executable gateway scope (knowledge/bpmn-flow-semantics/common-misconceptions.md)
- Reword OR-join loop hazard per Table 13.3, labelled inference (knowledge/bpmn-flow-semantics/gateway-pairing-pitfalls.md)

## 2026-12-22 12:32
- Correct 'never a join': spec gives pass-through merging (§13.4.4) (knowledge/bpmn-flow-semantics/event-based-gateway.md)
- Add verified conformance sub-class table (Tables 2.1-2.3); Event-based pass-through merge (knowledge/bpmn-flow-semantics/gateway-direction.md)

## 2026-12-22 12:31
- Verify note 5 vs Table 13.3; Event-based pass-through merge (note 14); Multi-Merge is spec-supported (knowledge/bpmn-flow-semantics/gateway-pattern-table.md)
- Quote Table 13.3 Inclusive activation rule verbatim; fix 'no more tokens can arrive' paraphrase (knowledge/bpmn-flow-semantics/gateway-join-blocking.md)

## 2026-12-22 12:07
- Add 2 join misconceptions: Exclusive merge duplicates work after ✚/◯ fork; Parallel join deadlocks at loop entry (knowledge/bpmn-flow-semantics/common-misconceptions.md)

## 2026-12-22 12:05
- Add Gateway Pattern Table row to bundle index (knowledge/bpmn-flow-semantics/index.md)
- Bundle summary: 12 → 13 concepts, mention fork × join pattern table (knowledge/bpmn-flow-semantics/index.md)

## 2026-12-22 12:04
- Add concept: Gateway Pattern Table (fork × join use cases, legend, 13 notes, join hazards) (knowledge/bpmn-flow-semantics/gateway-pattern-table.md)

## 2026-12-07 12:34
- Refresh AgenticRun diagram (explicit merge before Analyze) (knowledge/bpmn-flow-semantics/assets/agenticrun.bpmn.png)

## 2026-12-07 12:27
- Point gate check to bpmn-lint skill (knowledge/bpmn-flow-semantics/task-one-in-one-out.md)

## 2026-12-07 12:21
- Embed oi-kit diagram (knowledge/bpmn-flow-semantics/event-as-state.md)
- Embed AgenticRun diagram (knowledge/bpmn-flow-semantics/event-as-state.md)
- Embed AgenticRun diagram (knowledge/bpmn-flow-semantics/event-as-state.md)
- Add assets directory for diagrams (knowledge/bpmn-flow-semantics/assets)
- Embed oi-kit diagram (knowledge/bpmn-flow-semantics/event-as-state.md)

## 2026-12-07 12:20
- Add AgenticRun BPMN diagram asset (knowledge/bpmn-flow-semantics/assets/agenticrun.bpmn.png)
- Add oi-kit BPMN diagram asset (knowledge/bpmn-flow-semantics/assets/oikit.bpmn.png)

## 2026-12-07 12:16
- Reword resume wording (knowledge/bpmn-flow-semantics/event-as-state.md)

## 2026-12-07 12:10
- Reword resume wording (knowledge/bpmn-flow-semantics/event-as-state.md)
- **Creation**: Generated 12 concept docs from session context: token-semantics, gateway-direction, gateway-fork-fanout, gateway-join-blocking, gateway-pairing-pitfalls, condition-placement, task-one-in-one-out, boundary-events, event-based-gateway, notation-cheatsheet, event-as-state, common-misconceptions.
- **Update**: Wrote sub-bundle index.md (flat layout, no nested subdirectories).
- Write bpmn-flow-semantics sub-bundle index (knowledge/bpmn-flow-semantics/index.md)

## 2026-12-07 12:09
- Add BPMN common misconceptions lesson (knowledge/bpmn-flow-semantics/common-misconceptions.md)
- Correct AgenticRun manifestation (knowledge/bpmn-flow-semantics/event-as-state.md)

## 2026-12-07 12:08
- Add event-as-state BPMN modelling pattern (knowledge/bpmn-flow-semantics/event-as-state.md)
- Add BPMN notation cheat sheet (knowledge/bpmn-flow-semantics/notation-cheatsheet.md)

## 2026-12-07 12:07
- Add BPMN event-based gateway reference (knowledge/bpmn-flow-semantics/event-based-gateway.md)
- Add BPMN boundary events reference (knowledge/bpmn-flow-semantics/boundary-events.md)

## 2026-12-07 12:06
- Add BPMN task 1-in/1-out convention (knowledge/bpmn-flow-semantics/task-one-in-one-out.md)

## 2026-12-07 12:05
- Add BPMN condition placement convention (knowledge/bpmn-flow-semantics/condition-placement.md)
- Cite spec WCP table rows (knowledge/bpmn-flow-semantics/gateway-pairing-pitfalls.md)
- Add BPMN gateway pairing pitfalls concept (knowledge/bpmn-flow-semantics/gateway-pairing-pitfalls.md)

## 2026-12-07 12:04
- Add BPMN gateway join blocking concept (knowledge/bpmn-flow-semantics/gateway-join-blocking.md)
- Add BPMN gateway fork fan-out concept (knowledge/bpmn-flow-semantics/gateway-fork-fanout.md)

## 2026-12-07 12:03
- Add BPMN gateway direction concept (knowledge/bpmn-flow-semantics/gateway-direction.md)
- Add BPMN gateway direction concept (knowledge/bpmn-flow-semantics/gateway-direction.md)
- Add BPMN gateway direction concept (knowledge/bpmn-flow-semantics/gateway-direction.md)

## 2026-12-07 12:02
- Add BPMN token and data semantics concept (knowledge/bpmn-flow-semantics/token-semantics.md)
- Created OKF knowledge bundle structure.
