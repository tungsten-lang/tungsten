use ../lib/satori

s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
p = Prover.new(s)
k = s.k
g = Goal.new([], [], k.false_tm)
["i", "j"].each -> (name) g = g.add_fix(name, mk_var(name, ty_nat))
g = g.add_fix("f", mk_var("f", ty_fun(ty_nat, ty_rat)))
g = g.add_fix("g", mk_var("g", ty_funs([ty_nat, ty_nat], ty_rat)))
g = g.add_fix("h", mk_var("h", ty_fun(ty_nat, ty_var("α"))))
parse = -> (source) p.elab_term(g, lex_source(source)[0].toks, ty_bool)
at = -> (source) g.with_concl(parse.call(source))
fact = -> (source) k.assume(parse.call(source))

# All occurrences of a function must share a single interpretation.
test = at.call("f i ≤ 7")
bound = fact.call("f j ≤ 7")
tie = fact.call("i = j")
if !p.auto_numeric_counterexample(test, [bound]) || p.auto_numeric_counterexample(test, [bound, tie])
  raise "inconsistent function assignment across a hint"
if p.auto_numeric_counterexample(at.call("f (i+1) = f (1+i)"), [])
  raise "an interpretation distinguished equal arguments"
binary = at.call("g i i = g i j")
if !p.auto_numeric_counterexample(binary, []) || p.auto_numeric_counterexample(binary, [tie])
  raise "curried arguments lost their dependency"
generic = at.call("h i = h j")
if !p.auto_numeric_counterexample(generic, []) || p.auto_numeric_counterexample(generic, [tie])
  raise "inconsistent polymorphic interpretation"

g = Goal.new([], [], k.false_tm)
["a", "b", "c", "d"].each -> (name) g = g.add_fix(name, mk_var(name, ty_int))
g = g.add_fix("P", mk_var("P", ty_bool))
integer = -> (source) p.elab_term(g, lex_source(source)[0].toks, ty_bool)
given = -> (source) k.assume(integer.call(source))
target = g.with_concl(integer.call("b^2 ≤ d"))
guarded = given.call("P → ∀ x y : ℤ, 0 ≤ x^2*a-2*x*y*b+y^2*c")
upper = given.call("a*c ≤ d")
if !p.auto_arithmetic_counterexample(target, [guarded, upper])
  raise "missed a false guard"
if p.auto_arithmetic_counterexample(target, [guarded, upper, given.call("P")])
  raise "a false guard contradicted a supplied fact"
form = given.call("∀ x y : ℤ, 0 ≤ x^2*a-2*x*y*b+y^2*c")
quotient = g.with_concl(integer.call("-2 ≤ -2*d / b^2"))
if !p.auto_arithmetic_counterexample(quotient, [form, upper], true)
  raise "missed a nonzero denominator under a universal premise"
if p.auto_arithmetic_counterexample(quotient, [form, upper, given.call("d = b^2")], true)
  raise "a quotient witness ignored an equality"
if p.auto_arithmetic_counterexample(quotient, [given.call("∀ x : ℤ, x*(x-1) = 0"), upper], true)
  raise "samples established a false universal"
<< "Function and quantified counterexample checks passed"
