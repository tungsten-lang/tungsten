use ../lib/satori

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
# Closing the cycle needs more variables than Fourier–Motzkin's round limit.
weak = chain + [k.assume(mk_apps(le, [prev, first]))]
if fm_certificate(weak, "rat") != nil
  raise "a weak cycle with a zero optimum is feasible"
chain.push(k.assume(mk_apps(lt, [prev, first])))
proof = k.farkas(chain, fm_certificate(chain, "rat"))
if !tm_eq(proof.concl, k.false_tm) || proof.hyps.size != chain.size || proof.tags != ["oracle:arith"]
  raise "the simplex fallback lost a strict inequality or its hypotheses"
# A trivial weak first column achieves zero without using the strict row.
# The second objective must still find the contradictory cycle.
padded = [k.assume(mk_apps(le, [first, first]))] + chain
proof = k.farkas(padded, fm_certificate(padded, "rat"))
if proof.hyps.size != chain.size || !hyps_has?(proof.hyps, chain[15].concl)
  raise "simplex stopped at an uninformative zero optimum"

# An equality with a coefficient of the same sign as the inequality
# can still cancel it. Its multiplier is unrestricted.
equal = k.assume(k.eq_tm(first, prev))
strict = k.assume(mk_apps(lt, [first, prev]))
rows = [equal, strict]
proof = k.farkas(rows, fm_certificate(rows, "rat"))
if proof.hyps.size != 2
  raise "one-sided elimination dropped an equality pivot"

cache = ArithmeticCache.new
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
<< "Linear arithmetic certificates passed"
