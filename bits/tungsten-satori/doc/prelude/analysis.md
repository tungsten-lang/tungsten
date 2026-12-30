# Analysis, Logarithms, p-adic & Number Theory (`import analysis.*`, `log.*`, `number_theory.*`, `padic.*`)

Optional prelude modules for real/complex analysis, convexity, logarithms, entropy, p-adic valuations, and classical L-functions. Legacy `log_*` import names also resolve transparently.

See [Prelude Index](../PRELUDE.md) for directory counts and axiom totals.

* `import power_bound` checks a list of small powers and rounded-down rational
  bounds. At each step the proof checks the rounding and nonnegative base.
  [The 2,080th-power example](../../examples/rounded_power.sat)
* `import power_tangent` gives Bernoulli's inequality and finite AM–GM over ℚ and ℝ.
  Given nonnegative terms with `(n:ℝ)*z = (∑ i < n, f i)`, bare `auto` proves
  `(∏ i < n, f i) ≤ z^n`, including the empty product. Two values may also
  have arbitrary natural multiplicities. [Examples](../../spec/power_tangent.sat)
* `import power_distance` adds a [direction solver](../../prelude/monomial_rank.sat)
  for dyadic comparisons of monomials. `mr.dimension` classifies a rule,
  `mr.agrees` checks substitution and [`mr.check`](../../prelude/monomial_witness.sat)
  replays evidence for recognized rules. `dg.meet_rank` and `dg.distance`
  compare two power graphs. [Direction tests](../../spec/monomial_rank_spec.sat)
* `import log.union_count` gives [Fourier–Motzkin elimination](../../prelude/log/eliminate.sat)
  with strict or weak inequalities. `fme.query` tests nonempty or
  infinite fibers. [`fme.count`](../../prelude/log/union_count.sat) counts
  points in finite unions, including overlaps. [Polygon tests](../../spec/log_polygon_spec.sat)
* `import log.branch_certificate` gives [exact witnesses](../../prelude/log/query_certificate.sat)
  for all four nested fiber tests. [Replay](../../prelude/log/fiber_certificate.sat)
  checks the original rows using integer powers of positive ratios.
  [Polygon witness tests](../../spec/log_polygon_witness_spec.sat)
* `import log.monomial_conflict` gives [rate witnesses](../../prelude/log/monomial_witness.sat)
  for Boolean combinations of monomial comparisons. [`mlp.check`](../../prelude/log/rule_replay.sat)
  follows the rule directly. [`mlp.conflict`](../../prelude/log/monomial_conflict.sat)
  realizes a counterexample at all positive scales.
  [Dyadic witness tests](../../spec/log_monomial_witness_spec.sat)
* `import log.union_refutation` adds [contradiction traces](../../prelude/log/query_refutation.sat)
  for failed fiber tests. [`frc.small`](../../prelude/log/trace_core.sat)
  bounds each obstruction by four source rows.
  [Refutation tests](../../spec/log_refutation_spec.sat)
* `import log.monomial_laws` checks [either answer](../../prelude/log/monomial_verdict.sat)
  to a monomial query and [the full size classification](../../prelude/log/monomial_class.sat).
  [`mlp.all_law`](../../prelude/log/monomial_laws.sat) proves a universal
  law by refuting its negation at arity one.
  [Dyadic refutation tests](../../spec/log_monomial_refutation_spec.sat)
* `import log.monomial_prune` adds [incremental insertion](../../prelude/log/insertion.sat)
  and [Boolean pruning](../../prelude/log/pruned_union.sat). Use
  [`mlp.quick` and `mlp.quick_count`](../../prelude/log/monomial_prune.sat)
  to query the surviving branches. Both retain the fallback for
  unsupported rules. [Pruning tests](../../spec/log_monomial_prune_spec.sat)
* `import log.monomial_learn` adds [replayable conflict learning](../../prelude/log/learn_cut.sat)
  to [dyadic queries](../../prelude/log/monomial_learn.sat).
  [Learning tests](../../spec/log_learning_spec.sat) and
  [dyadic tests](../../spec/log_monomial_learn_spec.sat) cover tighter
  bounds, reuse across arities and invalid seeds.
* `import log.monomial_merge` adds [verified cache merging](../../prelude/log/learn_merge.sat).
  [`lcf.plan_preserves`](../../prelude/log/learn_invariant.sat) lifts
  any invariant closed under insertion of a checked conflict
  through the Boolean search. [Merge tests](../../spec/log_learn_compact_spec.sat)
* `import log.min_test` adds [sharp support bounds](../../prelude/log/small_core.sat)
  and [minimum row certificates](../../prelude/log/min_test.sat) for all
  three size tests. [Bound tests](../../spec/log_min_bound_spec.sat) and
  [minimum tests](../../spec/log_minimum_spec.sat) cover ties, invalid
  positions and valid contradictions larger than the optimum.
* `import log.monomial_minimum` gives [minimum refutations of dyadic
  rules](../../prelude/log/monomial_minimum.sat) with the arity box fixed.
  `import log.min_conflict` [exports a minimum infeasible system](../../prelude/log/min_conflict.sat)
  to the conflict cache. [Rule tests](../../spec/log_monomial_minimum_spec.sat)
