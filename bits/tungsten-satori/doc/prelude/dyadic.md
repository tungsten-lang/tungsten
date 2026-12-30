# Dyadic Tensors & Spectral Cut Prices (`import dyadic.*`)

Optional prelude modules for dyadic tensor rank, cut prices, Strassen spectral points, and Weyl exchange bounds. Legacy `import dyadic_*` names also resolve transparently.

See [Prelude Index](../PRELUDE.md) for directory counts and axiom totals.

* `import bivariate_decision` compares positive expressions on [1,2]².
  In `bi.at a x y`, variable 0 means x and all other indices mean y.
  `bi.solve` checks vertical strips and searches a dyadic grid for a
  witness. `bi.decide_pair` also checks the other affine orientation
  and the [two triangles](../../prelude/bivariate_triangle.sat).

  ```text
  import bivariate_decision

  -> demo.x : sc.Expr := sc_arg 0
  -> demo.y : sc.Expr := sc_arg 1
  -> demo.xy : sc.Expr := sc_product demo.x demo.y
  -> demo.left : sc.Expr := sc_sum demo.xy demo.xy
  -> demo.right : sc.Expr := sc_sum (sc_product demo.x demo.x) (sc_product demo.y demo.y)

  #eval bi.solve demo.left demo.right 1
  #eval bi.decide_pair demo.left demo.right 0
  #eval bi.decide_pair demo.x demo.y 0
  ```

  These print `bi_more`, `bi_yes` and `bi_no 2 1`. The diagonal test
  catches the tie along x = y. Apply `bi.decide_yes` for a proof on the
  square or `bi.decide_no` and `bi.no` for the exact counterexample.
  Every false inequality is eventually refuted. Strict inequalities,
  pairs affine in the same variable by `bi.linear`, and the transformed
  coefficient cases in `bi.covered` have eventual decisions. Other
  nonlinear ties can remain open.
  [Tests](../../spec/dyadic_pair_order_spec.sat) ·
  [Two wire expressions](../tungsten-arithmetic-geometry/README.md#two-wire-expressions)
* `import dyadic.region_affine` extends bivariate comparison to the
  [exact two-wire domain](../tungsten-arithmetic-geometry/README.md#two-wire-comparison-at-every-arity).
  `db.region_solve d a b n` returns a tensor comparison, a pair of
  separating rates, or `bi_more`. At arity zero it searches just the
  part of the square satisfying xy ≥ 2. Every false comparison has a
  finite refutation, including failures away from the boundary.
  [Rate tests](../../spec/dyadic_region_solver_spec.sat) ·
  [Signed rational substitutions](../../prelude/bivariate_rational.sat)
* `import dyadic.quadratic_complete` adds `db.quadratic_solve d a b n`.
  It decides two-wire comparisons at every arity with increasing n
  when the gap is at most quadratic in **either** variable. It also
  preserves all definitive results of `db.region_solve` at the same n.
  [Worked example](../tungsten-arithmetic-geometry/README.md#two-wire-gaps-quadratic-in-either-variable) ·
  [Tensor tests](../../spec/dyadic_quadratic_spec.sat)
* `import dyadic.cubic_solver` adds `db.cubic_solve d a b n`.
  At any arity it eventually decides every two-wire comparison whose
  difference has degree at most three in x or in y after cancellation.
  `db.cubic_no_iff` preserves the previous counterexamples at each depth.
  [Example](../tungsten-arithmetic-geometry/README.md#two-wire-gaps-cubic-in-either-variable) ·
  [Tests](../../spec/dyadic_cubic_spec.sat)
* `import dyadic.strip_solver` adds `db.strip_solve d a b n` for
  arbitrary-degree gaps supported in four consecutive values of
  i, j or i−j among terms c xⁱ yʲ. `prd.applies` checks this after
  cancellation. The [composition theorem](../../prelude/dyadic/solver_composition.sat)
  `sw.combine` adds further positive tests while retaining the original
  search for witnesses.
  [Example](../tungsten-arithmetic-geometry/README.md#two-wire-gaps-in-narrow-exponent-ranges) ·
  [Tests](../../spec/dyadic_strip_spec.sat)
* `import dyadic.wire_formula` decides whether a **single** old spectral
  point satisfies a rule at positive scale (`qw.sat`) or every point
  does (`qw.valid`). `db.wire_exact` decides order on old wire expressions
  without choosing a search depth.
  [Examples](../tungsten-arithmetic-geometry/README.md#simultaneous-conditions-on-one-wire) ·
  [Tests](../../spec/dyadic_wire_exact_spec.sat)
* `import dyadic.wire_sample` specializes this to rates of old spectral
  points. `qw.track` keeps a single valuation across all depths and
  all positive scales.
  [Example](../tungsten-arithmetic-geometry/README.md#certified-root-witnesses) ·
  [Tests](../../spec/dyadic_wire_sample_spec.sat)
* `import dyadic.pair_exact` gives `db.pair_exact d a b` for weak order
  on expressions in the two new wires. `db.project_solve` also searches
  for a separating rate pair when the comparison fails.
  [Examples](../tungsten-arithmetic-geometry/README.md#exact-two-wire-comparison) ·
  [Tests](../../spec/dyadic_pair_exact_spec.sat)
* `import dyadic.pair_strict` decides strict gain and contact. Use
  `import dyadic.pair_formula` for Boolean rules on one spectral point
  and `import dyadic.pair_sample` for conditional rules and first-rate
  certificates.
  [Examples](../tungsten-arithmetic-geometry/README.md#simultaneous-two-wire-rules) ·
  [Strict tests](../../spec/dyadic_pair_strict_spec.sat) · [Rule tests](../../spec/dyadic_pair_formula_spec.sat) ·
  [Tests](../../spec/dyadic_pair_quantifiers_spec.sat)
* `import dyadic.pair_scan` supplies joint certificates for two-wire
  rules. Fix both rates with `qp.verify`, reuse them with `qp.test`,
  or use `qp.can` and `qp.must` to quantify over extensions of the first rate.
  [Examples](../tungsten-arithmetic-geometry/README.md#exact-pairs-of-wire-rates) ·
  [Certificates](../../spec/dyadic_pair_tower_spec.sat) · [Tests](../../spec/dyadic_pair_scan_spec.sat)
* `import dyadic.column_count` counts attainable spectral rate pairs,
  their first coordinates and extensions. `import dyadic.rule_count`
  proves implications and counterexamples by comparing finite counts.
  [Guide](../tungsten-arithmetic-geometry/README.md#counting-attainable-rates) ·
  [Rates](../../spec/dyadic_rate_count_spec.sat) · [Rules](../../spec/dyadic_rule_count_spec.sat)
* `import sign_select` selects a real solution by its zero-based index.
  `import dyadic.wire_select` selects an attainable old wire rate and
  proves the same valuation realizes it at every positive scale.
  [Guide](../tungsten-arithmetic-geometry/README.md#selecting-by-index) ·
  [Selection](../../spec/sign_select_spec.sat) · [Rates](../../spec/dyadic_wire_select_spec.sat)
* `import rectangle_listing` enumerates every pair in a finite solution
  set, ordered first by x and then by y. `import dyadic.listing_rule`
  selects joint rates by index and filters the complete list.
  [Order](../../spec/lex_listing_spec.sat) · [Fibers](../../spec/tower_listing_spec.sat) ·
  [Rectangles](../../spec/rectangle_listing_spec.sat) · [Rates](../../spec/dyadic_pair_listing_spec.sat)
* `import tower_order` compares triangular certificates with overlapping
  brackets. `import dyadic.listing_check` validates supplied lists using
  the independent count and strict order of neighboring entries.
  [Comparison](../../spec/tower_order_spec.sat) · [Replay](../../spec/lex_validation_spec.sat) ·
  [Dyadic replay](../../spec/dyadic_listing_check_spec.sat)
* `import rectangle_listing_union` and `import dyadic.listing_union` solve
  outer disjunctions separately and merge their certificates.
  [Guide](../tungsten-arithmetic-geometry/README.md#enumerating-joint-rates) ·
  [Union](../../spec/lex_union_spec.sat) · [Dyadic union](../../spec/dyadic_listing_union_spec.sat)
* `import rectangle_minimum` and `import dyadic.pair_minimum` find the
  least pair even for infinite sets and distinguish an empty set from
  a nonempty set with no minimum.
  [Guide](../tungsten-arithmetic-geometry/README.md#minimum-of-a-possibly-infinite-set) ·
  [Rectangles](../../spec/rectangle_minimum_spec.sat) · [Rates](../../spec/dyadic_pair_minimum_spec.sat)
* `import rectangle_ordinal` and `import dyadic.pair_ordinal` select
  any zero-based rank, including on infinite sets. The prefix lists
  exactly the pairs with finitely many predecessors.
  [Rank proofs](../../spec/lex_initial_spec.sat) · [Interval sampling](../../spec/sample_interval_spec.sat) ·
  [Rectangles](../../spec/rectangle_ordinal_spec.sat)
* `import rectangle_inverse_rank` and `import dyadic.inverse_rank`
  count the predecessors of a supplied solution. The verifier distinguishes
  invalid certificates, pending searches, exact counts and infinite counts.
  `import dyadic.endpoint_search` simplifies the product constraint on the
  two endpoint columns at arity zero.
  [Guide](../tungsten-arithmetic-geometry/README.md#natural-ranks-in-infinite-sets) ·
  [Inverse tests](../../spec/lex_inverse_rank_spec.sat) · [Rates](../../spec/dyadic_pair_ordinal_spec.sat) ·
  [Endpoints](../../spec/dyadic_endpoint_search_spec.sat)
* `import dyadic.dimension` gives the same classification for attainable
  rate pairs. `qp.dimension_uniform` uses a single valuation per pair for
  all positive scales. `qp.interior_no` provides a nonzero polynomial
  that vanishes on every attainable pair when the interior is empty.
  [Guide](../tungsten-arithmetic-geometry/README.md#dimension-of-joint-rate-sets) ·
  [Dimension tests](../../spec/dyadic_dimension_spec.sat)
* `import dyadic.rewrites` tests whether replacing a spectral rule
  preserves feasibility, infinitude or interior under every common
  restriction. `qp.off_curve` supplies a polynomial covering exceptions.
  [Guide](../tungsten-arithmetic-geometry/README.md#comparing-spectral-rules) ·
  [Rewrite tests](../../spec/dyadic_branches_spec.sat)
* `import dyadic.diagnosis` adds `qp.diagnose d f g t n`.
  When a rewrite fails, `qp.confirm` checks a directional witness.
  `qp.restriction` gives a common restriction that separates the rules,
  and `qp.counterexample` lifts the witness to every positive scale.
  [Replay tests](../../spec/dyadic_conflict_spec.sat) · [Search tests](../../spec/dyadic_diagnosis_spec.sat)
* `import dyadic.power_graph` provides [power graphs](../../prelude/dyadic/power_graph.sat).
  For every positive n, `dg.interval` gives the exact first-coordinate
  interval of yⁿ = x and `dg.dimension` classifies the rate set as a curve.
* `import monomial_arity` lets a [single check](../../prelude/dyadic/rule_arity.sat)
  quantify over arities. The common rate pairs are those at arity
  zero and the union is the set at arity one. [Certificate transfer](../../prelude/monomial_arity.sat)
  keeps the same rate pair. [Arity and count tests](../../spec/dyadic_rule_arity_spec.sat)
* `import dyadic.fiber_optimum` fixes an old spectral point, describes the
  [Pareto frontier of its extensions](../../prelude/dyadic/fiber_frontier.sat)
  and [minimizes the larger weighted coordinate](../../prelude/dyadic/fiber_optimum.sat).
  [Tests](../../spec/dyadic_fiber_optimum_spec.sat)
* `import dyadic.budget_search` [checks simultaneous upper bounds](../../prelude/dyadic/budget_system.sat)
  on a fixed old point's extensions. The [interval reduction](../../prelude/dyadic/budget_rows.sat)
  and [two-key bound](../../prelude/core_pair_test.sat) give
  [minimum-weight conflicts](../../prelude/dyadic/budget_search.sat).
  [Tests](../../spec/dyadic_budget_search_spec.sat)
* `import dyadic.triangle_seven` converts [rank decompositions](../../prelude/dyadic/rank_certificate.sat)
  into comparisons at all tensor powers. [Strassen's seven products](../../prelude/matrix_seven.sat)
  give the [three-wire bound](../../prelude/dyadic/triangle_seven.sat) x+y+w ≤ s log 7.
* `import spectral_gap_certificate` gives [attained maxima](../../prelude/spectral_gap.sat)
  for price differences with any nonempty family of points specified by
  fixed coordinates. A [strict upper bound](../../prelude/spectral_gap_certificate.sat)
  has a certificate with one product, a finite sum and one order comparison
  under the stated ranking, operations and comparison hypotheses.
* `import dyadic.fiber_ceiling` [specializes the certificates](../../prelude/dyadic/fiber_gap.sat)
  to extensions of one old dyadic point. [Missing pairs](../../prelude/dyadic/fiber_pair.sat)
  have a balanced comparison witness at positive scale.
  [Tests](../../spec/dyadic_fiber_ceiling_spec.sat)
* `import dyadic.anchor` gives [site permutations on old tensors](../../prelude/dyadic/old_relabel.sat)
  and [insertion along another old wire](../../prelude/dyadic/anchor_insertion.sat).
  [Joining binary diagonals](../../prelude/dyadic/subset_diagonal.sat) proves a
  [lower bound on the largest excess](../../prelude/dyadic/anchor.sat) for each
  fixed old point with at least one ordinary site.
  [Tests](../../spec/dyadic_anchor_spec.sat)
* `import dyadic.triangle_solver` gives a [four-site cycle bound](../../prelude/dyadic/cycle_bound.sat)
  for extensions of a fixed old point. It also supplies a
  [three-way comparison test](../../prelude/dyadic/triangle_solver.sat) for scaled
  triangle products and their [exact modular subrank](../../prelude/dyadic/triangle_subrank.sat).
  [Tests](../../spec/dyadic_triangle_solver_spec.sat)
* `import dyadic.book_frontier` includes the [additive weight filter](../../prelude/dyadic/additive_order.sat)
  and [strict extension below the maximum wire price](../../prelude/dyadic/strict_extension.sat)
  at every arity. The [book graph solver](../../prelude/dyadic/book_solver.sat)
  checks joint extraction of binary diagonals and endpoint wires.
  [Tests](../../spec/dyadic_book_solver_spec.sat)
* `import dyadic.bridge_frontier` adds a [finite list of local weights](../../prelude/dyadic/weight_order.sat),
  a [spectral equality criterion](../../prelude/dyadic/spectral_tie.sat)
  and a [refined book solver](../../prelude/dyadic/bridge_solver.sat).
  With three paths, two layers now yield three full diagonals and three endpoint wires.
  [Tests](../../spec/dyadic_bridge_solver_spec.sat)
* `import dyadic.linear_minimum` gives the [complete three-path comparison](../../prelude/dyadic/three_paths.sat)
  and its [decision procedure](../../prelude/dyadic/linear_solver.sat).
  [Last-site rounding](../../prelude/dyadic/last_window.sat) allows unrestricted
  real coefficients at one site of a finite weighted projection.
  [Tests](../../spec/dyadic_linear_solver_spec.sat)
* `import dyadic.cut_solver` gives a [total comparison](../../prelude/dyadic/cut_solver.sat)
  for any number of parallel two-edge paths with extra endpoint wires.
  The [intersection theorem](../../prelude/dyadic/submodular.sat) lets two
  diagonals sharing an active site supply both their union and their
  intersection. [Tests](../../spec/dyadic_cut_solver_spec.sat)
* `import dyadic.fan_solver` handles [unequal arms and overlapping diagonals](../../prelude/dyadic/fan_solver.sat)
  containing both endpoints. [All bipartitions](../../prelude/dyadic/fan_together.sat)
  reduce to one test per middle site and one endpoint test.
  [Failure codes](../../prelude/dyadic/fan_obstruction.sat) identify a violated cut.
  The [fixed-price minimum](../../prelude/dyadic/profile_minimum.sat) also
  allows signed real arm weights. [Tests](../../spec/dyadic_fan_solver_spec.sat)
* `import dyadic.hyperfan_search` allows requested diagonals to
  omit either or both endpoints. The [fast test](../../prelude/dyadic/hyperfan_solver.sat)
  is complete when every request uses at least two active sites
  and those omitting an endpoint are disjoint on middle sites
  as specified by
  `db.independent_requests`. [Bounded search](../../prelude/dyadic/hyperfan_search.sat)
  handles further overlaps. [Cut points](../../prelude/dyadic/cut_point.sat)
  give simultaneous prices on all nonempty supports for any
  bipartition with two nonempty sides. [Tests](../../spec/dyadic_hyperfan_solver_spec.sat)
* `import dyadic.graph_solver` compares two arbitrary networks of
  binary wires on four or five distinct labels. Seven cuts decide
  the [four-site comparison](../../prelude/dyadic/graph_four.sat).
  The [five-site solver](../../prelude/dyadic/graph_solver.sat) tests
  fifteen cuts and ten additional metrics. A failed extra test
  alone leaves the comparison open. The [pentagon reduction](../../prelude/dyadic/graph_criterion.sat)
  isolates the remaining question for each arity. [Tests](../../spec/dyadic_graph_solver_spec.sat)
* `import dyadic.graph_rank_solver` adds the triangle rank bound and
  the three-path inequality to the five-site test. The [integer
  solver](../../prelude/dyadic/graph_rank_solver.sat) preserves all earlier
  decisions. [Idle coordinates](../../prelude/dyadic/idle_order.sat) allow
  [one canonical pentagon](../../prelude/dyadic/idle_graph.sat) to cover
  every arity. [Tests](../../spec/dyadic_graph_rank_solver_spec.sat)
* `import dyadic.graph_sum_solver` uses a [rectangular direct
  sum](../../prelude/dyadic/sum_algorithm.sat) to improve five-site
  comparisons with small integer coefficients. [Tests](../../spec/dyadic_graph_sum_solver_spec.sat)
  Import [dyadic_sum_extensions](../../prelude/dyadic/sum_extensions.sat)
  for the triangle power comparison and the bound on extension excess.
* `import dyadic.alphabet_solver` gives the [exact comparison of
  supported diagonals](../../prelude/dyadic/alphabet_solver.sat) of
  arbitrary positive sizes. [Logarithmic weights](../../prelude/logarithmic_weights.sat)
  determine their prices. `import dyadic.graph_alphabet_solver`
  applies the [79/31 triangle bound](../../prelude/dyadic/alphabet_triangle.sat)
  to five-site graphs. [Tests](../../spec/dyadic_graph_alphabet_solver_spec.sat)
  Import [dyadic_alphabet_extensions](../../prelude/dyadic/alphabet_extensions.sat)
  for the corresponding bounds over fixed old points.
* `import dyadic.full_fiber` proves `db.segment_rigid_iff`. Every extension
  splits the wire price exactly iff the old point pays full wire price.
  `import dyadic.grid_stability` bounds the excess near that endpoint.
  `import dyadic.interval_support` detects supports at the price of an
  edge by testing membership in its metric interval.
* `import dyadic.full_solver` compares expressions in the two new wire
  rates over all extensions of one full-price point. Use `db.full_test`
  for weak comparison, `db.full_strict` for strict comparison and
  `db.full_counter` to realize a failed comparison. The reusable
  [fraction compiler](../../prelude/expression_fractions.sat) clears positive
  denominators before calling the univariate solver.
  `import dyadic.grid_solver` adds integer certificates to triangle
  comparisons in the modular order. [Tests](../../spec/dyadic_full_solver_spec.sat)
  include an interior equality and a new 128-copy bound.
* `import dyadic.triangle_arity` reduces positive-multiplicity triangle
  comparisons to the three active sites and one scalar inequality.
  `import dyadic.envelope_solver` bounds the cost of unequal powers
  using seven proved inequalities before falling back to the grid
  solver. [Tests](../../spec/dyadic_envelope_solver_spec.sat) include a
  119-copy conversion. `import dyadic.excess_profile` projects these
  bounds at a fixed old wire price. `import dyadic.graph_orbit_solver`
  uses the 573-to-1460 triangle batch on five sites.
* `import dyadic.laser_solver` uses these comparisons in the triangle
  solver. [Tests](../../spec/dyadic_laser_solver_spec.sat) include the
  106-unit bound for (2,2,4). `import dyadic.graph_laser_solver`
  uses a 25-to-61 batch on five sites. `import dyadic.laser_excess`
  bounds the maximum excess over extensions of an old point.
* `import dyadic.laser_block` specifies a general three-site block
  by its three zero slices. `import dyadic.radix_block` constructs
  one with q+2 terms for every positive alphabet size q.
  `import ternary_family_capacity` bounds the size of any family
  by packing distinct masks. `import weighted_log_majorant` checks
  uniform affine bounds on a weighted geometric mean.
* `import dyadic.radix_solver` proves the 103-unit comparison for
  (2,2,4) and improves the symmetric batch to 37 for 89. See
  [the spec](../../spec/dyadic_radix_solver_spec.sat) for certificates
  and solver examples. `import dyadic.graph_radix_solver` uses the
  batch on five sites. `import dyadic.radix_excess` bounds the
  maximum excess over the extensions of an old spectral point.
* `import dyadic.block_plan` gives exact term counts q+2 and 3q
  for signed and nonnegative blocks. `dlx.plan_complete` and
  `dlx.unsigned_complete` characterize the plan tests for fixed
  word data. `import dyadic.block_check` turns an exact finite
  coefficient check into a proof of the three slices and certifies
  integer tables with an unrestricted third map.
  See [the examples](../../spec/dyadic_block_rank_spec.sat).
* `import digit_multinomial` counts fixed histograms over any
  alphabet. `import six_matching` isolates schedules with six local
  degree patterns. `import dyadic.six_order` extracts the tagged
  edge product. `import six_dual_prices` tests symmetric prices
  against every such family by weighting the three projections.
* `import dyadic.six_solver` proves the 94-unit comparison for
  (2,2,4) and the 18-for-43 symmetric batch. [Examples and boundary
  tests](../../spec/dyadic_six_solver_spec.sat) also cover custom plans.
  `import dyadic.graph_six_solver` applies the batch to five sites.
  `import dyadic.six_excess` bounds the excess of an extension.
* `import dyadic.joint_solver` certifies 16 copies of (2,2,4)
  for 1489 units and preserves all definite six-pattern answers.
  See [the spec](../../spec/dyadic_joint_solver_spec.sat) for examples.
  `import dyadic.graph_joint_solver` applies the 80-for-191
  symmetric batch to the five-site comparison.
* `import dyadic.old_facet` realizes all three prices at once on
  the plane x + y + z = 2s log 2, at any three distinct old sites.
  For s > 0, the only further tests are the three caps s log 2.
* `import dyadic.facet_split` compares any two-wire expression
  against a three-wire supply. Use `rw [db.facet_fast]; decide`
  for weak order and `rw [db.facet_fast_strict]; decide` for gain.
  [Examples](../../spec/dyadic_facet_solver_spec.sat) include a strict
  inequality and an attained tie. `trf.sat` also handles Boolean
  formulas restricted to valuations with the least third rate.
* `import dyadic.cycle_size` finds the largest integer below a
  cyclic sum in the asymptotic order. `db.cycle_size 0 (sc_arg 0)`
  gives 4. See [the cyclic tests](../../spec/dyadic_cycle_test_spec.sat).
  `sc.log_mean` transfers geometric mean bounds through expressions,
  `cro.order` compares cubic radicals by natural arithmetic and
  `bis.bracket` proves a binary search found adjacent answers.
* `import dyadic.hamiltonian` realizes the entire minimum-perimeter
  face for any cyclic order of the old sites. `db.site_insertion`
  subdivides a specified edge, preserving all old support prices.
  [The placement tests](../../spec/dyadic_hamiltonian_spec.sat) include
  a five-site cycle whose closing pair exceeds the single-edge cap.
* `import dyadic.circular_linear` reduces a signed linear bound on
  binary support prices to one test per pair of rim edges. This
  works on the minimum-perimeter face even for crossing supports.
  `db.circular_decomposition` gives common nonnegative cut weights.
  [The signed example](../../spec/dyadic_circular_linear_spec.sat)
  compares four overlapping triples.
* `import dyadic.circular_gain` checks whether some number k of
  rim products against 2k full diagonals gives
  [weak comparison](../../spec/dyadic_circular_order_spec.sat) or
  [strict gain](../../spec/dyadic_circular_gain_spec.sat) in the original
  old tensor order. `db.circular_order` and `db.circular_gain_iff`
  give sufficient copy counts. For small tables, `decide` checks
  the finite tests and counts directly.
* `import dyadic.line_prices` realizes sites in any order on
  [a closed interval](../../spec/dyadic_line_prices_spec.sat) with both
  endpoints present. Each support costs its coordinate range.
  `import dyadic.ternary_mixture` also gives `db.pullback_alphabets`
  for copying sites along a finite surjection. One old point
  preserves all image prices for all positive alphabet sizes.
* `import dyadic.two_cut_criterion` decides which convex mixtures
  of [two cuts](../../spec/dyadic_two_cut_criterion_spec.sat) are prices
  of one point. `import dyadic.cut_reweighting` gives the criterion
  for all positive weightings of an anchored family and two
  [four-site bounds](../../spec/dyadic_cut_reweighting_spec.sat) on
  individual weightings. `db.matching_difference` allows different
  thresholds for the two competing matchings.
* `import spectral_upper_extension` constructs one point subject
  to simultaneous upper bounds. Its [comparison test](../../spec/spectral_upper_extension_spec.sat)
  allows a fixed loss and uses only an integer on the left.
  A budget may assign several upper bounds to the same object.
* `import dyadic.box_point` gives a [joint bound](../../spec/dyadic_box_point_spec.sat)
  by weighted geometric means of the numbers of labels at
  each site. The modular diagonal test works in arbitrary
  arity and allows each summand to use a different site.
* `import dyadic.star_mixture` realizes any family in which
  each cut isolates one class of a common partition. The
  [layout test](../../spec/dyadic_star_mixture_spec.sat) accepts
  both orientations and repeated cuts. With singleton classes,
  `import dyadic.star_prices` recovers every nonsingleton
  support price from upper bounds on pairs and the total weight.
* `import dyadic.star_alphabets` gives the prices for every
  positive alphabet size at once. The [examples](../../spec/dyadic_star_alphabets_spec.sat)
  also use `db.box_power_bound` to rule out a five-entry
  diagonal in the square of a four-site binary box.
* `import dyadic.universal_reweighting` gives the full criterion
  for old spectral points at positive scale. Every normalized
  positive weighting works exactly when all cuts are proper
  and pairwise compatible. The [examples](../../spec/dyadic_compatible_mixture_spec.sat)
  include a branching tree and a crossing row of weight zero.
  `import dyadic.active_mixture` lets you omit zero rows from
  the properness and compatibility tests for a given weighting.
* `import dyadic.individual_mixture` characterizes any rational
  weighting by one pair of tensors. `import dyadic.forbidden_boxes`
  gives a criterion for real prices. The [examples](../../spec/dyadic_individual_mixture_spec.sat)
  include a 15:12:5 exclusion using the 23-letter matching bound.
* `import dyadic.full_endpoint` proves
  `H(by) ≤ max(H(bx), H(xy))` when ax has full price on four
  distinct sites.
  [The restriction](../../prelude/dyadic/weyl_exchange.sat) uses the
  commutator of differentiation and multiplication. For the splits
  03|12, 01|23 and 0|123, `db.crossing_singleton_iff` in
  `dyadic_crossing_singleton` permits exactly the normalized
  nonnegative weights with at least one of the first two zero.
  This [excludes 1:1:5](../../spec/dyadic_crossing_singleton_spec.sat).
* `import dyadic.compatible_prices` recovers all support prices
  from [upper bounds on pairs](../../spec/dyadic_compatible_prices_spec.sat).
  `import dyadic.split_point` constructs one point subject to
  all weighted split rank bounds. Its [finite estimate](../../spec/modular_partition_rank_spec.sat)
  eliminates nested and disjoint sides one at a time.
  `import dyadic.split_subrank` bounds [diagonal extraction
  from powers](../../spec/dyadic_split_point_spec.sat) without a constant loss.
* `import dyadic.tour_fast` computes exact integer thresholds for
  rotation sums on any Hamiltonian cycle. `db.tour_fast_size` rewrites
  `db.tour_size d e` to use integer powers for homogeneous inputs and
  algebraic signs for mixed degrees. `dpg.check_iff` certifies custom
  placement tables by column counts. `import dyadic.tour_linear`
  gives the sharp n+1 threshold for n ≥ 3 single-wire terms on an
  n-cycle. See [the solver tests](../../spec/dyadic_tour_solver_spec.sat).
* `import dyadic.integral_maps` turns pointwise integral local maps
  into exact restrictions on finite forms. `dyadic_triangular_sum`
  assembles maps for triangular arrays and computes their total price.
* `import dyadic.uniform_barrier` proves 27 is the unique optimal
  alphabet for the shifted formula at two unit caps. The resulting
  partner bound is log(433)/log(27) − 1. `db.uniform_short` proves
  16/19 optimal through denominator 328 for the four tested formulas.
  See the [uniform tests](../../spec/dyadic_uniform_score_spec.sat).
* `import dyadic.matching_best` checks directed root bounds and a
  global optimum for arbitrary rational caps. `db.matching_best`
  gives the corresponding price theorem on the old spectrum.
  [The optimizer tests](../../spec/dyadic_matching_optimizer_spec.sat)
  cover unequal caps and a missing alphabet.
* `import farey_bounds` proves a denominator lower bound for every
  rational strictly between two determinant-one neighbors.
  `import dyadic.matching_precision` uses this to certify a least
  strict ratio for a given denominator limit and constructs a shifted
  plan realizing that ratio. See [the tests](../../spec/dyadic_matching_precision_spec.sat).
* `import dyadic.simple_exchange` turns an integral coefficient
  identity into an asymptotic restriction. `import dyadic.frame_log`
  gives the partner bound log(322)/log(23) − 1 with both other sums
  at most one. `db.frame_exact` in `dyadic_frame_budget` characterizes
  every attainable strict uniform exponent for all five rules.
  See [examples with chord constraints](../../spec/dyadic_frame_23_spec.sat).
* `import dyadic.projective_maps` proves asymptotic restriction from
  an integral map realizing a nonzero multiple of a finite target.
  `xw.projective` also allows pointwise dyadic maps and an arbitrary
  real last site. `dyadic_cost_gap` turns a matching valuation bound
  with a specified overhead into a strict bound at any four sites.
* `import dyadic.rational_rank` accepts pointwise rational entries
  before the last site and arbitrary real entries there. A single
  nonzero real multiplier is allowed on the target. `xq.of_dyadic`
  converts a fixed-height certificate. `db.rational_rank_old` and
  `db.rational_rank_new` give the two asymptotic comparisons.
  [The rank tests](../../spec/dyadic_rational_rank_spec.sat) include
  columns scaled by 1/(j+3) and a real compensating factor.
* `import dyadic.chord_shifted` checks two-root certificates for the
  shifted matching identity. Each unordered pair and each label costs
  one unit, plus one shared term. `db.shifted_partner` gives a strict
  bound of 16/19 on the second diagonal of the half-price square if
  the first is full. [The tests](../../spec/dyadic_shifted_exchange_spec.sat)
  include the singular alphabet size and the strict endpoint.
* `import dyadic.sparse_table` realizes sparse nonnegative integer
  tensors with repeated labels. `dyadic_w_derivative` produces any
  first variation of a four-factor product from one W tensor.
  `db.balanced_partner` in `dyadic_balanced_square` sharpens the
  uniform partner bound to 6/7 using this construction.
  See [the W tests](../../spec/dyadic_w_exchange_spec.sat).
* `import dyadic.scalar_exchange` reduces the cost of each unordered
  pair in a matching exchange to one scalar tensor. The row corrections
  use one binary wire on each of two opposite sides.
* `import dyadic.square_bound` proves a strict bound of 19/22 on the
  second diagonal of the uniform square when the first has full price.
  `dyadic_chord_exchange` checks arbitrary alphabet sizes and chooses
  between two restrictions. See [the tensor tests](../../spec/dyadic_scalar_exchange_spec.sat)
  and [the chord tests](../../spec/dyadic_chord_exchange_spec.sat).
* `import dyadic.full_walk` checks a two-coloring or an odd closed
  walk for simultaneous full-price requests. `db.full_on_iff` proves
  bipartiteness is necessary and sufficient at every positive scale.
  See the [graph tests](../../spec/dyadic_full_walk_spec.sat).
* `import dyadic.antipodes` proves that two disjoint full-price
  edges induce two classes at distance zero on their four sites.
  [Matching exchange](../../prelude/dyadic/matching_exchange.sat) realizes
  the restriction for every positive alphabet size. See the
  [matching tests](../../spec/dyadic_matching_spec.sat).
* `import dyadic.chord_gap` checks a strict upper bound or an
  exclusion for a pair of tour chords using exact arithmetic.
  [Examples](../../spec/dyadic_chord_gap_spec.sat) include an infeasible
  square that passes the difference test.
* `import dyadic.chord_bounds` prescribes the maximum prices of a
  noncrossing set of chords on a minimum-perimeter cycle. Each price
  equals the length of the shorter boundary arc. `polygon_ear` proves
  the deletion lemma for nonuniform gaps, including zero gaps.
* `import dyadic.chord_certificate` decides simultaneous edge caps
  and noncrossing chord floors on that face. `db.chord_best` gives
  an attained maximum when adding the target preserves noncrossing.
  `db.chord_exact` checks witnesses even for crossing requests
  covered by short arcs. See [geometry](../../spec/dyadic_chord_spec.sat)
  and [optimization](../../spec/dyadic_chord_solver_spec.sat).
