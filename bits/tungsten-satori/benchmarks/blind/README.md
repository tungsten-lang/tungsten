# Blinded polynomial discovery pilot

Can each search procedure supply a witness that Lean verifies? The comparison
uses rational arithmetic throughout. There are seven discovery families and
four control families. Repetitions within a family share mathematical structure.
The sample measures performance on this generator. It cannot estimate success
on arbitrary research problems or rank the entire Lean ecosystem.

## Run

Use Ruby 3.1+, Lean 4.34.1 and a release build of Satori. From the checkout root

```sh
S=bits/tungsten-satori
bin/tungsten -o /tmp/satori --release --no-lto "$S/bin/satori.w"
work=$(mktemp -d)
TUNGSTEN_MEMORY_LIMIT=1600M ruby "$S/benchmarks/blind/run.rb" /tmp/satori "$work/fresh"
```

Use `--lean PATH` or `LEAN` to select the Lean executable. The output directory
must be new. The defaults are `--per-family 3` and `--timeout 20` in seconds
per process. Raise the timeout for larger batches, as the final reference
check runs all examples in a single Lean process.

## Protocol

1. Generate a fresh 128-bit seed, sample typed expressions and coefficients,
   shuffle the problems, and give them opaque names. Before running either
   solver, `protocol.json` records a SHA-256 commitment to the ordered set
   including the references, the seed hash, program hashes and versions.
2. Alternate which engine starts first. Satori gets a single bare `.sat`
   theorem at a time. Lean gets the same goal via the
   [polynomial translator](../../lean/README.md). Neither input contains the
   answer, family label, truth value, seed, or the opponent's attempt.
   The templates are public and the benchmark authors know the domain.
   These are procedural blinds, with no adversarial process isolation.
3. Satori uses `prove`. The checker requires unchanged headers and an explicit
   witness for every existential. It reconstructs each answer independently
   in Lean. Multiple valid solutions are welcome. An `auto` script that omits
   the witness scores zero under `no_witness`.
4. The [Lean baseline](baseline.rb) tries `grind`, existential introduction
   and unification with reflexivity or two cancellation lemmas. It also tries
   fixed witness terms followed by `grind`. For one function these include
   constants, projections, negations, sums, differences and products of two
   arguments. For multiple functions it takes the Cartesian product of
   constants and projections. The baseline has no trained prover, Mathlib,
   interpolation routine or dedicated norm solver. Its grammar limits what
   the comparison can establish.
5. Both use the same Lean axiom policy. The Satori search and its independent
   replay each have a process budget. Lean search and verification share one
   budget. Report coverage separately from time. Timings include startup.
6. After all attempts, `reveal.json` publishes the seed and references.
   Lean checks every reference witness and proves the negation of each
   false control in `references.lean`. Only then is `results.json` written.
   Timeouts, export errors, rejected proofs, and unexpected successes on
   false controls cause a nonzero exit. Inspect the per-case directories
   for the exact inputs, Lean files, Satori scripts and diagnostics.

## First pilot

The seed was revealed after the 33 attempts. To replay the published set

```sh
ruby "$S/benchmarks/blind/run.rb" --seed e36385c9ca57e43247ecb0fd5c12087e \
  /tmp/satori "$work/replay"
```

The commitment was `fb310a8cc32e1cff0a7b2927f80c9c785a8b472e5e0988c1bb70652ab7c1192a`.
The run used Ruby 4.0.10, Lean 4.34.1 and the local Satori 0.1.0 release
with SHA-256 `492f0a376c3b4d79d41e2084c1a25cfb031dfba19f7f119ae0a1729051d426f2`.

| Family | Cases | Satori verified | Lean baseline verified |
| --- | ---: | ---: | ---: |
| Implicit arithmetic | 3 | 3 | 3 |
| Random expression residual | 3 | 1 | 3 |
| Interpolation from samples | 3 | 3 | 0 |
| Finite difference | 3 | 3 | 0 |
| Associative composition | 3 | 3 | 0 |
| Translated norm | 3 | 3 | 0 |
| Inverse of two polynomial shears | 3 | 0 | 0 |
| **Discovery total** | **21** | **16** | **6** |
| Copy an explicit function | 3 | 2 | 3 |
| Polynomial expansion | 3 | 3 | 3 |
| False controls accepted | 6 | 0 | 0 |

Four discoveries were common to both searches. Twelve were unique to Satori
and two to the Lean baseline under this scoring rule. Neither solved the three
inverse problems. On `c001` and `c004` (residuals) and `c002` (explicit copy),
Satori emitted `auto`. Its own audit accepted those scripts with `oracle:arith`.
The absence of an exported witness prevented independent credit. The initial
runner reported these as unsupported. The revised report labels them
`no_witness`, with the same zero credit. Use a new seed for new experiments.
