---
type: Decision
title: AgentFS Integration Assessment
description: Critical assessment of where Lean adds value in AgentFS (Skill/Agent Factory, QOO, SDM, audit trails) beyond deterministic scripts, prose, SDM and LLM-as-judge; tier roles, guardrails, cheaper alternatives, and a time-boxed experiment with kill criteria
tags: [lean4, agentfs, qoo, sdm, governance, decision, model-tiers, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# AgentFS Integration Assessment

## Decision

**Do not adopt Lean broadly.** Run a **time-boxed experiment on two
pure decision cores**, measured against a no-Lean baseline first.
**Kill criterion:** Lean finds zero defects that mutation testing,
differential testing and property-based testing did not already find.

## Context

AgentFS already has four layers of assurance:

| Layer | What it gives |
|-------|---------------|
| Deterministic scripts | Exact, repeatable checks (QOO scorers, `verify-bundle.sh`, hooks) |
| Strengthened prose | CNL-style instructions; compliance campaign reached T4 100 / T3 100 / T2 98 |
| SDM (SystemOne) | Turns qualitative judgement into scored, confidence-weighted metrics in `scores.yaml` |
| LLM-as-judge | Semantic review where no script can decide |
| Audit trails | JSONL traces (`trace-lib.sh`), triple logs, fail-open hook plugins |

The question is what Lean adds **on top**.

## What Lean uniquely adds

Lean proves a claim for **every** input, not just the sampled ones.
Tests, PBT and judges only sample. That value is real only when all three
criteria hold:

1. **Unbounded input space.** You cannot enumerate the inputs.
2. **Irreversible harm.** One miss is expensive (data loss, escape, wrong
   authorization).
3. **Pure logic.** The decision can be isolated from I/O
   (functional core, imperative shell — see
   [Bash to Lean Translation](./bash-to-lean-translation.md)).

If any one is missing, a cheaper tool wins.

## Candidate fit

| Candidate | Unbounded | Irreversible | Pure | Verdict |
|-----------|:---------:|:------------:|:----:|---------|
| `plab-jail` path normalization (`..`, symlink-free canonicalization, prefix check) | ✅ | ✅ | ✅ | **Best candidate** |
| Complex trace checkers over unbounded JSONL traces (ordering/temporal rules) | ✅ | ⚠️ | ✅ | Candidate if rules grow |
| AGENTS.md rule consistency (no two rules contradict) | ✅ | ⚠️ | ✅ | Fits, but Z3 / Alloy / TLA+ are cheaper |
| QOO scorer arithmetic (S1) | ❌ bounded | ❌ | ✅ | Low value: exhaustive tests suffice |
| Runtime trace monitor (D2) | ⚠️ | ⚠️ | ⚠️ | Low value: script checks suffice |
| Skill prose correctness | — | — | ❌ | Not Lean's job: G0/G1 dominate |

### Honest correction

Two examples used earlier to motivate Lean do **not** need Lean:

- The **"always-stop" loophole** (an implementation that trivially
  satisfies a weak spec) is caught by a **mutation probe**: "would a
  dumb implementation pass?"
- The **`\w+` regex bug** was found by **differential testing**, not by
  a proof.

## Brainstormed ideas and verdicts

| ID | Idea | Verdict |
|----|------|---------|
| S1 | Prove QOO scorer formulas correct | Low value; bounded inputs |
| S2 | Prove policy rules consistent | Medium; try Z3/Alloy first |
| S3 | Verified decision cores compiled to a Lean binary called from bash | High *if* core meets all three criteria |
| S4 | Mutation probe for every spec (no Lean needed) | **High; do this first** |
| D1 | Lean-verified authorization à la Cedar for tool/plugin permission | Medium; consider Cedar directly |
| D2 | Lean trace monitor over JSONL audit trails | Low value now |
| D3 | `lean-lsp-mcp` as a goose extension for proof experiments | Enabler only; only after the experiment is approved |

## Cheaper alternatives (try first)

| Need | Cheaper tool |
|------|-------------|
| Finite rule sets | Decision tables, exhaustive tests |
| "Is the spec too weak?" | Mutation probe |
| Broad input coverage | Hypothesis / property-based testing |
| Refactor safety | Differential testing old vs new |
| Constraint consistency | Z3, Alloy |
| Protocol / concurrency | TLA+ |
| Authorization policy | Cedar (already Lean-verified upstream) |

## Model-tier roles (if adopted)

Tiers follow `skill-qoo-qualification-plan.md`: T4 frontier, T3 strong
non-hostable, T2 self-hostable on rhel-ai (target tier), T1 small
reference.

| Activity | Who | Why |
|----------|-----|-----|
| Draft claim from spec (G2) | T4 drafts; different-family model back-translates; SDM scores fidelity; human freezes | Fidelity is the real risk |
| Validate claim | Mutation probe, `example`s, Plausible — **no model** | Deterministic |
| Translate target → `def` (G1) | T4, or codegen from contracts; differential tests | Bridge to real code |
| Prove (G3) | Automation ladder (`decide`/`omega`/`simp`/`grind`/`aesop`), then T4 agent via `lean-lsp-mcp` | Loud failure; cost only |
| Check | `lake check`, `lake comparator` — **no model** | Kernel is the judge |
| Orchestrate | T2 | Routing, no judgement on PASS |
| Extract semantic inputs | Parsers / SDM | Structured input |

### Where an LLM must never be involved

- Deciding PASS.
- Editing a frozen Challenge (claim) file.
- Writing `scores.yaml` directly.
- Adding axioms.
- Reviewing its own formalization.

## Signal contract

```
LEAN_RESULT=PASS      # kernel accepted, only standard axioms, comparator OK
LEAN_RESULT=FAIL      # counterexample or disproof found
LEAN_RESULT=UNPROVEN  # sorry remains / proof search exhausted budget
LEAN_RESULT=ERROR     # toolchain, build, or sandbox failure
```

`UNPROVEN` is not `FAIL`. Hooks are fail-open today; a Lean gate must
decide explicitly whether `UNPROVEN`/`ERROR` block or warn.

## Risks

| Risk | Note |
|------|------|
| Verification theater | A green proof of the wrong claim looks like assurance |
| Learning curve | Team must read claims fluently, even if T4 writes proofs |
| Two languages | Bash shell + Lean core; drift between `def` and deployed code (G4) |
| Toolchain churn | v4.35 removed options and moved comparator into `lake` within months |
| Spec-review bottleneck | Humans must review every claim; that does not scale freely |
| Fail-open hooks | A Lean gate that silently passes on ERROR adds nothing |
| Footprint | elan + toolchain ≈ 1 GB per user |

## Experiment plan

1. **Baseline (no Lean):** mutation probe + PBT + differential tests on
   `plab-jail` path normalization and one trace checker. Record defects.
2. **Lean arm:** claim → validate → `def` → prove → `lake comparator`.
   T4 proves; claims frozen and hashed before proof search.
3. **Measure:** novel defects, hours spent, claim-review time, token cost.
4. **Kill** if novel defects = 0. **Continue** only for cores that meet
   all three criteria.

## Related

- [Verification Gaps](./verification-gaps.md)
- [Lean-Driven Development](./lean-driven-development.md)
- [AI Provers and Tooling](./ai-provers-and-tooling.md)
- [Axioms and Trust](./axioms-and-trust.md)
- [Skill QOO qualification plan](../agentfs-engineering-evolution/skill-qoo-qualification-plan.md)
