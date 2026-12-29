# frozen_string_literal: true

require "matrix"
require_relative "fundamental_checks"
require_relative "highest_checks"
require_relative "inventory_checks"
require_relative "signed_checks"

# These coordinates are evaluations on simple coroots. Recover the
# pairing independently from the trace form, including on non-simple
# roots. Do not reuse the generator's reflection permutations.
def check_root_strings(weights, dual)
  set = weights.to_h { |v| [v, true] }
  abort "duplicate or zero root" unless set.size == weights.size && weights.none? { |v| v.all?(&:zero?) }
  rays = weights.map { |v| v.map { |a| a / v.reduce(0, :gcd) } }
  abort "nonreduced roots" unless rays.uniq.size == weights.size
  weights.sum do |alpha|
    dual_root = dual * Vector.elements(alpha)
    norm = dual_root.inner_product(Vector.elements(alpha))
    abort "nonpositive root norm" unless norm.positive?
    coroot = dual_root.map { |x| 2 * x.quo(norm) }
    abort "opposite missing" unless set.key?(alpha.map(&:-@))
    weights.each do |beta|
      m = coroot.inner_product(Vector.elements(beta))
      abort "nonintegral reflection" unless m.denominator == 1
      image = ->(k) { beta.each_index.map { |i| beta[i] - k * alpha[i] } }
      abort "missing reflection" unless set.key?(image.call(m.to_i))
      next if alpha == beta || alpha == beta.map(&:-@)

      p = q = 0
      p += 1 while set.key?(image.call(p+1))
      q += 1 while set.key?(image.call(-q-1))
      abort "wrong root string" unless p-q == m && p+q <= 3
    end
    weights.size
  end
end

# Invert the simple-root matrix instead of transporting coordinates
# by the Weyl generators. Each positive root contributes exactly once.
def root_heights(cartan, weights)
  coordinates = Matrix.rows(cartan).inverse * Matrix.columns(weights)
  heights = Array.new(cartan.size, 0)
  coordinates.column_vectors.each do |column|
    abort "nonintegral root coordinates" unless column.all? { |x| x.denominator == 1 }
    next if column.all? { |x| x <= 0 }
    abort "mixed root coordinates" if column.any?(&:negative?)
    column.each_with_index { |x, i| heights[i] += x.to_i }
  end
  abort "invalid Cartan height" unless heights.all?(&:positive?) &&
    (Matrix.rows(cartan) * Vector.elements(heights)).all? { |v| v == 2 }
  heights
end

# Check the strict Cartan inequalities at every vertex of a cut arm.
# Entry 0 records the contribution from the other side of the cut.
def dynkin_arm(lines, name, values)
  n = values.size-1
  body = values.each_with_index.map { |v, i| "if i = #{i} then #{v} else " }.join + "0"
  lines << "-> #{name} (i : ℕ) : ℕ := #{body}"
  lines << "+ #{name}Arm : dyn.arm #{n} #{name}"
  lines << "  unfold dyn.arm" << "  intro i hi"
  lines << "  have cases : #{(0...n).map { |i| "i = #{i}" }.join(' ∨ ')} := by omega"
  lines << "  obtain #{Array.new(n, 'h').join(' | ')} := cases" if n > 1
  n.times { lines << "  · rw [#{n == 1 ? 'cases' : 'h'}]" << "    decide" }
  name
end

