# cinder/ll_vec128 — `.ll` vectors that stay whole.
#
# The parser splits a vector into one scalar per lane (`LLFunc#vec_lanes`). For a target that can keep 128-bit
# values in registers it first tries this translation instead, which gives every `<2 x double>`, `<2 x i64>`
# and `<2 x i1>` one value of type LLTY_V2I64. A `<2 x i1>` is held as what a NEON comparison produces: a
# lane of ones for true, a lane of zeros for false.
#
# Loads, stores, copies and PHIs of such values are the ordinary instructions with `ty2` = LLTY_V2I64.
# Every other vector operation is one `:vec` instruction. Its operation is `pred`, its operands are k0..k2,
# and `ty2` is a small number: the lane, or the shift distance.
#
#   const               k0/k1 the two halves              (always in the entry block)
#   lowf lowi           scalar k0 in lane 0, lane 1 undefined
#   splatf splati       scalar k0 in both lanes
#   insf insi           vector k0 with scalar k1 in lane `ty2`
#   lanef lanei lanem   lane `ty2` of vector k0 as a double, an i64 or (from a mask) an i1
#   dup zip1 zip2 ext8  one lane twice, both low lanes, both high lanes, high lane of k0 and low lane of k1
#   low0                vector k0 with lane 0 taken from vector k1
#   sel                 lanes of k1 where mask k0 is set, else of k2
#   fma                 k0 * k1 + k2, rounded once
#   umin4               the smallest of the four unsigned words of k0, as an i32
#   the rest            lane-wise arithmetic and comparisons, see `ll_vec128_unary` and below
#
# A function that uses any other vector form is parsed again, lane by lane. So nothing here may guess: a form
# that is not translated exactly makes `ll_parse_vec128` return -1.

LL_V128_I64    = 1
LL_V128_F64    = 2
LL_V128_MASK   = 3
LL_V128_WORDS  = 4   # `<4 x i32>` view of another value, only for `umin4`

# What the parser knows about the vectors of one function while it reads the text.
+ LLVec128
  rw :kind, :same, :bits, :low, :forward, :consts, :const_insts

  -> new
    @kind = {}          # value id => LL_V128_*
    @same = {}          # value id => the id of an equal value (casts between vector types, trivial shuffles)
    @bits = {}          # value id => [low, high] for a constant
    @low = {}           # value id => [kind, value, is_double], the scalar in lane 0 of a `lowf`/`lowi`
    @forward = {}       # value id => true, used before its definition was read
    @consts = {}        # "low,high" => value id
    @const_insts = []

-> ll_vec128_kind(ty_s)
  return LL_V128_F64 if ty_s == "<2 x double>"
  return LL_V128_I64 if ty_s == "<2 x i64>"
  return LL_V128_MASK if ty_s == "<2 x i1>"
  0

# Does `s` name a vector type (`<` and a digit, or a scalable vector) outside quotes?
-> ll_names_vector?(s)
  at = ll_index_outside_quotes(s, 60, 0)
  while at >= 0 && at + 1 < cinder_blen(s)
    b = s.byte_at(at + 1)
    return true if (b >= 48 && b <= 57) || b == 118
    at = ll_index_outside_quotes(s, 60, at + 1)
  false

# `<N x T> VALUE` as [type, value].
-> ll_vec128_typed(s)
  t = s.strip()
  gt = t.starts_with?("<") ? t.index(">") : nil
  return nil if gt == nil
  v = t.slice(gt + 1, cinder_blen(t) - gt - 1).strip()
  v = v.slice(8, cinder_blen(v) - 8).strip() if v.starts_with?("noundef ")
  [t.slice(0, gt + 1), v]

-> ll_vec128_const(fn_ir, lo, hi)
  st = fn_ir.vec128
  key = lo.to_s() + "," + hi.to_s()
  id = st.consts[key]
  return id if id != nil
  id = fn_ir.alloc_anon_val(LLTY_V2I64)
  ins = LLInst.new(:vec, id, LLTY_V2I64)
  ins.pred = :const
  ins.k0 = LLOP_IMM; ins.v0 = lo
  ins.k1 = LLOP_IMM; ins.v1 = hi
  st.const_insts.push(ins)
  st.consts[key] = id
  st.bits[id] = [lo, hi]
  st.kind[id] = LL_V128_I64
  id

