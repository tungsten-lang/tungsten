# Historical statements and discovery probes

This is a hand-selected survey of 100 formal problems. It favors
algebraic identities, coordinate forms of geometric results, inequalities
and small cases of larger theorems. For instance, Cayley–Hamilton uses a
two-by-two matrix, the Wilson example fixes the prime to five, and the
Cassini example asks for the algebra in one induction step. Several
entries ask for a witness. The last ten probe parts of two famous proofs
and include the full Fermat statement.

The historical names indicate the motivating mathematics. The groups
are thematic and roughly chronological. For comparison, the community's
[100 theorems](https://mathlib.org/100.html) and
[1000 theorems](https://mathlib.org/1000.html) inventories track full
formalizations in Lean. This selection is independent of those inventories.
These are development cases. The success fraction describes only these
specific statements, some of which guided improvements to the solver.

## Reproduce

From the repository root, run

```sh
bin/tungsten -o /tmp/satori --release --no-lto bits/tungsten-satori/bin/satori.w
bin/tungsten -o /tmp/satori-discover --release --no-lto bits/tungsten-satori/bin/satori-discover.w
H=bits/tungsten-satori/benchmarks/history
ruby "$H/run.rb" /tmp/satori > /tmp/history.tsv
diff -u "$H/results.tsv" /tmp/history.tsv
ruby "$H/run.rb" --with-descent /tmp/satori > /tmp/history-descent.tsv
```

The [runner](run.rb) tries bare `auto` and then `prove` with the default
prelude. For any remaining open goal it repeats both attempts with
`import recurrence`, which also loads `arith` and `power`. Each attempt
gets one statement in a fresh process. A successful script must check
with `--audit --no-cache` under Satori's existing kernel and arithmetic,
ring and SAT checkers. The runner rejects admitted proofs and custom axiom
dependencies. It checks that failed attempts identify the intended
open goal. A goal earns credit only in the first successful column.
The optional `--with-descent` run retries the remaining statements with
`import pythagorean`, which includes `fermat_descent`.

## Results

| Statements | Default auto | Further discovery | With recurrence, auto | With recurrence, further discovery | Open |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Classical geometry and arithmetic](01_classical.sat) | 16 | 0 | 2 | 0 | 0 |
| [Algebra and equations](02_algebra.sat) | 18 | 0 | 0 | 0 | 0 |
| [Early modern identities and sums](03_early_modern.sat) | 12 | 0 | 4 | 0 | 2 |
| [Linear algebra, inequalities and logic](04_nineteenth.sat) | 16 | 1 | 1 | 0 | 0 |
| [Analysis and algebraic certificates](05_analysis.sat) | 16 | 1 | 0 | 1 | 0 |
| [Fermat and theta-lift probes](06_bridges.sat) | 5 | 2 | 0 | 2 | 1 |
| **Total** | **83** | **4** | **7** | **3** | **3** |

The [standard results](results.tsv) rose from 87 to **97/100** on the
same statements and import schedule. Every previous success remained
in its original column. Bare `auto` added intersecting chords, Euclid's
common divisor argument, a negative discriminant, x² + 10x = 39, the
Pascal step, Cantor's diagonal and Jensen's square inequality. Discovery
proposed the injection x ↦ x+1. With `arith`, the solver used a registered
Bernoulli inequality and specialized a [descent lemma](../../prelude/square_descent.sat)
at consecutive squares bracketing 2.

**With descent the score is 99/100.** Two additional statements use
handwritten library proofs. The [right-triangle proof](../../prelude/pythagorean.sat)
reduces a common prime factor or parametrizes a primitive triangle twice
to decrease the hypotenuse. The [fourth-power proof](../../prelude/fermat_descent.sat)
rules out positive inputs. Search converts this exclusion into a proof
that one input is zero. These two successes measure application of a
known result. General FLT remains open in both runs.

## What information did the solver get?

**Theta lifts.** Alpöge describes the analogy with multiplicity in
Stepanov's argument and credits Claude with proposing a chain of length
about √X. [Announcement, p. 1](https://alpo.ge/remark.pdf)
The exposition separates one-time costs of order X/m from accumulated
costs of order m, with further terms depending on auxiliary parameters.
[Exposition, §§I.7–8](https://math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/zeta-paper_v2.pdf#page=21)
The published Lean proof has undergone separate kernel replays.
[Sutherland's verification report](https://math.mit.edu/~drew/grh/)

Here X = t² is supplied. The `theta_balance` goal asks for
2t ≤ m + t²/m for m > 0. Discovery clears the positive denominator,
then proves the resulting polynomial inequality. In a separate
rational monomial model, `theta_scale` asks for d and f with f(t) = tᵈ
and tᵈ f(t) = t². Search returns d = 1 and f(t) = t. Those inputs already
encode the two competing costs. They leave out the construction of the
theta lifts, compatible integral structures, nonvanishing and the
analytic estimates. Neither probe establishes RH.

**Frey curves.** Starting with roots 0, A, −B and the normalization
f(0,0,1) = 1, discovery constructs x(x−A)(x+B). The
[discovery runner](../discovery/run.rb) independently checks the
resulting polynomial against that product. The constraints allow other
solutions. Four separate identities supply the formulas for the
discriminant, c₄, c₆ and their relation for the unscaled equation
y² = x(x−A)(x+B). The fifth uses aⁿ + bⁿ = cⁿ to derive
Δ = 16((abc)ⁿ)² for A = aⁿ and B = bⁿ.

The choice of a curve and its roots is the mathematical input here.
The existing [Frey prelude](../../prelude/frey_elliptic.sat) treats a
normalized model under explicit hypotheses. Going from a bare Fermat
counterexample to an elliptic curve, proving the requisite arithmetic of
its Galois representation, and exploiting modularity and level lowering
remain outside these discoveries. [Ribet's account](https://math.berkeley.edu/~ribet/Articles/acta.pdf)
and [Wiles's theorem](https://annals.math.princeton.edu/1995/141-3/p01)
describe the wider argument.