# Extract the path cut or the three arms from the matrix. The input
# order need not be a Dynkin traversal. Use the actual root sums to
# witness positivity, including when the multiple bond is reversed.
def dynkin_proof(lines, name, matrix, heights)
  neighbors = matrix.map { |row| row.each_index.select { |j| row[j].negative? } }
  center = neighbors.index { |row| row.size == 3 }
  edge = matrix.each_index.filter_map do |i|
    j = matrix[i].index { |a| a < -1 }
    [i, j] if j
  end.first
  walk = lambda do |start, prev|
    path = [start]
    while (nxt = (neighbors[path.last] - [prev] - path).first)
      path << nxt
    end
    path
  end
  if center
    arms = neighbors[center].map { |v| walk.call(v, center) }.sort_by(&:size)
    params = [0, *arms.map(&:size)]
    functions = arms.each_with_index.map do |path, i|
      dynkin_arm(lines, "#{name}h#{i}", heights.values_at(center, *path))
    end
    proof = "right\n  unfold dyn.star"
    tail = "rfl,rfl,by decide"
  elsif edge
    x, y = edge
    t = -matrix[x][y]
    a, b = walk.call(x, y), walk.call(y, x)
    u, v = heights.values_at(*a), heights.values_at(*b)
    if a.size > b.size
      a, b = b, a
      u, v = v.map { |h| t*h }, u
    end
    params = [t, a.size, b.size, 0]
    functions = [dynkin_arm(lines, "#{name}x", [t*v.first, *u]), dynkin_arm(lines, "#{name}y", [u.first, *v])]
    proof = "unfold dyn.link"
    tail = "rfl,rfl"
  else
    params = [1, heights.size, 0, 0]
  end
  args = params.join(" ")
  lines << "+ #{name}shape : dyn.family #{args}"
  lines << "  apply dyn.finite #{args}" << "  unfold dyn.shape"
  if functions
    lines << "  #{proof}"
    lines << "  exact ⟨#{functions.join(',')},#{functions.map { |f| f+'Arm' }.join(',')},#{tail}⟩"
  else
    lines << "  decide"
  end
end

# Hide node order, chamber and coordinates. Recover the indivisible
# positives using subtraction, then evaluate against the trace dual.
# No input Cartan matrix or expected Dynkin type is available here.
def recover_diagram(weights)
  roots = weights.reverse.map do |row|
    Vector.elements(row.each_index.map { |i| (i.even? ? -row[i] : row[i]) + 2*row.fetch(i+1, 0) })
  end
  rows = Matrix.rows(roots.map(&:to_a))
  dual = (rows.transpose * rows).inverse
  positive = roots.select { |v| v.find(&:nonzero?).positive? }.to_h { |v| [v, true] }
  simple = positive.keys.reject { |v| positive.each_key.any? { |u| positive.key?(v-u) } }
  abort "dependent simple roots" unless simple.size == rows.column_count && Matrix.columns(simple.map(&:to_a)).regular?

  labels = simple.map do |alpha|
    x = dual * alpha
    x.map { |v| 2*v.quo(alpha.inner_product(x)) }
  end
  evaluations = (rows * Matrix.columns(labels.map(&:to_a))).map do |q|
    abort "nonintegral Dynkin label" unless q.denominator == 1
    q.to_i
  end.to_a
  matrix = simple.map { |v| evaluations.fetch(roots.index(v)) }.transpose
  matrix.each_with_index do |row, i|
    row.each_with_index do |value, j|
      valid = i == j ? value == 2 : (value.zero? && matrix[j][i].zero?) ||
        (value.negative? && matrix[j][i].negative? && value*matrix[j][i] <= 3)
      abort "invalid Cartan bond" unless valid
    end
  end
  edges = matrix.map { |row| row.each_index.select { |j| row[j].negative? } }
  reached = [0]
  reached.each { |i| reached.concat(edges[i] - reached) }
  abort "diagram is not a tree" unless reached.size == simple.size && edges.sum(&:size) == 2*(simple.size-1)
  abort "excess degree" if edges.any? { |row| row.size > 3 }
  features = edges.count { |row| row.size == 3 } + matrix.flatten.count { |q| q < -1 }
  abort "incompatible forks or multiple bonds" if features > 1
  [matrix, evaluations]
end

# Canonicalize the tree after reconstruction. Include both directed
# labels so that reversing a multiple bond cannot exchange B and C.
def diagram_signature(matrix)
  visit = lambda do |i, parent|
    matrix[i].each_index.filter_map do |j|
      next if j == parent || matrix[i][j] >= 0

      [matrix[i][j], matrix[j][i], visit.call(j, i)]
    end.sort
  end
  matrix.each_index.map { |root| visit.call(root, nil) }.min
end

