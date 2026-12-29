# frozen_string_literal: true

require_relative "classical_checks"

def path_matrix(rank, forward = 1, backward = 1)
  path = Matrix.identity(rank).to_a
  rank.times do |i|
    path[i][i] = 2
    next if i.zero?

    path[i][i-1] = path[i-1][i] = -1
  end
  path[-2][-1] = -forward
  path[-1][-2] = -backward
  path
end

# Standard D and E diagrams, in backbone order with the branch last.
def fork_matrix(rank, branch)
  path = (0...rank-2).map { |i| [i,i+1] }
  path << [branch,rank-1]
  matrix = Array.new(rank) { |i| Array.new(rank) { |j| i == j ? 2 : 0 } }
  path.each { |i,j| matrix[i][j] = matrix[j][i] = -1 }
  matrix
end
ROOT_TYPES = {
  "A6" => [48, 42, 5040, path_matrix(6)],
  "A9" => [99, 90, nil, path_matrix(9)],
  "B6" => [78, 72, nil, path_matrix(6, 1, 2)],
  "B7" => [105, 98, nil, path_matrix(7, 1, 2)],
  "B8" => [136, 128, nil, path_matrix(8, 1, 2)],
  "C5" => [55, 50, nil, path_matrix(5, 2, 1)],
  "C6" => [78, 72, nil, path_matrix(6, 2, 1)],
  "C7" => [105, 98, nil, path_matrix(7, 2, 1)],
  "C8" => [136, 128, nil, path_matrix(8, 2, 1)],
  "D7" => [91, 84, nil, fork_matrix(7,1)],
  "D8" => [120, 112, nil, fork_matrix(8,1)],
  "A1" => [3, 2, 2, [[2]]],
  "A2" => [8, 6, 6, [[2,-1],[-1,2]]],
  "B2" => [10, 8, 8, [[2,-1],[-2,2]]],
  "A3" => [15, 12, 24, [[2,-1,0], [-1,2,-1], [0,-1,2]]],
  "A4" => [24, 20, 120, [[2,-1,0,0], [-1,2,-1,0], [0,-1,2,-1], [0,0,-1,2]]],
  "C4" => [36, 32, 384, [[2,-1,0,0], [-1,2,-1,0], [0,-1,2,-2], [0,0,-1,2]]],
  "B3" => [21, 18, 48, [[2,-1,0], [-1,2,-1], [0,-2,2]]],
  "B4" => [36, 32, 384, [[2,-1,0,0], [-1,2,-1,0], [0,-1,2,-1], [0,0,-2,2]]],
  "B5" => [55, 50, 3840, [[2,-1,0,0,0], [-1,2,-1,0,0], [0,-1,2,-1,0], [0,0,-1,2,-1], [0,0,0,-2,2]]],
  "D4" => [28, 24, 192, fork_matrix(4,1)],
  "D5" => [45, 40, 1920, fork_matrix(5,1)],
  "A5" => [35, 30, 720, [[2,-1,0,0,0], [-1,2,-1,0,0], [0,-1,2,-1,0], [0,0,-1,2,-1], [0,0,0,-1,2]]],
  "D6" => [66, 60, nil, fork_matrix(6,1)],
  "E6" => [78, 72, nil, fork_matrix(6,2)],
  "E7" => [133, 126, nil, fork_matrix(7,2)],
  "E8" => [248, 240, nil, fork_matrix(8,2)],
  "G2" => [14, 12, 12, [[2, -1], [-3, 2]]],
  "C3" => [21, 18, 48, [[2, -1, 0], [-1, 2, -2], [0, -1, 2]]],
  "F4" => [52, 48, 1152, [[2, -1, 0, 0], [-1, 2, -1, 0], [0, -2, 2, -1], [0, 0, -1, 2]]]
}.freeze

def reflection_closure(generators, size, expected)
  identity = (0...size).to_a
  group = [identity]
  seen = { identity => true }
  group.each do |g|
    generators.each do |r|
      h = g.values_at(*r)
      next if seen[h]

      seen[h] = true
      group << h
      abort "unexpectedly large reflection group" if group.size > expected
    end
  end
  abort "wrong reflection group order" unless group.size == expected
end

