# frozen_string_literal: true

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
    "sl2_complete" => %w[irreducible string_simple complement]
  }.each do |file, laws|
    module_path = File.expand_path("../../prelude/algebra/#{file}.sat", __dir__)
    src = File.read(module_path)
    abort "unexpected axiom in #{file}" if src.match?(/^\s*(?:@\[[^\]]+\]\s*)?axiom\b/)
    out, ok, = run(satori, "--audit", "--no-cache", module_path)
    labels = out.scan(/^✓ (sl2\.\w+\.\w+) /).flatten
    abort out unless ok && laws.product(%w[rat real]).all? { |law, kind| labels.include?("sl2.#{law}.#{kind}") }
    if file == "sl2"
      check_ambient_failures(satori, path, src, "sl2",
        "trace_live.rat" => ["(active : H z ≠ o)", "(active : H z = o)"],
        "cubic_head.real" => ["f v = -1", "f v = 1"])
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
    cases = [
      ["quartic", 3, 5], ["sextic", 3, 7],
      ["adjoint", 8, 8], ["shifted", 8, 8], ["adjoint", 8, 8, true],
      ["cubic", 3, 4], ["tilt", 3, 4], ["rescaled", 3, 4], ["cubic", 3, 4, true],
      ["quad", 15, 6], ["seven", 21, 7], ["eight", 28, 8], ["nine", 36, 9]
    ]
    cases.select! { |_, _, width| width == 4 } if strings_only
    cases.each do |source, m, width, real|
      src = File.read(File.join(__dir__, "tensor_#{source}.sat"))
      src = src.tr("ℚ", "ℝ") if real
      h = "#{src[/^-> (\w+)/, 1]}Grade"
      File.write(path, src)
      proof, ok, gen = run(satori, "discover-extension", "--prove-input", path)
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
    puts "Rejected #{strings_only ? 8 : 11} damaged proofs and incompatible modes. No minimum claimed for a failed split search"
  end
end
