# Lean regression and stress proofs

Satori ports of 48 complete files from [Lean 4.34.1](https://github.com/leanprover/lean4/tree/5045d0056413266e57c625dcd7c365b10e377c52/tests).
The [source index](sources.tsv) records a path, SHA-256 digest and declaration
lines for every file. For example, [grind_omega_tests_13](grind_omega_tests.sat)
corresponds to [line 13 in Lean](https://github.com/leanprover/lean4/blob/5045d0056413266e57c625dcd7c365b10e377c52/tests/elab/grind_omega_tests.lean#L13).
Duplicate tests retain distinct names.

| Scope under Lean's tests directory | Files | Cases |
| --- | ---: | ---: |
| Every `elab/grind_cutsat_*.lean` | 28 | 440 |
| Every `*stress*.lean` in `elab` and `elab_bench` | 8 | 31 |
| The other two `elab_bench/*omega*.lean` files, `simp_arith1`, arithmetic simplification, linearization, Boolean and omega examples | 12 | 170 |
| **Total** | **48** | **641** |

## Run from the Tungsten root

```sh
(cd bits/tungsten-satori && ../../bin/tungsten build --release)
ruby bits/tungsten-satori/benchmarks/lean/run.rb --runs 3
```

The default uses [all.sat](all.sat) to check every proof in one session with
the verified-module cache disabled. It needs Ruby's standard library and a
Satori release build. To see proofs individually, run
`bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/benchmarks/lean/grind_omega_tests.sat`.

For an independent source audit and timing comparison, use a checkout with
Lean's tests and the matching release executable.

```sh
git clone --depth 1 --filter=blob:none --sparse --branch v4.34.1 https://github.com/leanprover/lean4.git /tmp/lean4-tests
git -C /tmp/lean4-tests sparse-checkout set tests
ruby bits/tungsten-satori/benchmarks/lean/run.rb --runs 3 \
  --lean-tree /tmp/lean4-tests --lean /path/to/lean-4.34.1/bin/lean
```

`--lean-tree` checks the four filename patterns, source hashes and declaration
lines. `--lean` also checks the Lean revision and runs both executables in
fresh processes for each file, alternating launch order. Timings include
startup, elaboration, proof checking and output. Lean uses its installed
library images. Satori reloads its prelude on every isolated invocation.
The reported batch time includes one prelude load. Compare the two per-file
totals for process-level throughput. Different tactics, encodings and
diagnostics make these measurements specific to this corpus.

## Local measurements

On an Apple M3 Max, five alternating runs of the same `all.sat` input with
release builds and `--no-cache` gave the following wall times. The previous
build left 52 goals open, so the timing includes its unsuccessful searches.

| Satori build | Cases checked | Median | Range |
| --- | ---: | ---: | ---: |
| Before the solver changes | 589 / 641 | 3.488 s | 3.115–4.701 s |
| With the solver changes | 641 / 641 | 0.927 s | 0.875–1.295 s |

For the six linked disjunctions in [grind_omega_tests](grind_omega_tests.sat),
the original search failed. The new search splits the two input pairs,
propagates their values to the other four pairs, and uses kernel evaluation
to reject impossible rows. The two-case file went from 2.252 s to 0.026 s
median checker time over five runs, excluding startup and prelude loading.

Across three separate comparisons with a fresh process per file, the
48-file totals had medians of 8.421 s for Satori and 74.283 s for Lean
4.34.1. The ranges were 5.691–11.998 s and 41.024–108.398 s respectively.
Host load varied substantially. The compact representations described below
also make these figures unsuitable as a general comparison of the provers.

## What counts as a case

Each top-level example, theorem or lemma maps to one Satori theorem. The
Hollom partial order in [omega_stress](omega_stress.sat) is defined by a
record value, so its three order laws form one additional case. The runner
checks names and order, rejects admissions and checks the counterexample
markers. It does not establish cross-language equivalence mechanically.

* **610** ordinary source cases keep the original mathematical obligations.
* **4** lines marked `*` in the index are true goals left open under Lean's
  test settings. Satori proves them. They exercise rational relaxation,
  disabled integer arithmetic and two budget limits on the same narrow
  lattice problem.
* **27** lines marked `!` are deliberately false claims. The port proves
  their negations by specializing the universal statement at an explicit
  counterexample. For example, [the upper bound regression](grind_cutsat_upper_bug.sat)
  uses the even value 2. No source admission becomes a Satori axiom.

The index counts mathematical cases and excludes helper definitions.
Both nine-step subtraction chains use `omega` directly. The benchmark
retains the 128 copied hypotheses, the three 30-variable passes of `largeGoal%`, the binary
Boolean trees and both copies of the large memory-range proof. Lean's
tactic-specific trace messages, failure settings and pretty-printer
assertions are outside the port. The extra Lean run of `big_omega_MT` uses
the upstream snapshot flag.

## Representations

* Finite indices and unsigned words use bounded naturals. Arithmetic wraps
  modulo the size when required. In the memory-range proof, existing bounds
  rule out underflow, so the two index differences are ordinary natural
  differences. [Integer division](lean_integer.sat) implements Lean's
  Euclidean convention for potentially negative divisors.
* Subtypes use a value and its predicate. A natural absolute value compared
  with an integer or a nonnegative literal can be compared directly in ℤ.
  The zero test for conversion to naturals also has the form `max z 0 = 0`.
  Two examples returning data from impossible contexts prove inhabitation
  by deriving the original contradiction. Two generic ordered-ring examples
  quantify over a commutative product, a relation and an arbitrary threshold.
* Booleans and one-bit words use propositions. Wider bitwise equalities
  quantify over all bit positions. The wide selector fold uses bounded
  existence over its 51 permuted selectors. The [structure tests](lean_payload.sat)
  index five payloads with 200 byte fields per payload. These representations
  avoid materializing every bit or field and exercise different proof
  procedures from Lean's bit-blaster.

The translated tests are adapted from the Lean contributors' work under
[Apache 2.0](LICENSE). The Hollom example is credited to Bhavik Mehta.
