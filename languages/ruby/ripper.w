# Present tokens and the existing parser's nodes in Ripper's public format.
# Keep the raw token spelling (including numeric bases) and byte columns.
+ RbRipper
  -> new(@vm)
    @klass = RbClass.new("Ripper", @vm.c_object)

  -> install
    owner = @vm.singleton_class_of(@klass)
    ["lex", "sexp"].each ->(name) register(owner, name)
    @klass

  -> register(owner, name)
    fn = ->(receiver, args, kw, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 3
      source = @vm.require_string(args[0], @vm.top_env)
      path = args.size > 1 ? @vm.require_string(args[1], @vm.top_env).data : "-"
      line = args.size > 2 ? @vm.rb_to_int(args[2], @vm.top_env) : 1
      RbRipperSource.new(@vm, source, path, line).read(name, kw)
    owner.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)

+ RbRipperSource
  -> new(@vm, source, @path, @line)
    @data = source.data
    @encoding = source.encoding
    @offset = 0
    @base = 0
    @tokens = []
    @events = []
    @state = "BEG"
    @cursor = 0
    @locals = {}

  -> read(name, kw)
    begin
      lexer = RbLexer.new(@data, nil, @line, @encoding.name)
      stream = lexer.tokenize()
      scan(stream)
      return @events if name == "lex"
      ast = RbParser.new(stream, stream.frozen_strings, @path, lexer.end_data).parse_program()
    rescue error
      @vm.raise_exc("SyntaxError", error.to_s) if rb_truthy?(kw["raise_errors"])
      return nil
    [RbSym.new("program"), statements(ast.a)]

  -> emit(event, finish, state)
    raw = @data.slice(@offset, finish - @offset)
    pos = [@line, @offset - @base]
    value = RbString.new(raw, @encoding)
    @events.push([pos, RbSym.new("on_" + event), value, RbString.new(state)])
    if event != "sp" && event != "comment" && event != "ignored_nl" && event != "nl"
      @tokens.push([RbSym.new("@" + event), value, pos])
    while @offset < finish
      if @data.byte_at(@offset) == 10
        @base = @offset + 1
        @line += 1
      @offset += 1

  -> gap(limit)
    while @offset < limit
      i = @offset
      b = @data.byte_at(i)
      if b == 35
        while i < limit && @data.byte_at(i) != 10
          i += 1
        i += 1 if i < limit
        emit("comment", i, @state)
      elsif b == 10
        emit("ignored_nl", i + 1, @state)
      else
        while i < limit && @data.byte_at(i) != 35 && @data.byte_at(i) != 10
          i += 1
        emit("sp", i, @state)

  -> scan(stream)
    i = 0
    while i < stream.size
      type = stream.sym_at(i)
      break if type == :eof
      first = rb_packed_off(stream.packed, i)
      last = first + rb_packed_len(stream.packed, i)
      gap(first)
      i += 1
      next if first < @offset
      event = type.to_s
      event = "kw" if event.starts_with?("kw_")
      case type
      when :kw_def then @state = "FNAME"
      when :kw_class, :kw_module then @state = "CLASS"
      when :kw_end, :kw_nil, :kw_self, :kw_true, :kw_false, :int, :float, :rational, :complex, :rbrack, :rbrace, :string, :dstr, :ivar, :gvar, :cvar then @state = "END"
      when :lparen, :lbrack, :comma then @state = "BEG|LABEL"
      when :rparen then @state = "ENDFN"
      when :ident, :const
        @state = @state == "FNAME" ? "ENDFN" : (@state == "BEG" ? "CMDARG" : "ARG")
      when :dot
        event = "period"
        @state = "DOT"
      when :semi
        event = "semicolon"
        @state = "BEG"
      when :assign, :op, :dot2, :dot3, :colon, :colon2, :arrow, :safe_dot
        event = "op"
        @state = "BEG"
      else
        @state = "BEG"
      emit(event, last, @state)
      @state = "BEG" if type == :rparen
    gap(@data.size)

  -> take
    while @cursor < @tokens.size
      token = @tokens[@cursor]
      @cursor += 1
      if token[0].name != "@semicolon" && token[0].name != "@comma"
        return token
    nil

  -> accept(text)
    return false if @cursor >= @tokens.size || @tokens[@cursor][1].data != text
    @cursor += 1
    true

  -> statements(nodes)
    result = []
    nodes.each ->(node) result.push(convert(node))
    result.push([RbSym.new("void_stmt")]) if result.size == 0
    result

  -> parameters(params)
    paren = accept("(")
    required = []
    optional = []
    rest = nil
    block = nil
    params.each ->(param)
      @locals[param[1]] = true
      case param[0]
      when :req then required.push(take())
      when :opt
        key = take()
        accept("=")
        optional.push([key, convert(param[2])])
      when :splat
        accept("*")
        rest = [RbSym.new("rest_param"), param[1] == nil ? nil : take()]
      when :block
        accept("&")
        block = [RbSym.new("blockarg"), param[1] == nil ? nil : take()]
      else
        @vm.raise_exc("NotImplementedError", "unsupported Ripper parameter " + param[0].to_s)
    accept(")") if paren
    args = [RbSym.new("params"), required.size == 0 ? nil : required, optional.size == 0 ? nil : optional, rest, nil, nil, nil, block]
    paren ? [RbSym.new("paren"), args] : args

  -> convert(node)
    case node.kind
    when :method_def
      take()
      name = take()
      outer = @locals
      @locals = {}
      params = parameters(node.b)
      body = [RbSym.new("bodystmt"), statements(node.c), nil, nil, nil]
      @locals = outer
      take()
      return [RbSym.new("def"), name, params, body]
    when :int, :float, :rational, :complex then return take()
    when :var
      return [RbSym.new(@locals[node.a] ? "var_ref" : "vcall"), take()]
    when :bool, :nil, :self, :const_ref, :ivar, :gvar, :cvar
      return [RbSym.new("var_ref"), take()]
    when :binary_op
      left = convert(node.b)
      take()
      return [RbSym.new("binary"), left, RbSym.new(node.a), convert(node.c)]
    when :assign
      @locals[node.a.a] = true if node.a.kind == :var
      target = [RbSym.new("var_field"), take()]
      take()
      return [RbSym.new("assign"), target, convert(node.b)]
    else
      @vm.raise_exc("NotImplementedError", "unsupported Ripper node " + node.kind.to_s)
