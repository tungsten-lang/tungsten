# frozen_string_literal: true

# Compare integer polynomials, independently of the large specialization
# and leading-coefficient argument used by the proof checker.
def weyl_multiply(poly, powers)
  powers.reduce(poly) do |p, n|
    out = Array.new(p.size + n, 0)
    p.each_with_index do |v, i|
      out[i] -= v
      out[i+n] += v
    end
    out
  end
end

def check_specialization(proof, type, head, dimension)
  _, count, _, cartan = ROOT_TYPES.fetch(type)
  coroots = tensor_coroots(cartan, count)
  inverse = Matrix.rows(cartan).inverse
  rows = proof.scan(/^-- weight ([-\d,]+) multiplicity (\d+)$/)
  weights = rows.flat_map { |v, m| [v.split(",").map(&:to_i)] * m.to_i }
  abort "wrong #{type} spectrum" unless weights.size == dimension && weights.first == head
  if type == "E6"
    abort "missing minuscule weights" unless weights.sort == short_orbit(cartan, head.index(1)).sort
  end
  depths = weights.map do |v|
    root = inverse * (Vector.elements(head) - Vector.elements(v))
    abort "invalid lowering path" unless root.all? { |x| x.denominator == 1 && x >= 0 }
    root.sum.to_i
  end
  trace = Array.new(depths.max + 1, 0)
  depths.each { |n| trace[n] += 1 }
  numerator = coroots.map { |a| a.each_index.sum { |i| a[i] * (head[i]+1) } }
  abort "wrong #{type} principal character" unless weyl_multiply(trace, coroots.map(&:sum)) == weyl_multiply([1], numerator)
  args = "#{cartan.size} #{count/2} highest.coroot"
  abort "missing #{type} specialization" unless proof.include?("+ highest.grading : weyl.graded ") &&
    proof.include?("+ highest.inventory : weyl.inventory ") &&
    proof.include?("exact weyl.sample #{args} highest.head #{dimension} highest.depth") &&
    proof.include?("+ highest.dimension : weyl.value #{args} highest.head = #{dimension} * weyl.value")
  trace
end

def weyl_examples(satori)
  lines = ["import algebra.quotient_e6", "import algebra.weyl_dimension"]
  examples = [
    ["minimal", "E6", [1,0,0,0,0,0], 27, %w[--form none]],
    ["opposite", "E6", [0,0,0,0,1,0], 27, nil],
    ["short", "F4", [0,0,0,1], 26, []],
    ["seven", "G2", [0,1], 7, []],
    ["alternating", "C3", [0,0,1], 14, %w[--dimension 14 --form alternating]],
    ["mixed", "A2", [2,1], 15, nil]
  ]
  traces = {}
  examples.each do |name, type, head, dim, flags|
    args = flags ? [*flags, type] : [type, head.join(",")]
    proof, ok, = run(satori, "discover-highest", "--weyl", *args)
    abort proof unless ok
    traces[name] = check_specialization(proof, type, head, dim)
    lines << proof.lines.reject { |l| l.start_with?("import ") }.join.gsub("highest.", "#{name}.")
  end
  abort "dual characters disagree" unless traces["minimal"] == traces["opposite"]
  [26, 28].each do |d|
    key = d == 26 ? "--max-dimension" : "--dimension"
    text, ok, = run(satori, "discover-highest", "--prove-impossible", key, d.to_s, "E6")
    abort "wrong E6 gap" unless ok && text.include?("+ highest.noCharacter ") && text.include?("weyl.dimension 6 36")
    lines << text.delete_prefix("import algebra.weyl_dimension\n").gsub("highest.", "gap#{d}.")
  end
  out, ok, = run(satori, "discover-highest", "--prove-impossible", "--dimension", "27", "E6")
  abort "excluded a realized E6 dimension" if ok || !out.include?("dimension 27 attained")
  puts "Matched #{examples.size} principal character polynomials, including both E6 duals"
  lines.join("\n")
end

def audit_weyl(satori, path, src)
  File.write(path, src)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  names = src.scan(/^\+ ([\w.]+)/).flatten
  abort out unless ok && names.uniq == names && out.scan(/^✓ ([\w.]+) :/).flatten == names
  puts "Audited #{names.size} generated claims"
end

def damage_weyl(satori, path, src)
  bad = {
    "depth" => "weyl.graded 6 27 minimal.a minimal.v minimal.f minimal.head (fun b => 0)",
    "character" => "weyl.character 6 36 minimal.coroot minimal.head 27 (fun b => 0) 2",
    "row" => "hw.support 6 27 minimal.e (fun i b => 0)",
    "index" => "hw.support 6 27 minimal.f (fun i b => 27)",
    "size" => "weyl.value 6 36 minimal.coroot minimal.head = 26 * weyl.value 6 36 minimal.coroot (fun j => 0)",
    "diagram" => "weyl.inventory 6 36 small.B6.a minimal.coroot minimal.next"
  }
  lines = src.lines.grep(/^(?:import |-> minimal\.)/)
  bad.each { |key, goal| lines << "+ damaged.#{key} : #{goal}\n  decide\n" }
  File.write(path, lines.join)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out if ok || out.scan(/^✗ .*?\(theorem damaged\.(\w+)\)/).flatten != bad.keys || out.scan(/^✗ /).size != bad.size
  puts "Rejected #{bad.size} corrupt claims and the exclusion of dimension 27"
end

def check_degree16(proof)
  h = "degree16Grade"
  labels = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "wrong choice of construction" unless proof.include?("-- #{h} natural E6 27 Jacobi 76076\n") &&
    proof.include?("+ #{h}.inventory ") && !proof.include?("sharp simple dimension") &&
    proof.scan(/^-- #{h} module rep\d+ highest p\d+ dimension (\d+)$/).flatten == %w[27 27]
  check_root_bound(proof, h, 52, "rat")
  check_source_generators(proof, h, labels, 17, 78, floor: 20)
  ops = verify_simple_orbit(proof, h, 78)
  check_simple_witness(labels, h, 17, 78)
  _, rank, roots = check_root_data(proof, h, "E6", 78, "adjoint")
  check_cartan(proof, h, ops, rank, roots)
  check_carrier_weights(proof, h, ops, 17, [22,16,14,10,8,2])
end

def run_weyl(satori)
  Dir.mktmpdir("satori-weyl") do |dir|
    path = File.join(dir, "weyl.sat")
    src = weyl_examples(satori)
    audit_weyl(satori, path, src)
    damage_weyl(satori, path, src)
    input = File.join(__dir__, "tensor_degree16.sat")
    proof, ok, = run(satori, "discover-extension", "--prove-input", "--classified", input)
    abort proof unless ok
    check_degree16(proof)
    audit_weyl(satori, path, proof)
  end
end
