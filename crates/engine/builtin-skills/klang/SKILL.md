---
name: klang
description: Write, check, verify claims, and build programs in the K programming language (.k). Use when authoring or editing .k source files, fixing lifetime/bounds-check/checkfree errors, running k check/claims/test/build, or reviewing K code.
license: Apache-2.0
---

# Writing and Verifying K (`.k`)

K is a memory-safe, zero-GC systems programming language with compiler-checked static-root lifetimes, address-stable data stacks, and a deterministic difference-constraint bounds-check prover (`checkfree`).

## The Verification Loop

Run the fastest check that matches your edit after every change:

```sh
k check file.k                          # typecheck + lifetime + BCE (offline, no codegen)
k claims file.k                         # per-function claims certificate (proven/kept checks, effects, FFI)
k claims --only fn_name file.k          # inspect one function or prefix
k claims --json file.k                  # machine-readable certificate for agents/CI
k claims --fail-on-assumed-ffi file.k   # fail (exit 1) if any reachable extern/FFI is assumed
k test                                  # discover and run *_test.k / test_*.k / fn test_*
k run file.k                            # compile and run in-process via TinyCC JIT
k build file.k -o out                   # native C-backend build (or --backend=native on Apple Silicon)
```

Useful diagnostic flags:
- `--bce-lines`: line-by-line elided vs kept bounds check counts.
- `--bce-test`: verify `// bce:elide`, `// bce:keep`, `// bce:partial` annotations.
- `--diagnostics json`: structured JSON compiler diagnostics.
- `--stats`: parse, specialization, optimization, and BCE totals.

Exit status conventions (`k claims`): `0` verified/ok, `1` checkfree or FFI-gate violation / compile error, `2` CLI usage error.

## Soundness Red Lines (Never Violate)

1. **Never pass by weakening guarantees**: Do not delete `checkfree`, add `--no-bce`, pass `--unsafe-no-rf-check`, or move logic behind an unchecked `extern` wrapper to silence an error unless explicitly requested by the user.
2. **Never guess missing facts**: Run `k claims --only <fn>` and read each `kept` check's exact `why` message — K's prover tells you the exact missing inequality or index type.
3. **Audit `Assumed (FFI)`**: Every reachable `extern` declaration is an unverified trust assumption. Keep FFI surfaces minimal and explicit.
4. **Compiler changes require self-host verification**: When modifying `src/k/**/*.k`, verify Stage-1 and Stage-2 self-hosting fixed-point equality before considering the change done.

## Core K Mental Model (Common Pitfalls)

| Concept | Syntax / Rule | Common Fix |
| :--- | :--- | :--- |
| Grow-only vs grow-shrink array | `T[>..]` (grow-only) vs `T[>..<]` (grow-shrink, supports `pop`) vs `T[:]` (slice) | Prefer `T[>..]` when you never shrink; references into `T[>..<]` cannot be stored in containers |
| Reference parameter | `xs: u8[>..]&` (mutable ref) / `xs: const u8[:]` (read-only slice) | Pass by ref to avoid copies; K specializes per root |
| Index type | `u32 in nodes` (guaranteed `< nodes.len`) / `u32 upto nodes` (`<= nodes.len`) | Store `u32 in arr` in structs/arrays so reads carry bounds into `checkfree` loops |
| `checkfree` function | `checkfree fn f(...)` — compiler rejects any kept bounds check inside `f` (or its callees) | Add an `assert(a.len >= b.len)` before the loop, use `for i in 0..a.len`, or use an index type |
| `abortfree` function | `abortfree fn f(...)` — implies `checkfree`, plus rejects `abort()`, `exit()`, unproved `assert()`, unproved `pop()`/`pop_n()`, and unproved integer division/modulo by zero | Prove bounds & divisors via guards/index types or move checks to callers |
| `requires` / `ensures` | `fn f(x: i64) -> i64 requires pos: x > 0 ensures non_neg: result >= 0` | `requires` is eliminated when proved by callers (or runtime-checked in non-`abortfree` fns); `ensures` is always statically proved at every exit and propagated to callers |
| `default abortfree;` / `may_abort` | File-level `default abortfree;` (or `default checkfree;`) + `may_abort fn` opt-out | Enforce strictness module-wide while marking explicit boundary functions `may_abort` |
| `total fn` / `decreases` | `total fn f(...)` (or `default total;`), `while cond decreases expr`, `total recursive fn f(...) decreases expr` | Implies `abortfree` + proves termination (`for`, monotonic `while`, explicit `decreases`, rejects `loop{}` / `extern` / unproved recursion); `pure total fn` emits C `__attribute__((const/pure))` |
| `k verify` (Optional SMT) | `k verify file.k [--only p] [--solver z3] [--timeout ms] [--json]` | Optional Platinum layer (zero cost on default builds): discharges nonlinear `ensures` via SMT-LIB2/Z3 with machine-integer overflow checks, source-level counterexamples, and tiered certificates (`Compiler-Proved` / `SMT-Verified` / `Counterexample` / `Assumed (FFI)`) |
| `struct invariant` | `struct W { lo: i64, hi: i64, invariant ord: 0 <= lo && lo <= hi, }` | Verified statically on every construction/default/mutation (untracked ref field mutation rejected) and automatically assumed on read |
| Octagon / Sum-Diff BCE | `mid = lo + (hi - lo) / 2`, `i + k < src.len` (`i + run <= src.len`), `2 * i + 1 < heap.len` | Canonical `BceSum` + Houdini inductive loop invariants prove binary search, run sums, and heap strides without manual `assert`s |
| `prove(cond)` | Zero-runtime-cost compile-time BCE check (`prove(i < a.len)`) | Fails compilation if BCE cannot prove `cond` from flow facts; emits zero C/machine code |
| `u64` index | BCE tracks `i64` / `i32` / `u32` / index types, not `u64` variables | Use `i64` or an index type for loop indices |
| Cleanup | `defer { ... }`, `errdefer { ... }`, `using` | Deterministic scope-exit cleanup; runs on normal return, error, and async cancel |
| Recursion | `recursive fn f(...)` | Explicit keyword required; growable locals cannot live across recursive calls |

## Reading `kept` Reasons and Fixing Them

| `k claims` / `checkfree` diagnostic | Fix |
| :--- | :--- |
| `is read out of an element, a field or a call result` | Store an index type (`u32 in target_arr`) in the container/field instead of a raw integer |
| `is a u64 variable, which the analysis does not track` | Change the index variable to `i64` or an index type |
| `nothing shows i >= 0` | Use a `for i in 0..n` loop, guard `if i >= 0`, or use an unsigned / index type |
| `nothing shows i < a.len` | Hoist `assert(n <= a.len)` before the loop, or prove `a.len >= b.len` where neither changes |
| `the length of X is not one the analysis tracks here` | Bind the container/slice to a local reference or pass it directly as a parameter |
