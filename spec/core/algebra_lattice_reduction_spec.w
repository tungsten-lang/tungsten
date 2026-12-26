# spec: compiled slow -- interpreter: ## big is ignored, so products wrap at 64 bits
# Exact Gram-matrix LLL reduction and number-field ideal generators.

use algebra

-> lattice_check(name, got, want)
  if got != want
    text = "FAIL " + name + ": got " + got.to_s
    raise text + ", want " + want.to_s
  << "PASS " + name

lattice_check("integer_det.pivot",
              ExactIntegerLinearAlgebra.determinant([
                [0, 2, 1],
                [3, 0, 4],
                [5, 6, 0]
              ]),
              58)
lattice_check("integer_det.singular",
              ExactIntegerLinearAlgebra.determinant([
                [1, 2],
                [2, 4]
              ]),
              0)
lattice_check("integer_det.modular_pivot",
              ExactIntegerLinearAlgebra.modular_determinant([
                [0, 2, 1],
                [3, 0, 4],
                [5, 6, 0]
              ]),
              58)
lattice_check("integer_det.modular_singular",
              ExactIntegerLinearAlgebra.modular_determinant([
                [1, 2],
                [2, 4]
              ]),
              0)
large_triangular = [
  [1_000_003, 2, 3, 5, 7, 11],
  [0, -1_000_033, 13, 17, 19, 23],
  [0, 0, 1_000_037, 29, 31, 37],
  [0, 0, 0, 1_000_081, 41, 43],
  [0, 0, 0, 0, 1_000_099, 47],
  [0, 0, 0, 0, 0, 1_000_117]
]
large_determinant = 1 ## big
large_determinant *= 1_000_003
large_determinant *= -1_000_033
large_determinant *= 1_000_037
large_determinant *= 1_000_081
large_determinant *= 1_000_099
large_determinant *= 1_000_117
lattice_check("integer_det.modular_reconstructs_signed",
              ExactIntegerLinearAlgebra.modular_determinant(
                large_triangular),
              large_determinant)
lattice_check("integer_det.modular_matches_bareiss",
              ExactIntegerLinearAlgebra.modular_determinant(
                large_triangular),
              ExactIntegerLinearAlgebra.determinant(
                large_triangular))

reduction = ExactGramLatticeReduction.new(
  [[1, 0], [0, 1]],
  [[4, 1], [1, 0]])
lattice_check("lll.reduced_basis",
              reduction.reduced_basis.to_s,
              "\[\[1, 0\], \[0, 1\]\]")
lattice_check("lll.transformation",
              reduction.transformation.to_s,
              "\[\[0, 1\], \[1, -4\]\]")
lattice_check("lll.orthogonal_norms",
              reduction.orthogonal_norms.to_s,
              "\[1/1, 1/1\]")
lattice_check("lll.certified",
              reduction.certified?, true)
lattice_check("lll.proof_kind",
              reduction.certificate.proof_kind,
              :exact_lll)
lattice_check("lll.kernel_checked",
              reduction.certificate.kernel_checked?, true)

approximate_reduction = ExactGramLatticeReduction.new(
  [[1, 0], [0, 1]],
  [[4, 1], [1, 0]],
  Rational.new(3, 4),
  :approximate)
lattice_check("lll.approximate_producer",
              approximate_reduction.producer,
              :approximate)
lattice_check("lll.approximate_certified",
              approximate_reduction.certified?, true)
lattice_check("lll.approximate_reduced_basis",
              approximate_reduction.reduced_basis.to_s,
              reduction.reduced_basis.to_s)

bounded_producer = ApproximateGramLatticeBasisSearch.new(
  [[1, 0], [0, 1]],
  [[4, 1], [1, 0]],
  ~0.75, 1)
lattice_check("lll.bounded_producer.limit",
              bounded_producer.step_limit, 1)
lattice_check("lll.bounded_producer.steps",
              bounded_producer.steps <= 2, true)

indefinite_failed = false
begin
  ExactGramLatticeReduction.new(
    [[1, 0], [0, -1]])
rescue error
  indefinite_failed = "[error]".include?(
    "positive-definite symmetric Gram matrix")
lattice_check("lll.indefinite_rejected",
              indefinite_failed, true)

singular_basis_failed = false
begin
  ExactGramLatticeReduction.new(
    [[1, 0], [0, 1]],
    [[1, 0], [2, 0]])
rescue error
  singular_basis_failed = "[error]".include?(
    "full-rank integer basis")
lattice_check("lll.singular_basis_rejected",
              singular_basis_failed, true)

R = PolynomialRing.new([:t], RationalField.new)
t = R.generator(0)
field = NumberField.new(t**2 - 5, :a)
prime = field.prime_ideals_above(2)[0]
generator_search = prime.principal_generator_search(
  1, 10)
lattice_check("ideal_generator.found",
              generator_search.found?, true)
lattice_check("ideal_generator.certified",
              generator_search.certified?, true)
lattice_check("ideal_generator.proof_kind",
              generator_search.certificate.proof_kind,
              :exact_principal_ideal)
lattice_check("ideal_generator.norm",
              generator_search.generator.norm.abs,
              Rational.new(prime.norm))
lattice_check("ideal_generator.reconstructs",
              field.principal_ideal(
                generator_search.generator).eql?(
                  prime.as_ideal),
              true)
exact_generator_search = prime.principal_generator_search(
  1, 10, :exact)
lattice_check("ideal_generator.exact_producer",
              exact_generator_search.reduction_producer,
              :exact)
lattice_check("ideal_generator.exact_certified",
              exact_generator_search.certified?, true)

nonprincipal_field = NumberField.new(
  t**2 + 5, :b)
nonprincipal_prime = nonprincipal_field.prime_ideals_above(2)[0]
nonprincipal_search = nonprincipal_prime.principal_generator_search(
  2, 100)
lattice_check("ideal_generator.nonprincipal_not_claimed",
              nonprincipal_search.found?, false)
lattice_check("ideal_generator.nonprincipal_not_certified",
              nonprincipal_search.certified?, false)

unknown_is_loud = false
begin
  nonprincipal_prime.principal_generator(2, 100)
rescue error
  unknown_is_loud = "[error]".include?(
    "principality unknown")
lattice_check("ideal_generator.unknown_is_loud",
              unknown_is_loud, true)

<< "algebra_lattice_reduction_spec: all checks passed"
