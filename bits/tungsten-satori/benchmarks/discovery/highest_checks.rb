# frozen_string_literal: true

# Dynkin type, highest weight, dimension, form (0 none, 1 symmetric,
# 2 alternating), multiplicity of zero and optional synthesis constraints.
# The expected labels never appear on the command line for a search.
HIGHEST_CASES = {
  "cubic" => ["A1", [3], 4, 2, 0],
  "quartic" => ["A1", [4], 5, 1, 1],
  "adjoint" => ["A2", [1, 1], 8, 1, 2],
  "mixed" => ["A2", [2, 1], 15, 0, 0],
  "tracefree" => ["A3", [1, 0, 1], 15, 1, 3],
  "exceptional" => ["G2", [1, 0], 14, 1, 2],
  "exterior" => ["C3", [0, 1, 0], 14, 1, 2],
  "symmetric" => ["C3", [0, 1, 0], 14, 1, 2, %w[--dimension 14 --form symmetric]],
  "alternating" => ["C3", [0, 0, 1], 14, 2, 0, %w[--form alternating --dimension 14]],
  "joint" => ["A2", [1, 1], 8, 1, 2, %w[--form symmetric]],
  "dual" => ["A6", [1, 0, 0, 0, 0, 0], 7, 0, 0, %w[--form none]],
  "odd" => ["B4", [1, 0, 0, 0], 9, 1, 1, %w[--dimension 9]],
  "symplectic" => ["C4", [1, 0, 0, 0], 8, 2, 0, %w[--form alternating]],
  "even" => ["D5", [1, 0, 0, 0, 0], 10, 1, 0, %w[--max-dimension 10]],
  "short" => ["G2", [0, 1], 7, 1, 1, []]
}.freeze

# Check every multiplicity independently of lowering. Multiplying the
# character by the Weyl denominator must give the signed orbit of λ+ρ.
def signed_orbit(type, start)
  _, _, order, matrix = ROOT_TYPES.fetch(type)
  # The bracket checker numbers D from a short leaf. Highest weights
  # start at the long end of the backbone, with the other leaf last.
  if type.start_with?("D")
    nodes = [*(0...(matrix.size-1)).to_a.reverse, matrix.size-1]
    matrix = matrix.values_at(*nodes).map { |row| row.values_at(*nodes) }
  end
  roots = Matrix.rows(matrix).column_vectors
  signs = { start => 1 }
  queue = [start]
  queue.each do |v|
    roots.each_with_index do |alpha, i|
      w = v - alpha * v[i]
      next if signs[w] == -signs[v]

      abort "invalid regular orbit" if signs.key?(w) || signs.size >= order
      signs[w] = -signs[v]
      queue << w
    end
  end
  abort "incomplete orbit" unless signs.size == order
  signs
end

def check_character(type, head, proof, d)
  rho = Vector.elements(Array.new(head.size, 1))
  denominator = signed_orbit(type, rho)
  result = Hash.new(0)
  weights = proof.scan(/^-- weight ([-\d,]+) multiplicity (\d+)$/)
  abort "incomplete character" unless weights.map(&:first).uniq.size == weights.size &&
    weights.sum { |_, count| count.to_i } == d && proof.scan(/^\+ highest\.weight\d+ /).size == weights.size
  weights.each do |label, count|
    v = Vector.elements(label.split(",").map(&:to_i))
    entries = v.each_with_index.filter_map { |x, i| "#{i}=>#{x}" unless x.zero? }
    body = entries.empty? ? "0" : "[i;#{entries.join(",")}]"
    goal = "hw.multiplicity #{head.size} #{d} highest.v (fun i => #{body}) = #{count}"
    abort "missing multiplicity proof for #{label}" unless proof.include?(" : #{goal}\n")
    denominator.each { |w, sign| result[v + w] += sign * count.to_i }
  end
  expected = signed_orbit(type, rho + Vector.elements(head))
  abort "wrong #{type} character for #{head}" unless result.reject { |_, c| c.zero? } == expected
  weights.size
end

def discover_highest(satori, name, data = HIGHEST_CASES.fetch(name))
  type, head, d, sign, _, constraints = data
  args = constraints ? [*constraints, type] : [type, head.join(",")]
  proof, ok, = run(satori, "discover-highest", *args)
  abort "wrong highest weight for #{name}: #{proof.lines.first}" unless proof.include?("-- highest labels #{head.join(',')}\n")
  abort proof unless ok && proof.include?("+ highest.table : hw.table #{head.size} highest.a #{sign} #{d}\n")
  count = check_character(type, head, proof, d)
  [proof.sub(/\Aimport algebra\.highest_(?:pairing|sparse)\n/, "").gsub("highest.", "sample.#{name}."), count]
