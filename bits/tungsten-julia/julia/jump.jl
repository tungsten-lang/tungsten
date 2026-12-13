using JuMP, HiGHS

function affine(node, vars)
    value = expression(node)(vars, 0.0)
    value isa Union{Real,VariableRef,AffExpr} || error("HiGHS expects an affine expression")
    return value
end

function optimize_model(job)
    model = Model(HiGHS.Optimizer)
    set_silent(model)
    specs = job["variables"]
    @variable(model, x[1:length(specs)])
    for (v, (lower, upper, domain)) in zip(x, specs)
        isnothing(lower) || set_lower_bound(v, lower)
        isnothing(upper) || set_upper_bound(v, upper)
        domain == "binary" && set_binary(v)
        domain == "integer" && set_integer(v)
    end
    cost = affine(job["objective"], x)
    set_objective(model, job["maximize"] ? MAX_SENSE : MIN_SENSE, cost)
    rows = ConstraintRef[]
    for (lhs, sense, rhs) in job["constraints"]
        a = affine(lhs, x)
        b = affine(rhs, x)
        if sense == "<="
            push!(rows, @constraint(model, a <= b))
        elseif sense == ">="
            push!(rows, @constraint(model, a >= b))
        elseif sense == "=="
            push!(rows, @constraint(model, a == b))
        else
            error("unknown constraint sense $sense")
        end
    end
    optimize!(model)
    # An infeasibility certificate or unbounded ray is not a feasible point.
    feasible = primal_status(model) == FEASIBLE_POINT
    dual_feasible = dual_status(model) == FEASIBLE_POINT
    return (; status=string(termination_status(model)), primal_status=string(primal_status(model)),
            objective=feasible ? objective_value(model) : nothing,
            values=feasible ? value.(x) : nothing,
            duals=dual_feasible ? dual.(rows) : nothing)
end