# The value id of vector operand `val_s` of type `kind`, or -1.
-> ll_vec128_operand(fn_ir, mod_info, kind, val_s)
  st = fn_ir.vec128
  s = val_s.strip()
  if s.starts_with?("%")
    id = fn_ir.get_val(ll_clean_sym(s), LLTY_V2I64)
    known = st.kind[id]
    if known == nil
      st.forward[id] = true
    elsif known == LL_V128_WORDS || (known == LL_V128_MASK) != (kind == LL_V128_MASK)
      return -1
    return st.same[id] != nil ? st.same[id] : id
  return ll_vec128_const(fn_ir, 0, 0) if s == "zeroinitializer" || s == "undef" || s == "poison"
  if s.starts_with?("splat (") && s.ends_with?(")")
    item = s.slice(7, cinder_blen(s) - 8)
    items = [item, item]
  elsif s.starts_with?("<") && s.ends_with?(">")
    items = ll_split_top_commas(s.slice(1, cinder_blen(s) - 2))
  else
    return -1
  return -1 if items.size() != 2
  a = ll_parse_typed_operand(fn_ir, mod_info, items[0])
  b = ll_parse_typed_operand(fn_ir, mod_info, items[1])
  return -1 if a[1] != LLOP_IMM || b[1] != LLOP_IMM
  if kind == LL_V128_MASK
    return ll_vec128_const(fn_ir, 0 - (a[2] & 1), 0 - (b[2] & 1))
  ll_vec128_const(fn_ir, a[2], b[2])

-> ll_vec128_emit(blk, pred, dst, ty, a, b, c, small)
  ins = LLInst.new(:vec, dst, ty)
  ins.pred = pred
  ins.ty2 = small
  if a >= 0
    ins.k0 = LLOP_VAL; ins.v0 = a
  if b >= 0
    ins.k1 = LLOP_VAL; ins.v1 = b
  if c >= 0
    ins.k2 = LLOP_VAL; ins.v2 = c
  blk.insts.push(ins)
  ins

# `dst` is another name for `src`. Uses read so far refer to `dst` itself, so give those a real copy.
-> ll_vec128_same(fn_ir, blk, dst, kind, src)
  st = fn_ir.vec128
  st.kind[dst] = kind
  fn_ir.val_tys[dst] = LLTY_V2I64
  if st.forward[dst] == true
    ins = LLInst.new(:copy, dst, LLTY_V2I64)
    ins.ty2 = LLTY_V2I64
    ins.k0 = LLOP_VAL; ins.v0 = src
    blk.insts.push(ins)
  st.same[dst] = src
  1

# The `:vec` operation of a comparison, or nil. `ord`, `uno`, `true` and `false` are left to the lanes.
-> ll_vec128_compare(op_str, pred)
  if op_str == "fcmp"
    return ("f" + pred).to_sym() if pred in ("oeq" "ogt" "oge" "olt" "ole" "one" "ueq" "ugt" "uge" "ult" "ule" "une")
    return nil
  return ("i" + pred).to_sym() if pred in ("eq" "ne" "sgt" "sge" "slt" "sle" "ugt" "uge" "ult" "ule")
  nil

# The `:vec` operation of `@llvm.<name>.v2f64` with one operand, or nil.
-> ll_vec128_unary(name)
  return :fsqrt if name == "sqrt"
  return :fabs if name == "fabs"
  return :ffloor if name == "floor"
  return :fceil if name == "ceil"
  return :ftrunc if name == "trunc"
  return :fround if name == "round"
  return :froundeven if name == "roundeven"
  nil

-> ll_vec128_minmax(name)
  return :fminnm if name == "minnum" || name == "minimumnum"
  return :fmaxnm if name == "maxnum" || name == "maximumnum"
  return :fmin if name == "minimum"
  return :fmax if name == "maximum"
  nil

