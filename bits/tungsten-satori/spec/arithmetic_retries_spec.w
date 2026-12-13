use ../lib/satori
use proof_source

s = Session.new(".")
s.no_cache = true
s.quiet = true
s.run_import("core")
k = s.k

# Deliberately collide two distinct conclusions, even after combining rows.
le = k.mk_const("≤", ty_funs([ty_nat, ty_nat], ty_bool))
a = mk_apps(le, [mk_nat(1), mk_nat(1)])
b = mk_apps(le, [mk_nat(1 + HASH_MOD), mk_nat(1)])
ha = k.assume(a)
hb = k.assume(b)
cache = ArithmeticCache.new
key = cache.row_key([ha, hb], 4)
if a.h != b.h || tm_eq(a, b) || cache.row_key([hb, ha], 4) != key
  raise "expected colliding comparisons"
cache.record_miss(key, a, [ha, hb], 4)
if !cache.missed?(key, a, [ha, hb], 4)
  raise "lost a matching arithmetic miss"
if cache.missed?(key, a, [hb, ha], 4) || cache.missed?(key, b, [ha, hb], 4)
  raise "arithmetic miss hid a different goal or row order"
if cache.missed?(key, a, [ha], 4) || cache.missed?(key, a, [ha, hb], 5)
  raise "arithmetic miss crossed a premise or mode change"

# Before order loads, the sign split must prove the square lemma itself.
s.run_source(proof_declarations("bits/tungsten-satori/prelude/order.sat", ["sq_nonneg.rat"]))
prover = Prover.new(s)
zero = mk_lit(Q_ZERO, ty_rat)
if prover.nl_square_rule(ty_rat, zero) == nil
  raise "missing checked square rule"
s.run_source("+ retry (x : ℚ) : 0 ≤ x*x\n  try linarith\n  try linarith\n  nlinarith\n")
s.run_source("+ split (a b : ℕ) (h : b ≤ a) : a-b+b = a\n  try linarith\n  omega\n")
s.run_source("axiom supplied (x : ℚ) : 0 ≤ x\n+ stronger (x : ℚ) : 0 ≤ x\n  try linarith\n  linarith \[supplied x]\n")
["retry", "split", "stronger"].each -> (name)
  th = s.theorems[name]
  tags = name == "stronger" ? ["axiom:supplied", "oracle:arith"] : ["oracle:arith"]
  if th == nil || th.hyps.size != 0 || th.tags != tags || s.certificates != nil
    raise "incorrect arithmetic retry or dependencies for " + name

# The quadratic factor sits between two eligible factors. Reusing the
# wrong pair would change the operands, strictness or assumptions.
lt = k.mk_const("<", ty_funs([ty_rat, ty_rat], ty_bool))
le_rat = k.mk_const("≤", ty_funs([ty_rat, ty_rat], ty_bool))
mul = k.mk_const("*", ty_funs([ty_rat, ty_rat], ty_rat))
x = mk_var("x", ty_rat)
y = mk_var("y", ty_rat)
z = mk_var("z", ty_rat)
hx = k.assume(mk_apps(lt, [zero, x]))
hy = k.assume(mk_apps(lt, [zero, y]))
hz = k.assume(mk_apps(le_rat, [zero, z]))
extra = k.assume(mk_apps(le_rat, [zero, mk_apps(mul, [x, x])]))
products = prover.nl_products([hx, extra, hy, hz], ty_rat, true)
xy = mk_apps(mul, [x, y])
if products.size != 20 || !tm_eq(products[13].concl, mk_apps(lt, [zero, mk_apps(mul, [xy, y])]))
  raise "lost a strict cubic after skipping a quadratic factor"
if !tm_eq(products[14].concl, mk_apps(le_rat, [zero, mk_apps(mul, [xy, z])])) || products[14].hyps.size != 3
  raise "strict pair and weak third factor produced the wrong bound"
[hx, hy, hz].each -> (fact)
  if !hyps_has?(products[14].hyps, fact.concl)
    raise "cubic product lost a sign dependency"

# Reject an unrelated checked theorem under the expected name, and an
# axiom with the right statement. The checked sign split remains available.
s.run_source("+ different (x : ℚ) : x ≤ x := by linarith\n")
s.add_theorem("sq_nonneg.rat", s.theorems["different"])
if prover.nl_square_rule(ty_rat, zero) != nil
  raise "accepted the wrong square lemma shape"
s.run_source("axiom sq_nonneg.rat (x : ℚ) : 0 ≤ x^2\n")
if prover.nl_square_rule(ty_rat, zero) != nil
  raise "selected a square axiom"
s.run_source("+ fallback (x : ℚ) : 0 ≤ x*x := by nlinarith\n")
if s.failures != 0 || s.theorems["fallback"].tags != ["oracle:arith"]
  raise "the square fallback changed proof dependencies"
<< "Arithmetic retry checks passed"
