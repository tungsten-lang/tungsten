# frozen_string_literal: true

# Independently recover C_L(H) as the joint kernel in the printed
# ambient basis. Check that the displayed fixed block is the whole
# kernel, including when changing basis mixes the marked copy with V.
def check_restriction(proof, h, ops, m, fixed)
  n = ops.size
  change = proof[/^-> #{h}\.assemble .*? :=\n((?:    .*\n)+)/, 1]
  cols = (1..n).to_h { |j| [j, {}] }
  change.scan(/if i = (\d+) then (.*?) else/) do |k, row|
    row.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(x (\d+)\)/) do |c, j|
      cols.fetch(j.to_i)[k.to_i] = Rational(c || 1)
    end
  end
  abort "singular splitting" unless simple_rank(cols.values.map(&:dup)) == n
  constraints = []
  cols.values.take(m).each do |v|
    rows = Array.new(n) { Hash.new(0) }
    v.each do |j, a|
      ops.fetch(j).each { |r, k, b| rows[r - 1][k] += a*b }
    end
    rows.each { |row| row.delete_if { |_, q| q.zero? } }
    cols.values.slice(m, fixed).each do |c|
      abort "noncentral fixed block" unless rows.all? { |row| c.sum { |k, q| row[k]*q }.zero? }
    end
    constraints.concat(rows)
  end
  abort "wrong centralizer" unless simple_rank(constraints) == n - fixed
end

# Read R directly from the weighted measurements. The proof of
# recover uses the printed inverse, which this rank check ignores.
def check_response(proof, h, n, width, copies)
  inputs = proof[/^-- #{h} local response inputs (\d+) rank #{n}$/, 1].to_i
  abort "wrong input count" unless (1..copies).include?(inputs / width) && (inputs % width).zero?
  expr = proof[/^-> #{h}\.response .*? := (.+)$/, 1]
  rows = {}
  expr.scan(/t (\d+)\*([^t]+)/) do |i, terms|
    row = {}
    terms.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(x (\d+)\)/) do |q, j|
      abort "invalid response index" unless (1..n).cover?(j.to_i)
      row[j.to_i] = Rational(q || 1)
    end
    abort "unparsed response" unless row.size == terms.scan(/x \d+/).size
    rows[i.to_i] = row
  end
  abort "rank-deficient response" unless rows.keys.sort == (1..n).to_a && simple_rank(rows.values) == n
end

def check_ambient_failures(satori, path, proof, h, mutations)
  mutations.each do |label, (from, to)|
    law = "#{h}.#{label}"
    broken = proof.sub(/^\+ #{law} .*?(?=^\+ |^-> |\z)/m) { |stmt| stmt.sub(from, to) }
    abort "missing test #{law}" unless broken != proof
    File.write(path, broken)
    out, ok, = run(satori, "--audit", "--no-cache", path)
    abort "accepted or misparsed #{law}" unless !ok && out[/^✗ .*?\(theorem ([\w.]+)\)/, 1] == law
  end
end

def run_total(satori)
  Dir.mktmpdir("satori-total") do |dir|
    path = File.join(dir, "ambient.sat")
    [
      ["quartic", 3, 0, 1, 5], ["sextic", 3, 0, 1, 7], ["cubic", 3, 3, 2, 4],
      ["quartic", 3, 3, 3, 5], ["adjoint", 8, 3, 3, 8], ["shifted", 8, 3, 3, 8],
      ["quartic", 3, 3, 3, 5, true], ["quad", 15, 6, 4, 6, true]
    ].each do |source, m, fixed, copies, width, real|
      src = File.read(File.join(__dir__, "tensor_#{source}.sat"))
      h = "#{src[/^-> (\w+)/, 1]}Grade"
      File.write(path, real ? src.tr("ℚ", "ℝ") : src)
      opts = %w[--prove-total]
      opts << "--mixed" if copies == 3
      opts.concat(%w[--dimension 45]) if copies == 4
      proof, ok, gen = run(satori, "discover-extension", *opts, path)
      abort proof unless ok
      n = m + fixed + copies*width
      abort "wrong restriction" unless proof.include?("-- #{h} recovered H #{m} centralizer #{fixed} copies #{copies} width #{width}\n")
      ops = verify_simple_orbit(proof, h, n)
      check_restriction(proof, h, ops, m, fixed)
      check_response(proof, h, n, width, copies)
      labels = proof.scan(/^\+ ([\w.]+)/).flatten
      %w[assembleSeparate separateAssemble restrict].each do |law|
        abort "missing #{law}" unless (1..n).all? { |i| labels.include?("#{h}.#{law}#{i}") }
      end
      abort "incomplete experiment" unless %w[simple recover realizes minimumTotal].all? { |law| labels.include?("#{h}.#{law}") }
      lower = m == width ? "inputBound" : "actionBound"
      abort "missing input bound" unless proof.match?(/^\+ #{h}\.#{lower} .*? : #{m+width} ≤ n$/m)
      total = proof[/^\+ #{h}\.minimumTotal .*?(?=^  apply)/m]
      abort "wrong ambient scope" unless total&.include?("(data :") && total.end_with?(" : #{n} ≤ n\n") &&
        !total.match?(/\((?:split|simple|layout|copies|auxiliary) :/)
      File.write(path, proof)
      out, ok, audit = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == labels
      puts "#{source} #{real ? 'ℝ' : 'ℚ'} recovered #{m}+#{fixed}+#{copies}×#{width}, input bound #{m+width}, response minimum #{n}, #{labels.size} proofs, #{(gen+audit).round(3)} s"
      if n == 8
        check_ambient_failures(satori, path, proof, h,
          "restrict1" => [" = ", " = 1 + "],
          "actionBound" => ["= V (", "= H ("],
          "realizes" => [" = ", " = 1 + "],
          "recover" => [" = ", " = 1 + "],
          "minimumTotal" => ["(data : ∀ t x, ", "(data : ∀ t x, 1 + "])
      end
    end
    # The single adjoint construction is just H. It cannot witness
    # the independent embedding of H and a second adjoint copy.
    out, ok, = run(satori, "discover-extension", "--prove-total", File.join(__dir__, "tensor_adjoint.sat"))
    abort out unless !ok && out.include?("no certified total dimension: traceless")
    [%w[--prove-minimal], %w[--mixed --free-complement], %w[--mixed --unrestricted]].each do |opts|
      out, ok, = run(satori, "discover-extension", "--prove-total", *opts, path)
      abort out unless !ok && out.start_with?("usage:")
    end
    puts "Rejected five damaged proofs, a missing second embedding and incompatible modes"
  end
end
