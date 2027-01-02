# Comparing discovery on unseen families

The [original benchmark](README.md) draws new coefficients and expression
trees from public families. This protocol keeps each family entirely on
one side of the development and evaluation split. There are four entries
in the comparison, two releases of Satori, the Lean baseline and the
stronger Lean portfolio. All four use the same Lean verification policy.

## Running a private evaluation

From the Tungsten root, set `LEAN` to a Lean 4.34.1 executable if needed.
Build each release in its own checkout with the same compiler and flags.
Save each checker next to its matching discovery executable. For example,
in the current checkout run

```sh
mkdir -p /tmp/new
S=bits/tungsten-satori
bin/tungsten -o /tmp/new/satori --release --no-lto "$S/bin/satori.w"
bin/tungsten -o /tmp/new/satori-discover --release --no-lto "$S/bin/satori-discover.w"
```

Repeat in the baseline checkout with `/tmp/previous`. Older releases that
implement `prove` directly require just the original `satori` executable.
The runner rejects a missing companion or a shared discovery executable.
It calls the selected engine directly, ignoring `SATORI_DISCOVER_BIN`.
Keep the files in place. Give the evaluation to a curator who has a
separate bank of problems and has kept it private from the solver developers.

```sh
D=bits/tungsten-satori/benchmarks/blind
work=$(mktemp -d)
ruby "$D/holdout.rb" seal /tmp/new/satori /tmp/previous/satori "$work/run"
# Record the printed seal before bringing the problem bank into the run.
ruby "$D/holdout.rb" score /tmp/new/satori /tmp/previous/satori "$work/run" /path/to/private.json
```

The default is two instances per family and a 30-second limit per process.
Specify identical `--per-family N` and `--timeout N` options on both commands
to override these values. Each output directory is single use.

Pass the same `--exclude FILE` options to both commands. For a fresh run,
include each retired JSON bank and any additional development files in
`.sat` format. The seal covers the contents of these files. An excluded
JSON bank reserves its family names and templates. An excluded Satori
file reserves its existential statement templates.

* `seal` hashes both pairs of Satori executables, the core prelude, evaluator, Lean
  tactics, translator and public development files. It also records the Ruby
  and Lean versions and the process budget. It never reads the new bank.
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
  /tmp/new/satori /tmp/previous/satori "$work/run" "$D/heldout-v1.json"
