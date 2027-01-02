# frozen_string_literal: true

# Bind the construction to the requested root system, the representation
# and all positive roots. The torus point is in the open positive chamber
# since every simple root evaluates there to the same positive integer.
def torus_example(satori, type, labels, size)
  _, count, order, cartan = ROOT_TYPES.fetch(type)
  l = cartan.size
  r = count / 2
  proof, ok, = run(satori, "discover-highest", "--realize", type, labels)
  info = proof.scan(/^-- Weyl chambers (\d+), positive roots (\d+), denominator slots (\d+)$/)
  abort "bad chamber inventory for #{type}" unless ok && info.size == 1 && info[0].map(&:to_i).take(2) == [order, r]
  slots = Integer(info[0].last)
  x = "(wc.orbit #{l} ch.M)"
  expected = [
    "+ ch.chambers : wc.chambers #{l} #{order} highest.a ch.M ch.sign ch.next ch.via",
    "+ ch.roots : wd.roots #{l} #{r} highest.a cas.root ch.simple ch.moves",
    "+ ch.weyl : wd.Weyl #{l} #{order} highest.a ch.M ch.sign",
    "+ ch.action (z : ℕ → ℝ) : wc.Action #{l} #{order} highest.a (wc.orbit #{l} ch.M z) ch.sign",
    "+ ch.operator : ∃ D, wc.Linear D ∧ ∀ u, ∀ w < #{order}, ∀ z,",
    "+ ch.denominator : wc.prod #{r} (wc.factorX #{x} cas.root 1) (wc.factorX #{x} cas.root (-1)) = wc.wall #{order} #{x} ch.sign",
    "+ ch.rootProduct : wd.RootProduct #{l} #{order} #{r} highest.a ch.simple ch.M ch.sign",
    "+ ch.character (z : ℕ → ℝ) : wc.wall #{order} #{x} ch.sign z * (∑ b < #{size}, wc.mode #{l} (highest.v b) z) =",
    "+ ch.quotient (z : ℕ → ℝ) (reg : wd.regular #{l} #{r} cas.root z) :",
    "+ ch.quotients : wd.OnQuotients #{l} #{order} #{size} highest.a ch.M ch.sign"
  ]
  expected.each { |statement| abort "missing #{type} #{statement}" unless proof.include?(statement) }
  abort "unexpected extra assumptions" if proof.match?(/^(axiom |opaque )|^  (sorry|admit)|wc\.paths|^\+ cas\.formula /)
  proof << character_inputs(type, "highest", "highest.v" => labels)
  z = (Matrix.rows(cartan).transpose.inverse * Vector.elements(Array.new(l, 1))).to_a
  scale = z.map(&:denominator).reduce(1, :lcm)
  entries = z.each_with_index.map { |q, i| "#{i}=>#{(q * scale).to_i}" }
  proof << "-> ch.point (i : ℕ) : ℝ := [i;#{entries.join(",")}]\n"
  proof << "+ ch.openChamber : wc.wall #{order} #{x} ch.sign ch.point ≠ 0\n"
  proof << "  apply (ch.regular ch.point).mpr\n  decide\n"
  proof << "+ ch.origin : wc.wall #{order} #{x} ch.sign (fun i => 0) = 0\n"
  proof << "  by_contra nz\n  have bad := (ch.regular (fun i => 0)).mp nz\n"
  proof << "  have zero : ¬wd.regular #{l} #{r} cas.root (fun i => 0) := by decide\n  exact zero bad\n"
  puts "#{type} #{labels} dimension #{size}, #{order} chambers, #{slots} slots for #{2**r} signed products"
  proof.gsub("highest.", "hw#{type}.").gsub("cas.", "ct#{type}.").gsub("ch.", "wt#{type}.")
end

