# frozen_string_literal: true

# Independently exhaust the defining characters up to the candidate
# dimension. Compute highest multiplicity by subtracting weight counts,
# without using the solver's support inequalities or raising tests.
def carrier_partitions(total, largest = total, parts = [], &block)
  return yield parts if total.zero?

  [total, largest].min.downto(1) do |part|
    carrier_partitions(total - part, part, parts + [part - 1], &block)
  end
end

def check_classical_minimum(k, bound)
  witnesses = []
  tested = 0
  %i[sl so sp].each do |family|
    2.step do |r|
      dim = { sl: r*r - 1, so: r*(r - 1)/2, sp: r*(r + 1)/2 }.fetch(family)
      break if dim > bound
      next if (family == :so && r < 5) || (family == :sp && r.odd?)

      carrier_partitions(r) do |strings|
        next if family != :sl && strings.tally.any? { |a, m| m.odd? && a.odd? == (family == :so) }

        weights = strings.flat_map { |a| (-a).step(a, 2).to_a }
        character = Hash.new(0)
        weights.each_with_index do |u, i|
          weights.each_with_index do |v, j|
            next if (family == :so && j <= i) || (family == :sp && j < i)

            character[family == :sl ? u - v : u + v] += 1
          end
        end
        tested += 1
        next if character[k] == character[k + 2]

        abort "unexpected #{family}(#{r}) on #{strings}" if dim < bound || character[k] < character[k + 2]
        witnesses << [family, r]
      end
    end
  end
  expected = k == 5 ? [[:so, 9], [:sp, 8]] : [[:sl, 5]]
  abort "incorrect sharp families" unless witnesses.uniq == expected
  puts "Checked #{tested} classical characters through dimension #{bound} for weight #{k}"
end

# Read the inclusion and the entire adjoint operator of the normalized
# coroot. Compare all weight multiplicities, including unmarked strings.
def check_carrier_weights(proof, h, ops, width, strings)
  text = proof[/^-> #{h}\.include .*? :=\n((?:    .*\n)+)/, 1]
  cols = Array.new(width + 3) { {} }
  text.scan(/if i = (\d+) then (.*?) else/) do |i, row|
    row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(([px]) (\d+)\)/) do |q, arg, j|
      cols.fetch(j.to_i - 1 + (arg == "p" ? 0 : 3))[i.to_i] = Rational(q || 1)
    end
  end
  abort "dependent marked vectors" unless simple_rank(cols.map(&:dup)) == width + 3
  ad = Matrix.zero(ops.size)
  cols[2].each do |j, q|
    ops.fetch(j).each { |i, k, c| ad[i - 1, k - 1] += (width - 1)*q*c }
  end
  weights = strings.flat_map { |k| (-k).step(k, 2).to_a }
  abort "incorrect adjoint character" unless ad.diagonal? && ad.each(:diagonal).sort == weights.sort
end

