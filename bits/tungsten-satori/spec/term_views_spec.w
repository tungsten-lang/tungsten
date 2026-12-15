use ../lib/term
use ../lib/printer
use ../lib/checkers
use ../lib/eval
use ../lib/kernel

# Only a constant with exactly two arguments has a binary opcode. A
# user-defined constant has opcode zero, distinct from a failed match.
k = KKernel.new
p = mk_var("p", ty_bool)
q = mk_var("q", ty_bool)
pq = k.bin("⇒", p, q)
custom = k.bin("custom", p, q)
f = mk_var("f", type_of(pq.a.a))
call = mk_app(mk_app(f, p), q)
if spine_head(call) != f || spine_head(p) != p || spine_head(pq) != pq.a.a
  raise "application head changed"
if binop_opcode(custom) != OP_NONE || dest_binop_op(custom, OP_NONE) != [p, q]
  raise "user-defined binary operator was lost"
if binop_opcode(pq) != OP_IMP || dest_binop_op(pq, OP_IMP) != [p, q] || k.dest_eq(pq) != nil
  raise "incorrect binary operator or operand order"
[p, pq.a.a, pq.a, call, mk_app_raw(pq, p)].each -> (term)
  if binop_opcode(term) != nil || dest_binop_op(term, OP_NONE) != nil || dest_binop_op(term, OP_IMP) != nil
    raise "wrong arity or nonconstant head matched"

hp = k.assume(p)
hq = k.assume(q)
imp = k.assume(pq)
result = k.mp(imp, hp)
if result.concl != q || result.hyps != [pq, p]
  raise "modus ponens lost its antecedent or conclusion"
pair = k.conj(hp, hq)
if k.conj1(pair).concl != p || k.conj2(pair).concl != q
  raise "conjunction projection reversed"
eq = k.assume(k.eq_tm(p, q))
if k.eq_mp(eq, hp).concl != q || !tm_eq(k.sym(eq).concl, k.eq_tm(q, p))
  raise "propositional equality reversed"

rejected = false
begin
  k.mp(imp, hq)
rescue e
  rejected = e.to_s == "mp: antecedent mismatch: p vs q"
if !rejected
  raise "modus ponens accepted the wrong antecedent"
rejected = false
begin
  k.trans(eq, eq)
rescue e
  rejected = e.to_s == "trans: middle terms differ: q vs p"
if !rejected
  raise "transitivity accepted unequal middle terms"
rejected = false
begin
  k.sym(k.assume(call))
rescue e
  rejected = e.to_s == "sym: not an equation"
if !rejected
  raise "symmetry accepted a variable-headed application"
# Different literals can have identical structural hashes. Exercise
# collisions in both operands of the specialization cache.
small = mk_nat(7)
large = mk_nat(7 + HASH_MOD)
index = mk_bnd(0, ty_nat)
body = k.eq_tm(index, small)
other = k.eq_tm(index, large)
if small.h != large.h || body.h != other.h
  raise "expected a structural collision"
if !tm_eq(tm_instantiate(body, small, 0), k.eq_tm(small, small)) || !tm_eq(tm_instantiate(body, large, 0), k.eq_tm(large, small)) || !tm_eq(tm_instantiate(other, large, 0), k.eq_tm(large, large))
  raise "specialization reused a colliding term"
outer = mk_bnd(1, ty_nat)
open_body = k.eq_tm(index, outer)
if !tm_eq(tm_instantiate(open_body, small, 0), k.eq_tm(small, outer)) || !tm_eq(tm_instantiate(open_body, small, 1), k.eq_tm(index, small))
  raise "substitution at the wrong binder depth"

# Presence bits and loose binder depth share a word. Both must survive
# application and abstraction, including indices beyond the small cache.
sub = k.mk_const("-", ty_funs([ty_nat, ty_nat], ty_nat))
abs_int = k.mk_const("abs", ty_fun(ty_int, ty_int))
sub_int = k.mk_const("-", ty_funs([ty_int, ty_int], ty_int))
if (abs_int.search_ops & TERM_OMEGA_SPLIT) == 0 || (sub_int.search_ops & TERM_OMEGA_SPLIT) != 0
  raise "integer subtraction and absolute value have different split behavior"
[0, 1, 40].each -> (i)
  diff = mk_apps(sub, [mk_bnd(i, ty_nat), small])
  lam = mk_lam_raw("n", ty_nat, diff)
  if diff.mx != i + 1 || lam.mx != i || diff.search_ops != TERM_NAT_SUB || (lam.search_ops & TERM_OMEGA_SPLIT) != TERM_NAT_SUB
    raise "piecewise marker interfered with binder depth"
if tm_instantiate(mk_apps(sub, [index, small]), large, 0).mx != 0
  raise "substitution left a spurious loose index"

# Equal conclusions can arise from different proof dependencies.
x = mk_var("x", ty_nat)
all_x = k.quant("∀", x, k.eq_tm(x, small))
given = k.spec(small, k.assume(all_x))
axiom = k.spec(small, k.new_axiom("given", all_x))
if !tm_eq(given.concl, axiom.concl) || given.hyps != [all_x] || given.tags != [] || axiom.hyps != [] || axiom.tags != ["axiom:given"]
  raise "specialization conflated hypotheses or trust tags"
<< "Term view checks passed"
