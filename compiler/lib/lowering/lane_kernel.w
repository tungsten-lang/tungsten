# Lane kernels: LLVM IR text for W iterations of an outer loop in lockstep.
#
# loop_lanes.w proves that a loop nest
#
#     while x < n
#       PREFIX                straight-line numeric assignments
#       while COND            the inner loop, straight-line and store-free
#         BODY
#       SUFFIX                anything loop_lanes.w allows, run in order
#       x += 1
#
# may start several iterations of the outer loop at once. This file writes the
# function that does so. It runs PREFIX for x, x+1 … x+W-1 and then the inner
# loop for all of them together, one step per lane per turn, *for as long as
# every lane's COND holds*. At the first turn on which some lane is finished
# it stores each lane's state and returns. The caller completes the lanes one
# at a time, in order, with the original inner loop and SUFFIX, so no lane
# ever takes a step the source program would not have taken.
#
# Values. A value is one of
#   {t: :f64|:i64, k: :uni, r: reg}        the same number in every lane
#   {t: :i64, k: :poly, c: [c0, c1, c2]}   c0 + c1*lane + c2*lane^2, exact
#                                          modulo 2^64; c0 alone is uniform
#   {t:, k: :vec, v: [reg, …]}             one <2 x T> register per two lanes
#   {t: :bool, k: :uni | :vec, …}
# Keeping an index as a polynomial in the lane number is what turns `b[k*n+j]`
# with j the outer counter into one contiguous load, and `i*(i+1)` into adds.
#
# Floating point: each lane performs exactly the operations, in exactly the
# order, of the scalar lowering in lower_binary_op and lower_compound_assign,
# including where a*b+c is contracted. Nothing is reassociated.
#
# Register names carry their region: %in and %p… are defined before the loop,
# %l… inside it, %e… in the exit block. An operation whose operands are all
# defined before the loop is emitted there.

-> lane_state(lanes, x_name, var_types, assigned, contract)
  {
    lanes: lanes,
    halves: lanes / 2,
    contract: contract,
    x: x_name,
    var_types: var_types,
    assigned: assigned,
    phase: :pre,
    pre: [],
    turn: [],
    after: [],
    serial: 0,
    memo: {},
    env: {},
    inputs: [],
    input_regs: {},
    arrays: {},
    ok: true,
    why: nil,
    vec_float_ops: 0,
    slow_ops: 0,
    gathers: 0,
    loop_invariant_vecs: {}
  }

-> lane_sublist(list, from, count)
  out = []
  i = 0
  while i < count
    out.push(list[from + i])
    i += 1
  out

# Give up on this nest; the first reason stays in g[:why] for a debugger.
-> lane_fail(g, why)
  if g[:ok]
    g[:why] = why
  g[:ok] = false
  nil

# -- Emission --

-> lane_loop_reg?(r)
  r.starts_with?("%l")

-> lane_const?(r)
  !r.starts_with?("%")

-> lane_new_reg(g, in_loop)
  n = g[:serial]
  g[:serial] = n + 1
  if g[:phase] == :exit
    return "%e" + n.to_s()
  if in_loop
    return "%l" + n.to_s()
  "%p" + n.to_s()

-> lane_push(g, in_loop, line)
  if g[:phase] == :exit
    g[:after].push(line)
  elsif in_loop
    g[:turn].push(line)
  else
    g[:pre].push(line)
  nil

# Emit `reg = rhs`, reusing an equal earlier definition. `operands` decides
# the region; `pinned` keeps a memory read where the source has it.
-> lane_emit(g, rhs, operands, pinned = false)
  exiting = g[:phase] == :exit
  if !exiting
    known = g[:memo][rhs]
    if known != nil
      return known
  in_loop = g[:phase] == :loop && pinned
  if g[:phase] == :loop
    i = 0
    while i < operands.size()
      if lane_loop_reg?(operands[i])
        in_loop = true
      i += 1
  reg = lane_new_reg(g, in_loop)
  lane_push(g, in_loop, "  " + reg + " = " + rhs)
  if !exiting
    g[:memo][rhs] = reg
  reg

# The same for a vector operation, which also records the registers the loop
# has to keep live across turns.
-> lane_emit_vec(g, rhs, operands)
  reg = lane_emit(g, rhs, operands)
  if g[:phase] == :loop && lane_loop_reg?(reg)
    i = 0
    while i < operands.size()
      if !lane_loop_reg?(operands[i]) && !lane_const?(operands[i])
        g[:loop_invariant_vecs][operands[i]] = true
      i += 1
  reg

