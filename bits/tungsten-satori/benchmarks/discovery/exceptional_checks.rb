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
  abort "wrong cubic size" unless cubic.size == (d == 15 ? 15 : 45)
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

def check_exceptional_roots(proof, name, field, type, n, label)
  dim, rank, roots = check_root_data(proof, name, type, n, label)
  labels = []
  rank.times do |i|
    rank.times { |j| labels << "#{name}.cartan#{i}_#{j}" }
    roots.each_key { |j| labels << "#{name}.reflect#{i}_#{j}" }
  end
  if label == "stabilizer"
    %w[symplectic stationary].each { |law| labels << "#{name}.#{law}" }
    1.upto(dim) { |i| labels << "#{name}.independent#{i}" }
    roots.each_key { |i| labels << "#{name}.action#{i}" }
    laws = %w[coroot torus eigen]
  else
    laws = %w[skew coroot eigen jacobi]
  end
  laws.each { |law| 1.upto(n) { |i| labels << "#{name}.#{law}#{i}" } }
  checks = roots.map do |i, w|
    rhs = w.each_with_index.map { |c, j| "(#{c})*a #{j+1}" }.join(" + ")
    <<~SAT
      + check.#{name}_weight#{i} (a : ℕ → #{field}) : #{name}.w#{i} a = #{rhs}
        simp only [#{name}.w#{i}] <;> ring
    SAT
  end
  [labels, checks]
end

# Verify that bracketing with the first summand really gives the
# discovered action on both copies, and vanishes in all other slots.
def check_graded_action(name, field, m, n)
  h = "#{name}Grade"
  head = "check.#{name}_head"
  blocks = "check.#{name}_blocks"
  upper = (1..m).map { |i| "if i = #{i} then p #{i} else " }.join
  lower = %w[x y].each_with_index.flat_map do |v, k|
    (1..n).map { |i| "if i = #{m+3+n*k+i} then #{v} #{i} else " }
  end.join
  terms = ["-> #{head} (p : ℕ → #{field}) (i : ℕ) : #{field} := #{upper}0",
           "-> #{blocks} (x y : ℕ → #{field}) (i : ℕ) : #{field} := #{lower}0"]
  1.upto(m+3+2*n) do |i|
    j = i-m-3
    target = j <= 0 ? "0" : "#{name}Stab.derive p #{j <= n ? "x" : "y"} #{(j-1)%n+1}"
    terms << <<~SAT
      + check.#{name}_action#{i} (p x y : ℕ → #{field}) :
          #{h}.bracket (#{head} p) (#{blocks} x y) #{i} = #{target}
        simp only [#{h}.bracket, #{h}.b#{i}, #{head}, #{blocks}, #{name}Stab.derive] <;> ring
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
  labels0, refs = root_checks(proof, name+"Split", d == 4 ? "A1" : "G2", d, field, false)
  labels.concat(labels0)
  checks.concat(refs)
  checks.concat(hermitian_checks(name, d, field))
  checks << determinant_checks(name, d, field, true)
  %w[unit comm jordan characteristic adjugate adjoint differential].each do |law|
    1.upto(j) { |i| labels << "#{h}.#{law}#{i}" }
  end
  %w[degree normalized traceForm associative newtonTwo newtonThree polarized symmetric gradient
     linearized euler coefficient].each { |law| labels << "#{h}.#{law}" }

  [[name+"Stab", a, n, "stabilizer"], [name+"Grade", b, dim, "adjoint"]].each do |key, type, size, label|
    laws, extra = check_exceptional_roots(proof, key, field, type, size, label)
    labels.concat(laws)
    checks.concat(extra)
  end
  scale = d == 4 ? "-1/16" : "-1/24"
  count = dim*(dim-1)*(dim-2)/6
  abort "incorrect coupling" unless proof.lines.map(&:chomp).include?("-- #{name}Grade coupling (#{scale}) Jacobi #{count}")
  form = reference_quartic(proof, h, j)
  abort "wrong invariant" unless form.size == (d == 4 ? 256 : 1036)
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
  cases = { "roots_small" => ["quat", 4, "ℚ", "D6", "E7"], "roots_split" => ["cayley", 8, "ℝ", "E7", "E8"] }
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
    end
    raw = File.join(__dir__, "bad_roots.sat")
    names = File.read(raw).scan(/^-> (\w+)/).flatten
    out, ok, = run(satori, "discover-exceptional", raw)
    abort out unless names.size == 5 && !ok && out.strip == "-- discover-exceptional: unsupported invariant: #{names.join(", ")}"
    puts "Rejected #{names.size} unsupported exceptional inputs"
  end
end
