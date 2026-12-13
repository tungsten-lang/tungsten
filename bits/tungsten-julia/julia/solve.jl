# The optional checkout-local runtime has its own depot. A user-supplied
# Julia uses its normal depot and the same --project environment.
if length(ARGS) == 2
    pushfirst!(DEPOT_PATH, ARGS[2])
end
using JSON

# A Tungsten Expression arrives as data. Resolve only these operations,
# once per model. No parsing or evaluation of Julia source from the request.
const UNARY = Dict("sin" => sin, "cos" => cos, "tan" => tan,
                   "sinh" => sinh, "cosh" => cosh, "tanh" => tanh,
                   "exp" => exp, "log" => log, "sqrt" => sqrt, "abs" => abs)
binary(op, a, b) = (x, t) -> op(a(x, t), b(x, t))
unary(op, a) = (x, t) -> op(a(x, t))

function expression(node)
    if node isa Real
        c = Float64(node)
        return (x, t) -> c
    end
    op = node[1]
    if op == "variable"
        i = Int(node[2]) + 1
        return (x, t) -> x[i]
    elseif op == "time"
        return (x, t) -> t
    elseif op == "add" || op == "multiply"
        f = expression(node[2])
        for i in 3:length(node)
            f = binary(op == "add" ? (+) : (*), f, expression(node[i]))
        end
        return f
    elseif op == "divide" || op == "power"
        return binary(op == "divide" ? (/) : (^), expression(node[2]), expression(node[3]))
    end
    haskey(UNARY, op) || error("unsupported expression operation $op")
    return unary(UNARY[op], expression(node[2]))
end

const jobs = JSON.parse(read(ARGS[1], String))
if any(job -> job["kind"] == "jump", jobs)
    include("jump.jl")
end
if any(job -> job["kind"] != "jump", jobs)
    include("sciml.jl")
end

function solve_batch(jobs)
    results = Any[]
    for (index, job) in enumerate(jobs)
        try
            result = job["kind"] == "jump" ? optimize_model(job) : integrate(job)
            push!(results, result)
        catch err
            return (; error="model $index: " * sprint(showerror, err))
        end
    end
    return (; results)
end

write(ARGS[1], JSON.json(solve_batch(jobs)))
