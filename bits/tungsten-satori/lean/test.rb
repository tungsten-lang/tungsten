# frozen_string_literal: true

require "minitest/autorun"
require_relative "verify"
require_relative "../benchmarks/blind/run"

class LeanBackendTest < Minitest::Test
  STATEMENT = "+ problem.frac : ∃ f : ℚ → ℚ, f 1/2 = 1/4 ∧ (∀ x : ℚ, f x = x^2)\n"
  SOLVED = STATEMENT + "  use fun t => t*t\n  ring\n"

  def run_lean(proof, code = proof.render)
    Dir.mktmpdir do |dir|
      file = File.join(dir, "Test.lean")
      File.write(file, code)
      SatoriLean.check(ENV.fetch("LEAN", "lean"), file, proof, seconds: 20)
    end
  end

  def test_independent_reconstruction
    source = SOLVED + <<~SAT
      -> square (a : ℝ) : ℝ := a^2
      + real.square (x y : ℝ) (h : square x = 1) :
          square (x*y) = square y
        simp
      + real.power (x : ℝ) : -x^2 = (-1)*x*x
        ring
    SAT
    proof = SatoriLean::FileProof.new(source)
    assert_equal 3, proof.theorems.size
    result = run_lean(proof)
    assert_equal 0, result.exitcode, result.err
  end

  def test_corrupted_witness_fails
    proof = SatoriLean::FileProof.new(SOLVED.sub("t*t", "t+t"), against: STATEMENT)
    result = run_lean(proof)
    assert_equal 1, result.exitcode
    assert_match(/grind|unsolved goals/, result.err)
  end

  def test_no_extra_axioms
    proof = SatoriLean::FileProof.new(SOLVED)
    code = proof.render { "  sorry" }
    failure = assert_raises(SatoriLean::Failed) { run_lean(proof, code) }
    assert_match(/sorryAx/, failure.message)
    assert_raises(SatoriLean::Failed) { run_lean(proof, proof.render.gsub(/^#print axioms.*$/, "")) }
  end

  def test_fail_closed
    assert_raises(SatoriLean::Unsupported) { SatoriLean::FileProof.new(SOLVED.sub("1/4", "1/2"), against: STATEMENT) }
    assert_raises(SatoriLean::Unsupported) { SatoriLean::FileProof.new(SOLVED, against: STATEMENT * 2) }
    [
      STATEMENT, STATEMENT + "  auto\n", SOLVED * 2, SOLVED + "axiom bad : False\n", SOLVED + "  exact sorry\n",
      SOLVED.sub("t*t", "t; sorry"), SOLVED.sub("t*t", "unknown"), SOLVED.sub("t*t", "t/0"),
      "+ problem.x (x : ℚ) : x -1 = x\n", "+ problem.x (x : ℝ) : x ≤ x\n",
      "+ problem.x (x : ℝ) (y : ℚ) : x = y\n"
    ].each do |source|
      assert_raises(SatoriLean::Unsupported, source) { SatoriLean::FileProof.new(source).render }
    end
  end

  def test_blinding_and_reproducibility
    cases = Blind.generate("0" * 32, 2)
    assert_equal cases, Blind.generate("0" * 32, 2)
    refute_equal cases, Blind.generate("1" * 32, 2)
    assert_equal 22, cases.size
    assert_equal 22, cases.values.map(&:goal).uniq.size
    cases.each do |id, item|
      assert_match(/\Aproblem\.c\d+\z/, id)
      goal = SatoriLean::FileProof.new("+ #{id} : #{item.goal}")
      assert_empty goal.theorems.first.witnesses
      assert_equal 1, goal.theorems.size
    end
    assert_raises(ArgumentError) { Blind.generate("0" * 32, 31) }
  end

  def test_lean_search_and_reference_truth
    cases = Blind.generate("0" * 32, 1)
    Dir.mktmpdir do |dir|
      trial = Blind::Trial.new(ENV.fetch("LEAN", "lean"), nil, dir, 20)
      trial.validate(cases)
      { "implicit" => "verified", "residual" => "verified", "conflict" => "open" }.each do |family, status|
        id, item = cases.find { |_, c| c.family == family }
        Dir.mkdir(File.join(dir, id))
        row = trial.search_lean(id, "+ #{id} : #{item.goal}\n")
        assert_equal status, row[:status]
      end
    end
  end
end
