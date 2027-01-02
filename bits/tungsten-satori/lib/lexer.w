# Satori lexer: tokens plus layout.
#
# Physical lines are joined into logical lines while brackets are open, a
# line ends with an infix operator, `:`, `:=` or `,`, or the next line starts
# with an infix operator such as `=`, `→`, `∧`, `≤` or `:=`. Each logical line keeps
# the indentation of its first physical line; the parser builds blocks from
# indentation. `--` starts a comment.

+ Tok
  ro :kind, :text, :line, :col
  rw :sp_before, :sp_after
  # kind: :id :num :dec :rat :sup :str :sym :kw
  -> new(@kind, @text, @line, @col, @sp_before = false, @sp_after = false)

  -> to_s
    @text

+ LLine
  ro :indent, :toks, :line
  -> new(@indent, @toks, @line)

SAT_KEYWORDS_LIST = ["opaque", "def", "theorem", "lemma", "example", "axiom", "inductive", "structure", "prop_structure", "class", "import",
   "private", "namespace", "mutual",
   "fun", "λ", "if", "then", "else", "by", "have", "show", "calc", "let", "in",
   "instance", "notation", "variable", "open", "section", "end", "where", "at", "using", "with", "from", "match"]

SAT_SYMBOLS_LIST = ["<;>", "⊢", "?_", ":=", "=>", "->", "<->", "<=", ">=", "!=", "/\\", "\\/", "::", "++", "..",
   "→", "↔", "∧", "∨", "¬", "≠", "≤", "≥", "∀", "∃", "∈", "∉", "⊆", "∣", "×", "⟨", "⟩",
   "←", "·", "∘", "∑", "∏", "∪", "∩", "⁻¹", "†", "√", "|",
   "(", ")", "\[", "\]", "{", "}", ",", ":", ";", "+", "-", "*", "/", "%", "^", "<", ">", "=", "!", "_", "@", "#", "."]

-> normalize_sym(s)
  case s
  when "->"
    "→"
  when "<->"
    "↔"
  when "<="
    "≤"
  when ">="
    "≥"
  when "!="
    "≠"
  when "/\\"
    "∧"
  when "\\/"
    "∨"
  else
    s

-> build_kw_set
  h = {}
  SAT_KEYWORDS_LIST.each -> (w)
    h[w] = true
  h

-> build_str_set(items)
  h = {}
  items.each -> (w)
    h[w] = true
  h

# Per-first-byte dispatch table: b0 -> [[bytes, byte_len, char_len, norm_text, is_lam_kw], ...]
-> build_sym_by_b0
  tbl = Array.new(256)
  i = 0
  while i < 256
    tbl[i] = []
    i += 1
  SAT_SYMBOLS_LIST.each -> (s)
    bytes = ccall("w_string_bytes_view", s) ## u8[]
    b0 = bytes[0]
    clen = s.chars.size
    tbl[b0].push([bytes, bytes.size, clen, normalize_sym(s), s == "λ"])
  tbl

SAT_KW_SET = build_kw_set()
SAT_SYM_BY_B0 = build_sym_by_b0()

SAT_CONT_AFTER = build_str_set(["→", "↔", "∧", "∨", ":=", ":", ",", "+", "-", "*", "/", "=", "<", ">", "≤", "≥", "≠", "∈", "∉", "∪", "∩", "∘", "=>", "::", "++", "^", "(", "\[", "{", "⟨", "×", "∣", "⊆"])
SAT_CONT_BEFORE = build_str_set(["=", "→", "↔", "∧", "∨", "≤", "≥", "<", ">", "≠", "∈", "∉", "∪", "∩", "∘", "*", "/", "++", "::", "∣", "⊆", "×", ":="])
SAT_HDR_KW = build_str_set(["theorem", "lemma", "axiom", "def", "opaque", "private", "instance"])
SAT_TAC_START = build_str_set(["·", "intro", "intros", "exact", "apply", "refine", "assumption", "rfl", "trivial",
   "constructor", "split", "left", "right", "use", "exists", "exfalso", "by_contra", "by_contradiction",
   "by_cases", "contradiction", "have", "set", "let", "set!", "show", "change", "obtain", "rcases",
   "cases", "interval_cases", "induction", "rw", "rewrite", "simp", "simp_all", "simpa", "unfold",
   "decide", "norm_num", "ring", "field_simp", "linear_combination", "linarith", "arith", "omega",
   "positivity", "continuity", "canalytic", "analytic", "push_cast", "nlinarith", "sat",
   "auto", "tauto", "aesop", "specialize", "symm", "calc", "ext", "funext", "subst", "sorry",
   "admit", "revert", "clear", "all_goals", "any_goals", "try", "congr", "gcongr", "choose"])

