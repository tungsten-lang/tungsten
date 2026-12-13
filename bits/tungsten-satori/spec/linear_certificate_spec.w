use ../lib/satori

-> simplex_for(thms)
  rows = ArithmeticRows.new("rat")
  constraints = []
  thms.each_with_index -> (th, i)
    constraints.push(rows.row(th, i, false))
  lp_certificate(constraints)

k = KKernel.new
rel = ty_funs([ty_rat, ty_rat], ty_bool)
le = k.mk_const("≤", rel)
lt = k.mk_const("<", rel)
first = mk_var("x0", ty_rat)
prev = first
chain = []
i = 1
while i <= 15
  x = mk_var("x" + i.to_s, ty_rat)
  chain.push(k.assume(mk_apps(le, [prev, x])))
  prev = x
  i += 1
if fm_certificate([chain[0]], "rat") != nil
  raise "a feasible inequality produced a contradiction certificate"
# A chain longer than the round limit can contract multiple links per round.
weak = chain + [k.assume(mk_apps(le, [prev, first]))]
if fm_certificate(weak, "rat") != nil || simplex_for(weak) != nil
  raise "a weak cycle with a zero optimum is feasible"
chain.push(k.assume(mk_apps(lt, [prev, first])))
proof = k.farkas(chain, fm_certificate(chain, "rat"))
if !tm_eq(proof.concl, k.false_tm) || proof.hyps.size != chain.size || proof.tags != ["oracle:arith"]
  raise "chain contraction lost a strict inequality or its hypotheses"
proof = k.farkas(chain, simplex_for(chain))
if proof.hyps.size != chain.size
  raise "the simplex fallback lost a strict inequality or its hypotheses"
# A trivial weak first column achieves zero without using the strict row.
# The second objective must still find the contradictory cycle.
padded = [k.assume(mk_apps(le, [first, first]))] + chain
proof = k.farkas(padded, simplex_for(padded))
if proof.hyps.size != chain.size || !hyps_has?(proof.hyps, chain[chain.size - 1].concl)
  raise "simplex stopped at an uninformative zero optimum"

# An equality with a coefficient of the same sign as the inequality
# can still cancel it. Its multiplier is unrestricted.
equal = k.assume(k.eq_tm(first, prev))
strict = k.assume(mk_apps(lt, [first, prev]))
rows = [equal, strict]
proof = k.farkas(rows, fm_certificate(rows, "rat"))
if proof.hyps.size != 2
  raise "one-sided elimination dropped an equality pivot"

# Strictness breaks ties, but a tighter weak bound beats a loose strict
# one. The proof must refer only to the two winning input rows.
plus = k.mk_const("+", ty_funs([ty_rat, ty_rat], ty_rat))
forward = k.assume(mk_apps(le, [first, prev]))
back = k.assume(mk_apps(le, [prev, first]))
bounds = [forward]
i = 20
while i > 0
  loose = mk_apps(plus, [first, mk_lit([i, 1], ty_rat)])
  bounds.push(k.assume(mk_apps(lt, [prev, loose])))
  i -= 1
bounds.push(back)
if fm_certificate(bounds, "rat") != nil
  raise "weaker strict bounds excluded equality"
bounds.push(strict)
proof = k.farkas(bounds, fm_certificate(bounds, "rat"))
if proof.hyps.size != 2 || !hyps_has?(proof.hyps, back.concl) || !hyps_has?(proof.hyps, strict.concl)
  raise "discarded bounds leaked into the certificate"

# Same numerator and monomial, different denominators. The two rows
# share a hash bucket and must still be compared by exact coefficients.
unit = LinCon.new({1: Q_ONE}, Q_ZERO, :ge, {})
half = LinCon.new({1: [1, 2]}, Q_ZERO, :gt, {})
distinct = fm_bounds([unit, half, unit], false)[0]
if distinct.size != 2 || distinct[0] != unit || distinct[1] != half
  raise "bound pruning confused colliding coefficient vectors"

# The columns of 2(I + J), with the first column negated, sum to
# 13 in every coordinate at weights (-1/2, 1/2, ..., 1/2).
dense = []
target = {}
i = 0
while i < 12
  col = {}
  j = 0
  while j < 12
    v = i == j ? 4 : 2
    col[j] = [i == 0 ? -v : v, 1]
    j += 1
  dense.push(LinCon.new(col, Q_ZERO, i == 0 ? :eq : :ge, {}))
  target[i] = [-13, 1]
  i += 1
dense.push(LinCon.new(target, Q_ZERO, :gt, {}))
weights = dense_certificate(dense)
if weights == nil || weights[0] != [-1, 2] || weights[1] != [1, 2] || weights[12] != Q_ONE
  raise "failed to recover rational weights for a dense contradiction"
target[0] = [-130000000001, 10000000000]
if dense_certificate(dense) != nil
  raise "a tiny nonzero residual survived exact replay"
target[0] = [-13, 1]
dense[0] = LinCon.new(dense[0].coef, Q_ZERO, :ge, {})
if dense_certificate(dense) != nil
  raise "an inequality received a negative multiplier"

