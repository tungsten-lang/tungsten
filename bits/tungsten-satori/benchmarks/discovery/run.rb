# frozen_string_literal: true

# Run the same statements with bare auto, then search, then audit the
# printed script in a new process. Only the audit bypasses module caches.
require "open3"
require "tmpdir"

ENV["SATORI_ROOT"] = File.expand_path("../../../..", __dir__)
ENV["SATORI_GC"] = "1"
satori = File.expand_path(ARGV.first || File.join(__dir__, "../../bin/satori"))
abort "usage: ruby run.rb [release-satori]" unless ARGV.size <= 1 && File.executable?(satori)

def run(*args)
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  out, err, status = Open3.capture3(*args)
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  abort "#{args.last} failed\n#{err}\n#{out}" unless [0, 1].include?(status.exitstatus)
  [out, status.success?, elapsed]
end

fixtures = %w[numerators weights refinement recursive coordinates extensions representations ideals primitive
              systems quotients generators ordering representatives roots weighted series eisenstein modular fourier inversion invention synthesis dag rational norms orders]
src = fixtures.map { |file| File.read(File.join(__dir__, "#{file}.sat")) }.join("\n")
names = src.scan(/^\+ (problem\.\w+)/).flatten
controls = File.join(__dir__, "controls.sat")
invalid = File.read(controls).scan(/^\+ (reject\.\w+)/).flatten
abort "unexpected problem set" unless names.size == 166 && names.uniq == names && invalid.size == 54 && invalid.uniq == invalid
Dir.mktmpdir("satori-discovery") do |dir|
  path = File.join(dir, "problems.sat")
  # These fixtures use one paragraph per bare declaration.
  baseline = src.split(/\n\n+/).map { |p| p.start_with?("+ ") ? "#{p.rstrip}\n  auto" : p }.join("\n\n")
  File.write(path, baseline + "\n")
  out, ok = run(satori, path)
  solved = out.scan(/^✓ (problem\.\w+) /).flatten
  missed = out.scan(/^✗ line \d+ \(theorem (problem\.\w+)\): line \d+: auto failed/).flatten
  abort out unless ok == missed.empty? && (solved + missed).sort == names.sort
  puts "Bare auto solved #{solved.size}/#{names.size}"

  File.write(path, src)
  proof, ok, elapsed = run(satori, "prove", path)
  abort proof unless ok && proof.scan(/^\+ (problem\.\w+)/).flatten == names
  choices = proof.scan(/^  use (.+)$/).flatten
  # In these fixtures no individual witness contains a comma.
  terms = choices.flat_map { |line| line.split(", ") }
  functions = terms.count { |term| term.start_with?("fun ") }
  witnesses = terms.size
  scripts = proof.split(/(?=^\+ problem\.)/).to_h { |p| [p[/^\+ problem\.(\w+)/, 1], p] }
  rationals = %w[circle_cos circle_sin shifted_kernel remove_factor repeated_pair]
  rationals.each do |name|
    abort "missing fraction for #{name}" unless scripts.fetch(name).match?(%r{^  use fun .+\)/\(})
  end
  %w[power_relation symbolic_pair].each do |name|
    abort "expected symbolic power distribution for #{name}" unless scripts.fetch(name).include?("simp only [mul_pow.")
  end
  %w[balance_error strict_balance].each do |name|
    abort "missing denominator proof for #{name}" unless scripts.fetch(name).match?(/^  field_simp$/)
  end
  { "extension" => 2, "rational_center" => 53, "binary_norm" => 29 }.each do |name, d|
    abort "wrong extension for #{name}" unless scripts.fetch(name).match?(/^  use #{d}, fun .+, fun /)
  end
  %w[power_route nonnegative_route division_route absolute_route fork_route].each do |name|
    body = scripts.fetch(name)
    abort "expected a cheaper proof for #{name}" unless body.match?(/^  apply /) && !body.match?(/^  (?:auto|n?linarith|ring)$/)
  end
  { "reflection_center" => "5", "cubic_center" => "-3/2", "translated_norm" => "5",
    "choose_separator" => "2", "separate_signs" => "2", "separate_three" => "3",
    "seventh_separator" => "7", "nonlinear_separator" => "2", "excluded_separator" => "3",
    "grid_nine" => "3", "negative_pitch" => "-1", "fractional_pitch" => "1/2",
    "zero_pitch" => "0", "far_pitch" => "37" }.each do |name, scalar|
    abort "unexpected coordinate for #{name}" unless scripts.fetch(name).include?("  use #{scalar}, fun ")
  end
  cuts = proof.scan(/^ +have /).size
  abort "unexpected counts #{witnesses}, #{functions}" unless witnesses == 515 && functions == 460
  abort "missing recursive proofs" unless cuts >= 15 && proof.match?(/^      have /)
  puts "Discovery solved #{names.size}/#{names.size} in #{elapsed.round(3)} s"
  puts "Found #{witnesses} witnesses including #{functions} functions, and #{cuts} intermediate lemmas"

  out, ok, elapsed = run(satori, "prove", controls)
  abort out unless !ok && out.strip == "-- prove: open goals: #{invalid.join(", ")}"
  puts "Left all #{invalid.size} controls open in #{elapsed.round(3)} s"

  # The two problems per dimension that use only polynomial constraints
  # precede all imports. The joint problems need the series definitions.
  before_imports = proof.split(/^import /, 2).first
  solutions = before_imports.split(/(?=^\+ )/).to_h do |part|
    [part[/^\+ problem\.(\w+)/, 1], part[/^  use (.+)$/, 1]]
  end
  comparisons = []
  [[8, "five", 1, 5, 2], [24, "seven", 2, 7, 10]].each do |dimension, label, pole, degree, weight|
    form = solutions.fetch("weight_#{label}")
    d, w, residual = solutions.fetch("cusp_#{pole}").split(", ", 3)
    abort "wrong scaling for #{dimension}" unless [d, w] == [degree.to_s, weight.to_s]
    # The two joint problems supply the series without the denominator
    # order. Compare the resulting order, degree and weight to independent
    # proofs, then check the new function against the reference as well.
    initial, fit = scripts.fetch("from_delta#{pole}").scan(/^  use (.+)$/).flatten
    reference = pole == 1 ? "discriminant" : "double_pole"
    abort "denominator order mismatch" unless initial == scripts.fetch(reference)[/^  use (.+)$/, 1]
    order = initial.split(", ").first.to_i
    numerator = scripts.fetch("theta_order#{dimension}")[/^  use (\d+), /, 1].to_i
    abort "wrong order for #{dimension}" unless order == 2*pole && numerator == order + 1
    joint_d, joint_w, joint = fit.split(", ", 3)
    abort "inconsistent scaling" unless [joint_d, joint_w] == [d, w]
    comparisons << <<~SAT
      + check.psi#{dimension} (x y : ℝ) : (#{form}) x y = packing.psi#{dimension} x y
        unfold packing.psi#{dimension}
        ring

      + check.series#{dimension} (x y : ℝ) : x^#{numerator} * ((#{joint}) x y) = packing.psi#{dimension} x y
        unfold packing.psi#{dimension}
        ring

      + check.cusp#{dimension} (x y : ℝ) : x^#{2*pole+1} * ((#{residual}) x y) = packing.psi#{dimension} x y
        unfold packing.psi#{dimension}
        ring
    SAT
    puts "Dimension #{dimension} recovered orders #{order} and #{numerator}, degree #{d} and modular weight −#{w}"
  end
  # Verify the actual discovered relations as polynomials, independently
  # of the cofactors that justify them modulo the input equations.
  # For x^3 = 2, (t-x)^4 - 3 reduces to a + b*x + c*x^2.
  # Take its norm independently of the solver's power matrix.
  a = "(t^4-8*t-3)"
  b = "(2-4*t^3)"
  c = "(6*t^2)"
  relations = {
    "degree_five_pivot" => "t^6-1",
    "reverse_pivot" => "t^6-1",
    "pivot_with_scale" => "t^8-10",
    "reordered_scale" => "t^8-10",
    "coupled_blocks" => "t^3-1",
    "four_roots" => "(t-1)*(t-2)*(t-3)*(t-4)",
    "coupled_five" => "t^3-1",
    "six_pivots" => "t^2-7",
    "two_pairs" => "(t-4)*(t-5)*(t-6)",
    "tower_sixteen" => "t^16-2",
    "tower_thirty_two" => "t^32-2",
    "tower_twenty_seven" => "t^27-5",
    "sum_nine" => "(t^3-5)^3-162*t^3",
    "product_twelve" => "t^12-432",
    "sum_twelve" => "#{a}^3+2*#{b}^3+4*#{c}^3-6*#{a}*#{b}*#{c}",
    "thick_root" => "(t-1)^14",
    "coupled_relation" => "t^3 - 1",
    "symmetric_relation" => "(t-1)*(t-2)",
    "three_roots" => "(t-1)*(t-2)*(t-3)",
    "cubic_generator" => "t^3 - 6*t - 6",
    "fifth_generator" => "t^5 - 9",
    "degree_drop" => "t^3 - 7",
    "repeated_root" => "(t-2)^2",
    "two_radicals" => "t^4 - 10*t^2 + 1",
    "imaginary_compositum" => "t^4 - 2*t^2 + 9",
    "mixed_degrees" => "(t^3+15*t-2)^2 - 5*(3*t^2+5)^2"
  }
  relations.each do |name, expected|
    f = scripts.fetch(name)[/^  use (fun [^,]+)/, 1]
    comparisons << <<~SAT
      + check.#{name} (t : ℚ) : (#{f}) t = #{expected}
        ring
    SAT
  end
  # Check the winning coordinates independently. Several decompositions
  # satisfy the unconstrained equation, only one uses the linear axis.
  coordinates = {
    "frey_shape" => [0, "a b x", "x*(x-a)*(x+b)"],
    "moving_roots" => [0, "a b x", "(x-a)^2-b^2", "ℝ"],
    "symmetric_roots" => [0, "a b x", "(x^2-a^2)*(x^2-b^2)"],
    "three_roots_free" => [0, "a b c x", "(x-a)*(x-b)*(x-c)"],
    "last_axis" => [0, "x y", "y"],
    "primitive_product" => [0, "x y", "x*y^3"],
    "nonlinear_axis" => [0, "x y", "y*(1+x)"],
    "rational_generator" => [0, "x y", "1/3 + x + y/2"],
    "signed_generator" => [0, "x y", "x-y"],
    "third_axis" => [0, "x y z", "z"],
    "four_inverses" => [0, "x y z w", "w"],
    "independent_axes" => [0, "x y z", "x+2*y"],
    "boolean_cube" => [0, "x y z", "x+4*y+2*z"],
    "six_inverses" => [0, "x y z w v u", "u"],
    "short_axis" => [1, "x y", "x+2*y"],
    "constrained_axis" => [1, "x y", "(x+2*y)^2"],
    "third_degree" => [1, "x", "x^3"],
    "unlabeled_radicals" => [0, "x y", "x+2*y"],
    "coupled_generator" => [0, "x y", "x"],
    "tower_generator" => [0, "x y z", "x"]
  }
  coordinates.each do |name, (index, args, expected, field)|
    fn = solutions.fetch(name).split(", ").fetch(index)
    comparisons << <<~SAT
      + check.#{name} (#{args} : #{field || 'ℚ'}) : (#{fn}) #{args} = #{expected}
        ring
    SAT
  end
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  checks = %w[psi8 series8 cusp8 psi24 series24 cusp24] + relations.keys + coordinates.keys
  abort out unless ok && out.scan(/^✓ (problem\.\w+) /).flatten == names &&
                   out.scan(/^✓ check\.(\w+) /).flatten == checks
  puts "Replayed #{names.size} proofs and checked #{checks.size} reference identities in #{elapsed.round(3)} s"
end