-> lane_llvm_type(t)
  t == :f64 ? "double" : "i64"

# -- Scalar integers, modulo 2^64 --

-> lane_small_int(r)
  if !lane_const?(r)
    return nil
  v = r.to_i()
  if v > 1073741824 || v < 0 - 1073741824
    return nil
  v

-> lane_iadd(g, a, b)
  av = lane_small_int(a)
  bv = lane_small_int(b)
  if av != nil && bv != nil
    return (av + bv).to_s()
  if av == 0
    return b
  if bv == 0
    return a
  lane_emit(g, "add i64 " + a + ", " + b, [a, b])

-> lane_isub(g, a, b)
  av = lane_small_int(a)
  bv = lane_small_int(b)
  if av != nil && bv != nil
    return (av - bv).to_s()
  if bv == 0
    return a
  lane_emit(g, "sub i64 " + a + ", " + b, [a, b])

-> lane_imul(g, a, b)
  av = lane_small_int(a)
  bv = lane_small_int(b)
  if av != nil && bv != nil
    return (av * bv).to_s()
  if av == 0 || bv == 0
    return "0"
  if av == 1
    return b
  if bv == 1
    return a
  lane_emit(g, "mul i64 " + a + ", " + b, [a, b])

-> lane_ishl(g, a, amount)
  if amount == 0
    return a
  av = lane_small_int(a)
  if av != nil && amount < 24
    return (av * (1 << amount)).to_s()
  lane_emit(g, "shl i64 " + a + ", " + amount.to_s(), [a])

-> lane_poly(coefs)
  n = coefs.size()
  while n > 1 && coefs[n - 1] == "0"
    n -= 1
  {t: :i64, k: :poly, c: lane_sublist(coefs, 0, n)}

-> lane_uniform?(v)
  v[:k] == :uni || (v[:k] == :poly && v[:c].size() == 1)

# The single register of a uniform value.
-> lane_uni_reg(v)
  v[:k] == :poly ? v[:c][0] : v[:r]

# Lane k of a polynomial.
-> lane_poly_at(g, v, k)
  c = v[:c]
  r = c[0]
  if c.size() > 1
    r = lane_iadd(g, r, lane_imul(g, c[1], k.to_s()))
  if c.size() > 2
    r = lane_iadd(g, r, lane_imul(g, c[2], (k * k).to_s()))
  r

# -- Vectors --

-> lane_pair(g, t, a, b)
  ty = lane_llvm_type(t)
  first = lane_emit(g, "insertelement <2 x " + ty + "> poison, " + ty + " " + a + ", i64 0", [a])
  if a == b
    return lane_emit(g, "shufflevector <2 x " + ty + "> " + first + ", <2 x " + ty + "> poison, <2 x i32> zeroinitializer", [first])
  lane_emit(g, "insertelement <2 x " + ty + "> " + first + ", " + ty + " " + b + ", i64 1", [first, b])

-> lane_vec_binop(g, op, ty, a, b)
  lane_emit_vec(g, op + " <2 x " + ty + "> " + a + ", " + b, [a, b])

# The <2 x T> registers of any value.
-> lane_vectors(g, v)
  if v[:k] == :vec
    return v[:v]
  halves = g[:halves]
  out = []
  m = 0
  if lane_uniform?(v)
    r = lane_uni_reg(v)
    s = lane_pair(g, v[:t], r, r)
    while m < halves
      out.push(s)
      m += 1
    return out
  c = v[:c]
  if lane_const?(c[1]) && (c.size() < 3 || lane_const?(c[2]))
    # The lanes differ by constants: one add per register.
    offsets = lane_poly(["0", c[1], c.size() > 2 ? c[2] : "0"])
    s = lane_pair(g, :i64, c[0], c[0])
    while m < halves
      o = lane_pair(g, :i64, lane_poly_at(g, offsets, 2 * m), lane_poly_at(g, offsets, 2 * m + 1))
      out.push(lane_vec_binop(g, "add", "i64", s, o))
      m += 1
    return out
  # value(k+2) - value(k) = 2*c1 + (4k+4)*c2, itself stepping by 8*c2.
  c2 = c.size() > 2 ? c[2] : "0"
  cur = lane_pair(g, :i64, lane_poly_at(g, v, 0), lane_poly_at(g, v, 1))
  twice = lane_ishl(g, c[1], 1)
  step = lane_pair(g, :i64, lane_iadd(g, twice, lane_ishl(g, c2, 2)), lane_iadd(g, twice, lane_ishl(g, c2, 3)))
  bend = c2 == "0" ? nil : lane_pair(g, :i64, lane_ishl(g, c2, 3), lane_ishl(g, c2, 3))
  while m < halves
    out.push(cur)
    m += 1
    if m < halves
      cur = lane_vec_binop(g, "add", "i64", cur, step)
      if bend != nil && m + 1 < halves
        step = lane_vec_binop(g, "add", "i64", step, bend)
  out

