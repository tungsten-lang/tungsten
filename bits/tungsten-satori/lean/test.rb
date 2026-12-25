# frozen_string_literal: true

require "minitest/autorun"
require_relative "verify"
require_relative "../benchmarks/blind/holdout"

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
    extended = Blind.generate("0" * 32, 2, extended: true)
    assert_equal 34, extended.size
    assert_empty cases.values - extended.values
  end

  def test_family_separation
    trial = Blind::Holdout.new(nil, nil, nil, nil, 10, 1)
    bank = [
      { "family" => "dry_single", "cases" => [{ "goal" => "∃ a : ℚ, a = 7", "witness" => "7" }] },
      { "family" => "dry_plus", "cases" => [{ "goal" => "∃ z : ℚ, z+3=8", "witness" => "5" }] },
      { "family" => "dry_no", "cases" => [{ "goal" => "∃ v : ℚ, v = v+1", "false" => true }] }
    ]
    test = -> { trial.cases_from(bank, "0" * 32) }
    assert_equal %w[dry_no dry_plus dry_single], test.call.values.map(&:family).sort
    bank[1]["family"] = "inverse"
    assert_raises(ArgumentError) { test.call }
    bank[1]["family"] = "dry_plus"
    ["∃ z : ℚ, z = 19", "∃ s t : ℚ, s+t=24 ∧ s*t=56", "∃ a : ℚ, a=1\n  sorry"].each do |goal|
      bank[1]["cases"].first["goal"] = goal
      assert_raises(ArgumentError) { test.call }
    end
  end

  def test_retired_banks_and_additional_development_templates
    folder = File.expand_path("../benchmarks/blind", __dir__)
    files = %w[heldout-v1.json elimination.sat].map { |name| File.join(folder, name) }
    trial = Blind::Holdout.new(nil, nil, nil, nil, 10, 1, exclude: files)
    cases = [{ "goal" => "∃ v : ℚ, v = 3", "witness" => "3" }]
    error = assert_raises(ArgumentError) { trial.cases_from([{ "family" => "iteration_root", "cases" => cases }], "0" * 32) }
    assert_match(/reserved/, error.message)
    ["∃ h : ℚ → ℚ, h 0 = 7 ∧ (∀ y : ℚ, h (h y) = 9*y+28)", "∃ y : ℚ, y^6+7*y^3-8 = 0"].each do |goal|
      cases.first["goal"] = goal
      error = assert_raises(ArgumentError) { trial.cases_from([{ "family" => "renamed", "cases" => cases }], "0" * 32) }
      assert_match(/overlapping/, error.message)
    end
  end

  def test_frozen_solvers_checked_before_reading_bank
    Dir.mktmpdir do |dir|
      exe = File.join(dir, "stub")
      File.write(exe, "before")
      bank = File.join(dir, "retired.json")
      File.write(bank, "[]")
      trial = Blind::Holdout.new(ENV.fetch("LEAN", "lean"), exe, exe, File.join(dir, "sealed"), 10, 2, exclude: [bank])
      capture_io { trial.seal }
      missing = File.join(dir, "unavailable.json")
      File.write(bank, "[{}]")
      assert_raises(SatoriLean::Failed) { trial.score(missing) }
      File.write(bank, "[]")
      File.write(exe, "after")
      assert_raises(SatoriLean::Failed) { trial.score(missing) }
    end
  end

  def test_lean_search_and_reference_truth
    cases = Blind.generate("0" * 32, 1, extended: true)
    Dir.mktmpdir do |dir|
      trial = Blind::Trial.new(ENV.fetch("LEAN", "lean"), nil, dir, 20)
      trial.validate(cases)
      { "implicit" => "verified", "residual" => "verified", "conflict" => "open" }.each do |family, status|
        id, item = cases.find { |_, c| c.family == family }
        Dir.mkdir(File.join(dir, id))
        row = trial.search_lean(id, "+ #{id} : #{item.goal}\n")
        assert_equal status, row[:status]
      end
      # Degree five exceeds the fit template and requires structural
      # isolation. The inverse requires solving for multiple functions.
      { "isolation" => "verified", "inverse" => "verified", "coupled" => "verified",
        "singular" => "open", "interval" => "verified" }.each do |family, status|
        id, item = cases.find { |_, c| c.family == family }
        Dir.mkdir(File.join(dir, id))
        row = trial.search_lean(id, "+ #{id} : #{item.goal}\n", strong: true)
        assert_equal status, row[:status], family
      end
      # This polynomial vanishes on the entire fit grid. A candidate that
      # matches every sampled value must still survive the universal proof.
      Dir.mkdir(File.join(dir, "alias"))
      alias_goal = "+ problem.alias : ∃ f : ℚ → ℚ, f 0 = 0 ∧ (∀ x : ℚ, f x = (x+2)*(x+1)*x*(x-1)*(x-2))"
      assert_equal "open", trial.search_lean("alias", alias_goal, strong: true)[:status]
    end
  end
end