# `shufflevector` of `a` and `b` (value ids) with lanes `x` and `y` of the pair.
-> ll_vec128_shuffle(fn_ir, blk, dst, kind, a, b, x, y)
  st = fn_ir.vec128
  p = x < 2 ? a : b
  q = y < 2 ? a : b
  i = x & 1
  j = y & 1
  if st.bits[p] != nil && st.bits[q] != nil
    return ll_vec128_same(fn_ir, blk, dst, kind, ll_vec128_const(fn_ir, st.bits[p][i], st.bits[q][j]))
  return ll_vec128_same(fn_ir, blk, dst, kind, p) if p == q && i == 0 && j == 1
  st.kind[dst] = kind
  if p == q && i == j
    src = i == 0 ? st.low[p] : nil
    if src != nil
      ins = ll_vec128_emit(blk, src[2] ? :splatf : :splati, dst, LLTY_V2I64, -1, -1, -1, 0)
      ins.k0 = src[0]; ins.v0 = src[1]
    else
      ll_vec128_emit(blk, :dup, dst, LLTY_V2I64, p, -1, -1, i)
  elsif i == 0 && j == 0
    ll_vec128_emit(blk, :zip1, dst, LLTY_V2I64, p, q, -1, 0)
  elsif i == 1 && j == 1
    ll_vec128_emit(blk, :zip2, dst, LLTY_V2I64, p, q, -1, 0)
  elsif i == 1
    ll_vec128_emit(blk, :ext8, dst, LLTY_V2I64, p, q, -1, 0)
  else
    ll_vec128_emit(blk, :low0, dst, LLTY_V2I64, q, p, -1, 0)
  1

