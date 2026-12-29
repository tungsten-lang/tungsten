# A composition of x -> a*x+b on the low k bits is again affine. Only
# match raw operations: checked arithmetic, conversions and user operators
# can have observable effects even if the intermediate states are dead.
-> wire_affine_constants(code, at, input, output)
  mul = code[at]
  add = code[at + 1]
  mask = code[at + 2]
  return nil if wire_kind(mul) != :mul_i64 || wire_kind(add) != :add_i64 || wire_kind(mask) != :and_i64
  return nil if wire_get(mul, :lhs) != input || wire_get(add, :lhs) != wire_get(mul, :temp)
  return nil if wire_get(mask, :lhs) != wire_get(add, :temp) || wire_get(mask, :temp) != output
  a = wire_get(mul, :rhs)
  b = wire_get(add, :rhs)
  m = wire_get(mask, :rhs)
  return nil if a.starts_with?("%") || b.starts_with?("%") || m.starts_with?("%")
  return nil if a.to_i().to_s() != a || b.to_i().to_s() != b || m.to_i().to_s() != m
  bits = m.to_i()
  return nil if bits <= 0 || (bits & (bits + 1)) != 0
  [a, b, m]

# The non-power-of-two variant depends on the induction variable. Keep
# the scalar loop as a fallback for signed or possibly overflowing inputs.
-> wire_try_indexed_mod(f, bi, code, iv, state, limit)
  return nil if bi == 0
  mul = code[2]
  add = code[4]
  rem = code[5]
  return nil if wire_kind(mul) != :mul_i64 || wire_kind(add) != :add_i64
  return nil if wire_get(mul, :lhs) != wire_get(code[1], :temp) || wire_get(add, :lhs) != wire_get(mul, :temp)
  return nil if wire_get(add, :rhs) != wire_get(code[3], :temp) || wire_get(rem, :lhs) != wire_get(add, :temp)
  return nil if wire_get(rem, :temp) != wire_get(code[6], :value)
  scale = wire_get(mul, :rhs)
  modulus = wire_get(rem, :rhs)
  return nil if scale.starts_with?("%") || modulus.starts_with?("%")
  return nil if scale.to_i().to_s() != scale || modulus.to_i().to_s() != modulus
  pre = f[:blocks][bi - 1][:instructions]
  return nil if pre.size() == 0 || wire_kind(pre[pre.size() - 1]) != :br || wire_get(pre[pre.size() - 1], :label) != f[:blocks][bi][:label]
  first = next_temp(f)
  seed = next_temp(f)
  result = next_temp(f)
  ok = next_temp(f)
  next_state = next_temp(f)
  next_iv = next_temp(f)
  branch = pre.pop()
  pre.push(wire_make_load_i64(iv, first))
  pre.push(wire_make_load_i64(state, seed))
  pre.push(wire_make_call_direct_i64(nil, [seed, first, limit, scale, modulus], nil, nil, "w_try_iterate_indexed_mod", nil, nil, result))
  pre.push(wire_make_icmp_i64(result, "sge", "0", ok))
  pre.push(wire_make_select_i64(ok, seed, next_state, result))
  pre.push(wire_make_select_i64(ok, first, next_iv, limit))
  pre.push(wire_make_store_i64(state, next_state))
  pre.push(wire_make_store_i64(iv, next_iv))
  pre.push(branch)
  nil

