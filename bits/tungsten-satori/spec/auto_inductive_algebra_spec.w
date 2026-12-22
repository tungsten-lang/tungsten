use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
s.run_source(proof_declarations(root + "prelude/nat.sat", ["add_one_add.nat", "nat.monotone_of_step",
  "add_sub_cancel.nat", "add_sub_cancel_left.nat", "sub_sub_cancel.nat"]))
s.run_source(proof_declarations(root + "prelude/order.sat", ["mul_le_mul_left.nat", "mul_right_cancel_pos.nat"]))
base = root + "spec/auto_inductive_algebra"
s.run_source(File.read(base + ".sat").replace("import nat\nimport order\n", ""))
laws = ["cancel", "cancel_right", "right_inverse", "twice", "right_unit"]
names = ["first_column", "outside", "diagonal", "second_column", "pairs", "nonzero", "growing"] + laws
names.each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "missing, open or untrusted proof " + name
  if laws.include?(name) && !th.tags.empty?()
    raise "algebraic proof used an oracle " + name
s.run_source(proof_declarations(base + "_failure.sat", ["masked"]))
if s.failures != 0 || s.theorems["masked"] == nil
  raise "unexpected failure in setup"
controls = ["on_edge", "wrong_count", "no_bound", "cancel_zero", "decreasing", "commute", "other"]
controls.each -> (name)
  cmd = parse_program(proof_declarations(base + "_failure.sat", [name]))[0]
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[name] != nil || !msg.include?("auto failed")
    raise "unexpected verdict for " + name + " " + msg
  if name == "no_bound" && (!msg.include?("checked counterexample") || !msg.include?("n = 0, k = 1"))
    raise "expected a checked witness outside the recurrence triangle " + msg
<< "Inductive and algebraic reconstruction passed"