# -- Typed operations on values --

-> lane_int_binop(g, op, a, b)
  if a[:t] != :i64 || b[:t] != :i64
    return lane_fail(g, "mixed operand types")
  both_poly = a[:k] == :poly && b[:k] == :poly
  if op in (:PLUS :MINUS)
    if both_poly
      n = a[:c].size() > b[:c].size() ? a[:c].size() : b[:c].size()
      coefs = []
      i = 0
      while i < n
        ca = i < a[:c].size() ? a[:c][i] : "0"
        cb = i < b[:c].size() ? b[:c][i] : "0"
        coefs.push(op == :PLUS ? lane_iadd(g, ca, cb) : lane_isub(g, ca, cb))
        i += 1
      return lane_poly(coefs)
    return lane_vec_int_binop(g, op == :PLUS ? "add" : "sub", a, b)
  if op == :STAR
    if !both_poly || a[:c].size() + b[:c].size() > 4
      return lane_fail(g, "a product that is not a polynomial in the lane")
    coefs = ["0", "0", "0"]
    i = 0
    while i < a[:c].size()
      j = 0
      while j < b[:c].size()
        coefs[i + j] = lane_iadd(g, coefs[i + j], lane_imul(g, a[:c][i], b[:c][j]))
        j += 1
      i += 1
    return lane_poly(coefs)
  if op in (:LSHIFT :RSHIFT)
    amount = lane_uniform?(b) ? lane_small_int(lane_uni_reg(b)) : nil
    if amount == nil || amount < 0 || amount > 63
      return lane_fail(g, "a shift by a variable amount")
    if a[:k] == :poly && op == :LSHIFT
      coefs = []
      i = 0
      while i < a[:c].size()
        coefs.push(lane_ishl(g, a[:c][i], amount))
        i += 1
      return lane_poly(coefs)
    if lane_uniform?(a)
      r = lane_uni_reg(a)
      return lane_poly([lane_emit(g, "ashr i64 " + r + ", " + amount.to_s(), [r])])
    return lane_vec_int_binop(g, op == :LSHIFT ? "shl" : "ashr", a, b)
  if op in (:AMPERSAND :PIPE :CARET)
    name = op == :AMPERSAND ? "and" : (op == :PIPE ? "or" : "xor")
    if lane_uniform?(a) && lane_uniform?(b)
      ra = lane_uni_reg(a)
      rb = lane_uni_reg(b)
      return lane_poly([lane_emit(g, name + " i64 " + ra + ", " + rb, [ra, rb])])
    return lane_vec_int_binop(g, name, a, b)
  lane_fail(g, "an integer operator without a lane form")

-> lane_vec_int_binop(g, name, a, b)
  va = lane_vectors(g, a)
  vb = lane_vectors(g, b)
  out = []
  m = 0
  while m < g[:halves]
    out.push(lane_vec_binop(g, name, "i64", va[m], vb[m]))
    m += 1
  {t: :i64, k: :vec, v: out}

-> lane_float_binop(g, name, a, b)
  if a[:t] != :f64 || b[:t] != :f64
    return lane_fail(g, "mixed operand types")
  if lane_uniform?(a) && lane_uniform?(b)
    return {t: :f64, k: :uni, r: lane_emit(g, name + " double " + a[:r] + ", " + b[:r], [a[:r], b[:r]])}
  va = lane_vectors(g, a)
  vb = lane_vectors(g, b)
  out = []
  m = 0
  while m < g[:halves]
    out.push(lane_vec_binop(g, name, "double", va[m], vb[m]))
    m += 1
  if g[:phase] == :loop
    g[:vec_float_ops] += 1
    if name == "fdiv"
      g[:slow_ops] += 1
  {t: :f64, k: :vec, v: out}

