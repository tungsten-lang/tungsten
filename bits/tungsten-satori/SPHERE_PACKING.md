# Sphere packing in dimensions 8 and 24

Satori checks **conditional upper bounds** and Tungsten generates exact
certificates for the sign calculations. No new axiom or kernel rule is used.
The two optimality theorems and the uniqueness theorem are still open in
Satori.

## Replay

Run from the repository root. The first command prints one result per sign
test. The second produces a standalone set of declarations that imports
the checked prelude.

```sh
bin/tungsten bits/tungsten-satori/examples/sphere_packing.w
bin/tungsten bits/tungsten-satori/examples/sphere_packing.w -- --emit > /tmp/packing.sat
bin/tungsten -o /tmp/satori --release --no-lto bits/tungsten-satori/bin/satori.w
/tmp/satori --audit --no-cache /tmp/packing.sat
```

There are 78 generated proofs. These check 31 polynomial enclosures, 22
compact intervals after exponential substitution, seven exponential endpoints,
nine tail sizes and nine distinct coefficient growth ratios. The standalone
checker also validates the nine unbounded intervals at the cutoff. The
compiled and interpreted generators should emit identical declarations.

## What is proved

[The finite argument](prelude/sphere_packing.sat) uses squared distances.
For a periodic configuration with `m` translates in a cell of volume `V`,
the direct sum over representatives is at most `m`. Its remaining terms
are nonpositive. The dual sum has mass `m²` at the origin and a nonnegative
tail. Given convergence and the Poisson identity, `packing.periodic`
derives `m ≤ V`. The statement of `packing.poisson_data` spells out the
distance, weight and limit hypotheses. `packing.bound` passes to arbitrary
density assuming periodic approximants. `packing.vanishing` checks the
zero-mass implication used in equality arguments.

[The analytic reductions](prelude/sphere_packing_exp.sat) use a positive
transform that includes the Laplace weight and normalization. They require
the representations of the radial functions, the kernel signs and the
special values as hypotheses. The primal sign uses the negative of the
paper's integrand A. The squared radius is called `s`.

* `packing.eight_reduction` gives the upper bound π⁴/384 for cutoff 2.
  It handles the zero of the primal function at the cutoff separately.
  See [Viazovska, §§2, 4–5](https://arxiv.org/pdf/1603.04246).
* `packing.leech_reduction` gives π¹²/479001600 for cutoff 4. It splits
  the dual sign proof at 0 and 2, uses the special value 1/156 at 2,
  and handles the residual integral and the continued correction for
  `0 < s < 2`. See [Cohn, Kumar, Miller, Radchenko and Viazovska,
  §4 and Appendix A](https://arxiv.org/pdf/1603.06518).

## Exact sign checks

[The Tungsten generator](lib/packing_bounds.w) uses integers that promote
to arbitrary precision. After modular inversion on the lower half of the
imaginary axis, take `t ≥ 1`, `u = πt` and `r = exp(-u)`, so `q = r²`.
Generate E₂, E₄ and E₆ by divisor sums. Write `a = θ₀₁⁴`, `c = θ₀₀⁴` and
`b = c-a = θ₁₀⁴`. Use Jacobi's identity and `256 Δ = (abc)²`.

| Checks | Quantity after clearing positive denominators |
| --- | --- |
| 8 direct | −A and B in §5, scaled by 2π²Δ |
| 8 inverted | −A and B at the reciprocal argument, with the extra positive power of t removed |
| 24 A.1 | −φΔ² and its transformed expression J |
| 24 A.2 | (π²φ − 432ψS)Δ² and 432ψIΔ² − J |
| 24 A.3 | r² · 1728² times the preceding transformed numerator after subtracting (725760u − 2419200)Δ²/r² |

Here `J = -u² F + 6u (l + 2m E₂) - 36m` with `F = φΔ²`,
`l = 48 E₆ E₄²` and `m = -49 E₄³ + 25 E₆²`. Multiplying the last
inequality by r² avoids division by a series with zero constant term.
The checks use interval Horner evaluation in place of the Sturm step in
[Appendix A](https://arxiv.org/pdf/1603.06518#page=14).

Each series stores the first 100 coefficients and an all-index bound
`|a_n| ≤ C (n+1)^(k-1)`. Adding series adds their constants and takes the
larger k. Multiplication multiplies the constants and adds the k values
by counting the n+1 terms of a convolution. The theta series start with
coefficients bounded by 2. For the Eisenstein series the divisor sum of
weight w is bounded by n^w. Every stripped coefficient below the claimed
order h must vanish exactly.

For n ≥ 100 the majorant's successive ratio is bounded by
`(102/101)^(k-1)/23 ≤ 1/2`. The factor `u²` costs at most two powers of
r because `u exp(-u) ≤ 1`. The generated bounds reserve one unit for the
entire discarded tail after scaling by `10^8 / r^h`.

On `3.14 ≤ u ≤ 6` recursively bisect until every polynomial enclosure
exceeds that unit. The generator bounds the exponential using a
degree-32 Taylor polynomial and a geometric remainder. Satori independently
checks the endpoints using its order-40 Taylor remainder theorem and
replays the polynomial with exact rational arithmetic. On `u ≥ 6`,
each negative term of positive degree is bounded at 6 by monotonicity
of `u^i exp(-ju)` for `0 ≤ i ≤ 2` and `j ≥ 1`. Positive terms of positive
degree may be discarded. The leading term must have no negative coefficient
of u or u². See `packing.far` for the two exponential estimates.

## What remains

Satori verifies the generated polynomial statements. The construction of
their coefficient lists from the modular forms, propagation of majorants
and assembly of the interval cover are still Tungsten computations. The
analytic conclusions do not import those computations as trusted facts.
Completing the proofs requires the following links.

1. Connect the formal series, modular transformations, sign certificates
   and analytic functions, including convergence and nonvanishing of Δ.
2. Construct the Schwartz eigenfunctions, prove the contour deformations,
   continuation, special values and Fourier identities.
3. Establish Euclidean Poisson summation, periodic approximation and the
   lattice geometry giving the matching lower bounds.
4. Prove the equality and classification results for optimal periodic
   packings in dimension 24.

The [Lean formalization of both dimensions](https://github.com/math-inc/Sphere-Packing-Lean)
provides an independent reference for these remaining dependencies.