def check_simplicity(satori, path)
  tests = {
    "multiplicity" => ["string", {
      "double.rat" => ["(iso : K x (function.iterate F a x) = 0)", "(iso : K x (function.iterate F a x) = 1)"],
      "unique.real" => ["n < a+a+2", "n ≤ a+a+2"]
    }],
    "realization" => ["carrier", {
      "faithful" => ["(nv : v ≠ z)", "(nv : v = z)"],
      "derive" => ["(ef : br e f = h)", "(ef : br e f = z)"],
      "from_simple.real" => ["(model : carrier.Model.real mix z br n", "(model : carrier.Model.real mix z br (n+1)"]
    }],
    "linear" => ["linear", {
      "rank" => ["d = r+r", "d = r+r+2"],
      "image" => ["(live : ∃ u, T u ≠ o)", "(live : ∃ u, T u = o)"],
      "minimum" => ["bottom = 7", "bottom = 8"],
      "obstruction" => ["t = 10", "t = 5"]
    }],
    "form" => ["pairing", {
      "project" => ["(dis : ∀ x, P x → Q x → x = o)", "(dis : ∀ x, P x → Q x → x = x)"],
      "gram" => ["if i+j = k then", "if i+j = k+1 then"],
      "realize" => ["(cost : pairing.affordable n r", "(cost : pairing.affordable (n+1) r"]
    }],
    "gap" => ["gap", {
      "bound.rat" => ["bound = 18", "bound = 19"],
      "bound.real" => ["bound = 15", "bound = 16"],
      "contradiction.real" => ["(active : br h x ≠ o)", "(active : br h x = o)"]
    }]
  }
  tests.each do |file, (prefix, changes)|
    prelude = File.expand_path("../../prelude/algebra/sl2_#{file}.sat", __dir__)
    src = File.read(prelude)
    abort "unexpected #{file} axiom" if src.match?(/^\s*(?:@\[[^\]]+\]\s*)?axiom\b/)
    out, ok, = run(satori, "--audit", "--no-cache", prelude)
    names = src.scan(/^\+ ([\w.]+)/).flatten
    abort out unless ok && out.scan(/^✓ ([\w.]+) :/).flatten == names
    check_ambient_failures(satori, path, src, prefix, changes)
    puts "Audited #{names.size} #{file} theorems and rejected #{changes.size} mutations"
  end
end

# Read complex matrices from the emitted actions. Close their *real*
# Lie span by exact row reduction on the two rational components.
def unitary_span(generators)
  queue = generators.dup
  pivots = {}
  until queue.empty?
    x = queue.shift
    v = x.to_a.flatten.flat_map { |z| [z.real, z.imag] }
    v.each_with_index do |a, i|
      next if a.zero?

      if (row = pivots[i])
        row.each { |j, q| v[j] -= a*q }
      else
        pivots[i] = v.each_index.filter_map { |j| [j, v[j].quo(a)] unless v[j].zero? }.to_h
        generators.each { |g| queue << g*x - x*g }
        break
      end
    end
  end
  pivots.size
end

