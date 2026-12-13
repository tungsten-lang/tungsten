using SciMLBase, OrdinaryDiffEqTsit5
if any(job -> job["kind"] == "sde", jobs)
    using StochasticDiffEqLowOrder, Random
end

# Reuse SciML's output array on every evaluation. The only process boundary
# is the batch itself, so no callback crosses between runtimes at each step.
struct VectorField
    components::Vector{Function}
end

function (f::VectorField)(du, u, p, t)
    for i in eachindex(du)
        du[i] = f.components[i](u, t)
    end
    return nothing
end

function integrate(job)
    u = Float64.(job["initial"])
    span = Tuple(Float64.(job["span"]))
    saveat = Float64(job["saveat"])
    f = VectorField(expression.(job["drift"]))
    if job["kind"] == "ode"
        prob = ODEProblem{true}(f, u, span)
        sol = solve(prob, Tsit5(); saveat, abstol=job["abstol"], reltol=job["reltol"])
    elseif job["kind"] == "sde"
        g = VectorField(expression.(job["diffusion"]))
        prob = SDEProblem{true}(f, g, u, span)
        # A zero seed passed directly to solve requests a random seed.
        rng = Random.Xoshiro(job["seed"])
        sol = solve(prob, EM(); saveat, dt=job["dt"], adaptive=false, rng)
    else
        error("unknown solver family")
    end
    SciMLBase.successful_retcode(sol) || error("SciML integration failed with $(sol.retcode)")
    return (; status=string(sol.retcode), t=sol.t, x=sol.u)
end
