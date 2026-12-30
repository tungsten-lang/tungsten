# Equiangular Lines & Finite Frames (`import finite.*`, `graph47.*`, `simple.*`)

Optional prelude modules for finite sets, finite frames, pairing reductions, and equiangular line completion in dimension 47. Legacy `finite_*`, `graph47_*`, and `simple_*` import names also resolve transparently.

See [Prelude Index](../PRELUDE.md) for directory counts and axiom totals.

* `import finite.cover` glues fractions on any finite list of principal opens.
  Supply a partition of unity, denominators that are powers of their generators,
  and pairwise equality after restriction to each overlap. Then `by auto` proves
  that there is a unique global section. With packaged chart maps and restrictions,
  the proof needs only the cover and pairwise agreement. [Finite-cover examples](../../spec/finite_cover.sat)
* `import finite.range`: finite pigeonhole and injection rules.
  `nat.inj_bound m n f bound inj` proves `m ≤ n` for an injection from
  `[0, m)` into `[0, n)`. `nat.inj_bound_le` handles inclusive endpoints
  and pairwise-distinct values. `nat.pigeonhole` produces ordered inputs
  `x < y` with equal images when `n < m`; `nat.pigeonhole_le` handles
  inclusive endpoints. `nat.inj_bound_of_missing` strengthens the size bound
  to `m < n` when a value inside the target range is unused.
  `nat.surjective_of_injective` gives preimages for an injection on `[0, n)`,
  and `nat.unique_preimage` also proves uniqueness within that range.
* `import finite.biorthogonal` extends pairs of real row families
  with identity pairings. `import finite.pair_reconstruction` recovers
  the square case and proves a pairing formula on quotient spaces.
* `import finite.slice_normal` characterizes all shortest real tables
  with the three identity slices for q ≥ 2. `import finite.signed_simplex`
  proves the squared distances and the unique negative weight.
  `import finite.slice_support` gives the 3q lower bound without
  cancellation on the coefficients with two absent letters.
* `import finite.preorder_extrema` gives `fpo.least` and
  `fpo.greatest` on inhabited subsets of a finite total preorder.
  [Real brackets](../../prelude/finite/real_bracket.sat) find adjacent
  values around a target without sorting the sites.
* `import finite.kernel_vectors` finds independent vectors in a common
  kernel. `finite_coordinate_pivots` selects independent rows subject
  to a linear invariant. `finite_triangular_pairing` combines three
  biorthogonal families with one-sided orthogonality.
* `import finite.gram_inverse` reconstructs a dual system from a
  constant off-diagonal pairing. `import symmetric_frame_identity`
  applies this to weighted triangular coordinates. The [23-label
  construction](../../spec/matching_frame_23_spec.sat) realizes the exact
  simple term count 276. `sfm.beats_frame` narrows any further
  improvement in this family to sizes 24 through 30.
* `import simple.pairing_frame` handles four independent factors and
  two unrestricted correction matrices. At the triangular count,
  `sfm.symmetric_sides` forces symmetry and `sfm.normalized` gives
  two lists with unit off-diagonal pairing magnitudes. See the
  [rigidity tests](../../spec/simple_pairing_frame_spec.sat).
* `import simple.pairing_window` proves the converse, even for singular
  squared pairing matrices. `spn.criterion` reduces strict improvement
  on the 23-label score to seven dimensions. See the
  [variable diagonal example](../../spec/simple_pairing_window_spec.sat).
* `import simple.pairing_bases` gives disjoint bases outside any one
  index in dimension at least four. The [support bounds](../../prelude/symmetric_support_pivot.sat)
  and [basis exchange](../../prelude/finite/disjoint_bases.sat) also work
  separately. See [basis selection tests](../../spec/simple_pairing_bases_spec.sat).
* `import simple.rational_window` uses [subfield elimination](../../prelude/finite/subfield_solution.sat)
  and [completion of missing pairings](../../prelude/finite/pairing_transfer.sat).
  `spn.unique` proves that signs determine the diagonal from dimension
  four onward. `sfm.over_rat` gives rational formulas for rational
  multipliers. See the [boundary tests](../../spec/simple_rational_window_spec.sat).
* `import simple.parity_window` proves that at least r−k+2 diagonal
  entries are ratios of odd integers when k ≥ 4 and 2r = k(k+1).
  [Parity after projection](../../prelude/finite/parity_projection.sat)
  reserves two independent directions for a sign rectangle.
  `spn.diagonal_in` recovers entries in any subfield containing one.
  See [parity tests](../../spec/simple_parity_window_spec.sat).
* `import finite.walsh_compression` represents the parities of
  integral observations through real factors by a Walsh submatrix.
  An identity block modulo two with even cross entries reduces
  the required number of bits. See the [block test](../../spec/finite_walsh_compression_spec.sat).
* `import simple.walsh_listing` embeds a normalized sign pairing
  away from its exceptional coordinates and two anchors. The
  [support argument](../../prelude/simple/walsh_support.sat) forces
  distinct indices. See the [dimension-seven example](../../spec/simple_walsh_listing_spec.sat).
* `import finite.diagonal_rigidity` bounds the rank after arbitrary
  changes to the diagonal of a square submatrix of an orthogonal
  sign array. See [projection tests](../../spec/finite_diagonal_rigidity_spec.sat).
* `import simple.walsh_window` combines the rank and parity bounds.
  In dimension 26 at least 338 of 351 entries must be ratios of
  two odd integers. `spn.partial` also applies to a selection of
  distinct indices. See [cutoff tests](../../spec/simple_walsh_window_spec.sat).
* `import finite.dyadic_separation` gives finite precision Walsh
  approximations and a rank bound for diagonal changes detected
  modulo powers of two. [Examples](../../spec/finite_dyadic_separation_spec.sat)
  include restrictions to arbitrary row and column labels.
* `import simple.dyadic_window` proves the diagonal congruence bounds
  at every precision. [The seven cases](../../spec/simple_dyadic_window_spec.sat)
  include the 235 entries required modulo eight when k = 26 and
  thirteen entries are parity exceptions.
* `import simple.dyadic_certificate` checks all precisions for a finite
  list of signed fractions using odd quotients and sorted prefixes.
  See the [certificate tests](../../spec/simple_dyadic_screen_spec.sat).
* `import simple.walsh_optimum` restores the two different anchors
  as one more row and column. [The optimized projection bound](../../prelude/finite/diagonal_optimum.sat)
  gives a test in integer arithmetic. [Dimension six](../../prelude/simple/pairing_no_six.sat)
  requires at least 22 simple terms for a nonzero first multiplier.
  See the [tests](../../spec/simple_pairing_no_six_spec.sat).
* `import simple.pairing_no_five` keeps a constant column of the
  Walsh matrix and analyzes equality in the projection bound.
  [The trace contradiction](../../prelude/finite/sign_border_rank.sat)
  gives a lower bound of 16 simple terms in dimension five for a
  nonzero first multiplier. See the [tests](../../spec/simple_pairing_no_five_spec.sat).
* `import simple.pairing_small` classifies triangular sign pairings
  in dimensions two through seven. They exist exactly in dimensions
  two, three and seven. [Symmetric squares](../../prelude/finite/dot_square.sat)
  and [restriction to a hyperplane](../../prelude/finite/hyperplane_dot.sat)
  give [a spanning bound](../../prelude/simple/walsh_spanning.sat) in every
  dimension. This [rules out ten terms](../../prelude/simple/pairing_no_four.sat)
  in dimension four for a nonzero first multiplier.
  See the [tests](../../spec/simple_pairing_small_spec.sat).