# Keep the original header and backedge. On entry the range is known
# nonempty. Publishing the limit makes the next test the final one, so
# all header definitions and both loop-carried locals remain available.
-> wire_fold_affine_loop(f, bi, leaves)
  blocks = f[:blocks]
  header = blocks[bi]
  block = blocks[bi + 1]
  head = header[:instructions]
  code = block[:instructions]
  n = code.size()
  return nil if !(n in (9 10 11)) || !(head.size() in (3 4))
  return nil if wire_kind(code[0]) != :scope_push || wire_kind(code[n - 2]) != :scope_pop
  return nil if wire_kind(code[n - 1]) != :br || wire_get(code[n - 1], :label) != header[:label]
  cmp = head[head.size() - 2]
  edge = head[head.size() - 1]
  return nil if wire_kind(cmp) != :icmp_i64 || wire_get(cmp, :pred) != "slt"
  return nil if wire_kind(edge) != :cond_br || wire_get(edge, :cond) != wire_get(cmp, :temp)
  return nil if wire_get(edge, :then_label) != block[:label] || wire_get(edge, :else_label) == block[:label]
  seed = code[1]
  indexed = n == 11 && wire_kind(code[5]) == :srem_i64
  set_state = indexed ? code[6] : code[n - 6]
  index = indexed ? code[3] : code[n - 5]
  add = code[n - 4]
  advance = code[n - 3]
  return nil if wire_kind(seed) != :load_i64 || wire_kind(set_state) != :store_i64
  return nil if wire_kind(index) != :load_i64 || wire_kind(add) != :add_i64 || wire_kind(advance) != :store_i64
  state = wire_get(seed, :ptr)
  iv = wire_get(index, :ptr)
  return nil if iv == state || !iv.starts_with?("%vs.") || !state.starts_with?("%vs.")
  return nil if wire_get(set_state, :ptr) != state || wire_get(advance, :ptr) != iv
  return nil if wire_get(add, :lhs) != wire_get(index, :temp) || wire_get(add, :rhs) != "1"
  return nil if wire_get(advance, :value) != wire_get(add, :temp)
  first = wire_get(cmp, :lhs)
  limit = wire_get(cmp, :rhs)
  # An operand defined in this header cannot be used in the preheader.
  return nil if first == limit
  return nil if wire_kind(head[0]) != :load_i64 || wire_get(head[0], :ptr) != iv || wire_get(head[0], :temp) != first
  if head.size() == 4
    return nil if wire_kind(head[1]) != :load_i64 || wire_get(head[1], :temp) != limit
    slot = wire_get(head[1], :ptr)
    return nil if !slot.starts_with?("%vs.") || slot == state || slot == iv
  input = wire_get(seed, :temp)
  output = wire_get(set_state, :value)
  if indexed
    return nil if head.size() != 3
    info = wire_collect_fn_escape_and_setjmp(f)
    return nil if info[:has_setjmp] || info[:escaped][iv] || info[:escaped][state]
    return wire_try_indexed_mod(f, bi, code, iv, state, limit)
  if n == 11
    coeff = wire_affine_constants(code, 2, input, output)
  else
    call = code[2]
    return nil if wire_kind(call) != :call_direct_i64
    if n == 10
      # T(x) ^ bias. Only an invariant bias can be reconstructed
      # after the loop. Other captures may be different on each trip.
      mix = code[3]
      return nil if wire_kind(mix) != :xor_i64 || wire_get(mix, :lhs) != wire_get(call, :temp) || wire_get(mix, :temp) != output
      bias = wire_get(mix, :rhs)
      if bias.starts_with?("%")
        return nil if !bias.starts_with?("%.")
      elsif bias.to_i().to_s() != bias
        return nil
    elsif wire_get(call, :temp) != output
      return nil
    args = wire_get(call, :args)
    return nil if args == nil || wire_sequence_size(args) != 1 || wire_sequence_get(args, 0) != input
    coeff = leaves[wire_get(call, :name)]
  return nil if coeff == nil
  info = wire_collect_fn_escape_and_setjmp(f)
  return nil if info[:has_setjmp] || info[:escaped][iv] || info[:escaped][state]
  return nil if build_cfg(f)[:preds][bi + 1] != [bi]
  # Refuse any uses of body temporaries outside the loop.
  targets = {}
  i = 1
  while i < n - 2
    temp = wire_get(code[i], :temp)
    targets[temp] = true if temp != nil
    i += 1
  used = {}
  i = 0
  while i < blocks.size()
    if i != bi + 1
      other = blocks[i][:instructions]
      j = 0
      while j < other.size()
        ins = other[j]
        wire_mark_used_temps(ins, targets, used)
        j += 1
    i += 1
  return nil if used.size() != 0
  if n == 10
    return nil if bi == 0 || head.size() != 3 || bi + 2 >= blocks.size()
    return nil if wire_get(edge, :else_label) != blocks[bi + 2][:label]
    cfg = build_cfg(f)
    return nil if cfg[:preds][bi] != [bi - 1, bi + 1] || cfg[:preds][bi + 2] != [bi]
    pre = blocks[bi - 1][:instructions]
    return nil if pre.size() == 0 || wire_kind(pre[pre.size() - 1]) != :br
    product = next_temp(f)
    plus = next_temp(f)
    block[:instructions] = [
      code[0], seed, wire_make_mul_i64(input, coeff[0], product), wire_make_add_i64(product, coeff[1], plus),
      wire_make_xor_i64(plus, bias, output), set_state, index, add, advance, code[n - 2], code[n - 1]
    ]
    return wire_mask_at_exit(f, pre, blocks[bi + 2][:instructions], iv, state, limit, coeff[2], bias)
  params = [input, first, limit, coeff[0], coeff[1], coeff[2]]
  jump = wire_make_call_direct_i64(nil, params, nil, nil, "w_iterate_affine_i64", nil, nil, output)
  block[:instructions] = [code[0], seed, jump, set_state, wire_make_store_i64(iv, limit), code[n - 2], code[n - 1]]
  nil

