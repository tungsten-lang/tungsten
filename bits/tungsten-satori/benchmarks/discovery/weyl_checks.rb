# frozen_string_literal: true

# Compare integer polynomials, independently of the large specialization
# and leading-coefficient argument used by the proof checker.
def weyl_multiply(poly, powers)
  powers.reduce(poly) do |p, n|
    out = Array.new(p.size + n, 0)
    p.each_with_index do |v, i|
      out[i] -= v
      out[i+n] += v
    end
    out
  end
end

# Read the square from the generated orbit indices. Recompute the
# orbit independently, then price the surviving highest weights.
def check_pieri(proof, type, head, weights, cartan, coroots)
  square = proof.scan(/^-- square row (\d+) labels ([\d,]+)$/)
  unless weights.flatten.all? { |x| x.abs <= 1 }
    abort "applied Pieri to #{type} #{head}" unless square.empty? && !proof.include?("wc.Pieri") &&
      proof.include?("exact wc.character ")
    return
  end

  abort "missing #{type} Pieri proof" unless proof.include?("exact wc.pieri ") &&
    proof.include?("+ highest.squareDimensions : weyl.squareDimensions ") &&
    proof.include?("exact wc.square ") && proof.include?("exact wc.single ") && !proof.include?("wc.paths")
  orbit = short_orbit(cartan, head.index(1))
  abort "wrong #{type} orbit" unless weights.sort == orbit.sort
  expected = orbit.filter_map do |w|
    sum = head.zip(w).map(&:sum)
    sum if sum.min >= 0
  end
  labels = square.map do |row, text|
    w = text.split(",").map(&:to_i)
    abort "wrong #{type} square index" unless head.zip(weights.fetch(Integer(row))).map(&:sum) == w
    w
  end
  abort "incomplete #{type} square" unless labels.sort == expected.sort
  dims = labels.map do |w|
    size = coroots.reduce(1) { |z, a| z * Rational(a.each_index.sum { |j| a[j]*(w[j]+1) }, a.sum) }
    abort "nonintegral Weyl dimension" unless size.denominator == 1
    size.to_i
  end
  reported = proof.scan(/^-- square dimension (\d+) (\d+)$/).map { |row, size| [Integer(row), Integer(size)] }
  expected_sizes = square.zip(dims).map { |(row, _), size| [Integer(row), size] }
  abort "wrong #{type} constituent dimensions" unless reported == expected_sizes
  dims.sort!
  abort "wrong #{type} tensor dimension" unless dims.sum == weights.size**2
  abort "wrong E7 summands" if type == "E7" && dims != [1,133,1463,1539]
  puts "#{type} #{weights.size} squared gives #{dims.join(" + ")}"
end

def check_specialization(proof, type, head, dimension)
  _, count, _, cartan = ROOT_TYPES.fetch(type)
  coroots = tensor_coroots(cartan, count)
  inverse = Matrix.rows(cartan).inverse
  rows = proof.scan(/^-- weight ([-\d,]+) multiplicity (\d+)$/)
  weights = rows.flat_map { |v, m| [v.split(",").map(&:to_i)] * m.to_i }
  abort "wrong #{type} spectrum" unless weights.size == dimension && weights.first == head
  check_pieri(proof, type, head, weights, cartan, coroots)
  depths = weights.map do |v|
    root = inverse * (Vector.elements(head) - Vector.elements(v))
    abort "invalid lowering path" unless root.all? { |x| x.denominator == 1 && x >= 0 }
    root.sum.to_i
  end
  trace = Array.new(depths.max + 1, 0)
  depths.each { |n| trace[n] += 1 }
  numerator = coroots.map { |a| a.each_index.sum { |i| a[i] * (head[i]+1) } }
  abort "wrong #{type} principal character" unless weyl_multiply(trace, coroots.map(&:sum)) == weyl_multiply([1], numerator)
  args = "#{cartan.size} #{count/2} highest.coroot"
  abort "missing #{type} specialization" unless proof.include?("+ highest.grading : weyl.graded ") &&
    proof.include?("+ highest.formula : wc.Formula #{cartan.size} #{dimension} highest.a highest.v") &&
    proof.include?("exact wc.tensor ") &&
    proof.include?("+ highest.inventory : weyl.inventory ") &&
    proof.include?("exact weyl.sample #{args} highest.head #{dimension} highest.depth") &&
    proof.include?("+ highest.dimension : weyl.value #{args} highest.head = #{dimension} * weyl.value")
  trace
end