* `import simple.pairing_positive` proves [rigidity](../../prelude/simple/pairing_positive.sat)
  of triangular sign pairings with all diagonal magnitudes above one
  for k ≥ 4. [Classification through dimension 46](../../prelude/simple/pairing_outer.sat)
  gives precisely dimensions 7 and 23 with arbitrary signs at
  magnitudes 3 and 5 respectively. See the [positive-gap tests](../../spec/simple_pairing_positive_spec.sat)
  and [prescribed diagonals](../../spec/simple_pairing_magnitude_spec.sat).
* `import simple.signed_positive` includes [Gram representations](../../prelude/finite/semidefinite_gram.sat)
  for positive semidefinite forms, [selected orthogonality](../../prelude/finite/selected_kernel.sat)
  and a [signed identity](../../prelude/simple/signed_balance.sat) valid
  even at zero total. See the [tests](../../spec/simple_signed_positive_spec.sat).
* `import simple.pairing_proper` combines [diagonal inertia](../../prelude/finite/diagonal_inertia.sat)
  with Walsh counts. For k ≥ 4 a nonuniform triangular sign pairing
  has at least k−1 diagonal magnitudes below one. In dimensions 24
  through 30 at least 12 of these entries are nonzero odd fractions,
  rising to 13 for k ≥ 27. [Partial samples](../../prelude/simple/pairing_partial.sat)
  can be checked in any order. See the [boundary tests](../../spec/simple_pairing_partial_spec.sat).
* `import simple.pairing_dyadic` [classifies dyadic diagonals](../../prelude/simple/pairing_dyadic.sat)
  for 4 ≤ k ≤ 46. Only dimensions 7 and 23 occur. The proof uses
  [odd denominators](../../prelude/finite/dyadic_unit.sat). See the
  [tests](../../spec/simple_pairing_dyadic_spec.sat).
* `import finite.running_count` [checks a table of partial counts](../../prelude/finite/running_count.sat)
  from the initial value and one increment per entry.
* `import finite.twisted_tests` gives [detecting sets](../../prelude/finite/twisted_tests.sat)
  for bilinear forms satisfying H(y,x) = H(Px,y). When I−P has rank d
  and nullity h, d(d−1)/2 alternating tests and h(h+1)/2 symmetric
  tests suffice. See the [dimension tests](../../spec/finite_twisted_tests_spec.sat).
* `import simple.mixed_dimension` [contracts the correction](../../prelude/simple/mixed_flattening.sat)
  against arbitrary matrices. This forces the rank of I−UV to be at
  most one or full for k ≥ 5. See the [tests](../../spec/simple_mixed_dimension_spec.sat).
* `import simple.mixed_uniform` uses [alternating forms](../../prelude/finite/alternating_rigidity.sat)
  to prove UV = −I in the full rank case, then forces equal squared
  diagonals. See the [tests](../../spec/simple_mixed_uniform_spec.sat).
* `import simple.mixed_exclusion` rules out the other case with
  [a generic vector](../../prelude/finite/generic_vector.sat) and a
  [dimension argument](../../prelude/simple/mixed_complement.sat) in three
  blocks. See the [tests](../../spec/simple_mixed_exclusion_spec.sat).
* `import simple.pairing_sample` [classifies partial assignments](../../prelude/simple/pairing_sample.sat)
  at any k ≥ 4. `import simple.score_optimal` proves
  [optimality](../../prelude/simple/score_optimal.sat) for arbitrary simple
  terms with a free correction product and at least one nonzero
  multiplier. See the [classification and score tests](../../spec/simple_pairing_minimum_spec.sat).
* `import finite.projection_gram` recovers a [Euclidean Gram representation](../../prelude/finite/projection_gram.sat)
  from the trace of a scaled projection. [Sign matrices](../../prelude/finite/sign_reconstruction.sat)
  with the required row products suffice for this construction in
  exactly k coordinates. See the [tests](../../spec/simple_pairing_euclidean_spec.sat).
* `import simple.pairing_graph` [reduces triangular existence](../../prelude/simple/pairing_graph.sat)
  to a strongly regular graph. The [graph conversion](../../prelude/finite/graph_projection.sat)
  works in both directions. See the [tests](../../spec/simple_pairing_graph_spec.sat).
* `import finite.graph_intersections` converts [fourth moments](../../prelude/finite/frame_fourth.sat)
  into common-neighbor counts for triples and quadruples. See the
  [shape tests](../../spec/finite_graph_intersections_spec.sat).
* `import graph47.local` uses [binary selection](../../prelude/finite/binary_listing.sat)
  to recover strongly regular graphs on common neighbors of both
  edges and nonedges. See the [tests](../../spec/graph47_local_spec.sat).
* `import graph47.extract` [extracts](../../prelude/graph47/extract.sat)
  960 subsets of size 66 from a graph on 1127 vertices.
  See the [intersection tests](../../spec/graph47_extract_spec.sat).
* `import graph47.reconstruction` uses [scaled projections](../../prelude/finite/regular_projector.sat)
  to [rebuild a frame](../../prelude/graph47/reconstruction.sat) from a
  compatible family. See the [tests](../../spec/graph47_reconstruction_spec.sat).
* `import finite.two_distance_bound` proves a [relative bound and equality conditions](../../prelude/finite/two_distance_bound.sat)
  for two inner products using a sum of squares.
  See the [tests](../../spec/finite_two_distance_bound_spec.sat).
* `import graph47.partition` bounds each part by 320 and forces
  [column frequencies and pair counts](../../prelude/graph47/balance.sat)
  at equality. See the [tests](../../spec/graph47_partition_spec.sat).
* `import graph47.table` [recovers the graph](../../prelude/graph47/seed.sat)
  from a single part and [certifies all rows](../../prelude/graph47/table.sat).
  See the [tests](../../spec/graph47_table_spec.sat).
* `import graph47.unlabelled` gives a [binary incidence criterion](../../prelude/graph47/unlabelled.sat)
  equivalent to the 47-dimensional frame, formula and partial
  assignment problems. See the [tests](../../spec/graph47_unlabelled_spec.sat).
* `import graph47.decoder` uses [row interpolation](../../prelude/finite/row_interpolation.sat)
  to [recover blocks](../../prelude/graph47/decoder.sat) from at most
  44 columns for a fixed graph. See the [tests](../../spec/graph47_decoder_spec.sat).
* `import graph47.cross` uses [centroid and frame identities](../../prelude/finite/tight_codes.sat)
  to recover a [strongly regular graph on each class](../../prelude/graph47/row_graph.sat)
  and [counts across classes](../../prelude/graph47/cross.sat).
  See the [tests](../../spec/graph47_cross_spec.sat).
* `import graph47.dual_table` proves an [inverse encoding](../../prelude/graph47/duality.sat)
  by subsets of 176 rows and an [equivalent three-table criterion](../../prelude/graph47/dual_table.sat).
  See the [tests](../../spec/graph47_dual_table_spec.sat).
* `import finite.rank_one_recovery` proves [fourth-moment symmetry](../../prelude/finite/symmetric_moments.sat)
  for a normalized basis of symmetric matrices. If all but one
  are dyads, the [last member](../../prelude/finite/rank_one_recovery.sat)
  is a dyad when it has positive trace. See the [tests](../../spec/finite_rank_one_recovery_spec.sat).
* `import finite.frame_extension_tests` [completes](../../prelude/finite/equiangular_completion.sat)
  an equiangular family one line below the triangular count at the
  specified angle and [proves uniqueness up to sign](../../prelude/finite/frame_extension_tests.sat).
  See the [planar example](../../spec/finite_frame_extension_tests_spec.sat).
