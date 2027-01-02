# Blinded polynomial discovery

Can each search procedure supply a witness that Lean verifies? The comparison
uses rational arithmetic throughout. The expanded set has twelve discovery families
and five control families. Repetitions within a family share mathematical structure.
The sample measures performance on this generator. It cannot estimate success
on arbitrary research problems or rank the entire Lean ecosystem.

For a comparison on **entire held-out families**, see the
[separate family protocol and results](HOLDOUT.md). It seals the solvers
before loading a private bank and compares a prior Satori release too.
The randomized runs below use public templates.

## Run

Use Ruby 3.1+, Lean 4.34.1 and a release build of Satori. From the checkout root

```sh
S=bits/tungsten-satori
bin/tungsten -o /tmp/satori --release --no-lto "$S/bin/satori.w"
bin/tungsten -o /tmp/satori-discover --release --no-lto "$S/bin/satori-discover.w"
work=$(mktemp -d)
TUNGSTEN_MEMORY_LIMIT=1600M ruby "$S/benchmarks/blind/run.rb" /tmp/satori "$work/fresh"
```

Use `--lean PATH` or `LEAN` to select the Lean executable. The output directory
must be new. The defaults are `--per-family 3` and `--timeout 20` in seconds
per process. Raise the timeout for larger batches, as the final reference
check runs all examples in a single Lean process. Use `--pilot` for the
original eleven families. Both modes run all three search configurations.

## Protocol

1. Generate a fresh 128-bit seed, sample typed expressions and coefficients,
   shuffle the problems, and give them opaque names. Before running any
   solver, `protocol.json` records a SHA-256 commitment to the ordered set
   including the references, the seed hash, program hashes and versions.
2. Rotate the starting engine on each problem. Satori gets a single bare `.sat`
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
5. The Lean portfolio adds two tactics before falling back to the original
   witness templates. Both tactics are written here in Lean and embedded in
   each `portfolio.lean` so it can be run independently. They receive the
   elaborated Lean goal. No answer or solver-specific hint is supplied.
   * [Isolation](Isolation.lean) uses `solve_by_elim` to peel operations from
     an equation until unification supplies the unknown function. It also
     proves and applies a rational midpoint lemma.
   * [Polynomial synthesis](Polynomial.lean) fits one or two unary or binary
     functions of total degree at most four. It extracts affine constraints
     on coefficients from up to three universal inputs over a five-point
     grid, and performs exact rational elimination. The fit can ignore
     nonlinear constraints or miss a solution. Lean must prove the entire
     original goal, including every skipped or unsampled condition.
6. All three use the same Lean axiom policy. The Satori search and its independent
   replay each have a process budget. Lean search and verification share one
   budget. Report coverage separately from time. Timings include startup.
7. After all attempts, `reveal.json` publishes the seed and references.
   Lean checks every reference witness and proves the negation of each
   false control in `references.lean`. Only then is `results.json` written.
   Timeouts, export errors, rejected proofs, and unexpected successes on
   false controls cause a nonzero exit. Inspect the per-case directories
   for the exact inputs, Lean files, Satori scripts and diagnostics.

## Expanded run

The released seed for the first expanded run is `fb44fd56e53c8a5e122355f9777c1b1a`.
Replay it using

```sh
ruby "$S/benchmarks/blind/run.rb" --seed fb44fd56e53c8a5e122355f9777c1b1a \
  /tmp/satori "$work/expanded-replay"
```

The SHA-256 commitment is `4d3a3e7ddb90937d598f3a0f0ee4f7f2a1819ad9a9425a6820f1198b684c2b03`.
The run used Ruby 4.0.10, Lean 4.34.1, and a release Satori built from
`f40a6fdad` with the witness and inverse changes. The executable SHA-256
was `89d448f99e528410d6833c234640dcbf9ae5aeccce70890ef135a27b8b6c8213`.
Every process had a 20-second timeout.

| Families | Cases | Satori | Lean baseline | Lean portfolio |
| --- | ---: | ---: | ---: | ---: |
| Implicit arithmetic and random residuals | 6 | 6 | 6 | 6 |
| Interval and nested isolation | 6 | 6 | 0 | 6 |
| Samples and finite differences | 6 | 6 | 0 | 6 |
| Coupled systems and composition laws | 6 | 6 | 0 | 6 |
| Shear and mixed-coordinate inverses | 6 | 6 | 0 | 6 |
| Right inverses | 3 | 3 | 0 | 0 |
| Translated norms | 3 | 3 | 0 | 0 |
| **Discovery total** | **36** | **36** | **6** | **30** |
| Explicit function and expansion controls | 6 | 6 | 6 | 6 |
| False controls accepted | 9 | 0 | 0 | 0 |

The commitment, generator, solver hashes and all reference proofs checked
out. Satori printed explicit witnesses in all 39 existential successes. The
42 successful statements also passed a combined uncached Satori audit and
independent Lean replay. No process timed out.

The stronger Lean comparison narrowed the difference to two families. The
right inverse constraints are nonlinear in the unknowns, and norm composition
asks for four-argument witnesses. Both exceed the fitter's current model.
Satori has specialized algorithms for both tasks. A fresh seed tests new
instances within known families. Generalization to unseen mathematical
families needs a separately authored suite.

## First pilot

The seed was revealed after the 33 attempts. To replay the published set

```sh
ruby "$S/benchmarks/blind/run.rb" --pilot --seed e36385c9ca57e43247ecb0fd5c12087e \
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
