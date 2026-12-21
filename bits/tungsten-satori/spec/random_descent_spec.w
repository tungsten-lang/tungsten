use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function", "list"].each -> (name) s.run_import(name)
s.run_file(root + "spec/random_descent.sat")
if s.failures != 0
  raise "random descent proofs failed"

# Only the length identities that rearrange sums use ring.
ring = ["relation.diamond_remaining", "relation.steps_cost", "relation.steps_exact_length",
        "relation.diamond_paths_equal", "diamond_remaining", "count_steps", "counted_length",
        "descent_same_endpoint", "counted_choose", "descent_equal_bound", "descent_cost_reverse",
        "count_unit_bound", "count_steps_noise"]
["prelude/descent", "spec/random_descent"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    if !block[1][0].starts_with?("+ ")
      next
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open proof " + name
    tags = ring.include?(name) ? ["oracle:ring"] : []
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")

# Replaying a counted path uses just that fact. Its numerical length
# does not need to fit in the search budget.
s.run_source("opaque link : ℕ → ℕ → Prop\n" +
  "axiom counted : relation.steps link 1000000 0 2\n" +
  "axiom first : link 0 1\naxiom second : link 1 2\n" +
  "+ shortcut : reachable link 0 2 := by auto \[first, second, counted]\n")
proof = s.theorems["shortcut"]
if proof == nil || proof.tags.size != 1 || !proof.tags.include?("axiom:counted")
  raise "unexpected dependencies for counted path"

bad = parse_program(File.read(root + "spec/random_descent_failure.sat"))
models = ["unequal_ends", "backwards_bound", "missing_diamond", "repeat_loop"]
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
if count != 27
  raise "missing random descent controls"
<< "Random descent, exact path lengths and counterexamples passed"
