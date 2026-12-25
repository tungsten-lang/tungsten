# Comparing discovery on unseen families

The [original benchmark](README.md) draws new coefficients and expression
trees from public families. This protocol keeps each family entirely on
one side of the development and evaluation split. There are four entries
in the comparison, two releases of Satori, the Lean baseline and the
stronger Lean portfolio. All four use the same Lean verification policy.

## Running a private evaluation

From the Tungsten root, set `LEAN` to a Lean 4.34.1 executable if needed.
Build the two release executables in separate checkouts with the same compiler
and flags, for example `bin/tungsten -o /tmp/new --release --no-lto bits/tungsten-satori/bin/satori.w`.
Keep both binaries in place. Give the evaluation to a curator who has a
separate bank of problems and has kept it private from the solver developers.

```sh
D=bits/tungsten-satori/benchmarks/blind
work=$(mktemp -d)
ruby "$D/holdout.rb" seal /tmp/new /tmp/previous "$work/run"
# Record the printed seal before bringing the problem bank into the run.
ruby "$D/holdout.rb" score /tmp/new /tmp/previous "$work/run" /path/to/private.json
```

The default is two instances per family and a 30-second limit per process.
Specify identical `--per-family N` and `--timeout N` options on both commands
to override these values. Each output directory is single use.

* `seal` hashes both Satori executables, the core prelude, evaluator, Lean
  tactics, translator and public development files. It also records the Ruby
  and Lean versions and the process budget. It accepts no problem bank.
* `score` checks the seal before reading the bank. Every supplied family is
  evaluated. The loader rejects repeated names, repeated problems, unequal
  family sizes and simple template overlaps across families or with the
  development corpus. It normalizes identifier names and numeric literals
  for the overlap check. A curator still has to judge mathematical similarity.
* The runner assigns anonymous IDs, records a commitment to the shuffled
  cases and references, rotates solver order and supplies only the theorem
  to each solver. Each Satori answer must expose its witnesses and pass
  Lean independently against the original declaration. The previous build
  writes to a separate subdirectory.
* After search, Lean proves the supplied reference solutions and the negations
  of the false controls. Inspect `results.json` only after a successful exit.
  The runner rechecks the seal after evaluation. This is procedural blinding.
  The executables run locally without adversarial filesystem isolation.

The bank is a JSON array. See [the published first bank](heldout-v1.json)
for the exact format. Each object has a unique `family` and a `cases` array.
Each case gives one single-line existential `goal` over ℚ and either a
`witness` in Satori's `use` syntax or `"false": true`. The loader accepts no
custom proof code. False cases must admit a proof by `grind` of their
negation. Include at least two positive families and one control family.
Keep false controls in separate families. A new seed only changes ordering,
so retire each bank from blind use after revealing it.

## Public development examples

[development.sat](development.sat) exercises the new search routines. The
previous release solved one of the nine problems. The new release solved all
nine and passed both uncached Satori audit and independent Lean verification.

* Nonlinear coefficient search substitutes symbolic models, groups terms by
  input monomial, and eliminates individual coefficients that occur linearly
  with constant multipliers. It propagates exact quadratic and pure-power
  roots before branching on small rationals. It tries up to four unknowns,
  twelve coefficients, degree five in one input or three in two. Failed
  search is inconclusive.
* Coordinate search builds a basis of products of the supplied observables
  while retaining an expression for each pivot. It can also recover a
  single hidden polynomial shared by several outputs by cancellation and
  decomposition. Every output must factor through the same proposed
  coordinate. The search considers products through degree eight with at
  most 96 pivots and a separate expansion budget.
* These searches propose terms to the existing proof frontier. The proof
  kernel and the independent Lean tactics are unchanged.

## First family holdout

The comparison used the release built from `0755be77d` as the previous
solver and the same sources with the new search routines as the candidate.
Both used the same Tungsten compiler and `--release --no-lto`. The other
entries used Lean 4.34.1. The evaluator ran with Ruby 4.0.10.

I sealed the solvers and evaluator before writing the first bank. All ten
families were reserved for evaluation. I wrote the bank as well as the
solver changes, so this was an in-house test with a fixed solver, without
an independent problem curator. None of the problems was removed after
scoring. Two examples per family is a small sample.

| Family | Previous Satori | New Satori | Lean baseline | Lean portfolio |
| --- | ---: | ---: | ---: | ---: |
| Commuting polynomials | 0/2 | 2/2 | 0/2 | 0/2 |
| Descent to the cusp | 0/2 | 2/2 | 0/2 | 0/2 |
| Iteration roots | 0/2 | 2/2 | 0/2 | 0/2 |
| Matrix square roots | 0/2 | 0/2 | 0/2 | 0/2 |
| Multiplicative characters | 0/2 | 2/2 | 0/2 | 0/2 |
| Polarization | 0/2 | 2/2 | 0/2 | 2/2 |
| Reflection factors | 0/2 | 0/2 | 0/2 | 0/2 |
| Translation quotients | 2/2 | 2/2 | 0/2 | 2/2 |
| **Positive cases solved** | **2/16** | **12/16** | **0/16** | **4/16** |
| **Whole positive families solved** | **1/8** | **6/8** | **0/8** | **2/8** |
| False cyclic offsets accepted | 0/2 | 0/2 | 0/2 | 0/2 |
| False moments accepted | 0/2 | 0/2 | 0/2 | 0/2 |

Lean verified all 16 reference witnesses and proved the four control
negations. All 12 candidate successes passed a combined uncached Satori
audit and independent Lean replay. Every other outcome was an open goal.
There were no timeouts or rejected certificates.

The missed cases expose different search limitations. Matrix equations
left several coefficients coupled, so the bounded search branched on
small rationals. For a reflection factor the elimination order turned
two quadratic constraints into a quartic. An available square root
could have been explored first. These failures are retained in the score.

For reproducibility, after sealing, run

```sh
ruby "$D/holdout.rb" --seed 97fe7c0b07a070ab18d63c27eaf16f7e score \
  /tmp/new /tmp/previous "$work/run" "$D/heldout-v1.json"
```

The original seal SHA-256 was
`057bc19eb5fcc3ab05c7d49f207d870e8144f3f875fe98df9a955161c3465127`.
The ordered case commitment was
`4981fd6750bfed20416674611b1f5cb22870f407ba9ffdb12b2d8cc01d4f45a1`.
Executable hashes can differ when rebuilding on another machine. The
case commitment should match when replaying this bank and ordering.
