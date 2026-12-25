# frozen_string_literal: true

# Reference the matrix entries, independently of characteristic elimination.
# For upper entries u,v,w the mixed term is 2 Re((u w) conj(v)).
def determinant_checks(name, d, field, split)
  h = "#{name}Herm"
  entry = ->(i, j) { "(check.#{name}_m#{i}#{j} x)" }
  mul = lambda do |u, v, k|
    next "#{name}Split.op #{u} #{v} #{k}" if split

    args = [u, v].flat_map { |vec| (1..d).map { |i| "(#{vec} #{i})" } }
    "#{name}.mul#{k} #{args.join(" ")}"
  end
  defs = split ? ["#{name}Split.op"] : (1..d).map { |i| "#{name}.mul#{i}" }
  defs += [0, 1, 2].permutation(2).map { |i, j| "check.#{name}_m#{i}#{j}" }
  prod = "check.#{name}_product"
  branches = (1..d).map { |k| "if i = #{k} then #{mul.call(entry.call(0,1), entry.call(1,2), k)} else " }.join
  mixed = mul.call("(#{prod} x)", entry.call(2,0), 1)
  mixed = split ? "#{mixed} + #{mul.call("(#{prod} x)", entry.call(2,0), 2)}" : "2*(#{mixed})"
  norms = [[1, 2], [0, 2], [0, 1]].map do |i, j|
    "(#{mul.call(entry.call(i,j), entry.call(j,i), 1)})"
  end
  minors = norms.each_with_index.map { |norm, i| "x #{i+1}*#{norm}" }
  <<~SAT
    -> #{prod} (x : ℕ → #{field}) (i : ℕ) : #{field} := #{branches}0
    + check.#{name}_trace (x : ℕ → #{field}) : #{h}.trace x = x 1 + x 2 + x 3
      simp only [#{h}.trace] <;> ring
    + check.#{name}_second (x : ℕ → #{field}) :
        #{h}.second x = x 1*x 2 + x 2*x 3 + x 3*x 1 - (#{norms.join(" + ")})
      simp only [#{h}.second, #{defs.join(", ")}] <;> ring
    + check.#{name}_det (x : ℕ → #{field}) :
        #{h}.det x = x 1*x 2*x 3 - (#{minors.join(" + ")}) + #{mixed}
      simp only [#{h}.det, #{prod}, #{defs.join(", ")}] <;> ring
  SAT
end

# Check the published normalization, including both cubic terms, and
# ask the checker for the FTS axiom again using the public operations.
def freudenthal_checks(h, field)
  a = "(#{h}.upper x)"
  b = "(#{h}.lower x)"
  <<~SAT
    + check.#{h}_quartic (x : ℕ → #{field}) :
        #{h}.quartic x = 8*#{h}.pair (#{h}.sharp #{a}) (#{h}.sharp #{b}) -
        8*(x 1*#{h}.det #{a} + x 2*#{h}.det #{b}) - 2*(#{h}.pair #{a} #{b} - x 1*x 2)^2
      simp only [#{h}.quartic] <;> ring
    + check.#{h}_triple (x y : ℕ → #{field}) :
        3*#{h}.omega (#{h}.triple x x y) (#{h}.triple y y y) = #{h}.omega x y*#{h}.omega (#{h}.triple y y y) x
      exact #{h}.freudenthal x y
    + check.#{h}_tangent (p x : ℕ → #{field}) : #{h}.pair (#{h}.sharp x) (#{h}.derive p x) = 0
      exact #{h}.tangent p x
  SAT
end

def expanded_cubic(input, proof, name, d, field, type)
  abort "wrong cubic input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  labels = form_laws(name, d, d)
  checks = []
  h = "#{name}Herm"
  n = 3*d + 3
  if type
    laws, refs = root_checks(proof, name + "Split", d == 4 ? "A1" : "G2", d, field, false)
    labels.concat(laws)
    checks.concat(refs)
    laws, refs = root_checks(proof, h, type, n, field, true, cubic: true)
    labels.concat(laws)
    checks.concat(refs)
  else
    abort "wrong stabilizer" unless proof.lines.map(&:chomp).include?("-- #{h} dimension 27 stabilizer 78")
    %w[unit comm jordan preserve span].each { |law| 1.upto(n) { |i| labels << "#{h}.#{law}#{i}" } }
    1.upto(78) { |i| labels << "#{h}.independent#{i}" }
  end
  expected = "-- #{h} Freudenthal dimension #{2*n+2} quartic -2 4 -2 -8 -8 8"
  abort "wrong Freudenthal coefficients" unless proof.lines.map(&:chomp).include?(expected)
  %w[degree normalized traceForm associative newtonTwo newtonThree polarized symmetric gradient linearized
     transpose tangent traceMotion pairMotion nonzero linear alternating quarticValue swap cycle freudenthal].each { |law| labels << "#{h}.#{law}" }
  %w[characteristic adjugate adjoint differential].each { |law| 1.upto(n) { |i| labels << "#{h}.#{law}#{i}" } }
  1.upto(2*n+2) { |i| labels << "#{h}.nondegenerate#{i}" }
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "missing or spurious cubic laws" unless statements.sort == labels.sort
  checks.concat(hermitian_checks(name, d, field, split: !type.nil?))
  checks << determinant_checks(name, d, field, !type.nil?)
  checks << freudenthal_checks(h, field)
  text = ([proof] + checks).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

def run_cubics(satori)
  cases = { "roots_small" => ["quat", 4, "ℚ", "A5"], "roots_split" => ["cayley", 8, "ℝ", "E6"],
            "albert" => ["octonion", 8, "ℝ", nil] }
  Dir.mktmpdir("satori-cubic") do |dir|
    cases.each do |file, args|
      raw = File.join(__dir__, "#{file}.sat")
      proof, ok, elapsed = run(satori, "discover-cubic", raw)
      abort proof unless ok
      text, statements, checks = expanded_cubic(File.read(raw), proof, *args)
      label = args.last || "definite Albert"
      puts "Discovered #{label} cubic and Freudenthal system with #{statements.size} proofs in #{elapsed.round(3)} s"
      path = File.join(dir, "#{file}.sat")
      File.write(path, text)
      out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
      puts "Replayed #{statements.size} cubic proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"
    end
    invalid = File.read(File.join(__dir__, "bad_roots.sat")).split("\n\n").drop(1)
    bad = File.join(dir, "invalid.sat")
    File.write(bad, invalid.join("\n\n"))
    names = invalid.map { |src| src[/^-> (\w+)/, 1] }
    out, ok, = run(satori, "discover-cubic", bad)
    abort out unless names.size == 4 && !ok && out.strip == "-- discover-cubic: unsupported invariant: #{names.join(", ")}"
    puts "Rejected all #{names.size} unsupported cubic inputs"
  end
end