end

def highest_proofs(satori, lines)
  total = HIGHEST_CASES.sum do |name, (_, head, d, _, zero)|
    proof, count = discover_highest(satori, name)
    lines << proof
    h = "sample.#{name}"
    labels = head.each_with_index.map { |v, i| "#{h}.v 0 #{i} = #{v}" }
    lines << "+ #{h}.highest : #{labels.join(" ∧ ")}"
    lines << "  decide"
    lines << "+ #{h}.count : hw.multiplicity #{head.size} #{d} #{h}.v (fun i => 0) = #{zero}"
    lines << "  unfold hw.multiplicity"
    lines << "  decide"
    count
  end
  puts "Matched #{total} discovered weight multiplicities against Weyl characters"
  lines << "+ sample.mixed.repeated : hw.multiplicity 2 15 sample.mixed.v (mini.node 0) = 2"
  lines << "  unfold hw.multiplicity"
  lines << "  decide"

  tables = File.read(File.expand_path("../../prelude/algebra/highest_tables.sat", __dir__))
  small = tables.scan(/^\+ (small\.\w+)\.local : hw\.check (\d+) (\d+) /)
  abort "missing recognition model" unless small.map(&:first).uniq.size == 16
  small.each do |h, l, d|
    lines << "+ #{h}.spectrum : hw.Spectrum #{l} #{d} #{h}.a #{h}.v"
    lines << "  exact hw.spectrum #{l} #{d} #{h}.a #{h}.v #{h}.e #{h}.f #{h}.r #{h}.local"
  end
  [%w[A2 1], %w[A2 -1,2], %w[A1 0], %w[D3 1,0,0], %w[--max-dimension 7 A2 1,1],
   %w[--dimension 7 A2], %w[--form alternating --dimension 8 A2], %w[--form none G2],
   %w[--max-dimension 9 D5], %w[--form bogus C4], %w[--dimension 5 A4 1,0,0,0]].each do |args|
    out, ok, = run(satori, "discover-highest", *args)
    abort "accepted #{args}" if ok || !out.start_with?("-- discover-highest:") || out.include?("+ highest.")
  end
end

def damaged_highest(satori, lines, broken)
  lines << discover_highest(satori, "adjoint").first
  lines << "-> bad.pivot (b i j : ℕ) : ℝ := if b = 3 then 0 else sample.adjoint.r b i j"
  lines << "-> bad.labels (b i : ℕ) : ℝ := if b = 4 then 1 else sample.adjoint.v b i"
  {
    "pivot" => "hw.recovery 2 8 sample.adjoint.e bad.pivot",
    "labels" => "hw.check 2 8 sample.adjoint.a bad.labels sample.adjoint.e sample.adjoint.f sample.adjoint.r",
    "count" => "hw.multiplicity 2 8 sample.adjoint.v (fun i => 0) = 3",
    "parity" => "hw.paired 2 8 2 sample.adjoint.e sample.adjoint.f sample.adjoint.q sample.adjoint.inv",
    "inverse" => "hw.paired 2 8 1 sample.adjoint.e sample.adjoint.f sample.adjoint.q (fun i k => 0)"
  }.each do |name, goal|
    broken["broken.hw.#{name}"] = "+ broken.hw.#{name} : #{goal}\n  unfold #{goal.split.first}\n  decide"
  end
end

