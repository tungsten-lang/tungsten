use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
pre = root + "prelude/"
# Exclude the composition, limit and interval results being reconstructed.
s.run_source(proof_declarations(pre + "nat.sat", ["add_one_add.nat"]))
s.run_source(proof_declarations(pre + "function.sat", ["function.injective", "function.surjective", "function.bijective"]))
s.run_source(proof_declarations(pre + "list.sat", ["append", "sum_below"]))
s.run_source(proof_declarations(pre + "finite_sum.sat", ["sum_below_zero", "sum_below_succ", "sum_below.congr"]))
s.run_source(proof_declarations(pre + "arith.sat", ["sum_below.split.real", "sum_below.zero.real", "sum_below.eq_zero.real"]))
s.run_source(proof_declarations(pre + "real_bounds.sat", ["abs_cases.real"]))
s.run_source(proof_declarations(pre + "real.sat", ["tends_to", "partial_sum"]))
s.run_source(proof_declarations(pre + "limits.sat", ["tends_to.const", "tends_to.of_tail_map"]))
base = root + "spec/auto_reconstruction"
if s.failures != 0
  raise "reconstruction setup failed"
names = ["run_twice", "visit_parts", "three_maps", "same_domain", "open_interval", "distance",
  "stride", "increasing_index", "change_tail", "constant_tail", "drop_tail", "stable_sum"]
s.run_source(File.read(base + ".sat").replace("import limits\nimport arith\n", ""))
names.each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "missing, open or untrusted proof " + name
if s.failures != 0
  raise "unexpected proof failure"
count = 0
parse_program(File.read(base + "_failure.sat")).each -> (cmd)
  if cmd.kind != :theorem
    next
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "unexpected verdict for " + cmd.name + " " + msg
  count += 1
if count != 9
  raise "missing controls"
<< "Reconstruction passed"