# Match the shape handled by Cinder's sparse membership test. A dense
# switch can use an indexed loop that still needs a constant latch mask.
-> wire_sparse_word_switch?(ins)
  cases = wire_get(ins, :cases)
  n = wire_sequence_size(cases)
  return false if wire_get(ins, :is_symbol) || n < 4 || n > 12
  low = 64
  high = 0
  i = 0
  while i < n
    entry = wire_sequence_get(cases, i)
    return false if entry[:string_id] != nil
    key = entry[:value].to_i()
    return false if key < 0 || key > 63
    low = key if key < low
    high = key if key > high
    i += 1
  high - low + 1 >= 4 * n

# A value whose high bits no longer match the source can only feed raw
# low-bit operations or an extraction entirely inside the known bits.
# For each such temporary track the mask of bits that are still correct.
-> wire_low_bits_safe?(blocks, bi, latch, state, mask, update)
  known = {}
  partial = {}
  unsafe = {}
  i = bi + 1
  while i <= latch
    code = blocks[i][:instructions]
    j = 0
    while j < code.size()
      ins = code[j]
      j += 1
      op = wire_kind(ins)
      temp = wire_get(ins, :temp)
      if op == :load_i64 && wire_get(ins, :ptr) == state
        known[temp] = mask
        partial[temp] = true
      elsif op in (:mul_i64 :add_i64 :sub_i64 :and_i64 :xor_i64 :or_i64 :ashr_i64 :lshr_i64)
        a = known[wire_get(ins, :lhs)]
        rhs = wire_get(ins, :rhs)
        b = known[rhs]
        next if a == nil && b == nil
        bits = a == nil ? b : a
        bits = bits & b if b != nil
        if op == :ashr_i64 || op == :lshr_i64
          return false if b != nil || rhs.starts_with?("%") || rhs.to_i().to_s() != rhs
          shift = rhs.to_i()
          return false if shift < 0 || shift >= 64
          bits = bits >> shift
        elsif op == :and_i64 && !rhs.starts_with?("%") && rhs.to_i().to_s() == rhs
          next if (rhs.to_i() & bits) == rhs.to_i()
        known[temp] = bits
        partial[temp] = true
      else
        return false if !(op in (:br :cond_br :switch_i64 :scope_push :scope_pop :load_i64 :store_i64 :icmp_i64 :small_array_get_inline))
        return false if op == :switch_i64 && wire_target[:cinder_arm64] && !wire_sparse_word_switch?(ins)
        if op == :store_i64 && wire_get(ins, :ptr) == state
          return false if i != latch || j - 1 != update
        wire_mark_used_temps(ins, partial, unsafe)
        return false if unsafe.size() > 0
    i += 1
  # Check the final AND really recovers all the required bits. Also
  # reject any use outside the loop, e.g. a return of a body temporary.
  code = blocks[latch][:instructions]
  return false if known[wire_get(code[update - 1], :lhs)] != mask
  i = 0
  while i < blocks.size()
    if i <= bi || i > latch
      other = blocks[i][:instructions]
      j = 0
      while j < other.size()
        wire_mark_used_temps(other[j], partial, unsafe)
        j += 1
    i += 1
  unsafe.size() == 0

