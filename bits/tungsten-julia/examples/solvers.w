use ../lib/julia

x, y = Expression.variables([:x, :y])
lp = JuMP.new([x, y])
lp.bounds(x, 0, 2).bounds(y, 0, nil)
lp.le(x + y, 4).maximize(x * 3 + y * 2)

oscillator = SciML.ode([x, y], [y, -x], [1, 0], [0, ~1.0], ~0.25)
noise = SciML.sde([x], [0], [~0.2], [1], [0, 1], ~0.01, 7)
best, curve, path = Julia.solve([lp, oscillator, noise])
<< best.status
<< best.objective
<< best.value(x)
<< curve.t
<< curve.x
<< path.x.last
