# frozen_string_literal: true

# Run the same statements with bare auto, then search, then audit the
# printed script in a new process. Only the audit bypasses module caches.
require_relative "../release"
require_relative "../replay"
require "tmpdir"

ENV["SATORI_ROOT"] = File.expand_path("../../../..", __dir__)
ENV["SATORI_GC"] = "1"
focus = ARGV.shift if %w[--cubic --statements --discharge --inference --pivots --tensor --complements --simple --total --input --sl2 --carriers --minima --highest --weyl --characters --realize --cartan --basis --topology --exceptional --compare-tensor --compare-open].include?(ARGV.first)
if %w[--compare-tensor --compare-open].include?(focus)
  group = ARGV.shift if focus == "--compare-tensor" && %w[--higher --moments --complements --simple].include?(ARGV.first)
  group = ARGV.shift if focus == "--compare-open" && %w[--cyclic --contractions].include?(ARGV.first)
  rounds = Integer(ARGV[2] || "5", exception: false)
  binaries = ARGV.take(2).map { |path| File.expand_path(path) }
  unless (2..3).cover?(ARGV.size) && binaries.all? { |path| File.executable?(path) } && rounds&.positive? && rounds.odd?
    abort "usage: ruby run.rb (--compare-tensor [--higher | --moments | --complements | --simple] | --compare-open [--cyclic | --contractions]) baseline candidate [odd-rounds]"
  end
else
  satori = File.expand_path(ARGV.first || File.join(__dir__, "../../bin/satori"))
  abort "usage: ruby run.rb [--cubic | --statements | --discharge | --inference | --pivots | --tensor | --complements | --simple | --total | --input | --sl2 | --carriers | --minima | --highest | --weyl | --characters | --realize | --cartan | --basis | --topology | --exceptional] [release-satori]" unless ARGV.size <= 1 && File.executable?(satori)
end

RELEASES = (binaries || [satori]).to_h { |path| [path, SatoriRelease.new(path)] }

SatoriRelease.compare!(*binaries.map { |path| RELEASES.fetch(path) }) if binaries

def run(binary, *args)
  exe = RELEASES.fetch(binary).command(args.first)
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  out, err, status = Open3.capture3(exe, *args)
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  abort "#{args.last} failed\n#{err}\n#{out}" unless [0, 1].include?(status.exitstatus)
  [out, status.success?, elapsed]
end

# Independent reference products from Cayley-Dickson doubling:
# (a,b)(c,d) = (ac - t*conj(d)*b, d*a + b*conj(c)). The search instead
# solves coefficient constraints. Align the orientation of the last axis.
def doubled_coefficient(i, j, weights)
  return 1 if weights.size == 1

  n = weights.size / 2
  base = weights.take(n)
  if i < n
    return doubled_coefficient(i, j, base) if j < n
    return doubled_coefficient(j - n, i, base)
  end
  sign = (j % n).zero? ? 1 : -1
  return sign * doubled_coefficient(i - n, j, base) if j < n

  -weights[n] * sign * doubled_coefficient(j - n, i - n, base)
end

# The shuffled example interchanges the fourth and fifth axes.
SHUFFLED = [1, 2, 3, 5, 6, 10, 15, 30].freeze

def reference_product(left, right, weights)
  n = weights.size
  order = weights == SHUFFLED ? [0, 1, 2, 4, 3, 5, 6, 7] : (0...n).to_a
  canonical = weights.values_at(*order)
  n.times.map do |k|
    left.each_index.filter_map do |i|
      j = order.index(order[i] ^ order[k])
      next unless right[j]

      t = doubled_coefficient(order[i], order[j], canonical)
      t = -t if [i, j, k].count(7).odd?
      "(#{t})*#{left[i]}*#{right[j]}"
    end.join("+")
  end
end

def form_laws(name, d, n)
  statements = []
  laws = { "embed" => 1, "recover" => d, "project" => n, "left" => n, "right" => n, "adjoint" => n, "normMul" => 1 }
  if n == 8
    laws["altLeft"] = n
    laws["altRight"] = n
  else
    laws["assoc"] = n
  end
  laws.each { |key, count| count.times { |i| statements << "#{name}.#{key}#{i+1}" } }
  statements << "#{name}.associator" if n == 8
  statements.concat(["#{name}.compose", "#{name}.preserve", "#{name}.#{d == n ? 'isometry' : 'spill'}"])
  statements
end