def weyl_examples(satori)
  lines = ["import algebra.quotient_e6", "import algebra.quotient_e7", "import algebra.weyl_dimension",
           "import algebra.f4_moments"]
  examples = [
    ["symplectic", "E7", [0,0,0,0,0,1,0], 56, %w[--form alternating]],
    ["string", "A1", [8], 9, nil],
    ["minimal", "E6", [1,0,0,0,0,0], 27, %w[--form none]],
    ["opposite", "E6", [0,0,0,0,1,0], 27, nil],
    ["short", "F4", [0,0,0,1], 26, []],
    ["seven", "G2", [0,1], 7, []],
    ["alternating", "C3", [0,0,1], 14, %w[--dimension 14 --form alternating]],
    ["mixed", "A2", [2,1], 15, nil],
    ["wedge", "A3", [0,1,0], 6, nil],
    ["adjoint", "A3", [1,0,1], 15, nil],
    ["exterior", "A4", [0,1,0,0], 10, nil],
    ["spin", "B3", [0,0,1], 8, nil],
    ["natural", "C4", [1,0,0,0], 8, nil],
    ["halfSpin", "D4", [0,0,0,1], 8, nil]
  ]
  traces = {}
  examples.each do |name, type, head, dim, flags|
    args = flags ? [*flags, type] : [type, head.join(",")]
    proof, ok, = run(satori, "discover-highest", "--weyl", *args)
    abort proof unless ok
    traces[name] = check_specialization(proof, type, head, dim)
    if type == "E7"
      # The imported quotient already checks the expensive rows. Require
      # the command to reproduce them byte for byte, then audit its extra
      # principal specialization against those same definitions.
      table = File.read(File.expand_path("../../prelude/algebra/highest_e7.sat", __dir__))
      rows = table[table.index("-- small.E7 dimension")..]
      certificate = proof[proof.index("-- highest dimension")..].gsub("highest.", "small.E7.").sub("-- highest ", "-- small.E7 ")
      abort "stale E7 quotient or wrong form" unless certificate.start_with?(rows) &&
        rows.include?("hw.table 7 small.E7.a 2 56") && rows.include?("hw.pairDense 7 56 2")
      lines << certificate.delete_prefix(rows)
    else
      lines << proof.lines.reject { |l| l.start_with?("import ") }.join.gsub("highest.", "#{name}.")
    end
  end
  abort "dual characters disagree" unless traces["minimal"] == traces["opposite"]
  [["E6", 26], ["E6", 28], ["E7", 55]].each do |type, d|
    key = d == 28 ? "--dimension" : "--max-dimension"
    text, ok, = run(satori, "discover-highest", "--prove-impossible", key, d.to_s, type)
    _, roots, _, matrix = ROOT_TYPES.fetch(type)
    abort "wrong #{type} gap" unless ok && text.include?("+ highest.noCharacter ") &&
      text.include?("weyl.dimension #{matrix.size} #{roots/2}") && text.include?("(hi : d ≤ #{d})")
    lines << text.delete_prefix("import algebra.weyl_dimension\n").gsub("highest.", "gap#{d}.")
  end
  { "E6" => 27, "E7" => 56 }.each do |type, size|
    out, ok, = run(satori, "discover-highest", "--prove-impossible", "--dimension", size.to_s, type)
    abort "excluded a realized #{type} dimension" if ok || !out.include?("dimension #{size} attained")
  end
  puts "Matched #{examples.size} principal character polynomials, including both E6 duals"
  lines.join("\n")
end

def audit_weyl(satori, path, src)
  File.write(path, src)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  names = src.scan(/^\+ ([\w.]+)/).flatten
  abort out unless ok && names.uniq == names && out.scan(/^✓ ([\w.]+) :/).flatten == names
  puts "Audited #{names.size} generated claims"
end

