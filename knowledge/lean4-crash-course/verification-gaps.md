---
type: Concept
title: Verification Gaps (G0–G4)
description: Where formal verification can go wrong, from intent to deployment; silent fidelity gaps vs loud proof-search gaps, outcome signals, and how each gap is closed
tags: [lean4, verification-gaps, spec-fidelity, autoformalization, governance, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Verification Gaps (G0–G4)

## The map

```
 Intent ──G0──▶ Prose spec ──G2──▶ Lean CLAIM ─┐
                                               ├──G3 (proof search, LOUD)──▶ proof ──kernel──▶ PASS/FAIL/UNPROVEN
 Target (script/skill) ──G1──▶ Lean DEF ───────┘                                   (trusted base)
                                  │
                                  └──G4──▶ deployed behaviour
```

## Silent vs loud

| Gap | What | Nature | Failure mode |
|---|---|---|---|
| **G0** | intent → prose spec | ambiguity / wrong requirement | silent |
| **G1** | target (skill prose, script) → Lean def | fidelity of the model | **silent**: the kernel proves facts about the wrong model |
| **G2** | prose spec → Lean claim | fidelity of the formal spec | **silent**: the kernel proves the wrong claim |
| **G3** | generating the proof | capability / cost | **loud**: a bad proof is rejected; worst case UNPROVEN |
| **G4** | Lean def → deployed behaviour | model drift, compiler, thin shell | silent |
| trusted base | kernel, 3 axioms, sandbox | accepted by design | negligible |

**G3 is not a trust gap.** Risk concentrates in G1 and G2, because errors there
produce confident, kernel-backed passes for the wrong thing.

## Outcome signals

| Signal | Meaning |
|---|---|
| `PASS` | proof found; claim holds |
| `FAIL` | negation proven (counterexample): def or spec is wrong |
| `UNPROVEN` | prover gave up within budget; says nothing about the code |
| `ERROR` | toolchain/sandbox problem; never treat as PASS |

Decidable runtime checks (reflection) never produce `UNPROVEN`.

## Evidence that G2 is real

- **Compile–faithfulness gap** (arXiv 2606.31002, 2026): across 8 systems and
  227 statements, 1.3–29.5 percentage points of autoformalized statements
  compiled but were unfaithful. Compiler feedback raised compilation rates, but
  nearly half of that gain failed semantic review.
- **Benchmark defects:** PutnamBench shipped two defective formal statements
  (one false as stated; one using a sup-metric instance so "area" was not
  Euclidean area), found only when a solver agent hit them.
- **Underspecification:** property-based testing found underspecified specs in
  about 10% of tasks in verified-code-generation benchmarks.

## Closing each gap

| Gap | Closed by | Audit evidence |
|---|---|---|
| G0 | human owner; formalization questions fed back to the author | resolved-ambiguity log |
| G1 | model review (SDM / human); differential tests; replace core with Lean | diff-test report, trace conformance |
| G2 | spec validation: examples, `plausible`, mutation probe, vacuity check, back-translation judged by a different model family + SDM, human approval | spec-review record + confidence |
| G3 | automation tactics, then frontier-LLM agent loop | proof + comparator receipt |
| G4 | compiled Lean core, fail-closed dispatcher, trace monitor | binary hash, conformance report |

### Spec-validation techniques (cheapest first)

| Technique | Catches |
|---|---|
| property-based testing against known-good/bad outputs | too weak / too strong specs |
| SPOTs (small proof-oriented tests: prove a concrete result from the spec alone) | specs too weak to determine outputs |
| vacuity checks (`∃` input meeting the precondition) | vacuous specs |
| negation probe (try proving `¬ claim` too) | false statements |
| back-translation + dual judges from different model families | semantic drift |
| raw pretty-print review | notation / instance hijacks |

## Separation of duties

If one agent writes both claim and proof, it can weaken the claim until the
proof passes (reward hacking on the spec). **Freeze and hash the claim before
proof search**; `lake comparator` enforces that the proven statement is
identical to the frozen challenge.

## Mixed artifacts

Skill prose mixes *how* sentences (steps, so G1) and *must/never* sentences
(constraints, so G2). Separating them is the first formalization step.

## Related

- [Axioms and Trust](./axioms-and-trust.md)
- [Lean-Driven Development](./lean-driven-development.md)
- [Bash to Lean Translation](./bash-to-lean-translation.md)

# Citations

[1] [arXiv 2606.31002: compile–faithfulness gap in autoformalization](https://arxiv.org/abs/2606.31002)
[2] [nearai/putnambench-deepseek: defective formalizations](https://github.com/nearai/putnambench-deepseek)
[3] [Feng & Sergey, PBT for validating formal specifications (2026-05-18)](https://proofsandintuitions.net/2026/05/18/property-based-testing-specifications/)
