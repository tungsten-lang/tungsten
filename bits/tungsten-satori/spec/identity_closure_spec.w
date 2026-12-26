use ../lib/satori
use proof_source

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
s.run_import("core")
s.run_source(proof_declarations("bits/tungsten-satori/prelude/list.sat",["sum_below","sum_list"]))
dir = "bits/tungsten-satori/benchmarks/discovery/"
blocks = proof_source_blocks(dir+"cyclic_identities.sat")
if blocks.size != 11
  raise "missing cyclic identities"
blocks.each -> (block)
  s.run_source(block[1].join("\n")+"\n  auto")
  th = s.theorems[block[0]]
  if th == nil || !th.hyps.empty?() || auto_registration_error(th.tags) != nil
    raise "missing cyclic proof "+block[0]
if s.failures != 0
  raise "cyclic proof failed"

-> identity_refutation(s,src)
  c = parse_program(src)[0]
  s.elab.reset_counter
  s.elab.begin_decl_shapes
  r = s.elab.elab_prop(c.ty,c.binders,true)
  p = Prover.new(s)
  cur = GoalRef.new(Goal.new([],[],r[0]),nil,0)
  p.goals = [cur]
  r[1].each -> (nm) cur = p.intro1(cur,nm)
  solver = IdentityClosure.new(p,type_of(cur.goal.concl.b))
  th = solver.prove(cur.goal,[],true)
  if th != nil
    raise "unexpected cyclic proof "+c.name
  solver.refuted

controls = proof_source_blocks(dir+"cyclic_failures.sat")
if controls.size != 8
  raise "missing identity controls"
controls.each -> (block)
  if !identity_refutation(s,block[1].join("\n"))
    raise "wrong cyclic model "+block[0]

traces = proof_source_blocks(dir+"contraction_failures.sat")
if traces.size != 7
  raise "missing contraction controls"
traces.each -> (block)
  if !identity_refutation(s,block[1].join("\n"))
    raise "wrong contraction model "+block[0]

# A sampled row cannot justify dropping a guard or guessing the missing
# argument of a shorter occurrence in the same universal equation.
base = "+ open_model (f : α → α → ℚ) (g : α → ℚ) (p : α → Prop) (x y : α) (sym : ∀ a b, f a b = f b a)"
["∀ a, p a → f a a = 0","∀ a b, f a b = g a"].each -> (premise)
  if identity_refutation(s,base+" (h : "+premise+") : f x y = 0")
    raise "unverified universal premise"
bound = "+ bound (f : α → α → ℚ) (e : ℕ → α) (x : α) (n : ℕ) (sym : ∀ a b, f a b = f b a)"
["n = 0","∀ i, f (e i) x = 0"].each -> (premise)
  if identity_refutation(s,bound+" (h : "+premise+") : (∑ i < n, f x (e i)) = 0")
    raise "sampled a parameter constrained by a premise"
<< "cyclic identities ok"
