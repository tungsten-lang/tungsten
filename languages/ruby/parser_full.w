# tungsten/languages/ruby/parser_full.w — Complete Ruby 3.4 / 4.0 Parser
# emitting RbNode AST mapped directly to Tungsten's KIND_* AST vocabulary.

use ast
use lexer_full

+ RbParser
  -> new(@toks, @frozen_strings = false, @filename = "(eval)", @end_data = nil, initial_locals = nil, @symbols = nil, method_scope = false)
    @locals = initial_locals.is_a?(Hash) ? initial_locals : {}
    if initial_locals.is_a?(Array)
      initial_locals.each ->(nm) @locals[nm] = true
    @i = 0
    @n = @toks.size
    @is_stream = @toks.is_a?(RbTokenStream)
    @source_encoding = @is_stream ? @toks.source_encoding : nil
    @in_arg_list = false
    @in_hash_key = false
    @in_case_subj = false
    @in_multi_lhs = false
    @in_block_params = false
    @no_do_block = false
    @no_brace_block = false
    @can_jump = false
    @pending_jump = nil
    @in_defined = false
    @statement_depth = 0
    @method_depth = method_scope ? 1 : 0
    @return_context = method_scope ? :method : :file
    @in_rescue = false
    @in_method_definition = false
    @shadowed = {}
    @numbered_child = false
    @explicit_params = false
    @warnings = []
    if @is_stream && @toks.late_frozen != nil
      @toks.late_frozen.each ->(ln)
        msg = @filename + ":" + ln.to_s + ": warning: 'frozen_string_literal' is ignored after any tokens"
        @warnings.push([msg])

  -> space_before?(idx = nil)
    return false if !@is_stream
    @toks.space_before?(idx == nil ? @i : idx)

  -> cur
    @i < @n ? @toks[@i] : @toks[@n - 1]

  -> peek(off = 1)
    k = @i + off
    k < @n ? @toks[k] : @toks[@n - 1]

  -> adv
    t = cur()
    if t.type == :symbol || t.type == :label
      symbol_encoding(t.val, literal_encoding(t), t.line)
    @i += 1 if @i < @n - 1
    t

  -> at?(tp)
    if @is_stream
      id = RB_SYM_TO_ID[tp]
      return id != nil && @toks.id_at(@i) == id
    cur().type == tp

  -> at_op?(s)
    if @is_stream
      return @toks.id_at(@i) == RB_T_OP && @toks.raw_slice(@i) == s
    cur().type == :op && cur().val == s

  -> skip_nl
    if @is_stream
      while @i < @n - 1 && @toks.id_at(@i) == RB_T_NL
        @i += 1
      return nil
    while cur().type == :nl
      adv()

  -> skip_seps
    if @is_stream
      while @i < @n - 1
        id = @toks.id_at(@i)
        break if id != RB_T_NL && id != RB_T_SEMI
        @i += 1
      return nil
    while cur().type == :nl || cur().type == :semi
      adv()

  -> expect(tp)
    t = cur()
    raise "Ruby SyntaxError line " + t.line.to_s + ": expected " + tp.to_s + ", got " + t.type.to_s + " (" + t.val.to_s + ")" if t.type != tp
    adv()

  -> validate_jumps
    if @pending_jump != nil
      raise "Ruby SyntaxError line " + @pending_jump.line.to_s + ": Invalid " + @pending_jump.val.to_s

  -> parse_program
    stmts = parse_stmts([:eof])
    validate_jumps()
    RbNode.new(:program, stmts, @frozen_strings, @end_data, @warnings, 1)

  -> parse_stmts(stops)
    @statement_depth += 1
    out = []
    skip_seps()
    while !at?(:eof) && !stops.include?(cur().type)
      stmt = parse_stmt()
      stmt.filename = @filename if stmt.is_a?(RbNode) && stmt.filename == nil
      if out.size > 0 && out.last.is_a?(RbNode) && out.last.kind == :defined
        @warnings.push([@filename + ":" + out.last.line.to_s + ": warning: possibly useless use of defined? in void context"])
      out.push(stmt)
      skip_seps()
    @statement_depth -= 1
    out

  -> parse_stmt
    t = cur()
    if t.type == :kw_in || t.type == :kw_when
      raise "Ruby SyntaxError line " + t.line.to_s + ": syntax error, unexpected `" + t.val.to_s + "'"
    # A trailing while/until can still supply the jump destination.
    previous_jump = @pending_jump
    if t.type == :kw_alias
      adv()
      a = parse_alias_name()
      b = parse_alias_name()
      expr = RbNode.new(:alias, a, b, nil, nil, t.line)
    elsif t.type == :kw_undef
      adv()
      names = [parse_alias_name()]
      while at?(:comma)
        adv()
        names.push(parse_alias_name())
      expr = RbNode.new(:undef, names, nil, nil, nil, t.line)
    else
      expr = parse_expr()
    # Check statement modifiers: expr if/unless/while/until/rescue cond
    while true
      m = cur()
      if m.type == :kw_if
        adv()
        skip_nl()
        c = condition()
        expr = RbNode.new(:if, c, [expr], nil, nil, m.line)
      elsif m.type == :kw_unless
        adv()
        skip_nl()
        c = condition()
        expr = RbNode.new(:if, RbNode.new(:not, c, nil, nil, nil, m.line), [expr], nil, nil, m.line)
      elsif m.type == :kw_while
        @pending_jump = previous_jump
        adv()
        skip_nl()
        c = parse_expr()
        expr = RbNode.new(:while, c, [expr], false, t.type == :kw_begin && expr.kind == :begin, m.line)
      elsif m.type == :kw_until
        @pending_jump = previous_jump
        adv()
        skip_nl()
        c = parse_expr()
        expr = RbNode.new(:while, c, [expr], true, t.type == :kw_begin && expr.kind == :begin, m.line)
      elsif m.type == :kw_rescue
        adv()
        skip_nl()
        # A modifier on an assignment protects its RHS. Its fallback
        # must also be an expression, while a rescued statement can take
        # a bare command (1 rescue puts 2).
        grouped = at?(:lparen)
        fb = parse_expr()
        if !grouped && (expr.kind == :assign || expr.kind == :compound_assign || expr.kind == :multi_assign) && (fb.kind == :call || fb.kind == :safe_nav) && fb.d == :command
          raise "Ruby SyntaxError: unexpected command after rescue"
        raise "Ruby SyntaxError: unexpected token after rescue expression" if !at_stmt_end?
        # Rescue protects the value being assigned, including the RHS of
        # an operator assignment. The write itself still takes place.
        handler = [[[], nil, [fb]]]
        if expr.kind == :assign || expr.kind == :multi_assign
          expr.b = RbNode.new(:begin, [expr.b], handler, nil, nil, m.line)
        elsif expr.kind == :compound_assign
          expr.c = RbNode.new(:begin, [expr.c], handler, nil, nil, m.line)
        else
          expr = RbNode.new(:begin, [expr], handler, nil, nil, m.line)
      else
        break
    expr

  -> parse_alias_name
    t = cur()
    if t.type == :symbol
      adv()
      return t.val
    if t.type == :dsym
      adv()
      return build_dstr_node(t.val, t.line, false)
    if t.type == :lbrack && peek().type == :rbrack
      adv(); adv()
      if at?(:assign) && cur().val == "=" && !space_before?()
        adv()
        return "[]="
      return "[]"
    if t.type == :ident || t.type == :const || t.type == :gvar || t.type == :op
      adv()
      nm = t.val.to_s
      if (nm == "-" || nm == "+" || nm == "~" || nm == "!") && at?(:ivar) && cur().val == "@"
        adv()
        nm = nm + "@"
      elsif t.type == :ident && at?(:assign) && cur().val == "=" && !space_before?()
        adv()
        nm = nm + "="
      return nm
    if @is_stream && @toks.id_at(@i) >= 50
      adv()
      return t.val.to_s
    raise "Ruby SyntaxError line " + t.line.to_s + ": invalid alias name " + t.val.to_s

  # Precedence levels:
  # 1. `and` / `or` / `not`
  # 2. assignment (`=`, `+=`, `||=`, ..., multi-assign `a, b = ...`)
  # 3. ternary `? :`
  # 4. ranges `..`, `...`
  # 5. `||`
  # 6. `&&`
  # 7. `==`, `!=`, `===`, `<=>`, `=~`, `!~`
  # 8. `<`, `<=`, `>`, `>=`
  # 9. `|`, `^`
  # 10. `&`
  # 11. `<<`, `>>`
  # 12. `+`, `-`
  # 13. `*`, `/`, `%`
  # 14. unary `-`, `+`, `~`, `!`
  # 15. `**` (right-associative)
  # 16. postfix (`.`, `&.`, `::`, `[]`, `()`, blocks)

  -> parse_expr
    e = parse_not_low()
    while cur().type == :kw_and || cur().type == :kw_or
      op = adv()
      require_value(e)
      skip_nl()
      r = parse_not_low()
      e = RbNode.new(op.type == :kw_and ? :and : :or, e, r, nil, nil, op.line)
    e

  -> void_expression?(expr)
    if expr.is_a?(Array)
      return expr.size > 0 && void_expression?(expr.last)
    return false if expr == nil
    if expr.kind == :if
      return void_expression?(expr.b) && void_expression?(expr.c)
    expr.kind == :break || expr.kind == :return || expr.kind == :next || expr.kind == :redo || expr.kind == :retry

  -> require_value(expr)
    raise "Ruby SyntaxError line " + expr.line.to_s + ": void value expression" if void_expression?(expr)

  -> parse_not_low
    if at?(:kw_not)
      t = adv()
      if at?(:lparen) && !space_before?()
        adv()
        value = at?(:rparen) ? RbNode.new(:nil) : parse_expr()
        expect(:rparen)
        return parse_postfix(RbNode.new(:not, value, nil, nil, nil, t.line))
      return RbNode.new(:not, parse_not_low(), nil, nil, nil, t.line)
    parse_assign()

  -> assignable?(n)
    n != nil && (n.kind == :var || n.kind == :ivar || n.kind == :cvar || n.kind == :gvar || n.kind == :const_ref || n.kind == :const_path || n.kind == :index || n.kind == :call || n.kind == :safe_nav || n.kind == :splat || n.kind == :mlhs_group)

  -> parse_mlhs_item(allow_expr_fallback = true)
    if at_op?("*")
      st = adv()
      if at?(:comma) || at?(:rparen) || (at?(:assign) && cur().val == "=") || at?(:kw_in)
        return RbNode.new(:splat, nil, nil, nil, nil, st.line)
      return RbNode.new(:splat, parse_ternary(), nil, nil, nil, st.line)
    if at?(:lparen)
      # Try grouped MLHS `(a, b)`; if not a valid grouped target (e.g. `(expr; obj).a`), rewind!
      save_p = @i
      lp = adv()
      items = []
      skip_nl()
      ok_p = true
      while !at?(:eof) && !at?(:rparen)
        nt = cur().type
        if !(nt == :ident || nt == :ivar || nt == :cvar || nt == :gvar || nt == :const || nt == :kw_self || nt == :lparen || (nt == :op && cur().val == "*"))
          ok_p = false
          break
        it = parse_mlhs_item(nt == :lparen)
        if it == nil || !assignable?(it)
          ok_p = false
          break
        items.push(it)
        if at?(:comma)
          adv()
          skip_nl()
        else
          break
      if ok_p && at?(:rparen)
        adv()
        if !at?(:dot) && !at?(:safe_dot) && !at?(:lbrack)
          return RbNode.new(:mlhs_group, items, nil, nil, nil, lp.line)
      @i = save_p
      return nil if !allow_expr_fallback
    parse_ternary()

  # Bare names are resolved as the parser encounters assignments. An earlier
  # reference cannot be captured retroactively by a later local of that name.
  -> bare_name(name, line)
    node = RbNode.new(:var, name, nil, nil, nil, line, @filename)
    if @locals[name] != true
      @locals[name] = [] if !@locals.has_key?(name)
      @locals[name].push(node)
    node

  # Mark the entire left hand side before resolving earlier bare reads.
  # The same name can occur several times, including in nested groups.
  -> validate_index_assignment(args, line)
    if args[2] != nil
      raise "Ruby SyntaxError line " + line.to_s + ": block arg given in index assignment"
    if args[1].size > 0
      raise "Ruby SyntaxError line " + line.to_s + ": keyword arg given in index assignment"

  -> mark_targets(t)
    return nil if t == nil
    if t.is_a?(Array)
      t.each ->(item) mark_targets(item)
    elsif t.kind == :splat || t.kind == :mlhs_group
      mark_targets(t.a)
    elsif @in_method_definition && (t.kind == :const_ref || t.kind == :const_path)
      raise "Ruby SyntaxError line " + t.line.to_s + ": dynamic constant assignment"
    elsif t.kind == :gvar && rb_capture_variable?(t.a)
      raise "Ruby SyntaxError line " + t.line.to_s + ": Can't set variable " + t.a
    elsif t.kind == :call && t.b == "[]"
      validate_index_assignment(t.c, t.line)
    elsif t.kind == :var
      if rb_numbered_param?(t.a)
        raise "Ruby SyntaxError line " + t.line.to_s + ": " + t.a + " is reserved for numbered parameter"
      t.d = :declaration if @locals[t.a] != true

  -> declare_target(t)
    mark_targets(t)
    resolve_targets(t)

  -> resolve_targets(t)
    return nil if t == nil
    if t.is_a?(Array)
      t.each ->(item) resolve_targets(item)
    elsif t.kind == :splat || t.kind == :mlhs_group
      resolve_targets(t.a)
    elsif t.kind == :var
      nm = t.a
      reads = @locals[nm]
      # Block scope depends on declarations at the point of definition. A
      # later local in the enclosing scope must not capture this assignment.
      if reads != nil && reads != true
        reads.each ->(use_node)
          if use_node.d != :declaration
            use_node.kind = :call
            use_node.a = nil
            use_node.b = nm
            use_node.c = [[], [], nil, nil]
      @locals[nm] = true

  -> parameter_name(seen, name, line)
    if seen.has_key?(name) && !name.starts_with?("_")
      raise "Ruby SyntaxError line " + line.to_s + ": duplicated argument name"
    seen[name] = true
    @locals[name] = true

  -> declare_group(seen, nodes)
    nodes.each ->(node)
      if node.kind == :mlhs_group
        declare_group(seen, node.a)
      else
        item = node.kind == :splat ? node.a : node
        if item != nil
          item.d = :declaration
          parameter_name(seen, item.a, item.line)

  -> parse_scope(params, nested, stop, line, endless = false, explicit = false, singleton = false)
    outer_return = @return_context
    outer_rescue = @in_rescue
    @in_rescue = false
    @return_context = nested ? :block : (@method_depth > 0 ? :method : :class) if !singleton
    outer_numbered = @numbered_child
    @numbered_child = false
    outer_shadowed = @shadowed
    @shadowed = nested ? outer_shadowed.dup() : {}
    outer_jump = @pending_jump
    outer_can_jump = @can_jump
    @pending_jump = nil
    @can_jump = nested
    outer = @locals
    outer_do = @no_do_block
    outer_args = @in_arg_list
    outer_mlhs = @in_multi_lhs
    outer_hash = @in_hash_key
    @in_arg_list = false
    @in_multi_lhs = false
    @in_hash_key = false
    @no_do_block = false
    @locals = {}
    if nested
      outer.each ->(nm, seen)
        @locals[nm] = true if seen == true
    seen_params = {}
    params.each ->(p)
      if p[1].is_a?(String)
        if nested && outer[p[1]] == true && (p[1] == "*" || p[1] == "**" || p[1] == "&")
          @shadowed[p[1]] = true
        parameter_name(seen_params, p[1], line)
      elsif p[0] == :destruct
        declare_group(seen_params, p[1])
    body = nil
    if endless
      body = [parse_stmt()]
    elsif stop == :rbrace
      body = parse_stmts([:rbrace])
    else
      body = parse_body_with_rescue(line, stop)
    if nested
      # The largest numbered parameter determines the arity. Only
      # multi-parameter blocks destructure a sole Array argument.
      highest = 0
      @locals.each ->(nm, seen)
        if seen != true && rb_numbered_param?(nm)
          digit = nm.byte_at(1) - 48
          highest = digit if digit > highest
      if highest > 0
        if params.size != 0 || explicit
          raise "Ruby SyntaxError line " + line.to_s + ": ordinary parameter is defined"
        if @numbered_child
          raise "Ruby SyntaxError line " + line.to_s + ": numbered parameter is already used in inner block"
        @numbered_child = true
        i = 1
        while i <= highest
          name = "_" + i.to_s
          params.push([:req, name, nil])
          @locals[name] = true
          i += 1
      @locals.each ->(nm, seen)
        if seen != true && outer[nm] != true
          outer[nm] = [] if !outer.has_key?(nm)
          seen.each ->(node) outer[nm].push(node)
    validate_jumps()
    @can_jump = outer_can_jump
    @return_context = outer_return
    @in_rescue = outer_rescue
    @numbered_child = outer_numbered || (nested && @numbered_child)
    @shadowed = outer_shadowed
    @pending_jump = outer_jump
    @locals = outer
    @no_do_block = outer_do
    @in_arg_list = outer_args
    @in_multi_lhs = outer_mlhs
    @in_hash_key = outer_hash
    body

  -> parse_assign
    # Handle return / break / next with optional value(s)
    t = cur()
    if !@can_jump && !@in_defined && (t.type == :kw_break || t.type == :kw_next || t.type == :kw_redo)
      @pending_jump = t
    if t.type == :kw_return || t.type == :kw_break || t.type == :kw_next
      adv()
      k = t.type == :kw_return ? :return : (t.type == :kw_break ? :break : :next)
      val = nil
      if !at_stmt_end?()
        vals = [parse_assign()]
        while at?(:comma)
          adv()
          skip_nl()
          vals.push(parse_assign())
        val = vals.size == 1 ? vals[0] : RbNode.new(:array, vals, nil, nil, nil, t.line)
      if k == :return
        raise "Ruby SyntaxError line " + t.line.to_s + ": Invalid return in class/module body" if @return_context == :class
        if @return_context == :file && val != nil
          @warnings.push(@filename + ":" + t.line.to_s + ": warning: argument of top-level return is ignored")
      return RbNode.new(k, val, nil, nil, nil, t.line)
    if t.type == :kw_redo
      adv()
      return RbNode.new(:redo, nil, nil, nil, nil, t.line)
    if t.type == :kw_retry
      raise "Ruby SyntaxError line " + t.line.to_s + ": Invalid retry" if !@in_rescue && !@in_defined
      adv()
      return RbNode.new(:retry, nil, nil, nil, nil, t.line)

    # Check grouped multi-assign LHS `((a, b), c), d = rhs`
    if at?(:lparen) && !@in_arg_list && !@in_multi_lhs
      pt = peek().type
      if pt == :ident || pt == :ivar || pt == :cvar || pt == :gvar || pt == :const || pt == :kw_self || pt == :lparen || (pt == :op && peek().val == "*")
        save_g = @i
        prev_m = @in_multi_lhs
        @in_multi_lhs = true
        first_g = parse_mlhs_item(false)
        if first_g != nil && first_g.kind == :mlhs_group && (at?(:comma) || (at?(:assign) && cur().val == "="))
          lhs_g = at?(:comma) ? [first_g] : first_g.a
          ok_g = true
          while at?(:comma)
            adv()
            skip_nl()
            break if at?(:assign) && cur().val == "="
            ni = parse_mlhs_item()
            if !assignable?(ni)
              ok_g = false
              break
            lhs_g.push(ni)
          @in_multi_lhs = prev_m
          if ok_g && at?(:assign) && cur().val == "="
            declare_target(lhs_g)
            eq = adv()
            skip_nl()
            rhs = [parse_assign()]
            while at?(:comma)
              adv()
              skip_nl()
              rhs.push(parse_assign())
            rhs_node = rhs.size == 1 ? rhs[0] : RbNode.new(:array, rhs, nil, nil, nil, eq.line)
            return RbNode.new(:multi_assign, lhs_g, rhs_node, nil, nil, eq.line)
        @in_multi_lhs = prev_m
        @i = save_g

    # Check splat LHS: `*a, b = ...` or `* = 1`
    left = nil
    if at_op?("*")
      st = adv()
      if at?(:comma) || (at?(:assign) && cur().val == "=")
        left = RbNode.new(:splat, nil, nil, nil, nil, st.line)
      else
        # Let the outer assignment consume = after the entire target.
        was_multi = @in_multi_lhs
        @in_multi_lhs = true
        item = parse_ternary()
        @in_multi_lhs = was_multi
        left = RbNode.new(:splat, item, nil, nil, nil, st.line)
    else
      left = parse_ternary()

    # Check Ruby 3.0-4.0 one-line pattern match: `expr in pat` or `expr => pat`
    if at?(:kw_in) && !@in_case_subj
      it = adv()
      skip_nl()
      pat = parse_top_pattern(@in_arg_list)
      return RbNode.new(:pat_test, left, pat, false, nil, it.line)
    if at?(:arrow) && !@in_hash_key && !@in_arg_list && (assignable?(left) == false || peek().type != :nl)
      at_t = adv()
      skip_nl()
      pat = parse_top_pattern(@in_arg_list)
      return RbNode.new(:pat_test, left, pat, true, nil, at_t.line)

    # Check multi-assignment `a, b, *c = rhs` (including `gc_stress, GC.stress = ...` and `ENV["a"], ENV["b"] = ...`)
    if at?(:comma) && assignable?(left) && !@in_arg_list
      save = @i
      prev_mlhs = @in_multi_lhs
      @in_multi_lhs = true
      lhs = [left]
      ok_multi = true
      while at?(:comma)
        adv()
        skip_nl()
        if at?(:assign) && cur().val == "="
          break
        nxt = parse_mlhs_item()
        if !assignable?(nxt)
          ok_multi = false
          break
        lhs.push(nxt)
      @in_multi_lhs = prev_mlhs
      if ok_multi && at?(:assign) && cur().val == "="
        declare_target(lhs)
        eq = adv()
        skip_nl()
        rhs = [parse_assign()]
        while at?(:comma)
          adv()
          skip_nl()
          rhs.push(parse_assign())
        rhs_node = rhs.size == 1 ? rhs[0] : RbNode.new(:array, rhs, nil, nil, nil, eq.line)
        return RbNode.new(:multi_assign, lhs, rhs_node, nil, nil, eq.line)
      @i = save

    return parse_assignment_rhs(left) if at?(:assign)
    left

  -> parse_assignment_rhs(left)
    if !assignable?(left)
      prefix = "Ruby SyntaxError line " + cur().line.to_s + ": "
      raise prefix + "Can't change the value of self" if left.kind == :self
      raise prefix + "Can't assign to nil" if left.kind == :nil
      raise prefix + "Can't assign to " + left.a.to_s if left.kind == :bool
      raise prefix + "invalid assignment target"
    declare_target(left)
    op = adv()
    skip_nl()
    rhs = parse_assign()
    require_value(rhs)
    # Allow `a = 1, 2, 3` (array RHS) at statement level
    if op.val == "=" && at?(:comma) && !@in_arg_list
      arr = [rhs]
      while at?(:comma)
        adv()
        skip_nl()
        arr.push(parse_assign())
      rhs = RbNode.new(:array, arr, nil, nil, nil, op.line)
    if op.val == "="
      return RbNode.new(:assign, left, rhs, nil, nil, op.line)
    return RbNode.new(:compound_assign, op.val, left, rhs, nil, op.line)

  -> at_stmt_end?
    t = cur().type
    t == :eof || t == :nl || t == :semi || t == :colon || t == :kw_end || t == :kw_else || t == :kw_elsif ||
      t == :kw_when || t == :kw_rescue || t == :kw_ensure || t == :kw_if || t == :kw_unless ||
      t == :kw_while || t == :kw_until || t == :rparen || t == :rbrack || t == :rbrace || t == :kw_do

  -> parse_ternary
    cond = parse_range()
    if at?(:qmark)
      qt = adv()
      skip_nl()
      then_e = parse_assign()
      skip_nl()
      expect(:colon)
      skip_nl()
      else_e = parse_assign()
      return RbNode.new(:if, cond, [then_e], [else_e], nil, qt.line)
    cond

  -> parse_range
    # Beginless range `..5` or `...5`
    if at?(:dot2) || at?(:dot3)
      t = adv()
      excl = t.type == :dot3
      hi = at_stmt_end?() || at?(:rparen) || at?(:rbrack) || at?(:comma) ? nil : parse_or()
      raise "Ruby SyntaxError line " + cur().line.to_s + ": unexpected range operator" if at?(:dot2) || at?(:dot3)
      return RbNode.new(:range, nil, hi, excl, nil, t.line)
    lo = parse_or()
    if at?(:dot2) || at?(:dot3)
      t = adv()
      excl = t.type == :dot3
      hi = at_stmt_end?() || at?(:rparen) || at?(:rbrack) || at?(:rbrace) || at?(:comma) ? nil : parse_or()
      raise "Ruby SyntaxError line " + cur().line.to_s + ": unexpected range operator" if at?(:dot2) || at?(:dot3)
      return RbNode.new(:range, lo, hi, excl, nil, t.line)
    lo

  -> parse_or
    l = parse_and()
    while at_op?("||")
      t = adv()
      skip_nl()
      l = RbNode.new(:or, l, parse_and(), nil, nil, t.line)
    l

  -> parse_and
    l = parse_eq()
    while at_op?("&&")
      t = adv()
      skip_nl()
      l = RbNode.new(:and, l, parse_eq(), nil, nil, t.line)
    l

  -> parse_eq
    l = parse_rel()
    compared = false
    while cur().type == :op && (cur().val == "==" || cur().val == "!=" || cur().val == "===" || cur().val == "<=>" || cur().val == "=~" || cur().val == "!~")
      t = adv()
      skip_nl()
      raise "Ruby SyntaxError line " + t.line.to_s + ": unexpected " + t.val if compared
      compared = true
      l = RbNode.new(:binary_op, t.val, l, parse_rel(), nil, t.line)
    l

  -> parse_rel
    l = parse_bitor()
    while cur().type == :op && (cur().val == "<" || cur().val == "<=" || cur().val == ">" || cur().val == ">=")
      t = adv()
      skip_nl()
      l = RbNode.new(:binary_op, t.val, l, parse_bitor(), nil, t.line)
    l

  -> parse_bitor
    l = parse_bitand()
    while cur().type == :op && ((!@in_block_params && cur().val == "|") || cur().val == "^")
      t = adv()
      skip_nl()
      l = RbNode.new(:binary_op, t.val, l, parse_bitand(), nil, t.line)
    l

  -> parse_bitand
    l = parse_shift()
    while at_op?("&")
      t = adv()
      skip_nl()
      l = RbNode.new(:binary_op, "&", l, parse_shift(), nil, t.line)
    l

  -> parse_shift
    l = parse_add()
    while cur().type == :op && (cur().val == "<<" || cur().val == ">>")
      t = adv()
      skip_nl()
      l = RbNode.new(:binary_op, t.val, l, parse_add(), nil, t.line)
    l

  -> parse_add
    l = parse_mul()
    while cur().type == :op && (cur().val == "+" || cur().val == "-")
      t = adv()
      skip_nl()
      l = RbNode.new(:binary_op, t.val, l, parse_mul(), nil, t.line)
    l

  -> parse_mul
    l = parse_unary()
    while cur().type == :op && (cur().val == "*" || cur().val == "/" || cur().val == "%")
      t = adv()
      skip_nl()
      l = RbNode.new(:binary_op, t.val, l, parse_unary(), nil, t.line)
    l

  -> parse_unary
    t = cur()
    if t.type == :op && (t.val == "-" || t.val == "+" || t.val == "~" || t.val == "!")
      adv()
      skip_nl()
      op = t.val == "-" ? "-@" : (t.val == "+" ? "+@" : t.val)
      # -1.to_s calls to_s on the signed number. A following exponent still
      # binds before the sign in -1**2.
      if (op == "-@" || op == "+@") && !space_before?() && (at?(:int) || at?(:float) || at?(:rational) || at?(:complex))
        if peek().type != :op || peek().val != "**"
          signed = RbNode.new(:unary_op, op, parse_primary(), nil, nil, t.line)
          return parse_pow(signed)
      return RbNode.new(:unary_op, op, parse_unary(), nil, nil, t.line)
    parse_pow()

  -> parse_pow(base = nil)
    l = parse_postfix(base)
    # Assignment is allowed as an operand (e.g. expected == @count += 1).
    # Its target ends here, but its right hand side is a full expression.
    if at?(:assign) && !@in_multi_lhs && assignable?(l)
      return parse_assignment_rhs(l)
    if at_op?("**")
      t = adv()
      skip_nl()
      return RbNode.new(:binary_op, "**", l, parse_unary(), nil, t.line)
    l

  -> can_start_arg?
    t = cur().type
    return false if t == :eof || t == :nl || t == :semi || t == :rparen || t == :rbrack || t == :rbrace ||
                    t == :comma || t == :colon || t == :dot || t == :dot2 || t == :dot3 || t == :safe_dot || t == :arrow || t == :qmark ||
                    t == :assign || t == :kw_do || t == :kw_end || t == :kw_then || t == :kw_else ||
                    t == :kw_elsif || t == :kw_when || t == :kw_rescue || t == :kw_ensure ||
                    t == :kw_if || t == :kw_unless || t == :kw_while || t == :kw_until ||
                    t == :kw_and || t == :kw_or || t == :kw_in
    return false if t == :colon2 && !space_before?()
    if t == :op
      v = cur().val
      return true if v == "!" || v == "~"
      if v == "-" || v == "+" || v == "*" || v == "&" || v == "**"
        # In a continued expression the newline token can immediately
        # follow the operator. It cannot start a unary command argument.
        return space_before?(@i) && peek().type != :nl && peek().line == cur().line && !space_before?(@i + 1)
      return false
    true

  -> parse_call_args(close_tok)
    # close_tok: :rparen, :rbrack, or nil (unparenthesized command call)
    has_close = close_tok != nil
    args = []
    kw = []
    block_pass = nil
    prev_in_arg = @in_arg_list
    # A do/end block attaches to the outermost command call, whereas
    # braces bind to the nearest call. Parentheses reset this boundary.
    outer_do = @no_do_block
    @no_do_block = !has_close
    prev_bp = @in_block_params
    @in_arg_list = true
    @in_block_params = false if has_close
    skip_nl() if has_close
    while !at?(:eof)
      break if has_close && at?(close_tok)
      break if !has_close && !can_start_arg?()
      if at?(:dot3) && (peek().type == :comma || (has_close && peek().type == close_tok) || (!has_close && at_stmt_end?()))
        t3 = adv()
        args.push(RbNode.new(:arg_forward, nil, nil, nil, nil, t3.line))
      elsif at_op?("**")
        t2 = adv()
        if at?(:comma) || (has_close && at?(close_tok))
          raise "Ruby SyntaxError line " + cur().line.to_s + ": anonymous keyword rest parameter is also used within block" if @shadowed["**"]
          kw.push([nil, RbNode.new(:var, "**", nil, nil, nil, t2.line)])
        else
          kw.push([nil, parse_ternary()])
      elsif at_op?("*")
        t1 = adv()
        if at?(:comma) || (has_close && at?(close_tok))
          raise "Ruby SyntaxError line " + cur().line.to_s + ": anonymous rest parameter is also used within block" if @shadowed["*"]
          args.push(RbNode.new(:splat, RbNode.new(:var, "*", nil, nil, nil, t1.line), nil, nil, nil, t1.line))
        else
          args.push(RbNode.new(:splat, parse_ternary(), nil, nil, nil, t1.line))
      elsif at_op?("&")
        ta = adv()
        if at?(:comma) || (has_close && at?(close_tok))
          raise "Ruby SyntaxError line " + cur().line.to_s + ": anonymous block parameter is also used within block" if @shadowed["&"]
          raise "Ruby SyntaxError line " + ta.line.to_s + ": no anonymous block parameter" if @locals["&"] != true
          block_pass = RbNode.new(:var, "&", nil, nil, nil, ta.line)
        else
          block_pass = parse_ternary()
      elsif at?(:label)
        lb = adv()
        skip_nl()
        # Ruby 3.1+ shorthand keyword arg `foo(x:, y:)` when value is omitted
        if at?(:comma) || (has_close && at?(close_tok)) || at_stmt_end?()
          kw.push([lb.val, RbNode.new(:var, lb.val, nil, nil, nil, lb.line)])
        else
          kw.push([lb.val, parse_assign()])
      else
        e = parse_assign()
        if at?(:arrow)
          adv()
          skip_nl()
          v = parse_assign()
          kw.push([e, v])
        else
          args.push(e)
      skip_nl() if has_close
      if at?(:comma)
        adv()
        skip_nl()
      else
        break
    skip_nl() if has_close
    expect(close_tok) if has_close
    @no_do_block = outer_do
    @in_arg_list = prev_in_arg
    @in_block_params = prev_bp
    [args, kw, block_pass]

  # Keep nested groups and rest positions, just as for multiple
  # assignment. Parameter targets are restricted to local names.
  -> parse_param_group
    expect(:lparen)
    items = []
    rest = false
    skip_nl()
    while !at?(:rparen)
      if at?(:lparen)
        items.push(RbNode.new(:mlhs_group, parse_param_group()))
      else
        star = at_op?("*")
        if star
          raise "Ruby SyntaxError line " + cur().line.to_s + ": unexpected *" if rest
          rest = true
          adv()
        target = nil
        if !star || at?(:ident)
          t = expect(:ident)
          target = RbNode.new(:var, t.val, nil, nil, :declaration, t.line, @filename)
        items.push(star ? RbNode.new(:splat, target) : target)
      skip_nl()
      break if !at?(:comma)
      adv()
      skip_nl()
    expect(:rparen)
    items

  -> parse_block_params
    skip_nl()
    params = []
    @explicit_params = at_op?("|") || at_op?("||")
    if at_op?("||")
      adv()
      return params
    return params if !at_op?("|")
    adv()
    prev_bp = @in_block_params
    @in_block_params = true
    skip_nl()
    while !at?(:eof) && !at_op?("|")
      if at_op?("*")
        adv()
        nm = at?(:ident) ? adv().val : "*"
        params.push([:splat, nm, nil])
      elsif at_op?("**")
        adv()
        nm = "**"
        if at?(:ident)
          nm = adv().val
        elsif at?(:kw_nil)
          adv()
          nm = :nil
        params.push([:kw_splat, nm, nil])
      elsif at_op?("&")
        adv()
        nm = at?(:ident) ? adv().val : "&"
        params.push([:block, nm, nil])
      elsif at?(:label)
        lb = adv()
        has_dflt = !at?(:comma) && !at_op?("|") && !at?(:semi)
        dflt = has_dflt ? parse_ternary() : nil
        params.push([has_dflt ? :kw_opt : :kw_req, lb.val, dflt])
      elsif at?(:ident)
        nm = adv().val
        dflt = nil
        if at?(:assign) && cur().val == "="
          adv()
          dflt = parse_ternary()
        params.push([dflt == nil ? :req : :opt, nm, dflt])
      elsif at?(:lparen)
        sub = parse_param_group()
        params.push([:destruct, sub, nil])
      elsif at?(:semi)
        # Block-local variable declarations `|a; local1, local2|`
        adv()
        while !at?(:eof) && !at_op?("|")
          params.push([:block_local, expect(:ident).val, nil])
          break if at_op?("|")
          expect(:comma)
          skip_nl()
        break
      else
        break
      skip_nl()
      if at?(:comma)
        adv()
        skip_nl()
        if at_op?("|") || at?(:semi)
          params.push([:trailing_comma, nil, nil])
    adv() if at_op?("|")
    @in_block_params = prev_bp
    params

  -> parse_block_if_any(allow_do = true)
    if at?(:lbrace) && !@no_brace_block
      t = adv()
      params = parse_block_params()
      body = parse_scope(params, true, :rbrace, t.line, false, @explicit_params)
      expect(:rbrace)
      return RbNode.new(:block, params, body, false, nil, t.line, @filename, @toks[@i - 1].line)
    if allow_do && !@no_do_block && at?(:kw_do)
      t = adv()
      params = parse_block_params()
      body = parse_scope(params, true, :kw_end, t.line, false, @explicit_params)
      expect(:kw_end)
      return RbNode.new(:block, params, body, false, nil, t.line, @filename, @toks[@i - 1].line)
    nil

  -> parse_postfix(base = nil)
    node = base == nil ? parse_primary() : base
    while true
      # Continuation dot on next line: `foo\n  .bar`
      if at?(:nl) && (peek().type == :dot || peek().type == :safe_dot)
        adv()
      t = cur()
      # A lowercase selector after :: uses the same argument grammar as a dot.
      if t.type == :dot || t.type == :safe_dot || (t.type == :colon2 && peek().type != :const)
        adv()
        skip_nl()
        safe = t.type == :safe_dot
        # Call syntax `obj.(args)` -> `obj.call(args)`
        if at?(:lparen)
          adv()
          ca = parse_call_args(:rparen)
          blk = parse_block_if_any(true)
          node = call_node(safe ? :safe_nav : :call, node, "call", [ca[0], ca[1], ca[2], blk], nil, t.line)
          next
        mt = adv()
        mname = mt.val.to_s
        if mt.type == :lbrack && at?(:rbrack)
          adv()
          mname = "[]"
          if at?(:assign) && cur().val == "=" && !space_before?()
            adv()
            mname = "[]="
        # Check setter `obj.foo = val` (unless inside multi-assign LHS `a, obj.foo = 1, 2`)
        if !@in_multi_lhs && at?(:assign) && cur().val == "="
          adv()
          skip_nl()
          rhs = parse_assign()
          if rhs.kind == :splat || (at?(:comma) && !@in_arg_list)
            arr = [rhs]
            while at?(:comma) && !@in_arg_list
              adv()
              skip_nl()
              arr.push(parse_assign())
            rhs = RbNode.new(:array, arr, nil, nil, nil, t.line)
          node = call_node(safe ? :safe_nav : :call, node, mname + "=", [[rhs], [], nil, nil], :assign_ret, t.line)
          next
        ca = [[], [], nil]
        call_mode = nil
        if at?(:lparen) && !space_before?()
          adv()
          ca = parse_call_args(:rparen)
        elsif can_start_arg?() && !at?(:lbrace) && !at?(:kw_do) && (!at?(:lbrack) || space_before?())
          ca = parse_call_args(nil)
          call_mode = :command
        blk = parse_block_if_any(true)
        node = call_node(safe ? :safe_nav : :call, node, mname, [ca[0], ca[1], ca[2], blk], call_mode, t.line)
      elsif t.type == :colon2
        adv()
        mt = adv()
        if mt.type == :const && !at?(:lparen)
          node = RbNode.new(:const_path, node, mt.val, @source_encoding, nil, t.line, @filename)
        else
          ca = [[], [], nil]
          if at?(:lparen)
            adv()
            ca = parse_call_args(:rparen)
          blk = parse_block_if_any(true)
          node = call_node(:call, node, mt.val.to_s, [ca[0], ca[1], ca[2], blk], nil, t.line)
      elsif t.type == :lbrack
        adv()
        ca = parse_call_args(:rbrack)
        if !@in_multi_lhs && at?(:assign) && cur().val == "="
          validate_index_assignment(ca, t.line)
          adv()
          skip_nl()
          rhs = parse_assign()
          if rhs.kind == :splat || (at?(:comma) && !@in_arg_list)
            arr = [rhs]
            while at?(:comma) && !@in_arg_list
              adv()
              skip_nl()
              arr.push(parse_assign())
            rhs = RbNode.new(:array, arr, nil, nil, nil, t.line)
          a2 = ca[0] + [rhs]
          node = call_node(:call, node, '[]=', [a2, ca[1], ca[2], nil], :assign_ret, t.line)
        else
          node = call_node(:call, node, '[]', [ca[0], ca[1], ca[2], nil], nil, t.line)
      elsif (t.type == :lbrace && !@no_brace_block) || (t.type == :kw_do && !@no_do_block)
        if node.kind == :call || node.kind == :safe_nav || node.kind == :var || node.kind == :super
          blk = parse_block_if_any(true)
          if node.kind == :var
            node = call_node(:call, nil, node.a, [[], [], nil, blk], nil, node.line)
          elsif node.kind == :super
            validate_block_pass(node.a, blk, node.line)
            node = RbNode.new(:super, node.a, blk, nil, nil, node.line)
          else
            validate_block_pass(node.c, blk, node.line)
            node.c[3] = blk
        else
          break
      else
        break
    node

  -> parse_primary
    t = cur()
    case t.type
    when :int
      adv()
      RbNode.new(:int, t.val, nil, nil, nil, t.line)
    when :float
      adv()
      RbNode.new(:float, t.val, nil, nil, nil, t.line)
    when :rational
      adv()
      RbNode.new(:rational, t.val, t.extra, nil, nil, t.line)
    when :complex
      adv()
      RbNode.new(:complex, t.val, t.extra, nil, nil, t.line)
    when :string
      adv()
      node = RbNode.new(:string, t.val, t.extra, literal_encoding(t), nil, t.line, @filename)
      parse_adjacent_strings(node, t.line, t.extra)
    when :heredoc
      adv()
      hd = t.val
      if hd[0] == :xstr
        inner = hd[1][0] == :dstr ? build_dstr_node(hd[1][1], t.line, false) : RbNode.new(:string, hd[1][1], true, @source_encoding, nil, t.line, @filename)
        return call_node(:call, nil, "`", [[inner], [], nil, nil], nil, t.line)
      node = hd[0] == :dstr ? build_dstr_node(hd[1], t.line, t.extra) : RbNode.new(:string, hd[1], t.extra, @source_encoding, nil, t.line, @filename)
      parse_adjacent_strings(node, t.line, t.extra)
    when :dstr
      adv()
      node = build_dstr_node(t.val, t.line, t.extra, literal_encoding(t))
      parse_adjacent_strings(node, t.line, t.extra)
    when :xstr
      adv()
      inner = t.val[0] == :dstr ? build_dstr_node(t.val[1], t.line, false) : RbNode.new(:string, t.val[1], true, @source_encoding, nil, t.line, @filename)
      call_node(:call, nil, "`", [[inner], [], nil, nil], nil, t.line)
    when :symbol
      adv()
      RbNode.new(:symbol, t.val, symbol_encoding(t.val, literal_encoding(t), t.line), nil, nil, t.line)
    when :dsym
      adv()
      call_node(:call, build_dstr_node(t.val, t.line, false), "to_sym", [[], [], nil, nil], nil, t.line)
    when :regex
      adv()
      RbNode.new(:regex, t.val, t.extra, nil, nil, t.line)
    when :dregex
      adv()
      RbNode.new(:dregex, build_dstr_node(t.val, t.line, false), t.extra, nil, nil, t.line)
    when :word_array
      adv()
      els = []
      t.val.each ->(w)
        if w.is_a?(Array) && w.size == 2 && w[0] == :dstr
          els.push(build_dstr_node(w[1], t.line, @frozen_strings))
        else
          els.push(RbNode.new(:string, w, @frozen_strings, @source_encoding, nil, t.line, @filename))
      RbNode.new(:array, els, nil, nil, nil, t.line)
    when :sym_array
      adv()
      els = []
      t.val.each ->(w)
        if w.is_a?(Array) && w.size == 2 && w[0] == :dstr
          els.push(call_node(:call, build_dstr_node(w[1], t.line, false), "to_sym", [[], [], nil, nil], nil, t.line))
        else
          @symbols.intern(w) if @symbols != nil
          els.push(RbNode.new(:symbol, w, nil, nil, nil, t.line))
      RbNode.new(:array, els, nil, nil, nil, t.line)
    when :kw_true
      adv(); RbNode.new(:bool, true, nil, nil, nil, t.line)
    when :kw_false
      adv(); RbNode.new(:bool, false, nil, nil, nil, t.line)
    when :kw_nil
      adv(); RbNode.new(:nil, nil, nil, nil, nil, t.line)
    when :kw_self
      adv(); RbNode.new(:self, nil, nil, nil, nil, t.line)
    when :kw_line
      adv(); RbNode.new(:int, t.line, nil, nil, nil, t.line)
    when :kw_file
      adv(); RbNode.new(:string, @filename, @frozen_strings, @source_encoding, nil, t.line, @filename)
    when :kw_encoding
      adv(); RbNode.new(:encoding, @source_encoding, nil, nil, nil, t.line)
    when :ivar
      adv(); RbNode.new(:ivar, t.val, nil, nil, nil, t.line)
    when :cvar
      adv(); RbNode.new(:cvar, t.val, nil, nil, nil, t.line)
    when :gvar
      adv()
      if t.val.size > 10 && t.val.byte_at(1) >= 49 && t.val.byte_at(1) <= 57 && t.val.slice(1, t.val.size - 1).to_i > 2147483647
        @warnings.push(@filename + ":" + t.line.to_s + ": warning: '" + t.val + "' is too big for a number variable, always nil")
      RbNode.new(:gvar, t.val, nil, nil, nil, t.line)
    when :colon2
      adv()
      ct = expect(:const)
      RbNode.new(:const_path, nil, ct.val, @source_encoding, nil, t.line, @filename)
    when :const, :ident
      adv()
      if at?(:lparen) && !space_before?()
        adv()
        ca = parse_call_args(:rparen)
        blk = parse_block_if_any(true)
        return call_node(:call, nil, t.val, [ca[0], ca[1], ca[2], blk], nil, t.line)
      local_op = @locals[t.val] == true && (at_op?("+") || at_op?("-"))
      if !local_op && can_start_arg?() && !at?(:lbrace) && !at?(:kw_do) && !at?(:assign) && (!at?(:lbrack) || space_before?())
        # Command call `puts "hi"`, `assert_equal [x], y`, `raise TypeError, "bad"`
        ca = parse_call_args(nil)
        blk = parse_block_if_any(true)
        return call_node(:call, nil, t.val, [ca[0], ca[1], ca[2], blk], :command, t.line)
      return RbNode.new(:const_ref, t.val, nil, @source_encoding, nil, t.line, @filename) if t.type == :const
      bare_name(t.val, t.line)
    when :lparen
      adv()
      prev_bp = @in_block_params
      prev_arg = @in_arg_list
      prev_mlhs = @in_multi_lhs
      @in_block_params = false
      @in_arg_list = false
      @in_multi_lhs = false
      stmts = parse_stmts([:rparen])
      expect(:rparen)
      @in_block_params = prev_bp
      @in_arg_list = prev_arg
      @in_multi_lhs = prev_mlhs
      return RbNode.new(:nil, nil, nil, nil, nil, t.line) if stmts.size == 0
      return stmts[0] if stmts.size == 1
      RbNode.new(:begin, stmts, [], nil, nil, t.line)
    when :lbrack
      adv()
      prev_in_arg = @in_arg_list
      prev_bp = @in_block_params
      @in_arg_list = true
      @in_block_params = false
      skip_nl()
      els = []
      hash_pairs = []
      while !at?(:eof) && !at?(:rbrack)
        if at_op?("**")
          adv()
          hash_pairs.push([nil, parse_ternary()])
        elsif at_op?("*")
          st = adv()
          els.push(RbNode.new(:splat, parse_assign(), nil, nil, nil, st.line))
        elsif at?(:label)
          lb = adv()
          skip_nl()
          if at?(:comma) || at?(:rbrack)
            hash_pairs.push([RbNode.new(:symbol, lb.val, nil, nil, nil, lb.line), RbNode.new(:var, lb.val, nil, nil, nil, lb.line)])
          else
            hash_pairs.push([RbNode.new(:symbol, lb.val, nil, nil, nil, lb.line), parse_assign()])
        else
          e = parse_assign()
          if at?(:arrow)
            adv()
            skip_nl()
            v = parse_assign()
            hash_pairs.push([e, v])
          else
            els.push(e)
        skip_nl()
        if at?(:comma)
          adv()
          skip_nl()
        else
          break
      if hash_pairs.size > 0
        els.push(RbNode.new(:hash, hash_pairs, nil, nil, nil, t.line))
      expect(:rbrack)
      @in_arg_list = prev_in_arg
      @in_block_params = prev_bp
      RbNode.new(:array, els, nil, nil, nil, t.line)
    when :kw_begin_up
      raise "Ruby SyntaxError: BEGIN is permitted only at toplevel" if @statement_depth > 1
      adv()
      expect(:lbrace)
      body = parse_stmts([:rbrace])
      expect(:rbrace)
      RbNode.new(:begin_hook, body, nil, nil, nil, t.line)
    when :kw_end_up
      if @method_depth > 0
        @warnings.push(@filename + ":" + t.line.to_s + ": warning: END in method; use at_exit")
      adv()
      expect(:lbrace)
      body = parse_stmts([:rbrace])
      expect(:rbrace)
      hook = call_node(:call, nil, "at_exit", [[], [], nil, RbNode.new(:block, [], body, false, nil, t.line, @filename, @toks[@i - 1].line)], nil, t.line)
      RbNode.new(:end_hook, hook, nil, nil, nil, t.line)
    when :lbrace
      parse_hash_literal()
    when :stabby
      parse_stabby_lambda()
    when :kw_if
      parse_if(false)
    when :kw_unless
      parse_if(true)
    when :kw_case
      parse_case()
    when :kw_while
      parse_while(false)
    when :kw_until
      parse_while(true)
    when :kw_for
      parse_for()
    when :kw_begin
      parse_begin()
    when :kw_def
      @method_depth += 1
      outer_def = @in_method_definition
      @in_method_definition = true
      method = parse_def()
      @in_method_definition = outer_def
      @method_depth -= 1
      method
    when :kw_class, :kw_module
      outer_depth = @method_depth
      outer_def = @in_method_definition
      @in_method_definition = false
      @method_depth = 0
      result = t.type == :kw_class ? parse_class() : parse_module()
      @method_depth = outer_depth
      @in_method_definition = outer_def
      result
    when :kw_yield
      raise "Ruby SyntaxError line " + t.line.to_s + ": Invalid yield" if @method_depth == 0
      adv()
      ca = [[], [], nil]
      if at?(:lparen) && !space_before?()
        adv()
        ca = parse_call_args(:rparen)
      elsif can_start_arg?() && (!at?(:lbrack) || space_before?())
        ca = parse_call_args(nil)
      RbNode.new(:yield, ca[0], ca[1], nil, nil, t.line)
    when :kw_super
      adv()
      ca = nil
      if at?(:lparen) && !space_before?()
        adv()
        ca = parse_call_args(:rparen)
      elsif can_start_arg?() && !at?(:lbrace) && !at?(:kw_do) && (!at?(:lbrack) || space_before?())
        ca = parse_call_args(nil)
      blk = parse_block_if_any(true)
      validate_block_pass(ca, blk, t.line)
      RbNode.new(:super, ca, blk, nil, nil, t.line)
    when :kw_defined
      adv()
      has_p = at?(:lparen)
      adv() if has_p
      # defined? inspects control-flow expressions without taking the jump.
      previous_defined = @in_defined
      @in_defined = true
      inner = has_p && at?(:rparen) ? RbNode.new(:nil, nil, nil, nil, nil, t.line) : (has_p ? parse_expr() : parse_assign())
      @in_defined = previous_defined
      expect(:rparen) if has_p
      RbNode.new(:defined, inner, nil, nil, nil, t.line)
    else
      raise "Ruby SyntaxError line " + t.line.to_s + ": unexpected token " + t.type.to_s + " (" + t.val.to_s + ")"

  -> symbol_encoding(name, encoding, line)
    enc = RB_ENC_UTF8
    if encoding != nil && !name.ascii?()
      wanted = encoding.upcase()
      wanted = RB_ENCODING_ALIASES[wanted] if RB_ENCODING_ALIASES.has_key?(wanted)
      RB_ENCODINGS.each ->(item) enc = item if item.name.upcase() == wanted
    if !name.ascii?() && !rb_valid_bytes?(name, enc)
      raise "Ruby SyntaxError line " + line.to_s + ": invalid symbol in encoding " + enc.name
    @symbols.intern(name, enc) if @symbols != nil
    enc

  -> literal_encoding(token)
    token.literal_encoding == nil ? @source_encoding : token.literal_encoding

  -> parse_adjacent_strings(node, line, frozen)
    while at?(:string) || at?(:dstr)
      nt = adv()
      rhs = nt.type == :dstr ? build_dstr_node(nt.val, nt.line, nt.extra, literal_encoding(nt)) : RbNode.new(:string, nt.val, nt.extra, literal_encoding(nt), nil, nt.line, @filename)
      enc = node.c == "UTF-8" ? node.c : rhs.c
      if node.kind == :string && rhs.kind == :string
        node = RbNode.new(:string, node.a + rhs.a, frozen, enc, nil, line, @filename)
      else
        parts = node.kind == :string_interp ? node.a.dup : [node]
        if rhs.kind == :string_interp
          rhs.a.each ->(p) parts.push(p)
        else
          parts.push(rhs)
        node = RbNode.new(:string_interp, parts, frozen, enc, nil, line)
    node

  -> validate_block_pass(args, blk, line)
    if blk != nil && args != nil && args[2] != nil
      raise "Ruby SyntaxError line " + line.to_s + ": both block arg and actual block given"

  -> call_node(kind, recv, method, args, mode, line)
    validate_block_pass(args, args[3], line) if args.size > 3
    node = RbNode.new(kind, recv, method, args, mode, line)
    node.filename = @filename
    node

  -> build_dstr_node(parts, line, frozen, enc = nil)
    enc = @source_encoding if enc == nil
    out = []
    parts.each ->(p)
      if p[0] == :str
        out.push(RbNode.new(:string, p[1], frozen, enc, nil, line, @filename))
      else
        # Interpolated expressions share the enclosing file and local scope.
        tokens = p[0] == :toks ? p[1] : RbLexer.new(p[1], nil, p.size > 2 ? p[2] : line).tokenize()
        out.push(RbParser.new(tokens, @frozen_strings, @filename, nil, @locals, @symbols, @method_depth > 0).parse_program())
    RbNode.new(:string_interp, out, frozen, enc, nil, line)

  -> literal_key?(node)
    node != nil && (node.kind == :symbol || node.kind == :int || node.kind == :float || node.kind == :string)

  -> remember_literal_keys(pair, seen)
    key = pair[0]
    if key == nil && pair[1].kind == :hash
      pair[1].a.each ->(nested) remember_literal_keys(nested, seen)
    elsif literal_key?(key)
      label = key.kind == :symbol ? ":" + key.a : key.a.to_s
      label = rb_float_text(key.a) if key.kind == :float
      label = rb_inspect_string(key.a, RB_ENC_UTF8) if key.kind == :string
      identity = key.kind.to_s + ":" + label
      if seen.has_key?(identity)
        @warnings.push(@filename + ":" + seen[identity].to_s + ": warning: key " + label + " is duplicated and overwritten on line " + key.line.to_s)
      seen[identity] = key.line

  -> parse_hash_literal
    t = expect(:lbrace)
    prev_arg = @in_arg_list
    prev_hk = @in_hash_key
    prev_bp = @in_block_params
    @in_arg_list = true
    @in_hash_key = true
    @in_block_params = false
    skip_nl()
    pairs = []
    literal_keys = {}
    while !at?(:eof) && !at?(:rbrace)
      if at_op?("**")
        adv()
        pairs.push([nil, parse_ternary()])
      elsif at?(:label)
        lb = adv()
        skip_nl()
        # Ruby 3.1+ shorthand hash `{a:, b:}`
        if at?(:comma) || at?(:rbrace)
          if lb.val.ends_with?("!") || lb.val.ends_with?("?")
            raise "Ruby SyntaxError line " + lb.line.to_s + ": identifier " + lb.val + " is not valid to get"
          pairs.push([RbNode.new(:symbol, lb.val, nil, nil, nil, lb.line), RbNode.new(:var, lb.val, nil, nil, nil, lb.line)])
        else
          pairs.push([RbNode.new(:symbol, lb.val, nil, nil, nil, lb.line), parse_assign()])
      else
        k = parse_ternary()
        if at?(:colon) && (k.kind == :string || k.kind == :string_interp)
          adv()
          skip_nl()
          sym_k = k.kind == :string ? RbNode.new(:symbol, k.a, symbol_encoding(k.a, k.c, k.line), nil, nil, k.line) : call_node(:call, k, "to_sym", [[], [], nil, nil], nil, k.line)
          v = parse_assign()
          pairs.push([sym_k, v])
        else
          if k.kind == :symbol && (k.a.ends_with?("!") || k.a.ends_with?("?")) && !space_before?() && @toks[@i - 1].type == :symbol
            raise "Ruby SyntaxError line " + k.line.to_s + ": unexpected =>"
          expect(:arrow)
          skip_nl()
          v = parse_assign()
          pairs.push([k, v])
      remember_literal_keys(pairs.last, literal_keys)
      skip_nl()
      if at?(:comma)
        adv()
        skip_nl()
      else
        break
    expect(:rbrace)
    @in_arg_list = prev_arg
    @in_hash_key = prev_hk
    @in_block_params = prev_bp
    RbNode.new(:hash, pairs, nil, nil, nil, t.line)

  -> parse_stabby_lambda
    t = expect(:stabby)
    params = []
    explicit = at?(:lparen)
    if at?(:lparen)
      adv()
      params = parse_def_params_until(:rparen)
      expect(:rparen)
    elsif at?(:ident) || at_op?("*") || at_op?("**") || at_op?("&") || at?(:label)
      prev_nb = @no_brace_block
      prev_nd = @no_do_block
      @no_brace_block = true
      @no_do_block = true
      params = parse_def_params_until(:lbrace)
      @no_brace_block = prev_nb
      @no_do_block = prev_nd
    skip_nl()
    body = nil
    if at?(:lbrace)
      adv()
      body = parse_scope(params, true, :rbrace, t.line, false, explicit)
      expect(:rbrace)
    else
      expect(:kw_do)
      body = parse_scope(params, true, :kw_end, t.line, false, explicit)
      expect(:kw_end)
    RbNode.new(:lambda, params, body, true, nil, t.line, @filename, @toks[@i - 1].line)

  -> condition
    expression = parse_expr()
    if expression.kind == :regex
      @warnings.push(@filename + ":" + expression.line.to_s + ": warning: regex literal in condition")
    if expression.kind == :range
      if (expression.a != nil && expression.a.kind == :int) || (expression.b != nil && expression.b.kind == :int)
        @warnings.push([@filename + ":" + expression.line.to_s + ": warning: integer literal in flip-flop"])
    expression

  -> parse_if(negated)
    t = adv()
    cond = condition()
    cond = RbNode.new(:not, cond, nil, nil, nil, t.line) if negated
    adv() if at?(:kw_then) || at?(:nl) || at?(:semi)
    then_b = parse_stmts([:kw_elsif, :kw_else, :kw_end])
    else_b = nil
    if at?(:kw_elsif)
      else_b = [parse_if(false)]
      return RbNode.new(:if, cond, then_b, else_b, nil, t.line)
    if at?(:kw_else)
      adv()
      else_b = parse_stmts([:kw_end])
    expect(:kw_end)
    RbNode.new(:if, cond, then_b, else_b, nil, t.line)

  -> parse_case
    t = expect(:kw_case)
    subj = nil
    if !(at?(:nl) || at?(:semi) || at?(:kw_when) || at?(:kw_in))
      prev_cs = @in_case_subj
      @in_case_subj = true
      subj = parse_expr()
      @in_case_subj = prev_cs
    skip_seps()
    # Pattern matching `case expr in pat ...`
    if at?(:kw_in)
      arms = []
      while at?(:kw_in)
        adv()
        pat = parse_top_pattern()
        if !at?(:kw_if) && !at?(:kw_unless) && !at?(:kw_then) && !at?(:nl) && !at?(:semi)
          raise "Ruby SyntaxError line " + cur().line.to_s + ": unexpected token after pattern"
        guard = nil
        if at?(:kw_if)
          adv()
          guard = [:if, parse_expr()]
        elsif at?(:kw_unless)
          adv()
          guard = [:unless, parse_expr()]
        adv() if at?(:kw_then) || at?(:nl) || at?(:semi)
        body = parse_stmts([:kw_in, :kw_else, :kw_end])
        arms.push([pat, guard, body])
      else_b = nil
      if at?(:kw_else)
        adv()
        else_b = parse_stmts([:kw_end])
      expect(:kw_end)
      return RbNode.new(:case_in, subj, arms, else_b, nil, t.line)
    whens = []
    seen = {}
    raise "Ruby SyntaxError line " + t.line.to_s + ": expected when" if !at?(:kw_when)
    while at?(:kw_when)
      adv()
      skip_nl()
      vals = []
      while true
        if at_op?("*")
          st = adv()
          vals.push(RbNode.new(:splat, parse_ternary(), nil, nil, nil, st.line))
        else
          vals.push(parse_ternary())
        value = vals.last
        if literal_key?(value)
          key = value.kind.to_s + ":" + value.a.to_s
          if seen.has_key?(key)
            @warnings.push([@filename + ":" + value.line.to_s + ": warning: 'when' clause on line " + value.line.to_s + " duplicates 'when' clause on line " + seen[key].to_s + " and is ignored"])
          else
            seen[key] = value.line
        if at?(:comma)
          adv()
          skip_nl()
        else
          break
      adv() if at?(:kw_then) || at?(:nl) || at?(:semi)
      body = parse_stmts([:kw_when, :kw_else, :kw_end])
      whens.push([vals, body])
    else_b = nil
    if at?(:kw_else)
      adv()
      else_b = parse_stmts([:kw_end])
    expect(:kw_end)
    RbNode.new(:case, subj, whens, else_b, nil, t.line)

  # Ruby 3.0-4.0 Pattern Matching grammar: alt `|`, as `=> var`, pin `^x`, array `[a, *rest]`, hash `{x:, y: pat}`
  -> parse_top_pattern(single = false)
    pattern = parse_pattern()
    if !single && at?(:comma)
      pattern = array_pattern(nil, pattern.line, [pattern])
    declare_pattern(pattern, {}, false)
    pattern

  -> pattern_binding(name, line, seen, alternative)
    return nil if !name.is_a?(String) || name == "_"
    if !name.starts_with?("_")
      raise "Ruby SyntaxError line " + line.to_s + ": illegal variable in alternative pattern" if alternative
      raise "Ruby SyntaxError line " + line.to_s + ": duplicated variable name" if seen.has_key?(name)
    seen[name] = true
    declare_target(RbNode.new(:var, name, nil, nil, nil, line))

  -> declare_pattern(pat, seen, alternative)
    case pat.kind
    when :var, :splat
      pattern_binding(pat.a, pat.line, seen, alternative)
    when :pat_pin
      if pat.a.kind == :var && @locals[pat.a.a] != true
        raise "Ruby SyntaxError line " + pat.line.to_s + ": " + pat.a.a + ": no such local variable"
    when :pat_as
      declare_pattern(pat.a, seen, alternative)
      pattern_binding(pat.b, pat.line, seen, alternative)
    when :pat_array, :pat_alt
      pat.a.each ->(child) declare_pattern(child, seen, alternative || pat.kind == :pat_alt)
    when :pat_hash
      pat.a.each ->(pair) declare_pattern(pair[1], seen, alternative)
      pattern_binding(pat.b, pat.line, seen, alternative)

  -> parse_pattern
    p = parse_pattern_atom()
    if at_op?("|")
      alts = [p]
      while at_op?("|")
        adv()
        skip_nl()
        alts.push(parse_pattern_atom())
      p = RbNode.new(:pat_alt, alts, nil, nil, nil, p.line)
    if at?(:arrow)
      adv()
      nm = expect(:ident).val
      p = RbNode.new(:pat_as, p, nm, nil, nil, p.line)
    p

  -> pattern_end?(close)
    if close != nil
      return at?(close)
    at?(:nl) || at?(:semi) || at?(:kw_if) || at?(:kw_unless) || at?(:kw_then) || at?(:kw_end) || at?(:kw_in) || at?(:kw_else) || at?(:eof) || at?(:rparen)

  -> array_pattern(close, line, initial = nil)
    items = initial == nil ? [] : initial
    skip_nl() if close != nil
    while !at?(:eof) && !pattern_end?(close)
      if items.size > 0
        break if !at?(:comma)
        adv()
        skip_nl() if close != nil
        if pattern_end?(close)
          items.push(RbNode.new(:splat, "_")) if items.last.kind != :splat
          break
      if at_op?("*")
        star = adv()
        name = at?(:ident) ? adv().val : "_"
        items.push(RbNode.new(:splat, name, nil, nil, nil, star.line))
      else
        items.push(parse_pattern())
      skip_nl() if close != nil
    expect(close) if close != nil
    RbNode.new(:pat_array, items, nil, nil, nil, line)

  -> hash_pattern_start?
    at?(:label) || at_op?("**") || ((at?(:string) || at?(:dstr)) && peek().type == :colon)

  -> hash_pattern(close, line)
    pairs = []
    keys = {}
    rest = nil
    skip_nl() if close != nil
    while !at?(:eof) && !pattern_end?(close)
      if at_op?("**")
        adv()
        if at?(:kw_nil)
          adv()
          rest = :nil
        else
          rest = at?(:ident) ? adv().val : "_"
      else
        if !at?(:label) && !(at?(:string) && peek().type == :colon)
          raise "Ruby SyntaxError line " + cur().line.to_s + ": expected a label as the key in the hash pattern"
        key = adv()
        adv() if key.type == :string
        raise "Ruby SyntaxError line " + key.line.to_s + ": duplicated key name" if keys.has_key?(key.val)
        keys[key.val] = true
        if at?(:comma) || pattern_end?(close) || at?(:nl)
          pairs.push([key.val, RbNode.new(:var, key.val, nil, nil, nil, key.line)])
        else
          pairs.push([key.val, parse_pattern()])
      skip_nl() if close != nil
      break if !at?(:comma)
      adv()
      skip_nl()
    expect(close) if close != nil
    RbNode.new(:pat_hash, pairs, rest, nil, nil, line)

  -> parse_pattern_atom
    t = cur()
    return hash_pattern(nil, t.line) if hash_pattern_start?()
    return array_pattern(nil, t.line) if at_op?("*")
    if at_op?("^")
      adv()
      # Pinned locals are resolved during the left-to-right pattern walk.
      pinned = at?(:ident) ? RbNode.new(:var, adv().val, nil, nil, nil, t.line) : parse_postfix()
      return RbNode.new(:pat_pin, pinned, nil, nil, nil, t.line)
    if at?(:lbrack)
      adv()
      return array_pattern(:rbrack, t.line)
    if at?(:lbrace)
      adv()
      return hash_pattern(:rbrace, t.line)
    if at?(:lparen)
      adv()
      skip_nl()
      grouped = parse_pattern()
      skip_nl()
      expect(:rparen)
      return grouped
    if at?(:ident)
      return RbNode.new(:var, adv().val, nil, nil, nil, t.line)
    value = nil
    if at?(:const) || at?(:colon2)
      if at?(:colon2)
        adv()
        value = RbNode.new(:const_path, nil, expect(:const).val, nil, nil, t.line)
      else
        value = RbNode.new(:const_ref, adv().val, nil, nil, nil, t.line)
      while at?(:colon2)
        adv()
        value = RbNode.new(:const_path, value, expect(:const).val, nil, nil, t.line)
      if at?(:lparen) || at?(:lbrack)
        close = adv().type == :lparen ? :rparen : :rbrack
        skip_nl()
        typed = hash_pattern_start?() ? hash_pattern(close, t.line) : array_pattern(close, t.line)
        typed.c = value
        return typed
    elsif !at?(:dot2) && !at?(:dot3)
      value = parse_unary()
    if at?(:dot2) || at?(:dot3)
      exclusive = adv().type == :dot3
      last = pattern_end?(nil) || at?(:comma) || at?(:rbrack) || at?(:rbrace) ? nil : parse_unary()
      return RbNode.new(:range, value, last, exclusive, nil, t.line)
    value

  -> parse_while(is_until)
    t = adv()
    prev_nd = @no_do_block
    @no_do_block = true
    cond = parse_expr()
    @no_do_block = prev_nd
    adv() if at?(:kw_do) || at?(:nl) || at?(:semi)
    outer_jump = @can_jump
    @can_jump = true
    body = parse_stmts([:kw_end])
    @can_jump = outer_jump
    expect(:kw_end)
    RbNode.new(:while, cond, body, is_until, nil, t.line)

  -> parse_for
    t = expect(:kw_for)
    vars = []
    prev_m = @in_multi_lhs
    prev_cs = @in_case_subj
    @in_multi_lhs = true
    @in_case_subj = true
    while true
      if at_op?("*")
        adv()
        if at?(:ident) || at?(:ivar) || at?(:cvar) || at?(:gvar) || at?(:const)
          vars.push(RbNode.new(:splat, parse_postfix(), nil, nil, nil, t.line))
        else
          vars.push(RbNode.new(:splat, nil, nil, nil, nil, t.line))
      else
        vars.push(parse_mlhs_item())
      if at?(:comma)
        adv()
        if at?(:kw_in)
          vars.push(RbNode.new(:splat, nil, nil, nil, nil, t.line))
          break
      else
        break
    @in_multi_lhs = prev_m
    @in_case_subj = prev_cs
    declare_target(vars)
    expect(:kw_in)
    prev_nd = @no_do_block
    @no_do_block = true
    iter = parse_expr()
    @no_do_block = prev_nd
    adv() if at?(:kw_do) || at?(:nl) || at?(:semi)
    outer_jump = @can_jump
    @can_jump = true
    body = parse_stmts([:kw_end])
    @can_jump = outer_jump
    expect(:kw_end)
    RbNode.new(:for, vars, iter, body, nil, t.line)

  -> parse_rescue_clauses(stop_tok)
    rescues = []
    while at?(:kw_rescue)
      adv()
      klasses = []
      target = nil
      if !at?(:nl) && !at?(:semi) && !at?(:arrow) && !at?(:kw_then)
        previous = @in_arg_list
        @in_arg_list = true
        while true
          if at_op?("*")
            st = adv()
            klasses.push(RbNode.new(:splat, parse_ternary(), nil, nil, nil, st.line))
          else
            klasses.push(parse_ternary())
          if at?(:comma)
            adv()
            skip_nl()
          else
            break
        @in_arg_list = previous
      if at?(:arrow)
        adv()
        target = parse_postfix()
        raise "Ruby SyntaxError line " + target.line.to_s + ": invalid rescue target" if !assignable?(target)
        declare_target(target)
      adv() if at?(:kw_then) || at?(:nl) || at?(:semi)
      previous_rescue = @in_rescue
      @in_rescue = true
      rbody = parse_stmts([:kw_rescue, :kw_else, :kw_ensure, stop_tok])
      @in_rescue = previous_rescue
      rescues.push([klasses, target, rbody])
    else_b = nil
    if at?(:kw_else)
      raise "Ruby SyntaxError: else without rescue is useless" if rescues.size == 0
      adv()
      else_b = parse_stmts([:kw_ensure, stop_tok])
    ensure_b = nil
    if at?(:kw_ensure)
      adv()
      ensure_b = parse_stmts([stop_tok])
    [rescues, else_b, ensure_b]

  -> parse_body_with_rescue(line, stop_tok)
    body = parse_stmts([:kw_rescue, :kw_else, :kw_ensure, stop_tok])
    if at?(:kw_rescue) || at?(:kw_else) || at?(:kw_ensure)
      rc = parse_rescue_clauses(stop_tok)
      return [RbNode.new(:begin, body, rc[0], rc[1], rc[2], line)]
    body

  -> parse_begin
    t = expect(:kw_begin)
    body = parse_stmts([:kw_rescue, :kw_else, :kw_ensure, :kw_end])
    rc = parse_rescue_clauses(:kw_end)
    expect(:kw_end)
    RbNode.new(:begin, body, rc[0], rc[1], rc[2], t.line)

  -> parse_def_params_until(stop_tok)
    params = []
    splat = false
    prev_arg = @in_arg_list
    @in_arg_list = true
    skip_nl()
    while !at?(:eof) && !at?(stop_tok) && !at?(:nl) && !at?(:semi) && !at?(:assign) && !at?(:kw_do)
      if at?(:dot3)
        adv()
        params.push([:forward, "...", nil])
      elsif at_op?("**")
        adv()
        nm = "**"
        if at?(:ident)
          nm = adv().val
        elsif at?(:kw_nil)
          adv()
          nm = :nil
        params.push([:kw_splat, nm, nil])
      elsif at_op?("*")
        raise "Ruby SyntaxError line " + cur().line.to_s + ": unexpected *" if splat
        splat = true
        adv()
        nm = at?(:ident) ? adv().val : "*"
        params.push([:splat, nm, nil])
      elsif at_op?("&")
        adv()
        nm = at?(:ident) ? adv().val : "&"
        params.push([:block, nm, nil])
      elsif at?(:lparen)
        sub = parse_param_group()
        params.push([:destruct, sub, nil])
      elsif at?(:label)
        lb = adv()
        dflt = (!at?(:comma) && !at?(stop_tok) && !at?(:nl) && !at?(:semi) && !at?(:kw_do)) ? parse_assign() : :req_kw
        params.push([dflt == :req_kw ? :kw_req : :kw_opt, lb.val, dflt == :req_kw ? nil : dflt])
      elsif at?(:ident)
        nm = adv().val
        if at?(:assign) && cur().val == "="
          adv()
          params.push([:opt, nm, parse_assign()])
        else
          params.push([:req, nm, nil])
      else
        break
      skip_nl() if stop_tok == :rparen
      if at?(:comma)
        adv()
        skip_nl()
      else
        break
    @in_arg_list = prev_arg
    params

  -> parse_def
    t = expect(:kw_def)
    recv = nil
    mname = nil
    # Check singleton method `def self.foo`, `def @obj.foo`, `def (expr).foo`, `def A::foo`
    if at?(:lparen)
      save = @i
      adv()
      re = parse_expr()
      if at?(:rparen)
        adv()
        if at?(:dot) || at?(:colon2)
          adv()
          recv = re
        else
          @i = save
      else
        @i = save
    elsif (at?(:kw_self) || at?(:ident) || at?(:const) || at?(:ivar) || at?(:cvar) || at?(:gvar) || at?(:kw_nil) || at?(:kw_true) || at?(:kw_false)) && (peek().type == :dot || peek().type == :colon2)
      rt = adv()
      adv() # '.' or '::'
      if rt.type == :kw_self
        recv = RbNode.new(:self, nil, nil, nil, nil, rt.line)
      elsif rt.type == :kw_nil
        recv = RbNode.new(:nil, nil, nil, nil, nil, rt.line)
      elsif rt.type == :kw_true
        recv = RbNode.new(:bool, true, nil, nil, nil, rt.line)
      elsif rt.type == :kw_false
        recv = RbNode.new(:bool, false, nil, nil, nil, rt.line)
      elsif rt.type == :const
        recv = RbNode.new(:const_ref, rt.val, nil, nil, nil, rt.line, @filename)
      elsif rt.type == :ivar
        recv = RbNode.new(:ivar, rt.val, nil, nil, nil, rt.line)
      elsif rt.type == :cvar
        recv = RbNode.new(:cvar, rt.val, nil, nil, nil, rt.line)
      elsif rt.type == :gvar
        recv = RbNode.new(:gvar, rt.val, nil, nil, nil, rt.line)
      else
        recv = RbNode.new(:var, rt.val, nil, nil, nil, rt.line)
    nt = adv()
    mname = nt.val.to_s
    # Handle operator defs like `def []`, `def []=`, `def -@`, `def +@`, `def ~@`, `def !@`, `def foo=`
    if mname == '[' && at?(:rbrack)
      adv()
      mname = '[]'
    if (mname == "-" || mname == "+" || mname == "~" || mname == "!") && at?(:ivar) && cur().val == "@"
      adv()
      mname = mname + "@"
    elsif at?(:assign) && cur().val == "=" && !space_before?() && (mname == '[]' || nt.type == :ident || nt.type == :const || (@is_stream && @toks.id_at(@i - 1) >= 50))
      adv()
      mname = mname + "="
    params = []
    if at?(:lparen)
      adv()
      params = parse_def_params_until(:rparen)
      expect(:rparen)
    elsif !at?(:nl) && !at?(:semi) && !at?(:assign) && !at?(:kw_end)
      params = parse_def_params_until(:nl)
    # Ruby 3.0-4.0 endless method definition `def add(a, b) = a + b`
    if at?(:assign) && cur().val == "="
      adv()
      skip_nl()
      body = parse_scope(params, false, :kw_end, t.line, true)
      return RbNode.new(:method_def, mname, params, body, recv, t.line, @filename, @toks[@i - 1].line)
    skip_seps()
    body = parse_scope(params, false, :kw_end, t.line)
    expect(:kw_end)
    RbNode.new(:method_def, mname, params, body, recv, t.line, @filename, @toks[@i - 1].line)

  -> parse_class
    t = expect(:kw_class)
    if at_op?("<<")
      adv()
      target = parse_expr()
      skip_seps()
      body = parse_scope([], false, :kw_end, t.line, false, false, true)
      expect(:kw_end)
      return RbNode.new(:singleton_class, target, body, nil, nil, t.line, @filename, @toks[@i - 1].line)
    cname = parse_const_name()
    super_e = nil
    if at_op?("<")
      adv()
      super_e = parse_expr()
    skip_seps()
    body = parse_scope([], false, :kw_end, t.line)
    expect(:kw_end)
    RbNode.new(:class_def, cname, super_e, body, nil, t.line, @filename, @toks[@i - 1].line)

  -> parse_module
    t = expect(:kw_module)
    mname = parse_const_name()
    skip_seps()
    body = parse_scope([], false, :kw_end, t.line)
    expect(:kw_end)
    RbNode.new(:module_def, mname, body, nil, nil, t.line, @filename, @toks[@i - 1].line)

  -> parse_const_name
    parts = []
    if at?(:colon2)
      adv()
      parts.push("")
    elsif (at?(:ident) || at?(:ivar) || at?(:kw_self) || at?(:kw_nil)) && peek().type == :colon2
      # Dynamic namespace `class parent::C` / `module m::N` / `class nil::Foo`
      parts.push(adv().val.to_s)
      adv()
    parts.push(expect(:const).val)
    while at?(:colon2)
      adv()
      parts.push(expect(:const).val)
    parts.join("::")

-> rb_capture_variable?(name)
  return false if name.size < 2 || name.byte_at(0) != 36
  c = name.byte_at(1)
  (c >= 49 && c <= 57) || name == "$&" || name == "$+" || c == 96 || name == "$'"

-> rb_numbered_param?(name)
  name.size == 2 && name.byte_at(0) == 95 && name.byte_at(1) > 48 && name.byte_at(1) <= 57

-> rb_parse(source, filename = "(eval)", initial_locals = nil, symbols = nil, first_line = 1, encoding = nil, frozen = :chilled, method_scope = false)
  lex = RbLexer.new(source, nil, first_line, encoding, frozen)
  toks = lex.tokenize()
  RbParser.new(toks, lex.frozen_strings, filename, lex.end_data, initial_locals, symbols, method_scope).parse_program()