-> sat_keywords
  SAT_KEYWORDS_LIST

-> sat_symbols
  SAT_SYMBOLS_LIST

-> utf8_len(b0)
  if b0 < 128
    return 1
  if b0 < 224
    return 2
  if b0 < 240
    return 3
  4

-> decode_cp(src, i, limit, bytes = nil)
  if bytes == nil
    bytes = ccall("w_string_bytes_view", src)
  b0 = bytes[i]
  if b0 < 128
    return b0
  if b0 < 224
    if i + 1 < limit
      return ((b0 & 31) << 6) | (bytes[i + 1] & 63)
    return b0
  if b0 < 240
    if i + 2 < limit
      return ((b0 & 15) << 12) | ((bytes[i + 1] & 63) << 6) | (bytes[i + 2] & 63)
    return b0
  if i + 3 < limit
    return ((b0 & 7) << 18) | ((bytes[i + 1] & 63) << 12) | ((bytes[i + 2] & 63) << 6) | (bytes[i + 3] & 63)
  b0

-> ident_start_cp?(o)
  if o < 128
    return (o >= 97 && o <= 122) || (o >= 65 && o <= 90) || o == 95
  if o >= 913 && o <= 1023
    return o != 955 && o != 931 && o != 928
  if o == 8469 || o == 8484 || o == 8474 || o == 8477 || o == 8450
    return true
  if o >= 8320 && o <= 8329
    return true
  if o >= 119808 && o <= 120831
    return true
  false

-> ident_char_cp?(o)
  if o < 128
    return (o >= 97 && o <= 122) || (o >= 65 && o <= 90) || (o >= 48 && o <= 57) || o == 95 || o == 39 || o == 33 || o == 63
  if ident_start_cp?(o)
    return true
  o >= 8304 && o <= 8329 && o != 8314 && o != 8315 && sat_sup_digit(o) < 0

# The Unicode superscript digits are split across two blocks. Keep ⁻¹ as
# the inverse symbol and leave subscripted identifiers like x₁ intact.
-> sat_sup_digit(cp)
  if cp >= 8308 && cp <= 8313
    return cp - 8304
  if cp == 8304
    return 0
  if cp == 185
    return 1
  if cp == 178 || cp == 179
    return cp - 176
  -1

-> digit_byte?(b)
  b >= 48 && b <= 57