def check_root_data(proof, name, type, n, label)
  dim, count, order, canonical = ROOT_TYPES.fetch(type)
  rank = canonical.size
  header = "-- #{name} dimension #{n} #{label} #{dim} rank #{rank} roots #{count} type #{type}"
  abort "incorrect root data for #{name}" unless proof.lines.map(&:chomp).include?(header)
  rows = lambda do |key|
    data = proof.scan(/^-- #{name} #{key} p(\d+) (.+)$/)
    abort "duplicate #{key}" unless data.map(&:first).uniq.size == data.size
    data.to_h { |i, v| [i.to_i, v.split.map { |x| Integer(x.delete_prefix("p")) }] }
  end
  roots = rows.call("root")
  simple = rows.call("simple")
  reflections = rows.call("reflection")
  abort "wrong roots" unless roots.size == count && roots.values.uniq.size == count &&
    roots.all? { |k, w| (1..dim).cover?(k) && w.size == rank && w.any?(&:nonzero?) }
  path = proof[/^-- #{name} Dynkin (.+)$/, 1].split
  backbone = rank
  names = path.each_slice(2).map(&:first)
  if type.start_with?("D", "E")
    backbone -= 1
    length = 2*backbone - 1
    center = type.start_with?("D") ? 1 : 2
    abort "wrong branch" unless path[length, 4] == ["with", "branch", path[2*center], "—"] && path.size == length+5
    names = names.take(backbone) + [path.last]
    path = path.take(length)
  end
  nodes = names.map { |s| simple.keys.index(Integer(s.delete_prefix("p"))) }
  abort "wrong nodes" unless nodes.sort == (0...rank).to_a && simple.size == rank && reflections.keys == simple.keys
  mat = simple.values
  abort "wrong Cartan matrix" unless mat.values_at(*nodes).map { |r| r.values_at(*nodes) } == canonical
  edges = { [1, 1] => "—", [1, 2] => "⇒", [2, 1] => "⇐", [1, 3] => "⇛" }
  links = (1...backbone).map { |i| edges.fetch([-canonical[i-1][i], -canonical[i][i-1]]) }
  abort "incorrect bonds" unless path.size == 2*backbone-1 && path.each_slice(2).filter_map { |_, edge| edge } == links

  if type.start_with?("A", "B", "C", "D")
    layers = proof.scan(/^-- #{name} layer (\d+) *(.*)$/)
    abort "missing inventory" unless layers.map(&:first) == rank.times.map(&:to_s)
    expected = classical_layers(type, nodes)
    layers.each_with_index do |(_, ids), i|
      actual = ids.split.map { |id| roots.fetch(Integer(id.delete_prefix("p"))) }
      abort "wrong #{name} layer #{i}" unless actual.sort == expected[i].sort
    end
  end
  if proof.include?("+ #{name}.rootCensus ") && type.start_with?("B", "C", "D")
    check_signed_entries(proof, name, type, canonical, count)
  end
  permutations = []
  simple.each_key.with_index do |key, i|
    alpha = roots.fetch(key)
    abort "wrong simple root" unless alpha == mat.transpose[i]
    images = roots.values.map do |beta|
      result = beta.zip(alpha).map { |b, a| b - beta[i]*a }
      roots.values.index(result) || abort("missing reflected root")
    end
    abort "wrong reflection" unless roots.keys.values_at(*images) == reflections.fetch(key)
    permutations << images
  end
  if order
    reflection_closure(permutations, count, order)
  else
    # Avoid materializing the larger Weyl groups. The two lengths
    # in types B and C must give two distinct orbits.
    remaining = (0...count).to_a
    sizes = []
    until remaining.empty?
      orbit = [remaining.first]
      orbit.each { |i| permutations.each { |p| orbit << p[i] unless orbit.include?(p[i]) } }
      sizes << orbit.size
      remaining -= orbit
    end
    expected = type.start_with?("B", "C") ? [2*rank, count-2*rank] : [count]
    abort "wrong root orbits" unless sizes.sort == expected.sort
  end

  [dim, rank, roots]
end

def root_checks(proof, name, type, n, field, jordan, cubic: false)
  dim, rank, roots = check_root_data(proof, name, type, n, cubic ? "stabilizer" : "derivations")
  # Read each reported weight directly from the checked eigenvalue action.
  checks = roots.map do |i, w|
    rhs = w.each_with_index.map { |c, j| "(#{c})*a #{j+1}" }.join(" + ")
    <<~SAT
      + check.#{name}_weight#{i} (a : ℕ → #{field}) : #{name}.weight a #{i} = #{rhs}
        simp only [#{name}.weight, #{name}.scale, #{name}.ones] <;> ring
    SAT
  end
  families = ["unit"] + (jordan ? %w[comm jordan] : %w[inverse recover transport])
  families << (cubic ? "preserve" : "leibniz")
  families += %w[span coroot torus eigen]
  labels = families.flat_map { |law| (1..n).map { |i| "#{name}.#{law}#{i}" } }
  1.upto(dim) { |k| labels << "#{name}.independent#{k}" }
  rank.times do |i|
    rank.times { |j| labels << "#{name}.cartan#{i}_#{j}" }
    roots.each_key { |k| labels << "#{name}.reflect#{i}_#{k}" }
  end
  [labels, checks]
end

# Independently reconstruct all nine entries, including both halves and
# the zero components along the diagonal. Check XY+YX = 2(X o Y) using
# the actual split product and the computed Jordan product.
def hermitian_checks(name, n, field, split: true)
  matrix = ->(i, j) { "check.#{name}_m#{i}#{j}" }
  entries = []
  checks = []
  3.times do |i|
    3.times do |j|
      components = if i == j
                     ["x #{i+1}"] * (split ? 2 : 1)
                   else
                     offset = 4 + [[0, 1], [0, 2], [1, 2]].index([i, j].sort)*n
                     block = n.times.map { |k| "x #{offset+k}" }
                     head = split ? [block[1], block[0]] : [block[0]]
                     i < j ? block : head + block.drop(head.size).map { |s| "-(#{s})" }
                   end
      branches = components.each_with_index.map { |x, k| "if k = #{k+1} then #{x} else " }.join
      entries << "-> #{matrix.call(i,j)} (x : ℕ → #{field}) (k : ℕ) : #{field} := #{branches}0\n"
      1.upto(n) do |k|
        products = 3.times.flat_map do |m|
          %w[x y].permutation.map do |x, y|
            a = matrix.call(i,m)
            b = matrix.call(m,j)
            if split
              "#{name}Split.op (#{a} #{x}) (#{b} #{y}) #{k}"
            else
              args = [[a, x], [b, y]].flat_map { |fn, v| (1..n).map { |l| "(#{fn} #{v} #{l})" } }
              "#{name}.mul#{k} #{args.join(" ")}"
            end
          end
        end
        defs = 3.times.flat_map { |m| [matrix.call(i,m), matrix.call(m,j)] }.uniq
        op = split ? "#{name}Split.op" : "#{name}.mul#{k}"
        checks << <<~SAT
          + check.#{name}_entry#{i}#{j}_#{k} (x y : ℕ → #{field}) :
              2*(#{matrix.call(i,j)} (#{name}Herm.op x y) #{k}) = #{products.join(" + ")}
            simp only [#{op}, #{name}Herm.op, #{defs.join(", ")}] <;> ring
        SAT
      end
    end
  end
  entries + checks
end

def expanded_roots(input, proof, name, d, field, split_type, jordan_type)
  abort "wrong input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  labels = form_laws(name, d, d)
  extras = []
  [[false, "Split", split_type, d], [true, "Herm", jordan_type, 3+3*d]].each do |jordan, suffix, type, n|
    laws, weights = root_checks(proof, name + suffix, type, n, field, jordan)
    labels.concat(laws)
    extras.concat(weights)
  end
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "missing or spurious root laws" unless statements.sort == labels.sort
  extras.concat(hermitian_checks(name, d, field))
  text = ([proof] + extras).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

def expanded_albert(input, proof)
  abort "incorrect Albert input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  abort "wrong dimension" unless proof.lines.map(&:chomp).include?("-- octonionHerm dimension 27 derivations 52")
  labels = form_laws("octonion", 8, 8)
  %w[unit comm jordan leibniz span].each do |law|
    1.upto(27) { |i| labels << "octonionHerm.#{law}#{i}" }
  end
  1.upto(52) { |k| labels << "octonionHerm.independent#{k}" }
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "missing or spurious Albert proofs" unless statements.sort == labels.sort
  text = ([proof] + hermitian_checks("octonion", 8, "ℝ", split: false)).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

def run_roots(satori)
  Dir.mktmpdir("satori-roots") do |dir|
    [["small", "quat", 4, "ℚ", "A1", "C3"], ["split", "cayley", 8, "ℝ", "G2", "F4"]].each do |key, *args|
      filename = "roots_#{key}.sat"
      raw = File.join(__dir__, filename)
      proof, ok, elapsed = run(satori, "discover-roots", raw)
      abort proof unless ok
      text, statements, checks = expanded_roots(File.read(raw), proof, *args)
      puts "Derived #{args[-2]} and #{args[-1]} with #{statements.size} laws in #{elapsed.round(3)} s"
      path = File.join(dir, filename)
      File.write(path, text)
      out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
      puts "Replayed #{statements.size} root proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"
    end
    raw = File.join(__dir__, "albert.sat")
    proof, ok, elapsed = run(satori, "discover-jordan", raw)
    abort proof unless ok
    text, statements, checks = expanded_albert(File.read(raw), proof)
    puts "Constructed the real Albert algebra with #{statements.size} laws in #{elapsed.round(3)} s"
    path = File.join(dir, "albert.sat")
    File.write(path, text)
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
    puts "Replayed #{statements.size} Albert proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"

    negative = File.join(__dir__, "bad_roots.sat")
    invalid = File.read(negative).scan(/^-> (\w+)/).flatten
    out, ok, = run(satori, "discover-roots", negative)
    abort out unless invalid.size == 5 && !ok && out.strip == "-- discover-roots: unsupported invariant: #{invalid.join(", ")}"
    puts "Rejected all #{invalid.size} unsupported split inputs"
  end
end
