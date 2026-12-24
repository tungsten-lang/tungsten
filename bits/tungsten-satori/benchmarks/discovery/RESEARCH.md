# How much of a discovery can Satori find?

For an independent rediscovery, require a statement, background definitions
and results available before the discovery. Withhold the proof, the decisive
intermediate objects, and any equivalent of the conclusion. Require an
audited proof of the original target, with an explicit dependency list.
A successful subproblem may still be useful when the full theorem is out
of reach.

**No full rediscovery was demonstrated** in the ten-paper review below or
in the local OpenAI collection. The ten papers form a deliberately varied
reading sample, weighted toward packing. The table compares their stated
results with the available search procedures. The assessment is qualitative. I did not run the ten papers or the full
collection of 748 manuscripts as historically isolated formal goals.
The [measured archive experiment](README.md) instead used 236 short local
lemmas stripped of their proofs. The OpenAI repository also distinguishes
manuscripts at different verification stages. [Repository overview](https://github.com/openai/math)

## Ten recent examples

The middle column proposes tractable experiments. Only the separately
reported benchmark was run.

| Result, by first posting | A plausible subproblem | What the current search would need to invent |
| --- | --- | --- |
| [Aperiodic monotile, 2023](https://arxiv.org/abs/2303.10798) | Check a proposed local configuration against finite adjacency rules | A tile and a hierarchy proving that every legal tiling lacks periods |
| [Exponential improvement for diagonal Ramsey numbers, 2023](https://arxiv.org/abs/2303.09521) | Solve scalar inequalities for a given iterative argument | The combinatorial procedure and a progress measure controlling its worst case |
| [Marton's conjecture in characteristic two, 2023](https://arxiv.org/abs/2311.05762) | Search for linear combinations of a supplied list of entropy inequalities | The right auxiliary random variables and an argument turning structure into a covering |
| [Stability of E₈ and Leech packings, 2023](https://arxiv.org/abs/2303.07908) | Bound a polynomial remainder on a specified interval | The global argument converting a small density deficit into geometric closeness |
| [High-dimensional packing lower bound, 2023](https://arxiv.org/abs/2312.10026) | Optimize parameters in a given finite inequality | A construction and probabilistic estimates giving the logarithmic improvement as dimension grows |
| [Large values of Dirichlet polynomials, 2024](https://arxiv.org/abs/2405.20552) | Check exponent comparisons among proposed analytic estimates | A new estimate for the frequency of large values, before any exponent arithmetic |
| [Geometric Langlands I, 2024](https://arxiv.org/abs/2405.03599) | Compose already formalized implications between formulations | The functor, its categorical setting and proofs of its structural properties |
| [Kakeya in three dimensions, 2025](https://arxiv.org/abs/2502.17655) | Propagate a given bound between adjacent scales | A multiscale argument controlling concentrations of tubes and the volume of their union |
| [Model-based packing search, 2025](https://arxiv.org/abs/2512.04829) | Reconstruct and check a small rational positive semidefinite certificate | A search over three-point formulations, large high-precision solves and rigorous error control |
| [New packings in dimensions 38–43, 2026](https://arxiv.org/abs/2607.20359) | Check determinant and distance conditions for a proposed configuration | A search over lattice sections and translates, and a proof covering all relevant distances |

The most promising near-term targets are finite certificates with a clear
objective. They admit cheap rejection of bad candidates followed by exact
verification of the few survivors. The least informative target is a theorem
whose decisive assertion is supplied as an axiom. Counting the final
implication would measure how easily the solver can use that assertion.

## Could this find the 8- and 24-dimensional proofs?

**It recovers both numerator polynomials** from the specified
transformation laws. Satori also checks all three theta fourth-power
inversions on the upper half-plane. Those are ingredients of the auxiliary
functions in [Viazovska's dimension-eight proof](https://arxiv.org/abs/1603.04246)
and [the dimension-24 proof](https://arxiv.org/abs/1603.06518).
The [packing ledger](../../SPHERE_PACKING.md) distinguishes checked results
from the analytic and geometric hypotheses still needed.

The original question asks for an optimal density. It does not supply
theta coordinates, weights, functional equations, a contour or a sign
argument. Search still needs a way to get from the density objective to
these constraints. The [weight experiment](weights.sat) now derives the
degrees and weights when given pole orders and a required extra zero at
the cusp. The [joint series problems](orders.sat) go further by recovering
orders from coefficients of the supplied denominator series. They still
specify the extra zero. Inferring that requirement and choosing the
denominator from the density objective remain open.

There is also a mathematical limitation to the current Gaussian examples.
The relevant shell radii are √(2n), beginning at n = 1 in dimension 8 and
n = 2 in dimension 24. [The Fourier interpolation theorem](https://arxiv.org/abs/1902.05438)
uses infinitely many such radii. For a finite sum of distinct real
decaying Gaussians, divide by the slowest remaining exponential. The
quotient tends to its nonzero coefficient, so the sum eventually has
a fixed sign. A polynomial times a Gaussian also has only finitely many
positive roots unless it vanishes identically. Fitting any finite list of
shells cannot certify the required infinite sequence of zeros.

## Other dimensions, FLT and RH

**Other dimensions.** There is no general reason to expect a sharp bound
from the same two-point method. Dual bounds exhibit a gap to the best
packings known in the study for dimensions 3–13 except 8, and non-sharpness
is proved in dimension 6. [Discrete dual bounds](https://arxiv.org/abs/2206.09876),
[dimension-six theorem](https://arxiv.org/abs/2211.09044)
Improving a certified upper bound with three-point constraints and finding
a denser explicit configuration are separate, testable objectives. Either
can succeed without settling optimality.

**Fermat's Last Theorem.** [Satori's descent module](../../prelude/fermat_descent.sat)
covers exponent four and reduces the general problem to three and primes
at least five. That reduction retains the remaining cases as hypotheses.
Discovering the route through an elliptic curve, level lowering and
modularity lifting is outside the implemented polynomial and lemma
search. [Wiles](https://annals.math.princeton.edu/1995/141-3/p01) and
[Taylor–Wiles](https://annals.math.princeton.edu/1995/141-3/p02).

**Riemann hypothesis.** The target concerns all nontrivial zeros.
[Clay's statement](https://www.claymath.org/millennium/riemann-hypothesis/)
The [December 11 OpenAI manuscript](https://github.com/openai/math/blob/main/preprints/The-extended-Riemann-hypothesis-for-Dedekind-zeta-functions-December-11-2026/README.md)
states a result for Dedekind zeta functions that includes the rational
field. This review does not adjudicate that claim. The local Satori
development in `~/math/satori-rh/openai/README.md` explicitly retains
three hypotheses for prime excess and compatible upper and lower bounds.
Deriving a contradiction from those assumptions is useful. Independent
discovery would have to construct the objects and prove the assumptions,
including their quantifier order. Finite zero checks cannot do that.