# llvm.fmuladd, the operation the scalar lowering uses for a contracted a*b+c:
# the target fuses both widths or neither.
-> lane_fmuladd(g, a, b, c)
  if a[:t] != :f64 || b[:t] != :f64 || c[:t] != :f64
    return lane_fail(g, "mixed operand types")
  if lane_uniform?(a) && lane_uniform?(b) && lane_uniform?(c)
    text = "call double @llvm.fmuladd.f64(double " + a[:r] + ", double " + b[:r] + ", double " + c[:r] + ")"
    return {t: :f64, k: :uni, r: lane_emit(g, text, [a[:r], b[:r], c[:r]])}
  va = lane_vectors(g, a)
  vb = lane_vectors(g, b)
  vc = lane_vectors(g, c)
  out = []
  m = 0
  while m < g[:halves]
    text = "call <2 x double> @llvm.fmuladd.v2f64(<2 x double> " + va[m] + ", <2 x double> " + vb[m] + ", <2 x double> " + vc[m] + ")"
    out.push(lane_emit_vec(g, text, [va[m], vb[m], vc[m]]))
    m += 1
  if g[:phase] == :loop
    g[:vec_float_ops] += 1
  {t: :f64, k: :vec, v: out}

-> lane_float_unary(g, op, a)
  if a[:t] != :f64
    return lane_fail(g, "a float operation on an integer")
  if lane_uniform?(a)
    r = a[:r]
    text = op == :neg ? "fneg double " + r : "call double @llvm." + op.to_s() + ".f64(double " + r + ")"
    return {t: :f64, k: :uni, r: lane_emit(g, text, [r])}
  out = []
  m = 0
  while m < g[:halves]
    r = a[:v][m]
    text = op == :neg ? "fneg <2 x double> " + r : "call <2 x double> @llvm." + op.to_s() + ".v2f64(<2 x double> " + r + ")"
    out.push(lane_emit_vec(g, text, [r]))
    m += 1
  if g[:phase] == :loop
    g[:vec_float_ops] += 1
    if op == :sqrt
      g[:slow_ops] += 1
  {t: :f64, k: :vec, v: out}

-> lane_to_f64(g, v)
  if v[:t] == :f64
    return v
  if v[:t] != :i64
    return lane_fail(g, "a truth value used as a number")
  if lane_uniform?(v)
    r = lane_uni_reg(v)
    return {t: :f64, k: :uni, r: lane_emit(g, "sitofp i64 " + r + " to double", [r])}
  vecs = lane_vectors(g, v)
  out = []
  m = 0
  while m < g[:halves]
    out.push(lane_emit_vec(g, "sitofp <2 x i64> " + vecs[m] + " to <2 x double>", [vecs[m]]))
    m += 1
  {t: :f64, k: :vec, v: out}

-> lane_compare(g, op, a, b)
  if a[:t] != b[:t] || a[:t] == :bool
    return lane_fail(g, "a comparison of different types")
  float = a[:t] == :f64
  text = float ? "fcmp " + lowering_fcmp_op_map[op] : "icmp " + lowering_cmp_op_map[op]
  ty = lane_llvm_type(a[:t])
  if lane_uniform?(a) && lane_uniform?(b)
    ra = lane_uni_reg(a)
    rb = lane_uni_reg(b)
    return {t: :bool, k: :uni, r: lane_emit(g, text + " " + ty + " " + ra + ", " + rb, [ra, rb])}
  va = lane_vectors(g, a)
  vb = lane_vectors(g, b)
  out = []
  m = 0
  while m < g[:halves]
    out.push(lane_emit_vec(g, text + " <2 x " + ty + "> " + va[m] + ", " + vb[m], [va[m], vb[m]]))
    m += 1
  {t: :bool, k: :vec, v: out}

