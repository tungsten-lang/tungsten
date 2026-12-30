# Shared ARM64 leaf entries. A general JitCompiler result can contain arbitrary
# object addresses, direct callees and patch sites. Never publish one here.
# This emitter has no calls, safepoints, mutable instructions or embedded JS
# pointers. It can only load the current function's bindings and arguments.
# Every guard precedes the first store, so JSR_SLOW can restart the call.
in JS

# Process-local only. Compare the full source, not the URL or a short hash.
# Keep at most four scripts, 16 MiB total, 128 entries per script. Eviction
# drops lookup metadata. Like other JIT entries, instructions live in the
# process slab and remain executable by functions from an evicted script.
JIT_SHARED_SCRIPTS = []
JIT_SHARED_LOCK = [Mutex.new]
JIT_SHARED_STATS = [0, 0]   # emitted, reused
JIT_SHARED_BYTES = 16777216
JIT_SHARED_ABI = 2
JIT_FEEDBACK_IVAR = 25

# Operands 0..3 are argument registers. Other operands come from f or
# Code.jit_feedback.bindings: [input shape, output shape, prototype epoch, ...values].
JL_CAPTURE = 4
JL_GLOBAL = 5
JL_LITERAL = 6

-> jit_plain_prototypes?(p, key)
  while p != nil
    return false if !p.is_a?(JS:Object) && p != js_realm().object_proto
    return false if !js_is_proto?(p) || p.shape.slot_of(key) >= 0
    p = p.shape.proto
  true

# An unrelated prototype write also advances the epoch. Revalidate the
# whole transition in the calling realm before updating its guard. The
# call which missed still runs in tier 0.
-> jit_refresh_transition?(slots)
  return false if slots[1] == nil || slots[2] == JS_EPOCH[0]
  root = slots[0]
  sh = slots[1]
  while sh != root
    return false if !jit_plain_prototypes?(root.proto, sh.key)
    sh = sh.parent
  slots[2] = JS_EPOCH[0]
  true

