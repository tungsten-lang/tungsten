use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
pre = root + "prelude/"
s.run_source(proof_declarations(pre + "logic.sat", ["if_pos", "if_neg"]))
s.run_source(proof_declarations(pre + "nat.sat", ["nat.induct", "add_one_add.nat", "add_sub_cancel.nat",
  "sub_zero.nat", "sub_succ_right.nat"]))
s.run_source(proof_declarations(pre + "list.sat", ["sum_below"]))
s.run_source(proof_declarations(pre + "finite_sum.sat", ["sum_below_zero", "sum_below_succ", "sum_below.congr"]))
s.run_source(proof_declarations(pre + "arith.sat", ["sum_add.real", "sum_sub.real", "sum_const_mul.real",
  "sum_below.zero.real", "sum_below.eq_zero.real", "sum_below.succ_front.real",
  "sum_below.single_out.real", "sum_below.single.real"]))
s.run_source(proof_declarations(pre + "limit_support.sat", ["sum_below.single_support.real"]))
series = pre + "formal_series.sat"
s.run_source(proof_declarations(series, ["fps.mul"]))
if s.failures != 0
  raise "series setup failed"
# Reconstruct from statements without registering the original proofs.
goals = ["fps.constant", "fps.linear", "fps.comm", "fps.bilinear", "fps.scale_right", "fps.prefix", "fps.order", "fps.leading"]
auto = parse_program("+ probe : True := by auto\n")[0].tactics
parse_program(proof_declarations(series, goals)).each -> (cmd)
  s.elab.reset_counter
  s.elab.begin_decl_shapes
  r = s.elab.elab_prop(cmd.ty, cmd.binders, true)
  proof = s.prove_with_tactics(r[0], r[1], auto)
  if !proof.hyps.empty?() || !proof.concl.cl || !tm_eq(proof.concl, r[0]) || auto_registration_error(proof.tags) != nil
    raise "open or untrusted reconstruction of " + cmd.name

bad = ["missing_constant", "lost_cross_term", "short_prefix", "order_endpoint"]
parse_program(proof_declarations(root + "spec/formal_series_failure.sat", bad)).each -> (cmd)
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("checked counterexample")
    raise "missing checked counterexample for " + cmd.name + " " + msg
<< "Formal series reconstruction passed"
