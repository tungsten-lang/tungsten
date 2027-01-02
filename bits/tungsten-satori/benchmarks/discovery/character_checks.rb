# frozen_string_literal: true

def character_row(name, values)
  values.each_with_index.map { |x, j| "#{name} #{j} = #{x}" }.join(" ∧ ")
end

def character_inputs(type, prefix, heads)
  cartan = ROOT_TYPES.fetch(type).last
  rows = cartan.each_with_index.map { |row, i| character_row("#{prefix}.a #{i}", row.map(&:-@)) }
  heads.each { |name, labels| rows << character_row("#{name} 0", labels.split(",")) }
  "+ #{prefix}.inputs : #{rows.join(" ∧ ")}\n  decide\n"
end

# Each output is standalone. Combine them under separate names to pay
# for a single cold import and still audit every generated declaration.
def character_examples(satori)
  cases = [
    %w[A1 4 1 5], %w[A2 1,1 3 8], %w[B2 1,0 4 5], %w[C3 1,0,0 9 6],
    %w[G2 0,1 6 7], %w[F4 0,0,0,1 24 26], %w[E6 1,0,0,0,0,0 36 27]
  ]
  cases.map do |type, labels, roots, size|
    proof, ok, = run(satori, "discover-highest", "--casimir", type, labels)
    rank = labels.split(",").size
    abort proof unless ok && proof.include?("-- highest labels #{labels}\n") &&
      proof.include?("+ cas.data : wc.TraceData #{rank} #{roots} #{size} highest.v cas.root (wc.metric #{rank} cas.metric) (wc.pair #{rank} cas.dual) cas.flow\n") &&
      proof.include?("exact wc.productFormula ") && proof.include?("+ cas.quotient ") && !proof.include?("wc.paths")
    # Enumerate roots independently as coroots of the dual type.
    # Check membership, allowing the generator to order rows freely.
    _, count, _, cartan = ROOT_TYPES.fetch(type)
    positive = tensor_coroots(cartan.transpose, count)
    abort "wrong #{type} root count" unless positive.size == roots.to_i
    proof << character_inputs(type, "highest", "highest.v" => labels)
    positive.each_with_index do |v, i|
      weight = cartan.map { |row| row.zip(v).sum { |x, y| x * y } }
      proof << "+ cas.member#{i} : ∃ b < #{roots}, #{character_row("cas.root b", weight)}\n  decide\n"
    end
    proof.gsub("highest.", "model#{type}.").gsub("cas.", "trace#{type}.")
  end
end

def clebsch_gordan_examples(satori)
  products = [
    ["dual", "A2", "1,0", "0,1", [["1,1", 8], ["0,0", 1]]],
    ["string", "A1", "2", "3", [["5", 6], ["3", 4], ["1", 2]]],
    ["square", "A2", "1,0", "1,0", [["2,0", 6], ["0,1", 3]]],
    ["unit", "A2", "0,0", "1,0", [["1,0", 3]]],
    ["spin", "B2", "0,1", "0,1", [["0,2", 10], ["1,0", 5], ["0,0", 1]]],
    ["adj", "A2", "1,1", "1,1", [["2,2", 27], ["0,3", 10], ["3,0", 10], ["1,1", 8], ["1,1", 8], ["0,0", 1]]]
  ]
  products.map do |name, type, left, right, expected|
    proof, ok, = run(satori, "discover-highest", "--tensor", type, left, right)
    abort proof unless ok && proof.include?("+ cg.split : hw.split ") &&
      %w[idempotent reconstruct disjoint].all? { |law| proof.include?("+ cg.#{law} ") }
    blocks = proof.scan(/^-- block (\d+) labels ([\d,]+) offset (\d+) dimension (\d+)$/)
    offset = 0
    actual = blocks.each_with_index.map do |(u, label, start, size), index|
      abort "nonconsecutive #{name} summands" unless u.to_i == index && start.to_i == offset
      offset += Integer(size)
      [label, Integer(size)]
    end
    abort "wrong #{name} decomposition #{actual.inspect}" unless actual.sort == expected.sort
    # Bind the advertised labels to the actual matrices, including each
    # copy of the adjoint. Do not give credit for correct comments alone.
    proof << character_inputs(type, "cg", "cg.left.v" => left, "cg.right.v" => right)
    checks = blocks.map do |u, label, start, size|
      rows = character_row("cg.v #{u} 0", label.split(","))
      "+ cg.block#{u} : cg.start #{u} = #{start} ∧ cg.size #{u} = #{size} ∧ #{rows}\n  decide\n"
    end
    (proof + checks.join).gsub("cg.", "cg#{name}.")
  end