* `import log.min_sharp` proves [exact worst-case costs](../../prelude/log/min_sharp.sat)
  for all arities and positive branch counts. [Sharpness tests](../../spec/log_min_sharp_spec.sat)
* `import log.essential` distinguishes [required positions from
  required row values](../../prelude/log/essential.sat). [Row tests](../../spec/log_ties_spec.sat)
* `import log.monomial_ties` [counts and reconstructs all minimum
  rule explanations](../../prelude/log/monomial_ties.sat). Branchwise
  [necessity queries](../../prelude/log/tie_choices.sat) avoid expanding
  the product. [Rule tests](../../spec/log_rules_ties_spec.sat)
* `import log.min_rank` [fetches a minimum certificate](../../prelude/log/min_access.sat)
  by zero-based index and [ranks checked evidence](../../prelude/log/min_rank.sat)
  up to local permutations. [Rank tests](../../spec/log_rank_spec.sat)
* `import log.pin_split` [requires or excludes original rows](../../prelude/log/pin.sat)
  in minimum explanations. [Count](../../prelude/log/pin_family.sat),
  [fetch](../../prelude/log/pin_access.sat) and [rank](../../prelude/log/pin_rank.sat)
  the remaining choices or [test whether a row is forced](../../prelude/log/pin_split.sat).
  [Tests](../../spec/log_pin_spec.sat)
* `import log.reopt_rank` [recomputes the minimum](../../prelude/log/reopt.sat)
  under row requirements and exclusions. It [enumerates ties](../../prelude/log/reopt_family.sat),
  [retrieves evidence](../../prelude/log/reopt_access.sat) and
  [ranks checked certificates](../../prelude/log/reopt_rank.sat).
  [Tests](../../spec/log_reopt_spec.sat)
* `import log.weight_pins` [minimizes row costs](../../prelude/log/weighted.sat)
  across branches, checks [local traces](../../prelude/log/weight.sat), and
  [rebuilds every optimum](../../prelude/log/weight_replay.sat).
  [Test possible and forced rows](../../prelude/log/weight_pins.sat) with
  two constrained prices. [Tests](../../spec/log_weighted_spec.sat)
* `import log.reprice` [predicts the optimum](../../prelude/log/reprice.sat)
  at every weight of one row from two initial searches.
  [Occurrence costs](../../prelude/log/reprice_cost.sat) and
  [duplicate-free witnesses](../../prelude/log/reprice_pin.sat) justify the formula.
  [Tests](../../spec/log_reprice_spec.sat)
* `import expression_stability` bounds perturbations of log prices by
  weighted degree. `import dyadic.full_uniform` characterizes the
  comparisons that persist near full wire price at every arity.
  `import dyadic.full_margin` gives an executable power test and
  a certified radius. [Tests](../../spec/dyadic_full_margin_spec.sat)
  cover a strict inequality and an endpoint tie.
* `import expression_finite_mean` carries geometric mean bounds
  through arbitrary positive expressions over a finite family.
  `sc.family_floor` applies the result to sums of realizations.
* `import exponential_cost_minimum` certifies global integer minima
  for positive sums of powers. The normalization divides C(k) by
  k^r and uses convexity in log k. `mxp.bracket` rules out both
  infinite tails from three comparisons.
* `import cauchy`: weighted and unweighted Cauchy–Schwarz over ℤ, ℚ and ℝ.
  `sum_below.weighted_cauchy.real n w f g nonneg` proves
  `(Σ w*f*g)² ≤ (Σ w*f²)*(Σ w*g²)` when `w i ≥ 0` for `i < n`.
  `list_sum.weighted_cauchy.real xs w f g nonneg` uses list membership
  instead; empty lists, repeated members and zero weights are supported.
  Use `sum_below.cauchy.real n f g` or `list_sum.cauchy.real xs f g` for
  unweighted sums. Both families also provide `weighted_square_expand`
  for expanding `Σ w*(x*f-y*g)²`. The `.rat` and `.int` variants have the
  same arguments.
* `import entropy`: scalar and finite entropy bounds, including zero masses.
  `mul_log_tangent_le a x ha hx` proves `x*log a+x-a ≤ x*log x` for
  `a > 0`, `x ≥ 0`; `mul_log_tangent_lt` adds `x ≠ a` for strictness.
  `sub_one_le_mul_log x hx` specializes to `x-1 ≤ x*log x`.
  `neg_mul_log_le_scale x c hx hc` gives
  `-x*log x ≤ x*(log c-1)+1/c` for `c > 0`.
  `neg_mul_log_le_of_le x t ht h` gives `-x*log x ≤ x*log(1/t)` when
  `0 < t ≤ x`. Finally, `sum_below.entropy_le_log.real n p hn hp mass`
  proves `Σ -p*log p ≤ log n`, requiring a positive alphabet size,
  nonnegative masses on `i < n` and `Σ p = 1`. No value for `log 0`
  is assumed: its zero coefficient is enough.
