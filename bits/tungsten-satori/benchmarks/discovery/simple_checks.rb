# frozen_string_literal: true

# Independently read the printed bracket as matrices. Close the two
# rational spans using normalized rows, without reading any proof words
# or trusting the Dynkin type. Indices below are one-based.
def simple_span(seed, operators)
  simple_rank([seed], operators)
end

def simple_rank(pending, operators = {}, dimension = operators.size)
  pivots = {}
  until pending.empty?
    row = pending.pop
    until row.empty?
      i = row.keys.min
      coeff = row.fetch(i)
      if pivots.key?(i)
        pivots[i].each { |j, q| row[j] = row.fetch(j, 0) - coeff*q }
        row.delete_if { |_, q| q.zero? }
      else
        pivots[i] = row.transform_values { |q| q.quo(coeff) }
        return pivots.size if pivots.size == dimension
        operators.each_value { |matrix| pending << simple_apply(matrix, pivots[i]) }
        break
      end
    end
  end
  pivots.size
end

def simple_apply(matrix, v)
  result = Hash.new(0)
  matrix.each { |i, j, q| result[i] += q*v.fetch(j, 0) }
  result.delete_if { |_, q| q.zero? }
end

def simple_operators(proof, h, n)
  operators = (1..n).to_h { |j| [j, []] }
  rows = proof.scan(/^-> #{h}\.b(\d+) .*? := (.+)$/)
  abort "missing rows" unless rows.map { |i, _| i.to_i } == (1..n).to_a
  rows.each do |k, expression|
    terms = expression.scan(/\((-?\d+(?:\/\d+)?)\)\*\(x (\d+)\*y (\d+) - x (\d+)\*y (\d+)\)/)
    abort "unparsed bracket" unless !terms.empty? && expression.scan(/x \d+/).size == 2*terms.size
    terms.each do |q, i, j, l, m|
      abort "not alternating" unless [i,j] == [m,l] && i != j
      operators.fetch(i.to_i) << [k.to_i, j.to_i, Rational(q)]
      operators.fetch(j.to_i) << [k.to_i, i.to_i, -Rational(q)]
    end
  end
  operators
end

def verify_simple_orbit(proof, h, n)
  seed = proof[/^-- #{h} simple rank-one seed (\d+) orbit #{n} dual #{n}$/, 1].to_i
  abort "invalid seed" unless (1..n).cover?(seed)
  operators = simple_operators(proof, h, n)
  square = operators.fetch(seed)
  form = {}
  (1..n).each do |i|
    column = simple_apply(square, simple_apply(square, { i => 1 }))
    abort "wrong square image" unless (column.keys - [seed]).empty?
    form[i] = column[seed] if column.key?(seed)
  end
  dual = operators.transform_values { |entries| entries.map { |i,j,q| [j,i,q] } }
  abort "proper orbit" unless simple_span({ seed => 1 }, operators) == n
  abort "proper dual orbit" unless simple_span(form, dual) == n
  operators
end

def check_simple_failures(satori, path, proof, h)
  # Each mutation preserves types. Change one statement at a time, so
  # that a later declaration cannot mask the intended failure.
  stab = h.sub(/Grade$/, "Stab")
  mutations = {
    "#{h}.isolate" => [" = ", " = 1 + "],
    "#{h}.simple" => ["(stable : ∀ a u, I u → I (#{h}.bracket a u))", "(stable : ∀ a u : ℕ → ℚ, I u → I u)"],
    "#{stab}.noOne" => ["f (X x) = 0", "f (X x) = 1"],
    "#{stab}.traceBlock" => ["br (H h) (A i) = zero", "br (H h) (A i) = H h"],
    "#{h}.fromJacobi" => ["mix 1 1 (br (br a x) y)", "mix 1 2 (br (br a x) y)"],
    "#{h}.byPairing" => ["(Y t2))) ≠ zero", "(Y t2))) = zero"],
    "#{h}.noTwoSimple" => ["f (e j)*co j z) = f z", "f (e j)*co j z) = f (A z)"]
  }
  mutations.each do |law, (old, changed)|
    broken = proof.sub(/^\+ #{Regexp.escape(law)} .*?(?=^\+ |^-> |\z)/m) { |stmt| stmt.sub(old, changed) }
    abort "absent #{law} test" if proof == broken
    File.write(path, broken)
    out, ok, = run(satori, "--audit", "--no-cache", path)
    abort "accepted or misparsed #{law}" unless !ok && out[/^✗ .*?\(theorem ([\w.]+)\)/, 1] == law
  end
end

def check_projection_cases(satori, dir, file, guards)
  imports, cases, = check_inference(satori, dir, file, guards.size)
  controls = cases.zip(guards).map do |stmt, guard|
    removed = stmt.sub(/\(#{guard} : .*?\)(?= :\s|\n)/, "")
    abort "missing guard #{guard}" if removed == stmt
    removed.sub("problem.", "reject.")
  end
  check_open(satori, dir, imports, controls, guards.size)
end

def run_simple(satori)
  Dir.mktmpdir("satori-simple") do |dir|
    check_projection_cases(satori, dir, "predicate_inference.sat", %w[skew live lin skew right seed skew cycle])
    check_projection_cases(satori, dir, "projected_identities.sat", %w[derive second first expand lin dist observe expand])
    input = File.join(dir, "problem.sat")
    path = File.join(dir, "certificate.sat")
    [
      ["quartic", "A2", 8, 1], ["sextic", "B2", 10, 1], ["cubic", "G2", 14, 2],
      ["quartic", "C3", 21, 3], ["adjoint", "A5", 35, 3], ["shifted", "A5", 35, 3], ["quad", "D5", 45, 4],
      ["quartic", "C3", 21, 3, true]
    ].each do |source, type, n, copies, real|
      src = File.read(File.join(__dir__, "tensor_#{source}.sat"))
      name = src[/^-> (\w+)/, 1]
      h = "#{name}Grade"
      File.write(input, real ? src.tr("ℚ", "ℝ") : src)
      opts = %w[--simple --prove-minimal]
      opts << "--mixed" if copies == 3
      opts.concat(["--dimension", n.to_s]) if copies == 4
      proof, ok, generate = run(satori, "discover-extension", *opts, input)
      abort proof unless ok
      abort "wrong minimum" unless proof.include?("-- #{h} minimum copies #{copies}\n") &&
        proof.match?(/^-- #{h} dimension #{n} adjoint #{n} .* type #{type}$/)
      verify_simple_orbit(proof, h, n)
      labels = proof.scan(/^\+ ([\w.]+)/).flatten
      laws = %w[mixPair isolate simple nonzero]
      laws += %w[minimum] if copies == 2
      laws += %w[size minimum] if copies == 4
      if copies == 3
        laws += %w[auxiliaryOutput moduleOutput detected noTwo fromJacobi byPairing noTwoSimple]
        if source == "shifted"
          abort "missing change of basis" unless proof.match?(/^-- #{name}Stab frame (?!identity )/) &&
            (1..n).all? { |i| labels.include?("#{h}.undo#{i}") && labels.include?("#{h}.redo#{i}") }
        end
        ranks = %w[perfect generated noScalar traceNonzero killH killV isotropic noOne traceBlock]
        abort "missing obstruction" unless ranks.all? { |l| labels.include?("#{name}Stab.#{l}") }
        statement = proof[/^\+ #{h}\.noTwoSimple .*?(?=^  obtain)/m]
        abort "missing decomposition" unless statement && %w[frame split jac auxiliary layout].all? { |l| statement.include?("(#{l} :") }
        abort "assumed projected equation" if statement.match?(/\((?:k|tr|left|right|cycle|block|pair|cross|s\d\d|e\d\d\d) :/)
        abort "assumed metric" if proof.include?("(metric :")
      end
      abort "missing certificate" unless laws.all? { |l| labels.include?("#{h}.#{l}") }
      %w[skew jacobi].each do |l|
        abort "partial #{l}" unless (1..n).all? { |i| labels.include?("#{h}.#{l}#{i}") }
      end
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == labels
      unit = copies == 1 ? "copy" : "copies"
      field = proof[/^-> #{name} .*? : ([ℚℝ]) :=/, 1]
      puts "#{type} over #{field} (#{source}) used #{copies} #{unit}, #{labels.size} proofs, #{(generate+audit).round(3)} s including replay"
      check_simple_failures(satori, path, proof, h) if copies == 3 && n == 21 && !real
    end
    out, ok, = run(satori, "discover-extension", "--simple", "--mixed", "--prove-minimal", "--max-copies", "2", input)
    abort out unless !ok && out.include?("no certified minimum")
    [%w[--mixed --free-complement], %w[--mixed --equivariant], %w[--mixed --unrestricted], %w[--prove-impossible]].each do |opts|
      out, ok, = run(satori, "discover-extension", "--simple", *opts, input)
      abort out unless !ok && out.start_with?("usage:")
    end
    puts "Rejected seven broken proofs, bounded search exhaustion and incompatible modes"
  end
end