* `import simple.pairing_one_short` [transfers](../../prelude/simple/pairing_one_short.sat)
  completion to partial diagonal assignments and classifies
  dimensions 4 through 46. See the [tests](../../spec/simple_pairing_one_short_spec.sat).
* `import graph47.missing_block` uses a [single test vector](../../prelude/graph47/probe.sat)
  to recover the [missing 66-subset](../../prelude/graph47/missing_block.sat)
  in a 959-row family. See the [tests](../../spec/graph47_missing_block_spec.sat).
* `import graph47.unique_completion` proves that the [last row and class](../../prelude/graph47/unique_completion.sat)
  of a table are uniquely determined by the others. See the [tests](../../spec/graph47_unique_completion_spec.sat).
* `import graph47.ordered_table` gives an [equivalent 959-row criterion](../../prelude/graph47/ordered_table.sat)
  with a fixed class order. See the [tests](../../spec/graph47_ordered_table_spec.sat).
* `import finite.cross_recovery` [reconstructs a matrix](../../prelude/finite/cross_recovery.sat)
  of k-coordinate pairings by at most k steps of adaptive cross
  interpolation. See the [finite examples](../../spec/finite_cross_recovery_spec.sat).
* `import finite.cross_count` [counts the distinct entries](../../prelude/finite/cross_count.sat)
  read at valid pivots. See the [tests](../../spec/finite_cross_count_spec.sat).
* `import graph47.sparse_table` [recovers the full incidence table](../../prelude/graph47/sparse_table.sat)
  from at most 47,520 binary entries and 44 pairs of indices.
  See the [tests](../../spec/graph47_sparse_table_spec.sat).
* `import finite.symmetric_kernel` constructs a [symmetric matrix](../../prelude/finite/symmetric_kernel.sat)
  with prescribed positive squared norm perpendicular to fewer than
  k(k+1)/2 symmetric tests. [Tests](../../spec/finite_symmetric_kernel_spec.sat)
* `import finite.symmetric_extension` [completes the matrix simplex](../../prelude/finite/symmetric_extension.sat)
  with any number of missing slots. [Tests](../../spec/finite_symmetric_extension_spec.sat)
* `import finite.pair_factorization` [recovers two outer products](../../prelude/finite/pair_factorization.sat)
  from a crossing identity and a common test vector.
  [Tests](../../spec/finite_pair_factorization_spec.sat)
* `import finite.equiangular_pair` proves [two-line completion](../../prelude/finite/equiangular_pair.sat)
  at the prescribed angle. [Examples](../../spec/finite_equiangular_pair_spec.sat)
* `import finite.projected_welch` bounds the [loss of an annihilating projection](../../prelude/finite/projected_welch.sat)
  by the trace and frame potential. [Tests](../../spec/finite_projected_welch_spec.sat)
* `import finite.signed_support` bounds the [number of terms](../../prelude/finite/signed_support.sat)
  in a signed expansion of a rank-one quadratic form on equiangular
  lines. [Tests](../../spec/finite_signed_support_spec.sat)
* `import finite.frame_distance` proves how many [angle tests](../../prelude/finite/frame_distance.sat)
  an outside line must fail. The [planar example](../../spec/finite_frame_distance_spec.sat)
  attains the bound.
* `import finite.frame_rigidity` [recovers all omitted lines](../../prelude/finite/frame_rigidity.sat)
  in a maximal frame after up to k deletions, or k+1 for odd k.
  This gives uniqueness for two-line completion. [Tests](../../spec/finite_frame_rigidity_spec.sat)
* `import simple.pairing_two_short` [transfers the equivalence](../../prelude/simple/pairing_two_short.sat)
  to partial diagonals and gives the classification through dimension 46.
  [Tests](../../spec/simple_pairing_two_short_spec.sat)
* `import graph47.read_block` uses a [Gram relation](../../prelude/finite/gram_relation.sat)
  to recover the block equations from local pairings. [Tests](../../spec/graph47_read_block_spec.sat)
* `import graph47.read_row` [reads the class and block](../../prelude/graph47/read_row.sat)
  from a vector satisfying the probe bound. [Tests](../../spec/graph47_read_row_spec.sat)
* `import graph47.pair_completion` [extends 958 rows](../../prelude/graph47/pair_completion.sat)
  while preserving their graph, order and labels. [Tests](../../spec/graph47_pair_completion_spec.sat)
* `import graph47.forced_rows` proves [which individual rows fit](../../prelude/graph47/forced_rows.sat)
  a completable prefix of length at least 912. [Tests](../../spec/graph47_forced_rows_spec.sat)
* `import graph47.prefix_test` gives a [candidate count and conflict test](../../prelude/graph47/prefix_test.sat)
  for a fixed prefix. [Tests](../../spec/graph47_prefix_test_spec.sat)
* `import graph47.prefix_sample` [samples a 912-row prefix](../../prelude/graph47/prefix_sample.sat)
  in at most 45,452 binary entries and 44 pivot pairs. The test
  still quantifies over every compatible row. [Tests](../../spec/graph47_prefix_sample_spec.sat)
* `import finite.moment_rank` proves a [trace test](../../prelude/finite/trace_rank.sat) for full rank and solves for arbitrary
  [row pairings](../../prelude/finite/moment_rank.sat) from the first two moments.
  [Tests](../../spec/finite_moment_rank_spec.sat)
* `import finite.common_signs` extracts a [common sign functional](../../prelude/finite/common_signs.sat) for commuting
  isometries specified by their mixed Gram matrices.
  [Tests](../../spec/finite_common_signs_spec.sat)
* `import finite.crossing_signs` contracts a [symmetric matrix family](../../prelude/finite/matrix_contraction.sat) and proves
  [the sign equations](../../prelude/finite/crossing_signs.sat) from the fourth moment.
  [Tests](../../spec/finite_crossing_signs_spec.sat)
* `import finite.crossing_factor` recovers a [rank-one form](../../prelude/finite/crossing_factor.sat) from a normalized
  common sign functional on spanning tests.
  [Tests](../../spec/finite_crossing_factor_spec.sat)
* `import finite.crossing_tail` computes the [contraction moments](../../prelude/finite/crossing_moments.sat) and
  [extracts a vector](../../prelude/finite/crossing_tail.sat) from the remaining matrices.
  [Tests](../../spec/finite_crossing_tail_spec.sat)
* `import finite.frame_insertion` inserts [one more line](../../prelude/finite/frame_insertion.sat) when l+1 lines are missing,
  l² < k+2 and k ≥ 3.
  [Tests](../../spec/finite_frame_insertion_spec.sat)
* `import finite.equiangular_triple` proves [completion in that range](../../prelude/finite/frame_completion.sat) and treats
  [three missing lines](../../prelude/finite/equiangular_triple.sat) including the empty planar input.
  [Tests](../../spec/finite_equiangular_triple_spec.sat)
* `import simple.pairing_many` transfers [shorter lists](../../prelude/simple/pairing_many.sat) to sign pairings
  and classifies the dimensions from 4 through 46.
  [Tests](../../spec/simple_pairing_many_spec.sat)
* `import finite.frame_probe` finds a [missing vector](../../prelude/finite/frame_probe.sat) at or below the
  residual average squared pairing with a probe.
  [Tests](../../spec/finite_frame_probe_spec.sat)
* `import graph47.seven_rows` proves [953-row completion](../../prelude/graph47/seven_rows.sat) with the graph,
  blocks and class labels preserved.
  [Tests](../../spec/graph47_seven_rows_spec.sat)