# One i1: does `cond` hold in every lane?
-> lane_all(g, cond)
  if cond[:k] == :uni
    return cond[:r]
  acc = nil
  m = 0
  while m < g[:halves]
    wide = lane_emit(g, "sext <2 x i1> " + cond[:v][m] + " to <2 x i64>", [cond[:v][m]])
    acc = acc == nil ? wide : lane_vec_binop(g, "and", "i64", acc, wide)
    m += 1
  words = lane_emit(g, "bitcast <2 x i64> " + acc + " to <4 x i32>", [acc])
  least = lane_emit(g, "call i32 @llvm.vector.reduce.umin.v4i32(<4 x i32> " + words + ")", [words])
  lane_emit(g, "icmp ne i32 " + least + ", 0", [least])

# -- Inputs and memory --

# A value the caller passes in the frame: a loop-invariant scalar, or the
# address of an array's element 0.
-> lane_input(g, name, kind)
  known = g[:input_regs][name]
  if known != nil
    return known
  reg = "%in" + g[:inputs].size().to_s()
  g[:inputs].push({name: name, kind: kind, reg: reg})
  g[:input_regs][name] = reg
  reg

-> lane_load(g, array_name, index)
  elem = g[:var_types][array_name] == :typed_array_f64 ? :f64 : :i64
  if g[:assigned][array_name] != nil
    return lane_fail(g, "an array variable the loop reassigns")
  if index[:t] != :i64 || index[:k] == :vec
    return lane_fail(g, "an index that is not a polynomial in the lane")
  base = lane_input(g, array_name, :array)
  g[:arrays][array_name] = true
  ty = lane_llvm_type(elem)
  c = index[:c]
  if c.size() == 1
    p = lane_emit(g, "getelementptr double, ptr " + base + ", i64 " + c[0], [c[0]])
    r = lane_emit(g, "load " + ty + ", ptr " + p + ", align 8", [p], true)
    if elem == :f64
      return {t: :f64, k: :uni, r: r}
    return lane_poly([r])
  out = []
  if c.size() == 2 && c[1] == "1"
    m = 0
    while m < g[:halves]
      at = lane_iadd(g, c[0], (2 * m).to_s())
      p = lane_emit(g, "getelementptr double, ptr " + base + ", i64 " + at, [at])
      out.push(lane_emit(g, "load <2 x " + ty + ">, ptr " + p + ", align 8", [p], true))
      m += 1
    return {t: elem, k: :vec, v: out}
  if g[:phase] == :loop
    g[:gathers] += 1
  m = 0
  while m < g[:halves]
    lanes = []
    j = 0
    while j < 2
      at = lane_poly_at(g, index, 2 * m + j)
      p = lane_emit(g, "getelementptr double, ptr " + base + ", i64 " + at, [at])
      lanes.push(lane_emit(g, "load " + ty + ", ptr " + p + ", align 8", [p], true))
      j += 1
    out.push(lane_pair(g, elem, lanes[0], lanes[1]))
    m += 1
  {t: elem, k: :vec, v: out}

# -- Expressions and statements --

-> lane_var(g, name)
  v = g[:env][name]
  if v != nil
    return v
  if g[:assigned][name] != nil
    return lane_fail(g, "a value carried from the previous outer iteration")
  t = g[:var_types][name]
  if t == :i64
    return lane_poly([lane_input(g, name, :i64)])
  if t == :f64
    return {t: :f64, k: :uni, r: lane_input(g, name, :f64)}
  lane_fail(g, "a variable that is not a raw i64 or f64")

-> lane_product?(node)
  ast_kind(node) == :binary_op && node.op == :STAR

-> lane_expr(g, node)
  if !g[:ok]
    return nil
  if node == nil || !is_ast_node?(node)
    return lane_fail(g, "a missing operand")
  k = ast_kind(node)
  if k == :var
    return lane_var(g, node.name)
  if k == :int
    if node.value > 9223372036854775807
      return lane_fail(g, "an integer literal wider than i64")
    return lane_poly([node.value.to_s()])
  if k == :float
    return {t: :f64, k: :uni, r: llvm_double_literal_text(node.value.to_s())}
  if k == :type_ascription
    v = lane_expr(g, node.expression)
    if v == nil
      return nil
    want = node.type_hint.to_s()
    if want == "f64"
      return lane_to_f64(g, v)
    if want == "i64" && v[:t] == :i64
      return v
    return lane_fail(g, "a conversion without a lane form")
  if k == :unary_op
    v = lane_expr(g, node.operand)
    if v == nil
      return nil
    if node.op != :MINUS || v[:t] == :bool
      return lane_fail(g, "a unary operator without a lane form")
    if v[:t] == :i64
      return lane_int_binop(g, :MINUS, lane_poly(["0"]), v)
    return lane_float_unary(g, :neg, v)
  if k == :call
    return lane_call(g, node)
  if k == :binary_op
    return lane_binary(g, node)
  lane_fail(g, "an expression without a lane form")

