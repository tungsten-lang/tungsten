# Integration test. Requires the Julia project in ../julia. Without Julia there
# is nothing to test, unless TUNGSTEN_JULIA names one, which then has to start.
use ../lib/julia

-> near(a, b)
  if (a - b).abs > ~1.0e-6
    raise "expected " + b.to_s + ", got " + a.to_s

x, y, t = Expression.variables([:x, :y, :t])
lp = JuMP.new([x, y]).maximize(x * 3 + y * 2)
lp.bounds(x, 0, nil).bounds(y, 0, nil).le(x + y, 4).le(x, 2)
mip = JuMP.new([x, y]).maximize(x * 3 + y * 5)
mip.integer(x).bounds(x, 0, nil).binary(y).le(x * 2 + y * 3, 7)
impossible = JuMP.new([x]).eq(x, 1).ge(x, 2).minimize(x)
osc = SciML.ode([x, y], [y, -x], [1, 0], [0, 1], ~0.25)
forced = SciML.ode([x], [t.sin], [0], [0, 1], ~0.25).tolerances(~1.0e-9, ~1.0e-11)
nonlinear = SciML.ode([x], [x**2], [1], [0, ~0.5], ~0.125)
noise = SciML.sde([x], [0], [~0.25], [1], [0, 1], ~0.01, 0)
begin
  results = Julia.solve([lp, mip, impossible, osc, forced, nonlinear, noise, noise])
rescue err
  raise err if Env.get("TUNGSTEN_JULIA") != nil || !err.to_s.include?("spawn failed for julia (-2)")
  << "SKIP Julia is not installed (bits/tungsten-julia/README.md says how)"
  exit(0)
best = results[0]
if !best.optimal? || best.primal_status != "FEASIBLE_POINT" || best.duals.size != 2
  raise "LP status or duals missing"
near(best.objective, ~10.0)
near(best.value(x), ~2.0)
near(best.value(y), ~2.0)
mixed = results[1]
near(mixed.objective, ~11.0)
near(mixed.value(x), ~2.0)
near(mixed.value(y), ~1.0)
bad = results[2]
if bad.status != "INFEASIBLE" || bad.values != nil || bad.objective != nil
  raise "infeasible model exposed a solution"
curve = results[3]
if curve.t.size != 5 || curve.x.size != 5
  raise "wrong save grid"
curve.t.each_with_index -> (time, i)
  near(time, ~0.25 * i)
  near(curve.x[i][0], Math.cos(time))
  near(curve.x[i][1], ~0.0 - Math.sin(time))
near(results[4].x.last[0], ~1.0 - Math.cos(~1.0))
near(results[5].x.last[0], ~2.0)
a = results[6]
b = results[7]
if a.t.size != 101 || a.x != b.x || a.x.last[0] == ~1.0
  raise "seeded diffusion did not replay"
<< "JuMP and SciML integration checks passed"
