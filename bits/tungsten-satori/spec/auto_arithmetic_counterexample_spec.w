use ../lib/satori

session = Session.new(".")
prover = Prover.new(session)
d = mk_var("d", ty_int)
goal = Goal.new([["d", d]], [], session.k.eq_tm(d, d))
parse = -> (source) prover.elab_term(goal, lex_source(source)[0].toks, ty_bool)
goal = goal.with_concl(parse.call("d ≤ 0"))
fact = -> (source) session.k.assume(parse.call(source))

identity = fact.call("∀ x : ℤ, x + d = d + x")
if !prover.auto_arithmetic_counterexample(goal, [identity])
  raise "missed d = 1 with a universally true premise"
if prover.auto_arithmetic_counterexample(goal, [identity, fact.call("d < 0")])
  raise "counterexample ignored a premise"
# True at both universal probes, false at x = 2. Sampling cannot establish it.
if prover.auto_arithmetic_counterexample(goal, [fact.call("∀ x : ℤ, x * (x - 1) = 0")])
  raise "finite probes established a universal premise"

# The function may change value outside the guard, never at the same argument
# in two different facts. Every point in a bounded quantifier must be checked.
f = mk_var("f", ty_fun(ty_nat, ty_nat))
n = mk_var("n", ty_nat)
ctx = Goal.new([["f", f], ["n", n]], [], session.k.eq_tm(n, n))
bounded = -> (source) prover.elab_term(ctx, lex_source(source)[0].toks, ty_bool)
edge = ctx.with_concl(bounded.call("f n ≤ 8")).add_hyp("pos", bounded.call("0 < n"))
inside = bounded.call("∀ i < n, f i ≤ 7")
inclusive = bounded.call("∀ i : ℕ, i ≤ n → f i ≤ 7")
if !prover.auto_numeric_counterexample(edge.add_hyp("inside", inside), [])
  raise "missed a function differing at the excluded endpoint"
if prover.auto_numeric_counterexample(edge.add_hyp("inside", inside), [session.k.assume(inclusive)])
  raise "ignored an inclusive bound supplied by a hint"
fixed = ctx.with_concl(bounded.call("f 0 ≤ 8"))
if !prover.auto_numeric_counterexample(fixed.add_hyp("empty", bounded.call("∀ i < 0, f i ≤ 7")), [])
  raise "nonvacuous empty universal"
if prover.auto_numeric_counterexample(fixed.add_hyp("empty", bounded.call("∃ i < 0, f i ≤ 7")), [])
  raise "witness in an empty range"
if prover.auto_numeric_counterexample(fixed.add_hyp("last", bounded.call("∀ i < 3, i ≤ 1")), [])
  raise "failed to check the last index"
if prover.auto_numeric_counterexample(fixed.add_hyp("infinite", bounded.call("∀ i : ℕ, i ≤ 1")), [])
  raise "sampled an unbounded universal"
if prover.auto_numeric_counterexample(fixed.add_hyp("large", bounded.call("∀ i < 1000000, i = i")), [])
  raise "expanded a range outside the counterexample budget"
signed = goal.add_fix("g", mk_var("g", ty_fun(ty_nat, ty_int)))
balance = -> (source) prover.elab_term(signed, lex_source(source)[0].toks, ty_bool)
sum = signed.add_hyp("sum", balance.call("d + g 0 = 0")).add_hyp("pos", balance.call("0 ≤ d"))
zero_at = sum.with_concl(balance.call("g 0 = 0"))
if !prover.auto_numeric_counterexample(zero_at, []) || prover.auto_numeric_counterexample(zero_at, [session.k.assume(balance.call("0 ≤ g 0"))])
  raise "missed a negative function value or dropped its lower bound"

# The three variables enter the environment in different premises. The
# evaluator must use one assignment for the premises, hint and conclusion.
ctx = goal.add_fix("k", mk_var("k", ty_int)).add_fix("q", mk_var("q", ty_int))
term = -> (source) prover.elab_term(ctx, lex_source(source)[0].toks, ty_bool)
power = ctx.with_concl(term.call("d^8 ≤ k^2"))
if !prover.power_counterexample?(power, [])
  raise "missed the unit vector d = 1, k = 0"
if prover.power_counterexample?(power, [session.k.assume(term.call("d = k"))])
  raise "evaluated a power hint and the goal at different points"
if !prover.power_counterexample?(ctx.with_concl(term.call("4*d^2*k^2*q^2 ≤ d^6+k^6+q^6")), [])
  raise "missed the all-ones assignment"
if !prover.power_counterexample?(ctx.with_concl(term.call("0 < d^4+k^4")), [])
  raise "missed equality at the origin"
