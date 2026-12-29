# frozen_string_literal: true

require "matrix"

# Reconstruct the operators in the *source* coordinates. Check the
# sl2 relations and every weight without using the solver's inverse
# matrices, split action, or reported Cartan type.
def check_source_generators(proof, h, labels, width, n, floor: nil)
  st = h.delete_suffix("Grade") + "Stab"
  if floor
    abort "missing original marked triple" unless labels.include?("#{h}.marked") &&
      proof.include?(width > 9 ? "exact gap.strings." : "exact gap.bound.") && !labels.include?("#{h}.sourceBound")
  elsif width == 4
    general = proof[/^\+ #{h}\.basisBound .*?(?=^  have V :=)/m]
    abort "missing change of basis theorem" unless general&.end_with?(" : 14 ≤ n\n") &&
      general.include?("(B R :") && general.include?("(G F P Q :") && !general.include?("Triple")
  else
    abort "missing kernel proof" unless proof.match?(/^  apply rank\.inject\.(rat|real) mix o c V n #{n} D/)
    abort "unexpected decic witness" if width == 11 &&
      !proof.include?("-- #{h} dimension 14 adjoint 14 rank 2 roots 12 type G2")
  end
  bound = floor ? "abstractBound" : "sourceBound"
  law = proof[/^\+ #{h}\.#{bound} .*?(?=^  (?:apply #{h}\.basisBound |set H :=|obtain ⟨e,f,h,v,))/m]
  abort "unexpected hypothesis on abstract bound" if floor &&
    (!law&.include?("(L : sl2.Lie.") || !law.include?("(D : sl2.Dimension.") || law.match?(/carrier\.|classified|model|gap\./))
  abort "missing original action bound" unless law&.end_with?(" : #{floor || n} ≤ n\n") &&
    law.include?("#{st}.sourceAction") && law.include?("#{st}.sourceBracket") &&
    !law.match?(/Triple|\.rate|\.slot|\.generators|\.forward|\b(?:K|U|X|H|pad|xpad|live|actX|aV|cH|project) :/)
  %w[transportAction transportBracket unmark1 unmark2 unmark3 remark1 remark2 remark3].each do |name|
    abort "missing #{name}" unless labels.include?("#{st}.#{name}")
  end
  rows = lambda do |name, n, &read|
    body = proof[/^-> #{st}\.#{name} .*? :=\n((?:    .*\n)+)/, 1]
    entries = body&.scan(/if i = (\d+) then (.*?) else/)
    abort "missing #{name}" unless entries&.map(&:first) == (1..n).map(&:to_s)
    entries.each { |i, row| read.call(i.to_i - 1, row) }
  end
  chart = lambda do |name, n|
    m = Matrix.zero(n)
    rows.call(name, n) do |i, row|
      row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(x (\d+)\)/) { |q, j| m[i, j.to_i - 1] = Rational(q || 1) }
    end
    abort "singular #{name}" unless m.regular?
    m
  end
  b = chart.call("forward", width)
  g = chart.call("generators", 3)
  ops = Array.new(3) { Matrix.zero(width) }
  rows.call("sourceAction", width) do |i, row|
    row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(p (\d+)\)\*\(x (\d+)\)/) do |q, p, j|
      ops.fetch(p.to_i - 1)[i, j.to_i - 1] = Rational(q || 1)
    end
  end
  f, e, d = g.column_vectors.map { |col| ops.zip(col).map { |op, q| op*q }.reduce(:+) }
  degree = width - 1
  abort "incorrect generators" unless e*f - f*e == d && (d*e - e*d)*degree == e*2 && (f*d - d*f)*degree == f*2
  abort "wrong weight lines" unless d*b*degree == b*Matrix.diagonal(*(-degree).step(degree, 2))
  ops
end

# Independently rule out every pencil in the previous height-16 search.
# Fix two coefficients and test the discriminant for the third over Q.
def check_beyond_shell(ops)
  gram = ops.map { |x| ops.map { |y| (x*y).trace } }
  3.times do |i|
    a, j, k = gram[i][i], (i+1)%3, (i+2)%3
    abort "nilpotent coordinate" if a.zero?
    (0..16).each do |u|
      (u-16..16-u).each do |v|
        next unless u.gcd(v) == 1
        b = gram[i][j]*u + gram[i][k]*v
        c = gram[j][j]*u*u + 2*gram[j][k]*u*v + gram[k][k]*v*v
        disc = b*b - a*c
        next if disc.negative?
        square = disc.numerator*disc.denominator
        abort "short nilpotent pencil" if Integer.sqrt(square)**2 == square
      end
    end
  end
end

# Read the printed ad(e)^2, without using the certificate's orbit words.
# Both columns of the quadratic extension must be hit.
def verify_plane_orbit(proof, h, n)
  seed = proof[/^-- #{h} simple rank-two seed (\d+) orbit #{n} dual #{n}$/, 1].to_i
  abort "invalid plane seed" unless (1..n/2).cover?(seed)
  ops = simple_operators(proof, h, n)
  ad = ops.fetch(seed)
  plane = [seed, seed+n/2]
  form = {}
  columns = (1..n).map do |i|
    col = simple_apply(ad, simple_apply(ad, { i => 1 }))
    abort "wrong square image" unless (col.keys - plane).empty?
    form[i] = col.fetch(seed) if col.key?(seed)
    col
  end
  dual = ops.transform_values { |entries| entries.map { |i, j, q| [j, i, q] } }
  abort "singular plane" unless simple_rank(columns) == 2
  abort "proper orbit" unless simple_span({ seed => 1 }, ops) == n
  abort "proper dual orbit" unless simple_span(form, dual) == n
  ops
end

def check_metric_gap(proof, h, labels)
  laws = %w[odd isotropic requiresPartner pairedForms fixedForms smallImpossible dimensionBound triple21 triple32 triple31]
  abort "missing obstruction" unless laws.all? { |law| labels.include?("#{h}.#{law}") }
  bound = proof[/^\+ #{h}\.dimensionBound .*?(?=^  obtain)/m]
  abort "assumed partner or fixed complement" unless bound&.end_with?(" : 14 ≤ n\n") &&
    !bound.match?(/\((?:fixed|pair|H U|U :)/) && proof.match?(/:= metric\.lift\.(?:rat|real) /)
  abort "wrong Jacobi count" unless proof.scan(/^  have eq\d+ := bianchi /).size == 6
  gram = Array.new(3) { {} }
  entries = proof.scan(/^  have g(\d+) : .*? = \((-?\d+(?:\/\d+)?)\) := by linear_combination/)
  abort "missing Gram entries" unless entries.map(&:first).sort == %w[0 1 2 4 5 8]
  entries.each do |id, value|
    i, j = id.to_i.divmod(3)
    gram[i][j] = gram[j][i] = Rational(value) unless Rational(value).zero?
  end
  abort "singular forced Gram matrix" unless simple_rank(gram) == 3
  theorem = proof[/^\+ #{h}\.simpleBound .*?(?=^  have V :=)/m]
  abort "missing simple extension bound" unless labels.include?("#{h}.simpleBound") &&
    theorem&.end_with?(" : 14 ≤ n\n") && theorem.include?("(live : X 1 ≠ o)")
  abort "assumed metric or splitting" if theorem.match?(/\((?:K|U|P|dual|frame|coords|perfect|W|eqv|weight|pair|actU) :/)
  %w[sl2.partner sl2.second sl2.blocks ortho.complete sl2.fixed].each do |law|
    abort "missing #{law}" unless proof.include?(":= #{law}.")
  end
end

# The minimality proof uses the string decomposition directly. Separately
# audit the general invariant-complement theorem and the finite-dimensional
# argument so a regression in either statement is visible.
def check_sl2(satori, path)
  {
    "sl2" => %w[select finite nil heads ladder decompose eigenbasis trace_live cubic_head],
    "sl2_complete" => %w[irreducible string_simple complement],
    "sl2_rank" => %w[extend inject]
  }.each do |file, laws|
    module_path = File.expand_path("../../prelude/algebra/#{file}.sat", __dir__)
    src = File.read(module_path)
    abort "unexpected axiom in #{file}" if src.match?(/^\s*(?:@\[[^\]]+\]\s*)?axiom\b/)
    out, ok, = run(satori, "--audit", "--no-cache", module_path)
    prefix = file == "sl2_rank" ? "rank" : "sl2"
    labels = out.scan(/^✓ (#{prefix}\.\w+\.\w+) /).flatten
    abort out unless ok && laws.product(%w[rat real]).all? { |law, kind| labels.include?("#{prefix}.#{law}.#{kind}") }
    if file == "sl2"
      check_ambient_failures(satori, path, src, "sl2",
        "trace_live.rat" => ["(active : H z ≠ o)", "(active : H z = o)"],
        "cubic_head.real" => ["f v = -1", "f v = 1"])
    elsif file == "sl2_rank"
      check_ambient_failures(satori, path, src, "rank",
        "extend.rat" => ["f t x = 0", "f t x = 1"],
        "inject.real" => ["m ≤ n", "m < n"])
    else
      check_ambient_failures(satori, path, src, "sl2",
        "complement.rat" => ["P x → Q x → x = o", "P x → P x → x = o"])
    end
    puts "Audited #{labels.size} theorems in #{file} over ℚ and ℝ"
  end
end

def run_input(satori, strings_only: false)
  Dir.mktmpdir("satori-input") do |dir|
    path = File.join(dir, "input.sat")
    check_sl2(satori, path)
    check_carriers(satori, path)
    check_unbounded(satori, path) unless strings_only
    cases = [
      ["quartic", 3, 5], ["sextic", 3, 7],
      ["skewquartic", 3, 5], ["sextic", 3, 7, true],
      ["decic", 3, 11], ["decic", 3, 11, true], ["decic_shear", 3, 11],
      ["adjoint", 8, 8], ["shifted", 8, 8], ["adjoint", 8, 8, true],
      ["cubic", 3, 4], ["tilt", 3, 4], ["rescaled", 3, 4], ["cubic", 3, 4, true],
      ["permuted", 3, 4], ["dense", 3, 4], ["nilpotent", 3, 4], ["nilpotent", 3, 4, true],
      ["tall", 3, 4],
      ["quad", 15, 6], ["seven", 21, 7], ["eight", 28, 8], ["nine", 36, 9]
    ]
    cases.select! { |_, m| m == 3 } if strings_only
    cases.each do |source, m, width, real|
      src = File.read(File.join(__dir__, "tensor_#{source}.sat"))
      src = src.tr("ℚ", "ℝ") if real
      h = "#{src[/^-> (\w+)/, 1]}Grade"
      File.write(path, src)
      conic = %w[nilpotent tall skewquartic].include?(source)
      options = conic ? %w[--height 1] : []
      proof, ok, gen = run(satori, "discover-extension", "--prove-input", *options, path)
      abort proof unless ok
      abort "used extra observations" if proof.match?(/#{h}\.(?:response|observe|drive|send|minimumTotal|realizes)\b|\(data :/)
      cubic = width == 4
      fixed, copies = cubic ? [3, 2] : [0, 1]
      n = m + fixed + copies*width
      scope = cubic ? "via sl2 strings" : "independent inputs"
      abort "wrong minimum" unless proof.include?("-- #{h} minimum #{scope} #{n}\n")
      abort "wrong restriction" unless proof.include?("-- #{h} recovered H #{m} centralizer #{fixed} copies #{copies} width #{width}\n")
      if source == "rescaled"
        abort "lost change of scale" unless proof.include?("(8/3)*(p 1)*(x 3)")
      end
      ops = m == width ? verify_plane_orbit(proof, h, n) : verify_simple_orbit(proof, h, n)
      check_restriction(proof, h, ops, m, fixed)
      labels = proof.scan(/^\+ ([\w.]+)/).flatten
      abort "missing simplicity" unless labels.include?("#{h}.simple")
      %w[assembleSeparate separateAssemble restrict skew jacobi].each do |law|
        abort "missing #{law}" unless (1..n).all? { |i| labels.include?("#{h}.#{law}#{i}") }
      end
      lower = m == width ? "inputBound" : "actionBound"
      statement = proof[/^\+ #{h}\.#{lower} .*?(?=^  (?:apply|exact) )/m]
      abort "missing embedding bound" unless statement&.end_with?(" : #{m+width} ≤ n\n")
      check_metric_gap(proof, h, labels) if cubic
      if m == 3
        source_ops = check_source_generators(proof, h, labels, width, n)
        abort "missed nilpotent pair" if conic && !proof.include?("-- #{h.delete_suffix('Grade')}Stab frame nilpotent ")
        check_beyond_shell(source_ops) if %w[tall skewquartic].include?(source)
      end
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == labels
      puts "#{source} #{src[/[ℚℝ]/]} minimum #{n} #{scope}, #{labels.size} proofs, #{(gen+audit).round(3)} s"
      next if real

      if source == "adjoint"
        check_ambient_failures(satori, path, proof, h,
          "rotate" => [" = ", " = 1 + "],
          "norm" => ["a*a+b*b", "a*a-b*b"],
          "inputBound" => ["then 1 else 0", "then 0 else 0"])
      elsif source == "decic"
        check_ambient_failures(satori, path, proof, h,
          "sourceBound" => ["x 11 = 0", "x 11 = 1"])
      elsif source == "nilpotent"
        check_ambient_failures(satori, path, proof, "concealedStab",
          "transportAction" => [" = ", " = 1 + "],
          "transportBracket" => [" = ", " = 1 + "])
        check_ambient_failures(satori, path, proof, h,
          "basisBound" => ["→ x 1 = 0) : 14", "→ x 1 = 1) : 14"],
          "sourceBound" => ["x 1 = 0", "x 1 = 1"])
      elsif source == "cubic"
        check_ambient_failures(satori, path, proof, h,
          "requiresPartner" => ["(live : K y z ≠ 0)", "(live : K y z = 0)"],
          "dimensionBound" => ["(cross : P 8 (X 1) = (-1))", "(cross : P 8 (X 1) = (0))"],
          "smallImpossible" => ["= (3/20) := by linear_combination", "= (1/20) := by linear_combination"],
          "pairedForms" => ["f 1 1 = 0", "f 1 1 = 1"],
          "simpleBound" => ["(live : X 1 ≠ o)", "(live : X 1 = o)"])
      end
    end
    # A compact stabilizer can defeat the split basis search. Such a
    # miss gives no bound on the dimension of a simple extension.
    File.write(path, File.read(File.join(__dir__, "tensor_obstructions.sat")).lines.first)
    out, ok, = run(satori, "discover-extension", "--prove-input", path)
    abort out unless !ok && out.include?("no certified input minimum: circleform")
    [%w[--prove-total], %w[--mixed], %w[--dimension 45], %w[--max-copies 2]].each do |opts|
      out, ok, = run(satori, "discover-extension", "--prove-input", *opts, path)
      abort out unless !ok && out.start_with?("usage:")
    end
    puts "Rejected damaged proofs and incompatible modes. No minimum claimed for a failed split search"
  end
end
