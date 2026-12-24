use ../lib/satori
use proof_source

# Exercise the indexed limit matcher without replaying Poisson summation.
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
pre = "bits/tungsten-satori/prelude/"
s.run_import("core")
s.run_source(proof_declarations(pre + "list.sat", ["sum_below"]))
s.run_import("real")
s.run_source(proof_declarations(pre + "arith.sat", ["pow_two.real"]))
s.run_source(proof_declarations(pre + "power.sat", ["pow_add.real", "pow_mul.real"]))
s.run_source(proof_declarations(pre + "realx.sat", ["sq_sqrt"]))
s.run_source(proof_declarations(pre + "limits.sat", ["tends_to.const"]))
s.run_source("-> factor (d : ℕ) (t : ℝ) : ℕ → ℝ := fun i => (sqrt t)^d\n" +
  "+ even_dim (n : ℕ) (t : ℝ) (h : 0 ≤ t) : tends_to (factor (2*n) t) (t^n)\n" +
  "  have e : (sqrt t)^(2*n) = t^n := by rw \[pow_mul.real, sq_sqrt t h]\n  rw \[← e]\n  exact tends_to.const ((sqrt t)^(2*n))\n")
if s.failures != 0 || s.theorems["even_dim"] == nil
  raise "indexed limit setup failed"
p = Prover.new(s)
g = Goal.new([], [], s.k.false_tm).add_fix("t", mk_var("t", ty_real))
parse = -> (txt) p.elab_term(g, lex_source(txt)[0].toks, ty_bool)
h = parse.call("0 ≤ t")
guarded = g.add_hyp("ht", h)
search = AnalyticSearch.new(p)
target = parse.call("tends_to (factor 24 t) (t^12)")
th = search.indexed_limit(guarded.with_concl(target), [])
if th == nil || !tm_eq(th.concl, target) || th.hyps.size != 1 || !tm_eq(th.hyps[0], h) || auto_registration_error(th.tags) != nil
  raise "indexed limit lost its guard or changed its target"
if search.indexed_limit(g.with_concl(target), []) != nil
  raise "indexed limit used an absent premise"
["tends_to (factor 23 t) (t^12)", "tends_to (factor 24 t) (t^4)"].each -> (bad)
  if search.indexed_limit(guarded.with_concl(parse.call(bad)), []) != nil
    raise "incorrect exponent accepted"
<< "Indexed limit specialization passed"
