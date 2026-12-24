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
H=bits/tungsten-satori/benchmarks/history
ruby "$H/run.rb" /tmp/satori > /tmp/history.tsv
diff -u "$H/results.tsv" /tmp/history.tsv
```

The [runner](run.rb) tries bare `auto` and then `prove` with the default
prelude. For any remaining open goal it repeats both attempts with
`import recurrence`, which also loads `arith` and `power`. Each attempt
gets one statement in a fresh process. A successful script must check
with `--audit --no-cache` under Satori's existing kernel and arithmetic,
ring and SAT checkers. The runner rejects admitted proofs and custom axiom
dependencies. It checks that failed attempts identify the intended
open goal. A goal earns credit only in the first successful column.

## Results

| Statements | Default auto | Further discovery | With recurrence, auto | With recurrence, further discovery | Open |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Classical geometry and arithmetic](01_classical.sat) | 14 | 0 | 1 | 0 | 3 |
| [Algebra and equations](02_algebra.sat) | 15 | 0 | 0 | 0 | 3 |
| [Early modern identities and sums](03_early_modern.sat) | 12 | 0 | 3 | 0 | 3 |
| [Linear algebra, inequalities and logic](04_nineteenth.sat) | 15 | 0 | 1 | 0 | 2 |
| [Analysis and algebraic certificates](05_analysis.sat) | 15 | 1 | 0 | 1 | 1 |
| [Fermat and theta-lift probes](06_bridges.sat) | 5 | 2 | 0 | 2 | 1 |
| **Total** | **76** | **3** | **5** | **3** | **13** |

The first five groups yielded 78/90 and the last group 9/10.
[Results by statement](results.tsv) list all 87 successes and 13 misses.
The release at `59472bc2d` solved 84 under the same protocol. The
three gains were the Frey cubic from its roots, the conditional
perfect-power identity and the scalar theta balance. No previously
solved goal became open.
Bare `auto` proved the four-square identity, the three-dimensional
Cauchy–Schwarz inequality, and the Motzkin and Robinson inequalities.
The recurrence library enabled the odd-number sum, the triangular sum,
the sums of squares and cubes and the finite geometric sum. Discovery
also synthesized a sum-of-squares certificate and a stereographic
coordinate. Unsolved examples range from the equation x² + 10x = 39
over ℕ and irrationality of √2 to Cantor's diagonal argument and FLT.
An open result records search failure under this protocol.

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