```

The original seal SHA-256 was
`057bc19eb5fcc3ab05c7d49f207d870e8144f3f875fe98df9a955161c3465127`.
The ordered case commitment was
`4981fd6750bfed20416674611b1f5cb22870f407ba9ffdb12b2d8cc01d4f45a1`.
Executable hashes can differ when rebuilding on another machine. The
case commitment should match when replaying this bank and ordering.

## Elimination and reconstruction

The next pass starts from `e42edb275`. On the now-public first bank,
the new solver recovered the two matrix roots and both reflection
factors. All 16 positive examples passed uncached Satori audit and Lean
replay. This is a regression result. The original score above stays fixed.

* DETOUR compares up to three symbolic pivots with exact roots. It charges
  more for substitutions that increase degree or duplicate many terms.
  Each edge records a substitution. Equivalent residual systems can share
  the rest of their search, and the winning path reconstructs coefficients
  in reverse order. Each degree has a budget of 96 probes and 8,192 terms.
* When an equation is quadratic in a monomial such as `a*b` or `x^3`,
  the solver tries each rational root and keeps the obligation to realize
  it using the original variables. For instance, `x^6+123*x^3-250 = 0`
  gives `x^3 = 2` or `x^3 = -125`. The second branch gives `x = -5`.
* For a two-by-two system `X² + pX = B`, set `Y = X + (p/2)I` and
  `C = B + (p/2)²I`. The determinant `d` and trace `t` of `Y` satisfy
  `d² = det C` and `t² = tr C + 2d`. Cayley–Hamilton gives `tY = C + dI`.
  For zero trace, the search tries a companion matrix for a scalar `C`.
  This choice can miss solutions subject to extra constraints.
* Every proposed assignment must satisfy all the original coefficient
  equations before the proof engine receives the witness. Failure leaves
  the goal open. The search only proposes rational coefficients.

On [nine development problems](elimination.sat), the previous solver
solved one and the new solver solved nine. All nine passed uncached
Satori audit and independent Lean replay.

## Second family holdout

I sealed both releases and the evaluator before writing
[the second bank](heldout-v2.json). The run excluded the first bank and
the nine additional development examples above. The same person designed
the solver changes and the problems. This small in-house test measures
transfer to new examples and compares just the two bundled Lean provers.
All four solvers saw only anonymous statements, with a 30-second limit
per process. Both Satori builds used `--release --no-lto` on `e42edb275`,
with the candidate changing only `lib/discovery/symmetry.w`. The run used Lean
4.34.1 and Ruby 4.0.10.

| Family | Previous Satori | Sealed candidate | Lean baseline | Lean portfolio |
| --- | ---: | ---: | ---: | ---: |
| Circle and parabola | 0/2 | 2/2 | 0/2 | 0/2 |
| Cubic tangency | 0/2 | 0/2 | 0/2 | 0/2 |
| Even moments | 0/2 | 0/2 | 0/2 | 0/2 |
| Period two | 2/2 | 2/2 | 0/2 | 0/2 |
| Polynomial Pell | 1/2 | 0/2 | 0/2 | 0/2 |
| Rank-one completion | 0/2 | 0/2 | 0/2 | 0/2 |
| Squaring defect | 2/2 | 2/2 | 0/2 | 0/2 |
| Unit eigenpair | 0/2 | 0/2 | 0/2 | 0/2 |
| **Positive cases solved** | **5/16** | **6/16** | **0/16** | **0/16** |
| **Whole positive families solved** | **2/8** | **3/8** | **0/8** | **0/8** |
| Inconsistent totals accepted | 0/2 | 0/2 | 0/2 | 0/2 |
| Opposite products accepted | 0/2 | 0/2 | 0/2 | 0/2 |

Lean checked all reference witnesses and proved all four control negations.
Both sets of successful Satori witnesses also passed combined uncached
Satori audit and Lean replay. Every remaining outcome was an open goal.

Eliminating `y` from `x²+y²=41` and `y=x²-21` produces a quadratic in
`x²`. The new search solved both problems in this family, but also
lost one previous proof. In the polynomial Pell case, several alternative
pivots exhausted the 96 probes. After the reveal I made the solver propagate
unique power roots immediately and stagger competing pivots. The recovered
Pell witness took 45 probes at degree two. The revised solver reproduced
all six successes and this seventh witness under both checks. This is a
post-reveal regression result. The sealed score remains 6/16.

### Replaying the second bank

For the sealed candidate, use a separate checkout of `e42edb275` with
this pass's `lib/discovery/symmetry.w` copied into the Satori library. In that
checkout, apply [the replay patch](heldout-v2.patch) with `git apply`
to remove the post-reveal scheduling change before building. The resulting
`symmetry.w` SHA-256 is
`778c3908d3d8aaa6e9de7b40a758ac40509fbce70ad70ab524a45060e704c9c2`.
Use the unmodified release at `e42edb275` for the previous solver.
Run the evaluator from the checkout containing the second bank.

```sh
D=bits/tungsten-satori/benchmarks/blind
work=$(mktemp -d)
ruby "$D/holdout.rb" --exclude "$D/heldout-v1.json" --exclude "$D/elimination.sat" \
  seal /tmp/new/satori /tmp/previous/satori "$work/run"
ruby "$D/holdout.rb" --exclude "$D/heldout-v1.json" --exclude "$D/elimination.sat" \
  --seed 25b0c85e663da3e1bb5e621e99fbdd8a score \
  /tmp/new/satori /tmp/previous/satori "$work/run" "$D/heldout-v2.json"
