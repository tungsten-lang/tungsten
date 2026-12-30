# General Prelude Libraries

Optional prelude modules for arithmetic, recurrences, sums, intervals, rounding, paths, and combinatorics.

See [Prelude Index](../PRELUDE.md) for directory counts and axiom totals.

* `import geometric`: finite geometric sums over ℤ, ℚ and ℝ, with no
  division or excluded rates. `sum_below.geometric_step r A n` sums
  `(r - 1) * A * r^i` to `A * (r^n - 1)`.
  `sum_below.arithmetic_geometric r n` gives the denominator-cleared identity
  for `Σ (i + 1) r^i`, including `r = 0` and `r = 1`.
  `sum_below.geometric_bound` and `sum_below.geometric_bound_add` bound a
  sum by one or two geometric increments; their pointwise hypotheses only
  cover `i < n`.
  `sum_below.weighted_geometric_bound f w r A B n hw h` sums `w^i * f i`
  from `f i ≤ (w*r - 1)*A*r^i + (w - 1)*B`, yielding
  `A*((w*r)^n - 1) + B*(w^n - 1)`. Only the weight `w` must be
  nonnegative; `r`, `A`, and `B` may be signed. All five rules use
  `.int/.rat/.real` suffixes and permit empty sums.
* `import recurrence`: `recurrence.linear_lower` and `linear_upper` turn
  constant one-step drift into `A + n*d` bounds from an initial bound `A`.
  `geometric_eq` proves `f n = f 0 * r^n` from `f (i+1) = r*f i`, including
  negative rates. `geometric_upper` and `geometric_lower` compare with
  `A*r^n`; they require `0 ≤ r`, but `A` may be signed. These rules have
  `.nat/.int/.rat/.real` variants.
  `recurrence.geometric_forcing` handles
  `f (i+1) ≤ b*f i + c*q^i` with `0 ≤ b ≤ q` and `f 0 ≤ 0`, proving
  `(q-b)*f n ≤ c*(q^n-b^n)`. It has `.int/.rat/.real` variants, permits
  signed `c` and equal rates, and does not divide by `q-b`.
  `recurrence.affine_transform f r c A B balance step n` solves a scaled
  affine recurrence: if `f(i+1) = r*f(i) + c` and `A*c + B = r*B`, then
  `A*f(n) + B = (A*f(0) + B)*r^n`. It has all four numeric variants.
  For ℤ, ℚ and ℝ, `affine_closed` gives `(f(0) + A)*r^n - A` when
  `c = (r - 1)*A`; `affine_zero` uses `f(0) = 0` to give `(r^n - 1)*A`.
  These equalities allow zero, unit and signed rates and introduce no division.
  `recurrence.count` recognizes a natural counter starting at zero and
  increasing by one, using only the kernel. `linear_eq` recognizes constant
  increments and preserves an arbitrary initial value.
  `recurrence.quadratic f a b c base step n` proves `f(n) = a*n*n + b*n + c`
  from `f(0) = c` and `f(i+1) = f(i) + 2*a*i + (a+b)`.
  `recurrence.cubic` similarly recognizes `a*n³ + b*n² + c*n + d` from
  initial value `d` and increments `3*a*i² + (3*a+2*b)*i + (a+b+c)`.
  These three polynomial rules have `.nat/.int/.rat/.real` variants, with
  the index cast to the result type; coefficients may be zero or signed
  where the type permits them.
  With this import, `auto` also recognizes counters and polynomial closed
  forms up to degree three, inferring coefficients from expressions such as
  `n*(n+2)` or `3-(n:ℤ)^3`. It checks the initial value and every recurrence
  step using the existing proved rules. Scaled sums such as `2*s n` work too;
  name auxiliary facts when needed, as in `auto [cr_closed]`.
  See `examples/compact_polynomial_recurrence.sat`.
  `auto` also recognizes shifted geometric formulas such as
  `4*f n+3 = 3*9^n` and, over signed types, `f n = A*r^n+B`.
  It checks the initial value and geometric step without a sign restriction
  on the rate, including zero and one. For natural numbers, put any constant
  offset on the sequence side. See `examples/compact_affine_geometric.sat`.
  Small closed-form identities also use the proved `recurrence.identity`
  induction pattern: `auto` checks the base and one step with the current-index
  equality as its induction hypothesis. This covers index factors such as
  `2*f n = n*2^n`, shifted exponents through `n+3`, and weighted geometric sums.
  The step uses bounded algebra, without another general proof search.
  See `examples/compact_recurrence_identities.sat`.
  Identities may also combine up to four distinct sequence values at the same index;
  their definitions or supplied initial values and step equations must prove
  the base and induction step. See
  [compact_coupled_recurrences.sat](../../examples/compact_coupled_recurrences.sat).
  When recursion changes a second argument, `auto` can keep that parameter
  universal in the induction hypothesis. Initial values and steps must hold
  for every parameter value; point assumptions are insufficient. See
  [compact_recurrence_families.sat](../../examples/compact_recurrence_families.sat).
  `geometric_linear f r c step n` recognizes `f(i+1) = r*f(i) + c*r^i`
  and proves `r*f(n) = (r*f(0) + c*n)*r^n` for all four numeric types.
  `geometric_linear_succ` gives `f(n+1) = (r*f(0) + c*(n+1))*r^n`,
  including at rate zero. For ℤ, ℚ and ℝ, `geometric_forcing_eq` handles
  `f(i+1) = r*f(i) + c*q^i` with arbitrary rates and initial value:
  `(q-r)*f(n) = (q-r)*f(0)*r^n + c*(q^n-r^n)`.
  `geometric_sum f r base step n` recognizes a local cumulative sum with
  `f(0) = 0` and `f(i+1) = f(i) + r^i`, proving `(1-r)*f(n) = 1-r^n`.
  With this import, `auto` recognizes geometric sums and proves the
  `geometric_forcing` bound from the initial value, step, and rate assumptions.
  Existing sequence definitions work directly; see
  `examples/compact_geometric_recurrence.sat`.
  These equalities require no division or sign assumptions; use
  `geometric_linear_succ` for an informative formula when the two rates agree.
  For natural sums, `auto` proves `r*s(n) + 1 = (r+1)^n` from zero initial
  value and increments `(r+1)^i`. The equivalent form
  `(r-1)*s(n) + 1 = r^n` requires `1 ≤ r`; subtraction on ℕ is truncated.
  See `examples/compact_natural_geometric.sat`.
* `import progression`: `sum_below.arithmetic a d n` sums `a + d*i` for
  `i < n`; `arithmetic_squares` sums `(a + d*i)²`. For ℚ and ℝ, the
  results are `n*a + d*n*(n-1)/2` and
  `n*a² + a*d*n*(n-1) + d²*n*(n-1)*(2*n-1)/6`.
  The `.int` variants multiply the sum by 2 or 6 to avoid division;
  `.nat` variants move negative terms to the left to avoid truncated
  subtraction. All permit empty sums, constant progressions and signed
  starts/steps where the type permits them.
  `recurrence.arithmetic_shift` and `square_shift` recognize local recursive
  sums: `s 0 a = 0`, and `s (i+1) a = a + s i (a+d)` or
  `a² + s i (a+d)`. The step must hold for every starting value `a`.
  `sum_below.index` and `index_squares` give the familiar sums of `i`
  and `i*i` directly, with `.rat/.real` variants.
* `import plane_quadratic`: `plane_form.rat/.real h11 h12 h22 x y` is the symmetric form
  h11 x² + 2h12 xy + h22 y². `plane_form.quarter_turn_trace` gives H(a, a) + H(a⊥, a⊥) = |a|² tr H
  for a⊥ = (−a2, a1); `plane_form.strict_trace` and `plane_form.strict_divergence` are the two
  weighted forms of the strictness test H(a, a) + H(b, b), b ⊥ a, |b|² = 1 + |a|² (the second is the
  algebra behind its divergence form). See `spec/plane_quadratic.sat`.