# Keep the larger F4 model out of the regular small-quotient audit.
# Exercise both numberings and check the CLI character independently.
def run_highest(satori)
  lines = ["import algebra.quotient_f4", "import algebra.highest_sparse", "import algebra.weyl_dimension"]
  data = ["F4", [0, 0, 0, 1], 26, 1, 2, %w[--dimension 26 --form symmetric]]
  proof, count = discover_highest(satori, "large", data)
  abort "missing F4 short weights" unless count == 25 && proof.include?("-- weight 0,0,0,0 multiplicity 2")
  lines << proof
  lines << "+ sample.large.head : sample.large.v 0 3 = 1 ∧ small.F4.v 0 0 = 1"
  lines << "  decide"
  lines << "+ sample.large.short : hw.multiplicity 4 26 small.F4.v (fun j => 0) = 2"
  lines << "  unfold hw.multiplicity"
  lines << "  decide"

  # Check the exact matrix and the number of positive coroots. In
  # particular B and C have equal orders but different Weyl products.
  gaps = [["F4", 2, 25], ["F4", 27, 27], ["G2", 2, 6], ["B3", 6, 6],
          ["C3", 7, 7], ["A2", 7, 7], ["A2", 11, 11]]
  gaps.each_with_index do |(type, lo, hi), i|
    option = lo == hi ? "--dimension" : "--max-dimension"
    text, ok, = run(satori, "discover-highest", "--prove-impossible", option, hi.to_s, type)
    _, roots, _, matrix = ROOT_TYPES.fetch(type)
    rank = matrix.size
    abort "wrong exclusion for #{type}" unless ok &&
      text.include?("+ highest.inventory : weyl.inventory #{rank} #{roots/2} highest.a highest.v highest.next") &&
      text.include?("+ highest.excluded (d : ℕ) (w : ℕ → ℕ) (lo : #{lo} ≤ d) (hi : d ≤ #{hi})") &&
      text.include?("weyl.value #{rank} #{roots/2} highest.v w ≠ d * weyl.value")
    h = "gap#{i}"
    lines << text.delete_prefix("import algebra.weyl_dimension\n").gsub("highest.", "#{h}.")
    entries = matrix.each_index.flat_map do |b|
      matrix.each_index.map { |j| "#{h}.a #{b} #{j} = (#{-matrix[b][j]})" }
    end
    lines << "+ #{h}.cartan : #{entries.join(' ∧ ')}"
    lines << "  decide"
  end
  [%w[--max-dimension 26 F4], %w[--dimension 26 F4], %w[--dimension 8 A2],
   %w[--dimension 6 C3], %w[--form alternating A2], %w[--dimension 1 A1]].each do |args|
    out, ok, = run(satori, "discover-highest", "--prove-impossible", *args)
    abort "spurious exclusion for #{args}" if ok || !out.start_with?("-- discover-highest:") || out.include?("+ highest.")
  end

  Dir.mktmpdir("satori-highest") do |dir|
    path = File.join(dir, "highest.sat")
    src = lines.join("\n")
    File.write(path, src)
    out, ok, = run(satori, "--audit", "--no-cache", path)
    names = src.scan(/^\+ ([\w.]+)/).flatten
    abort out unless ok && names.uniq == names && out.scan(/^✓ ([\w.]+) :/).flatten == names
    puts "Audited #{names.size} claims, both F4 numberings and #{gaps.size} Weyl dimension exclusions"
    # Change the first omitted dimension, a reflection, and a split
    # that would skip the entire layer with a label equal to one.
    damage = {
      "broken.cut" => "26 * weyl.value 4 24 gap0.v (fun j => 0) < weyl.value 4 24 gap0.v (fun j => if j = 3 then 1 else 0)",
      "broken.reflection" => "weyl.inventory 2 3 gap5.a gap5.v (fun b i => b)",
      "broken.zero" => "hw.multiplicity 4 26 small.F4.v (fun j => 0) = 1"
    }
    bad = damage.map { |name, goal| "+ #{name} : #{goal}\n  decide" }
    # Replay a split with the successor changed from one to two.
    step = src[/^\+ gap0\.box3 .*?\n  exact weyl\.split .*$/]
    abort "missing first F4 split" unless step&.include?("=>1]")
    bad << step.sub("gap0.box3", "broken.step").sub("=>1]", "=>2]")
    damage["broken.step"] = true
    small = src[/^\+ gap0\.box1 .*?(?=^\+ gap0\.box3 )/m]
    File.write(path, (lines.grep(/^import /) + src.lines.grep(/^-> gap[05]\./) + [small] + bad).join("\n"))
    out, ok, = run(satori, "--audit", "--no-cache", path)
    abort out if ok || out.scan(/^✗ .*?\(theorem ([\w.]+)\)/).flatten != damage.keys || out.scan(/^✗ /).size != damage.size
    puts "Rejected #{damage.size} corrupt claims and six invalid exclusion requests"

    # Exercise the actual F4 matrices on the reconstructed bracket,
    # including operator paths independent of the generator traversal.
    input = File.join(__dir__, "tensor_degree22.sat")
    concrete, ok, = run(satori, "discover-extension", "--prove-input", "--classified", input)
    abort concrete unless ok
    File.write(path, concrete)
    audit, ok, = run(satori, "--audit", "--no-cache", path)
    abort audit unless ok
    check_defining_f4(concrete, audit)
  end
end

def check_defining_f4(proof, audit)
  rows = proof.scan(/^-- degree22Grade module (rep\d+) highest p\d+ dimension (\d+)$/)
  abort "missing concrete F4 model" unless rows.one? && rows.first.last == "26" &&
    proof.include?("+ degree22Grade.inventory ")
  labels, = verify_minima(proof, MINIMUM_CASES.select { |row| row.first == "degree22" })
  abort "unverified F4 claim" unless labels.uniq == labels && audit.scan(/^✓ ([\w.]+) :/).flatten == labels
  puts "Audited #{labels.size} claims for the explicit F4 action"
end
