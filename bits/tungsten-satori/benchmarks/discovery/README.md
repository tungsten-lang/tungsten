# What Satori can discover from a statement

A successful `prove` run takes a formal specification, proposes terms and
intermediate facts, and emits a proof. The benchmark replays that text in
a fresh process with `--audit --no-cache`. The theorem statement, vocabulary,
imports and local hypotheses are inputs. The solver does not read a paper
or decide which mathematical question to formalize.

## Reproducing the focused suite

From the Tungsten root, run

```sh
bin/tungsten -o /tmp/satori --release --no-lto bits/tungsten-satori/bin/satori.w
D=bits/tungsten-satori/benchmarks/discovery
TUNGSTEN_MEMORY_LIMIT=2400M ruby "$D/run.rb" /tmp/satori
/tmp/satori prove "$D/numerators.sat"
/tmp/satori prove "$D/weights.sat" > /tmp/weights.sat && /tmp/satori --audit --no-cache /tmp/weights.sat
```

This suite contains 67 problems and 23 controls. The 26 newest problems
cover proof sharing, rational functions, norm identities and formal
vanishing orders. With the same updated prelude, the previous release
(`dec63f039`) solved the three proof sharing examples and left the
other 23 new problems open. This comparison isolates search changes.
The new examples were also used during development.

In one local release run, bare `auto` solved 5/67. Discovery solved
67/67 in 7.40 seconds with warm imports and printed 82 witnesses
(including 43 functions) plus 17 intermediate lemmas.
All 23 controls stayed open in 6.32 seconds. A fresh uncached audit
replayed the 67 proofs and six reference comparisons in 35.03 seconds.
These are single observations. An open goal alone does not establish
that a statement is false.

| Added problems | What search must produce |
| --- | --- |
| [Four inequalities and identities](invention.sat) | A shifted square, a proportionality, a quadratic decomposition and an equality multiplied by a chosen variable |
| [Five constrained functions](synthesis.sat) | Polynomials satisfying interpolation, a finite difference, reflection, signs and bounds |
| [Two numerator problems](numerators.sat) | Homogeneous forms satisfying normalization and two transformation conditions |
| [Two inversion problems](inversion.sat) | Compositions of checked S and T laws, including the upper half-plane guard |
| [Four exponent problems](weights.sat) | Two packing degrees and weights, an unrelated scaling law and a joint fit to two data points |
| [Five recursive problems](recursive.sat) | Proofs with nested intermediate facts or successive independent lemmas |
| [Six refinement problems](refinement.sat) | Functions with global upper or lower bounds, strict positivity, prescribed zeros or an unknown exponent |
| [Three branching problems](dag.sat) | Simultaneous obligations with shared subproofs and distinct local contexts |
| [Five rational functions](rational.sat) | Circle coordinates and kernels with shifted, repeated or redundant factors |
| [Nine norm identities](norms.sat) | Explicit square terms, including three unknown quadratic extension parameters |
| [Nine series problems](orders.sat) | Six leading terms, a symbolic product and two joint searches for orders, degrees, weights and functions |

### Sharing work between routes

[The frontier](../../lib/discovery_frontier.w) applies DETOUR's idea
of processing equal arrival times together. Each tactic consumes one
level. A proof has alternatives at each goal and needs all the children
of one successful alternative. A hash hit only identifies a candidate.
Sharing requires the same conclusion, local variables, named hypotheses,
depth and unfolding allowance. A failed prerequisite cancels its route.
Search drops a subgoal only when no live route still requires it.

The [focused spec](../../spec/discovery_spec.w) reduces a 31-node
conjunction tree to five distinct goals. Replay still checks all 16
leaves. Another test makes one route fail, skips its unused sibling and
finishes a second route using their shared goal. The queue runs on one
thread. Probes have unequal costs, recursive lemma search uses its own
depth limit and the solver accepts the first completed proof. There is
no guarantee of a shortest script or a least expensive proof.

### Polynomial and rational functions

[The generator](../../lib/invention.w) handles
univariate polynomials and homogeneous binary forms of degree at most seven
over ℚ and ℝ. It groups coefficients of the universal variables, splits
signed unknowns into differences of nonnegative ones, and solves a bounded
linear problem with exact rational simplex. Strict bounds share a positive
margin. Search tries smaller bases first. Nonlinear coefficient constraints
and nested applications of the unknown function can defeat it.