-> lane_call(g, node)
  if node.block != nil || node.receiver == nil || !is_ast_node?(node.receiver)
    return lane_fail(g, "a call")
  nargs = node.args == nil ? 0 : node.args.size()
  if node.name == "\[]" && nargs == 1 && ast_kind(node.receiver) == :var
    if !(g[:var_types][node.receiver.name] in (:typed_array_f64 :typed_array_i64))
      return lane_fail(g, "a read of something other than an f64 or i64 array")
    index = lane_expr(g, node.args[0])
    if index == nil
      return nil
    return lane_load(g, node.receiver.name, index)
  if node.name in ("sqrt" "abs") && nargs == 0
    v = lane_expr(g, node.receiver)
    if v == nil
      return nil
    return lane_float_unary(g, node.name == "sqrt" ? :sqrt : :fabs, v)
  lane_fail(g, "a call")

# Mirrors lower_binary_op, contraction included.
-> lane_binary(g, node)
  op = node.op
  if op == :LSHIFT && ast_kind(node.left) == :int
    # `1 << k` promotes instead of wrapping.
    return lane_fail(g, "a shifted literal")
  left_product = lane_product?(node.left)
  right_product = lane_product?(node.right)
  if g[:contract] && op in (:PLUS :MINUS) && left_product != right_product
    if left_product
      a = lane_expr(g, node.left.left)
      b = lane_expr(g, node.left.right)
      c = lane_expr(g, node.right)
      if !g[:ok]
        return nil
      if a[:t] == :f64 || b[:t] == :f64 || c[:t] == :f64
        if op == :MINUS
          c = lane_float_unary(g, :neg, c)
          if c == nil
            return nil
        return lane_fmuladd(g, a, b, c)
    elsif op == :PLUS
      c = lane_expr(g, node.left)
      a = lane_expr(g, node.right.left)
      b = lane_expr(g, node.right.right)
      if !g[:ok]
        return nil
      if a[:t] == :f64 || b[:t] == :f64 || c[:t] == :f64
        return lane_fmuladd(g, a, b, c)
  a = lane_expr(g, node.left)
  b = lane_expr(g, node.right)
  if !g[:ok]
    return nil
  if lowering_cmp_op_map[op] != nil
    return lane_compare(g, op, a, b)
  if a[:t] == :i64 && b[:t] == :i64
    return lane_int_binop(g, op, a, b)
  name = nil
  if op == :PLUS
    name = "fadd"
  elsif op == :MINUS
    name = "fsub"
  elsif op == :STAR
    name = "fmul"
  elsif op == :SLASH
    name = "fdiv"
  if name == nil
    return lane_fail(g, "a float operator without a lane form")
  lane_float_binop(g, name, a, b)

# The declared type of an assignment's target, or nil when only the value can
# tell. A hint must agree with the type the variable already has.
-> lane_target_type(g, node)
  known = g[:var_types][node.target.name]
  hint = ast_kind(node) == :assign && node.type_hint != nil ? node.type_hint.to_s() : nil
  if hint != nil
    want = hint == "f64" ? :f64 : (hint == "i64" ? :i64 : :other)
    if known != nil && known != want
      return :other
    return want
  if known == nil
    return nil
  known in (:i64 :f64) ? known : :other

