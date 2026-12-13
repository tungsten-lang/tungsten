# The model and validation layer does not require Julia.
use ../lib/julia

-> rejects(message, f)
  begin
    f.call()
  rescue err
    if !err.to_s.include?(message)
      raise "expected " + message + ", got " + err.to_s
    return true
  raise "missing error for " + message

x, y, t = Expression.variables([:x, :y, :t])
lp = JuMP.new([x, y]).bounds(x, 0, 2).integer(x).binary(y)
lp.ge(x, y).eq(x + y, 2).minimize(x * 2 + y)
data = lp.request
if data["variables"] != [[~0.0, ~2.0, "integer"], [nil, nil, "binary"]] || data["constraints"].size != 2
  raise "lost a variable domain or constraint"
if data["maximize"] || data["objective"][0] != "add"
  raise "objective encoding failed"
if Julia.solve([]) != []
  raise "empty batch should not run a worker"
rejects("duplicate variable", ->() JuMP.new([x, x]))
rejects("unknown variable", ->() JuMP.new([x]).minimize(y))
rejects("affine", ->() lp.maximize(x * y))
rejects("affine", ->() lp.le(x**2, 2))
rejects("lower bound", ->() lp.bounds(x, 2, 1))
rejects("expected a real", ->() lp.bounds(x, "1", nil))
rejects("dimension", ->() SciML.ode([x, y], [x], [0, 1], [0, 1], ~0.1))
rejects("reserved", ->() SciML.ode([t], [0], [0], [0, 1], ~0.1))
rejects("positive step", ->() SciML.ode([x], [0], [0], [1, 0], ~0.1))
rejects("positive step", ->() SciML.ode([x], [0], [0], [0, 1], 0))
rejects("seed", ->() SciML.sde([x], [0], [1], [1], [0, 1], ~0.1, -1))
ode = SciML.ode([x], [t.sin + x**2], [1], [0, 1], ~0.1)
rejects("positive tolerances", ->() ode.tolerances(0, ~0.1))
if ode.request["drift"].size != 1 || ode.request["drift"][0][0] != "add"
  raise "time-dependent drift missing"
failure = lp.solution({"status" => "INFEASIBLE", "primal_status" => "NO_SOLUTION"})
rejects("no feasible point", ->() failure.value(x))
<< "Julia model checks passed"