def corrupt_torus(satori, path, src)
  # Keep only the A2 tables. Every negative case must reach a false
  # proposition, so an elaboration failure or exhausted budget fails us.
  lines = ["import algebra.weyl_quotient\n"]
  lines.concat(src.lines.grep(/^-> (?:hwA2|ctA2|wtA2)\./))
  frame = "wc.chambers 2 6 hwA2.a wtA2.M wtA2.sign wtA2.next wtA2.via"
  steps = "wd.steps 2 7 3 ctA2.root wtA2.c wtA2.v wtA2.plus wtA2.back wtA2.minus wtA2.undo"
  bad = {
    "reflection" => frame.sub("wtA2.next", "(fun i w => w)"),
    "parity" => frame.sub("wtA2.sign", "(fun w => 1)"),
    "predecessor" => frame.sub("wtA2.via", "(fun w => 0)"),
    "matrix" => frame.sub("wtA2.M", "(fun w i j => 0)"),
    "length" => "wc.simpleMetric 2 hwA2.a ctA2.metric (fun i => 2)",
    "roots" => "wd.roots 2 3 hwA2.a (fun i j => 0) wtA2.simple wtA2.moves",
    "seed" => "wd.seed 2 7 (fun b => 1) (wtA2.v 0)",
    "coefficient" => steps.sub("wtA2.c", "(fun i b => 1)"),
    "exponent" => steps.sub("wtA2.v", "(fun i b j => 0)"),
    "dropped" => steps.sub("wtA2.minus", "wtA2.plus"),
    "inverse" => steps.sub("wtA2.back", "(fun i b => 0)"),
    "sign" => "wd.endpoints 2 6 7 wtA2.M (fun w => 1) (wtA2.c 3) (wtA2.v 3)",
    "residual" => "wd.endpoints 2 6 7 wtA2.M wtA2.sign (fun w => if w = 6 then 1 else wtA2.c 3 w) (wtA2.v 3)",
    "duplicate" => "wd.unique 2 6 (fun w => wtA2.v 3 0)",
    "singular" => "wd.regular 2 3 ctA2.root (fun i => 0)"
  }
  bad.each { |key, claim| lines << "+ damaged.#{key} : #{claim}\n  decide\n" }
  File.write(path, lines.join)
  out, ok, = run(satori, "--audit", "--no-cache", path)
  abort out if ok || out.scan(/^✗ .*?\(theorem damaged\.(\w+)\)/).flatten != bad.keys ||
    out.scan(/^✗ /).size != bad.size || out.scan(/decide: proposition evaluates to False/).size != bad.size
  [%w[--tensor A2 1,0 0,1], %w[--weyl G2 0,1], %w[--casimir B3], %w[--prove-impossible A2], %w[F4 0,0,0,1]].each do |args|
    out, ok, = run(satori, "discover-highest", "--realize", *args)
    reason = args.first == "F4" ? "exceeds 256 chambers" : "usage: satori discover-highest"
    abort "unexpected result for #{args.join(" ")}" if ok || !out.include?(reason)
  end
  puts "Rejected #{bad.size} corrupted claims, four conflicting modes and one over-budget request"
end

def run_realizations(satori)
  cases = [
    ["A1", "4", 5], ["A2", "1,1", 8], ["B2", "1,0", 5], ["G2", "0,1", 7],
    ["A3", "1,0,1", 15], ["B3", "0,0,1", 8], ["C3", "1,0,0", 6],
    ["A4", "1,0,0,0", 5], ["D4", "1,0,0,0", 8]
  ]
  proofs = cases.map { |args| torus_example(satori, *args) }
  imports, body = proofs.join.lines.partition { |l| l.start_with?("import ") }
  src = imports.uniq.join + body.join
  Dir.mktmpdir("satori-realization") do |dir|
    path = File.join(dir, "realizations.sat")
    corrupt_torus(satori, path, src)
    File.write(path, src)
    out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
    claims = src.scan(/^\+ ([\w.]+)/).flatten
    abort out unless ok && claims.uniq == claims && out.scan(/^✓ ([\w.]+) :/).flatten == claims &&
      out.lines.grep(/^✓ [\w.]+ :/).all? { |line| SatoriReplay.trusted?(line) }
    puts "Audited #{claims.size} claims for #{cases.size} Weyl realizations in #{elapsed.round(3)} s"
  end
end