* `import log.convex`: positive-domain logarithmic concavity.
  `log_tangent_le x y hx hy` proves `x*log y ≤ x*log x+y-x`;
  `log_tangent_lt` adds `hne : x ≠ y` for a strict bound.
  `log_weighted_jensen x y z a b hx hy hz ha hb mean` proves
  `a*log x+b*log y ≤ (a+b)*log z` from `(a+b)*z = a*x+b*y`,
  positive `x,y,z` and nonnegative weights. For strictness, use
  `log_weighted_jensen_lt x y z a b hx hy ha hb hne mean` with
  positive weights and distinct inputs; positivity of `z` follows from the
  mean. `log_midpoint_le` and `log_midpoint_lt` specialize to equal weights.
  This module imports only `exp_convex` and its real foundations.
* `import sqrt_distance`: `sqrt_sub_sq_le_abs x y hx hy` proves
  `(√x-√y)² ≤ |x-y|`; `sqrt_sub_abs_le` gives `|√x-√y| ≤ √|x-y|`.
  Both require `x,y ≥ 0`. `sum_below.weighted_sqrt_distance.real n w f g hw hf hg`
  sums the squared bound: `Σ w*(√f-√g)² ≤ Σ w*|f-g|`, with nonnegative
  weights and values on `i < n`. `list_sum.weighted_sqrt_distance.real`
  uses list membership. Omit `w hw` with `sqrt_distance.real` for unweighted
  sums; zero weights and empty domains are allowed.
* `import exp_convex`: `exp_tangent_le x y`, `exp_weighted_jensen x y z a b ha hb mean`,
  and `exp_midpoint_le x y`. The weighted bound requires nonnegative weights
  and `(a+b)*z = a*x+b*y`; zero weights are allowed. This small module avoids
  the unrelated definitions in `arith`; `realx` also includes it.
  `one_add_lt_exp x hne` makes `1+x ≤ exp x` strict when `x ≠ 0`.
  `exp_tangent_lt x y hne` and `exp_midpoint_lt x y hne` require `x ≠ y`.
  `exp_weighted_jensen_lt x y z a b ha hb hne mean` requires both weights
  positive and the inputs distinct; it uses the same mean equation.
* `import real`: `is_sup` with `sup_exists`, `sqrt exp log sin cos pi` with their
  basic laws, `tends_to converges continuous_at continuous summable bounded_seq
  monotone_seq` (ε–δ definitions). Satori proves bounded monotone convergence
  from the least-upper-bound axiom `sup_exists`.
* `import darboux` defines `darboux.has_integral f a b I` on `a ≤ b` by
  lower and upper step sums. It proves uniqueness, monotonicity, agreement
  on the interval, and the integral of a constant. Bare `auto` joins adjacent
  intervals, splits a known integral at a specified point, or adds two integrands.
  [Examples](../../spec/darboux.sat)
* `import integral_calculus` proves that continuous real functions are Darboux
  integrable on compact intervals. `darboux.fundamental` evaluates an integral
  from a primitive and its derivative, including one-sided endpoint derivatives.
  `import exp_calculus` supplies the integrals of `exp (q*x+r)` and `x*exp (q*x)`
  for nonzero `q`, plus the boundary formula for an exponential integrating factor.
  [Examples](../../spec/integral_calculus.sat)
* `import integral_parameter` differentiates a fixed-interval integral of a
  time-dependent function. Supply continuous spatial slices and a jointly
  continuous partial time derivative on the rectangle. The proof derives the
  uniform time estimate from compactness in space and includes one-sided time
  derivatives at both endpoints. [Examples](../../spec/integral_parameter.sat)
* `import power`: `auto` recognizes `a^(m+n) = a^m*a^n`,
  `a^(m*n) = (a^m)^n`, and `(a*b)^n = a^n*b^n` in either direction,
  over ℕ, ℤ, ℚ, and ℝ. Also included by `arith`.
  See [compact_power_identities.sat](../../examples/compact_power_identities.sat).
* `import realx`: `real` + `arith` + exp/log/sqrt facts (`exp_le_exp`, `exp_le_inv_one_sub`, `log_le_sub_one`, `sqrt_mul`, …)
  including reciprocal-root certificates. `(one_div_sqrt_le_div_iff B m c hB hm hc).mpr h`
  proves `1/√B ≤ m/c` from `h : c*c ≤ m*m*B`, given `B > 0`, `m ≥ 0`, `c > 0`.
  `div_le_one_div_sqrt_iff` handles the opposite bound; replacing `le` with
  `lt` handles strict bounds. Use `.mp` to recover the polynomial certificate.
  The module also provides the Archimedean property of ℝ (`exists_nat_gt.real`, from `sup_exists`); Taylor-type bounds `quadratic_le_exp_of_nonneg`
  and `abs_exp_sub_one_sub_id_le`; `-x` forms `exp_neg'`, `exp_neg_mul'`.
* `import hyperbolic`: `realx` + `sinh cosh` (Mathlib's definitions) with `sinh_neg cosh_neg cosh_add sinh_add
  cosh_sq_sub_sinh_sq sinh_pos_iff sinh_ne_zero cosh_pos one_le_cosh self_lt_sinh_iff …`. A separate module, so files that
  define their own sinh / cosh can still import `realx`.
