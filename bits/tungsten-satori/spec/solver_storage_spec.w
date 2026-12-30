use ../lib/term
use ../lib/printer
use ../lib/checkers
use ../lib/eval
use ../lib/kernel
use ../lib/solvers/congruence

# Repeated searches can change direction, connected component and shortest
# explanation. Previously visited nodes must not supply a proof or its tags.
k = KKernel.new
cc = CongruenceClosure.new(k)
a = mk_var("a", ty_rat)
b = mk_var("b", ty_rat)
c = mk_var("c", ty_rat)
d = mk_var("d", ty_rat)
f = mk_var("f", ty_fun(ty_rat, ty_rat))
g = mk_var("g", ty_fun(ty_rat, ty_rat))
ab = k.assume(k.eq_tm(a, b))
bc = k.assume(k.eq_tm(b, c))
cc.add(a, b, ab)
cc.add(b, c, bc)
ac = cc.prove(a, c, 8)
if ac == nil || ac.hyps.size != 2 || !tm_eq(ac.concl, k.eq_tm(a, c))
  raise "missing transitive explanation"
if cc.prove(d, c, 8) != nil || cc.prove(mk_app(f, a), mk_app(g, c), 8) != nil
  raise "unexpected congruence before function equality"
fg = k.assume(k.eq_tm(f, g))
cc.add(f, g, fg)
nested = cc.prove(mk_app(g, c), mk_app(f, a), 8)
if nested == nil || nested.hyps.size != 3 || !hyps_has?(nested.hyps, fg.concl)
  raise "lost an application after merging representatives"
cc.add(a, c, k.assume(k.eq_tm(a, c)))
ca = cc.prove(c, a, 8)
if ca.hyps.size != 1 || !tm_eq(ca.concl, k.eq_tm(c, a)) || !hyps_has?(ca.hyps, ac.concl)
  raise "a previous path leaked into a shortcut"
collision = KTm.new(:var, d.bits, a.h, d.ty, nil, d.b, d.name, nil)
if cc.prove(collision, a, 8) != nil || cc.prove(b, a, 8).hyps.size != 1
  raise "congruence confused colliding terms"
full = CongruenceClosure.new(k)
i = 0
while i < CONGRUENCE_NODE_LIMIT
  if full.node(mk_var("v" + i.to_s, ty_rat)) != i
    raise "congruence lost a node id"
  i += 1
if full.node(a) != nil || full.node(mk_var("v0", ty_rat)) != 0
  raise "node limit confused an existing node with the end of a bucket"

# Different factorizations produce the same monomial. Reusing a temporary
# for a subsequent product must leave every interned vector unchanged.
ctx = RingCtx.new("rat")
x = ctx.atom_mono(a)
y = ctx.atom_mono(b)
xy = ctx.mono_mul(x, y)
xx = ctx.mono_mul(x, x)
xxy = ctx.mono_mul(x, xy)
if ctx.mono_mul(xx, y) != xxy
  raise "equivalent products did not intern together"
yy = ctx.mono_mul(y, y)
if ctx.monos[xxy].size != 4 || ctx.monos[xxy][1] != 2 || ctx.monos[xxy][3] != 1 || ctx.monos[yy][1] != 2
  raise "a recycled product corrupted an earlier monomial"
wide = ctx.intern_mono([1, 2147483647])
twice = ctx.mono_mul(wide, wide)
four = ctx.mono_mul(twice, twice)
if ctx.monos[twice][1] != 4294967294 || ctx.monos[four][1] != 8589934588
  raise "exponent truncated at a 32-bit boundary"
if ctx.intern_mono([1, 1 + HASH_MOD]) == x || ctx.intern_mono([1, 1]) != x
  raise "monomial hash collision"

# Overlapping low bits with a small integer must not select a shared pair.
huge = zadd(zmul(1099511627776, 1099511627776), 1)
large_power = ctx.intern_mono([1, huge])
if ctx.mono_mul(large_power, xy) != ctx.intern_mono([1, zadd(huge, 1), 2, 1])
  raise "a product and an explicit monomial hashed differently"
if q_add(q_make(huge, 1), Q_NEG_ONE)[0] != zsub(huge, 1) || q_make(1, huge)[1] != huge
  raise "large rational component truncated"
if q_neg(q_div(q_make(16, 7), Q_NEG_ONE)) != [16, 7] || q_sub(Q_ZERO, Q_NEG_ONE) != Q_ONE
  raise "small rational sign or boundary error"

# Clause 3 is deleted twice. Clause 4 reuses its storage, then clause 5
# needs the opposite literal. Aliased live clauses would hide the conflict.
clauses = [[1], [-1]]
proof = "3 2 0 1 2 0\n3 d 3 3 0\n4 3 0 1 2 0\n5 -3 0 1 2 0\n6 0 4 5 0\n"
if !lrat_check(clauses, proof) || lrat_check(clauses, "3 2 0 1 2 0\n3 d 3 0\n4 0 3 2 0\n")
  raise "deleted LRAT clause was lost or revived"
if lrat_check(clauses, "3 0 4294967297 2 0\n") || lrat_check(clauses, "3 4294967297 0 1 0\n4 0 1 2 0\n")
  raise "out-of-range literal or hint wrapped"
# 2^64 + k must not be read as k: clause 2^64 + 1 as clause 1, literal
# 2^64 + 1 as literal 1, a deletion of 2^64 + 1 as a deletion of clause 1.
if lrat_check(clauses, "3 18446744073709551617 0 1 0\n4 0 1 2 0\n")
  raise "a literal past 64 bits wrapped into range"
if lrat_check(clauses, "18446744073709551619 0 1 2 0\n")
  raise "a clause id past 64 bits wrapped into range"
if lrat_check(clauses, "3 0 18446744073709551617 2 0\n")
  raise "a hint past 64 bits wrapped into range"
if !lrat_check(clauses, "3 d 18446744073709551617 0\n3 0 1 2 0\n")
  raise "a deletion past 64 bits removed an input clause"
if lrat_check(clauses, "2 d 1 0\n3 -2 0 1 0\n") || clauses != [[1], [-1]]
  raise "input clauses were recycled"
<< "Solver storage checks passed"
