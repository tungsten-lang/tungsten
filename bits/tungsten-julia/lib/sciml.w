# Vector-valued continuous systems. State and output order follow variables.
+ SciML
  ro :request

  -> .ode(variables, drift, initial, span, saveat)
    SciML.new(variables, drift, initial, span, saveat, nil, nil)

  -> .sde(variables, drift, diffusion, initial, span, step, seed)
    raise "expected diagonal diffusion" if diffusion == nil
    if !Expression.integer?(seed) || seed < 0 || seed > 2147483647
      raise "expected a nonnegative 31-bit seed"
    SciML.new(variables, drift, initial, span, step, diffusion, seed)

  -> new(variables, drift, initial, span, saveat, diffusion, seed)
    terms = JuliaExpression.new(variables, true)
    n = variables.size
    if drift.size != n || initial.size != n || (diffusion != nil && diffusion.size != n)
      raise "SciML vector dimension mismatch"
    raise "expected a two-element time span" if span.size != 2
    start = JuliaExpression.number(span[0])
    stop = JuliaExpression.number(span[1])
    dt = JuliaExpression.number(saveat)
    raise "expected increasing times and a positive step" if stop <= start || dt <= 0
    @request = {"span" => [start, stop], "saveat" => dt}
    @request["initial"] = initial.map -> (v) JuliaExpression.number(v)
    @request["drift"] = drift.map -> (e) terms.encode(e)
    if diffusion == nil
      @request["kind"] = "ode"
      tolerances(~1.0e-8, ~1.0e-10)
    else
      @request["kind"] = "sde"
      @request["diffusion"] = diffusion.map -> (e) terms.encode(e)
      @request["dt"] = dt
      @request["seed"] = seed

  -> tolerances(relative, absolute)
    raise "tolerances apply only to adaptive ODEs" unless @request["kind"] == "ode"
    rel = JuliaExpression.number(relative)
    abs_tol = JuliaExpression.number(absolute)
    raise "expected positive tolerances" if rel <= 0 || abs_tol <= 0
    @request["reltol"] = rel
    @request["abstol"] = abs_tol
    self

  -> solution(row)
    SciMLSolution.new(row["status"], row["t"], row["x"])

  -> solve
    Julia.solve([self])[0]

+ SciMLSolution
  -> new(@status, @t, @x) ro