# Translate one instruction. 0: it has no vector in it and the scalar parser takes it. 1: done. -1: this
# function needs a form that has no whole-vector translation.
-> ll_parse_vec128(fn_ir, mod_info, blk, dst, op_str, rest)
  return 0 if !ll_names_vector?(rest)
  st = fn_ir.vec128

  if op_str == "getelementptr"
    # Stepping over vectors in memory is address arithmetic. Vectors of addresses are not.
    parts = ll_split_top_commas(rest)
    i = 1
    while i < parts.size()
      return -1 if ll_names_vector?(parts[i])
      i += 1
    return parts[0].index("<2 x i1>") == nil ? 0 : -1

  if op_str == "load"
    parts = ll_split_top_commas(rest)
    kind = ll_vec128_kind(parts[0].strip())
    return -1 if kind == 0 || kind == LL_V128_MASK || dst < 0
    pop = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
    ins = LLInst.new(:load, dst, LLTY_V2I64)
    ins.ty2 = LLTY_V2I64
    ins.k0 = pop[1]; ins.v0 = pop[2]
    blk.insts.push(ins)
    st.kind[dst] = kind
    fn_ir.val_tys[dst] = LLTY_V2I64
    return 1

  if op_str == "store"
    parts = ll_split_top_commas(rest)
    va = ll_vec128_typed(parts[0])
    kind = va == nil ? 0 : ll_vec128_kind(va[0])
    return -1 if kind == 0 || kind == LL_V128_MASK
    v = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
    return -1 if v < 0
    pop = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
    ins = LLInst.new(:store, -1, LLTY_V2I64)
    ins.ty2 = LLTY_V2I64
    ins.k0 = LLOP_VAL; ins.v0 = v
    ins.k1 = pop[1]; ins.v1 = pop[2]
    blk.insts.push(ins)
    return 1

  return -1 if dst < 0

  if op_str == "phi"
    lb = rest.index("\[")
    return -1 if lb == nil
    kind = ll_vec128_kind(ll_strip_fast_math(rest.slice(0, lb).strip()).strip())
    return -1 if kind == 0
    ins = LLInst.new(:phi, dst, LLTY_V2I64)
    ins.ty2 = LLTY_V2I64
    ins.extra = []
    st.kind[dst] = kind
    fn_ir.val_tys[dst] = LLTY_V2I64
    at = lb
    while at >= 0
      rb = ll_index_outside_quotes(rest, 93, at + 1)
      return -1 if rb < 0
      inside = rest.slice(at + 1, rb - at - 1)
      cm = ll_index_outside_quotes(inside, 44, 0)
      nx = ll_index_outside_quotes(inside, 44, cm + 1)
      while nx >= 0
        cm = nx
        nx = ll_index_outside_quotes(inside, 44, cm + 1)
      v = ll_vec128_operand(fn_ir, mod_info, kind, inside.slice(0, cm))
      return -1 if v < 0
      from = fn_ir.get_block(ll_clean_sym(inside.slice(cm + 1, cinder_blen(inside) - cm - 1).strip()))
      ins.extra.push([from, LLOP_VAL, v])
      at = ll_index_outside_quotes(rest, 91, rb + 1)
    blk.phis.push(ins)
    return 1

  if op_str == "insertelement"
    parts = ll_split_top_commas(rest)
    va = ll_vec128_typed(parts[0])
    kind = va == nil ? 0 : ll_vec128_kind(va[0])
    return -1 if kind == 0 || kind == LL_V128_MASK || parts.size() != 3
    el = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
    ix = ll_parse_typed_operand(fn_ir, mod_info, parts[2])
    return -1 if ix[1] != LLOP_IMM || ix[2] < 0 || ix[2] > 1 || el[1] == LLOP_SYM
    lane = ix[2]
    fp = kind == LL_V128_F64
    if va[1] == "poison" || va[1] == "undef"
      # The other lane is undefined, so it may as well hold the same value.
      if el[1] == LLOP_IMM
        return ll_vec128_same(fn_ir, blk, dst, kind, ll_vec128_const(fn_ir, el[2], el[2]))
      op = lane == 0 ? (fp ? :lowf : :lowi) : (fp ? :splatf : :splati)
      ins = ll_vec128_emit(blk, op, dst, LLTY_V2I64, -1, -1, -1, 0)
      ins.k0 = el[1]; ins.v0 = el[2]
      st.low[dst] = [el[1], el[2], fp] if lane == 0
    else
      base = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
      return -1 if base < 0
      old = st.bits[base]
      if el[1] == LLOP_IMM && old != nil
        id = lane == 0 ? ll_vec128_const(fn_ir, el[2], old[1]) : ll_vec128_const(fn_ir, old[0], el[2])
        return ll_vec128_same(fn_ir, blk, dst, kind, id)
      ins = ll_vec128_emit(blk, fp ? :insf : :insi, dst, LLTY_V2I64, base, -1, -1, lane)
      ins.k1 = el[1]; ins.v1 = el[2]
    st.kind[dst] = kind
    fn_ir.val_tys[dst] = LLTY_V2I64
    return 1

  if op_str == "extractelement"
    parts = ll_split_top_commas(rest)
    va = ll_vec128_typed(parts[0])
    kind = va == nil ? 0 : ll_vec128_kind(va[0])
    return -1 if kind == 0
    v = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
    return -1 if v < 0
    ix = ll_parse_typed_operand(fn_ir, mod_info, parts[1])
    return -1 if ix[1] != LLOP_IMM || ix[2] < 0 || ix[2] > 1
    ty = kind == LL_V128_F64 ? LLTY_F64 : (kind == LL_V128_I64 ? LLTY_I64 : LLTY_I1)
    fn_ir.val_tys[dst] = ty
    op = kind == LL_V128_F64 ? :lanef : (kind == LL_V128_I64 ? :lanei : :lanem)
    ll_vec128_emit(blk, op, dst, ty, v, -1, -1, ix[2])
    return 1

  if op_str == "shufflevector"
    parts = ll_split_top_commas(rest)
    return -1 if parts.size() != 3
    va = ll_vec128_typed(parts[0])
    vb = ll_vec128_typed(parts[1])
    vm = ll_vec128_typed(parts[2])
    return -1 if va == nil || vb == nil || vm == nil || vm[0] != "<2 x i32>"
    kind = ll_vec128_kind(va[0])
    return -1 if kind == 0
    mask = [0, 0]
    if vm[1] != "zeroinitializer"
      return -1 if !vm[1].starts_with?("<")
      items = ll_split_top_commas(vm[1].slice(1, cinder_blen(vm[1]) - 2))
      return -1 if items.size() != 2
      k = 0
      while k < 2
        m = ll_parse_typed_operand(fn_ir, mod_info, items[k])
        return -1 if m[1] != LLOP_IMM || m[2] < 0 || m[2] > 3
        mask[k] = m[2]
        k += 1
    a = mask[0] < 2 || mask[1] < 2 ? ll_vec128_operand(fn_ir, mod_info, kind, va[1]) : 0
    b = mask[0] >= 2 || mask[1] >= 2 ? ll_vec128_operand(fn_ir, mod_info, kind, vb[1]) : 0
    return -1 if a < 0 || b < 0
    fn_ir.val_tys[dst] = LLTY_V2I64
    return ll_vec128_shuffle(fn_ir, blk, dst, kind, a, b, mask[0], mask[1])

  if op_str == "select"
    parts = ll_split_top_commas(ll_strip_fast_math(rest))
    vc = ll_vec128_typed(parts[0])
    va = ll_vec128_typed(parts[1])
    vb = ll_vec128_typed(parts[2])
    return -1 if vc == nil || va == nil || vb == nil || vc[0] != "<2 x i1>"
    kind = ll_vec128_kind(va[0])
    return -1 if kind == 0
    c = ll_vec128_operand(fn_ir, mod_info, LL_V128_MASK, vc[1])
    a = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
    b = ll_vec128_operand(fn_ir, mod_info, kind, vb[1])
    return -1 if a < 0 || b < 0 || c < 0
    ll_vec128_emit(blk, :sel, dst, LLTY_V2I64, c, a, b, 0)
    st.kind[dst] = kind
    fn_ir.val_tys[dst] = LLTY_V2I64
    return 1

  if op_str == "icmp" || op_str == "fcmp"
    t = rest.starts_with?("samesign ") ? rest.slice(9, rest.size() - 9).strip() : rest
    t = ll_strip_fast_math(t)
    sp = t.index(" ")
    op = ll_vec128_compare(op_str, t.slice(0, sp))
    parts = ll_split_top_commas(t.slice(sp + 1, cinder_blen(t) - sp - 1))
    va = ll_vec128_typed(parts[0])
    return -1 if op == nil || va == nil || va[0] != (op_str == "icmp" ? "<2 x i64>" : "<2 x double>")
    kind = ll_vec128_kind(va[0])
    a = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
    b = ll_vec128_operand(fn_ir, mod_info, kind, parts[1])
    return -1 if a < 0 || b < 0
    ll_vec128_emit(blk, op, dst, LLTY_V2I64, a, b, -1, 0)
    st.kind[dst] = LL_V128_MASK
    fn_ir.val_tys[dst] = LLTY_V2I64
    return 1

  if op_str in ("sext" "zext" "bitcast" "sitofp" "uitofp" "fptosi" "fptoui")
    to = rest.index(" to ")
    va = to == nil ? nil : ll_vec128_typed(rest.slice(0, to))
    return -1 if va == nil
    want = rest.slice(to + 4, cinder_blen(rest) - to - 4).strip()
    from = ll_vec128_kind(va[0])
    into = ll_vec128_kind(want)
    words = op_str == "bitcast" && want == "<4 x i32>"
    return -1 if from == 0 || (into == 0 && !words)
    v = ll_vec128_operand(fn_ir, mod_info, from, va[1])
    return -1 if v < 0
    if op_str == "bitcast"
      return -1 if from == LL_V128_MASK || into == LL_V128_MASK
      return ll_vec128_same(fn_ir, blk, dst, into, v) if !words
      # Not a value of its own: only `umin4` reads it, through `same`.
      return -1 if st.forward[dst] == true
      st.low[dst] = [LLOP_VAL, v, false]
      st.kind[dst] = LL_V128_WORDS
      return 1
    if op_str == "sext" || op_str == "zext"
      return -1 if from != LL_V128_MASK || into != LL_V128_I64
      return ll_vec128_same(fn_ir, blk, dst, into, v) if op_str == "sext"
      ll_vec128_emit(blk, :lshr, dst, LLTY_V2I64, v, -1, -1, 63)
    else
      to_fp = op_str == "sitofp" || op_str == "uitofp"
      return -1 if from != (to_fp ? LL_V128_I64 : LL_V128_F64) || into != (to_fp ? LL_V128_F64 : LL_V128_I64)
      ll_vec128_emit(blk, op_str.to_sym(), dst, LLTY_V2I64, v, -1, -1, 0)
    st.kind[dst] = into
    fn_ir.val_tys[dst] = LLTY_V2I64
    return 1

  if op_str == "freeze" || op_str == "fneg"
    va = ll_vec128_typed(ll_strip_fast_math(rest))
    kind = va == nil ? 0 : ll_vec128_kind(va[0])
    return -1 if kind == 0 || (op_str == "fneg" && kind != LL_V128_F64)
    v = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
    return -1 if v < 0
    return ll_vec128_same(fn_ir, blk, dst, kind, v) if op_str == "freeze"
    ll_vec128_emit(blk, :fneg, dst, LLTY_V2I64, v, -1, -1, 0)
    st.kind[dst] = kind
    fn_ir.val_tys[dst] = LLTY_V2I64
    return 1

  return ll_parse_vec128_call(fn_ir, mod_info, blk, dst, rest) if op_str == "call"

  # Two operands of one type.
  return -1 if !(op_str in ("add" "sub" "and" "or" "xor" "shl" "lshr" "ashr" "fadd" "fsub" "fmul" "fdiv"))
  lt = rest.index("<")
  parts = ll_split_top_commas(rest.slice(lt, cinder_blen(rest) - lt))
  va = ll_vec128_typed(parts[0])
  kind = va == nil ? 0 : ll_vec128_kind(va[0])
  return -1 if kind == 0 || parts.size() != 2
  bitwise = op_str == "and" || op_str == "or" || op_str == "xor"
  return -1 if op_str.starts_with?("f") != (kind == LL_V128_F64) || (kind == LL_V128_MASK && !bitwise)
  a = ll_vec128_operand(fn_ir, mod_info, kind, va[1])
  b = ll_vec128_operand(fn_ir, mod_info, kind, parts[1])
  return -1 if a < 0 || b < 0
  st.kind[dst] = kind
  fn_ir.val_tys[dst] = LLTY_V2I64
  known = st.bits[b]
  if op_str == "shl" || op_str == "lshr" || op_str == "ashr"
    # A distance of 64 or more is undefined. Only one that is known and the same for both lanes has an
    # immediate form.
    return -1 if known == nil || known[0] != known[1] || known[0] < 0 || known[0] > 63
    return ll_vec128_same(fn_ir, blk, dst, kind, a) if known[0] == 0
    ll_vec128_emit(blk, op_str.to_sym(), dst, LLTY_V2I64, a, -1, -1, known[0])
  elsif op_str == "xor" && known != nil && known[0] == -1 && known[1] == -1
    ll_vec128_emit(blk, :not, dst, LLTY_V2I64, a, -1, -1, 0)
  else
    ll_vec128_emit(blk, op_str.to_sym(), dst, LLTY_V2I64, a, b, -1, 0)
  1