-> lane_statement(g, node)
  if !g[:ok]
    return nil
  k = ast_kind(node)
  if !(k in (:assign :compound_assign)) || ast_kind(node.target) != :var
    return lane_fail(g, "a statement that is not a local assignment")
  name = node.target.name
  if name == g[:x]
    return lane_fail(g, "the outer counter written in the lanes")
  t = lane_target_type(g, node)
  v = lane_expr(g, node.value)
  if v == nil
    return nil
  if k == :compound_assign
    cur = lane_var(g, name)
    if cur == nil
      return nil
    if cur[:t] == :i64
      if v[:t] != :i64
        return lane_fail(g, "mixed operand types")
      v = lane_int_binop(g, node.op, cur, v)
    else
      v = lane_to_f64(g, v)
      op_name = nil
      if node.op == :PLUS
        op_name = "fadd"
      elsif node.op == :MINUS
        op_name = "fsub"
      elsif node.op == :STAR
        op_name = "fmul"
      elsif node.op == :SLASH
        op_name = "fdiv"
      if v == nil || op_name == nil
        return lane_fail(g, "a compound operator without a lane form")
      v = lane_float_binop(g, op_name, cur, v)
    if v == nil
      return nil
  elsif t == :f64
    v = lane_to_f64(g, v)
    if v == nil
      return nil
  elsif t == nil
    # Without a declared type an integer may be boxed and may promote.
    if v[:t] != :f64
      return lane_fail(g, "an undeclared integer")
  elsif t != v[:t]
    return lane_fail(g, "an assignment that converts")
  g[:env][name] = v
  nil

# -- The loop --

# How a variable is held across turns: 1 uniform, 2 and 3 polynomials of
# degree one and two, 4 vectors. Classes only ever go up, so the search for
# the header's classes ends.
-> lane_class(v)
  if v[:k] == :vec
    return 4
  if v[:k] == :poly
    return v[:c].size()
  1

# The registers of `v` held as class `cls`.
-> lane_as_class(g, v, cls)
  if cls == 4
    return lane_vectors(g, v)
  if v[:t] == :f64
    return [v[:r]]
  out = lane_sublist(v[:c], 0, v[:c].size())
  while out.size() < cls
    out.push("0")
  out

-> lane_header_value(t, cls, name_prefix, halves)
  n = cls == 4 ? halves : cls
  regs = []
  i = 0
  while i < n
    regs.push(name_prefix + "." + i.to_s())
    i += 1
  if cls == 4
    return {t: t, k: :vec, v: regs}
  if t == :f64
    return {t: :f64, k: :uni, r: regs[0]}
  {t: :i64, k: :poly, c: regs}

-> lane_copy_map(m)
  out = {}
  keys = m.keys()
  i = 0
  while i < keys.size()
    out[keys[i]] = m[keys[i]]
    i += 1
  out

# Generate the inner loop once for the given header classes. Returns the
# environment at the bottom of the body, or nil.
-> lane_loop_once(g, spec, carried, classes, entry_env)
  g[:phase] = :loop
  g[:env] = lane_copy_map(entry_env)
  header = {}
  i = 0
  while i < carried.size()
    name = carried[i]
    header[name] = lane_header_value(entry_env[name][:t], classes[name], "%lh" + i.to_s(), g[:halves])
    g[:env][name] = header[name]
    i += 1
  g[:header] = header
  i = 0
  while i < spec[:conditions].size()
    cond = lane_expr(g, spec[:conditions][i])
    if cond == nil
      return nil
    if cond[:t] != :bool
      return lane_fail(g, "a condition that is not a comparison")
    all = lane_all(g, cond)
    label = "c" + i.to_s()
    g[:turn].push("  br i1 " + all + ", label %" + label + ", label %exit")
    g[:turn].push(label + ":")
    g[:latch] = label
    i += 1
  i = 0
  while i < spec[:inner].size()
    lane_statement(g, spec[:inner][i])
    i += 1
  g[:ok] ? g[:env] : nil