* `import graph47.greedy` proves [row exchange](../../prelude/graph47/row_exchange.sat) and [correctness of any greedy run](../../prelude/graph47/greedy.sat)
  starting at 912 through 953 rows.
  [Tests](../../spec/graph47_greedy_spec.sat)
* `import graph47.candidate_bound` reduces the [candidate count](../../prelude/graph47/candidate_bound.sat) to 41
  for a 912-row prefix with no conflicts.
  [Tests](../../spec/graph47_candidate_bound_spec.sat)
* `import graph47.short_sample` recognizes [ordered tables](../../prelude/graph47/short_tables.sat) from length 953
  and [samples one](../../prelude/graph47/short_sample.sat) using at most 47,256 bits plus 44 pivot pairs.
  [Tests](../../spec/graph47_short_sample_spec.sat)
* `import graph47.sample_run` checks [a greedy run on a reconstructed prefix](../../prelude/graph47/sample_run.sat).
  An early stop requires proof that no block fits.
  [Tests](../../spec/graph47_sample_run_spec.sat)
* `import finite.residual_solve` tests [residual energy](../../prelude/finite/residual_energy.sat)
  and [solves the contracted system](../../prelude/finite/residual_solve.sat) with extra rows.
  [Tests](../../spec/finite_residual_solve_spec.sat)
* `import finite.residual_completion` [inserts a line](../../prelude/finite/residual_insert.sat)
  and [completes and recognizes the missing lines](../../prelude/finite/residual_completion.sat)
  for any residual of rank equal to the number of vacancies.
  [Tests](../../spec/finite_residual_completion_spec.sat)
* `import finite.residual_selection` [moves a basis to the end](../../prelude/finite/basis_suffix.sat)
  and [selects prefixes that pass the test](../../prelude/finite/residual_selection.sat).
  [Tests](../../spec/finite_residual_selection_spec.sat)
* `import finite.fano_frame` exhibits [two orderings in dimension seven](../../prelude/finite/fano_frame.sat).
  One leaves a basis. In the other, the last four lines span only three coordinates.
  [Tests](../../spec/finite_fano_frame_spec.sat)
* `import simple.pairing_basis` reduces [existence and diagonal samples](../../prelude/simple/pairing_basis.sat)
  to a list of k(k−1)/2 vectors and the residual rank test.
  [Tests](../../spec/simple_pairing_basis_spec.sat)
* `import finite.gram_shift` proves [the upper frame bound](../../prelude/finite/residual_bound.sat)
  and [strictness by an invertible Gram shift](../../prelude/finite/gram_shift.sat).
  [Tests](../../spec/finite_gram_shift_spec.sat)
* `import graph47.gram` computes [all Gram entries](../../prelude/graph47/gram.sat)
  and certifies [completion for a supplied family](../../prelude/graph47/residual_rows.sat).
  [Tests](../../spec/graph47_gram_spec.sat)
* `import finite.affine_basis` proves [affine span for centered tight frames](../../prelude/finite/affine_basis.sat).
  [Tests](../../spec/finite_affine_basis_spec.sat)
* `import graph47.basis_order` [selects a basis from three classes](../../prelude/graph47/basis.sat)
  and [moves it to the suffix](../../prelude/graph47/basis_order.sat).
  [Tests](../../spec/graph47_basis_order_spec.sat)
* `import graph47.rank_table` [recovers the graph](../../prelude/graph47/rank_check.sat)
  and [tests 913 rows](../../prelude/graph47/rank_table.sat) by the shifted Gram matrix.
  [Tests](../../spec/graph47_rank_table_spec.sat)
* `import graph47.rank_sample` [samples these rows](../../prelude/graph47/rank_sample.sat)
  with 45,496 bits and at most 44 pivot pairs.
  [Tests](../../spec/graph47_rank_sample_spec.sat)
* `import finite.binary_staircase` [splits a binary table](../../prelude/finite/binary_split.sat)
  and [selects rows with triangular signed tests](../../prelude/finite/binary_staircase.sat).
  [Tests](../../spec/finite_binary_staircase_spec.sat)
* `import finite.binary_recovery` [decodes selected rows](../../prelude/finite/binary_recovery.sat)
  by subtracting signed moments of the rows already known.
  [Tests](../../spec/finite_binary_recovery_spec.sat)
* `import graph47.class_moments` [chooses two sequences of tests](../../prelude/graph47/class_pivots.sat)
  and [recovers the graph and pair counts](../../prelude/graph47/class_moments.sat).
  [Tests](../../spec/graph47_class_moments_spec.sat)
* `import graph47.short_code` [decodes 18 rows](../../prelude/graph47/decode.sat)
  and [tests the resulting table](../../prelude/graph47/short_code.sat).
  [Tests](../../spec/graph47_short_code_spec.sat)
* `import graph47.compact_sample` proves [the 895-row equivalence](../../prelude/graph47/compact_sample.sat)
  and accounts for up to 45,664 bits including the pivot and signed column indices.
  [Tests](../../spec/graph47_compact_sample_spec.sat)
* `import finite.normal_triangle` [compares normals](../../prelude/finite/normal_pair.sat)
  and [detects dependence in a conflicting triangle](../../prelude/finite/normal_triangle.sat).
  [Tests](../../spec/finite_normal_triangle_spec.sat)
* `import finite.normal_coherence` [checks symmetric evaluations](../../prelude/finite/normal_tests.sat)
  and [proves compatibility of the signs](../../prelude/finite/normal_coherence.sat).
  [Tests](../../spec/finite_normal_coherence_spec.sat)
* `import finite.normal_orientation` [chooses three anchors](../../prelude/finite/normal_anchors.sat)
  and [orients all normals](../../prelude/finite/normal_orientation.sat).
  [Tests](../../spec/finite_normal_orientation_spec.sat)
* `import finite.normal_extension` [extends the maps by one coordinate and extracts common signs](../../prelude/finite/normal_extension.sat).
  [Tests](../../spec/finite_normal_extension_spec.sat)
* `import finite.trace_normal` [repairs a singular system](../../prelude/finite/trace_repair.sat)
  and [projects onto the image using two trace moments](../../prelude/finite/trace_normal.sat).
  [Tests](../../spec/finite_trace_normal_spec.sat)
* `import finite.normal_moments` [obtains a rank-one factor](../../prelude/finite/normal_factor.sat)
  and [bounds the dimension lost under contraction](../../prelude/finite/normal_moments.sat).
  [Tests](../../spec/finite_normal_moments_spec.sat)
* `import finite.normal_completion` [inserts one line](../../prelude/finite/normal_insert.sat)
  and [completes and recognizes the missing lines when (d−2)(d−1) < 2(k+2) and d ≤ k](../../prelude/finite/normal_completion.sat).
  [Tests](../../spec/finite_normal_completion_spec.sat)
* `import finite.normal_stack` [solves a detecting system with one excess row](../../prelude/finite/normal_stack.sat).
  [Tests](../../spec/finite_normal_stack_spec.sat)
* `import finite.normal_ranked` [tests rank at least d−1](../../prelude/finite/normal_residual.sat)
  and [allows k+1 vacancies with nonsingular residual](../../prelude/finite/normal_ranked.sat).
  [Tests](../../spec/finite_normal_ranked_spec.sat)
* `import simple.pairing_normal` [gives the angular and residual criteria for diagonal samples](../../prelude/simple/pairing_normal.sat).
  [Tests](../../spec/simple_pairing_normal_spec.sat)
