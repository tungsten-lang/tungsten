# A model over an ordered list of Expression variables, free by default.
+ JuMP
  -> new(variables)
    @terms = JuliaExpression.new(variables, false)
    @variables = []
    variables.each -> (v)
      @variables.push([nil, nil, "continuous"])
    @rows = []
    @maximize = false
    @objective = ~0.0

  -> bounds(v, lower, upper)
    spec = @variables[@terms.index(v)]
    lo = lower == nil ? nil : JuliaExpression.number(lower)
    hi = upper == nil ? nil : JuliaExpression.number(upper)
    raise "lower bound exceeds upper bound" if lo != nil && hi != nil && lo > hi
    spec[0] = lo
    spec[1] = hi
    self

  -> integer(v)
    @variables[@terms.index(v)][2] = "integer"
    self

  -> binary(v)
    @variables[@terms.index(v)][2] = "binary"
    self

  -> minimize(cost)
    @objective = @terms.encode(cost)
    @maximize = false
    self

  -> maximize(cost)
    @objective = @terms.encode(cost)
    @maximize = true
    self

  -> le(lhs, rhs)
    @rows.push([@terms.encode(lhs), "<=", @terms.encode(rhs)])
    self

  -> ge(lhs, rhs)
    @rows.push([@terms.encode(lhs), ">=", @terms.encode(rhs)])
    self

  -> eq(lhs, rhs)
    @rows.push([@terms.encode(lhs), "==", @terms.encode(rhs)])
    self

  -> request
    {"kind" => "jump", "variables" => @variables, "constraints" => @rows, "objective" => @objective, "maximize" => @maximize}

  -> solution(row)
    JuMPSolution.new(@terms, row)

  -> solve
    Julia.solve([self])[0]

+ JuMPSolution
  ro :status, :primal_status, :objective, :values, :duals

  -> new(@terms, row)
    @status = row["status"]
    @primal_status = row["primal_status"]
    @objective = row["objective"]
    @values = row["values"]
    @duals = row["duals"]

  -> optimal?
    @status == "OPTIMAL"

  -> value(v)
    raise "no feasible point for " + @status if @values == nil
    @values[@terms.index(v)]