After a failed polynomial fit, univariate equality constraints can
suggest P/Q with degrees at most four and Q(0) = 1. Each equality must
be affine in f evaluated at one common input. Clearing Q gives linear
coefficient constraints on P and Q. The proof checks the original
formula with `field_simp`, including nonvanishing. In particular, the
control (x−1) f(x) = 1 must remain open.

### Detecting zeros and constructing squares

[Norm search](../../lib/norm_witness.w) looks for U² + d V².
A factor (x−a)² + d b² gives a pair of conjugate roots, or a repeated
real root when b = 0. Exact division tries integer centers from −4 to
4 and heights b from 0 to 4 through degree eight. Multiplication uses
the relation j² = −d to combine factors as U + jV. For an even quartic
the roots in x² can supply d. A second method completes squares over ℚ
and moves square factors out of a positive rational pivot. For example,
x² − 11x + 87/2 becomes (x−11/2)² + 53(1/2)². The proposed extension
is a way to generate rational coordinates. Replay needs only the
expanded polynomial identity and positivity of d.

For multivariate sums, [the Gram search](../../lib/semidefinite.w)
tests sign points on up to six axes. At a real zero, the basis vector v
must satisfy Gv = 0 for any positive semidefinite Gram matrix G.
Averaging over sign changes that preserve the input removes entries
between different parities. These constraints are exact. A complex
zero alone would not justify the nullspace step. For a prescribed
number of squares the solver also tries small integral values for at
most four free entries after elimination. A positive constant margin
must be restored when printing an equality certificate.

### Recursive lemmas

A common factor on both sides suggests an unscaled inequality. Satori
first tries to prove that inequality, inventing a completing square if
necessary. Only a proved statement becomes a local hypothesis. A missing
sign on the multiplier can still prevent the outer proof. The search also
tries chains of independently proved facts, such as two relations between
radicals. Lemma invention shares the tactic budget, checks for cycles
and stops at three levels. The runner requires a three-level proof.

### Counterexample-guided synthesis

For a univariate sign condition, each power of the input has a coefficient
that is affine in the unknowns. Evaluating a candidate at a violating
rational input gives a new linear constraint. Search checks that the row
excludes the current candidate and fits again. It retains point constraints
when raising the degree. It also tests the necessary leading sign in each
basis and can infer a zero derivative at a forced zero of a nonnegative
polynomial. For example, requiring f(0) = 1, f(3) = 0 and f ≥ 0 rules
out the interpolating line. The resulting witness is (1 − x/3)².

The search tests up to eight univariate signs and adds at most 16
counterexamples per synthesis. It uses the exact vertex for a convex
quadratic, then bounded rational search for other polynomials. Every
witness must pass a proof of its full specification even when sampling
finds no violation.

### A packing calculation with the answer removed

The first two declarations run before any packing imports. They give only
the degree d, the value f(1,0) = 2 and the equations

```text
f(sa,sb) = s^d f(a,b)
f(a+b,−b) − f(b,a) = f(a,b).
```

The basis order favors higher powers of a. The results are
2a⁵ + 5a⁴b + 5a³b² and 2a⁷ + 7a⁶b + 7a⁵b². The runner extracts the
actual witnesses from the output. After loading the packing library, it
proves equality with `packing.psi8` and `packing.psi24` for arbitrary real
arguments. This avoids a textual comparison or a handful of point tests.
It supplies no uniqueness certificate. The choice of coordinates,
degrees, normalization and transformation equation came from the known
proofs. [The complex S proof](../../prelude/packing_inversion.sat) is
library work. Discovery uses it to solve new goals.

### Recovering the weights

[The harder version](weights.sat) removes the supplied degrees and makes
both the numerator degree d and reciprocal scaling exponent w existential.
The inputs include the pole order m, a required extra zero after cancelling
the pole, and the transformation equation. Search fits g in
F(a,b) = a^(2m+1) g(a,b). The [packing notes](../../SPHERE_PACKING.md)
give the cleared denominator identity and the sign convention.

| Dimension | Supplied m | Recovered d | Recovered modular weight −w |
| --- | ---: | ---: | ---: |
| 8 | 1 | 5 | −2 |
| 24 | 2 | 7 | −10 |

Search tries up to two natural exponents in 0 through 24, with a shared
budget of 128 exponent choices. Each assignment introduces new coefficient
equations. A full-basis feasibility test rejects incompatible choices
before trying the next exponent. For example, f(1) = 1 and f(2) = 8 admit
the line 7x − 6. Adding f(t) = t^d and t^w f(t) = t⁹ instead yields
f(t) = t³ with (d,w) = (3,6). The emitted proof checks the identities for
every t. The procedure does not claim uniqueness or minimality.