def damage_weyl(satori, path, src)
  bad = {
    "symmetry" => "hw.signedPair 7 56 1 small.E7.e small.E7.f small.E7.q small.E7.inv small.E7.mate",
    "mate" => "hw.mate 56 small.E7.q (fun b => b)",
    "lost" => "wc.parts 6 27 minimal.v minimal.squareHead (fun b => 0)",
    "extra" => "wc.parts 6 27 minimal.v minimal.squareHead (fun b => 1)",
    "dimension" => "weyl.squareDimensions 6 36 minimal.coroot 27 minimal.v minimal.keep minimal.squareLabels (fun b => 0)",
    "notShort" => "wc.short 2 15 mixed.v",
    "wrongHead" => "wc.leading 2 15 mixed.v",
    "moment" => "moment.matches 16 1 (fun i => 32) 48 (fun i => 0) 2",
    "reflection" => "wc.stable 6 27 minimal.a minimal.v (fun i b => b)",
    "partner" => "wc.paths 1 9 0 string.a string.v (fun b => b) string.edge string.path",
    "word" => "wc.paths 2 15 1 mixed.a mixed.v mixed.partner (fun b k => 0) mixed.path",
    "depth" => "weyl.graded 6 27 minimal.a minimal.v minimal.f minimal.head (fun b => 0)",
    "character" => "weyl.character 6 36 minimal.coroot minimal.head 27 (fun b => 0) 2",
    "row" => "hw.support 6 27 minimal.e (fun i b => 0)",
    "index" => "hw.support 6 27 minimal.f (fun i b => 27)",
    "size" => "weyl.value 6 36 minimal.coroot minimal.head = 26 * weyl.value 6 36 minimal.coroot (fun j => 0)",
    "diagram" => "weyl.inventory 6 36 small.B6.a minimal.coroot minimal.next"
  }
  lines = ["import algebra.weyl_pieri\n", "import algebra.weyl_dimension\n", "import algebra.highest_e6\n",
           "import algebra.f4_moments\n"]
  lines << "import algebra.highest_paths\n"
  rows = File.read(File.expand_path("../../prelude/algebra/highest_e7.sat", __dir__))
  lines.concat(rows.lines.grep(/^-> small\.E7\.(?:e|f|q|inv|mate) /))
  lines.concat(src.lines.grep(/^-> (?:minimal|string|mixed)\./))
  bad.each { |key, goal| lines << "+ damaged.#{key} : #{goal}\n  decide\n" }
  File.write(path, lines.join)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out if ok || out.scan(/^✗ .*?\(theorem damaged\.(\w+)\)/).flatten != bad.keys || out.scan(/^✗ /).size != bad.size
  puts "Rejected #{bad.size} corrupt claims and exclusions of dimensions 27 and 56"
end

def check_degree16(proof)
  h = "degree16Grade"
  labels = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "wrong choice of construction" unless proof.include?("-- #{h} natural E6 27 Jacobi 76076\n") &&
    proof.include?("+ #{h}.inventory ") && proof.include?("-- #{h} sharp simple dimension bound 78 from the input embeddings") &&
    proof.scan(/^-- #{h} module rep\d+ highest p\d+ dimension (\d+)$/).flatten == %w[27 27]
  law = proof[/^\+ #{h}\.rootBound .*?(?=^\+ |^-> |^-- |\z)/m]
  abort "lost the unconditional F4 exclusion" unless law&.include?("torus.between16.rat") &&
    law.include?("branch.link.rat") && law.include?("f4.noMarked") &&
    !law.match?(/moment\.Restriction|f4\.Weighted|sorry|admit/)
  check_root_bound(proof, h, 78, "rat")
  check_source_generators(proof, h, labels, 17, 78, floor: 20)
  ops = verify_simple_orbit(proof, h, 78)
  check_simple_witness(labels, h, 17, 78)
  _, rank, roots = check_root_data(proof, h, "E6", 78, "adjoint")
  check_cartan(proof, h, ops, rank, roots)
  check_carrier_weights(proof, h, ops, 17, [22,16,14,10,8,2])
end

# A second obstruction avoids Dynkin label bounds. Evaluate the actual
# weights instead of the scaled moment polynomials in the formal proof.
def check_f4_moments
  moments = (0..31).map do |k|
    weights = (-k).step(k, 2)
    [weights.sum { |w| w**2 }, weights.sum { |w| w**4 }]
  end
  residuals = []
  carrier_partitions(52 - 17 - 3) do |rest|
    rows = [16, 2, *rest].map { |k| moments.fetch(k) }
    residuals << (108*rows.sum(&:last) - 5*rows.sum(&:first)**2).abs
  end
  abort "incomplete F4 exclusion" unless residuals.size == 8349 && residuals.min == 17_216
  roots, = carrier_spectra("F4", [2]*4)
  moment = ->(k) { 2*roots.sum { |w| w**k } }
  abort "wrong F4 trace identity" unless 108*moment.call(4) == 5*moment.call(2)**2
  puts "Excluded all #{residuals.size} residual F4 characters by their second and fourth moments"
end

def run_weyl(satori)
  check_f4_moments
  check_classical_minimum(16, 78)
  check_quotient_range(16, 20, 78)
  Dir.mktmpdir("satori-weyl") do |dir|
    path = File.join(dir, "weyl.sat")
    src = weyl_examples(satori)
    audit_weyl(satori, path, src)
    damage_weyl(satori, path, src)
    input = File.join(__dir__, "tensor_degree16.sat")
    proof, ok, = run(satori, "discover-extension", "--prove-input", "--classified", input)
    abort proof unless ok
    check_degree16(proof)
    audit_weyl(satori, path, proof)
  end
end