-> ll_parse_vec128_call(fn_ir, mod_info, blk, dst, rest)
  st = fn_ir.vec128
  at = ll_index_outside_quotes(rest, 64, 0)
  lp = at < 0 ? -1 : ll_index_outside_quotes(rest, 40, at)
  return -1 if lp < 0
  rp = ll_matching_rparen(rest, lp)
  name = rest.slice(at, lp - at).strip()
  ret = ll_strip_fast_math(rest.slice(0, at).strip()).strip()
  args = ll_split_top_commas(rest.slice(lp + 1, rp - lp - 1))
  if name == "@llvm.vector.reduce.umin.v4i32" && ret == "i32" && args.size() == 1
    va = ll_vec128_typed(args[0])
    return -1 if va == nil || va[0] != "<4 x i32>" || !va[1].starts_with?("%")
    id = fn_ir.get_val(ll_clean_sym(va[1]), LLTY_V2I64)
    return -1 if st.kind[id] != LL_V128_WORDS
    fn_ir.val_tys[dst] = LLTY_I32
    ll_vec128_emit(blk, :umin4, dst, LLTY_I32, st.low[id][1], -1, -1, 0)
    return 1
  return -1 if ret != "<2 x double>" || !name.starts_with?("@llvm.") || !name.ends_with?(".v2f64")
  ids = [-1, -1, -1]
  return -1 if args.size() > 3
  i = 0
  while i < args.size()
    va = ll_vec128_typed(args[i])
    return -1 if va == nil || va[0] != "<2 x double>"
    ids[i] = ll_vec128_operand(fn_ir, mod_info, LL_V128_F64, va[1])
    return -1 if ids[i] < 0
    i += 1
  short = name.slice(6, name.size() - 12)
  op = nil
  op = ll_vec128_unary(short) if args.size() == 1
  op = ll_vec128_minmax(short) if args.size() == 2
  op = :fma if args.size() == 3 && (short == "fmuladd" || short == "fma")
  return -1 if op == nil
  ll_vec128_emit(blk, op, dst, LLTY_V2I64, ids[0], ids[1], ids[2], 0)
  st.kind[dst] = LL_V128_F64
  fn_ir.val_tys[dst] = LLTY_V2I64
  1

# After the last line: false if a value that was used never got a vector definition. The constants go to the
# head of the entry block, where they precede every use.
-> ll_finish_vec128?(fn_ir)
  st = fn_ir.vec128
  ids = st.forward.keys()
  i = 0
  while i < ids.size()
    kind = st.kind[ids[i]]
    return false if kind == nil || kind == LL_V128_WORDS
    i += 1
  fn_ir.blocks[0].insts = st.const_insts + fn_ir.blocks[0].insts if st.const_insts.size() > 0
  fn_ir.vec128 = nil
  true
