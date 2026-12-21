use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
s.run_source(proof_declarations(root + "prelude/list.sat", ["sum_below"]))
s.run_source(proof_declarations(root + "prelude/finite_sum.sat", ["sum_below_zero", "sum_below_succ"]))
base = root + "spec/auto_sum_induction"
s.run_source(File.read(base + ".sat").replace("import finite_sum\n", ""))
if s.failures != 0
  raise "failed to reconstruct induction or guarded bounds"
["sum_closed", "shifted_closed", "from_everywhere", "preserve_cutoff"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "missing, open or untrusted proof " + name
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
if count != 5
  raise "missing induction or guard controls"
<< "Finite sum induction and tail bounds passed"
