+ Parser
  # Source that is a piece of a file already registered passes that file's id and
  # its own offset in it.
  -> new(@token_count, @packed_tokens, @source, @values, @line_at, @col_at, @file, @file_id = nil, @file_offset = 0)
    @pos = 0
    @pending_type_hints = []
    @in_class_body = false
    # File-level namespace from an `in Foo:Bar` directive — when
    # set, bare class declarations get prefixed with this. nil =
    # no namespace, declarations land at top level.
    @namespace_prefix = nil
    # All fully-qualified class names declared in this file, used
    # to resolve an unqualified superclass via the Ruby-style
    # walk-up (current namespace → parent → … → top).
    @declared_classes = {}
    # @current_packed is the tagless packed-token i64 for the current
    # position, populated by sync_current from @packed_tokens[@pos].
    # @source is the raw source buffer — tok_equal? and at_kw? /
    # expect_kw? helpers slice into it on demand.
    @current_packed = 0
    @current_type = 0
    # @no_bare_args suppresses bare-arg parsing in parse_call_args_and_block
    # when set true. parse_in_test sets it around its element loop so
    # `in (A B C)` parses as 3 separate elements instead of `A(B C)`.
    @no_bare_args = false
    # @no_ad_hoc_units keeps a number and an unknown word apart: set for the
    # expression of a string interpolation (see ad_hoc_unit_next?).
    @no_ad_hoc_units = false
    # @no_multi_assign stops parse_assignment reading `a, b = v` while a
    # parameter default is parsed (parse_param_default): there the comma
    # separates parameters.
    @no_multi_assign = false
    # @in_multi_assign_target keeps a multiple assignment's last target
    # (`a, h[k] = …`) from reading the `=` as its own `h[k] = …`.
    @in_multi_assign_target = false
    # Token position immediately following a method/fn signature, so a
    # trailing `ro` / `rw` (`-> new(@x) ro`) lowers to a zero-arg accessor
    # call without turning later `ro` / `rw` tokens on the line (`v | ro`)
    # into calls.
    @method_sig_end_pos = -1
    # Per-class-body collection of `with NAME in (typenames)` constraints.
    # nil outside a class/trait body; reset+restored across nested defs.
    @pending_class_constraints = nil
    # Struct names referenced in `- data (StructName)` blocks — the
    # backing C-struct name for a class's instances. PascalCase names
    # listed here are struct references, NOT class references; downstream
    # passes can use this set to distinguish them once they need to.
    @struct_names = {}
    # Locals in scope for ambiguous indexing (see bound_name?).
    @bound_names = [{}]
    # Register this file's per-codepoint line/col tables (already
    # built by the lexer) under a small file_id, so FileOffset
    # locations constructed below can be resolved back to line/col
    # later — see register_file_tables in ast.w for why.
    if @file_id == nil
      @file_id = register_file_tables(@file, @line_at, @col_at)
    sync_current()

  ro :file_id

  -> forbid_ad_hoc_units
    @no_ad_hoc_units = true
    self

  -> register_struct_name(name)
    if name != nil
      @struct_names[name] = true

  -> struct_name?(name)
    @struct_names[name] == true

  # A bound name makes `u1[i]` an index instead of a typed allocation,
  # and `x/r[i]` division instead of indexing the result of a /r map.
  # Bodies can read enclosing bindings, including top-level variables.
  -> bind_name(name)
    @bound_names[@bound_names.size() - 1][name] = true

  -> bound_name?(name)
    i = @bound_names.size() - 1
    while i >= 0
      if @bound_names[i][name] == true
        return true
      i -= 1
    false

  -> push_name_scope
    @bound_names.push({})

  -> pop_name_scope
    @bound_names.pop()

  -> inherit_names(scopes)
    @bound_names = []
    i = 0
    while i < scopes.size()
      @bound_names.push(scopes[i])
      i += 1
    push_name_scope()

  -> bind_target(target)
    if ast_kind(target) == :var
      bind_name(target.name)
    elsif ast_kind(target) == :multi_assign
      targets = target.targets
      i = 0
      while i < targets.size()
        bind_target(targets[i])
        i += 1

  # Raw accessors for packed token descriptors. Production values fit the
  # inline-Int payload. Normalize once so the helpers also accept tagged Token
  # fixtures, then keep shifts and masks unboxed.
  -> tok_type(p)
    parser_tok_type(p)

  -> tok_off(p)
    parser_tok_off(p)

  -> tok_len(p)
    parser_tok_len(p)

  # Set the codepoint array post-construction. The packed token's `off`
  # indexes this array (codepoint-indexed), NOT the byte-indexed
  # @source string. Adding @chars as a 7th constructor arg triggered a
  # C VM constant-pool overflow / IP-misalignment issue, so we set it
  # via this method right after Parser.new.
  -> set_chars(chars)
    @chars = chars
    self

  # Compare a packed token's source bytes against a literal string.
  # See set_chars for why @chars exists separately from @source — the
  # short version is "lexer offsets are codepoint indices and the
  # runtime's String.slice is byte-indexed, so we walk @chars to do
  # the comparison codepoint-by-codepoint". Tungsten keywords and
  # operators are all ASCII, so lit[i] (one codepoint) compares
  # directly to @chars[off+i] (one codepoint).
  -> tok_equal?(p, src, lit)
    # Decode once here rather than dynamically dispatching through tok_len
    # and tok_off. Equality needs both fields from the same token, so two
    # helper calls would repeat numeric normalization and IC dispatch.
    bits = ccall_nobox("w_numeric_to_i64", p)
    len = (bits >> 26) & 0xFFF
    if len != lit.size()
      return false
    # @chars is codepoint-indexed (= source.chars()), matching the token's
    # codepoint offset; @source.slice would be byte-indexed and misalign
    # after any multi-byte UTF-8 char earlier in the file. Keywords and
    # operators are ASCII, so a per-codepoint string compare is exact.
    off = (bits >> 2) & 0xFFFFFF
    ccall_nobox("w_parser_chars_equal_ascii", @chars, off, len, lit) == 1

  -> sync_current
    # Transparently skip :SP tokens so existing parser sites don't see
    # them. @sp_before records whether at least one :SP was skipped,
    # giving disambiguators (e.g., `foo(x)` vs `foo (x)`) a single-bit
    # query without restructuring the grammar around explicit SP nodes.
    p = @pos
    n = @token_count
    if p >= n
      @sp_before = false
      @current_packed = 0
      @current_type = 0
      return nil
    packed = @packed_tokens
    tok = packed[p]
    t = parser_tok_type(tok)
    if t != TOK_SP
      @sp_before = false
      @current_packed = tok
      @current_type = t
      return nil
    p += 1
    while p < n
      tok = packed[p]
      t = parser_tok_type(tok)
      if t != TOK_SP
        @pos = p
        @sp_before = true
        @current_packed = tok
        @current_type = t
        return nil
      p += 1
    @pos = p
    @sp_before = true
    @current_packed = 0
    @current_type = 0

  # Pack a source location into a W_PACKED_LOCATION WValue (w64) for
  # a node's `:loc` slab slot — FileOffset mode: file_id + a
  # byte-into-@chars offset (a codepoint index; see ast.w's
  # register_file_tables comment for why this must NOT be a raw byte
  # offset into @source). The ccall_nobox dispatch returns a fully
  # tagged WValue (W_TAG_PACKED | subtype 7 | mode 2 | file_id |
  # offset). The lowering whitelist marks w_location_file_offset as
  # `:i64` (already boxed) so downstream storage passes it verbatim —
  # the slot really does hold a Location WValue, not a NaN-boxed int
  # with the location payload. Node.line / Node.col reconstruct line/
  # col lazily via the @file_id-keyed tables register_file_tables set
  # up in the constructor. `0` remains the absent-slot sentinel
  # because any tagged Location has bit 49 set and is non-zero.
  -> make_loc_offset(offset)
    ccall_nobox("w_location_file_offset", @file_id, @file_offset + offset)

  # Derive (line, col) for a packed Token by looking up its offset in
  # the lexer-built tables. Each table is one entry per source
  # codepoint — large but already in memory, so the lookup is O(1).
  -> tok_line(packed_tok)
    @line_at[parser_tok_off(packed_tok)]

  -> tok_col(packed_tok)
    @col_at[parser_tok_off(packed_tok)]

  -> current_line
    @line_at[parser_tok_off(@current_packed)]

  -> current_col
    @col_at[parser_tok_off(@current_packed)]

  -> current_offset
    parser_tok_off(@current_packed)

  # True when the token at `tok_pos` is the first real token on its line
  # (only SP / INDENT / DEDENT intervene after the previous line).
  -> tok_starts_line?(tok_pos)
    packed = @packed_tokens
    i = tok_pos - 1
    while i >= 0
      pt = parser_tok_type(packed[i])
      if pt == TOK_NEWLINE
        return true
      if pt != TOK_SP && pt != TOK_INDENT && pt != TOK_DEDENT
        return tok_line(packed[i]) != tok_line(packed[tok_pos])
      i -= 1
    true

  # Compile-error helper — builds the runtime raise dict for a parse
  # error AT THE CURRENT POSITION, deriving file/row/col from @file
  # and the @line_at/@col_at lookup tables (indexed by the current
  # packed token's offset). Replaces the verbose hash-reading raise
  # blocks at error sites. Unrelated to make_loc_offset above: this
  # builds a plain Hash with row/col as ordinary Integers (no bit-
  # packing), so there's no truncation concern here to begin with.
  -> compile_error_at(code, message)
    off = parser_tok_off(@current_packed)
    {rt: :compile_error, code: code, message: message, file: @file, row: @line_at[off], col: @col_at[off], span_length: 1}

  # Packed-loc for any packed Token. Used at AST-construction sites
  # that want the loc for a specific (peeked or saved) token rather
  # than @current_packed.
  -> make_loc_for(packed_tok)
    make_loc_offset(parser_tok_off(packed_tok))

  -> make_loc_here
    make_loc_offset(parser_tok_off(@current_packed))

  # Symbolic name for an integer token type id — used in error
  # messages where the human-friendly symbol name (e.g. "KEYWORD")
  # is more useful than the integer. Inverse of the lexer's
  # type_sym_to_id mapping. Unknown ids fall back to the integer
  # string so messages still surface SOMETHING even for new types
  # the table hasn't been updated for.
  -> tok_type_name(type_id)
    n = tok_type_name_a(type_id)
    if n != nil
      return n
    n = tok_type_name_b(type_id)
    if n != nil
      return n
    n = tok_type_name_c(type_id)
    if n != nil
      return n
    type_id.to_s()

  -> tok_type_name_a(type_id)
    case type_id
    when 0 then "UNKNOWN"
    when 1 then "ID"
    when 2 then "NAME"
    when 3 then "INT"
    when 4 then "DECIMAL"
    when 5 then "STRING"
    when 6 then "SYMBOL"
    when 7 then "TYPE_HINT"
    when 8 then "NEWLINE"
    when 9 then "INDENT"
    when 10 then "DEDENT"
    when 12 then "IVAR"
    when 13 then "CVAR"
    when 14 then "PARG"
    when 15 then "BYTE_ARRAY"
    when 16 then "KEY"
    when 17 then "COLOR"
    when 18 then "CHAR"
    when 19 then "CODEPOINT"
    when 20 then "WORD_ARRAY"
    when 21 then "SYMBOL_ARRAY"
    when 22 then "MAGIC"
    when 23 then "EOF"
    when 24 then "PATH"
    when 25 then "SP"
    when 26 then "KEYWORD"
    when 27 then "TYPE"
    when 28 then "GLOBAL"
    when 29 then "AND"
    when 30 then "OR"
    else nil

  -> tok_type_name_b(type_id)
    case type_id
    when 31 then "FLOAT"
    when 32 then "RATIONAL"
    when 33 then "WVALUE"
    when 34 then "DATE"
    when 35 then "DATETIME"
    when 36 then "TIME"
    when 37 then "MONTH"
    when 38 then "DURATION"
    when 39 then "IP"
    when 40 then "CIDR"
    when 41 then "UUID"
    when 42 then "BASE"
    when 43 then "CURRENCY"
    when 44 then "QUANTITY"
    when 45 then "LAMBDA_ARITY"
    when 46 then "REGEX_CAPTURE"
    when 47 then "STRING_INTERP"
    when 48 then "REGEX"
    when 49 then "BYTE_ARRAY_INTERP"
    when 50 then "LPAREN"
    when 51 then "RPAREN"
    when 52 then "LBRACE"
    when 53 then "RBRACE"
    when 54 then "LBRACKET"
    when 55 then "RBRACKET"
    when 56 then "COMMA"
    when 57 then "COLON"
    when 58 then "SEMICOLON"
    when 59 then "DOT"
    when 60 then "DOTDOT"
    when 61 then "DOTDOTDOT"
    when 62 then "ARROW"
    when 63 then "FAT_ARROW"
    when 64 then "SAFE_NAV"
    when 65 then "BANG"
    when 169 then "PRIMORIAL"
    when 66 then "QUESTION"
    when 67 then "PIPE_FWD"
    when 68 then "MAP"
    when 69 then "BLOCK_CALL"
    when 70 then "CLASS_DEF"
    when 71 then "PUTS_OP"
    when 72 then "PRINT_OP"
    when 73 then "RAISE_OP"
    else nil

  -> tok_type_name_c(type_id)
    case type_id
    when 80 then "PLUS"
    when 81 then "MINUS"
    when 82 then "STAR"
    when 83 then "SLASH"
    when 84 then "PERCENT"
    when 85 then "POW"
    when 90 then "ASSIGN"
    when 91 then "PLUS_EQ"
    when 92 then "MINUS_EQ"
    when 93 then "STAR_EQ"
    when 94 then "SLASH_EQ"
    when 95 then "PERCENT_EQ"
    when 96 then "OR_ASSIGN"
    when 100 then "EQ"
    when 101 then "NEQ"
    when 102 then "LT"
    when 103 then "GT"
    when 104 then "LTE"
    when 105 then "GTE"
    when 106 then "SPACESHIP"
    when 107 then "MATCH"
    when 110 then "LSHIFT"
    when 111 then "RSHIFT"
    when 112 then "AMPERSAND"
    when 113 then "PIPE"
    when 114 then "CARET"
    when 120 then "DOT_PRODUCT"
    when 121 then "CROSS_PRODUCT"
    when 122 then "PLUS_PLUS"
    when 123 then "MINUS_MINUS"
    when 140 then "MAGIC_FILE"
    when 141 then "MAGIC_LINE"
    when 142 then "MAGIC_DIR"
    when 143 then "SUPERSCRIPT"
    when 145 then "BASE32"
    when 146 then "BASE58"
    when 147 then "BASE64"
    when 148 then "IP4"
    when 149 then "CIDR4"
    when 156 then "IP6"
    when 157 then "CIDR6"
    when 159 then "PLUS_MINUS"
    when 168 then "APPROX"
    when 170 then "COMPOSE"
    when 171 then "TETRATE"
    when 172 then "MEMBER"
    when 173 then "NOT_MEMBER"
    when 174 then "UNION"
    when 175 then "INTERSECTION"
    when 176 then "SUBSET"
    when 160 then "POW_EQ"
    when 161 then "AMP_EQ"
    when 162 then "PIPE_EQ"
    when 163 then "CARET_EQ"
    when 164 then "LSHIFT_EQ"
    when 165 then "RSHIFT_EQ"
    else nil

  # Exclusive end-of-span loc for the construct just parsed (AST task
  # #9). The parser hasn't advanced past the next token yet, so its
  # current() is exactly the position right after the construct's last
  # consumed character — the natural exclusive end.
  -> make_end_loc
    make_loc_here()

  # The current token as an error message names it: its source text in
  # backquotes, or words for the tokens that have none.
  -> current_desc
    t = @current_type
    if t in (0 TOK_EOF TOK_NEWLINE TOK_INDENT TOK_DEDENT)
      return tok_words(t)
    off = parser_tok_off(@current_packed)
    len = parser_tok_len(@current_packed)
    out = StringBuffer(32)
    out << "`"
    i = 0
    while i < len && i < 30 && off + i < @chars.size() && @chars[off + i] != "\n"
      out << @chars[off + i]
      i += 1
    out << "..." if i < len
    out << "`"
    out.to_s()

  # What an error message calls a kind of token the parser expected.
  -> tok_words(type_id)
    case type_id
    when 0 then "the end of the file"
    when TOK_EOF then "the end of the file"
    when TOK_NEWLINE then "the end of the line"
    when TOK_INDENT then "an indented block"
    when TOK_DEDENT then "the end of the block"
    when TOK_ID then "a name"
    when TOK_NAME then "a class name"
    when TOK_INT then "an integer"
    when TOK_STRING then "a string"
    when TOK_SYMBOL then "a symbol"
    when TOK_IVAR then "an instance variable"
    when TOK_LPAREN then "`(`"
    when TOK_RPAREN then "`)`"
    when TOK_LBRACE then "`{`"
    when TOK_RBRACE then "`}`"
    when TOK_LBRACKET then "`\[`"
    when TOK_RBRACKET then "`]`"
    when TOK_COMMA then "`,`"
    when TOK_COLON then "`:`"
    when TOK_DOT then "`.`"
    when TOK_ARROW then "`->`"
    when T_FAT_ARROW then "`=>`"
    when TOK_ASSIGN then "`=`"
    when TOK_PIPE then "`|`"
    when TOK_LT then "`<`"
    when TOK_GT then "`>`"
    when TOK_CLASS_DEF then "`+`"
    else tok_type_name(type_id).downcase().replace("_", " ")

  # "an indented block after `if`": the statement a missing block belongs to is
  # the first keyword of the line before, or the arrow of a definition.
  -> expected_words(type_id)
    words = tok_words(type_id)
    if type_id != TOK_INDENT
      return words
    i = @pos - 1
    while i >= 0 && parser_tok_type(@packed_tokens[i]) in (TOK_NEWLINE TOK_SP)
      i -= 1
    opener = nil
    while i >= 0 && parser_tok_type(@packed_tokens[i]) != TOK_NEWLINE
      t = parser_tok_type(@packed_tokens[i])
      if t == TOK_KEYWORD
        opener = @values[i].to_s()
      elsif t == TOK_ARROW && opener == nil
        opener = "->"
      i -= 1
    if opener == nil
      return words
    words + " after `" + opener + "`"

  # Returns the operator symbol (:PLUS, :STAR, …) for the current
  # token, then advances. Replaces the legacy `advance()[:type]`
  # idiom in the binary-op while-loops. The symbol contract is the
  # same one lowering's `op == :PLUS` branches consume.
  -> advance_op_sym
    sym = op_sym(@current_type)
    advance()
    sym

  -> op_sym(type_id)
    case type_id
    when TOK_PLUS then :PLUS
    when TOK_MINUS then :MINUS
    when TOK_STAR then :STAR
    when TOK_SLASH then :SLASH
    when TOK_PERCENT then :PERCENT
    when TOK_POW then :POW
    when T_DOT_PLUS then :DOT_PLUS
    when T_DOT_MINUS then :DOT_MINUS
    when T_DOT_STAR then :DOT_STAR
    when T_DOT_SLASH then :DOT_SLASH
    when T_DOT_PRODUCT then :DOT_PRODUCT
    when TOK_CROSS_PRODUCT then :CROSS_PRODUCT
    when TOK_HADAMARD then :HADAMARD
    when TOK_KRONECKER then :KRONECKER
    when TOK_LSHIFT then :LSHIFT
    when TOK_RSHIFT then :RSHIFT
    when T_DOT_LSHIFT then :DOT_LSHIFT
    when T_DOT_RSHIFT then :DOT_RSHIFT
    when TOK_EQ then :EQ
    when TOK_TRIPLE_EQ then :TRIPLE_EQ
    when TOK_NEQ then :NEQ
    when TOK_APPROX then :APPROX
    when TOK_MATCH then :MATCH
    when TOK_NMATCH then :NMATCH
    when TOK_LT then :LT
    when TOK_GT then :GT
    when TOK_LTE then :LTE
    when TOK_GTE then :GTE
    when TOK_SPACESHIP then :SPACESHIP
    when TOK_AMPERSAND then :AMPERSAND
    when T_DOT_AMP then :DOT_AMP
    when TOK_PIPE then :PIPE
    when T_DOT_PIPE then :DOT_PIPE
    when TOK_CARET then :CARET
    when T_DOT_CARET then :DOT_CARET
    else nil

  -> parse
    exprs = parse_program()
    expect_type(TOK_EOF)
    Tungsten:AST:Program.new(exprs)

  # -- Token stream helpers --

  # Returns the W_LEXICAL_TOKEN i64 at `offset` non-SP positions
  # ahead, or 0 if past EOF. `peek_type(N)` is the common shorthand
  # for `tok_type(peek_packed(N))`.
  -> peek_packed(offset = 1)
    idx = @pos + 1
    n = @token_count
    packed = @packed_tokens
    seen = 0
    while idx < n
      tok = packed[idx]
      if parser_tok_type(tok) != TOK_SP
        seen += 1
        if seen == offset
          return tok
      idx += 1
    0

  # Index in @packed_tokens/@values of the Nth non-SP token past
  # @pos. Returns -1 if past EOF. Used by peek_value_at(N) so it
  # can read @values[idx] without re-walking the SP skip.
  -> peek_pos(offset = 1)
    idx = @pos + 1
    n = @token_count
    packed = @packed_tokens
    seen = 0
    while idx < n
      if parser_tok_type(packed[idx]) != TOK_SP
        seen += 1
        if seen == offset
          return idx
      idx += 1
    -1

  -> peek_type(offset = 1)
    idx = @pos + 1
    n = @token_count
    packed = @packed_tokens
    if offset == 1 && idx < n
      t = parser_tok_type(packed[idx])
      if t != TOK_SP
        return t
      idx += 1
      while idx < n
        t = parser_tok_type(packed[idx])
        if t != TOK_SP
          return t
        idx += 1
      return 0
    seen = 0
    while idx < n
      t = parser_tok_type(packed[idx])
      if t != TOK_SP
        seen += 1
        if seen == offset
          return t
      idx += 1
    0

  # Pre-parsed value at `offset` non-SP positions ahead — reads from
  # @values, which mirrors the hash's :value slot. For ID/KEYWORD/TYPE
  # this is the raw identifier string; for FLOAT/COLOR/RATIONAL it's
  # the lexer's pre-decoded form. Different from .value(@source),
  # which gives raw source bytes only.
  -> peek_value(offset = 1)
    idx = peek_pos(offset)
    if idx < 0
      return nil
    @values[idx]

  # Pre-parsed value at the current position — same data the hash
  # carried in :value. Used at AST-construction sites that consume
  # the lexer's already-decoded form.
  -> current_value
    @values[@pos]

  -> advance
    if @pos >= @token_count
      return nil
    @pos += 1
    sync_current()
    nil

  # Advance-and-return the lexer-decoded value. Equivalent to
  # `advance_value()` but reads @values[@pos] before the bump,
  # avoiding the hash subscript.
  -> advance_value
    if @pos >= @token_count
      return nil
    v = @values[@pos]
    @pos += 1
    sync_current()
    v

  # Integer-id dispatch — same as at_type?(T_SYM) but reads the packed
  # Token's type field directly, skipping the symbol comparison and
  # avoiding hash lookups once the call site is migrated. T_X
  # constants live in core/token.w. The Token class is autoloaded
  # via Lexer.new → Token.make so its top-level T_X assignments are
  # in scope by the time the parser runs.
  -> at_type?(type_id)
    parser_tok_type(@current_packed) == type_id

  -> minus_token?
    at_type?(TOK_MINUS)

  -> star_token?
    at_type?(TOK_STAR)

  -> data_decl_ahead?
    idx = @pos + 1
    while idx < @token_count && parser_tok_type(@packed_tokens[idx]) == TOK_SP
      idx += 1
    if idx >= @token_count
      return false
    t = parser_tok_type(@packed_tokens[idx])
    t == TOK_ID || t == TOK_TYPE

  # Integer-id companion of expect_type(T_SYM). Raises on mismatch.
  # No return value — all callers throw it away.
  -> expect_type(type_id)
    if @current_type != type_id
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected [expected_words(type_id)], got [current_desc()]")
    advance()

  # Combines expect_type + value read — replaces the common idiom
  # `expect_type_value(T_X)`. Raises on type mismatch, otherwise
  # returns @values[pos] then advances.
  -> expect_type_value(type_id)
    if @current_type != type_id
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected [expected_words(type_id)], got [current_desc()]")
    v = @values[@pos]
    advance()
    v

  # Accept either TOK_NAME (PascalCase) or TOK_CONSTANT (SCREAMING_SNAKE) —
  # both used to come through as TOK_NAME before the lexer split. Used at
  # positions like `+ Name`, `is Name`, etc. where pre-split code wrote
  # `expect_name_or_constant()` / `expect_name_or_constant_value()`.
  -> at_name_or_constant?
    at_type?(TOK_NAME) || at_type?(TOK_CONSTANT)

  -> expect_name_or_constant
    if @current_type != TOK_NAME && @current_type != TOK_CONSTANT
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected a class name, got [current_desc()]")
    advance()

  -> expect_name_or_constant_value
    if @current_type != TOK_NAME && @current_type != TOK_CONSTANT
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected a class name, got [current_desc()]")
    v = @values[@pos]
    advance()
    v

  -> at_kw?(kw)
    @current_type == TOK_KEYWORD && @values[@pos] == kw

  -> expect_kw(kw)
    if !at_kw?(kw)
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected `[kw]`, got [current_desc()]")
    advance()

  # Generic (type, literal) check — used for IVAR + specific name
  # combos like `@gpu`, `@schedule` that disambiguate attribute
  # directives. Same pattern as at_kw? but parameterized on type.
  -> at_typed?(type_id, literal)
    @current_type == type_id && tok_equal?(@current_packed, @source, literal)

  -> expect_typed(type_id, literal)
    if !at_typed?(type_id, literal)
      raise compile_error_at(:E_PARSE_EXPECTED_TOKEN, "Expected `[literal]`, got [current_desc()]")
    advance()

  -> expect_method_name
    t = @current_type
    if t in (TOK_ID TOK_TYPE TOK_KEYWORD TOK_NAME TOK_CONSTANT)
      advance()
      return nil
    if t == TOK_LBRACKET && peek_type() == TOK_RBRACKET
      advance()
      advance()
      if @current_type == TOK_ASSIGN
        advance()
      return nil
    if t in (TOK_BANG TOK_PUTS_OP TOK_LSHIFT TOK_RSHIFT TOK_PLUS TOK_MINUS TOK_STAR TOK_POW TOK_SLASH TOK_PERCENT TOK_AMPERSAND TOK_PIPE TOK_CARET T_DOT_PRODUCT TOK_CROSS_PRODUCT TOK_HADAMARD TOK_KRONECKER TOK_EQ TOK_TRIPLE_EQ TOK_NEQ TOK_MATCH TOK_NMATCH TOK_LT TOK_GT TOK_LTE TOK_GTE TOK_SPACESHIP TOK_APPROX)
      advance()
      return nil
    raise compile_error_at(:E_PARSE_EXPECTED_METHOD_NAME, "Expected a method name, got [current_desc()]")

  # String-returning companion. Same dispatch as expect_method_name
  # but returns just the name (e.g. "foo", "[]", "[]=", "+") without
  # the surrounding hash. Used at AST-construction sites that only
  # need the name + an already-captured loc.
  -> expect_method_name_value
    t = @current_type
    if t in (TOK_ID TOK_TYPE TOK_KEYWORD TOK_NAME TOK_CONSTANT)
      return advance_value()
    if t == TOK_LBRACKET && peek_type() == TOK_RBRACKET
      advance()
      advance()
      if @current_type == TOK_ASSIGN
        advance()
        return "[]="
      return "[]"
    if t in (TOK_BANG TOK_PUTS_OP TOK_LSHIFT TOK_RSHIFT TOK_PLUS TOK_MINUS TOK_STAR TOK_POW TOK_SLASH TOK_PERCENT TOK_AMPERSAND TOK_PIPE TOK_CARET T_DOT_PRODUCT TOK_CROSS_PRODUCT TOK_HADAMARD TOK_KRONECKER TOK_EQ TOK_TRIPLE_EQ TOK_NEQ TOK_MATCH TOK_NMATCH TOK_LT TOK_GT TOK_LTE TOK_GTE TOK_SPACESHIP TOK_APPROX)
      return advance_value()
    # TOK_CLASS_DEF is the bare `+` token at line-start positions; after
    # `-> ` it's still the plus method name. Accept it here so
    # `-> +/1` (componentwise add) parses.
    if t == TOK_CLASS_DEF
      return advance_value()
    expect_method_name()
    ""

  -> identifier_name_token?
    t = @current_type
    t == TOK_ID || t == TOK_TYPE || (t == TOK_KEYWORD && @values[@pos] == "with")

  -> keyword_label_token?
    t = @current_type
    (t == TOK_ID || (t == TOK_KEYWORD && @values[@pos] == "with")) && peek_type() == TOK_COLON && peek_type(2) != TOK_COLON

  -> expect_identifier_name
    if identifier_name_token?()
      advance()
      return nil
    expect_type(TOK_ID)

  # String-returning companion — used at AST-construction sites that
  # just need the identifier name. expect_type_value(TOK_ID) doesn't
  # work for soft-identifier keywords (with, in) that
  # identifier_name_token? accepts; this helper preserves that.
  -> expect_identifier_name_value
    if identifier_name_token?()
      return advance_value()
    expect_type_value(TOK_ID)

  -> with_loop_start?
    peek_type() == TOK_ID && peek_type(2) == TOK_KEYWORD && peek_value(2) == "in"

  # Integer-id companion of match?(:SYM) — advances on match.
  -> match_type?(type_id)
    if @current_type != type_id
      return false
    advance()
    true

  -> skip_newlines
    while @current_type in (TOK_NEWLINE TOK_TYPE_HINT)
      if @current_type == TOK_TYPE_HINT
        validate_type_hint_spelling(current_value())
        @pending_type_hints.push(current_value())
      advance()

  -> skip_spaces
    while @current_type == TOK_SP
      advance()

  -> skip_statement_end
    while @current_type in (TOK_NEWLINE TOK_SEMICOLON TOK_TYPE_HINT)
      if @current_type == TOK_TYPE_HINT
        validate_type_hint_spelling(current_value())
        @pending_type_hints.push(current_value())
      advance()

  -> skip_block_whitespace
    while @current_type in (TOK_NEWLINE TOK_SEMICOLON TOK_INDENT TOK_DEDENT)
      advance()

  # -- Program & body parsing --

  -> parse_program
    skip_newlines()
    exprs = Tungsten:AST:BodyBuilder.new()
    while @current_type != TOK_EOF && @current_type != TOK_DEDENT
      expr = parse_expression()
      expr = finish_statement_expression(expr)
      # Loader flattens every `use`d program into one top-level expression
      # stream.  Preserve the declaring file on *all* top-level statements,
      # not only definitions: stable-Core partitioning also needs to own
      # global initializers, aliases, and other executable prelude setup.
      # source_path is a sparse AST sidecar, so this does not enlarge packed
      # slab nodes or change the generated schema ABI. Do not attach it to an
      # interned/inline/singleton leaf: those handles are shared by value (a
      # top-level `nil` in two files is literally the same node), so metadata
      # there would alias provenance. Such unusual standalone leaves make the
      # reuse contract conservatively fall back instead.
      kind = ast_kind(expr)
      if kind != :class_def && kind != :method_def && kind != :fn_def && kind != :module_def && kind != :trait_def
        kind_id = kind_id_table[kind]
        schema_keys = nil
        if kind_id != nil
          schema_keys = slab_keys_table[kind_id]
        occurrence_local = schema_keys != nil && schema_keys.size() > 0 && kind != :bool
        if occurrence_local
          first_offset = slab_offset_for(kind, schema_keys[0])
          occurrence_local = first_offset == nil || first_offset < 256
        if occurrence_local && ast_get(expr, :source_path) == nil
          ast_set(expr, :source_path, @file)
      exprs.push(expr)
    exprs.finish()

  -> parse_body
    expect_type(TOK_INDENT)
    prev_no_multi = @no_multi_assign
    @no_multi_assign = false
    exprs = Tungsten:AST:BodyBuilder.new()
    while !(@current_type in (TOK_DEDENT TOK_EOF))
      expr = parse_expression()
      exprs.push(finish_statement_expression(expr))
    @no_multi_assign = prev_no_multi
    if @current_type != TOK_EOF
      expect_type(TOK_DEDENT)
    exprs.finish()

  -> finish_statement_expression(expr)
    skip_statement_end()
    t = @current_type
    if t != TOK_DOT && t != TOK_INDENT && t != TOK_PIPE_FWD
      return expr
    expr = parse_statement_continuations(expr)
    while @current_type == TOK_PIPE_FWD
      expr = parse_pipeline_tail(expr)
      skip_statement_end()
      expr = parse_statement_continuations(expr)
    expr

  -> statement_continuation_start?
    t = @current_type
    if t == TOK_DOT
      return true
    if t == TOK_INDENT
      t1_type = peek_type()
      if t1_type == TOK_DOT
        return true
      if t1_type == TOK_KEYWORD && peek_value() == "self" && peek_type(2) == TOK_DOT
        return true
    false

  -> parse_statement_continuations(expr)
    while statement_continuation_start?()
      if @current_type == TOK_DOT
        expr = parse_continuation_call(expr, false)
        skip_statement_end()
      elsif @current_type == TOK_INDENT
        advance()
        skip_newlines()
        while @current_type != TOK_DEDENT && @current_type != TOK_EOF
          if @current_type == TOK_DOT
            expr = parse_continuation_call(expr, false)
          elsif at_kw?("self") && peek_type() == TOK_DOT
            expr = parse_continuation_call(expr, true)
          else
            break
          skip_statement_end()
        if @current_type == TOK_DEDENT
          advance()
          skip_statement_end()
    expr

  -> parse_continuation_call(receiver, consume_self)
    if consume_self
      expect_kw("self")
      expect_type(TOK_DOT)
    else
      expect_type(TOK_DOT)
    # Capture line/col/loc of the method-name token BEFORE the call,
    # since expect_method_name() advances past it. For the synthetic
    # `[]` / `[]=` case the helper internally uses the same source
    # location (the LBRACKET), so this stays correct.
    name_line = current_line()
    name_col = current_col()
    name_loc = make_loc_here()
    name = expect_method_name_value()
    result = parse_call_args_and_block(true, name_line, name_col, name)
    args = result[0]
    block = result[1]
    if args == nil
      args = []
    call = Tungsten:AST:Call.new(receiver, name, args, block, name_loc, make_end_loc())
    call

  # -- Expression parsing --

  -> is_block_node?(node)
    return false if ast_get(node, :parenthesized) == true || ast_get(node, :ternary) == true
    t = ast_kind(node)
    if t == :var || t == :ivar || t == :int || t == :string || t == :symbol || t == :binary_op || t == :assign
      return false
    if t == :call
      return node.block != nil
    # A lambda ends with its body: `z = -> (q) …`, then a line `[n, 1]` or `-n`.
    if t == :type_ascription
      return ast_kind(node.expression) == :block
    t in (:if :while :with :parallel_with :case :case_value :begin :block :method_def :fn_def :class_def :trait_def :on_guard)

  # Exclusive end line of `expr` when recorded; else its start line; else
  # the current line. Used to keep tight postfix `[]` on the same line as
  # the receiver (see parse_postfix_from indexing rule).
  -> expr_end_line_for(expr)
    out = current_line()
    if expr != nil
      k = ast_kind(expr)
      if k != :var && k != :ivar && k != :cvar && k != :gvar && k != :self_ref && k != :int && k != :array && k != :hash_literal
        el = expr.end_line
        if el != nil && el > 0
          out = el
        else
          sl = expr.line
          out = sl if sl != nil && sl > 0
    out

  -> parse_expression(allow_passthrough = true)
    entry_t = @current_type
    if entry_t == TOK_KEYWORD
      if current_value() == "trait"
        return parse_trait_def()

      # `in NAMESPACE` file-level directive. Records the prefix on the
      # parser so subsequent `+ Foo` declarations get rewritten to
      # `NAMESPACE:Foo`. Lets ast.w drop the per-class `AST:` prefix.
      # Token shape: KEYWORD("in") SP CONSTANT/NAME/ID SYMBOL* NL.
      if current_value() == "in"
        ns_pos = @pos + 1
        while ns_pos < @token_count && parser_tok_type(@packed_tokens[ns_pos]) == TOK_SP
          ns_pos += 1
        tt = parser_tok_type(@packed_tokens[ns_pos])
        if tt == TOK_NAME || tt == TOK_CONSTANT || tt == TOK_TYPE || tt == TOK_ID
          advance()  # `in`
          skip_spaces()
          ns = advance_value()
          while @current_type == TOK_SYMBOL
            ns = ns + ":" + current_value()
            advance()
          @namespace_prefix = ns
          return Tungsten:AST:NamespaceDecl.new(ns)
    elsif entry_t == TOK_CLASS_DEF
      return parse_class_def()
    elsif entry_t == TOK_ID && @namespace_prefix != nil
      # `constant_alias "WC"` bit directive: parsed here (not as a generic
      # bare call) so the file's active `in` namespace rides along as a
      # second string argument — lowering and the tree-walker register
      # alias → namespace from the args alone, with no file context.
      # Token shape: ID("constant_alias") SP STRING NL. With no active
      # namespace (or a non-literal argument) it parses as an ordinary
      # call, which both engines treat as a no-op.
      if tok_equal?(@current_packed, @source, "constant_alias")
        str_pos = @pos + 1
        while str_pos < @token_count && parser_tok_type(@packed_tokens[str_pos]) == TOK_SP
          str_pos += 1
        if str_pos < @token_count && parser_tok_type(@packed_tokens[str_pos]) == TOK_STRING
          advance()
          skip_spaces()
          alias_name = advance_value()
          return Tungsten:AST:Call.new(nil, "constant_alias", [Tungsten:AST:String.new(alias_name), Tungsten:AST:String.new(@namespace_prefix)], nil)
    elsif entry_t == TOK_IVAR
      # Only the attribute spelling claims this ivar. An assignment to
      # @deprecated or a read of it is still an ordinary expression.
      if tok_equal?(@current_packed, @source, "@deprecated") && peek_type() in (TOK_STRING TOK_STRING_INTERP)
        return parse_deprecated_definition()
      # @fastmath / @strictmath scoped math-mode blocks.
      # Syntax: `@fastmath ->\n  body...` or inline `@fastmath -> expr`.
      # Lowering temporarily overrides ctx[:math_mode_override] to :fast/:strict
      # so float instructions inside the block carry the right fp_flags.
      if tok_equal?(@current_packed, @source, "@fastmath") && peek_type() == TOK_ARROW
        return parse_mathmode_block(:fastmath_block)
      if tok_equal?(@current_packed, @source, "@strictmath") && peek_type() == TOK_ARROW
        return parse_mathmode_block(:strictmath_block)

      # GPU kernel attribute: `@gpu fn NAME(ARGS)` — top-level (not inside a
      # class body). Lowered to a target-specific shader (MSL for v1) by
      # compiler/lib/metal_emitter.w rather than through the normal
      # method-dispatch pipeline.
      if tok_equal?(@current_packed, @source, "@gpu") && peek_type() == TOK_KEYWORD && peek_value() == "fn"
        return parse_gpu_kernel_def()

      # Schedule language (P3.4):
      #   @schedule kernel_name.variant_name
      #     axis :m, parallelize: :threadgroup
      #     axis :b, parallelize: :simdgroup_lane, stride: 32
      if tok_equal?(@current_packed, @source, "@schedule") && peek_type() == TOK_ID && peek_type(2) == TOK_DOT
        return parse_schedule_def()
      if tok_equal?(@current_packed, @source, "@layout") && peek_type() == TOK_ID && peek_type(2) == TOK_DOT
        return parse_layout_def()
    elsif entry_t == TOK_NAME
      # `Math.promote -> body` / `Math.trap -> body` / `Math.wrap -> body`
      # lexical integer-overflow-mode blocks. They re-route default int +/-/*
      # within the block's lexical scope: promote → BigInt on overflow, trap →
      # abort on overflow, wrap → explicit native silent-wrap. Token shape:
      # NAME("Math") DOT ID(mode) ARROW. Only intercepted for the three known
      # modes; any other `Math.foo -> ...` falls through to normal parsing.
      if current_value() == "Math" && peek_type() == TOK_DOT && peek_type(2) == TOK_ID && peek_type(3) == TOK_ARROW
        ovf_mode_name = peek_value(2)
        if ovf_mode_name == "promote" || ovf_mode_name == "trap" || ovf_mode_name == "wrap"
          return parse_overflow_block(ovf_mode_name)
    elsif entry_t == TOK_MINUS
      # `- ivars` block: typed slab-layout declaration for class
      # constructors. Format:
      #   - ivars
      #     @field1 w64
      #     @field2 ast
      # Emits {node: :ivars_decl, entries: [{name, type}, ...]} so
      # downstream lowering / generator passes can drive SC selection
      # and accessor generation from the declared shape. Lower
      # silently ignores unknown class-body node kinds, so this is
      # free to add even before the consumer lowering lands.
      if peek_type() == TOK_ID && peek_value() == "ivars"
        advance()       # `-`
        skip_spaces()
        advance()       # `ivars`
        skip_newlines()
        entries = []
        if @current_type == TOK_INDENT
          advance()
          while @current_type != TOK_DEDENT && @current_type != TOK_EOF
            skip_newlines()
            if @current_type == TOK_DEDENT || @current_type == TOK_EOF
              break
            if @current_type != TOK_IVAR
              raise compile_error_at(:E_PARSE_EXPECTED_IVAR, "Expected an `@name` in the `- ivars` block, got [current_desc()]")
            field_name = advance_value()
            # Type spec: slurp tokens up to the next newline. The
            # exact text doesn't matter at lower time yet; preserve
            # it for future tooling.
            type_parts = []
            while @current_type != TOK_NEWLINE && @current_type != TOK_DEDENT && @current_type != TOK_EOF
              type_parts.push(current_value())
              advance()
            entries.push({name: field_name, type: type_parts.join("")})
            skip_newlines()
          if @current_type == TOK_DEDENT
            advance()
        return Tungsten:AST:IvarsDecl.new(entries)

      # Data declaration: - data / raw N OR typed fields
      # Only valid inside a class body (detected by indent context)
      if data_decl_ahead?()
        saved = @pos
        advance()
        skip_spaces()
        if @current_type in (TOK_ID TOK_TYPE)
          name = advance_value()
          skip_spaces()
          # Optional `(StructName)` — the backing C-struct name for this
          # class's instances. PascalCase here is a struct reference, not
          # a class reference; capture the raw value (don't parse through
          # parse_primary, which would make a class node) and register the
          # name in @struct_names so future passes can distinguish.
          struct_name = nil
          if @current_type == TOK_LPAREN
            advance()
            skip_spaces()
            if @current_type in (TOK_NAME TOK_CONSTANT TOK_ID TOK_TYPE)
              struct_name = advance_value()
              register_struct_name(struct_name)
              skip_spaces()
            if @current_type == TOK_RPAREN
              advance()
            skip_spaces()
          skip_newlines()
          if @current_type == TOK_INDENT
            advance()
            skip_spaces()
            if @current_type == TOK_ID && current_value() == "raw"
              # Raw byte layout: raw N
              advance()
              skip_spaces()
              if @current_type == TOK_INT
                count = advance_value()
                skip_spaces()
                skip_newlines()
                if @current_type == TOK_DEDENT
                  advance()
                return Tungsten:AST:ViewDecl.new(name, "raw", count)
            else
              # Structured layout: typed fields
              fields = []
              depth = 1
              base_pointer_line = false
              while depth > 0 && @current_type != TOK_EOF
                if @current_type == TOK_INDENT
                  depth += 1
                  advance()
                elsif @current_type == TOK_DEDENT
                  depth -= 1
                  advance()
                  if depth == 0 && @current_type == TOK_STAR
                    depth = 1
                    base_pointer_line = true
                elsif @current_type == TOK_NEWLINE
                  advance()
                  if base_pointer_line && @current_type != TOK_STAR
                    break
                elsif @current_type == TOK_SP
                  advance()
                elsif @current_type in (TOK_STAR TOK_ID TOK_TYPE TOK_NAME TOK_CONSTANT)
                  fields.push(parse_data_field())
                else
                  advance()
              return Tungsten:AST:ViewDecl.new(name, "struct", {fields: fields, struct_name: struct_name})
          # Not a data decl — backtrack
          @pos = saved
          sync_current()
        else
          @pos = saved
          sync_current()

    start_tok = @current_packed
    expr = parse_assignment()

    post_t = @current_type
    if post_t != TOK_TYPE_HINT && post_t != TOK_KEYWORD && post_t != TOK_ARROW && post_t != TOK_LBRACE && post_t != TOK_COLON
      return expr

    start_line = tok_line(start_tok)

    # Expression-local type ascription. Assignment already consumes a
    # trailing `## type` into Assign#type_hint; this companion handles the
    # same syntax inside parentheses and arguments, e.g. `($value ## i64)`.
    # Keeping it here gives the ascription lower precedence than arithmetic
    # while still consuming it before the enclosing `)` / `,` delimiter.
    # NEVER onto a def: a def inside a class body ends by consuming its
    # DEDENT, which leaves a next-line `## i64: name` param annotation as
    # the current token here — attaching it to the just-parsed method-def
    # swallowed the hint meant for the NEXT def (class-method `## i64:`
    # ascriptions silently never typed their bodies). Defs take no trailing
    # ascription; own-line hints flow to @pending_type_hints via
    # skip_statement_end for the next def to consume.
    ek = ast_kind(expr)
    if post_t == TOK_TYPE_HINT && ek != :method_def && ek != :fn_def
      expr = consume_trailing_type_ascription(expr)
      ek = ast_kind(expr)

    # Implicit each: expr -> block (must be same line)
    if ek != :method_def && ek != :fn_def && current_line() == start_line && (@current_type == TOK_ARROW || @current_type == TOK_LBRACE)
      block = nil
      each_loc = make_loc_here()
      if @current_type == TOK_ARROW
        block = parse_lambda()
      elsif @current_type == TOK_LBRACE
        block = parse_block()
      if block != nil
        if ek == :var && expr.name == "each"
          expr = Tungsten:AST:Call.new(nil, "each", [], block, each_loc, make_end_loc())
        else
          expr = Tungsten:AST:Call.new(expr, "each", [], block, each_loc, make_end_loc())

    # Suffix if/unless/while/rescue (only for simple expressions, not block statements)
    if @current_type == TOK_KEYWORD && current_line() == start_line && !is_block_node?(expr)
      kw = @values[@pos]
      if kw == "if"
        advance()
        condition = parse_assignment()
        expr = Tungsten:AST:If.new(condition, [expr])

      elsif kw == "unless"
        advance()
        condition = parse_assignment()
        expr = Tungsten:AST:If.new(Tungsten:AST:Not.new(condition), [expr])

      elsif kw == "while"
        advance()
        condition = parse_assignment()
        expr = Tungsten:AST:While.new(condition, [expr])

      elsif kw == "rescue"
        advance()
        fallback = parse_assignment()
        expr = Tungsten:AST:RescueExpr.new(expr, fallback)

    if allow_passthrough && current_line() == start_line && @current_type == TOK_COLON
      # `<int>: a, b, c` — initialize each of a, b, c to <int> (multi-init).
      # An int literal as a bare statement is never a meaningful passthrough,
      # so the int gate disambiguates from `expr : x`. Desugars to a
      # MultiAssign destructuring a replicated array.
      if ast_kind(expr) == :int
        advance()
        targets = [Tungsten:AST:Var.new(advance_value())]
        while @current_type == TOK_COMMA
          advance()
          targets.push(Tungsten:AST:Var.new(advance_value()))
        elements = []
        i = 0
        while i < targets.size()
          elements.push(expr)
          i += 1
        return Tungsten:AST:MultiAssign.new(targets, Tungsten:AST:Array.new(elements))
      advance()
      passthrough = parse_assignment()
      expr = Tungsten:AST:Passthrough.new(expr, passthrough)

    expr

  -> parse_assignment
    # A multiple assignment may open with a splat (`*init, last = a`) or a
    # nested target list (`(a, b), c = v`); neither starts an expression
    # that could itself be assigned, so try the pattern first.
    if (@current_type == TOK_STAR || @current_type == TOK_LPAREN) && !@no_multi_assign
      multi = try_parse_multi_assign(nil)
      if multi != nil
        return multi
    left = parse_ternary()
    t = @current_type
    if t < 90 && t != TOK_COMMA && t != TOK_TYPE_HINT
      return left

    if t == TOK_ASSIGN
      advance()
      value = parse_assign_value()
      # Inline type annotation: a = 34 ## i128
      # Inline memory hint:     a = [] ## reuse  /  a = {} ## recycle
      # Inline axis tag:        a = expr ## axis :name [, type]
      hint = nil
      axis_name = nil
      if @current_type == TOK_TYPE_HINT
        hint = current_value()
        # Strip trailing comment: "i64  # comment" → "i64"
        comment_pos = hint.index("#")
        if comment_pos != nil
          hint = hint.slice(0, comment_pos)
        hint = hint.strip()
        validate_type_hint_spelling(hint)
        validate_type_hint_tail(hint)
        advance()
        # Memory hints attach to the RHS allocation node, not to the assign
        # as a type annotation. Lowering reads :reuse_safe from the literal.
        if fold_hint_text?(hint)
          value = Tungsten:AST:TypeAscription.new(value, hint)
          hint = fold_hint_rest_type(hint)
        if hint == nil
          nil
        elsif hint == "reuse"
          if value != nil
            value.reuse_safe = true
          hint = nil
        elsif hint == "recycle"
          if value != nil
            value.recycle_safe = true
          hint = nil
        elsif hint == "reuse_drain"
          # Hash-only: reuse slot + drain values to pools on reset. Only
          # applies to {} literals; non-hash RHS silently ignores.
          if value != nil && ast_kind(value) == :hash_literal
            value.reuse_safe = true
            value.drain_safe = true
          hint = nil
        elsif hint == "stack"
          # Opt-in stack allocation for SmallArray.new (and
          # eventually array literals). Caller asserts the value won't
          # outlive its allocating frame. A future escape analysis
          # will set this flag automatically when safe.
          if value != nil
            value.stack_safe = true
          hint = nil
        elsif hint.starts_with?("axis ")
          # Schedule-language axis tag: `## axis :m` or `## axis :b, i32`.
          # Stored on the assign as :axis_name; remaining text after a
          # comma is the type hint.
          rest = hint.slice(5, hint.size() - 5).strip()
          comma_pos = rest.index(",")
          if comma_pos != nil
            axis_part = rest.slice(0, comma_pos).strip()
            type_part = rest.slice(comma_pos + 1, rest.size() - comma_pos - 1).strip()
            hint = type_part
          else
            axis_part = rest
            hint = nil
          if axis_part.starts_with?(":")
            axis_part = axis_part.slice(1, axis_part.size() - 1)
          axis_name = axis_part
      target = to_assign_target(left)
      bind_target(target)
      result = Tungsten:AST:Assign.new(target, value, hint)
      if axis_name != nil
        result.axis_name = axis_name
      return result

    if t == TOK_PLUS_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :PLUS, value)

    if t == TOK_MINUS_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :MINUS, value)

    if t == TOK_STAR_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :STAR, value)

    if t == TOK_SLASH_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :SLASH, value)

    if t == T_PERCENT_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :PERCENT, value)

    if t == TOK_POW_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :POW, value)

    if t == TOK_AMP_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :AMPERSAND, value)

    if t == TOK_PIPE_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :PIPE, value)

    if t == T_CARET_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :CARET, value)

    if t == T_LSHIFT_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :LSHIFT, value)

    if t == T_RSHIFT_EQ
      at = make_loc_here()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :RSHIFT, value)

    if t == TOK_PLUS_PLUS
      at = make_loc_here()
      advance()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :PLUS, Tungsten:AST:Int.new(1))

    if t == TOK_MINUS_MINUS
      at = make_loc_here()
      advance()
      target = to_assign_target(left)
      return compound_assign_at(at, target, :MINUS, Tungsten:AST:Int.new(1))

    if t == TOK_OR_ASSIGN
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      bind_target(target)
      return Tungsten:AST:Assign.new(target, Tungsten:AST:Or.new(left, value))

    # Swap: `a <> b` exchanges two variables. Desugars to the same
    # MultiAssign shape the multi-init path builds — targets [a, b]
    # destructuring the array [b, a] — so lowering and the interpreter
    # need no new node kind.
    if t == TOK_SWAP && ast_kind(left) == :var
      advance()
      lname = left.name
      rname = expect_type_value(TOK_ID)
      targets = [Tungsten:AST:Var.new(lname), Tungsten:AST:Var.new(rname)]
      elements = [Tungsten:AST:Var.new(rname), Tungsten:AST:Var.new(lname)]
      return Tungsten:AST:MultiAssign.new(targets, Tungsten:AST:Array.new(elements))

    # Multiple assignment: `a, b = expr` / `a, b = b, a` (see
    # try_parse_multi_assign).
    if t == TOK_COMMA && valid_assign_target?(left) && !@no_multi_assign
      multi = try_parse_multi_assign(to_assign_target(left))
      if multi != nil
        return multi

    # Typed-target assignment: `x ## i64 = 0`. The lexer ends the hint at
    # `=`, so the shape arrives as target, TYPE_HINT("i64"), ASSIGN, value.
    # Normalize to the SAME Assign(+type_hint) node the postfix form
    # (`x = 0 ## i64`) builds, so lowering, both interpreters, and the GPU
    # emitter see one canonical shape.
    if @current_type == TOK_TYPE_HINT && peek_type() == TOK_ASSIGN && valid_assign_target?(left)
      hint = current_value()
      comment_pos = hint.index("#")
      if comment_pos != nil
        hint = hint.slice(0, comment_pos)
      hint = hint.strip()
      validate_type_hint_spelling(hint)
      advance()
      advance()
      value = parse_assign_value()
      target = to_assign_target(left)
      bind_target(target)
      return Tungsten:AST:Assign.new(target, value, hint)

    left

  # Multiple assignment `t1, t2, … = v1, v2, …` or `t1, t2, … = expr`.
  # A target is anything assignable (`x`, `@x`, `obj.attr`, `h[k]`), a
  # nested parenthesized list `(a, b)`, or `*t` (at most one per list),
  # which gathers the values the other targets leave into an Array. The
  # result is a MultiAssign whose targets are leaves or nested MultiAssign
  # nodes with a nil value; a splat target's index is the `:splat_index`
  # sidecar. A comma-separated right side becomes an Array node.
  #
  # Parsed speculatively from `first` (the already-parsed first target, or
  # nil when the list opens with `*` or `(`): when the tokens do not form a
  # target list followed by `=`, the position is restored and nil returned
  # so the caller reads them as an ordinary expression.
  # Flat token lookahead before speculative multi-assign parsing. Avoids
  # entering begin/rescue or double-parsing parenthesized expressions and
  # comma lists that have no depth-0 `=` (and keeps the stage-0 C VM — which
  # does not unwind `rescue` — from aborting on trailing commas like `{a: X,}`).
  -> multi_assign_eq_ahead?
    p = @pos
    n = @token_count
    paren = 0
    bracket = 0
    brace = 0
    while p < n
      tt = parser_tok_type(@packed_tokens[p])
      if tt == TOK_LPAREN
        paren += 1
      elsif tt == TOK_RPAREN
        return false if paren == 0
        paren -= 1
      elsif tt == TOK_LBRACKET
        bracket += 1
      elsif tt == TOK_RBRACKET
        return false if bracket == 0
        bracket -= 1
      elsif tt == TOK_LBRACE
        brace += 1
      elsif tt == TOK_RBRACE
        return false if brace == 0
        brace -= 1
      elsif paren == 0 && bracket == 0 && brace == 0
        return true if tt == TOK_ASSIGN
        if !(tt in (TOK_SP TOK_COMMA TOK_STAR TOK_DOT TOK_ID TOK_TYPE TOK_NAME TOK_CONSTANT TOK_IVAR TOK_CVAR TOK_GLOBAL TOK_KEYWORD))
          return false
      p += 1
    false

  -> try_parse_multi_assign(first)
    return nil if !multi_assign_eq_ahead?()
    saved_pos = @pos
    saved_target_flag = @in_multi_assign_target
    pattern = nil
    begin
      pattern = parse_multi_assign_targets(first)
    rescue err
      pattern = nil
      @in_multi_assign_target = saved_target_flag
    if pattern == nil || @current_type != TOK_ASSIGN || !multi_assign_pattern?(pattern)
      @pos = saved_pos
      sync_current()
      return nil
    advance()
    value = parse_assign_value()
    if @current_type == TOK_COMMA
      values = [value]
      while @current_type == TOK_COMMA
        advance()
        values.push(parse_assign_value())
      value = Tungsten:AST:Array.new(values)
    bind_target(pattern)
    node = Tungsten:AST:MultiAssign.new(pattern.targets, value)
    splat = ast_get(pattern, :splat_index)
    if splat != nil
      ast_set(node, :splat_index, splat)
    node

  # A single plain target (`a = v`) is an ordinary Assign; a pattern needs
  # two targets, a splat, or a nested list.
  -> multi_assign_pattern?(pattern)
    targets = pattern.targets
    targets.size() > 1 || ast_get(pattern, :splat_index) != nil || (targets.size() == 1 && ast_kind(targets[0]) == :multi_assign)

  # A comma-separated target list; nil when a target is not assignable or
  # the list has two splats.
  -> parse_multi_assign_targets(first)
    targets = []
    splat = nil
    if first != nil
      targets.push(first)
    else
      shape = parse_multi_assign_target_into(targets)
      if shape == nil
        return nil
      if shape == :splat
        splat = 0
    while @current_type == TOK_COMMA
      advance()
      shape = parse_multi_assign_target_into(targets)
      if shape == nil || (shape == :splat && splat != nil)
        return nil
      if shape == :splat
        splat = targets.size() - 1
    node = Tungsten:AST:MultiAssign.new(targets, nil)
    if splat != nil
      ast_set(node, :splat_index, splat)
    node

  -> parse_multi_assign_target_into(targets)
    if @current_type == TOK_STAR
      advance()
      leaf = parse_multi_assign_leaf()
      if leaf == nil
        return nil
      targets.push(leaf)
      return :splat
    if @current_type == TOK_LPAREN
      advance()
      inner = parse_multi_assign_targets(nil)
      if inner == nil || @current_type != TOK_RPAREN
        return nil
      advance()
      targets.push(inner)
      return :nested
    leaf = parse_multi_assign_leaf()
    if leaf == nil
      return nil
    targets.push(leaf)
    :leaf

  -> parse_multi_assign_leaf
    prev = @in_multi_assign_target
    @in_multi_assign_target = true
    expr = parse_ternary()
    @in_multi_assign_target = prev
    if !valid_assign_target?(expr)
      return nil
    to_assign_target(expr)

  # Right-hand side of an assignment. Postfix `rescue` binds TIGHTER than
  # `=` here (Ruby's `lhs = arg rescue arg`), so `x = e rescue f` parses
  # as `x = (e rescue f)` and binds x to f when e raises — not as
  # `(x = e) rescue f`, which left x unbound. Statement-level
  # `stmt rescue handler` (no assignment) still wraps the whole statement
  # in parse_statement; the same-line / non-block guards mirror its rules
  # so a `rescue` clause of an enclosing `begin` is never captured here.
  -> parse_assign_value
    start_tok = @current_packed
    value = parse_assignment()
    if @current_type == TOK_KEYWORD && @values[@pos] == "rescue" && current_line() == tok_line(start_tok) && !is_block_node?(value)
      advance()
      fallback = parse_assignment()
      value = Tungsten:AST:RescueExpr.new(value, fallback)
    value

  -> valid_assign_target?(node)
    t = ast_kind(node)
    if !(t in (:var :gvar :ivar :cvar :call :view_field_var))
      return false
    # Reject bare `func(args)` (no receiver, has args) — it would
    # silently lower as `func = value` (local-var assign of the
    # function name) rather than an intended ast_set/setter call.
    if t == :call && node.receiver == nil && !node.args.empty?()
      return false
    true

  -> to_assign_target(node)
    if ast_kind(node) in (:var :gvar :ivar :cvar :view_field_var)
      return node
    if ast_kind(node) == :call
      if node.receiver == nil && node.args.empty?() && node.block == nil
        return Tungsten:AST:Var.new(node.name)
      # `recv.method(...) = value` is valid (setter dispatch). A bare
      # `func(...) = value` with no receiver silently falls through to
      # a local-var assign of the function name — dropping the intended
      # mutation. Reject so typos like `node.x = v` surface.
      if node.receiver == nil
        raise compile_error_at(:E_PARSE_INVALID_ASSIGN_TARGET, "Cannot assign to a bare function call — did you mean a setter via `ast_set(...)` or `obj.method = ...`?")
      return node
    # PascalCase identifiers parse as class_ref (e.g. `Wit`, `FooBar`,
    # `WIT_keys`). They are not assignable variables. SCREAMING_SNAKE
    # (`WIT_KEYS`, `GOOD_7`) and snake_case (`wit_keys`) are fine.
    if ast_kind(node) == :class_ref
      raise compile_error_at(:E_PARSE_INVALID_ASSIGN_TARGET, "Cannot assign to PascalCase name `[node.name]` — it is a class reference. Use snake_case or SCREAMING_SNAKE for variables (e.g. `wit_keys` or `WIT_KEYS`).")
    raise compile_error_at(:E_PARSE_INVALID_ASSIGN_TARGET, "Invalid assignment target")

  # -- Ranges --

  -> parse_ternary
    condition = parse_comparison()
    t = @current_type
    if t < 26 || (t >= 50 && t <= 58) || (t >= 80 && t != TOK_COMPOSE)
      return condition
    parse_ternary_from(parse_message_chain_from(parse_range_from(parse_pipeline_from(parse_composition_from(parse_or_from(parse_and_from(parse_in_test_from(condition))))))))

  -> parse_ternary_from(condition)
    if @current_type == TOK_QUESTION
      advance()
      true_val = parse_assignment()
      # Drop a `## type` ascription on the true branch (e.g.
      # `cond ? 1 ## T : 0 ## T`). v0 doesn't apply the hint;
      # lowering still infers from the underlying expression.
      while @current_type == TOK_TYPE_HINT
        validate_type_hint_spelling(current_value())
        advance()
      expect_type(TOK_COLON)
      false_val = parse_assignment()
      node = Tungsten:AST:If.new(condition, [true_val], [], [false_val])
      ast_set(node, :ternary, true)
      return node
    condition

  # Space-separated trailing method call: `EXPR .method(args)` binds the call
  # to the WHOLE preceding expression (low precedence), unlike `EXPR.method`
  # (no space) which binds tightly to the immediate operand. Lets a range or
  # other operator expression be the receiver without parens, e.g.
  # `0..100 .count(:prime?)` == `(0..100).count(:prime?)`.
  #
  # sync_current() transparently skips :SP and records @sp_before, so a
  # space-preceded `.` shows up as a TOK_DOT with @sp_before true. The tight
  # postfix loop (parse_postfix_from) declines such a dot (`!@sp_before`),
  # leaving it for this lower-precedence level. A leading-dot line
  # continuation arrives as a newline, not @sp_before, so it is untouched.
  -> parse_message_chain
    parse_message_chain_from(parse_range())

  -> parse_message_chain_from(expr)
    while @current_type == TOK_DOT && @sp_before
      dot_loc = make_loc_here()
      advance()
      name_line = current_line()
      name_col = current_col()
      name = expect_method_name_value()
      result = parse_call_args_and_block(true, name_line, name_col, name)
      args = result[0]
      block = result[1]
      if args == nil
        args = []
      call = Tungsten:AST:Call.new(expr, name, args, block, dot_loc, make_end_loc())
      # Any tight postfix (`.foo` `/map` `[i]`) chains onto the result.
      expr = parse_postfix_from(call)
    expr

  -> parse_range
    parse_range_from(parse_pipeline())

  -> parse_range_from(left)
    t = @current_type
    if t == TOK_DOTDOT
      advance()
      # Open-ended range: 1.. (right absent)
      right = nil
      if !(@current_type in (TOK_RBRACKET TOK_RPAREN TOK_NEWLINE TOK_EOF TOK_COMMA TOK_DEDENT TOK_ARROW))
        right = parse_or()
      return Tungsten:AST:Range.new(left, right, false)
    if t == TOK_DOTDOTDOT
      advance()
      right = nil
      if !(@current_type in (TOK_RBRACKET TOK_RPAREN TOK_NEWLINE TOK_EOF TOK_COMMA TOK_DEDENT TOK_ARROW))
        right = parse_or()
      return Tungsten:AST:Range.new(left, right, true)
    left

  -> parse_pipeline
    parse_pipeline_from(parse_composition())

  -> parse_pipeline_from(left)
    while @current_type == TOK_PIPE_FWD
      left = parse_pipeline_tail(left)
    left

  # Composition creates a unary closure. Its operands are callable syntax:
  # a bare function/closure name, a method reference, or a closure expression.
  # Neither function is invoked until the resulting closure is called.
  -> parse_composition
    parse_composition_from(parse_or())

  -> parse_composition_from(left)
    if @current_type == TOK_COMPOSE
      advance()
      right = parse_composition()
      arg = Tungsten:AST:Var.new("__composition#arg")
      body = composition_call(left, composition_call(right, arg))
      return Tungsten:AST:Block.new(["__composition#arg"], [body])
    left

  -> composition_call(operand, argument)
    if ast_kind(operand) == :var
      return Tungsten:AST:Call.new(nil, operand.name, [argument])
    if ast_kind(operand) == :call && operand.receiver != nil && operand.args.size() == 0 && operand.block == nil
      return Tungsten:AST:Call.new(operand.receiver, operand.name, [argument])
    if ast_kind(operand) == :block || ast_kind(operand) == :lambda_arity || ast_kind(operand) == :binary_op
      return Tungsten:AST:Call.new(operand, "call", [argument])
    raise compile_error_at(:E_PARSE_COMPOSITION_OPERAND, "composition requires callable names, method references, or closures")

  -> parse_pipeline_tail(left)
    advance()
    if @current_type == TOK_DOT
      dot_loc = make_loc_here()
      advance()
      name_line = current_line()
      name_col = current_col()
      name = expect_method_name_value()
      result = parse_call_args_and_block(true, name_line, name_col, name)
      args = result[0]
      block = result[1]
      if args == nil
        args = []
      call = Tungsten:AST:Call.new(left, name, args, block, dot_loc, make_end_loc())
      return call
    target = parse_or()
    pipe_target(left, target)

  -> pipe_target(left, target)
    if ast_kind(target) == :call
      recv = target.receiver
      args = [left]
      if target.args != nil
        i = 0
        while i < target.args.size()
          args.push(target.args[i])
          i += 1
      if recv != nil && ast_kind(recv) == :self_ref
        return Tungsten:AST:Call.new(left, target.name, target.args, target.block)
      return Tungsten:AST:Call.new(recv, target.name, args, target.block)
    if ast_kind(target) == :var
      return Tungsten:AST:Call.new(nil, target.name, [left])
    Tungsten:AST:Call.new(target, "call", [left])