def check_unitary(proof, labels, name, width)
  h = "#{name}Unitary"
  r = { 6 => 7, 9 => 5 }.fetch(width)
  law = proof[/^\+ #{name}Grade\.linearBound .*?(?=^  obtain )/m]
  abort "representation bound requires a form" unless law&.end_with?(" : #{r} ≤ r\n") &&
    law.include?("carrier.Linear.") && law.include?("linear.Imag") &&
    law.include?(".sourceAction") && law.include?(".sourceBracket") &&
    !law.match?(/carrier\.(?:Model|Matrix|cost)|string\.Form/)
  abort "wrong type A cost" unless proof.match?(/^\+ #{name}Grade\.linearCost .* : #{r*r-1} ≤ n$/)
  %w[symmetric alternating preserveRe preserveIm traceRe traceIm].each do |law|
    abort "missing #{law}" unless labels.include?("#{h}.#{law}")
  end
  %w[recover inverseRe inverseIm bracketRe bracketIm].each do |law|
    n = law == "recover" ? width+3 : r
    abort "missing #{law}" unless (1..n).all? { |i| labels.include?("#{h}.#{law}#{i}") }
  end
  rows = lambda do |part, &block|
    body = proof[/^-> #{h}\.#{part} .*? :=\n((?:    .*\n)+)/, 1]
    abort "missing #{part}" unless body
    body.scan(/if i = (\d+) then (.*?) else/) { |i, row| block.call(i.to_i-1, row) }
  end
  gram = Matrix.zero(r)
  ops = Array.new(width+3) { Matrix.zero(r) }
  [1, 1i].each_with_index do |factor, part|
    rows.call(%w[gr gi][part]) do |i, row|
      row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(u (\d+)\)/) do |q, j|
        gram[i, j.to_i-1] += factor*Rational(q || 1)
      end
    end
    rows.call(%w[re im][part]) do |i, row|
      terms = row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(([px]) (\d+)\)\)\*\(u (\d+)\)/)
      abort "unparsed matrix" unless terms.size == row.scan(/\(u /).size
      terms.each do |q, kind, l, j|
        ops.fetch(l.to_i-1 + (kind == "x" ? 3 : 0))[i, j.to_i-1] += factor*Rational(q || 1)
      end
    end
  end
  # An involutory Hermitian matrix with trace 1 has signature
  # ((r+1)/2, (r-1)/2). Check the full ambient dimension independently.
  abort "bad signature" unless gram == gram.adjoint && gram*gram == Matrix.identity(r) && gram.trace == 1
  abort "outside su" unless ops.all? { |x| x.trace.zero? && x.adjoint*gram + gram*x == Matrix.zero(r) }
  f, e, t, *xs = ops
  abort "bad triple" unless e*f - f*e == t && (t*e - e*t)*(width-1) == e*2 && (f*t - t*f)*(width-1) == f*2
  abort "bad highest line" unless e*xs.last == xs.last*e && t*xs.last - xs.last*t == xs.last
  abort "incomplete unitary algebra" unless unitary_span(ops) == r*r-1
end

def check_carriers(satori, path)
  check_simplicity(satori, path)
  prelude = File.expand_path("../../prelude/algebra/sl2_carrier.sat", __dir__)
  src = File.read(prelude)
  abort "unexpected carrier axiom" if src.match?(/^\s*axiom\b/)
  out, ok, = run(satori, "--audit", "--no-cache", prelude)
  names = out.scan(/^✓ carrier\.(\w+) /).flatten
  abort out unless ok && %w[detect exterior symmetric quintic octic].all? { |name| names.include?(name) }
  check_ambient_failures(satori, path, src, "carrier",
    "detect" => ["(top : E v = o)", "(top : E v = v)"],
    "quintic" => ["36 ≤ n", "37 ≤ n"], "octic" => ["24 ≤ n", "25 ≤ n"],
    "exterior" => ["z u v + z v u", "z u v - z v u"],
    "symmetric" => ["z u v = z v u", "z u v = -z v u"])
  puts "Audited #{names.size} matrix carrier theorems"

  [["quintic", 6, 18, 36, "C4", [10, 6, 5, 5, 2, 0, 0, 0]],
   ["octic", 9, 15, 24, "A4", [8, 6, 4, 2]]].each do |name, width, floor, n, type, strings|
    check_classical_minimum(width - 1, n)
    raw = File.read(File.join(__dir__, "tensor_#{name}.sat"))
    h = "#{name}Grade"
    # Keep the theorem about the unmodified input separate from the
    # conditional classification route, even with identical options.
    File.write(path, raw)
    out, ok, = run(satori, "discover-extension", "--prove-input", "--height", "1", path)
    abort "silently assumed classification" if ok || out.include?("carrier.Matrix")
    shear = raw.sub(/:=.*/m) { |body| body.gsub(/\ba\b/, "(a+17*b)") }
    rotated = raw.tr("ℚ", "ℝ").sub(/:=.*/m) { |body| body.gsub(/\b[abc]\b/, "a" => "b", "b" => "c", "c" => "a") }
    scaled = raw.sub(/:=.*/m) { |body| body.gsub(/\b[ab]\b/, "a" => "(-3*b)", "b" => "(a/2)") }
    [raw, raw.tr("ℚ", "ℝ"), shear, rotated, scaled].each do |src|
      mode = [rotated, scaled].include?(src) ? "--bounds" : "--classified"
      File.write(path, src)
      proof, ok, gen = run(satori, "discover-extension", "--prove-input", mode, "--height", "1", path)
      abort proof unless ok
      abort "wrong interval" unless proof.include?("-- #{h} simple dimension bounds #{floor} to #{n}\n")
      if mode == "--classified"
        abort "missing classification boundary" unless proof.include?("-- #{h} minimum assuming carrier.Matrix #{n}\n") &&
          proof.include?("exact carrier.detect n o") && proof.include?("carrier.Matrix n o (br e) (br h)") &&
          proof.include?("carrier.from_simple.") && proof.include?("(model : carrier.Model.") &&
          proof.include?("(small : #{floor} ≤ n → n < #{n} →") && proof.include?("pairing.model.") &&
          %w[classifiedBound representationBound smallBound].all? do |label|
            law = proof[/^\+ #{h}\.#{label} .*?(?=^  \w)/m]
            law&.end_with?(" : #{n} ≤ n\n") && law.include?(".sourceAction") && law.include?(".sourceBracket")
          end
      else
        abort "conditional result in bounds mode" if proof.match?(/carrier\.(?:Model|Matrix)|classifiedBound|representationBound|smallBound|minimum assuming/)
      end
      check_root_data(proof, h, type, n, "adjoint")
      ops = verify_simple_orbit(proof, h, n)
      check_carrier_weights(proof, h, ops, width, strings)
      labels = proof.scan(/^\+ ([\w.]+)/).flatten
      check_unitary(proof, labels, name, width)
      check_source_generators(proof, h, labels, width, n, floor: floor)
      abort "missing simplicity" unless labels.include?("#{h}.simple")
      %w[recover restrict skew jacobi].each do |law|
        count = law == "recover" ? width + 3 : n
        abort "missing #{law}" unless (1..count).all? { |i| labels.include?("#{h}.#{law}#{i}") }
      end
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == labels
      chart = { shear => " shear", rotated => " permutation", scaled => " rescaling" }[src]
      unitary = width == 6 ? "su(4,3)" : "su(3,2)"
      puts "#{name} #{src[/[ℚℝ]/]}#{chart} #{mode} #{floor}..#{n} #{type} and #{unitary}, #{labels.size} proofs, #{(gen+audit).round(3)} s"
      next unless src == raw

      check_ambient_failures(satori, path, proof, h,
        "linearBound" => [" ≤ r\n", " < r\n"],
        "smallBound" => ["n < #{n} →", "n < #{n-1} →"],
        "abstractBound" => [" : #{floor} ≤ n", " : #{floor+1} ≤ n"],
        "representationBound" => [" : #{n} ≤ n", " : #{n+1} ≤ n"],
        "classifiedBound" => [" = o → x 1 = 0", " = o → x 1 = 1"],
        "restrict1" => [" = ", " = 1 + "])
      check_ambient_failures(satori, path, proof, "#{name}Unitary",
        "preserveIm" => [" = 0", " = 1"],
        "inverseRe1" => [" = u 1", " = 2*u 1"])
    end
  end
end

def check_unbounded(satori, path)
  out, ok, = run(satori, "discover-extension", "--unbounded", File.join(__dir__, "tensor_obstructions.sat"))
  abort out unless !ok && out.include?("trace obstruction")
  [%w[--unbounded --height 2], %w[--classified], %w[--bounds], %w[--prove-input --bounds --classified], %w[--prove-input --unbounded]].each do |opts|
    out, ok, = run(satori, "discover-extension", *opts, File.join(__dir__, "tensor_quad.sat"))
    abort out unless !ok && out.start_with?("usage:")
  end
  [["height5", %w[--unbounded --max-copies 1], "unbounded search reached height 5"],
   ["quad", %w[--unbounded --dimension 55], "quadGrade copies 5 unknowns 265 auxiliary 10 Jacobi 26235"],
   ["cubic", %w[--prove-impossible --copies 5], "+ discStab.noParity5 "],
   ["cubic", %w[--prove-impossible --copies 11], "+ discStab.noParity11 "]].each do |name, opts, expected|
    proof, ok, = run(satori, "discover-extension", *opts, File.join(__dir__, "tensor_#{name}.sat"))
    abort "missing #{expected}" unless ok && proof.include?(expected)
    check_root_data(proof, "quadGrade", "B5", 55, "adjoint") if name == "quad"
    if opts.last == "11"
      abort "ambiguous copy indices" unless proof.include?("(j1_11 :") && proof.include?("(j11_1 :")
    end
    File.write(path, proof)
    out, ok, = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == proof.scan(/^\+ ([\w.]+)/).flatten
    puts "#{name} #{expected.strip} audited"
  end
end
