# frozen_string_literal: true

require_relative "classical_checks"
require_relative "operator_checks"

# Use the trace dual and Weyl's dimension product, independently of the
# lowering paths and multiplicities used to synthesize the actions.
def fundamental_dimensions(simple, roots, dual)
  inverse = Matrix.rows(simple).inverse
  dims = Array.new(simple.size, 1)
  roots.each do |root|
    alpha = Vector.elements(root)
    next unless (inverse * alpha).all? { |x| x >= 0 }

    h = dual * alpha
    norm = h.inner_product(alpha)
    c = h.map { |x| 2 * x.quo(norm) }
    abort "invalid positive coroot" unless c.all? { |x| x >= 0 && x.denominator == 1 }
    yield c if block_given?
    c.each_with_index { |x, i| dims[i] *= (c.sum + x).quo(c.sum) }
  end
  abort "nonintegral dimension" unless dims.all? { |d| d.denominator == 1 }
  dims.map(&:to_i)
end

def fundamental_action(proof, name, indices, d)
  ops = indices.to_h { |i| [i, []] }
  body = proof[/^-> #{name} .*? :=\n((?:    .*\n)+)/, 1]
  abort "missing #{name}" unless body
  rows = body.scan(/^    if i = (\d+) then (.+) else$/)
  abort "wrong action shape" unless rows.map { |i, _| i.to_i } == (1..d).to_a
  rows.each do |i, expr|
    entries = expr.scan(/(?:\((-?\d+(?:\/\d+)?)\)\*)?\(a (\d+)\*x (\d+)\)/)
    abort "unparsed action" unless !entries.empty? && entries.size == expr.scan(/x \d+/).size
    entries.each do |q, k, j|
      abort "bad input coordinate" unless (1..d).cover?(j.to_i)
      ops.fetch(k.to_i) << [i.to_i, j.to_i, Rational(q || 1)]
    end
  end
  %w[Bracket Weight Highest].each do |law|
    rows = proof.scan(/^\+ #{name}#{law}(\d+) /).flatten.map(&:to_i)
    abort "incomplete #{name}#{law}" unless rows == (1..d).to_a
  end
  ops
end

# Every invariant subspace contains a vector killed by all simple
# raisers. Check that this space is the highest line and generates
# the entire module. No choice of a word basis enters either test.
def fundamental_weights(matrices, simple, diag, torus, node, d)
  raising = matrices.values_at(*simple).flat_map do |op|
    op.group_by(&:first).values.map { |row| row.to_h { |_, j, q| [j, q] } }
  end
  abort "wrong highest line" unless raising.none? { |row| row.key?(1) } && simple_rank(raising) == d-1
  abort "proper generated submodule" unless simple_rank([{1 => 1}], matrices, d) == d

  weights = Matrix.zero(d, diag.size)
  diag.each_with_index do |k, col|
    matrices.fetch(k).each do |i, j, q|
      abort "nondiagonal torus" unless i == j
      weights[i-1, col] += q
    end
  end
  labels = weights * torus
  abort "wrong fundamental weight" unless labels.row(0) == Matrix.identity(diag.size).row(node)
  labels.row_vectors
end

def check_fundamental_modules(proof, h, ops, simple, roots, diag, torus, dual, defining: nil)
  nodes = proof.scan(/^-- #{h} simple p(\d+) /).flatten.map(&:to_i)
  abort "root and node disagree" unless nodes.map { |i| roots.fetch(i) } == simple.transpose
  dims = fundamental_dimensions(simple, roots.values, dual)
  depths = []
  checks = 0
  requested = dims.each_index.select { |i| !defining || dims[i] == defining }
  abort "missing defining weight" if defining && requested.size != (defining == 27 ? 2 : 1)
  weights = requested.to_h do |i|
    d = dims.fetch(i)
    tag = "rep#{i+1}"
    abort "wrong Weyl dimension" unless proof.include?("-- #{h} module #{tag} highest p#{nodes[i]} dimension #{d}\n")
    abort "missing irreducibility proof" unless proof.include?("+ #{h}.#{tag}.irreducible ") &&
      proof.include?("-- #{h}.#{tag} irreducible rank-one seed 1 orbit #{d} dual #{d}\n")
    matrices = fundamental_action(proof, "#{h}.#{tag}", ops.keys, d)
    depth, count = check_operator_paths(proof, h, ops, nodes, roots, matrices)
    depths << depth
    checks += count
    labels = fundamental_weights(matrices, nodes, diag, torus, i, d)
    short = short_orbit(simple, i)
    marker = proof[/^-- #{h} minuscule #{tag} orbit (\d+)$/, 1]
    abort "wrong minuscule report" unless marker == short&.size&.to_s
    abort "wrong minuscule weights" if short && short.sort != labels.map(&:to_a).sort
    certificate = proof[/^\+ #{h}\.#{tag}Labels : (.*)$/, 1]
    if short
      table = "#{h}.#{tag}Weights"
      expected = "diagram.Weights #{simple.size} #{h}.rootEntries #{i} #{d} #{table}"
      lines = []
      orbit = labels.map { |row| row.to_a.map(&:to_i) }
      diagram_matrix(lines, table, orbit)
      check_polar_output(proof, h, tag, simple, i, orbit)
      abort "wrong quotient weights" unless certificate == expected && proof.include?(lines.first + "\n")
    else
      abort "spurious minuscule certificate" if certificate
    end
    [tag, labels]
  end
  pairs = proof.scan(/^-- #{h} dual (rep\d+) (rep\d+)$/)
  abort "incomplete duality" unless pairs.flat_map(&:uniq).sort == weights.keys.sort
  pairs.each do |a, b|
    abort "wrong dual weights" unless weights.fetch(a).map(&:-@).tally == weights.fetch(b).tally
    abort "missing perfect pairing" unless proof.include?("+ #{h}.#{a}Perfect ") &&
      proof.include?("+ #{h}.#{a}Invariant ") && (a != b || proof.include?("+ #{h}.#{a}Sign "))
  end
  puts "#{h} reconstructed #{requested.size} #{requested.one? ? 'action' : 'actions'} through depth #{depths.max}, #{checks} dependent paths"
  puts "#{h} fundamental dimensions #{dims.join(', ')}, #{pairs.size} invariant #{pairs.one? ? 'pairing' : 'pairings'}"
end

# Keep just one action and its dependencies, so a changed sign, label
# or column can be replayed in isolation from the large input proof.
def check_fundamental_failures(satori, path, proof, h)
  edits = {
    "rep1Bracket1" => [" - #{h}.rep1 b", " + #{h}.rep1 b"],
    "rep1Weight1" => ["= a 1", "= a 2"],
    "rep1Highest1" => ["= 0", "= 1"],
    "rep1.isolate" => ["= ((", "= 2*(("],
    "rep1.irreducible" => ["(stable : ∀ a u, I u → I (#{h}.rep1 a u))", "(stable : ∀ a u, I u → I (#{h}.rep1 u a))"],
    "rep1Perfect" => ["(x 1)*(y 1)", "(x 1)*(y 2)"],
    "rep1Sign" => ["= (1)*", "= (-1)*"],
    "rep1Invariant" => [" + #{h}.rep1Pair", " - #{h}.rep1Pair"]
  }
  blocks = proof.split(/(?=^(?:-> |\+ |-- ))/)
  subset = blocks.select do |block|
    block.match?(/^-> #{h}\.(?:basis|torus|plus|bracket|b\d+|rep1(?:Pair|Dual|\.mix|\.pairing)?) /) ||
      block.start_with?("+ #{h}.rep1.mixPair ") ||
      edits.key?(block[/^\+ #{h}\.(\S+) /, 1])
  end.join
  File.write(path, subset)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ #{h}\.rep1/).size == edits.size + 1
  check_ambient_failures(satori, path, subset, h, edits)
  puts "Rejected #{edits.size} damaged fundamental representation certificates"
end
