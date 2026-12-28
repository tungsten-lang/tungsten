# frozen_string_literal: true

require "matrix"

# Recover the order from the graph. Each edge must occur exactly once
# on a traced arm, including a possible level first step.
def ordered_nodes(matrix, heights)
  center = heights.index(heights.max)
  adj = matrix.map { |row| row.each_index.select { |j| row[j].negative? } }
  seen = [center]
  arms = adj[center].map do |j|
    arm = []
    prev = center
    loop do
      abort "overlapping arms" if seen.include?(j)
      abort "non-descending arm" if !arm.empty? && heights[j] >= heights[prev]
      arm << j
      seen << j
      rest = adj[j] - [prev]
      break if rest.empty?
      abort "fork off center" unless rest.one?

      prev, j = j, rest.first
    end
    arm
  end
  abort "missing nodes" unless seen.size == matrix.size
  if arms.size == 3
    a, b, c = arms.sort_by(&:size)
    return [*b.reverse, center, *c, *a]
  end
  abort "excess degree" if arms.size > 2

  path = [*arms.first.to_a.reverse, center, *arms[1]]
  # Orient the longer component first, breaking equal lengths by
  # reading the smaller directed Cartan entry in absolute value first.
  path.each_cons(2).with_index(1) do |(i, j), k|
    next if matrix[i][j]*matrix[j][i] == 1
    path.reverse! if 2*k < path.size || (2*k == path.size && matrix[i][j] < matrix[j][i])
    break
  end
  path
end

# Independently pair ambient signed vectors against their coroots.
# The solver instead uses prefix sums in simple-root coordinates.
def classical_layers(type, nodes)
  rank = nodes.size
  linear = type.start_with?("A")
  fork = type.start_with?("D")
  order = fork ? [*nodes.take(rank-1).reverse, nodes.last] : nodes
  axes = Matrix.identity(linear ? rank+1 : rank).row_vectors
  simple = axes.each_cons(2).map { |x, y| x-y }
  case type[0]
  when "B" then simple << axes.last
  when "C" then simple << 2*axes.last
  when "D" then simple << axes[-2]+axes.last
  end
  coroots = Array.new(rank)
  simple.each_with_index { |v, i| coroots[order[i]] = v * 2 / v.inner_product(v) }
  Array.new(rank) do |k|
    i = rank-1-k
    positive = []
    positive << axes[i] if type.start_with?("B")
    positive << 2*axes[i] if type.start_with?("C")
    axes.drop(i+1).each do |other|
      positive << axes[i]-other
      positive << axes[i]+other unless linear
    end
    positive.flat_map do |v|
      labels = coroots.map { |h| h.inner_product(v) }
      [labels, labels.map(&:-@)]
    end
  end
end

# Compare every recovered minuscule orbit with the Weyl product.
# An edge is bidirectional. No lowering depth or dimension is an input.
def short_orbit(matrix, node)
  start = Matrix.identity(matrix.size).row(node).to_a
  orbit = [start]
  seen = { start => true }
  columns = matrix.transpose
  orbit.each do |w|
    w.each_with_index do |label, i|
      next if label.zero?

      target = w.zip(columns[i]).map { |v, c| v-label*c }
      return if target.any? { |v| v.abs > 1 }
      next if seen.key?(target)

      seen[target] = true
      orbit << target
    end
  end
  orbit
end

def check_short_orbits(matrix, weights)
  rows = Matrix.rows(weights)
  maxima = Array.new(matrix.size, 0)
  dims = fundamental_dimensions(matrix, weights, (rows.transpose * rows).inverse) do |coroot|
    coroot.each_with_index { |x, i| maxima[i] = x if x > maxima[i] }
  end
  dims.each_with_index.filter_map do |dim, i|
    orbit = short_orbit(matrix, i)
    abort "minuscule coroot criterion failed" unless !!orbit == (maxima[i] == 1)
    next unless orbit

    abort "wrong minuscule dimension" unless orbit.size == dim
    abort "nonunique highest weight" unless orbit.count { |w| w.none?(&:negative?) } == 1
    yield i, orbit if block_given?
    dim
  end.sort
end
