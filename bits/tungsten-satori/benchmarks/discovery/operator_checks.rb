# frozen_string_literal: true

# Reconstruct a second word basis, using the printed adjoints with
# reversed generator order and a different pivot order. Carry the
# corresponding matrices through the elimination, even for paths that
# reduce to zero. All indices in the printed proof start at one.
def path_reduce(row, matrix, pivots)
  until row.empty?
    i = row.keys.max
    q = row.fetch(i)
    unless pivots.key?(i)
      pivots[i] = [row.transform_values { |x| x.quo(q) }, matrix.transform_values { |x| x.quo(q) }]
      return true
    end

    [row, matrix].zip(pivots.fetch(i)).each do |a, b|
      b.each { |j, x| a[j] = a.fetch(j, 0) - q*x }
      a.delete_if { |_, x| x.zero? }
    end
  end
  abort "inconsistent commutator paths" unless matrix.empty?
  false
end

def path_commutator(left, right)
  out = Hash.new(0)
  left.each do |(a, b), v|
    right.each do |(c, d), w|
      out[[a, d]] += v*w if b == c
      out[[c, b]] -= v*w if d == a
    end
  end
  out.delete_if { |_, x| x.zero? }
end

def check_operator_paths(proof, name, ops, nodes, roots, action)
  letters = nodes.flat_map do |i|
    opposite = roots.fetch(i).map(&:-@)
    [i, roots.key(opposite) || abort("missing negative simple root")]
  end.reverse
  matrices = action.transform_values { |rows| rows.to_h { |i, j, q| [[i, j], q] } }
  queue = letters.map { |i| [{ i => 1 }, matrices.fetch(i).dup, 1] }
  pivots = {}
  checks = depth = 0
  until queue.empty?
    row, matrix, level = queue.shift
    unless path_reduce(row, matrix, pivots)
      checks += 1
      next
    end

    depth = level
    letters.each do |i|
      queue << [simple_apply(ops.fetch(i), row), path_commutator(matrices.fetch(i), matrix), level+1]
    end
  end
  abort "incomplete commutator basis" unless pivots.size == ops.size
  report = "-- #{name} operator paths generators #{letters.size} rank #{pivots.size} depth #{depth} checks #{checks}"
  abort "wrong traversal report" unless proof.include?(report + "\n")
  # None of the nonsimple operator matrices was used to find pivots.
  matrices.each do |i, matrix|
    path_reduce({ i => 1 }, matrix.dup, pivots)
  end
  [depth, checks]
end