# Build the kernel for `spec` at one lane count. Returns the state (with
# :text, :inputs and :outputs) or nil.
-> lane_kernel(spec, lanes, var_types, contract)
  g = lane_state(lanes, spec[:x], var_types, spec[:assigned], contract)
  g[:env][spec[:x]] = lane_poly([lane_input(g, spec[:x], :i64), "1"])
  i = 0
  while i < spec[:prefix].size()
    lane_statement(g, spec[:prefix][i])
    i += 1
  bottom = nil
  carried = []
  classes = {}
  entry_env = g[:env]
  if g[:ok]
    # A name the inner loop writes is carried around it when it has a value
    # on entry; otherwise it is a temporary of the body.
    names = spec[:inner_assigned]
    i = 0
    while i < names.size()
      if entry_env[names[i]] != nil
        carried.push(names[i])
        classes[names[i]] = lane_class(entry_env[names[i]])
      elsif spec[:needed][names[i]] == true
        lane_fail(g, "a value the inner loop may leave unset")
      i += 1
    pre_size = g[:pre].size()
    memo = g[:memo]
    settled = false
    while !settled && g[:ok]
      g[:pre] = lane_sublist(g[:pre], 0, pre_size)
      g[:memo] = lane_copy_map(memo)
      g[:turn] = []
      g[:loop_invariant_vecs] = {}
      g[:vec_float_ops] = 0
      g[:slow_ops] = 0
      g[:gathers] = 0
      bottom = lane_loop_once(g, spec, carried, classes, entry_env)
      settled = true
      i = 0
      while bottom != nil && i < carried.size()
        name = carried[i]
        if bottom[name][:t] != entry_env[name][:t]
          lane_fail(g, "a variable that changes type")
        c = lane_class(bottom[name])
        if c > classes[name]
          classes[name] = c
          settled = false
        i += 1
  if !g[:ok] || bottom == nil
    return nil

  # Header phis: the entry value and the value at the bottom of the body.
  phis = []
  state_vecs = 0
  i = 0
  while i < carried.size()
    name = carried[i]
    cls = classes[name]
    g[:phase] = :pre
    entry = lane_as_class(g, entry_env[name], cls)
    g[:phase] = :loop
    next_regs = lane_as_class(g, bottom[name], cls)
    head = lane_as_class(g, g[:header][name], cls)
    ty = lane_llvm_type(entry_env[name][:t])
    if cls == 4
      ty = "<2 x " + ty + ">"
      state_vecs += head.size()
    j = 0
    while j < head.size()
      phis.push("  " + head[j] + " = phi " + ty + " \[ " + entry[j] + ", %entry ], \[ " + next_regs[j] + ", %" + g[:latch] + " ]")
      j += 1
    i += 1

  # Leave each lane's state in the frame, as it was at the top of the turn.
  g[:phase] = :exit
  outputs = []
  slot = g[:inputs].size()
  names = spec[:kernel_assigned]
  i = 0
  while i < names.size()
    name = names[i]
    if spec[:needed][name] == true
      v = g[:header][name] != nil ? g[:header][name] : entry_env[name]
      ty = lane_llvm_type(v[:t])
      if lane_uniform?(v)
        outputs.push({name: name, t: v[:t], slot: slot, uniform: true})
        lane_store(g, ty, lane_uni_reg(v), slot)
        slot += 1
      else
        outputs.push({name: name, t: v[:t], slot: slot, uniform: false})
        vecs = lane_vectors(g, v)
        j = 0
        while j < vecs.size()
          lane_store(g, "<2 x " + ty + ">", vecs[j], slot + 2 * j)
          j += 1
        slot += lanes
    i += 1
  g[:outputs] = outputs
  g[:frame_slots] = slot
  g[:vector_registers] = state_vecs + g[:loop_invariant_vecs].size()
  g[:state_vectors] = state_vecs
  g[:text] = lane_kernel_text(g, phis)
  g

-> lane_store(g, ty, reg, slot)
  p = lane_emit(g, "getelementptr i64, ptr %frame, i64 " + slot.to_s(), [])
  g[:after].push("  store " + ty + " " + reg + ", ptr " + p + ", align 8")
  nil

-> lane_kernel_text(g, phis)
  out = StringBuffer(4096)
  out << "; tungsten:noinline\nentry:\n"
  i = 0
  while i < g[:inputs].size()
    input = g[:inputs][i]
    p = input[:reg] + ".p"
    out << "  " + p + " = getelementptr i64, ptr %frame, i64 " + i.to_s() + "\n"
    if input[:kind] == :array
      out << "  " + input[:reg] + ".a = load i64, ptr " + p + ", align 8\n"
      out << "  " + input[:reg] + " = inttoptr i64 " + input[:reg] + ".a to ptr\n"
    else
      out << "  " + input[:reg] + " = load " + lane_llvm_type(input[:kind]) + ", ptr " + p + ", align 8\n"
    i += 1
  lane_append_lines(out, g[:pre])
  out << "  br label %head\nhead:\n"
  lane_append_lines(out, phis)
  lane_append_lines(out, g[:turn])
  out << "  br label %head\nexit:\n"
  lane_append_lines(out, g[:after])
  out << "  ret i64 0\n"
  out.to_s()

-> lane_append_lines(out, lines)
  i = 0
  while i < lines.size()
    out << lines[i]
    out << "\n"
    i += 1
  nil
