---
type: Reference
title: What Lean 4 Is
description: Lean 4 is a functional programming language and proof assistant with a small trusted kernel; why it matters for AI verification and what changed in 2026
tags: [lean4, overview, proof-assistant, formal-verification, ai]
timestamp: 2026-12-11T16:55:00-05:00
---

# What Lean 4 Is

## One-paragraph summary

Lean 4 is **two things in one language**: a fast functional programming
language (compiles to C/native code) and a **proof assistant** that checks
mathematical proofs. The same file can contain ordinary functions, claims
about those functions, and proofs of those claims. A small trusted component,
the **kernel**, re-checks every proof, no matter who or what produced it.

## Origins and stewardship

| Fact | Detail |
|---|---|
| Project start | 2013, Leonardo de Moura at Microsoft Research |
| Lean 4 | 2021 rewrite (the current line); Lean 3 is legacy |
| Steward | **Lean FRO** (Focused Research Organization), non-profit, founded 2023 |
| Logic | dependent type theory (a variant of the Calculus of Inductive Constructions) |
| Math library | **Mathlib** (large, community-maintained; not needed for software/policy work) |
| Release cadence | roughly monthly; breaking changes are common (pin toolchains) |

## Why it matters for AI

- **Untrusted generator + trusted checker = trustworthy result.** An LLM can
  propose any proof; the kernel accepts only valid ones. Hallucinated proofs
  do not pass.
- **Binary, deterministic reward signal** for reinforcement learning with
  verifiable rewards (RLVR). Process-level variants reward individual tactic
  steps (dense credit assignment).
- **Key limit:** Lean guarantees the proof matches the *statement as written*.
  It cannot tell whether the statement captures the intended meaning. See
  [Verification Gaps](./verification-gaps.md).

## Notable 2026 changes (Lean v4.35.0, 2026-10-12)

| Change | Significance |
|---|---|
| `lake check` | builds, exports, replays the project through the kernel; fails on non-standard axioms |
| `lake comparator` | gold-standard judge for untrusted (e.g. AI-generated) proofs: same statement + permitted axioms + kernel acceptance, inside a sandbox (Linux, bubblewrap) |
| `--paranoid` | additionally runs bundled independent checkers (lean4lean, nanoda, con-leche, con-ron, leanchecker-paranoid); any one can veto |
| `vcgen` | verification-condition generator (successor of `mvcgen`) for imperative-style and deeply embedded programs; experimental |
| Removed `Lean.trustCompiler`, `reduceBool`, `reduceNat` | whole-environment axiom checks became meaningful |

The standalone `leanprover/comparator` repository was archived on
2026-10-20 in favour of the built-in `lake comparator`.

## Where to go next

1. [Core Mental Model](./core-mental-model.md): the essential ideas
2. [Terminology Glossary](./terminology-glossary.md): exact vocabulary
3. [TDD and Gherkin Analogies](./tdd-gherkin-analogies.md): map to familiar practice

# Citations

[1] [Lean Reference Manual: Release notes v4.35.0](https://lean-lang.org/doc/reference/latest/releases/v4.35.0/)
[2] [leanprover/comparator (archived)](https://github.com/leanprover/comparator)
[3] Project research notes: `~/app/playground/context-eng/docs/lean4-ai-verification-research.md`
