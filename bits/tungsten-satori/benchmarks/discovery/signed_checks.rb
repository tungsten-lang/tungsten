# frozen_string_literal: true

# The kernel takes the ordered Cartan entries alone. Its D coordinates
# put the two leaves last, opposite to the recovered backbone order.
def signed_entries(type, matrix)
  rank = matrix.size
  kind = { "D" => 0, "B" => 1, "C" => 2 }.fetch(type[0])
  if kind.zero?
    order = [*(0...rank-1).to_a.reverse, rank-1]
    matrix = matrix.values_at(*order).map { |row| row.values_at(*order) }
  end
  [kind, matrix.map { |row| row.map(&:-@) }]
end

def signed_proof(lines, type, matrix, count)
  rank = matrix.size
  kind, entries = signed_entries(type, matrix)
  name = "diagram.#{type}"
  diagram_matrix(lines, "#{name}ordered", entries)
  args = "#{rank} #{kind} #{name}ordered"
  lines << "+ #{name}standard : signed.standard #{args}"
  lines << "  unfold signed.standard" << "  decide"
  lines << "+ #{name}signed : diagram.Signed #{args} #{count}"
  lines << "  exact diagram.signed #{args} #{count} #{name}standard (by unfold signed.half; decide)"
end

# Exercise the general proof at higher ranks without constructing
# a quadratic reflection table or an exponentially large spin module.
def high_rank_proofs(lines)
  cases = 0
  [9, 12, 16, 24, 32].each do |rank|
    { "B" => path_matrix(rank, 1, 2), "C" => path_matrix(rank, 2, 1),
      "D" => fork_matrix(rank, 1) }.each do |family, matrix|
      type = "#{family}#{rank}"
      layers = classical_layers(type, (0...rank).to_a)
      count = layers.sum(&:size)
      abort "duplicate ambient root" unless layers.flatten(1).uniq.size == count
      signed_proof(lines, type, matrix, count)
      cases += 1
    end
  end
  cases
end

def diagram_vector(lines, name, values, field)
  body = values.each_with_index.map { |v,i| "if i = #{i} then #{v} else " }.join
  lines << "-> #{name} (i : ℕ) : #{field} := #{body}0"
end

# Color by lowering parity. A perfect pairing can only pair opposite
# weights. If the negative orbit is disjoint, pair with the dual instead.
def polar_data(matrix, orbit)
  index = orbit.each_with_index.to_h
  columns = matrix.transpose
  colors = [1]
  paths = orbit.each_with_index.map do |w,b|
    w.each_with_index.map do |s,i|
      next b if s.zero?

      k = index.fetch(w.zip(columns[i]).map { |v,c| v-s*c })
      value = -colors.fetch(b)
      colors[k] ||= value
      abort "inconsistent parity" unless colors[k] == value
      k
    end
  end
  opposite = orbit.map { |w| index[w.map(&:-@)] }
  if opposite.none?
    return [paths, (0...orbit.size).to_a, colors, 0]
  end
  abort "partial dual" unless opposite.all?
  sign = colors.fetch(opposite.first)
  [paths, opposite, colors, sign]
end

def polar_proof(lines, name, matrix, node, orbit)
  paths, opposite, colors, sign = polar_data(matrix, orbit)
  diagram_matrix(lines, "#{name}step", paths, "ℕ")
  diagram_vector(lines, "#{name}opposite", opposite, "ℕ")
  diagram_vector(lines, "#{name}color", colors, "ℝ")
  args = "#{matrix.size} #{name}cartan #{orbit.size} #{name}weights #{name}step #{name}opposite #{name}color (#{sign})"
  lines << "+ #{name}form : polar.check #{args}"
  lines << "  unfold polar.check" << "  decide"
  lines << "+ #{name}paired : diagram.Paired #{args} #{node}"
  lines << "  exact diagram.paired #{args} #{node} #{name}labels #{name}form"
  lines << "+ #{name}descent : diagram.Descends #{args} #{node}"
  lines << "  exact diagram.descend #{args} #{node} #{name}labels #{name}short #{name}form (by unfold mini.bonds; decide)"
  sign
end

def check_signed_entries(proof, name, type, matrix, count)
  kind, entries = signed_entries(type, matrix)
  lines = []
  diagram_matrix(lines, "#{name}.standardEntries", entries)
  lines << "+ #{name}.signed : diagram.Signed #{matrix.size} #{kind} #{name}.standardEntries #{count}"
  abort "wrong signed entries for #{name}" unless lines.all? { |line| proof.include?(line + "\n") }
end

def check_polar_output(proof, h, tag, matrix, node, labels)
  name = "#{h}.#{tag}"
  lines = []
  paths, opposite, colors, sign = polar_data(matrix, labels)
  diagram_matrix(lines, "#{name}Step", paths, "ℕ")
  diagram_vector(lines, "#{name}Opposite", opposite, "ℕ")
  diagram_vector(lines, "#{name}Color", colors, "ℝ")
  args = "#{matrix.size} #{h}.rootEntries #{labels.size} #{name}Weights #{name}Step #{name}Opposite #{name}Color (#{sign})"
  lines << "+ #{name}Paired : diagram.Paired #{args} #{node}"
  lines << "+ #{name}Descent : diagram.Descends #{args} #{node}"
  abort "wrong polar certificate for #{name}" unless lines.all? { |line| proof.include?(line + "\n") }
  return if sign.zero?

  abort "wrong concrete pairing sign" unless proof.include?("#{name}Pair x y = (#{sign})*#{name}Pair y x")
end

def damaged_signed(lines, broken)
  matrix = ROOT_TYPES.fetch("C3").last
  signed_proof(lines, "C3", matrix, 18)
  orbit = short_orbit(matrix, 0)
  name = "control.C3"
  orbit_proof(lines, name, matrix, 0, orbit)
  sign = polar_proof(lines, name, matrix, 0, orbit)
  abort "expected alternating form" unless sign == -1
  paths, opposite, colors, = polar_data(matrix, orbit)
  colors[0] *= -1
  opposite[0] = 0
  paths[0][0] = 0
  diagram_vector(lines, "badColor", colors, "ℝ")
  diagram_vector(lines, "badOpposite", opposite, "ℕ")
  diagram_vector(lines, "identity", (0...orbit.size).to_a, "ℕ")
  diagram_matrix(lines, "badPath", paths, "ℕ")
  form = "polar.check 3 #{name}cartan 6 #{name}weights #{name}step #{name}opposite #{name}color (-1)"
  {
    "orientation" => "signed.standard 3 1 diagram.C3ordered",
    "bond" => "signed.standard 3 0 diagram.C3ordered",
    "color" => form.sub("#{name}color", "badColor"),
    "opposite" => form.sub("#{name}opposite", "badOpposite"),
    "path" => form.sub("#{name}step", "badPath"),
    "transpose" => form.sub("(-1)", "(1)"),
    "hiddenSelfDual" => form.sub("#{name}opposite", "identity").sub("(-1)", "(0)")
  }.each do |key, goal|
    tag = "broken.signed.#{key}"
    broken[tag] = "+ #{tag} : #{goal}\n  unfold #{goal.split.first}\n  decide"
  end
end