if prover.power_counterexample?(ctx.with_concl(term.call("d^9 ≤ k^2")), [])
  raise "sampled beyond the exponent budget"
if prover.power_counterexample?(ctx.with_concl(term.call("(d^3)^3 ≤ k^2")), [])
  raise "sampled a nested power"

quotient = ctx.add_hyp("den", term.call("k = 2")).add_hyp("num", term.call("d = -1"))
quotient = quotient.with_concl(term.call("d/k = q"))
if !prover.auto_numeric_counterexample(quotient, [session.k.assume(term.call("q = 0"))])
  raise "missed the negative floor quotient at -1/2"
if prover.auto_numeric_counterexample(quotient, [session.k.assume(term.call("q = -1"))])
  raise "mixed assignments or ignored the supplied quotient"
if prover.auto_numeric_counterexample(quotient, [identity])
  raise "used an unsupported quantified premise for pruning"

zero = ctx.add_hyp("den", term.call("k = 0")).add_hyp("num", term.call("d ≠ 0"))
if !prover.auto_numeric_counterexample(zero.with_concl(term.call("d*k/k = d")), [])
  raise "missed zero division"
if prover.auto_numeric_counterexample(zero.with_concl(term.call("d%k = d")), [])
  raise "invalid counterexample to reconstruction at zero"
if !prover.auto_numeric_counterexample(goal.add_hyp("large", parse.call("3 ≤ d")), [])
  raise "missed an inclusive lower endpoint outside the fixed samples"
if !prover.auto_numeric_counterexample(goal.with_concl(parse.call("d ≤ 999")), [])
  raise "missed the strict reverse of a large bound"
negative = goal.add_hyp("hi", parse.call("d < -42")).with_concl(parse.call("-42 ≤ d"))
if !prover.auto_numeric_counterexample(negative, [])
  raise "missed a strict negative upper endpoint"
# The first endpoint (3) fits the conclusion. The negated goal suggests 11.
loose = goal.add_hyp("large", parse.call("3 ≤ d")).with_concl(parse.call("d ≤ 10"))
if !prover.auto_numeric_counterexample(loose, []) || prover.auto_numeric_counterexample(loose, [fact.call("d < 11")])
  raise "missed a tighter endpoint or pruned without a concrete assignment"

# The boundary itself satisfies the equality. Look on the strict side
# allowed by the premise, without crossing a second bound or a hint.
above = goal.add_hyp("lo", parse.call("257 ≤ d")).with_concl(parse.call("d = 257"))
if !prover.auto_numeric_counterexample(above, []) || prover.auto_numeric_counterexample(above, [fact.call("d < 258")])
  raise "missed or overstepped a lower endpoint"
below = goal.add_hyp("hi", parse.call("d ≤ -257")).with_concl(parse.call("-257 = d"))
if !prover.auto_numeric_counterexample(below, []) || prover.auto_numeric_counterexample(below, [fact.call("-258 < d")])
  raise "missed or overstepped a negative upper endpoint"
scaled = goal.add_hyp("lo", parse.call("257*d ≥ 258")).with_concl(parse.call("2 = d"))
if !prover.auto_numeric_counterexample(scaled, [])
  raise "missed the next integer after a rounded endpoint"

# Supply the dependencies last. Neither the default points nor an arbitrary
# multiple will meet all the premises. The final hint also rules out a model.
multiple = ctx.add_hyp("eq", term.call("d = (q+1)*k")).add_hyp("index", term.call("q = 4"))
multiple = multiple.with_concl(term.call("d%k ≠ 0"))
width = session.k.assume(term.call("k = 257"))
if !prover.auto_numeric_counterexample(multiple, [width])
  raise "missed a dependent endpoint"
if prover.auto_numeric_counterexample(multiple, [width, session.k.assume(term.call("d < 1000"))])
  raise "ignored a contradictory hint while pruning"

nat = goal.add_fix("n", mk_var("n", ty_nat))
natural = -> (source) prover.elab_term(nat, lex_source(source)[0].toks, ty_bool)
band = nat.add_hyp("lo", natural.call("7*257 < n")).with_concl(natural.call("7 = n/257"))
if !prover.auto_numeric_counterexample(band, []) || prover.auto_numeric_counterexample(band.add_hyp("hi", natural.call("n < 8*257")), [])
  raise "failed to check the next quotient against both bounds"
diff = nat.with_concl(natural.call("n-1+1 = n"))
if !prover.auto_numeric_counterexample(diff, []) || prover.auto_numeric_counterexample(diff.add_hyp("pos", natural.call("0 < n")), [])
  raise "ignored the zero boundary of natural subtraction"