# Test the two occupancies used by adj.node, including zero weight.
# The independent checks use the highest label and Weyl dimension.
def adjoint_node(matrix, weights)
  coords = Matrix.rows(matrix).inverse * Matrix.columns(weights)
  heights = coords.column_vectors.map(&:sum)
  abort "ambiguous highest root" unless heights.count(heights.max) == 1
  top = Vector.elements(weights.fetch(heights.index(heights.max)))
  occupied = weights.to_h { |w| [Vector.elements(w), true] }
  occupied[Vector.zero(matrix.size)] = true
  support = []
  twice = false
  matrix.transpose.each_with_index do |alpha, i|
    lower = top - Vector.elements(alpha)
    support << i if occupied.key?(lower)
    twice ||= occupied.key?(lower - Vector.elements(alpha))
  end
  node = support.first if support.one? && !twice
  abort "root-string and label tests disagree" unless node == Matrix.identity(matrix.size).row_vectors.index(top)
  return unless node

  rows = Matrix.rows(weights)
  dims = fundamental_dimensions(matrix, weights, (rows.transpose * rows).inverse)
  abort "wrong dimension for fundamental adjoint" unless dims[node] == matrix.size + weights.size
  node
end

# Count both signs in each nested subsystem by the last node in
# the support. The D2 subsystem adds its four roots in one step.
def check_root_layers(lines, type, matrix, weights, dimension)
  rank = matrix.size
  abort "wrong root-space dimension" unless dimension == rank + weights.size
  args = { "A" => [2, 2], "B" => [4, 2], "C" => [4, 2], "D" => [4, 0] }[type[0]]
  unless args
    lines << "+ diagram.#{type}dimension : (#{rank} : ℕ) + #{weights.size} = #{dimension}"
    lines << "  decide"
    return
  end

  order = (0...rank).to_a
  order.reverse! if type.start_with?("B", "C")
  order = [0, rank-1, *(1...rank-1)] if type.start_with?("D")
  layers = Array.new(rank, 0)
  (Matrix.rows(matrix).inverse * Matrix.columns(weights)).column_vectors.each do |v|
    k = order.rindex { |i| !v[i].zero? }
    k = 1 if type.start_with?("D") && k.zero?
    layers[k] += 1
  end
  slope, offset = args
  abort "wrong root layers #{type} #{layers}" unless layers == Array.new(rank) { |i| slope*i+offset }
  lines << "+ diagram.#{type}dimension : dyn.layers #{slope} #{offset} #{rank} + #{rank} = #{dimension}"
  lines << "  unfold dyn.layers" << "  decide"
end

def diagram_matrix(lines, name, matrix, field = "ℝ")
  rows = matrix.each_with_index.map do |row, i|
    entries = row.each_with_index.filter_map { |v, j| "if j = #{j} then #{v} else " unless v.zero? }.join
    "if i = #{i} then (#{entries}0) else "
  end
  lines << "-> #{name} (i j : ℕ) : #{field} := #{rows.join}0"
end

# Feed the actual reordered entries to the kernel. The natural
# weight table for a path is constructed by mini.rows in all ranks.
def check_natural_path(lines, name, matrix)
  rank = matrix.size
  diagram_matrix(lines, "#{name}matrix", matrix.map { |row| row.map(&:-@) })
  lines << "+ #{name}path : mini.path #{rank} #{name}matrix"
  lines << "  unfold mini.path" << "  decide"
  lines << "+ #{name}natural : mini.Table #{rank} #{name}matrix 0 #{rank+1} (mini.row #{rank} #{name}matrix)"
  lines << "  exact mini.rows #{rank} #{name}matrix (by decide) #{name}path"
end

# Audit a real finite orbit table. The theorem recovers the action,
# highest line and irreducibility from the displayed labels alone.
def orbit_proof(lines, name, matrix, node, orbit)
  m = matrix.size
  a = "#{name}cartan"
  v = "#{name}weights"
  diagram_matrix(lines, a, matrix.map { |row| row.map(&:-@) })
  diagram_matrix(lines, v, orbit)
  lines << "+ #{name}short : mini.check #{m} #{a} #{node} #{orbit.size} #{v}"
  lines << "  unfold mini.check" << "  decide"
  lines << "+ #{name}action : mini.Module #{m} (mini.matrix #{m} #{a}) #{node} #{orbit.size} (fun b => mini.pad #{m} (#{v} b))"
  lines << "  exact mini.certify #{m} #{a} #{node} #{orbit.size} #{v} (by unfold mini.bonds; decide) (by decide) #{name}short"
  lines << "+ #{name}labels : diagram.Weights #{m} #{a} #{node} #{orbit.size} #{v}"
  lines << "  exact diagram.weights #{m} #{a} #{node} #{orbit.size} #{v} #{name}action"
end

