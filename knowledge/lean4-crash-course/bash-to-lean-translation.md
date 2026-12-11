---
type: Procedure
title: Translating Bash Scripts into Lean Definitions
description: Functional-core/imperative-shell split for modelling bash in Lean, a worked example that exposes a real regex bug, four translation approaches, and how strong each bridge is
tags: [lean4, bash, translation, functional-core, differential-testing, crash-course]
timestamp: 2026-12-11T16:55:00-05:00
---

# Translating Bash Scripts into Lean Definitions

## Key fact

**Proofs are about the Lean `def` only.** The kernel cannot see bash. The link
between script and `def` is a separate, untrusted bridge that must be
established by other means.

```
bash script ──(translation: UNTRUSTED)──▶ Lean def ◀──proof──▶ claim
                                             ▲ kernel guarantee stops here
```

## Functional core, imperative shell

Bash is mostly side effects; a Lean `def` is pure. Split, do not transliterate:

| Script part | Destination |
|---|---|
| decisions (if/case, parsing) | **Lean `def`** (verified) |
| side effects (run commands, write files) | thin **bash shell** |
| results of effects (exit codes, stdout) | **inputs** to the `def` |
| effects to perform | **outputs** of the `def` as data (`Action.apply`), not executed |

## Worked example

```bash
#!/bin/bash
# apply-if-pending.sh
out=$(./configure.sh --dry-run); rc=$?
sig=$(grep -oP '^DRY_RUN_RESULT=\K\w+' <<<"$out" | tail -1)
if [ $rc -ne 0 ]; then echo "STOP: dry-run failed"; exit 2; fi
case "$sig" in
  CONVERGED) echo "already configured"; exit 0 ;;
  PENDING)   ./configure.sh ;;
  *)         echo "STOP: unknown signal '$sig'"; exit 2 ;;
esac
```

Lean model of the decision core *(illustrative, uncompiled)*:
```lean
def parseSignal (stdout : String) : Option Signal :=
  let key := "DRY_RUN_RESULT="
  match ((stdout.splitOn "\n").filter (·.startsWith key)).getLast? with
  | none      => none
  | some line => match line.drop key.length with
    | "CONVERGED" => some .converged
    | "PENDING"   => some .pending
    | _           => some .unknown

def decideAction (rc : Nat) (stdout : String) : Action := gate ⟨rc, parseSignal stdout⟩
```

Differential testing (same inputs to both):

| Dry-run stdout | bash (`\w+`) | Lean model |
|---|---|---|
| `DRY_RUN_RESULT=PENDING` | apply | apply |
| `DRY_RUN_RESULT=PENDING-partial` | **apply** (`\w+` stops at `-`) | stop |
| `DRY_RUN_RESULT=PENDING\r` (CRLF) | **apply** | stop |

The disagreement exposes a **bug in the original script**: the rule says "any
other value → STOP", but the regex treats `PENDING-partial` as `PENDING`.
Formalizing forces edge cases into the open; it also shows that a careless
translation could silently copy or "fix" behaviour while the kernel proves
facts about the wrong model.

## Four translation approaches

| Approach | How | Use when |
|---|---|---|
| **A. Extract and model the core** | LLM drafts Lean model; human/SDM review; differential tests | existing scripts that stay in bash |
| **B. Replace the core with Lean** | compile the Lean `def` into a binary called by bash | decision logic that matters (gates, hooks, policy) |
| **C. Model the workflow as a state machine** | steps = states, commands + exit codes = transitions | ordering and retry properties across a skill |
| **D. Formal semantics of bash** | research tools (e.g. Smoosh, CoLiS), none in Lean | not practical |

Approach B:
```lean
def main (args : List String) : IO UInt32 := do
  let stdout ← (← IO.getStdin).readToEnd
  let rc := (args.headD "1").toNat?.getD 1          -- bad argument → failure → stop
  match gate ⟨rc, parseSignal stdout⟩ with
  | .apply     => IO.println "APPLY"; pure 0
  | .skipApply => IO.println "SKIP";  pure 0
  | .stop      => IO.println "STOP";  pure 0
```
```bash
out=$(./configure.sh --dry-run); rc=$?
case "$(printf '%s' "$out" | rule7-gate "$rc")" in
  APPLY) ./configure.sh ;;
  SKIP)  echo "already configured" ;;
  *)     echo "STOP"; exit 2 ;;          # unknown, empty, crash → STOP (fail-closed)
esac
```

## Bridge strength

| Bridge | Evidence | Unverified remainder |
|---|---|---|
| none | weak | entire translation |
| differential / property-based tests | sampling | ungenerated inputs |
| runtime trace conformance | every actual run, after the fact | future runs |
| compiled Lean core (B) | strongest | thin bash shell + Lean compiler |

## Residual risks

- **Compiler is not the kernel.** Proofs cover logical meaning; the binary
  comes from the (tested, unverified) compiler. Avoid `implemented_by` and
  `@[extern]` in verified cores.
- **Model drift** (approach A): re-run differential tests on every script change.
- **Fail-closed dispatch:** unexpected output must fall through to STOP.

## Guidance for skill factories

Generate decision cores in Lean from the start for new skills; translate
legacy scripts only when worthwhile, where the main payoff is often the bugs
the translation exposes.

## Related

- [Lean-Driven Development](./lean-driven-development.md)
- [Verification Gaps](./verification-gaps.md)