# Lexes bytes [line_start, limit) of src for physical line `lineno`.
-> lex_line_bytes(src, line_start, limit, lineno, bytes = nil)
  if bytes == nil
    bytes = ccall("w_string_bytes_view", src)
  toks = []
  i = line_start
  col = 0
  while i < limit
    b = bytes[i]
    if b == 32 || b == 9
      i += 1
      col += 1
    else
      break
  indent = col
  prev_end = -1
  while i < limit
    b = bytes[i]
    if b == 32 || b == 9 || b == 13
      i += 1
      col += 1
    elsif b == 45 && i + 1 < limit && bytes[i + 1] == 45
      i = limit
    elsif digit_byte?(b)
      tok_start = i
      j = i + 1
      has_us = false
      while j < limit
        bj = bytes[j]
        if digit_byte?(bj)
          j += 1
        elsif bj == 95
          has_us = true
          j += 1
        else
          break
      kind = :num
      num_txt = nil
      after_dot = toks.size > 0 && toks[toks.size - 1].kind == :sym && toks[toks.size - 1].text == "."
      tight_left_op = prev_end >= 0 && tok_start == prev_end && toks.size > 0 && toks[toks.size - 1].kind == :sym && (toks[toks.size - 1].text == "^" || toks[toks.size - 1].text == "/" || toks[toks.size - 1].text == "*" || toks[toks.size - 1].text == ".")
      if !after_dot && j + 1 < limit && bytes[j] == 46 && digit_byte?(bytes[j + 1])
        j += 2
        while j < limit && digit_byte?(bytes[j])
          j += 1
        kind = :dec
      elsif !after_dot && !tight_left_op && j < limit
        slash_len = 0
        if bytes[j] == 47
          slash_len = 1
        elsif j + 2 < limit && bytes[j] == 226 && ((bytes[j + 1] == 136 && bytes[j + 2] == 149) || (bytes[j + 1] == 129 && bytes[j + 2] == 132))
          slash_len = 3
        if slash_len > 0 && j + slash_len < limit && digit_byte?(bytes[j + slash_len])
          k = j + slash_len
          den_nz = false
          while k < limit
            bk = bytes[k]
            if digit_byte?(bk)
              if bk != 48
                den_nz = true
              k += 1
            elsif bk == 95
              has_us = true
              k += 1
            else
              break
          bad_after = false
          if k < limit
            ba = bytes[k]
            if ba == 94 || ba == 47 || ba == 46 || (ba >= 128 && sat_sup_digit(decode_cp(src, k, limit, bytes)) >= 0)
              bad_after = true
            elsif k + 2 < limit && ba == 226 && bytes[k + 1] == 129 && bytes[k + 2] == 187
              bad_after = true
          if den_nz && !bad_after
            num_part = src.slice(i, j - i)
            den_part = src.slice(j + slash_len, k - (j + slash_len))
            if has_us
              num_part = num_part.gsub("_", "")
              den_part = den_part.gsub("_", "")
            num_txt = num_part + "/" + den_part
            kind = :rat
            j = k
      if num_txt == nil
        num_txt = src.slice(i, j - i)
        if has_us
          num_txt = num_txt.gsub("_", "")
      sp_b = prev_end < 0 || tok_start > prev_end
      if prev_end >= 0 && tok_start == prev_end && toks.size > 0
        toks[toks.size - 1].sp_after = false
      toks.push(Tok.new(kind, num_txt, lineno, col, sp_b, true))
      prev_end = j
      col += j - i
      i = j
    elsif b >= 128 && sat_sup_digit(decode_cp(src, i, limit, bytes)) >= 0
      digits = ""
      start_col = col
      if prev_end != i || toks.size == 0
        raise "lexer: unattached superscript at line " + lineno.to_s
      toks[toks.size - 1].sp_after = false
      while i < limit && bytes[i] >= 128
        digit = sat_sup_digit(decode_cp(src, i, limit, bytes))
        if digit < 0
          break
        digits = digits + digit.to_s
        i += utf8_len(bytes[i])
        col += 1
      toks.push(Tok.new(:sup, digits, lineno, start_col, false, true))
      prev_end = i
    elsif b == 34
      tok_start = i
      j = i + 1
      scol = col + 1
      while j < limit && bytes[j] != 34
        step = utf8_len(bytes[j])
        j += step
        scol += 1
      sp_b = prev_end < 0 || tok_start > prev_end
      if prev_end >= 0 && tok_start == prev_end && toks.size > 0
        toks[toks.size - 1].sp_after = false
      toks.push(Tok.new(:str, src.slice(i + 1, j - i - 1), lineno, col, sp_b, true))
      if j < limit
        i = j + 1
        col = scol + 1
      else
        i = j
        col = scol
      prev_end = i
    elsif (b < 128 && ((b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 95)) || (b >= 128 && ident_start_cp?(decode_cp(src, i, limit, bytes)))
      tok_start = i
      j = i
      jcol = col
      while j < limit
        bj = bytes[j]
        if bj < 128
          if (bj >= 97 && bj <= 122) || (bj >= 65 && bj <= 90) || (bj >= 48 && bj <= 57) || bj == 95 || bj == 39 || bj == 33 || bj == 63
            j += 1
            jcol += 1
          elsif bj == 46 && j > i && j + 1 < limit
            bn = bytes[j + 1]
            ok_next = false
            if bn < 128
              ok_next = (bn >= 97 && bn <= 122) || (bn >= 65 && bn <= 90) || (bn >= 48 && bn <= 57) || bn == 95
            else
              ok_next = ident_start_cp?(decode_cp(src, j + 1, limit, bytes))
            if ok_next
              j += 1
              jcol += 1
            else
              break
          else
            break
        else
          cp = decode_cp(src, j, limit, bytes)
          if ident_char_cp?(cp)
            j += utf8_len(bj)
            jcol += 1
          else
            break
      w = src.slice(i, j - i)
      sp_b = prev_end < 0 || tok_start > prev_end
      if prev_end >= 0 && tok_start == prev_end && toks.size > 0
        toks[toks.size - 1].sp_after = false
      if SAT_KW_SET.has_key?(w)
        toks.push(Tok.new(:kw, w, lineno, col, sp_b, true))
      else
        if !sp_b && toks.size > 0
          prev = toks[toks.size - 1].kind
          if prev == :num || prev == :dec || prev == :rat || prev == :sup
            # Only adjacent coefficients. Whitespace continues to denote application.
            toks.push(Tok.new(:sym, "*", lineno, col, false, false))
        toks.push(Tok.new(:id, w, lineno, col, sp_b, true))
      prev_end = j
      i = j
      col = jcol
    else
      tok_start = i
      cands = SAT_SYM_BY_B0[b]
      nc = cands.size
      ci = 0
      matched = nil
      while ci < nc
        ent = cands[ci]
        blen = ent[1]
        if i + blen <= limit
          sym_bytes = ent[0]
          ok = true
          k = 1
          while k < blen
            if bytes[i + k] != sym_bytes[k]
              ok = false
              break
            k += 1
          if ok
            matched = ent
            break
        ci += 1
      if matched == nil
        bad_len = utf8_len(b)
        if i + bad_len > limit
          bad_len = limit - i
        raise "lexer: unexpected character '" + src.slice(i, bad_len) + "' at line " + lineno.to_s
      sp_b = prev_end < 0 || tok_start > prev_end
      if prev_end >= 0 && tok_start == prev_end && toks.size > 0
        toks[toks.size - 1].sp_after = false
      if matched[4]
        toks.push(Tok.new(:kw, "fun", lineno, col, sp_b, true))
      else
        toks.push(Tok.new(:sym, matched[3], lineno, col, sp_b, true))
      i += matched[1]
      prev_end = i
      col += matched[2]
  [indent, toks]

-> continues_after?(t)
  if t.kind == :kw
    return t.text == "if" || t.text == "then" || t.text == "else" || t.text == "in"
  t.kind == :sym && SAT_CONT_AFTER.has_key?(t.text)

-> continues_before?(t)
  if t.kind == :kw
    return t.text == "then" || t.text == "else"
  t.kind == :sym && SAT_CONT_BEFORE.has_key?(t.text)

-> line_continues_after?(toks)
  n = toks.size
  # A wildcard tactic location is complete; its star is not multiplication.
  if n >= 2 && toks[n - 2].text == "at" && toks[n - 1].text == "*"
    return false
  continues_after?(toks[n - 1])

-> header_start?(indent, toks)
  i = 0
  while i + 4 < toks.size && toks[i].text == "@" && toks[i+1].text == "\[" && toks[i+3].text == "\]"
    i += 4
  if i < toks.size && toks[i].kind == :kw && toks[i].text == "private"
    i += 1
  if i >= toks.size
    return false
  t = toks[i]
  if t.kind == :sym
    return t.text == "+" || t.text == "→"
  t.kind == :kw && SAT_HDR_KW.has_key?(t.text)

-> tac_line_start?(t)
  t != nil && SAT_TAC_START.has_key?(t.text)

SAT_ARG_CONT_KW = build_str_set(["fun", "λ", "at", "using", "with", "from"])
SAT_NO_ARG_CONT_HEAD = build_str_set(["structure", "prop_structure", "class", "inductive", "namespace", "open", "end",
   "import", "section", "variable", "notation", "calc", "shape", "tactic"])

# A line indented at least four more than the line above it, and starting
# with an argument, continues that line:
#     exact foo a b
#         (bar c) hd
# Two more is a nested block, whose lines may be bare proofs (`hp`, `⟨a, b⟩`),
# so the depth of the indent is what tells an argument from a sub-proof.
# An argument starts with a bracket, `_`, a literal, `fun`, a modifier keyword
# (`at`, `using`, `with`, `from`) or a name that is not a tactic. A
# parenthesized group whose first word is a tactic is a tactic line.
-> arg_cont_start?(toks)
  t = toks[0]
  if t.kind == :sym
    if t.text == "(" || t.text == "⟨"
      return toks.size < 2 || !tac_line_start?(toks[1])
    return t.text == "_" || t.text == "?_"
  if t.kind == :num || t.kind == :dec || t.kind == :rat || t.kind == :str
    return true
  if t.kind == :kw
    return SAT_ARG_CONT_KW.has_key?(t.text)
  if t.kind == :id
    return !tac_line_start?(t) && !(t.text == "proof" && toks.size == 1)
  false

# Lines whose indented block is a list of clauses rather than tactics (record
# fields, calc steps) keep their block.
-> arg_cont_host?(toks)
  i = 0
  while i + 4 < toks.size && toks[i].text == "@" && toks[i+1].text == "\[" && toks[i+3].text == "\]"
    i += 4
  if i < toks.size && toks[i].kind == :kw && toks[i].text == "private"
    i += 1
  if i >= toks.size || SAT_NO_ARG_CONT_HEAD.has_key?(toks[i].text) || toks[i].text == "#"
    return false
  j = 0
  while j < toks.size
    if toks[j].kind == :kw && toks[j].text == "calc"
      return false
    j += 1
  true

# Updates [depth, hdr_closed, if_depth] across a slice of newly added tokens.
-> scan_layout_state(toks, depth, hdr_closed, if_depth)
  n = toks.size
  i = 0
  while i < n
    t = toks[i]
    if t.kind == :sym
      tx = t.text
      if tx == "(" || tx == "\[" || tx == "{" || tx == "⟨"
        depth += 1
      elsif tx == ")" || tx == "\]" || tx == "}" || tx == "⟩"
        depth -= 1
      elsif depth == 0 && !hdr_closed && (tx == ":" || tx == ":=" || tx == "|")
        hdr_closed = true
    elsif t.kind == :kw
      if t.text == "if"
        if_depth += 1
      elsif t.text == "else" && if_depth > 0
        if_depth -= 1
    i += 1
  [depth, hdr_closed, if_depth]

# Source text -> array of LLine (logical lines, comments and blanks removed).
-> lex_source(src)
  # Scan one read-only UTF-8 view. Keep src for slicing original token text.
  bytes = ccall("w_string_bytes_view", src) ## u8[]
  out = []
  cur = nil
  depth = 0
  hdr_cand = false
  hdr_closed = true
  if_depth = 0
  stmt_indent = -1
  rhs_indent = -1
  is_bind_tac = false
  has_assign = false
  has_by = false
  lineno = 0
  total = src.size
  pos = 0
  while pos <= total
    line_end = pos
    while line_end < total && bytes[line_end] != 10
      line_end += 1
    lineno += 1
    r = nil
    begin
      r = lex_line_bytes(src, pos, line_end, lineno, bytes)
    rescue err
      ind = 0
      while pos + ind < line_end && bytes[pos + ind] == 32
        ind += 1
      r = [ind, [Tok.new(:lexerr, err.to_s, lineno, ind)]]
    toks = r[1]
    nt = toks.size
    if nt > 0
      t0 = toks[0]
      is_pipe = t0.kind == :sym && t0.text == "|" && depth == 0
      # After an operator, a leading bar starts an absolute-value operand.
      # Otherwise keep pattern clauses and inductive constructors separate.
      # After a structure's := only a field group continues the declaration.
      # A fieldless record can be followed immediately by its first theorem.
      kw0 = cur != nil ? cur.toks[0].text : ""
      no_cont_hdr = kw0 == "namespace" || kw0 == "open" || kw0 == "end" || kw0 == "import" || kw0 == "mutual" || (cur != nil && cur.toks.size > 1 && kw0 == "private" && cur.toks[1].text == "mutual")
      rec_hdr = cur != nil && ((kw0 == "structure" || kw0 == "prop_structure") || (cur.toks.size > 1 && kw0 == "private" && (cur.toks[1].text == "structure" || cur.toks[1].text == "prop_structure")))
      empty_record = rec_hdr && cur.toks.last.text == ":=" && t0.text != "("
      if_branch_cont = cur != nil && if_depth > 0 && t0.kind == :kw && (t0.text == "then" || t0.text == "else") && r[0] >= cur.indent
      hdr_stmt_cont = cur != nil && hdr_cand && hdr_closed && stmt_indent > 0 && r[0] > stmt_indent && !is_pipe && !tac_line_start?(t0)
      rhs_expr_cont = cur != nil && is_bind_tac && has_assign && !has_by && rhs_indent > 0 && r[0] > rhs_indent && !is_pipe && t0.text != "·" && !tac_line_start?(t0)
      arg_cont = cur != nil && depth == 0 && r[0] >= cur.indent + 4 && !is_pipe && arg_cont_start?(toks) && arg_cont_host?(cur.toks)
      if cur != nil && !no_cont_hdr && !empty_record && (depth > 0 || line_continues_after?(cur.toks) || if_branch_cont || hdr_stmt_cont || rhs_expr_cont || arg_cont || (!is_pipe && r[0] > cur.indent && (continues_before?(t0) || (hdr_cand && !hdr_closed))))
        prev_last = cur.toks.last
        if hdr_cand && hdr_closed && stmt_indent < 0 && prev_last.kind == :sym && prev_last.text == ":" && r[0] > cur.indent
          stmt_indent = r[0]
        if is_bind_tac && rhs_indent < 0 && prev_last.kind == :sym && prev_last.text == ":=" && r[0] > cur.indent
          rhs_indent = r[0]
        j = 0
        while j < nt
          tk = toks[j]
          if tk.kind == :sym && tk.text == ":=" && depth == 0
            has_assign = true
          elsif tk.kind == :kw && tk.text == "by" && depth == 0
            has_by = true
          cur.toks.push(tk)
          j += 1
        st = scan_layout_state(toks, depth, hdr_closed, if_depth)
        depth = st[0]
        hdr_closed = st[1]
        if_depth = st[2]
      else
        if cur != nil
          out.push(cur)
        cur = LLine.new(r[0], toks, lineno)
        hdr_cand = header_start?(r[0], toks)
        hdr_closed = !hdr_cand
        stmt_indent = -1
        rhs_indent = -1
        is_bind_tac = t0.text == "have" || t0.text == "obtain" || t0.text == "rcases" || t0.text == "set" || t0.text == "let" || t0.text == "set!"
        has_assign = false
        has_by = false
        j = 0
        d0 = 0
        while j < nt
          tk = toks[j]
          if tk.kind == :sym && (tk.text == "(" || tk.text == "\[" || tk.text == "{" || tk.text == "⟨")
            d0 += 1
          elsif tk.kind == :sym && (tk.text == ")" || tk.text == "\]" || tk.text == "}" || tk.text == "⟩")
            d0 -= 1
          elsif d0 == 0 && tk.kind == :sym && tk.text == ":="
            has_assign = true
          elsif d0 == 0 && tk.kind == :kw && tk.text == "by"
            has_by = true
          j += 1
        st = scan_layout_state(toks, 0, hdr_closed, 0)
        depth = st[0]
        hdr_closed = st[1]
        if_depth = st[2]
    if line_end == total
      break
    pos = line_end + 1
  if cur != nil
    out.push(cur)
  out
