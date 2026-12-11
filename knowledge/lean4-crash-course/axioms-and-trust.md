---
type: Reference
title: Axioms, Trust, and Validating Proofs
description: The three standard axioms, reading #print axioms, the escalating validation ladder up to lake comparator, the reward-hacking surface, and the residual trusted base
tags: [lean4, axioms, trust, comparator, lake-check, reward-hacking, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Axioms, Trust, and Validating Proofs

## The three standard axioms

| Axiom | Statement | Programmer reading | Practical relevance |
|---|---|---|---|
| **`propext`** | `A ↔ B` implies `A = B` | two specs accepting exactly the same cases are the same spec | used pervasively by `simp` |
| **`Quot.sound`** | related elements are equal in the quotient | normalisation (`[1,2]` and `[2,1]` as the same set); yields **function extensionality** (`funext`) | proving a refactored function equals the original |
| **`Classical.choice`** | from "a value exists", obtain one without construction | "a solution exists, pick one" | gives excluded middle; data defs using it become `noncomputable` (cannot compile to runtime code) |

These are standard in mainstream mathematics; Lean's logic with them is known
to be consistent relative to standard set-theoretic assumptions.

## Reading `#print axioms`

| Output contains | Meaning |
|---|---|
| only the three above | genuinely proven |
| `sorryAx` | a pending `sorry` somewhere in the dependency chain |
| a name with `_native` | `native_decide` used; trusts the compiler, not the kernel |
| any other name | custom assumption; treat as an always-green stub |

## Escalating validation ladder

| Level | Command | Protects against | Suitable for |
|---|---|---|---|
| 1 | blue check marks / `lake build` | incomplete proofs and `sorry` *in the current theorem*, honest tactic bugs | everyday honest work |
| 2 | `#print axioms thm` | `sorry` in dependencies, custom axioms | honest work |
| 3 | `lean4checker --fresh` | environment manipulation; replays `.olean` through the kernel | cautious review |
| 4 | **`lake comparator`** (+ `lake check --paranoid`) | statement rewriting, axioms, kernel bugs (multiple independent kernels), build-time attacks (sandbox) | **malicious input, including unreviewed AI-generated proofs** |

```json
// comparator.json
{
  "challenge_module": "Challenge",
  "solution_module": "Solution",
  "theorem_names": ["gate_ok"],
  "permitted_axioms": ["propext", "Quot.sound", "Classical.choice"]
}
```
```bash
lake comparator              # identical statement + allowed axioms + kernel accepts
lake check --paranoid        # plus every bundled external checker must accept
lake check --from-export f   # check an export produced elsewhere
```
The sandbox (bubblewrap) is Linux-only. Never build untrusted solutions before
the trusted challenge.

## Reward-hacking surface (why level 4 matters for AI)

| Exploit | Fools a naive checker by | Defense |
|---|---|---|
| `sorry` | compiles with a warning | axiom check |
| custom `axiom` | `axiom cheat : False` proves anything | permit only the three standard axioms |
| `native_decide` | trusts the compiler | disallow `_native` axioms |
| statement rewriting | proving a weaker claim under the same name | comparator: identical elaborated statement |
| notation / instance hijack | statement *reads* right but means something else | trusted challenge imports; raw pretty-printing |
| environment manipulation via metaprograms | altering what the kernel sees | replay (lean4checker) / export + external kernels |
| `partial` / `unsafe` defs | an infinite loop "satisfies" a type | disallow (SafeVerify `--disallow-partial`) |
| `implemented_by` / `@[extern]` | runtime behaviour differs from proven definition | source-level ban list |
| definition holes | `def Answer := RiemannHypothesis`, then `rfl` | human or extra verifier required |
| build-time code execution | malicious elaboration touches the filesystem | sandbox |

## Residual trusted base (after comparator)

- soundness of Lean's logic and the three axioms
- comparator plumbing and the sandbox
- no bug shared by all kernels used
- **no human error in the trusted challenge statement** (the dominant residual risk)

## Related

- [Verification Gaps](./verification-gaps.md)
- [Proof Terms and the Kernel](./proof-terms-and-kernel.md)
- [AI Provers and Tooling](./ai-provers-and-tooling.md)

# Citations

[1] [Lean Reference Manual: Validating a Lean Proof](https://lean-lang.org/doc/reference/latest/ValidatingProofs/)
[2] [Lean v4.35.0 release notes](https://lean-lang.org/doc/reference/latest/releases/v4.35.0/)
[3] [GasStationManager/SafeVerify](https://github.com/GasStationManager/SafeVerify)