* `import sequence_order`: `sequence.monotone` and `sequence.antitone` lift
  adjacent inequalities to any two ordered natural indices.
  Their `_on` variants need the step inequality only for `a ≤ i < b`.
  All four rules have `.nat/.int/.rat/.real` variants. For example,
  `sequence.antitone.rat f step a b hab` proves `f b ≤ f a`.
  `nat.interval_induct P a b hab base step` propagates a property across
  the same finite interval; the base and every step before `b` are required.
  `sequence.descent_on.nat f n step` bounds a natural-valued rank that loses
  at least one per step: `f n + n ≤ f 0`. `descent_length.nat` gives `n ≤ f 0`;
  both require the decrease only before `n`. With this import, `auto` applies
  interval monotonicity and these finite descent bounds directly from the
  step assumptions; see `examples/compact_sequence_order.sat`.
  `descent.nat` accepts a global
  step rule, `no_cyclic_descent.nat` excludes a nonempty decreasing cycle,
  and `no_infinite_descent.nat` excludes an infinite strictly decreasing rank.
* `import comparison`: `recurrence.compare.nat/.int/.rat/.real` compares
  two sequences from `f 0 ≤ g 0`, an upper recurrence for `f`, and a lower
  recurrence for `g`, both using `a i * value + b i`. Coefficients may vary
  with the index; premises are needed only before the requested endpoint.
  Signed multipliers must be nonnegative, while values and offsets may be
  negative. Zero multipliers and empty prefixes are supported.
* `import spectrum` gives prime ideals, basic opens `spectrum.D`, closed sets
  `spectrum.V`, and the prime correspondence for a surjective ring map.
  Bare `auto` proves `D(fg) = D(f) ∩ D(g)`. Use `import spectrum_int` for
  integer examples such as the cover by D(2) and D(3). [Examples](../../spec/spectrum.sat)
* `import localization` characterizes a localization by invertible denominators,
  fraction representatives, and equality after clearing a denominator. For
  `R[1/d]`, `localization.away_spectrum` identifies its primes with `D(d)`.
  `localization.away_lift` extends a ring map exactly when it sends `d` to a
  unit, and `localization.hom_ext` proves uniqueness. [Examples](../../spec/localization.sat)
* `import affine_gluing` glues sections on two principal opens. Given a
  `localization.two_open_cover i j r s` and agreement `r u = s v` on their
  intersection, `by auto` proves `∃! x, i x = u ∧ j x = v`. The cover comes
  from comaximal elements `f, g` and localizations at `f`, `g`, and `f*g`.
  A power of `f*g` clears the overlap equation, including in rings with zero
  divisors. [Product-ring example](../../spec/affine_gluing.sat)
  · [A stable-coordinate chart over a commutative ring](../../examples/localized_chart.sat)
* `import dual_number` gives dual numbers over a commutative ring. A map
  extending a given scalar map is determined by the image of ε, which can
  be any square-zero element. [Examples](../../spec/dual_number.sat)
* `import derivation` proves the power rule for a derivation along a ring map
  and constructs the ring map `x ↦ f x + ε D x`. [Dual-number examples](../../spec/derivation.sat)
* `import localized_derivation` lets `auto` extend a derivation uniquely from
  a commutative ring to its localization. At a point, differentiate a fraction
  using `d*y = a` and the inverse of the value of `d`. [Fraction examples](../../spec/localized_derivation.sat)
* `import derivation_real` computes monomial derivatives at a real-valued
  point. Given the coordinate-ring identity `t^(m+1) g = 1`, `auto` can
  differentiate the density and compute a weighted divergence. [Coordinate calculation](../../examples/coordinate_bracket.sat)
* `import scale` supplies rational and real division lemmas. Given `0 < e`,
  bare `auto` proves `∃ x, a ≤ x ∧ b ≤ e*x` for arbitrary thresholds.
* `import principal` gives integer congruence modulo any generator `m`.
  `principal.congruent m a b` means `a - b = m * k` for some integer `k`.
  Given congruent inputs, `auto` carries the relation through sums, differences,
  products, negation and natural powers. At `m = 0` it means equality.
  [Examples](../../spec/principal.sat)
* `import linear2`: elimination and uniqueness for two linear equations over
  ℤ, ℚ and ℝ. `linear2.eliminate` gives the two determinant identities without
  division, including singular systems. `linear2.unique` proves equal inputs
  from equal outputs when the determinant is nonzero; `linear2.zero` handles
  two homogeneous equations. Use `.int/.rat/.real` to choose the scalar type.
* `import amortized`: `run.final next xs s` executes requests in order;
  `run.total next cost xs s` adds costs evaluated before each transition.
  Both functions take state-first callbacks, `next state request` and
  `cost state request`. `run.potential` lifts a per-step cost/potential bound
  to a whole run while preserving a state invariant. `run.ratio` uses a
  multiplier times another accumulated cost; `run.ratio_bound` drops a
  nonnegative final potential and `run.ratio_zero` also uses zero initial
  potential. These rules have `.rat/.real/.int` variants and only require
  bounds on allowed requests and valid states. For a step theorem shaped as
  `∀ s, P s → ∀ x, Q x → P (next s x) ∧ cost s x + phi (next s x) - phi s ≤ c * opt s x`,
  `exact run.ratio.rat step_rule xs` proves the whole-run invariant and bound.
  `run.total_scale` factors a constant out of accumulated costs. Costs and
  multipliers may be negative; dropping the final potential requires its
  explicit nonnegativity premise.
* `import sequence`: rules for an existing sequence `s` with recurrence
  `rec : ∀ n, s (n + 1) = f (s n)`. `sequence.shift` and `eq_iterate` connect
  it to `function.iterate`; `sequence.invariant` propagates a step invariant.
  `sequence.stable` shows that a fixed state at index `k` persists for `j ≥ k`.
  `forall_of_stable` extends a property from the prefix through `k` to the
  whole sequence; `not_reachable_of_stable` rules out a target property.
  `repeat_after_equal` gives equal futures after equal states.
  For positive periods, `periodic_repeats` finds equal values beyond any bound,
  `periodic_tail` propagates a property from one full period, and
  `periodic_run_bound` bounds a constant run in a nonconstant sequence.
