# Arithmetic geometry

Finite calculations motivated by [the December 12 openai/math release](https://github.com/openai/math/blob/0a7d702ba75db81ba09de7600adeefcd637588c1/history.md#december-12-2026).
From the Tungsten checkout, import the bit with

```tungsten
use tungsten-arithmetic-geometry/arithmetic_geometry

-> demo()
  wire = SharedIndex.new(16, [[0,0], [1,0]])
  rank = SharedIndex.cut_rank([wire], [[0,0]])
  << SharedIndex.rank_floor(rank, 0, 1, 16)     # 15
  << AbcTriple.new(1, 8).score(1, 4)           # 27/32
  << IntegerVandermonde.new([2,0,5]).normalized # -15
  << HoffmanWords.count(12)                     # 12
  << PadicExponential.in_disk?(2, 2)            # false

demo()
```

## Contracts

* A shared index lives on a nonempty list of planar integer points. Its
  numerical cost in bits is half the convex hull perimeter times log₂ of
  the dimension. A segment counts twice and a singleton has zero cost.
  A cut is specified by the sites on the left. The exact rank of the
  product multiplies the dimensions of all indices meeting both sides.
* `rank_floor(r,b,u,v)` takes **squared** relative error `u/v` in [0,1).
  The hypotheses and the derivation are below.
* `AbcTriple.new(a,b)` requires positive coprime summands. The radical
  multiplies distinct primes from the three disjoint prime supports.
  `score(p,q)` is the exact q-th power of c / rad(abc)^(1+p/q).
  Use the same p and q for all comparisons. `AbcTriple.maximizers(limit,p,q)`
  returns every tie with a ≤ b and c ≤ limit, in order of c then a.
  `AbcTriple.hits(limit)` lists all strict hits r < c up to swapping.
  Other triples lose to the unit triple, since c/r ≤ 1 and r ≥ 2.
  Equality c = r forces a = b = 1 by coprimality. For each c we bucket
  earlier integers by radical. The lesser summand radical s satisfies
  s² ≤ (c−1)/rad(c) and gcd(s,c) = 1. The complementary radical must
  be strictly larger than s and at most (c−1)/(s rad(c)). This visits
  each hit once with O(limit) sieve storage plus output. The example
  [envelope.w](examples/envelope.w) checks the entire envelope at a
  cutoff of one million. [reference.rb](examples/reference.rb) takes
  its stdout file as an optional argument to compare all 1,269 hits.
* `IntegerVandermonde` accepts nonempty lists of distinct signed integers.
  Its signed determinant divided by the product of j! for 1 ≤ j < size
  is an integer. Translate all nodes to nonnegative integers and use the
  columns binom(x,j). Their leading coefficients are 1/j! and the new
  determinant is integral. Consecutive nodes realize equality in absolute
  value. `collisions(m)` returns the minimum number of unordered pairs in
  common residue classes modulo m, over all lists of this size.
  `divisor_valuation(p)` sums that minimum over all powers of the prime.
* `HoffmanWords.count(w)` counts ordered words of weight w on letters 2
  and 3. The empty word has weight zero. Binary powering of the shift
  modulo X³−X−1 uses logarithmically many ring operations. Counts
  through weight w inclusive sum to `HoffmanWords.count(w+5) - 1`.
  `PadicExponential.in_disk?(p,x)`
  tests a rational input against vₚ(x) > 1/(p−1), including zero in the
  disk. These are combinatorial and domain checks only.

## A rank bound from the error lattice

Use the hypotheses of [Rank under a norm error and a divisible error](https://github.com/openai/math/blob/0a7d702ba75db81ba09de7600adeefcd637588c1/preprints/Arithmetic-tensor-geometry-December-11-2026/build/main.tex#L457-L494).
Write Y = Z + G + E where Y is a product of shared indices, 2ᵇ Z is
integral for b ≥ 0, every entry of G is even integral, and
‖E‖² ≤ (u/v) ‖Y‖² in Frobenius norm. Put r = rank(Y), R = rank(Z)
for one cut. Then

    R ≥ max(0, r − floor(4ᵇ (u/v) r)).

As in the paper, the nonzero entries of the flattened Y lie in disjoint
identity blocks of size r. One block has ‖E₀‖² ≤ (u/v) r by averaging.
There 2ᵇ E₀ is integral, so its support size is at most 4ᵇ ‖E₀‖².
The determinant of I − G₀ is odd, hence nonzero. Rank subadditivity gives
r ≤ rank(Z₀) + rank(E₀) ≤ R + support(E₀), as required.

At b = 0 the bound is sharp. For Y = I, set G = 0 and take E with
floor((u/v)r) diagonal ones and zeros elsewhere. Then Z = I − E. For larger b the support estimate
can become vacuous. It can be combined by taking the maximum with the
paper's singular-value bound. This is a hand derivation for this cut.
The Satori proof checks the integer inequality given the support,
rank and energy estimates.

## A second estimate when the lattice bound vanishes

`SharedIndex.robust_rank(r,b,q,a,d)` uses **unsquared** relative error
ε = a/d in [0,1) and G divisible by 2ᵠ for q ≥ 1. It combines the
lattice estimate with the following rational minor estimate.

On the same block write B = I−E₀ of rank s, A = (1−ε²)r. Let P project
orthogonally onto the complement of the kernel of B. Since B = BP, we get
‖I−B‖² = r−s + ‖P−B‖². Thus s ≥ A and ‖B‖ ≤ √s + √(s−A).
By Hadamard and AM–GM any s-minor is bounded by (1+u)ˢ, where
u = √(1−A/s) ≤ ε. Expand a nonzero one by rows in Z and G.
At most R rows from Z contribute, so it has magnitude at least
2^(qs−(q+b)R). This gives (q+b)R ≥ (q−1)s + s log₂(2/(1+u)).
The ratio log(2/(1+u))/(1−u²) decreases as the weighted average of
1/(2t(1+t)) on [u,1] with density 2t. Multiply by A and replace u
by ε to obtain (q+b)R ≥ (q−1)A + r log₂(2/(1+ε)).

For z = (1−ε)/(3+ε), twice the first two terms of the atanh series
bound log(2/(1+ε)) below by 2(z+z³/3). The same series at 1/3, bounding
the tail by a geometric series, gives log 2 ≤ 25/36. The code rounds
up the resulting lower bound with log₂ replaced by 24(3z+z³)/25.
For r = 100, b = q = 1 and ε = 3/4 this returns 10.

## Additional modules

* [periodic_cover](lib/periodic_cover.w) computes the minimal centered
  grid on one log period with closed windows. `locate(x,shift)` returns
  a cell and forward period count for the specified backward shift.
* [prime_band](lib/prime_band.w) minimizes nonnegative rational prime
  weights over a union of closed dilation intervals. Supply core, domain
  and scale X. Events at Xa/p and Xb/p for core [a,b] bound cells of
  constant score. Closedness and nonnegative weights guarantee that no
  endpoint scores below an adjacent interior cell. Missing primes have
  weight zero. `excess` accepts masses and encloses the logarithmic
  factors and threshold with `CertifiedTranscendentals`. Overlap may
  give `unknown`. For odd prime conductor l, `cyclotomic_excess` takes
  the inverse Frobenius convention ph ≡ 1 mod l and degree l−1.
* [finite_relations](lib/finite_relations.w) propagates minimum defect
  on a supplied inclusion DAG, tests alternating color balance via
  potentials on labelled bipartite graphs and computes the cumulative
  binary digit count. `LogGrid.incidence_obstruction()` additionally
  detects coincident factors and forced missing edges via componentwise
  comparison of all potential vectors. Indices count rows first, then
  columns. `obstruction()` checks only the cycle equations.
  The cumulative digit count bounds edge sets when all cycles are
  balanced and each color is a matching. A cut at any nonconstant
  potential level splits a graph into a ≤ b vertices and loses at most
  a edges. Satori checks the digit-count induction for this split.

## Finite certificates

Import each file separately, for example
`use tungsten-arithmetic-geometry/bernstein`.

* [BernsteinPolynomial](lib/bernstein.w) takes rational power coefficients,
  constant first. `lower_bound(a,b,target,depth)` on [a,b] returns a
  status, leaf count and optional counterexample coordinate. The status
  is `proved` if every Bernstein coefficient on every leaf reaches
  the target, `below` for a point strictly below it and `unknown` for
  an inconclusive depth limit. [Mahler](examples/mahler.w) constructs
  the actual T₄ and T₅ deficits and brackets each minimum to within 10⁻⁹.
* [FiniteConditioning](lib/finite_conditioning.w) accepts nonnegative
  rational atom weights with positive sum. `given(mask)` keeps atom
  indices and rejects zero mass. `project`, `tower?` and `covariance_parts`
  use partition labels on the same atoms. Refinement is required only
  on the positive support.
* [AdjacentLevels](lib/adjacent_levels.w) bounds the number of inclusions
  between two consecutive levels using a table of matching splits.
  `verified?()` replays every split. [ShiftedIncidence](lib/shifted_incidence.w)
  computes the exact maximum with level and dimension free, enumerating
  partition ideals on the smaller side. Use it only for small sides.
  For 4 × 4 the exact maximum is 8 while the table allows 9.
* [PrimeBand](lib/prime_band.w) also handles the splitting field of T³−2.
  `s3_masses(order)` uses the weight of one specified automorphism.
  In orders 1, 2 and 3 the respective weights are 1, 1/3 and 1/2
  for an unramified prime of the matching class. `s3_excess` requires
  a completely split comparison prime. This checks a finite scale.
* [DyadicLoss](lib/dyadic_loss.w) uses I = Z + G + C/d with d = 2ᵇ,
  C integral and G divisible by 2ᑫ. For M = ‖C‖²_F < d², the bound
  q(r−rank Z) ≤ bM improves the support bound when q > b.
  `rank_floor(r,M)` takes integer energy. `squared_error()` returns
  the least **absolute** squared error losing one rank with dimension
  free. For b > 0 this is min(1,ceil(q/b)/d²), and for b = 0 it is 1.
  `witness()` gives sparse C and G and a nonzero kernel vector.
* [LinearPencil](lib/linear_pencil.w) takes the coefficient matrices of
  a homogeneous linear pencil over ℚ. `generic_rank()` gives a rank,
  a specialization with a minor witness and the number of evaluations.
  The upper bound for a deficient pencil needs the complete simplex
  scan. Transferring generic rank to logarithms requires separate
  independence hypotheses. In the same file `CubicRegulator.certificate(p,digits)`
  returns lifted roots, scaled logarithms (p−1)logₚ(u)/p and a determinant
  modulo p^digits for the real cubic subfield of ℚ(ζ₇) at an odd split
  prime. The default precision is one digit, giving Fermat quotients.
  A nonzero residue proves rank two. At 5419 the first digit vanishes
  and a second digit suffices.

The [Satori checks](../tungsten-satori/examples/finite_certificates.sat)
cover 17 lemmas, including the split induction and a sharp tangent
remainder for every positive even power. They do not formalize the
compression of set families, the determinant valuation estimate or
the reduction of p-adic logarithms to modular powers.

## Replay

Run from the Tungsten root.

```sh
for spec in bits/tungsten-arithmetic-geometry/spec/*_spec.w
do
  bin/tungsten run --interpret "$spec" || exit 1
done
bin/tungsten run --interpret bits/tungsten-arithmetic-geometry/examples/mahler.w
bits/tungsten-satori/bin/satori check bits/tungsten-satori/examples/finite_certificates.sat
bits/tungsten-satori/bin/satori check bits/tungsten-satori/examples/release_algebra.sat
bits/tungsten-satori/bin/satori check -j 1 --no-cache bits/tungsten-satori/examples/arithmetic_geometry_check.sat
```

Run [the 126 × 126 table](examples/levels.w) with the native compiler.
The smaller regression cases run in the interpreter.

The companion [Satori module](../tungsten-satori/examples/arithmetic_geometry.sat)
is imported by the [check file](../tungsten-satori/examples/arithmetic_geometry_check.sat).
It covers scalar inequalities, integer residue counts, comparison of
radicals, accumulation of given prime valuations, and the p-adic threshold.
The checks display their dependencies with `#axioms`. The module introduces
no axioms. Some proofs use Satori's arithmetic and ring checkers.

[Release algebra](../tungsten-satori/examples/release_algebra.sat)
also checks orbit reconstruction, shift reduction, the extension cost
identity, the defect descent and the scalar part of the minor bound.
These are local checks with explicit assumptions. They do not establish
logarithm independence, RH or correctness of the input geometric data.
