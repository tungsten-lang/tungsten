use ../lib/satori
use proof_source

-> lift_check(form,mode,scope,limit,claims)
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  # The arbitrary-copy claim uses the ordinary finite-sum definition.
  s.run_import("core")
  if mode == :obstruction && scope == :equivariant
    s.run_source(proof_declarations("bits/tungsten-satori/prelude/list.sat",["sum_below"]))
  script = InvariantDiscovery.new(s,false,mode,nil,limit,nil,scope).complete(form)
  claims.each -> (name)
    if s.failures != 0 || s.theorems[name] == nil
      raise "missing lift proof "+name
  script

# The compact circle action has no ordered vector product. Releasing
# stability of the complement removes that obstruction on one copy.
circle = "-> circle (x y : ℚ) : ℚ := x^2+y^2"
lift_check(circle,:obstruction,:equivariant,4,["circleObstruction.span","circleStab.noOrderedVector","circleStab.noCopies","circleStab.fromJacobi"])
free = lift_check(circle,:minimum,:free_complement,1,["circleGrade.active","circleGrade.module4","circleGrade.jacobi4"])
if !free.include?("minimum copies 1") || free.include?("circleGrade.stable")
  raise "incorrect free complement"

# Infinitesimal weights (-2,0,1) admit an alternating vector product,
# but the only adjoint channel uses the middle coordinate twice.
form = "-> middle (x y z : ℚ) : ℚ := x*y*z^2+y^4"
p = lift_check(form,:minimum,:equivariant,2,["middleStab.noAdjoint","middleStab.fromJacobi","middleGrade.active","middleGrade.stable11","middleGrade.subalgebra11"])
if !p.include?("minimum copies 2") || !p.include?("noAdjoint rank 3")
  raise "missing one-copy lower bound"

# With no infinitesimal symmetry there is no possible head output.
lift_check("-> rigid (x y : ℝ) : ℝ := x^4+y^4",:obstruction,:free_complement,4,["rigidObstruction.rigid"])
<< "auxiliary lift ok"
