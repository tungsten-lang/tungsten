use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function", "list"].each -> (name) s.run_import(name)
s.run_import("ranking")
if s.theorems["relation.steps_repeat"] != nil
  raise "repetition test needs only the primitive path laws"
s.run_file(root + "spec/counted_paths_induction.sat")
["symbolic_laps", "cycle_with_exit"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || th.tags != ["oracle:arith", "oracle:ring"]
    raise "could not derive a repeated walk from the primitive path laws: " + name
s.run_file(root + "spec/counted_paths.sat")
if s.failures != 0
  raise "counted path proofs failed"

# Concatenation and splitting use steps_add. A rearrangement of the
# length or the induction for an arbitrary repetition also uses ring.
arith = ["relation.steps_concat", "relation.steps_split", "relation.path_take", "split_path",
         "prefix_exists", "counted_right", "counted_alias", "relation.path_prepend", "length_parameter",
         "has_prefix", "cutoff", "prefix_then_anonymous", "insert_marker", "three_markers"]
both = ["relation.steps_repeat", "two_edges", "combine", "revisit", "counted_million",
        "counted_iterate", "counted_distribute", "counted_cut", "counted_inside",
        "counted_prefix", "counted_big", "symbolic_round_trip", "through_loop", "cycle_then_exit",
        "two_markers", "long_odd", "interior_cycle", "very_long_exit"]
["prelude/counted_paths", "spec/counted_paths"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    if !block[1][0].starts_with?("+ ")
      next
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open proof " + name
    tags = arith.include?(name) ? ["oracle:arith"] : []
    if both.include?(name)
      tags = ["oracle:arith", "oracle:ring"]
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")

# A direct fact takes priority over a longer route. No unrelated
# axiom should appear in the reconstructed theorem.
s.run_source("opaque link : ℕ → ℕ → Prop\n" +
  "axiom first : link 0 1\naxiom second : link 1 2\n" +
  "axiom direct : relation.steps link 2 0 2\n" +
  "+ shortcut : relation.steps link 2 0 2 := by auto \[first, second, direct]\n")
proof = s.theorems["shortcut"]
if proof == nil || proof.tags.size != 1 || !proof.tags.include?("axiom:direct")
  raise "unused hints entered the proof"

bad = parse_program(File.read(root + "spec/counted_paths_failure.sat"))
models = ["too_short", "too_long", "odd_cycle", "reversed", "unequal_zero", "no_prefix", "wrong_endpoint",
          "no_extension", "zero_only", "exhausted", "negative_small", "negative_large", "wrong_exit"]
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
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed") ||
      msg.include?("counterexample:") != models.include?(cmd.name)
    raise "wrong result for " + cmd.name + " " + msg
  count += 1
  if cmd.name == "wrong_exit" && !msg.include?("steps(x, 1000001) = {y}")
    raise "periodic frontier skipped the residual step"
if count != 24
  raise "missing negative controls"
<< "Counted paths, witnesses, proof dependencies and negative controls passed"
