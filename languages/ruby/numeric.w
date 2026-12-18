# Numeric defaults expressed in terms of Ruby messages so subclasses can
# supply the underlying comparison, arithmetic and conversion operations.
RB_NUMERIC_ZERO = "+@ -@ abs magnitude abs2 real real? i imag imaginary conj conjugate arg angle phase polar rect rectangular zero? nonzero? positive? negative? numerator denominator finite? infinite? integer? to_int to_c clone dup".split(" ")
RB_NUMERIC_ONE = "<=> eql? coerce div divmod % modulo remainder quo fdiv".split(" ")

+ RbNumericMethods
  -> new(@vm)
    prohibit = ->(obj, args, kw, blk)
      obj.singleton_cls.methods.delete(rb_to_s(args[0])) if obj.singleton_cls != nil
      @vm.raise_exc("TypeError", "can't define singleton method on " + @vm.class_of(obj).name)
    install_private(@vm.c_numeric, "singleton_method_added", [[:req, nil]], prohibit)
    dump_r = ->(obj, args, kw, blk)
      [obj.num, obj.den]
    dump_c = ->(obj, args, kw, blk)
      [obj.real, obj.imag]
    install_private(@vm.c_rational, "marshal_dump", [], dump_r)
    install_private(@vm.c_complex, "marshal_dump", [], dump_c)

  -> install_private(owner, name, params, fn)
    entry = RbMethod.new(name, params, nil, nil, owner, fn)
    entry.visibility = "private"
    owner.methods[name] = entry

  -> send(obj, name, env, args = [])
    @vm.call_method(obj, name, args, RB_EMPTY_KW, nil, env)

  -> dispatch(obj, name, args, kw, env)
    if RB_NUMERIC_ZERO.include?(name)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
    elsif RB_NUMERIC_ONE.include?(name)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    else
      if name == "round" || name == "ceil" || name == "floor" || name == "truncate"
        return [true, @vm.call_method(send(obj, "to_f", env), name, args, kw, nil, env)]
      return [false, nil]
    return [true, apply(obj, name, args, kw, env)]

  -> apply(obj, name, args, kw, env)
    case name
    when "+@", "dup", "real", "conj", "conjugate" then return obj
    when "clone"
      @vm.raise_exc("ArgumentError", "can't unfreeze " + @vm.class_of(obj).name) if kw["freeze"] == false
      return obj
    when "imaginary", "imag" then return 0
    when "i" then return RbComplex.new(0, obj)
    when "to_c" then return RbComplex.new(obj)
    when "finite?", "real?" then return true
    when "integer?" then return false
    when "infinite?" then return nil
    when "to_int" then return send(obj, "to_i", env)
    when "numerator", "denominator" then return send(send(obj, "to_r", env), name, env)
    when "abs2" then return send(obj, "*", env, [obj])
    when "abs", "magnitude"
      return rb_truthy?(send(obj, "<", env, [0])) ? send(obj, "-@", env) : obj
    when "angle", "phase", "arg"
      return rb_truthy?(send(obj, "<", env, [0])) ? @vm.c_math.constants["PI"] : 0
    when "rectangular", "rect" then return [obj, 0]
    when "polar" then return [send(obj, "abs", env), send(obj, "arg", env)]
    when "positive?", "negative?" then return rb_truthy?(send(obj, name == "positive?" ? ">" : "<", env, [0]))
    when "zero?" then return rb_truthy?(send(obj, "==", env, [0]))
    when "nonzero?" then return rb_truthy?(send(obj, "zero?", env)) ? nil : obj
    when "-@"
      pair = send(obj, "coerce", env, [0])
      return send(pair[0], "-", env, [pair[1]])
    other = args[0]
    case name
    when "<=>" then return wvalue_bits(obj) == wvalue_bits(other) ? 0 : nil
    when "eql?"
      return false if @vm.class_of(obj) != @vm.class_of(other)
      return rb_truthy?(send(obj, "==", env, args))
    when "coerce"
      return [other, obj] if @vm.class_of(obj) == @vm.class_of(other)
      return [@vm.convert_number("Float", other, env), @vm.convert_number("Float", obj, env)]
    when "div"
      @vm.raise_exc("ZeroDivisionError", "divided by 0") if rb_eq?(other, 0)
      return send(send(obj, "/", env, args), "floor", env)
    when "divmod" then return [send(obj, "div", env, args), send(obj, "%", env, args)]
    when "%", "modulo"
      mult = send(other, "*", env, [send(obj, "div", env, args)])
      return send(obj, "-", env, [mult])
    when "remainder"
      operands = send(other, "coerce", env, [obj])
      @vm.raise_exc("TypeError", 'coerce must return [x, y]') if !operands.is_a?(Array) || operands.size != 2
      x = operands[0]
      y = operands[1]
      rem = send(x, "%", env, [y])
      return rem if rb_truthy?(send(rem, "==", env, [0]))
      if (rb_truthy?(send(x, "<", env, [0])) && rb_truthy?(send(y, ">", env, [0]))) ||
         (rb_truthy?(send(x, ">", env, [0])) && rb_truthy?(send(y, "<", env, [0])))
        return send(rem, "-", env, [y])
      return rem
    when "quo"
      ratio = send(obj, "to_r", env)
      @vm.raise_exc("TypeError", "to_r must return Rational") if !ratio.is_a?(RbRational)
      return send(ratio, "/", env, args)
    when "fdiv" then return send(@vm.convert_number("Float", obj, env), "/", env, args)