### Discovering the orders as well

[Formal inputs](../../prelude/packing_orders.sat) define the series
without giving their leading coefficients. Search inspects indices
0 through 12 and stops at the first unknown coefficient. Symbolic
Cauchy products can instead use hypotheses and `fps.initial.mul`.
The witness proves the entire vanishing prefix, the coefficient at
the chosen index and its nonvanishing.

[Two combined statements](orders.sat) use the discovered order n in
the remaining constraints on a^(n+1) g(a,b). The extra zero is a
requirement. The two resulting values of n are 2 and 4 in the theta
coordinate r. The separate numerator calculations give 3 and 5 in r
and the Eisenstein numerators give 2 and 3 in q = r². The runner checks
all six synthesized forms against the reference polynomials during a
fresh audit. [Series and coordinate conventions](../../SPHERE_PACKING.md)

## Research archive experiment

The local December 13 review of the [December 12 OpenAI snapshot](https://github.com/openai/math/blob/0a7d702ba75db81ba09de7600adeefcd637588c1/CONTENTS.md)
lists 748 manuscripts across 379 families. Its inventory records 632 Satori
files in 375 families and 1,621 axiom declarations. All 375 have at least
one such declaration somewhere in the family. That statistic alone says
nothing about the dependencies of an individual proof. The remaining
four families are covered in notes.

[The sampler](sample.rb) screens 165 families in eight subject areas.
It takes the first eligible single-line declaration in sorted file order
per family per batch, excluding exact header repeats. Headers must be
short scalar comparisons, use only locally bound identifiers, and fit
the literal and exponent limits in the script. It discards the original
name, imports, helpers, named axioms and proof body. Local hypotheses
remain part of the theorem. [The runner](replay_sample.rb) starts fresh
for each target and each audit and checks that the input header survives.
The sample is strongly biased toward elementary algebra. It omits most
definitions and almost all of the difficult mathematics.

| Batch | Landed `03bde2ce4` | This pass | Use during development |
| --- | ---: | ---: | --- |
| First | 100/104 | 104/104 | Four misses informed the arithmetic and lemma search |
| Next distinct | 77/78 | 78/78 | Initially 77/78, then used the remaining miss to develop the multiplier rule |
| Third distinct | 51/54 | 52/54 | Held out until the implementation was fixed |
| Total | 228/236 | 234/236 | 104 families contributed at least one statement |

The third batch has unseen statements from familiar families. That makes
it a test of transfer within this narrow sample. There is no independent
paper-level success rate here. The two remaining goals are monotonicity of
natural powers of nonnegative reals and a strict inequality that requires
multiplying by a positive monomial. The restricted environment matters.

| Subject | Statements | Before | After |
| --- | ---: | ---: | ---: |
| Real and complex analysis | 30 | 29 | 30 |
| Convex and metric geometry | 19 | 19 | 19 |
| Combinatorics | 32 | 31 | 31 |
| Dynamics and ergodic theory | 27 | 26 | 27 |
| Probability and statistical mechanics | 25 | 24 | 25 |
| Partial differential equations | 29 | 28 | 29 |
| Differential geometry | 52 | 50 | 51 |
| Functional analysis | 22 | 21 | 22 |

Of the 234 successful scripts, 127 start with `ring`, 52 with `linarith`,
30 with `nlinarith`, 15 with `constructor`, six with `auto` and four with
a generated `have`. For example, the solver used a zero-sum constraint on
three variables to derive its product with the middle variable. Subtracting
a multiple of that equality leaves a square in a path-graph Rayleigh bound.

To regenerate locally, keep the extracted files outside the checkout.
The same JSON inputs can be replayed with a second build.

```sh
D=bits/tungsten-satori/benchmarks/discovery
A="$HOME/math/openai"
O=$(mktemp -d)
ruby "$D/sample.rb" "$A" "$O/1"
ruby "$D/sample.rb" "$A" "$O/2" "$O/1/sample.json"
ruby "$D/sample.rb" "$A" "$O/3" "$O/1/sample.json" "$O/2/sample.json"
for i in 1 2 3; do
  ruby "$D/replay_sample.rb" /tmp/satori "$O/$i/sample.json" > "$O/$i/results.jsonl" || exit 1
done
ruby -rjson -e 'p ARGF.each_line.map { |s| JSON.parse(s).fetch("result") }.tally' "$O"/*/results.jsonl
```

See [the research comparison](RESEARCH.md) for the gaps between these
experiments and independent mathematical discovery.