# Defer an AND on a loop-carried local across pure arithmetic, table
# indexing and forward-only branches. The original slot still receives
# the complete, unmodified seed if the loop does not run.
-> wire_defer_low_mask(f, bi)
  blocks = f[:blocks]
  head = blocks[bi][:instructions]
  return nil if bi == 0 || head.size() != 3 || wire_kind(head[0]) != :load_i64 || wire_kind(head[1]) != :icmp_i64
  cmp = head[1]
  edge = head[2]
  return nil if wire_get(cmp, :pred) != "slt" || wire_get(cmp, :lhs) != wire_get(head[0], :temp)
  return nil if wire_get(cmp, :rhs) == wire_get(head[0], :temp)
  return nil if wire_kind(edge) != :cond_br || wire_get(edge, :cond) != wire_get(cmp, :temp)
  return nil if wire_get(edge, :then_label) != blocks[bi + 1][:label]
  after = bi + 2
  while after < blocks.size() && after <= bi + 24 && blocks[after][:label] != wire_get(edge, :else_label)
    after += 1
  return nil if after >= blocks.size() || after > bi + 24
  latch = after - 1
  code = blocks[latch][:instructions]
  n = code.size()
  return nil if n < 8 || wire_kind(code[n - 1]) != :br || wire_get(code[n - 1], :label) != blocks[bi][:label]
  update = n - 6
  store = code[update]
  cut = code[update - 1]
  return nil if wire_kind(store) != :store_i64 || wire_kind(cut) != :and_i64 || wire_get(store, :value) != wire_get(cut, :temp)
  state = wire_get(store, :ptr)
  iv = wire_get(head[0], :ptr)
  return nil if !state.starts_with?("%vs.") || !iv.starts_with?("%vs.") || state == iv
  lit = wire_get(cut, :rhs)
  return nil if lit.starts_with?("%") || lit.to_i().to_s() != lit
  mask = lit.to_i()
  return nil if mask <= 0 || (mask & (mask + 1)) != 0
  pre = blocks[bi - 1][:instructions]
  return nil if pre.size() == 0 || wire_kind(pre[pre.size() - 1]) != :br
  cfg = build_cfg(f)
  return nil if cfg[:preds][bi] != [bi - 1, latch] || cfg[:preds][after] != [bi]
  i = bi + 1
  while i <= latch
    preds = cfg[:preds][i]
    j = 0
    while j < preds.size()
      return nil if preds[j] < bi || preds[j] >= i
      j += 1
    if i != latch
      succs = cfg[:succs][i]
      j = 0
      while j < succs.size()
        return nil if succs[j] <= i || succs[j] > latch
        j += 1
    i += 1
  info = wire_collect_fn_escape_and_setjmp(f)
  return nil if info[:has_setjmp] || info[:escaped][state] || info[:escaped][iv]
  return nil if !wire_low_bits_safe?(blocks, bi, latch, state, mask, update)
  code[update] = wire_make_store_i64(state, wire_get(cut, :lhs))
  wire_mask_at_exit(f, pre, blocks[after][:instructions], iv, state, wire_get(cmp, :rhs), lit, nil)

# For a final XOR, undo it, clear the high bits and reapply it.
# Choosing the all-ones mask on zero trips preserves the original seed.
-> wire_mask_at_exit(f, pre, finish, iv, state, limit, lit, bias)
  first = next_temp(f)
  entered = next_temp(f)
  selected = next_temp(f)
  raw = next_temp(f)
  value = next_temp(f)
  branch = pre.pop()
  pre.push(wire_make_load_i64(iv, first))
  pre.push(wire_make_icmp_i64(first, "slt", limit, entered))
  pre.push(wire_make_select_i64(entered, "-1", selected, lit))
  pre.push(branch)
  finish.unshift(wire_make_store_i64(state, value))
  if bias == nil
    finish.unshift(wire_make_and_i64(raw, selected, value))
  else
    unmixed = next_temp(f)
    masked = next_temp(f)
    finish.unshift(wire_make_xor_i64(masked, bias, value))
    finish.unshift(wire_make_and_i64(unmixed, selected, masked))
    finish.unshift(wire_make_xor_i64(raw, bias, unmixed))
  finish.unshift(wire_make_load_i64(state, raw))
  nil

