# frozen_string_literal: true

# Recover the trace pairing from the determinant at e=(1,1,1,0,...)
# and construct the reference quartic using the inverse trace pairing.
# This does not depend on the solver's choice of expression tree.
def reference_quartic(proof, h, d)
  text = proof[/^-> #{h}\.det .*? := (.+)$/, 1]
  cubic = {}
  text.split(" + ").each do |term|
    vars = term.scan(/\(x (\d+)\)/).flatten.map { |i| Integer(i)-1 }
    abort "expected square-free split cubic" unless vars.size == 3 && vars.uniq.size == 3
    cubic[vars] = Rational(term[/^\((-?[\d\/]+)\)\*/, 1] || 1)
  end
  abort "wrong cubic size" unless cubic.size == { 9 => 6, 15 => 15, 27 => 45 }.fetch(d)
  gram = Array.new(d) { Array.new(d, 0) }
  3.times { |i| 3.times { |j| gram[i][j] = 1 } }
  partials = Array.new(d) { {} }
  cubic.each do |axes, c|
    axes.each do |i|
      j, k = axes - [i]
      partials[i][[j,k]] = c
      if i < 3
        gram[j][k] -= c
        gram[k][j] -= c
      end
    end
  end
  form = Hash.new(0)
  factor = { [0,1] => -1 }
  gram.each_with_index do |row, i|
    abort "unsupported Gram matrix" unless row.count(&:nonzero?) == 1
    j = row.index(&:nonzero?)
    factor[[i+2,j+2+d]] = row[j]
    partials[i].each do |left, a|
      partials[j].each do |right, b|
        form[(left.map { |u| u+2 } + right.map { |u| u+d+2 }).sort] += 8*a*b/row[j]
      end
    end
  end
  factor.each { |x,a| factor.each { |y,b| form[(x+y).sort] -= 2*a*b } }
  cubic.each do |axes,c|
    form[[0] + axes.map { |k| k+2 }] -= 8*c
    form[[1] + axes.map { |k| k+d+2 }] -= 8*c
  end
  form.reject { |_, c| c.zero? }
end

# Recompute the rank in a different order. Only forward elimination
# is needed because the script already exhibits independent symmetries.
def infinitesimal_rank(form, n)
  rows = Hash.new { |h, k| h[k] = Hash.new(0) }
  form.each do |axes, q|
    axes.each_index do |k|
      rest = axes.dup
      i = rest.delete_at(k)
      n.times { |j| rows[(rest + [j]).sort][i*n+j] += q }
    end
  end
  pivots = {}
  rows.each_value do |row|
    until row.empty?
      col = row.keys.max
      q = row.fetch(col)
      if (known = pivots[col])
        known.each do |j, c|
          row[j] -= q*c
          row.delete(j) if row[j].zero?
        end
      else
        pivots[col] = row.transform_values { |v| v.quo(q) }
        break
      end
    end
  end
  pivots.size
end

def check_exceptional_roots(proof, name, field, type, n, label, direct: false, tensor: true)
  dim, rank, roots = check_root_data(proof, name, type, n, label)
  labels = []
  rank.times do |i|
    rank.times { |j| labels << "#{name}.cartan#{i}_#{j}" }
    roots.each_key { |j| labels << "#{name}.reflect#{i}_#{j}" }
  end
  if label == "stabilizer"
    labels << "#{name}.#{direct ? "euler" : "symplectic"}"
    labels << "#{name}.coefficient" if direct
    labels << "#{name}.stationary"
    1.upto(dim) { |i| labels << "#{name}.independent#{i}" }
    roots.each_key { |i| labels << "#{name}.action#{i}" }
    laws = %w[coroot torus eigen]
  else
    laws = %w[skew homogeneous coroot eigen jacobi]
  end
  laws.each { |law| 1.upto(n) { |i| labels << "#{name}.#{law}#{i}" } }
  checks = roots.map do |i, w|
    rhs = w.each_with_index.map { |c, j| "(#{c})*a #{j+1}" }.join(" + ")
    <<~SAT
      + check.#{name}_weight#{i} (a : ℕ → #{field}) : #{name}.w#{i} a = #{rhs}
        simp only [#{name}.w#{i}] <;> ring
    SAT
  end
  if label == "stabilizer" && tensor
    check_tensor_decomposition(proof, name, n, field, type, labels, checks)
  end
  [labels, checks]
end

# Verify that bracketing with the first summand really gives the
# discovered action on each copy, and vanishes in all other slots.
def check_graded_action(name, field, m, n, copies = 2, auxiliary = 3, original: false)
  bracket, component = original ? %w[original raw] : %w[bracket b]
  h = "#{name}Grade"
  head = "check.#{name}_head"
  blocks = "check.#{name}_blocks"
  upper = (1..m).map { |i| "if i = #{i} then p #{i} else " }.join
  names = %w[x y z w].take([2,copies].max)
  args = names.join(" ")
  lower = names.take(copies).each_with_index.flat_map do |v, k|
    (1..n).map { |i| "if i = #{m+auxiliary+n*k+i} then #{v} #{i} else " }
  end.join
  terms = ["-> #{head} (p : ℕ → #{field}) (i : ℕ) : #{field} := #{upper}0",
           "-> #{blocks} (#{args} : ℕ → #{field}) (i : ℕ) : #{field} := #{lower}0"]
  1.upto(m+auxiliary+copies*n) do |i|
    j = i-m-auxiliary
    target = j <= 0 ? "0" : "#{name}Stab.derive p #{names[(j-1)/n]} #{(j-1)%n+1}"
    terms << <<~SAT
      + check.#{name}_action#{i} (p #{args} : ℕ → #{field}) :
          #{h}.#{bracket} (#{head} p) (#{blocks} #{args}) #{i} = #{target}
        simp only [#{h}.#{bracket}, #{h}.#{component}#{i}, #{head}, #{blocks}, #{name}Stab.derive] <;> ring
    SAT
  end
  terms.join("\n")
end

def expanded_exceptional(input, proof, name, d, field, a, b)
  abort "wrong exceptional input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  labels = form_laws(name, d, d)
  checks = []
  h = "#{name}Herm"
  j = 3*d+3
  n = 2*j+2
  m = ROOT_TYPES.fetch(a).first
  dim = m+3+2*n
  if d == 2
    %w[unit inverse recover transport].each { |law| 1.upto(d) { |i| labels << "#{name}Split.#{law}#{i}" } }
  else
    labels0, refs = root_checks(proof, name+"Split", d == 4 ? "A1" : "G2", d, field, false)
    labels.concat(labels0)
    checks.concat(refs)
  end
  checks.concat(hermitian_checks(name, d, field))
  checks << determinant_checks(name, d, field, true)
  %w[unit comm jordan characteristic adjugate adjoint differential].each do |law|
    1.upto(j) { |i| labels << "#{h}.#{law}#{i}" }
  end
  %w[degree normalized traceForm associative newtonTwo newtonThree polarized symmetric gradient
     linearized euler coefficient invariantGrading riseInvariant fallInvariant riseSymplectic fallSymplectic].each { |law| labels << "#{h}.#{law}" }

  [[name+"Stab", a, n, "stabilizer"], [name+"Grade", b, dim, "adjoint"]].each do |key, type, size, label|
    laws, extra = check_exceptional_roots(proof, key, field, type, size, label)
    labels.concat(laws)
    checks.concat(extra)
  end
  %w[rise fall].each { |op| 1.upto(n) { |i| labels << "#{h}.#{op}Step#{i}" } }
  abort "wrong block search" unless proof.include?("-- #{h} DETOUR dimensions 2,#{n-2},#{n} chosen scalar+jordan\n")
  check_gradings(proof, name+"Grade", m, n, dim)
  checks.concat(check_invented_moves(h, field, j))
  checks.concat(check_auxiliary(name, field, m, n, { 2 => 12, 4 => 16, 8 => 24 }.fetch(d)))
  form = reference_quartic(proof, h, j)
  abort "wrong invariant" unless form.size == { 2 => 85, 4 => 256, 8 => 1036 }.fetch(d)
  abort "incorrect search report" unless proof.match?(/^-- #{h} DETOUR degree 4 candidates 2,4,8,14 cost \d+ reused [1-9]\d* monomials #{form.size}$/)
  rank = infinitesimal_rank(form, n)
  abort "wrong stabilizer codimension" unless rank == n*n-m
  x = "(#{h}.upper x)"
  y = "(#{h}.lower x)"
  checks << <<~SAT
    + check.#{name}_quartic (x : ℕ → #{field}) :
        #{h}.quartic x = 8*#{h}.pair (#{h}.sharp #{x}) (#{h}.sharp #{y}) -
        8*(x 1*#{h}.det #{x} + x 2*#{h}.det #{y}) - 2*(#{h}.pair #{x} #{y} - x 1*x 2)^2
      simp only [#{h}.quartic, #{h}.pair, #{h}.cross, #{h}.sharp, #{h}.det, #{h}.upper, #{h}.lower] <;> ring
  SAT
  checks << check_graded_action(name, field, m, n)
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "missing or spurious graded proofs" unless statements.sort == labels.sort
  text = ([proof] + checks).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten, rank]
end

def run_exceptional(satori)
  run_tensor_cases(satori)
  cases = { "roots_binary" => ["binary", 2, "ℚ", "A5", "E6"], "roots_small" => ["quat", 4, "ℚ", "D6", "E7"],
            "roots_split" => ["cayley", 8, "ℝ", "E7", "E8"] }
  Dir.mktmpdir("satori-exceptional") do |dir|
    cases.each do |file, args|
      raw = File.join(__dir__, "#{file}.sat")
      proof, ok, elapsed = run(satori, "discover-exceptional", raw)
      abort proof unless ok
      text, statements, checks, rank = expanded_exceptional(File.read(raw), proof, *args)
      puts "Derived #{args[-2]} and #{args[-1]} with #{statements.size} proofs in #{elapsed.round(3)} s, verified rank #{rank}"
      path = File.join(dir, "#{file}.sat")
      File.write(path, text)
      out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
      puts "Replayed #{statements.size} proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"
      check_exceptional_mutations(satori, dir, proof) if file == "roots_binary"
    end
    raw = File.join(__dir__, "bad_roots.sat")
    names = File.read(raw).scan(/^-> (\w+)/).flatten
    out, ok, = run(satori, "discover-exceptional", raw)
    abort out unless names.size == 5 && !ok && out.strip == "-- discover-exceptional: unsupported invariant: #{names.join(", ")}"
    puts "Rejected #{names.size} unsupported exceptional inputs"
  end
end

# Check every coefficient of the proposed changes of variables. Invariance
# alone would also accept two zero operators.
def check_invented_moves(h, field, d)
  x = "(#{h}.upper x)"
  y = "(#{h}.lower x)"
  results = { "rise" => ["#{h}.pair #{y} c", "0"], "fall" => ["0", "#{h}.pair #{x} c"] }
  1.upto(d) do |i|
    results["rise"] << "x 2*c #{i}"
    results["fall"] << "#{h}.cross #{y} c #{i}"
  end
  1.upto(d) do |i|
    results["rise"] << "#{h}.cross #{x} c #{i}"
    results["fall"] << "x 1*c #{i}"
  end
  results.flat_map do |op, values|
    values.each_with_index.map do |rhs, i|
      <<~SAT
        + check.#{h}_#{op}#{i+1} (x c : ℕ → #{field}) : #{h}.#{op} x c #{i+1} = #{rhs}
          simp only [#{h}.#{op}, #{h}.upper, #{h}.lower, #{h}.cross, #{h}.pair] <;> ring
      SAT
    end
  end
end

# Restrict the actual bracket to two pure module inputs. This checks
# normalization and signs of the three fitted matrices in their RREF basis.
def check_auxiliary(name, field, m, n, den)
  grade = "#{name}Grade"
  h = "#{name}Herm"
  prefix = "check.#{name}_copy"
  defs = [0, 1].map do |k|
    body = (1..n).map { |i| "if i = #{m+3+k*n+i} then x #{i} else " }.join
    "-> #{prefix}#{k} (x : ℕ → #{field}) (i : ℕ) : #{field} := #{body}0"
  end
  [0, 1].repeated_combination(2) do |a, b|
    factors = { [0,0] => [0,-2,0], [0,1] => [1,0,0], [1,1] => [0,0,2] }.fetch([a,b])
    factors.each_with_index do |q, i|
      op = "#{grade}.b#{m+i+1}"
      defs << <<~SAT
        + check.#{name}_mix#{a}#{b}#{i} (x y : ℕ → #{field}) :
            #{den}*#{op} (#{prefix}#{a} x) (#{prefix}#{b} y) = (#{q})*#{h}.omega x y
          simp only [#{op}, #{prefix}0, #{prefix}1, #{h}.omega, #{h}.upper, #{h}.lower, #{h}.pair] <;> ring
      SAT
    end
  end
  defs
end

# A vector of fundamental degrees is the expansion of a root in the
# simple basis. Multiplying it by the Cartan matrix must give the
# independently checked coroot evaluations, including zero on the torus.
def check_gradings(proof, name, m, n, dim, parity: false)
  count = dim*(dim-1)*(dim-2)/6
  orthogonal_pair = dim == m+2*n+1
  if parity
    shape = "copies 1 unknowns 1 auxiliary 0"
    rules = ["adjoint exchange 1 coefficients 1"]
    expected = [0]*m + [1]*n
  elsif orthogonal_pair
    shape = "copies 2 unknowns 7 auxiliary 1"
    rules = ["adjoint exchange 1 coefficients 3", "scalar exchange -1 coefficients 4"]
    expected = [0]*(m+1) + [-1]*n + [1]*n
  else
    shape = "copies 2 unknowns 5 auxiliary 3"
    rules = ["adjoint exchange -1 coefficients 1", "scalar exchange 1 coefficients 4"]
    expected = [0]*(m+1) + [-2,2] + [-1]*n + [1]*n
  end
  abort "wrong bracket search" unless proof.include?("-- #{name} #{shape} Jacobi #{count}\n")
  abort "wrong grammar" unless proof.scan(/^-- #{name} production (.+)$/).flatten.sort == rules
  abort "wrong grading type" unless proof.include?("-- #{name} period #{parity ? 2 : 0}\n")
  trials = proof[/^-- #{name} DETOUR (.+) cost \d+$/, 1].split(",")
  if parity
    abort "expected single copy" unless trials == ["1/none"]
  elsif orthogonal_pair
    abort "wrong dimension-directed search" unless trials == ["2/paired"]
  else
    smaller = %w[none 0000 0001 0010 0011 0100 0101]
    abort "missing cheaper alternatives" unless smaller.all? { |s| trials.include?("2/#{s}") } &&
      trials.last == "2/0001+0100"
  end
  relative = proof[/^-- #{name} relative (.+)$/, 1].split(",").map { |v| Integer(v) }
  abort "wrong relative grading" unless relative == expected || relative == expected.map(&:-@)
  check_fundamental(proof, name, dim)
end

def check_fundamental(proof, name, dim)
  simple = proof.scan(/^-- #{name} simple p(\d+) (.+)$/)
  roots = proof.scan(/^-- #{name} root p(\d+) (.+)$/).to_h
  fundamental = proof.scan(/^-- #{name} fundamental p(\d+) (.+)$/)
  abort "wrong fundamental axes" unless fundamental.map(&:first) == simple.map(&:first)
  cartan = simple.map { |_, row| row.split.map { |v| Integer(v) } }
  values = fundamental.map { |_, row| row.split(",").map { |v| Integer(v) } }
  abort "wrong grading size" unless values.all? { |row| row.size == dim }
  values.transpose.each_with_index do |coords, i|
    weight = roots[(i+1).to_s]
    target = weight ? weight.split.map { |v| Integer(v) } : [0]*simple.size
    actual = cartan.map { |row| row.zip(coords).sum { |q, v| q*v } }
    abort "wrong grading for #{name} p#{i+1}" unless actual == target
  end
end

# Establish that the isolated proofs work first. Only accept polynomial
# mismatches on the selected statements as evidence against a mutation.
def check_mutations(satori, dir, proof, names)
  parts = proof.split(/^(?=-> |\+ )/)
  script = parts.select { |s| s.start_with?("-> ") || names.include?(s[/^\+ (\S+)/, 1]) }.join
  path = File.join(dir, "mutations.sat")
  File.write(path, script)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == names

  yield script
  File.write(path, script)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  failures = out.lines.grep(/^✗ /)
  abort out unless !ok && failures.size == names.size &&
    failures.map { |line| line[/\(theorem (\S+)\).*ring: sides are not equal as polynomials/, 1] } == names
end

def check_exceptional_mutations(satori, dir, proof)
  names = %w[binaryHerm.riseInvariant binaryGrade.homogeneous37 binaryGrade.jacobi36]
  check_mutations(satori, dir, proof, names) do |script|
    script.sub!("then (x 12)*(c 1)", "then 2*(x 12)*(c 1)") or abort "missing rise coefficient"
    script.sub!("then (-2)*x 37", "then (-3)*x 37") or abort "missing degree"
    script.sub!("(1)*(x 37*y 38 - x 38*y 37)", "(2)*(x 37*y 38 - x 38*y 37)") or abort "missing commutator"
  end
  puts "Rejected symmetry, grading and bracket mutations"
end

def check_tensor_mutations(satori, dir, proof, name)
  case name
  when "traceless"
    check_mutations(satori, dir, proof, ["tracelessStab.vector2Flip1"]) do |script|
      # Duplicate the alternating map in place of the symmetric one.
      alt = script[/^-> tracelessStab\.vector1 .*?(?=^-> |^\+ )/m] or abort "missing alternating projection"
      script.sub!(/^-> tracelessStab\.vector2 .*?(?=^-> |^\+ )/m) do
        alt.sub("tracelessStab.vector1", "tracelessStab.vector2")
      end or abort "missing symmetric projection"
    end
  when "dense"
    check_mutations(satori, dir, proof, ["denseStab.redo1"]) do |script|
      script.sub!(/^(-> denseStab\.forward .*\n +if i = 1 then )/) { "#{$1}x 1 + " } or abort "missing basis map"
    end
  when "catalecticant"
    check_mutations(satori, dir, proof, ["catalecticantGrade.output1"]) do |script|
      script.sub!(/^(-> catalecticantGrade\.raw1 .*)\(1\/240\)/) { "#{$1}(2/240)" } or abort "missing mixed output"
    end
  when "twisted"
    check_mutations(satori, dir, proof, ["twistedGrade.output1"]) do |script|
      script.sub!("(82/27)*twistedStab.vector2", "(83/27)*twistedStab.vector2") or abort "missing combination"
    end
  when "tilted"
    check_mutations(satori, dir, proof, ["tiltedGrade.output1"]) do |script|
      script.sub!("(-1279/16068)*tiltedStab.vector3", "(-1278/16068)*tiltedStab.vector3") or abort "missing coefficient"
    end
  when "reframe"
    check_mutations(satori, dir, proof, ["reframeGrade.output1"]) do |script|
      script.sub!("(2)*reframeStab.adjoint1 x y 1", "(-2)*reframeStab.adjoint1 x y 1") or abort "missing adjoint"
    end
  else
    return
  end
  puts "Rejected change to #{name} certificate"
end

# Compute positive coroots by reflection in the simple basis. This
# checks dimensions via Weyl's product formula, independently of the
# solver's tensor-space row reduction and lowering words.
def tensor_coroots(cartan, count)
  roots = {}
  queue = cartan.each_index.map { |i| Array.new(cartan.size) { |j| i == j ? 1 : 0 } }
  queue.each { |v| roots[v] = true }
  queue.each do |v|
    cartan.each_index do |i|
      next_root = v.dup
      next_root[i] -= v.each_index.sum { |j| v[j]*cartan[j][i] }
      next if roots[next_root]

      roots[next_root] = true
      abort "wrong coroot count" if roots.size > count
      queue << next_root
    end
  end
  abort "incomplete coroot system" unless roots.size == count
  roots.keys.select { |v| v.min >= 0 }
end

def check_tensor_decomposition(proof, name, n, field, type, labels, checks)
  dim, count = ROOT_TYPES.fetch(type)
  cartan = proof.scan(/^-- #{name} simple p\d+ (.+)$/).map { |row| row.first.split.map { |i| Integer(i) } }
  positive = tensor_coroots(cartan, count)
  data = proof.scan(/^-- #{name} tensor (seed\d+) (\d+) (-?1) (\w+) weight (.+)$/)
  labels << "#{name}.transposeLaw"
  totals = Hash.new(0)
  seen = {}
  data.each do |seed, size, sign, target, weights|
    w = weights.split(",").map { |v| Integer(v) }
    abort "bad dominant weight" unless w.size == cartan.size && w.min >= 0
    (seen[w] ||= []) << [seed, Integer(sign)]
    dimension = positive.reduce(1) do |product, v|
      product * Rational(v.each_index.sum { |i| v[i]*(w[i]+1) }, v.sum)
    end
    abort "wrong dimension for #{name} #{w}" unless dimension == Integer(size)
    target_dim = type == "A1" && n == 8 ? 5 : n
    expected = { 1 => "scalar", target_dim => "vector", dim => "adjoint" }.fetch(Integer(size), "other")
    abort "wrong projection" unless expected == target
    totals[Integer(sign)] += dimension
    %w[Pivot Flip Highest Weight].each { |law| labels << "#{name}.#{seed}#{law}" }
    op = "#{name}.#{seed}"
    pivot = proof[/^\+ #{name}\.#{seed}Pivot .* = \((-?[\d\/]+)\)$/, 1]
    abort "zero highest vector" unless pivot && !Rational(pivot).zero?
    rhs = w.each_with_index.map { |q,i| "(#{q})*a #{i+1}" }.join(" + ")
    checks << <<~SAT
      + check.#{name}_#{seed}_exchange (x y : ℕ → #{field}) : #{op} y x = (#{sign})*#{op} x y
        simp only [#{op}] <;> ring
      + check.#{name}_#{seed}_weight (a x y : ℕ → #{field}) :
          #{op} (#{name}.transpose (#{name}.h a) x) y + #{op} x (#{name}.transpose (#{name}.h a) y) = (#{rhs})*#{op} x y
        simp only [#{op}, #{name}.transpose, #{name}.h] <;> ring
    SAT
  end
  repeated = seen.select { |_, group| group.size > 1 }
  if type == "A2"
    abort "missing repeated adjoint" unless repeated.keys == [[1,1]] && repeated.values.first.map(&:last).sort == [-1,1]
  elsif type == "A1" && n == 8
    signs = seen.transform_values { |group| group.map(&:last).sort }
    abort "wrong decomposition of 3 + 5" unless signs == {
      [0] => [1,1], [2] => [-1,-1,-1,1], [4] => [-1,1,1,1], [6] => [-1,-1,1], [8] => [1]
    }
  else
    abort "unexpected multiplicity" unless repeated.empty?
  end
  abort "incomplete tensor square" unless totals == { 1 => n*(n+1)/2, -1 => n*(n-1)/2 }
end

def expanded_tensor(input, proof, name, field, n, a, b, minimum: nil, previous: false)
  abort "wrong extension input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  m = ROOT_TYPES.fetch(a).first
  dim = ROOT_TYPES.fetch(b).first
  labels = []
  checks = []
  [[name+"Stab", a, n, "stabilizer"], [name+"Grade", b, dim, "adjoint"]].each do |key, type, size, label|
    laws, extra = check_exceptional_roots(proof, key, field, type, size, label, direct: true)
    labels.concat(laws)
    checks.concat(extra)
  end
  height = { "rotated" => 3, "heightfour" => 4, "heightfive" => 5 }[name]
  height = 3 if previous && %w[deepframe swaps].include?(name) && b == "A3"
  frame = { "hidden" => "upper1", "diagonal" => "isotropic", "dense" => "spectrum",
            "shifted" => "lower2", "crossing" => "rational", "swap" => "rational",
            "hiddenpair" => "rational" }.fetch(name, height ? "directions" : "identity")
  frame = "rational" if previous && name == "reframe"
  abort "wrong basis search" unless proof.include?("-- #{name}Stab frame #{frame} cost ")
  if a == "B2" && frame != "identity"
    forms, reused = proof.scan(/^-- #{name}Stab split forms (\d+) reused (\d+)$/).first
    minimum_forms = { "deepframe" => 19, "swaps" => 18 }.fetch(name, 2)
    abort "missing basis backtracking" unless forms.to_i >= minimum_forms && reused.to_i.positive?
  end
  if height
    line = proof.match(/^-- #{name}Stab splitting element ([-\d,]+) height (\d+) probes (\d+)$/)
    abort "missing splitting element" unless line
    v = line[1].split(",").map { |q| Integer(q) }
    abort "invalid primitive direction" unless v.size == m && v.reduce(:gcd) == 1 && v.find(&:nonzero?).positive? &&
      v.sum(&:abs) == height && Integer(line[2]) == height && Integer(line[3]) > 256
    counts = proof.scan(/^-- #{name}Stab spectra (\d+) trace pruned (\d+) sign pruned (\d+) permutation pruned (\d+)$/).first
    abort "wrong spectrum accounting" unless counts && counts.sum(&:to_i) == Integer(line[3])
    if %w[deepframe swaps].include?(name)
      spectra, trace, signs, perms = counts.map(&:to_i)
      abort "missing pruning" unless [signs, trace, perms].min.positive? && spectra < 185
      abort "missing pair exchanges" if name == "swaps" && perms < 100
      puts "Solved #{spectra} spectra, pruned #{trace} by trace, #{signs} by signs and #{perms} by permutation"
    end
  end
  if frame != "identity"
    add_inverse_labels(labels, name+"Stab", n)
    labels << "#{name}Stab.transport"
  end
  if %w[A2 B2 A3].include?(b)
    vector_output_checks(proof, name, n, m, dim, labels, checks)
  else
    parity = dim == m+n
    check_gradings(proof, name+"Grade", m, n, dim, parity: parity)
    copies = parity ? 1 : 2
    checks << check_graded_action(name, field, m, n, copies, dim-m-copies*n)
  end
  checks << orthogonal_product(name, b, previous) if a == "B2"
  if minimum
    grade = name+"Grade"
    abort "wrong minimum" unless proof.include?("-- #{grade} minimum copies #{minimum}\n")
    labels << "#{grade}.nonzero"
    if minimum == 2
      check_single_copy(proof, name+"Stab", labels, checks)
      1.upto(dim) { |i| labels << "#{grade}.module#{i}" }
      labels << "#{grade}.minimum"
      line = proof.match(/^\+ #{grade}\.nonzero : #{grade}\.bracket \(#{grade}\.basis (\d+)\) \(#{grade}\.basis (\d+)\) (\d+) ≠ 0$/)
      abort "missing cross-copy witness" unless line && (dim-2*n+1..dim-n).cover?(line[1].to_i) &&
        (dim-n+1..dim).cover?(line[2].to_i) && (1..m).cover?(line[3].to_i)
    end
  end
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "tensor proof mismatch #{(labels-statements)+(statements-labels)}" unless statements.sort == labels.sort
  text = ([proof] + checks).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

# Time the same work on both releases. Exclude the warmup, alternate
# execution order and require byte identity. The moment comparison allows
# two bases only after checking both against the independent polar law.
def compare_tensor(binaries, rounds, group)
  cases = if group == "--moments"
            { "deepframe" => %w[--height 3 --max-copies 1], "swaps" => %w[--height 3 --max-copies 1],
              "reframe" => %w[--height 2 --max-copies 1] }
          elsif group == "--simple"
            mixed = %w[--simple --mixed --prove-minimal]
            { "cubic" => %w[--simple --prove-minimal], "quartic" => mixed, "adjoint" => mixed }
          elsif group == "--complements"
            stable = %w[--mixed --equivariant --prove-minimal]
            { "cubic" => %w[--mixed --free-complement --prove-minimal], "quartic" => stable, "adjoint" => stable }
          elsif group == "--higher"
            { "quad" => %w[--prove-minimal --dimension 45], "hidden" => %w[--prove-impossible --copies 4 --mixed] }
          else
            { "cubic" => [], "twisted" => [], "hiddenpair" => [], "height5" => %w[--height 5] }
          end
  totals = Array.new(2) { Array.new(rounds, 0.0) }
  cpu_totals = Array.new(2) { Array.new(rounds, 0.0) }
  puts "Median seconds over #{rounds} pairs, including process startup"
  puts "Case         Release     Discovery    Audit    Total      CPU"
  Dir.mktmpdir("satori-pairs") do |dir|
    cases.each do |name, options|
      raw = File.join(__dir__, "tensor_#{name}.sat")
      path = File.join(dir, "#{name}.sat")
      samples = [[], []]
      expected = {}
      (-1...rounds).each do |i|
        (i.even? ? [0,1] : [1,0]).each do |index|
          satori = binaries[index]
          start = Process.times
          proof, ok, generate = run(satori, "discover-extension", *options, raw)
          abort proof unless ok
          key = group == "--moments" ? index : 0
          if i.negative? && group == "--moments"
            previous = !proof.include?("-- #{name}Stab frame identity ")
            text, labels, refs = expanded_tensor(File.read(raw), proof, name, "ℚ", 5, "B2", "A3", previous: previous)
            File.write(path, text)
            out, valid, = run(satori, "--audit", "--no-cache", path)
            abort out unless valid && out.scan(/^✓ (\w+\.\w+) /).flatten == labels + refs
          end
          expected[key] ||= proof
          abort "different certificates for #{name}" unless proof == expected[key]
          File.write(path, proof)
          replay, ok, audit = run(satori, "--audit", "--no-cache", path)
          finish = Process.times
          statements = proof.scan(/^\+ (\w+\.\w+)/).flatten
          abort replay unless ok && !statements.empty? && replay.scan(/^✓ (\w+\.\w+) /).flatten == statements
          next if i.negative?

          cpu = finish.cutime + finish.cstime - start.cutime - start.cstime
          samples[index] << [generate, audit, generate+audit, cpu]
          totals[index][i] += generate+audit
          cpu_totals[index][i] += cpu
        end
      end
      samples.each_with_index do |rows, index|
        medians = rows.transpose.map { |column| column.sort[rounds/2] }
        printf "%-12s %-10s %10.3f %8.3f %8.3f %8.3f\n", name, %w[baseline candidate][index], *medians
      end
    end
  end
  { "elapsed" => totals, "child CPU" => cpu_totals }.each do |label, samples|
    before, after = samples.map { |times| times.sort[rounds/2] }
    printf "Median %s sum over inputs %.3f s to %.3f s (%+.1f%%)\n", label, before, after, 100*(after/before-1)
  end
end

# Each declaration has no proof. Check direct inference, discovery,
# then independently replay the emitted scripts. Omitting any one
# required nonzero premise or index bound must leave that variant open.
def run_pivot_cases(satori, dir)
  check_pivots(satori, dir, "pivots.sat", 15, 22)
  check_pivots(satori, dir, "discrete_pivots.sat", 4, 5)
  check_pivots(satori, dir, "moment_recovery.sat", 4, 6)

  imports, cases, = check_inference(satori, dir, "moment_transfer.sat", 2)
  short = cases.map { |stmt| stmt.sub("problem.", "reject.").sub("k < m+n", "k < (m+n)-1") }
  check_open(satori, dir, imports, short, 2)

  _, _, proof = check_inference(satori, dir, "affine_witnesses.sat", 10)
  uses = proof.scan(/^  use (.*)$/).flatten
  abort "missing affine witnesses" unless uses.size == 10 && uses.include?("-2, -1") &&
    uses.include?("3, 3, 1") && uses.include?("1/4, 3/4, 3/4, 1/4")
  controls = File.read(File.join(__dir__, "affine_failures.sat")).strip.split(/\n\n+/)
  check_open(satori, dir, "", controls, 7)
end

def check_inference(satori, dir, filename, size, direct: true)
  raw = File.join(__dir__, filename)
  source = File.read(raw)
  cases = source.strip.split(/\n\n+/)
  imports = cases.first.start_with?("import ") ? "#{cases.shift}\n\n" : ""
  names = cases.map { |stmt| stmt[/^\+ (problem\.\w+)/, 1] }
  abort "unexpected statements in #{filename}" unless names.size == size && names.compact.uniq == names
  path = File.join(dir, filename)
  if direct
    File.write(path, imports + cases.map { |stmt| "#{stmt.rstrip}\n  auto\n" }.join("\n"))
    out, ok, = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (problem\.\w+) /).flatten == names
  end
  proof, ok, = run(satori, "prove", raw)
  abort proof unless ok && proof.scan(/^\+ (problem\.\w+)/).flatten == names
  abort "changed inputs in #{filename}" unless SatoriReplay.preserves?(source, proof)
  File.write(path, proof)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ (problem\.\w+) /).flatten == names
  abort out unless out.lines.grep(/^✓ problem\./).all? { |line| SatoriReplay.trusted?(line) }
  puts "Inferred and replayed #{size} statements from #{filename}"
  [imports, cases, proof]
end

def check_pivots(satori, dir, filename, size, omissions)
  imports, cases, = check_inference(satori, dir, filename, size)
  check_open(satori, dir, imports, pivot_omissions(cases), omissions)
end

def pivot_omissions(cases)
  cases.flat_map do |stmt|
    guards = stmt.scan(/\(\w+ : [^:]*?≠ [^:]*?\)(?=\s+\(\w+ : )/) + stmt.scan(/\(index : [^)]+\)/)
    guards.map.with_index do |guard, i|
      stmt.sub(guard, "").sub(/problem\.(\w+)/) { "reject.#{$1}#{i}" }
    end
  end
end

def check_open(satori, dir, imports, controls, expected)
  missing = controls.map { |stmt| stmt[/^\+ (reject\.\w+)/, 1] }
  abort "missing inference controls" unless missing.size == expected && missing.compact.uniq == missing
  path = File.join(dir, "open.sat")
  File.write(path, imports + controls.join("\n\n") + "\n")
  out, ok, = run(satori, "prove", path)
  abort out unless !ok && out.strip == "-- prove: open goals: #{missing.join(", ")}"
  puts "Kept #{missing.size} controls open"
end

# Check the full list at every run,
# including the warmup, so parse errors and partial failures never count.
def compare_open(binaries, rounds, group = nil)
  imports = ""
  if group == "--cyclic"
    controls = File.read(File.join(__dir__, "cyclic_failures.sat")).strip.split(/\n\n+/)
    expected = 8
  elsif group == "--contractions"
    imports = "import algebra.symmetric_sum\n\n"
    controls = File.read(File.join(__dir__, "contraction_failures.sat")).strip.split(/\n\n+/)
    expected = 7
  else
    controls = pivot_omissions(File.read(File.join(__dir__, "pivots.sat")).strip.split(/\n\n+/))
    controls.concat(File.read(File.join(__dir__, "affine_failures.sat")).strip.split(/\n\n+/))
    expected = 29
  end
  names = controls.map { |stmt| stmt[/^\+ (reject\.\w+)/, 1] }
  abort "unexpected open controls" unless names.size == expected && names.compact.uniq == names
  samples = [[], []]
  Dir.mktmpdir("satori-open") do |dir|
    path = File.join(dir, "open.sat")
    File.write(path, imports + controls.join("\n\n") + "\n")
    (-1...rounds).each do |i|
      (i.even? ? [0, 1] : [1, 0]).each do |index|
        start = Process.times
        out, ok, elapsed = run(binaries[index], "prove", path)
        finish = Process.times
        abort out unless !ok && out.strip == "-- prove: open goals: #{names.join(", ")}"
        cpu = finish.cutime + finish.cstime - start.cutime - start.cstime
        samples[index] << [elapsed, cpu] unless i.negative?
      end
    end
  end
  samples.each_with_index do |rows, index|
    wall, cpu = rows.transpose.map { |column| column.sort[rounds / 2] }
    puts format("%s on #{expected} open goals over %d pairs: %.3f s elapsed, %.3f s CPU",
                index.zero? ? "Baseline" : "Candidate", rounds, wall, cpu)
  end
end

def run_tensor_cases(satori)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  cases = {
    "tensor_cubic" => ["disc", "ℚ", 4, "A1", "G2"],
    "tensor_quad" => ["quad", "ℝ", 6, "A3", "B3"],
    "tensor_hidden" => ["hidden", "ℚ", 4, "A1", "G2"],
    "tensor_diagonal" => ["diagonal", "ℚ", 6, "A3", "B3"],
    "tensor_dense" => ["dense", "ℚ", 4, "A1", "G2"],
    "tensor_adjoint" => ["traceless", "ℚ", 8, "A2", "A2"],
    "tensor_shifted" => ["shifted", "ℚ", 8, "A2", "A2"],
    "tensor_crossing" => ["crossing", "ℚ", 8, "A2", "A2"],
    "tensor_swap" => ["swap", "ℚ", 8, "A2", "A2"],
    "tensor_rotated" => ["rotated", "ℚ", 8, "A2", "A2"],
    "tensor_height4" => ["heightfour", "ℚ", 8, "A2", "A2"],
    "tensor_height5" => ["heightfive", "ℚ", 8, "A2", "A2"],
    "tensor_coupled" => ["coupled", "ℚ", 8, "A1", "A2"],
    "tensor_twisted" => ["twisted", "ℚ", 8, "A1", "A2"],
    "tensor_tilted" => ["tilted", "ℚ", 8, "A1", "A2"],
    "tensor_hiddenpair" => ["hiddenpair", "ℚ", 8, "A1", "A2"],
    "tensor_sextic" => ["catalecticant", "ℚ", 7, "A1", "B2"],
    "tensor_quint" => ["quint", "ℚ", 5, "B2", "A3"],
    "tensor_reframe" => ["reframe", "ℚ", 5, "B2", "A3"],
    "tensor_deepframe" => ["deepframe", "ℚ", 5, "B2", "A3"],
    "tensor_swaps" => ["swaps", "ℚ", 5, "B2", "A3"]
  }
  # The same input has a different solution if two copies are allowed.
  runs = cases.to_a + [["tensor_deepframe", ["deepframe", "ℚ", 5, "B2", "B3"]]]
  Dir.mktmpdir("satori-tensor") do |dir|
    run_pivot_cases(satori, dir)
    runs.each do |file, args|
      raw = File.join(__dir__, "#{file}.sat")
      options = []
      if file == "tensor_height5"
        out, ok, = run(satori, "discover-extension", "--height", "4", raw)
        abort out unless !ok && out.strip == "-- discover-extension: search: no split basis through height 4"
        puts "Exhausted height 4, retrying at height 5"
        options = ["--height", "5"]
      elsif file == "tensor_tilted"
        # Only zero has scalar height one. The large rational coefficients
        # have to follow from equations and the splitting condition.
        options = ["--height", "1"]
      elsif args[-2] == "B2"
        options = args.last == "A3" ? %w[--max-copies 1 --height 1] : %w[--dimension 21 --max-copies 2]
      end
      proof, ok, elapsed = run(satori, "discover-extension", *options, raw)
      abort proof unless ok
      text, statements, checks = expanded_tensor(File.read(raw), proof, *args)
      puts "Derived #{args[-2]} and #{args[-1]} with #{statements.size} proofs in #{elapsed.round(3)} s"
      path = File.join(dir, "#{file}.sat")
      File.write(path, text)
      out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + checks
      puts "Replayed #{statements.size} proofs and #{checks.size} reference checks in #{elapsed.round(3)} s"
      check_tensor_mutations(satori, dir, proof, args.first)
    end
    raw = File.join(__dir__, "bad_tensor.sat")
    names = File.read(raw).scan(/^-> (\w+)/).flatten
    out, ok, = run(satori, "discover-extension", raw)
    abort out unless names.size == 4 && !ok && out.strip == "-- discover-extension: unsupported invariant: #{names.join(", ")}"
    puts "Rejected #{names.size} unsupported tensor inputs"
    run_split_obstructions(satori, dir)
    run_copy_certificates(satori, dir)
    run_higher_copies(satori, dir)
    run_cross_cases(satori, dir)
  end
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  puts "Tensor discovery, fresh audits, mutations and refusal checks completed in #{elapsed.round(3)} s"
end

# State the exclusion independently using the input gradient and the
# matrix identities PB = B diag(w), BC = I and diag(CB) = 1.
def obstruction_reference(name, field, gradient, scale)
  ids = (1..gradient.size).to_a
  args = ids.map { |i| "x#{i}" }.join(" ")
  variation = ids.map do |i|
    image = ids.map { |j| "p #{i} #{j}*x#{j}" }.join(" + ")
    "(#{gradient[i-1]})*(#{image})"
  end.join(" + ")
  dot = ->(a,b,i,j) { ids.map { |k| "#{a} #{i} #{k}*#{b} #{k} #{j}" }.join(" + ") }
  facts = {}
  ids.each do |i|
    ids.each do |j|
      facts["e#{i}#{j}"] = "#{dot.call('p','b',i,j)} = b #{i} #{j}*w #{j}"
      facts["a#{i}#{j}"] = "#{dot.call('b','c',i,j)} = #{i == j ? 1 : 0}"
    end
    facts["d#{i}"] = "#{dot.call('c','b',i,i)} = 1"
  end
  h = "#{name}Obstruction"
  text = ["+ check.#{name}_split (p b c : ℕ → ℕ → #{field}) (w : ℕ → #{field})",
          "    (stationary : ∀ #{args} : #{field}, #{variation} = 0)"]
  facts.each { |id, eq| text << "    (#{id} : #{eq})" }
  text << "    : " + ids.map { |i| "w #{i} = 0" }.join(" ∧ ")
  text << "  apply #{h}.noSplit p b c w"
  text << "  · intro #{args}"
  text << "    rw [#{h}.coefficient]"
  text << "    linear_combination #{scale}*(stationary #{args})"
  facts.each_key { |id| text << "  · linear_combination #{id}" }
  text.join("\n")
end

def run_split_obstructions(satori, dir)
  raw = File.join(__dir__, "tensor_obstructions.sat")
  cases = {
    "circleform" => ["ℚ", %w[2*x1 2*x2], 2, 1, 1],
    "ellipsoid" => ["ℚ", %w[2*(x1+x2) 2*x1+6*x2-4*x3 10*x3-4*x2], 2, 3, 3],
    "axial" => ["ℝ", %w[2*x1*x3 2*x2*x3 x1^2+x2^2+3*x3^2], 12, 1, 1],
    "rigid" => ["ℚ", %w[4*x1^3 4*x2^3 4*x3^3], 12, 0, 0],
    "cone" => ["ℝ", %w[4*x3*(2*x1*x3-x2^2)+4*x1^3 -4*x2*(2*x1*x3-x2^2) 4*x1*(2*x1*x3-x2^2)], 12, 1, 0],
    "roundeight" => ["ℚ", (1..8).map { |i| "2*x#{i}" }, 2, 28, 28]
  }
  proof, ok, elapsed = run(satori, "discover-extension", "--prove-impossible", raw)
  abort proof unless ok && proof.start_with?(File.read(raw).strip) && !proof.match?(/^import /)
  labels = []
  references = cases.map do |name, (field, gradient, scale, free, squares)|
    h = "#{name}Obstruction"
    abort "wrong obstruction" unless proof.include?("-- #{h} no nonzero split symmetry, free #{free} squares #{squares}\n")
    %w[coefficient nonpositive zeroWeights noSplit].each { |law| labels << "#{h}.#{law}" }
    obstruction_reference(name, field, gradient, scale)
  end
  # D(x,y,z) = (0,x,y) is a nonzero nilpotent symmetry of the cone.
  references << <<~SAT
    + check.cone_shear (x y z : ℝ) : coneObstruction.diff x y z 0 x y = 0
      simp only [coneObstruction.diff, cone] <;> ring
  SAT
  puts "Proved #{cases.size} split obstructions with #{labels.size} proofs in #{elapsed.round(3)} s"
  path = File.join(dir, "obstructions.sat")
  File.write(path, ([proof] + references).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  expected = cases.keys.map { |name| "check.#{name}_split" } + ["check.cone_shear"]
  abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == labels + expected
  puts "Replayed #{labels.size} proofs and #{expected.size} reference checks in #{elapsed.round(3)} s"
  check_mutations(satori, dir, proof, ["ellipsoidObstruction.coefficient"]) do |script|
    script.sub!("(x+y)^2", "(x-y)^2") or abort "missing input cross term"
  end
  out, ok, = run(satori, "discover-extension", "--height", "3", raw)
  abort out unless !ok && out.strip == "-- discover-extension: search: trace obstruction to a nonzero split symmetry, use --prove-impossible"
  [%w[--height 3], %w[--max-copies 2], %w[--prove-impossible]].each do |opts|
    out, ok, = run(satori, "discover-extension", "--prove-impossible", *opts, raw)
    abort out unless !ok && out.start_with?("usage: satori discover-extension ")
  end
  control = File.join(__dir__, "tensor_deepframe.sat")
  out, ok, = run(satori, "discover-extension", "--prove-impossible", control)
  abort out unless !ok && out.strip == "-- discover-extension: no trace obstruction: deepframe"
  puts "Rejected a changed quadratic and declined to exclude a split input"
  run_single_copy_obstructions(satori, dir)
end

def check_single_copy(proof, h, labels, checks)
  labels << "#{h}.noAuxiliary"
  # Read the scalar action independently on every pair of basis inputs.
  # Once the other two outputs vanish, the third coordinate of Jacobi
  # measures the remaining coefficient directly.
  (1..4).to_a.combination(2) do |i,j|
    k = ((1..3).to_a-[i,j]).first
    checks << <<~SAT
      + check.#{h}_scalar#{i}#{j} (a : ℕ → ℕ → ℕ → ℚ)
          (jac : ∀ x y z : ℕ → ℚ, #{h}.wedge a x y 1*z #{k} +
            #{h}.wedge a y z 1*x #{k} + #{h}.wedge a z x 1*y #{k} = 0) : a #{i} #{j} 1 = 0
        have step := jac (#{h}.basis #{i}) (#{h}.basis #{j}) (#{h}.basis #{k})
        simp only [#{h}.wedge, #{h}.basis] at step
        linear_combination step
    SAT
  end
  1.upto(4) { |i| labels << "#{h}.commutes#{i}" }
  { "noVector" => ["derive", 4], "noAdjoint" => ["commute", 3] }.each do |law, (action, width)|
    abort "wrong rank" unless proof.include?("-- #{h} #{law} rank #{6*width}\n")
    labels << "#{h}.#{law}"
    # Obtain each coordinate from equivariance alone. This catches
    # missing outputs or extra premises in the generated theorem.
    ids = (1..width).to_a
    hypotheses = ids.map do |i|
      "(e#{i} : ∀ p u v : ℕ → ℚ, #{h}.#{action} p (#{h}.wedge f u v) #{i} = " \
      "#{h}.wedge f (#{h}.derive p u) v #{i} + #{h}.wedge f u (#{h}.derive p v) #{i})"
    end
    ids.each do |k|
      checks << <<~SAT
        + check.#{h}_#{law}#{k} (f : ℕ → ℕ → ℕ → ℚ) (x y : ℕ → ℚ)
            #{hypotheses.join("\n    ")} : #{h}.wedge f x y #{k} = 0
          have zero := #{h}.#{law} f x y (#{h}.basis #{k}) #{ids.map { |i| "e#{i}" }.join(" ")}
          simp only [#{h}.basis] at zero
          linear_combination zero
      SAT
    end
  end
  checks << <<~SAT
    + check.#{h}_alternating (f : ℕ → ℕ → ℕ → ℚ) (x y : ℕ → ℚ) (k : ℕ) :
        #{h}.wedge f y x k = -(#{h}.wedge f x y k)
      simp only [#{h}.wedge] <;> ring
  SAT
  # Every elementary coefficient must be accessible without any
  # symmetry or vanishing assumptions on the supplied array.
  (1..4).to_a.combination(2) do |i, j|
    checks << <<~SAT
      + check.#{h}_entry#{i}#{j} (f : ℕ → ℕ → ℕ → ℚ) (k : ℕ) :
          #{h}.wedge f (#{h}.basis #{i}) (#{h}.basis #{j}) k = f #{i} #{j} k
        simp only [#{h}.wedge, #{h}.basis] <;> ring
    SAT
  end
end

# The discriminant admits a G2 construction on two copies. Check the
# obstruction for one copy in both the original and hidden coordinates.
def run_single_copy_obstructions(satori, dir)
  options = ["--max-copies", "1"]
  { "cubic" => "disc", "hidden" => "hidden" }.each do |file, name|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    out, ok, = run(satori, "discover-extension", "--height", "4", *options, raw)
    abort out unless !ok && out.strip == "-- discover-extension: search: no nonzero alternating equivariant map on one copy, use --prove-impossible --max-copies 1"
    proof, ok, elapsed = run(satori, "discover-extension", *options, "--prove-impossible", raw)
    abort proof unless ok && proof.start_with?(File.read(raw).strip) && !proof.match?(/^import /)
    h = name+"Stab"
    labels, checks = check_exceptional_roots(proof, h, "ℚ", "A1", 4, "stabilizer", direct: true)
    if file == "hidden"
      add_inverse_labels(labels, h, 4)
      labels << "#{h}.transport"
    end
    check_single_copy(proof, h, labels, checks)
    statements = proof.scan(/^\+ ([\w.]+)/).flatten
    abort "one-copy proof mismatch" unless statements.sort == labels.sort
    puts "Excluded one copy for #{name} with #{labels.size} proofs in #{elapsed.round(3)} s"
    path = File.join(dir, "#{name}_single.sat")
    text = ([proof] + checks).join("\n")
    File.write(path, text)
    refs = text.scan(/^\+ (check\.\w+)/).flatten
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + refs
    puts "Replayed #{labels.size} proofs and #{refs.size} reference checks in #{elapsed.round(3)} s"
  end
  control = File.join(__dir__, "tensor_deepframe.sat")
  out, ok, = run(satori, "discover-extension", "--prove-impossible", *options, control)
  abort out unless !ok && out.strip == "-- discover-extension: no single-copy obstruction: deepframe"
end

def add_inverse_labels(labels, name, n)
  %w[undo redo].each { |op| 1.upto(n) { |i| labels << "#{name}.#{op}#{i}" } }
end

def vector_output_checks(proof, name, n, m, dim, labels, checks)
  stab = name+"Stab"
  grade = name+"Grade"
  output, route, terms, vectors, adjoints =
    case name
    when "catalecticant" then ["mixed", "mixed", 1, 1, 1]
    when "quartic" then ["adjoint", "moments", 0, 1, 1]
    when "quint", "reframe", "deepframe", "swaps" then ["adjoint", "moments", 0, 0, 1]
    when "coupled", "hiddenpair" then ["vector", "pencil", 3, 8, 4]
    when "twisted", "tilted" then ["vector", "pencil", 4, 8, 4]
    else ["vector", "vector", 1, 2, 2]
    end
  trials = proof[/^-- #{grade} DETOUR (.+) cost \d+$/, 1].split(",")
  abort "wrong vector route" unless trials.last == "1/#{route}" && proof.include?("-- #{grade} output #{output}\n")
  abort "untried vector bracket" if output == "mixed" && !trials.include?("1/vector")
  abort "untried parity bracket" if output != "vector" && !trials.include?("1/none")
  rules = proof.scan(/^-- #{grade} production (.+)$/).flatten
  expected = ["vector exchange 1 coefficients 1"] * terms
  expected << "adjoint exchange 1 coefficients 1" if output != "vector"
  abort "wrong outputs" unless rules == expected
  count = dim*(dim-1)*(dim-2)/6
  abort "wrong Jacobi coverage" unless proof.include?("auxiliary 0 Jacobi #{count}\n")
  check_fundamental(proof, grade, dim)
  abort "wrong internal grading" unless proof[/^-- #{grade} internal (.+)$/,1] ==
    proof[/^-- #{grade} fundamental p\d+ (.+)$/,1]
  1.upto(n) { |i| labels << "#{stab}.commutes#{i}" }
  1.upto(dim) { |i| labels << "#{grade}.output#{i}" }
  [["vector", n, vectors], ["adjoint", m, adjoints]].each do |op, width, copies|
    1.upto(copies) do |j|
      %w[Flip Equiv].each { |law| 1.upto(width) { |i| labels << "#{stab}.#{op}#{j}#{law}#{i}" } }
      1.upto(copies) { |i| labels << "#{stab}.#{op}#{j}Seed#{i}" }
    end
  end
  if route != "vector"
    add_inverse_labels(labels, grade, dim)
    1.upto(dim) { |i| labels << "#{grade}.transport#{i}" }
  end
  if output != "vector"
    checks << check_graded_action(name, "ℚ", m, n, 1, 0, original: true)
    checks.concat(quartic_transvectants(false)) if name == "quartic"
    checks.concat(sextic_transvectants(grade)) if output == "mixed"
  elsif route == "pencil"
    checks.concat(coupled_products(grade, name))
  else
    checks.concat(traceless_products(stab, name))
  end
end

# For V with quadratic form Q, the adjoint part of [x,y] acts on z
# by a multiple of x P(y,z) - y P(x,z), where P polarizes Q. Use
# the five input coordinates in the recovered basis, independent of
# the tensor decomposition and of the output change of basis.
def orthogonal_product(name, type, previous)
  grade = "#{name}Grade"
  pair = "check.#{name}_polar"
  product = "check.#{name}_product"
  if type == "A3"
    a, b, c, scale = { "quint" => [1,2,4,4], "reframe" => [2,1,2,2], "deepframe" => [1,-28,14,56],
                       "swaps" => [1,-28,14,56] }.fetch(name)
    a, b = 1, 2 if !previous && name == "reframe"
    if !previous && %w[deepframe swaps].include?(name)
      b = name == "swaps" ? 1 : 2
      scale = 14
    end
    body = "#{grade}.original (#{grade}.embed x) (#{grade}.embed y)"
    defs = ["#{grade}.original", "#{grade}.embed"]
    component = "#{grade}.raw"
  else
    a, b, c, scale = [1,2,14,2]
    block = "check.#{name}_blocks"
    zero = "(#{grade}.basis 0)"
    body = "#{grade}.bracket (#{block} x #{zero}) (#{block} #{zero} y)"
    defs = ["#{grade}.bracket", block, "#{grade}.basis"]
    component = "#{grade}.b"
  end
  text = <<~SAT
    -> #{pair} (x y : ℕ → ℚ) : ℚ :=
        (#{a})*(x 1*y 5+x 5*y 1) + (#{b})*(x 2*y 4+x 4*y 2) + (#{c})*x 3*y 3
    -> #{product} (x y : ℕ → ℚ) : ℕ → ℚ := #{body}
  SAT
  expand = ([product, pair, "#{name}Stab.derive"] + defs + (1..10).map { |k| "#{component}#{k}" }).join(", ")
  1.upto(5) do |i|
    text << <<~SAT
      + check.#{name}_wedge#{i} (x y z : ℕ → ℚ) :
          #{scale}*#{name}Stab.derive (#{product} x y) z #{i} = x #{i}*#{pair} y z - y #{i}*#{pair} x z
        simp only [#{expand}] <;> ring
    SAT
  end
  if type == "B3"
    text << <<~SAT
      + check.#{name}_aux (x y : ℕ → ℚ) : 2*#{product} x y 11 = #{pair} x y
        simp only [#{expand}, #{component}11] <;> ring
    SAT
  end
  text
end

# Independent matrix formulas for the two copies of the adjoint.
def traceless_products(stab, name)
  axes = [[1,3,4],[5,2,6],[7,8,nil]]
  # Convert both inputs and both outputs back through the recovered
  # basis before applying the fixture's substitution.
  comm, sym = { "shifted" => [3, -15], "traceless" => [-6, 30],
                "crossing" => [-6, -10], "swap" => [6, -10],
                "rotated" => ["-1560/961", "2600/961"], "heightfour" => ["18/5", 6],
                "heightfive" => ["-164511/3430", "54837/686"] }.fetch(name)
  additions = { "swap" => %w[d h b h h d b a], "rotated" => %w[g g b g c g c f],
                "heightfour" => %w[gc cd gd bf bh gh bc ba], "heightfive" => %w[dh af ab bg dg dg ba gd] }
  entry = lambda do |v,k|
    next "(#{v} #{k})" if name == "traceless"

    x = "#{stab}.forward (#{v})"
    case name
    when "shifted" then k == 3 ? "(#{x} 3 + 2*#{x} 1)" : "(#{x} #{k})"
    when "crossing" then "(#{x} #{k} + #{k > 4 ? 2 : 1}*#{x} #{9-k})"
    else
      extra = additions.fetch(name)[k-1].chars.map { |axis| "#{x} #{axis.ord-96}" }
      "(#{x} #{k} + #{extra.join(" + ")})"
    end
  end
  at = ->(v,k) { k ? entry.call(v,k) : "(-#{entry.call(v,1)} - #{entry.call(v,2)})" }
  unfold = name == "traceless" ? "" : ", #{stab}.forward"
  product = lambda do |x,y,i,j|
    (0..2).map { |k| "#{at.call(x,axes[i][k])}*#{at.call(y,axes[k][j])}" }.join(" + ")
  end
  trace = (0..2).map { |i| product.call("x","y",i,i) }.join(" + ")
  checks = []
  axes.each_with_index do |row,i|
    row.each_with_index do |idx,j|
      next unless idx
      xy = product.call("x","y",i,j)
      yx = product.call("y","x",i,j)
      correction = i == j ? " - 2*(#{trace})" : ""
      checks << <<~SAT
        + check.#{stab}_comm#{idx} (x y : ℕ → ℚ) : (#{comm})*#{entry.call("#{stab}.vector1 x y",idx)} = (#{xy}) - (#{yx})
          simp only [#{stab}.vector1#{unfold}] <;> ring
        + check.#{stab}_sym#{idx} (x y : ℕ → ℚ) : (#{sym})*#{entry.call("#{stab}.vector2 x y",idx)} = 3*((#{xy}) + (#{yx}))#{correction}
          simp only [#{stab}.vector2#{unfold}] <;> ring
      SAT
    end
  end
  checks
end

# Coefficients of the binary sextic transvectants computed in the
# divided-power convention. Order five lands in the quadratic and
# order three in the sextic. Compare with the actual mixed bracket.
def sextic_transvectants(grade)
  choose = ->(n,k) { (1..k).reduce(1) { |t,i| t*(n-i+1)/i } }
  targets = [[5,0,240], [5,2,-40], [5,1,80]]
  0.upto(6) { |k| targets << [3,k,-6*choose.call(6,k)] }
  targets.each_with_index.map do |(r,k,scale),idx|
    terms = []
    0.upto(r) do |l|
      0.upto(6-r) do |i|
        j = k-i
        next unless j.between?(0,6-r)
        q = (-1)**l * choose.call(r,l) * choose.call(6-r,i) * choose.call(6-r,j)
        terms << "(#{q})*x #{i+l+1}*y #{j+r-l+1}"
      end
    end
    op = "#{grade}.raw#{idx+1}"
    <<~SAT
      + check.#{grade}_transvectant#{idx+1} (x y : ℕ → ℚ) :
          (#{scale})*#{op} (#{grade}.embed x) (#{grade}.embed y) = #{terms.join(" + ")}
        simp only [#{op}, #{grade}.embed] <;> ring
    SAT
  end
end

# Model 3 + 5 as skew and symmetric traceless operators for the form
# with ones on the anti-diagonal. Compare the actual combined bracket
# with an ordinary matrix commutator, independently of its tensor expansion.
def coupled_products(grade, name)
  hidden = name == "hiddenpair"
  scale, skew, symmetric = { "hiddenpair" => [108, 5, 18], "tilted" => [824, 4, 9] }.fetch(name, [-6, 3, 1])
  matrix = lambda do |v|
    v = "#{name}Stab.forward (#{v})" if hidden
    a,b,c,d,e,f,g,h = (1..8).map { |k| "(#{v} #{k})" }
    if name == "twisted"
      a, b, c, f = ["(#{a} + 2*#{d})", "(#{b} - #{e})", "(#{c} + 3*#{g})", "(2*#{f})"]
    elsif name == "tilted"
      a,b,c,d,e,g = ["(#{a} + 2*#{d})", "(#{b} + 5*#{e})", "(#{c} + 3*#{g})",
                     "(#{d} - 4*#{a})", "(#{e} - #{b})", "(#{g} - 4*#{c})"]
    elsif hidden
      a, b, c = ["(#{a} + #{c})", "(#{b} + 2*#{a})", "(#{c} + #{b})"]
    end
    a,b,c = [a,b,c].map { |x| "(#{skew}*#{x})" }
    d,e,f,g,h = [d,e,f,g,h].map { |y| "(#{symmetric}*#{y})" } if symmetric != 1
    [["(#{a} + #{d})", "(#{b} + #{e})", f],
     ["(#{c} + #{g})", "(-2*#{d})", "(#{e} - #{b})"],
     [h, "(#{g} - #{c})", "(#{d} - #{a})"]]
  end
  x = matrix.call("x")
  y = matrix.call("y")
  image = matrix.call("#{grade}.original x y")
  defs = ["#{grade}.original"] + (1..8).map { |i| "#{grade}.raw#{i}" }
  defs << "#{name}Stab.forward" if hidden
  9.times.map do |idx|
    i, j = idx.divmod(3)
    terms = 3.times.map { |k| "(#{x[i][k]}*#{y[k][j]} - #{y[i][k]}*#{x[k][j]})" }
    <<~SAT
      + check.#{grade}_comm#{idx} (x y : ℕ → ℚ) : (#{scale})*#{image[i][j]} = #{terms.join(" + ")}
        simp only [#{defs.join(", ")}] <;> ring
    SAT
  end
end

# Derive the entire zero matrix directly from three cyclic summands.
# Use a separate definition with Kronecker deltas, so a wrong choice of
# output slot, crossing of R indices or omission of a moment is visible.
def projected_jacobi(h, copies, mixed: nil)
  op = "check.#{h}_nested"
  params = "(p : ℕ → ℕ → ℚ) (r : ℕ → ℕ → ℕ → ℕ → ℚ)"
  extra = ""
  target = "#{h}.noParity#{copies} p r"
  unfold = "#{h}.cycle"
  definitions = []
  if mixed == :ordered
    params += " (f : ℕ → ℕ → ℕ → ℕ → ℕ → ℕ → ℚ)"
    extra = (1..copies).map do |j|
      " + #{h}.lift (f #{j} c d) (#{h}.lift (f a b #{j}) x y) z i"
    end.join
    target = "#{h}.noMixed#{copies} p r f v1 v2 v3 v4"
    unfold += ", #{h}.nested"
  elsif mixed == :projected
    # Instantiate the independent coefficients with actual products
    # of structure constants, summing over every intermediate copy.
    coeff = "(f : ℕ → ℕ → ℕ → ℚ)"
    params += " #{coeff}"
    products = (1..copies).map { |j| "f a b #{j}*f #{j} c d" }
    comp = "check.#{h}_compose"
    definitions << "-> #{comp} #{coeff} (a b c d m n : ℕ) : ℚ := #{products.join(' + ')}"
    extra = products.map { |p| " + #{p}*#{h}.vector1 (#{h}.vector1 x y) z i" }.join
    target = "#{h}.noMixed#{copies} p r (#{comp} f)"
    unfold += ", #{comp}"
  end
  text = [<<~SAT]
    -> #{op} #{params} (a b c d : ℕ) (x y z : ℕ → ℚ) (i : ℕ) : ℚ :=
        (if c = d then p a b*#{h}.derive (#{h}.moment x y) z i else 0) +
        #{h}.pair x y*r a b d c*z i#{extra}
    + check.#{h}_zero#{copies} #{params}
  SAT
  ids = (1..copies).to_a
  if mixed == :ordered
    1.upto(4) do |j|
      f = "(f a b d)"
      text << "    (v#{j} : ∀ a b d : ℕ, ∀ q x y : ℕ → ℚ, #{h}.derive q (#{h}.bilin #{f} x y) #{j} = " \
              "#{h}.bilin #{f} (#{h}.derive q x) y #{j} + #{h}.bilin #{f} x (#{h}.derive q y) #{j})"
    end
  end
  steps = []
  goals = ids.product(ids).map do |a,b|
    c = (ids-[a,b]).first || a
    terms = 3.times.map do |k|
      "#{op} p r #{mixed ? "f " : ""}#{[a,b,c].rotate(k).join(" ")} #{c} #{%w[x y z].rotate(k).join(" ")} i"
    end
    text << "    (j#{a}#{b} : ∀ x y z : ℕ → ℚ, ∀ i : ℕ, #{terms.join(" + ")} = 0)"
    steps << "  · intro x y z i"
    steps << "    have step := j#{a}#{b} x y z i"
    steps << "    simp only [#{op}] at step"
    steps << "    simp only [#{unfold}]"
    steps << "    linear_combination step"
    "p #{a} #{b} = 0"
  end
  text << "    : #{goals.join(" ∧ ")}"
  text << "  apply #{target}"
  (definitions+text+steps).join("\n")
end

def expanded_obstruction(input, proof, name, type, n, copies, transported, mixed: nil)
  abort "wrong parity input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  h = name+"Stab"
  labels, checks = check_exceptional_roots(proof, h, "ℚ", type, n, "stabilizer", direct: true)
  if transported
    add_inverse_labels(labels, h, n)
    labels << "#{h}.transport"
  end
  1.upto(n) { |i| labels << "#{h}.commutes#{i}" }
  %w[momentFlip momentEquiv].each do |law|
    1.upto(ROOT_TYPES.fetch(type).first) { |i| labels << "#{h}.#{law}#{i}" }
  end
  %w[pairInvariant pairFlip isolate].each { |law| labels << "#{h}.#{law}" }
  labels << "#{h}.noParity#{copies}" unless mixed == :projected
  if mixed == :projected
    labels.concat(["#{h}.vector1Seed1", "#{h}.noMixed#{copies}"])
    %w[Flip Equiv].each { |law| 1.upto(n) { |i| labels << "#{h}.vector1#{law}#{i}" } }
  elsif mixed == :ordered
    labels.concat(["#{h}.noOrdered", "#{h}.noMixed#{copies}"])
    abort "incomplete ordered rank" unless proof.include?("-- #{h} noOrdered rank #{n**3}\n")
    (1..n).to_a.repeated_permutation(2) do |i,j|
      checks << <<~SAT
        + check.#{h}_ordered#{i}#{j} (f : ℕ → ℕ → ℕ → ℚ) (k : ℕ) :
            #{h}.bilin f (#{h}.basis #{i}) (#{h}.basis #{j}) k = f #{i} #{j} k
          simp only [#{h}.bilin, #{h}.basis] <;> ring
      SAT
    end
  end
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "parity proof mismatch #{(statements-labels)+(labels-statements)}" unless statements.sort == labels.sort
  checks << projected_jacobi(h, copies, mixed: mixed)
  text = ([proof]+checks).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

def run_copy_certificates(satori, dir)
  cases = [
    ["sextic", "catalecticant", "A1", 7, 2, nil],
    ["adjoint", "traceless", "A2", 8, 2, nil],
    ["cubic", "disc", "A1", 4, 3, nil],
    ["hidden", "hidden", "A1", 4, 4, nil],
    ["cubic", "disc", "A1", 4, 2, "G2"],
    ["dense", "dense", "A1", 4, 2, "G2"],
    ["adjoint", "traceless", "A2", 8, 1, "A2"],
    ["sextic", "catalecticant", "A1", 7, 1, "B2"],
    ["deepframe", "deepframe", "B2", 5, 1, "A3"],
    ["quartic", "quartic", "A1", 5, 1, "A2"]
  ]
  cases.each do |file, name, type, n, count, destination|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    options = destination ? ["--prove-minimal"] : ["--prove-impossible", "--copies", count.to_s]
    options += %w[--height 1 --max-copies 1] if %w[deepframe quartic].include?(name)
    proof, ok, elapsed = run(satori, "discover-extension", *options, raw)
    abort proof unless ok
    text, statements, refs =
      if destination
        expanded_tensor(File.read(raw), proof, name, "ℚ", n, type, destination, minimum: count)
      else
        expanded_obstruction(File.read(raw), proof, name, type, n, count, file == "hidden")
      end
    result = destination ? "minimum" : "exclusion"
    puts "Certified #{result} #{count} for #{name} with #{statements.size} proofs in #{elapsed.round(3)} s"
    path = File.join(dir, "#{name}_#{result}.sat")
    File.write(path, text)
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + refs
    puts "Replayed #{statements.size} proofs and #{refs.size} reference checks in #{elapsed.round(3)} s"
    if file == "cubic" && destination.nil?
      check_mutations(satori, dir, proof, ["discStab.pairFlip"]) do |script|
        script.sub!("discStab.pair y x = (-1)*", "discStab.pair y x = (1)*") or abort "missing flip sign"
      end
    end
  end
  %w[cubic deepframe].zip(%w[disc deepframe]).each do |file, name|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    out, ok, = run(satori, "discover-extension", "--prove-impossible", "--copies", "2", raw)
    abort out unless !ok && out.strip == "-- discover-extension: no parity obstruction at 2 copies: #{name}"
  end
  raw = File.join(__dir__, "tensor_cubic.sat")
  out, ok, = run(satori, "discover-extension", "--prove-minimal", "--max-copies", "1", raw)
  abort out unless !ok && out.strip == "-- discover-extension: no certified minimum: disc"
  [%w[--unrestricted], %w[--mixed --unrestricted --prove-impossible --copies 2], %w[--copies 2], %w[--prove-impossible --copies 0], %w[--prove-minimal --prove-impossible],
   %w[--prove-impossible --copies 2 --max-copies 1]].each do |options|
    out, ok, = run(satori, "discover-extension", *options, raw)
    abort out unless !ok && out.start_with?("usage: satori discover-extension ")
  end
  puts "Declined two false exclusions and a bounded minimum"
end

# The action is fixed, but competing brackets may use as many auxiliary
# directions as all endomorphisms of the copy space. Check the arithmetic
# lower bound against an arbitrary proposed dimension and number of slots.
def dimension_reference(h, m, n, target, copies)
  abort "insufficient dimension gap" unless m+(copies-1)*(n+copies-1) < target
  <<~SAT
    + check.#{h}_lower (r a d : ℕ) (cap : a ≤ r*r) (layout : d = #{m}+r*#{n}+a) (fits : #{target} ≤ d) : #{copies} ≤ r
      apply #{h}.minimum r a cap
      omega
  SAT
end

def expanded_dimension(input, proof, name, field, n, type, copies, output)
  abort "wrong dimension input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  m = ROOT_TYPES.fetch(type).first
  h = name+"Stab"
  labels, checks = check_exceptional_roots(proof, h, field, type, n, "stabilizer", direct: true, tensor: !output.nil?)
  if output
    h = name+"Grade"
    dim = ROOT_TYPES.fetch(output).first
    laws, refs = check_exceptional_roots(proof, h, field, output, dim, "adjoint", direct: true)
    labels.concat(laws)
    checks.concat(refs)
    aux = copies*(copies-1)/2
    triples = dim*(dim-1)*(dim-2)/6
    abort "wrong construction size" unless dim == m+copies*n+aux &&
      proof.match?(/^-- #{h} copies #{copies} unknowns \d+ auxiliary #{aux} Jacobi #{triples}$/) &&
      proof.include?("-- #{h} minimum copies #{copies}\n") &&
      proof.include?("+ #{h}.size : (#{m} : ℕ) + #{copies}*#{n} + #{aux} = #{dim}\n")
    witness = proof.match(/^\+ #{h}\.nonzero : #{h}\.bracket \(#{h}\.basis (\d+)\) \(#{h}\.basis (\d+)\) (\d+) ≠ 0$/)
    abort "wrong first-to-last bracket" unless witness && (m+aux+1..m+aux+n).cover?(witness[1].to_i) &&
      (dim-n+1..dim).cover?(witness[2].to_i) && (1..m).cover?(witness[3].to_i)
    check_fundamental(proof, h, dim)
    checks << check_graded_action(name, field, m, n, copies, aux)
    labels.concat(["#{h}.nonzero", "#{h}.size"])
    1.upto(dim) { |i| labels << "#{h}.module#{i}" }
  else
    dim = 45
  end
  labels << "#{h}.minimum"
  checks << dimension_reference(h, m, n, dim, copies)
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "dimension mismatch #{(statements-labels)+(labels-statements)}" unless statements.sort == labels.sort
  text = ([proof]+checks).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

def run_higher_copies(satori, dir)
  cases = [
    ["cubic", "disc", "ℚ", 4, "A1", 3, :ordered],
    ["hidden", "hidden", "ℚ", 4, "A1", 4, :ordered],
    ["sextic", "catalecticant", "ℚ", 7, "A1", 2, :projected],
    ["sextic", "catalecticant", "ℚ", 7, "A1", 4, :projected],
    ["quad", "quad", "ℝ", 6, "A3", 2, "D4"],
    ["quad", "quad", "ℝ", 6, "A3", 3, "B4"],
    ["quad", "quad", "ℝ", 6, "A3", 4, "D5"],
    ["quint", "quint", "ℚ", 5, "B2", 4, "B4"],
    ["quad", "quad", "ℝ", 6, "A3", 4, nil]
  ]
  cases.each do |file, name, field, n, type, copies, output|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    options = case output
              when Symbol then ["--prove-impossible", "--mixed", "--copies", copies.to_s]
              when nil then ["--prove-impossible", "--dimension", "45", "--max-copies", (copies-1).to_s]
              else ["--prove-minimal", "--dimension", ROOT_TYPES.fetch(output).first.to_s]
              end
    proof, ok, elapsed = run(satori, "discover-extension", *options, raw)
    abort proof unless ok
    text, statements, refs =
      if output.is_a?(Symbol)
        expanded_obstruction(File.read(raw), proof, name, type, n, copies, file == "hidden", mixed: output)
      else
        expanded_dimension(File.read(raw), proof, name, field, n, type, copies, output)
      end
    puts "Certified #{name} #{options.join(' ')} with #{statements.size} proofs in #{elapsed.round(3)} s"
    path = File.join(dir, "#{name}_#{copies}_#{output || 'capacity'}.sat")
    File.write(path, text)
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + refs
    puts "Replayed #{statements.size} proofs and #{refs.size} reference checks in #{elapsed.round(3)} s"
  end
  %w[cubic adjoint].zip(%w[disc traceless]).each do |file, name|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    out, ok, = run(satori, "discover-extension", "--prove-impossible", "--mixed", "--copies", "2", raw)
    abort out unless !ok && out.strip == "-- discover-extension: no mixed obstruction at 2 copies: #{name}"
  end
  raw = File.join(__dir__, "tensor_quad.sat")
  out, ok, = run(satori, "discover-extension", "--prove-impossible", "--dimension", "42", "--max-copies", "3", raw)
  abort out unless !ok && out.strip == "-- discover-extension: no dimension obstruction: quad"
  out, ok, = run(satori, "discover-extension", "--prove-minimal", "--dimension", "45", "--max-copies", "3", raw)
  abort out unless !ok && out.strip == "-- discover-extension: no certified minimum: quad"
  [%w[--mixed --mixed], %w[--prove-impossible --mixed --copies 1], %w[--dimension 0], %w[--prove-impossible --dimension 45],
   %w[--prove-impossible --copies 2 --dimension 28]].each do |options|
    out, ok, = run(satori, "discover-extension", *options, raw)
    abort out unless !ok && out.start_with?("usage: satori discover-extension ")
  end
  puts "Checked mixed and dimension refusal boundaries"
end

# Independently assemble RF(x,y) = F(Rx,y) + F(x,Ry) for arbitrary
# bilinear F. All eight coefficients have to vanish simultaneously.
def mixed_lower_reference(h)
  ids = [1,2]
  slots = ids.repeated_permutation(3).to_a
  r = [%w[a b], %w[c d]]
  args = []
  eqs = []
  steps = []
  slots.each do |i,j,k|
    args << "(f #{i} #{j} #{k})"
    left = ids.map { |l| "#{r[k-1][l-1]}*f #{i} #{j} #{l}" }
    right = ids.flat_map do |l|
      ["f #{l} #{j} #{k}*#{r[l-1][i-1]}", "f #{i} #{l} #{k}*#{r[l-1][j-1]}"]
    end
    eqs << "(h#{i}#{j}#{k} : #{left.join(' + ')} = #{right.join(' + ')})"
    steps << "  · linear_combination h#{i}#{j}#{k}"
  end
  <<~SAT
    + check.#{h}_two (a b c d u v w : ℚ) (f : ℕ → ℕ → ℕ → ℚ)
        (metric : u*w-v*v ≠ 0) (active : ¬ (a = 0 ∧ b = 0 ∧ c = 0 ∧ d = 0))
        (x : u*a+v*c = 0) (y : u*b+v*d+v*a+w*c = 0) (z : v*b+w*d = 0)
        #{eqs.join("\n    ")} : #{args.map { |arg| "#{arg} = 0" }.join(" ∧ ")}
      apply #{h}.noTwo a b c d u v w #{args.join(" ")} metric active x y z
    #{steps.join("\n")}
  SAT
end

# Divided-power binary quartic. The order-two transvectant returns a
# quartic, order three a quadratic (the stabilizer), order four a scalar.
def quartic_transvectants(mixed)
  choose = ->(n,k) { (1..k).reduce(1) { |t,i| t*(n-i+1)/i } }
  targets = [[3,0,"adjoint1",1,20], [3,2,"adjoint1",2,-5], [3,1,"adjoint1",3,10]]
  0.upto(4) { |k| targets << [2,k,"vector1",k+1,Rational(7*choose.call(4,k),2)] }
  targets << [4,0,"pair",nil,1] if mixed
  targets.map do |r,k,label,idx,scale|
    terms = []
    0.upto(r) do |l|
      0.upto(4-r) do |i|
        j = k-i
        next unless j.between?(0,4-r)
        q = (-1)**l * choose.call(r,l) * choose.call(4-r,i) * choose.call(4-r,j)
        terms << "(#{q})*x #{i+l+1}*y #{j+r-l+1}"
      end
    end
    op = idx ? "quarticStab.#{label}" : "quarticGrade.pair"
    <<~SAT
      + check.quartic_t#{r}_#{k} (x y : ℕ → ℚ) :
          (#{scale})*#{op} x y #{idx} = #{terms.join(" + ")}
        simp only [#{op}] <;> ring
    SAT
  end
end

# Check the one-copy obstruction on an arbitrary alternating form,
# independently of the synthesized pivot ordering and output dimension.
def scalar_reference(st,n)
  terms = (1..n).to_a.combination(2).map { |i,j| "f #{i} #{j} k*(x #{i}*y #{j}-y #{i}*x #{j})" }
  <<~SAT
    + check.#{st}_no_scalar (f : ℕ → ℕ → ℕ → ℚ) (k : ℕ) (x y : ℕ → ℚ)
        (law : ∀ p u v : ℕ → ℚ, #{st}.wedge f (#{st}.derive p u) v k =
           -#{st}.wedge f u (#{st}.derive p v) k) :
        #{terms.join(" + ")} = 0
      have z : #{st}.wedge f x y k = 0 := by
        apply #{st}.noScalar f x y k
        intro p u v
        linear_combination -(law p u v)
      simp only [#{st}.wedge] at z
      linear_combination z
  SAT
end

def expanded_cross(input, proof, name, minimum, plane)
  abort "wrong mixed input" unless proof.start_with?(input.strip) && !proof.match?(/^import /)
  st = name+"Stab"
  h = name+"Grade"
  quartic = name == "quartic"
  n,m,type,output,mult = quartic ? [5,3,"A1","C3",1] : [8,8,"A2","A5",2]
  copies,aux,width = plane ? [2,1,7] : [3,3,33]
  dim = m + aux + copies*n
  count = dim*(dim-1)*(dim-2)/6
  labels, checks = check_exceptional_roots(proof, st, "ℚ", type, n, "stabilizer", direct: true)
  abort "wrong mixed construction" unless proof.include?("-- #{h} copies #{copies} unknowns #{width} auxiliary #{aux} Jacobi #{count}\n")
  if plane
    grades = [0]*m + [1]*(n+1) + [0]*n
    abort "wrong singular action" unless proof.include?("-- #{h} internal #{grades.join(",")}\n") &&
      proof.include?("-- #{h} output plane\n") && proof.include?("-- #{h} production vector exchange -1 plane 2\n")
    %w[skew homogeneous jacobi].each { |law| 1.upto(dim) { |i| labels << "#{h}.#{law}#{i}" } }
    %w[faithful1 squareZero1 squareZero2 radical].each { |law| labels << "#{h}.#{law}" }
  else
    laws, refs = check_exceptional_roots(proof, h, "ℚ", output, dim, "adjoint", direct: true)
    labels.concat(laws)
    checks.concat(refs)
    check_fundamental(proof, h, dim)
    abort "wrong cross product" unless proof.include?("-- #{h} output cross\n") && proof.include?("-- #{h} production vector exchange -1 volume 3\n")
    add_inverse_labels(labels, h, dim)
    1.upto(dim) { |i| labels << "#{h}.transport#{i}" }
    %w[faithful dual].each { |law| 1.upto(3) { |i| labels << "#{h}.#{law}#{i}" } }
  end
  if !quartic && name != "traceless"
    add_inverse_labels(labels, st, n)
    labels << "#{st}.transport"
  end
  1.upto(n) { |i| labels << "#{st}.commutes#{i}" }
  [["vector", n], ["adjoint", m]].each do |op, size|
    1.upto(mult) do |j|
      %w[Flip Equiv].each { |law| 1.upto(size) { |i| labels << "#{st}.#{op}#{j}#{law}#{i}" } }
      1.upto(mult) { |i| labels << "#{st}.#{op}#{j}Seed#{i}" }
    end
  end
  %w[output module auxAction].each { |law| 1.upto(dim) { |i| labels << "#{h}.#{law}#{i}" } }
  labels << "#{h}.skewMetric"
  checks << check_graded_action(name, "ℚ", m, n, copies, aux, original: !plane)
  checks.concat(quartic ? quartic_transvectants(true) : traceless_products(st, name))
  bracket, component = plane ? %w[bracket b] : %w[original raw]
  # Test every active product in the original coordinates, including
  # the copy whose entire module projection vanishes in the plane.
  copies.times do |i|
    a,b,c = (0...copies).to_a.rotate(i)
    x = Array.new(copies, "(#{h}.basis 0)")
    y = x.dup
    x[a] = "x"
    y[b] = "y"
    1.upto(n) do |j|
      k = m+aux+(plane ? i : 2-c)*n+j
      rhs = plane && i == 1 ? "0" : "#{st}.vector#{mult} x y #{j}"
      checks << <<~SAT
        + check.#{h}_cross#{k} (x y : ℕ → ℚ) :
            #{h}.#{bracket} (check.#{name}_blocks #{x.join(" ")}) (check.#{name}_blocks #{y.join(" ")}) #{k} =
            #{rhs}
          simp only [#{h}.#{bracket}, #{h}.#{component}#{k}, check.#{name}_blocks, #{h}.basis, #{st}.vector#{mult}] <;> ring
      SAT
    end
  end
  if minimum
    abort "unexpected dimension bound" if proof.include?("#{h}.size :")
    abort "missing mixed minimum" unless proof.include?("-- #{h} minimum copies #{copies}\n")
    %w[nonzero auxiliaryOutput moduleOutput].each { |law| labels << "#{h}.#{law}" }
    if plane
      abort "incomplete wedge rank" unless proof.include?("-- #{st} noScalar rank #{n*(n-1)/2}\n")
      labels << "#{st}.noScalar"
      checks << scalar_reference(st,n)
    else
      %w[cancel noOne skew noTwo].each { |law| labels << "#{h}.#{law}" }
      checks << mixed_lower_reference(h)
    end
  end
  statements = proof.scan(/^\+ ([\w.]+)/).flatten
  abort "mixed mismatch #{(statements-labels)+(labels-statements)}" unless statements.sort == labels.sort
  text = ([proof]+checks).join("\n")
  [text, statements, text.scan(/^\+ (check\.\w+)/).flatten]
end

def run_cross_cases(satori, dir)
  inputs = [%w[adjoint traceless], %w[shifted shifted], %w[crossing crossing], %w[quartic quartic]]
  [false,true].product(inputs).each do |plane,(file,name)|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    minimum = plane || file != "crossing"
    options = minimum ? %w[--mixed --prove-minimal] : %w[--dimension 35]
    options += %w[--unrestricted --max-copies 2] if plane
    proof, ok, elapsed = run(satori, "discover-extension", *options, raw)
    abort proof unless ok
    text, statements, refs = expanded_cross(File.read(raw), proof, name, minimum, plane)
    kind = plane ? "plane" : "cross"
    puts "Constructed mixed #{kind} for #{name} with #{statements.size} proofs in #{elapsed.round(3)} s"
    path = File.join(dir, "#{name}_#{kind}.sat")
    File.write(path, text)
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == statements + refs
    puts "Replayed #{statements.size} proofs and #{refs.size} reference checks in #{elapsed.round(3)} s"
    if plane && file == "quartic"
      check_mutations(satori, dir, proof, ["quarticGrade.faithful1"]) do |script|
        script.sub!("then (1)*p 1*x 2 else", "then (2)*p 1*x 2 else") or abort "missing shear"
      end
      puts "Rejected a changed auxiliary action"
    elsif !plane && file == "adjoint"
      check_mutations(satori, dir, proof, ["tracelessGrade.skewMetric"]) do |script|
        script.sub!(/^(-> tracelessGrade\.metric .*?)\+x 2\*y 2/, '\1-x 2*y 2') or abort "missing middle metric term"
      end
      puts "Rejected a sign change in the copy metric"
    end
  end
  [%w[adjoint traceless 2], %w[sextic catalecticant 4], %w[cubic disc 4]].each do |file, name, limit|
    raw = File.join(__dir__, "tensor_#{file}.sat")
    out, ok, = run(satori, "discover-extension", "--prove-minimal", "--mixed", "--max-copies", limit, raw)
    abort out unless !ok && out.strip == "-- discover-extension: no certified minimum: #{name}"
  end
  raw = File.join(__dir__, "tensor_quartic.sat")
  out, ok, = run(satori, "discover-extension", "--mixed", "--unrestricted", "--prove-minimal", "--max-copies", "1", raw)
  abort out unless !ok && out.strip == "-- discover-extension: no certified minimum: quartic"
  puts "Declined unsupported mixed minima"
end