* `import graph47.eleven_rows` [passes from frames to blocks](../../prelude/graph47/normal_rows.sat)
  and [completes 949 valid rows](../../prelude/graph47/eleven_rows.sat).
  [Tests](../../spec/graph47_eleven_rows_spec.sat)
* `import graph47.earlier_stop` [decides completion in at most 37 insertions from 912 rows](../../prelude/graph47/earlier_stop.sat).
  [Tests](../../spec/graph47_earlier_stop_spec.sat)
* `import graph47.eleven_sample` [samples 949 rows with at most 47,080 incidences](../../prelude/graph47/eleven_sample.sat).
  [Tests](../../spec/graph47_eleven_sample_spec.sat)
* `import graph47.normal_table` [completes 912 rows in the basis order using a shifted Gram test](../../prelude/graph47/normal_table.sat).
  [Tests](../../spec/graph47_normal_table_spec.sat)
* `import graph47.shorter_code` [restricts the decoder](../../prelude/graph47/decode_prefix.sat)
  and [checks a code with 894 retained rows](../../prelude/graph47/shorter_code.sat).
  [Tests](../../spec/graph47_shorter_code_spec.sat)
* `import graph47.normal_sample` [bounds the sampled input by 45,620 bits including indices](../../prelude/graph47/normal_sample.sat).
  [Tests](../../spec/graph47_normal_sample_spec.sat)
* `import finite.plane_action` [constructs the self-adjoint swap and extends the actions of each contraction](../../prelude/finite/plane_action.sat).
  [finite_plane_swap](../../prelude/finite/plane_swap.sat) [Tests](../../spec/finite_plane_action_spec.sat)
* `import finite.plane_model` [proves the commutator identities and constructs the two spanning copies](../../prelude/finite/plane_model.sat).
  [finite_plane_commutator](../../prelude/finite/plane_commutator.sat) [Tests](../../spec/finite_plane_model_spec.sat)
* `import finite.plane_alternation` [detects central directions by testing the two normal planes](../../prelude/finite/plane_alternation.sat).
  [finite_plane_center](../../prelude/finite/plane_center.sat) [Tests](../../spec/finite_plane_alternation_spec.sat)
* `import finite.plane_seed` [finds a nonzero commuting image from four scalar equations](../../prelude/finite/plane_seed.sat).
  [finite_plane_kernel](../../prelude/finite/plane_kernel.sat) [Tests](../../spec/finite_plane_seed_spec.sat)
* `import finite.plane_extraction` [extracts common signs on that image](../../prelude/finite/plane_extraction.sat).
  [finite_plane_involution](../../prelude/finite/plane_involution.sat) [finite_plane_signs](../../prelude/finite/plane_signs.sat) [Tests](../../spec/finite_plane_extraction_spec.sat)
* `import finite.plane_width` [proves a rank lower bound from a cover by two extra directions](../../prelude/finite/plane_width.sat).
  [finite_plane_cover](../../prelude/finite/plane_cover.sat) [Tests](../../spec/finite_plane_width_spec.sat)
* `import finite.plane_moments` [solves the Gram system after at most two rank-one corrections](../../prelude/finite/plane_moments.sat).
  [finite_plane_trace](../../prelude/finite/plane_trace.sat) [Tests](../../spec/finite_plane_moments_spec.sat)
* `import finite.plane_pair` [finds two contractions whose images span](../../prelude/finite/plane_pair.sat).
  [finite_plane_overlap](../../prelude/finite/plane_overlap.sat) [Tests](../../spec/finite_plane_pair_spec.sat)
* `import finite.plane_dimension` [separates the two-direction case from the single-normal case](../../prelude/finite/plane_dimension.sat).
  [finite_plane_stack](../../prelude/finite/plane_stack.sat) [Tests](../../spec/finite_plane_dimension_spec.sat)
* `import finite.plane_factor` [extracts a rank-one form from the crossing identity](../../prelude/finite/plane_factor.sat).
  [finite_plane_detection](../../prelude/finite/plane_detection.sat) [Tests](../../spec/finite_plane_factor_spec.sat)
* `import finite.plane_completion` [proves completion and recognition through fourteen vacancies at dimension 47](../../prelude/finite/plane_completion.sat).
  [finite_plane_insert](../../prelude/finite/plane_insert.sat) [Tests](../../spec/finite_plane_completion_spec.sat)
* `import finite.plane_ranked` [extends the residual criterion to k+2 missing lines](../../prelude/finite/plane_ranked.sat).
  [finite_plane_residual](../../prelude/finite/plane_residual.sat) [Tests](../../spec/finite_plane_ranked_spec.sat)
* `import simple.pairing_plane` [gives both shortened list criteria for sampled signs](../../prelude/simple/pairing_plane.sat).
  [Tests](../../spec/simple_pairing_plane_spec.sat)
* `import graph47.fourteen_rows` [completes a compatible family of 946 rows](../../prelude/graph47/fourteen_rows.sat).
  [Tests](../../spec/graph47_fourteen_rows_spec.sat)
* `import graph47.plane_stop` [reduces a run from 912 rows to at most 34 successful choices](../../prelude/graph47/plane_stop.sat).
  [Tests](../../spec/graph47_plane_stop_spec.sat)
* `import graph47.fourteen_sample` [samples a 946-row table with at most 46,948 incidence bits](../../prelude/graph47/fourteen_sample.sat).
  [Tests](../../spec/graph47_fourteen_sample_spec.sat)
* `import graph47.plane_table` [completes 911 rows in basis order with a shifted Gram test](../../prelude/graph47/plane_table.sat).
  [graph47_plane_rows](../../prelude/graph47/plane_rows.sat) [Tests](../../spec/graph47_plane_table_spec.sat)
* `import graph47.plane_code` [recovers 18 rows from 893 retained rows and signed indices](../../prelude/graph47/plane_code.sat).
  [graph47_plane_prefix](../../prelude/graph47/plane_prefix.sat) [Tests](../../spec/graph47_plane_code_spec.sat)
* `import graph47.plane_sample` [bounds the entire sample by 45,576 bits including indices](../../prelude/graph47/plane_sample.sat).
  [Tests](../../spec/graph47_plane_sample_spec.sat)
* `import finite.mixed_compression` [reduces a mixed product family to scalar equations bounded by its output dimension](../../prelude/finite/mixed_compression.sat).
  [finite_output_rank](../../prelude/finite/output_rank.sat) [finite_mixed_pivot](../../prelude/finite/mixed_pivot.sat) [Tests](../../spec/finite_mixed_compression_spec.sat)
* `import finite.central_family` [confines central actions on commutators to the perpendicular of the common image](../../prelude/finite/central_family.sat).
  [finite_common_image](../../prelude/finite/common_image.sat) [Tests](../../spec/finite_central_family_spec.sat)
* `import finite.central_signs` [extracts common signs when two spanning images overlap in more than half the target](../../prelude/finite/central_signs.sat).
  [finite_central_seed](../../prelude/finite/central_seed.sat) [Tests](../../spec/finite_central_signs_spec.sat)
* `import finite.trace_codimension` [constructs image equations from two spectral moments at arbitrary codimension](../../prelude/finite/trace_codimension.sat).
  [finite_trace_lift](../../prelude/finite/trace_lift.sat) [Tests](../../spec/finite_trace_codimension_spec.sat)
* `import finite.common_factor` [extracts a rank-one form using the common image criterion](../../prelude/finite/common_factor.sat).
  [Tests](../../spec/finite_common_factor_spec.sat)