* `import sum_range`: finite-range sum congruence, strict comparisons and
  recurrence recognition over ℕ, ℤ, ℚ and ℝ. Basic splitting, constant bounds
  and partial-sum monotonicity are already included by `arith` (and `realx`).
  `sum_below.lt_of_le_of_exists_lt` needs weak inequalities throughout the
  range and one strict witness inside it. `sum_below.lt` uses strict
  inequalities throughout a nonempty range. `sum_below.le_const` and
  `sum_below.const_le` allow empty ranges and signed bounds; their strict
  counterparts `lt_const` and `const_lt` require a nonempty range.
  `sum_below.split.real f a b` splits the first `a + b` terms into the first
  `a` and the next `b`; all numeric rules have `.nat/.int/.rat/.real` variants.
  `sum_below.single` and `sum_below.single_out` evaluate sums of
  `f i * (if i = j then 1 else 0)` when `j < n` or `n ≤ j`, respectively.
  `sum_below.single_eq` also permits a separately proved selected value;
  `auto` composes these patterns for nested sums and combines evaluated sums
  with arithmetic, including offsets and local bounds. It also distributes
  small weighted summands, so sums of selected entries need no manual
  distributivity rewrites. All four numeric types are included by `arith`;
  subtraction distribution applies to ℤ, ℚ and ℝ.
  For an equality between weighted sums, bare `auto` collects terms over
  the same range or list and checks the polynomial identity at one index.
  Coefficients may occur on either side. A range of length `n` contributes
  `n*c` for a constant summand `c`. [Examples](../../spec/auto_sum_ring.sat)
  With `import finite.sum`, a hypothesis `∀ i < n, P (f i)` can guide
  induction on `n`. For example, `auto` proves `P (∑ i < n, f i)` given
  `P 0` and `∀ x y, P x → P y → P (x+y)`. It checks the empty sum and
  the successor case separately, using local or registered closure rules.
  [Examples](../../spec/auto_sum_induction.sat) include a shifted summand.
  `auto` recognizes a cumulative sum from its zero base and additive recurrence
  (`sum_below.eq_of_recurrence`). It also telescopes successive differences over
  ℤ, ℚ and ℝ, and combines the result with endpoint bounds. Definitionally
  equivalent user-defined sums also use these rules, including wrappers and
  reordered arguments; see `running_total` in the compact sum examples.
  Constant summands and pointwise constant functions also sum with `auto`:
  `sum_below.eq_const` gives `n*c`, and `sum_below.eq_one` counts `n` terms
  equal to one (with the appropriate cast for ℤ, ℚ or ℝ).
  `sum_below.succ_front` extracts the first term and shifts the remaining
  indices by one; it is included by `arith` and used by `auto`. `sum_below.congr` is generic in the summands' type and is
  available with `import arith`; `auto` applies it without naming the lemma.
  `arith` also provides `sum_below.swap` for exchanging two rectangular
  summation ranges, used by `auto` across all four numeric types.
  `sum_below.exchange` exchanges weighted sums when the weighted entries agree
  throughout the rectangle; `auto` proves this condition from algebra or local
  assumptions. Weights may be signed. `sum_below.scale` and `sum_below.add`
  similarly lift termwise scaling or addition identities. `sum_below.sub` lifts
  subtraction over ℤ, ℚ and ℝ. `auto` checks their local premises, including
  identities established by arithmetic.
  `sum_below.mono f a b hab nonneg` compares two partial sums when only
  the added terms, `a ≤ i < b`, are nonnegative; it has all four numeric
  variants and permits negative terms before `a`.
  `sum_below.eq_of_recurrence f s base step n` recognizes a local cumulative
  sum: from `s 0 = 0` and `s (i + 1) = s i + f i`, it proves
  `s n = sum_below n f`. It works for any summand type and uses only the kernel.
* `import quadratic` (also included by `arith`): square-order comparisons and
  weighted-product bounds over ℕ, ℤ, ℚ and ℝ. `le_of_mul_self_le_mul_self`
  removes squares with a nonnegative right-hand value; the corresponding
  `mul_self_le_mul_self_iff` compares squares of two nonnegative values.
  Both have strict variants. `le_mul_of_le_mul_self` combines two lower
  bounds on weighted squares into a lower bound on the weighted product;
  `mul_le_of_mul_self_le` does the same for upper bounds. Weights must be
  nonnegative. Lower bounds need a nonnegative product; upper bounds allow
  either sign of the product. Natural variants
  need no sign premises. All variants are proved from the existing axioms.
  `quadratic_form.bound.real a b c q` extracts `b² ≤ a*c` from
  `q : ∀ x y, 0 ≤ x²*a - 2*x*y*b + y²*c`; `.rat` and `.int` also work,
  including zero diagonal coefficients.
* For a univariate polynomial of degree up to 16 over ℤ, ℚ or ℝ, `auto` can use
  literal bounds or prove a sign on the whole line. It bisects a finite interval
  when its Bernstein coefficients do not settle the sign, and searches for a
  shift with nonnegative coefficients on each infinite tail. Polynomial hypotheses
  can also restrict the domain. For example, from `1 ≤ x^2`, `auto` proves
  `0 ≤ x^4-1` on both rays. It checks the cut points and proves which hypothesis
  fails on each excluded interval. Each certificate is kernel-checked. On failure, `auto` can show an
  exact counterexample such as `t = 1/2 (0 ≤ -1/8 is false)`. It evaluates the
  goal, local hypotheses and explicit hints at that value. Both searches are
  bounded. For an existential goal such as `∃ t : ℚ, 0 ≤ t ∧ p t < 0`,
  the same search supplies the numeral and checks every conjunct.
  [Sign bounds](../../spec/polynomial_sign.sat) · [Witnesses](../../spec/polynomial_witness.sat)
