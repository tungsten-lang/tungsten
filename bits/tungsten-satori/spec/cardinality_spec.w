use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat"].each -> (name) s.run_import(name)
root = "bits/tungsten-satori/"
s.run_file(root + "spec/cardinality.sat")
if s.failures != 0
  raise "cardinality proofs failed"

# Verify each link of the construction, including the imported fixed points.
["prelude/set_fixed_point", "prelude/function_inverse", "prelude/cardinality", "spec/cardinality"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    line = block[1][0]
    if !line.starts_with?("+ ") && !line.starts_with?("@\[")
      next
    th = s.theorems[block[0]]
    if th == nil || !th.concl.cl || !th.hyps.empty?() || !th.dependencies.empty?()
      raise "unchecked or open proof for " + block[0]

expected = {"missing_left" => "auto failed", "missing_right" => "auto failed",
            "missing_onto" => "auto failed", "missing_order" => "auto failed",
            "wrong_order" => "no hypothesis matches", "wrong_function" => "no hypothesis matches",
            "disagree" => "cannot match", "wrong_arg" => "type mismatch",
            "blocked" => "argument has the wrong type", "ambiguous" => "could not infer a type",
            "bad_inv" => "auto failed", "bad_rev" => "auto failed",
            "bad_no_inj" => "auto failed", "bad_no_reverse" => "auto failed",
            "bad_rfl" => "sides are not definitionally equal", "bad_proof" => "sides are not definitionally equal",
            "bad_prop" => "goal is not an equation"}
count = 0
parse_program(File.read(root + "spec/cardinality_failure.sat")).each -> (cmd)
  if cmd.kind == :import
    next
  s.elab.reset_counter
  if cmd.name == "test_refl"
    s.exec(cmd)
    next
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if !expected.has_key?(cmd.name) || s.theorems[cmd.name] != nil || !msg.include?(expected[cmd.name])
    raise "wrong result for " + cmd.name + ": " + msg
  count += 1
if count != expected.size
  raise "missing negative controls"
<< "Cardinality, fixed points and polymorphic arguments passed"