* `import finite.anchor_rank` [converts the two-anchor test to full column rank in symmetric coordinates](../../prelude/finite/anchor_rank.sat).
  [finite_anchor_test](../../prelude/finite/anchor_test.sat) [finite_anchor_coordinates](../../prelude/finite/anchor_coordinates.sat) [finite_anchor_matrix](../../prelude/finite/anchor_matrix.sat) [Tests](../../spec/finite_anchor_rank_spec.sat)
* `import finite.anchor_insert` [inserts a line and propagates the same anchors](../../prelude/finite/anchor_insert.sat).
  [finite_anchor_extraction](../../prelude/finite/anchor_extraction.sat) [Tests](../../spec/finite_anchor_insert_spec.sat)
* `import finite.anchor_threshold` [proves completion and recognition up to eighteen vacancies at dimension 47 with the anchor test](../../prelude/finite/anchor_threshold.sat).
  [finite_anchor_completion](../../prelude/finite/anchor_completion.sat) [Tests](../../spec/finite_anchor_threshold_spec.sat)
* `import finite.stack_codimension` [bounds the codimension of a block in a detecting stack](../../prelude/finite/stack_codimension.sat).
  [Tests](../../spec/finite_stack_codimension_spec.sat)
* `import finite.anchor_ranked` [combines the anchors with residual rank for a longer completion](../../prelude/finite/anchor_ranked.sat).
  [finite_anchor_residual](../../prelude/finite/anchor_residual.sat) [Tests](../../spec/finite_anchor_ranked_spec.sat)
* `import finite.anchor_basis` [finds two anchors when a prefix has a nonsingular residual and k vacancies](../../prelude/finite/anchor_basis.sat).
  [finite_anchor_dual](../../prelude/finite/anchor_dual.sat) [finite_anchor_annihilator](../../prelude/finite/anchor_annihilator.sat) [finite_anchor_line](../../prelude/finite/anchor_line.sat) [Tests](../../spec/finite_anchor_basis_spec.sat)
* `import finite.anchor_removal` [bounds the number of indispensable non-anchor rows](../../prelude/finite/anchor_removal.sat).
  [finite_anchor_normals](../../prelude/finite/anchor_normals.sat) [finite_anchor_probes](../../prelude/finite/anchor_probes.sat) [finite_anchor_essential](../../prelude/finite/anchor_essential.sat) [Tests](../../spec/finite_anchor_removal_spec.sat)
* `import finite.anchor_selection` [selects a shorter prefix of a full frame while preserving both rank tests](../../prelude/finite/anchor_selection.sat).
  [finite_anchor_swap](../../prelude/finite/anchor_swap.sat) [Tests](../../spec/finite_anchor_selection_spec.sat)
* `import simple.pairing_anchor_rank` [gives the 1,110-row and 1,077-row equivalences at dimension 47](../../prelude/simple/pairing_anchor_rank.sat).
  [simple_pairing_anchors](../../prelude/simple/pairing_anchors.sat) [Tests](../../spec/simple_pairing_anchor_rank_spec.sat)
* `import finite.parallel_projection` [constructs normal projections of equal rank for a family with equal column Grams](../../prelude/finite/parallel_projection.sat).
  [finite_parallel_cut](../../prelude/finite/parallel_cut.sat) [Tests](../../spec/finite_parallel_projection_spec.sat)
* `import finite.normal_dimension` [certifies the overlap of two projections with a common normal and the dimension cost of a failed two-vector extension](../../prelude/finite/normal_dimension.sat).
  [finite_normal_projection](../../prelude/finite/normal_projection.sat) [Tests](../../spec/finite_normal_dimension_spec.sat)
* `import finite.normal_overlap` [bounds the average overlap of rank-three projections by a moment inequality](../../prelude/finite/normal_overlap.sat).
  [finite_normal_variance](../../prelude/finite/normal_variance.sat) [finite_normal_average](../../prelude/finite/normal_average.sat) [Tests](../../spec/finite_normal_overlap_spec.sat)
* `import finite.crossing_cubic` [transports a third-moment estimate across a family of symmetric contractions](../../prelude/finite/crossing_cubic.sat).
  [finite_gram_cubic](../../prelude/finite/gram_cubic.sat) [Tests](../../spec/finite_crossing_cubic_spec.sat)
* `import finite.gram_transport` [bounds the correlation of centered probes with the row Grams](../../prelude/finite/gram_transport.sat).
  [finite_centered_contraction](../../prelude/finite/centered_contraction.sat) [Tests](../../spec/finite_gram_transport_spec.sat)
* `import finite.overlap_pair` [selects a spanning pair and counts at least 25,001 ordered pairs in the three-normal case](../../prelude/finite/overlap_pair.sat).
  [finite_overlap_count](../../prelude/finite/overlap_count.sat) [Tests](../../spec/finite_overlap_pair_spec.sat)
* `import finite.fifteen_completion` [completes 1,113 equiangular lines in dimension 47 and recognizes all 15 omitted lines up to sign](../../prelude/finite/fifteen_completion.sat).
  [finite_overlap_extraction](../../prelude/finite/overlap_extraction.sat) [finite_overlap_restore](../../prelude/finite/overlap_restore.sat) [Tests](../../spec/finite_fifteen_completion_spec.sat)
* `import simple.pairing_fifteen` [equates existence at dimension 47 with the 1,113-line test without additional rank hypotheses](../../prelude/simple/pairing_fifteen.sat).
  [Tests](../../spec/simple_pairing_fifteen_spec.sat)
* `import graph47.cutoff_run` [transports any certified table threshold to greedy continuation and supply tests](../../prelude/graph47/cutoff_run.sat).
  [graph47_cutoff](../../prelude/graph47/cutoff.sat) [Tests](../../spec/graph47_cutoff_run_spec.sat)
* `import graph47.fifteen_sample` [reduces the table to 945 rows or 33 further choices from a 912-row prefix](../../prelude/graph47/fifteen_sample.sat).
  [graph47_fifteen_rows](../../prelude/graph47/fifteen_rows.sat) [Tests](../../spec/graph47_fifteen_sample_spec.sat)
* `import finite.thin_pair` [finds a pair with a one-dimensional common normal space](../../prelude/finite/thin_pair.sat).
  [finite_normal_pivots](../../prelude/finite/normal_pivots.sat) [Tests](../../spec/finite_thin_pair_spec.sat)
* `import finite.product_probes` [recovers symmetric products vanishing on the old rows from the remaining matrices](../../prelude/finite/product_probes.sat).
  [finite_quadratic_suffix](../../prelude/finite/quadratic_suffix.sat) [Tests](../../spec/finite_product_probes_spec.sat)
* `import finite.normal_switch` [transfers a normal measurement between three images](../../prelude/finite/normal_switch.sat).
  [finite_normal_incidence](../../prelude/finite/normal_incidence.sat) [Tests](../../spec/finite_normal_switch_spec.sat)
* `import finite.normal_tetrahedron` [builds four tests with a common normal on each edge detecting its opposite edge](../../prelude/finite/normal_tetrahedron.sat).
  [finite_normal_edges](../../prelude/finite/normal_edges.sat) [finite_transverse_triangle](../../prelude/finite/transverse_triangle.sat) [Tests](../../spec/finite_normal_tetrahedron_spec.sat)
* `import finite.six_equations` [confines the normal spaces of all tests using six equations](../../prelude/finite/six_equations.sat).
  [finite_normal_faces](../../prelude/finite/normal_faces.sat) [finite_normal_capture](../../prelude/finite/normal_capture.sat) [Tests](../../spec/finite_six_equations_spec.sat)