require_relative "root_checks"
require_relative "cubic_checks"
require_relative "exceptional_checks"
require_relative "inference_checks"
require_relative "complement_checks"
require_relative "simple_checks"
require_relative "carrier_checks"
require_relative "input_checks"
require_relative "total_checks"
require_relative "weyl_checks"
require_relative "character_checks"
require_relative "realization_checks"
if focus && focus != "--statements"
  case focus
  when "--discharge" then Dir.mktmpdir("satori-discharge") { |dir| check_discharge(satori, dir) }
  when "--inference" then run_inference(satori)
  when "--complements" then run_complements(satori)
  when "--simple" then run_simple(satori)
  when "--input" then run_input(satori)
  when "--basis" then run_cartan(satori, scope: :basis)
  when "--topology" then run_cartan(satori, scope: :topology)
  when "--minima" then run_minima(satori)
  when "--highest" then run_highest(satori)
  when "--weyl" then run_weyl(satori)
  when "--characters" then run_characters(satori)
  when "--realize" then run_realizations(satori)
  when "--cartan" then run_cartan(satori)
  when "--carriers"
    Dir.mktmpdir("satori-carriers") do |dir|
      path = File.join(dir, "input.sat")
      check_carriers(satori, path)
      check_unbounded(satori, path)
    end
  when "--sl2" then run_input(satori, strings_only: true)
  when "--total" then run_total(satori)
  when "--compare-open" then compare_open(binaries, rounds, group)
  when "--compare-tensor" then compare_tensor(binaries, rounds, group)
  when "--pivots" then Dir.mktmpdir("satori-pivots") { |dir| run_pivot_cases(satori, dir) }
  when "--exceptional" then run_exceptional(satori)
  when "--tensor" then run_tensor_cases(satori)
  when "--cubic" then run_cubics(satori)
  end
  exit
end

fixtures = %w[numerators weights refinement recursive coordinates extensions representations ideals primitive
              systems quotients generators ordering representatives roots physics curves transport weighted
              series eisenstein modular fourier inversion invention synthesis dag rational norms orders bridges symmetry exchange brackets composition lifts products hyperbolic]