# A deterministic floating recurrence with a periodic input may settle
# into an exact cycle. Compare the complete IEEE bit pattern one period
# apart (including signed zeros). Skip only whole periods. The original
# WIRE computes every term up to convergence and the final partial period,
# preserving its fused or separate rounding and never using a tolerance.
-> wire_skip_stable_periods(f, bi)
  blocks = f[:blocks]
  header = blocks[bi]
  head = header[:instructions]
  body = blocks[bi + 1][:instructions]
  n = body.size()
  return nil if bi == 0 || !(n in (11 12)) || head.size() != 3
  return nil if wire_kind(body[n - 5]) != :store_double || wire_kind(body[n - 3]) != :store_i64
  return nil if wire_kind(body[0]) != :scope_push || wire_kind(body[n - 2]) != :scope_pop
  return nil if wire_kind(body[n - 1]) != :br || wire_get(body[n - 1], :label) != header[:label]
  cmp = head[1]
  edge = head[2]
  return nil if wire_kind(head[0]) != :load_i64 || wire_kind(cmp) != :icmp_i64 || wire_get(cmp, :pred) != "slt"
  return nil if wire_get(cmp, :lhs) != wire_get(head[0], :temp) || wire_kind(edge) != :cond_br || wire_get(edge, :cond) != wire_get(cmp, :temp)
  return nil if wire_get(edge, :then_label) != blocks[bi + 1][:label] || wire_get(edge, :else_label) == blocks[bi + 1][:label]
  iv = wire_get(head[0], :ptr)
  state = wire_get(body[n - 5], :ptr)
  return nil if state == iv || !state.starts_with?("%vs.") || !iv.starts_with?("%vs.")
  return nil if wire_get(body[n - 3], :ptr) != iv
  # Pure floating point operations and one masked conversion are the
  # entire body. Never remove stores, exceptions or calls to user code.
  index = nil
  mask = nil
  loaded = false
  i = 1
  while i < n - 5
    ins = body[i]
    k = wire_kind(ins)
    if k == :load_i64
      return nil if index != nil || wire_get(ins, :ptr) != iv
      index = wire_get(ins, :temp)
    elsif k == :load_double
      return nil if loaded || wire_get(ins, :ptr) != state
      loaded = true
    elsif k == :and_i64
      return nil if mask != nil || index == nil || wire_get(ins, :lhs) != index
      mask = wire_get(ins, :rhs)
      return nil if mask.starts_with?("%") || mask.to_i().to_s() != mask
      width = mask.to_i()
      return nil if width < 15 || width > 1048575 || (width & (width + 1)) != 0
    elsif k == :sitofp_i64_f64
      return nil if wire_kind(body[i - 1]) != :and_i64 || wire_get(ins, :value) != wire_get(body[i - 1], :temp)
    elsif !(k in (:fmuladd_f64 :fma_f64 :fmul_f64 :fadd_f64 :fsub_f64))
      return nil
    i += 1
  return nil if !loaded || index == nil || mask == nil
  step = body[n - 4]
  return nil if wire_kind(step) != :add_i64 || wire_get(step, :lhs) != index || wire_get(step, :rhs) != "1"
  following = wire_get(step, :temp)
  return nil if wire_get(body[n - 3], :value) != following
  pre = blocks[bi - 1][:instructions]
  return nil if pre.size() == 0 || wire_kind(pre[pre.size() - 1]) != :br
  cfg = build_cfg(f)
  return nil if cfg[:preds][bi] != [bi - 1, bi + 1] || cfg[:preds][bi + 1] != [bi]
  info = wire_collect_fn_escape_and_setjmp(f)
  return nil if info[:has_setjmp] || info[:escaped][iv] || info[:escaped][state]
  prev = next_temp(f)
  initial = next_temp(f)
  bits = next_temp(f)
  first = next_temp(f)
  phase = next_temp(f)
  blocks[0][:instructions].unshift(wire_make_alloca_i64(prev))
  entry = pre.pop()
  pre.push(wire_make_load_double(state, initial))
  pre.push(wire_make_bitcast_f64_i64(bits, initial))
  pre.push(wire_make_store_i64(prev, bits))
  pre.push(wire_make_load_i64(iv, first))
  pre.push(wire_make_and_i64(first, mask, phase))
  pre.push(entry)
  check = next_label(f, "period.check")
  at = next_temp(f)
  boundary = next_temp(f)
  body.pop()
  body.push(wire_make_and_i64(following, mask, at))
  body.push(wire_make_icmp_i64(at, "eq", phase, boundary))
  body.push(wire_make_cond_br(boundary, header[:label], nil, check))
  start_block(f, check)
  prior = next_temp(f)
  now = next_temp(f)
  same = next_temp(f)
  remaining = next_temp(f)
  tail = next_temp(f)
  resume = next_temp(f)
  chosen = next_temp(f)
  limit = wire_get(cmp, :rhs)
  emit_wire_load_i64(f, prev, prior)
  emit_wire_bitcast_f64_i64(f, now, wire_get(body[n - 5], :value))
  emit_wire_store_i64(f, prev, now)
  emit_wire_icmp_i64(f, prior, "eq", now, same)
  emit_wire_sub_i64(f, limit, following, remaining)
  emit_wire_and_i64(f, remaining, mask, tail)
  emit_wire_sub_i64(f, limit, tail, resume)
  emit_wire_select_i64(f, same, following, chosen, resume)
  emit_wire_store_i64(f, iv, chosen)
  emit_wire_br(f, header[:label], nil, nil)
  nil