* `import finite.projection_cost` [bounds the cost of a shared projection by expanding a squared norm](../../prelude/finite/projection_cost.sat).
  [finite_projection_support](../../prelude/finite/projection_support.sat) [Tests](../../spec/finite_projection_cost_spec.sat)
* `import finite.contraction_energy` [bounds projected Gram energy from below by testing the rows of a projection](../../prelude/finite/contraction_energy.sat).
  [finite_projected_energy](../../prelude/finite/projected_energy.sat) [Tests](../../spec/finite_contraction_energy_spec.sat)
* `import finite.sixteen_restore` [forces a spanning pair and inserts one line with sixteen missing](../../prelude/finite/sixteen_restore.sat).
  [finite_sixteen_pair](../../prelude/finite/sixteen_pair.sat) [finite_sixteen_extraction](../../prelude/finite/sixteen_extraction.sat) [Tests](../../spec/finite_sixteen_restore_spec.sat)
* `import finite.sixteen_completion` [extends every 1,112–1,128 line prefix in dimension 47 at absolute cosine 1/7 and recognizes the missing lines](../../prelude/finite/sixteen_completion.sat).
  [finite_completion_cutoff](../../prelude/finite/completion_cutoff.sat) [Tests](../../spec/finite_sixteen_completion_spec.sat)
* `import simple.pairing_sixteen` [reduces the full list criterion to 1,112 lines](../../prelude/simple/pairing_sixteen.sat).
  [Tests](../../spec/simple_pairing_sixteen_spec.sat)
* `import graph47.sixteen_sample` [reduces the table to 944 rows or 32 further choices from a 912-row prefix](../../prelude/graph47/sixteen_sample.sat).
  [graph47_frame_cutoff](../../prelude/graph47/frame_cutoff.sat) [Tests](../../spec/graph47_sixteen_sample_spec.sat)