[ty_rat, ty_real].each -> (ty)
  x = mk_var("x", ty)
  y = mk_var("y", ty)
  field = Goal.new([["x", x], ["y", y]], [], session.k.eq_tm(x, y))
  expr = -> (source) prover.elab_term(field, lex_source(source)[0].toks, ty_bool)
  cancel = field.with_concl(expr.call("x/x = 1"))
  if !prover.auto_numeric_counterexample(cancel, []) || prover.auto_numeric_counterexample(cancel, [session.k.assume(expr.call("x ≠ 0"))])
    raise "field cancellation needs a nonzero denominator"

  # No fixed sample or endpoint is in this open interval. The extra
  # variable between its bounds must not change the binding for x.
  narrow = field.add_hyp("lo", expr.call("100 < x")).add_hyp("other", expr.call("y = 2"))
  narrow = narrow.add_hyp("hi", expr.call("x < 100 + 1/17")).with_concl(expr.call("x*x < y"))
  if !prover.auto_numeric_counterexample(narrow, []) || prover.auto_numeric_counterexample(narrow, [session.k.assume(expr.call("x ≤ 100"))])
    raise "failed to check a rational midpoint against all constraints"
  tied = field.add_hyp("value", expr.call("y = 1/17")).add_hyp("same", expr.call("x = y/2"))
  if !prover.auto_numeric_counterexample(tied.with_concl(expr.call("x ≠ 1/34")), [])
    raise "missed a dependent rational assignment"

  split = field.add_hyp("branch", expr.call("x < 0 ∨ 0 < x"))
  if !prover.auto_numeric_counterexample(split.with_concl(expr.call("x = 0 ∨ x^2 < 0")), [])
    raise "missed the shared counterexample to a disjunction"
  if prover.auto_numeric_counterexample(split.with_concl(expr.call("x < 0 ∨ 0 < x^2")), [])
    raise "combined incompatible branches"
  if prover.auto_numeric_counterexample(field.with_concl(expr.call("(x^2)^2 < 0")), [])
    raise "evaluated a nested power during sampling"

mixed = goal.add_fix("r", mk_var("r", ty_rat))
cast = -> (source) prover.elab_term(mixed, lex_source(source)[0].toks, ty_bool)
fraction = mixed.add_hyp("small", cast.call("r < 1/17"))
if !prover.auto_numeric_counterexample(fraction.with_concl(cast.call("(r : ℝ) ≤ 0")), [])
  raise "missed a fraction between zero and a cast bound"
rounded = mixed.add_hyp("floor", cast.call("floor r = d"))
if !prover.auto_numeric_counterexample(rounded.with_concl(cast.call("r = (d : ℚ)")), [])
  raise "lost the fractional part when sampling a floor"
if prover.auto_numeric_counterexample(rounded.with_concl(cast.call("(d : ℝ) ≤ (r : ℝ)")), [])
  raise "inconsistent rounding across casts"

wide = ctx.add_fix("z", mk_var("z", ty_int))
four = -> (source) prover.elab_term(wide, lex_source(source)[0].toks, ty_bool)
product = wide.with_concl(four.call("(d*k)^2 + (q*z)^2 = 0"))
if !prover.auto_numeric_counterexample(product, []) || prover.auto_numeric_counterexample(product.add_hyp("zeros", four.call("d = 0 ∧ z = 0")), [])
  raise "incorrect four-variable model"
# At a=c, moving the mass from the first to the third point preserves
# all three moments. Separating those points rules out this assignment.
input = Goal.new([], [], session.k.false_tm)
["a","b","c","x","y","z","u","v","w"].each -> (name)
  input = input.add_fix(name, mk_var(name, ty_rat))
read = -> (text) prover.elab_term(input, lex_source(text)[0].toks, ty_bool)
weights = input.with_concl(read.call("x=u"))
weights = weights.add_hyp("ab",read.call("a ≠ b"))
weights = weights.add_hyp("mass",read.call("x+y+z=u+v+w"))
weights = weights.add_hyp("first",read.call("a*x+b*y+c*z=a*u+b*v+c*w"))
weights = weights.add_hyp("second",read.call("a^2*x+b^2*y+c^2*z=a^2*u+b^2*v+c^2*w"))
if !prover.auto_numeric_counterexample(weights,[])
  raise "missed a collision with nine variables"
separate = session.k.assume(read.call("a ≠ c"))
if prover.auto_numeric_counterexample(weights,[separate])
  raise "ignored a separating hint"
<< "Arithmetic counterexample checks passed"
