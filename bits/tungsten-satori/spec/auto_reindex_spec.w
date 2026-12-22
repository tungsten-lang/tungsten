use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
pre = root + "prelude/"
s.run_source(proof_declarations(pre + "nat.sat", ["nat.induct", "add_one_add.nat", "sub_zero.nat",
  "add_sub_cancel.nat", "sub_succ_right.nat"]))
s.run_source(proof_declarations(pre + "list.sat", ["sum_below", "sum_list", "mem_cons", "map"]))
s.run_source(proof_declarations(pre + "finite_sum.sat", ["sum_below_zero", "sum_below_succ"]))
s.run_source(proof_declarations(pre + "list_sum.sat", ["list_sum.nil", "list_sum.cons"]))
# Neither congruence rule is available when auto first proves it.
s.run_source("+ sum_below.congr (f g : ℕ → α) (n : ℕ) (h : ∀ i < n, f i = g i) : sum_below n f = sum_below n g := by auto\n")
s.run_source("+ list_sum.congr (xs : list α) (f g : α → β) (h : ∀ i ∈ xs, f i = g i) : sum_list xs f = sum_list xs g := by auto\n")
s.run_source(proof_declarations(pre + "finite_sum.sat", ["sum_below.reindex_of_inverse"]))
s.run_source(proof_declarations(pre + "arith.sat", ["sum_add.real", "sum_below.zero.real",
  "sum_below.swap.real", "sum_below.single_out.real", "sum_below.single.real"]))
s.run_source(proof_declarations(pre + "arith.sat", ["sum_below.split.real", "sum_below.succ_front.nat",
  "sum_below.succ_front.int", "sum_below.succ_front.rat", "sum_below.succ_front.real"]))
base = root + "spec/auto_reindex"
s.run_source(File.read(base + ".sat").replace("import list_sum\n", ""))
names = ["sum_below.congr", "list_sum.congr", "remap", "invariant", "reflected", "backwards", "translated", "dependent",
  "both_ends", "shifted_cut", "reversed_cut", "transported", "involution"]
names.each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "missing, open or untrusted proof " + name
if s.failures != 0
  raise "unexpected failure in setup"
bad = ["other_list", "no_initial", "late", "dropped", "wrong_offset", "missing_bound",
  "overlap", "arbitrary_add", "not_onto", "escapes"]
bad.each -> (name)
  cmd = parse_program(proof_declarations(base + "_failure.sat", [name]))[0]
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[name] != nil || !msg.include?("auto failed")
    raise "unexpected verdict for " + name + " " + msg
<< "Finite reindexing passed"
