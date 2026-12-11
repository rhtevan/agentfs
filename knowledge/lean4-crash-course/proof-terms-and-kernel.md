---
type: Concept
title: Proof Terms and the Kernel
description: Anatomy of a theorem, the kernel's term grammar, how the kernel decides a claim stands, the three views of a proof, and the five ways proofs are generated
tags: [lean4, proof-term, kernel, tactics, theorem, reflection, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Proof Terms and the Kernel

## Anatomy of a theorem

```
theorem   gate_ok   :   ConformsToRule7 gate   :=   by ...tactics...
───────   ───────       ────────────────────        ────────────────
keyword   name          CLAIM (the type)            PROOF (the value)
```

| Function | Theorem |
|---|---|
| name | name |
| signature (types) | claim |
| body | proof |
| callers use only the signature | other proofs cite only name + claim |

The proof part is **mandatory**; `:= sorry` marks it pending.

## The kernel's term grammar (Lean 4 `Expr`)

Every proof (and every program) reduces to these constructors:

| Constructor | Meaning | Analogy |
|---|---|---|
| `const` | reference to a named declaration (def, theorem, axiom) | library call |
| `app` | function application `f a` | call |
| `lam` | `fun x => body` | lambda |
| `forallE` | `∀ x, B` / `A → B` (function *type*) | signature |
| `fvar` / `bvar` | free / bound variables | parameters, locals |
| `sort` | `Prop`, `Type` | type of types |
| `letE` | `let x := v; body` | local variable |
| `lit` | number / string literal | literal |
| `proj` | structure field access | `obj.field` |
| `mdata` | metadata annotation | attribute |
| `mvar` | hole still to be filled | TODO; must not remain in a final proof |

## How the kernel decides "the claim stands"

```
check(theorem name : Claim := term):
  1. Claim is well-formed and has type Prop
  2. T := infer(term)                 -- compute the term's type bottom-up
  3. isDefEq(T, Claim)?               -- equal, possibly after computing/unfolding
  4. yes → add `name : Claim` to the environment;  no → reject
```

Inference rules, one per constructor, e.g.: `app f a` has type `B[a/x]` when
`f : ∀ x : A, B` and `a : A`; `lam (x : A) body` has type `∀ x : A, B` when
`body : B`; `const c` has the stored type of `c`.

The kernel **type-checks**; it does not "evaluate the proof to true". It does
**compute** when matching types (unfolding definitions, arithmetic).

### Worked example: reasoning

```lean
theorem and_swap : ∀ (a b : Prop), a ∧ b → b ∧ a :=
  fun a b h => And.intro (And.right h) (And.left h)
```
1. `fun a b h` gives `h : a ∧ b`; body must have type `b ∧ a`.
2. `And.right h : b`, `And.left h : a`.
3. `And.intro _ _ : b ∧ a`, which matches. Whole term has the claim's type, so the claim stands.

### Worked example: computation

```lean
theorem four : 2 + 2 = 4 := rfl
```
`rfl : x = x`. The kernel computes `2 + 2` to `4`, so `4 = 4` matches `2 + 2 = 4`.

## Three views of the same proof

| View | Where | Who uses it |
|---|---|---|
| **Tactic script** (source after `:=`) | `.lean` file | humans / LLMs write it |
| **Goal states** (`⊢ …` after each tactic) | editor / language server | humans and agent loops, as feedback |
| **Proof term** (`#print name`) | compiled `.olean` | only the kernel; treat like a binary |

Example tactic script with goal states *(compiled with Lean 4.36.0; the
goal-state comments are the real output of `trace_state`)*:

```lean
def retryAllowed (failures : Nat) : Bool := failures < 2

theorem no_third_try (n : Nat) (h : n ≥ 2) : retryAllowed n = false := by
  -- n : Nat,  h : n ≥ 2  ⊢  retryAllowed n = false
  unfold retryAllowed      -- ⊢ decide (n < 2) = false      (white-box: opened the def)
  simp                     -- ⊢ 2 ≤ n
  omega                    -- no goals ✓
```

A failing proof shows up as named leftover goals. Running the
[LDD](./lean-driven-development.md) `gate_ok` proof against the mutant
`fun _ => .stop` reports (real Lean 4.36.0 output):

```text
error: unsolved goals
case pos.some.converged
rc : Nat
h : rc = 0
⊢ False

case pos.some.pending
rc : Nat
h : rc = 0
⊢ False
```

The goal itself is just `False`. The **case name** tells you where the
implementation and spec disagree: exit code 0 (`pos`) with signal
`converged` or `pending`. That pair of inputs is the counterexample.

## Five ways proofs are generated

| # | Method | Producer | Typical use |
|---|---|---|---|
| 1 | Hand-written term | human | learning |
| 2 | Interactive tactic script | human / frontier LLM | general claims (∀ over structures) |
| 3 | Automation tactics (`decide`, `omega`, `simp`, `grind`, `aesop`) | deterministic search | small finite facts; often one line |
| 4 | LLM agent loop (propose tactics → read errors/goals → retry) | frontier LLM | hard proofs |
| 5 | **Proof by reflection** | deterministic checker program | runtime checks without any LLM |

Reflection pattern:
```
build time (once):  def check : Trace → Bool
                    theorem check_sound : check t = true → Property t
run time:           parse trace → t ; `decide` runs `check t` in the kernel → true
                    → check_sound yields a kernel-checked proof of Property t
```
Caveat: kernel evaluation is slow on large inputs; `native_decide` is fast but
trusts the compiler and adds an axiom.

## Claim and proof in separate files (governance)

Two files, shown together *(a layout sketch, not one compilable file;
the full proof is in [LDD](./lean-driven-development.md))*:

```lean
-- Challenge.lean (frozen by the spec owner, hashed)
theorem gate_ok : ConformsToRule7 gate := sorry
-- Solution.lean (submitted by the prover): same statement, real proof
theorem gate_ok : ConformsToRule7 gate := by
  unfold ConformsToRule7
  intro o
  -- … case analysis as in the LDD worked example
```
`lake comparator` checks the identical claim, permitted axioms, and kernel
acceptance. See [Axioms and Trust](./axioms-and-trust.md).

## Related

- [Propositions as Types](./propositions-as-types.md)
- [Lean-Driven Development](./lean-driven-development.md)
- [Terminology Glossary](./terminology-glossary.md)
