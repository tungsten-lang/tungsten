use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function", "list"].each -> (name) s.run_import(name)
s.run_file(root + "spec/normalization.sat")
if s.failures != 0
  raise "normalization proofs failed"

# Only examples asking auto to synthesize a rank use arithmetic.
arithmetic = ["nf_of_rank", "nf_eq_rank"]
["prelude/normalization", "spec/normalization"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    if !block[1][0].starts_with?("+ ")
      next
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open proof " + name
    tags = arithmetic.include?(name) ? ["oracle:arith"] : []
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")

# A shorter equality explanation must not inherit the unused detour.
s.run_source("opaque step : ℕ → ℕ → Prop\nopaque label : ℕ → ℕ\n" +
  "axiom preserve : ∀ a b, step a b → label a = label b\n" +
  "axiom first : step 0 1\naxiom second : step 1 2\naxiom direct : step 0 2\n" +
  "+ short_label : label 2 = label 0 := by auto \[preserve, first, second, direct]\n")
proof = s.theorems["short_label"]
if proof == nil || proof.tags.size != 2 || !proof.tags.include?("axiom:preserve") || !proof.tags.include?("axiom:direct")
  raise "unused path in invariant proof"

bad = parse_program(File.read(root + "spec/normalization_failure.sat"))
models = ["inv_separated", "apart_other", "wrong_ends", "inv_unrelated_goal"]
count = 0
bad.each -> (cmd)
  if cmd.kind == :import
    next
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed") || msg.include?("no natural rank") ||
      msg.include?("counterexample:") != models.include?(cmd.name)
    raise "wrong result for " + cmd.name + " " + msg
  count += 1
if count != 23
  raise "missing normalization controls"
<< "Canonical representatives, normalization and invariant separation passed"
