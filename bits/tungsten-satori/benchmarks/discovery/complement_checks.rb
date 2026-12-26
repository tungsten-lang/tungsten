# frozen_string_literal: true

# Check the graph of the chosen complement on arbitrary module inputs,
# separately from the generated H-action and Jacobi certificates.
def complement_checks(proof, name, field, d, m, copies, stable)
  h = "#{name}Grade"
  extra = stable ? m+d : d*(d-1)/2
  offset = m+extra
  n = offset+copies*d
  mode = stable ? "equivariant" : "free_complement"
  width = stable ? (copies == 1 ? d*(d-1)/2 : d*d)*(m+d) : 0
  triples = n*(n-1)*(n-2)/6
  abort "incorrect search for #{name}" unless
    proof.include?("-- #{h} copies #{copies} unknowns #{width} auxiliary #{extra} Jacobi #{triples}\n") &&
    proof.include?("-- #{h} minimum scope three active outputs #{mode}\n") &&
    proof.include?("-- #{h} minimum copies #{copies}\n") &&
    proof.include?("+ #{h}.active :") && proof.include?("+ #{name}Obstruction.span ")
  %w[skew homogeneous jacobi module subalgebra stable].each do |law|
    count = law == "stable" && !stable ? 0 : n
    abort "#{name} #{law}" unless proof.scan(/^\+ #{h}\.#{law}(\d+) /).flatten.map(&:to_i) == (1..count).to_a
  end
  { "nonzero" => 1..m, "auxiliaryOutput" => m+1..offset, "moduleOutput" => offset+1..n }.each do |law, range|
    match = proof.match(/^\+ #{h}\.#{law} : #{h}\.bracket \(#{h}\.basis (\d+)\) \(#{h}\.basis (\d+)\) (\d+) ≠ 0$/)
    a, b, k = match.captures.map(&:to_i) if match
    abort "#{name} #{law} outside block" unless match && offset < a && a < b && b <= n && range.cover?(k)
  end
  inputs = copies == 1 ? %w[x y z] : ["x u", "y v", "z w"]
  left, right, third = inputs.map { |args| "(#{h}.blocks #{args})" }
  tests = []
  compare = lambda do |i, rhs, other = nil|
    defs = [i, other].compact.map { |j| "#{h}.b#{j}" }
    tests << "+ check.graph#{i} (#{inputs.take(2).join(" ")} : ℕ → #{field}) : " \
             "#{h}.b#{i} #{left} #{right} = #{rhs}\n  simp only [#{h}.blocks, #{defs.join(", ")}] <;> ring"
  end
  if stable
    (1..m+d).each do |k|
      compare.call(k <= m ? k : extra+k, "#{h}.b#{m+k} #{left} #{right}", m+k)
    end
    (offset+d+1..n).each { |i| compare.call(i, "0") }
  else
    (1..d).to_a.combination(2).with_index do |(i,j), k|
      compare.call(m+k+1, "x #{i}*y #{j} - x #{j}*y #{i}")
    end
    [1,offset+1].each { |i| compare.call(i, "x 1*y 2 - x 2*y 1") }
    [2..m,offset+2..n].each { |range| range.each { |i| compare.call(i, "0") } }
  end
  # The three displayed outputs together lie in the center of the ideal.
  if n <= 13
    defs = (1..n).map { |i| "#{h}.b#{i}" }
    (1..n).each do |i|
      tests << "+ check.central#{i} (#{inputs.join(" ")} : ℕ → #{field}) : " \
               "#{h}.b#{i} (#{h}.bracket #{left} #{right}) #{third} = 0\n" \
               "  simp only [#{h}.bracket, #{h}.blocks, #{defs.join(", ")}] <;> ring"
    end
  end
  tests
end

def run_complements(satori)
  Dir.mktmpdir("satori-complements") do |dir|
    forms = %w[quartic cubic sextic adjoint obstructions complements].flat_map do |file|
      File.read(File.join(__dir__, "tensor_#{file}.sat")).split(/\n\n+/)
    end.to_h { |block| [block[/^-> (\w+)/, 1], block.strip] }
    path = File.join(dir, "form.sat")
    script = File.join(dir, "audit.sat")
    total = checks = 0
    discover = replay = 0.0
    run_case = lambda do |name, *args|
      File.write(path, forms.fetch(name)+"\n")
      run(satori, "discover-extension", "--mixed", *args, path)
    end
    audit = lambda do |proof, refs|
      names = proof.scan(/^\+ ([\w.]+)/).flatten
      labels = refs.join("\n").scan(/^\+ (check\.\w+)/).flatten
      File.write(script, ([proof]+refs).join("\n")+"\n")
      out, ok, elapsed = run(satori, "--audit", "--no-cache", script)
      abort out unless ok && out.scan(/^✓ (\w+\.\w+) /).flatten == names+labels
      total += names.size
      checks += labels.size
      replay += elapsed
    end
    [["disc",4,3,1,false], ["circleform",2,1,1,false], ["ellipsoid",3,3,1,true],
     ["cone",3,1,1,true], ["middle",3,1,2,true], ["quartic",5,3,2,true],
     ["catalecticant",7,3,1,true], ["traceless",8,8,1,true]].each do |name,d,m,copies,stable|
      proof, ok, elapsed = run_case.call(name, stable ? "--equivariant" : "--free-complement", "--prove-minimal")
      abort proof unless ok && proof.start_with?(forms.fetch(name))
      discover += elapsed
      if copies == 2
        lower = name == "middle" ? "noAdjoint rank 3" : "noVector rank 50"
        abort "missing lower bound" unless proof.include?("-- #{name}Stab #{lower}\n")
        abort "missing projected Jacobi proof" unless proof.include?("+ #{name}Stab.fromJacobi ")
      end
      refs = complement_checks(proof, name, forms[name][/ : (ℚ|ℝ)\)/, 1], d, m, copies, stable)
      audit.call(proof, refs)
      if name == "disc"
        check_mutations(satori, dir, proof, ["discGrade.jacobi1"]) do |script_text|
          script_text.sub!("(1)*(x 10*y 11 - x 11*y 10)", "(2)*(x 10*y 11 - x 11*y 10)") or abort "missing first wedge"
        end
      end
    end
    [["disc","noOrderedVector",64], ["weights","noOrderedAdjoint",25],
     ["quartic","noVector",50], ["middle","noAdjoint",3], ["rigid",nil,nil]].each do |name,law,rank|
      flags = [law ? "--equivariant" : "--free-complement", "--prove-impossible"]
      flags += %w[--max-copies 1] if law && !law.include?("Ordered")
      proof, ok, elapsed = run_case.call(name, *flags)
      expected = law ? "-- #{name}Stab #{law} rank #{rank}\n" : "+ rigidObstruction.rigid "
      abort proof unless ok && proof.include?(expected)
      all = law && law.include?("Ordered")
      abort "wrong scope for #{name}" unless proof.include?("+ #{name}Stab.noCopies ") == !!all
      abort "missing sum over copy pairs" if all && !proof.include?("∑ a < r, ∑ b < r,")
      abort "missing projected Jacobi proof" if law && !proof.include?("+ #{name}Stab.fromJacobi ")
      abort "unbounded copy hypotheses" if all && !proof.include?("∀ a < r, ∀ b < r, ∀ p u v")
      discover += elapsed
      audit.call(proof, [])
      next unless name == "disc"

      # Remove both the action premise and its use in simp. The result
      # must fail to match the actual rank equation during replay.
      broken = proof.sub(/^    \(act : .*\n/, "").gsub("proj, act i hi, act j hj, expand", "proj, expand")
      File.write(script, broken)
      out, ok, = run(satori, "--audit", "--no-cache", script)
      failures = out.lines.grep(/^✗ /)
      abort out unless !ok && failures.size == 1 && failures.first.match?(/\(theorem discStab\.fromJacobi\).*cannot match/)
    end
    puts "Checked 8 minima and 5 obstructions (#{total} proofs, #{checks} reference checks), " \
         "discovery #{discover.round(3)} s, fresh replay #{replay.round(3)} s"
    [["disc", "--prove-minimal"], ["quartic", "--prove-minimal", "--max-copies", "1"],
     ["middle", "--prove-impossible"], ["quartic", "--prove-impossible"],
     ["ellipsoid", "--prove-impossible", "--max-copies", "1"]].each do |name,*args|
      out, ok, = run_case.call(name, "--equivariant", *args)
      abort out unless !ok && out.match?(/\A-- discover-extension: no .*: #{name}\s*\z/)
    end
    [%w[--equivariant --free-complement], %w[--equivariant --height 1], %w[--unrestricted --equivariant],
     %w[--free-complement --dimension 8], %w[--equivariant --prove-impossible --copies 2]].each do |args|
      out, ok, = run_case.call("disc", *args)
      abort out unless !ok && out.start_with?("usage:")
    end
    puts "Rejected a changed wedge, a missing action, 5 unsupported claims and 5 incompatible option combinations"
  end
end