cache = ArithmeticCache.new
# The strict row moves from index zero to one in a different search.
if cache.search([strict], "rat") != nil
  raise "one strict bound is feasible"
proof = k.farkas(rows, cache.search(rows, "rat"))
if proof.hyps.size != 2
  raise "a cached polynomial retained the previous derivation index"
nat_le = k.mk_const("≤", ty_funs([ty_nat, ty_nat], ty_bool))
valid = mk_apps(nat_le, [mk_nat(7), mk_nat(7)])
invalid = mk_apps(nat_le, [mk_nat(7 + HASH_MOD), mk_nat(7)])
if valid.h != invalid.h || tm_eq(valid, invalid) || cache.search([k.assume(valid)], "nat") != nil
  raise "invalid certificate cache collision fixture"
local = [k.assume(invalid)]
proof = k.farkas(local, cache.search(local, "nat"))
if proof.hyps.size != 1 || proof.tags != ["oracle:arith"]
  raise "a cached failure masked a contradictory comparison"
supplied = [k.new_axiom("supplied", invalid)]
proof = k.farkas(supplied, cache.search(supplied, "nat"))
if proof.hyps.size != 0 || proof.tags != ["axiom:supplied", "oracle:arith"]
  raise "replaying a certificate retained the previous proof's dependencies"
if cache.search([k.assume(valid)], "nat") != nil
  raise "a cached success matched a different conclusion"

# The rational relaxation of 2*x = 1 has a solution. The integer search
# must still run on the identical rows and replay its divisibility step.
mul = k.mk_const("*", ty_funs([ty_nat, ty_nat], ty_nat))
twice = mk_apps(mul, [mk_nat(2), mk_var("x", ty_nat)])
rows = [k.assume(k.eq_tm(twice, mk_nat(1)))]
if cache.search(rows, "nat") != nil
  raise "the rational relaxation unexpectedly refuted 2*x = 1"
proof = k.int_farkas(rows, cache.search(rows, "nat", true))
if !tm_eq(proof.concl, k.false_tm) || proof.hyps.size != 1 || proof.tags != ["oracle:arith"]
  raise "integer search reused the rational failure"

# Only rows 8, 9 and 10 lead to the contradiction. Renumber references
# through both kinds of step while keeping the original hypothesis ids.
steps = []
while steps.size < 6
  steps.push([:comb, [[1, Q_ONE]]])
steps.push([:comb, [[0, Q_ONE]]])
steps.push([:div, 8])
steps.push([:comb, [[9, Q_ONE]]])
compact = int_trim_steps(steps, 2)
proof = k.int_farkas(rows + supplied, compact)
if compact.size != 3 || proof.tags != ["oracle:arith"] || !hyps_has?(proof.hyps, rows[0].concl)
  raise "pruning intermediate rows lost a dependency or retained the unused axiom"

# Eliminating x by rational substitution leaves y = 0 possible, but
# 2*x + 3*y = 1 has no nonnegative integer solution. The nearby sum
# of two does. Reuse the same inequalities in different row positions.
nat_add = k.mk_const("+", ty_funs([ty_nat, ty_nat], ty_nat))
x = mk_var("x", ty_nat)
y = mk_var("y", ty_nat)
balance = mk_apps(nat_add, [twice, mk_apps(mul, [mk_nat(3), y])])
xpos = k.assume(mk_apps(nat_le, [mk_nat(0), x]))
ypos = k.assume(mk_apps(nat_le, [mk_nat(0), y]))
possible = [xpos, ypos, k.assume(k.eq_tm(balance, mk_nat(2)))]
impossible = [k.assume(k.eq_tm(balance, mk_nat(1))), ypos, xpos]
if cache.search(possible, "nat", true) != nil || cache.search(impossible, "nat") != nil
  raise "integer pivot contradicted a feasible assignment"
proof = k.int_farkas(impossible, cache.search(impossible, "nat", true))
if proof.hyps.size != 3 || proof.tags != ["oracle:arith"]
  raise "integer pivot lost an assumption"

# All endpoints are equal. Alternating orientations require negative
# multipliers on equalities. A sum of one requires an integer cut, while
# a sum of two has the solution xᵢ = 1.
add = k.mk_const("+", ty_funs([ty_int, ty_int], ty_int))
start = mk_var("v0", ty_int)
prev = start
links = []
i = 1
while i < 32
  x = mk_var("v" + i.to_s, ty_int)
  edge = i % 2 == 0 ? k.eq_tm(prev, x) : k.eq_tm(x, prev)
  links.push(k.assume(edge))
  prev = x
  i += 1
sum = mk_apps(add, [start, prev])
odd = links + [k.assume(k.eq_tm(sum, mk_lit(1, ty_int)))]
even = links + [k.assume(k.eq_tm(sum, mk_lit(2, ty_int)))]
if cache.search(odd, "int") != nil || cache.search(even, "int", true) != nil
  raise "chain contraction contradicted a feasible assignment"
proof = k.int_farkas(odd, cache.search(odd, "int", true))
if proof.hyps.size != odd.size || proof.tags != ["oracle:arith"]
  raise "the integer chain lost a dependency"
<< "Linear arithmetic certificates passed"
