# frozen_string_literal: true

require "matrix"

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

def check_dynkin_families(satori, path)
  lines = ["import algebra.sl2_diagram"]
  pairs = ROOT_TYPES.sum do |type, (_, count, _, matrix)|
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
    heights = root_heights(matrix, weights)
    dynkin_proof(lines, "diagram.#{type}", matrix, heights)
    rows = Matrix.rows(weights)
    check_root_strings(weights, (rows.transpose * rows).inverse)
  end
  File.write(path, lines.join("\n") + "\n")
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ diagram\.\w+shape /).size == ROOT_TYPES.size
  puts "Checked #{pairs} ordered root pairs and audited #{ROOT_TYPES.size} Dynkin diagrams through E8"
end
