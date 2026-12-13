# JuMP and SciML for Tungsten

Use Tungsten's `Expression` variables to describe a model and solve it with Julia. This optional bit supports linear and mixed-integer optimization through [JuMP and HiGHS](https://jump.dev/JuMP.jl/stable/packages/HiGHS/), adaptive ODE integration through [Tsit5](https://docs.sciml.ai/OrdinaryDiffEq/stable/explicit/Tsit5/), and diagonal-noise SDEs through [Euler–Maruyama](https://docs.sciml.ai/DiffEqDocs/latest/solvers/sde_solve/).

## Setup

From the Tungsten checkout, install the pinned Julia project once. The manifest was generated with Julia 1.10.14.

```sh
julia --startup-file=no --project=bits/tungsten-julia/julia -e 'using Pkg; Pkg.instantiate()'
bin/tungsten bits/tungsten-julia/examples/solvers.w
```

A solve uses `TUNGSTEN_JULIA` if set, then a checkout-local Julia at `build/tungsten-julia/runtime/bin/julia` with depot `build/tungsten-julia/depot`, then `julia` on PATH. Set `TUNGSTEN_JULIA` to an executable path without flags. The library never downloads Julia or installs packages. When deploying a compiled binary separately, ship the whole `julia/` directory, instantiate it, and set `TUNGSTEN_JULIA_PROJECT` to its absolute path.

The compiler and tree-walking interpreter support solver calls. The Ruby backend can construct and validate models, but its current JSON encoder and process interface cannot run the worker.

## Optimization

```w
use tungsten-julia/julia

x, y = Expression.variables([:x, :y])
model = JuMP.new([x, y])
model.bounds(x, 0, nil).integer(x).binary(y)
model.le(x * 2 + y * 3, 7)
model.maximize(x * 3 + y * 5)
answer = model.solve()
if answer.optimal?
  << answer.value(x)     # 2
  << answer.value(y)     # 1
  << answer.objective    # 11
else
  << answer.status
```

- Variables are free and continuous initially. `bounds(v, lower, upper)` accepts `nil` on either side. Set the domain with `integer(v)` or `binary(v)`.
- `le`, `ge` and `eq` take affine expressions on both sides. Use `maximize` or `minimize` for the objective. Omit it for feasibility. Place a variable on the left of scalar products, as in `x * 3`.
- `status` and `primal_status` are JuMP status strings. Check `optimal?` before treating the objective as optimal. A feasible point supplies `values` in declaration order. Without one, `values` and `objective` are nil and `value(v)` raises. When a dual feasible point exists, `duals` follows constraint insertion order and uses [JuMP's sign convention](https://jump.dev/JuMP.jl/stable/manual/solutions/).
- Both solvers receive Float64 data. Use Tungsten's `ExactLP` for rational certificates.

## Differential equations

```w
use tungsten-julia/julia

x, v, t = Expression.variables([:x, :v, :t])
oscillator = SciML.ode([x, v], [v, -x], [1, 0], [0, 1], ~0.25)
oscillator.tolerances(~1.0e-9, ~1.0e-11)
forced = SciML.ode([x], [t.sin], [0], [0, 1], ~0.25)
noise = SciML.sde([x], [x * ~0.1], [x * ~0.3], [1], [0, 1], ~0.01, 42)
motion, integral, sample = Julia.solve([oscillator, forced, noise])
<< motion.t
<< motion.x.last    # approximately [0.540302, -0.841471]
<< integral.x.last  # approximately [0.459698]
<< sample.x.last
```

`SciML.ode(variables, drift, initial, span, saveat)` uses adaptive Tsit5. The last argument sets output spacing. Default relative and absolute tolerances are 1e-8 and 1e-10. `SciML.sde(variables, drift, diffusion, initial, span, step, seed)` uses fixed steps with one independent noise channel per state coordinate. Use a seed from 0 through 2147483647 for repeatability within the same environment.

Each component is a number or expression over the declared variables and optional time symbol `t`. Supported operations include arithmetic, powers, exp, log, sqrt, abs, sin, cos, tan, sinh, cosh and tanh. The Julia worker evaluates the vector field locally. Arbitrary Tungsten callbacks cannot cross the process boundary. A solution has a `status`, a vector of times `t` and state vectors `x` such that `x[i]` is the state at `t[i]`.

## Execution and testing

`model.solve()` starts one worker. `Julia.solve([model, oscillator, ...])` shares Julia startup across an ordered batch, including mixed solver families. Each model gets separate solver state. One private temporary JSON file carries data in both directions and is removed on return or error. Variable names become indices. The worker accepts a fixed set of operations and never evaluates input strings as Julia code.

Infeasibility is a normal optimization result. An invalid model, a failed integration, or a worker error raises. A batch with an exception returns no partial results. First use can take several minutes to precompile Julia packages.

```sh
# Model tests run without Julia
bin/tungsten bits/tungsten-julia/spec/models_spec.w
bin/tungsten run --interpret bits/tungsten-julia/spec/models_spec.w
bin/tungsten --ruby bits/tungsten-julia/spec/models_spec.w

# End-to-end checks use the real packages
bin/tungsten bits/tungsten-julia/spec/solvers_spec.w
bin/tungsten run --interpret bits/tungsten-julia/spec/solvers_spec.w
```
