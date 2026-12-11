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

**Update 2026-12-11:** the first candidate, plab-jail, was ruled out by
its baseline (see the end of this page). **Lean work in AgentFS is
paused** until a candidate passes the fit check below *after reading its
code*. No current AgentFS component does.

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
| `plab-jail` (`jail.py`) | ✅ | ✅ | ❌ `_inside` calls `realpath` (filesystem); the real risk is guessing what a raw bash command touches | **Poor fit, ruled out by baseline.** First rated "best candidate" from its name alone |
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

0. **Fit check (read the code):** confirm the core is pure, takes
   structured input, and holds the risk. A name or description is not
   enough (see the lesson at the end of this page).
1. **Baseline (no Lean):** mutation probe + PBT + differential tests on
   each candidate that passed step 0. Record defects. *(Done for
   plab-jail, which should have failed step 0.)*
2. **Lean arm:** claim → validate → `def` → prove → `lake comparator`.
   T4 proves; claims frozen and hashed before proof search.
3. **Measure:** novel defects, hours spent, claim-review time, token cost.
4. **Kill** if novel defects = 0. **Continue** only for cores that meet
   all three criteria.

## Baseline result: plab-jail (2026-12-11)

Step 1 ran against `plab-jail` v1.2.4 (`jail.py`, Python), using
stdlib-only harnesses. plab-jail itself was not modified.

| Technique | Result |
|-----------|--------|
| Existing suite | 88 / 88 pass |
| Mutation probe | 10 / 16 mutants killed. The important survivor: dropping the trailing-slash guard in `_inside` lets the `write` tool reach a sibling sandbox (`…/r1-sibling/x`). `write`/`edit` run outside bubblewrap, so this is a high-value missing test. The other survivors are mitigated by bubblewrap or redundant with other checks |
| Differential (`_inside` vs `Path.is_relative_to`) | 4000 random paths (symlinks, `..`, sibling prefix): **0 disagreements** |
| Property (outside targets must be blocked) | 111 cases, **38 bypasses** of the advisory shell check across 9 encodings, all from shell expansion and directory changes that a text-level check cannot see. Details are in the parked local report, not published here. The hard boundary (bubblewrap) still holds; the advisory layer's stated contract does not |

**Reading:** the path check (`_inside`) was already correct. Every defect was
either a test gap (found by mutation) or shell-string tokenization
(bash semantics, approach D, impractical in Lean). A Lean proof of
`_inside` would have found none of them. For this candidate, the
experiment points to **kill**: the cheap tools found everything that
mattered.

The Lean side produced one more data point. Compiling this bundle's
examples on Lean 4.36.0 exposed a silent `String.Slice` bug in
`parseSignal`. Ordinary `#guard` tests caught it, not a proof (see
[Bash to Lean Translation](./bash-to-lean-translation.md)).

**Status:** the plab-jail hardening (the missing sibling-sandbox write
test, and tightening the shell checks) is **parked**. It is a separate
security task, not Lean work.

## Lesson: read the code before naming a candidate

plab-jail was rated the "best candidate" (✅✅✅) based on its name ("path
normalization") and plugin description. Once its code was read, the
rating fell apart:

- It is Python, and `_inside` calls `os.path.realpath`, which reads the
  real filesystem. That is not pure logic.
- The risky part is not path normalization. It is guessing what a raw
  bash command string will touch, which needs a model of bash that Lean
  does not have.

Picking a target from its label is the same mistake as writing a claim
from a feature title: it skips gap G1 (target → `def`) in
[Verification Gaps](./verification-gaps.md). The fit check costs
minutes; skipping it cost a full baseline run and a reversed
recommendation.

## Related

- [Verification Gaps](./verification-gaps.md)
- [Lean-Driven Development](./lean-driven-development.md)
- [AI Provers and Tooling](./ai-provers-and-tooling.md)
- [Axioms and Trust](./axioms-and-trust.md)
- [Skill QOO qualification plan](../agentfs-engineering-evolution/skill-qoo-qualification-plan.md)
