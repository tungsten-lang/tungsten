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

def check_carriers(satori, path)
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

  [["quintic", 6, 36, "C4", [10, 6, 5, 5, 2, 0, 0, 0]],
   ["octic", 9, 24, "A4", [8, 6, 4, 2]]].each do |name, width, n, type, strings|
    check_classical_minimum(width - 1, n)
    raw = File.read(File.join(__dir__, "tensor_#{name}.sat"))
    h = "#{name}Grade"
    # Keep the theorem about the unmodified input separate from the
    # conditional classification route, even with identical options.
    File.write(path, raw)
    out, ok, = run(satori, "discover-extension", "--prove-input", "--height", "1", path)
    abort "silently assumed classification" if ok || out.include?("carrier.Matrix")
    [raw, raw.tr("ℚ", "ℝ"), raw.sub(/:=.*/m) { |body| body.gsub(/\ba\b/, "(a+17*b)") }].each do |src|
      File.write(path, src)
      proof, ok, gen = run(satori, "discover-extension", "--prove-input", "--classified", "--height", "1", path)
      abort proof unless ok
      abort "wrong scope" unless proof.include?("-- #{h} minimum assuming carrier.Matrix #{n}\n")
      check_root_data(proof, h, type, n, "adjoint")
      ops = verify_simple_orbit(proof, h, n)
      check_carrier_weights(proof, h, ops, width, strings)
      labels = proof.scan(/^\+ ([\w.]+)/).flatten
      check_source_generators(proof, h, labels, width, n, classified: true)
      abort "missing simplicity" unless labels.include?("#{h}.simple")
      %w[recover restrict skew jacobi].each do |law|
        count = law == "recover" ? width + 3 : n
        abort "missing #{law}" unless (1..count).all? { |i| labels.include?("#{h}.#{law}#{i}") }
      end
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == labels
      puts "#{name} #{src[/[ℚℝ]/]}#{' shear' if src.include?('17*b')} classified minimum #{n} #{type}, #{labels.size} proofs, #{(gen+audit).round(3)} s"
      next unless src == raw

      check_ambient_failures(satori, path, proof, h,
        "classifiedBound" => [" = o → x 1 = 0", " = o → x 1 = 1"],
        "restrict1" => [" = ", " = 1 + "])
    end
  end
end

def check_unbounded(satori, path)
  out, ok, = run(satori, "discover-extension", "--unbounded", File.join(__dir__, "tensor_obstructions.sat"))
  abort out unless !ok && out.include?("trace obstruction")
  [%w[--unbounded --height 2], %w[--classified], %w[--prove-input --unbounded]].each do |opts|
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