```

The original seal SHA-256 was
`187a0333626d81fe6595658da8c7013be8a6a5985878551fb581ed593d3c1b04`.
The ordered case commitment was
`f374177f526adc81121dfdf419073a30fb887c32b293a089f9b1bb6b866d4901`.

## Discovering relations across equations

Starting from `d1280e49a`, Satori now row-reduces small coefficient
systems with monomials as columns. It can recover a measured quantity
even when several equations must be combined to isolate it.

* A sum of two or three weighted powers suggests a set of unknown
  coordinates. The search asks for further power sums or elementary
  symmetric functions. Newton's identities give a quadratic or cubic
  whose rational roots can be lifted back to the original coordinates.
* A pair of known nonzero products `uv` and `uw` supplies the ratio
  `v/w`. The solver can use this in symmetric and rectangular rank-one
  completions. Zero observations never serve as divisors.
* A homogeneous system `(A + tB)v = 0` suggests testing rational roots
  of its determinant. The solver handles two or three vector components.
  It also recovers both eigenvalues in two-dimensional symmetric
  factorizations `Q diag(r,s) Qᵀ` with orthogonal columns `(x,y)` and
  `(-y,x)` of known common length.
* In larger polynomial models, the solver compares the exponent
  parities of all terms in each nonlinear equation. Sign changes that
  preserve each equation up to a sign suggest setting the flipped
  coefficients to zero. The solver still checks every linear constraint.
  This recovered the degree-three polynomial Pell witness
  `f(x) = 4x³ − 3x` and `g(x) = 4x² − 1`.

The row analysis considers up to four coefficients, twelve equations
and twelve terms per equation. For cubics, the primitive integer leading
and constant coefficients have a magnitude limit of 1,048,576 and the
search considers up to 1,024 positive divisor pairs. A zero constant
allows immediate deflation. Sign search considers groups of at most
16 elements. All of these are bounded proposals for DETOUR. A failed
search leaves the theorem open.

The previous release solved 2/15 [development problems](relations.sat)
and the candidate solved 15/15. On replay of the second bank, the
previous release solved 7/16 and the candidate solved 16/16. This
includes the two cases in each of the even moment, rank-one, unit
eigenpair and cubic tangency families, plus the outstanding Pell case.
The candidate's 107 positive regression cases passed both uncached
Satori audit and independent Lean verification. All 29 negative
regression cases stayed open. These counts include public benchmarks
and development cases. The original holdout scores remain unchanged.

## Third family holdout

The [third bank](heldout-v3.json) contains six positive families and
one control family. I sealed both solvers and the evaluator before
writing the bank, then scored every case once. The exclusions covered
both retired banks and all three public development sets. The evaluator
always includes `development.sat`. I wrote the solver changes and the
test problems, so this remains a small in-house comparison. The Lean
numbers measure just the two bundled tactics.

| Family | Previous Satori | Sealed candidate | Lean baseline | Lean portfolio |
| --- | ---: | ---: | ---: | ---: |
| Complex cube roots | 0/2 | 0/2 | 0/2 | 0/2 |
| Difference operator | 2/2 | 2/2 | 0/2 | 0/2 |
| Nonlinear feedback | 0/2 | 2/2 | 0/2 | 0/2 |
| Oriented Gram matrix | 2/2 | 2/2 | 0/2 | 0/2 |
| Splitting a cubic | 0/2 | 2/2 | 0/2 | 0/2 |
| Sum of two polynomial squares | 0/2 | 2/2 | 0/2 | 0/2 |
| **Positive cases solved** | **4/12** | **10/12** | **0/12** | **0/12** |
| **Whole positive families solved** | **2/6** | **5/6** | **0/6** | **0/6** |
| Inconsistent scalings accepted | 0/2 | 0/2 | 0/2 | 0/2 |

Lean verified the 12 reference witnesses and both control negations.
All successful witnesses from both Satori releases also passed combined
uncached Satori audits and independent Lean replay. The remaining cases
were open, with no timeouts or rejected proofs. Both complex cube roots
require recovering a rational pair from two coupled cubic equations.
The new univariate cubic solver alone did not find these witnesses.

Both builds used `--release --no-lto` with the same compiler. The previous
release was `d1280e49a`. The candidate used that revision with the changes
to `lib/discovery/symmetry.w` and the new `lib/discovery/coefficient_relations.w`. The evaluator
and prelude came from `d1280e49a`, with Lean 4.34.1, Ruby 4.0.10 and
a 30-second limit per process.

### Replaying the third bank

```sh
D=bits/tungsten-satori/benchmarks/blind
work=$(mktemp -d)
ruby "$D/holdout.rb" --exclude "$D/heldout-v1.json" --exclude "$D/heldout-v2.json" \
  --exclude "$D/elimination.sat" --exclude "$D/relations.sat" \
  seal /tmp/new/satori /tmp/previous/satori "$work/run"
