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
printf 'import packing_series\nimport packing_fourier\n' > /tmp/packing-analysis.sat
SATORI_GC=1 /tmp/satori --audit --no-cache /tmp/packing-analysis.sat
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

## Series and Fourier analysis

[Formal series](prelude/formal_series.sat) use real coefficient sequences.
The coefficient of degree n in `fps.mul a b` sums over 0 through n.
`fps.prefix` proves that truncation preserves every coefficient below
the cutoff. If a and b vanish below p and q, the product vanishes below
p+q and its coefficient there is exactly `a p * b q`. The bound
`fps.growth_mul` takes exponents k and l to k+l+1, accounting for all
n+1 summands. This is the multiplication rule in `PackingSeries`, whose
stored exponent parameter is one larger.

[The numerator proofs](prelude/packing_series.sat) take the displayed
initial Eisenstein coefficients as hypotheses and leave every later
coefficient arbitrary. In q = r², the first nonzero terms of
(E₂E₄ − E₆)² and φΔ² are respectively 518400q² and −3657830400q³.
The latter computation checks cancellation of the constant, linear and
quadratic terms in the dimension-24 numerator.

[The modular polynomials](prelude/packing_modular.sat) use two independent
variables a and b. With c replaced by a+b they satisfy the discriminant
identity, the T substitution (a+b,−b) and the scaled interchange (ub,ua).
These are algebraic identities. Identifying the polynomials with
Eisenstein series, proving the Jacobi quartic identity and proving
translation of the complex theta series are separate obligations.

[The Fourier proofs](prelude/packing_fourier.sat) specialize
[shifted Poisson summation](prelude/analysis/poisson_jacobi_theta.sat)
at 1/2. Both the shifted lattice sum and its cosine series have proved
limits. For t > 0, inversion t ↦ 1/t multiplies the fourth powers by t²,
exchanging θ₀₁ and θ₁₀ and fixing the θ₀₀ label. The two ψ numerators
therefore transform with factors t¹⁰ and t¹⁴ and exchanged arguments.
See [Viazovska, §§2–4](https://arxiv.org/pdf/1603.04246) and
[Cohn et al., §§2–3](https://arxiv.org/pdf/1603.06518).

`gaussian.box_limit` proves convergence of a product of one-dimensional
Gaussian cosine integrals over a common expanding interval. The limit is
t^(−d/2) exp(−π‖ξ‖²/t), with factors 1/t⁴ and 1/t¹² for d = 8 and 24.
The proof uses [finite products of limits](prelude/limit_product.sat).
A multivariate integral formulation would also require justifying the
separation into one-dimensional integrals.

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
their complete coefficient lists, application of the bounds to every
generator operation and assembly of the interval cover are still Tungsten
computations. The
analytic conclusions do not import those computations as trusted facts.
Completing the proofs requires the following links.

1. Derive the coefficient formulas from convergent series, connect the
   full lists to the sign certificates, and prove the remaining complex
   modular identities, including nonvanishing of Δ and the E₂ correction.
2. Construct the Schwartz eigenfunctions, prove the contour deformations,
   continuation, special values and Fourier identities.
3. Establish Euclidean Poisson summation, periodic approximation and the
   lattice geometry giving the matching lower bounds.
4. Prove the equality and classification results for optimal periodic
   packings in dimension 24.

The [Lean formalization of both dimensions](https://github.com/math-inc/Sphere-Packing-Lean)
provides an independent reference for these remaining dependencies.