* `import finite.supported_inverse` gives an inverse on the image of a symmetric matrix and an integer rank. [Tests](../../spec/finite_supported_inverse_spec.sat)
* `import finite.image_projector` constructs the projector onto the image of a rectangular matrix and bounds its codimension. [Tests](../../spec/finite_image_projector_spec.sat)
* `import finite.centered_bessel` bounds variation of the inverse measurements on a matrix simplex. [Tests](../../spec/finite_centered_bessel_spec.sat)
* `import finite.crossed_energy` evaluates the squared norm of a matrix contraction by crossing. [Tests](../../spec/finite_crossed_energy_spec.sat)
* `import finite.prefix_weights` recovers symmetric matrices from measurements on a prefix with constant tail. [Tests](../../spec/finite_prefix_weights_spec.sat)
* `import finite.quadratic_trace` computes the squared norm of the matrix reproducing projected quadratic measurements. [Tests](../../spec/finite_quadratic_trace_spec.sat)
* `import finite.overlap_kernel` turns a shared normal into a lower bound on the overlap of two image projectors. [Tests](../../spec/finite_overlap_kernel_spec.sat)
* `import finite.projector_obstruction` rules out a nonnegative kernel using weighted sums. [Tests](../../spec/finite_projector_obstruction_spec.sat)
* `import finite.seventeen_restore` rules out the rank-13 obstruction and inserts a line with seventeen missing. [Tests](../../spec/finite_seventeen_restore_spec.sat)
* `import finite.seventeen_completion` extends any 1,111–1,128 lines in dimension 47 at absolute cosine 1/7 and recognizes all omitted lines up to sign. [Tests](../../spec/finite_seventeen_completion_spec.sat)
* `import simple.pairing_seventeen` reduces the list criterion to 1,111 lines. [Tests](../../spec/simple_pairing_seventeen_spec.sat)
* `import graph47.seventeen_sample` uses 943 rows or 31 more choices from a valid 912-row prefix. [Tests](../../spec/graph47_seventeen_sample_spec.sat)
* `import finite.normal_pencil` bounds the overlap of orthogonal projectors by [weighted variance](../../prelude/finite/normal_pencil.sat). [Tests](../../spec/finite_normal_pencil_spec.sat)
* `import finite.normal_profile` derives [trace and overlap bounds](../../prelude/finite/normal_profile.sat) using [exact weights](../../prelude/finite/supported_weights.sat) from a matrix simplex. [Tests](../../spec/finite_normal_profile_spec.sat)
* `import finite.variance_completion` [completes d vacancies](../../prelude/finite/variance_completion.sat) for k ≥ 32, d < k and 3d(d−1) < 16(k+1). [Tests](../../spec/finite_variance_completion_spec.sat)
* `import finite.thin_witness` [finds two images with one common normal direction](../../prelude/finite/thin_witness.sat) by [subtracting a shared unit direction](../../prelude/finite/projector_peeling.sat). [Tests](../../spec/finite_thin_witness_spec.sat)
* `import finite.thin_kernel` proves [vanishing on one signed kernel](../../prelude/finite/thin_kernel.sat) for paired maps with one common normal. [Tests](../../spec/finite_thin_kernel_spec.sat)
* `import finite.eighteen_obstruction` gives [necessary conditions for failure](../../prelude/finite/eighteen_obstruction.sat) of completion from 1,110 lines in dimension 47. [Tests](../../spec/finite_eighteen_obstruction_spec.sat)
* `import finite.eighteen_action` [represents the tests on the signed image](../../prelude/finite/eighteen_action.sat). The operators [commute](../../prelude/finite/signed_commutation.sat) and [square to the identity](../../prelude/finite/signed_involution.sat) on the signed kernel. [Tests](../../spec/finite_eighteen_action_spec.sat)
* `import finite.skew_compression` [compresses scalar tests for a family of skew operators. Each independent test accounts for two independent output directions](../../prelude/finite/skew_compression.sat). [Tests](../../spec/finite_skew_compression_spec.sat)
* `import finite.signed_extraction` [bounds the dimension of a signed image when sign extraction fails](../../prelude/finite/signed_extraction.sat). [Tests](../../spec/finite_signed_extraction_spec.sat)
* `import finite.eighteen_rank` [produces six dual pivots for the residual pairing under the eighteen-vacancy obstruction](../../prelude/finite/eighteen_rank.sat). [Tests](../../spec/finite_eighteen_rank_spec.sat)
* `import finite.jacobi_extension` [uses the Jacobi identity and three pivots to recover the last diagonal entry of each test](../../prelude/finite/jacobi_extension.sat). [Tests](../../spec/finite_jacobi_extension_spec.sat)
* `import finite.invariant_extraction` [extracts common signs on an invariant image when the central parameters cover the orthogonal complement of t tests and 3t < 2d](../../prelude/finite/invariant_extraction.sat). [Tests](../../spec/finite_invariant_extraction_spec.sat)
* `import finite.normal_extension_signs` [extends the projected operators by one normal direction and recovers the original sign equations](../../prelude/finite/normal_extension_signs.sat). [Tests](../../spec/finite_normal_extension_signs_spec.sat)
* `import finite.eighteen_completion` [rules out the eighteen-vacancy obstruction and completes 1,110 lines in dimension 47](../../prelude/finite/eighteen_completion.sat). [Tests](../../spec/finite_eighteen_completion_spec.sat)
* `import finite.skew_completion` [extends and recognizes all omitted lines for k ≥ 47, d < k and d(d−1) < 8(k+1)](../../prelude/finite/skew_completion.sat). [Tests](../../spec/finite_skew_completion_spec.sat)
* `import finite.twenty_completion` [preserves any prefix of 1,108 through 1,128 lines in dimension 47 at absolute cosine 1/7](../../prelude/finite/twenty_completion.sat). [Tests](../../spec/finite_twenty_completion_spec.sat)
* `import simple.pairing_twenty` [reduces the dimension-47 list criterion to 1,108 lines](../../prelude/simple/pairing_twenty.sat). [Tests](../../spec/simple_pairing_twenty_spec.sat)
* `import graph47.twenty_sample` [uses 940 ordered rows or 28 successful choices from a valid 912-row prefix](../../prelude/graph47/twenty_sample.sat). [Tests](../../spec/graph47_twenty_sample_spec.sat)
* `import finite.balanced_pair` [selects two anchors with both small normal overlap and small mutual trace](../../prelude/finite/balanced_pair.sat). [Tests](../../spec/finite_balanced_pair_spec.sat)
* `import finite.signed_trace_width` [bounds signed kernel width using the trace of a projected average](../../prelude/finite/signed_trace_width.sat). [Tests](../../spec/finite_signed_trace_width_spec.sat)
* `import finite.opposite_separation` [separates opposite signs along orthogonal directions in a common normal plane](../../prelude/finite/opposite_separation.sat). [Tests](../../spec/finite_opposite_separation_spec.sat)
* `import finite.visible_extension` [extracts signs using only the part of the image seen by the operators](../../prelude/finite/visible_extension.sat). [Tests](../../spec/finite_visible_extension_spec.sat)
* `import finite.balanced_width` [combines the two width bounds with a three-pivot extension](../../prelude/finite/balanced_width.sat). [Tests](../../spec/finite_balanced_width_spec.sat)
* `import finite.double_completion` [completes and recognizes missing lines for k ≥ 47, d < k and d(d−1) < 9(k+1)](../../prelude/finite/double_completion.sat). [Tests](../../spec/finite_double_completion_spec.sat)
* `import finite.twenty_one_completion` [preserves any prefix of 1,107 through 1,128 lines in dimension 47 at absolute cosine 1/7](../../prelude/finite/twenty_one_completion.sat). [Tests](../../spec/finite_twenty_one_completion_spec.sat)
* `import simple.pairing_twenty_one` [reduces the dimension-47 list criterion to 1,107 lines](../../prelude/simple/pairing_twenty_one.sat). [Tests](../../spec/simple_pairing_twenty_one_spec.sat)
* `import graph47.twenty_one_sample` [uses 939 ordered rows or 27 successful choices from a valid 912-row prefix](../../prelude/graph47/twenty_one_sample.sat). [Tests](../../spec/graph47_twenty_one_sample_spec.sat)
* `import finite.signed_dimension` [bounds a reflected trace by projector overlap after removing two common normals](../../prelude/finite/signed_dimension.sat). [Tests](../../spec/finite_signed_dimension_spec.sat)
* `import finite.signed_codimension` [counts scalar tests for opposite signs and forces one kernel to have large image](../../prelude/finite/signed_codimension.sat). [Tests](../../spec/finite_signed_codimension_spec.sat)
* `import finite.reflection_selection` [extracts a sign functional from one normal or a separated normal plane](../../prelude/finite/reflection_selection.sat). [Tests](../../spec/finite_reflection_selection_spec.sat)
* `import finite.reflection_cases` [balances the squared trace and overlap for each possible codimension](../../prelude/finite/reflection_cases.sat). [Tests](../../spec/finite_reflection_cases_spec.sat)
* `import finite.reflection_completion` [completes and recognizes missing lines for k ≥ 47, d < k and d(d−1) < 11(k+1)](../../prelude/finite/reflection_completion.sat). [Tests](../../spec/finite_reflection_completion_spec.sat)
* `import finite.twenty_three_completion` [preserves prefixes of 1,105 through 1,128 lines in dimension 47 at absolute cosine 1/7](../../prelude/finite/twenty_three_completion.sat). [Tests](../../spec/finite_twenty_three_completion_spec.sat)
* `import simple.pairing_twenty_three` [reduces the dimension-47 diagonal criterion to 1,105 lines](../../prelude/simple/pairing_twenty_three.sat). [Tests](../../spec/simple_pairing_twenty_three_spec.sat)
* `import graph47.twenty_three_sample` [uses 937 ordered rows or 25 successful choices from a valid 912-row prefix](../../prelude/graph47/twenty_three_sample.sat). [Tests](../../spec/graph47_twenty_three_sample_spec.sat)
* `import finite.triad_pivot` [orients three common normals using measured projections](../../prelude/finite/triad_pivot.sat). [Tests](../../spec/finite_triad_pivot_spec.sat)
* `import finite.triad_separation` [isolates one active axis for opposite signed kernels with three scalar tests](../../prelude/finite/triad_separation.sat). [Tests](../../spec/finite_triad_separation_spec.sat)
* `import finite.triad_pair` [extracts signs when the two widths exceed six and five](../../prelude/finite/triad_pair.sat). [Tests](../../spec/finite_triad_pair_spec.sat)
* `import finite.triad_choice` [bounds both two- and three-normal branches by a common weighted cost](../../prelude/finite/triad_choice.sat). [Tests](../../spec/finite_triad_choice_spec.sat)
* `import finite.triad_average` [controls the squared trace using the energy of complementary projectors](../../prelude/finite/triad_average.sat). [Tests](../../spec/finite_triad_average_spec.sat)
* `import finite.triad_cases` [checks the middle codimensions and the outer reflection cases](../../prelude/finite/triad_cases.sat). [Tests](../../spec/finite_triad_cases_spec.sat)
* `import finite.triad_completion` [completes and recognizes missing lines for k ≥ 47, d < k and 2d(d−1) ≤ 23(k+1)](../../prelude/finite/triad_completion.sat). [Tests](../../spec/finite_triad_completion_spec.sat)
* `import finite.twenty_four_completion` [preserves prefixes of 1,104 through 1,128 lines in dimension 47 at absolute cosine 1/7](../../prelude/finite/twenty_four_completion.sat). [Tests](../../spec/finite_twenty_four_completion_spec.sat)
* `import simple.pairing_twenty_four` [reduces the dimension-47 diagonal criterion to 1,104 lines](../../prelude/simple/pairing_twenty_four.sat). [Tests](../../spec/simple_pairing_twenty_four_spec.sat)
* `import graph47.twenty_four_sample` [uses 936 ordered rows or 24 successful choices from a valid 912-row prefix](../../prelude/graph47/twenty_four_sample.sat). [Tests](../../spec/graph47_twenty_four_sample_spec.sat)
* `import finite.annihilator` gives orthogonal projections that remove
  a finite family of real vectors. `fp.family` bounds trace loss by the
  number of vectors and preserves existing null vectors. For rectangular
  tensor blocks, `sl.robust` bounds the cost of approximating all output
  entries. [Slice tests](../../spec/slice_rank_spec.sat) include a rank-one
  obstruction with explicit error tolerance.
* `import finite.l2` proves Parseval's identity for finite real matrices whose
  rows are orthogonal and have a common squared norm. `import walsh` proves
  that condition for the Walsh–Hadamard transform on every binary cube.
  With `N = 2^d`, summing Hadamard entries at complementary indices leaves
  the parity-weighted diagonal. The same proof works for an arbitrary matrix
  at every dimension. [QAC⁰ parity example](../../examples/hadamard_parity.sat)
* `import finite.bounds` gives a uniform strict lower margin on finite intervals.
  An eventual bound above the same floor extends the margin to the whole sequence
  from the starting index. [Examples](../../spec/finite_bounds.sat)