# Replay the same finite check with a truncated orbit, a duplicate,
# an out-of-range label and an incorrect highest weight. Include an
# intact control so a printing or elaboration failure cannot pass.
def damaged_orbits(lines, broken)
  matrix = ROOT_TYPES.fetch("B3").last
  orbit = short_orbit(matrix, 2)
  diagram_matrix(lines, "control.bond", matrix.map { |row| row.map(&:-@) })
  tests = { "valid" => orbit, "missing" => orbit.take(7), "duplicate" => orbit + [orbit.first],
            "long" => orbit.take(7) + [[-2, 0, 0]], "head" => orbit.reverse }
  tests.each do |name, rows|
    diagram_matrix(lines, "control.#{name}", rows)
    tag = name == "valid" ? "control.intact" : "broken.#{name}"
    script = "+ #{tag} : mini.check 3 control.bond 2 #{rows.size} control.#{name}\n  unfold mini.check\n  decide"
    if name == "valid"
      lines << script
    else
      broken[tag] = script
    end
  end
end

# Compare the recovered nodes to the convention proved by number.order.
# The independent signed inventory starts D from its short side, and
# F4 from its long side. Both need an explicit change of numbering.
def numbering_proof(lines, type, nodes)
  name = "diagram.#{type}"
  rank = nodes.size
  form = case type[0]
         when "A" then "number.line 0 1 1"
         when "B" then "number.line (#{rank}-1) 2 1"
         when "C" then "number.line (#{rank}-2) 1 2"
         when "D"
           nodes = [*nodes.take(rank-1).reverse, nodes.last]
           "number.fork (#{rank}-3) 1"
         when "E" then "number.fork 2 (#{rank}-4)"
         when "F"
           nodes = nodes.reverse
           "number.line 1 1 2"
         when "G" then "number.line 1 3 1"
         end
  diagram_vector(lines, "#{name}permutation", nodes, "ℕ")
  lines << "+ #{name}number : number.Copy #{rank} #{name}entries (#{form})"
  lines << "  refine ⟨#{name}permutation,?_,?_,?_⟩ <;> decide"
  lines << "+ #{name}normal : number.Canonical #{rank} (#{form})"
  branch = "ABCDEFG".index(type[0])
  lines << "  " + "right; " * branch + (branch == 6 ? "" : "left; ") +
    case type[0]
    when "A" then "exact ⟨0,rfl⟩"
    when "E" then "exact ⟨by omega,by omega,rfl⟩"
    else "exact ⟨by omega,rfl⟩"
    end
  lines << "+ #{name}layout : ∃ t a b c, dyn.family t a b c ∧ dyn.ranks #{rank} t a b c ∧ dyn.Layout #{rank} (#{form}) t a b c"
  lines << "  exact dyn.layout #{rank} (#{form}) (#{form}) (by omega) #{name}normal (by intro i hi j hj; rfl)"
end

