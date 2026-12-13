# Lower canonical Expression trees to numeric leaves and allowlisted
# operations. User variable names never need to be Julia identifiers.
+ JuliaExpression
  -> new(variables, @dynamic)
    @positions = {}
    raise "expected at least one variable" if variables.size == 0
    variables.each_with_index -> (v, i)
      name = variable_name(v)
      raise "duplicate variable " + name if @positions.has_key?(name)
      raise "t is reserved for SciML time" if @dynamic && name == "t"
      @positions[name] = i

  -> variable_name(v)
    if v.class_name != "Expression" || !v.variable?
      raise "expected an Expression variable"
    v.variable_text

  -> index(v)
    name = variable_name(v)
    raise "unknown variable " + name unless @positions.has_key?(name)
    @positions[name]

  -> .number(value)
    raise "expected a real number" unless Expression.scalar_value?(value)
    f = value.to_f
    raise "expected a finite Float64" unless f.finite?
    f

  -> encode(value)
    e = Expression.wrap(value)
    if e.constant?
      return JuliaExpression.number(e.constant_value)
    if e.named_constant?
      return JuliaExpression.number(e.evaluate({}))
    if e.variable?
      if @dynamic && e.variable_text == "t"
        return ["time"]
      return ["variable", index(e)]
    op = e.operation
    if op != "add" && op != "multiply" && op != "divide"
      if !@dynamic
        raise "JuMP with HiGHS requires affine expressions"
      if !["power", "exp", "log", "sqrt", "abs", "sin", "cos", "tan", "sinh", "cosh", "tanh"].include?(op)
        raise "unsupported SciML operation " + op
    args = e.arguments
    if !@dynamic && op == "divide" && !args[1].constant?
      raise "JuMP requires a constant denominator"
    out = [op]
    varying = 0
    args.each -> (arg)
      if !@dynamic && op == "multiply" && !arg.constant? && !arg.named_constant?
        varying += 1
        raise "JuMP with HiGHS requires affine expressions" if varying > 1
      out.push(encode(arg))
    out