ruby "$D/holdout.rb" --exclude "$D/heldout-v1.json" --exclude "$D/heldout-v2.json" \
  --exclude "$D/elimination.sat" --exclude "$D/relations.sat" \
  --seed e634166fbc3be1cf666eabce5c3bb0e2 score \
  /tmp/new/satori /tmp/previous/satori "$work/run" "$D/heldout-v3.json"
```

The original seal SHA-256 was
`694ce70daac17de12579ac0dc64327a884c323b63f836a63babcacf879000622`.
The ordered case commitment was
`4ab8c7437121d4cda8d86045a0be4a35ab2b76d24ca8d569b2ed81097b205ff1`.

## Discovering quadratic algebras

The [new development cases](quadratic.sat) provide polynomial equations
over ℚ. None declares a quadratic extension. The search looks at two
polynomials in the same pair of unknowns and compares their leading
homogeneous parts. Divide the coefficient column of `x^(k-j) y^j` by
`binomial(k,j)`. For two independent linear measurements of `(x+ey)^k`,
these columns are the measurements of `1,e,e²,…,e^k`. Two independent
initial columns give a basis. The third determines `e² = s + te`.
The solver checks the recurrence on every remaining column.

This covers real and imaginary quadratic fields, split algebras and
dual numbers. It uses the same formulas even at zero norm. In the
recovered coordinates, conjugation sends `e` to `t-e` and the norm is
`x² + txy − sy²`. When a problem gives a bilinear product directly, the
solver can also recover a two-sided identity in the supplied basis and
propose explicit functions for the determinant and conjugate of left
multiplication. It checks all supplied equations before proposing them.

The coefficient search offers these transformations to DETOUR.

* A translated power has a degree `k-1` column that fixes its center.
  The solver verifies every lower term after translation. It applies
  the change of coordinates to every equation, including side conditions.
* For `z^k = w` it adds each possible rational constraint `N(z)^k = N(w)`
  without dropping the original equations. If a norm is already known,
  it uses `T₀ = 2`, `T₁ = tr(z)` and `Tⱼ = T₁ Tⱼ₋₁ − N(z) Tⱼ₋₂` to find
  candidate traces from `Tₖ = tr(w)`. Each trace eliminates one coordinate.
* Each residual system can expose a new algebra. In `alg.twice`, the
  selected route first recovers a cube root with `e² = e-1` and then
  a cube root with `e² = -1`. The discovery spec checks both reductions
  in the winning path. Reconstruction runs backwards and checks the
  resulting witness against the original equations.

The search considers powers two through six, up to four fitted maps
per small coefficient system and rational coordinates. The existing
limits on divisor search and the DETOUR budget still apply. A matching
norm need not lift to a solution. For example, `5+10i` has norm `5³`
but has no cube root in ℚ(i). This negative control stays open.

The release at `ce561be53` solved 4/21 development cases and 10/12
positive cases from the third bank. The candidate solved 21/21 and
12/12 respectively, including both published complex cube roots.
Across the development and regression sets, 140 successful witnesses
passed independent Lean verification and uncached Satori audit. All
38 false controls remained open. The third bank was public during
development and its original score remains unchanged.

## Fourth family holdout

I sealed the releases and evaluator before writing the [fourth bank](heldout-v4.json).
It contains two problems from each of five positive families and two
false controls. The exclusions covered all three retired banks and the
public development sets. The same author designed the search changes
and the problems. This small in-house test compares the bundled Lean
tactics and two Satori builds on anonymous inputs.

| Family | Previous Satori | Sealed candidate | Lean baseline | Lean portfolio |
| --- | ---: | ---: | ---: | ---: |
| Gradients of binary cubics | 0/2 | 2/2 | 0/2 | 0/2 |
| Cyclic convolution | 0/2 | 0/2 | 0/2 | 0/2 |
| Squared distance ratios | 0/2 | 0/2 | 0/2 | 0/2 |
| Partial fractions | 0/2 | 0/2 | 0/2 | 0/2 |
| Polynomial Bézout identities | 2/2 | 2/2 | 0/2 | 0/2 |
| **Positive cases solved** | **2/10** | **4/10** | **0/10** | **0/10** |
| **Whole positive families solved** | **1/5** | **2/5** | **0/5** | **0/5** |
| Inconsistent forms accepted | 0/2 | 0/2 | 0/2 | 0/2 |

Lean verified all ten reference witnesses and both control negations.
Both sets of Satori successes passed combined uncached audit and
independent Lean replay. Every other result was an open goal.

### How a hidden algebra helped

The new norm step was on the winning path for both cubic gradients.
One statement asked for rational `x,y` with

```text
3x² + 4xy + 3y² = 43
2x² + 6xy − 3y² = −163.
```

The normalized columns are `(3,2)`, `(2,3)` and `(3,−3)`.
The third is three times the first minus three times the second.
Satori recovered `e² = 3 − 3e` and expressed the target in this basis
as `91 − 115e`. Thus the problem is `(x + ey)² = 91 − 115e`.
The target has norm one, so `x² − 3xy − 3y²` must be either 1 or −1.
The first branch led to `x = 4` and `y = −5`. Both checkers verified
this pair against the two original equations.

### Replaying the fourth bank

The previous build and evaluator came from `ce561be53`. The candidate
added `lib/discovery/quadratic_discovery.w` and the changes in `lib/discovery/symmetry.w`
and `lib/discovery/structure_discovery.w` to the same sources. Both builds used
the same Tungsten compiler and `--release --no-lto`. The run used Lean
4.34.1, Ruby 4.0.10 and a 30-second limit per process.

```sh
D=bits/tungsten-satori/benchmarks/blind
work=$(mktemp -d)
ruby "$D/holdout.rb" --exclude "$D/heldout-v1.json" --exclude "$D/heldout-v2.json" \
  --exclude "$D/heldout-v3.json" --exclude "$D/elimination.sat" \
  --exclude "$D/relations.sat" --exclude "$D/quadratic.sat" \
  seal /tmp/new/satori /tmp/previous/satori "$work/run"
ruby "$D/holdout.rb" --exclude "$D/heldout-v1.json" --exclude "$D/heldout-v2.json" \
  --exclude "$D/heldout-v3.json" --exclude "$D/elimination.sat" \
  --exclude "$D/relations.sat" --exclude "$D/quadratic.sat" \
  --seed 275c74c93e75fa6ff015bd584342fad3 score \
  /tmp/new/satori /tmp/previous/satori "$work/run" "$D/heldout-v4.json"
```

The original seal SHA-256 was
`ae2a1b9c0f09ef73cca83cb2f821a1eadd6217afaa75ff214e0817ad77c6ad11`.
The ordered case commitment was
`3bc38e6bcd82a8e577bbbfdccc544dbd4240d3161bdd33500030c79acaac61f6`.