# In a positive-integer descent, an even x takes exactly ctz(x)
# consecutive halving steps before it can reach 1 or the odd arm.
# Charge the extra steps to the counter without changing the odd arm.
-> wire_group_halvings(f, bi)
  blocks = f[:blocks]
  return nil if bi + 4 >= blocks.size()
  head = blocks[bi][:instructions]
  return nil if head.size() != 3 || wire_kind(head[1]) != :icmp_i64 || wire_get(head[1], :pred) != "sgt"
  return nil if wire_kind(head[0]) != :load_i64 || wire_get(head[1], :lhs) != wire_get(head[0], :temp) || wire_get(head[1], :rhs) != "1"
  return nil if wire_kind(head[2]) != :cond_br || wire_get(head[2], :cond) != wire_get(head[1], :temp)
  return nil if wire_get(head[2], :then_label) != blocks[bi + 1][:label]
  state = wire_get(head[0], :ptr)
  test = blocks[bi + 1][:instructions]
  return nil if test.size() != 5 || wire_kind(test[0]) != :scope_push || wire_kind(test[1]) != :load_i64 || wire_get(test[1], :ptr) != state
  return nil if wire_kind(test[2]) != :and_i64 || wire_get(test[2], :lhs) != wire_get(test[1], :temp) || wire_get(test[2], :rhs) != "1"
  return nil if wire_kind(test[3]) != :icmp_i64 || wire_get(test[3], :pred) != "eq" || wire_get(test[3], :rhs) != "0" || wire_get(test[3], :lhs) != wire_get(test[2], :temp)
  return nil if wire_kind(test[4]) != :cond_br || wire_get(test[4], :cond) != wire_get(test[3], :temp)
  return nil if wire_get(test[4], :then_label) != blocks[bi + 2][:label] || wire_get(test[4], :else_label) != blocks[bi + 3][:label]
  even = blocks[bi + 2][:instructions]
  return nil if even.size() != 6 || wire_kind(even[0]) != :scope_push || wire_kind(even[4]) != :scope_pop
  return nil if wire_kind(even[1]) != :load_i64 || wire_get(even[1], :ptr) != state
  shift = even[2]
  return nil if wire_kind(shift) != :ashr_i64 || wire_get(shift, :lhs) != wire_get(even[1], :temp) || wire_get(shift, :rhs) != "1"
  return nil if wire_kind(even[3]) != :store_i64 || wire_get(even[3], :ptr) != state || wire_get(even[3], :value) != wire_get(shift, :temp)
  return nil if wire_kind(even[5]) != :br || wire_get(even[5], :label) != blocks[bi + 4][:label]
  tail = blocks[bi + 4][:instructions]
  return nil if tail.size() != 5 || wire_kind(tail[0]) != :load_i64 || wire_kind(tail[1]) != :add_i64
  counter = wire_get(tail[0], :ptr)
  return nil if counter == state || !counter.starts_with?("%vs.") || !state.starts_with?("%vs.")
  return nil if wire_get(tail[1], :lhs) != wire_get(tail[0], :temp) || wire_get(tail[1], :rhs) != "1"
  return nil if wire_kind(tail[2]) != :store_i64 || wire_get(tail[2], :ptr) != counter || wire_get(tail[2], :value) != wire_get(tail[1], :temp)
  return nil if wire_kind(tail[3]) != :scope_pop || wire_kind(tail[4]) != :br || wire_get(tail[4], :label) != blocks[bi][:label]
  cfg = build_cfg(f)
  return nil if cfg[:preds][bi + 1] != [bi] || cfg[:preds][bi + 2] != [bi + 1]
  info = wire_collect_fn_escape_and_setjmp(f)
  return nil if info[:has_setjmp] || info[:escaped][state] || info[:escaped][counter]
  steps = next_temp(f)
  extra = next_temp(f)
  old = next_temp(f)
  updated = next_temp(f)
  jump = wire_make_ashr_i64(wire_get(shift, :lhs), steps, wire_get(shift, :temp))
  blocks[bi + 2][:instructions] = [
    even[0], even[1], wire_make_cttz_i64(steps, wire_get(shift, :lhs)), jump, even[3],
    wire_make_load_i64(counter, old), wire_make_sub_i64(steps, "1", extra),
    wire_make_add_i64(old, extra, updated), wire_make_store_i64(counter, updated), even[4], even[5]
  ]
  nil
