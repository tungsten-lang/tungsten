# frozen_string_literal: true

# Use the coroot labels to construct a closed coordinate
# table. The ordering is a breadth-first traversal from the simples.
# The Satori checker reconstructs every transition from the Cartan
# entries and applies the result to arbitrary matching quotients.
def inventory_rows(matrix, labels)
  rank = matrix.size
  inverse = Matrix.rows(matrix).inverse
  all = labels.to_h do |weight|
    row = (inverse * Vector.elements(weight)).to_a
    abort "nonintegral inventory row" unless row.all? { |v| v.denominator == 1 }
    [row.map(&:to_i), weight.map(&:to_i)]
  end
  rows = Matrix.identity(rank).to_a
  index = rows.each_with_index.to_h
  edges = []
  rows.each do |row|
    edges << all.fetch(row).each_with_index.map do |value, i|
      image = row.dup
      image[i] -= value
      unless index.key?(image)
        index[image] = rows.size
        rows << image
      end
      index.fetch(image)
    end
  end
  abort "incomplete inventory" unless rows.size == labels.size
  [rows, edges]
end

# Infer each exponent independently of the Cartan entry by walking
# from alpha_j in direction alpha_i to the first absent root.
def serre_orders(rank, rows)
  roots = rows.to_h { |row| [row, true] }
  Array.new(rank) do |i|
    Array.new(rank) do |j|
      next 0 if i == j

      row = Array.new(rank, 0)
      row[j] = 1
      row[i] += 1 while roots.key?(row)
      row[i]
    end
  end
end

def inventory_proof(lines, name, matrix, labels, node)
  rank = matrix.size
  rows, edges = inventory_rows(matrix, labels)
  count = rows.size
  a, v, next_row = %w[entries coordinates next].map { |tag| "#{name}#{tag}" }
  diagram_matrix(lines, a, matrix.map { |row| row.map(&:-@) })
  diagram_matrix(lines, v, rows)
  diagram_matrix(lines, next_row, edges, "ℕ")
  args = "#{rank} #{a} #{count} #{v}"
  lines << "+ #{name}stock : stock.check #{args} #{next_row}"
  lines << "  unfold stock.check" << "  decide"
  if node
    top = rows.index(rows.max_by(&:sum))
    lines << "+ #{name}marked : stock.mark #{args} #{top} #{node}"
    lines << "  unfold stock.mark" << "  decide"
  end
  lines << "+ #{name}quotient : diagram.Count #{args}"
  lines << "  exact diagram.count #{args} #{next_row} #{name}stock"
  diagram_matrix(lines, "#{name}orders", serre_orders(rank, rows), "ℕ")
  lines << "+ #{name}serre : diagram.Serre #{rank} #{a} #{name}orders"
  lines << "  apply diagram.serre" << "  unfold diagram.orders" << "  decide"
  return unless node

  lines << "+ #{name}adjoint : diagram.Action #{args} #{top} #{node}"
  lines << "  exact diagram.action #{args} #{next_row} #{name}stock #{top} #{node} #{name}marked"
end

# Recompute the entire traversal from independently checked labels.
# This ties the emitted universal certificate to the discovered bracket.
def check_inventory_proof(proof, name, matrix, labels)
  rows, edges = inventory_rows(matrix, labels)
  lines = []
  diagram_matrix(lines, "#{name}.rootEntries", matrix.map { |row| row.map(&:-@) })
  diagram_matrix(lines, "#{name}.rootCoordinates", rows)
  diagram_matrix(lines, "#{name}.rootNext", edges, "ℕ")
  args = "#{matrix.size} #{name}.rootEntries #{rows.size} #{name}.rootCoordinates"
  lines << "+ #{name}.inventory : stock.check #{args} #{name}.rootNext"
  lines << "+ #{name}.rootCensus : diagram.Count #{args}"
  diagram_matrix(lines, "#{name}.serreOrders", serre_orders(matrix.size, rows), "ℕ")
  lines << "+ #{name}.serre : diagram.Serre #{matrix.size} #{name}.rootEntries #{name}.serreOrders"
  abort "wrong #{name} inventory" unless lines.all? { |line| proof.include?(line + "\n") }
  node = adjoint_node(matrix, labels)
  tag = proof[/^\+ #{name}\.fundamentalAdjoint : (.*)$/, 1]
  expected = "diagram.Action #{args} #{rows.index(rows.max_by(&:sum))} #{node}" if node
  abort "wrong #{name} adjoint" unless tag == expected
end

# Replay the control and damaged B3 tables under fresh names.
def damaged_inventories(lines, broken)
  matrix = ROOT_TYPES.fetch("B3").last
  labels = classical_layers("B3", [0,1,2]).flatten(1)
  rows, edges = inventory_rows(matrix, labels)
  name = "control.roots"
  inventory_proof(lines, name, matrix, labels, 1)
  args = "3 #{name}entries #{rows.size} #{name}coordinates"
  top = rows.index(rows.max_by(&:sum))
  diagram_matrix(lines, "control.repeated", rows.take(rows.size-1) + [rows.first])
  flipped = edges.map(&:dup)
  flipped[0][0] = 0
  diagram_matrix(lines, "control.loop", flipped, "ℕ")
  diagram_matrix(lines, "control.reversed", serre_orders(3, rows).transpose, "ℕ")
  {
    "exponent" => "diagram.orders 3 #{name}entries control.reversed",
    "truncated" => "stock.check 3 #{name}entries #{rows.size-1} #{name}coordinates #{name}next",
    "repeated" => "stock.check 3 #{name}entries #{rows.size} control.repeated #{name}next",
    "loop" => "stock.check #{args} control.loop",
    "node" => "stock.mark #{args} #{top} 2",
    "lower" => "stock.mark #{args} 1 1"
  }.each do |key, goal|
    tag = "broken.stock.#{key}"
    broken[tag] = "+ #{tag} : #{goal}\n  unfold #{goal.split.first}\n  decide"
  end
end