* `import coefficient_decision` checks nonnegativity on a closed bounded
  real interval for coefficient lists of any degree, constant term first.
  `ic.solve l h n xs` returns `ic_yes`, `ic_no x` with a point of strict
  negativity, or `ic_more` to request more subdivisions. For l ≤ h,
  `ic.solve_eventual` proves that every sufficiently large n settles the
  question, including polynomials with repeated roots. The theorem uses
  exact real comparisons. Rational examples run by evaluation.
  [Polynomial tests](../../spec/coefficient_decision_spec.sat) ·
  [Tensor comparisons](../tungsten-arithmetic-geometry/README.md#automatic-wire-comparison-at-arbitrary-degree)

  ```text
  import coefficient_decision

  + example.quartic (x : ℝ) (lo : 1 ≤ x) (hi : x ≤ 2) :
      4*x^2 ≤ x^4 + 4
    have h := ic.yes_sound 1 2 (by decide) 0 [4,0,-4,0,1] (by decide) x lo hi
    simp only [ic.eval] at h
    nlinarith

  #eval ic.solve 1 2 2 [0,3,-5,2]
  ```

  The evaluation prints `ic_no 5/4`. Apply `ic.no_sound` to the answer
  to obtain the interval bounds and the strict inequality.
* `import quadratic_decision` checks a polynomial on [l,h] × [1,2].
  `bq.verify [[c0,c1],[b0],[a0]] l h n` tests c0+c1·x+b0·y+a0·y².
  Each row may have arbitrary length. `bq.sound` gives nonnegativity
  on success. [`bq.box_iff`](../../prelude/quadratic_decision.sat) covers
  expression differences of degree at most two in y after cancellation.
  [Section tests](../../spec/quadratic_sections_spec.sat)
* `import cubic_decision` gives the exact [binary cubic test](../../prelude/cubic_decision.sat).
  `hc.scalar a b c d` tests whether au³ + bu²v + cuv² + dv³ ≥ 0
  throughout u,v ≥ 0. `hc.scalar_iff` proves the criterion, including
  missing endpoint terms. `hc.eliminate` handles polynomial coefficients
  in a parameter. [Section tests](../../spec/cubic_sections_spec.sat)
* `import rational_band_complete` checks signed bivariate polynomials
  between rational curves. `rb.Band.mk l h q p r` uses q/r for the
  lower curve and p/r for the upper. `rb.solve` checks the domain
  and returns a proof, an exact counterexample or `bi_more`. On a
  valid domain it eventually decides any gap of degree at most three
  in y. [Example](../tungsten-arithmetic-geometry/README.md#rational-bands) ·
  [Tests](../../spec/rational_band_spec.sat)
* `import sturm_enumeration` gives the [Sturm–Tarski identity](../../prelude/sturm_enumeration.sat).
  For l < h and nonzero p, `cq.twice l h p` returns twice the number of
  distinct roots in (l,h). `cq.test` and `cq.strict` decide nonnegativity
  and positivity on [l,h] for l ≤ h, including the zero polynomial.
  [Tests](../../spec/sturm_tarski_spec.sat)
* `import sign_restriction` gives `qf.sat`, `qf.valid` and `qf.open_test`
  for Boolean combinations of polynomial sign conditions in one real
  variable. `qf.restrict l h p f` asks whether f holds at some root of p
  in [l,h]. [Tests](../../spec/sign_decision_spec.sat)
* `import root_order` checks and compares real roots given by a polynomial
  and a closed isolating interval. [`alg.lt_iff`](../../prelude/root_order.sat)
  covers overlapping intervals and repeated factors.
  [Tests](../../spec/sturm_closed_spec.sat)
* `import algebraic_sample` gives `qf.locate l h f n` to enclose one fixed
  satisfying sample for a satisfiable formula. `qf.accept` checks the
  resulting certificate independently of the search.
  [Tests](../../spec/algebraic_sample_spec.sat)
* `import section_query` projects a polynomial sign query at interior
  roots in y to a sum of signs in x, outside finitely many x.
  [Proof](../../prelude/section_query.sat) · [Tests](../../spec/section_projection_spec.sat)
* `import rectangle_decision` gives `bp.test l h p` for nonnegativity on
  [l,h] × [0,1]. `import rational_band_exact` gives `rb.exact w p`
  for the same question between two rational graphs, including the
  domain checks. Both allow arbitrary degree. `import rectangle_powers`
  adds `bp.sparse`, which can compress powers of y before testing.
  [Rectangle tests](../../spec/rectangle_decision_spec.sat) ·
  [Band tests](../../spec/rational_band_exact_spec.sat)
* `import fiber_query` gives a signed root query at **every** parameter
  where the specialized polynomial is nonzero. `fx.roots` also handles
  the identically zero case. `import rectangle_strict` checks strict
  positivity on a closed rectangle.
  [Query tests](../../spec/fiber_query_spec.sat) · [Strict tests](../../spec/rectangle_strict_spec.sat)
* `import fiber_decision` decides simultaneous polynomial sign conditions
  at a common pair of real arguments. `import fiber_quantifiers` leaves
  the first argument free or handles either order of mixed quantification.
  `import band_quantifiers` transfers the tests to rational bands.
  [Formula tests](../../spec/fiber_formula_spec.sat) · [Band tests](../../spec/band_formula_spec.sat) ·
  [Mixed quantifiers](../../spec/fiber_quantifiers_spec.sat)
* `import tower_scan` searches a rectangle for a pair of real
  algebraic roots and checks sign conditions at both coordinates.
  `import tower_zoom` refines either interval of a checked pair.
  [Root signs](../../spec/root_sign_spec.sat) · [Queries](../../spec/tower_query_spec.sat) ·
  [Bisection](../../spec/tower_refinement_spec.sat) · [Verification](../../spec/tower_certificate_spec.sat) ·
  [Refinement](../../spec/tower_zoom_spec.sat) · [Rectangles](../../spec/tower_rectangle_spec.sat) ·
  [Search](../../spec/algebraic_scan_spec.sat) · [Lifting](../../spec/tower_scan_spec.sat)
* `import rectangle_count` counts distinct solutions of polynomial
  sign formulas on a closed rectangle. `qf.count` handles one variable
  and `tf.count` fixes an algebraic first coordinate. `tf.card` counts
  pairs with a depth limit and can return `fc_more`.
  [Finite sets](../../spec/count_cell_spec.sat) · [Intervals](../../spec/sign_cardinality_spec.sat) ·
  [Fibers](../../spec/tower_count_spec.sat) · [Rectangles](../../spec/rectangle_count_spec.sat)
* `import rectangle_dimension` classifies polynomial sign conditions on
  closed rectangles as empty, nonempty finite, a curve or a set with
  interior. `tf.wide_count` counts the first coordinates with infinitely
  many second coordinates. `import band_fiber_projection` extends this
  projection to rational bands with possibly collapsed fibers.
  [Polynomial identities](../../spec/plane_polynomial_spec.sat) ·
  [Rectangle and band tests](../../spec/rectangle_dimension_spec.sat)
* `import rectangle_difference` classifies the set on which two sign
  formulas disagree. `tf.split_dim` checks disjunctions one branch at a
  time. It also handles overlapping branches.
  [Rank laws](../../spec/plane_distance_spec.sat) · [Branch tests](../../spec/rectangle_branches_spec.sat)
* `import band_fast_dimension` extends the dimension classifier to
  admissible rational bands. `rb.room_cert` gives a tower certificate
  for interior even when some columns collapse.
  [Band tests](../../spec/band_dimension_spec.sat) · [Coordinate tests](../../spec/band_pull_interior_spec.sat)
* `import rectangle_pruning` provides replayable certificates for
  nonemptiness, infinitude and interior. `ev.quick` tries supplied
  point hints before exact algebraic search. `ev.check` replays a
  certificate using a proved projection.
  [Rectangle examples](../../spec/rectangle_evidence_spec.sat)
* `import section_projection_plan` adds `nx.project r f` and the proof
  `nx.project_at r f`. It detects powers that reduce the section to
  a quadratic, handles intervals of either sign for ordinary quadratics
  and falls back to general elimination for other sections.
  [Projection tests](../../spec/section_projection_plan_spec.sat)
* `import planned_diagnosis` uses this projection for size tests,
  counterexample search and replay. `nx.agrees_iff` and
  `nx.substitute_iff` relate the new implementation to substitution.
  [Nonlinear diagnostic tests](../../spec/planned_diagnosis_spec.sat)
* `import shared_planner` adds [projection of power bounds](../../prelude/shared_planner.sat)
  that must hold at the same y. [Projection tests](../../spec/shared_projection_spec.sat)
* `import shared_diagnosis` lets you pass `mx.plan` to `mp.rule`,
  `mp.diagnose` and `mp.confirm`. Proving `mp.valid` for another
  projection makes the same proofs available to that implementation.
  [Diagnostic tests](../../spec/shared_diagnosis_spec.sat)
* `import interval_witness` gives a [finite interval sweep](../../prelude/interval_witness.sat)
  with replayable point and interval witnesses. `sweep.stable` is the
  hypothesis that the supplied cuts separate all changes of truth.
  [Sweep tests](../../spec/direction_spec.sat)
* `import monomial_count` adds [`mr.count d f n`](../../prelude/monomial_count.sat).
  When `mr.ready f` holds, `mr.done` proves the counter finishes even
  at depth zero. `dg.meet_count` counts power-graph intersections.
* `import monomial_intersection_count` handles [unequal monomial coefficients](../../prelude/log/monomial.sat).
  [`mlp.count`](../../prelude/log/monomial_count.sat) needs no refinement on
  these rules. [`mlp.realize`](../../prelude/monomial_intersection_count.sat)
  gives the exact pair at a transverse intersection.
  [Monomial tests](../../spec/log_monomial_spec.sat)
* `import plane_helly` gives [finite planar Helly](../../prelude/plane_helly.sat)
  for arbitrary convex predicates. `import log.helly_modes` adds
  [three-row failure certificates](../../prelude/log/helly_modes.sat)
  for feasibility, infinite vertical fibers and area. The
  [sharpness tests](../../spec/log_helly_spec.sat) include the fourth
  mode, which can require four rows.
* `import core_minimum` gives [minimum counterexamples](../../prelude/core_minimum.sat)
  for any list predicate preserved by taking subsets. Supply a
  failure bound and a sound local checker. [Fixed background
  assumptions](../../prelude/core_relative.sat) can be kept at zero cost.
* `import core_blockers` enumerates [all minimum counterexamples](../../prelude/core_families.sat)
  and [tests group deletion](../../prelude/core_blockers.sat).
  [Ordered selections](../../prelude/core_ordered.sat) have one representative
  per set of distinct source keys. `import core_products` counts
  [Cartesian products](../../prelude/core_products.sat) from their factors.
* `import core_rank` supports [direct access to finite products](../../prelude/core_access.sat)
  and [inverse ranking](../../prelude/core_rank.sat). Lookup agrees with
  enumeration, including empty factors. [Product tests](../../spec/core_index_spec.sat)
* `import core_partition` [filters ordered products](../../prelude/core_restrict.sat)
  by coordinate. `import core_subsequence` [translates indices](../../prelude/core_reindex.sat)
  and [proves order preservation](../../prelude/core_subsequence.sat).
  [Filtering tests](../../spec/core_filter_spec.sat) and [index tests](../../spec/core_reindex_spec.sat)
* `import core_constrained` proves [minimum cost under required keys](../../prelude/core_required.sat),
  [search bounds on the remaining keys](../../prelude/core_residual.sat)
  and [independent replay](../../prelude/core_constrained.sat).
  [Tests](../../spec/core_required_spec.sat)
* `import core_weighted` gives [weighted search and replay](../../prelude/core_weighted.sat)
  for hereditary tests with [bounded failures on each subset](../../prelude/core_weight_pool.sat).
  [Costs](../../prelude/core_weight.sat) can be zero. [Tests](../../spec/core_weighted_spec.sat)
* `import affine_strict_ray` decides simultaneous strict affine
  inequalities on a nonnegative ray by testing single rows and pairs.
  `import envelope_budget` uses this criterion to optimize Pz − Qw
  under w ≥ 0, z ≤ L and finitely many Cz ≤ DL + Aw constraints.
  [The price theorem](../../prelude/envelope_minimum.sat) justifies comparing
  rational candidates before evaluating the final integer powers.
* `import isolated_slice` proves a finite selection theorem. Given a
  degree bound, isolate many words at a common integer score.
  `import ternary_weighted_matching` specializes it to words with
  prescribed letter counts. `import dyadic.three_face` turns these
  families into simultaneous three-wire comparisons.
* `import six_uniform_prices` checks a dual certificate using
  three separately weighted projections for every alphabet size.
  `import six_mixed_table` handles varying alphabet sizes and
  arbitrary tag histograms with fixed projection multiplicities.
* `import symmetric_flattening` bounds the rank of a linear combination
  of the identity and the swap by restricting to upper triangular indices.
  `import matching_rank_barrier` shows that a cost of at most k^(46/25)
  forces opposite coefficients in the two-block formula with r extra
  terms charged at 2k + r. [The tests](../../spec/matching_rank_barrier_spec.sat)
  include a two-label alternating factorization.
* `import matching_all_signs` rules out 46/25 for an exact formula
  with two matching blocks and simple extra terms, charged at 2k + r.
  The [alternating tests](../../spec/matching_alternating_rank_spec.sat)
  include explicit identities on two and three labels.
* `import matching_price_floor` bounds the score below by log(403)/log(26).
  A strict improvement on the shifted formula requires 23 to 32 labels,
  equal coefficients and exactly k(k+1)/2 simple terms. See the
  [price tests](../../spec/matching_price_floor_spec.sat).
* `import symmetric_quadratic_recovery` recovers a quadratic form from
  its constant values on a frame. `sqf.trace` and `sqf.ratio` determine
  the diagonal for symmetric pairings. With a rational ratio of pairing
  magnitudes, `sqf.obstruction` excludes every dimension k for which
  k+2 lies strictly between consecutive squares. See [the optimality
  tests](../../spec/matching_frame_minimum_spec.sat).
* `import asymmetric_frame_ratio` removes the symmetry assumption.
  `sqf.signs` corrects diagonal signs using a basis of mixed products.
  The proof uses [square system solving](../../prelude/finite/square_solve.sat)
  and [positivity of entrywise Gram products](../../prelude/finite/schur_energy.sat).
  See the [asymmetric example](../../spec/asymmetric_frame_ratio_spec.sat).
* `import frame_dimension_range` proves that a full frame with larger
  diagonal squares and positive off-diagonal squares exists for
  2 ≤ k < 47 exactly at 2, 3, 7 and 23. `sqf.odd_square` uses a
  [parity rank argument](../../prelude/finite/parity_rank.sat) above dimension
  three. [Exact examples](../../spec/frame_dimension_range_spec.sat) include
  a quadratic irrational construction in dimension three.
* `import frame_binary_levels` covers both orders of the squared levels.
  `sqf.separated` uses a rank bound on mixed products to force the
  diagonal squares to be larger in dimension at least three. See
  [the sharp two-dimensional exception](../../spec/frame_level_separation_spec.sat).
* `import centered_frame_range` inverts the centered four-index identity.
  `sqf.range` gives the complete parameter range at the triangular term
  count below dimension 47. `sqf.centered_minimum` minimizes the
  uniform score over all term counts and nonzero multipliers. See the
  [signed examples and cost tests](../../spec/centered_frame_minimum_spec.sat).
  `import centered_frame_decision` provides `sqf.accept`, `sqf.reject`
  and `sqf.reduce` for checking rational parameter queries. The last
  gives an equivalence to frame existence at a candidate dimension.
* `import normal_edge_completion` [completes d missing lines in dimension k ≥ 32 when d < k and (d−4)(d−1) < 4(k+2)](../../prelude/normal_edge_completion.sat).
  [Edge factorization](../../prelude/normal_edge_factor.sat) [Sign extraction](../../prelude/normal_edge_signs.sat)
  [Length](../../prelude/normal_edge_length.sat) [Insertion](../../prelude/normal_edge_insert.sat) [Tests](../../spec/normal_edge_completion_spec.sat)
* `import difference_table` decides systems of real difference
  constraints by Floyd-Warshall. `import difference_pinning` realizes
  any allowable difference by taking the pointwise minimum of two
  translated rows. See [the tests](../../spec/difference_closure_spec.sat).
* `import binary_fibers` gives the counting lemma `bf.count`. Under a
  b-bit observation of binary strings, at most b coordinates cannot be
  the first disagreement of some two strings with equal observation.
  [Modular slice bounds](../../prelude/modular_slice_bound.sat) use that lemma
  with opposite inspection orders to handle the dyadic error model.
  [Spectrum tests](../../spec/dyadic_joint_spectrum_spec.sat)
* `import quadratic_roots` checks real roots by completing the square. From
  `a ≠ 0` and `4*a*c ≤ b^2`, bare `auto` proves `∃ x, a*x^2+b*x+c = 0`.
  For a factored discriminant, prove `completed_square f k a b D` once:
  `k*f x = (a*x+b)^2-D` for every `x`. With nonzero scale and slope,
  `auto` distinguishes no real root, a unique root, and two distinct roots
  exhausting all solutions. [Examples](../../spec/quadratic_roots.sat)
* `import quadratic_form` gives the principal-minor tests for a symmetric
  two-by-two matrix over ℤ, ℚ or ℝ. Bare `auto` proves nonnegative energy
  from nonnegative diagonal entries and determinant. A positive diagonal
  entry suffices with a nonnegative determinant. A positive determinant and
  a positive diagonal entry give strict positivity at every nonzero vector.
  For example, from `k < a` and `b² ≤ (a-k)*(c-k)` it proves
  `k*(x²+y²) ≤ a*x² + 2*b*x*y + c*y²`. In the other direction it recovers
  the determinant bound from a form of either sign. [Examples](../../spec/quadratic_form.sat)
* `import list_sum`: comparison, nonnegativity, member bounds and scalar
  multiplication for list-indexed sums over ℕ, ℤ, ℚ and ℝ; addition and
  concatenation identities, plus subtraction and negation over ℤ, ℚ and ℝ.
  For `f x ≤ sum_list xs f`, bare `auto` proves nonnegativity and the
  member bound together by induction. Supply `x ∈ xs` and, for signed
  summands, `∀ y ∈ xs, 0 ≤ f y`.
  `list_sum.congr` uses equality on list members, and `list_sum.map` composes
  the summand with a map. `list_sum.closed`
  lifts any property preserved by zero and addition to a sum. `sum_multiple.nat`
  replaces the induction showing that a list sum of multiples is a multiple;
  `sum_list_multiple.nat/.int` handles indexed summands, including zero or
  negative integer multipliers. `sum_list_dvd.nat` and `sum_dvd.nat` use `∣` notation.
  `sum_list_weighted_le`, `sum_list_weighted_lower` and `sum_list_weighted_upper`
  compare weighted sums or lift a pointwise bound. `sum_list_double_lower` and
  `sum_list_double_upper` lift bounds through two independently indexed sums.
  Each has `.nat/.int/.rat/.real` variants; signed weights need only be nonnegative
  on list members, and the bound may be negative. For example, given nonnegative
  weights and `∀ x ∈ xs, ∀ y ∈ ys, m ≤ f x y`, a double-sum lower bound is
  `by apply sum_list_double_lower.real xs ys w v f m <;> auto`.
* `import sum_support`: vanishing and positivity of bounded and list-indexed sums.
  `sum_below.zero` sums constant zero without an arithmetic oracle.
  It and `sum_below.eq_zero`, which sums pointwise zeros, are included by
  `arith` and used by plain `auto`. `sum_below.eq_zero_iff` says a
  nonnegative sum vanishes exactly when all its terms vanish. `sum_below.pos_iff`
  characterizes positivity by one positive term, and `sum_below.pos` handles a
  nonempty range of strictly positive terms. `list_sum.eq_zero`,
  `list_sum.eq_zero_iff` and `list_sum.pos_iff` use list membership, including
  empty lists and repeated elements. Each has `.nat/.int/.rat/.real` variants;
  the signed `_iff` rules require nonnegativity only within the index set.
  For example, `(sum_below.eq_zero_iff.rat f n nonneg).mp total_zero` replaces
  the induction showing that every summand is zero.
* `import sum_squares`: nonnegativity and zero detection for finite sums of
  squares, with `.nat/.int/.rat/.real` variants. `list_sum.squares_eq_zero_iff`
  says `Σ f(x)² = 0` exactly when every member's value is zero.
  `list_sum.weighted_squares_eq_zero_iff` gives the same result for strictly
  positive weights: `(list_sum.weighted_squares_eq_zero_iff.rat xs w f positive).mp total_zero`.
  `list_sum.squares_nonneg` and `list_sum.weighted_squares_nonneg` prove the
  corresponding lower bounds; the latter only needs nonnegative weights
  (automatic for naturals). Empty lists and repeated members are supported.
* `import walsh_character` proves orthogonality for any family of distinct
  binary words using the digits `(v / 2^i) % 2`. `import symplectic_character`
  specializes this to the alternating pairing on two s-bit blocks. For
  `L+1 = 4^s`, bare `auto` proves the squared operator-norm bound on the
  nonzero vectors and counts the `(L−1)/2` nonzero vectors orthogonal to a
  given nonzero row. [Sign matrix and row count](../../examples/symplectic_sign.sat)
* `import euclidean`: real norm bounds for lists and bounded sums.
  `sum_below.weighted_cauchy_sqrt.real n w f g nonneg` proves
  `|Σ w*f*g| ≤ √(Σ w*f²)*√(Σ w*g²)`; `weighted_minkowski.real` proves
  `√(Σ w*(f+g)²) ≤ √(Σ w*f²)+√(Σ w*g²)`. Weights only need to be
  nonnegative on the summed domain. The corresponding `list_sum` rules use
  list membership. Omit `w nonneg` with `cauchy_sqrt.real` or `minkowski.real`
  for unweighted sums. `norm2.add_le a b c d` gives the two-coordinate
  triangle inequality; `norm2.sub_le` gives its reverse-triangle bound.
  `abs_le_sqrt_mul x a b ha hb h` (also in `realx`) converts `x² ≤ a*b`
  to `|x| ≤ √a*√b` when `a` and `b` are nonnegative.
* `import square_gap`: `square_gap.le_abs.real a b ha hb` proves
  `(a-b)*(a-b) ≤ |a*a-b*b|` for nonnegative `a` and `b`; `.rat` and `.int`
  have the same arguments.
* `import geometric_mean`: weighted geometric-mean bounds.
  `sum_below.weighted_sqrt_mul_le.real n w f g hw hf hg` proves
  `Σ w*√(f*g) ≤ √((Σ w*f)*(Σ w*g))`. The three hypotheses require
  `w`, `f` and `g` to be nonnegative only for `i < n`.
  `list_sum.weighted_sqrt_mul_le.real xs w f g hw hf hg` uses list
  membership; empty domains, repeated members and zero weights work too.
  Omit `w hw` with `sqrt_mul_le.real` for unweighted sums.
  `sqrt_mul.weighted_add_le x1 y1 x2 y2 a b h1 h2 h3 h4 ha hb`
  gives `a*√(x1*y1)+b*√(x2*y2) ≤ √((a*x1+b*x2)*(a*y1+b*y2))`.
  `sqrt_mul.add_le x1 y1 x2 y2 h1 h2 h3 h4` sets both weights to one.
* `import convex`: concavity, convexity and finite Jensen on a closed interval,
  over ℚ and ℝ. `concave_interval.real lo hi f` states the two-point
  weighted-mean inequality without division. Its `convex_interval` counterpart
  reverses the inequality. `sum_below.concave_jensen.real lo hi f hf n p m domain mean`
  proves `Σ f(p j) ≤ n*f(m)` from `n*m = Σ p j`; `convex_jensen` reverses
  the bound. Empty sums work too. `concave_jensen_succ` uses `n+1` sites
  and the mean coefficient `(n : ℝ)+1` directly.
  `concave_interval.sub_convex` closes concavity under subtracting a convex
  function; `concave_interval.mono_below_max` compares values below an
  interval maximizer. Replace `.real` with `.rat` for rational functions.
  `convex_interval.affine.real lo hi a b` and `concave_interval.affine.real`
  handle affine functions of either slope; `convex_interval.square.real lo hi`
  handles `x²`. These instances also have rational variants.
* `import binomial` provides the rising factorial `asc_factorial a k` and
  binomial shift identities. Bare `auto` proves `choose n k * (n+1) =
  (k+1) * choose (n+1) (k+1)`, including outside the row. For a fixed
  offset, `simpa [asc_factorial] using choose.shift_symm a b 3` gives
  the symmetry with the three factors written out. `import factorial`
  suffices for Pascal's rule, factorials and binomial symmetry. [Examples](../../spec/binomial.sat)
* `import interpolation` works with a convex relation on two rational
  parameters, such as the order and reciprocal exponent of a PDE estimate.
  Given endpoint estimates for every order strictly above two thresholds,
  `auto [interpolation.above left right convex]` proves estimates above the
  line joining them. Use `interpolation.on_or_above` when both endpoints
  include their thresholds. A local `have region := interpolation.above left right convex`
  lets subsequent goals use bare `auto`. [Examples](../../spec/interpolation.sat)
* `import positive_functional` derives monotonicity and signed real linearity
  for positive, additive functionals on functions bounded on a given set.
  If the functional sends one to one, `auto` can evaluate any function constant
  on that set. Finite weighted sums of point evaluations give concrete examples.
  [Examples](../../spec/positive_functional.sat)
* `import fatou` transfers a uniform upper bound on nonnegative integrals to a
  pointwise limit. With finite measurable terms, pointwise convergence and a
  uniform bound in scope, `by auto` proves the limit bound. If the limit is
  `a*g` with positive mass and the uniform bound is `C` times that mass,
  `auto` proves `a ≤ C`. The lower-integral version also accepts a pointwise
  lower limit and bounds attained arbitrarily far out in the sequence. Supply
  continuity from below for finite-volume sets and measurability of countable
  tail intersections. [Examples](../../spec/fatou.sat)
* `import sobolev` defines finite Fourier energy at real order `s` using
  the weight `(1+|ξ|²)^s`, a complex frequency profile, and the supplied finite
  volumes of measurable sets. From finite energy at `t` and `s ≤ t`, bare
  `auto` proves finite energy at `s` with the same bound. `import lower_integral`
  also gives pointwise comparison and evaluation at a unit point mass.
  [Examples](../../spec/sobolev.sat)
* `import threshold` handles upward-closed predicates over ℚ and ℝ.
  If witnesses lie below `a+e` for every positive `e`, bare `auto`
  proves `P s` for `a < s`. An attained endpoint also gives the closed
  range, including a cutoff expressed as `a ≤ c*s` with `0 < c`.
  [Examples](../../spec/threshold.sat)
* `import convex_real`: the exponential instance `convex_interval.exp.real lo hi`
  and the unrestricted finite bound `sum_below.exp_jensen.real n p m mean`,
  which proves `n*exp m ≤ Σ exp(p i)` from `n*m = Σ p i`, including `n = 0`.
* `import indicator`: numeric indicators of propositions over ℕ, ℤ, ℚ and ℝ,
  with proved bounds, monotonicity, complement, intersection and union laws. For
  example, `indicator.and.real p q` proves that the indicator of `p ∧ q` is the
  product of their indicators; `indicator.or_le.nat p q` gives the union bound.
* `import list_product`: product congruence, mapping and multiplicative
  invariants, plus nonnegativity, comparison, concatenation and pointwise
  multiplication over ℕ, ℤ, ℚ and ℝ. `one_add_sum_list_le_prod_list` proves
  `1 + Σ f(x) ≤ Π (1 + f(x))` from nonnegative summands; its `.nat` variant
  needs no sign premise. Signed product comparison needs nonnegative lower
  factors, and `prod_list_one_le` needs factors at least one. Empty products
  are one, and repeated members contribute repeatedly.
* `import limits` adds proofs for real sequence limits. Bare `auto` proves
  constant limits and translates a known limit from `a n → A` to `a n - c → A - c`.
  With `tends_to.of_tail_map`, it can also transfer a limit to `a (2*n+1)`
  or to a sequence `b` satisfying `∀ n, k ≤ n → b n = a (f n)` when it can
  prove `n ≤ f n` on that tail. Either orientation of the equality works.
  Use `tends_to.of_error_le` when the new absolute error is bounded by a known
  one, or `tends_to.of_eventual_error_le` when the bound begins at index `k`.
  [Examples](../../spec/limits.sat) include a sequence with an arbitrary first term.
* `import supremum` gives bounds and strict approximations for real suprema.
  From `is_sup (set.range f) s`, bare `auto` proves `f i ≤ s`, proves
  `s ≤ b` given a pointwise upper bound, and finds a value above any `b < s`.
  [Examples](../../spec/supremum.sat) also cover arbitrary real sets.
* `import interval_slope` bounds the change of a real function on `[a,b]`.
  Given a derivative bounded above by `M` throughout the interval,
  `interval.increment_le_of_deriv_le` proves `f b - f a ≤ M*(b-a)`.
  Derivatives at the endpoints are taken within the interval. For a curve with
  corners, `interval.increment_le_of_partition` combines the increment bounds
  on its pieces. Bare `auto` proves the affine and square derivative rules.
  [Examples](../../spec/interval_slope.sat)
* `import derivative` gives the sum, product, square and constant-multiple
  rules for `has_deriv_within`, plus finite sums. The rules work on arbitrary
  subsets of the real line, including interval endpoints.
* `import interval_integral` defines the oriented value `darboux.integral a b f`.
  `darboux.integral.by_parts` integrates a product derivative with both boundary terms.
  A proof of `darboux.agrees op` transfers certified values on ordered intervals
  to another integral operator.
* `import gronwall` bounds growth on a closed interval. Given `E′ ≤ c E` and
  `a ≤ b`, `by auto` proves `E b ≤ exp (c*(b-a))*E a`. For ordered initial
  values, two profiles stay ordered if their derivative gap is bounded by
  `c*(f-g)` wherever `g < f`. [Proofs](../../spec/gronwall.sat) · [Gepner barrier](../../examples/gepner_barrier.sat)
* `import weak_derivative` gives a Darboux formulation of integration by parts.
  `interval.weak_deriv u v a b l r` says that for every C¹ test function
  `p` with derivative `q`, ∫(vp + uq) = r·p(b) − l·p(a). The library
  derives it for C¹ fields, joins intervals with matching traces, and
  proves it for |x| with any assigned slope at the corner. [Examples](../../spec/weak_derivative.sat)
* `import heat_interval` proves the spatial identity ∫ u u″ + ∫ (u′)² = [u u′].
  For a classical solution of uₜ = uₓₓ it gives the time derivative of ∫ u²,
  including both boundary fluxes. With insulated ends, `auto` proves energy
  decay between the two times. For two solutions with matching endpoint fluxes,
  the squared distance contracts. With equal initial temperatures on a
  nondegenerate interval, `by auto` proves pointwise equality at any later time
  in the rectangle. [Examples](../../spec/heat_interval.sat)
* `import heat_source` covers the forced equation uₜ = uₓₓ + f. On a time
  interval `Icc c d` and spatial interval `Icc a b`, bare `auto` bounds
  the squared distance of two solutions from their initial distance and a
  uniform bound on the squared L² distance of their sources. The two
  solutions must have matching fluxes at each endpoint. For one insulated
  solution, `auto` proves that energy is nonincreasing when source work
  is at most the gradient energy. It can also check this pointwise, as for the damped heat
  equation uₜ = uₓₓ − u. Total heat changes by the time integral of net
  boundary flux plus source input. When the two endpoint fluxes agree, the
  source alone accounts for the change.
  [Examples](../../spec/heat_source.sat)
* `import interval_balance` turns a local law ρₜ = jₓ into a change in the
  spatial integral of ρ by integrating j(right) − j(left) over time.
  `import wave_interval` applies it to the classical one-dimensional wave.
  Given a solution and matching endpoint fluxes, `by auto` proves energy
  conservation. For the travelling wave v = q = t + x at unit speed, the
  same law gives an energy increase of 2 on the unit square.
  [Examples](../../spec/wave_interval.sat)
* `import quadrature` lets `auto` compute normalized polynomial means on
  [−1,1]. For example, `quadrature.mean (fun x => (x+k)^2) = k^2+1/3`
  takes `by auto`. With `import interval_integral`, the same method checks
  oriented integrals between symbolic endpoints. It assembles a proof from
  the constant and power integrals and checks the integrand identity by
  ring normalization. Expanded expressions have a search limit of degree 16.
  For a polynomial written as `∑ i < n, c i*x^i`, `darboux.polynomial`
  also handles symbolic `n` by induction.
  For functions specified by their quartic interpolant, `quadrature.boole`
  takes a proof that interpolation holds throughout the interval.
  [Examples](../../spec/quadrature.sat)
* `import heat_path` proves the energy balance for continuous-time heat flow
  on a finite spatial path. Given the node equations with insulated ends,
  `auto` proves that the sum of squared temperatures is nonincreasing.
  [Examples](../../spec/heat_path.sat)
* `import continuity` lets bare `auto` prove pointwise continuity of real
  expressions built with sums, products, powers, absolute values, min and max.
  `import polyline_continuity` extends this to finite polylines and to curves
  whose ordered knots cover every real time. [Examples](../../spec/continuity.sat)
* `import closure` extends inequalities between continuous real functions to
  points in the closure of a set. Bare `auto` passes a bound on an open
  interval to either endpoint when the interval is nonempty. For example,
  from `∀ e, 0 < e → 0 ≤ a+(z^2+e)*m` it proves `0 ≤ a+z^2*m` for any
  real slope `m`. A missing continuity hypothesis is reported at the
  endpoint. [Examples](../../spec/closure.sat)
* `import choice` names a classical witness as `choice P`. Given
  `∃ x, P x`, bare `auto` proves `P (choice P)` using the kernel's
  Hilbert choice rule. `choice.function` collects a witness for each input
  into a single function. [Examples](../../spec/choice.sat)
* `import limit_order` adds constant scaling, order and the squeeze theorem.
  From `monotone_seq a`, `∀ i, a i ≤ b i` and `tends_to b B`, bare
  `auto` derives a uniform bound at shifted indices and proves `converges a`.
  Bare `auto` scales a known limit by any real constant and proves monotonicity
  of partial sums of nonnegative terms. Use `tends_to.le` to pass an inequality
  to the limit and `tends_to.squeeze` when the two bounding sequences have the
  same limit. Bare `auto` can use a bound that holds for all `n ≥ k`
  through `tends_to.le_of_eventual_le` and `tends_to.squeeze_eventually`.
  An everywhere bound supplies cutoff zero. From `monotone_seq a` and
  `tends_to a L`, it specializes monotonicity at `i` to prove `a i ≤ L`.
  [Examples](../../spec/limit_order.sat) include weighted bounds and partial sums.
* `import limit_support` adds rules for reversing a finite sum, dropping
  a zero tail, shifting a convergent sequence and transferring a limit
  across eventual equality. Given `off : ∀ i, m ≤ i → f i = 0`, `auto`
  proves `tends_to (partial_sum f) (∑ j < m, f j)`.
  [Examples](../../spec/limit_support.sat) include a shifted partial sum.
* `import series` adds the comparison test for real series. From
  `0 ≤ a i` and `a i ≤ b i` for every index, and `summable b`, bare `auto`
  proves `summable a`. An upper bound on every partial sum also suffices for
  a series with nonnegative terms. [Examples](../../spec/series.sat)
* `import formal_series` defines real Cauchy products. For example,
  `+ swap (a b : ℕ → ℝ) (n : ℕ) : fps.mul a b n = fps.mul b a n := by auto`.
  Search checks the reflected index within the sum and can use local
  vanishing ranges to isolate the leading term. `import packing_series`
  computes the initial cancellations of the two Eisenstein numerators.
* `import sphere_packing` adds the periodic density argument under explicit
  Poisson and approximation hypotheses. `import sphere_packing_exp` adds
  exponential bounds and conditional reductions in dimensions 8 and 24.
  [Proof coverage and exact certificate replay](../../SPHERE_PACKING.md)
* `import graph`: graphs as adjacency predicates on `0..n-1`; `simple
  edge_list_adj proper_coloring colorable color_assignment clique independent
  degree regular consecutive distinct_list hamiltonian_cycle`.
  `color_assignment` is the sat-friendly colouring form, e.g.
  `+ k4 (x : ℕ → ℕ → Prop) : ¬ color_assignment 4 3 k4 x := by intro h; sat`.
* `import laplacian` gives the unnormalized graph Laplacian. `laplacian ns u v`
  sums `u v - u w` over neighbors `w` in `ns`. For rational or real values,
  `auto` proves nonnegativity at a local maximum. If the Laplacian there is
  zero, `auto` also proves that any neighbor has the same value. If a harmonic
  function attains a global maximum at a vertex, it takes that value at every
  vertex reachable from it. Use `auto [laplacian.strong_max.real]` (or `.rat`).
  A finite walk supplies reachability via `reachable.of_walk`.
  See the [three-vertex path and harmonic maximum examples](../../spec/laplacian.sat).
* Recursive numeric list identities also work with `auto`: Satori checks the
  empty list and one cons step. Definitions may combine several list totals;
  supply auxiliary identities with `auto [lemma]` when needed. This pattern
  is available in the default prelude.
  See [compact_list_identities.sat](../../examples/compact_list_identities.sat).
  Small list bounds also use `auto`, including memberwise assumptions,
  recursive nonnegativity conditions, and conditional summands. Both the
  empty case and the step must follow from the supplied assumptions.
  See [compact_list_bounds.sat](../../examples/compact_list_bounds.sat).
  `simp` splits `∀ y ∈ x :: xs, P y` into the head fact and tail condition.
* Traversal invariants also use `auto`, including several properties preserved
  together. For `list.foldl` and `list.foldr`, the step may depend on membership
  in the traversed list. Satori also checks recursive traversals with a changing
  final state argument, generalizing that state in the induction hypothesis.
  Use `auto [step_inv]` to supply a previously proved preservation rule; the
  initial state must still satisfy the invariant. These patterns are included
  in the default prelude.
  See [compact_fold_invariants.sat](../../examples/compact_fold_invariants.sat).
  Relations between traversals and formulas also use `auto`, including several
  coordinate equalities together and a state that changes on recursive calls.
  Use `auto [step_act]` when the relation needs a local calculation. Equality
  directions may differ between coordinates, and guards on step facts remain
  proof obligations.
  See [compact_list_relations.sat](../../examples/compact_list_relations.sat).
* `auto` also checks small enumerations, combining constructor cases with
  algebra and local bounds. It can handle two variables with up to four cases
  each, including conditions that exclude some cases. Every remaining case
  must still be proved.
  See [compact_finite_cases.sat](../../examples/compact_finite_cases.sat).
  These cases also work inside list identities, including numeric observations
  of structured recursive results. Supply an algebraic rule when needed, as in
  `auto [det_mul]` for a determinant of a matrix product.
  See [compact_enum_lists.sat](../../examples/compact_enum_lists.sat).
* Small arithmetic goals can use local definitions directly. `auto` also opens
  definitions in hypotheses and supplied facts, so a bound on a named quantity
  need not start with an `unfold` or `simp` step. Conditions on supplied rules
  still have to follow from the assumptions.
  See [compact_defined_arithmetic.sat](../../examples/compact_defined_arithmetic.sat).
* `import arith`: the elementary library (proved lemmas with no added axioms), stated per type with suffixes
  `.nat .int .rat .real`: abs (`abs_mul`, `abs_add`, `abs_sub_le`, `abs_le`, …), min/max, products and order (`mul_le_mul`,
  `sub_nonneg`, …), powers (`pow_add`, `pow_le_pow_left`, `one_le_pow`, `lt_two_pow`, …), ℕ/ℤ division and remainder
  (`div_mod_unique`, `add_mul_mod`, `mod_two_cases`, …), min/max distance identities and non-expansive clamps, field division (`div_le_iff`, `mul_div_cancel`, …), weighted variance gaps over ℚ and ℝ, casts ℕ→ℤ→ℚ→ℝ
  (`cast_add`, `cast_le`, `int_cast_pow`, …), `fact` and `choose` (Pascal, `choose_two`, `choose_mul_fact`, `choose_symm`),
  sums (`sum_le`, `sum_telescope`, `geom_sum_mul`, `sum_congr`, `sum_below.split`,
  `sum_below.const_le`, `sum_below.le_const`, `sum_below.mono`, …), the binomial theorem (`add_pow.nat`), products
  (`prod_eq_zero_iff`), Euclid's lemma (`prime_dvd_mul`, `prime_dvd_of_dvd_pow` on ℕ and ℤ), `Int.toNat` facts
  (`nat_of_int_le`) and integer sign/parity cases with natural witnesses, Bernoulli's inequality. It costs about 1 s per theorem process to load.
  `div_le_div_iff.real a b c d hc hd` turns `a/c ≤ b/d` into
  `a*d ≤ b*c` for positive denominators `c,d`, with arbitrary signed numerators.
  `div_lt_div_iff` handles strict comparisons; both also have `.rat` variants.
* `import digits` gives `radix.digit base n i`, `binary.bit n i`,
  `binary.test n i` and `binary.popcount width n`. Indices start at the
  least significant digit. Import `binary_digits` for reconstruction.
* `import list_access` gives `list.getD fallback xs i` and `list.tail xs`.
  For example, `list.getD (-1 : ℤ) [4, 6] 2 = -1` holds by reduction.
* `import small_determinants` gives row-major coordinate formulas for
  determinants of order two, three and four over ℤ, ℚ and ℝ.
  `pfaffian4.square` identifies a skew-symmetric determinant of order
  four over ℚ with the square of its Pfaffian.
* `import integer_partitions` gives `partition.sum`, `partition.all`
  and `partition.any` over the partitions of a natural number.
  `import symmetric_characters` also gives `symchar.character lam rho`
  for a representation shape and a cycle type of the same size.
* `import sequence_order` includes `sequence.crossing.real`. If a real
  sequence starts below a level and finishes above it (allowing equality),
  some adjacent pair brackets the level, even if the sequence oscillates.
