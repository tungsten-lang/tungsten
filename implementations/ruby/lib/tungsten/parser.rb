# frozen_string_literal: true

require "set"

module Tungsten
  class Parser < Lexer
    include AST

    # != !== !~ are defined in terms of equality operators
    # || &&     are not user-definable
    # <= < > >= are not user-definable, use <=>
    VALID_METHOD_NAMES = %i[ID ID_WITH_ARITY TYPE KEYWORD NAME CONSTANT << == === =~ >> + - * / // ⊙ ⊗ ~ ~~ % %% & &( | ^ ** [] []? []= <=> <-> %+ %- %* %** +@ -@ ~@ < > <= >= != ! !~ ≈ <(]

    # Operator tokens that can follow a `.` as an explicit method call
    # (`self.<=>(other)`, `a.+(b)`) — the compiled parser routes dot-call
    # names through the same expect_method_name_value as definitions.
    DOT_OPERATOR_NAMES = %i[| ^ << == === =~ >> + - * / // ⊙ ⊗ ~ ~~ % %% ** <=> <-> < > <= >= != !~ ≈ %+ %- %* %**]
    EMPTY_ARGS = [].freeze

    # `<` already consumed: an identifier/int hard against a `>`, `,`, or
    # unit operator commits to a generic type-argument list. Mirrors the
    # compiled parser's parse_type_args_if_present lookahead.
    GENERIC_ARGS_AHEAD = /(?:[A-Za-z_][A-Za-z0-9_]*|[ℂℍℕℙℚℝℤ]|\d+)[>,\/*·]/
    SOFT_IDENTIFIER_KEYWORDS = %i[with].freeze

    Unclosed = Struct.new(:name, :file, :row, :col) do
      def location
        Tungsten::Location.new(file, row, col)
      end
    end

    def self.parse(str)
      new(str).parse.set_parents!
    end

    # An interpolation contains exactly one expression, just like the self-hosted parser.
    # `at` is its file, row and column, and `source` the text of that file.
    def self.parse_expression_fragment(str, scopes = [], at: nil, source: nil)
      parser = new(str)
      parser.start_fragment(source, *at) if at
      parser.parse_fragment_expression(scopes)
    end

    def start_fragment(source, file, row, col)
      return unless @lexer_adapter

      @file = file
      @fragment_source = source
      @lexer_adapter.start_at(source, file, row, col)
    end

    def parse_fragment_expression(scopes = [])
      @expression_fragment = true
      @scopes = scopes + @scopes
      skip_indent
      next_token
      expression = parse_expression
      skip_whitespace
      error("Expected one expression in string interpolation, got trailing #{@token}") unless @token.type == :EOF
      expression.set_parents!
    end

    def initialize(str)
      if Tungsten.codepoint_lexer?
        @token = Token.new
        @lexer_adapter = Tungsten.new_lexer(str)
      else
        super
      end

      @assigning = []
      @method    = {}
      @unclosed  = []
      @scopes    = [Set.new]
      @in_class_body = false
      @namespace_prefix = nil

      @nested_methods = 0
      @method_name_ahead = false
    end

    def file=(path)
      @file = path
      @lexer_adapter.file = path if @lexer_adapter
    end

    # A trailing `## T` hint runs to the end of its line or group, so in
    # `(e) ## f64 - ~0.5` the `- ~0.5` is hint text. Reject an operator after
    # the type name rather than dropping it (E_PARSE_TYPE_HINT_OPERATOR).
    def validate_type_hint_tail!(hint)
      text = hint.to_s.split("#", 2).first.to_s.strip
      # The type name ends at the first space outside brackets: `## T[m * n]`
      # is one sized type, not `T[m` followed by `* n]`.
      depth = 0
      split_at = text.each_char.with_index.find do |ch, _|
        depth += 1 if "[(<".include?(ch)
        depth -= 1 if "])>".include?(ch) && depth.positive?
        ch == " " && depth.zero?
      end&.last
      return unless split_at

      type_name = text[0...split_at]
      rest = text[split_at..].strip
      return if rest.empty? || !"+-*/%&|^<>=~!".include?(rest[0])

      error("'#{rest}' after '## #{type_name}' is part of the type hint, not an operation; " \
            "parenthesize the cast: '((expr) ## #{type_name}) #{rest}'")
    end

    def error(msg)
      return super unless @lexer_adapter

      row = @token.row || 1
      col = @token.col || 1
      err = Error.new("syntax on line #{row}: #{msg}")
      err.location = Location.new(@file, row, col)
      err.source_code = @fragment_source || string
      err.file_path = @file
      raise err
    end

    def next_token
      before = @token.type
      @first_on_line = before == :NL || before == :DEDENT || (before == :SP && @first_on_line)
      if @lexer_adapter
        @token = @lexer_adapter.next_token
      else
        super
      end
      return @token unless @token.type == :ID_WITH_ARITY && !@method_name_ahead

      @lexer_adapter ? @lexer_adapter.split_arity : split_arity
    end

    # The end of a block swallows the newline after it, so an expression that
    # ends with a block sees the first token of the next line. An operator that
    # can begin a statement does so there: `-n`, `[n, 1]`, `*a, b = list`. Any
    # other one (`.size`, `&& ready`, `* 2`) goes on with the block's value.
    def begins_statement?
      return false unless @first_on_line

      case @token.type
      when :+, :-, :"[", :"[]" then true
      when :* then check(/[[:alpha:]_]/)
      else false
      end
    end

    def scan(pattern)
      @lexer_adapter ? @lexer_adapter.scan(pattern) : super
    end

    def scan_arity
      @lexer_adapter ? @lexer_adapter.scan_arity : super
    end

    def skip(pattern)
      @lexer_adapter ? @lexer_adapter.skip(pattern) : super
    end

    def check(pattern)
      @lexer_adapter ? @lexer_adapter.check(pattern) : super
    end

    def pos
      @lexer_adapter ? @lexer_adapter.pos : super
    end

    def pos=(new_pos)
      if @lexer_adapter
        @lexer_adapter.pos = new_pos
      else
        super
      end
    end

    def string
      @lexer_adapter ? @lexer_adapter.string : super
    end

    def rest
      @lexer_adapter ? @lexer_adapter.rest : super
    end

    def eos?
      @lexer_adapter ? @lexer_adapter.eos? : super
    end

    def parse
      skip_indent

      next_token

      parse_expressions.tap { check_for :EOF }
    end

    # Set location on an AST node from the current token position.
    def locate(node)
      node.set_location(@token.file, @token.row, @token.col) unless node.location_row
      node
    end

    def parse_expressions
      expressions = []

      next_token if @token.type?(:SHEBANG)

      # @todo confirm this is correct regarding dedents
      until @token.type?(:EOF)
        skip_statement_end
        break if @token.type?(:EOF)
        exp = parse_expression(allow_multi_assign: true)
        expressions << finish_statement_expression(exp)
      end

      List.from expressions
    end

    def parse_body
      expressions = []

      until @token.type?(:DEDENT)
        skip_statement_end
        break if @token.type?(:DEDENT)
        exp = parse_expression(allow_multi_assign: true)
        expressions << finish_statement_expression(exp)
      end

      List.from expressions
    end

    def finish_statement_expression(exp)
      skip_statement_end
      exp = parse_statement_continuations(exp)
      while @token.type?(:"|>")
        exp = parse_pipeline_tail(exp)
        skip_statement_end
        exp = parse_statement_continuations(exp)
      end
      exp
    end

    def parse_statement_continuations(exp)
      loop do
        case @token.type
        when :"."
          exp = parse_continuation_call(exp)
          skip_statement_end
        when :INDENT
          next_token
          skip_statement_end
          until @token.type?(:DEDENT) || @token.type?(:EOF)
            if @token.type?(:".")
              exp = parse_continuation_call(exp)
            elsif @token.type?(:ID) && @token.value == "self"
              exp = parse_continuation_call(exp, consume_self: true)
            else
              unexpected "expected continuation call"
            end
            skip_statement_end
          end
          consume :DEDENT unless @token.type?(:EOF)
          skip_statement_end
        else
          return exp
        end
      end
    end

    def parse_continuation_call(receiver, consume_self: false)
      if consume_self
        error "expected 'self' continuation" unless @token.type?(:ID) && @token.value == "self"
        next_token_skip_space
        check_for :"."
      end

      next_token_skip_space
      fused_and_call = @token.type?(:"&(")
      operator_name = case @token.type
                      when :"&(", :"&" then "&"
                      when *DOT_OPERATOR_NAMES then @token.type.to_s
                      end
      check_for :ID, :NAME, :CONSTANT, :KEYWORD, :TYPE, :"&(", :"&", *DOT_OPERATOR_NAMES

      name = operator_name || @token.value.to_s
      name_file = @token.file
      name_row = @token.row
      name_col = @token.col
      next_token
      if @token.type?(:!) && @token.row == name_row && @token.col == name_col + name.length
        name = "#{name}!"
        next_token
      end

      args = parse_call_args(opening_consumed: fused_and_call)
      block = parse_block

      call = if block
               Call.new(receiver, name, args || [], block)
             else
               args ? Call.new(receiver, name, args) : Call.new(receiver, name)
             end
      call.set_location(name_file, name_row, name_col)
      call
    end

    def parse_expression(allow_multi_assign: false)
      start_row = @token.row
      start_file = @token.file
      start_col = @token.col

      if @token.type?(:IVAR) && @token.value.to_s == "@deprecated" && check(/\A[ \t]+["']/)
        next_token_skip_space
        unless @token.type?(:STRING) && !@token.value.strip.empty?
          error "@deprecated needs a nonempty literal message"
        end
        message = @token.value
        next_token_skip_space
        check_for :NL
        skip_statement_end
        definition = parse_expression(allow_multi_assign: true)
        unless definition.is_a?(ClassDef) || definition.is_a?(ModuleDef) || (definition.is_a?(Def) && definition.name)
          error "@deprecated must precede a module, class, method or fn"
        end
        definition.deprecation = message
        return definition
      end

      # `- data` declarations are class-body STATEMENTS; allow_multi_assign
      # is only passed at statement level, which keeps a parenthesized
      # unary minus (`(-(x)).abs`) inside a class body out of this branch.
      if allow_multi_assign && @in_class_body && @token.type?(:-) && check(/\A +[a-zA-Z_]/)
        node = parse_data_declaration
        node.set_location(start_file, start_row, start_col)
        return node
      end

      # `*init, last = v`: a multiple assignment opening with a splat.
      first_splat = allow_multi_assign && @token.type?(:"*")
      if first_splat
        next_token_skip_whitespace
        exp = Splat.new(parse_ternary)
      else
        exp = parse_assignment
      end
      unless exp.location_row
        if (child = first_child_with_location(exp))
          exp.copy_location_from(child)
        else
          exp.set_location(start_file, start_row, start_col)
        end
      end

      # Multiple assignment (statement level): `a, b = b, a`, `a, b = f()`,
      # `(a, b), c = v`, `a, *rest = v`, `@x, h[k], obj.attr = …`.
      if allow_multi_assign && (first_splat || (multi_assign_target?(exp) &&
                                               (@token.type?(:",") || (exp.is_a?(Tuple) && @token.type?(:"=")))))
        return parse_multi_assign(exp, start_file, start_row, start_col)
      end

      # Swap: `a <> b` — desugars to the same destructuring assign the
      # multi-assign path builds: [a, b] = [b, a]. Mirrors the compiled
      # parser's MultiAssign desugar.
      if @token.type?(:"<>")
        exp = Var.new(exp.name) if exp.is_a?(Call) && !exp.obj && (exp.args.nil? || exp.args.empty?) && exp.block.nil?
        error "expected a variable on the left of '<>'" unless exp.is_a?(Var)
        next_token_skip_whitespace
        rhs = parse_ternary
        rhs = Var.new(rhs.name) if rhs.is_a?(Call) && !rhs.obj && (rhs.args.nil? || rhs.args.empty?) && rhs.block.nil?
        error "expected a variable on the right of '<>'" unless rhs.is_a?(Var)
        push_var(exp)
        push_var(rhs)
        value = ArrayLiteral.new([Var.new(rhs.name), Var.new(exp.name)])
        swap = Assign.new(ArrayLiteral.new([Var.new(exp.name), Var.new(rhs.name)]), value)
        swap.set_location(start_file, start_row, start_col)
        return swap
      end

      # Range/Array/Hash followed by -> or { desugars to .each
      if implicit_each?(exp)
        block = parse_block(same_line: start_row)
        if block
          exp = exp.is_a?(Var) && exp.name == "each" ? Call.new(nil, "each", [], block) : Call.new(exp, "each", [], block)
        end
      end

      if @token.type?(:":") && @token.row == start_row
        next_token_skip_space
        exp = Begin.new([exp, parse_assignment_no_control])
      end

      exp = parse_expression_suffix(exp, start_row)
      exp
    end

    # Assign(ArrayLiteral(targets), value). Targets are locals, ivars, cvars,
    # globals, setter templates (`obj.attr` / `h[k]` become a call whose last
    # argument is the hidden MULTI_ASSIGN_VALUE local, see
    # Interpreter#destructure_assign), Splat, or a nested ArrayLiteral. A
    # comma-separated right side becomes an ArrayLiteral.
    def parse_multi_assign(first, start_file, start_row, start_col)
      targets = [ to_multi_assign_target(first) ]
      while @token.type?(:",")
        next_token_skip_whitespace
        if @token.type?(:"*")
          next_token_skip_whitespace
          targets << Splat.new(to_multi_assign_target(parse_ternary))
        else
          targets << to_multi_assign_target(parse_ternary)
        end
      end
      error "a multiple assignment has at most one splat target" if targets.count { |t| t.is_a?(Splat) } > 1
      skip_space
      error "expected '=' after multi-assignment targets" unless @token.type?(:"=")

      next_token_skip_whitespace
      value = parse_assignment_value
      if @token.type?(:",")
        values = [ value ]
        while @token.type?(:",")
          next_token_skip_whitespace
          values << parse_assignment_value
        end
        value = ArrayLiteral.new(values)
      end
      targets.each { |t| push_multi_assign_vars(t) }
      exp = Assign.new(ArrayLiteral.new(targets), value)
      exp.set_location(first.location_file || start_file, first.location_row || start_row,
                       first.location_col || start_col)
      parse_expression_suffix(exp, start_row) # `a, b = b, a if swap`
    end

    MULTI_ASSIGN_VALUE = "__multi_assign_value"

    def multi_assign_target?(node)
      case node
      when Var, InstanceVar, ClassVar, GlobalVar, Tuple, Splat then true
      when Call then node.obj ? (node.name == "[]" || (node.args.empty? && node.block.nil?)) : (node.args.nil? || node.args.empty?) && node.block.nil?
      else false
      end
    end

    def to_multi_assign_target(node)
      case node
      when Var, InstanceVar, ClassVar, GlobalVar
        node
      when Splat
        Splat.new(to_multi_assign_target(node.exp))
      when Tuple
        ArrayLiteral.new(node.elements.map { |e| to_multi_assign_target(e) })
      when Call
        error "invalid multiple assignment target" unless multi_assign_target?(node)
        return Var.new(node.name) unless node.obj

        hidden = Var.new(MULTI_ASSIGN_VALUE)
        if node.name == "[]"
          Call.new(node.obj, "[]=", node.args + [ hidden ])
        else
          Call.new(node.obj, "#{node.name}=", [ hidden ])
        end
      else
        error "invalid multiple assignment target"
      end
    end

    def push_multi_assign_vars(target)
      case target
      when Splat then push_multi_assign_vars(target.exp)
      when ArrayLiteral then target.list.each { |t| push_multi_assign_vars(t) }
      when Call then push_var_name(MULTI_ASSIGN_VALUE)
      else push_var(target)
      end
    end

    def parse_expression_suffix(exp, start_row = @token.row)
      skip_space

      return exp unless @token.suffix?
      return exp if @token.row > start_row
      return exp if exp.is_a?(If) || exp.is_a?(While) || exp.is_a?(Begin) || exp.is_a?(Case)

      keyword = @token.value

      next_token_skip_space

      suffix = parse_assignment_no_control

      exp = case keyword
            when :if
              If.new(suffix, exp)
            when :unless
              If.new(suffix, nil, exp)
            when :while
              While.new(suffix, exp, true)
            when :until
              While.new(Not.new(suffix), exp)
            when :rescue
              Begin.new(exp, nil, suffix, nil)
            when :ensure # @todo
            else
              unexpected
            end

      # A suffix condition can end with a multi-line block (`... .all? ->`
      # plus an indented body) whose dedent already crossed the statement
      # boundary; the next token then legitimately starts the next
      # statement on a later row.
      check_for :SP, :NL, :DEDENT, :EOF, :"=>", :")" unless @token.row > start_row

      exp
    end

    def parse_assignment_no_control(allow_ops: true, allow_suffix: true)
      check_void
      parse_assignment(allow_ops:, allow_suffix:)
    end

    # Right-hand side of an assignment. Postfix `rescue` binds tighter than
    # the assignment operator here (Ruby's `lhs = arg rescue arg`), so
    # `x = e rescue f` parses as `x = (e rescue f)` and binds x to f when e
    # raises — mirrors parser.w's parse_assign_value. Statement-level
    # `stmt rescue handler` still goes through parse_expression_suffix; the
    # same-row / non-block guards keep an enclosing begin's `rescue` clause
    # out of reach.
    def parse_assignment_value
      start_row = @token.row
      value = parse_assignment_no_control
      skip_space
      return value unless @token.keyword?(:rescue) && @token.row == start_row
      return value if value.is_a?(If) || value.is_a?(While) || value.is_a?(Begin) || value.is_a?(Case)

      next_token_skip_space
      fallback = parse_assignment_no_control
      Begin.new(value, nil, fallback, nil)
    end

    def parse_assignment(allow_ops: true, allow_suffix: true)
      exp = parse_ternary

      while true
        case @token.type
        when :SP
          next_token
        when :TYPE_HINT
          # A block, or a declaration without a body, consumes its newline. A
          # hint on the next line is a heading of the lines after it.
          if @first_on_line
            next_token
            next
          end
          # Postfix coercions are expressions, not comments and not limited
          # to assignment RHSes: `$size ## i64`, `(a + b) ## u64`, and
          # native-call results all use this form in Core. Assignment keeps
          # its compact AST::Assign hint below; every other shape gets an
          # explicit node so the interpreter can apply identical wrapping.
          hint = @token.value
          validate_type_hint_tail!(hint)
          next_token
          # A hint names a value, never `<<` / `<-` (a print's value is nil):
          # bind it to the last printed expression.
          if (exp.is_a?(Print) || exp.is_a?(Write)) && exp.args.any?
            exp.args[-1] = TypeHint.new(exp.args[-1], hint).at(exp.args[-1])
          else
            exp = TypeHint.new(exp, hint).at(exp)
          end
        when :"="
          # Typed-target assignment: `x ## i64 = 0`. The lexer ends the hint
          # at "=", so the target arrives wrapped in TypeHint; fold the hint
          # into Assign below so both spellings build identical AST.
          target_hint = nil
          if exp.is_a?(TypeHint) && exp.value.is_a?(Var)
            target_hint = exp.hint
            exp = exp.value
          end
          if exp.is_a?(Call) && exp.name == "[]"
            next_token_skip_whitespace

            exp.name = "[]="
            exp.args << parse_assignment_value
          elsif exp.is_a?(Call) && exp.obj && exp.args.empty? && exp.block.nil?
            # Setter call: receiver.name = value → receiver.name=(value)
            next_token_skip_whitespace
            value = parse_assignment_value
            exp = Call.new(exp.obj, "#{exp.name}=", [value])
          else
            break unless exp.can_assign?

            # @todo check if inside def and assigning Path

            if exp.is_a?(Var) && exp.name == "self"
              error "can't reassign self"
            end

            if exp.is_a?(Call) && exp.name.match?(/.*[?!]\b/)
              error "methods ending in '?' or '!' are invalid assignment targets"
            end

            # seeing an '=' means assign instead
            exp = Var.new(exp.name) if exp.is_a?(Call)

            next_token_skip_whitespace

            if exp.is_a?(Var) && !var?(exp.name)
              @assigning.push exp.name
              value = parse_assignment_value
              @assigning.pop
            else
              value = parse_assignment_value
            end

            push_var(exp)

            # Inline type annotation: a = 34 ## i128
            # Inline memory hint:     a = [] ## reuse  /  a = {} ## recycle
            hint = nil
            if @token.type?(:TYPE_HINT)
              hint = @token.value
              validate_type_hint_tail!(hint)
              next_token
              # Memory hints attach to the RHS allocation node. The Ruby
              # interpreter doesn't implement reuse semantics (heap alloc
              # is fine) but still accepts the hint so files parse cleanly.
              stripped = hint.to_s.strip
              if stripped == "reuse" || stripped == "recycle" || stripped == "reuse_drain"
                if value.respond_to?(:instance_variable_set)
                  value.instance_variable_set(:@reuse_mode, stripped.to_sym)
                end
                hint = nil
              end
            end

            exp = Assign.new(exp, value, hint || target_hint)
          end
        else
          break unless @token.assignment_operator?

          unexpected unless allow_ops

          if compound_call_target?(exp)
            # `h[k] += v` / `obj.attr += v` — desugar to the read-op-write
            # call pair, mirroring the plain `=` branch above. The receiver
            # and index subtrees are shared between the read and the write,
            # so they evaluate twice (the compiled engine does the same;
            # the stage interpreter evaluates them once in total).
            op = @token.type.to_s.chop.to_sym
            next_token_skip_whitespace
            value = parse_assignment_value
            exp = build_compound_call_assign(exp, op, value)
            allow_ops = true
            next
          end

          break unless exp.can_assign?

          if exp.is_a?(Path)
            error "can't reassign a constant"
          end

          if exp.is_a?(Var) && exp.name == "self"
            error "can't reassign self"
          end

          if exp.is_a?(Call) && exp.name != "[]" && !var?(exp.name)
            error "'#{token.type}' before definition of '#{exp.name}'"
          end

          push_var(exp)

          method = @token.type.to_s.chop

          next_token_skip_whitespace

          value = parse_assignment_value

          if method == "||" || method == "&&"
            # ||= / &&= desugar to a plain assign of the short-circuit
            # expression — Assign(x, x || v) — mirroring the self-hosted
            # parser; the interpreter's AssignOp evaluator is
            # arithmetic-only ("unknown compound operator: ||").
            read = exp.is_a?(Call) ? Var.new(exp.name) : exp
            combined = method == "||" ? Or.new(read, value) : And.new(read, value)
            exp = Assign.new(read, combined)
          else
            exp = AssignOp.new(exp, method.to_sym, value)
          end
        end

        allow_ops = true
      end

      exp
    end

    def parse_ternary
      condition = parse_range

      while @token.type?(:"?")
        next_token
        consume_whitespace

        true_body = parse_ternary_branch

        # @todo parse_operator eats the whitespace
        # consume_whitespace
        consume :":"
        consume_whitespace

        false_body = parse_ternary_branch

        # @todo add ternary argument to If.new
        condition = If.new(condition, true_body, false_body)
      end

      condition
    end

    def parse_ternary_branch
      if @token.type?(:KEYWORD)
        keyword = @token.value
        if keyword == :break || keyword == :next || keyword == :return
          next_token
          skip_space
          value = nil
          value = parse_assignment_no_control unless @token.type?(:":")
          refuse_break_value if keyword == :break && value
          return Break.new if keyword == :break
          return Next.new(value) if keyword == :next
          return Return.new(value)
        end
      end

      parse_ternary
    end

    def parse_range
      exp = parse_pipeline

      tt = @token.type
      return exp unless tt == :".." || tt == :"..."

      exclusive = tt == :"..."

      next_token

      # Endless range: 1.. (no right-hand side). ARROW matters because
      # `0.. -> ; ...` is the block-iteration form.
      case @token.type
      when :"]", :")", :",", :NL, :";", :EOF, :DEDENT, :SP, :ARROW
        return RangeLiteral.new(exp, nil, exclusive:)
      end

      old_suppress = @suppress_block
      @suppress_block = true
      right = parse_or
      @suppress_block = old_suppress

      RangeLiteral.new(exp, right, exclusive:)
    end

    def parse_pipeline
      left = parse_composition

      loop do
        next_token while @token.type?(:SP)
        break unless @token.type?(:"|>")

        left = parse_pipeline_tail(left)
      end

      left
    end

    def parse_composition
      left = parse_or
      next_token while @token.type?(:SP)
      return left unless @token.type?(:∘)
      next_token_skip_whitespace
      right = parse_composition
      argument = Var.new("__composition#arg")
      Def.new(nil, [Arg.new(argument.name)], composition_call(left, composition_call(right, argument)))
    end

    def composition_call(operand, argument)
      case operand
      when Var
        Call.new(nil, operand.name, [argument])
      when Call
        if operand.obj && operand.args.empty? && !operand.block
          return Call.new(operand.obj, operand.name, [argument])
        end
        error("composition requires callable names, method references, or closures")
      when Def, Block, BinaryOp
        Call.new(operand, "call", [argument])
      else
        error("composition requires callable names, method references, or closures")
      end
    end

    def mathematical_binary(left, operator, right)
      case operator
      when :↑↑ then Call.new(left, "tetrate", [right])
      when :∩ then Call.new(left, "intersect", [right])
      else BinaryOp.new(left, operator, right)
      end
    end

    def parse_pipeline_tail(left)
      next_token_skip_whitespace

      if @token.type?(:".") || @token.type?(:"&.")
        return parse_atomic_method_suffix(left)
      end

      pipe_target(left, parse_or)
    end

    def pipe_target(left, target)
      case target
      when Call
        if target.obj.is_a?(Self) || (target.obj.is_a?(Var) && target.obj.name == "self")
          Call.new(left, target.name, target.args, target.block)
        elsif target.obj
          Call.new(target.obj, target.name, [left] + target.args, target.block)
        else
          Call.new(nil, target.name, [left] + target.args, target.block)
        end
      when Var
        Call.new(nil, target.name, [left])
      else
        Call.new(target, "call", [left])
      end
    end

    def self.parse_operator(name, next_op, node, operators, right_assoc = false)
      operator_assignment =
        if node
          ""
        else
          "operator = @token.type"
        end

      left_assignment =
        if node
          node
        else
          "mathematical_binary(left, operator, right)"
        end

      class_eval %Q[
        def parse_#{name}
          left = parse_#{next_op}

          while true
            case @token.type
            when :SP
              next_token
            when #{operators.map { |x| ":'" + x.to_s + "'" }.join(', ') }
              return left if begins_statement?

              check_void_value(left)

              #{operator_assignment}
              place = operator_place

              next_token_skip_whitespace

              right = parse_#{ right_assoc ? name : next_op }
              left = (#{left_assignment}).set_location(*place)
            else
              return left
            end
          end
        end
      ]
    end

    parse_operator :or,          :and,         "Or.new left, right",  %i[||]
    parse_operator :and,         :in_test,     "And.new left, right", %i[&&]

    # `lhs in (a b c)` — membership test with space-separated tuple RHS.
    # Precedence sits between logical `&&` and comparison operators so
    # `c in (0x28 0x29) && other` parses without parentheses around the
    # membership test. Lowered by the compiler to a flat OR chain of
    # equality comparisons.
    def parse_in_test
      left = parse_cmp

      while @token.type == :SP
        next_token
      end

      return left unless @token.type == :KEYWORD && @token.value == :in

      check_void_value(left)
      next_token_skip_whitespace

      unless @token.type == :"("
        error("`in` requires a parenthesized tuple on the right-hand side")
      end
      next_token_skip_whitespace

      elements = []
      # Tuple elements are space-separated values, not paren-less calls:
      # suppress spaced-arg consumption so `(A B)` parses as two elements
      # rather than the call `A(B)`.
      prev_no_spaced = @no_spaced_call_args
      @no_spaced_call_args = true
      begin
        until @token.type == :")"
          if @token.type == :EOF
            error("unterminated `in` tuple")
          end
          elements << parse_cmp
          while @token.type == :SP || @token.type == :NL
            next_token
          end
        end
      ensure
        @no_spaced_call_args = prev_no_spaced
      end

      if elements.empty?
        error("`in` tuple must have at least one element")
      end

      consume :")"
      AST::InTest.new(left, elements)
    end

    def cmp_operator?(type)
      case type
      when :<, :<=, :>, :>=, :<=>, :∈, :∉, :⊆
        true
      else
        false
      end
    end

    def chainable_cmp_operator?(type)
      case type
      when :<, :<=, :>, :>=, :∈, :∉, :⊆
        true
      else
        false
      end
    end

    # Where the operator is: an error in the operation is reported there.
    def operator_place
      [ @token.file, @token.row, @token.col ]
    end

    def parse_cmp
      left = parse_eql
      next_token while @token.type?(:SP)
      return left unless cmp_operator?(@token.type)

      parse_cmp_tail(left)
    end

    def parse_cmp_tail(left)
      chain = nil
      while true
        operator = @token.type
        cmp_row = @token.row
        cmp_col = @token.col
        place = operator_place
        next_token_skip_whitespace
        right = parse_eql
        next_token while @token.type?(:SP)
        if operator == :<=>
          left = BinaryOp.new(left, operator, right).set_location(*place)
        else
          continues = chainable_cmp_operator?(@token.type)
          hidden = (continues || operator == :∈ || operator == :∉) ? "__comparison##{cmp_row}_#{cmp_col}" : nil
          saved = continues ? Assign.new(Var.new(hidden.to_s), right) : right
          comparison = case operator
                       when :∈, :∉
                         element = Var.new(hidden.to_s + "_element")
                         test = Call.new(saved, "include?", [element])
                         test = Not.new(test) if operator == :∉
                         Begin.new([Assign.new(element, left), test])
                       when :⊆ then Call.new(left, "subset?", [saved])
                       else BinaryOp.new(left, operator, saved).set_location(*place)
                       end
          if continues
            if chain.nil?
              chain = [comparison]
            else
              chain << comparison
            end
            left = Var.new(hidden.to_s)
          elsif !chain.nil? && !chain.empty?
            idx = chain.length - 1
            left = comparison
            while idx >= 0
              left = And.new(chain[idx], left)
              idx -= 1
            end
            chain.clear
          else
            left = comparison
          end
        end
        break unless cmp_operator?(@token.type)
      end
      left
    end
    parse_operator :eql,         :logical_or,  nil,                   %i[== != =~ ≈]
    parse_operator :logical_and, :shift,       nil,                   %i[& .& ∩]

    # Override parse_shift: << at the start of a new line is Print (puts), not binary shift.
    # "<<" is puts anytime it is the first thing on a line; append requires a left-hand side on the same line.
    def parse_shift
      start_row = @token.row
      left = parse_add_or_sub

      while true
        case @token.type
        when :SP
          next_token
        when :">>"
          check_void_value(left)
          method = @token.type
          place = operator_place
          next_token_skip_whitespace
          right = parse_add_or_sub
          left = BinaryOp.new(left, method, right).set_location(*place)
        when :"<<"
          return left if @token.row > start_row
          check_void_value(left)
          method = @token.type
          place = operator_place
          next_token_skip_whitespace
          right = parse_add_or_sub
          left = BinaryOp.new(left, method, right).set_location(*place)
        when :".<<", :".>>"
          # Dot-prefix shifts share shift precedence with the
          # scalar counterparts. Always elementwise — `.<< ` at line start
          # is still a parse error since the lexer requires whitespace
          # AROUND the operator (see CodepointLexer's `when 46` block).
          check_void_value(left)
          method = @token.type
          place = operator_place
          next_token_skip_whitespace
          right = parse_add_or_sub
          left = BinaryOp.new(left, method, right).set_location(*place)
        else
          return left
        end
      end
    end

    # Dot-prefix elementwise operators (.+ .- .* ./ .| .& .^
    # .<< .>>) ride at the same precedence as their scalar counterparts
    # (Julia convention).
    parse_operator :add_or_sub,  :mul_or_div,  nil,                   %i[+ - %+ %- .+ .- ±]
    parse_operator :mul_or_div,  :pow,         nil,                   %i[* / // ⊙ ⊗ % %* .* ./]
    parse_operator :pow,         :unary,       nil,                   %i[** %** ↑↑], right_assoc: true

    # Override parse_logical_or to handle | and » with compound unit scanning.
    # After | or », we try scanning a UNIT_STRING (e.g. m/s, kg·m/s²) directly
    # from the raw input. If a compound unit is found, we use it as-is instead
    # of normal expression parsing (which can't handle / or * without spaces).
    def parse_logical_or
      left = parse_logical_and

      while true
        case @token.type
        when :SP
          next_token
        when :∪
          next_token_skip_whitespace
          left = Call.new(left, "union", [parse_logical_and])
        when :|, :"»"
          check_void_value(left)
          method = @token.type
          place = operator_place

          saved_pos = pos
          scan(/\s+/)
          unit_match = scan(UNIT_STRING)

          # Check for "per" as "/" synonym (e.g. "furlongs per fortnight")
          if unit_match
            per_pos = pos
            if scan(/\s+per\s+/)
              den_match = scan(UNIT_STRING)
              if den_match
                unit_match = "#{unit_match}/#{den_match}"
              else
                self.pos = per_pos
              end
            end
          end

          if unit_match && (unit_match =~ /[\/\*·⋅\^]/ || (Units.known?(unit_match) && !check(/\s*\(/)))
            next_token
            left = BinaryOp.new(left, method, Var.new(unit_match)).set_location(*place)
          else
            self.pos = saved_pos
            next_token_skip_whitespace
            right = parse_logical_and
            left = BinaryOp.new(left, method, right).set_location(*place)
          end
        when :"^"
          check_void_value(left)
          method = @token.type
          place = operator_place
          next_token_skip_whitespace
          right = parse_logical_and
          left = BinaryOp.new(left, method, right).set_location(*place)
        when :".|", :".^"
          # Dot-prefix bitwise-or / bitwise-xor share the
          # logical_or precedence slot with their scalar counterparts.
          check_void_value(left)
          method = @token.type
          place = operator_place
          next_token_skip_whitespace
          right = parse_logical_and
          left = BinaryOp.new(left, method, right).set_location(*place)
        else
          return left
        end
      end
    end

    def parse_unary
      operator = @token.type

      case operator
      when :"!"
        parse_negation
      when :"√"
        # `√expr` ⇒ `expr.sqrt` — mirrors the compiled parser. Recursing
        # through parse_unary keeps superscripts inside: √x² = √(x²).
        next_token
        unexpected "whitespace following unary operator" if @token.whitespace?
        check_void
        Call.new(parse_unary, "sqrt")
      when :+, :-, :~, :"%+", :"%-"
        next_token
        skip_space if operator == :-

        unexpected "whitespace following unary operator" if @token.whitespace?

        check_void

        Call.new(parse_unary, operator.to_s)
      else
        return parse_atomic_with_method unless signed_number_before_method?

        @token.value = @token.value.delete_prefix("-")
        Call.new(parse_atomic_with_method, "-")
      end
    end

    # The sign of a number is an operator: `-2.7.floor` is `-(2.7.floor)`.
    def signed_number_before_method?
      @token.value.is_a?(::String) && @token.value.start_with?("-") && @token.value.match?(/\d/) &&
        %i[INT DECIMAL FLOAT].include?(@token.type) && check(/\.[[:alpha:]_]/)
    end

    def parse_negation
      next_token
      unexpected "whitespace following bang" if @token.whitespace?
      Not.new parse_unary
    end

    def parse_atomic_with_method
      primary_type = @token.type
      # A space before a unit requests a quantity, even for a bound name.
      spaced_unit = primary_type == :QUANTITY && string.getbyte(pos - @token.value[1].bytesize - 1) == 32
      atomic = parse_atomic
      if primary_type == :QUANTITY && atomic.is_a?(QuantityLiteral)
        product = bound_quantity(atomic) unless spaced_unit
        if product
          atomic = product
        elsif @expression_fragment && atomic.unit_string.match?(/\A[[:alpha:]]+\z/) &&
              !Units.resolve_unit(atomic.unit_string) && !Units.known?(atomic.unit_string)
          error("Expected one expression in string interpolation, got trailing #{atomic.unit_string}")
        end
      elsif primary_type == :ID && atomic.is_a?(Var) && !@token.type?(:"=") && !@token.type?(:TYPE_HINT)
        name = atomic.name.to_s
        if name.length > 1 && !factor_bound?(name) && !product_assignment_target?
          product = adjacent_product(name)
          atomic = product.at(atomic) if product
        end
      end
      if (@token.type == :"!" || @token.type == :PRIMORIAL) &&
         !string.byteslice(0, pos - 1).match?(/\s\z/)
        product_receiver = primary_type == :"(" ||
          ((primary_type == :INT || primary_type == :ID || primary_type == :IVAR ||
            primary_type == :CVAR || primary_type == :GLOBAL || primary_type == :PARG ||
            primary_type == :CONSTANT) &&
           (atomic.is_a?(Int) || atomic.is_a?(Var) || atomic.is_a?(InstanceVar) ||
            atomic.is_a?(ClassVar) || atomic.is_a?(GlobalVar)) &&
           !(atomic.is_a?(Var) && atomic.name.end_with?("!")))
        if product_receiver
          name = @token.type == :"!" ? "factorial" : "primorial"
          location = [@token.file, @token.row, @token.col]
          next_token
          atomic = Call.new(atomic, name, [])
          atomic.set_location(*location)
        end
      end

      # Handle: <quantity> of <substance>
      # After parse_atomic, @token is :SP (space after the unit) and scanner pos
      # is past that space, pointing at "of ...". We check @token is :SP and
      # scan "of" + substance words directly from the raw scanner.
      if atomic.is_a?(QuantityLiteral) && @token.type?(:SP)
        saved_pos = pos
        if scan(/of\s+/)
          words = []
          while (word = scan(/[a-z_]+/i))
            words << word
            sp = pos
            unless scan(/\s+/) && check(/[a-z_]/i)
              self.pos = sp
              break
            end
          end
          if words.any?
            next_token # re-sync @token with scanner position
            atomic = Call.new(atomic, "of", [StringLiteral.new(words.join(" "))])
          else
            self.pos = saved_pos
          end
        end
      end

      parse_atomic_method_suffix(atomic)
    end

    def parse_atomic_method_suffix(atomic)
      # @todo lots of body
      while true
        break if begins_statement?

        case @token.type
        # + receiver.id(...args)
        #           .sum        ^-- HERE
        when :NL
          case atomic
          when ClassDef, ModuleDef, Def
            # no chaining
            break
          else
            # continue chaining
          end

          if method_continuation_after_newline?
            next_token_skip_whitespace
          else
            break
          end
        when :".", :"&."
          safe = @token.type?(:"&.")
          next_token_skip_space
          # Inside brackets the compiled lexer emits no NL tokens, so a
          # trailing dot may continue the chain on the next line:
          #   (a +
          #    b.
          #      method)
          skip_whitespace if @token.type?(:NL) && inside_brackets?
          # :TYPE included so reserved type names double as method names
          # after a dot (`Tensor.bf16`) — the compiled parser accepts this.
          fused_and_call = @token.type?(:"&(")
          operator_name = case @token.type
                          when :"&(", :"&" then "&"
                          when *DOT_OPERATOR_NAMES then @token.type.to_s
                          end
          check_for :ID, :NAME, :CONSTANT, :KEYWORD, :TYPE, :"&(", :"&", *DOT_OPERATOR_NAMES

          name = operator_name || @token.value.to_s
          name_file = @token.file
          name_row = @token.row
          name_col = @token.col
          next_token
          if @token.type?(:!) && @token.row == name_row && @token.col == name_col + name.length
            name = "#{name}!"
            next_token
          end

          args = parse_call_args(opening_consumed: fused_and_call)
          block = parse_block

          atomic = if block
                     Call.new(atomic, name, args || [], block)
                   else
                     args ? Call.new(atomic, name, args) : Call.new(atomic, name)
                   end
          atomic.safe = safe
          atomic.set_location(name_file, name_row, name_col)
        when :MAP
          # A bound denominator in x/r[i] belongs to parse_mul_or_div.
          # Without a binding, xs/sq[i] indexes the mapped result.
          divisor = check(/[\p{L}\p{N}_]+[?!]?(?=\[)/)
          if divisor && @scopes.any? { |scope| scope.include?(divisor) }
            @token.type = :/
            break
          end

          # /method     → .map { |__x| __x.method }
          # /method(a)  → .map { |__x| __x.method(a) }
          # /method:op  → .map { |__x| __x.method }.reduce { |__a, __x| __a op __x }
          # /Σ(poly)    → Σ(x -> poly, source)  (closed-form sum)
          next_token # consume MAP
          name = @token.value.to_s
          next_token

          args = parse_call_args
          if name == "Σ" || name == "∫"
            atomic = rewrite_math_pipeline(atomic, name, args)
          else
            x_var = Var.new("__x")
            body = args ? Call.new(x_var, name, args) : Call.new(x_var, name)
            map_block = Block.new([Arg.new("__x")], body)
            atomic = Call.new(atomic, "map", [], map_block)
          end

          # Check for :reduce suffix
          if name != "Σ" && name != "∫" && @token.type?(:SYMBOL)
            op = AST.intern_name_without_prefix(@token.value, ":")
            next_token
            a_var = Var.new("__a")
            x_var2 = Var.new("__x")
            reduce_body = if VALID_METHOD_NAMES.include?(op.to_sym)
                            BinaryOp.new(a_var, op.to_sym, x_var2)
                          else
                            Call.new(a_var, op, [x_var2])
                          end
            reduce_block = Block.new([Arg.new("__a"), Arg.new("__x")], reduce_body)
            atomic = Call.new(atomic, "reduce", [], reduce_block)
          end
        when :"[]="
          error "expected space after ']', e.g. array[i] = value"
        when :"[]"
          check_void_value(atomic)

          next_token_skip_space

          atomic = Call.new(atomic, "[]")
        when :"["
          check_void_value(atomic)

          next_token_skip_whitespace

          args = []
          while !@token.type?(:"]")
            args << parse_assignment_no_control
            skip_space
            if @token.type?(:",")
              next_token_skip_whitespace
            else
              skip_whitespace
              check_for_one :"]"
              break
            end
          end

          next_token_skip_space

          atomic = Call.new(atomic, "[]", args)
        when :"++"
          break unless atomic.can_assign? || compound_call_target?(atomic)
          next_token
          atomic = increment_node(atomic, :+)
        when :"--"
          break unless atomic.can_assign? || compound_call_target?(atomic)
          next_token
          atomic = increment_node(atomic, :-)
        when :SUPERSCRIPT
          exp_str = @token.value
          digits = exp_str.chars.map { |c| Tungsten::Units::SUPERSCRIPT_DIGITS[c] || c }.join
          exponent = Int.new(digits.to_i)
          next_token
          atomic = BinaryOp.new(atomic, :**, exponent)
          if @token.type?(:ID) && factor_bound?(@token.value.to_s)
            atomic = BinaryOp.new(atomic, :*, parse_pow)
          end
        when :GLOBAL
          prev_byte_pos = pos - @token.value.bytesize - 1
          break if prev_byte_pos < 0 || [32, 9, 10, 13].include?(string.getbyte(prev_byte_pos))

          field = @token.value.to_s.delete_prefix("$")
          loc_file = @token.file
          loc_row = @token.row
          loc_col = @token.col
          next_token
          atomic = Call.new(atomic, "$#{field}", [])
          atomic.set_location(loc_file, loc_row, loc_col)
        else
          break
        end
      end

      atomic
    end

    def implicit_each?(node)
      return false unless @token.type?(:"->") || @token.type?(:"{")
      return false if node.is_a?(Def) || node.is_a?(Fn)
      return false if @token.row != node.location_row  # must be same line
      true
    end


    def parse_atomic
      case @token.type
      when :"("
        parse_grouped_expression
      when :"&("
        parse_block_call
      when :"["
        parse_array_literal
      when :"{"
        parse_hash_literal

      when :".", :"&."
        parse_atomic_method_suffix(Var.new("self"))

      when :"[]"
        node_and_next_token ArrayLiteral.new

      when :"::"
        parse_global_path
      when :"->"
        parse_method
      when :LAMBDA_ARITY
        parse_lambda_with_arity

      when :WORD_ARRAY
        parse_word_array
      when :SYMBOL_ARRAY
        parse_symbol_array
      when :DECIMAL_ARRAY
        parse_decimal_array
      when :FLOAT_ARRAY
        parse_float_array

      when :SYMBOL
        node_and_next_token Symbol.new(@token.value)

      when :TRUE
        node_and_next_token Boolean.new(true)
      when :FALSE
        node_and_next_token Boolean.new(false)

      when :NIL
        node_and_next_token Nil.new

      when :STRING
        node_and_next_token StringLiteral.new(@token.value)
      when :REGEX
        pattern, options = @token.value
        node_and_next_token RegexLiteral.new(pattern, options)
      when :STRING_INTERP
        parts = @token.value.map do |type, val, row, col|
          if type == :str
            StringLiteral.new(val)
          else
            at = [ @token.file, row, col ] if row
            Tungsten::Parser.parse_expression_fragment(val, @scopes, at: at, source: @fragment_source || string)
          end
        end
        node_and_next_token StringInterpolation.new(parts)
      when :CODEPOINT
        node_and_next_token Char.new(@token.value)
      when :CHAR
        node_and_next_token Char.new(@token.value)
      when :CURRENCY
        num_str, prefix, suffix = @token.value
        sym = [prefix, suffix&.delete("/-")].compact.join
        node_and_next_token CurrencyLiteral.new(num_str, sym)
      when :PERCENTAGE
        num_str, num_type = @token.value
        node_and_next_token PercentageLiteral.new(num_str, num_type)
      when :QUANTITY
        node_and_next_token parse_quantity_token
      when :MEASUREMENT
        node_and_next_token parse_measurement_token
      when :MEASURED_QUANTITY
        node_and_next_token parse_measured_quantity_token
      when :DECIMAL
        node_and_next_token Decimal.new(@token.value)
      when :FLOAT
        node_and_next_token Float.new(@token.value)
      when :INT
        node_and_next_token Int.new(@token.value)
      when :WVALUE
        node_and_next_token AST::WValue.new(@token.value)

      when :CIDR6
        node_and_next_token AST::CIDR6.new(@token.value)
      when :CIDR4
        node_and_next_token AST::CIDR4.new(@token.value)
      when :IP6
        node_and_next_token AST::IP6.new(@token.value)
      when :IP4
        node_and_next_token AST::IP4.new(@token.value)

      when :UUID
        node_and_next_token AST::UUID.new(@token.value)

      when :DATETIME
        node_and_next_token AST::DateTime.new(@token.value)
      when :TIME
        node_and_next_token AST::TimeLiteral.new(@token.value)
      when :DATE
        node_and_next_token AST::Date.new(@token.value)
      when :WEEK
        node_and_next_token AST::Week.new(@token.value)
      when :MONTH
        node_and_next_token AST::Month.new(@token.value)
      when :RATIONAL
        node_and_next_token AST::RationalLiteral.new(@token.value)

      when :DURATION
        node_and_next_token AST::Duration.new(@token.value)

      when :COLOR
        v = @token.value
        node_and_next_token AST::ColorLiteral.new(v[0], v[1], v[2], v[3])

      when :KEY
        node_and_next_token KeyLiteral.new(@token.value)

      when :BYTE_ARRAY
        node_and_next_token ByteArrayLiteral.new(@token.value)
      when :BYTE_ARRAY_INTERP
        parts = @token.value.map do |type, val|
          if type == :bytes
            ByteArrayLiteral.new(val)
          else
            Tungsten::Parser.parse(val)
          end
        end
        node_and_next_token ByteArrayInterpolation.new(parts)

      when :IVAR
        node_and_next_token InstanceVar.new(@token.value.to_s)
      when :REGEX_CAPTURE
        node_and_next_token GlobalVar.new("$#{@token.value}")
      when :PARG
        node_and_next_token Var.new("__arg#{@token.value.to_s.delete_prefix("@")}")
      when :CVAR
        node_and_next_token ClassVar.new(@token.value.to_s)
      when :CONSTANT
        parse_var_or_call
      when :GLOBAL
        node_and_next_token GlobalVar.new(@token.value.to_s)
      when :UNDERSCORE

      when :"$~", :"$?"
      when :MAGIC_INDEX # $[0-9]
      when :MAGIC_LINE
        node_and_next_token MagicConstant.new(:__LINE__)
      when :MAGIC_FILE
        node_and_next_token MagicConstant.new(:__FILE__)
      when :MAGIC_DIR
        node_and_next_token MagicConstant.new(:__DIR__)

      when :CLASS
        parse_class

      when :KEYWORD
        case @token.value
        when :alias
          parse_alias
        when :begin
          parse_begin
        when :break
          parse_break
        when :case
          parse_case
        when :continue
          parse_continue
        when :fn
          parse_fn
        when :if
          parse_if
        when :in
          parse_in
        when :loop
          parse_loop_forever
        when :is
          parse_is
        when :trait
          parse_trait
        when :load
          parse_load
        when :method
          parse_method
        when :module
          parse_module
        when :next
          parse_next
        when :on
          parse_on_guard
        when :raise
          parse_raise
        when :recase
          parse_recase
        when :return
          parse_return
        when :super
          parse_super
        when :unless
          parse_unless
        when :use
          parse_use
        when :until
          parse_loop Until
        when :while
          parse_loop While
        when :when
          parse_when_chain
        when :with
          if with_loop_start?
            parse_with
          else
            node_and_next_token Var.new(@token.value.to_s)
          end
        when :yield
          parse_yield
        else
          unexpected
        end

      when :TYPE
        type_name = @token.value
        loc_file = @token.file
        loc_row = @token.row
        loc_col = @token.col
        next_token
        # A local or parameter spelled like the type (`u8 = [1, 2]`) is a
        # variable: `u8[1]` indexes it. Every enclosing scope counts, as in
        # the compiled parser (method bodies read top-level variables).
        if @token.type?(:"[") && @scopes.none? { |scope| scope.include?(type_name.to_s) }
          # Typed array: i128[1000]
          next_token_skip_whitespace
          size = parse_assignment_no_control
          check_for :"]"
          next_token
          TypedArray.new(type_name, size)
        else
          parse_var_or_call_tail(type_name, false, loc_file, loc_row, loc_col)
        end

      when :ID, :NAME
        # Like the tree walker, execute a parallel with serially.
        if @token.value == "parallel" && check(/[ \t]+with[ \t]+\S+[ \t]+in\b/)
          next_token_skip_whitespace
          parse_with(parallel: true)
        else
          parse_var_or_call
        end

      when :"<<"
        next_token_skip_whitespace
        Print.new([parse_assignment])
      when :"<!"
        next_token_skip_whitespace
        Raise.new(parse_assignment)
      when :"<-"
        next_token_skip_whitespace
        Write.new([parse_assignment])

      when :DEDENT
        # do nothing

      else
        unexpected
      end
    end

    def parse_array_literal
      list = []

      open("array literal") do
        next_token_skip_whitespace_all

        while !@token.type?(:"]")
          exp = if @token.type?(:"*")
                  next_token_skip_whitespace_all
                  Splat.new(parse_assignment_no_control)
                else
                  parse_assignment_no_control
                end

          list << exp

          skip_whitespace_all

          if @token.type?(:",")
            next_token_skip_whitespace_all
          else
            skip_whitespace_all
            check_for :"]"
            break
          end
        end

        next_token_skip_space
      end

      ArrayLiteral.new(list)
    end

    def parse_begin
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token
      skip_statement_end

      body = with_indent { parse_body }

      rescue_var = nil
      rescue_body = nil
      if @token.keyword?(:rescue)
        next_token_skip_space
        if @token.type?(:ID)
          rescue_var = @token.value.to_s
          next_token
          # Typed rescue: rescue e : ErrorType — discard type for now
          skip_space
          if @token.type?(:":")
            next_token_skip_space
            check_for :NAME, :CONSTANT
            next_token
          end
        end
        skip_statement_end
        rescue_body = with_indent { parse_body }
      end

      ensure_body = nil
      if @token.keyword?(:ensure) || @token.keyword?(:always)
        next_token
        skip_statement_end
        ensure_body = with_indent { parse_body }
      end

      node = Begin.new(body, rescue_var, rescue_body, ensure_body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_raise
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_space
      value = parse_assignment_no_control
      # Two-argument form `raise ExceptionClass, "message"` builds the
      # instance (`ExceptionClass.new("message")`), as the compiler's parser does.
      if @token.type?(:",")
        next_token_skip_whitespace
        value = Call.new(value, "new", [parse_assignment_no_control])
      end
      node = Raise.new(value)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_exception_handler(body)
      body
    end

    def parse_continue = parse_next

    def parse_alias
      next_token_skip_space
      check_for :ID, :SYMBOL
      new_name = @token.value.to_s
      next_token_skip_space
      check_for :ID, :SYMBOL
      old_name = @token.value.to_s
      next_token
      Alias.new(new_name, old_name)
    end
    def parse_in
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_space
      # Parse colon-separated namespace path: in Tungsten:Forge:H2
      # Lexer tokenizes "Tungsten:Forge:H2" as NAME("Tungsten") SYMBOL(":Forge") SYMBOL(":H2")
      check_for :NAME
      parts = [@token.value.to_s]
      next_token
      while @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
        parts << AST.intern_name_without_prefix(@token.value, ":")
        next_token
      end
      @namespace_prefix = AST.intern_name(parts.join(":"))

      node = Nil.new
      node.set_location(loc_file, loc_row, loc_col)
      node
    end
    def parse_is
      next_token_skip_space
      check_for :NAME
      name = @token.value
      next_token
      Is.new(name)
    end

    def parse_trait
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace
      check_for :NAME
      name = @token.value
      next_token
      skip_statement_end

      if @token.type?(:INDENT)
        previous_in_class_body = @in_class_body
        @in_class_body = true
        begin
          body = with_indent { parse_body }
        ensure
          @in_class_body = previous_in_class_body
        end
      else
        body = List.new
      end

      node = TraitDef.new(name, body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end
    def parse_load      = unexpected "load not yet implemented"
    def parse_use
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col

      # Scan the path directly from source as raw text.
      # Supports: use argon, use hammer/connection, use tungsten-hammer, use "path"
      skip(/[ \t]+/)
      if check(/"/)
        next_token_skip_space
        path = @token.value
        next_token
      else
        path = scan(/[^\s;#]+/).to_s
        next_token
      end

      node = Use.new(path)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end
    def parse_with(parallel: false)
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace
      bindings = []

      # Class/trait body constraint clause: `with T in (Type1 Type2 ...)` —
      # generic-constraint metadata for monomorphization. The tree-walking
      # interpreter erases generics, so consume it as a no-op; the compiled
      # parser collects it and emits Nil into the body the same way.
      if @in_class_body && name_like_token? && check(/ in \(/)
        next_token_skip_whitespace  # past the type-param name
        next_token_skip_whitespace  # past `in`
        consume :"("
        until @token.type?(:")") || @token.type?(:EOF)
          next_token
        end
        consume :")"
        node = Nil.new
        node.set_location(loc_file, loc_row, loc_col)
        return node
      end

      loop do
        check_for :ID, :NAME
        var = Var.new(@token.value.to_s)
        next_token_skip_whitespace

        unless @token.keyword?(:in)
          unexpected "expecting 'in'"
        end
        next_token_skip_whitespace

        expr = parse_assignment_no_control
        bindings << [var, expr]

        break unless @token.type?(:",")
        error("parallel with supports only a single binding") if parallel
        next_token_skip_whitespace
      end

      skip_statement_end
      body = with_lexical_scope do
        bindings.each { |var, _| push_var(var) }
        with_indent { parse_body }
      end
      node = With.new(bindings, body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end
    # -- Platform guard blocks --
    #
    #   on macos
    #     -> clock_ms; ...
    #
    #   on linux && x86_64 with io_uring
    #     -> submit(...); ...
    #
    # Grammar:
    #   target_guard   := target_or (with_clause)*
    #   target_or      := target_and ('||' target_and)*
    #   target_and     := target_not ('&&' target_not)*
    #   target_not     := '!' target_not | target_primary
    #   target_primary := IDENT | '(' target_or ')'
    #   with_clause    := 'with' IDENT
    #
    def parse_on_guard
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_space

      predicate = parse_target_or
      capabilities = []
      while @token.keyword?(:with)
        next_token_skip_space
        check_for :ID, :NAME
        capabilities << @token.value.to_s
        next_token_skip_space
      end

      skip_statement_end
      body = with_indent { parse_body }

      node = OnGuard.new(predicate, capabilities, body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_target_or
      left = parse_target_and
      while @token.type?(:"||")
        next_token_skip_space
        left = TargetOr.new(left, parse_target_and)
      end
      left
    end

    def parse_target_and
      left = parse_target_not
      while @token.type?(:"&&")
        next_token_skip_space
        left = TargetAnd.new(left, parse_target_not)
      end
      left
    end

    def parse_target_not
      if @token.type?(:"!")
        next_token_skip_space
        TargetNot.new(parse_target_not)
      else
        parse_target_primary
      end
    end

    def parse_target_primary
      if @token.type?(:"(")
        next_token_skip_space
        expr = parse_target_or
        consume :")"
        skip_space
        expr
      else
        check_for :ID, :NAME
        name = @token.value.to_s
        next_token_skip_space
        TargetDesignator.new(name)
      end
    end

    def parse_global_path
      next_token
      check_for :NAME, :CONSTANT
      names = [@token.value.to_s]
      next_token
      while @token.type?(:"::")
        next_token
        check_for :NAME, :CONSTANT
        names << @token.value.to_s
        next_token
      end
      Path.global(names)
    end

    def parse_word_array
      words = scan_word_array_body
      ArrayLiteral.new(words.map { |w| StringLiteral.new(w) })
    end

    def parse_symbol_array
      words = scan_word_array_body
      ArrayLiteral.new(words.map { |w| Symbol.new(w) })
    end

    # %d[1.0 2.5 3.75] — a plain array of Decimal literals.
    def parse_decimal_array
      words = scan_word_array_body
      ArrayLiteral.new(words.map { |w| Decimal.new(w) })
    end

    # %f32[…] / %f64[…] — this engine has no typed buffers, so both desugar
    # to a plain array of Float literals (the width is accepted and dropped).
    def parse_float_array
      words = scan_word_array_body
      ArrayLiteral.new(words.map { |w| Float.new(w) })
    end

    def scan_word_array_body
      words = []
      scan(/\s*/)
      until scan(/\]/)
        error "unterminated word array" if eos?
        if scan(/#[^\n]*/)
          scan(/\s*/)
          next
        end
        word = scan(/[^\s\]#]+/)
        error "unexpected token in word array" unless word
        words << word
        scan(/\s*/)
      end
      next_token
      words
    end

    def parse_case
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_space

      # Condition-less case: `case` followed by newline, each `when` is a boolean guard
      conditionless = @token.type?(:NL) || @token.type?(:";")

      receiver = conditionless ? nil : parse_assignment_no_control
      skip_statement_end

      whens = []
      else_body = nil

      case_arrow_stop = -> {
        @token.type?(:DEDENT) || @token.type?(:EOF) || @token.type?(:")") ||
          @token.type?(:"]") || @token.type?(:"}") || @token.type?(:",")
      }

      parse_arrow_clauses = -> do
        until case_arrow_stop.call
          skip_statement_end
          break if case_arrow_stop.call

          if @token.type?(:"=>")
            # Catch-all: => body
            next_token_skip_space
            else_body = parse_arrow_case_body
          else
            conditions = [parse_expression]
            while @token.comma?
              next_token_skip_whitespace
              conditions << parse_expression
            end
            skip_space
            consume :"=>"
            skip_space
            body = parse_arrow_case_body
            whens << [conditions, body]
          end
        end
      end

      if @token.keyword?(:when)
        # when clauses are at the same indent level as case
        whens, else_body = parse_when_clauses
      elsif conditionless
        parse_arrow_clauses.call
      elsif !conditionless && @token.type?(:INDENT)
        # Arrow-style clauses are indented
        with_indent do
          if @token.keyword?(:when)
            whens, else_body = parse_when_clauses
          else
            parse_arrow_clauses.call
          end
        end
      else
        parse_arrow_clauses.call
      end

      node = CaseExpr.new(receiver, whens, else_body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_when_chain
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      whens, else_body = parse_when_clauses
      node = CaseExpr.new(nil, whens, else_body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_when_clauses
      whens = []
      else_body = nil

      skip_statement_end

      while @token.keyword?(:when)
        next_token_skip_space

        conditions = [parse_assignment_no_control]
        while @token.comma?
          next_token_skip_whitespace
          conditions << parse_assignment_no_control
        end

        whens << [conditions, parse_when_clause_body]
        skip_statement_end
      end

      if @token.keyword?(:else)
        next_token
        else_body = parse_when_clause_body
      end

      [whens, else_body]
    end

    def parse_when_clause_body
      if @token.keyword?(:then)
        next_token_skip_space
        # Like the indented body, this is a statement position, including
        # control flow and its same-line modifiers.
        return parse_expression
      elsif @token.type?(:NL) || @token.type?(:";")
        skip_statement_end
        with_indent { parse_body }
      else
        skip_space
        parse_assignment_no_control
      end
    end

    def parse_arrow_case_body
      if @token.type?(:NL) || @token.type?(:";")
        skip_whitespace
        if @token.type?(:INDENT)
          with_indent { parse_body }
        else
          Nil.new
        end
      else
        body = [parse_assignment_no_control]
        while @token.type?(:";")
          next_token_skip_space
          break if @token.type?(:NL) || @token.type?(:EOF) || @token.type?(:DEDENT) ||
                   @token.type?(:")") || @token.type?(:"]") || @token.type?(:"}") || @token.type?(:",")

          body << parse_assignment_no_control
        end
        body.length == 1 ? body.first : List.from(body)
      end
    end

    def parse_hash_literal
      entries = []

      open("hash literal") do
        next_token_skip_whitespace_all

        while !@token.type?(:"}")
          # symbol-style key: name: value
          if keyword_label_token?
            key_name = @token.value.to_s
            key = Symbol.new(key_name)
            next_token  # past label
            next_token_skip_whitespace_all  # past :
            # Shorthand: {name:} or {name:, ...} → {name: name}
            if @token.type?(:",") || @token.type?(:"}")
              value = Var.new(key_name)
              entries << [key, value]
              skip_whitespace_all
              if @token.type?(:",")
                next_token_skip_whitespace_all
              else
                check_for :"}"
              end
              next
            end
          else
            key = parse_assignment_no_control
            skip_whitespace_all
            if @token.type?(:"=>")
              next_token
              skip_whitespace_all
            elsif @token.type?(:",") || @token.type?(:"}")
              # Set literal: `{1, 2, 3}` or `{1}` — bare elements separated by commas.
              # First element already parsed into `key`.
              return parse_set_literal_after_first(key)
            else
              consume :":"
              skip_whitespace_all
            end
          end

          value = parse_assignment_no_control
          entries << [key, value]

          skip_whitespace_all

          if @token.type?(:",")
            next_token_skip_whitespace_all
          else
            skip_whitespace_all
            check_for :"}"
            break
          end
        end

        next_token_skip_space
      end

      HashLiteral.new(entries)
    end

    # Continues parsing a set literal after the first element has been consumed.
    # Caller passed `first` as the parsed first element; the parser is currently
    # at `,` or `}`.
    def parse_set_literal_after_first(first)
      elements = [first]
      while @token.type?(:",")
        next_token_skip_whitespace_all
        break if @token.type?(:"}")  # trailing comma
        elements << parse_assignment_no_control
        skip_whitespace_all
      end
      check_for :"}"
      next_token_skip_space
      AST::SetLiteral.new(elements)
    end

    def parse_super
      next_token
      args = parse_call_args
      Super.new(args || [])
    end

    def parse_module
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace

      check_for :NAME, :CONSTANT
      name = @token.value
      next_token
      while @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
        name = AST.intern_name("#{name}#{@token.value}")
        next_token
      end
      if @namespace_prefix && !name.to_s.start_with?("#{@namespace_prefix}:")
        name = AST.intern_name("#{@namespace_prefix}:#{name}")
      end

      skip_statement_end

      if @token.type?(:INDENT)
        body = with_indent { parse_body }
      else
        body = List.new
      end

      node = ModuleDef.new(name, body)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_class
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace

      check_for :NAME, :CONSTANT, :ID, :TYPE

      name = @token.value
      next_token_skip_space

      # Namespace path: + Argon:Result (e.g., Module:NestedClass)
      if @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
        while @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
          name = AST.intern_name("#{name}:#{AST.intern_name_without_prefix(@token.value, ":")}")
          next_token_skip_space
        end
      end
      name = AST.intern_name("#{@namespace_prefix}:#{name}") if @namespace_prefix && !name.to_s.include?(":")

      # Generic type parameters: `+ Poly<K>` / `+ ProjectiveSpace<K, N>`.
      # Same lookahead as the compiled parser's parse_type_args_if_present;
      # the tree-walking interpreter erases type parameters, so consume and
      # drop them. `< Parent` inheritance never matches — the space after
      # `<` breaks the pattern.
      if @token.type?(:"<") && check(GENERIC_ARGS_AHEAD)
        next_token until @token.type?(:">") || @token.type?(:NL) || @token.type?(:EOF)
        consume :">"
        skip_space
      end

      superclass = nil
      class_role = nil

      # A class role annotation `[role]` (e.g. `[slab]`) may appear either
      # before the superclass (`+ Foo [slab]`) or after it
      # (`+ File < Node [slab]`); both forms occur in the compiler sources.
      parse_class_role = lambda do
        next_token_skip_space
        check_for :NAME, :CONSTANT, :ID, :TYPE
        class_role = @token.value
        next_token_skip_space
        check_for(:"]")
        next_token_skip_space
      end

      parse_class_role.call if @token.type?(:"[")

      if @token.type?(:"<")
        next_token_skip_space
        check_for :NAME, :CONSTANT, :ID, :TYPE
        superclass = @token.value
        next_token_skip_space
        while @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
          superclass = AST.intern_name("#{superclass}:#{AST.intern_name_without_prefix(@token.value, ":")}")
          next_token_skip_space
        end
        if @token.type?(:"<") && check(GENERIC_ARGS_AHEAD)
          next_token until @token.type?(:">") || @token.type?(:NL) || @token.type?(:EOF)
          consume :">"
          skip_space
        end
      end

      parse_class_role.call if @token.type?(:"[") && class_role.nil?

      skip_statement_end

      previous_in_class_body = @in_class_body
      @in_class_body = true
      begin
        if @token.type?(:INDENT)
          body = with_indent { parse_body }
        else
          body = List.new
        end
      ensure
        @in_class_body = previous_in_class_body
      end

      node = ClassDef.new(name, body, superclass, class_role: class_role)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_data_declaration
      next_token_skip_space
      return Nil.new unless @token.type?(:ID) || @token.type?(:TYPE)

      kind = @token.value.to_s
      next_token_skip_space
      if @token.type?(:"(")
        next_token_skip_space
        check_for :NAME, :CONSTANT, :ID, :TYPE
        next_token_skip_space
        check_for :")"
        next_token_skip_space
      end
      skip_statement_end

      return Nil.new unless @token.type?(:INDENT)

      fields = []
      line = []
      flush_line = lambda do
        if kind == "data" && !line.empty?
          # A generic inline array uses "T name[N]", with the extent
          # following the field name. Its reader exposes the whole array.
          if line[1] && (line[0] == "field" || (line[2] == :"[" && line[1].is_a?(String)))
            fields << line[1]
          end
        end
        line = []
      end

      depth = 0
      loop do
        case @token.type
        when :INDENT
          depth += 1
        when :DEDENT
          flush_line.call
          depth -= 1
          next_token
          break if depth <= 0
          next
        when :NL
          flush_line.call if depth > 0
        else
          line << (@token.value ? @token.value.to_s : @token.type) if depth.positive? && !@token.type?(:SP)
        end

        next_token
      end

      if kind == "data" && !fields.empty?
        return Call.new(nil, "ro", fields.uniq.map { |field| Symbol.new(field) })
      end

      Nil.new
    end

    def parse_method
      with_method_state { parse_method_internal }
    end

    def parse_fn
      with_method_state { parse_method_internal(node_class: Fn) }
    end

    def parse_lambda_with_arity
      with_method_state do
        @nested_methods += 1

        # Extract arity from "->/2"
        arity = @token.value[3..].to_i

        next_token

        generate_positional_args(arity)

        skip_space

        body = case @token.type
               when :NL, :";"
                 skip_whitespace
                 @token.type?(:INDENT) ? with_indent { parse_body } : Nil.new
               else
                 parse_assignment_no_control
               end

        @nested_methods -= 1

        Def.new(nil, @method[:args].any? ? @method[:args] : nil, body)
      end
    end

    # A method or lambda inside another one, also in a default value or an
    # inline body, has parameters of its own and leaves the outer ones alone.
    def with_method_state(&block)
      outer = @method
      @method = { block: false, initialize: false, super: false, default: false, args: [], assigns: [] }
      with_isolated_scope(&block)
    ensure
      @method = outer
    end

    # -> name(args)       named method with parenthesized args
    # -> name/2           named method with arity (positional @1, @2)
    # -> name/2 @1 + @2   named method with arity, inline body
    # -> (a, b) a + b     anonymous lambda
    # fn name(args)       pure function (auto-memoized, no self)
    # fn name/2           pure function with arity
    def parse_method_internal(node_class: Def)
      @nested_methods += 1
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col

      # Consume the declaration token: -> or fn
      @method_name_ahead = true
      if node_class == Fn
        next_token  # consume KEYWORD(:fn)
      else
        consume :"->"
      end

      consumed_space = false
      if @token.type?(:SP)
        next_token
        consumed_space = true
      end
      @method_name_ahead = @token.type?(:".")
      if @token.type?(:TYPE_HINT) && fold_hint_text?(@token.value)
        return parse_fold_block_lambda
      end

      # Space is optional before ( for anonymous lambdas: ->(x) body
      if !consumed_space && !@token.type?(:"(")
        error "expected space or '(' after '->'"
      end

      # Anonymous lambda: -> (a, b) body
      if @token.type?(:"(")
        return parse_anonymous_lambda(node_class:)
      end

      # .method class method definitions (dot-prefix syntax)
      receiver = nil
      if @token.type?(:".")
        receiver = Var.new("self")
        next_token  # consume "."
        @method_name_ahead = false
      elsif @token.type?(:ID) && @token.value == "self" && check(/\./)
        error "use '-> .method_name' for class methods (not '-> self.method_name')"
      end

      fused_and_parameters = @token.type?(:"&(") || @token.type?(:"<(")
      # `-> //1`: `/` with an arity. The lexer reads the slashes as one `//`.
      slash_with_arity = @token.type?(:"//") && check(/[\d*&]/)
      name = slash_with_arity ? "/" : parse_method_name
      # Only identifiers lexed with an explicit /N suffix are arity methods.
      # The division operator's name is itself "/".
      arity = @token.type?(:ID_WITH_ARITY) ? extract_arity(name) : nil
      base_name = arity ? name.to_s.split("/", 2)[0] : name
      name_row = @token.row
      name_col = @token.col

      next_token
      if @token.type?(:!) && @token.row == name_row && @token.col == name_col + base_name.to_s.length
        base_name = "#{base_name}!"
        next_token
      end

      # `-> ==/1` — operator methods take their arity via a trailing slash
      # (identifier names arrive pre-fused as ID_WITH_ARITY). Mirrors the
      # compiled parser's T_SLASH arity branch.
      if arity.nil? && (slash_with_arity || @token.type?(:"/"))
        digits = slash_with_arity ? nil : scan_arity
        next_token unless slash_with_arity || digits
        if digits
          arity = digits.to_i
        elsif @token.type?(:"*")
          arity = 0
        elsif @token.type?(:"&")
          arity = :block
        elsif @token.type?(:INT)
          arity = @token.value.to_i
        else
          unexpected "expected arity after '/'"
        end
        next_token
      end

      trailing_expr = nil
      inline_body = false
      param_types = nil

      case fused_and_parameters ? :"(" : @token.type

      # -> name
      when :NL, :";"
        # no args, no inline body

      # -> name/2 @1 + @2  or  -> name expr / -> name return_type
      when :SP, :"&"
        next_token if @token.type?(:SP)
        inline_body = true

      # -> name(args)
      when :"("
        if arity
          # `-> name/1(BigInt)` — an arity method followed directly by a
          # paren group that reads as a type list captures it as the
          # param-type annotation (sync with parser.w's arity-method
          # param-type capture). Any other paren group keeps the error.
          unless looks_like_param_types_ahead?
            error "arity methods cannot have parenthesized parameters"
          end

          param_types = parse_param_type_list

          # Check for trailing expression after ): -> name/1(T) expr
          if @token.type?(:SP)
            next_token
            inline_body = true
          end
        else
          # The compiled lexer emits no NL tokens inside parens, so the
          # self-hosted parser accepts signatures that wrap after the
          # opening paren (e.g. core/algebra.w's maximal_order). Skip
          # newlines here to stay in sync.
          if fused_and_parameters
            skip_whitespace
          else
            next_token_skip_whitespace
          end
          parse_method_args
          consume :")"

          if base_name.to_s.end_with?("=")
            if base_name != "[]=" && (@method[:args].size > 1 || @method[:splat] || @method[:double_splat])
              error "setter method '#{base_name}' has arity > 1"
            elsif @method[:block]
              error "setter method '#{base_name}' has a block"
            end
          end

          # Check for trailing expression after ): -> name(args) expr
          if @token.type?(:SP)
            next_token
            inline_body = true
          end
        end
      else
        unexpected
      end

      # Signature annotations: optional `(i64 i64)` param types and bare
      # return type after the param list. Sync with compiler-side
      # parser.w's looks_like_param_types? / looks_like_return_type?.
      # See CLAUDE.md dual-parser-sync rule.
      return_type = nil
      if inline_body || @token.type?(:SP) || (@token.type?(:"(") && looks_like_param_types_ahead?)
        # Bring us to the first non-space token after the arg list.
        skip_space if @token.type?(:SP)

        # Param types: `(TYPE TYPE ...)` where contents are type tokens or
        # class names and spaces, terminated by `)`. The arity form above
        # may already have captured them.
        if param_types.nil? && @token.type?(:"(") && looks_like_param_types_ahead?
          param_types = parse_param_type_list
          skip_space
        end

        # Return type: bare :TYPE followed by `:` (inline body) or
        # newline/indent/statement-end.
        if @token.type?(:TYPE) && looks_like_return_type_ahead?
          return_type = parse_type_name_with_array_suffix
          skip_space
        end

        if return_type.nil? && param_types && @method[:args].empty? && param_types.size == 1 && !arity
          return_type = param_types[0]
          param_types = nil
        end

        # A space after `)` tentatively marks an inline body above, but that
        # same space also introduces a return annotation. When the annotation
        # ends the declaration line, the body is the following indented block.
        if (param_types || return_type) && (@token.type?(:NL) || @token.type?(:";"))
          inline_body = false
        end

        # Inline body introducer: `:` after annotations.
        if @token.type?(:":")
          next_token_skip_space
          inline_body = true
        end
      end

      # Generate positional args for arity methods, or set block param for /&
      if arity == :block
        @method[:block] = Arg.new("&")
      elsif arity
        generate_positional_args(arity)
      end

      # Parse trailing expression — could be inline body or accumulator
      if inline_body
        if @token.type?(:"=")
          next_token_skip_space
        end
        trailing_expr = parse_assignment_no_control
      end

      args         = @method[:args].any? ? @method[:args] : nil
      assigns      = @method[:assigns]
      block        = @method[:block]
      splat_index  = @method[:splat_index]
      double_splat = @method[:double_splat]

      if trailing_expr
        skip_space

        if @token.type?(:NL) || @token.type?(:";")
          skip_whitespace

          if @token.type?(:INDENT)
            # Trailing expr + indented body = accumulator
            body = with_indent { parse_body }

            if assigns.size > 0
              exps = assigns.dup
              exps.concat(body.is_a?(List) ? body.list : [body])
              body = List.from(exps)
              body = parse_exception_handler(body)
            end

            if trailing_expr.is_a?(Assign) && trailing_expr.name.is_a?(Var)
              acc_name = trailing_expr.name.name.to_s
              init_expr = trailing_expr.value
            else
              # Determine accumulator name: first use of "out" or "acc" in body
              acc_name = detect_accumulator_name(body)
              acc_name ||= "out"
              init_expr = trailing_expr
            end

            init = Assign.new(Var.new(acc_name), init_expr)
            ret  = Var.new(acc_name)
            exps = [init]
            exps.concat(body.is_a?(List) ? body.list : [body])
            exps.push(ret)
            body = List.from(exps)
          else
            # Trailing expr, no indented body = inline body
            body = trailing_expr
            body = List.from(assigns + [body]) if assigns.size > 0
          end
        else
          # Trailing expr, same line continues = inline body
          body = trailing_expr
          body = List.from(assigns + [body]) if assigns.size > 0
        end
      else
        skip_space

        case @token.type
        when :NL, :";"
          skip_whitespace

          if @token.type?(:INDENT)
            body = with_indent { parse_body }

            if assigns.size > 0
              exps = []
              exps.concat assigns

              if body.is_a?(List)
                exps.concat(body.list)
              else
                exps.push(body)
              end

              body = List.from(exps)

              body = parse_exception_handler(body)
            end
          else
            body = List.from(assigns)
          end
        else
          # Inline body: -> name(args) expression
          body = parse_assignment_no_control
          body = List.from(assigns + [body]) if assigns.size > 0
        end
      end

      # Fallthrough: `: expr` after body — default return value
      skip_space
      if @token.type?(:":")
        next_token_skip_space
        fallthrough = parse_assignment_no_control
        exps = body.is_a?(List) ? body.list.dup : (body ? [body] : [])
        exps.push(fallthrough)
        body = List.from(exps)
      end

      @nested_methods -= 1

      node = node_class.new(base_name, args, body)
      node.receiver     = receiver
      node.block        = block
      node.splat_index  = splat_index
      node.double_splat = double_splat
      node.param_types  = param_types
      node.return_type  = return_type
      node.set_location(loc_file, loc_row, loc_col)

      node
    end

    # A param-type-list element is a builtin type name (`i64`) or a class
    # name (`BigInt`, `Number`, `VECTOR`), with optional `[]` array suffix,
    # matching the compiler parser's is_param_type_token? (T_TYPE | T_NAME | T_CONSTANT).
    PARAM_TYPE_NAME_PATTERN = "(?:(?:#{Tungsten::Lexer::TYPE_NAME_PATTERN})\\b|[A-Z]\\w*)(?:\\[\\])?".freeze
    PARAM_TYPE_LIST_AHEAD =
      /\A\s*(?:#{PARAM_TYPE_NAME_PATTERN})(?:\s+(?:#{PARAM_TYPE_NAME_PATTERN}))*\s*\)/

    # Lookahead: when @token is at `:"("` and the paren group
    # contains only space-separated type or class names (no lowercase
    # identifiers, commas, or operators), it's a param-type annotation.
    # Sync with the compiler's parser.w looks_like_param_types? helper.
    def looks_like_param_types_ahead?
      saved_pos = pos
      # The scanner has already consumed the `(` token's text, so pos
      # is at the content inside the paren group.
      result = !!scan(PARAM_TYPE_LIST_AHEAD)
      self.pos = saved_pos
      result
    end

    def parse_type_name_with_array_suffix
      name = @token.value.to_s
      next_token
      if @token.type?(:"[]")
        next_token
        name = "#{name}[]"
      elsif @token.type?(:"[")
        next_token
        consume :"]"
        name = "#{name}[]"
      end
      name.to_sym
    end

    # Parse a `(type type ...)` annotation with @token at the opening
    # paren, leaving @token just past `)`. Callers gate entry with
    # looks_like_param_types_ahead?.
    def parse_param_type_list
      next_token_skip_space
      types = []
      until @token.type?(:")")
        unless @token.type?(:TYPE) || @token.type?(:NAME) || @token.type?(:CONSTANT)
          error "expected type name in param type list, got #{@token.type}"
        end
        types << parse_type_name_with_array_suffix
        skip_space
      end
      consume :")"
      types
    end

    # Lookahead: when @token is at `:TYPE`, is the token a
    # return-type annotation? True iff what comes after it (modulo
    # optional `[]` and trailing whitespace) is `:` (inline body), a newline, `;`, or EOF.
    # Rejects `type.method`, `type[idx]`, `type(args)` expression starts.
    def looks_like_return_type_ahead?
      saved_pos = pos
      scan(/\[\]/)
      scan(/[ \t]*/)
      ch = rest[0]
      result = ch == ":" || ch == "\n" || ch == ";" || ch.nil?
      self.pos = saved_pos
      result
    end

    def fold_hint_text?(text)
      s = text.to_s.strip
      s == "fold" || s.start_with?("fold ")
    end

    def fold_hint_rest_type(text)
      s = text.to_s.strip
      return nil if s == "fold"
      return nil unless s.start_with?("fold ")
      rest = s[5..].strip
      rest.empty? ? nil : rest
    end

    # tables = -> ## fold
    #   expr1
    #   expr2
    def parse_fold_block_lambda
      hint = @token.value
      next_token
      skip_whitespace
      body = if @token.type?(:INDENT)
               with_indent { parse_body }
             else
               parse_assignment_no_control
             end
      @nested_methods -= 1
      node = Def.new(nil, nil, body)
      TypeHint.new(node, hint).at(node)
    end

    # -> (a, b) a + b    anonymous lambda with named args
    # -> (a, b)          anonymous lambda with block body
    #   a + b
    def parse_anonymous_lambda(node_class: Def)
      next_token_skip_whitespace
      parse_method_args
      consume :")"

      skip_space

      body = case @token.type
             when :NL, :";"
               skip_whitespace
               @token.type?(:INDENT) ? with_indent { parse_body } : Nil.new
             else
               control_transfer? ? parse_expression : parse_assignment_no_control
             end

      @nested_methods -= 1

      node = node_class.new(nil, @method[:args].any? ? @method[:args] : nil, body)
      node.block        = @method[:block]
      node.splat_index  = @method[:splat_index]
      node.double_splat = @method[:double_splat]

      node
    end

    def extract_arity(name)
      # Only identifier names carry `/N` arity suffixes — the compiled
      # parser guards on the name token type, so the operator method
      # `-> /(other)` must not read as an arity method here.
      return nil if name.to_s.start_with?("/")
      return nil unless name.to_s.include?("/")

      suffix = name.to_s.split("/", 2)[1]
      return :block if suffix == "&"

      suffix.to_i
    end

    # Scan AST for first use of "out" or "acc" as a variable name.
    # Returns the name that was found, or nil if neither is used.
    def detect_accumulator_name(node)
      return nil unless node

      case node
      when Var
        return node.name if node.name == "out" || node.name == "acc"
      when List
        node.each do |child|
          result = detect_accumulator_name(child)
          return result if result
        end
      else
        %i[body obj value left right block name].each do |attr|
          next unless node.respond_to?(attr)
          child = node.send(attr)
          next unless child
          next if child.is_a?(String) || child.is_a?(Symbol)

          result = detect_accumulator_name(child)
          return result if result
        end
        if node.respond_to?(:args) && node.args.is_a?(Array)
          node.args.each do |child|
            result = detect_accumulator_name(child)
            return result if result
          end
        end
      end
      nil
    end

    def generate_positional_args(arity)
      (1..arity).each do |i|
        arg = Arg.new("__arg#{i}")
        push_var(arg)
        @method[:args] << arg
      end
    end

    def parse_method_args
      index = 0

      until @token.type?(:")")
        arg = parse_method_arg
        @method[:args] << arg if arg

        @method[:splat_index] = index if @method[:splat_index].nil? && @method[:splat]

        skip_whitespace

        if @token.comma?
          next_token_skip_whitespace
        else
          check_for :")"
        end

        index += 1
      end

      @method[:args]
    end

    def parse_method_arg
      if @token.type?(:"&")
        error "multiple block args defined" if @method[:block_name]
        next_token
        block_arg = parse_block_arg

        conflict = @method[:args].any? { |name| name == block_arg.name }

        if conflict || @method[:double_splat] == block_arg.name
          error "duplicated argument name: #{block_arg.name}"
        end

        return
      end

      if @method[:double_splat]
        error "only block arg allowed after double splat"
      end

      splat = double_splat = false

      case @token.type
      when :"*"
        unexpected "multiple splat args" if @method[:splat]

        next_token
        unexpected unless identifier_name_token?
        splat = true
      when :"**"
        next_token
        unexpected unless identifier_name_token?
        double_splat = true
      end

      ivar_bound = @token.type?(:IVAR)
      name = parse_arg_name
      next_token_skip_whitespace if @token.type?(:TYPE_HINT)

      error "duplicate arg name: #{name}" if @method[:args].any? { |arg| arg.name == name }

      keyword = false
      default = nil

      # Keyword parameter: name: or name: default_value
      if @token.type?(:":")
        error "keyword with splat"        if splat
        error "keyword with double splat" if double_splat
        keyword = true
        next_token_skip_space

        # Check for default value (not , or ) means there's a default)
        unless @token.type?(:",") || @token.type?(:")")
          default = parse_assignment
          skip_space
        end
      elsif @token.type?(:"=")
        error "default with splat"        if splat
        error "default with double splat" if double_splat

        next_token_skip_space

        case @token.type
        when :MAGIC
          default = MagicConstant.new(@token.type)
        else
          default = parse_assignment
        end

        skip_space
      else
        if @method[:default] && !splat && !double_splat && !@method[:has_keyword]
          error "required param after optional"
        end
      end

      error "BUG: name is required" unless name

      @method[:splat]        = name if splat
      @method[:double_splat] = name if double_splat
      @method[:default]      = true if default || keyword
      @method[:has_keyword]  = true if keyword

      arg = Arg.new(name, default)
      arg.keyword = true if keyword
      arg.ivar = true if ivar_bound
      push_var(arg)
    end

    # &block
    def parse_block_arg
      case @token.type
      when :ID, :TYPE, :KEYWORD
        name = parse_arg_name
      when :")", :",", :NL, :EOF
        name = "&"
      else
        unexpected "must name block args"
      end

      block = Arg.new(name)

      push_var(block) unless name == "&"

      @method[:block] = block
    end

    def parse_method_name
      check_for(*VALID_METHOD_NAMES)

      case @token.type
      when :ID_WITH_ARITY
        check_valid_method_name

        @token.value
      when :ID, :TYPE
        check_valid_method_name

        @token.value
      # PascalCase / SCREAMING names (`-> LC`) — the compiled parser's
      # expect_method_name_value accepts T_NAME and T_CONSTANT too.
      when :NAME, :CONSTANT
        @token.value
      when :KEYWORD
        @token.value.to_s
      when :"&("
        "&"
      when :"<("
        # The lexer fuses `<(` for sandwich literals; after `-> ` it is the
        # `<` method name with its parameter paren already consumed.
        "<"
      else
        # operator
        @token.type.to_s
      end
    end

    def soft_identifier_keyword?
      @token.type?(:KEYWORD) && @token.value == :with
    end

    def identifier_name_token?
      @token.type?(:ID) || @token.type?(:TYPE) || soft_identifier_keyword?
    end

    # Any token that can name a type parameter: `K`, `Row`, `t`, `i64`.
    def name_like_token?
      @token.type?(:ID) || @token.type?(:NAME) || @token.type?(:CONSTANT) || @token.type?(:TYPE)
    end

    def inside_brackets?
      depth = @lexer_adapter ? @lexer_adapter.bracket_depth : @bracket_depth
      depth.to_i.positive?
    end

    def label_colon_ahead?
      return false unless source_byte_at(pos) == 58

      next_byte = source_byte_at(pos + 1)
      next_byte != 61 && !uppercase_byte?(next_byte)
    end

    def keyword_label_token?
      (@token.type?(:ID) || @token.type?(:TYPE) || soft_identifier_keyword?) && label_colon_ahead?
    end

    def named_label_token?
      (@token.type?(:NAME) || @token.type?(:CONSTANT)) && label_colon_ahead?
    end

    def with_loop_start?
      @token.keyword?(:with) && check(/[ \t]+\S+[ \t]+in\b/)
    end

    def method_continuation_after_newline?
      i = skip_raw_whitespace(pos)
      return true if method_continuation_start_at?(i)
      return false unless source_byte_at(i) == 35 && raw_whitespace_byte?(source_byte_at(i + 1))

      i += 2
      i += 1 while (b = source_byte_at(i)) && b != 10
      return false unless source_byte_at(i) == 10

      method_continuation_start_at?(skip_raw_whitespace(i + 1))
    end

    def method_continuation_start_at?(index)
      b = source_byte_at(index)
      return true if b == 38 && source_byte_at(index + 1) == 46

      b == 46 && source_byte_at(index + 1) != 46
    end

    def skip_raw_whitespace(index)
      index += 1 while raw_whitespace_byte?(source_byte_at(index))
      index
    end

    def raw_whitespace_byte?(byte)
      byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12
    end

    def uppercase_byte?(byte)
      byte && byte >= 65 && byte <= 90
    end

    def source_byte_at(index)
      string.getbyte(index)
    end

    # consumes arg name and following whitespace
    def parse_arg_name
      case @token.type
      when :KEYWORD
        error "can't use '#{@token.value}' as an argument name" unless soft_identifier_keyword?

        name = @token.value.to_s
      when :ID, :TYPE
        name = @token.value.to_s
      when :IVAR
        name = @token.value.to_s[1..-1]

        ivar = InstanceVar.new(@token.value.to_s)
        var  = Var.new(name)
        assign = Assign.new(ivar, var)

        @method[:assigns].push assign
      when :CVAR
        unexpected
      else
        unexpected
      end

      next_token
      skip_whitespace

      name
    end

    def parse_grouped_expression
      next_token_skip_whitespace

      first = parse_grouped_element
      skip_whitespace

      if @token.type?(:",")
        elements = [first]
        while @token.type?(:",")
          next_token_skip_whitespace
          elements << parse_grouped_element
        end
        consume :")"
        skip_space
        Tuple.new(elements)
      else
        consume :")"
        skip_space
        first
      end
    end

    # A tuple element; `*x` is only meaningful as a nested multiple
    # assignment target, `(a, *rest), b = v`.
    def parse_grouped_element
      return parse_expression unless @token.type?(:"*")

      next_token_skip_whitespace
      Splat.new(parse_ternary)
    end

    def parse_var_or_call
      name = @token.value
      is_class_ref = @token.type?(:NAME)
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col

      # Prime notation: `x'` is the same-named property on the first
      # argument — `x - x'` reads "my x minus their x". Desugars to
      # `@1.x` (__arg1.x), mirroring the compiled parser; meaningful
      # inside `-> name/N` arity methods.
      if name.to_s.end_with?("'")
        base = name.to_s.delete_suffix("'")
        next_token
        node = Call.new(Var.new("__arg1"), base)
        node.set_location(loc_file, loc_row, loc_col)
        return node
      end

      @last_call_parens = false
      next_token
      parse_var_or_call_tail(name, is_class_ref, loc_file, loc_row, loc_col)
    end

    def parse_var_or_call_tail(name, is_class_ref, loc_file, loc_row, loc_col)
      @last_call_parens = false

      # Namespace path: Name:Constant (e.g., Forge:Server, Frame:INTERNAL_ERROR)
      if @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
        path_names = [name.to_s]
        while @token.type?(:SYMBOL) && @token.value.to_s.match?(/\A:[A-Z]/)
          path_names << AST.intern_name_without_prefix(@token.value, ":")
          next_token
        end
        node = Path.new(path_names)
        node.set_location(loc_file, loc_row, loc_col)
        return node
      end

      # Generic instantiation: `Foo<T>.method` / `Foo<T, U>.new(...)`. Same
      # lookahead as the compiled parser's parse_type_args_if_present —
      # commit only on `<` IDENT (`>`|`,`|`/`|`*`|`·`) with no spaces, so
      # `a < b` comparisons are untouched. The tree-walking interpreter
      # deliberately erases generic type arguments (see
      # core/algebra/projective.w), so consume and drop them.
      if is_class_ref && @token.type?(:"<") && check(GENERIC_ARGS_AHEAD)
        next_token until @token.type?(:">") || @token.type?(:NL) || @token.type?(:EOF)
        consume :">"
      end

      args  = parse_call_args
      # Don't consume -> block for known variables — let implicit_each? handle it
      name_s = name.to_s
      is_var = @scopes.last.include?(name_s)
      default = nil
      block = nil
      if @token.type?(:"{") && (name_s == "ro" || name_s == "rw")
        if looks_like_hash?
          default = parse_hash_literal
        else
          block = parse_block
          default = block.body[0] if block && block.body.list.length == 1
        end
      else
        block = (@suppress_block || (is_var && !args && !@last_call_parens)) ? nil : parse_block
      end

      if (name == "Σ" || name == "∫") && args
        args = math_fn_rewrite(name, args)
      end

      node = if block
               Call.new(nil, name, args || [], block, parens: @last_call_parens)
             elsif args
               Call.new(nil, name, args, nil, parens: @last_call_parens)
             else
               Var.new(name)
             end

      node.default = default if default && node.is_a?(Call)

      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_call_args(opening_consumed: false)
      if opening_consumed
        skip_whitespace_all
        return parse_parenthesized_call_args
      end

      case @token.type
      when :"{"
        nil
      when :"("
        next_token_skip_whitespace_all
        parse_parenthesized_call_args
      when :SP
        # Inside an `in (A B C)` tuple, space separates tuple elements, not
        # paren-less call args — suppress spaced-arg consumption so each
        # element parses as its own expression (otherwise `(A B)` becomes the
        # call `A(B)`).
        return nil if @no_spaced_call_args

        next_token

        if call_arg_start?
          args = []

          labels = nil
          until end_token? || spaced_call_arg_end?
            if keyword_label_token? || named_label_token?
              # Keyword argument: name: value
              key = @token.value.to_s
              next_token  # past label
              next_token_skip_space  # past :
              value = parse_assignment
              unless labels
                labels = HashLiteral.new
                args << labels
              end
              labels.entries << [StringLiteral.new(key), value]
            else
              labels = nil
              arg = parse_assignment
              if @token.type?(:"=>")
                next_token_skip_space
                arg = HashLiteral.new([[arg, parse_assignment]])
              end
              args << arg
            end
            skip_space

            if @token.comma?
              next_token_skip_whitespace
            else
              break
            end
          end

          args
        end
      end
    end

    def parse_parenthesized_call_args
      if @token.type == :")"
        next_token_skip_space
        @last_call_parens = true
        return EMPTY_ARGS
      end

      args = []
      labels = nil
      while @token.type != :")"
        label = keyword_label_token?
        labels = nil unless label
        if @token.type?(:"*")
          next_token
          if @token.type?(:"*")
            # ** double splat at call site
            next_token
            args << Splat.new(Splat.new(parse_expression))
          else
            args << Splat.new(parse_expression)
          end
        elsif @token.type?(:"**")
          next_token
          args << Splat.new(Splat.new(parse_expression))
        elsif @token.type?(:"&")
          # &block at call site
          next_token
          args << Call.new(nil, "&", [parse_expression])
        elsif label
          # Keyword argument: name: value
          key = @token.value.to_s
          next_token  # past label
          next_token_skip_whitespace_all  # past :
          value = parse_expression
          unless labels
            labels = HashLiteral.new
            args << labels
          end
          labels.entries << [StringLiteral.new(key), value]
        else
          arg = parse_expression
          if @token.type?(:"=>")
            next_token_skip_whitespace_all
            arg = HashLiteral.new([[arg, parse_expression]])
          end
          args << arg
        end
        skip_whitespace_all

        if @token.type?(:",")
          next_token_skip_whitespace_all
        end
      end

      next_token_skip_space
      @last_call_parens = true
      args
    end

    def parse_block(same_line: nil)
      if @token.type?(:"{")
        # If same_line is given, only parse { as block if on the same line.
        # A { on a later line after dedent is a hash literal, not a block.
        return nil if same_line && @token.row != same_line
        with_lexical_scope { parse_block_inline }
      elsif @token.type?(:"->")
        with_lexical_scope { parse_block_multiline }
      end
    end

    # receiver.method(params) { expressions }
    #                         ^-------------- HERE
    def parse_block_inline
      next_token_skip_space

      args = []

      expressions = []
      skip_whitespace_all
      until @token.type?(:"}")
        expressions << parse_expression
        skip_whitespace_all
      end
      body = List.from(expressions)

      consume :"}"

      Block.new(args, body)
    end

    # receiver.method(params) -> (args)
    #   ...expressions        ^-------- HERE
    # Also supports: -> (args) { body }
    def parse_block_multiline
      next_token_skip_space

      args = []

      if @token.type?(:"(")
        next_token_skip_space

        until @token.type?(:")")
          if @token.type?(:"*")
            next_token_skip_space
            next_token_skip_space if @token.type?(:"*")
          end
          unexpected unless identifier_name_token?

          args << push_var(Arg.new(@token.value))

          next_token_skip_space
          next_token_skip_space if @token.comma?
        end

        next_token
      end

      skip_space

      if @token.type?(:"{") && !looks_like_hash?
        # Inline brace block: ->(x) { body }
        next_token_skip_whitespace_all

        expressions = []
        until @token.type?(:"}")
          expressions << parse_expression
          skip_whitespace_all
        end
        body = List.from(expressions)

        consume :"}"
      elsif @token.type?(:NL) || @token.type?(:";")
        skip_whitespace
        if @token.type?(:INDENT)
          body = with_indent { parse_body }
        else
          body = List.new
        end
      elsif @token.type?(:EOF) || @token.type?(:DEDENT)
        body = List.new
      elsif control_transfer?
        # Control flow as the inline body: ->(x) return false if x < 0 —
        # a non-local return from the enclosing method, legal in the
        # compiled parser. parse_assignment_no_control would void-check it.
        body = parse_expression
      else
        # Inline expression: ->(x) x * 2, ->(x) return false unless x
        # Also handles hash literals: ->(x) {"key": x}
        row = @token.row
        body = parse_expression_suffix(parse_assignment_no_control, row)
      end

      Block.new(args, body)
    end

    def control_transfer?
      @token.type?(:KEYWORD) && %i[return break next].include?(@token.value)
    end

    # Peek ahead to distinguish { key: val } (hash) from { body } (block).
    # Scans past { and whitespace to see if first content is "str": or id:
    def looks_like_hash?
      return false unless @token.type?(:"{")
      # check() peeks at the raw source after current scan position
      check(/\s*(?:"[^"]*"\s*:|[a-z_][a-z0-9_]*\s*:|})/)
    end

    def parse_if
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace
      condition = parse_assignment_no_control

      # Inline if-then-else: if condition then body else body
      if @token.keyword?(:then)
        next_token_skip_space
        body = parse_assignment_no_control
        else_block = nil
        skip_space
        if @token.keyword?(:else)
          next_token_skip_space
          else_block = parse_assignment_no_control
        end
        node = If.new(condition, body, else_block)
        node.set_location(loc_file, loc_row, loc_col)
        return node
      end

      skip_statement_end
      body = with_indent { parse_body }

      if @token.keyword?(:elsif)
        else_block = parse_if
      elsif @token.keyword?(:else)
        next_token
        skip_statement_end
        else_block = with_indent { parse_body }
      end

      node = If.new(condition, body, else_block)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_unless
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace
      condition = parse_assignment_no_control
      skip_statement_end
      body = with_indent { parse_body }

      else_block = nil
      if @token.keyword?(:else)
        next_token
        skip_statement_end
        else_block = with_indent { parse_body }
      end

      node = If.new(Not.new(condition), body, else_block)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_loop(klass)
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token_skip_whitespace
      condition = parse_assignment_no_control
      skip_statement_end
      body = with_indent { parse_body }
      node = klass.new(condition, body, true)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_loop_forever
      loc_file = @token.file
      loc_row = @token.row
      loc_col = @token.col
      next_token
      skip_statement_end
      body = with_indent { parse_body }
      node = While.new(Boolean.new(true), body, true)
      node.set_location(loc_file, loc_row, loc_col)
      node
    end

    def parse_yield
      next_token
      args = []
      if @token.type?(:"(")
        next_token_skip_whitespace
        unless @token.type?(:")")
          args << parse_expression
          while @token.type?(:",")
            next_token_skip_whitespace
            args << parse_expression
          end
        end
        consume :")"
      elsif !(@token.type?(:NL) || @token.type?(:EOF) || @token.type?(:DEDENT) || @token.type?(:")"))
        skip_space
        unless @token.suffix? || @token.type?(:")")
          args << parse_assignment_no_control
          while @token.type?(:",")
            next_token_skip_whitespace
            args << parse_assignment_no_control
          end
        end
      end
      Yield.new(args)
    end

    # &(args) — invoke the implicit block
    def parse_block_call
      next_token_skip_whitespace
      args = []
      unless @token.type?(:")")
        args << parse_expression
        while @token.type?(:",")
          next_token_skip_whitespace
          args << parse_expression
        end
      end
      consume :")"
      Yield.new(args)
    end

    # True when `if`/`unless` right after bare `return` or `recase` introduces
    # a value expression (`return if cond then a else b` or indented body) rather
    # than a postfix statement modifier (`return if cond`).
    def return_if_value_expression?
      return false unless @token.keyword?(:if) || @token.keyword?(:unless)

      src = string
      line_start = src.rindex("\n", [pos - 1, 0].max)
      line_start = line_start ? line_start + 1 : 0
      cur_indent = src[line_start..].match(/\A */)[0].length

      tail = rest
      depth = 0
      i = 0
      n = tail.bytesize
      in_str = nil
      saw_arrow = false
      while i < n
        b = tail.getbyte(i)
        if in_str
          if b == 92
            i += 2
            next
          end
          in_str = nil if b == in_str
        elsif b == 34 || b == 39
          in_str = b
        elsif b == 35
          nl = tail.index("\n", i)
          return false unless nl

          i = nl
          next
        elsif b == 40 || b == 91 || b == 123
          depth += 1
        elsif b == 41 || b == 93 || b == 125
          depth -= 1 if depth.positive?
        elsif depth.zero?
          if b == 45 && i + 1 < n && tail.getbyte(i + 1) == 62
            saw_arrow = true
            i += 2
            next
          end
          if b == 116 && tail.byteslice(i, 4) == "then" &&
             (i.zero? || tail.getbyte(i - 1) <= 47) &&
             (i + 4 >= n || tail.getbyte(i + 4) <= 47)
            return true
          end
          if b == 10
            return false if saw_arrow

            return next_nonblank_indent(tail, i + 1) > cur_indent
          end
        end
        i += 1
      end
      false
    end

    def next_nonblank_indent(tail, start_idx)
      j = start_idx
      n = tail.bytesize
      while j < n
        ind = 0
        ind += 1 while j + ind < n && tail.getbyte(j + ind) == 32
        k = j + ind
        if k >= n || tail.getbyte(k) == 10 || tail.getbyte(k) == 35
          nl = tail.index("\n", k)
          return -1 unless nl

          j = nl + 1
          next
        end
        return ind
      end
      -1
    end

    def parse_return
      next_token
      if @token.type?(:NL) || @token.type?(:EOF) || @token.type?(:DEDENT)
        Return.new(nil)
      else
        skip_space
        if @token.suffix? && !return_if_value_expression?
          Return.new(nil)
        else
          Return.new(parse_assignment_no_control)
        end
      end
    end

    def parse_recase
      next_token
      if @token.type?(:NL) || @token.type?(:EOF) || @token.type?(:DEDENT)
        Recase.new(nil)
      else
        skip_space
        if @token.suffix? && !return_if_value_expression?
          Recase.new(nil)
        else
          Recase.new(parse_assignment_no_control)
        end
      end
    end

    def parse_break
      next_token
      if @token.type?(:NL) || @token.type?(:EOF) || @token.type?(:DEDENT)
        Break.new(nil)
      else
        skip_space
        refuse_break_value unless @token.suffix?
        Break.new(nil)
      end
    end

    def refuse_break_value
      error "break takes no value"
    end

    def parse_next
      next_token
      if @token.type?(:NL) || @token.type?(:EOF) || @token.type?(:DEDENT)
        Next.new(nil)
      else
        skip_space
        @token.suffix? ? Next.new(nil) : Next.new(parse_assignment_no_control)
      end
    end

    def parse_quantity_token
      num_str, unit_str, num_type = @token.value
      number = case num_type
               when :FLOAT   then Float.new(num_str)
               when :DECIMAL then Decimal.new(num_str)
               else               Int.new(num_str)
               end
      QuantityLiteral.new(number, unit_str)
    end

    # `5(2)` or `2.1232442(2)` (concise uncertainty notation, no unit).
    # The (N) gives uncertainty in the last given digit.
    def parse_measurement_token
      num_str, num_type, uncert_str = @token.value
      number = number_node_for(num_str, num_type)
      MeasurementLiteral.new(number, concise_uncertainty(num_str, uncert_str))
    end

    # `5.0(1) m` — measurement with unit.
    def parse_measured_quantity_token
      num_str, unit_str, num_type, uncert_str = @token.value
      number = number_node_for(num_str, num_type)
      meas = MeasurementLiteral.new(number, concise_uncertainty(num_str, uncert_str))
      QuantityLiteral.new(meas, unit_str)
    end

    def number_node_for(num_str, num_type)
      case num_type
      when :FLOAT   then Float.new(num_str)
      when :DECIMAL then Decimal.new(num_str)
      else               Int.new(num_str)
      end
    end

    # `2.13(5)` → 0.05 (5 in the hundredths place).
    # `1500(20)` (integer) → 20 (whole units).
    def concise_uncertainty(num_str, uncert_digits_str)
      digits = uncert_digits_str.to_f
      if num_str.include?(".")
        decimal_places = num_str.split(".", 2)[1].length
        digits * 10.0**(-decimal_places)
      else
        digits
      end
    end

    private

    def check_for(*types)
      return if types.include?(@token.type)

      error "expecting: #{types.join ', '} (not '#{@token.type}')"
    end

    def check_for_one(type)
      return if @token.type?(type)

      error "expecting: #{type} (not '#{@token.type}')"
    end

    def check_valid_method_name
      case @token.value
      when "is_a?", "responds_to?", "nil?"
        error "'#{@token.value}' can't be redefined"
      end
    end

    def check_void
      return unless @token.type?(:KEYWORD)

      case @token.value
      when :break, :next, :return
        error "void value expression"
      end
    end

    def check_void_value(value)
      case value
      when Break, Next, Return
        error "void value expression"
      end
    end

    def consume(*tokens)
      tokens = [tokens] if tokens.is_a?(Symbol)

      while tokens.size > 0
        type = tokens.shift

        error "expected '#{type}'" unless @token.type?(type)
        next_token
      end
    end

    def consume_whitespace
      error "expected whitespace" unless @token.whitespace?
      next_token
    end

    def end_token?
      case @token.type
      when :"}", :"]", :"%}", :EOF
        true
      when :KEYWORD
        case @token.value
        when :else, :elsif, :when, :in, :rescue, :ensure, :then
          true
        else
          false
        end
      else
        false
      end
    end

    def call_arg_start?
      case @token.type
      when :CHAR, :DECIMAL, :INT, :FLOAT, :ID, :NAME, :CONSTANT, :"(", :"&(", :"!", :"[", :STRING, :REGEX,
           :REGEX_CAPTURE, :SYMBOL
        true
      when :KEYWORD
        soft_identifier_keyword?
      else
        false
      end
    end

    def spaced_call_arg_end?
      case @token.type
      when :NL, :";", :EOF, :":"
        true
      else
        false
      end
    end

    def first_child_with_location(node)
      node.children do |child|
        return child if child.location_row

        descendant = first_child_with_location(child)
        return descendant if descendant
      end

      nil
    end

    def node_and_next_token(node)
      locate(node)
      next_token
      node
    end

    def open(name)
      @unclosed.push Unclosed.new(name, @token.file, @token.row, @token.col)

      begin
        value = yield
      ensure
        @unclosed.pop
      end

      value
    end

    def push_var(node)
      case node
      when Arg, Var
        push_var_name node.name.to_s
      else
        # nothing
      end

      node
    end

    # A call expression that can take compound assignment (`+=`, `++`, …):
    # a subscript read (`h[k]`) or a no-arg getter with a receiver
    # (`obj.attr`). Bare-name calls stay on the local-variable path, and
    # `?`/`!` methods are not assignable.
    def compound_call_target?(node)
      node.is_a?(Call) && node.obj && node.block.nil? &&
        (node.name == "[]" || (node.args.empty? && !node.name.to_s.match?(/[?!]\z/)))
    end

    # `h[k] op= v` → `h.[]=(k, h[k] op v)` and `o.attr op= v` →
    # `o.attr=(o.attr op v)` — the same shapes the `=` branch of
    # parse_assignment builds for plain subscript/setter assigns.
    def build_compound_call_assign(exp, op, value)
      if exp.name == "[]"
        read = Call.new(exp.obj, "[]", exp.args.dup)
        Call.new(exp.obj, "[]=", exp.args + [ combined_op_value(read, op, value) ])
      else
        read = Call.new(exp.obj, exp.name.to_s, [])
        Call.new(exp.obj, "#{exp.name}=", [ combined_op_value(read, op, value) ])
      end
    end

    def combined_op_value(read, op, value)
      case op
      when :"||" then Or.new(read, value)
      when :"&&" then And.new(read, value)
      else BinaryOp.new(read, op, value)
      end
    end

    # Postfix `++` / `--`: locals and bare names keep the AssignOp shape;
    # subscript/setter targets desugar like the compound operators.
    def increment_node(target, op)
      if compound_call_target?(target)
        build_compound_call_assign(target, op, Int.new(1))
      else
        AssignOp.new(target, op, Int.new(1))
      end
    end

    def push_var_name(name)
      @scopes.last.add(name)
    end

    def unexpected(msg = nil, token = @token)
      if msg
        error "unexpected token: #{token} (#{msg})"
      else
        error "unexpected token: #{token}"
      end
    end

    def var?(name)
      name = name.to_s
      name == "self" || var_in_scope?(name)
    end

    def var_in_scope?(name)
      @scopes.last.include?(name)
    end

    # "an indented block after `if`": the first keyword of the line before, or
    # the arrow of a definition.
    def missing_block
      lines = string.lines
      lines = lines.first(@token.row - 1) unless @token.type?(:EOF)
      before = lines.reverse.find { |line| !line.strip.empty? }.to_s
      opener = before[/\b(?:if|elsif|else|unless|while|until|for|case|when|begin|rescue|ensure|on|go)\b/] || before[/->/]
      got = @token.type?(:EOF) ? "the end of the file" : "`#{@token.value || @token.type}`"
      error "expected an indented block#{" after `#{opener}`" if opener}, got #{got}"
    end

    def with_indent(&block)
      missing_block unless @token.type?(:INDENT)
      consume :INDENT

      yield.tap do
        consume :DEDENT unless @token.type?(:EOF)
      end
    end

    def with_isolated_scope(create_scope = true, &block)
      return yield unless create_scope

      previous_in_class_body = @in_class_body
      begin
        @in_class_body = false
        @scopes.push(Set.new)
        yield
      ensure
        @scopes.pop
        @in_class_body = previous_in_class_body
      end
    end

    # Create a new scope with the same variables as the current scope
    def with_lexical_scope
      scope = @scopes.last.dup
      @scopes.push(scope)
      yield
    ensure
      @scopes.pop
    end

    SIGMA_SUP = {
      "⁰" => 0, "¹" => 1, "²" => 2, "³" => 3, "⁴" => 4,
      "⁵" => 5, "⁶" => 6, "⁷" => 7, "⁸" => 8, "⁹" => 9
    }.freeze

    def rewrite_math_pipeline(source, name, args)
      body = args && args[0]
      lam = math_fn_lambda(body)
      Call.new(nil, name, [lam, source].compact)
    end

    def math_fn_rewrite(name, args)
      return args unless args.is_a?(::Array) && args.length.between?(1, 2)
      body = args[0]
      return args if body.is_a?(Block)
      lam = math_fn_lambda(body)
      out = [lam]
      out << args[1] if args.length == 2
      out
    end

    def math_fn_lambda(body)
      return body if body.nil? || body.is_a?(Block)
      bases = []
      sigma_collect_var_bases(body, bases)
      svar = bases.length == 1 ? bases[0] : "x"
      rbody = sigma_rewrite(body, svar)
      Block.new([Arg.new(svar)], rbody)
    end

    def product_assignment_target?
      # A comma can also be a separator in a call. Only protect the
      # target when the remaining names lead into a destructuring '='.
      @token.type?(:",") && check(/[ \t]*[\p{L}_]\w*(?:[ \t]*,[ \t]*[\p{L}_]\w*)*[ \t]*=(?!=|>)/)
    end

    def factor_bound?(name)
      @scopes.reverse_each.any? { |scope| scope.include?(name) }
    end

    # Keep names intact when possible. The final factor owns the power
    # in xy². In (xy)² the closing parenthesis ends the product first.
    def adjacent_product(name, exponent = 1)
      names = if factor_bound?(name)
                [name]
              elsif name.length > 1 && name.match?(/\A[[:alpha:]]+\z/) && name.each_char.all? { |c| factor_bound?(c) }
                name.chars
              else
                return
              end
      factors = names.map { |n| Var.new(n) }
      if exponent != 1
        factors[-1] = BinaryOp.new(factors.last, :**, Int.new(exponent))
      elsif @token.type?(:SUPERSCRIPT)
        digits = @token.value.chars.map { |c| SIGMA_SUP.fetch(c, c) }.join
        next_token
        factors[-1] = BinaryOp.new(factors.last, :**, Int.new(digits.to_i))
      elsif @token.type?(:"**")
        next_token_skip_whitespace
        factors[-1] = BinaryOp.new(factors.last, :**, parse_pow)
      end
      factors.reduce { |a, b| BinaryOp.new(a, :*, b) }
    end

    # The lexer can include an entire unit expression (x/y or x*y)
    # in a single token. Keep the quantity if any name is unbound.
    def bound_quantity(literal)
      parts = literal.unit_string.split(%r{([*/])}, -1)
      value = literal.number
      op = :*
      parts.each_with_index do |word, i|
        if i.odd?
          op = word.to_sym
          next
        end
        base, exp = sigma_decode_unit(word)
        return unless base
        factor = adjacent_product(base, exp)
        return unless factor
        value = BinaryOp.new(value, op, factor)
      end
      # UNIT_STRING ends at the superscript in 3x²y.
      if SIGMA_SUP.key?(literal.unit_string[-1]) && @token.type?(:ID) && factor_bound?(@token.value.to_s)
        value = BinaryOp.new(value, :*, parse_pow)
      end
      value.at(literal)
    end

    def sigma_decode_unit(unit)
      chars = unit.to_s.chars
      i = 0
      i += 1 while i < chars.length && !SIGMA_SUP.key?(chars[i])
      base = chars[0...i].join
      return nil if base.empty?
      exp = 1
      if i < chars.length
        exp = 0
        while i < chars.length
          d = SIGMA_SUP[chars[i]]
          return nil unless d
          exp = exp * 10 + d
          i += 1
        end
      end
      [base, exp]
    end

    def sigma_collect_var_bases(node, acc)
      case node
      when Var
        name = node.name.to_s
        acc << name unless acc.include?(name)
      when QuantityLiteral
        dec = sigma_decode_unit(node.unit_string)
        acc << dec[0] if dec && !acc.include?(dec[0])
      when BinaryOp
        sigma_collect_var_bases(node.left, acc)
        sigma_collect_var_bases(node.right, acc)
      when UnaryOp
        sigma_collect_var_bases(node.right, acc)
      when UnaryExpression
        sigma_collect_var_bases(node.exp, acc)
      when Call
        sigma_collect_var_bases(node.obj, acc) if node.obj
        Array(node.args).each { |a| sigma_collect_var_bases(a, acc) }
      end
      acc
    end

    def sigma_rewrite(node, svar)
      case node
      when QuantityLiteral
        dec = sigma_decode_unit(node.unit_string)
        if dec && dec[0] == svar
          vref = Var.new(svar)
          coeff = node.number
          return BinaryOp.new(coeff, :*, vref) if dec[1] == 1
          return BinaryOp.new(coeff, :*, BinaryOp.new(vref, :**, Int.new(dec[1])))
        end
        node
      when BinaryOp
        node.left = sigma_rewrite(node.left, svar)
        node.right = sigma_rewrite(node.right, svar)
        node
      when UnaryOp
        node.right = sigma_rewrite(node.right, svar)
        node
      when UnaryExpression
        node.exp = sigma_rewrite(node.exp, svar)
        node
      when Call
        node.obj = sigma_rewrite(node.obj, svar) if node.obj
        if (cargs = node.args)
          ci = 0
          while ci < cargs.length
            cargs[ci] = sigma_rewrite(cargs[ci], svar)
            ci += 1
          end
        end
        node
      else
        node
      end
    end
  end
end
