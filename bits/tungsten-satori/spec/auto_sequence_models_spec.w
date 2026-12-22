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
s.run_source(proof_declarations(pre + "nat.sat", ["add_one_add.nat"]))
s.run_source(proof_declarations(pre + "list.sat", ["sum_below"]))
s.run_source(proof_declarations(pre + "finite_sum.sat", ["sum_below_zero", "sum_below_succ", "sum_below.congr"]))
s.run_source(proof_declarations(pre + "arith.sat", ["sum_below.split.real", "sum_below.zero.real", "sum_below.eq_zero.real"]))
s.run_source(proof_declarations(pre + "real.sat", ["tends_to", "partial_sum"]))
s.run_source(proof_declarations(pre + "limits.sat", ["tends_to.const", "tends_to.not_of_separated"]))
s.run_source(proof_declarations(pre + "limit_support.sat", ["sum_below.support.real", "partial_sum.not_of_separated"]))
if s.failures != 0
  raise "sequence model setup failed"

controls = ["lost_term", "early_agreement", "wrong_limit", "reverse_off_by_one"]
source = proof_declarations(root + "spec/limit_support_failure.sat", controls)
parse_program(source).each -> (cmd)
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("checked counterexample")
    raise "missing checked counterexample for " + cmd.name + " " + msg

p = Prover.new(s)
models = SequenceModels.new(p)
g = Goal.new([], [], s.k.false_tm)
g = g.add_fix("m", mk_var("m", ty_nat))
g = g.add_fix("n", mk_var("n", ty_nat))
g = g.add_fix("f", mk_var("f", ty_fun(ty_nat, ty_real)))
g = g.add_fix("b", mk_var("b", ty_fun(ty_nat, ty_real)))
parse = -> (source) p.elab_term(g, lex_source(source)[0].toks, ty_bool)
sum = g.with_concl(parse.call("sum_below (m+n) f = sum_below m f"))
if models.counterexample(sum, false) == nil
  raise "expected a separating summand"
["∀ i, m ≤ i → f i = 0", "n = 0", "f m = 0"].each -> (cond)
  if models.counterexample(sum.add_hyp("h", parse.call(cond)), false) != nil
    raise "candidate violated " + cond
limit = g.with_concl(parse.call("tends_to b 0")).add_hyp("ha", parse.call("tends_to f 0"))
if models.counterexample(limit, true) == nil
  raise "expected a separated tail"
["∀ i, m ≤ i → b i = f i", "tends_to b 0", "∀ i, 1 ≤ i → b i = 0"].each -> (cond)
  if models.counterexample(limit.add_hyp("h", parse.call(cond)), true) != nil
    raise "tail candidate violated " + cond
nested = g.with_concl(parse.call("sum_below n (fun j => sum_below j f) = sum_below n f"))
if models.supported?(nested, false)
  raise "nested sum entered the small evaluator"
series = g.with_concl(parse.call("tends_to (partial_sum f) (sum_below m f)"))
if models.counterexample(series.add_hyp("off", parse.call("∀ i, m ≤ i → f i = 0")), true) != nil
  raise "refuted the correct limit of a finitely supported sequence"
<< "Checked sequence counterexamples passed"
