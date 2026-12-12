use ../lib/satori

session = Session.new(".")
k = session.k
prover = Prover.new(session)
a = mk_var("a", ty_nat)
b = mk_var("b", ty_nat)
c = mk_var("c", ty_nat)
facts = [k.assume(k.eq_tm(a, b)), k.assume(k.eq_tm(b, c))]
graph = prover.auto_equality_graph(facts)
forward = prover.auto_equal(a, c, facts, 16, graph)
backward = prover.auto_equal(c, a, facts, 16, graph)
if forward == nil || backward == nil || forward.hyps.size != 2 || backward.hyps.size != 2 || forward.tags != [] || !tm_eq(forward.concl, k.eq_tm(a, c)) || !tm_eq(backward.concl, k.eq_tm(c, a))
  raise "indexed equality paths lost their endpoints or assumptions"
f = mk_var("f", ty_fun(ty_nat, ty_nat))
congruent = prover.auto_equal(mk_app(f, a), mk_app(f, c), facts, 16, graph)
if congruent == nil || congruent.hyps.size != 2 || !tm_eq(congruent.concl, k.eq_tm(mk_app(f, a), mk_app(f, c)))
  raise "indexed equality failed application congruence"
direct = k.assume(k.eq_tm(a, c))
shortcut = prover.auto_equal(mk_app(f, a), mk_app(f, c), facts + [direct], 16)
if shortcut == nil || shortcut.hyps.size != 1 || !tm_eq(shortcut.hyps[0], direct.concl)
  raise "a redundant class merge hid a shorter proof"
# Aa and BB collide under the term-name hash; their edges must stay distinct.
x = mk_var("Aa", ty_nat)
y = mk_var("BB", ty_nat)
if x.h != y.h || tm_eq(x, y)
  raise "equality graph collision fixture is invalid"
collisions = [k.assume(k.eq_tm(x, a)), k.assume(k.eq_tm(y, b))]
collision_graph = prover.auto_equality_graph(collisions)
if prover.auto_equal(x, b, collisions, 16, collision_graph) != nil || prover.auto_equal(x, a, collisions, 16, collision_graph) == nil
  raise "indexed equality confused colliding terms"
if prover.auto_equal(a, c, [], 16) != nil || prover.auto_equal(a, c, facts, 0, graph) != nil
  raise "indexed equality leaked facts or ignored its depth limit"
# Two successive merges must reindex the applications that depend on them.
g = mk_var("g", f.ty)
h = mk_var("h", f.ty)
d = mk_var("d", ty_nat)
mixed = [facts[0], k.assume(k.eq_tm(mk_app(f, a), c)), k.assume(k.eq_tm(mk_app(g, c), d)), k.assume(k.eq_tm(x, d))]
closure = prover.auto_equality_graph(mixed)
left = mk_app(h, mk_app(g, mk_app(f, b)))
right = mk_app(h, d)
if prover.auto_equal(left, mk_app(h, a), mixed, 16, closure) != nil
  raise "congruence merged unrelated classes"
proof = prover.auto_equal(left, right, mixed, 16, closure)
if proof == nil || !tm_eq(proof.concl, k.eq_tm(left, right)) || proof.hyps.size != 3 || proof.tags != []
  raise "nested congruence lost an edge or included an irrelevant hypothesis"
if prover.auto_equal(left, right, [mixed[1], mixed[2]], 16) != nil
  raise "congruence escaped into a branch without the argument equality"
# A partial application can change the head of a proposition.
pred_ty = ty_fun(ty_nat, ty_bool)
p = mk_var("P", ty_fun(ty_nat, pred_ty))
q = mk_var("Q", pred_ty)
pa = mk_app(p, a)
known = k.assume(mk_app(pa, b))
equal = k.assume(k.eq_tm(pa, q))
guard = mk_app(q, b)
result = mk_var("result", ty_bool)
[k.bin("⇒", guard, result), k.neg_tm(guard)].each -> (rule)
  context = [known, equal, k.assume(rule)]
  expected = dest_unop(rule, "¬") == nil ? result : k.false_tm
  if !prover.auto_equal_mp(context) || !tm_eq(context[3].concl, expected) || context[3].hyps.size != 3 || context[3].tags != []
    raise "equality matching skipped a rule with a rewritable function head"
context = [k.assume(mk_app(mk_app(p, b), b)), facts[0], equal, k.assume(k.bin("⇒", guard, result))]
if !prover.auto_equal_mp(context) || !tm_eq(context[4].concl, result) || context[4].hyps.size != 4
  raise "congruence failed to rewrite the head of a guard after an argument merge"
<< "Indexed equality graph checks passed"
