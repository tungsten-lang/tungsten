+ Parser

  # Keep the message on the definition itself. It follows the declaration
  # through use splicing, AST cloning and the persistent parse cache.
  -> parse_deprecated_definition
    advance()
    if @current_type != TOK_STRING || current_value().strip() == ""
      raise compile_error_at(:E_PARSE_DEPRECATED, "@deprecated needs a nonempty literal message")
    message = advance_value()
    expect_type(TOK_NEWLINE)
    skip_newlines()
    if !(@current_type in (TOK_CLASS_DEF TOK_ARROW) || at_kw?("module") || at_kw?("fn"))
      raise compile_error_at(:E_PARSE_DEPRECATED, "@deprecated must precede a module, class, method or fn")
    definition = parse_expression()
    if !(ast_kind(definition) in (:class_def :module_def :method_def :fn_def))
      raise compile_error_at(:E_PARSE_DEPRECATED, "@deprecated needs a named declaration")
    ast_set(definition, :deprecation, message)
    definition

  -> parse_method_def
    type_hints = consume_type_hints()
    method_off = current_offset()
    expect_type(TOK_ARROW)

    # Check for -> .method_name (dot-prefix class method)
    is_class_method = false
    if @current_type == TOK_DOT
      advance()
      is_class_method = true
    elsif at_kw?("self")
      raise compile_error_at(:E_PARSE_SELF_METHOD_DEF, "use '-> .method_name' for class methods (not '-> self.method_name')")

    # Capture the name-token type BEFORE expect_method_name_value()
    # advances — the identifier-vs-operator distinction below depends
    # on it for arity suffix handling.
    name_tok_type = @current_type
    # `-> &(other)` — the lexer fuses `&(` into one BLOCK_CALL token, so
    # the method name is `&` and the param list's LPAREN is already
    # consumed; the params branch below keys on name_tok_type.
    if name_tok_type == TOK_BLOCK_CALL
      advance()
      name = "&"
    else
      name = expect_method_name_value()
    # Setter methods: name= (e.g. cache_dir=)
    if @current_type == TOK_ASSIGN
      advance()
      name = name + "="

    # Method-name arity (`/N`, `/*`, `/&`). Current lexers emit the suffix as
    # operator tokens so `value/10` remains ordinary division outside a
    # definition. The bundled-name branch is retained for one bootstrap:
    # an older stage-0 lexer may still hand this parser `divmod/1` as one ID.
    arity = nil
    base_name = name
    if name_tok_type in (TOK_ID TOK_TYPE TOK_KEYWORD)
      if name.include?("/")
        parts = name.split("/")
        base_name = parts[0]
        suffix = parts[1]
        if suffix == "&"
          arity = :block
        elsif suffix == "*"
          arity = :splat
        else
          arity = suffix.to_i()
    if arity == nil && @current_type == TOK_SLASH
      advance()
      if @current_type == TOK_STAR
        advance()
        arity = :splat
      elsif @current_type == TOK_AMPERSAND
        advance()
        arity = :block
      else
        arity = advance_value().to_i()

    params = []
    push_name_scope()

    if name_tok_type == TOK_BLOCK_CALL
      # `&(`'s paren is part of the fused token — parse the param list
      # straight to its closing RPAREN.
      while @current_type != TOK_RPAREN
        params.push(parse_method_param())
        match_type?(TOK_COMMA)
      expect_type(TOK_RPAREN)
    elsif arity == :block
      params.push(Tungsten:AST:Param.new("&", nil, false, false, true, false))
    elsif arity != nil && arity != :splat
      i = 1
      while i <= arity
        params.push(Tungsten:AST:Param.new("__arg" + i.to_s(), nil, false, false, false, false))
        i += 1
    elsif @current_type == TOK_LPAREN
      advance()
      while @current_type != TOK_RPAREN
        params.push(parse_method_param())
        match_type?(TOK_COMMA)
      expect_type(TOK_RPAREN)

    skip_spaces()

    # Optional param-type list `(i64 i64)`. Disambiguated by
    # peeking inside the paren group — if the contents are all `:TYPE`
    # tokens followed by `)`, it's a param-type annotation. Otherwise
    # fall through to the trailing-expression path (which handles
    # things like `(a + b)` as a trailing expression).
    param_types = nil
    if @current_type == TOK_LPAREN && looks_like_param_types?()
      advance()
      param_types = []
      while @current_type != TOK_RPAREN
        if !is_param_type_token?(@current_type)
          raise compile_error_at(:E_PARSE_BAD_PARAM_TYPE, "Expected a type name in the parameter type list, got [current_desc()]")
        param_types.push(parse_type_name_with_array_suffix().to_sym())
      expect_type(TOK_RPAREN)
      skip_spaces()

    # Optional return type — a bare `:TYPE` token followed by
    # `:` (inline body introducer) or a newline/indent (multi-line body)
    # or the end of the header.
    return_type = nil
    if @current_type == TOK_TYPE && looks_like_return_type?()
      return_type = parse_type_name_with_array_suffix().to_sym()
      skip_spaces()

    # `-> f() (i64)`: an empty parameter list takes no parameter types, so a
    # lone parenthesized type there is the return type.  The interpreter has
    # always read it that way; since the 2026-07-25 typed-call arity check,
    # native lowering instead saw a one-parameter signature and rejected every
    # call with "no declared signature of 'f' accepts ()".
    if return_type == nil && param_types != nil && params.empty? && param_types.size() == 1
      return_type = param_types[0]
      param_types = nil

    annotations_present = param_types != nil || return_type != nil

    # `:` is the inline-body introducer in both typed and
    # untyped forms. The untyped form additionally keeps the old
    # bare-trailing-expression path for back-compat so `-> add(a,b) a+b`
    # still parses as today.
    trailing_expr = nil
    if @current_type == TOK_ASSIGN
      advance()
      @method_sig_end_pos = @pos
      trailing_expr = parse_expression()
    elsif @current_type == TOK_COLON
      advance()
      @method_sig_end_pos = @pos
      trailing_expr = parse_expression()
    elsif !annotations_present
      # Untyped back-compat: bare trailing expression becomes accumulator
      # init or inline body, same as before typed signatures existed.
      if !(@current_type in (TOK_NEWLINE TOK_DEDENT TOK_EOF TOK_SEMICOLON))
        @method_sig_end_pos = @pos
        trailing_expr = parse_expression()

    skip_newlines()
    body = nil

    if trailing_expr != nil
      if @current_type == TOK_INDENT
        # Trailing expr + indented body = accumulator.
        #
        # Shape rewrite: the trailing expression becomes an accumulator
        # seed `acc = trailing`, the indented body runs after the seed,
        # and the final expression is `acc` so the method returns the
        # accumulator. Accumulator name is detected from body contents
        # (first use of `out` / `acc`) or defaults to `out`.
        #
        # Array construction: use push-in-order instead of `[init] + body
        # + [ret]`. The `+` spelling crashed at parse time because
        # Tungsten arrays don't support `+` concatenation — the old
        # code was dead (nothing in the compiler used method accumulator
        # form) so the crash was latent. Switching to push works today.
        parsed_body = parse_body()
        init_expr = trailing_expr
        acc_name = nil
        if ast_kind(trailing_expr) == :assign && ast_kind(trailing_expr.target) == :var
          acc_name = trailing_expr.target.name
          init_expr = trailing_expr.value
        else
          acc_name = detect_accumulator_name(parsed_body)
          if acc_name == nil
            acc_name = "out"
        init = Tungsten:AST:Assign.new(Tungsten:AST:Var.new(acc_name), init_expr)
        ret = Tungsten:AST:Var.new(acc_name)
        body = []
        body.push(init)
        pbi = 0
        while pbi < parsed_body.size()
          body.push(parsed_body[pbi])
          pbi += 1
        body.push(ret)
      else
        # Trailing expr, no indented body = inline body
        body = [trailing_expr]
    elsif @current_type == TOK_INDENT
      body = parse_body()
    else
      # No trailing expression and no indented block: the method is bodiless
      # (an abstract/interface declaration). A following statement at the
      # SAME indent is a sibling — `-> to_s` then `alias_method :to_s/1,
      # :strftime/1` in a class body must leave to_s abstract, not slurp the
      # alias call as its body.
      body = []

    # Fallthrough: `: expr` after body — default return value
    if @current_type == TOK_COLON
      advance()
      fallthrough = parse_expression()
      body_with_fallthrough = Tungsten:AST:BodyBuilder.new(body.size() + 1)
      bfi = 0
      while bfi < body.size()
        body_with_fallthrough.push(body[bfi])
        bfi += 1
      body_with_fallthrough.push(fallthrough)
      body = body_with_fallthrough.finish()
    pop_name_scope()

    result = Tungsten:AST:MethodDef.new(base_name, params, body, type_hints, is_class_method, make_loc_offset(method_off), make_end_loc())
    if param_types != nil
      result.param_types = param_types
    if return_type != nil
      result.return_type = return_type
    result.source_path = @file
    result

  # Lookahead: is the current LPAREN the start of a param-type
  # annotation `(type type type)`? True iff inside the paren we see one
  # or more `:TYPE` tokens followed by `)`. Distinguishes param types
  # from a trailing expression like `(a + b)` or `(i64[5])`.
  # A param-type-list element is a builtin type (`i64`, TOK_TYPE) OR a class
  # name (`Vector`, `Vec3` — TOK_NAME/TOK_CONSTANT). Without the class-name forms,
  # `-> */1(Vec3)` never parsed as a typed overload (the `(Vec3)` fell through
  # to a trailing expression and param_types stayed nil).
  -> is_param_type_token?(t)
    t == TOK_TYPE || t == TOK_NAME || t == TOK_CONSTANT

  -> looks_like_param_types?
    if @current_type != TOK_LPAREN
      return false
    # First token inside must be a param-type token.
    if !is_param_type_token?(peek_type(1))
      return false
    # Walk forward: param-type tokens or RPAREN only. Reject if we see
    # LBRACKET (that's typed-array construction like `i64[5]`), COMMA, or
    # any other token. The bound is just a safety cap: the walk already
    # returns false on the first non-type token, so a real expression can
    # never reach it; only a genuine (very long) param-type list does.
    # 32 was too small — an 18-param typed signature has ~32 type-list
    # tokens (each `i64[]`/`w64[]` is 3) and would bail here, then get
    # mis-parsed as a trailing expression. 256 supports ~80 params.
    off = 1
    while off < 256
      t = peek_type(off)
      if t == TOK_RPAREN
        return true
      if !is_param_type_token?(t)
        return false
      off += 1
      # Accept optional `[]` suffix for typed-array param types.
      if peek_type(off) == TOK_LBRACKET && peek_type(off + 1) == TOK_RBRACKET
        off += 2
    false

  # Lookahead: is the current `:TYPE` token a return-type
  # annotation? True iff the token after it is `:` (inline body
  # introducer), `:NEWLINE`, or `:INDENT`. False if it's anything that
  # could start an expression like `.method` or `[index]` or `(args)`.
  -> looks_like_return_type?
    if @current_type != TOK_TYPE
      return false
    t = peek_type(1)
    # `f64[]` — a typed-array return. Look past an *empty* bracket pair
    # before deciding, so the body introducer after it is what gets
    # tested. Requiring `[` `]` adjacent keeps this unambiguous: an index
    # expression like `x[0]` always has something between the brackets.
    if t == TOK_LBRACKET && peek_type(2) == TOK_RBRACKET
      t = peek_type(3)
    t == TOK_COLON || t == TOK_NEWLINE || t == TOK_INDENT || t == TOK_DEDENT || t == TOK_EOF || t == TOK_SEMICOLON

  # A type name with an optional `[]` suffix for typed arrays (`f64[]`),
  # stored as the symbol `:"f64[]"` so lowering's existing `## f64[]:`
  # normalization picks it up unchanged. Shared by the param-type list
  # and both return-type slots so every position accepts one spelling.
  -> parse_type_name_with_array_suffix
    validate_type_hint_spelling(current_value())
    name = advance_value()
    if @current_type == TOK_LBRACKET && peek_type() == TOK_RBRACKET
      advance()
      advance()
      name = name + "\[]"
    name

  # Scan AST nodes for first use of "out" or "acc" as a variable name.
  -> detect_accumulator_name(nodes)
    i = 0
    while i < nodes.size()
      result = detect_acc_in_node(nodes[i])
      if result != nil
        return result
      i += 1
    nil

  -> detect_acc_in_node(node)
    if node == nil
      return nil
    if !is_ast_node?(node)
      return nil
    if ast_kind(node) == :var
      if node.name in ("out" "acc")
        return node.name
      return nil
    # Walk every AST child looking for an out/acc :var.
    children = ast_children(node)
    ci = 0
    while ci < children.size()
      result = detect_acc_in_node(children[ci])
      if result != nil
        return result
      ci += 1
    nil

  -> parse_fn_def
    type_hints = consume_type_hints()
    fn_off = current_offset()
    expect_kw("fn")
    name = expect_type_value(TOK_ID)
    params = []
    param_types = nil
    return_type = nil
    push_name_scope()

    if @current_type == TOK_LPAREN
      advance()
      while @current_type != TOK_RPAREN
        params.push(parse_method_param())
        match_type?(TOK_COMMA)
      expect_type(TOK_RPAREN)
      skip_spaces()
      # Optional `(types)` parameter-type list — same form as
      # parse_method_def so `fn foo(a, b) (i64, i64) i64` parses.
      if @current_type == TOK_LPAREN
        advance()
        param_types = []
        while @current_type != TOK_RPAREN
          if @current_type == TOK_TYPE || @current_type == TOK_ID
            param_types.push(parse_type_name_with_array_suffix().to_sym())
          else
            break
          match_type?(TOK_COMMA)
          skip_spaces()
        expect_type(TOK_RPAREN)
        skip_spaces()
      if @current_type == TOK_TYPE && looks_like_return_type?()
        return_type = parse_type_name_with_array_suffix().to_sym()
        skip_spaces()

    skip_newlines()
    body = nil
    if @current_type == TOK_INDENT
      body = parse_body()
    elsif @current_type in (TOK_DEDENT TOK_EOF TOK_CLASS_DEF TOK_ARROW)
      body = []
    else
      @method_sig_end_pos = @pos
      body = [parse_expression()]
    pop_name_scope()

    # Inside a class body, `fn` is an alias for `->` — produce a
    # method_def so the class machinery registers it as an instance
    # method. The `from_fn: true` flag tells the lowering to also
    # register a memo table (matching top-level fn semantics).
    if @in_class_body
      result = Tungsten:AST:MethodDef.new(name, params, body, type_hints, false, make_loc_offset(fn_off), make_end_loc())
      result.from_fn = true
      if param_types != nil
        result.param_types = param_types
      if return_type != nil
        result.return_type = return_type
      result.source_path = @file
      return result

    # Top-level fn: produce a regular fn_def with both annotations attached.
    # Setting :param_types drives signature-mangled compiled functions and the
    # interpreter's runtime overload table, so same-name typed siblings remain
    # distinct in both engines.
    result = Tungsten:AST:FnDef.new(name, params, body, type_hints, make_loc_offset(fn_off), make_end_loc())
    if param_types != nil
      result.param_types = param_types
    if return_type != nil
      result.return_type = return_type
    result.source_path = @file
    result

  # Parse `@gpu fn NAME(ARGS)` kernel definition. Body accepts the same
  # parse grammar as a regular fn but gets lowered via metal_emitter.w
  # rather than the normal WIRE pipeline. The restricted-subset check
  # happens at lowering time, not here.
  -> parse_gpu_kernel_def
    attr_off = current_offset()
    expect_typed(TOK_IVAR, "@gpu")
    type_hints = consume_type_hints()
    expect_kw("fn")
    name = expect_type_value(TOK_ID)
    params = []
    push_name_scope()
    if @current_type == TOK_LPAREN
      advance()
      while @current_type != TOK_RPAREN
        params.push(parse_method_param())
        match_type?(TOK_COMMA)
      expect_type(TOK_RPAREN)
    skip_newlines()
    body = nil
    if @current_type == TOK_INDENT
      body = parse_body()
    elsif @current_type in (TOK_DEDENT TOK_EOF TOK_CLASS_DEF TOK_ARROW)
      body = []
    else
      @method_sig_end_pos = @pos
      body = [parse_expression()]
    pop_name_scope()
    result = Tungsten:AST:GpuKernelDef.new(name, params, body, "gpu", type_hints, make_loc_offset(attr_off), make_end_loc())
    result

  # Parse `@fastmath -> body` or `@strictmath -> body` scoped math-mode blocks.
  # The node is a plain hash (not slab-allocated) since it only lives during
  # lowering. kind is :fastmath_block or :strictmath_block.
  -> parse_mathmode_block(kind)
    advance()         # consume @fastmath or @strictmath
    advance()         # consume ->
    skip_newlines()
    body = []
    if @current_type == TOK_INDENT
      body = parse_body()
    elsif !(@current_type in (TOK_NEWLINE TOK_EOF TOK_DEDENT))
      body = [parse_expression()]
    {node: kind, body: body}

  # Parse `Math.promote -> body` / `Math.trap -> body` / `Math.wrap -> body`
  # scoped integer-overflow-mode blocks. Like the math-mode blocks, the node
  # is a plain hash ({node: :overflow_block, mode:, body:}) that only lives
  # during lowering. mode_name is "promote" / "trap" / "wrap".
  -> parse_overflow_block(mode_name)
    advance()         # Math (NAME)
    advance()         # . (DOT)
    advance()         # promote / trap / wrap (ID)
    advance()         # ->
    skip_newlines()
    body = []
    if @current_type == TOK_INDENT
      body = parse_body()
    elsif !(@current_type in (TOK_NEWLINE TOK_EOF TOK_DEDENT))
      body = [parse_expression()]
    {node: :overflow_block, mode: mode_name.to_sym(), body: body}

  # Parse `@schedule kernel.variant` block. Body is a sequence of
  # ordinary expressions (typically calls like `axis :m, parallelize: :threadgroup`)
  # collected as the schedule's directive list. The compiler pass that
  # actually applies a schedule reads the directives at MSL emit time;
  # the parser just records them.
  -> parse_schedule_def
    attr_off = current_offset()
    expect_typed(TOK_IVAR, "@schedule")
    kernel_name = expect_type_value(TOK_ID)
    expect_type(TOK_DOT)
    variant_name = expect_type_value(TOK_ID)
    skip_newlines()
    directives = []
    if @current_type == TOK_INDENT
      directives = parse_body()
    result = Tungsten:AST:ScheduleDef.new(kernel_name, variant_name, directives, make_loc_offset(attr_off), make_end_loc())
    result

  # Parse `@layout kernel.variant` block. Mirrors parse_schedule_def but
  # holds buffer-reshape directives like
  #   buffer :w_q, from: :i8[], to: :i32[], unpack: :sign_extend_per_byte
  -> parse_layout_def
    attr_off = current_offset()
    expect_typed(TOK_IVAR, "@layout")
    kernel_name = expect_type_value(TOK_ID)
    expect_type(TOK_DOT)
    variant_name = expect_type_value(TOK_ID)
    skip_newlines()
    directives = []
    if @current_type == TOK_INDENT
      directives = parse_body()
    result = Tungsten:AST:LayoutDef.new(kernel_name, variant_name, directives, make_loc_offset(attr_off), make_end_loc())
    result

  -> parse_method_param
    param = parse_param_binding()
    bind_name(param.name)
    param

  -> parse_param_binding
    # &block parameter (named: &block, anonymous: &)
    if @current_type == TOK_AMPERSAND
      advance()
      if identifier_name_token?()
        return Tungsten:AST:Param.new(advance_value(), nil, false, false, true, false)
      return Tungsten:AST:Param.new("&", nil, false, false, true, false)

    # *args / **kwargs splat
    if @current_type == TOK_POW
      advance()
      if identifier_name_token?()
        name = advance_value()
      else
        name = expect_type_value(TOK_ID)
      return Tungsten:AST:Param.new(name, nil, false, false, false, true)

    if @current_type == TOK_STAR
      advance()
      if @current_type == TOK_STAR
        advance()
        if identifier_name_token?()
          name = advance_value()
        else
          name = expect_type_value(TOK_ID)
        return Tungsten:AST:Param.new(name, nil, false, false, false, true)
      if identifier_name_token?()
        name = advance_value()
      else
        name = expect_type_value(TOK_ID)
      return Tungsten:AST:Param.new(name, nil, false, false, false, true)

    ivar_assign = false
    param_name = nil

    if @current_type == TOK_IVAR
      ivar = advance_value()
      param_name = ivar.slice(1, ivar.size() - 1)
      ivar_assign = true
    else
      param_name = expect_identifier_name_value()

    # Keyword param: name: or name: default
    if @current_type == TOK_COLON
      advance()
      default = nil
      if @current_type != TOK_COMMA && @current_type != TOK_RPAREN
        default = parse_param_default()
      return Tungsten:AST:Param.new(param_name, default, ivar_assign, true, false, false)

    default = nil
    if @current_type == TOK_ASSIGN
      advance()
      default = parse_param_default()

    # Inline ## type ascription on a constructor param: `(@components ## T[4])`.
    # v0 consumes the hint but does not surface it on the Param node —
    # monomorphization specializes via the class-level :type_params chain
    # and the type hint is informational for now.
    if @current_type == TOK_TYPE_HINT
      validate_type_hint_spelling(current_value())
      advance()

    Tungsten:AST:Param.new(param_name, default, ivar_assign)

  # A parameter's default value ends at the next `,` or `)`: in
  # `-> f(a, b = g(), c = 2)` the `, c = 2` is the next parameter, not a
  # multiple assignment `g(), c = 2` (which swallowed parameter c).
  -> parse_param_default
    prev = @no_multi_assign
    @no_multi_assign = true
    value = parse_expression()
    @no_multi_assign = prev
    value

  -> parse_data_field
    pointer = false
    if @current_type == TOK_STAR
      pointer = true
      advance()
      skip_spaces()

    # TOK_NAME / TOK_CONSTANT accepted so parametric data-field types like
    # `T components[4]` parse — monomorphization substitutes T at
    # specialization time.
    if !(@current_type in (TOK_ID TOK_TYPE TOK_NAME TOK_CONSTANT))
      raise compile_error_at(:E_PARSE_EXPECTED_DATA_FIELD_TYPE, "Expected a data field type, got [current_desc()]")

    ftype = advance_value()
    validate_type_hint_spelling(ftype)
    skip_spaces()

    # Array-style bracket-after-type: `u8[2] _pad`, `u8[] slots`.
    if @current_type == TOK_LBRACKET
      ftype = ftype + parse_data_field_bracket()
      skip_spaces()

    fname = expect_identifier_name_value()
    skip_spaces()

    # Quaternion/Mat-style bracket-after-name: `T components[4]`,
    # `T elements[M * N]`. The array suffix attaches to the type string
    # so monomorphization's textual type-param substitution sees it.
    if @current_type == TOK_LBRACKET
      ftype = ftype + parse_data_field_bracket()
      skip_spaces()

    if pointer
      ftype = "*" + ftype

    {name: fname, type: ftype}

  # Parse a `[...]` array-size suffix in a data-field declaration,
  # returning the bracketed string (e.g. "[4]", "[]", "[M * N]").
  # Accepts a literal int, an empty pair, or an arbitrary size
  # expression collected verbatim (generic shape params like M * N).
  -> parse_data_field_bracket
    expect_type(TOK_LBRACKET)
    if @current_type == TOK_INT
      arr_size = advance_value()
      expect_type(TOK_RBRACKET)
      return "\[" + arr_size.to_s() + "\]"
    if @current_type == TOK_RBRACKET
      advance()
      return "\[\]"
    size_str = ""
    while @current_type != TOK_RBRACKET && @current_type != TOK_EOF
      size_str = size_str + current_value().to_s()
      advance()
      skip_spaces()
    expect_type(TOK_RBRACKET)
    "\[" + size_str + "\]"

  -> parse_class_def
    expect_type(TOK_CLASS_DEF)
    if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
      name = advance_value()
    else
      name = expect_name_or_constant_value()
    # Namespaced class: Foo:Bar — the :Bar is tokenized as SYMBOL
    while @current_type == TOK_SYMBOL
      name = name + ":" + current_value()
      advance()
    superclass = nil
    class_role = nil

    # Type parameters: `+ Name<T>` or `+ Name<T, M, N>`. Lookahead
    # disambiguates from `+ Name < Parent` (inheritance): consume `<...>`
    # only when the token shape is `<` IDENT (`>`|`,`).
    type_params = parse_type_args_if_present()

    if @current_type == TOK_LBRACKET
      advance()
      if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
        class_role = advance_value()
      else
        class_role = expect_name_or_constant_value()
      expect_type(TOK_RBRACKET)

    parent_type_args = nil
    if @current_type == TOK_LT
      advance()
      if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
        superclass = advance_value()
      else
        superclass = expect_name_or_constant_value()
      while @current_type == TOK_SYMBOL
        superclass = superclass + ":" + current_value()
        advance()
      # Parametric parent: `< Parent<T>` or `< Parent<T, U>`.
      parent_type_args = parse_type_args_if_present()

    # Second role-marker position: `+ Name < Super [role]`. Reserves
    # `+ Name[Category]` for class type/category use. Both positions
    # parse; the bracket-attached-to-name spot loses (gets shadowed)
    # if both are supplied.
    if class_role == nil && @current_type == TOK_LBRACKET
      advance()
      if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
        class_role = advance_value()
      else
        class_role = expect_name_or_constant_value()
      expect_type(TOK_RBRACKET)

    skip_newlines()
    body = nil
    prev_in_class = @in_class_body
    prev_constraints = @pending_class_constraints
    @in_class_body = true
    @pending_class_constraints = []
    if @current_type == TOK_INDENT
      body = parse_body()
    else
      body = []
    @in_class_body = prev_in_class
    collected_constraints = @pending_class_constraints
    @pending_class_constraints = prev_constraints

    # Apply file-level `in NAMESPACE` prefix to the class name. Qualified
    # declarations (`+ Registry:Client`) are prefixed like their bare
    # siblings — under `in Tungsten:Bit` both `+ Registry` and
    # `+ Registry:Client` register inside the namespace. A declaration
    # that already spells the active prefix (`+ Tungsten:LRUCache` under
    # `in Tungsten`) passes through unchanged.
    if @namespace_prefix != nil
      if !name.starts_with?(@namespace_prefix + ":")
        name = @namespace_prefix + ":" + name

    # Ruby-style constant lookup for the superclass: walk the
    # namespace chain from the current `in` prefix up to the top
    # level. The first declared name wins; unmatched names pass
    # through bare so runtime builtins (StandardError, …) still
    # resolve at the top level.
    if superclass != nil && !superclass.include?(":") && @namespace_prefix != nil
      segments = @namespace_prefix.split(":")
      while segments.size() > 0
        candidate = segments.join(":") + ":" + superclass
        if @declared_classes[candidate] == true
          superclass = candidate
          break
        segments.pop()

    @declared_classes[name] = true
    result = Tungsten:AST:ClassDef.new(name, superclass, body, class_role)
    result.source_path = @file
    # Generic-class side channel (parser-only for v0). Sparse-meta
    # storage; monomorphization later reads these to specialize.
    if type_params != nil
      result.type_params = type_params
    if parent_type_args != nil
      result.parent_type_args = parent_type_args
    if collected_constraints != nil && collected_constraints.size() > 0
      result.type_constraints = collected_constraints
    result

  -> parse_module
    expect_kw("module")
    name = expect_name_or_constant_value()
    while @current_type == TOK_SYMBOL
      name = name + ":" + current_value()
      advance()
    if @namespace_prefix != nil && !name.starts_with?(@namespace_prefix + ":")
      name = @namespace_prefix + ":" + name
    skip_newlines()
    body = nil
    if @current_type == TOK_INDENT
      prev_in_class = @in_class_body
      @in_class_body = true
      body = parse_body()
      @in_class_body = prev_in_class
      # A module's receiver is the module itself, including for plain ->.
      body.each -> (member)
        if ast_kind(member) == :method_def
          ast_set(member, :is_class_method, true)
    else
      body = []
    result = Tungsten:AST:ModuleDef.new(name, body)
    result.source_path = @file
    result

  -> parse_trait_def
    expect_kw("trait")
    if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
      name = advance_value()
    else
      name = expect_name_or_constant_value()
    while @current_type == TOK_SYMBOL
      name = name + ":" + current_value()
      advance()
    type_params = parse_type_args_if_present()
    skip_newlines()
    body = nil
    prev_in_class = @in_class_body
    prev_constraints = @pending_class_constraints
    @in_class_body = true
    @pending_class_constraints = []
    if @current_type == TOK_INDENT
      body = parse_body()
    else
      body = []
    @in_class_body = prev_in_class
    collected_constraints = @pending_class_constraints
    @pending_class_constraints = prev_constraints
    result = Tungsten:AST:TraitDef.new(name, body)
    result.source_path = @file
    if type_params != nil
      result.type_params = type_params
    if collected_constraints != nil && collected_constraints.size() > 0
      result.type_constraints = collected_constraints
    result

  -> parse_trait_include
    expect_kw("is")
    if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
      name = advance_value()
    else
      name = expect_name_or_constant_value()
    while @current_type == TOK_SYMBOL
      name = name + ":" + current_value()
      advance()
    trait_type_args = parse_type_args_if_present()
    result = Tungsten:AST:TraitInclude.new(name)
    if trait_type_args != nil
      result.trait_type_args = trait_type_args
    result

  # Generic type-argument list parsing. Disambiguates `Name<T>` (type
  # args) from `Name < Parent` (inheritance) via one-token lookahead:
  # only consume `<...>` when we see `<` IDENT (`>`|`,`). The IDENT
  # accepts TOK_NAME (PascalCase like T), TOK_CONSTANT (SCREAMING), TOK_ID
  # (lowercase — handles primitive type names in `Foo<i32>`), and
  # TOK_TYPE (`:Int` form).
  -> parse_type_args_if_present
    if @current_type != TOK_LT
      return nil
    t1 = peek_type(1)
    if t1 != TOK_NAME && t1 != TOK_ID && t1 != TOK_CONSTANT && t1 != TOK_TYPE && t1 != TOK_INT
      return nil
    t2 = peek_type(2)
    if t2 != TOK_GT && t2 != TOK_COMMA && t2 != TOK_SLASH && t2 != TOK_STAR && t2 != T_DOT_PRODUCT
      return nil
    advance()
    params = []
    current = ""
    while @current_type != TOK_GT && @current_type != TOK_EOF
      if @current_type == TOK_COMMA
        if current == ""
          raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Empty generic type argument")
        params.push(current)
        current = ""
        advance()
      else
        # Preserve a type argument as compact source text. Besides ordinary
        # names/shape integers this permits unit expressions in aggregate
        # types: `Tensor<f64, m/s>`. The argument remains metadata unless the
        # referenced class is an actual generic template.
        current = current + current_value().to_s()
        advance()
    if current == ""
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Empty generic type argument")
    params.push(current)
    expect_type(TOK_GT)
    params

  # Desugar a %h<dim>-<type>[...] literal token (payload [dim, type, comps])
  # into `<Class><scalar>.new([components])`, reusing the generic-construction
  # path. dim -> base class; a Metal vector type (float4 etc.) maps to its
  # scalar element, and at dim 4 selects the scalar-last QuaternionMetal.
  -> build_hyper_literal(payload)
    dim = payload[0].to_i()
    info = hyper_class_and_scalar(dim, payload[1])
    comps = payload[2]
    nodes = []
    ci = 0
    while ci < comps.size()
      nodes.push(hyper_component_node(comps[ci]))
      ci += 1
    cr = Tungsten:AST:ClassRef.new(info[0])
    cr.type_args = [info[1]]
    Tungsten:AST:Call.new(cr, "new", [Tungsten:AST:Array.new(nodes)], nil)

  -> hyper_class_and_scalar(dim, type)
    base = "Complex"
    if dim == 4
      base = "Quaternion"
    elsif dim == 8
      base = "Octonion"
    elsif dim == 16
      base = "Sedenion"
    elsif dim == 32
      base = "Trigintaduonion"
    elsif dim == 64
      base = "Sexagintaquatronion"
    elsif dim == 128
      base = "Centumduodetrigintanion"
    elsif dim == 256
      base = "Ducentiquinquagintasexion"
    scalar = type
    if type.starts_with?("float") || type.starts_with?("half") || type.starts_with?("bfloat")
      scalar = "f32"
      if type.starts_with?("half")
        scalar = "f16"
      elsif type.starts_with?("bfloat")
        scalar = "bf16"
      if dim == 4
        base = "QuaternionMetal"
    [base, scalar]

  -> hyper_component_node(s)
    if s.include?(".")
      return Tungsten:AST:Decimal.new(s)
    if s.to_i().to_s() == s
      return Tungsten:AST:Int.new(parse_int_value(s), int_literal_format(s), s)
    Tungsten:AST:Var.new(s)

  # Class-body `with NAME in (type1 type2 …)` constraint clause.
  # Whitespace-delimited typename list. Registers the constraint on
  # the enclosing class def via @pending_class_constraints; returns
  # a NilLit so the no-op sits harmlessly in the body.
  -> parse_with_constraint
    expect_kw("with")
    if !(@current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE))
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected a type parameter name after `with`, got [current_desc()]")
    param_name = advance_value()
    expect_kw("in")
    expect_type(TOK_LPAREN)
    types = []
    skip_structure_whitespace()
    while @current_type != TOK_RPAREN && @current_type != TOK_EOF
      if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
        types.push(advance_value())
      else
        raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected a type name in the constraint list, got [current_desc()]")
      skip_structure_whitespace()
      if @current_type == TOK_COMMA
        advance()
        skip_structure_whitespace()
    expect_type(TOK_RPAREN)
    if @pending_class_constraints == nil
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "`with NAME in (...)` constraint only legal inside a class or trait body")
    @pending_class_constraints.push([param_name, types])
    Tungsten:AST:Nil.new()

  -> parse_var_or_call
    tok_pos = @pos
    tok_packed = @current_packed
    name = advance_value()
    nlen = name.size()

    # Prime notation: `x'` is the same-named property on the first
    # argument — `x - x'` reads "my x minus their x". Desugars to
    # `@1.x`, so it is meaningful inside `-> name/N` arity methods,
    # whose positional args bind as __arg1, __arg2, ….
    if nlen > 1 && name.ends_with?("'")
      return Tungsten:AST:Call.new(Tungsten:AST:Parg.new(1), name.slice(0, nlen - 1), [], nil, make_loc_for(tok_packed), 0)

    next_t = @current_type

    # Typed array allocation: bool[expr]
    if nlen == 4 && name == "bool" && next_t == TOK_LBRACKET
      advance()
      size_expr = parse_expression()
      expect_type(TOK_RBRACKET)
      return Tungsten:AST:TypedArrayNew.new("bool", size_expr)

    if nlen == 2 && (name == "ro" || name == "rw")
      allow_zero_arg = tok_pos == @method_sig_end_pos || tok_starts_line?(tok_pos)
      return parse_accessor_call(name, make_loc_for(tok_packed), tok_line(tok_packed), allow_zero_arg)

    if next_t == TOK_LPAREN
      advance()
      if @current_type == TOK_RPAREN
        advance()
        args = []
      else
        args = parse_arg_list(:RPAREN)
        expect_type(TOK_RPAREN)
      block = nil
      nt = @current_type
      if nt == TOK_LBRACE
        block = parse_block()
      elsif nt == TOK_ARROW
        block = parse_lambda()
      if args.size() > 0 && (name == "Σ" || name == "∫")
        args = math_fn_rewrite(name, args)
      return Tungsten:AST:Call.new(nil, name, args, block, make_loc_for(tok_packed), make_end_loc())

    if @no_bare_args || !bare_arg_start?()
      if nlen > 1 && !@in_multi_assign_target && next_t != TOK_ASSIGN && next_t != TOK_TYPE_HINT && !bound_name?(name)
        product = adjacent_product(name, make_loc_for(tok_packed))
        if product != nil
          return product
      return Tungsten:AST:Var.new(name)
    tok_ln = tok_line(tok_packed)
    if current_line() != tok_ln
      return Tungsten:AST:Var.new(name)

    tok_cl = tok_col(tok_packed)
    tok_loc = make_loc_for(tok_packed)
    result = parse_call_args_and_block(false, tok_ln, tok_cl, name)
    args = result[0]
    block = result[1]

    if args != nil || block != nil
      if args == nil
        args = []
      if args.size() > 0 && (name == "Σ" || name == "∫")
        args = math_fn_rewrite(name, args)
      return Tungsten:AST:Call.new(nil, name, args, block, tok_loc, make_end_loc())

    Tungsten:AST:Var.new(name)

  -> hash_literal_body_start?
    if @current_type != TOK_LBRACE
      return false
    t1 = peek_type(1)
    t2 = peek_type(2)
    if t1 == TOK_RBRACE
      return true
    if t1 == TOK_ID && t2 == TOK_COLON
      return true
    if t1 in (TOK_STRING TOK_SYMBOL TOK_INT TOK_NAME TOK_CONSTANT) && (t2 == TOK_COLON || t2 == T_FAT_ARROW)
      return true
    false

  -> parse_accessor_call(name, tok_loc, tok_line, allow_zero_arg)
    args = nil
    block = nil
    default_expr = nil
    has_parens = false

    if @current_type == TOK_LPAREN
      has_parens = true
      advance()
      args = parse_arg_list(:RPAREN)
      expect_type(TOK_RPAREN)
    elsif !@no_bare_args && (current_line() == tok_line) && bare_arg_start?()
      args = parse_bare_args()

    if (args != nil || has_parens || allow_zero_arg) && @current_type == TOK_LBRACE
      if hash_literal_body_start?()
        default_expr = parse_hash_literal()
      else
        block = parse_block()
        if block != nil
          # AST task #5: block_body skips kind+slab_offset_for lookup;
          # cache the Array so .size() and [0] don't re-fetch.
          blk_body = block_body(block)
          if blk_body != nil && blk_body.size() == 1
            default_expr = blk_body[0]

    if args == nil && !has_parens && block == nil && default_expr == nil
      if !allow_zero_arg
        return Tungsten:AST:Var.new(name)
      args = []

    if args == nil
      args = []

    args = math_fn_rewrite(name, args)
    call_node = Tungsten:AST:Call.new(nil, name, args, block, tok_loc, make_end_loc())
    if default_expr != nil
      call_node.default = default_expr
    call_node

  -> parse_lambda
    expect_type(TOK_ARROW)
    push_name_scope()
    params = []
    if @current_type == TOK_LPAREN
      advance()
      while @current_type != TOK_RPAREN
        if @current_type == TOK_POW
          advance()
        elsif @current_type == TOK_STAR
          advance()
          if @current_type == TOK_STAR
            advance()
        name = expect_identifier_name_value()
        bind_name(name)
        params.push(name)
        match_type?(TOK_COMMA)
      expect_type(TOK_RPAREN)
    fold_hint = nil
    if @current_type == TOK_TYPE_HINT && fold_hint_text?(current_value())
      fold_hint = current_value()
      comment_pos = fold_hint.index("#")
      if comment_pos != nil
        fold_hint = fold_hint.slice(0, comment_pos)
      fold_hint = fold_hint.strip()
      if params.size() > 0
        raise compile_error_at(:E_PARSE_FOLD_PARAMS, "`-> ## fold` cannot take parameters")
      advance()
    skip_newlines()
    body = nil
    if @current_type == TOK_INDENT
      body = parse_body()
    elsif @current_type == TOK_LBRACE
      advance()
      skip_block_whitespace()
      prev_no_multi = @no_multi_assign
      @no_multi_assign = false
      body = []
      while @current_type != TOK_RBRACE && @current_type != TOK_EOF
        body.push(parse_expression())
        skip_block_whitespace()
      @no_multi_assign = prev_no_multi
      expect_type(TOK_RBRACE)
    else
      prev_no_multi = @no_multi_assign
      @no_multi_assign = false
      body = [parse_expression(false)]
      @no_multi_assign = prev_no_multi
    pop_name_scope()
    block = Tungsten:AST:Block.new(params, body)
    if fold_hint != nil
      return Tungsten:AST:TypeAscription.new(block, fold_hint)
    block

  -> parse_call_args_and_block(allow_block_without_args = false, call_line = nil, call_col = nil, call_name = nil, paren_open = false)
    args = nil
    block = nil
    has_parens = false

    # paren_open: the caller consumed a fused name+LPAREN token
    # (BLOCK_CALL `&(`), so the arg list is already open.
    if paren_open
      has_parens = true
      args = parse_arg_list(:RPAREN)
      expect_type(TOK_RPAREN)
    elsif @current_type == TOK_LPAREN
      has_parens = true
      advance()
      args = parse_arg_list(:RPAREN)
      expect_type(TOK_RPAREN)
    elsif !@no_bare_args && (call_line == nil || current_line() == call_line) && bare_arg_start?()
      if @current_type == TOK_LBRACKET && call_col != nil && call_name != nil && current_col() <= call_col + call_name.size()
        return [args, block]
      # `myVar` / `s.myMethod` — a lowercase name immediately followed
      # (NO space) by a Capitalized run is not a call: calls take a space
      # or a paren, and uppercase ASCII is not valid inside identifiers.
      # The one adjacent join that means anything is a unit spelling
      # (`eV`, `mmHg`, `kWh`), which unit-expecting surfaces reconstruct
      # from the juxtaposition call this falls through to.
      if (@current_type == TOK_NAME || @current_type == TOK_CONSTANT) && call_col != nil && call_name != nil && current_line() == call_line && current_col() == call_col + call_name.size()
        joined_ident = call_name + current_value()
        if !known_unit_name?(joined_ident)
          raise compile_error_at(:E_LEX_INVALID_IDENTIFIER, "uppercase ASCII is not valid in identifiers: '" + joined_ident + "' — use snake_case")
      args = parse_bare_args()

    # Bare `name ->` is ambiguous with constructs like range implicit-each,
    # but dotted calls like `recv.each ->` should always be allowed.
    if args != nil || has_parens || allow_block_without_args
      if @current_type == TOK_LBRACE
        block = parse_block()
      elsif @current_type == TOK_ARROW
        block = parse_lambda()

    [args, block]

  -> parse_arg_list(terminator)
    args = []
    skip_newlines()
    prev_no_multi = @no_multi_assign
    @no_multi_assign = true
    # All call sites pass :RPAREN; we ignore the arg and check directly
    # against TOK_RPAREN. Keeps the param for now in case future callers
    # want a different terminator (e.g., TOK_RBRACKET).
    while @current_type != TOK_RPAREN
      # Block pass: &name
      if @current_type == TOK_AMPERSAND
        advance()
        args.push(Tungsten:AST:Var.new(expect_identifier_name_value()))
        if @current_type == TOK_COMMA
          advance()
          skip_spaces()
          skip_newlines()
        else
          skip_newlines()
          break
        next
      # Splat / kwargs splat: *name or **name → pass through as expression.
      if @current_type == TOK_POW
        advance()
        args.push(parse_expression())
        if @current_type == TOK_COMMA
          advance()
          skip_spaces()
          skip_newlines()
        else
          skip_newlines()
          break
        next
      if @current_type == TOK_STAR
        advance()
        if @current_type == TOK_STAR
          advance()
        args.push(parse_expression())
        if @current_type == TOK_COMMA
          advance()
          skip_spaces()
          skip_newlines()
        else
          skip_newlines()
          break
        next
      # Keyword arg: name: value → collected into a hash literal
      if keyword_label_token?()
        entries = []
        while keyword_label_token?()
          key_value = advance_value()
          advance()  # consume ':'
          val = parse_expression()
          entries.push([Tungsten:AST:Symbol.new(key_value), val])
          if @current_type == TOK_COMMA
            advance()
            skip_spaces()
            skip_newlines()
          else
            break
        kwh = Tungsten:AST:HashLiteral.new(entries)
        kwh.from_kwargs = true
        args.push(kwh)
      else
        arg = parse_expression()
        if @current_type == T_FAT_ARROW
          advance()
          val = parse_expression()
          arg = Tungsten:AST:HashLiteral.new([[arg, val]])
        args.push(arg)
        if @current_type == TOK_COMMA
          advance()
          skip_spaces()
          skip_newlines()
        else
          skip_newlines()
          break
    @no_multi_assign = prev_no_multi
    args

  -> bare_arg_start?
    t = @current_type
    if (t >= 55 && t != TOK_BANG && t != TOK_BLOCK_CALL && t != TOK_CONSTANT) || t == TOK_NEWLINE || t == TOK_RPAREN || t == TOK_DEDENT || t == TOK_AND || t == TOK_OR
      return false
    if t == TOK_ID
      return !is_keyword?(current_value())
    if t in (TOK_INT TOK_FLOAT TOK_STRING TOK_STRING_INTERP TOK_REGEX TOK_REGEX_CAPTURE TOK_SYMBOL TOK_NAME TOK_CONSTANT TOK_IVAR TOK_BANG TOK_LPAREN TOK_LBRACKET TOK_BLOCK_CALL)
      return true
    if t == TOK_KEYWORD && current_value() == "with"
      return true
    false

  -> parse_bare_args
    args = []
    prev_no_multi = @no_multi_assign
    @no_multi_assign = true
    if keyword_label_token?()
      entries = []
      while keyword_label_token?()
        key_value = advance_value()
        advance()
        val = parse_assignment()
        entries.push([Tungsten:AST:Symbol.new(key_value), val])
        if @current_type == TOK_COMMA
          advance()
          skip_spaces()
        else
          break
      kwh = Tungsten:AST:HashLiteral.new(entries)
      kwh.from_kwargs = true
      args.push(kwh)
      @no_multi_assign = prev_no_multi
      return args

    arg = parse_assignment()
    if @current_type == T_FAT_ARROW
      advance()
      val = parse_assignment()
      arg = Tungsten:AST:HashLiteral.new([[arg, val]])
    args.push(arg)
    while @current_type == TOK_COMMA
      advance()
      skip_spaces()
      if keyword_label_token?()
        entries = []
        while keyword_label_token?()
          key_value = advance_value()
          advance()
          val = parse_assignment()
          entries.push([Tungsten:AST:Symbol.new(key_value), val])
          if @current_type == TOK_COMMA
            advance()
            skip_spaces()
          else
            break
        kwh = Tungsten:AST:HashLiteral.new(entries)
        kwh.from_kwargs = true
        args.push(kwh)
        @no_multi_assign = prev_no_multi
        return args
      arg = parse_assignment()
      if @current_type == T_FAT_ARROW
        advance()
        val = parse_assignment()
        arg = Tungsten:AST:HashLiteral.new([[arg, val]])
      args.push(arg)
    @no_multi_assign = prev_no_multi
    args

  -> parse_block
    if @current_type != TOK_LBRACE
      return nil
    advance()
    params = []
    push_name_scope()

    if @current_type == TOK_PIPE
      advance()
      while @current_type != TOK_PIPE
        name = expect_identifier_name_value()
        bind_name(name)
        params.push(name)
        match_type?(TOK_COMMA)
      expect_type(TOK_PIPE)

    skip_block_whitespace()
    prev_no_multi = @no_multi_assign
    @no_multi_assign = false
    body = []
    while @current_type != TOK_RBRACE && @current_type != TOK_EOF
      body.push(parse_expression())
      skip_block_whitespace()
    @no_multi_assign = prev_no_multi
    expect_type(TOK_RBRACE)
    pop_name_scope()
    Tungsten:AST:Block.new(params, body)

  -> parse_array_literal
    expect_type(TOK_LBRACKET)
    skip_structure_whitespace()
    prev_no_multi = @no_multi_assign
    @no_multi_assign = true
    elements = []

    while @current_type != TOK_RBRACKET
      elem = parse_expression()
      # Per-element type ascription: `[1 ## T, 0 ## T, …]`. parse_expression
      # stops before a `## TYPE` postfix (only assignment / ternary / call-arg
      # contexts consume it), so absorb it here and pin it on the element.
      # Monomorphization rewrites the `T` to a concrete type, then lower_array
      # coerces a float-typed integer literal into a real float element — the
      # matrix `.identity` / `.zero` bodies and any `[N ## T, …]` rely on this.
      if @current_type == TOK_TYPE_HINT
        hint = current_value()
        comment_pos = hint.index("#")
        if comment_pos != nil
          hint = hint.slice(0, comment_pos)
        validate_type_hint_spelling(hint)
        elem = Tungsten:AST:TypeAscription.new(elem, hint.strip())
        advance()
      elements.push(elem)
      if @current_type == TOK_COMMA
        advance()
        skip_structure_whitespace()
      else
        skip_structure_whitespace()
        break

    @no_multi_assign = prev_no_multi
    expect_type(TOK_RBRACKET)
    Tungsten:AST:Array.new(elements)

  -> skip_structure_whitespace
    while @current_type in (TOK_NEWLINE TOK_SEMICOLON TOK_INDENT TOK_DEDENT)
      advance()

  -> parse_hash_literal
    expect_type(TOK_LBRACE)
    skip_structure_whitespace()
    prev_no_multi = @no_multi_assign
    @no_multi_assign = true
    entries = []

    while @current_type != TOK_RBRACE
      # Hash-key sigil shadowing fix — type-name tokens (`u8`, `f32`,
      # `i64`, etc.) followed by `:` parse as symbol keys here, matching the
      # shorthand for `:ID:`. Without this, `{f16: buf}` and `{u8: count}` would
      # fall into parse_expression for the key, where `f16` / `u8` start a
      # typed-array constructor instead of resolving as a symbol literal.
      if (@current_type == TOK_ID || @current_type == TOK_TYPE || at_kw?("with")) && peek_type() == TOK_COLON
        key_value = advance_value()
        advance()  # consume ':'
        # Shorthand {key:} means {key: key} — value is same as key name
        if @current_type in (TOK_COMMA TOK_RBRACE TOK_NEWLINE TOK_DEDENT)
          entries.push([Tungsten:AST:Symbol.new(key_value), Tungsten:AST:Var.new(key_value)])
        else
          value = parse_expression()
          entries.push([Tungsten:AST:Symbol.new(key_value), value])
      else
        key = parse_expression(false)
        if @current_type == T_FAT_ARROW
          advance()
        else
          expect_type(TOK_COLON)
        value = parse_expression()
        entries.push([key, value])
      if @current_type == TOK_COMMA
        advance()
        skip_structure_whitespace()
      else
        skip_structure_whitespace()
        break

    @no_multi_assign = prev_no_multi
    expect_type(TOK_RBRACE)
    Tungsten:AST:HashLiteral.new(entries)

  -> parse_string_interp
    raw_parts = current_value()
    parts = []
    i = 0
    while i < raw_parts.size()
      part = raw_parts[i]
      if part[0] == :str
        parts.push([:str, part[1]])
      else
        expr_source = part[1]
        from = part[2]
        expr_lexer = Lexer.new(expr_source, @file, @line_at[from], @col_at[from])
        expr_count = expr_lexer.tokenize()
        expr_parser = Parser.new(expr_count, expr_lexer.packed_tokens, expr_source, expr_lexer.values, expr_lexer.line_at, expr_lexer.col_at, @file, @file_id, @file_offset + from).set_chars(expr_lexer.chars)
        expr_parser.inherit_names(@bound_names)
        expr_parser.forbid_ad_hoc_units()
        expr_parser.skip_newlines()
        expr_ast = expr_parser.parse_expression()
        # Keep the outer string current so the error points into the source file.
        expr_parser.skip_spaces()
        expr_parser.skip_newlines()
        if !expr_parser.at_type?(TOK_EOF)
          raise compile_error_at(:E_PARSE_UNEXPECTED_TOKEN, "Expected one expression in string interpolation, got trailing [expr_parser.current_desc()] in \[[expr_source]]")
        parts.push([:expr, expr_ast])
      i += 1
    advance()
    Tungsten:AST:StringInterp.new(parts)

  -> parse_int_value(str)
    slen = str.size()
    if slen == 1
      return str.to_i()
    if slen >= 2 && str[0] == "0"
      c1 = str[1]
      if c1 == "x" || c1 == "X"
        return parse_hex_int(str)
      if c1 == "b" || c1 == "B"
        return parse_bin_int(str)
      if c1 == "o" || c1 == "O"
        return parse_oct_int(str)
    # Decimal — remove underscores and convert
    clean = str
    if clean.index("_") != nil
      clean = clean.replace("_", "")
    if clean.size() <= 18
      return clean.to_i()
    result = 0
    i = 0
    while i < clean.size()
      result = result * 10 + clean[i].to_i()
      i += 1
    result

  -> hex_digit_value(ch)
    if ch >= "0" && ch <= "9"
      return ch.to_i()
    if ch in ("a" "A")
      return 10
    if ch in ("b" "B")
      return 11
    if ch in ("c" "C")
      return 12
    if ch in ("d" "D")
      return 13
    if ch in ("e" "E")
      return 14
    if ch in ("f" "F")
      return 15
    0

  -> parse_hex_int(str)
    digits = str.slice(2, str.size() - 2).replace("_", "")
    result = 0
    i = 0
    while i < digits.size()
      result = result * 16 + hex_digit_value(digits[i])
      i += 1
    result

  -> parse_wvalue_value(str)
    digits = str.slice(3, str.size() - 3)
    result = 0
    i = 0
    while i < digits.size()
      result = result * 16 + hex_digit_value(digits[i])
      i += 1
    result

  # Accumulate the digit through hex_digit_value (same as parse_hex_int)
  # rather than a bare `to_i`/`+= 1`: its boxed return keeps `result` off the
  # native-i64 path, so the accumulator promotes to BigInt above 2^63 instead
  # of wrapping (parity with hex; lets >2^63 binary/octal literals be exact).
  -> parse_bin_int(str)
    digits = str.slice(2, str.size() - 2).replace("_", "")
    result = 0
    i = 0
    while i < digits.size()
      result = result * 2 + hex_digit_value(digits[i])
      i += 1
    result

  -> parse_oct_int(str)
    digits = str.slice(2, str.size() - 2).replace("_", "")
    result = 0
    i = 0
    while i < digits.size()
      result = result * 8 + hex_digit_value(digits[i])
      i += 1
    result

  # -- Platform guard parsing --
  #
  # Grammar:
  #   on_guard       := 'on' target_or (with_clause)* INDENT body DEDENT
  #   target_or      := target_and ('||' target_and)*
  #   target_and     := target_not ('&&' target_not)*
  #   target_not     := '!' target_not | target_primary
  #   target_primary := ID | '(' target_or ')'
  #   with_clause    := 'with' ID

  -> parse_on_guard
    expect_kw("on")
    predicate = parse_target_or()
    capabilities = []
    while at_kw?("with")
      advance()
      capabilities.push(expect_type_value(TOK_ID))
    skip_newlines()
    body = parse_body()
    Tungsten:AST:OnGuard.new(predicate, capabilities, body)

  -> parse_target_or
    left = parse_target_and()
    while @current_type == TOK_OR
      advance()
      left = Tungsten:AST:TargetOr.new(left, parse_target_and())
    left

  -> parse_target_and
    left = parse_target_not()
    while @current_type == TOK_AND
      advance()
      left = Tungsten:AST:TargetAnd.new(left, parse_target_not())
    left

  -> parse_target_not
    if @current_type == TOK_BANG
      advance()
      return Tungsten:AST:TargetNot.new(parse_target_not())
    parse_target_primary()

  -> parse_target_primary
    if @current_type == TOK_LPAREN
      advance()
      expr = parse_target_or()
      expect_type(TOK_RPAREN)
      return expr
    name = expect_type_value(TOK_ID)
    Tungsten:AST:TargetDesignator.new(name)
