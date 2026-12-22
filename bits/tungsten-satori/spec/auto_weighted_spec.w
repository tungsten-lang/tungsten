use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
s.run_source(proof_declarations(root + "prelude/nat.sat", ["add_one_add.nat", "sub_zero.nat",
  "add_sub_add_right.nat", "sub_step.nat"]))
s.run_source(proof_declarations(root + "prelude/order.sat", ["mul_le_mul_left.nat", "mul_right_cancel_pos.nat"]))
base = root + "spec/auto_weighted"
s.run_source(File.read(base + ".sat").replace("import nat\nimport order\n", ""))
["positive_scale", "origin", "outside", "weighted_row", "scale_run", "shift_row"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "missing, open or untrusted proof " + name
if s.failures != 0
  raise "unexpected failure in setup"
["unguarded_row", "wrong_weight", "wrong_shift"].each -> (name)
  cmd = parse_program(proof_declarations(base + "_failure.sat", [name]))[0]
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[name] != nil || !msg.include?("auto failed")
    raise "unexpected verdict for " + name + " " + msg
<< "Weighted induction passed"