def check_dynkin_families(satori, path)
  lines = ["import algebra.sl2_diagram", "import algebra.highest_sparse"]
  highest_proofs(satori, lines)
  adjoints = []
  orbits = {}
  signs = []
  signed = 0
  classical = 0
  pairs = ROOT_TYPES.sum do |type, (dim, count, _, matrix)|
    simple = matrix.transpose
    weights = simple.dup
    seen = weights.to_h { |v| [v, true] }
    weights.each do |beta|
      simple.each_with_index do |alpha, i|
        image = beta.each_index.map { |j| beta[j] - beta[i]*alpha[j] }
        next if seen[image]

        weights << image
        seen[image] = true
        abort "excess roots for #{type}" if weights.size > count
      end
    end
    abort "missing roots for #{type}" unless weights.size == count
    check_root_layers(lines, type, matrix, weights, dim)
    recovered, labels = recover_diagram(weights)
    abort "recovered wrong diagram #{type}" unless diagram_signature(matrix) == diagram_signature(recovered)
    node = adjoint_node(recovered, labels)
    adjoints << type if node
    heights = root_heights(recovered, labels)
    nodes = ordered_nodes(recovered, heights)
    ordered = recovered.values_at(*nodes).map { |row| row.values_at(*nodes) }
    abort "wrong traversal for #{type}" unless ordered == matrix
    inventory = labels
    if type.start_with?("A", "B", "C", "D")
      inventory = classical_layers(type, nodes).flatten(1)
      abort "wrong classical inventory for #{type}" unless labels.sort == inventory.sort
      classical += inventory.size
    end
    inventory_proof(lines, "diagram.#{type}", recovered, inventory, node)
    numbering_proof(lines, type, nodes)
    check_natural_path(lines, "diagram.#{type}", ordered) if type.start_with?("A")
    if type.start_with?("B", "C", "D")
      signed_proof(lines, type, ordered, count)
      signed += 1
    end
    orbits[type] = check_short_orbits(recovered, labels) do |node, orbit|
      name = "diagram.#{type}node#{node}"
      orbit_proof(lines, name, recovered, node, orbit)
      signs << polar_proof(lines, name, recovered, node, orbit)
    end
    dynkin_proof(lines, "diagram.#{type}", recovered, heights)
    rows = Matrix.rows(weights)
    check_root_strings(weights, (rows.transpose * rows).inverse)
  end
  abort "wrong fundamental adjoints #{adjoints}" unless adjoints.sort == %w[B3 B4 B5 B6 B7 B8 D4 D5 D6 D7 D8 E6 E7 E8 F4 G2]
  { "A9" => [10,10,45,45,120,120,210,210,252], "B7" => [128], "C8" => [16],
    "D8" => [16,128,128], "E6" => [27,27], "E7" => [56], "E8" => [] }.each do |type, dims|
    abort "wrong #{type} orbits" unless orbits.fetch(type) == dims
  end
  signed += high_rank_proofs(lines)
  abort "wrong pairing census" unless signs.tally == { 1 => 14, -1 => 15, 0 => 32 }
  puts "Checked #{signed} signed systems up to rank 32"
  puts "Found #{signs.count(1)} symmetric, #{signs.count(-1)} alternating and #{signs.count(0)} dual pairings"
  puts "Matched #{classical} signed classical roots"
  puts "Recognized #{adjoints.size} fundamental adjoints by root subtraction"
  File.write(path, lines.join("\n") + "\n")
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ ([\w.]+) :/).flatten == File.read(path).scan(/^\+ ([\w.]+)/).flatten &&
    out.scan(/^✓ sample\.\w+\.spectrum /).size == HIGHEST_CASES.size &&
    out.scan(/^✓ sample\.\w+\.count /).size == HIGHEST_CASES.size &&
    out.scan(/^✓ small\.\w+\.spectrum /).size == 16 &&
    out.scan(/^✓ diagram\.\w+number /).size == ROOT_TYPES.size &&
    out.scan(/^✓ diagram\.\w+layout /).size == ROOT_TYPES.size &&
    out.scan(/^✓ diagram\.\w+shape /).size == ROOT_TYPES.size &&
    out.scan(/^✓ diagram\.\w+quotient /).size == ROOT_TYPES.size &&
    out.scan(/^✓ diagram\.\w+adjoint /).size == adjoints.size &&
    out.scan(/^✓ diagram\.\w+action /).size == orbits.values.sum(&:size) &&
    out.scan(/^✓ diagram\.\w+signed /).size == signed &&
    out.scan(/^✓ diagram\.\w+paired /).size == signs.size &&
    out.scan(/^✓ diagram\.\w+descent /).size == signs.size &&
    out.scan(/^✓ diagram\.\w+serre /).size == ROOT_TYPES.size &&
    out.scan(/^✓ diagram\.\w+labels /).size == orbits.values.sum(&:size) &&
    out.scan(/^✓ diagram\.\w+natural /).size == ROOT_TYPES.keys.count { |type| type.start_with?("A") } &&
    out.scan(/^✓ diagram\.\w+dimension /).size == ROOT_TYPES.size
  puts "Certified node permutations and layouts on #{ROOT_TYPES.size} recovered diagrams"
  puts "Audited 16 recognition models and #{HIGHEST_CASES.size} highest-weight spectra with exact multiplicity checks"
  puts "Derived Serre relations on #{ROOT_TYPES.size} diagrams and proved descent for #{signs.size} minuscule modules"
  puts "Certified #{ROOT_TYPES.size} quotient inventories and #{adjoints.size} fundamental adjoints"
  puts "Audited #{orbits.values.sum(&:size)} minuscule modules on #{orbits.values.flatten.sum} weight lines"
  puts "Checked #{pairs} ordered root pairs and audited #{ROOT_TYPES.size} recovered diagrams and dimensions through E8"
end
