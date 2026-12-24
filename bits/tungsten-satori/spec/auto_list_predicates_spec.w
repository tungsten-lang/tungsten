use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
root = "bits/tungsten-satori/"
pre = root + "prelude/"
# No list.all_* theorem, sum bound or invariant theorem is in scope.
s.run_source(proof_declarations(pre + "list.sat", ["all", "mem_nil", "mem_cons", "sum_list"]))
s.run_source(proof_declarations(pre + "list_sum.sat", ["list_sum.nil", "list_sum.cons"]))
s.run_source(proof_declarations(pre + "fold.sat", ["list.foldl", "list.foldr", "list.foldl_nil",
  "list.foldl_cons", "list.foldr_nil", "list.foldr_cons"]))
base = root + "spec/auto_list_predicates"
s.run_source(File.read(base + ".sat").replace("import list_sum\n", ""))
["every_at", "every_intro", "every_iff", "every_imp", "every_image", "every_and", "each_ok_iff", "each_transfer",
    "member_real", "member_int", "member_rat", "member_nat"].each -> (name)
  th = s.theorems[name]
  if th == nil || !th.hyps.empty?() || !th.concl.cl || auto_registration_error(th.tags) != nil
    raise "bad proof " + name
if s.failures != 0
  raise "list proof setup failed"
s.run_source(proof_declarations(base + "_failure.sat", ["some_ok"]))
bad = ["no_mem", "other_mem", "single", "reversed_imp", "signed", "other_sum", "other_sign", "wrong_recursion"]
models = []
["l", "r"].each -> (dir)
  ["no_base", "no_step", "wrong_list", "wrong_step"].each -> (name)
    models.push(dir + "_" + name)
controls = proof_declarations(base + "_failure.sat", bad) + "\n" +
  proof_declarations(root + "spec/auto_fold_invariant_failure.sat", models)
parse_program(controls).each -> (cmd)
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  expected = models.include?(cmd.name) ? "checked counterexample" : "auto failed"
  if s.theorems[cmd.name] != nil || !msg.include?(expected)
    raise "unexpected result for " + cmd.name + " " + msg
<< "List predicate induction and checked fold counterexamples passed"
