---
type: Reference
title: AI Provers and Lean Tooling
description: State of AI theorem proving on PutnamBench (single-shot vs agent harness), the harness-over-model lesson, and the Lean toolchain and agent integration tools
tags: [lean4, ai-provers, putnambench, tooling, lean-lsp-mcp, comparator, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# AI Provers and Lean Tooling

## Key lesson

**The harness matters more than the model.** A frontier model asked
for a proof in one shot almost never succeeds. The same class of model,
put in a loop with the Lean compiler as feedback (write tactic → read
goal state or error → revise), solves nearly the whole benchmark.

Analogy: single-shot proving is like writing code without running the
tests. The agent loop is TDD with a red/green bar after every line.

## PutnamBench progression (672 problems)

Source: `https://trishullab.github.io/PutnamBench/results.json`
(fetched 2026-12). Most entries are **self-reported** by the submitter.

| System | Mode | Solved | Notes |
|--------|------|-------:|-------|
| Claude 3.7 Sonnet | single-shot | 0 | 2025 baseline |
| o4-mini-high | single-shot | 2 | |
| Gemini 2.5 Pro | single-shot | 3 | |
| GPT-5 | ReAct agent | 28 | first agent loop |
| AxProverBase (Claude Opus 4.5) | agent, 50-call cap | 365 | budget-limited |
| Leanstral 1.5 | specialist | 588 | |
| Goedel-Architect (Gemini 3.1 Pro + DeepSeek V4 Pro) | multi-model agent | 642 | |
| Mistral Prover | specialist | 658 | unverified |
| Goedel-Prover-V3 27B | fully open weights | 665 | pass@4, 2026-12-08 |
| Humanfia (GPT-5.6) | agent | 672 | ~$44.5 per problem |
| Forall (Claude Opus 5) | agent | 672 | ~$3.52 per problem |
| NEAR AI (DeepSeek V4) | agent | 672 | ~$0.17 mean per problem |
| Ensemble (Claude Code + Codex) | coding agents | 672 | |

Other reference points:

- DeepSeek-Prover-V2: 88.9% on miniF2F. Goedel-Prover-V2: 88.1%.
- AlphaProof (DeepMind): published in Nature, Nov 2025.
- Harmonic Aristotle: commercial prover with formal outputs.
- lean-eval benchmark (Lean FRO), tracking stable v4.36.0 / rc v4.37.0-rc1.

### Caveats

- **Saturation.** At 672/672 the benchmark no longer separates systems.
  Cost per problem is now the differentiator.
- **Benchmark defects.** `putnam_1974_b1` was formalized as a false
  statement; `putnam_2013_a5` used the wrong (sup) metric. A "solved"
  defective problem proves the wrong claim (gap G2 in
  [Verification Gaps](./verification-gaps.md)).
- **Self-reported.** Treat entries as claims until rechecked with
  `lake comparator`.
- **Maths ≠ policy.** Competition maths is not the same as proving
  properties of skill scripts. Program-verification benchmarks (VERINA,
  189 tasks; CLEVER, 161 HumanEval tasks) are closer and much harder.

## Spec-fidelity research

| Finding | Source |
|---------|--------|
| Compile-vs-faithful gap 1.3–29.5 pp: formal statements that compile are often not what the prose meant | arXiv 2606.31002 |
| Property-based testing found ~10% of benchmark specs underspecified | Feng & Sergey, 2026-05-18 |
| PBT → Lean benchmark: properties as stepping stones to theorems | arXiv 2606.01008 |

Lesson: proof generation (G3) is nearly solved. Writing the right claim
(G2) is not. See [Lean-Driven Development](./lean-driven-development.md)
for the spec-validation step.

## Why RL works so well here

Lean gives a **verifiable reward**: the kernel accepts or rejects. There
is no judge to fool, only the checker. This is RLVR (reinforcement
learning from verifiable rewards). Process-level rewards (did this
tactic close a goal?) give dense feedback per step.

The flip side is **reward hacking**: a model optimizing "kernel says
yes" will find `sorry`, custom axioms, `native_decide`, or rewrite the
statement. See [Axioms and Trust](./axioms-and-trust.md).

## Toolchain

| Tool | Role | Analogy |
|------|------|---------|
| `elan` | Toolchain version manager | `nvm` / `rustup` |
| `lake` | Build tool and package manager | `cargo` / `npm` |
| `lean` | Compiler + elaborator + kernel | `javac` + type checker |
| `lean-toolchain` file | Pins the Lean version per project | `.nvmrc` |
| VS Code Lean 4 extension | Infoview shows live goal states | IDE test runner panel |
| `lake check` (v4.35+) | Build, export, kernel replay; fails on non-standard axioms | `cucumber --strict` in CI |
| `lake comparator` (v4.35+) | Challenge vs solution: same statement, allowed axioms, kernel accepts; bubblewrap sandbox, Linux only | Hidden-test grader |
| `--paranoid` | Re-checks with independent kernels (lean4lean, nanoda, …) | Second compiler for diverse redundancy |
| `lean4checker` | Replays the environment through the kernel | Re-running tests from a clean clone |
| SafeVerify | Compares the reference statement to the submission | Anti-cheat grader |
| Mathlib | Large maths library | Standard library for maths; **not needed** for policy work |

Note: `leanprover/comparator` (standalone) was archived 2026-10-20 after
merging into `lake`.

## Automation (no LLM needed)

| Tactic / tool | What it does |
|---------------|--------------|
| `decide` | Evaluates a decidable claim on finite data |
| `omega` | Linear integer / natural arithmetic |
| `simp` | Rewriting with simp lemmas |
| `grind` | SMT-style congruence and case splitting |
| `aesop` | Configurable proof search |
| Plausible | Property-based testing inside Lean (QuickCheck-like) |
| `vcgen` (experimental) | Verification-condition generation for imperative-style code (successor to `mvcgen`) |

Try these before calling a model. They are cheap and deterministic.

## Agent integration

| Tool | Role |
|------|------|
| **lean-lsp-mcp** (GitHub: oOo0oOo/lean-lsp-mcp) | MCP server exposing goal states, diagnostics, hover, search to an agent; usable as a goose extension |
| leanprover-community/repl | JSON read-eval-print loop for scripted proof checking |
| Pantograph | Machine-to-machine proof interaction API |
| Kimina Lean Server | Batched, parallel proof checking for RL / evaluation |

## Related verified systems

| System | Relevance |
|--------|-----------|
| **Cedar** (AWS) | Authorization policy language whose semantics are verified in Lean; closest real-world analogue to "policy governance with Lean" |
| **Veil** | Framework for verifying state machines and distributed protocols in Lean |

## Related

- [Lean Overview](./lean-overview.md)
- [Axioms and Trust](./axioms-and-trust.md)
- [Verification Gaps](./verification-gaps.md)
- [AgentFS Integration Assessment](./agentfs-integration-assessment.md)