+ JitLeaf
  ro :ops, :slots, :kind, :field

  -> new
    @ops = []
    @slots = [nil, nil, nil]
    @kind = :read
    @field = 0

  # Re-resolve against this analysis, even on a hit. Never copy a binding,
  # a shape transition or an inline cache from the previous realm.
  -> operand(jf, e)
    value = nil
    if e.kind == :ident && e.x.is_a?(JaRef)
      b = e.x.binding
      return false if b == nil
      if b.kind == :param && b.scope == jf.scope
        i = 0
        while i < jf.params.size && jf.params[i] != b
          i += 1
        return false if i >= jf.params.size
        op = i
      elsif @kind != :init && b.kind == :param && jf.single == b
        op = JL_CAPTURE
      elsif @kind != :init && (b.kind == :lexical || (b.kind == :global && js_global_vars().has_key?(b.name)))
        # A declared global cannot later be shadowed by a script let.
        # Only the writable data-cell representation has a fast value.
        value = wk_cell(b)
        return false if jsr_is_notplain(wvalue_bits(value.fast) ## i64) != 0
        op = JL_GLOBAL
      else
        return false
    elsif e.kind == :string || e.kind == :num
      value = e.kind == :string ? e.str : e.a
      op = JL_LITERAL
    else
      return false
    @ops.push(op)
    @slots.push(value)
    true

  # Fold in the plan, never in the source tree. Only a numeric literal
  # or the very binding initialized by the sole preceding declaration
  # can supply a value. A parameter, global or observed property cannot.
  -> number(e, local, init)
    return e.a if e.kind == :num
    return init if local != nil && e.kind == :ident && e.x.is_a?(JaRef) && e.x.binding == local
    nil

  -> link_read(jf, e, args, local = nil, init = nil)
    return false if e == nil
    while e.kind == :cond && (e.a.kind == :true || e.a.kind == :false)
      e = e.a.kind == :true ? e.b : e.c
    v = number(e, local, init)
    if e.kind == :binary && e.str == "+"
      left = number(e.a, local, init)
      right = number(e.b, local, init)
      # Use exactly the binary64 addition the interpreter uses, with
      # no reassociation, implicit conversion or user code.
      v = js_add(left, right) if left != nil && right != nil
    if v != nil
      @kind = :number
      @ops.push(wvalue_bits(v) ## i64)
      @slots = nil
      return true
    return false if local != nil
    if e.kind == :binary && e.str == "+"
      @kind = :add
      return operand(jf, e.a) && operand(jf, e.b)
    if e.kind == :member && !e.has?(F_COMPUTED) && !e.has?(F_OPTIONAL) && e.b.kind == :ident
      return false if args == nil || !operand(jf, e.a) || @ops[0] >= 4
      obj = args[@ops[0]]
      return false if !obj.is_a?(JS:Object)
      sh = obj.shape
      return false if sh.dict || sh.ibase != OBJ_IBASE || sh.inline != OBJ_INLINE
      d = sh.definition(e.b.str)
      return false if d == nil || (d.kattrs & ATTR_ACCESSOR) != 0 || d.count > OBJ_INLINE
      @kind = :get
      @slots[0] = sh
      @field = d.count - 1
      return true
    operand(jf, e)

  # Base constructors whose entire body initializes distinct inline fields
  # from parameters and literals. An inherited property (including a setter)
  # or an exotic prototype requires the ordinary compiler.
  -> link_init(jf, root, body)
    return false if !root.is_a?(JS:Shape) || root.dict || root.nonext || root.count != 0 || root.inline != OBJ_INLINE || root.ibase != OBJ_IBASE
    return false if body.size == 0 || body.size > OBJ_INLINE
    @kind = :init
    sh = root
    i = 0
    while i < body.size
      st = body[i]
      return false if st.kind != :expr_stmt || st.a.kind != :assign || st.a.str != "="
      m = st.a.a
      return false if m.kind != :member || m.a.kind != :this || m.has?(F_COMPUTED) || m.b.kind != :ident
      key = m.b.str
      return false if sh.slot_of(key) >= 0 || !operand(jf, st.a.b)
      return false if !jit_plain_prototypes?(root.proto, key)
      sh = sh.add(key, ATTR_DEFAULT)
      i += 1
    @slots[0] = root
    @slots[1] = sh
    @slots[2] = JS_EPOCH[0]
    @slots.push(JS_EPOCH)
    true

  -> link(jf, args)
    return false if !jf.simple || jf.params.size > 4 || jf.scope.has_env? || jf.spec || jf.mod_rec != nil || jf.field_init
    i = 0
    while i < jf.params.size
      return false if jf.params[i].lidx != i
      i += 1
    n = jf.node
    if jf.class_ctor
      return !jf.derived && link_init(jf, jf.code.ctor_rsh, n.b)
    return link_read(jf, n.b, args) if jf.arrow && n.has?(F_EXPR_BODY)
    if n.b.size == 1 && n.b[0].kind == :return
      return link_read(jf, n.b[0].a, args)
    return false if n.b.size != 2 || n.b[0].kind != :var_decl || n.b[1].kind != :return
    st = n.b[0]
    return false if st.list.size != 1 || (st.str != "let" && st.str != "const" && st.str != "var")
    d = st.list[0]
    return false if d.a.kind != :ident || !d.a.x.is_a?(JaRef) || d.b == nil || d.b.kind != :num
    b = d.a.x.binding
    return false if b == nil || b.scope.func != jf || b.writes != 1 || b.captured || b.early_read || b.tdz
    return false if b.kind != :let && b.kind != :const && b.kind != :var
    link_read(jf, n.b[1].a, args, b, d.b.a)

  # x0 = f, x1 = this, x2 = unboxed argc, x3..x6 = a0..a3.
  # WObjects have an 8-byte header and pointer tag 4. x8 addresses
  # the private, unshifted WValue array's slots throughout the leaf.
  -> load(a, i, rd, slow)
    op = @ops[i]
    if op < 4
      a.mov_r(rd, R_X3 + op)
    elsif op == JL_CAPTURE
      a.ldr_x(rd, R_X0, 4 + 3 * 8)
    else
      a.ldr_x(rd, R_X8, (3 + i) * 8)
      if op == JL_GLOBAL
        a.ldr_x(rd, rd, 4)   # GlobalCell.fast
        a.cmp_i(rd, 3)
        a.b_cond(CC_EQ, slow)
    nil

  -> emit(nparams)
    a = JS:A64.new(64)
    if @kind == :number
      # No used parameters, cell loads, fallback or mutable bindings.
      # Argument evaluation remains the caller's responsibility.
      a.mov_imm64(R_X0, @ops[0])
      a.ret
      fp = a.finalize
      a.release
      return fp
    slow = a.new_label
    if nparams > 0
      a.cmp_i(R_X2, nparams)
      a.b_cond(CC_LO, slow)
    a.ldr_x(R_X8, R_X0, 4 + 2 * 8)    # f.code
    a.ldr_x(R_X8, R_X8, 4 + JIT_FEEDBACK_IVAR * 8)
    a.ldr_x(R_X8, R_X8, 4)            # feedback.bindings
    a.and_x_ptr47(R_X8, R_X8)
    a.ldr_x(R_X8, R_X8, 16)
    if @kind == :init || @kind == :get
      if @kind == :get
        load(a, 0, R_X1, slow)
      a.sub_i(R_X9, R_X1, 4)
      a.tst_wobj_bad(R_X9)
      a.b_cond(CC_NE, slow)
      a.cbz_x(R_X9, slow)
      a.ldrb(R_X10, R_X9, 4)
      a.cmp_i(R_X10, KIND_OBJECT)
      a.b_cond(CC_NE, slow)
      a.ldr_x(R_X10, R_X9, 8)
      a.ldr_x(R_X11, R_X8, 0)
      a.cmp_r(R_X10, R_X11)
      a.b_cond(CC_NE, slow)
      if @kind == :get
        a.ldr_x(R_X0, R_X9, 8 + (OBJ_IBASE + @field) * 8)
      else
        # The epoch counter is process-wide. Its expected value belongs
        # to the new realm's transition, never to the shared entry.
        a.ldr_x(R_X10, R_X8, (3 + @ops.size) * 8)
        a.and_x_ptr47(R_X10, R_X10)
        a.ldr_x(R_X10, R_X10, 16)
        a.ldr_x(R_X10, R_X10, 0)
        a.ldr_x(R_X11, R_X8, 16)
        a.and_x_lowmask(R_X11, R_X11, 48)
        a.cmp_r(R_X10, R_X11)
        a.b_cond(CC_NE, slow)
        i = 0
        while i < @ops.size
          load(a, i, R_X10, slow)
          a.str_x(R_X10, R_X9, 8 + (OBJ_IBASE + i) * 8)
          i += 1
        a.ldr_x(R_X10, R_X8, 8)
        a.str_x(R_X10, R_X9, 8)
        a.movz_x(R_X0, 0)
    elsif @kind == :add
      a.mov_imm64(R_X11, 281474976710656)
      a.mov_imm64(R_X12, -4503599627370495)
      i = 0
      while i < 2
        load(a, i, R_X9, slow)
        a.sub_r(R_X9, R_X9, R_X11)
        a.cmp_r(R_X9, R_X12)
        a.b_cond(CC_HS, slow)
        a.fmov_d_x(i, R_X9)
        i += 1
      a.fadd_d(R_D0, R_D0, R_D1)
      a.fcmp_d(R_D0, R_D0)
      a.b_cond(CC_VS, slow)    # canonicalize NaN on the ordinary path
      a.fmov_x_d(R_X0, R_D0)
      a.add_r(R_X0, R_X0, R_X11)
    else
      load(a, 0, R_X0, slow)
    a.ret
    a.bind(slow)
    a.movz_x(R_X0, 6)
    a.ret
    fp = a.finalize
    a.release
    fp

-> jit_shared_sites(partition, src)
  size = src.size
  i = 0
  while i < JIT_SHARED_SCRIPTS.size
    s = JIT_SHARED_SCRIPTS[i]
    if s[0] == partition && s[1] == src
      # Use the current immutable string so the remaining functions
      # of this script take String equality's pointer fast path.
      s[1] = src
      if i + 1 < JIT_SHARED_SCRIPTS.size
        JIT_SHARED_SCRIPTS.delete_at(i)
        JIT_SHARED_SCRIPTS.push(s)
      return s[2]
    size += s[1].size
    i += 1
  while size > JIT_SHARED_BYTES || JIT_SHARED_SCRIPTS.size >= 4
    oldest = JIT_SHARED_SCRIPTS.shift
    size -= oldest[1].size
  sites = {}
  JIT_SHARED_SCRIPTS.push([partition, src, sites])
  sites

-> jit_install_shared(code, jf, args, start)
  # A synthetic coroutine helper runs with the async function as x0.
  # Its Code is not the Code reached through x0.
  return false if !JS_NATIVE_HEAP || !JS_GC_ON[0] || JS_TRACE_ON[0] || code.realm != JS_REALM[0]
  return false if jf.code != code || code.entry != 0
  partition = code.realm.jit_cache_partition
  return false if !partition.is_a?(String) || partition.size == 0 || partition.size > 1024
  an = jf.analysis
  return false if an == nil || an.eval_mode || an.src == nil || an.src.size > JIT_SHARED_BYTES || !an.classic_script
  n = jf.node
  if !jf.class_ctor && !(jf.arrow && n.has?(F_EXPR_BODY))
    return false if n.b.size == 0 || n.b.size > 2 || n.b.last.kind != :return
  plan = JS:JitLeaf.new
  return false if !plan.link(jf, args)
  # Include every instruction choice, even when the same source has
  # different binding layouts, feature gates or property offsets.
  key = "[JIT_SHARED_ABI]/[jf.index]/[n.pos]/[n.fin]/[code.flags]/[JS_NON_SAFARI_FEATURES[0]]/[JS_UNSHIPPED_PROPOSALS[0]]/[WK_LAZY_BODIES[0]]/[jf.params.size]/[plan.kind]/[plan.field]/[plan.ops.join(",")]"
  fp = 0
  hit = false
  JIT_SHARED_LOCK[0].lock
  begin
    sites = jit_shared_sites(partition, an.src)
    entry = sites[key]
    if entry != nil
      fp = entry
      hit = true
      JIT_SHARED_STATS[1] += 1
    elsif sites.size < 128
      fp = plan.emit(jf.params.size)
      if fp != 0
        sites[key] = fp
        JIT_SHARED_STATS[0] += 1
  ensure
    JIT_SHARED_LOCK[0].unlock
  return false if fp == 0
  if plan.slots != nil
    feedback = jit_feedback_for(code)
    feedback.bindings = plan.slots
  code.jit_fp = fp
  # Never publish a patchable fast entry. Recompilation after guard
  # misses can replace this Code's entry but cannot patch another realm.
  code.jit_state = 1
  if JIT_DEBUG[0]
    event = hit ? "hit" : "emit"
    ccall("w_eputs", "\[js-jit] shared [event] [plan.kind]" + jit_debug_site(jf, n, start))
  true