src = fixtures.map { |file| File.read(File.join(__dir__, "#{file}.sat")) }.join("\n")
names = src.scan(/^\+ (problem\.\w+)/).flatten
controls = File.join(__dir__, "controls.sat")
invalid = File.read(controls).scan(/^\+ (reject\.\w+)/).flatten
abort "unexpected problem set" unless names.size == 227 && names.uniq == names && invalid.size == 82 && invalid.uniq == invalid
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
  abort "discovery changed a statement or import" unless SatoriReplay.preserves?(src, proof)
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
  route = scripts.fetch("modular_contradiction")
  bridges = %w[local_data mazur wiles attach ribet empty_space]
  bridges.each do |key|
    abort "unused modular premise #{key}" unless route.match?(/^  apply \(?#{key}\b/)
  end
  abort "no auxiliary curve" unless route.include?("torsion (wc.cubic ")
  abort "missing scale" unless scripts.fetch("frey_scale").match?(/^  use 16, wc\.cubic /)
  abort "missing nonsingularity" unless scripts.fetch("frey_live").include?("apply wc.nonsingular_of_positive")
  abort "unexpected effective coupling" unless scripts.fetch("effective_bond").match?(/^  use 2, fun /)
  {
    "hidden_composite" => "apply finish (h (g (f a)))",
    "hidden_join" => "use pair (f a) (g b)",
    "hidden_path" => "apply transit (src) (next (next src)) (dst)",
    "hidden_filter" => "use f b",
    "hidden_refutation" => "apply close (g (f a))",
    "bridge_family" => "use fun a => g (f a)",
    "bridge_pair" => "use fun a => fun b => project (join a b)",
    "hidden_bracket" => "use mom.det",
    "swap_inside" => "apply exchange.inside",
    "momentum_covariance" => "apply exchange.covariant"
  }.each do |name, step|
    abort "missing discovery step in #{name}" unless scripts.fetch(name).lines.map(&:strip).include?(step)
  end
  cuts = proof.scan(/^ +have /).size
  abort "unexpected counts #{witnesses}, #{functions}" unless witnesses == 661 && functions == 597
  abort "missing recursive proofs" unless cuts >= 15 && proof.match?(/^      have /)
  puts "Discovery solved #{names.size}/#{names.size} in #{elapsed.round(3)} s"
  puts "Found #{witnesses} witnesses including #{functions} functions, and #{cuts} intermediate lemmas"

  out, ok, elapsed = run(satori, "prove", controls)
  abort out unless !ok && out.strip == "-- prove: open goals: #{invalid.join(", ")}"
  puts "Left all #{invalid.size} controls open in #{elapsed.round(3)} s"

  # Each omission gets its own declaration. The formal types of the other
  # hypotheses are unchanged. Fail on a malformed input as well as a proof.
  original = src.split(/\n\n+/).find { |s| s.start_with?("+ problem.modular_contradiction ") }.strip
  omitted = (bridges + ["sum_eq"]).map do |key|
    stub = original.sub(/\(#{key} : .*?\)(?=\n    \(\w+ : | : False\z)/m, "")
    abort "no premise removed for #{key}" if stub == original || stub.include?("(#{key} :")
    stub.sub("problem.modular_contradiction", "reject.without_#{key}")
  end
  File.write(path, (["import weierstrass"] + omitted).join("\n\n") + "\n")
  out, ok, = run(satori, "prove", path)
  expected = omitted.map { |s| s.split[1] }
  abort out unless !ok && out.strip == "-- prove: open goals: #{expected.join(", ")}"
  puts "Left all #{omitted.size} missing-premise variants open"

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
  curve = scripts.fetch("frey_oriented")[/^  use (fun .+)$/, 1]
  abort "no curve family" unless curve
  model = "((#{curve}) a b)"
  comparisons << <<~SAT
    + check.frey_oriented (a b x : ℤ) :
        x^3 + #{model}.a2*x^2 + #{model}.a4*x + #{model}.a6 = x*(x-a)*(x+b)
      ring
  SAT

  # In the ordered decay region, S_i is the sum of the bracket variables
  # [ji] for j > i, j < n. Compare each factor separately.
  extra = ["frey_oriented"]
  (4..6).each do |n|
    factors = scripts.fetch("soft_#{n}")[/^  use (.+)$/, 1].split(", ")
    abort "wrong number of factors" unless factors.size == n - 2
    args = "abcdersuvw".chars.take((n-1)*(n-2)/2)
    pending = args.dup
    factors.each_with_index do |fn, i|
      expected = pending.shift(n-2-i).join("+")
      extra << "soft_#{n}_#{i+1}"
      comparisons << <<~SAT
        + check.#{extra.last} (#{args.join(" ")} : ℝ) : (#{fn}) #{args.join(" ")} = #{expected}
          ring
      SAT
    end
  end
  # Check the actual recovered structure constants, including a fresh
  # three-input compatibility identity absent from the discovery problem.
  k = scripts.fetch("exchange_coefficient")[/^  use (fun .+)$/, 1]
  abort "missing exchange coefficient" unless k
  extra.concat(%w[exchange_coefficient jacobi])
  comparisons << <<~SAT
    + check.exchange_coefficient (a b c d : ℝ) : (#{k}) a b c d = a*d-b*c
      ring

    + check.jacobi (a b c d u v : ℝ) :
        (#{k}) a b c d * (#{k}) (a+c) (b+d) u v +
        (#{k}) c d u v * (#{k}) (c+u) (d+v) a b +
        (#{k}) u v a b * (#{k}) (u+a) (v+b) c d = 0
      ring
  SAT
  four = scripts.fetch("exchange_four_space")[/^  use (fun .+)$/, 1]
  abort "missing four-dimensional coefficient" unless four
  extra.concat(%w[exchange_four_space jacobi_four_space])
  comparisons << <<~SAT
    + check.exchange_four_space (a b c d e f g h : ℝ) :
        (#{four}) a b c d e f g h = a*f-b*e+c*h-d*g
      ring

    + check.jacobi_four_space (a b c d e f g h i j k l : ℝ) :
        (#{four}) a b c d e f g h * (#{four}) (a+e) (b+f) (c+g) (d+h) i j k l +
        (#{four}) e f g h i j k l * (#{four}) (e+i) (f+j) (g+k) (h+l) a b c d +
        (#{four}) i j k l a b c d * (#{four}) (i+a) (j+b) (k+c) (l+d) e f g h = 0
      ring
  SAT

  # Independently compare the whole transformation, including translations.
  {
    "quarter_turn" => ["ℝ", "-y", "x"],
    "area_shear" => ["ℚ", "x+7/3*y", "y"],
    "split_boost" => ["ℝ", "(5*x+3*y)/4", "(3*x+5*y)/4"],
    "centered_turn" => ["ℚ", "1-y", "x-5"],
    "oscillator_generator" => ["ℝ", "-9/4*y", "x"],
    "cyclic_cubic" => ["ℝ", "y", "z", "x"]
  }.each do |name, (field, *targets)|
    functions = scripts.fetch(name)[/^  use (fun .+)$/, 1].split(", ")
    abort "wrong arity for #{name}" unless functions.size == targets.size
    args = %w[x y z].take(targets.size).join(" ")
    targets.each_with_index do |target, i|
      extra << "#{name}_#{i+1}"
      comparisons << <<~SAT
        + check.#{extra.last} (#{args} : #{field}) : (#{functions[i]}) #{args} = #{target}
          ring
      SAT
    end
  end
  {
    "infer_swap" => ["ℝ", "x y a b", "x*b-y*a"],
    "orient_swap" => ["ℚ", "x y a b", "y*a-x*b"],
    "rational_swap" => ["ℚ", "x y a b", "5/3*(x*b-y*a)"],
    "degenerate_swap" => ["ℝ", "x y z a b c", "y*c-z*b"],
    "oblique_swap" => ["ℝ", "x y z a b c", "x*b-y*a+2*z*a-2*x*c+3*y*c-3*z*b"],
    "paired_swap" => ["ℝ", "x y z w a b c d", "x*b-y*a+2*z*d-2*w*c"]
  }.each do |name, (field, args, expected)|
    fn = scripts.fetch(name)[/^  use (fun .+)$/, 1]
    abort "missing bracket #{name}" unless fn
    extra << name
    comparisons << <<~SAT
      + check.#{name} (#{args} : #{field}) : (#{fn}) #{args} = #{expected}
        ring
    SAT
  end
  real = "((2*a-b)*(2*c-d)-(a+3*b)*(c+3*d))"
  imag = "((2*a-b)*(c+3*d)+(a+3*b)*(2*c-d))"
  oblique = "((x+2*y-3)*v+(u+2*v-3)*y)"
  shear = "((y-x^2)*u+(v-u^2)*x)"
  triple = ["x*u-y*v-z*w", "x*v+y*u", "x*w+z*u"]
  compositions = {
    "form_oblique" => ["ℚ", "x y u v", "(x+2*y-3)*(u+2*v-3)-7*y*v-2*#{oblique}+3", oblique],
    "form_shear" => ["ℝ", "x y u v", shear, "(y-x^2)*(v-u^2)-x*u+#{shear}^2"],
    "form_triple" => ["ℝ", "x y z u v w", *triple, "y*w-z*v"],
    "form_opposite" => ["ℚ", "x y z u v w", *triple, "z*v-y*w"],
    "form_unequal" => ["ℚ", "x y u v", "-2*x*u-3*y*v", "0", "0", "x*v-y*u"],
    "form_four" => ["ℝ", "a b c d x y z w", "a*x-2*b*y-3*c*z-6*d*w", "a*y+b*x+3*(c*w-d*z)",
                    "a*z+c*x+2*(d*y-b*w)", "a*w+d*x+b*z-c*y"],
    "form_eight" => ["ℝ", "a b c d x y z w", "a*x-b*y-c*z-2*d*w", "a*y+b*x", "a*z+c*x", "b*z-c*y",
                     "a*w+d*x", "b*w-d*y", "c*w-d*z", "0"],
    "split_quat" => ["ℚ", "a b c d", "a+2*c", "a-2*c", "b/2-d", "4*(b+2*d)"],
    "split_cayley" => ["ℝ", "a b c d e f g h", "a+e", "a-e", "(b-f)/2", "2*(b+f)",
                       "(c-g)/2", "2*(c+g)", "(d+h)/2", "2*(d-h)"],
    "split_weight" => ["ℚ", "a b c d e f g h", "a+2*e", "b/2-f", "c/2-g", "(a-2*e)/3",
                       "3*(c+2*g)", "d/2+h", "4*(b+2*f)", "12*(d-2*h)/5"],
    "form_mixed" => ["ℚ", "x y u v", "x*u", "2*y*v"],
    "chain_gain" => ["ℚ", "a b", "a+b+7*a*b/3"],
    "chain_affine" => ["ℝ", "a b c d", "a*c", "a*d+b"],
    "chain_rotor" => ["ℝ", "a b c d", "a*c-b*d", "a*d+b*c"],
    "chain_mixed" => ["ℚ", "a b c d", "(3*#{real}+#{imag})/7", "(2*#{imag}-#{real})/7"],
    "chain_central" => ["ℝ", "a b c d e u", "a+d", "b+e", "c+u+a*e"],
    "chain_cubic" => ["ℝ", "a b c d e r s t", "a+e", "b+r+3*a*e", "c+s+3*a*e^2+2*b*e", "d+t+a*e^3+b*e^2+c*e"]
  }
  { "product_five" => [5, "ℝ"], "product_opposite" => [6, "ℚ"],
    "product_oct" => [8, "ℝ"], "product_shuffled" => [8, "ℚ"] }.each do |name, (d, field)|
    left = %w[a b c d e f g h].take(d)
    right = %w[u v w x y z s t].take(d)
    args = (left + right).join(" ")
    left, right = right, left if name == "product_opposite"
    weights = name == "product_shuffled" ? SHUFFLED : [1] * 8
    compositions[name] = [field, args, *reference_product(left, right, weights)]
  end
  compositions.each do |name, (field, args, *targets)|
    functions = scripts.fetch(name)[/^  use (fun .+)$/, 1].split(", ")
    abort "wrong composition arity for #{name}" unless functions.size == targets.size
    targets.each_with_index do |target, i|
      extra << "#{name}_#{i+1}"
      comparisons << <<~SAT
        + check.#{extra.last} (#{args} : #{field}) : (#{functions[i]}) #{args} = #{target}
          ring
      SAT
    end
  end
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  checks = %w[psi8 series8 cusp8 psi24 series24 cusp24] + relations.keys + coordinates.keys + extra
  abort out unless ok && out.scan(/^✓ (problem\.\w+) /).flatten == names &&
                   out.scan(/^✓ check\.(\w+) /).flatten == checks
  abort out unless out.lines.grep(/^✓ problem\./).all? { |line| SatoriReplay.trusted?(line) }
  puts "Replayed #{names.size} proofs and checked #{checks.size} reference identities in #{elapsed.round(3)} s"
end

exit if focus == "--statements"

# This lane receives only polynomial definitions. Keep it entirely separate
# from the statement fixtures and their imported exchange library.
Dir.mktmpdir("satori-exchange") do |dir|
  raw = File.join(__dir__, "raw_exchange.sat")
  negative = File.join(__dir__, "bad_exchange.sat")
  expected = {
    "plane" => [2, 1, "x*b-y*a"],
    "tilt" => [3, -2, "x*b-y*a-2*(x*c-z*a)+3*(y*c-z*b)"],
    "radical" => [3, 4, "y*c-z*b"],
    "paired" => [4, 1, "x*b-y*a+z*d-w*c"],
    "oblique" => [4, 3, "x*c-z*a-y*d+w*b+2*(z*d-w*c)"],
    "dense" => [4, 1, "x*b-y*a+2*(x*c-z*a)-3*(x*d-w*a)+5*(y*c-z*b)-7*(y*d-w*b)+11*(z*d-w*c)"]
  }
  abort "unexpected polynomial inputs" unless File.read(raw).scan(/^-> (\w+)/).flatten == expected.keys
  proof, ok, elapsed = run(satori, "discover-exchange", raw)
  abort proof unless ok && proof.scan(/^import (.+)$/).flatten == ["list"] && proof.include?(File.read(raw).strip)
  laws = %w[reconstruct factor skew linear scale jacobi symmetry fixed inverse advance comm tail transport covariance invariant swap]
  statements = expected.keys.product(laws).map { |pair| pair.join(".") }
  abort "missing exchange laws" unless proof.scan(/^\+ ([\w.]+)/).flatten == statements
  puts "Inferred #{statements.size} laws from #{expected.size} exchange polynomials in #{elapsed.round(3)} s"

  comparisons = []
  expected.each do |name, (dimension, scale, bracket)|
    p = %w[x y z w].take(dimension).join(" ")
    q = %w[a b c d].take(dimension).join(" ")
    type = "#{name}.Point"
    pair = "(#{type}.mk #{p}) (#{type}.mk #{q})"
    { "br" => bracket, "axis" => bracket, "k" => "(#{scale})*(#{bracket})" }.each do |fn, formula|
      comparisons << <<~SAT
        + check.#{name}_#{fn} (#{p} #{q} : ℝ) : #{name}.#{fn} #{pair} = #{formula}
          simp [#{name}.#{fn}] <;> ring
      SAT
    end
    # Check the universally quantified signature, including the exact
    # transformed continuation, and the inferred induction generalization.
    abort "fixed starting momentum" unless proof.include?("(xs ys : list #{type}) : ∀ r : #{type},")
    comparisons << <<~SAT
      + check.#{name}_swap (f : #{type} → ℝ) (p q r : #{type}) (us vs : list #{type}) :
          #{name}.word f (us ++ (p :: q :: vs)) r - #{name}.word f (us ++ (q :: p :: vs)) r =
          #{name}.k p q * #{name}.word f (us ++ (#{name}.merge p q :: vs)) r
        exact #{name}.swap f p q us vs r

      + check.#{name}_covariant (f : #{type} → ℝ) (p r : #{type}) (t : ℝ) (xs : list #{type}) :
          #{name}.word f (map (fun a => #{name}.act a p t) xs) (#{name}.act r p t) =
          #{name}.word (fun a => f (#{name}.act a p t)) xs r
        exact #{name}.covariance f p t xs r
    SAT
  end
  path = File.join(dir, "exchange.sat")
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  checks = comparisons.join.scan(/^\+ ([\w.]+)/).flatten
  abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
  puts "Replayed #{statements.size} generated proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"

  invalid = File.read(negative).scan(/^-> (\w+)/).flatten
  out, ok, = run(satori, "discover-exchange", negative)
  abort out unless invalid.size == 7 && !ok && out.strip == "-- discover-exchange: unsupported exchange: #{invalid.join(", ")}"
  puts "Rejected all #{invalid.size} out-of-model polynomials"
end

# No target algebra, state basis or theorem statement is passed to this lane.
Dir.mktmpdir("satori-actions") do |dir|
  raw = File.join(__dir__, "actions.sat")
  negative = File.join(__dir__, "bad_actions.sat")
  # Initial rank, closed rank, closure rounds, chosen coordinates, embedding and product.
  cases = {
    "drift" => [1, 1, 1, "closure", ["a-2*b/3"], ["p+u"]],
    "glide" => [1, 2, 2, "logarithm", ["a", "-a^2/2"], ["p+u", "q+v"]],
    "flow" => [2, 2, 1, "parameters", ["a"], ["p+u"]],
    "cascade" => [1, 3, 3, "logarithm", ["a", "-a^2/2", "a^3/3"], ["p+u", "q+v", "r+w"]],
    "rotor" => [1, 2, 2, "translated", ["a", "1"], ["p*v+q*u", "q*v-p*u"]],
    "boost" => [1, 2, 2, "translated", ["a", "1"], ["p*v+q*u", "q*v+5*p*u/3"]],
    "shear" => [2, 2, 1, "translated", ["1+a", "b"], ["p*u", "p*v+q*u"]],
    "affine" => [2, 2, 1, "translated", ["1+a", "a^2"], ["p*u", "q+p*v"]],
    "central" => [2, 3, 2, "closure", ["a", "b", "0"], ["p+u", "q+v", "r+w+p*v"]],
    "quad" => [1, 3, 2, "closure", ["a", "0", "0"], ["p+u", "q+v+2*p*u", "r+w+p*u^2+q*u"]],
    "cubic" => [1, 4, 2, "closure", ["a", "0", "0", "0"],
                ["p+u", "q+v+3*p*u", "r+w+3*p*u^2+2*q*u", "s+t+p*u^3+q*u^2+r*u"]],
    "slant" => [2, 2, 1, "translated", ["a+2*b+1", "b+1/3"],
                ["3*(q*u+p*v-3*q*v)", "2*(q*u+p*v-p*u/3)-3*q*v"]]
  }
  norms = { "rotor" => "p^2+q^2", "boost" => "q^2-5*p^2/3", "shear" => "p^2", "slant" => "p^2+(3*q-p)^2" }
  input = File.read(raw)
  dims = input.scan(/^-> (\w+)\./).flatten.tally
  abort "unexpected action inputs" unless dims.keys == cases.keys
  proof, ok, elapsed = run(satori, "discover-structure", raw)
  abort proof unless ok && proof.start_with?(input.strip) && !proof.match?(/^import /)
  statements = []
  comparisons = []
  cases.each do |name, (initial, rank, rounds, route, seed, product)|
    n = product.size
    summary = "-- #{name} generators #{initial} -> #{rank}, rounds #{rounds}, DETOUR #{route}, dimension #{n}, cost "
    abort "wrong grammar for #{name}" unless proof.include?(summary)
    laws = %w[embed identity compose].to_h { |key| [key, dims.fetch(name)] }
    %w[left right assoc].each { |key| laws[key] = n }
    if norms.key?(name)
      %w[distLeft distRight adjoint involution].each { |key| laws[key] = n }
      laws["normMul"] = 1
    end
    laws["comm"] = n unless %w[affine central quad cubic].include?(name)
    %w[undo cancel].each { |key| laws[key] = n } unless route == "translated"
    laws.each { |key, count| count.times { |i| statements << "#{name}.#{key}#{i+1}" } }
    args = %w[drift shear central slant].include?(name) ? "a b" : "a"
    pair = (%w[p q r s].take(n) + %w[u v w t].take(n)).join(" ")
    checks = [["encode", args, seed], ["mul", pair, product]]
    checks << ["norm", "p q", [norms[name]]] if norms.key?(name)
    checks.each do |fn, vars, expected|
      expected.each_with_index do |formula, i|
        label = "#{fn}#{i+1}"
        comparisons << <<~SAT
          + check.#{name}_#{label} (#{vars} : ℝ) : #{name}.#{label} #{vars} = #{formula}
            simp only [#{name}.#{label}] <;> ring
        SAT
      end
    end
  end
  abort "missing or spurious action laws" unless proof.scan(/^\+ ([\w.]+)/).flatten == statements
  puts "Learned #{cases.size} action grammars and proved #{statements.size} laws in #{elapsed.round(3)} s"
  path = File.join(dir, "actions.sat")
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  checks = comparisons.join.scan(/^\+ ([\w.]+)/).flatten
  abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
  puts "Replayed #{statements.size} action proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"

  invalid = File.read(negative).scan(/^-> (\w+)\./).flatten.uniq
  out, ok, = run(satori, "discover-structure", negative)
  abort out unless invalid.size == 9 && !ok && out.strip == "-- discover-structure: unsupported action: #{invalid.join(", ")}"
  puts "Rejected all #{invalid.size} unsupported update families"
end

# Only the scalar form is supplied. Audit both the coordinates and
# the entire ambient product, including axes outside the input image.
Dir.mktmpdir("satori-invariants") do |dir|
  raw = File.join(__dir__, "invariants.sat")
  negative = File.join(__dir__, "bad_invariants.sat")
  cases = {
    "disk" => ["x y", %w[x y], [1, 1]],
    "oblique" => ["x y", %w[x+2*y-3 y], [1, 7]],
    "saddle" => ["x y", %w[x y], [1, -3]],
    "sphere" => ["x y z", %w[x y z 0], [1] * 4],
    "scaled" => ["x y z", %w[2*x 3*y 4*z 0], [1] * 4],
    "unequal" => ["x y", %w[0 x y 0], [1, 2, 3, 6]],
    "hidden" => ["x y z", %w[z-(y-x^2)^2 y-x^2 x 0], [1] * 4],
    "tensor" => ["a b c d", %w[a b c d], [1, 2, 3, 6]],
    "mismatch" => ["a b c d", %w[a b c 0 d 0 0 0], [1] * 4 + [2] * 4],
    "five" => ["a b c d e", %w[a b c d e 0 0 0], [1] * 8],
    "isotropic" => ["x y", %w[y+x/2 y-x/2], [1, -1], "ℚ"],
    "buried" => ["x y z", %w[z-x^2 (x+y)/2 y-x 0], [1, 1, Rational(-1, 4), Rational(-1, 4)], "ℚ"],
    "choice" => ["x y", %w[x+y x], [1, 1]]
  }
  input = File.read(raw)
  abort "unexpected invariants" unless input.scan(/^-> (\w+)/).flatten == cases.keys
  proof, ok, elapsed = run(satori, "discover-invariant", raw)
  abort proof unless ok && proof.start_with?(input.strip) && !proof.match?(/^import /)
  abort "missing recursive coordinate" unless proof.match?(/^-> hidden\.encode1 .*hidden\.encode2 /)
  statements = []
  comparisons = []
  cases.each do |name, (vars, coords, weights, field)|
    d = vars.split.size
    n = weights.size
    field ||= "ℝ"
    route = %w[disk saddle tensor].include?(name) ? "direct table" : "DETOUR cost "
    abort "unexpected lift for #{name}" unless proof.include?("-- #{name} invariant #{d} -> #{n}, #{route}")
    statements.concat(form_laws(name, d, n))
    p = %w[a b c d e f g h].take(n)
    q = %w[u v w x y z r s].take(n)
    norm = weights.each_with_index.map { |t, i| "(#{t})*#{p[i]}^2" }.join("+")
    product = reference_product(p, q, weights)
    [["encode", vars, coords], ["norm", p.join(" "), [norm]], ["mul", (p+q).join(" "), product]].each do |fn, args, targets|
      defs = targets.each_index.map { |i| "#{name}.#{fn}#{i+1}" }.join(", ")
      targets.each_with_index do |target, i|
        label = "#{fn}#{i+1}"
        comparisons << <<~SAT
          + check.#{name}_#{label} (#{args} : #{field}) : #{name}.#{label} #{args} = #{target}
            simp only [#{defs}] <;> ring
        SAT
      end
    end
  end
  abort "missing or spurious invariant proofs" unless proof.scan(/^\+ ([\w.]+)/).flatten == statements
  puts "Discovered #{cases.size} representations and proved #{statements.size} laws in #{elapsed.round(3)} s"
  path = File.join(dir, "invariants.sat")
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  checks = comparisons.join.scan(/^\+ ([\w.]+)/).flatten
  abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
  puts "Replayed #{statements.size} invariant proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"

  invalid = File.read(negative).scan(/^-> (\w+)/).flatten
  out, ok, = run(satori, "discover-invariant", negative)
  abort out unless invalid.size == 9 && !ok && out.strip == "-- discover-invariant: unsupported invariant: #{invalid.join(", ")}"
  puts "Rejected all #{invalid.size} unsupported invariants"
end

# The algebra lane starts from the same scalar data. It asks for an
# explicit product, lower bounds and the full ambient derivation algebra.
Dir.mktmpdir("satori-algebras") do |dir|
  raw = File.join(__dir__, "algebras.sat")
  negative = File.join(__dir__, "bad_algebras.sat")
  cases = {
    "binary" => [2, "ℚ", [1, 3]],
    "triple" => [3, "ℝ", [1] * 4],
    "tilted" => [4, "ℝ", [1, 2, 3, 6]],
    "oct" => [8, "ℝ", [1] * 8],
    "shuffled" => [8, "ℚ", SHUFFLED],
    "partial" => [5, "ℚ", [1, 2, 3, 6, 5, 10, 15, 30]]
  }
  input = File.read(raw)
  abort "unexpected algebra examples" unless input.scan(/^-> (\w+)/).flatten == cases.keys
  proof, ok, elapsed = run(satori, "discover-algebra", raw)
  abort proof unless ok && proof.start_with?(input.strip) && !proof.match?(/^import /)
  statements = []
  comparisons = []
  cases.each do |name, (d, field, weights)|
    n = weights.size
    statements.concat(form_laws(name, d, n))
    statements << "#{name}.upper1"
    if d > 4
      statements << "#{name}.zeroSquare"
      1.upto(d - 1) { |i| statements << "#{name}.rank#{i}" }
    end
    statements << "#{name}.lower"
    # Guard against excluding just a few sparse products or fixing the
    # weights in advance. Every coefficient must be a free parameter.
    lower = proof[/^\+ #{name}\.lower (.+)$/, 1]
    size = d > 4 ? d : d*d
    width = d == 3 ? 3 : d - 1
    abort "restricted lower bound for #{name}" unless lower && lower.scan(/\bw\d\b/).uniq.size == width &&
      lower.scan(/\b[ac]\d+\b/).uniq.size == width * size
    if d > 4
      statements << "#{name}.noCompression"
      args = proof[/^\+ #{name}\.noCompression .+\n    \((.+?) : /, 1]
      abort "restricted product for #{name}" unless args && args.split.uniq.size == width * d
    end

    left = %w[a b c d e f g h].take(d)
    right = %w[u v w x y z s t].take(d)
    args = (left + right).join(" ")
    targets = case name
              when "binary"
                ["a*u-7*b*v", "a*v+b*u+4*b*v"]
              when "partial"
                reference_product(["0"] + left, ["0"] + right, weights)
              when "tilted"
                xy = reference_product(%w[(a+b) b c d], %w[(u+v) v w x], weights)
                xy[0] = "(#{xy[0]})-(#{xy[1]})"
                xy
              else
                reference_product(left, right, weights)
              end
    targets.each_with_index do |target, i|
      comparisons << <<~SAT
        + check.#{name}_pair#{i+1} (#{args} : #{field}) : #{name}.pair#{i+1} #{args} = #{target}
          simp only [#{name}.pair#{i+1}] <;> ring
      SAT
    end
    next if n < 4

    k = n == 8 ? 14 : 3
    abort "wrong derivation dimension for #{name}" unless proof.include?("-- #{name} derivation dimension #{k}\n")
    { "leibniz" => n, "independent" => k, "closed" => n, "skew" => k, "jacobi" => k, "span" => n }.each do |law, count|
      1.upto(count) { |i| statements << "#{name}.#{law}#{i}" }
    end
    # Independently verify <x,Dx> = 0 for all inferred derivations.
    args = ((1..k).map { |i| "t#{i}" } + (1..n).map { |i| "x#{i}" }).join(" ")
    defs = (1..n).map { |i| "#{name}.derive#{i}" }
    tangent = weights.each_with_index.map { |w, i| "#{w}*x#{i+1}*(#{defs[i]} #{args})" }.join("+")
    comparisons << <<~SAT
      + check.#{name}_tangent (#{args} : #{field}) : #{tangent} = 0
        simp only [#{defs.join(", ")}] <;> ring
    SAT
  end
  abort "missing or spurious algebra proofs" unless proof.scan(/^\+ ([\w.]+)/).flatten == statements
  puts "Discovered #{cases.size} products and proved #{statements.size} laws in #{elapsed.round(3)} s"
  path = File.join(dir, "algebras.sat")
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  checks = comparisons.join.scan(/^\+ ([\w.]+)/).flatten
  abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
  puts "Replayed #{statements.size} algebra proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"

  invalid = File.read(negative).scan(/^-> (\w+)/).flatten
  out, ok, = run(satori, "discover-algebra", negative)
  abort out unless invalid.size == 5 && !ok && out.strip == "-- discover-algebra: unsupported invariant: #{invalid.join(", ")}"
  puts "Rejected all #{invalid.size} unsupported algebra inputs"
end

run_roots(satori)
run_cubics(satori)
run_inference(satori)
run_characters(satori)
run_realizations(satori)
run_complements(satori)
run_simple(satori)
run_input(satori)
run_total(satori)
run_exceptional(satori)