end

def reject_character_errors(satori, path, src)
  bad = {
    "dual" => "wc.duality 2 3 traceA2.root traceA2.metric (fun i j => 0)",
    "flow" => "wc.TraceData 2 3 8 modelA2.v traceA2.root (wc.metric 2 traceA2.metric) (wc.pair 2 traceA2.dual) (fun i b c => 0)",
    "edges" => "wc.TraceData 2 3 8 modelA2.v (fun i j => 0) (wc.metric 2 traceA2.metric) (wc.pair 2 traceA2.dual) traceA2.flow",
    "norm" => "wc.TraceData 2 3 8 modelA2.v traceA2.root (fun u => 0) (wc.pair 2 traceA2.dual) traceA2.flow",
    "reflection" => "wc.stable 2 8 modelA2.a modelA2.v (fun i b => b)",
    "inverse" => "hw.inversePair 9 cgdual.J (fun i j => 0)",
    "raising" => "hw.intertwines 3 3 8 0 (cgdual.left.e 0) (cgdual.right.e 0) (fun i j => 0) cgdual.J",
    "offset" => "hw.intertwines 3 3 1 7 (cgdual.left.e 0) (cgdual.right.e 0) (fun i j => 0) cgdual.J"
  }
  lines = ["import algebra.weyl_casimir\n", "import algebra.highest_tensor\n"]
  lines.concat(src.lines.grep(/^-> (?:modelA2|traceA2|cgdual)\./))
  bad.each { |key, goal| lines << "+ damaged.#{key} : #{goal}\n  decide\n" }
  File.write(path, lines.join)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out if ok || out.scan(/^✗ .*?\(theorem damaged\.(\w+)\)/).flatten != bad.keys ||
    out.scan(/^✗ /).size != bad.size || out.scan(/decide: proposition evaluates to False/).size != bad.size

  [%w[--tensor --max-dimension 63 A2 1,1 1,1], %w[--tensor A2 1,0 1],
   %w[--tensor A1 -1 2], %w[--casimir --tensor A2 1,0 1,0], %w[--weyl --casimir B2 0,1]].each do |args|
    out, ok, = run(satori, "discover-highest", *args)
    abort "accepted #{args.join(" ")}" if ok || !out.start_with?("-- discover-highest:")
  end
  puts "Rejected #{bad.size} corrupt certificates and 5 invalid requests"
end

def run_characters(satori)
  characters = character_examples(satori)
  products = clebsch_gordan_examples(satori)
  imports, body = (characters + products).join.lines.partition { |l| l.start_with?("import ") }
  src = imports.uniq.join + body.join
  Dir.mktmpdir("satori-characters") do |dir|
    path = File.join(dir, "characters.sat")
    reject_character_errors(satori, path, src)
    File.write(path, src)
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    claims = src.scan(/^\+ ([\w.]+)/).flatten
    abort out unless ok && claims.uniq == claims && out.scan(/^✓ ([\w.]+) :/).flatten == claims &&
      out.lines.grep(/^✓ [\w.]+ :/).all? { |line| SatoriReplay.trusted?(line) }
    puts "Audited #{claims.size} claims for #{characters.size} characters and #{products.size} tensor products in #{elapsed.round(3)} s"
  end
end
