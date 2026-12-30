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

## Arithmetic tensor geometry

```tungsten
use tungsten-arithmetic-geometry/arithmetic_tensor_geometry
use tungsten-arithmetic-geometry/dyadic_approximation

-> demo()
  x = AdelicSpectrum.matrix([[2,4,0],[6,18,0]])
  << x.mass(3, 2)       # 10/9
  << x.ratio(2)         # 36/5
  << x.bound_squared(2) # 36100

  sites = [[0,0],[3,0],[0,4]]
  t = AdelicSpectrum.diagonal([2,-6,0,12], sites)
  << t.width            # 6
  << t.ratio(1)         # 108/25

  wire = SharedIndex.new(2 ** 20, sites)
  a = DyadicApproximation.new([wire], 1, 31, [[12, 2 ** 32 + 1]])
  << a.squared_error    # 1/4194304
  << a.lower_bits.to_f  # about 99.808, conditional on the planar theorem

demo()
```

### Local losses at finite scale

[AdelicSpectrum](lib/arithmetic_tensor_geometry.w) implements the
[integer matrix comparison](https://github.com/openai/math/blob/main/preprints/Simultaneous-adelic-comparison-and-arithmetic-tensor-geometry-December-14-2026/build/main.tex#L83-L112)
and the direct-sum rule for weighted diagonals at positive width W.
For a matrix it replays the Smith certificate, uses the nonzero invariant
factors d and sets W = 1. For a diagonal it uses the absolute nonzero
weights and the half-perimeter of the hull. The zero tensor is excluded.
The general constructor accepts positive labels and a squared norm E
subject to the volume check below.

* For q labels, `rank_mod(p)` counts the units. At **positive integer**
  s = λ/W, `mass(p,s)` sums p^(−s vₚ(d)) over the labels. As s increases,
  each nonunit contributes less, even when rank modulo p is zero.
* `ratio(s)` is R = ∏ₚ q/mass(p,s), over all prime divisors.
  `partial_ratio(primes,s)` accepts distinct primes and skips factoring.
  Both are exact rationals. Prime bases must fit unsigned 64 bits.
  Full support uses trial division, suitable for small or smooth inputs.
* `cost_bits()` and `loss_bits(s)` are floating-point displays of
  W log₂ q and W log₂ R. All inequalities can be tested without logs.
  Compare R² to `bound_squared(s)` = (E/q)^s, where E is the sum of
  squares of the **original** entries. The constructor checks
  (∏ d)² q^q ≤ E^q in integers.
* `ArithmeticTensor.new(shape, sites, entries)` takes one integer planar
  point per axis and a flat row-major integer array. `flatten(left)`
  puts every axis at a listed site on the row side, preserving axis
  order within each side. `cut(left)` computes the matrix spectrum of
  that grouping at unit separation. Different cuts are separate tests.
  They do not give a general multi-site functional.

### A product with two errors

[DyadicApproximation](lib/dyadic_approximation.w) implements the
[planar two-error estimate](https://github.com/openai/math/blob/main/preprints/Arithmetic-tensor-geometry-December-11-2026/build/main.tex#L234-L266).
Give a nonempty list of shared indices Y, denominator depth b ≥ 0,
divisibility depth q ≥ 1 and sparse differences
`[zero_based_flat_index, 2^b (Y-Z)_entry]`. Omitted differences are zero.
Each index has one leg per distinct site in its support. Repeated indices
are independent. Only the multiset of differences affects the norm.

Center each difference modulo 2^(b+q) to minimize ‖L‖² in Y = Z + G + L
with G divisible by 2^q. `squared_error` is the exact minimum divided by
‖Y‖². `rank_floor(left)` applies the earlier cut bound. Neither operation
allocates the full tensor. The geometry uses integer square roots rounded
out on a 2⁻³² grid and logarithm intervals from `CertifiedTranscendentals`.
`target_bits` encloses w(Y). `charge_upper` bounds
c = log₂(1 + 3‖L‖/‖Y‖) + b/(b+q). If that upper bound is below 1,
`lower_bits` is a rational lower bound on the geometric supremum for Z
**assuming the paper's spectral inequality**. Otherwise it is `nil`.

The [Satori prelude](../tungsten-satori/prelude/arithmetic_tensor_geometry.sat)
proves the comparison for any finite set of distinct primes and any
positive real scale. It derives the energy estimate for diagonals and
uses the integer volume check for matrices. It also proves the optimality
of centered residues and propagates the planar inequality through
one-sided enclosures. [The spec](../tungsten-satori/spec/arithmetic_tensor_geometry_spec.sat)
independently derives 36/5 from the two factors and primes above. The
proofs do not verify the Tungsten runtime, Smith reduction, hull algorithm,
analytic enclosures or existence of general spectral functionals.

### Spectral existence in Satori

[Price systems](../tungsten-satori/prelude/spectral_prices.sat) treat
nonzero placed tensors as coordinates. Give the comparison, product,
block-sum and calibration relations explicitly. Use both comparisons for
trivial-factor insertion. A sum on a support of positive width W adds
values exp(H/s), with s = W/ln 2. Mark nonzero singletons at zero.

* [Compactness](../tungsten-satori/prelude/spectral_compactness.sat)
  uses one ultrafilter for all coordinates. Under unit and rank bounds,
  `spectral.existence` equates exact existence with approximate feasibility
  of every finite list of tests at every positive tolerance.
  `spectral.glue` allows independent solutions on finite placements.
* [Extension](../tungsten-satori/prelude/spectral_extension.sat) proves
  that additional prices extend exactly when every strict comparison at
  all existing points between one product and a sum of products holds
  weakly at the proposed prices. Both sides use positive integer copy counts.
* [Comparison](../tungsten-satori/prelude/spectral_comparison.sat) turns
  those expressions into operations at one support. Extension of a
  positive monotone partial evaluation closed under those operations
  follows from direct comparison or comparison of powers with fixed
  overhead. Both comparison theorems are explicit hypotheses.

The [two-rank model](../tungsten-satori/spec/spectral_existence_spec.sat)
checks extension from the diagonal and a pair of individually attainable
prices that cannot coexist. The remaining geometric task is to construct
the finite Euclidean placements and verify their tensor comparisons and
prescribed widths. The two-error bound remains a separate hypothesis.

### Segment insertion

[`spectral.segment_insertion`](../tungsten-satori/prelude/segment_insertion.sat)
extends a spectral point under explicit assumptions about how the tensor
operations and modular comparisons are represented. It preserves every
old evaluation and assigns ρd and (1−ρ)d to the two new wires, including
the endpoints. Here d is the old wire price and 0 ≤ ρ ≤ 1.

* [Balanced separation](../tungsten-satori/prelude/segment_bundles.sat)
  multiplies both sides by complementary wire powers. The target then
  contracts exactly. [Assembly](../tungsten-satori/prelude/segment_assembly.sat)
  derives prices using only the unit, product and block sum laws.
* [Rounding](../tungsten-satori/prelude/segment_rounding.sat) assigns
  ⌈ρu+(1−ρ)v⌉ old wires to a term with u and v new wires. Each term
  costs at most a factor exp(d/s) extra. The available wires cover
  the smaller total index bundle in every word at every power.
* [Pairing](../tungsten-satori/prelude/segment_pairing.sat) and
  [restriction](../tungsten-satori/prelude/segment_restriction.sat)
  factor the pulled-back matrix through separate endpoint maps.
  They control height, divisibility and absolute error while preserving
  the copy budget.

The [insertion checks](../tungsten-satori/spec/segment_insertion_spec.sat)
exercise both routing directions and a one-slot restriction at all powers.

### Concrete dyadic tensors

[`db.presentation d s`](../tungsten-satori/prelude/dyadic/presentation.sat)
proves all five fields of `seg.Presentation` for a, b and d additional
old sites, with p added last. It needs no spectral hypotheses.
`db.transfer` gives the old modular comparison for every ρ in [0,1].

* [Arrays and blocks](../tungsten-satori/prelude/dyadic/blocks.sat)
  use integer entries with a common power-of-two denominator. At a fixed
  d, use `db.single [T]` for an old array and `db.general T` for an
  unrestricted enlarged one. A constant `db.Tensor.mk (fun _ => A)`
  supplies an array A. Empty external lists and zero factors denote the
  unit. Lifting keeps the old sum inside one block, concealing its tag
  from p. A full-support sum copies the tag to p as well.
* [The modular orders](../tungsten-satori/prelude/dyadic/order.sat) test
  coordinate sums of separate local maps at all sufficiently large powers,
  with height, copy and both error bounds. [Exposure](../tungsten-satori/prelude/dyadic/frames.sat)
  constructs a frame agreeing with these sums for **every** p map.
  [Composition](../tungsten-satori/prelude/dyadic/composition.sat)
  evaluates the two new endpoint maps and bounds their heights. All
  other local maps are unchanged.
* [Unit extraction](../tungsten-satori/prelude/dyadic/units.sat) proves
  the old wire has nonnegative price. Thus `db.insertion` needs a positive
  scale, an old point, enlarged rank bounds and strict spectral comparison.
  Both structural hypotheses are proved below. The model uses specified block and
  product coordinates. Equivalence to a separate unstructured tensor
  implementation is outside these proofs.

[Regression checks](../tungsten-satori/spec/dyadic_presentation_spec.sat)
include a signed three-site array, off-block zeros, and an explicit
restriction of ap ⊗ bp to the unit at all powers followed by transfer.

### Rank bounds for dyadic tensors

[`db.ranked_old` and `db.ranked`](../tungsten-satori/prelude/dyadic/ranked.sat)
prove `spectral.ranked` for the original and enlarged systems at any
fixed finite arity. Neither proof needs a spectral point. Both use one
copy at every positive power.

* [Lower bound](../tungsten-satori/prelude/dyadic/lower.sat)
  selects a nonzero coordinate in one word. A [size estimate](../tungsten-satori/prelude/dyadic/size.sat)
  bounds its magnitude and reciprocal by 2^(bn), with b independent of
  the power n. Rounding its reciprocal at (b+c)n bits gives the unit
  within 2^(−cn). This works for odd numerators and negative entries.
* [Upper bound](../tungsten-satori/prelude/dyadic/upper.sat)
  uses a diagonal of fixed size R. Each supported row of old outputs
  selects exactly one of the Rⁿ slots. A single local map stores the
  [rounded residue](../tungsten-satori/prelude/dyadic/precision.sat)
  of the target coefficient. On the enlarged support this is the map
  at p, with an independent coefficient for every output there.
  The bound is deliberately loose and makes no claim of minimal rank.

`db.segment_insertion` now takes just strict spectral comparison as
its structural hypothesis, together with a positive scale, an old point
and ρ in [0,1]. For either system, existence is equivalent to approximate
feasibility of every finite list of tests. The old spectral point proof
below determines exactly which scales satisfy these tests.
[Regression checks](../tungsten-satori/spec/dyadic_ranked_spec.sat)
cover signed powers, a vanishing first p slice and a mixed direct sum.

### Strict comparison for dyadic tensors

[Strict duality](../tungsten-satori/prelude/strassen_comparison.sat)
and its [dyadic specialization](../tungsten-satori/prelude/dyadic/comparison.sat)
give a scale-independent test for strict spectral domination on either
support. At any positive s, every point prices X strictly below Y exactly
when some T satisfies

```
(T ⊗ X) ⊕ 1 ≤ T ⊗ Y
```

in the **least semiring preorder containing the restriction relation**.
[The definition](../tungsten-satori/prelude/strassen_closure.sat)
quantifies over all such preorders. The proof constructs a separating
point from a total preorder and rational cuts when the inequality fails.
[Absorbing a common summand](../tungsten-satori/prelude/strassen_catalyst.sat)
gives a single T and hence one finite copy bound for all powers.

`db.comparison_iff` reduces `seg.comparison` to realization
of this inequality as a dyadic restriction X ≤ Y. The raw order
`db.newBelow` is unchanged. [Projection](../tungsten-satori/prelude/dyadic/projection.sat)
and [reindexing](../tungsten-satori/prelude/dyadic/reindex.sat) use
height-zero maps. They give reflexivity, summand projection and commutation
of sums. The [block identities](../tungsten-satori/prelude/dyadic/laws.sat)
also prove both associativity laws, left multiplication by the unit,
and distribution of (X ⊕ Y) ⊗ Z.

[`db.close_powers`](../tungsten-satori/prelude/dyadic/reblocking.sat)
proves the asymptotic copy budget from a finite change of block length.
[Regression checks](../tungsten-satori/spec/dyadic_comparison_spec.sat)
include a positive-integer model, a strict dyadic pair, a nonzero
remainder, and an unrestricted extra factor.

### Tensor product commutativity

[`db.comm_new` and `db.comm_old`](../tungsten-satori/prelude/dyadic/commutativity.sat)
prove mutual restriction between X ⊗ Y and Y ⊗ X at every finite arity.
The individual directions `db.times_new` and `db.times_old` use the
original dyadic orders. At every power the maps have height zero, use
one copy and reproduce the entries exactly.

* [Block labels](../tungsten-satori/prelude/dyadic/block_swap.sat) change
  from |Y|i + j to |X|j + i in every word digit. The inverse keeps
  different labels distinct even for repeated blocks.
* [Adjacent swaps](../tungsten-satori/prelude/dyadic/routing.sat)
  exchange the mixed-radix coordinates of two factors while preserving
  the trailing digits, signed numerator and denominator shift.
  [Slice routing](../tungsten-satori/prelude/dyadic/slice_swap.sat)
  handles the unrestricted p axis separately from the two wire bundles.
* [Local selectors](../tungsten-satori/prelude/dyadic/swap_maps.sat)
  read only their own output labels and indices. [The old support](../tungsten-satori/prelude/dyadic/closed_swap.sat)
  uses the single p coordinate of a grouped product.

[Regression checks](../tungsten-satori/spec/dyadic_commutativity_spec.sat)
cover unequal dimensions, a signed coefficient on a third axis,
repeated summands, empty external lists and grouped old products.

### Transitivity of dyadic restrictions

[`db.trans_new`](../tungsten-satori/prelude/dyadic/open_trans.sat) and
[`db.trans_old`](../tungsten-satori/prelude/dyadic/old_trans.sat) prove
X ≤ Z from X ≤ Y and Y ≤ Z in the original orders at every finite arity.
Neither proof assumes a spectral point or a compatibility law.

* [Local substitution](../tungsten-satori/prelude/dyadic/substitution.sat)
  composes each site's matrices independently. The
  [middle tensor](../tungsten-satori/prelude/dyadic/middle.sat) is
  recovered by summing over one canonical code per local label.
  [Copy blocks](../tungsten-satori/prelude/dyadic/copy_blocks.sat) turn
  m copies followed by k copies into mk copies.
* [`db.trial_trans`](../tungsten-satori/prelude/dyadic/transitivity.sat)
  gives a finite bound at n ≥ 1 with m ≤ 2ⁿ. Let H and J be the sums of
  the two height rates in the first and second trials respectively,
  and let W be the [code width](../tungsten-satori/prelude/dyadic/middle.sat)
  for Y. For output precision rate c, request c + 1 from the first trial
  and c + 2 + (d + 3)(W + H) from the second. Both output height rates
  can be H + J + W. The [precision estimate](../tungsten-satori/prelude/dyadic/chain.sat)
  thus fixes the second request before J is known.
* On the old support, the two witnesses can split different numbers
  of trailing binary identities from the same block. [Packing the wire
  digits](../tungsten-satori/prelude/dyadic/binary_tail.sat) and
  [relabeling each site](../tungsten-satori/prelude/dyadic/row_change.sat)
  align the two descriptions, preserving zero rows and map heights.

[Regression checks](../tungsten-satori/spec/dyadic_transitivity_spec.sat)
cover signed modular errors, copy boundaries, unrestricted factors,
independent wire splits and out-of-range digits.

### Direct sum preservation

[`db.add_new` and `db.add_old`](../tungsten-satori/prelude/dyadic/direct_sum.sat)
prove that X ≤ Y implies X ⊕ Z ≤ Y ⊕ Z at every finite arity. The
two-input versions `db.add_mono_new` and `db.add_mono_old` give
X ⊕ U ≤ Y ⊕ V from X ≤ Y and U ≤ V. All four use the original
modular restriction orders.

* [Finite expansions](../tungsten-satori/prelude/dyadic/expansion.sat)
  record one label per site for each signed dyadic coefficient.
  [Local relabeling](../tungsten-satori/prelude/dyadic/label_iso.sat)
  identifies the fused words with products of these expansions.
  [Translation in both directions](../tungsten-satori/prelude/dyadic/form_order.sat)
  preserves copy counts and uses a common linear height bound.
* [The word induction](../tungsten-satori/prelude/dyadic/word_induction.sat)
  handles each placement of k letters from X among n letters from X
  and Z. Disjoint tags allow the branches to reuse copies. Mixed tags
  give zero. Each unchanged Z letter costs at most b bits of precision,
  where b bounds the dyadic heights of its entries.
* [Uniform trials](../tungsten-satori/prelude/dyadic/uniform_trials.sat)
  supply precision Cn for every k ≤ n, with C = c + b. Choose T with
  R ≤ εT, where the expansion of X has at most 2ᴿ terms.
  For Tk ≤ n, [one copy per term](../tungsten-satori/prelude/dyadic/short_power.sat)
  of the kth power costs at most 2^(Rk) copies. A nonzero coordinate of
  the supply gives the required approximate reciprocal. For Tk > n,
  the given restriction at precision rate CT suffices once n is large.

[Regression checks](../tungsten-satori/spec/dyadic_direct_sum_spec.sat)
cover tag boundaries, mixed tags, a vanishing first slice, signed entries,
repeated summands, empty external lists and both input positions.

### Tensor product preservation

Import [dyadic_tensor_product](../tungsten-satori/prelude/dyadic/tensor_product.sat).
The theorems `db.mul_new` and `db.mul_old` take X ≤ Y to X ⊗ Z ≤ Y ⊗ Z
for every Z at every finite arity. The `mul_left` variants fix the left
input. `db.mul_mono_new` and `db.mul_mono_old` change both inputs.

* [Splitting a power](../tungsten-satori/prelude/dyadic/factor_power.sat)
  separates the n unchanged factors from the n restricted factors.
  If b bounds the dyadic height of the fixed factor, precision (c+b)n
  suffices for output precision cn with the same copies and map height.
* [On the enlarged support](../tungsten-satori/prelude/dyadic/product_blocks.sat)
  each block pair gets its own label, including repeated blocks.
* [On the old support](../tungsten-satori/prelude/dyadic/old_product.sat)
  the product first groups each operand into one dense tensor.
  [Splitting the grid](../tungsten-satori/prelude/dyadic/dense_sum.sat)
  recovers the two summands at each step. The row, column and site
  intervals must agree on a tag. [Grouping](../tungsten-satori/prelude/dyadic/group.sat)
  preserves evaluation up to relabeling on the d+2 active coordinates.

**Consequence for comparison.** `db.compatibility` proves all the laws
of `db.Compatible d`. By `db.generated_iff`, the generated preorder on
the enlarged support equals `db.newBelow d`. Thus `db.strict_raw_iff`
gives the gain inequality above in the raw order, and `db.powers_new`
gives a uniform copy bound for every power. The finite conversion below
removes this overhead.

[Regression checks](../tungsten-satori/spec/dyadic_tensor_product_spec.sat)
cover signed summands with unequal shifts, mixed tags, repeated blocks,
split binary identities, empty lists and arity zero.

### Finite reblocking and concrete segment insertion

Import [dyadic_strict_comparison](../tungsten-satori/prelude/dyadic/strict_comparison.sat).
For any finite arity d and s > 0, **`db.strict_comparison d s hs` proves
`seg.comparison (db.Ndata d s) s`**. If every enlarged spectral point
prices X strictly below Y, then `db.newBelow d X Y`. Equivalently for
the gain criterion, `db.cancel_gain` deduces X ≤ Y from
(T ⊗ X) ⊕ 1 ≤ T ⊗ Y in the raw order.

* [Block labels](../tungsten-satori/prelude/dyadic/block_forms.sat)
  separate k choices of supplier in each of t blocks of length j.
  [Flattening the trial](../tungsten-satori/prelude/dyadic/block_trials.sat)
  costs m kᵗ copies at length jt.
* [The product error estimate](../tungsten-satori/prelude/dyadic/product_trials.sat)
  first scales the block error by an exact leftover coefficient, then
  scales the leftover error by the actual block output. Thus the block
  precision is fixed before the trial heights are known.
* [The remainder proof](../tungsten-satori/prelude/dyadic/remainder.sat)
  adds r < j letters. If the available copy count already pays for a
  full expansion, it uses that expansion directly. Otherwise the count
  bounds the height of the block output. In either case `db.reblocking`
  gives at most 2^(Rj) m kᵗ copies for a fixed R and linear map heights.
  `db.power_closure` then removes the fixed overhead on all powers.

**`db.insert`** extends any old point H at positive scale over the
entire segment. For each ρ in [0,1] the extension agrees with H on every
lift and prices ap and bp at ρ H(wire) and (1−ρ) H(wire).

[Regression checks](../tungsten-satori/spec/dyadic_strict_comparison_spec.sat)
cover nonzero modular shifts in both factors, two copies per block,
all four remainders for j = 4, the length-11 case, gain cancellation
and a midpoint extension.

### Old spectral points and the full wire segment

For every finite arity d, including zero, [`db.point_old`](../tungsten-satori/prelude/dyadic/spectral_point.sat)
supplies an old spectral point at any positive scale s. One valuation V
works for all such s via H(X) = s log V(X). Both the old and enlarged
systems admit points exactly when s ≥ 0. The same holds for approximate
feasibility of every finite list of tests. At zero the constant zero
function works, since the block rule only applies at positive scale.

* [`sc.exists_iff`](../tungsten-satori/prelude/strassen_existence.sat)
  reduces positive-scale existence in a bounded semiring preorder to
  finding, for every positive k, a diagonal Dₘ that is not below Dₖ.
  [`db.order_old`](../tungsten-satori/prelude/dyadic/old_laws.sat)
  supplies the old laws using finite forms and
  [masked projections](../tungsten-satori/prelude/dyadic/coordinate_projection.sat).
* [`dx.bound`](../tungsten-satori/prelude/dyadic/subset_bound.sat)
  bounds an approximate identity factorization ABᵀ with ℓ rows and
  m intermediate coordinates. If ℓ ≤ 2ᵇ, A has dyadic height h and the
  entrywise two-error precision is b+2, then ℓ ≤ (2(h+b)+2)m.
  Each subset sum of rows of A recovers its membership bits by pairing
  with the rows of B. Counting [bounded dyadic vectors](../tungsten-satori/prelude/dyadic/capacity.sat)
  gives the bound without any height restriction on B.
* The [diagonal slice](../tungsten-satori/prelude/dyadic/diagonal_slice.sat)
  and [growth bound](../tungsten-satori/prelude/dyadic/diagonal_growth.sat)
  rule out D₄ₖ ≤ Dₖ for every positive k.
  Consequently `db.diagonals_old` reflects the ordinary order on all
  positive diagonal sizes.

[`sc.tight_iff`](../tungsten-satori/prelude/strassen_tightening.sat)
tests whether a valuation can attain equality at a ≤ b. Allow x ≤ y
when x aⁿ ≤ y bⁿ for some n. Exactly the valuations with V(a) = V(b)
survive, so the same diagonal test applies to this larger preorder.
For the binary wire and D₂, [the upper bound](../tungsten-satori/prelude/dyadic/wire_ceiling.sat)
is attained by [one valuation](../tungsten-satori/prelude/dyadic/wire_valuation.sat).
An [endpoint slice](../tungsten-satori/prelude/dyadic/wire_slice.sat)
recovers both the block and the wire digit. This
[preserves the fourfold gap](../tungsten-satori/prelude/dyadic/wire_growth.sat)
at every power.

[`db.full_segment`](../tungsten-satori/prelude/dyadic/full_segment.sat)
gives one old H with H(wire) = s log 2 and a family of extensions Gᵣ.
For 0 ≤ r ≤ 1 their ap and bp prices are r s log 2 and (1−r) s log 2.
The ap price is strictly increasing. These are existence proofs using
choice. They give no algorithm to evaluate H on arbitrary tensors.

The endpoints give a [two-generator order test](../tungsten-satori/prelude/strassen_coordinates.sat).
Write W(m,n) for `db.wires m n`. Then
[`db.wires_catalyst`](../tungsten-satori/prelude/dyadic/wire_order.sat)
proves W(m,n) ⊗ T ≤ W(k,l) ⊗ T iff m ≤ k and n ≤ l for every enlarged T.
In particular ap and bp are incomparable.

[Existence tests](../tungsten-satori/spec/dyadic_spectral_point_spec.sat)
cover modular shifts, height limits, arity zero and scale signs.
[Segment tests](../tungsten-satori/spec/dyadic_full_segment_spec.sat)
cover both wire digits, distinct interior points, both endpoints and
attempted trades with an arbitrary common tensor.

### Exact comparison of old wire bundles

For d > 0, a [second cut](../tungsten-satori/prelude/dyadic/ordinary_slice.sat)
groups both endpoints together and leaves all ordinary sites on the
other side. Its width depends only on the block count. This gives
[a valuation with V(wire) = 1](../tungsten-satori/prelude/dyadic/wire_minimum.sat)
and hence a point with H(wire) = 0. At [arity zero](../tungsten-satori/prelude/dyadic/wire_zero_arity.sat)
the wire and D₂ are equivalent in the old order, so every
point has H(wire) = s log 2.

Write X(m,u) for `db.old_wires m u`, the direct sum of m copies of u
binary wires in parallel. For m,k > 0, [`db.old_wires_order`](../tungsten-satori/prelude/dyadic/old_batches.sat)
proves X(m,u) ≤ X(k,v) iff

* m · 2ᵘ ≤ k · 2ᵛ, and
* either d = 0 or m ≤ k.

[`sc.batch_mono`](../tungsten-satori/prelude/strassen_batches.sat)
supplies the forward construction from a bound on a generator.
`db.old_wires_catalyst` gives the same test after multiplying both
sides by any common old tensor. [Regression cases](../tungsten-satori/spec/dyadic_old_batches_spec.sat)
include equality of total endpoint counts with unequal block counts.

### Every old wire price

At positive arity the old wire takes **every** price between 0 and
s log 2. At arity zero its only price is s log 2. These statements
include s = 0, and a negative scale has no points. Equivalently,
[`db.wire_values_iff`](../tungsten-satori/prelude/dyadic/wire_interval.sat)
gives exactly [1,2] for the multiplicative value q at positive arity
and {2} at arity zero. For each admissible q one valuation works at
all positive scales via H(X) = s log V(X).

[`db.rotate`](../tungsten-satori/prelude/dyadic/rotation.sat)
moves an old tensor with d+1 ordinary sites to the enlarged support
with d ordinary sites. The last ordinary site becomes b, the old b
becomes a and the old a becomes p. This [change of indices](../tungsten-satori/prelude/dyadic/rotate_array.sat)
[preserves and reflects comparison](../tungsten-satori/prelude/dyadic/rotation_order.sat)
and carries the old wire to [the ap wire](../tungsten-satori/prelude/dyadic/rotation_wire.sat)
up to mutual comparison. [Pulling back](../tungsten-satori/prelude/strassen_morphism.sat)
the enlarged segment gives `db.old_segment`. The proof uses choice.
Only the wire coordinate is prescribed. [Tests](../tungsten-satori/spec/dyadic_wire_interval_spec.sat)
cover a signed array, order reflection, interior prices and boundary cases.

### Comparison with ties and cancellation

For any fixed s > 0, [`db.duality_old` and `db.duality_new`](../tungsten-satori/prelude/dyadic/duality.sat)
prove X ≤ Y iff every spectral point has H(X) ≤ H(Y). Thus failure of
a comparison gives a point with H(X) > H(Y), even at arity zero.

The [abstract proof](../tungsten-satori/prelude/strassen_duality.sat)
compares Xⁿ with two copies of Yⁿ. The second copy makes each price
comparison strict. The overhead is independent of n, so power closure
removes it. [Finite reblocking](../tungsten-satori/prelude/dyadic/form_closure.sat)
gives this closure for the [old order](../tungsten-satori/prelude/dyadic/old_form_powers.sat)
as well. In [either order](../tungsten-satori/prelude/dyadic/cancellation.sat)
one may cancel a common direct summand, a common tensor factor or the
same positive power on both sides. [Tests](../tungsten-satori/spec/dyadic_duality_spec.sat)
include nested cancellation and a comparison with equal prices everywhere.

### Checking wire expressions

[`sc.Expr`](../tungsten-satori/prelude/strassen_expressions.sat) builds
expressions from one, indexed variables, sums and products. In general
the variables must be valued simultaneously. When every variable is the
old binary wire, [`db.polynomial_interval`](../tungsten-satori/prelude/dyadic/wire_polynomials.sat)
reduces comparison exactly to polynomial inequality over [1,2] for
positive arity. At arity zero use `db.polynomial_at_two`.

The following proves q² + 2 ≤ 3q at every arity and refutes its
converse at every positive arity. The converse holds at arity zero.

```text
import dyadic_wire_certificates

-> demo.x : sc.Expr := sc_arg 0
-> demo.a : sc.Expr := sc_sum (sc_product demo.x demo.x) (sc_sum sc_one sc_one)
-> demo.b : sc.Expr := sc_sum demo.x (sc_sum demo.x demo.x)

+ demo.forward (d : ℕ) :
    db.oldBelow d (db.wire_expr demo.a) (db.wire_expr demo.b)
  exact db.certify_interval d _ _ 0 (by decide)

+ demo.reverse (d : ℕ) (pd : 0 < d) :
    ¬db.oldBelow d (db.wire_expr demo.b) (db.wire_expr demo.a)
  exact db.refute_interval d pd _ _ 1 (by decide)
```

[The checker](../tungsten-satori/prelude/interval_comparison.sat)
tests the right endpoint h and [substitutes](../tungsten-satori/prelude/interval_substitution.sat)
q = (l + ht)/(1 + t) for t ≥ 0. It clears positive denominators and
checks that every [coefficient](../tungsten-satori/prelude/interval_coefficients.sat)
of the resulting difference is nonnegative. If necessary it bisects
the interval up to the given depth. A separate search checks the dyadic
grid for a strict violation. Both searches can be inconclusive.
[`db.wire_check_sound` and `db.wire_counter_sound`](../tungsten-satori/prelude/dyadic/wire_certificates.sat)
handle the arity-zero exception automatically.
[Tests](../tungsten-satori/spec/dyadic_wire_certificates_spec.sat)
include a double root at 3/2 and a counterexample at 5/4.

[Counterexample search](../tungsten-satori/prelude/dyadic/wire_search.sat)
is complete in the limit. For a false comparison,
`db.eventual_counter` gives a depth beyond which every grid detects
the failure. [Continuity](../tungsten-satori/prelude/interval_detection.sat)
keeps a strict gap open in a neighborhood of a witness. The general
[grid theorem](../tungsten-satori/prelude/grid_detection.sat)
applies as soon as (h − l)/2ⁿ is smaller than that radius.
[Tests](../tungsten-satori/spec/dyadic_wire_search_spec.sat)
cover a narrow window, a singleton and all depths at arity zero.
The theorem gives no universal stopping depth for true comparisons.

### Strict comparison and finite search

[`ic.eventual_check`](../tungsten-satori/prelude/interval_positive.sat)
proves that a strict gap everywhere on a closed real interval makes
the original checker succeed at all sufficiently large depths.
The proof controls the [coefficients](../tungsten-satori/prelude/coefficient_bounds.sat)
of the numerator as both endpoints approach a point. A
[uniform mesh bound](../tungsten-satori/prelude/interval_mesh.sat)
then works across the interval. [Coefficient uniqueness](../tungsten-satori/prelude/coefficient_reflection.sat)
allows trailing zeros. These results also cover signed intervals.

[`ic.strict_check`](../tungsten-satori/prelude/interval_strict.sat)
requires strict inequalities at both endpoints of every accepted cell.
For s > 0, [`db.strict_certificate`](../tungsten-satori/prelude/dyadic/wire_strict.sat)
equates strict spectral comparison with success of `db.wire_strict` at
some finite depth. [`db.wire_limit`](../tungsten-satori/prelude/dyadic/wire_limit.sat)
also characterizes weak comparison by strict tests of k copies against
k copies plus one unit for every positive k. The depth can depend on k.
[Tests](../tungsten-satori/spec/dyadic_wire_strict_spec.sat) include
an interior minimum, both boundary ties and a singleton.

### Automatic comparison with ties

Use [`db.wire_decide a b n d`](../tungsten-satori/prelude/dyadic/wire_decision.sat)
with search depth n and arity d. It returns `ic_proved`, `ic_refuted`
or `ic_unknown`. Apply `db.decide_sound` or `db.refutation_sound`
to turn either decisive answer into a theorem. The procedure evaluates
q = 2 at arity zero. Otherwise it [normalizes the difference](../tungsten-satori/prelude/interval_degree.sat)
and uses its [exact minimum](../tungsten-satori/prelude/quadratic_minimum.sat)
if the degree is at most two. This includes cancellation of common
higher powers. [`db.gap_attained`](../tungsten-satori/prelude/dyadic/wire_minimum_gap.sat)
proves that an actual valuation attains the computed minimum gap.

Higher degrees use subdivision and counterexample search. Every false
comparison is eventually refuted and every strictly separated one is
eventually proved. A tie inside a grid cell [can prevent success](../tungsten-satori/prelude/interval_ties.sat)
at every depth. [Tests](../tungsten-satori/spec/dyadic_wire_decision_spec.sat)
show the quadratic shortcut resolving a tie at 4/3.

### Finite certificates for arbitrary degree

[`ic.certificate_iff`](../tungsten-satori/prelude/interval_completeness.sat)
characterizes nonnegative real polynomials on [l,h] when l < h.
Certificates use nonnegative constants, x−l, h−x, squares of arbitrary
polynomials, sums and products. [Replay](../tungsten-satori/prelude/interval_certificate.sat)
checks every scalar sign and the full polynomial identity.
Coefficient lists start at the constant term.

A second interface takes a list of proposed minimizers. Each step
subtracts the value at the proposed point and divides by the relevant
endpoint factor or by the square of a linear factor at an interior point.
The [factorization proof](../tungsten-satori/prelude/interval_deflation.sat)
uses [attainment of the minimum](../tungsten-satori/prelude/interval_extrema.sat)
and continuity. The checker always replays the resulting certificate.
The existence proof guarantees a list at most as long as the coefficient
list, with real entries that need not be rational. It does not compute
all minimizers.

The following examples use the automatic routine for 24q ≤ 9q² + 16,
two hints for its product with q and an explicit square for
4q² ≤ q⁴ + 4.

```text
import dyadic_wire_decomposition
import dyadic_wire_limit

-> example.q : sc.Expr := sc_arg 0
-> example.q2 : sc.Expr := sc_product example.q example.q
-> example.a : sc.Expr := ic.copies example.q 24
-> example.b : sc.Expr := sc_sum (ic.copies example.q2 9) (ic.integer 15)

+ example.auto :
    db.oldBelow 1 (db.wire_expr example.a) (db.wire_expr example.b)
  exact db.decide_sound example.a example.b 0 1 (by decide)

+ example.hints (d : ℕ) :
    db.oldBelow d (db.wire_expr (sc_product example.q example.a))
      (db.wire_expr (sc_product example.q example.b))
  exact db.certify_hints _ _ d [4/3,1] (by decide)

+ example.square (d : ℕ) :
    db.oldBelow d (db.wire_expr (ic.copies example.q2 4))
      (db.wire_expr (sc_sum (sc_product example.q2 example.q2) (ic.integer 3)))
  exact db.certify_all _ _ d (cp_square [-2,0,1]) (by decide)
```

Here `ic.integer n` represents n+1 units and `ic.copies a k` uses
a positive count k. [`db.wire_certificate_iff`](../tungsten-satori/prelude/dyadic/wire_decomposition.sat)
handles every arity. [Tests](../tungsten-satori/spec/dyadic_wire_decomposition_spec.sat)
include the cubic for which the automatic checker always returns
`ic_unknown`, malformed certificates and incorrect hints.

### Automatic wire comparison at arbitrary degree

Use [`db.wire_solve a b n d`](../tungsten-satori/prelude/dyadic/wire_solver.sat)
for two expressions over the old wire at arity d. It checks whether
a is below b. All variables in the expressions denote the same wire.
For d > 0 the valuation rate q ranges over [1,2]. For d = 0 only q = 2
is available.

| Answer at depth n | What Satori proves |
| --- | --- |
| `ic_yes` | `db.wire_yes` proves the order. |
| `ic_no x` | `db.wire_no` refutes the order. [`db.wire_witness`](../tungsten-satori/prelude/dyadic/wire_witness.sat) realizes the returned rate and separates the expressions at every positive scale. |
| `ic_more` | Increase n. This depth establishes neither conclusion. |

`db.wire_terminates` proves that every pair has a depth beyond which
every answer is decisive. This includes ties at irrational rates.
The earlier `db.wire_decide` can stay inconclusive on such inputs.

For a polynomial with natural coefficients, list the constant term
first. [`db.wire_sum`](../tungsten-satori/prelude/wire_lists.sat)
uses [Horner's rule](../tungsten-satori/prelude/wire_coefficients.sat)
to interpret the list as a tensor. Each input must have a nonzero entry
because the positive semiring lacks an additive zero. The list solver
computes the gap on coefficients directly.

```text
import wire_lists

+ example.cubic : db.oldBelow 1 (db.wire_sum [0,0,24]) (db.wire_sum [0,16,0,9])
  exact db.lists_yes [0,0,24] [0,16,0,9] 0 1 (by decide) (by decide) (by decide)

#eval db.compare_lists [0,0,5] [0,3,0,2] 2 1
```

The theorem proves 24q² ≤ 16q + 9q³ at depth zero without giving
the solver the tie at 4/3. The second comparison fails at q = 5/4.
[Tests](../tungsten-satori/spec/dyadic_wire_solver_spec.sat) check
the separating spectral point and the change of answer at arity zero.

From the Tungsten root, the [Ruby helper](examples/wire_order.rb)
accepts arity, two comma-separated lists and an optional maximum depth.
It asks Satori for answers starting at depth zero. It checks the
generated theorem before writing Satori source to standard output.
Both decisive outcomes exit successfully. A depth limit reached without
a decision gives exit status 2 and no proof.

```sh
replay_dir=$(mktemp -d)
ruby bits/tungsten-arithmetic-geometry/examples/wire_order.rb 1 0,0,5 0,3,0,2 > "$replay_dir/wire_query.sat"
SATORI_ROOT="$PWD" SATORI_GC=1 bits/tungsten-satori/bin/satori check "$replay_dir/wire_query.sat"
```

The underlying [polynomial solver](../tungsten-satori/prelude/coefficient_decision.sat)
accepts signed coefficients and any closed interval with l ≤ h.
It removes endpoint factors and [common square factors](../tungsten-satori/prelude/coefficient_factors.sat)
before subdivision. The [termination proof](../tungsten-satori/prelude/coefficient_solver.sat)
uses exact real operations and comparisons. Closed rational inputs
run by exact evaluation. There is no uniform depth or runtime bound
here. [Polynomial tests](../tungsten-satori/spec/coefficient_decision_spec.sat)
include repeated roots, singleton intervals and the zero polynomial.

### Simultaneous conditions on one wire

Use [`qw.sat d f`](../tungsten-satori/prelude/dyadic/wire_formula.sat)
to ask whether **one old spectral point** at arity d satisfies a Boolean
combination of comparisons at positive scale. `qw.valid d f` asks
whether every such point does. Form rules with `qw_lt`, `qw_eq`,
`qw_and`, `qw_or` and `qw_not`. Both operands of each comparison
are expressions in the same old wire.

The example asks for a rate x with x² = 2 and 5x > 7. Here
`ic.integer k` represents k+1 units. Satori prints `True` and `False`.
The positive root of x² = 2 lies in [1,2], while arity zero forces x = 2.

```text
import dyadic_wire_formula
import dyadic_wire_limit

-> example.x : sc.Expr := sc_arg 0
-> example.root : qw.Rule := qw_eq (sc_product example.x example.x) (ic.integer 1)
-> example.high : qw.Rule := qw_lt (ic.integer 6) (ic.copies example.x 5)
-> example.rule : qw.Rule := qw_and example.root example.high

#eval qw.sat 1 example.rule
#eval qw.sat 0 example.rule

+ example.joint (s : ℝ) (hs : 0 < s) :
    ∃ H, spectral.Point (db.Odata 1 s) H ∧ qw.holds H example.rule
  exact (qw.sat_iff 1 s hs example.rule).mp (by decide)
```

`qw.sat_iff` and `qw.valid_iff` relate the tests to the prices H
at each positive scale. `qw.uniform` gives a single valuation V that
works at every such scale through H(X) = s log V(X).
[The tests](../tungsten-satori/spec/dyadic_wire_exact_spec.sat)
also check that two individually attainable rates can be incompatible.

For a direct comparison use [`db.wire_exact d a b`](../tungsten-satori/prelude/dyadic/wire_exact.sat).
Its theorem `db.wire_exact_iff` gives the old order.
`db.wire_exact_strict_iff` characterizes strict comparison at
positive scale. Neither test takes a search depth. To obtain a
specific separating rate after a negative weak comparison, use
`db.wire_solve` above. `db.wire_exact_no` guarantees a successful depth.

### Polynomial signs on a real interval

Coefficients are listed from constant term upwards. The first two
tests below check whether (x²−2)² is nonnegative or strictly positive
on [1,2]. The third returns twice the number of distinct roots in
(−2,2). The next two ask which side of 7/5 contains the positive
root of x² = 2. The last detects a solution in (2/3,3/4) even though
0, 1/2 and 1 all fail. The outputs are `True`, `False`, `4`,
`True`, `False` and `True`.

```text
import sign_restriction
import sturm_enumeration

#eval cq.test 1 2 [4,0,-4,0,1]
#eval cq.strict 1 2 [4,0,-4,0,1]
#eval cq.twice (-2) 2 [4,0,-4,0,1]
#eval qf.restrict 1 2 [-2,0,1] (qf_pos [-7,5])
#eval qf.restrict 1 2 [-2,0,1] (qf_pos [7,-5])
#eval qf.open_test 0 1 (qf_and (qf_pos [-2,3]) (qf_pos [3,-4]))
```

| Test | Meaning |
| --- | --- |
| `cq.test l h p`, `cq.strict l h p` | p ≥ 0 or p > 0 everywhere on [l,h], assuming l ≤ h. |
| `cq.twice l h p` | Twice the distinct interior root count, assuming l < h and nonzero p. |
| `qf.sat l h f`, `qf.valid l h f` | Some or all x in [l,h] satisfy f. Reversed endpoints give the empty interval. |
| `qf.open_test l h f` | Some x in (l,h) satisfies f. |
| `qf.restrict l h p f` | Some x in [l,h] satisfies f and p(x) = 0. An identically zero p imposes no restriction. |

Use `qf_pos` for strict positivity and `qf_eq` for equality to zero.
Combine them with `qf_and`, `qf_or` and `qf.neg`. The
[Sturm–Tarski proof](../tungsten-satori/prelude/sturm_enumeration.sat)
and [sampling proof](../tungsten-satori/prelude/critical_sampling.sat)
justify the tests without constructing real roots. Evaluation on
rational inputs is exact. Large coefficients and expansion of nested
formulas can exhaust the evaluator budget.
[Polynomial tests](../tungsten-satori/spec/sturm_tarski_spec.sat) ·
[Formula tests](../tungsten-satori/spec/sign_decision_spec.sat)

### Certified root witnesses

To obtain a witness for a [wire rule](#simultaneous-conditions-on-one-wire),
first check `qw.sat d f`. For a satisfiable rule, `qw.locate d f n`
returns a polynomial and an interval enclosing a fixed satisfying rate.
Use `qw.accept d f a` to check that the interval lies in the rate range
and contains exactly one distinct root of the polynomial, and that
this root satisfies the rule. A coarse interval can contain several
roots. Increase n if the certificate fails. The theorem `qw.eventual`
guarantees acceptance at every sufficiently large depth for a
satisfiable rule.

```text
import dyadic_wire_sample
import dyadic_wire_limit

-> example.x : sc.Expr := sc_arg 0
-> example.eq : qw.Rule := qw_eq (sc_product example.x example.x) (ic.integer 1)
-> example.a : alg.Root := qw.locate 1 example.eq 8

#eval example.a
#eval qw.accept 1 example.eq example.a
#eval alg.test example.a (qw.form (qw_lt (ic.integer 6) (ic.copies example.x 5)))
```

At depth eight the polynomial is 2−x² and the interval is
[181/128,363/256]. Both checks print `True`. The second one asks
a new question about the very same root, namely whether 5x > 7.
[`qw.checked`](../tungsten-satori/prelude/dyadic/wire_sample.sat)
produces a valuation from an accepted certificate. `qw.recheck`
relates further tests on that root to prices at any positive scale.
`qw.track` proves the rate stays inside every computed interval,
with width (2−start_rate)/2ⁿ.
[Wire tests](../tungsten-satori/spec/dyadic_wire_sample_spec.sat)

For [polynomial formulas](#polynomial-signs-on-a-real-interval) use
[`qf.locate l h f n`](../tungsten-satori/prelude/algebraic_sample.sat)
and `qf.accept l h f a`. The algorithm selects the first satisfying
root of its sample polynomial, which can lie inside an open component
of the truth set. An accepted certificate can use a different
polynomial. Inputs with rational coefficients and endpoints give
rational certificate data. [Tests](../tungsten-satori/spec/algebraic_sample_spec.sat)

To compare roots, validate each `alg.Root.mk p l h` first.
`alg.valid_iff` gives a value satisfying `alg.Value`, and
`alg.unique` proves uniqueness. Given valid inputs, `alg.same`
tests equality and `alg.lt` tests strict order. The certificates
may have overlapping intervals or repeated roots. These examples
give `True`, `True`, `True` and `False`.

```text
import root_order

-> example.a : alg.Root := alg.Root.mk [4,0,-4,0,1] 1 2
-> example.b : alg.Root := alg.Root.mk [-3,0,1] 1 2
-> example.c : alg.Root := alg.Root.mk [-2,0,1] (7/5) (3/2)

#eval alg.valid example.a ∧ alg.valid example.b ∧ alg.valid example.c
#eval alg.same example.a example.c
#eval alg.lt example.a example.b
#eval alg.lt example.b example.a

+ example.order (x y : ℝ) (u : alg.Value example.a x) (v : alg.Value example.b y) : x < y
  exact (alg.lt_iff example.a example.b x y u v).mp (by decide)
```

Here a and c both represent √2, and b represents √3. The
[order test](../tungsten-satori/prelude/root_order.sat) uses the
sign of the [quotient by the gcd with the derivative](../tungsten-satori/prelude/polynomial_radical.sat).
This quotient changes sign once in the interior if the isolated
root lies there. The proofs also cover endpoint roots and singletons.
[Tests](../tungsten-satori/spec/sturm_closed_spec.sat)

### Two wire expressions

For positive ordinary arity d, a **single** valuation of the enlarged
tensor system can give the two wires `db.ap` and `db.bp` any pair of
rates in [1,2]². [`db.pair_values_iff`](../tungsten-satori/prelude/dyadic/joint_values.sat)
proves both directions. By [`db.square_order`](../tungsten-satori/prelude/dyadic/pair_order.sat),
comparison of positive expressions in these wires is equivalent to
pointwise comparison on that square. In `db.pair_expr`, variable 0
denotes the first wire and every other index denotes the second.

The [solver](../tungsten-satori/prelude/bivariate_decision.sat) checks
2xy ≤ x² + y² at depth zero. It splits the square along the diagonal,
where equality holds. The second example refutes x ≤ y at (2,1).

```text
import dyadic_pair_solver

-> demo.x : sc.Expr := sc_arg 0
-> demo.y : sc.Expr := sc_arg 1
-> demo.xy : sc.Expr := sc_product demo.x demo.y
-> demo.left : sc.Expr := sc_sum demo.xy demo.xy
-> demo.right : sc.Expr := sc_sum (sc_product demo.x demo.x) (sc_product demo.y demo.y)

+ demo.amgm (d : ℕ) : db.newBelow d (db.pair_expr demo.left) (db.pair_expr demo.right)
  exact db.pair_decide_yes d demo.left demo.right 0 (by decide)

+ demo.reject : ¬db.newBelow 0 (db.pair_expr demo.x) (db.pair_expr demo.y)
  exact db.pair_decide_no 0 demo.x demo.y 0 2 1 (by decide) (by decide)
```

| `bi.decide_pair a b n` | [Tensor interpretation](../tungsten-satori/prelude/dyadic/pair_solver.sat) |
| --- | --- |
| `bi_yes` | `db.pair_decide_yes` works at every arity. |
| `bi_no x y` | `db.pair_decide_no` and `db.pair_decide_separator` use `db.admissible d x y`. One [valuation](../tungsten-satori/prelude/dyadic/pair_witness.sat) gives this pair and separates the expressions at every positive scale. |
| `bi_more` | This depth gave no decision. Some nonlinear ties may persist. |

Every false square comparison is eventually refuted. True comparisons
eventually pass for strict gaps, for pairs syntactically affine in a
common coordinate, and for gaps satisfying the [triangle coefficient
conditions](../tungsten-satori/prelude/bivariate_coverage.sat).
For arbitrary ties at d > 0, [`db.pair_limit`](../tungsten-satori/prelude/dyadic/pair_limit.sat)
characterizes order by a family of finite tests. For every k > 0 some
depth must certify k copies of a below k copies of b plus one unit.

At d = 0 every attainable pair satisfies xy ≥ 2, so the square
refutation of 2 ≤ xy at (1,1) cannot refute the tensor comparison.
The [all-arity solver](#two-wire-comparison-at-every-arity) below uses
the exact region, including its interior.
[Regression cases](../tungsten-satori/spec/dyadic_pair_order_spec.sat)
include that distinction and a comparison failing only in the interior.

For [batches](../tungsten-satori/prelude/dyadic/two_wire_batches.sat),
`db.bundles m u v` is the product of the m-symbol diagonal with u
copies of the first wire and v of the second. For m,k > 0,
`db.bundles_order` decides comparison against `db.bundles k i j`
by the three integer inequalities

- m·2ᵘ ≤ k·2ⁱ
- m·2ᵛ ≤ k·2ʲ
- m·2ᵘ·2ᵛ ≤ k·2ⁱ·2ʲ

and also m ≤ k when d > 0. The same tests work with an arbitrary
common tensor factor by `db.bundles_catalyst`.

The [square construction](../tungsten-satori/prelude/dyadic/wire_square.sat)
uses segment insertion and [site exchanges](../tungsten-satori/prelude/dyadic/site_transport.sat).
[`sc.transport_all`](../tungsten-satori/prelude/strassen_partial_map.sat)
pulls back one spectral point along an order-preserving partial relation
closed under the unit, sums and products, given ranking and comparison
on the source. [Joining two diagonals](../tungsten-satori/prelude/dyadic/diagonal_join.sat)
gives the triangle inequalities. For positive d and scale s > 0,
if the first two log prices are u,v in [0,s log 2], the [smallest
third price](../tungsten-satori/prelude/dyadic/wire_region.sat) is |u−v|.
The largest is u+v when u+v ≤ s log 2. A full description of all triples
remains open here. [Site and price tests](../tungsten-satori/spec/dyadic_wire_square_spec.sat)

### Two-wire comparison at every arity

Use [`db.pair_exact`](#exact-two-wire-comparison) for a decision at any
degree. The search procedures below can also recover explicit rates.

[`db.pair_spectrum`](../tungsten-satori/prelude/dyadic/joint_spectrum.sat)
determines exactly which pairs of rates one valuation realizes.
For positive scale s, [`db.pair_prices`](../tungsten-satori/prelude/dyadic/rate_region.sat)
gives the same result in log coordinates.

| Ordinary arity | Rates x,y in [1,2]² | Prices u,v in [0,s log 2]² |
| --- | --- | --- |
| d = 0 | xy ≥ 2 | u+v ≥ s log 2 |
| d > 0 | All pairs | All pairs |

The previous boundary check `db.admissible` remains sufficient.
Use `db.rate_region` for the exact condition. In particular,
(3/2,3/2) is attainable at d = 0, though it lies off all three
boundary curves. [`db.region_order`](../tungsten-satori/prelude/dyadic/rate_region.sat)
reduces tensor comparison to pointwise order on this domain.

```text
import dyadic_region_affine

-> example.two : sc.Expr := sc_sum sc_one sc_one
-> example.xy : sc.Expr := sc_product (sc_arg 0) (sc_arg 1)

#eval db.region_solve 0 example.two example.xy 0
#eval db.region_solve 1 example.two example.xy 0

+ example.zero : db.newBelow 0 (db.pair_expr example.two) (db.pair_expr example.xy)
  exact db.region_yes 0 example.two example.xy 0 (by decide)

+ example.one : ¬db.newBelow 1 (db.pair_expr example.two) (db.pair_expr example.xy)
  exact db.region_no 1 example.two example.xy 0 1 1 (by decide)
```

The two evaluations give `bi_yes` and `bi_no 1 1`. Use
[`db.region_solve d a b n`](../tungsten-satori/prelude/dyadic/region_solver.sat)
to search at depth n. For either arity the negative answer carries
actual rates, ready for `db.region_no` or `db.region_separator`.
`bi_more` leaves the question open.

For d = 0 the [substitution](../tungsten-satori/prelude/dyadic/rate_chart.sat)
x = u, y = (2 + 2(u−1)(v−1))/u covers the entire allowed region as
u,v range over [1,2]. It collapses the edge u = 1 to (1,2).
[Signed rational substitution](../tungsten-satori/prelude/bivariate_rational.sat)
clears positive denominators. If that test is inconclusive, a proof
on the original square still suffices. This keeps the diagonal test
for 2xy ≤ x²+y².

[`db.region_refute_iff`](../tungsten-satori/prelude/dyadic/region_search.sat)
guarantees a finite refutation of every false comparison. Strict
comparisons eventually pass. For expressions syntactically affine
in y, [`db.region_affine`](../tungsten-satori/prelude/dyadic/region_affine.sat)
gives completeness including ties. For affine x, use
`db.region_first_affine` with the variables interchanged. For general
nonlinear ties, `db.region_limit` gives an exact criterion with one
slack test per positive integer on the transformed expressions.
The [quadratic test](#two-wire-gaps-quadratic-in-either-variable) below
decides another class of ties in finite time.

[Solver tests](../tungsten-satori/spec/dyadic_region_solver_spec.sat)
include a comparison whose counterexamples must lie strictly inside
the arity-zero region. The solver finds (7/4,25/14) at depth two.

**Proof tools.** [Finite projections](../tungsten-satori/prelude/finite/projection_step.sat)
and [weighted slice covers](../tungsten-satori/prelude/slice_cover.sat)
yield a [real approximation bound](../tungsten-satori/prelude/slice_regular.sat).
The dyadic order additionally permits large modular multiples. Its
[separate bound](../tungsten-satori/prelude/modular_slice_bound.sat)
uses differences of binary subsets to isolate a single output coordinate.
[Arity-zero regressions](../tungsten-satori/spec/dyadic_joint_spectrum_spec.sat)
include a modular wrap, an impossible pair, interior points and
a separating valuation.

### Two-wire gaps quadratic in either variable

Use [`db.quadratic_solve d a b n`](../tungsten-satori/prelude/dyadic/quadratic_solver.sat)
when the difference b−a has degree at most two in x or y. The other
variable may have any degree. [`bq.applies a b`](../tungsten-satori/prelude/dyadic/quadratic_solver.sat)
checks this after expanding the difference, so common high powers cancel.
At every arity, [`db.quadratic_complete`](../tungsten-satori/prelude/dyadic/quadratic_complete.sat)
guarantees that sufficiently large budgets decide every such comparison,
including ties along a curve.

For example, 4x²y ≤ x⁴+4y² has gap (x²−2y)². Equality occurs at
(7/4,49/32) inside the arity-zero domain. The earlier `db.region_solve`
still returns `bi_more` at depth one. This example prints `True` and
`bi_yes` at depth zero and checks the resulting tensor theorem.

```text
import dyadic_quadratic_complete

-> parabola.x2 : sc.Expr := sc_product (sc_arg 0) (sc_arg 0)
-> parabola.y : sc.Expr := sc_arg 1
-> parabola.four : sc.Expr := sc_product (sc_sum sc_one sc_one) (sc_sum sc_one sc_one)
-> parabola.lhs : sc.Expr := sc_product parabola.four (sc_product parabola.x2 parabola.y)
-> parabola.rhs : sc.Expr :=
  sc_sum (sc_product parabola.x2 parabola.x2) (sc_product parabola.four (sc_product parabola.y parabola.y))

#eval bq.applies parabola.lhs parabola.rhs
#eval db.quadratic_solve 0 parabola.lhs parabola.rhs 0

+ parabola.order : db.newBelow 0 (db.pair_expr parabola.lhs) (db.pair_expr parabola.rhs)
  exact db.quadratic_yes 0 parabola.lhs parabola.rhs 0 (by decide)
```

The [quadratic chart](../tungsten-satori/prelude/dyadic/quadratic_chart.sat)
clears x² at d = 0. For d > 0 it keeps the original difference.
The [section test](../tungsten-satori/prelude/quadratic_sections.sat)
reduces nonnegativity on each vertical interval to two endpoint tests
and a pointwise disjunction of polynomial signs. `db.quadratic_solve`
tries both orientations and retains the original search as a fallback.
`db.quadratic_no` refutes a comparison and `db.quadratic_separator`
gives a spectral witness for any positive scale. The [cubic solver](#two-wire-gaps-cubic-in-either-variable)
extends the guarantee by one degree.

[Polynomial tests](../tungsten-satori/spec/quadratic_sections_spec.sat) ·
[Tensor tests](../tungsten-satori/spec/dyadic_quadratic_spec.sat)

### Two-wire gaps cubic in either variable

[`db.cubic_solve d a b n`](../tungsten-satori/prelude/dyadic/cubic_solver.sat)
handles the next degree, including ties. It expands b−a and checks
both orientations. When `bc.applies a b` holds, increasing n eventually
decides the comparison at any arity. The degree in the other coordinate
is unrestricted. If a cubic test does not succeed, the solver still
uses the quadratic and earlier tests.

For t = xy the comparison 8t² + 18 ≤ t³ + 21t has gap (t−2)(t−3)².
The zero at t = 2 runs along a boundary at arity zero. The zero at
t = 3 passes through the interior. The two evaluations below print
`bi_yes` and `bi_no 1 1` at depth zero. In these expressions
`ic.integer 17` denotes 18.

```text
import dyadic_cubic_solver

-> example.t : sc.Expr := sc_product (sc_arg 0) (sc_arg 1)
-> example.sq : sc.Expr := sc_product example.t example.t
-> example.a : sc.Expr := sc_sum (ic.copies example.sq 8) (ic.integer 17)
-> example.b : sc.Expr := sc_sum (sc_product example.sq example.t) (ic.copies example.t 21)

#eval db.cubic_solve 0 example.a example.b 0
#eval db.cubic_solve 1 example.a example.b 0

+ example.zero : db.newBelow 0 (db.pair_expr example.a) (db.pair_expr example.b)
  exact db.cubic_yes 0 example.a example.b 0 (by decide)

+ example.one : ¬db.newBelow 1 (db.pair_expr example.a) (db.pair_expr example.b)
  exact db.cubic_no 1 example.a example.b 0 1 1 (by decide)
```

`db.cubic_separator` turns a negative answer into a spectral witness
at any positive scale. `db.cubic_refute_iff` covers all false comparisons.
For gaps of degree at least four in both variables some true comparisons
can still return `bi_more` with no proved stopping bound. See the
[exponent range test](#two-wire-gaps-in-narrow-exponent-ranges)
for a further class with a stopping theorem, or use the
[exact test](#exact-two-wire-comparison) at any degree.

The [band reduction](../tungsten-satori/prelude/dyadic/cubic_band.sat)
uses 2/x ≤ y ≤ 2 at d = 0 and 1 ≤ y ≤ 2 otherwise. To check a signed
polynomial directly on a region between two rational graphs, use
[`rb.solve`](#rational-bands).
[Section tests](../tungsten-satori/spec/cubic_sections_spec.sat) ·
[Tensor tests](../tungsten-satori/spec/dyadic_cubic_spec.sat)

### Two-wire gaps in narrow exponent ranges

[`db.strip_solve d a b n`](../tungsten-satori/prelude/dyadic/strip_solver.sat)
handles some gaps of arbitrarily high degree in **both** coordinates.
For each nonzero term c xⁱ yʲ of b−a, look at i, j and i−j.
If any one of those three quantities varies by at most three across
the terms, increasing the budget eventually decides the comparison.
`prd.applies a b` checks the expanded gap, so shared terms cancel.

For example, 6t² ≤ t⁴ + 9 with t = xy has gap (t²−3)². All terms
have i−j = 0, although both coordinate degrees are four. The three
queries print `True`, `bi_more` and `bi_yes`. Here `ic.integer 8`
denotes 9.

```text
import dyadic_strip_solver

-> example.t : sc.Expr := sc_product (sc_arg 0) (sc_arg 1)
-> example.u : sc.Expr := sc_product example.t example.t
-> example.a : sc.Expr := ic.copies example.u 6
-> example.b : sc.Expr := sc_sum (sc_product example.u example.u) (ic.integer 8)

#eval prd.applies example.a example.b
#eval db.cubic_solve 1 example.a example.b 0
#eval db.strip_solve 1 example.a example.b 0

+ example.tied : db.newBelow 1 (db.pair_expr example.a) (db.pair_expr example.b)
  exact db.strip_yes 1 example.a example.b 0 (by decide)
```

The [coordinate change](../tungsten-satori/prelude/product_coordinates.sat)
sets t = xy, then cancels positive powers of x. For 2 ≤ t ≤ 4 the
remaining variable x ranges from t/2 to 2. At positive arity a second
interval 1 ≤ t ≤ 2 contributes 1 ≤ x ≤ t. Both are
[rational bands](#rational-bands). The same four-coefficient test
also works directly after removing a common power of x or y.

`db.strip_iff` gives the positive criterion under `prd.applies`.
`db.strip_refute_iff` covers every false comparison. `db.strip_no_iff`
retains the cubic solver's counterexamples at each depth, with their
original rates. The eventual guarantee concerns the mathematical
search. Concrete calls to `#eval` and `decide` still have a computation
budget. [Regressions](../tungsten-satori/spec/dyadic_strip_spec.sat)

### Exact two-wire comparison

Use [`db.pair_exact d a b`](../tungsten-satori/prelude/dyadic/pair_exact.sat)
to decide weak order for any two expressions in the two wires. There
is no degree restriction or search depth. The first two calls print
`False` and `True`. The gap x⁴ + y⁴ − 2x²y² is a square and vanishes
on the diagonal. Its exponents fall outside the strip test.

The last call asks whether 8 ≤ x⁴ + y⁴. At positive arity, Satori
returns `bi_no 1 1` since both rates can be 1. At arity zero the
constraint xy ≥ 2 forces x⁴ + y⁴ ≥ 2x²y² ≥ 8, with equality at
x = y = √2. [Both cases are tested](../tungsten-satori/spec/dyadic_pair_exact_spec.sat).

```text
import dyadic_pair_exact
import dyadic_strip_solver
import dyadic_wire_limit

-> example.x : sc.Expr := sc_arg 0
-> example.y : sc.Expr := sc_arg 1
-> example.xx : sc.Expr := sc_product example.x example.x
-> example.yy : sc.Expr := sc_product example.y example.y
-> example.a : sc.Expr := ic.copies (sc_product example.xx example.yy) 2
-> example.b : sc.Expr := sc_sum (sc_product example.xx example.xx) (sc_product example.yy example.yy)

#eval prd.applies example.a example.b
#eval db.pair_exact 1 example.a example.b
#eval db.project_solve 1 (ic.integer 7) example.b 0

+ example.tied : db.newBelow 1 (db.pair_expr example.a) (db.pair_expr example.b)
  exact (db.pair_exact_iff 1 example.a example.b).mp (by decide)
```

`db.project_solve d a b n` uses n only to find an explicit witness.
At every depth `bi_yes` is equivalent to the comparison.
`bi_more` means the comparison **has failed** and the witness search
needs more depth. `db.project_complete` proves that a sufficiently
deep search always settles with `bi_yes` or `bi_no x y`.
`db.pair_exact_separator` gives one rate pair that separates the
expressions at every positive scale.

### Polynomial nonnegativity in two variables

[`bp.test l h p`](../tungsten-satori/prelude/rectangle_decision.sat)
checks [l,h] × [0,1]. A reversed interval is empty. Row j contains
the coefficients of yʲ in ascending powers of x. The first test checks
(y²−x²)². The other two ask whether the band x² ≤ y ≤ x over [0,1]
is admissible and whether y²−y is nonnegative there. The results
are `True`, `True` and `False`.

```text
import rational_band_exact

-> example.w : rb.Band := rb.Band.mk 0 1 [0,0,1] [0,1] [1]
-> example.gap : list (list ℝ) := [[],[-1],[1]]

#eval bp.test 0 1 [[0,0,0,0,1],[],[0,0,-2],[],[1]]
#eval rb.domain example.w
#eval rb.exact example.w example.gap
```

[`rb.exact w p`](../tungsten-satori/prelude/rational_band_exact.sat)
requires a valid domain and a nonnegative polynomial. Use `rb.domain w`
to distinguish an invalid domain from a negative value.
`rb.exact_no` connects a negative answer on an admissible band to
an eventual counterexample from [`rb.solve`](#rational-bands).

For sparse inputs, [`bp.sparse l h p`](../tungsten-satori/prelude/rectangle_powers.sat)
tries to divide the y exponents by the first positive exponent with
a nonzero row. To choose an exponent n yourself, use
`bp.test l h (bp.compress n p)`. It falls back to p when n is zero
or any discarded row is nonzero. For example, replacing y⁶ and y³
by t² and t reduces (y³−x³)² to a quadratic in t. Every t in [0,1]
is attained, so the substitution preserves weak inequalities in both
directions.

The [projection](../tungsten-satori/prelude/section_query.sat) counts
negative interior stationary values in y by a sum of signs in x.
The formula can fail at exceptional x, for example when the leading
coefficient vanishes. Continuity extends a weak inequality to those
sections. This argument does not certify strict positivity.
High degrees and large intermediate coefficients can exhaust the
evaluator budget even on rational input.
[Projection tests](../tungsten-satori/spec/section_projection_spec.sat) ·
[Rectangle tests](../tungsten-satori/spec/rectangle_decision_spec.sat) ·
[Band tests](../tungsten-satori/spec/rational_band_exact_spec.sat)

### Simultaneous two-wire rules

Use [`qp.sat d f`](../tungsten-satori/prelude/dyadic/pair_formula.sat)
to ask whether **one spectral point** satisfies the whole rule at
positive scale. Use `qp.valid d f` to ask whether every point does.
Build a rule from `qp_lt` and `qp_eq` on wire expressions with
`qp_and`, `qp_or` and `qp_not`. The comparison tests are independent
of the positive scale. `qp.uniform` gives one valuation that works
at every such scale.

The first call checks x = y and x² = 2 together. The next two ask
whether **every** x in [1,2] has a diagonal extension. At arity
zero, xy ≥ 2 excludes x = y = 1. The last two calls use the positive
root of x² − 2. The diagonal is possible there, and other extensions
exist too. The results are `True`, `True`, `False`, `True`, `False`.

```text
import dyadic_pair_sample
import dyadic_wire_limit

-> example.x : sc.Expr := sc_arg 0
-> example.y : sc.Expr := sc_arg 1
-> example.two : sc.Expr := ic.integer 1
-> example.diag : qp.Rule := qp_eq example.y example.x
-> example.root : qp.Rule := qp_eq (sc_product example.x example.x) example.two
-> example.joint : qp.Rule := qp_and example.diag example.root
-> example.a : alg.Root := alg.Root.mk [-2,0,1] (7/5) (3/2)

#eval qp.sat 1 example.joint
#eval qp.cover 1 example.diag
#eval qp.cover 0 example.diag
#eval qp.accept 0 example.diag example.a
#eval alg.test example.a (qp.each 0 example.diag)

+ example.point (s : ℝ) (hs : 0 < s) :
    ∃ H, spectral.Point (db.Ndata 1 s) H ∧ qp.holds H example.joint
  exact (qp.sat_iff 1 s hs example.joint).mp (by decide)
```

| First rate x in [1,2] | Some extension satisfies f | All extensions satisfy f |
| --- | --- | --- |
| Fixed x | `qf.at x (qp.some d f)` | `qf.at x (qp.each d f)` |
| Some x | `qp.sat d f` | `qp.column d f` |
| Every x | `qp.cover d f` | `qp.valid d f` |

Each x has an extension with y = 2. [`qp.force`](../tungsten-satori/prelude/dyadic/pair_quantifiers.sat)
gives one x that forces the rule at every positive scale.
[`qp.locate d f n`](../tungsten-satori/prelude/dyadic/pair_sample.sat)
encloses a first rate within width 2⁻ⁿ for satisfiable rules. Check
the result with `qp.accept d f` before using it. The certificate
isolates x. Further tests at x can have different witnesses y.
To reuse both rates, keep an [exact pair](#exact-pairs-of-wire-rates).

For two expressions a and b, [`db.pair_strict d a b`](../tungsten-satori/prelude/dyadic/pair_strict.sat)
is equivalent to a concrete gain T·a + 1 ≤ T·b for some tensor T.
`db.pair_tight d a b` means weak order with a tie. For example,
2 ≤ xy is tight at arity zero. [Strict tests](../tungsten-satori/spec/dyadic_pair_strict_spec.sat) ·
[Rule tests](../tungsten-satori/spec/dyadic_pair_formula_spec.sat) ·
[Conditional tests](../tungsten-satori/spec/dyadic_pair_quantifiers_spec.sat)

### Exact pairs of wire rates

The rule below asks for x² = 2 and y² = x. The two positive rates
are √2 and ⁴√2. Both make sense at arity one. Their product is less
than 2, so arity zero rules them out.

```text
import dyadic_pair_scan

-> example.x : sc.Expr := sc_arg 0
-> example.y : sc.Expr := sc_arg 1
-> example.two : sc.Expr := sc_sum sc_one sc_one
-> example.xx : sc.Expr := sc_product example.x example.x
-> example.yy : sc.Expr := sc_product example.y example.y
-> example.f : qp.Rule := qp_and (qp_eq example.xx example.two) (qp_eq example.yy example.x)
-> example.c : tf.Point := qp.witness 1 example.f 6 6
-> example.diag : qp.Rule := qp_eq example.y example.x

#eval qp.verify 1 example.f example.c
#eval qp.test example.c (qp_eq (sc_product example.yy example.yy) example.two)
#eval qp.can 1 example.c.a example.diag
#eval qp.test example.c example.diag
#eval qp.solve 0 example.f 0

+ example.exists : qp.sat 1 example.f
  apply (qp.witness_iff 1 example.f).mpr
  exact ⟨example.c,by decide⟩
```

The first two results are `True`. The certificate passes and the same
pair satisfies y⁴ = 2. The next two results are `True` and `False`.
The diagonal is possible at this x, but the chosen y differs from x.
The final `False` rules out the original conjunction at arity zero.

| Operation | Meaning |
| --- | --- |
| [`qp.witness d f n m`](../tungsten-satori/prelude/dyadic/pair_tower.sat) | Search with n bisections in x and m in y. |
| `qp.verify d f c` | Check both roots, the rate region and f. An unsuccessful check at a given depth leaves existence open. |
| `qp.test c g` | After verification, test g at the same pair. `qp.add_rule` gives the conjunction. |
| `tf.zoom c n m` | Subdivide the certified intervals n and m more times. Every rule keeps its truth value. |
| [`qp.can d a g` and `qp.must d a g`](../tungsten-satori/prelude/dyadic/pair_scan.sat) | At a known first root in [1,2], test some or every extension. |
| `qp.check_first d f a` | Check the first certificate, its bounds and existence of an extension. |
| `qp.finish d f a m` | Keep a fixed and isolate a compatible second root. Check the result with `qp.verify`. |

`qp.verified` gives **one valuation** for a checked pair and all
positive scales. `qp.track_pair` proves that for a satisfiable rule
all sufficiently deep searches enclose one fixed pair with widths
2⁻ⁿ and 2⁻ᵐ. Refinement of an already verified pair needs no minimum
depth. See the [exact pair tests](../tungsten-satori/spec/dyadic_pair_tower_spec.sat).

### Searching individual algebraic roots

[`tf.find`](../tungsten-satori/prelude/tower_rectangle.sat) searches
a closed rectangle. A certificate stores a polynomial in x and an
interval, followed by a polynomial in y with coefficients in x and
a second interval. Each interval must isolate one **distinct** root
including endpoints. The second polynomial must remain nonzero after
substitution of the first root.

When a rule implies a nonzero polynomial equation in x,
[`tf.sweep`](../tungsten-satori/prelude/tower_scan.sat) can try the
roots individually. Here x² = 2 has two roots on [−2,2]. Only the
positive one admits y² = x with y in [1,2].

```text
import tower_scan
import tower_zoom

-> example.box : tf.Rect := tf.Rect.mk (-2) 2 1 2
-> example.eq : fq.Form := fq_and (fq_eq [[-2,0,1]]) (fq_eq [[0,-1],[],[1]])
-> example.a : alg.Root := alg.Root.mk [-2,0,1] 0 2
-> example.z : tf.Point := tf.lift example.box example.eq example.a 3

#eval tf.sweep example.box example.eq 0
#eval tf.sweep example.box example.eq 1
#eval tf.verify example.box example.eq example.z
#eval tf.verify example.box example.eq (tf.zoom example.z 5 2)
```

The first search returns `alg_more`. One split gives
`alg_hit` with the polynomial x²−2 on [0,2]. Lifting this root
and refining the resulting pair both pass verification.

Use `qp.scan d f n` for the corresponding spectral search. A hit
gives the least feasible x and can be passed to `qp.finish`.
`alg_none` rules out all solutions. `alg_more` is inconclusive.
The [root search](../tungsten-satori/prelude/algebraic_scan_mesh.sat)
eventually resolves whenever the extracted polynomial is nonzero.
`tf.solve` and `qp.solve` fall back to general decisions on
`alg_more`, including when there is no usable equation. Projection and
sign computations can grow rapidly in either degree or formula size.
[Examples with several roots](../tungsten-satori/spec/dyadic_pair_scan_spec.sat)

### Counting attainable rates

Restrict each wire rate to 1 or 2. For positive arity the four
corners of the square are possible. At arity zero the bound xy ≥ 2
excludes (1,1). With x fixed at 1 only y = 2 remains.

```text
import dyadic_wire_count
import dyadic_column_count

-> count.x : sc.Expr := sc_arg 0
-> count.y : sc.Expr := sc_arg 1
-> count.two : sc.Expr := sc_sum sc_one sc_one
-> count.ends (z : sc.Expr) : qp.Rule := qp_or (qp_eq z sc_one) (qp_eq z count.two)
-> count.f : qp.Rule := qp_and (count.ends count.x) (count.ends count.y)
-> count.one : alg.Root := alg.Root.mk [-1,1] 1 1

#eval qp.count 1 count.f 0
#eval qp.count 1 count.f 1
#eval qp.count 0 count.f 1
#eval qp.extensions 0 count.one count.f
#eval qw.count 1 (qw_lt count.x count.two)

+ count.three (s : ℝ) (hs : 0 < s) : fc.size (qp.attained 0 s count.f) 3
  apply (qp.count_iff 0 s hs count.f 3).mp
  exact ⟨1,by decide⟩
```

The answers are `fc_more`, `fc_exact 4`, `fc_exact 3`, `fc_exact 1`
and `fc_infinite`. The final query counts old wire rates below 2.
At positive arity they fill [1,2).

| Query | What it counts |
| --- | --- |
| [`qw.count d f`](../tungsten-satori/prelude/dyadic/wire_count.sat) | Old wire rates realized by spectral points satisfying f. |
| [`qp.count d f n`](../tungsten-satori/prelude/dyadic/rate_count.sat) | Ordered rate pairs for a single point satisfying all of f. The first coordinate gets n levels of bisection. |
| [`qp.first_count d f`](../tungsten-satori/prelude/dyadic/column_count.sat) | First rates admitting at least one extension, counted once apiece. |
| `qp.extensions d a f` | Compatible second rates at the first rate certified by a. Supply a valid root in [1,2]. |

Each of these interpretations holds at **every positive scale**.
The counts identify points agreeing on the specified rates. Infinitely
many rates imply infinitely many points. A count of one fixes the
rates only. With a verified pair and a count of one,
[`qp.forced_all`](../tungsten-satori/prelude/dyadic/rate_rigidity.sat)
reduces a further rule on all matching points to a single `qp.test`.

More generally, suppose f has m attainable pairs and f ∧ g has k,
both finite. Then [`qp.difference`](../tungsten-satori/prelude/dyadic/rule_count.sat)
gives m−k pairs violating g. `qp.same_count` proves that m = k exactly
when all points satisfying f also satisfy g. A strict drop proves
there is a counterexample. [Worked proofs](../tungsten-satori/spec/dyadic_rule_count_spec.sat)

### Counting real solutions

For a polynomial in one variable, list coefficients from constant
term upward. For a polynomial in y, each coefficient is a polynomial
in x. On the square below, x⁴−x² = 0 has three distinct roots
including the double root 0. The equation y²−1 = 0 doubles the count.

```text
import rectangle_count

-> count.box : tf.Rect := tf.Rect.mk (-1) 1 (-1) 1
-> count.grid : fq.Form := fq_and (fq_eq [[0,0,-1,0,1]]) (fq_eq [[-1],[],[1]])

#eval qf.count (-2) 2 (qf_eq [4,0,-4,0,1])
#eval tf.card count.box count.grid 1
#eval tf.card count.box count.grid 2
#eval tf.card count.box (fq_eq [[0,1],[1]]) 0
```

The first query counts the two roots of (x²−2)². One split leaves
unresolved x roots in the grid and returns `fc_more`. Two splits
give `fc_exact 6`. The final line y = −x gives `fc_infinite`.

* [`qf.count l h f`](../tungsten-satori/prelude/sign_cardinality.sat)
  counts solutions in [l,h]. [`tf.count a l h f`](../tungsten-satori/prelude/tower_count.sat)
  does the same in y at a certified x. Both resolve without a depth.
* [`tf.card r f n`](../tungsten-satori/prelude/rectangle_count.sat)
  and `qp.count` may return `fc_more`. Increase n and retry.
  Every sufficiently large depth resolves. Once resolved, the answer
  [stays fixed](../tungsten-satori/prelude/count_refinement.sat).
  Projection and sign computations can still be expensive.
* [`fc.size P m`](../tungsten-satori/prelude/finite/count.sat)
  witnesses m with a list containing each solution once and no
  other entries. Its real-valued length is the cast of a natural
  number. [`fc.finite_iff`](../tungsten-satori/prelude/finite/count_algebra.sat)
  relates this to the ordinary finite-cover definition.

### Selecting by index

[`qw.select d f i n`](../tungsten-satori/prelude/dyadic/wire_select.sat)
looks for a rate satisfying f with exactly i distinct smaller rates
satisfying f. The index starts at zero. The final argument limits
bisection depth.

```text
import dyadic_wire_select

-> choose.x : sc.Expr := sc_arg 0
-> choose.xx : sc.Expr := sc_product choose.x choose.x
-> choose.two : sc.Expr := sc_sum sc_one sc_one
-> choose.f : qw.Rule := qw_or (qw_eq choose.x sc_one) (qw_eq choose.xx choose.two)

#eval qw.select 1 choose.f 1 1
#eval qw.select 1 choose.f 1 2
#eval qw.select 1 choose.f 2 2
#eval qw.select 1 (qw_lt sc_one choose.x) 0 1

+ choose.second : qw.select 1 choose.f 1 2 = alg_hit (alg.Root.mk [2,-2,-1,1] (5/4) (3/2))
  decide
```

The first result is `alg_more`. The next is `alg_hit` at the root
√2 of (1−x)(2−x²) in [5/4,3/2]. Index 2 gives `alg_none` because
there are only two rates. The final result is also `alg_none`.
The interval (1,2] contains infinitely many rates and has no minimum.

* [`qf.select l h f i n`](../tungsten-satori/prelude/sign_select.sat)
  works directly on a sign formula. For a fixed formula and interval
  one sufficiently large depth settles every index. A resolved answer,
  including its isolating interval, stays fixed as depth increases.
* [`qf.prefix l h f a`](../tungsten-satori/prelude/sign_prefix.sat)
  counts solutions below a certified real algebraic threshold, whether
  or not the threshold itself is a solution.
* `qw.selected` gives a single valuation with the selected rate and
  index at every positive scale. [Worked proofs](../tungsten-satori/spec/dyadic_wire_select_spec.sat)

### Enumerating joint rates

Use [`qp.enumerate d f n m`](../tungsten-satori/prelude/dyadic/pair_listing.sat)
to list distinct attainable **pairs** in increasing x, breaking ties by
increasing y. The depths n and m limit bisection in x and y separately.
At any positive scale, each pair is realized by at least one spectral
point. Several points may have the same rates.

| Enumeration | Selection by zero-based index i |
| --- | --- |
| `lx_list cs` | `lx_hit c` at a valid index, `lx_end` beyond the list |
| `lx_more` | `lx_wait` means more subdivision is needed |
| `lx_infinite` | `lx_many` reports an infinite set and leaves individual ranks open |

`qp.enumerate_eventual` guarantees a depth that suffices for both
axes. `qp.enumerate_stable` proves that any two resolved runs give
the same result, including their brackets. To avoid running the
search again, use `lx.nth cs i` on a finished list.

Here is the corner example at arity zero. The four queries return
`lx_more`, `fc_exact 3`, a certificate for (2,1) and `lx_many`.
The third query selects index 1 from (1,2), (2,1), (2,2).
The last query allows the whole diagonal at arity one.

```text
import dyadic_listing_check

-> listdemo.x : sc.Expr := sc_arg 0
-> listdemo.y : sc.Expr := sc_arg 1
-> listdemo.two : sc.Expr := sc_sum sc_one sc_one
-> listdemo.ends (z : sc.Expr) : qp.Rule := qp_or (qp_eq z sc_one) (qp_eq z listdemo.two)
-> listdemo.f : qp.Rule := qp_and (listdemo.ends listdemo.x) (listdemo.ends listdemo.y)
-> listdemo.diag : qp.Rule := qp_eq listdemo.x listdemo.y
-> listdemo.one : alg.Root := alg.Root.mk [-1,1] 1 1
-> listdemo.hi : alg.Root := alg.Root.mk [-2,1] 2 2
-> listdemo.low : tf.Root := tf.Root.mk [[-1],[1]] 1 1
-> listdemo.rate_two : tf.Root := tf.Root.mk [[-2],[1]] 2 2
-> listdemo.b : tf.Point := tf.Point.mk listdemo.one listdemo.rate_two
-> listdemo.c : tf.Point := tf.Point.mk listdemo.hi listdemo.low
-> listdemo.d : tf.Point := tf.Point.mk listdemo.hi listdemo.rate_two

#eval qp.enumerate 0 listdemo.f 0 1
#eval lx.count (qp.enumerate 0 listdemo.f 1 1)
#eval qp.select 0 listdemo.f 1 1 1
#eval qp.select 1 listdemo.diag 0 0 0

-> listdemo.cs : list tf.Point := [listdemo.b,listdemo.c,listdemo.d]

+ listdemo.check : qp.accept_list 0 listdemo.f 1 listdemo.cs
  decide

+ listdemo.diagonal : qp.filter listdemo.diag listdemo.cs = [listdemo.d]
  decide

+ listdemo.only (s : ℝ) (hs : 0 < s) :
    qp.listed 0 s (qp_and listdemo.f listdemo.diag) [listdemo.d]
  have g := ((qp.accept_list_iff 0 s hs listdemo.f 1 _).mp listdemo.check).2
  rw [←listdemo.diagonal]; exact qp.filter_ok 0 s hs listdemo.f listdemo.diag _ g
```

The example supplies singleton brackets even though the enumerator
uses wider intervals. [`qp.accept_list`](../tungsten-satori/prelude/dyadic/listing_check.sat)
verifies each pair, compares neighbors and requires the independent
`qp.count` to match the length. A failed check can indicate that
`qp.count` still needs more depth. Once the count resolves, acceptance
is equivalent to `qp.listed`. The final proof filters the verified
list without any further subdivision. `qp.filter_all` characterizes
implication by unchanged length.

* [`qp.selected`](../tungsten-satori/prelude/dyadic/pair_listing.sat)
  gives one valuation for every positive scale. Exactly i distinct
  pairs precede the selected value. Further rules tested on its
  certificate hold exactly when they hold at the resulting point.
* [`tf.lex`](../tungsten-satori/prelude/tower_order.sat) compares
  two valid triangular certificates even when brackets overlap and
  roots repeat. When first coordinates agree, a signed query ending
  at the certified y orders the second roots.
  [Examples](../tungsten-satori/spec/tower_order_spec.sat)

#### Minimum of a possibly infinite set

Use [`qp.minimum d f n m`](../tungsten-satori/prelude/dyadic/pair_minimum.sat)
to decide whether there is a lexicographically least pair, including
when `qp.select` returns `lx_many`. The depths again govern x and y.

```text
import dyadic_pair_minimum

-> mindemo.x : sc.Expr := sc_arg 0
-> mindemo.y : sc.Expr := sc_arg 1
-> mindemo.all : qp.Rule := qp_eq sc_one sc_one
-> mindemo.edge : qp.Rule := qp_and (qp_eq mindemo.x sc_one) (qp_lt sc_one mindemo.y)
-> mindemo.unit : qp.Rule := qp_and (qp_eq mindemo.x sc_one) (qp_eq mindemo.y sc_one)

#eval qp.minimum 1 mindemo.all 1 1
#eval qp.minimum 1 mindemo.all 2 2
#eval qp.minimum 1 mindemo.edge 0 2
#eval qp.minimum 0 mindemo.unit 0 0

+ mindemo.no_least (s : ℝ) (hs : 0 < s) :
    (∃ z, qp.attained 1 s mindemo.edge z) ∧ ¬∃ z, lx.rank (qp.attained 1 s mindemo.edge) 0 z
  exact (qp.no_minimum_iff 1 s hs mindemo.edge).mp ⟨0,2,by decide⟩
```

The first two answers are `lm_more` and `lm_hit` at (1,1).
The edge x = 1, y > 1 gives `lm_no_min`. It has a least first
coordinate, yet every allowed second coordinate has a smaller one.
At arity zero the singleton (1,1) is excluded, so the final query
gives `lm_empty`.

`qp.minimum_eventual` guarantees resolution. A hit can have narrower
brackets at greater depths. Its value is unique by `lx.rank_unique`.
`qp.minimized` realizes it with one valuation at every positive scale.
[`tf.minimum`](../tungsten-satori/prelude/rectangle_minimum.sat) works
directly on a rectangle and a polynomial sign formula.

#### Natural ranks in infinite sets

For a zero-based index i, [`qp.ordinal d f i n m`](../tungsten-satori/prelude/dyadic/pair_ordinal.sat)
looks for a pair with exactly i smaller pairs in lexicographic order.
It works even when `qp.select` reports `lx_many`. A hit carries a
certificate. `lx_end` rules out this index and every larger natural
index. `lx_wait` means the search needs more subdivision.

Use `qp.prefix d f n m` to compute all such pairs once, then `lx.nth cs i`
on the resulting `lx_list cs`. The search may return `lx_more` at
insufficient depths. The prefix is always finite. It can be empty on a
nonempty set, as happens for x = 1 and y > 1 at positive arity.
`qp.prefix_eventual` proves a single depth bound suffices for every index.
`qp.ordinal_selected` realizes each hit by one valuation for all positive
scales.

[`qp.position d f c n m`](../tungsten-satori/prelude/dyadic/inverse_rank.sat)
accepts another certificate c for the same pair, even with different
polynomials and overlapping brackets. `qp.roundtrip` recovers the index
of a hit. To reuse a computed prefix a, call
`lp.position (qp.verify d f) c a` with the same d and f.

| Result | Meaning |
| --- | --- |
| `lp_invalid` | The certificate fails verification for this rule and arity. |
| `lp_valid fc_more` | The point verifies and the prefix is pending. |
| `lp_valid (fc_exact i)` | Exactly i distinct pairs precede the point. |
| `lp_valid fc_infinite` | Infinitely many pairs precede the point. |

For example, restrict x to 1 or 2 using `qp.ends`. At arity zero the
product constraint xy ≥ 2 forces y = 2 in the first column and allows
all y in [1,2] in the second. Only (1,2) and (2,1) have natural ranks.
At positive arity both columns are full. Only (1,1) has a natural rank.

```text
import dyadic_endpoint_search

-> ranks.any : qp.Rule := qp_eq sc_one sc_one
-> ranks.point (x y : ℝ) : tf.Point :=
  tf.Point.mk (alg.Root.mk [-x,1] 1 2) (tf.Root.mk [[-y],[1]] 1 2)

#eval lx.count (qp.edge_prefix ranks.any 1 2)
#eval qp.edge_position ranks.any (ranks.point 1 1) 1 2
#eval qp.edge_position ranks.any (ranks.point 2 1) 1 2
#eval qp.edge_position ranks.any (ranks.point 2 2) 1 2
#eval qp.ordinal 1 qp.ends 1 1 2
#eval qp.position 1 qp.ends (ranks.point 1 1) 1 2
```

The first four answers are `fc_exact 2`, `lp_invalid`,
`lp_valid (fc_exact 1)` and `lp_valid fc_infinite`. The last two are
`lx_end` and `lp_valid (fc_exact 0)`.
[`qp.edge_prefix f`](../tungsten-satori/prelude/dyadic/endpoint_search.sat)
specializes the search for `qp_and qp.ends f` at arity zero. It checks
the equivalent equation (x−2)(y−2) = 0 during search and preserves
verification against the original constraints. This can avoid expensive
repeated factors. The general existence of a sufficient subdivision
depth does not bound evaluator work.

For arbitrary Boolean polynomial sign formulas in a rectangle, use
[`tf.prefix` and `tf.ordinal`](../tungsten-satori/prelude/rectangle_ordinal.sat)
and [`tf.position`](../tungsten-satori/prelude/rectangle_inverse_rank.sat)
with a rectangle in place of d. See the [mixed-column proofs](../tungsten-satori/spec/rectangle_ordinal_spec.sat),
[rate tests](../tungsten-satori/spec/dyadic_pair_ordinal_spec.sat) and
[arity-zero proof](../tungsten-satori/spec/dyadic_endpoint_search_spec.sat).

#### Dimension of joint rate sets

Use [`qp.dimension d f`](../tungsten-satori/prelude/dyadic/dimension.sat)
to distinguish a finite set of rate pairs, a curve and a region with
interior. The classifier uses no subdivision depth. Its result concerns
distinct ordered pairs, so different spectral points giving the same
two rates count once.

| Answer | Meaning proved by `qp.dimension_iff` at every positive scale |
| --- | --- |
| `pg_empty` | No pair satisfies the rule. |
| `pg_finite` | There are finitely many pairs and at least one. |
| `pg_curve` | The set is infinite and one nonzero polynomial vanishes on all of it. The first projection or some vertical fiber contains an interval. |
| `pg_open` | The set contains a nonempty open rectangle. |

The curve case can include isolated points or several components.
The whole set need not be open for `pg_open`. Each pair in the
classification admits one valuation for all positive scales, by
`qp.dimension_uniform`. The valuation may vary with the pair.

```text
import dyadic_dimension

-> area.x : sc.Expr := sc_arg 0
-> area.y : sc.Expr := sc_arg 1
-> area.left : qp.Rule := qp_eq area.x sc_one
-> area.diag : qp.Rule := qp_eq area.x area.y
-> area.below : qp.Rule := qp_lt (sc_product area.x area.y) (sc_sum sc_one sc_one)

#eval qp.dimension 0 area.left
#eval qp.dimension 1 area.left
#eval qp.wide_count 1 area.left
#eval qp.dimension 1 area.diag
#eval qp.wide_count 1 area.diag
#eval qp.dimension 0 area.below
#eval qp.dimension 1 area.below
```

The first two answers are `pg_finite` and `pg_curve`. At arity zero,
x = 1 forces y = 2. At positive arity, x = 1 leaves y free in [1,2].
The third answer, `fc_exact 1`, counts columns with infinitely many
solutions. The diagonal returns `pg_curve` and `fc_exact 0`. Every
vertical line meets it at most once. Finally xy < 2 gives `pg_empty`
and `pg_open` at the two arities.

* `qp.infinite d f` decides infinitude of the pair set.
  `qp.wide_rule d f` is a univariate sign formula on [1,2] for the
  first rates with infinitely many extensions. `qp.wide_count d f`
  returns `fc_exact m` or `fc_infinite`. The latter is equivalent to
  `qp.interior d f` by `qp.wide_infinite` and `qp.interior_iff`.
* To certify interior, check a tower point with `tf.verify qp.square
  (pg.core (qp.constrained d f)) c`. The strict core keeps every
  strict inequality and replaces each equality by the result of testing
  all its coefficients for zero. A witness on the edge suffices.
  `qp.interior_cert` proves completeness. When interior fails,
  `pg.envelope qp.square (qp.constrained d f)` gives polynomial rows
  in ascending powers of y with coefficients in ascending powers of x.
* For [general rectangles](../tungsten-satori/prelude/rectangle_dimension.sat),
  use `tf.dimension r f`, `tf.many_pairs r f`, `tf.interior r f`
  and `tf.wide_count r f`. For an [admissible rational band](../tungsten-satori/prelude/band_fiber_projection.sat),
  use `qf.count w.l w.h (rb.wide_formula w f)`. The strict width
  test excludes every collapsed column.

Exact elimination can still exceed the evaluator budget on large
formulas. See the [rectangle tests](../tungsten-satori/spec/rectangle_dimension_spec.sat)
and [rate tests](../tungsten-satori/spec/dyadic_dimension_spec.sat).

#### Comparing spectral rules

What changes if x < y is replaced by x ≤ y? The rules differ on the
diagonal. Every further restriction gives the same answer to the
interior question, but restricting to x = y gives different answers
to the infinitude question.

[`qp.distance d f g`](../tungsten-satori/prelude/dyadic/difference.sat)
classifies the attainable rate pairs where exactly one rule holds.
Use `qp.agrees d f g t` to ask whether the change preserves a test.

| Test t | Permitted disagreement | Preserved under every restriction |
| --- | --- | --- |
| `pg_some` | None | Existence of a solution |
| `pg_many` | Finitely many pairs | Infinitude of the set |
| `pg_area` | A subset of the zero set of a nonzero polynomial | Existence of an open rectangle |

[`qp.substitute_iff`](../tungsten-satori/prelude/dyadic/rewrites.sat)
proves both directions. For `pg_area`, `qp.exception d f g` supplies
the polynomial when the test passes. `qp.off_curve` proves agreement
away from its zeros, simultaneously for all positive scales. The
distance concerns distinct pairs of rates. A single exceptional pair
may come from many spectral points.

```text
import dyadic_rewrites
import band_fast_dimension

+ rwtest.fast (d : ℕ) (f : qp.Rule) :
    rb.quick (db.wire_band d) (qp.form f) = qp.dimension d f
  rw [rb.quick_eq _ (db.wire_domain d),rb.rank_eq _ (db.wire_domain d),qp.dim_rect,tf.rank_eq]
  exact pg.rank_change _ _ (qp.band_pairs d f)

-> rwtest.x : sc.Expr := sc_arg 0
-> rwtest.y : sc.Expr := sc_arg 1
-> rwtest.lt : qp.Rule := qp_lt rwtest.x rwtest.y
-> rwtest.gt : qp.Rule := qp_lt rwtest.y rwtest.x
-> rwtest.le : qp.Rule := qp_not rwtest.gt
-> rwtest.eq : qp.Rule := qp_eq rwtest.x rwtest.y
-> rwtest.left : qp.Rule := qp_eq rwtest.x sc_one
-> rwtest.none : qp.Rule := qp_lt sc_one sc_one

#eval qp.distance 1 rwtest.lt rwtest.le
#eval qp.agrees 1 rwtest.lt rwtest.le pg_area
#eval qp.agrees 1 rwtest.lt rwtest.le pg_many
#eval qp.split_dim 1 (qp_and rwtest.eq rwtest.lt)
#eval qp.split_dim 1 (qp_and rwtest.eq rwtest.le)
#eval qp.distance 0 rwtest.left rwtest.none
#eval qp.distance 1 rwtest.left rwtest.none
#eval rb.quick (db.wire_band 0) (qp.form rwtest.gt)
```

The first three answers are `pg_curve`, `True` and `False`. Restricting
both rules to the diagonal gives `pg_empty` and `pg_curve`. Comparing
x = 1 with a contradiction gives `pg_finite` at arity zero and
`pg_curve` at arity one. The last answer is `pg_open`.

**Choosing a solver.** The [branch solver](../tungsten-satori/prelude/dyadic/branches.sat)
distributes conjunction over alternatives, drops conflicting atoms
and takes the maximum dimension of the surviving branches.
`qp.split_dim d f` agrees with `qp.dimension d f`. The list can grow
exponentially when a conjunction contains many disjunctions.
To count first rates with infinitely many extensions, use
`qf.count 1 2 (qp.split_columns d f)`. Its union of column formulas
counts each distinct first rate once, even when branches overlap.

For arbitrary sign formulas on a closed rectangle use
[`tf.distance`](../tungsten-satori/prelude/rectangle_difference.sat)
and `tf.split_dim`. The corresponding band operations are
[`rb.distance` and `rb.split_dim`](../tungsten-satori/prelude/band_branches.sat).
Their theorems require `rb.admissible w`.
[`rb.quick`](../tungsten-satori/prelude/band_fast_dimension.sat)
trims zero coefficients and checks interior in rectangular coordinates.
If the entire band has zero width, it rejects interior even when
every parameter value is allowed. For a certificate use
[`rb.room_cert` and `rb.room_find`](../tungsten-satori/prelude/band_pull_interior.sat).
A failed search at one finite depth does not rule out interior.

#### Diagnosing a failed rewrite

Use [`qp.diagnose d f g t n`](../tungsten-satori/prelude/dyadic/diagnosis.sat)
to ask for a counterexample at refinement depth `n`. In the comparison
above the extra points belong to the rule on the right. The midpoint
of the diagonal works for the infinitude test.

```text
import dyadic_diagnosis

-> exr.x : sc.Expr := sc_arg 0
-> exr.y : sc.Expr := sc_arg 1
-> exr.lt : qp.Rule := qp_lt exr.x exr.y
-> exr.le : qp.Rule := qp_not (qp_lt exr.y exr.x)
-> exr.diag : qp.Conflict := qp.Conflict.mk qp_right (ev.Proof.mk ev_x (ev.pin (3/2) (3/2)))

#eval qp.diagnose 1 exr.lt exr.le pg_area 0
#eval qp.diagnose 1 exr.lt exr.le pg_many 0 = qp_conflict exr.diag
#eval qp.confirm 1 exr.lt exr.le pg_many exr.diag
#eval qp.confirm 1 exr.le exr.lt pg_many exr.diag
#eval qp.test exr.diag.proof.point (qp_eq exr.x exr.y)
#eval qp.test exr.diag.proof.point exr.lt
```

The six results are `qp_agree`, `True`, `True`, `False`, `True`, `False`.
Reversing the two inputs invalidates the recorded direction. The
last two queries test other rules on the same isolated pair.

| Result | What it proves |
| --- | --- |
| `qp_agree` | Substitution preserves test `t` under every common restriction. |
| `qp_conflict c` | [`qp.confirm d f g t c`](../tungsten-satori/prelude/dyadic/conflict.sat) accepts the supplied direction, mode and two algebraic roots. |
| `qp_pending` | The rewrite fails this test. Search has yet to certify a pair. Increase `n`. |

Theorems `qp.correct_at` and `qp.diagnose_complete` cover all three
results. Every failure eventually produces a certificate at all
sufficiently high depths. There is no uniform depth or time bound.

**Reading a certificate.** With `s = c.side`, `qp.keep f g s` holds
and `qp.lose f g s` fails. Intersect both inputs with
`qp.context f g s` and the retained rule still passes the
size test while the other has no solutions. `qp.counterexample`
provides one valuation for every positive spectral scale. The
algebraic values in `c.proof.point` are rates. Use `qp.test` to
ask further questions about that pair.

| Mode | Test | Evidence near the point |
| --- | --- | --- |
| `ev_point` | `pg_some` | A satisfying pair |
| `ev_x` | `pg_many` | Nearby first coordinates admit solutions, possibly with different second coordinates |
| `ev_y` | `pg_many` | An interval in the same column |
| `ev_box` | `pg_area` | A neighborhood of solutions clipped to a rectangle of positive width and height |

For a single rule use [`qp.exhibit` and `qp.evidence`](../tungsten-satori/prelude/dyadic/evidence.sat).
For general rectangles, [`ev.find`](../tungsten-satori/prelude/rectangle_replay.sat)
takes the rectangle, formula, first projection, test and depth.
Use [`ev.check`](../tungsten-satori/prelude/rectangle_location.sat)
with the same inputs and the returned certificate in place of depth.
The soundness theorem requires `tf.Projects`. Use `pg.project r f` with
`pg.project_at r f` for the standard projection. [`ev.quick`](../tungsten-satori/prelude/rectangle_probe.sat)
also accepts point hints before the depth argument. A miss uses
the full search.

#### Automatic nonlinear projection

Use [`nx.project r f`](../tungsten-satori/prelude/section_projection_plan.sat)
when the second variable appears in a quadratic or through a power.
For instance, y² = x has a solution for every x in [1,2]. The planner
produces `qf_eq []`, the always-true projection. Add x² = 2 to pick out
the pair (√2, ⁴√2). The following example searches for that point and
then reuses its two roots as evidence for the whole graph.

```text
import planned_diagnosis

-> nxd.x : sc.Expr := sc_arg 0
-> nxd.y : sc.Expr := sc_arg 1
-> nxd.two : sc.Expr := sc_sum sc_one sc_one
-> nxd.graph : qp.Rule := qp_eq (sc_product nxd.y nxd.y) nxd.x
-> nxd.cut : qp.Rule := qp_eq (sc_product nxd.x nxd.x) nxd.two
-> nxd.both : qp.Rule := qp_and nxd.cut nxd.graph
-> nxd.none : qp.Rule := qp_lt sc_one sc_one
-> nxd.p : ev.Proof := nx.exhibit 1 nxd.both pg_some 2
-> nxd.c : qp.Conflict := qp.Conflict.mk qp_left (ev.Proof.mk ev_x nxd.p.point)

#eval nx.project qp.square (qp.target 1 nxd.graph)
#eval nx.dimension qp.square (qp.target 1 nxd.graph)
#eval nx.evidence 1 nxd.both pg_some nxd.p
#eval nx.evidence 0 nxd.both pg_some nxd.p
#eval nx.confirm 1 nxd.graph nxd.none pg_many nxd.c
#eval nx.diagnose 1 nxd.graph nxd.none pg_area 0
```

The results are `qf_eq []`, `pg_curve`, `True`, `False`, `True` and
`qp_agree`. Arity zero requires xy ≥ 2, which excludes this point.
At arity one the graph has infinitely many pairs and empty interior.

| Task | Entry point |
| --- | --- |
| Project or decide a rectangle formula | `nx.project r f`, `nx.sat r f` |
| Run one size test or get the full classification | [`nx.flag r f t`, `nx.dimension r f`](../tungsten-satori/prelude/planned_dimension.sat) |
| Find and verify rectangle evidence | [`nx.find r f t hints n`, `nx.check r f t c`](../tungsten-satori/prelude/planned_evidence.sat) |
| Test a dyadic rule or get its evidence | [`nx.rule d f t`, `nx.exhibit d f t n`, `nx.evidence d f t c`](../tungsten-satori/prelude/planned_dyadic.sat) |
| Compare rules, diagnose a failure and replay it | [`nx.agrees d f g t`, `nx.diagnose d f g t n`](../tungsten-satori/prelude/planned_diagnosis.sat), `nx.confirm d f g t c` |

**When the planner applies.** On a nonnegative y interval it checks
whether every nonzero exponent belongs to {n, 2n}, using the first
positive exponent with a nonzero coefficient as n. It checks the
compressed section on the powered interval. Quadratic tests use
the endpoint values and, when needed, the interior vertex. A sign
change at the endpoints alone would miss tangencies. Unsupported
sections and conjunctions with two y-dependent sides use general
elimination, which can be expensive.

**Replay compatibility.** Both implementations use `qp.Conflict`.
For `ev_point`, `ev_y` and `ev_box`, `nx.compatible` proves agreement
with `qp.confirm` on each certificate. For `ev_x` the guard depends
on the projection. Use the checker paired with the search that
produced the witness. The two implementations agree on whether
the rewrite is valid at each test level.

#### Power bounds with a common witness

Use [`mx.project`](../tungsten-satori/prelude/shared_planner.sat) when
several conditions on y must hold at once. At x = 3/2, each of
y² = x and xy ≥ 2 has a solution in [1,2], but their solutions are
disjoint. Arity zero imposes the second condition. For y² = x it
restricts the first coordinate to x³ ≥ 4. In particular, selecting
x² = 2 leaves no rate pairs in arity zero.

```text
import dyadic_power_graph
import shared_diagnosis

-> mg.square : qp.Rule := dg.graph 2
-> mg.square_two : qp.Rule := qp_eq (sc_product (sc_arg 0) (sc_arg 0)) (sc_sum sc_one sc_one)
-> mg.cut : qp.Rule := qp_and mg.square_two mg.square
-> mg.none : qp.Rule := qp_lt sc_one sc_one

#eval mp.dimension mx.plan qp.square (qp.target 0 mg.square)
#eval mp.rule mx.plan 0 mg.cut pg_some
#eval mp.rule mx.plan 1 mg.cut pg_some
#eval mp.evidence mx.plan 0 mg.square pg_many (ev.Proof.mk ev_x (ev.pin (16/9) (4/3)))
#eval mp.diagnose mx.plan 0 mg.cut mg.none pg_some 0
```

The results are `pg_curve`, `False`, `True`, `True` and `qp_agree`.
The fourth query checks an interval witness for infinitely many
attained pairs. The last query proves that the restricted graph and
the impossible rule agree under all common restrictions for the
nonemptiness test.

**Projection.** On 0 ≤ u ≤ y ≤ w, a clause can combine equations and
strict inequalities on c(x) + a(x)yⁿ with different positive n.
At a fixed x each condition defines an interval, possibly empty or a
singleton. The [interval theorem](../tungsten-satori/prelude/interval_helly.sat)
reduces a common solution to singleton and pair tests. [Cross powers](../tungsten-satori/prelude/power_overlap.sat)
compare the endpoints exactly. `mx.project_at` proves equivalence
for any Boolean formula in a rectangle, including cases delegated
to the earlier planner. Splitting a formula into clauses may expand
it exponentially.

**Using another projection.** Construct `mp.Plan.mk project` and prove
`mp.valid` by showing `tf.Projects r f (project r f)` for every r and f.
Each function in the table takes the plan as its first argument.

| Task | API |
| --- | --- |
| Decide a rectangle, test size or classify | [`mp.sat`, `mp.flag`, `mp.dimension`](../tungsten-satori/prelude/shared_dimension.sat) |
| Find and replay witnesses | [`mp.find`, `mp.check`](../tungsten-satori/prelude/shared_evidence.sat) |
| Test a spectral rule and obtain evidence | [`mp.rule`, `mp.exhibit`, `mp.evidence`](../tungsten-satori/prelude/shared_dyadic.sat) |
| Compare rules and replay conflicts | [`mp.agrees`, `mp.diagnose`, `mp.confirm`](../tungsten-satori/prelude/shared_diagnosis.sat) |

`mx.valid` covers the common-witness planner, and `mp.sections_valid`
covers the previous projection in `mp.sections`. A witness in mode
`ev_x` refers to the chosen projection guard. Use that plan for replay.
`mp.transport` proves that the second plan eventually finds evidence
for the same side if a change of guard requires a new witness.

**All positive powers.** [`dg.graph n`](../tungsten-satori/prelude/dyadic/power_graph.sat)
expresses yⁿ = x. For n ≥ 1 and positive scale, `dg.first` gives
the condition 1 ≤ x ≤ 2, together with 2ⁿ ≤ xⁿ⁺¹ in arity zero.
`dg.unique` proves uniqueness of y for any such x. `dg.classify`
proves that any valid plan returns `pg_curve` for the full graph
at every arity.

#### Monomial comparisons in logarithmic coordinates

[`mr.dimension`](../tungsten-satori/prelude/monomial_rank.sat) and
[`mr.agrees`](../tungsten-satori/prelude/monomial_agreement.sat) recognize
Boolean combinations of comparisons between monomials with equal
positive coefficients. Both sides may use products and sums of terms
with identical exponents. For example, x + x = (1 + 1)y qualifies,
while x + y = 2 goes to the earlier solver.

```text
import monomial_count

-> demoRay.x : sc.Expr := sc_arg 0
-> demoRay.y : sc.Expr := sc_arg 1
-> demoRay.band : qp.Rule := qp_and (qp_lt (dg.power demoRay.y 2) demoRay.x) (qp_lt demoRay.x (dg.power demoRay.y 3))
-> demoRay.c : ray.Proof := mr.find 0 demoRay.band pg_area

#eval mr.dimension 0 (dg.meet 2 3)
#eval mr.dimension 1 (dg.meet 2 3)
#eval mr.count 0 (qp_or (qp_eq demoRay.x sc_one) (qp_eq demoRay.y sc_one)) 0
#eval mr.count 1 (dg.meet 2 3) 0
#eval mr.distance 0 (dg.graph 2) (dg.graph 3)
#eval mr.dimension 0 demoRay.band
#eval demoRay.c
#eval mr.check 0 demoRay.band pg_area demoRay.c
#eval mr.check 0 demoRay.band pg_area (ray_inner (3/5,4/5))
```

The outputs are `pg_empty`, `pg_finite`, `fc_exact 2`, `fc_exact 1`,
`pg_curve`, `pg_open`,
`ray_inner (2/3, 3/4)`, `True` and `False`. The first two queries
compare intersections of y² = x and y³ = x. Distinct powers meet only
at (1,1), which is attainable exactly at positive arity. The third
query counts the two axial points (1,2) and (2,1) at arity zero.
The fourth counts the single common point at positive arity. The
symmetric difference of the graphs is a curve at every arity. The
last queries use the open region y² < x < y³.

For rates other than (1,1), let t = log x / (log x + log y). In the
example the accepted directions satisfy 2/3 < t < 3/4. The proposed
interval (3/5,4/5) has an accepted midpoint but crosses both
boundaries, so replay rejects it.

| Task | Entry point |
| --- | --- |
| Check the supported syntax | [`mr.ready f`](../tungsten-satori/prelude/monomial_directions.sat) |
| Test nonemptiness, infinitude or interior | `mr.rule d f pg_some`, `mr.rule d f pg_many`, `mr.rule d f pg_area` |
| Count attainable rate pairs | [`mr.count d f n`](../tungsten-satori/prelude/monomial_count.sat) |
| Classify disagreements or test substitution | `mr.distance d f g`, `mr.agrees d f g t` |
| Extract and verify evidence | [`mr.find d f t`, `mr.check d f t c`](../tungsten-satori/prelude/monomial_witness.sat) |
| Verify a disagreement | `mr.confirm d f g t c` checks the symmetric difference |

`mr.find` returns a candidate. Check it with `mr.check`. For recognized
rules, `mr.check_iff` proves the result of this procedure exactly.
A checked certificate determines a rate pair and a single valuation
working at every positive scale by `mr.verified`. A point on an axis
is evidence of infinitude only in positive arity. A full-dimensional
claim requires an open interval free of interior cuts.

For recognized rules, the counter always returns `fc_exact` or
`fc_infinite`, even with n = 0. All finite answers are bounded by two
in arity zero and one in positive arity. For other rules the counter
uses `qp.count` at depth n and may return `fc_more`.

The decision functions fall back to the shared projection plan when
`mr.ready` is false. The direction certificates apply only to recognized
rules. Use `mp.exhibit mx.plan` and `mp.evidence mx.plan` for the general
case. The [power-graph comparison theorems](../tungsten-satori/prelude/power_distance.sat)
cover arbitrary positive integer exponents.

#### Quantifying over arities

`import monomial_arity` gives [reductions for any pair rule](../tungsten-satori/prelude/dyadic/rule_arity.sat).
For a fixed rule f, the rate pairs at arity zero satisfy the extra
bound xy ≥ 2. Every positive arity gives the whole square before
applying f. Thus arity zero gives the intersection over all arities,
and arity one gives the union. These reductions include the rules
handled by the general solver.

| Question | Check | Theorem |
| --- | --- | --- |
| Does test t pass at every arity? | `mr.rule 0 f t` | `mr.all_arities` |
| Does t pass at some arity? | `mr.rule 1 f t` | `mr.some_arity` |
| How many pairs work at every arity? | `mr.count 0 f n` | `mr.count_common` |
| How many pairs work at one or more arities? | `mr.count 1 f n` | `mr.count_combined` |
| Does f hold at all spectral points for every arity and every positive scale? | `mr.valid 1 f` | `mr.universal` |
| Are f and g interchangeable under every common restriction at every arity for t? | `mr.agrees 1 f g t` | `mr.substitute_all` |

For x = 1 or y = 1, the intersection has two pairs and the union
has infinitely many. `mr.common` proves that if every arity passes
a test then the set of pairs common to all arities passes it too.
Each such pair has a realizing valuation at each arity that works
at every positive scale. The valuation can depend on the arity.

For a recognized rule, [`mr.one_certificate`](../tungsten-satori/prelude/monomial_arity.sat)
shows that a single certificate suffices for every arity if the
test passes everywhere. `mr.one_pair` preserves its rate pair and
`mr.one_conflict` does the same for a disagreement. An interior
certificate works unchanged in either direction. For example,
`ray_inner (2/3,3/4)` works at every arity for the band above.

#### Unequal monomial coefficients

[The polygon solver](../tungsten-satori/prelude/log/monomial.sat)
handles Boolean combinations of comparisons such as 2x³ = 3y².
Both coefficients must be positive and can differ. Products and
sums of like terms work as in the direction solver.

```text
import monomial_intersection_count

-> demoLP.x : sc.Expr := sc_arg 0
-> demoLP.y : sc.Expr := sc_arg 1
-> demoLP.three : sc.Expr := sc_sum mlp.two sc_one
-> demoLP.either (z : sc.Expr) : qp.Rule :=
  qp_or (qp_eq (dg.power z 2) mlp.two) (qp_eq (dg.power z 2) demoLP.three)
-> demoLP.grid : qp.Rule := qp_and (demoLP.either demoLP.x) (demoLP.either demoLP.y)
-> demoLP.low : qp.Rule := qp_lt (sc_product mlp.two mlp.xy) demoLP.three
-> demoLP.p : mlp.Line := mlp.Line.mk (sc_product mlp.two (dg.power demoLP.x 3))
  (sc_product demoLP.three (dg.power demoLP.y 2))
-> demoLP.q : mlp.Line := mlp.Line.mk mlp.xy mlp.two

#eval mlp.dimension 0 demoLP.low
#eval mlp.dimension 1 demoLP.low
#eval mlp.count 0 demoLP.grid 0
#eval mlp.count 0 (qp_and demoLP.grid (qp_not (mlp.equation demoLP.q))) 0
#eval mlp.det demoLP.p demoLP.q
#eval mlp.rule 0 (mlp.intersection demoLP.p demoLP.q) pg_some

+ demoLP.point (d : ℕ) :
    qp.simultaneous d (mlp.intersection demoLP.p demoLP.q) (mlp.candidate demoLP.p demoLP.q)
  apply (qp.common _ _).mp
  exact mlp.realize 0 demoLP.p demoLP.q (by decide) (by decide) (by decide) (by decide)
```

These six queries return `pg_empty`, `pg_open`, `fc_exact 4`,
`fc_exact 3`, `5` and `True`. The rule 2xy < 3 is impossible when
arity zero requires xy ≥ 2. In positive arity it has interior.
The grid x²,y² ∈ {2,3} has four pairs. Removing xy = 2 removes
only (√2,√2).

The two equations 2x³ = 3y² and xy = 2 have exponent rows (3,−2)
and (1,1). Their determinant is 5. Solving gives x⁵ = 6 and
y = 2/x. The proof `demoLP.point` realizes the same pair at
every arity. For each arity a single valuation works at every
positive scale.

| Task | API |
| --- | --- |
| Recognize monomial rules | `mlp.ready f` |
| See whether the polygon solver is selected | `mlp.use f` |
| Classify a rule or test its size | `mlp.dimension d f`, `mlp.rule d f t` |
| Count distinct attainable pairs | [`mlp.count d f n`](../tungsten-satori/prelude/log/monomial_count.sat) |
| Check validity and substitution | [`mlp.valid d f`, `mlp.agrees d f g t`, `mlp.distance d f g`](../tungsten-satori/prelude/log/monomial_agreement.sat) |
| Obtain an intersection with nonzero determinant | [`mlp.realize`, `mlp.pin_at`](../tungsten-satori/prelude/monomial_intersection_count.sat) |

These entry points keep the direction sweep when `mr.ready f` holds.
They use the polygon solver for the remaining monomial rules and the
general solver for other inputs such as x + y = 2. If `mlp.ready f`
holds, [`mlp.done`](../tungsten-satori/prelude/log/monomial_count.sat)
guarantees a definitive answer at depth n = 0. An unsupported rule
may still return `fc_more`. A zero determinant disables the explicit
intersection formula. Classification and counting still work.

**Using the elimination library directly.** A row
`fme.Row.mk a b p q c weak` represents
0 < log c + (a−b)u + (p−q)v, with equality allowed when `weak`
holds. Supply c > 0. The raw constructor interprets nonpositive
c as 1. [`mlp.row`](../tungsten-satori/prelude/log/order.sat)
always supplies a positive ratio. `fme.project False rs` eliminates
v from a conjunction of rows. Evaluate its output at (0,u),
since projection shifts u to the second slot. `fme.project True rs`
asks for infinitely many v instead. [`fme.query rs b c`](../tungsten-satori/prelude/log/polygon.sat)
uses b for u and c for v. [`fme.count`](../tungsten-satori/prelude/log/union_count.sat)
takes a list of such conjunctions and counts each point once.

No logarithm or exponential is needed to execute the decisions on
rational coefficients. Converting a Boolean rule to a union of
conjunctions can produce exponentially many branches, and powers
in the exact comparisons can be large.

#### Exact witnesses for monomial rules

Use [`mlp.find`](../tungsten-satori/prelude/log/monomial_witness.sat)
to get a candidate, then [`mlp.check`](../tungsten-satori/prelude/log/rule_replay.sat)
to verify it. You can supply your own certificate. If the test
fails, the producer still returns a value, so always check it.

```text
import log_monomial_conflict

-> demoFW.square (k : ℕ) : qp.Rule := qp_eq (sc_product (sc_arg k) (sc_arg k)) mlp.two
-> demoFW.dot : qp.Rule := qp_and (demoFW.square 0) (demoFW.square 1)
-> demoFW.band : qp.Rule :=
  qp_and (qp_lt mlp.two mlp.xy) (qp_lt mlp.xy (sc_sum mlp.two sc_one))
-> demoFW.r : fw.Root := fw.Root.mk 2 2
-> demoFW.p : fw.Pair := fw.Pair.mk demoFW.r demoFW.r
-> demoFW.w : fw.Cert := fw.Cert.mk demoFW.p demoFW.p demoFW.p

#eval mlp.find 0 demoFW.dot pg_some
#eval mlp.check 0 demoFW.dot pg_some demoFW.w
#eval mlp.check 0 demoFW.dot pg_many demoFW.w
#eval mlp.check 0 demoFW.band pg_some demoFW.w
#eval mlp.check 0 demoFW.band pg_area (mlp.find 0 demoFW.band pg_area)

+ demoFW.shared (d : ℕ) : qp.simultaneous d demoFW.dot (fw.rates demoFW.w)
  exact mlp.one_pair demoFW.dot pg_some demoFW.w (by decide) d
```

The first query gives six copies of `fw.Root.mk 2 2`. A root
`fw.Root.mk a n` represents the rate a^(1/n), with a > 0 and n > 0.
Here both rates are √2. The next four answers are `True`,
`False`, `False`, `True`. The point solves x² = y² = 2. It is
isolated and lies on the excluded boundary of 2 < xy < 3. The
last query extracts and verifies interior samples of the band.

[`fw.Cert.mk xs ys zs`](../tungsten-satori/prelude/log/fiber_certificate.sat)
encodes two first coordinates and two ordinates above each.
Use `fw.Pair.mk lo hi` for each pair. The checker validates all
six roots and tests all four points on a common branch.

| Test | Required separation |
| --- | --- |
| `pg_some` | Repetition is allowed everywhere |
| `pg_many` | Increasing first coordinates or increasing ordinates in both fibers |
| `pg_area` | Increasing first coordinates and increasing ordinates in both fibers |

`mlp.check_iff` proves exactness on rules satisfying `mlp.ready`.
An unsupported rule fails this checker. `mlp.rule` retains its
general fallback. Producing a certificate can expand disjunctions
and generate large powers. Replaying a supplied one follows the
input syntax, without elimination or distribution over branches.
Even a disequality must choose one strict side for all samples.

`mlp.verified` realizes the first sample, `fw.rates w`, with a
single valuation for every positive scale. `mlp.one_pair` at
arity zero gives the same pair at every arity, with a possibly
different valuation at each arity. To exhibit a disagreement
use `mlp.find d (qp.changed f g) t`, then
[`mlp.confirm d f g t w`](../tungsten-satori/prelude/log/monomial_conflict.sat).
`mlp.conflict` produces a spectral point distinguishing the two
rules for each positive scale using that valuation.

#### Refutations and exact classifications

[`mlp.refute`](../tungsten-satori/prelude/log/monomial_refutation.sat)
produces a candidate obstruction. Use `mlp.reject` to replay it.
Here the first query refutes xy < 1 at arity one. The final
theorem proves xy ≥ 1 at every arity and every positive scale.

```text
import log_monomial_laws

-> demoRF.low : qp.Rule := qp_lt mlp.xy sc_one
-> demoRF.hyper : qp.Rule := qp_eq mlp.xy mlp.two
-> demoRF.no : list frc.No := [frc_one (frc_cross (frc_keep 0) (frc_cross 2 4))]

#eval mlp.refute 1 demoRF.low pg_some
#eval mlp.reject 1 demoRF.low pg_some demoRF.no
#eval mlp.reject 1 demoRF.hyper pg_some demoRF.no
#eval frc.grade (mlp.classify 0 demoRF.hyper)
#eval mlp.validate 0 demoRF.hyper (mlp.classify 0 demoRF.hyper)

+ demoRF.lower (d : ℕ) (s : ℝ) (i : 0 < s) (H : db.New → ℝ) (h : spectral.Point (db.Ndata d s) H) :
    qp.holds H (qp_not demoRF.low)
  exact (mlp.all_law (qp_not demoRF.low) (by decide)).mp ⟨demoRF.no,by decide⟩ d s i H h
```

The first output matches `demoRF.no`. The next two are `True`
and `False`. The same certificate fails on xy = 2. The last two
outputs are `pg_curve` and `True`.

**Reading a refutation.** Positions are zero-based within each
compiled conjunction. At positive arity the first four rows are
x ≥ 1, x ≤ 2, y ≥ 1 and y ≤ 2. Arity zero prefixes xy ≥ 2.
In the example, `frc_cross 2 4` combines y ≥ 1 with xy < 1 to
deduce x < 1. The outer step combines that with the retained
bound x ≥ 1, contradicting it. The checker recomputes the
multipliers and strictness from the source rows.

| Task | Produce | Replay | Read after acceptance |
| --- | --- | --- | --- |
| Witness | `mlp.find d f t` | `mlp.check d f t w` | `fw.rates w` |
| Refutation | `mlp.refute d f t` | `mlp.reject d f t ws` | The requested test fails |
| Either answer | `mlp.answer d f t` | [`mlp.review d f t a`](../tungsten-satori/prelude/log/monomial_verdict.sat) | `frc.yes a` |
| Exact class | `mlp.classify d f` | [`mlp.validate d f a`](../tungsten-satori/prelude/log/monomial_class.sat) | `frc.grade a` |

All four checkers require `mlp.ready f`. A failed check alone
does not establish the opposite answer. Negative replay compiles
the Boolean alternatives and checks one obstruction per branch.
It avoids projecting the entire system. To refute `pg_many`,
each branch needs two traces, one for each way it could be infinite.

For raw polygons, [`frc.check rs b c t`](../tungsten-satori/prelude/log/query_refutation.sat)
checks one trace against the original rows. [`frc.core rs t`](../tungsten-satori/prelude/log/trace_core.sat)
lists the at most four referenced rows, including repeats. A
failure of `pg_area` or `pg_many` need not mean the polygon is
empty. [`mlp.rewrite_all`](../tungsten-satori/prelude/log/monomial_laws.sat)
uses a refutation of a symmetric difference at arity one to
justify substitution at all arities.

#### Incremental pruning and three-row conflicts

Use [`mlp.quick`](../tungsten-satori/prelude/log/monomial_prune.sat)
for a size test and `mlp.quick_count` for a count. At arity zero
the constraint xy ≥ 2 immediately eliminates the branch xy < 2.
The remaining branch xy = 2 has infinitely many rate pairs and
empty interior. At positive arity xy < 2 contributes interior.

```text
import log_monomial_prune

-> demoHP.low : qp.Rule := qp_lt mlp.xy mlp.two
-> demoHP.eq : qp.Rule := qp_eq mlp.xy mlp.two
-> demoHP.both : qp.Rule := qp_or demoHP.low demoHP.eq

#eval length (mlp.compile 0 demoHP.both)
#eval length (mlp.prune 0 demoHP.both)
#eval mlp.quick 0 demoHP.both pg_many
#eval mlp.quick 0 demoHP.both pg_area
#eval mlp.quick 1 demoHP.both pg_area
#eval mlp.quick_count 0 demoHP.low 0

+ demoHP.curve (s : ℝ) (hs : 0 < s) : pg.large (qp.attained 0 s demoHP.both) pg_many
  exact (mlp.quick_rates 0 demoHP.both pg_many s hs).mp (by decide)
```

The outputs are `2`, `1`, `True`, `False`, `True` and `fc_exact 0`.
For a rule satisfying `mlp.ready`, `mlp.prune` returns only feasible
conjunctions. Overlaps are allowed. Count distinct pairs with
`mlp.quick_count`, since the number of branches can differ from
the number of pairs. Both public queries fall back to the existing
solver when the rule is outside the monomial fragment.

**Inserting a row.** Given a feasible prefix `rs`, evaluate
[`hp.safe r rs`](../tungsten-satori/prelude/log/insertion.sat).
If it fails, [`hp.explain r rs`](../tungsten-satori/prelude/log/insertion_trace.sat)
returns a conflict which `phx.check (r :: rs)` can verify. The
first index is zero, the incoming constraint. All three indices
refer to this particular branch in its current order. The trace
inside the certificate uses local positions in that triple.
For a branch of unknown feasibility, use `phx.search` or
[`phx.shrink`](../tungsten-satori/prelude/log/helly_shrink.sat)
on a checked ordinary refutation.

**Limits.** [Finite planar Helly](../tungsten-satori/prelude/plane_helly.sat)
works for strict and weak constraints. Three rows suffice for
emptiness, absence of an infinite vertical fiber and absence of
interior. Ruling out infinitely many first coordinates can require
[four rows](../tungsten-satori/prelude/log/helly_sharp.sat).
The incremental compiler tests ordered pairs with repetition at
each insertion. Pruning helps when prefixes become impossible.
An expression with many live alternatives can still grow exponentially.

#### Learning and merging conflicts

Save the contradictions from one search with
[`mlp.cache`](../tungsten-satori/prelude/log/monomial_learn.sat).
[`lcf.merge`](../tungsten-satori/prelude/log/learn_merge.sat)
combines independent caches, dropping invalid and redundant
entries. Use `mlp.cached` or `mlp.cached_count` with the result.

```text
import log_monomial_merge

-> demoLC.low : qp.Rule := qp_lt mlp.xy mlp.two
-> demoLC.tiny : qp.Rule := qp_lt mlp.xy sc_one
-> demoLC.choice : qp.Rule := qp_or demoLC.low demoLC.tiny
-> demoLC.cuts : list lcf.Cut :=
  lcf.merge (mlp.cache 0 demoLC.low []) (mlp.cache 1 demoLC.tiny [])

#eval length demoLC.cuts
#eval ((mlp.learn 0 demoLC.choice demoLC.cuts).book).tests
#eval ((mlp.learn 1 demoLC.choice demoLC.cuts).book).tests
#eval mlp.cached_count 0 demoLC.choice demoLC.cuts 0
#eval mlp.cached 1 demoLC.choice demoLC.cuts pg_area

+ demoLC.area (s : ℝ) (hs : 0 < s) : pg.large (qp.attained 1 s demoLC.choice) pg_area
  exact (mlp.cached_rates 1 demoLC.choice demoLC.cuts pg_area s hs).mp (by decide)
```

The outputs are `2`, `0`, `1`, `fc_exact 0` and `True`. At arity
zero the learned contradiction for xy < 2 uses xy ≥ 2. At arity
one that lower bound is missing, so the solver calls the ordinary
insertion test on xy < 2. The other contradiction, for xy < 1,
uses the lower bounds on x and y that both arities share.

**Cache format.** Each [`lcf.Cut`](../tungsten-satori/prelude/log/learn_cut.sat)
contains three actual rows, possibly repeated, and a trace local
to them. `lcf.check` validates the size, indices, elimination
steps and scalar contradiction. The [row matcher](../tungsten-satori/prelude/log/domination.sat)
compares signed exponents and normalized ratios. It accepts a
tighter bound and distinguishes strict from weak inequalities.
A miss says nothing about feasibility.

**Measuring reuse.** For a monomial rule, `mlp.learn` returns
the surviving branches in `.xs` and the updated cache and
counters in `.book`. The [scan](../tungsten-satori/prelude/log/learn_scan.sat)
increments `hits` when a conflict blocks an insertion and `tests`
when it runs `hp.safe`. These counters exclude lookup, trace
generation and replay costs. Cache matching can add overhead
when branches rarely share conflicts.

The public size and count queries validate imported cuts
and retain the fallback for rules outside `mlp.ready`.
At the lower level, `lcf.hit` assumes a checked cache.
Use `lcf.reject` with untrusted inputs. It replays the cuts
before matching them.

#### Minimum refutations

How many inequalities from a rule suffice to explain a failed
test? [`mlp.minimize`](../tungsten-satori/prelude/log/monomial_minimum.sat)
returns a candidate for each branch. Check the list with
`mlp.min_check` before interpreting its cost. It rejects
unsupported rules and requires one valid minimum certificate
for every branch.

```text
import log_monomial_minimum
import log_min_conflict

-> demoMN.pin : qp.Rule := qp_and (qp_eq (sc_arg 0) sc_one) (qp_eq (sc_arg 1) sc_one)

#eval mlp.min_check 0 demoMN.pin pg_some (mlp.minimize 0 demoMN.pin pg_some)
#eval mnc.cost (mlp.minimize 0 demoMN.pin pg_some)
#eval mnc.cost (mlp.minimize 1 demoMN.pin pg_many)
#eval mnc.cost (mlp.minimize 1 demoMN.pin pg_area)
#eval map mnc.Cert.ids (mlp.minimize 1 demoMN.pin pg_area)

+ demoMN.live : ¬mlp.min_check 1 demoMN.pin pg_some (mlp.minimize 1 demoMN.pin pg_some)
  decide
```

The outputs are `True`, `2`, `2`, `1` and `(0 :: []) :: []`.
The rule fixes both rates to one. At arity zero, xy ≥ 2
makes the pair impossible, but either upper bound alone
allows a solution. At arity one the pair exists. Proving the
region finite takes both upper bounds. One suffices to rule
out a two-dimensional region.

* Positions start at zero in each expanded conjunction of
  `mlp.clauses f False`. An equality contributes two inequalities.
  The arity box stays fixed and costs zero. The trace uses
  positions in the box followed by the selected rows.
* [`mnc.least`](../tungsten-satori/prelude/log/min_total.sat)
  minimizes the sum of row counts with the same branches.
  Each repeated occurrence in a different branch costs another
  row. This leaves the Boolean formula and its expansion fixed.
  A different optimal certificate may select different positions.
* For a single conjunction, use `mnc.search` and `mnc.check`.
  [`mnc.test_bound`](../tungsten-satori/prelude/log/small_core.sat)
  and `mnc.sharp` give exact worst cases of three rows for
  `pg_some`, four for `pg_many` and three for `pg_area`.
  Both traces of a failed infinitude test use the same selection.
  For custom fixed assumptions use `mnc.focus` and `mnc.within`.
* The checker replays smaller subsets to establish optimality.
  This extra work is optional. Use `mlp.reject` for ordinary
  refutations. [`mnc.export`](../tungsten-satori/prelude/log/min_conflict.sat)
  converts a checked `pg_some` result from `mnc.check` to a
  three-slot cache cut with exactly the same distinct rows.

For any positive number of branches, [`mlp.bound_iff`](../tungsten-satori/prelude/log/min_sharp.sat)
proves that multiplying the per-branch bound by the number of
branches gives the least uniform bound. For example, x = y and
xy = 3 pin both rates to √3 inside either arity region. Removing
any one of the four inequalities makes infinitely many pairs
possible. Repeating that branch attains the bound for `pg_many`.
`mlp.min_add` proves additivity under disjunction, including
when the two branches are identical.

#### All minimum explanations

Which inequalities must appear in every minimum refutation?
Take xy < 2 and xy < 1 together. At arity zero, either inequality
alone conflicts with xy ≥ 2. At arity one the background permits
xy < 2. Only the second inequality suffices, since both rates
are at least one.

```text
import log_monomial_ties

-> demoTE.f : qp.Rule := qp_and (qp_lt mlp.xy mlp.two) (qp_lt mlp.xy sc_one)

#eval mlp.all_min 0 demoTE.f pg_some
#eval mlp.all_min 1 demoTE.f pg_some
#eval mlp.forced 0 demoTE.f pg_some 0 1
#eval mlp.forced 1 demoTE.f pg_some 0 1
#eval mlp.ways 1 (mlp.copies mlp.twins 19) pg_some

+ demoTE.replay : mlp.min_check 1 demoTE.f pg_some (mlp.rebuild 1 demoTE.f pg_some [[1]])
  decide
```

Reading the printed lists in bracket notation gives
`[[[0]], [[1]]]`, `[[[1]]]`, `False`, `True` and `1048576`.
Positions start at zero in each expanded branch. An explanation
contains one list of positions per branch.

* [`mlp.options`](../tungsten-satori/prelude/log/monomial_ties.sat)
  gives the possible selections for each branch of a ready rule.
  `mlp.all_min` constructs every combination. Use `mlp.ways` to
  count them without materializing the product. `mlp.twins`
  requires x < 1 and y < 1. Each is independently impossible,
  so 20 branch occurrences give 2²⁰ combinations.
* `mlp.forced d f t i j` asks whether position j in branch i is
  necessary. `mlp.mandatory d f t i q` tests a whole group of
  positions selected by q. Both return false for a missing
  branch, a passing test or an unsupported rule. Check
  `mlp.ready` before drawing spectral conclusions from a zero count.
* [`mlp.all_complete`](../tungsten-satori/prelude/log/monomial_ties.sat)
  gives every accepted certificate exactly one representative.
  Position order within a branch and different local traces do
  not change the count. Distinct positions holding identical
  inequalities remain different choices. Use `mlp.rebuild` on a
  vector from `mlp.all_min`, then check with `mlp.min_check`.
* For a single conjunction, [`mnc.ties`](../tungsten-satori/prelude/log/optima.sat)
  returns `[]` when the test passes and `[[]]` when the background
  alone refutes it. [`mnc.forced`](../tungsten-satori/prelude/log/essential.sat)
  lists required positions. `mnc.required` checks a row value
  across all copies. `mnc.deletion` proves that removing a group
  meeting every optimum restores the test or increases the
  minimum cost.

#### Direct access to minimum explanations

Use [`mlp.seek`](../tungsten-satori/prelude/log/min_access.sat)
to inspect one explanation, `mlp.fetch` to construct its certificate
and [`mlp.rank`](../tungsten-satori/prelude/log/min_rank.sat) to
find a checked certificate's position. Each operation returns
a singleton list on success and `[]` on failure.

```text
import log_min_rank

-> demoIX.rule : qp.Rule := qp_or mlp.twins mlp.twins
-> demoIX.choice : list mnc.Cert := mlp.rebuild 1 demoIX.rule pg_some [[1],[0]]

#eval mlp.ways 1 demoIX.rule pg_some
#eval mlp.seek 1 demoIX.rule pg_some 2
#eval mlp.rank 1 demoIX.rule pg_some demoIX.choice
#eval mlp.fetch 1 demoIX.rule pg_some 4

+ demoIX.replay : mlp.fetch 1 demoIX.rule pg_some 2 = [demoIX.choice]
  decide
```

The outputs in bracket notation are `4`, `[[[1], [0]]]`, `[2]`
and `[]`. Each branch has two choices. Indices start at zero
and the last branch varies fastest. Index 2 uses the second
choice in the first branch and the first choice in the second.
Index 4 is out of range.

* `mlp.fetch_hit` proves that every index below `mlp.ways`
  yields a checked minimum certificate. `mlp.fetch_miss` covers
  the remaining indices. Unsupported rules return no result.
* `mlp.rank` replays `mlp.min_check` before assigning a number.
  Reordering local positions or using another valid trace leaves
  the rank unchanged. Two copies of an identical row at different
  source positions still give different choices.
* `mlp.rank_fetch` recovers the original index. In the other
  direction, `mlp.fetch_rank` returns a canonical certificate
  with the same position sets. Its trace and order can differ
  from the supplied evidence.

The search skips a block of choices by subtracting the product
of the remaining factor sizes. It still expands the rule into
branches and computes the local minimum choices. For repeated
lookups on one ready rule, [`mri.seek`](../tungsten-satori/prelude/core_access.sat)
also accepts the factors from `mlp.options` directly.
The [tests](../tungsten-satori/spec/log_rank_spec.sat) recover
index 524288 in a family with 1048576 choices.

#### Requiring or excluding rows in minimum explanations

Use `mcf.yes i j` to require row `j` of branch `i` and `mcf.no i j`
to exclude it. Both positions are zero-based in the expanded
clauses. Even a request to omit a row must name an existing
position. The background inequalities stay fixed.

```text
import log_pin_split
import core_subsequence

-> demoPin.f : qp.Rule := qp_or mlp.twins mlp.twins
-> demoPin.cs : list mcf.Pin := [mcf.no 1 0]
-> demoPin.src : list (list (list ℕ)) := mlp.options 1 demoPin.f pg_some
-> demoPin.dst : list (list (list ℕ)) := mcf.factors 1 demoPin.f pg_some demoPin.cs

#eval mcf.count 1 demoPin.f pg_some demoPin.cs
#eval mcf.seek 1 demoPin.f pg_some demoPin.cs 0
#eval mcf.forced 1 demoPin.f pg_some demoPin.cs 1 1
#eval mrf.translate demoPin.dst demoPin.src 0

+ demoPin.replay :
    mcf.rank 1 demoPin.f pg_some demoPin.cs (mlp.rebuild 1 demoPin.f pg_some [[0],[1]]) = [0]
  decide
```

The four original explanations shrink to two. The first survivor
uses row 0 in branch 0 and row 1 in branch 1. Every survivor uses
that second row, so the third result is `True`. The first
survivor has local index 0 and original index 1.

* [Validation](../tungsten-satori/prelude/log/pin.sat) distinguishes
  an invalid position from conflicting requirements on a valid
  position. Check `mcf.valid f cs` to tell the cases apart.
  Both give zero results.
* [Filtering](../tungsten-satori/prelude/log/pin_family.sat)
  preserves the original order and the original minimum cost.
  A larger certificate cannot qualify by meeting the pins.
  A positive count implies failure of the size test at every
  positive scale. A zero count can simply mean that the pins
  eliminated all the minimum explanations.
* [Lookup](../tungsten-satori/prelude/log/pin_access.sat) and
  [ranking](../tungsten-satori/prelude/log/pin_rank.sat) use local
  indices. For a valid query, pass the factors in either direction
  to [`mrf.translate`](../tungsten-satori/prelude/core_reindex.sat)
  to switch between local and original indices. A filtered-out
  choice has no local index and returns `[]`.
* [`mcf.split`](../tungsten-satori/prelude/log/pin_split.sat) proves
  that the counts with a legal row required and excluded sum to
  the current count. `mcf.forced` requires at least one survivor.

Only `mcf.family` enumerates the entire surviving product.
Counting and direct access still compute the branch alternatives.
The [tests](../tungsten-satori/spec/log_pin_spec.sat) include
a search among 40 binary choices with two positions fixed.

#### Recomputing the minimum after exclusions

A row can be essential to every cheapest proof even when a more
expensive proof works without it. Use `mcf.count` to count the
original optima that satisfy a request. Use `mpr.price` to find the
least cost among all admissible proofs.

```text
import log_reopt_rank

-> demoRO.lt : qp.Rule := qp_lt (sc_arg 0) (sc_arg 1)
-> demoRO.gt : qp.Rule := qp_lt (sc_arg 1) (sc_arg 0)
-> demoRO.f : qp.Rule := qp_and (qp_lt (sc_arg 0) sc_one)
  (qp_and demoRO.lt (qp_and demoRO.gt demoRO.lt))
-> demoRO.pins : list mcf.Pin := [mcf.no 0 0]

#eval mpr.price 1 demoRO.f pg_some []
#eval mcf.count 1 demoRO.f pg_some demoRO.pins
#eval mpr.price 1 demoRO.f pg_some demoRO.pins
#eval mpr.family 1 demoRO.f pg_some demoRO.pins

+ demoRO.replay : mpr.rank 1 demoRO.f pg_some demoRO.pins
    (mlp.rebuild 1 demoRO.f pg_some [[3,2]]) = [1]
  decide
```

Row 0 says x < 1, which contradicts the background lower bound
on x. The original minimum is `[1]`. Excluding row 0 leaves
`0` original optima. The new minimum is `[2]`, with choices
`[[[1,2]], [[2,3]]]`. Rows 1 and 3 both say x < y. Either
contradicts row 2, which says y < x. The replay example supplies
the second pair in reverse order and recovers index 1.

* [`mpr.solve`](../tungsten-satori/prelude/log/reopt.sat) returns
  a singleton list of certificates for all branches or `[]`.
  `mpr.accept` replays a supplied certificate list and verifies
  the minimum. Use `mcf.valid f cs` to check support and positions.
  Invalid input and a valid request with no feasible refutation
  both yield `[]`. A successful price always has one entry.
* [`mpr.increase`](../tungsten-satori/prelude/log/reopt.sat)
  characterizes the price change. Given an accepted constrained
  proof, the cost rises exactly when `mcf.count` is zero.
* [`mpr.count`](../tungsten-satori/prelude/log/reopt_family.sat),
  [`mpr.fetch`](../tungsten-satori/prelude/log/reopt_access.sat)
  and [`mpr.rank`](../tungsten-satori/prelude/log/reopt_rank.sat)
  operate on the new local choices. Each branch lists required
  positions first in source order, then additional positions.
  The last branch varies fastest. Recompute ranks after changing
  constraints.

The [local proof](../tungsten-satori/prelude/log/residual.sat)
bounds the number of additional rows by three for `pg_some` and
`pg_area` and four for `pg_many`. All required positions still
count towards the price. The [tests](../tungsten-satori/spec/log_reopt_spec.sat)
include a minimum of five and a 40-branch example with 2^40 optima.

#### Weighted proof search and single-row changes

Choose a natural cost for each original row in each compiled branch.
Here row 0 is x < 1. It contradicts the box by itself and costs 8.
The two comparisons x < y and y < x cost 1 each.

```text
import log_reprice

-> charge.bad : qp.Rule := qp_lt (sc_arg 0) sc_one
-> charge.lt : qp.Rule := qp_lt (sc_arg 0) (sc_arg 1)
-> charge.gt : qp.Rule := qp_lt (sc_arg 1) (sc_arg 0)
-> charge.rule : qp.Rule := qp_and charge.bad (qp_and charge.lt charge.gt)
-> charge.w (i j : ℕ) : ℕ := if j = 0 then 8 else 1
-> charge.p : mpw.Profile := mpw.profile 1 charge.rule pg_some [] charge.w 0 0

#eval mpw.price 1 charge.rule pg_some [] charge.w
#eval map (fun ws => map mnc.Cert.ids ws) (mpw.solve 1 charge.rule pg_some [] charge.w)
#eval map (mpw.quote charge.p) [0,1,2,3,8]
#eval mpw.must charge.p 2
#eval mpw.can charge.p 2

+ charge.all (k : ℕ) :
    mpw.price 1 charge.rule pg_some [] (mpw.set charge.w 0 0 k) = [min k 2]
  have a := mpw.threshold 1 charge.rule pg_some [] charge.w 0 0 k 0 2 (by decide) (by decide)
  rw [zero_add.nat] at a; exact a.1
```

The first two results give price `[2]` and positions `[[[1,2]]]`.
Changing the price of row 0 gives `[[0],[1],[2],[2],[2]]`.
At cost 2 the row is optional, so `must` is false and `can` is true.

* [`mpw.price`](../tungsten-satori/prelude/log/weighted.sat) uses
  `[]` for an invalid input or an infeasible refutation and `[0]`
  for a free proof. Pass a list of `mcf.yes` and `mcf.no` pins before
  the cost function. The box stays free. With unit costs the price
  and the acceptance test coincide with those of `mpr`.
* [`mpw.accept`](../tungsten-satori/prelude/log/weighted.sat)
  checks a certificate list using the supplied costs. Rebuild a
  proposed vector with `mlp.rebuild` and check that its projected
  positions equal the entire input vector. `mpw.rebuild_iff` proves
  this pair of checks equivalent to optimality. A vector with extra
  branches can be truncated by reconstruction.
* [`mpw.possible` and `mpw.forced`](../tungsten-satori/prelude/log/weight_pins.sat)
  ask whether some or all cheapest proofs use a row. Both return
  false when there is no admissible refutation.
* [`mpw.profile`](../tungsten-satori/prelude/log/reprice.sat)
  computes the price A with the row required at weight zero and
  the price B with the row forbidden. For a valid position,
  `mpw.quote` returns the cheaper of A+k and B, ignoring infeasible
  options. Retain the evaluated profile to answer repeated queries
  without geometric search. `mpw.threshold` proves the crossing
  rule when both choices exist. `mpw.classify` covers all cases.

The [generic search](../tungsten-satori/prelude/core_weight_pool.sat)
requires a bound on every failing subset. The dyadic proof obtains
this from `mpr.bound`. Search considers every selection of up to
three extra rows per branch, or four for `pg_many`, together with
all required rows. External proofs can be longer when rows are
free. The [search tests](../tungsten-satori/spec/log_weighted_spec.sat)
and [price tests](../tungsten-satori/spec/log_reprice_spec.sat)
exercise both kinds of tie.

#### Optimal extensions of a fixed old point

Import `dyadic_fiber_optimum`. Fix any old point H and write
W = H(wire). For an extension G let x = G(ap) and y = G(bp).

* [`db.budget_iff`](../tungsten-satori/prelude/dyadic/fiber_frontier.sat)
  gives an extension with x ≤ a and y ≤ b exactly for a,b ≥ 0
  with W ≤ a+b. `db.pareto_iff` characterizes the undominated
  extensions by x+y = W. Every nonnegative pair on this segment
  is attained with the same H.
* [`db.minimax`](../tungsten-satori/prelude/dyadic/fiber_optimum.sat)
  minimizes max(ux,vy) for positive real u,v. The minimum is
  uvW/(u+v), attained precisely at x = vW/(u+v), y = uW/(u+v).
  The coordinates are unique. Other values of G may remain
  undetermined. [Tests](../tungsten-satori/spec/dyadic_fiber_optimum_spec.sat)
  include zero scale and unequal weights.

#### Which pairs occur over one fixed point?

Import `dyadic_fiber_ceiling`. Keep the full old point H fixed.
Let W = H(wire), x = G(ap) and y = G(bp).

* [`db.pair_at_iff`](../tungsten-satori/prelude/dyadic/fiber_pair.sat)
  characterizes exact attainment at positive scale. A missing pair
  has a witness with one balanced target, a finite supply, a proof
  of the original modular order, and a strict inequality in the
  opposite direction at the proposed prices. The order proof remains
  a mathematical obligation. At scale zero only (0,0) occurs.
* [`db.excess_ceiling`](../tungsten-satori/prelude/dyadic/fiber_ceiling.sat)
  gives a largest value of x+y−W among the extensions. It lies between
  zero and s log 7−2W. [Seven trilinear products](../tungsten-satori/prelude/matrix_seven.sat)
  decompose the triangle of binary wires. The [rank proof](../tungsten-satori/prelude/dyadic/triangle_seven.sat)
  transfers to all powers and every arity. In multiplicative coordinates
  this gives V(ap)V(bp)V(ab) ≤ 7.
* [`db.relative_iff`](../tungsten-satori/prelude/dyadic/fiber_gap.sat)
  covers any enlarged tensors X,Y. For s > 0, every extension satisfies
  G(X)−G(Y) < z exactly when there is a product M and a sum of products P
  in lifted old tensors, with positive integer multiplicities, such that
  X⊗M ≤ Y⊗P and P(H) < exp(z/s) M(H). Evaluate each old factor T
  at exp(H(T)/s) and form the sums after lifting.
  [`db.relative_weak`](../tungsten-satori/prelude/dyadic/fiber_gap.sat)
  tests a weak bound by requiring such certificates for every positive slack.

With old wire rate 2 the rates (15/8,15/8) violate the product
bound since 2(15/8)² = 225/32 > 7. They remain valid simultaneous
upper budgets. The [regressions](../tungsten-satori/spec/dyadic_fiber_ceiling_spec.sat)
include signed matrix multiplication, sparse labels, equality
and an explicit relative certificate.

#### Inserting along another wire

Import `dyadic_anchor`. Set L = s log 2 and keep s > 0. Along with
the endpoints a and b, suppose the old support has d > 0 ordinary
sites. For any one of them, c, [`db.anchor_pair`](../tungsten-satori/prelude/dyadic/anchor_insertion.sat)
gives an extension with G(cp) = 0 and

    (G(ap), G(bp)) = (H(ac), H(bc)).

The proof swaps b with c, inserts along ac, and undoes the swap.
[`db.unswap_extension`](../tungsten-satori/prelude/dyadic/fiber_relabel.sat)
restores the value of every lifted old tensor.

Write S for the maximum of G(ap)+G(bp) over extensions of H.
[`db.fiber_bounds`](../tungsten-satori/prelude/dyadic/anchor.sat)
places S between explicit bounds

    max(W, 2(L−W)/d, 2L/(d+1)) ≤ S ≤ min(2L, s log 7−W).

Thus (d+1)W < 2L guarantees a point strictly above the insertion segment.
For W = 0 every attainable pair is diagonal. Every (x,x) with
0 ≤ x ≤ L/d occurs. For d = 1 this is the [exact interval](../tungsten-satori/prelude/dyadic/anchor_fiber.sat).
At every d > 0 some H with W = 0 realizes the whole interval [0,L].
For each W < L in [0,L], `db.above_examples` supplies some H at
that W with excess 2(L−W). The maximum for general H remains open.

The [regressions](../tungsten-satori/spec/dyadic_anchor_spec.sat)
cover a cyclic permutation and its distinct inverse, a signed
rectangular array, coinciding labels, scale zero, and strict
certificate failure at equality.

#### Four-site cycles and triangle comparison

Import `dyadic_triangle_solver`. Fix an old point H at scale s > 0,
write L = s log 2 and W = H(wire), and let d count ordinary sites.
[The cycle argument](../tungsten-satori/prelude/dyadic/cycle_bound.sat)
gives an extension G agreeing with H on every old tensor. Its spoke
sum G(ap) + G(bp) is at least 2L − W for d = 1 and at least 2L/d
for d ≥ 2. Thus `db.above_small_arity` gives strict excess for
every H with W < L when d is 1 or 2. For d ≥ 3, `db.above_cycle`
suffices when dW < 2L. These are lower bounds on the maximum.

[Weight filtering](../tungsten-satori/prelude/dyadic/face_order.sat)
turns a minimum-weight restriction into a modular comparison.
[Applying it to a cycle](../tungsten-satori/prelude/dyadic/cycle_order.sat)
gives two diagonal factors for four bundles of wires, with a constant
two-bit overhead per bundle. Folding two adjacent sites gives
[the three-site bound](../tungsten-satori/prelude/dyadic/triangle_floor.sat)
2L ≤ x + y + z for the three log prices at d = 0.

Use `dnet.Word.mk m a b c` for m copies of ap^a bp^b ab^c.
[The solver](../tungsten-satori/prelude/dyadic/triangle_solver.sat)
tests whether supply Y covers target X in `db.newBelow d`.

```text
#eval db.triangle_decide 0 (dnet.unit 4) (dnet.Word.mk 1 1 1 1)
#eval dnet.capacity 0 (dnet.Word.mk 3 1 3 5)
```

The answers are `dnet_yes` and 48. Use `db.triangle_yes` and
`db.triangle_no` to turn definite results into proofs. For positive
multiplicities, compare m·2^(a+b), m·2^(a+c), m·2^(b+c) and, if
d > 0, m itself. [These tests are exact](../tungsten-satori/prelude/dyadic/triangle_comparison.sat)
when at least one exponent of X is ≤ its counterpart in Y or X.m ≥ Y.m.
Otherwise the solver also tries paying seven units per missing triangle.
`dnet_unknown` leaves the comparison open and also covers zero counts.
[Modular subrank](../tungsten-satori/prelude/dyadic/triangle_subrank.sat)
is the minimum of the tested dimensions. The
[regressions](../tungsten-satori/spec/dyadic_triangle_solver_spec.sat)
include a spurious cycle match, equality cases and all three outcomes.

#### Strict extension and book graphs

Import `dyadic_book_frontier`. For **every** fixed old point H with
W = H(wire) < L = s log 2, [`db.above_unsaturated`](../tungsten-satori/prelude/dyadic/strict_extension.sat)
produces an extension G with G(ap) + G(bp) > W. It agrees with H on
every old tensor. For d ≥ 2 the same witness in `db.detour_extension`
achieves both the cycle bound and excess at least (L−W)/(d−1).
`db.above_rate` gives the multiplicative result for every old valuation
with wire rate below two. For W = L, every extension splits W exactly
by [the full-price theorem](#full-price-extensions-and-triangle-comparisons).

The [three-weight filter](../tungsten-satori/prelude/dyadic/additive_order.sat)
uses two copy indices to enforce an additive weight equality. The
[path comparison](../tungsten-satori/prelude/dyadic/path_supply.sat)
adds an ordinary site to a diagonal containing a and b while retaining
an independent ab wire. Each added site therefore costs at most
H(ai) + H(bi) − W.

In `db.book d k b`, each of the d two-edge paths from a to b carries
k binary wires per edge. There are also b direct wires. The target
`db.diagonal_wire q t` consists of q full binary diagonals and t direct
wires. The [solver](../tungsten-satori/prelude/dyadic/book_solver.sat)
tests their joint extraction in the modular order.

```text
#eval db.book_decide 5 2 0 3 4
#eval db.book_decide 5 2 0 3 5
#eval db.book_decide 5 2 0 3 8
#eval dbook.bits 5 2 0
```

These give `dnet_yes`, `dnet_unknown`, `dnet_no` and 4. Use `db.book_yes`
or `db.book_no` for a proof. The test is complete when d ≤ 2, q ≤ k
or t ≤ b. [Modular subrank](../tungsten-satori/prelude/dyadic/book_subrank.sat)
is exactly 2 raised to `dbook.bits d k b`. At d ≥ 2 one
[comparison per arity](../tungsten-satori/prelude/dyadic/book_frontier.sat)
would settle all the remaining cases if true.
[Tests](../tungsten-satori/spec/dyadic_book_solver_spec.sat) cover the
filter, all three results, zero counts and sharp thresholds.

#### Two weight tests on three paths

Import `dyadic_bridge_frontier`. The [weight filter](../tungsten-satori/prelude/dyadic/weight_order.sat)
works with a finite list of local natural weights and an additive rule
for deciding which grades survive. Several weights can use the same site.
The [three-path construction](../tungsten-satori/prelude/dyadic/bridge_supply.sat)
uses ten weights at five sites. Its second test has a sign guarantee only
when the first test is an equality.

```text
#eval db.book_refine 3 2 0 3 3
#eval db.book_refine 3 2 0 3 4
#eval db.book_refine 3 1 0 2 1
```

These give `dnet_yes`, `dnet_no` and `dnet_unknown`.
Use `db.bridge_yes` or `db.bridge_no` to obtain a proof. The
[refinement](../tungsten-satori/prelude/dyadic/bridge_solver.sat)
preserves every previous decision. For d = 3 it is complete when
2q ≤ 3k and also proves feasibility for larger q satisfying the cuts
and 3q+t ≤ 6k+b. The [sharpness theorem](../tungsten-satori/prelude/dyadic/bridge_frontier.sat)
reduces necessity of that last inequality to an existence question
about one spectral point. The signed maps below settle that question.
[Tests](../tungsten-satori/spec/dyadic_bridge_solver_spec.sat)
include actual inputs eliminated by each of the two tests.

#### Signed maps on three paths

Import `dyadic_linear_minimum`. The [three-path theorem](../tungsten-satori/prelude/dyadic/three_paths.sat)
gives two full binary diagonals and one independent endpoint wire from
one layer in the modular order. It proves the minimum path price at
each allowed wire price is 2L + W and excludes the proposed
`db.bridge_corner` point. For all k,b,q,t, the two cuts
q ≤ 2k and q+t ≤ 3k+b are necessary and sufficient when d = 3.

```text
#eval db.linear_decide 3 1 0 2 1
#eval db.linear_decide 3 1 0 2 2
#eval db.linear_decide 4 1 0 2 2
```

These give `dnet_yes`, `dnet_no` and `dnet_unknown`.
Use `db.linear_yes` or `db.linear_no` for a proof. The new
[solver](../tungsten-satori/prelude/dyadic/linear_solver.sat)
is complete through three paths and preserves the previous decisions.

[Interpolation](../tungsten-satori/prelude/dyadic/linear_interpolation.sat)
provides two signed sums that cancel entries before the weight test.
The [rounding theorem](../tungsten-satori/prelude/dyadic/last_window.sat)
`dwf.pointwise` lets the final site use arbitrary real coefficients.
Each other entry must have some dyadic height. The proof supplies
the uniform bound and the required precision after taking powers.
[Tests](../tungsten-satori/spec/dyadic_linear_solver_spec.sat) exercise
both cancellation and removal by the weight test.

#### Complete comparison for any number of paths

Import `dyadic_cut_solver`. The [exact criterion](../tungsten-satori/prelude/dyadic/book_exact.sat)
for `db.oldBelow d (db.diagonal_wire q t) (db.book d k b)` is
q+t ≤ dk+b and either d = 0 or q ≤ 2k. At d = 0 the two targets
are both endpoint wires. The [solver](../tungsten-satori/prelude/dyadic/cut_solver.sat)
returns yes or no on every input, including all previous unknowns.
For example, the following checks succeed.

```text
+ four : db.oldBelow 4 (db.diagonal_wire 2 2) (db.book 4 1 0)
  exact db.cut_yes 4 1 0 2 2 (by decide)

+ extra : ¬db.oldBelow 4 (db.diagonal_wire 2 3) (db.book 4 1 0)
  exact db.cut_no 4 1 0 2 3 (by decide)
```

In the asymptotic modular order [two binary diagonals](../tungsten-satori/prelude/dyadic/submodular.sat)
on supports P and Q sharing an active site supply a diagonal
on their union and an independent diagonal on their intersection.
The proof uses a single signed interpolation sum. The resulting
submodularity bound and [four-site cycles](../tungsten-satori/prelude/dyadic/any_cycle.sat)
bound every pair of [prefix increments](../tungsten-satori/prelude/dyadic/diagonal_increments.sat).
At positive scale and d > 0 the sharp minimum total path price
at wire price W is 2L + (d−2)W. Every given old point has an
extension with d times its excess at least 2(L−W).
[Tests](../tungsten-satori/spec/dyadic_cut_solver_spec.sat) cover
a common site away from the last position, a wrong wire label,
zero counts and both cut obstructions.

#### Unequal arms and overlapping diagonal requests

Import `dyadic_fan_solver`. In the old asymptotic modular order,
`db.fan d a b k` supplies k endpoint wires and a(i), b(i) wires
from the two endpoints to each middle site i < d.
`db.request d u v t n P c` asks for the corresponding fan with
counts u, v, t plus c(j) copies of each binary diagonal j < n.
Each diagonal includes both endpoints and every middle site
i with P(j,i). Pages may overlap, repeat or use no middle sites.

[Every bipartition](../tungsten-satori/prelude/dyadic/fan_together.sat)
must have at least as much supply as demand across it, counting
a crossing diagonal just once per copy. This suffices. The
[exact test](../tungsten-satori/prelude/dyadic/fan_exact.sat) checks

* t + ∑ c + ∑ (u+v) ≤ k + ∑ min(a+v,b+u), and
* u(i) + v(i) + ∑_{j with P(j,i)} c(j) ≤ a(i) + b(i) for every i < d.

`db.fan_decide` takes d, a, b, k, u, v, t, n, P, c in that order.
`db.fan_obstruction` returns 0 on success, 1 for a cut separating
the endpoints along `dh.side`, or i+2 for a cut isolating site i.
`db.fan_room` gives the largest t when the request at t = 0 is feasible.
The following source keeps an A wire on each path and supplies
two overlapping pages and two direct wires.

```text
#eval db.fan_decide 3 (fun i => i+1) (fun i => 2) 1 (fun i => 1) (fun i => 0) 2 2 (fun j i => i ≤ j) (fun j => 1)
```

The [profile theorem](../tungsten-satori/prelude/dyadic/profile_support.sat)
tests real linear price margins with signed arm weights, nonnegative
page demands and nonnegative margin. [Tests](../tungsten-satori/spec/dyadic_fan_solver_spec.sat)
include a target with more wires than the source on one arm.

#### Diagonals with arbitrary active supports

Import `dyadic_hyperfan_search`. Use the same source `db.fan d a b k`
as above. The target `db.hyperfan d u v t n P c` requests the wires
u, v, t and c(j) binary diagonals with support P(j) for each j < n.
Here P(j) names the **entire** support. The A endpoint is d+1,
B is d, and the middle sites are 0 through d−1. A support can
omit both endpoints.

* [Cut points](../tungsten-satori/prelude/dyadic/cut_point.sat)
  price all nonempty diagonals simultaneously by their crossing
  indicators times s log 2. [Star bounds](../tungsten-satori/prelude/dyadic/support_star.sat)
  allow a center outside the requested support.
* [Exact comparison](../tungsten-satori/prelude/dyadic/hyperfan_exact.sat)
  holds when every request uses at least two active sites and the
  requests omitting at least one endpoint are pairwise disjoint
  on the middle sites. All requests containing both endpoints
  may overlap freely. The result is in the old asymptotic modular order.
* [Fractional allocations](../tungsten-satori/prelude/dyadic/fractional_cover.sat)
  give sufficient conditions without any disjointness assumption.
  The [fast solver](../tungsten-satori/prelude/dyadic/hyperfan_solver.sat)
  uses `db.hyperfan_decide d a b k u v t n P c`. Use `db.hyperfan_yes`
  and `db.hyperfan_no` to turn definite answers into proofs.
* [Optional search](../tungsten-satori/prelude/dyadic/hyperfan_search.sat)
  uses `db.hyperfan_search` with a leading bound B. It can try B^n
  tuples of weights and 2^d separating cuts. A result of
  `dnet_unknown` leaves the comparison open. [Refinement](../tungsten-satori/prelude/dyadic/hyperfan_refinement.sat)
  preserves definite results as B increases.
* Import `dyadic_singleton_removal` to [remove singletons](../tungsten-satori/prelude/dyadic/singleton_removal.sat)
  of zero price before testing. [Regression proofs](../tungsten-satori/spec/dyadic_hyperfan_solver_spec.sat)
  cover both kinds of improvement over the fast solver.

#### Arbitrary wire networks on four and five sites

Import `dyadic_graph_solver`. For each side give a function
`g : ℕ → ℕ → ℕ` of edge multiplicities. Only entries with
i < j < n are read. A placement v chooses n distinct sites
among the d+2 active sites. It need not preserve their order.
The request f comes first and the supply g second.

* `db.graph4_decide f g` gives a total answer for
  `db.oldBelow d (db.graph4 v f) (db.graph4 v g)`.
  [Seven cuts suffice](../tungsten-satori/prelude/dyadic/graph_four.sat).
* `db.graph5_decide f g` returns yes if every five-point
  pseudometric prices the request below or equal to the supply.
  [The finite test](../tungsten-satori/prelude/five_metric_tests.sat)
  uses 15 cuts and 10 distances from complete bipartite graphs
  K(2,3). A failed cut gives no. If the cuts pass and an extra
  distance fails, the result is unknown. The proofs
  `db.graph5_yes` and `db.graph5_no` certify the two definite results.
* [Price transport](../tungsten-satori/prelude/dyadic/graph_transport.sat)
  applies to any number of distinct labels. For fixed d and five
  labels, [the criterion](../tungsten-satori/prelude/dyadic/graph_criterion.sat)
  equates completeness of the cut test with a single open conversion.
  It would turn the six cross edges into the four within-part edges.
  [Regression proofs](../tungsten-satori/spec/dyadic_graph_solver_spec.sat)
  include a four-site obstruction invisible to degree comparisons.

#### Rank-sensitive comparison on five sites

Import `dyadic_graph_rank_solver` and evaluate
`db.graph_rank_decide f g` with the same edge counts as above.
Supply `3 ≤ d`, `five.Inside d v` and `five.Distinct 5 v` to
[`db.graph_rank_yes`](../tungsten-satori/prelude/dyadic/graph_rank_solver.sat)
to turn a positive answer into an old tensor comparison.
`db.graph_rank_no` needs only the two placement hypotheses.

For the six edges across each 2+3 split let A be their total
price, W the price inside the pair and Z the perimeter on the
remaining three vertices. At scale one the spectral prices obey
[2 log 2 + W ≤ A and Z ≤ log 7](../tungsten-satori/prelude/dyadic/graph_limits.sat).
The [finite characterization](../tungsten-satori/prelude/five_rank_characterization.sat)
is exact for pseudometrics satisfying those bounds. Its
[implementation](../tungsten-satori/prelude/five_rank_network.sat)
compares natural powers. The exponents can grow linearly in the
edge counts. Failure of this price comparison with all cuts
satisfied still gives unknown.

The [regressions](../tungsten-satori/spec/dyadic_graph_rank_solver_spec.sat)
include a new positive comparison with seven copies of each
triangle edge and eleven of the disjoint wire. The supply has
seven wires from each triangle vertex to one endpoint and
fourteen to the other. [Arity reduction](../tungsten-satori/prelude/dyadic/idle_graph.sat)
also makes a single pentagon on labels 0 through 4 equivalent
to cut completeness on five distinct labels at every d ≥ 3.

#### Triangle powers and direct sums on five sites

Import `dyadic_graph_sum_solver` and evaluate `db.graph_sum_decide f g`.
Use [db.graph_sum_yes and db.graph_sum_no](../tungsten-satori/prelude/dyadic/graph_sum_solver.sat)
with the same placements as the rank solver. A failed cut gives no.
Otherwise let b be the smallest surplus of supply over request on
any cut. Let R be the largest surplus on a two-vertex cut minus
twice the total edge surplus, truncated at zero. The solver returns
yes if 3R ≤ 4b and unknown otherwise. This [integer test](../tungsten-satori/prelude/five_price_rates.sat)
preserves every definite answer of the rank solver. It avoids
raising integers to powers that depend on the edge counts.

The [direct sum](../tungsten-satori/prelude/dyadic/sum_algorithm.sat)
places a two-edge path of sizes 4 and 4 and a separate wire of
size 8 below a diagonal of size 17 in the asymptotic modular
order. This improves the bound on Z to 13 log(2)/5 at scale one.
With [dyadic_sum_extensions](../tungsten-satori/prelude/dyadic/sum_extensions.sat),
`db.triangle_batch` compares five copies of the triangle with
thirteen binary diagonals, and `db.sum_ceiling` bounds the maximum
excess over a fixed old spectral point.

The [regressions](../tungsten-satori/spec/dyadic_graph_sum_solver_spec.sat)
include a conversion from sixteen copies of the cross edges to
thirteen copies of the within-part edges. The equal-power
pentagon still returns unknown.

#### Arbitrary alphabet sizes and triangle rates

Use `db.alphabet k P` with k positive for a diagonal of size k
supported on the active sites satisfying P. Import
[dyadic_alphabet_solver](../tungsten-satori/prelude/dyadic/alphabet_solver.sat).
With positive m and n, `db.alphabet_iff` reduces the tensor order
to `db.alphabet_test d m n P Q`. If m is one or P contains at most
one active site, every supply works. Otherwise m ≤ n and every
active site of P must belong to Q. Symbols that coincide under
projection contribute their full multiplicity.

Import [dyadic_graph_alphabet_solver](../tungsten-satori/prelude/dyadic/graph_alphabet_solver.sat)
and evaluate `db.graph_alphabet_decide f g`. It uses the same
inputs and cut obstructions as the preceding solver. Once the
cuts pass, the new threshold is 17R ≤ 28b. Use
`db.graph_alphabet_yes` or `db.graph_alphabet_no` with the same
placement hypotheses. The equal-power pentagon remains unknown.

The [triangle comparison](../tungsten-satori/prelude/dyadic/alphabet_triangle.sat)
uses all nine symbols available in the 4 by 4 construction.
It compares 31 copies of the triangle with 79 binary diagonals
in the asymptotic modular order. The generic
[rate solver](../tungsten-satori/prelude/dyadic/graph_rate_solver.sat)
accepts other proved bounds. `db.graph_packet_decide` checks
the supplied natural certificate directly. For example, use
`db.graph_packet_decide 3 9 2 19 6 20 51 f g` for the 51/20 bound.
[Tests](../tungsten-satori/spec/dyadic_graph_alphabet_solver_spec.sat)
cover a projection that changes when the arity grows, oversized
alphabets, invalid certificates and a 17-wire request met by 31 wires.

#### Full-price extensions and triangle comparisons

Fix an old spectral point H. Put W = H(wire) and L = s log 2.
[`db.segment_rigid_iff`](../tungsten-satori/prelude/dyadic/full_fiber.sat)
says that every extension splits W exactly iff W = L. In this case
`db.full_pair_iff` realizes every nonnegative split. For any positive
integer a, [`db.excess_stability`](../tungsten-satori/prelude/dyadic/grid_stability.sat)
bounds a times the excess by L + a(2^a + 1)(L − W).
For a support containing sites j and k, [`db.interval_support_iff`](../tungsten-satori/prelude/dyadic/interval_support.sat)
equates its cost to the edge price exactly when every active site i
satisfies price(ij) + price(ik) = price(jk). This includes j = k.

Import [dyadic_full_solver](../tungsten-satori/prelude/dyadic/full_solver.sat)
for s > 0 and W = L. The rate of argument 0 ranges over [1,2].
All other arguments have rate 2 divided by the first. For example,

```text
-> demo.sum : sc.Expr := sc_sum (sc_arg 0) (sc_arg 1)
-> demo.three : sc.Expr := sc_sum sc_one (sc_sum sc_one sc_one)
#eval db.full_test demo.sum demo.three
#eval db.full_strict demo.sum demo.three
#eval db.full_search demo.three demo.sum 1
```

The weak comparison holds, the strict one fails at the endpoints,
and the reverse fails at 3/2. Use `db.full_test_iff`, `db.full_strict_iff`
or `db.full_counter` to pass to extensions agreeing on every old tensor.
A bounded search can miss violations. The two tests are exact for
this family of extensions. The unrestricted modular order can differ.

Import [dyadic_grid_solver](../tungsten-satori/prelude/dyadic/grid_solver.sat)
for a separate sufficient test in the unrestricted modular order.
`db.grid_decide` preserves every definite result of `db.triangle_decide`.
On unknowns it tries three orientations of the residual edge counts
(a,b,c). For positive multiplicities m,n, `db.grid_budget m n a b c`
tests for positive p,k with p+k = 2^(a+b)+1, k ≤ (2^a−1)(2^b−1),
k^k ≤ 2^(pc) and m·2^c·p ≤ n. [`db.grid_budget_iff`](../tungsten-satori/prelude/dyadic/grid_budget.sat)
proves it suffices to test the largest affordable p leaving k positive.
Large exponents can be expensive. Use `db.grid_yes` and `db.grid_no`
for the two definite answers. [Tests](../tungsten-satori/spec/dyadic_full_solver_spec.sat)
show that counts (2,2,4) with m = 1 fit 128 copies of the unit.
`db.grid_decide` leaves 127 open. The envelope test below proves 119.

#### Transferring a strict comparison to nearby old points

Import [dyadic_full_margin](../tungsten-satori/prelude/dyadic/full_margin.sat).
For expressions a,b, `db.full_margin a b m` tests 2a^m ≤ b^m on the
full-price curve. By `db.full_margin_exists`, some positive m passes
exactly when `db.full_strict a b` holds. The latter is a direct decision
even when no m passes. Given a passing m, compute
`n = db.full_index a b m`. Then `db.full_margin_near` proves a strict
relative comparison at all arities whenever n(2^n + 1)(L − W) ≤ L.
[The worked example](../tungsten-satori/spec/dyadic_full_margin_spec.sat)
for x + y < 4 has m = 3, n = 7 and needs only 903W ≥ 902L.

[`db.full_strict_uniform`](../tungsten-satori/prelude/dyadic/full_uniform.sat)
gives the qualitative equivalence. At fixed s > 0 the strict test
passes iff a positive radius works for all old points and all arities.
The weak test has the corresponding property with any positive
tolerance, allowing the radius to depend on that tolerance.
[`sc.price_shift`](../tungsten-satori/prelude/expression_stability.sat)
bounds the price change by the weighted degree times the input error.
Sums take the maximum of the two degrees and products add them.

#### Optimizing the prices of three wires

Import [dyadic_envelope_solver](../tungsten-satori/prelude/dyadic/envelope_solver.sat).
With positive multiplicities, [`db.triangle_arity`](../tungsten-satori/prelude/dyadic/triangle_arity.sat)
reduces the modular order on triangle words X,Y to `db.newBelow 0`
on their tensors and the extra condition d = 0 or X.m ≤ Y.m.
All positive d therefore agree. The proof places the alphabet on
the three active sites, where it can be transported with the edges.

For a grid of m by n cells, take 0 < k ≤ mn, positive weights p,q
and N = (m+1)(n+1)+1. To check a cost D in bits, test
(Np)^p (Nq)^q ≤ (p+q)^(p+q) 2^D. The weights are independent
of N. [`db.weighted_plane`](../tungsten-satori/prelude/dyadic/weighted_prices.sat)
gives ax + by + cz ≤ DL at wire prices x,y,z and L = s log 2
if 2^a ≤ (m+1)^p, 2^b ≤ (n+1)^p and 2^c ≤ k^q.
[`db.orbit_batch`](../tungsten-satori/prelude/dyadic/weighted_orbit.sat)
adds the three cyclic orientations before rounding, giving a
573-to-1460 batch. [`db.graph_orbit_decide`](../tungsten-satori/prelude/dyadic/graph_orbit_solver.sat)
uses the five-site cuts and 157 peak ≤ 259 margin.

Each of the [seven bounds](../tungsten-satori/prelude/dyadic/price_bounds.sat)
has the form AS + Bu ≤ DL for S = x+y+z and u = max(x,y,z).
For nonnegative counts a,b,c, evaluate `db.hull_rate db.price_bounds a b c`.
The result r gives the least upper bound r.num / r.den in units
of L for ax + by + cz under the seven inequalities and the box
[0,L]³. [Projection](../tungsten-satori/prelude/dyadic/hull_projection.sat)
puts w = 3u−S and assigns the entire deficit to a cheapest edge.
This reduces the optimization to the upper bound on
(a+b+c)u − min(a,b,c)w under (3A+B)u ≤ DL + Aw, u ≤ L and w ≥ 0.
[`envp.price_spec`](../tungsten-satori/prelude/envelope_minimum.sat)
justifies checking a quadratic list of rational candidates using
cross products. `db.triangle_budget m n a b c` then tests
m^r.den 2^r.num ≤ n^r.den for the single selected rate.

```text
#eval db.hull_rate db.price_bounds 2 2 4
#eval db.envelope_decide 3 (dnet.Word.mk 1 2 2 4) (dnet.unit 119)
```

The price is 62/9. The second query returns `dnet_yes`.
`db.envelope_yes` and `db.envelope_no` prove the definite answers.
The solver cancels shared edges, drops negative residual counts
and tries the price test. It falls back to `db.grid_decide`.
`db.envelope_refines` preserves all definite grid answers.
The optimization is exact for this relaxation. At 118 this test is inconclusive. The three-wire solver below reaches 106. [Tests](../tungsten-satori/spec/dyadic_envelope_solver_spec.sat)
cover both sides of the budget, zero counts and the change at d = 0.

Import [dyadic_excess_profile](../tungsten-satori/prelude/dyadic/excess_profile.sat)
to bound excess E at fixed old price W. The same relaxation allows
nonnegative E exactly when W lies in [0,L], E + W ≤ 2L and every
bound holds at S = E+2W with both u = W and u = (E+W)/2.
`db.extension_profile` proves necessity for actual extensions.
`db.profile_certificate` gives strict relative comparisons.

#### Simultaneous extraction on three wires

Import [dyadic_laser_solver](../tungsten-satori/prelude/dyadic/laser_solver.sat).
The triangle with powers (2,2,4) and multiplicity one is below 106
units in the modular order at every arity, by
[`db.triangle_106`](../tungsten-satori/prelude/dyadic/laser_caps.sat).
At 105 this solver returns `dnet_unknown`. The variable alphabet test below reaches 103.

```text
#eval db.hull_rate db.laser_bounds 2 2 4
#eval db.laser_decide 0 (dnet.Word.mk 1 2 2 4) (dnet.unit 106)
#eval db.excess_limit 50 45 db.laser_bounds
```

The first two queries give 74/11 and `dnet_yes`. Import
[dyadic_laser_excess](../tungsten-satori/prelude/dyadic/laser_excess.sat)
for the third. Its result 32 is the exact endpoint of the relaxed
profile at L = 50, W = 45. `db.laser_ceiling` bounds the attained
maximum over extensions of an actual old point by this endpoint.

To certify another plane, prove
`db.laser_test n a b c k m i j l D` by integer arithmetic.
[`db.laser_weighted`](../tungsten-satori/prelude/dyadic/laser_planes.sat)
gives 4(cx + by + az) ≤ DL. In the n-fold product of the
[18-term form](../tungsten-satori/prelude/dyadic/three_forms.sat),
a ternary word records which site is absent in each slot. The counts
a,b,c fix the three edge dimensions. Positive weights i,j,l
bound the number of competing words with a shared mask.
[Integer projections](../tungsten-satori/prelude/isolated_slice.sat)
select k words of equal score, each isolated from its competitors.
A quadratic grading on the three sites exposes the desired diagonal
as a [face](../tungsten-satori/prelude/dyadic/three_face.sat).
The cost test is 18^n ≤ k 2^D.

The [eight bounds](../tungsten-satori/prelude/dyadic/laser_bounds.sat)
include 25S ≤ 61L and 11(S+u) ≤ 37L for u = max(x,y,z).
`db.laser_refines` preserves all definite answers of `db.envelope_decide`.
The new test goes directly to the grid fallback on failure.
[`db.graph_laser_decide`](../tungsten-satori/prelude/dyadic/graph_laser_solver.sat)
combines the cuts with 11 peak ≤ 28 margin on five sites.
Its positive theorem uses d ≥ 3 and five distinct active sites.
See the [regressions](../tungsten-satori/spec/dyadic_laser_solver_spec.sat).

#### Variable alphabets and packing bounds

Import [dyadic_radix_solver](../tungsten-satori/prelude/dyadic/radix_solver.sat).
`db.triangle_103` certifies the (2,2,4) comparison to 103 units at
every arity. `db.triangle_89` gives 37 symmetric triangles for
89 binary factors. `db.radix_refines` preserves the definite answers
of `db.laser_decide`. At 102 the radix solver returns `dnet_unknown`.

```text
#eval db.hull_rate db.radix_bounds 2 2 4
#eval db.radix_decide 0 (dnet.Word.mk 1 2 2 4) (dnet.unit 103)
```

The price is 127/19. The decision is `dnet_yes`. For a custom
certificate import [dyadic_radix_word](../tungsten-satori/prelude/dyadic/radix_word.sat).
A plan `dlx.Plan.mk q n a b c k m i j l D` uses n positions and
a positive alphabet size q. It checks the two word selection tests
from the preceding section and (q+2)^n ≤ k 2^D. To bound powers
X,Y,Z it also checks 2^X ≤ q^c, 2^Y ≤ q^b, 2^Z ≤ q^a.
`db.radix_word` handles a common multiplier on these exponents.
[The tests](../tungsten-satori/spec/dyadic_radix_solver_spec.sat)
exercise both paths.

The [block interface](../tungsten-satori/prelude/dyadic/laser_block.sat)
allows an arbitrary term count r. Each zero slice must impose equality
of the other two active symbols. The first two local maps must have
dyadic entries. `db.block_order` then extracts the tagged product
of three alphabets, using only `trw.Family` for the schedules.
[The construction](../tungsten-satori/prelude/dyadic/radix_block.sat)
works uniformly with r = q+2. The unrestricted third map divides by
12 q². [The exact price theorem](../tungsten-satori/prelude/dyadic/radix_exact.sat)
keeps the logarithms of q, q+2 and k before rounding.

In the other direction, [mask packing](../tungsten-satori/prelude/ternary_family_capacity.sat)
implies k X^b Y^(n−b) ≤ (X+Y)^n for any letter count b in the family.
`trw.all_prices` combines two such inequalities to test an outer
price triple simultaneously for every family of the specified shape.

[Five-site tests](../tungsten-satori/prelude/dyadic/graph_radix_solver.sat)
use 15 peak ≤ 44 margin alongside the cuts.
[Extension bounds](../tungsten-satori/prelude/dyadic/radix_excess.sat)
give the strict relative comparison above 112L/185 when W ≥ 9L/10.

#### Exact block sizes and signed weights

Import [dyadic_block_plan](../tungsten-satori/prelude/dyadic/block_plan.sat).
For a fixed plan and fixed target powers, `dlx.plan_complete` proves
that `dlx.fits` succeeds exactly when some real table with the three
prescribed zero slices passes the same tests. `dlx.unsigned_complete`
gives the corresponding test `dlx.unsigned_fits` for nonnegative entries.
See the [boundary cases](../tungsten-satori/spec/dyadic_block_rank_spec.sat).

* `dlx.exact_size` characterizes the dimensions of valid dyadic
  blocks. For positive q the minimum r is q+2. `dlx.build q r`
  realizes any larger size by padding the third map with zeros.
* `dlx.normal` gives a common system of normalized rows at the minimum
  when q ≥ 2. `dlx.signature` shows that exactly one product of the
  three absence entries is negative. For q = 1 the three terms of
  `dlx.spokes 1` have zero products throughout.
* `dlx.unsigned_minimum` gives the exact nonnegative cost 3q.
  `dlx.box` rules out any gain over the box of prices for r ≥ 2q.
  Consequently any block cutting the box must have q ≥ 3 and
  q+2 ≤ r < 2q, with at least one negative entry.

[The finite checker](../tungsten-satori/prelude/dyadic/block_check.sat)
reports the number of failing ordered pairs in `dlx.errors B`.
`dlx.check_iff` proves equivalence with the real slice equations
and positive width. For integer maps A and D on the first two sites
and a real map C on the third, use `dlx.integer_check` and `decide`
to prove validity of `dlx.integer_table q r A D C`.

`db.real_block_order` uses a replacement dyadic table of the same
size. The coefficients on triples of active letters may change.
`db.real_block_exact` proves the unrounded price inequality at all
triangle arities. These statements concern the specified extraction
using ternary schedules. Six degree patterns give a stronger
comparison below.

#### Six local degree patterns

Import [dyadic_six_solver](../tungsten-satori/prelude/dyadic/six_solver.sat).
`db.triangle_94` compares (2,2,4) to 94 units at every arity.
`db.triangle_43` pays for 18 symmetric triangles with 43 binary
factors. `db.six_refines` preserves every definite radix answer.

```text
#eval db.hull_rate db.six_bounds 2 2 4
#eval db.six_decide 0 (dnet.Word.mk 1 2 2 4) (dnet.unit 94)
#eval db.six_decide 0 (dnet.Word.mk 1 2 2 4) (dnet.unit 93)
```

The answers are 131/20, `dnet_yes` and `dnet_unknown`.
For an individual certificate import [dyadic_six_word](../tungsten-satori/prelude/dyadic/six_word.sat).
A plan `cw6.Plan.mk q n a b c d e f k m D` uses n positions,
q active letters and the counts of 011, 101, 110, 200, 020, 002
in that order. The first three counts supply the edges in reverse
coordinate order. The last three positions of the histogram
contribute no active letters. They give extra choices of schedules.
[The spec](../tungsten-satori/spec/dyadic_six_solver_spec.sat)
includes a direct comparison via `db.six_word`.

[The block](../tungsten-satori/prelude/dyadic/six_block.sat) adds
a letter of degree two at each site and retains q+2 terms.
[Matching](../tungsten-satori/prelude/six_matching.sat) uses the
histogram to bound conflicts and isolates k tags. The degrees A and C
determine the digit 3A+C at each position. A common weighted sum
of those digits forces the tag relation x+2y = 3z.
[Extraction](../tungsten-satori/prelude/dyadic/six_order.sat)
uses the equality case of 3z² ≤ x²+2y² to keep equal tags.
[The dual price test](../tungsten-satori/prelude/six_dual_prices.sat)
applies to arbitrary families satisfying the schedule interface,
including those for which the sufficient matching test fails.

[The five-site solver](../tungsten-satori/prelude/dyadic/graph_six_solver.sat)
uses 7 peak ≤ 22 margin alongside the cuts. [Extension bounds](../tungsten-satori/prelude/dyadic/six_excess.sat)
give the strict relative comparison above 25L/44 when W ≥ 9L/10.

#### Three projection prices and mixed alphabets

Import [dyadic_joint_solver](../tungsten-satori/prelude/dyadic/joint_solver.sat).
The solver uses all nine previous directions, with improved bounds
80 S ≤ 191 L and 511 (S + z) ≤ 1671 L and their permutations.
Here S = x + y + z. `db.joint_refines` preserves every definite
answer of `db.six_decide`. [The spec](../tungsten-satori/spec/dyadic_joint_solver_spec.sat)
includes cancellation, negative decisions and strict gains.

```text
#eval db.hull_rate db.joint_bounds 2 2 4
#eval db.joint_decide 0 (dnet.Word.mk 16 2 2 4) (dnet.unit 1489)
#eval db.joint_decide 0 (dnet.Word.mk 1 2 2 4) (dnet.unit 93)
```

These return 3342/511, `dnet_yes` and `dnet_unknown`.
The [five-site test](../tungsten-satori/prelude/dyadic/graph_joint_solver.sat)
requires the cuts and 31 peak ≤ 98 margin. The
[extension bound](../tungsten-satori/prelude/dyadic/joint_excess.sat)
uses the strict threshold 4293 L / 10220 for W ≥ 19 L / 20.

[Three-site prices](../tungsten-satori/prelude/six_integer_prices.sat)
use rows `sdp.Row.mk p X Y Z T` with three positive bucket weights
summing to T(q+2). The exponent p may vanish. `sdp.test` checks six
integer products, one per local degree pattern. For a varying
alphabet Q, [mx.bound](../tungsten-satori/prelude/six_mixed_prices.sat)
requires fixed exponents across positions and injectivity of each
projection. Its conclusion bounds schedules, without assuming a
common histogram or constructing a spectral point.

#### The lower face of the three-wire spectrum

At ordinary arity zero, write x, y, z for the multiplicative rates
of ap, bp, ab. The minimum product is 4. Every triple in [1,2]³
with xyz = 4 is attained by one valuation.
[The face theorem](../tungsten-satori/prelude/dyadic/triangle_facet.sat)
also transports these triples to positive arities. There an idle
site changes the minimum product to 1. The upper boundary of the
spectrum remains a separate problem.

[The comparison solver](../tungsten-satori/prelude/dyadic/facet_split.sat)
uses the least attainable z at fixed x,y. This is 4/(xy) for
arity zero and max(x/y,y/x) for positive arity. For `db.facet_test d a b`,
the left expression uses index 0 for ap and every other index for bp.
The right expression uses 0 for ap, 1 for bp and every higher index
for ab. Weak order and strict gain are both exact. The
[split tests](../tungsten-satori/spec/dyadic_facet_solver_spec.sat)
avoid general Boolean elimination by checking rational bands.

For a positive expression e, `db.cycle e` is the direct sum of
its three cyclic rotations. [The integer solver](../tungsten-satori/prelude/dyadic/cycle_size.sat)
returns the largest k with `db.newBelow d (sc.num db.new k) (db.cycle e)`.
At arity zero the minimum of x³+y³+z³ is 12, attained at three
equal cube roots of four. The [cyclic tests](../tungsten-satori/spec/dyadic_cycle_test_spec.sat)
verify the tie, reject 13 and compute the degree-30 threshold.
All these comparisons use the asymptotic preorder.

#### Hamiltonian cycles of any length

Let n = d+2 be the number of old sites and L = s log 2 for s > 0.
On any Hamiltonian cycle the sum of the edge prices is at least 2L.
[The face theorem](../tungsten-satori/prelude/dyadic/hamiltonian.sat)
realizes every list of prices in [0,L] totaling 2L. With upper budgets
in that interval, feasibility is equivalent to their sum being at
least 2L. The order of the vertices is arbitrary.

For a positive semiring expression e, `db.tour d e` adds the n
rotations around the cycle. In row i the variable k reads the edge
k steps ahead of i. [The minimum](../tungsten-satori/prelude/dyadic/polygon_minimum.sat)
is n times e at equal rates t, where t^n = 4 and 1 ≤ t ≤ 2.
The same formula with multiplier m works for any m-row table in which
each column visits every edge equally often. Rows may repeat.
All these sums have a common minimizing valuation on a fixed cycle.

[The solver](../tungsten-satori/prelude/dyadic/tour_fast.sat) finds
the largest integer demand below such a sum in the old asymptotic
order. For the sum of the individual wires, `db.tour_units` proves
strict gain at n+1 and failure at n+2 whenever n ≥ 3. At n = 2 both
edges name the same wire and the threshold is 4 with equality.
The [examples](../tungsten-satori/spec/dyadic_tour_solver_spec.sat)
also cover mixed degrees, reducible polynomials and custom tables.

#### Exchanging two matchings

Let L = s log 2 and write d(i,j) for the price of the binary
diagonal on sites i,j. On any four distinct active sites, if
d(0,2) = d(1,3) = L, then either d(0,1) = d(2,3) = 0 and
d(0,3) = d(1,2) = L, or the two outcomes are exchanged.
[The proof](../tungsten-satori/prelude/dyadic/antipodes.sat)
uses no perimeter assumption. For an alphabet of size k, the two
original wires are a restriction of the swapped wires (03,12)
plus k(k+1)/2 copies of the binary 23 wire. The local maps have
integer coefficients. With k = 2^n the valuation inequality at
all n forces a full-price side, then the interval equations give
the other three sides.

[The numerical test](../tungsten-satori/prelude/dyadic/matching_gap.sat)
also gives strict inequalities at finite k. If all four sides
cost at most L/2, k = 16 gives d(0,2) + d(1,3) < 31L/16.
On the minimum-perimeter face the checker can use the difference
table to bound the sides, even when they are themselves chords.
See [the regression cases](../tungsten-satori/spec/dyadic_chord_gap_spec.sat).

#### Scalar terms in matching exchange

[The second restriction](../tungsten-satori/prelude/dyadic/scalar_exchange.sat)
uses both alternative matchings, k(k−1)/2 copies of the unit and
k copies of each of the binary diagonals 01 and 23. It works for
every positive alphabet size k. The second fold of the alternating
sum separates all four factors of each unordered pair.

[Exact root comparisons](../tungsten-satori/prelude/dyadic/alphabet_roots.sat)
transfer binary prices to arbitrary alphabets. Suppose 03 and 12
together cost at most L and each of 01 and 23 costs at most L/2.
At 55 letters the valuation of the two original wires is at most
1751. Since 1751²² < 55⁴¹ the sum of their binary prices is strictly
less than 41L/22. A full diagonal leaves strictly less than 19L/22
for the other. [The proof](../tungsten-satori/prelude/dyadic/square_bound.sat)
does not require a tour or perimeter assumption.

#### Optimizing the matching alphabet

Let A and B bound the two competing sums in units of L. For k ≥ 2
other than eight, [the logarithmic bound](../tungsten-satori/prelude/dyadic/matching_log.sat)
on the normalized target sum is log C(k) / log k, with

    C(k) = k^A + k^B + k(k+1)/2 + 1.

[The convexity proof](../tungsten-satori/prelude/exponential_cost_minimum.sat)
tests a candidate exponent r by looking at C(exp t) exp(−rt).
This is a positive sum of exponentials. A value below one between
two values above one rules out every size outside that interval.
[Three samples](../tungsten-satori/prelude/dyadic/matching_optimizer.sat)
suffice if the middle sample is the only admissible interior integer.

At A = B = 1, [the unique optimal size](../tungsten-satori/prelude/dyadic/matching_minimum.sat)
is 27. Its cost is 433 and its partner bound is log(433)/log(27) − 1.
[The certificate limits](../tungsten-satori/prelude/dyadic/uniform_barrier.sat)
exclude a strict partner bound of 21/25 by any of the four matching
formulas at these caps. The first rational improvement on 16/19
occurs at denominator 329 and gives 277/329. Sharpness for actual
spectral points remains open.

[The denominator theorem](../tungsten-satori/prelude/dyadic/matching_precision.sat)
works at unequal caps as well. Two rational bounds around the
optimal exponent and a determinant-one test certify the best
strict ratio up to a given denominator. For caps 2/3 and 4/3 the
best shifted ratio through denominator 329 is 151/81 at 39 labels.

[The rank obstruction](../tungsten-satori/prelude/matching_rank_barrier.sat)
also covers alternative scalar decompositions. Let T and F be the
identity and swap matrices on ordered pairs of labels. When x and x+y
are nonzero, the matrix xT + yF has rank at least k(k+1)/2. After
one product of pairings on 01 and 23, the r remaining products must
satisfy (2k+r)^25 > k^46 for k ≥ 2. Thus charging k for each competing
matching and one for each extra term cannot yield 21/25 in this case.
For arbitrary pairings the alternating case y = −x is exceptional.

When the r additional products are simple four-factor terms,
[the alternating bound](../tungsten-satori/prelude/matching_alternating_rank.sat)
gives 2(r+1) ≥ (k−1)(k+4) for k ≥ 3. The ordinary alternating
flattening contributes k(k−1)/2 dimensions. Symmetric contractions
force k−1 further dimensions on each side. Hence the [price
obstruction](../tungsten-satori/prelude/matching_all_signs.sat)
holds for all coefficients with x ≠ 0, including k = 2 by direct cost.

[The sharper rank bound](../tungsten-satori/prelude/matching_simple_rank.sat)
forces r ≥ k(k+1)/2 for k ≥ 3. If x = y, equality in the earlier
flattening bound would give r biorthogonal pairs in k dimensions,
which is impossible. If x ≠ y the bound gains at least k−3 terms.
[The exact price window](../tungsten-satori/prelude/matching_price_window.sat)
for beating log(433)/log(27) requires 23 ≤ k ≤ 32, x = y and
r = k(k+1)/2. The least numerical charge exponent is log(403)/log(26).
Existence of a decomposition at the minimum is a separate question.

#### A 23-label integral construction

[Eleven blocks](../tungsten-satori/prelude/cyclic_frame_23.sat)
and their translates modulo 23 supply 253 pairs of integer vectors.
Another 23 pairs come from the coordinate axes. The squared pairing
matrix has diagonal 900 and off-diagonal entries 36. In symmetric
coordinates its [inverse](../tungsten-satori/prelude/finite/gram_inverse.sat)
gives a [coefficient identity](../tungsten-satori/prelude/matching_frame_23.sat)
for 129600(T + F) with one product of pairings and 276 simple terms.
The [integral maps](../tungsten-satori/prelude/dyadic/simple_exchange.sat)
convert such identities into restrictions in the old asymptotic order.

With prices in units of s log 2 for s positive, the [new sum
bound](../tungsten-satori/prelude/dyadic/frame_log.sat) is log(322)/log(23)
when each competing sum is at most one. A full diagonal forces its
partner strictly below 218/259. For a uniform square and the five
rules together, [the least strict sum ratio](../tungsten-satori/prelude/dyadic/frame_budget.sat)
through denominator 329 is 477/259. It first improves at denominator
379. Sharpness for spectral points is open. To improve the logarithmic
bound in this simple-term family [requires](../tungsten-satori/prelude/matching_frame_window.sat)
24 through 30 labels, equal coefficients and the triangular term count.

For symmetric unsquared pairings with constant diagonal R and
constant off-diagonal magnitude b, [the trace identity](../tungsten-satori/prelude/symmetric_frame_trace.sat)
forces R² = (k+2)b² when the diagonal magnitude is larger and b is
positive. If the ratio of magnitudes is rational, square descent
excludes sizes 24 through 33. [The minimum theorem](../tungsten-satori/prelude/matching_frame_minimum.sat)
checks these hypotheses on the 23-label example and proves its
uniform score optimal in this class.

For k ≥ 2, take two arbitrary lists of n = k(k+1)/2 real vectors
of length k. Suppose the squared pairings have one level on the
diagonal and a distinct level off it. [Separation](../tungsten-satori/prelude/frame_level_separation.sat)
forces a positive off-diagonal value e, and the diagonal value is
larger for k ≥ 3. With larger diagonal squares, [sign correction](../tungsten-satori/prelude/frame_sign_rigidity.sat)
and [the ratio theorem](../tungsten-satori/prelude/asymmetric_frame_ratio.sat)
force the diagonal value (k+2)e. Above dimension three, k+2 must
be an odd square. Neither symmetry nor rationality is required.

Put Pₜ = aₜaₜᵀ and Qₜ = bₜbₜᵀ. Consider the centered identity

    c Σₜ Pₜ ⊗ Qₜ − (Σₜ Pₜ) ⊗ (Σₜ Qₜ) = x(T+F).

For 2 ≤ k < 47 at the triangular count, [the parameter theorem](../tungsten-satori/prelude/centered_frame_range.sat)
proves that x > 0 is possible exactly at k = 2, 3, 7, 23 with
c = n+k+1. Negative x requires k = 2 and c = 2, which suffice.
For any k ≥ 2, any number n of terms and either sign of nonzero x,
[the minimum proof](../tungsten-satori/prelude/centered_frame_minimum.sat)
gives log(322)/log(23) as the optimal uniform score. Any improvement
on the shifted score requires k = 23, n = 276, c = 300 and x > 0.
The next section extends the minimum to four independent factors.

#### Unrestricted simple terms and a free correction product

For k ≥ 4, n = k(k+1)/2 and x ≠ 0, [the criterion](../tungsten-satori/prelude/simple/pairing_criterion.sat)
proves that an identity `sfm.simple` with multipliers x and y exists
exactly when x = y and there are two lists of n real k-vectors with
pairing matrix S satisfying

    Sᵢⱼ² = 1 if and only if i ≠ j.

The reconstruction weights each term by 2x/(Sᵢᵢ²−1). The
[residual argument](../tungsten-satori/prelude/simple/pairing_converse.sat)
supplies the correction even when the matrix of squared pairings
is singular. At k = 3 the same equivalence holds for x = y ≠ 0.

For k ≥ 4 the off-diagonal signs [determine every diagonal entry](../tungsten-satori/prelude/simple/pairing_completion.sat).
All pairings are rational and the two lists can be chosen rational.
The earlier reduction of a strict improvement to dimensions 24 through
30 would require varying diagonal magnitudes. [Rational coefficients with x = y = 1](../tungsten-satori/prelude/simple/rational_window.sat)
suffice for that search. The [parity bound](../tungsten-satori/prelude/simple/pairing_units.sat)
requires at least r−k+2 diagonal entries to be ratios of odd integers.
[Walsh compression](../tungsten-satori/prelude/simple/walsh_listing.sat)
and [diagonal rigidity](../tungsten-satori/prelude/finite/diagonal_rigidity.sat)
sharpen this to r−k+13 for k = 24 through 26 and r−k+14 for k = 27
through 30. In particular, at least 338 of 351 entries must pass at
k = 26. [The combined criterion](../tungsten-satori/prelude/simple/walsh_window.sat)
keeps the original equivalence. [The dyadic argument](../tungsten-satori/prelude/simple/dyadic_window.sat)
also bounds the number of entries congruent to either sign modulo
each power of two. In dimension 26, thirteen parity exceptions force
at least 235 entries modulo eight and fifteen modulo sixteen to agree
with a sign. The [certificate checker](../tungsten-satori/prelude/simple/dyadic_certificate.sat)
applies even when only some diagonal entries are known.
In dimension six [the augmented Walsh argument](../tungsten-satori/prelude/simple/pairing_no_six.sat)
rules out 21 terms even with independent factors. For a nonzero
first multiplier, `sfm.six_rank` gives a lower bound of 22 terms.
In dimension five [the constant column](../tungsten-satori/prelude/simple/pairing_no_five.sat)
forces incompatible values for the trace at equality. Under the
same hypothesis, `sfm.five_rank` gives a lower bound of 16 terms.
[The spanning argument](../tungsten-satori/prelude/simple/walsh_spanning.sat)
requires nine distinct labels among eight in dimension four, so
`sfm.four_rank` gives at least 11 terms. For 4 ≤ k ≤ 7 and x ≠ 0,
[`sfm.through_seven`](../tungsten-satori/prelude/simple/pairing_small.sat)
proves that a triangular formula for xT + yF exists exactly when
k = 7 and x = y.

For a triangular pairing in dimension k ≥ 4,
[`spn.many`](../tungsten-satori/prelude/simple/pairing_inertia.sat)
gives two possibilities. All squared diagonals equal k+2, an odd
square, or at least k−1 diagonal magnitudes are below one and at
least one exceeds one. In the first case
[`spn.outer`](../tungsten-satori/prelude/simple/pairing_outer.sat)
classifies all assignments through k = 46, including independent
signs in dimensions 7 and 23.
[`spn.proper_window`](../tungsten-satori/prelude/simple/pairing_proper.sat)
requires at least 12 proper odd-over-odd fractions in dimensions
24–26 and 13 in dimensions 27–30, alongside the dyadic constraints.
If the prescribed diagonal entries all have power-of-two denominators,
[`spn.dyadic_iff`](../tungsten-satori/prelude/simple/pairing_dyadic.sat)
proves the same classification through k = 46 without any magnitude
hypothesis. The pairing vectors themselves may have arbitrary real entries.
The [unrestricted theorem](../tungsten-satori/prelude/simple/pairing_classification.sat)
now rules out the entire mixed case. For k ≥ 4 every diagonal
square is k+2, an odd square. For any partial list at distinct
in-range positions, [completion](../tungsten-satori/prelude/simple/pairing_sample.sat)
is equivalent to these squares being correct and the existence of
a two-level squared frame in dimension k. Through dimension 46 the
triangular pairing exists exactly at k = 2, 3, 7, 23 for k ≥ 2.
Dimension three allows nonconstant magnitudes.

For k ≥ 2 and any number n of terms with x or y nonzero,
[`sfm.optimal`](../tungsten-satori/prelude/simple/score_optimal.sat)
gives log(2k+n)/log k ≥ log(322)/log(23). Among realizable formulas,
equality and a strict improvement on log(433)/log(27) both select
k = 23, n = 276, x = y. Every nonzero common multiplier works.
Sharpness of the bound on spectral points remains open.

#### Euclidean reconstruction and strongly regular graphs

For k ≥ 4 the two lists can be replaced by a single list
[`spn.euclidean`](../tungsten-satori/prelude/simple/pairing_euclidean.sat).
A sign matrix with diagonal a > 0, a² = k+2 and off-diagonal entries
±1 gives an exact test. Its row products must be c times the
corresponding matrix entries, where ac = k+1+n. The
[projection proof](../tungsten-satori/prelude/finite/projection_gram.sat)
recovers real vectors with that Gram matrix in k coordinates.
After normalizing one column and deleting the corresponding row and
column, the negative entries give a [strongly regular graph](../tungsten-satori/prelude/simple/pairing_graph.sat).
For k = 47 this gives an equivalence with parameters (1127, 486, 165, 243).
The equivalence leaves existence open.

#### An incidence criterion for dimension 47

The [binary criterion](../tungsten-satori/prelude/graph47/unlabelled.sat)
is equivalent to existence of the frame. Each of 960 rows has 66 ones
among 165 columns. Two marked rows determine three classes from
intersection sizes. Distinct rows in the same class intersect in
18 or 30 columns, and rows in different classes intersect in 21 or 33.
In the first class the column product matrix must be 72I + 56J − 24F
for a strongly regular graph F with parameters (165, 36, 3, 9).
These conditions suffice. They force all three classes to have size
320 and every row b to satisfy Fb = 18·1 − 9b. For each fixed F,
[at most 44 columns](../tungsten-satori/prelude/graph47/decoder.sat)
determine every such row. Existence of the table remains open.

Joining rows with intersection 18 in a full class gives a
[strongly regular graph](../tungsten-satori/prelude/graph47/row_graph.sat)
with parameters (320, 99, 18, 36). Each outside row is
[equivalent](../tungsten-satori/prelude/graph47/duality.sat) to the
176 members it meets in 21 columns. A set of 176 members works
exactly when each column occurs 56 or 80 times among them. The
[three-table test](../tungsten-satori/prelude/graph47/dual_table.sat)
uses this encoding for both other classes.

#### Recovering a missing line and sampling the table

Let N = k(k+1)/2 and a > 0 with a² = k+2. A list of N−1 vectors
in k coordinates with squared norms a and off-diagonal inner
products ±1 [extends](../tungsten-satori/prelude/finite/equiangular_completion.sat)
by one vector, unique up to sign on the bounded coordinates.
If S is its frame operator, the missing outer product is
a(k+1)I/2 − S. For 4 ≤ k < 47 such a list exists exactly at 7 and 23.

In dimension 47, every compatible 959-row family extends by the
unique row whose j-th bit is 384 minus the previous column sum.
The [ordered test](../tungsten-satori/prelude/graph47/ordered_table.sat)
uses consecutive groups of 320, 320 and 319 rows.
The [sparse criterion](../tungsten-satori/prelude/graph47/sparse_table.sat)
reconstructs these rows from at most 47,520 bits plus at most
44 row and column index pairs. It checks every pivot and all
incidence conditions after interpolation. Existence remains open.

#### Completing two lines and recognizing the rest

At the same angle, [two missing lines](../tungsten-satori/prelude/finite/equiangular_pair.sat)
can always be restored, up to signs and order. The proof first
completes the simplex of outer products in symmetric matrix space.
A fourth-moment identity forces the two remaining matrices to be
outer products. This also gives the two-short classification for
4 ≤ k < 47, again exactly 7 and 23.

For an existing full frame, [the angle test](../tungsten-satori/prelude/finite/frame_rigidity.sat)
recovers the omitted lines after up to k deletions, or k+1 when
k is odd. This last conclusion assumes that a completion exists.

In dimension 47, [every valid 958-row table extends](../tungsten-satori/prelude/graph47/pair_completion.sat).
For m between 912 and 958, [a valid family extends](../tungsten-satori/prelude/graph47/prefix_test.sat)
exactly when at least 958−m distinct blocks pass the individual
row tests and every pair of distinct passing blocks has an allowed
intersection for its labels. The [sampled prefix](../tungsten-satori/prelude/graph47/prefix_sample.sat)
uses at most 45,452 entries plus 44 pivot pairs. This counts the
input to the 912-row test. Checking the remaining candidates could
still take substantial work. Existence at 47 stays open.

#### Completing several missing lines

Set N = k(k+1)/2. For k ≥ 3, if d ≥ 1 and (d−1)² < k+2 then
[any N−d lines at the prescribed angle extend](../tungsten-satori/prelude/finite/frame_completion.sat).
Their remaining lines are uniquely determined. This covers three
missing lines in dimension 7, five in dimension 23 and seven in
dimension 47. The [three-line proof](../tungsten-satori/prelude/finite/equiangular_triple.sat)
also handles an empty planar input, where uniqueness need not hold.

At 47, any [953 valid rows](../tungsten-satori/prelude/graph47/seven_rows.sat)
extend to 960. The [sampled 953-row criterion](../tungsten-satori/prelude/graph47/short_sample.sat)
uses at most 47,256 bits plus the pivot indices. For the smaller
912-row input, [a greedy search](../tungsten-satori/prelude/graph47/greedy.sat)
can take any fitting row and stop at 953. A failed search must
establish that no row fits at the stopping point. Alternatively,
[41 fitting blocks](../tungsten-satori/prelude/graph47/candidate_bound.sat)
suffice when all candidates are checked for conflicts. These are
checked criteria. Existence in dimension 47 remains open.

A [residual rank test](../tungsten-satori/prelude/finite/residual_completion.sat)
allows up to k missing lines. The [basis criterion](../tungsten-satori/prelude/simple/pairing_basis.sat)
is equivalent to existence using k(k−1)/2 vectors. The test
is sufficient for completion of a fixed list. A
[seven-dimensional example](../tungsten-satori/prelude/finite/fano_frame.sat)
shows why a failed test cannot exclude that list.

At 47, [913 rows and a Gram matrix test](../tungsten-satori/prelude/graph47/rank_table.sat)
suffice. The [895-row code](../tungsten-satori/prelude/graph47/short_code.sat)
restores 18 rows by subtraction from pair counts before this test.
The [sampled criterion](../tungsten-satori/prelude/graph47/compact_sample.sat)
uses at most 44,704 incidence bits and 960 index bits, including
the pivot count. This is an input bound. Finding a passing input
remains open.

[Orienting normals](../tungsten-satori/prelude/finite/normal_orientation.sat)
removes the need for an onto contraction. With d ≤ k and
(d−2)(d−1) < 2(k+2), [completion and recognition](../tungsten-satori/prelude/finite/normal_completion.sat)
hold without a supplied rank test. The [new list criteria](../tungsten-satori/prelude/simple/pairing_normal.sat)
at dimension 47 require 1,117 lines, or 1,080 with an
invertible residual.

The [949-row criterion](../tungsten-satori/prelude/graph47/eleven_sample.sat)
uses only the table conditions. From 912 ordered rows,
[a run](../tungsten-satori/prelude/graph47/earlier_stop.sat)
now takes at most 37 insertions. With the shifted Gram test
and a different row order, [894 retained rows](../tungsten-satori/prelude/graph47/normal_sample.sat)
give a bound of 45,620 bits including indices. Existence in
dimension 47 remains open.

#### Two missing directions

For k ≥ 9, [completion and recognition](../tungsten-satori/prelude/finite/plane_completion.sat)
hold for d ≤ k missing lines when (d−3)(d−1) < 3(k+2).
The proof finds [two spanning contractions](../tungsten-satori/prelude/finite/plane_pair.sat)
and an invariant subspace where the associated operators commute.
It extracts [common signs](../tungsten-satori/prelude/finite/plane_extraction.sat)
there. At dimension 47 the starting list needs 1,114 lines,
or [1,079 with a nonsingular residual](../tungsten-satori/prelude/simple/pairing_plane.sat).
A compatible table with 946 rows suffices. In basis order,
the [893-row sample](../tungsten-satori/prelude/graph47/plane_sample.sat)
uses at most 45,576 bits including indices and requires the
shifted Gram test on 911 rows. Existence remains unresolved.

#### Completion with two designated rows

[Mixed product compression](../tungsten-satori/prelude/finite/mixed_compression.sat)
bounds how many scalar equations suffice to kill a family of outputs.
[Common sign extraction](../tungsten-satori/prelude/finite/central_signs.sat)
works when two images span and their intersection has dimension greater
than half the target dimension. The [trace](../tungsten-satori/prelude/finite/trace_codimension.sat)
and [stack](../tungsten-satori/prelude/finite/stack_codimension.sat)
lemmas handle arbitrary codimension.

At k = 47, a [linear rank test](../tungsten-satori/prelude/finite/anchor_rank.sat)
on the first two rows and all the dyads allows completion from 1,110
lines, or 1,077 with a nonsingular residual. Both [list criteria](../tungsten-satori/prelude/simple/pairing_anchor_rank.sat)
are equivalent to full existence because one can select suitable
prefixes of any full frame. The earlier 1,114 and 1,079 criteria
remain available without this additional test. Existence is open.

#### Completion by averaging normal projections

At dimension 47 and absolute cosine 1/7, the
[completion theorem](../tungsten-satori/prelude/finite/fifteen_completion.sat)
now needs 1,113 lines with no additional hypotheses. The proof
[finds two spanning contractions](../tungsten-satori/prelude/finite/overlap_pair.sat)
by bounding how much their normal spaces overlap on average.
In the three-normal case at least 25,001 ordered pairs span.
The [existence criterion](../tungsten-satori/prelude/simple/pairing_fifteen.sat)
also holds for every intermediate length up to 1,128.

The [ordered table](../tungsten-satori/prelude/graph47/fifteen_rows.sat)
needs 945 rows. The [sample](../tungsten-satori/prelude/graph47/fifteen_sample.sat)
uses at most 46,904 incidence bits plus the pivot indices.
A 912-row prefix now takes 33 successful greedy choices.
These equivalences leave existence open.

#### Completion with sixteen missing lines

At the same angle and dimension, [1,112 lines suffice](../tungsten-satori/prelude/finite/sixteen_completion.sat).
The extension preserves each input vector. Its last sixteen lines
are exactly the compatible lines, up to sign. This requires no rank
test. The proof uses [products of linear forms](../tungsten-satori/prelude/finite/product_probes.sat)
to choose four tests under the assumption that no two images span.
Their [six edges](../tungsten-satori/prelude/finite/six_equations.sat)
then confine every normal space to one subspace of dimension at most
six. The [upper](../tungsten-satori/prelude/finite/projection_cost.sat)
and [lower](../tungsten-satori/prelude/finite/contraction_energy.sat)
bounds on the energy there contradict one another.

The [list criterion](../tungsten-satori/prelude/simple/pairing_sixteen.sat)
and the [ordered table criterion](../tungsten-satori/prelude/graph47/sixteen_sample.sat)
are equivalent. The latter needs 944 rows, at most 46,860 incidence
bits and at most 44 pivot pairs. From 912 rows, 32 successful
greedy choices suffice. Neither criterion establishes existence.

#### Completion with three normal directions

The [general proof](../tungsten-satori/prelude/normal_edge_completion.sat)
works for dimension k ≥ 32 and d missing lines with d < k and
(d−4)(d−1) < 4(k+2). At absolute cosine 1/√(k+2), the target
size is k(k+1)/2. This covers 16, 20, 24 and 28 missing lines
for k = 47, 79, 119 and 167 respectively.

If no pair spans, [factoring the edge measurements](../tungsten-satori/prelude/normal_edge_factor.sat)
gives [a linear functional taking only signs on the given rows](../tungsten-satori/prelude/normal_edge_signs.sat).
The [length proof](../tungsten-satori/prelude/normal_edge_length.sat)
then turns it into a compatible vector. This argument also recovers
the dimension-47 result independently of the projected energy
estimates. The hypotheses still require a starting family.

#### Completion with seventeen missing lines

In dimension 47 at absolute cosine 1/7,
[1,111 lines suffice](../tungsten-satori/prelude/finite/seventeen_completion.sat).
The extension to 1,128 lines preserves the input and recognizes every
omitted line up to sign. Existence of a starting family remains open.

The [support inverse](../tungsten-satori/prelude/finite/supported_inverse.sat)
gives explicit image projectors. In rank 13, a
[weighted comparison](../tungsten-satori/prelude/finite/seventeen_rank.sat)
of these projectors forces a spanning pair. Higher ranks leave at
most three normal directions, so the earlier edge argument applies.

The [list](../tungsten-satori/prelude/simple/pairing_seventeen.sat)
and [ordered table](../tungsten-satori/prelude/graph47/seventeen_sample.sat)
criteria use the same threshold. The latter needs 943 rows and
at most 46,816 incidence bits plus 44 pivot pairs. Starting with
912 valid rows in class order, 31 successful greedy choices suffice.

#### Weighted variance and completion

The [weighted variance theorem](../tungsten-satori/prelude/finite/variance_completion.sat)
extends a family of k(k+1)/2 − d lines with absolute cosine
1/√(k+2) to k(k+1)/2 lines whenever k ≥ 32, d < k and
3d(d−1) < 16(k+1). The given vectors stay fixed. This allows
21, 25 and 30 missing lines in dimensions 79, 119 and 167.

#### Completion by skew compression and the Jacobi identity

For k ≥ 47 the [skew completion theorem](../tungsten-satori/prelude/finite/skew_completion.sat)
allows d < k vacancies with **d(d−1) < 8(k+1)**. It fixes the
original vectors and identifies every compatible omitted line up
to sign. In dimensions 47, 79, 119 and 167 the bound allows
20, 25, 31 and 37 vacancies respectively.

The [eighteen-vacancy obstruction](../tungsten-satori/prelude/finite/eighteen_obstruction.sat)
leaves one common normal direction. [Skew compression](../tungsten-satori/prelude/finite/skew_compression.sat)
bounds the number of equations needed to kill the commutators.
If the first signed image is too small, the opposite sign supplies
three pivots for a [Jacobi identity](../tungsten-satori/prelude/finite/jacobi_extension.sat).
It determines the missing diagonal entries in a one-dimensional
extension of the operators. [Sign extraction](../tungsten-satori/prelude/finite/invariant_extraction.sat)
then works on an invariant image. This resolves the obstruction
and extends to the full range above.

In dimension 47 the [list criterion](../tungsten-satori/prelude/simple/pairing_twenty.sat)
uses 1,108 lines. The [ordered table](../tungsten-satori/prelude/graph47/twenty_sample.sat)
uses 940 rows, at most 46,684 incidence bits and up to 44 pivot
pairs. From 912 valid rows in class order, take any fitting row
until reaching 940 or exhausting the choices. Reaching 940 is
equivalent to completability. Existence of a starting family
remains open.

#### Completion with two common normals

For k ≥ 47 the [completion and recognition theorem](../tungsten-satori/prelude/finite/double_completion.sat)
allows d < k missing lines when **d(d−1) < 9(k+1)**. When k+2 is
the square of an integer a, this covers exactly the gaps through 3a.
For example, the new sufficient prefix sizes in dimensions 47, 79,
119 and 167 are 1,107, 3,133, 7,107 and 13,989 respectively.

The [pair selection lemma](../tungsten-satori/prelude/finite/balanced_pair.sat)
bounds both the overlap of the two normal spaces and the trace
comparing the two maps. When every pair has at least two common
normals, the selected pair has exactly two. The trace bound keeps
both signs active unless a sign functional is already available.
[Separation](../tungsten-satori/prelude/finite/opposite_separation.sat)
assigns orthogonal directions to the two signs. The [restricted
extension](../tungsten-satori/prelude/finite/visible_extension.sat)
uses just one of them.

In dimension 47 the [line theorem](../tungsten-satori/prelude/finite/twenty_one_completion.sat)
preserves every given vector. The [table criterion](../tungsten-satori/prelude/graph47/twenty_one_sample.sat)
uses 939 rows, at most 46,640 incidence bits and up to 44 pivot pairs.
Starting from 912 valid rows in class order, any run that takes fitting
rows until exhaustion or 939 rows decides completability. Equivalently,
require 27 distinct fitting blocks and no conflicts among all candidates.
Existence of the starting configuration remains open.

#### Completion by reflection

For real equiangular lines at absolute cosine 1/√(k+2), the
[reflection theorem](../tungsten-satori/prelude/finite/reflection_completion.sat)
allows d < k missing lines from k(k+1)/2 when k ≥ 47 and
**d(d−1) < 11(k+1)**. It preserves the given vectors and identifies
every compatible omitted line up to sign. The sufficient sizes in
dimensions 47, 79, 119 and 167 are 1,105, 3,130, 7,104 and 13,985.

For maps F and G with the same Gram matrix and symmetric cross
pairing, [reflection](../tungsten-satori/prelude/finite/image_reflection.sat)
across the image of (F+εG)/2 sends G to εF. After removing two
common normals, [Cauchy’s inequality](../tungsten-satori/prelude/finite/signed_dimension.sat)
ties the dimension of that image to the overlap of the normal spaces.
The [selection proof](../tungsten-satori/prelude/finite/joint_cost.sat)
bounds a weighted sum of overlap and squared trace. This allows
one measurement to be larger when the other is smaller.

In dimension 47, [1,105 lines suffice for completion](../tungsten-satori/prelude/finite/twenty_three_completion.sat).
The [ordered table](../tungsten-satori/prelude/graph47/twenty_three_sample.sat)
uses 937 rows, at most 46,552 incidence bits and up to 44 pivot pairs.
From 912 valid rows in class order, reaching 937 by taking any fitting
row at each step is equivalent to completability. Existence of such
a starting configuration remains open.

#### Completion with three common normals

For k ≥ 47, let N = k(k+1)/2. A family of N−d real equiangular
lines at absolute cosine 1/√(k+2) [extends to N](../tungsten-satori/prelude/finite/triad_completion.sat)
when d < k and **2d(d−1) ≤ 23(k+1)**. The proof preserves the prefix
and recognizes every compatible missing line up to sign. Sufficient
prefix lengths in dimensions 47, 79, 119 and 167 are 1,104, 3,130,
7,103 and 13,984.

The [separation lemma](../tungsten-satori/prelude/finite/triad_separation.sat)
uses a measurement from one sign to choose a normal axis. If there is
a second independent measurement, three scalar tests on the opposite
sign isolate the third axis. In either case one sign uses just one
axis and its opposite vanishes on that axis. The
[complementary projector identity](../tungsten-satori/prelude/finite/complement_energy.sat)
retains the variance needed to select a pair with two or three
common normals at the inclusive boundary.

In dimension 47 the [1,104-line case](../tungsten-satori/prelude/finite/twenty_four_completion.sat)
attains equality. Its [ordered table](../tungsten-satori/prelude/graph47/twenty_four_sample.sat)
uses 936 rows, at most 46,508 incidence bits and up to 44 pivot pairs.
From 912 valid rows in class order, take any fitting row until
exhaustion or 936 rows. Reaching 936 is equivalent to completability.
Existence of a starting family remains open.

#### Rational local maps

[The denominator lemma](../tungsten-satori/prelude/dyadic/common_denominator.sat)
uses the finite input and target listings to find a common denominator
on the relevant window of the first n sites. Multiplying all n+1
matrices by this denominator and compensating at the last site
preserves the action exactly on that window. The existing last-site
rounding argument then gives an asymptotic comparison. This works
for [weighted face maps](../tungsten-satori/prelude/dyadic/rational_face.sat)
as well as exact equalities. A [rank certificate](../tungsten-satori/prelude/dyadic/rational_rank.sat)
can now specify a sum of r products of such columns equal to any
nonzero common multiple of the target. For positive r this bounds the
tensor by the r-fold unit in the old or new order.

#### A shifted four-site identity

[Shifting the two factors](../tungsten-satori/prelude/dyadic/shifted_identity.sat)
on the last pair by their entry sums lets each row correction factor
as a single scalar tensor. A final product of the four entry sums
supplies the shared correction. At k labels the common multiplier
is 16(k−8), so the construction excludes k = 8. A nonzero multiplier
can be removed by [last-site normalization](../tungsten-satori/prelude/dyadic/projective_maps.sat)
in the asymptotic order. The integral maps themselves give the
scaled identity.

For positive k other than 8, [the valuation bound](../tungsten-satori/prelude/dyadic/shifted_exchange.sat)
charges the two competing matchings and k(k+1)/2 + 1 units. At k = 27
with both competing sums of binary prices at most L = s log 2,
this totals at most 433. Since 433¹⁹ < 27³⁵,
[`db.shifted_sum`](../tungsten-satori/prelude/dyadic/shifted_gap.sat)
bounds the target sum strictly below 35L/19. A full first diagonal
leaves strictly less than 16L/19 for its partner. This holds on the
old spectrum at positive scale without a perimeter assumption.

#### First variations from a W tensor

[The sparse representation](../tungsten-satori/prelude/dyadic/sparse_table.sat)
counts repeated coordinate words with their integer multiplicity.
In the basis with the first bit flipped the four-site W tensor has
words 0000, 1100, 1010, 1001. Removing 1000 from the binary cube
gives a sum of two simple tensors. On the remaining support the first
bit is at most the sum of the other three. Selecting equality gives
[an asymptotic order bound](../tungsten-satori/prelude/dyadic/w_face.sat)
of two for W.

Each pair of row corrections is the first variation of a four-factor
product and can be supplied by one W. For k = 42 the resulting bound is
1029 when each competing matching costs at most L in binary prices.
Since 1029⁷ < 42¹³, a full diagonal leaves strictly less than 6L/7
for its partner. [The theorem](../tungsten-satori/prelude/dyadic/balanced_square.sat)
holds on any four distinct active sites without a tour assumption.

#### Which pairs can all have full price?

For positive scale, [the diameter graph](../tungsten-satori/prelude/dyadic/diameter_graph.sat)
of any point consists of a complete bipartite graph and isolated
vertices, or has no edges. Given a full edge xy, its two vertex
classes are the sites at distance 0 and L from x. This gives a
two-coloring of every subgraph of full edges. Conversely a cut
point realizes all requests crossing a bipartition. Hence a set
of requested pairs can all be full exactly when it is bipartite.
The realizing point may saturate extra pairs. The empty request
uses old-point existence. [The checker](../tungsten-satori/prelude/dyadic/full_walk.sat)
accepts either side of the decision by a finite witness.

#### Chord prices and variable budgets

On the minimum-perimeter face the price of any chord is at most
the length of the shorter of the two boundary arcs. All chords in
a noncrossing set can attain their bounds at once. The proof deletes
a vertex where two successive gaps fit in L, preserving every
requested diagonal, and reinserts it after applying induction.
See [the drawing theorem](../tungsten-satori/prelude/dyadic/chord_drawing.sat).

[The solver](../tungsten-satori/prelude/dyadic/chord_units.sat)
uses units of L = s log 2. For variable rim prices with upper caps
and noncrossing chord floors, feasibility is equivalent to a system
of real difference constraints. The two oriented lengths of each
chord must both dominate its floor. If adding a target chord keeps
the family noncrossing, the maximum is min(1, Dᵢⱼ, 2+Dⱼᵢ) where D
is the closed matrix of bounds on coordinate differences.

A negative diagonal rules out a point even for crossing requests.
For some crossing sets [a finite certificate](../tungsten-satori/prelude/dyadic/chord_certificate.sat)
uses a noncrossing family of outer chords. Tightness on a short
arc makes every subarc tight. In general the difference test alone
is only necessary for crossing requests. All these conclusions
require the minimum total of 2L.

#### Linear comparisons on a cycle

Fix a cyclic ordering of all old sites and a positive scale. On
the face with perimeter 2L, each pair of distinct rim edges
determines a cut. A binary support costs L on this cut if it
meets both sides and zero otherwise. Each cut has a realizing
spectral point. [The decomposition](../tungsten-satori/prelude/dyadic/circular_weights.sat)
expresses all prices at a point of the face using the same
nonnegative weights on cuts, of total mass L for the zero-one
indicators. Consequently every signed linear objective attains
its minimum at a cut. Supports can cross. The result leaves open
which mixtures occur as spectral points.

For a product X of binary support diagonals, count the factors
separated by each cut, with multiplicity. Write R for the product
of the rim edges and F for the full binary diagonal.
[The weak test](../tungsten-satori/prelude/dyadic/circular_order.sat)
says that X F^(2k) is below Y R^k for some natural k precisely
when each count for X is at most the count for Y.
[Strict gain](../tungsten-satori/prelude/dyadic/circular_gain.sat)
requires strict inequality on every cut. Both tests give
explicit sufficient k. On four sites, exchanging 01 and 23 for
02 and 13 [requires one payment](../tungsten-satori/spec/dyadic_circular_order_spec.sat).
The alternating cut obstructs the unpaid exchange.

#### Realizing mixtures of cuts

Given a finite list of proper cuts and nonnegative weights of sum
L = s log 2 with s positive, charge each support the total weight
of the cuts it meets on both sides. `db.cut_mixture` asks for one
old spectral point giving these prices simultaneously on all
nonempty binary supports. No cyclic order is required.

**The [universal criterion](../tungsten-satori/prelude/dyadic/universal_reweighting.sat)
is pairwise compatibility.** For a proper family this says
that every normalized positive weighting works exactly when
no two cuts have all four intersections inhabited. The same
criterion holds for all nonnegative weightings. At a single
weighting one can [ignore rows of weight zero](../tungsten-satori/prelude/dyadic/active_mixture.sat).
A crossing pair provides a bad positive reweighting. It does
not settle the given weighting in general.

The [general construction](../tungsten-satori/prelude/dyadic/compatible_mixture.sat)
works with any number of branches. Orient the sides away from
site zero. Each two oriented sides are nested or disjoint.
A summand with witnessed dyadic decompositions of ranks Dᵢ
across the cuts gets budget exp(Σ (wᵢ/L) log Dᵢ). One point
obeys every such bound, adding budgets for sums. For a binary
diagonal take rank two at cuts it crosses and rank one elsewhere.
[Pair rigidity](../tungsten-satori/prelude/dyadic/compatible_prices.sat)
then forces all support prices to be exact. In the [four-leaf
tree](../tungsten-satori/spec/dyadic_compatible_mixture_spec.sat)
with singleton cuts and 01|23 all of weight L/5, the pairs
01 and 23 cost 2L/5, the other pairs cost 3L/5 and each triple
costs 4L/5.

Several special cases have shorter proofs.

* [Two cuts](../tungsten-satori/prelude/dyadic/two_cut_criterion.sat)
  admit every mixture if one of their four intersections is empty.
  Otherwise they cross and only the two endpoints occur. Even
  [the midpoint](../tungsten-satori/prelude/dyadic/split_separation.sat)
  differs from every old point by more than 2L/29 on some pair.
* If every cut separates the same two sites,
  [all positive weightings](../tungsten-satori/prelude/dyadic/cut_reweighting.sat)
  occur exactly when no two cuts cross. Orient the cuts away
  from the first site. Their sides are nested, so the total
  weight containing a site gives a coordinate in [0,L]. The
  [line construction](../tungsten-satori/prelude/dyadic/line_prices.sat)
  prices each support by its range and permits zero weights.
* [Three classes](../tungsten-satori/prelude/dyadic/ternary_mixture.sat)
  of sites with identical cut memberships within each class
  suffice even without a common separated pair. A triangle
  realizes the prices on representatives. For any surjection
  onto the original sites, [pullback](../tungsten-satori/prelude/dyadic/mixture_pullback.sat)
  realizes the prices of image supports for every positive
  alphabet size.

* [Star mixtures](../tungsten-satori/prelude/dyadic/star_mixture.sat)
  allow any number of classes. Each cut has to isolate one
  class, on either side. Sum the weights of rows isolating
  the same class. A support contained in a single class costs
  zero. Otherwise it pays exactly the sum of the weights of
  all classes it meets. In the [four-site example](../tungsten-satori/spec/dyadic_singleton_mixture_spec.sat)
  each site has weight L/4, each pair costs L/2 and each
  triple costs 3L/4.

The star construction uses a general [upper extension theorem](../tungsten-satori/prelude/spectral_upper_extension.sat).
For a probability distribution p on the sites, a finite form
with at most Dᵢ labels at site i has budget exp(Σ pᵢ log Dᵢ).
Add these budgets over a decomposition and multiply them
on tensor products. [One old point](../tungsten-satori/prelude/dyadic/box_point.sat)
satisfies H(X) ≤ s log r simultaneously for every such budget
r on X. The [finite bound](../tungsten-satori/prelude/dyadic/box_diagonal.sat)
uses binary tests to keep the errors under control.

On four distinct sites write A, B, T for the weights of the three
partitions into pairs, summing over every cut that induces the
same partition on those sites. For **any** ordering of these three
numbers, [the quartet bounds](../tungsten-satori/prelude/dyadic/quartet_weights.sat)
require min(A,B) < 25L/54 and min(A,B) < T + 11L/24.
These are necessary tests. General realizability for fixed
weights on crossing families remains open.

#### Weighted explanations for simultaneous budgets

```text
import dyadic_budget_search

-> caps.row (i : ℕ) : dfb.Row :=
  if i = 0 then dfb.Row.mk 1 1 1 False else
  if i = 1 then dfb.Row.mk 5 0 3 True else
  if i = 2 then dfb.Row.mk 0 5 2 False else dfb.Row.mk 0 5 2 True
-> caps.cost (i : ℕ) : ℕ := if i = 0 then 8 else if i = 1 then 2 else 3

#eval dfb.test 1 caps.row [1,3]
#eval dfb.test 1 caps.row [1,2]
#eval dfb.solve 1 caps.row caps.cost (fun _ => False) [0,1,2,3]
#eval dfb.accept 1 caps.row caps.cost (fun _ => False) [0,1,2,3] [2,1]

+ caps.all (d : ℕ) (s : ℝ) (H : db.Old → ℝ) (p : spectral.Point (db.Odata d s) H)
    (a : 0 < H db.wire) :
    ¬dfb.live d s H (dfb.scale (H db.wire) caps.row) [1,2]
  rw [←dfb.live_iff d s H p _ [1,2] (by decide),dfb.normalize _ a]
  decide
```

The first two results are true and false. At W = 1, the weak
bounds 5x ≤ 3 and 5y ≤ 2 meet at (3/5,2/5). Replacing the latter
by 5y < 2 makes them inconsistent. Those two rows cost 5 together.
The single incompatible bound x+y < 1 costs 8. Search gives
`[[1,2]]`, and replay accepts the reversed order.

* [`dfb.test W row keys`](../tungsten-satori/prelude/dyadic/budget_rows.sat)
  checks a nonnegative width W. A row stores coefficients a,b,
  threshold c and a flag permitting equality in ax+by < c.
  [`dfb.frontier`](../tungsten-satori/prelude/dyadic/budget_system.sat)
  interprets this test on the Pareto segment at W = H(wire).
  Nonnegative a,b give `dfb.live_iff` for the whole fiber.
  For W > 0, `dfb.normalize` reduces thresholds cW to c at width 1.
* [`dfb.solve` and `dfb.accept`](../tungsten-satori/prelude/dyadic/budget_search.sat)
  take distinct allowed keys and a required-key predicate.
  A feasible system returns `[]`. Otherwise search gives one
  cheapest conflict in a singleton, with at most two extra keys.
  [`mpt.helly`](../tungsten-satori/prelude/core_pair_test.sat)
  connects pairwise compatibility with simultaneous feasibility.
  [Tests](../tungsten-satori/spec/dyadic_budget_search_spec.sat)
  include strict inequalities, signed rows, zero width and pins.

#### Disjunctions

[`qp.branches`](../tungsten-satori/prelude/dyadic/listing_union.sat)
splits outer `qp_or` nodes and runs the ordinary enumerator at the
leaves. Here (2,1) occurs twice and (1,1) fails the arity-zero product
bound. With no subdivision the combined search returns `lx_more`.
Solving the alternatives separately gives `fc_exact 2` and `fc_exact 3`.

```text
import dyadic_listing_union


-> branchdemo.x : sc.Expr := sc_arg 0
-> branchdemo.y : sc.Expr := sc_arg 1
-> branchdemo.two : sc.Expr := sc_sum sc_one sc_one
-> branchdemo.point (x y : sc.Expr) : qp.Rule := qp_and (qp_eq branchdemo.x x) (qp_eq branchdemo.y y)
-> branchdemo.f : qp.Rule := qp_or (branchdemo.point branchdemo.two sc_one) (branchdemo.point sc_one branchdemo.two)
-> branchdemo.g : qp.Rule := qp_or (branchdemo.point sc_one sc_one) (branchdemo.point branchdemo.two sc_one)
-> branchdemo.rule : qp.Rule := qp_or branchdemo.f branchdemo.g

#eval qp.enumerate 0 branchdemo.rule 0 0
#eval lx.count (qp.branches 0 branchdemo.rule 0 0)
#eval lx.count (qp.branches 1 branchdemo.rule 0 0)
```

If the two lists are already available, `lx.merge cs ds` keeps the
left certificate on a tie. `qp.merge_ok` proves the result lists
precisely the disjunction. Different search strategies may produce
different brackets for the same pairs.

#### Polynomial systems on rectangles

The same tools work for Boolean combinations of real polynomial sign
conditions. Here x⁴−x² = 0 and y² = 1 give six pairs. The double
root x = 0 lies on a subdivision boundary. It contributes just
(0,−1) and (0,1). Index 3 selects (0,1), and index 6 returns `lx_end`.

```text
import rectangle_listing_union

-> grid.box : tf.Rect := tf.Rect.mk (-1) 1 (-1) 1
-> grid.f : fq.Form := fq_and (fq_eq [[0,0,-1,0,1]]) (fq_eq [[-1],[],[1]])

#eval lx.count (tf.enumerate grid.box grid.f 2 1)
#eval tf.select grid.box grid.f 3 2 1
#eval tf.select grid.box grid.f 6 2 1
```

Use [`tf.accept_list`](../tungsten-satori/prelude/rectangle_listing_check.sat)
to verify a proposed list, [`tf.branches`](../tungsten-satori/prelude/rectangle_listing_union.sat)
to split outer disjunctions and [`tf.filter`](../tungsten-satori/prelude/lex_filter.sat)
to impose another condition on a finished list.

### Strict positivity and mixed quantifiers

The first polynomial is 2(2x²−1)² + (2y−1)². Its unique zero on
the unit square lies at (1/√2,1/2). The diagonal y = x meets every
vertical section and contains no entire section. The four calls print
`True`, `False`, `True`, `False`.

```text
import band_quantifiers
import fiber_powers

-> example.p : list (list ℝ) := [[3,0,-8,0,8],[-4],[4]]
-> example.diag : fq.Form := fq_eq [[0,-1],[1]]
-> example.power : fq.Form := fq_eq [[0,-1],[],[],[],[],[],[],[1]]

#eval bp.test 0 1 example.p
#eval bp.strict 0 1 example.p
#eval qe.cover 0 1 example.diag
#eval qe.column 0 1 example.diag

+ example.roots : qe.cover 0 1 example.power
  exact (qe.cover_power 7 0 1 example.power).mp (by decide)
```

[`fq.sat l h`](../tungsten-satori/prelude/fiber_decision.sat) and
`fq.valid l h` test existential and universal conditions on
[l,h] × [0,1]. Use `fq_eq p` for p = 0 and `fq_pos p` for p > 0.
Combine them with `fq_and`, `fq_or` and `fq.neg`.
[`qe.some f` and `qe.each f`](../tungsten-satori/prelude/fiber_quantifiers.sat)
return a univariate formula in x, quantifying y existentially or
universally. `qe.cover` tests ∀x ∃y and `qe.column` tests ∃x ∀y.
On [rational bands](../tungsten-satori/prelude/band_quantifiers.sat)
use `rb.strict`, `rb.sat`, `rb.all`, `rb.covers` or `rb.full_column`.
All five reject invalid domains.

[`fq.compress n f`](../tungsten-satori/prelude/fiber_powers.sat)
uses t = yⁿ only when n is positive and all atoms allow the same
substitution. Otherwise it returns f. The example above uses it to
show that every x in [0,1] has a seventh root in [0,1].
Projection can expand a formula exponentially. For a simple weak
inequality use `bp.test` directly. For a joint existence question
`fq.sat` avoids building the full univariate Boolean formula.

### Rational bands

`rb.Band.mk l h q p r` represents l ≤ x ≤ h and q(x)/r(x) ≤ y ≤ p(x)/r(x).
Lists are in ascending degree. Row j of the gap contains the coefficients
in x multiplying yʲ. For example, over 1 ≤ x ≤ 2 and 2/x ≤ y ≤ 2,
the polynomial (4x−7)²+(4y−7)²−1 is negative strictly inside the band.
The first search below returns `bi_more`. The next returns
`bi_no 7/4 11/7`.

```text
import rational_band_complete

-> demo.region : rb.Band := rb.Band.mk 1 2 [2] [0,2] [0,1]
-> demo.gap : list (list ℝ) := [[97,-56,16],[-56],[16]]

#eval rb.solve demo.region demo.gap 1
#eval rb.solve demo.region demo.gap 2

+ demo.refutation : ¬rb.valid demo.region demo.gap
  exact rb.no demo.region demo.gap 2 (7/4) (11/7) (by decide)
```

[`rb.solve`](../tungsten-satori/prelude/rational_band_solver.sat)
checks l ≤ h, r > 0 and q ≤ p before it can return a definitive
answer. A failed domain check leaves the result inconclusive.
`rb.yes` proves admissibility and nonnegativity. `rb.gap` proves
admissibility, membership of the returned point and strict negativity.
For every admissible band, [`rb.complete`](../tungsten-satori/prelude/rational_band_complete.sat)
covers degree at most three in y, and `rb.no_iff` gives a finite
refutation of every false comparison at any degree. This includes
singletons and the case q = p. [Tests](../tungsten-satori/spec/rational_band_spec.sat)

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
bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/arithmetic_tensor_geometry_spec.sat
bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/spectral_existence_spec.sat
bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/segment_insertion_spec.sat
bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_presentation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_ranked_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_comparison_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_commutativity_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_transitivity_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_direct_sum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_tensor_product_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_strict_comparison_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_spectral_point_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_full_segment_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_old_batches_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_interval_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_duality_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_certificates_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_search_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_strict_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_decision_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_decomposition_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/coefficient_decision_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_square_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_order_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/slice_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_joint_spectrum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_region_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/quadratic_sections_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_quadratic_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/cubic_sections_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_cubic_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rational_band_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_strip_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/sturm_tarski_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/sign_decision_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_exact_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/sturm_closed_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/algebraic_sample_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_sample_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/section_projection_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_decision_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rational_band_exact_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_exact_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/fiber_query_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_strict_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/fiber_formula_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/band_formula_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_strict_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_formula_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/fiber_quantifiers_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_quantifiers_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/root_sign_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_query_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_refinement_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_certificate_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_zoom_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_rectangle_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_tower_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/algebraic_scan_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_scan_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_scan_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/count_cell_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/sign_cardinality_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_count_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_count_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_rate_count_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_rule_count_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/sign_select_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_wire_select_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/lex_listing_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_listing_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_listing_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_listing_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/tower_order_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/lex_validation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_listing_check_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/lex_union_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_listing_union_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/lex_initial_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/sample_interval_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_ordinal_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/lex_inverse_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_pair_ordinal_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_endpoint_search_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/plane_polynomial_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_dimension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_dimension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/plane_distance_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_branches_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/band_dimension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_branches_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/band_pull_interior_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/rectangle_evidence_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_conflict_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_diagnosis_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/section_projection_plan_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/planned_diagnosis_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/shared_projection_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/shared_diagnosis_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/direction_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/monomial_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_rule_arity_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_polygon_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_monomial_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_polygon_witness_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_monomial_witness_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_refutation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_monomial_refutation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_helly_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_monomial_prune_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_learning_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_monomial_learn_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_learn_compact_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_min_bound_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_monomial_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_min_sharp_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_ties_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_rules_ties_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/core_index_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/core_filter_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/core_reindex_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_pin_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/core_required_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_reopt_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/core_weighted_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_weighted_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/log_reprice_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_fiber_optimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_budget_search_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_fiber_ceiling_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_anchor_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_triangle_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_book_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_bridge_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_linear_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_cut_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_fan_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_hyperfan_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_graph_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_graph_rank_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_graph_sum_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_graph_alphabet_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_full_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_full_margin_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_envelope_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_laser_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_radix_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_block_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_six_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_joint_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_facet_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_cycle_test_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_hamiltonian_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_tour_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/difference_closure_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_chord_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_chord_solver_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/circular_perimeter_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_circular_weights_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_circular_linear_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_circular_order_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_circular_gain_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_matching_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_chord_gap_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_full_walk_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_scalar_exchange_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_chord_exchange_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_w_exchange_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_shifted_exchange_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_rational_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_uniform_score_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_matching_optimizer_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_matching_precision_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/matching_rank_barrier_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/matching_alternating_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/matching_price_floor_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/matching_frame_23_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/dyadic_frame_23_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/matching_frame_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/asymmetric_frame_ratio_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/frame_dimension_range_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/frame_level_separation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/centered_frame_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_frame_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_window_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_bases_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_rational_window_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_parity_window_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_walsh_compression_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_walsh_listing_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_diagonal_rigidity_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_walsh_window_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_dyadic_separation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_dyadic_window_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_dyadic_screen_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_no_six_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_no_five_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_small_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_positive_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_magnitude_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_signed_positive_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_partial_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_dyadic_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_twisted_tests_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_mixed_dimension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_mixed_uniform_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_mixed_exclusion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_minimum_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_euclidean_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_graph_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_graph_intersections_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_local_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_extract_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_reconstruction_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_two_distance_bound_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_partition_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_table_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_unlabelled_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_decoder_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_cross_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_dual_table_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_rank_one_recovery_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_frame_extension_tests_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_one_short_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_missing_block_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_unique_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_ordered_table_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_cross_recovery_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_cross_count_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_sparse_table_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_supported_inverse_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_image_projector_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_centered_bessel_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_crossed_energy_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_prefix_weights_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_quadratic_trace_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_overlap_kernel_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_projector_obstruction_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_seventeen_restore_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_seventeen_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_seventeen_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_seventeen_sample_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_normal_pencil_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_normal_profile_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_variance_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_thin_witness_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_thin_kernel_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_eighteen_obstruction_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_eighteen_action_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_skew_compression_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_signed_extraction_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_eighteen_rank_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_jacobi_extension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_invariant_extraction_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_normal_extension_signs_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_eighteen_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_skew_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_twenty_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_twenty_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_twenty_sample_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_balanced_pair_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_signed_trace_width_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_opposite_separation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_visible_extension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_balanced_width_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_double_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_twenty_one_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_twenty_one_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_twenty_one_sample_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_signed_dimension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_signed_codimension_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_reflection_selection_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_reflection_cases_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_reflection_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_twenty_three_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_twenty_three_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_twenty_three_sample_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_pivot_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_separation_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_pair_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_choice_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_average_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_cases_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_triad_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/finite_twenty_four_completion_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/simple_pairing_twenty_four_spec.sat
SATORI_GC=1 bits/tungsten-satori/bin/satori check --no-cache bits/tungsten-satori/spec/graph47_twenty_four_sample_spec.sat
ruby bits/tungsten-arithmetic-geometry/spec/wire_order_spec.rb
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
