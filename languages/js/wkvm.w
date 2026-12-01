# tier0/wkvm — tier 0's register code: a function body compiled once into an i64[] of
# instructions over registers, run by one dispatch loop (wk_vm_run).
#
# Registers are the activation's own locals array: register i < jf.nlocals IS local i (a
# local read is no instruction at all), then the function's constants (copied in at entry),
# then temporaries. Everything else keeps tier 0's representation — environments, global
# cells, the walker's caches and helpers — so a construct the compiler does not handle is
# evaluated by the walker on the same activation (VM_EVAL / VM_EXEC), and the JIT's OSR sees
# the same locals. Semantics are the walker's: each instruction calls what the corresponding
# wk_* code calls, in the same order.
#
#   wk_vm_code(jf)        # the compiled body (WkCode), or false when tier 0 keeps walking it
#   wk_vm_run(c, act)     # run it; returns the function's result

# ---- opcodes (operands follow, one i64 word each) ----
VM_RETU = 0            # return undefined
VM_RET = 1             # r
VM_MOV = 2             # d s
VM_JMP = 3             # pc
VM_JT = 4              # r pc            jump when truthy
VM_JF = 5              # r pc            jump when falsy
VM_JNUL = 6            # r pc            jump when not undefined/null
VM_ADD = 10            # d a b
VM_SUB = 11            # d a b
VM_MUL = 12            # d a b
VM_LT = 13             # d a b
VM_GT = 14             # d a b
VM_LE = 15             # d a b
VM_GE = 16             # d a b
VM_SEQ = 17            # d a b
VM_SNE = 18            # d a b
VM_BIN = 19            # d a b code node      any other binary operator (wk_binop_code)
VM_JNLT = 20           # a b pc          jump unless a < b
VM_JNGT = 21           # a b pc
VM_JNLE = 22           # a b pc
VM_JNGE = 23           # a b pc
VM_JNSEQ = 24          # a b pc          jump unless a === b
VM_JNSNE = 25          # a b pc
VM_JSEQ = 26           # a b pc          jump when a === b (switch cases)
VM_NOT = 30            # d a
VM_NEG = 31            # d a
VM_PLUS = 32           # d a
VM_BITNOT = 33         # d a
VM_TONUM = 34          # d a
VM_INC = 35            # d a             d = ToNumeric(a) + 1
VM_DEC = 36            # d a
VM_TDZ = 40            # r ref           a dead-zone read: the general path throws
VM_ENVGET = 41         # d hops slot
VM_ENVGETT = 42        # d hops slot ref (dead-zone checked)
VM_ENVSET = 43         # hops slot s
VM_FEGET = 44          # d               the single captured value (act.fe)
VM_RREF = 45           # d ref           wk_read_ref_static
VM_WREF = 46           # ref s init      wk_write_ref_static
VM_IDENT = 47          # d node          wk_read_ident (globals, undefined)
VM_THIS = 48           # d node          wk_this
VM_GGET = 49           # d node          a global's value (wk_read_ident's global case)
VM_GETP = 50           # d o node        o.k (member node)
VM_GETE = 51           # d o i node      o[i]
VM_SETP = 52           # o v node        o.k = v (assign node)
VM_SETE = 53           # o k v node      o[k] = v (assign node)
VM_GETM = 54           # d o member call  o.k as a callee (poly-site profile of the call)
VM_CALL = 60           # d f this node argc a0 a1 a2 a3
VM_POS = 61            # node            act.pos = node (a call or new starts)
VM_EVAL = 70           # d node          the walker evaluates node
VM_EXEC = 71           # node brk cont   the walker runs statement node (signals handled)
VM_ENTER = 72          # scope           wk_scope_enter (dead-zone marks)
VM_LOOPI = 73          # node k exit     a for/while loop starts (OSR entry; counters ctr[k..k+2])
VM_LOOP = 74           # node k exit     an iteration starts (checks, OSR)
VM_LOOPD = 75          # (none)          a do-while iteration starts (checks)
VM_SWLIT = 76          # d node table    all-literal switch: table[case index] (last: no match)
VM_FORI = 77           # obj node k exit  a for-of starts: a plain array or string is iterated here
                       #                  (ctr[k] mode 1, 2, ctr[k+1] position); anything else
                       #                  through its iterator (mode 3, the record in obj,
                       #                  ctr[k+2] obj's register); 0: not iterating
VM_FORN = 78           # obj k dst exit   the next value into dst, or leave
VM_BIND = 79           # pat v decl      wk_bind (destructuring targets, for-of heads)
VM_TYPEOF = 37         # d a             typeof a
VM_GETPA = 55          # d o node        o.k's current value for a compound assignment or update node
VM_THISA = 63          # d               act.this (a function whose this is plain)
VM_NEW = 62            # d f node argc a0 a1 a2 a3   new f(...) (wk_new)
VM_OBJNEW = 90         # d               {} (literal)
VM_OBJDEF = 91         # o k v name      a data property of a literal (name: v gets k as its name)
VM_OBJSPR = 92         # o v             ...v in a literal
VM_ARRNEW = 93         # d               [] being built
VM_ARRPUT = 94         # a v             an element
VM_ARRHOLE = 95        # a               an elision
VM_ARRSPR = 96         # a v             ...v
VM_ARREND = 97         # a holes         the array is done (holey or not)
VM_TSTR = 98           # d v             a template substitution's string
VM_TPL = 99            # d node t0       the template's string (its strings, registers t0..)
VM_ITEND = 88          # k               a for-of left by break: its iterator is closed
VM_ITALL = 89          # (none)          a return inside for-of loops: open iterators are closed
VM_BOR = 80            # d a b           | & ^ << >> >>> / % with the int32 / number fast paths
VM_BAND = 81
VM_BXOR = 82
VM_SHL = 83
VM_SAR = 84
VM_SHR = 85
VM_DIV = 86
VM_MOD = 87

+ WkCode
  rw :code, :consts, :kbase, :nregs, :nodes, :nloops
  rw :pl, :sloppy_this, :enter_sc   # the direct entry (wk_vm_enter): param locals, or nil
  rw :meta                          # i64[WK_VM_META] (wk_vm_meta): what a run reads, as words
  rw :iters                         # a for-of runs here (iterators to close on a throw)
  -> new(@code, @consts, @kbase, @nregs, @nodes, @nloops)
    @iters = false
    @pl = nil
    @sloppy_this = false
    @enter_sc = false
    @meta = nil

# meta words: 0 code address, 1 registers, 2 byte offset of the constants' registers,
# 3 constants address (0: copy them one by one), 4 constants' bytes, 5 loop counter words,
# 6 parameter locals address, 7 parameters (wk_vm_entry_plan; else 0), 8 1 when a for-of
# may hold an iterator open (wk_vm_run closes them when the body throws). The arrays these
# address are never changed after compiling and live as long as the code.
WK_VM_META = 9

-> wk_vm_meta(c)
  c = c ## WkCode
  m = i64[WK_VM_META]
  m[0] = wk_vm_words(wvalue_bits(c.code) ## i64)
  m[1] = c.nregs
  m[2] = c.kbase * 8
  m[3] = c.consts.size > 0 ? wk_vm_base(wvalue_bits(c.consts) ## i64) : 0
  m[4] = c.consts.size * 8
  m[5] = c.nloops * 3
  pl = c.pl
  m[6] = pl == nil || pl.size == 0 ? 0 : wk_vm_words(wvalue_bits(pl) ## i64)
  m[7] = pl == nil ? 0 : pl.size
  m[8] = c.iters ? 1 : 0
  c.meta = m
  nil

WK_NIL_BITS = wvalue_bits(nil) ## i64

# Sets every element of an activation's locals to nil.
-> wk_clear_locals(l)
  b = wk_vm_base(wvalue_bits(l) ## i64)
  if b != 0 && WK_NIL_BITS == 0
    raw_memset(b, 0, l.size * 8)
    return nil
  i = 0
  while i < l.size
    l[i] = nil
    i += 1
  nil

# A call into a body with register code whose prologue is only the parameters' writes to
# their locals (simple parameters, no arguments object, own-name, new.target or this in an
# environment, one scope): wk_prologue + wk_body for it, without their general cases.
-> wk_vm_enter(c, jf, act, argc, a0, a1, a2, a3)
  c = c ## WkCode
  jf = jf ## JaFunc
  act = act ## WkAct
  act.this = js_sloppy_this(act.this) if c.sloppy_this
  wk_scope_enter(jf.scope, act) if c.enter_sc
  act.env_at_entry = act.env
  m = wk_vm_words(wvalue_bits(c.meta) ## i64)
  np = raw_load_u64(m, 56) ## i64
  if np > 0
    l = act.locals
    lb = wk_vm_base(wvalue_bits(l) ## i64)
    pp = raw_load_u64(m, 48) ## i64
    if lb != 0 && l.size >= raw_load_u64(m, 8)
      raw_store_u64(lb, raw_load_u64(pp, 0) << 3, wvalue_bits(argc > 0 ? a0 : nil) ## i64)
      raw_store_u64(lb, raw_load_u64(pp, 8) << 3, wvalue_bits(argc > 1 ? a1 : nil) ## i64) if np > 1
      raw_store_u64(lb, raw_load_u64(pp, 16) << 3, wvalue_bits(argc > 2 ? a2 : nil) ## i64) if np > 2
      raw_store_u64(lb, raw_load_u64(pp, 24) << 3, wvalue_bits(argc > 3 ? a3 : nil) ## i64) if np > 3
    else
      pl = c.pl
      l[pl[0]] = argc > 0 ? a0 : nil
      l[pl[1]] = argc > 1 ? a1 : nil if np > 1
      l[pl[2]] = argc > 2 ? a2 : nil if np > 2
      l[pl[3]] = argc > 3 ? a3 : nil if np > 3
  n = jf.node
  if n.d != false && !(jf.arrow && n.has?(F_EXPR_BODY))
    n.d = false if !wk_hoist_functions(n.b, act)
  wk_vm_run(c, act)

# The direct entry's facts for jf (wk_vm_enter), when its prologue allows one.
-> wk_vm_entry_plan(c, jf)
  c = c ## WkCode
  jf = jf ## JaFunc
  return nil if !jf.simple || jf.self_scope != nil || jf.self_binding != nil || jf.args_binding != nil || jf.nt_binding != nil || jf.fo_binding != nil
  return nil if jf.this_binding != nil && jf.this_binding.in_env?
  return nil if jf.body_scope != jf.scope || jf.params.size > 4 || jf.class_ctor
  pl = i64[jf.params.size]
  i = 0
  while i < jf.params.size
    b = jf.params[i] ## JaBinding
    return nil if b.global? || b.slot >= 0 || b.lidx < 0
    pl[i] = b.lidx
    i += 1
  c.sloppy_this = (jf.uses_this || jf.dynamic) && !jf.strict && !jf.arrow
  sc = jf.scope
  c.enter_sc = sc != nil && (sc.has_env? || sc.tdz_bindings != nil)
  c.pl = pl
  nil

WK_VM_ARITH = {4 => VM_DIV, 5 => VM_MOD, 14 => VM_BOR, 15 => VM_BAND, 16 => VM_BXOR, 17 => VM_SHL, 18 => VM_SAR, 19 => VM_SHR}

# ---- running ----

-> wk_vm_run(c, act)
  c = c ## WkCode
  act = act ## WkAct
  m = wk_vm_words(wvalue_bits(c.meta) ## i64)
  regs = act.locals
  sb = wk_vm_base(wvalue_bits(regs) ## i64)
  n = raw_load_u64(m, 8) ## i64
  if sb == 0 || regs.size < n
    while regs.size < n
      regs.push(nil)
    if wk_vm_base(wvalue_bits(regs) ## i64) == 0
      # (locals in some other storage: a plain copy, which raw register access can use)
      fresh = Array.new(regs.size, nil)
      i = 0
      while i < regs.size
        fresh[i] = regs[i]
        i += 1
      act.locals = fresh
      regs = fresh
    sb = wk_vm_base(wvalue_bits(regs) ## i64)
  kn = raw_load_u64(m, 32) ## i64
  if kn > 0
    kp = raw_load_u64(m, 24) ## i64
    if kp != 0
      raw_memcpy(sb + raw_load_u64(m, 16), kp, kn)
    else
      ks = c.consts
      kb = c.kbase
      i = 0
      while i < ks.size
        regs[kb + i] = ks[i]
        i += 1
  nl = raw_load_u64(m, 40) ## i64
  if nl == 0
    return wk_vm_loop(raw_load_u64(m, 0), regs, act, c.nodes, 0, 0)
  ctr = i64[nl]
  tp = wk_vm_words(wvalue_bits(ctr) ## i64)
  r = nil
  if raw_load_u64(m, 64) != 0
    begin
      r = wk_vm_loop(raw_load_u64(m, 0), regs, act, c.nodes, tp, nl)
    rescue ex
      # (IteratorClose for a throw completion: the open for-of iterators, innermost first)
      wk_vm_close_iters(tp, nl, act.locals, 1)
      raise ex
  else
    r = wk_vm_loop(raw_load_u64(m, 0), regs, act, c.nodes, tp, nl)
  # (the loop reads the counters through their address: they stay referenced until it is done)
  wk_vm_keep(ctr, nil)
  r

# Closes the iterators of the for-of loops still iterating (mode 3) in counters tp (nw
# words), innermost first; quiet: for a throw completion (return's errors are dropped).
-> wk_vm_close_iters(tp, nw, regs, quiet) (i64 i64 Array i64)
  k = nw - 3
  while k >= 0
    if raw_load_u64(tp, k << 3) == 3
      raw_store_u64(tp, k << 3, 0)
      rec = regs[raw_load_u64(tp, (k + 2) << 3)]
      if quiet != 0
        js_iter_close_quiet(rec)
      else
        js_iter_close(rec)
    k -= 3
  nil

-> wk_vm_keep(a, b)
  nil

# The address of element 0 of an i64[] (bits a): the VM reads its code and loop counters there.
fn wk_vm_words(a) (i64) i64
  ll <<~IR
    %p = and i64 %a, 140737488355312
    %q = inttoptr i64 %p to ptr
    %stp = getelementptr i8, ptr %q, i64 4
    %st32 = load i32, ptr %stp, align 4
    %st = sext i32 %st32 to i64
    %slp = getelementptr i8, ptr %q, i64 16
    %sl = load i64, ptr %slp, align 8
    %off = shl i64 %st, 3
    %r = add i64 %sl, %off
    ret i64 %r
  IR

# The address of element 0 of the locals array (bits a), or 0 unless it stores plain 8-byte
# values that may be written in place (what w_fast_idx_set's fast path checks). The VM reads
# and writes registers there: the array never grows while its activation runs (registers
# are allocated at entry; OSR code writes in place too, jit_run_osr_fp).
fn wk_vm_base(a) (i64) i64
  ll <<~IR
    %p = and i64 %a, 140737488355312
    %q = inttoptr i64 %p to ptr
    %fl = load i8, ptr %q, align 1
    %ebp = getelementptr i8, ptr %q, i64 1
    %eb = load i8, ptr %ebp, align 1
    %ebok = icmp eq i8 %eb, 65
    %fz = and i8 %fl, 32
    %fzok = icmp eq i8 %fz, 0
    %c = and i1 %ebok, %fzok
    br i1 %c, label %ok, label %out
  ok:
    %stp = getelementptr i8, ptr %q, i64 4
    %st32 = load i32, ptr %stp, align 4
    %st = sext i32 %st32 to i64
    %slp = getelementptr i8, ptr %q, i64 16
    %sl = load i64, ptr %slp, align 8
    %off = shl i64 %st, 3
    %r = add i64 %sl, %off
    ret i64 %r
  out:
    ret i64 0
  IR

# The same truthiness test as js_truthy, without a call for booleans and numbers.
-> wk_vm_truthy(v)
  return true if v == true
  return false if v == false || v == nil
  js_truthy(v)

# The number helpers below work on the bits with integer instructions only. A call-free leaf
# that keeps a double in a stack slot gets no frame of its own from the release backend and
# writes that slot into its caller's frame (jsr_flt and friends do), which corrupts the
# VM loop's spilled operands; these never spill a double.

# a OP b for two numbers' bits as true/false bits, OP one of VM_LT VM_GT VM_LE VM_GE VM_SEQ:
# IEEE order through a sign-magnitude flip of the bits, zeros equal, NaN unordered.
fn wk_vm_fcmp(op, a, b) (i64 i64 i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %y = sub i64 %b, 281474976710656
    %xa = and i64 %x, 9223372036854775807
    %ya = and i64 %y, 9223372036854775807
    %xn = icmp ugt i64 %xa, 9218868437227405312
    %yn = icmp ugt i64 %ya, 9218868437227405312
    %nan = or i1 %xn, %yn
    %xz = icmp eq i64 %xa, 0
    %yz = icmp eq i64 %ya, 0
    %x0 = select i1 %xz, i64 0, i64 %x
    %y0 = select i1 %yz, i64 0, i64 %y
    %xs = ashr i64 %x0, 63
    %ys = ashr i64 %y0, 63
    %xm = lshr i64 %xs, 1
    %ym = lshr i64 %ys, 1
    %kx = xor i64 %x0, %xm
    %ky = xor i64 %y0, %ym
    %lt1 = icmp slt i64 %kx, %ky
    %gt1 = icmp sgt i64 %kx, %ky
    %le1 = icmp sle i64 %kx, %ky
    %ge1 = icmp sge i64 %kx, %ky
    %eq1 = icmp eq i64 %kx, %ky
    %lt = zext i1 %lt1 to i64
    %gt = zext i1 %gt1 to i64
    %le = zext i1 %le1 to i64
    %ge = zext i1 %ge1 to i64
    %eq = zext i1 %eq1 to i64
    %is13 = icmp eq i64 %op, 13
    %is14 = icmp eq i64 %op, 14
    %is15 = icmp eq i64 %op, 15
    %is16 = icmp eq i64 %op, 16
    %c1 = select i1 %is16, i64 %ge, i64 %eq
    %c2 = select i1 %is15, i64 %le, i64 %c1
    %c3 = select i1 %is14, i64 %gt, i64 %c2
    %c4 = select i1 %is13, i64 %lt, i64 %c3
    %cn = icmp ne i64 %c4, 0
    %nn = xor i1 %nan, true
    %c = and i1 %cn, %nn
    %r = select i1 %c, i64 2, i64 1
    ret i64 %r
  IR

# ToInt32 of a number's bits (NaN and infinities give 0).
fn wk_vm_i32(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %eh = lshr i64 %x, 52
    %e = and i64 %eh, 2047
    %m0 = and i64 %x, 4503599627370495
    %m = or i64 %m0, 4503599627370496
    %sh = sub i64 %e, 1075
    %rsh = sub i64 0, %sh
    %shm = and i64 %sh, 63
    %rshm = and i64 %rsh, 63
    %vl = shl i64 %m, %shm
    %vr = lshr i64 %m, %rshm
    %left = icmp sge i64 %sh, 0
    %v1 = select i1 %left, i64 %vl, i64 %vr
    %big = icmp sge i64 %sh, 64
    %tiny = icmp sge i64 %rsh, 64
    %out = or i1 %big, %tiny
    %v2 = select i1 %out, i64 0, i64 %v1
    %neg = icmp slt i64 %x, 0
    %nv = sub i64 0, %v2
    %v = select i1 %neg, i64 %nv, i64 %v2
    %l = shl i64 %v, 32
    %r = ashr i64 %l, 32
    ret i64 %r
  IR

# A machine integer below 2^53 in magnitude as a number.
fn wk_vm_box(v) (i64) i64
  ll <<~IR
    %z = icmp eq i64 %v, 0
    %neg = icmp slt i64 %v, 0
    %nv = sub i64 0, %v
    %a = select i1 %neg, i64 %nv, i64 %v
    %lz = call i64 @llvm.ctlz.i64(i64 %a, i1 false)
    %e = sub i64 63, %lz
    %sh = sub i64 52, %e
    %shm = and i64 %sh, 63
    %m = shl i64 %a, %shm
    %mm = and i64 %m, 4503599627370495
    %ex = add i64 %e, 1023
    %eb = shl i64 %ex, 52
    %s = select i1 %neg, i64 -9223372036854775808, i64 0
    %b1 = or i64 %eb, %mm
    %b2 = or i64 %b1, %s
    %b = select i1 %z, i64 0, i64 %b2
    %r = add i64 %b, 281474976710656
    ret i64 %r
  IR

# a % b for two numbers' bits that are int32 integers with a >= 0 and b > 0 (the
# remainder is then the integer one, never -0), else JSR_NOI32.
fn wk_vm_int_mod(ab, bb) (i64 i64) i64
  x = wk_vm_i32(ab)
  y = wk_vm_i32(bb)
  if x >= 0 && y > 0 && wk_vm_box(x) == ab && wk_vm_box(y) == bb
    return wk_vm_box(x % y)
  1099511627776

# op (VM_BOR .. VM_SHR) on two numbers' bits through their int32 values.
fn wk_vm_int_op(op, ab, bb) (i64 i64 i64) i64
  x = wk_vm_i32(ab)
  y = wk_vm_i32(bb)
  if op == 80
    return wk_vm_box(x | y)
  if op == 81
    return wk_vm_box(x & y)
  if op == 82
    return wk_vm_box(x ^ y)
  n = y & 31
  if op == 83
    r = (x << n) & 4294967295
    if r >= 2147483648
      r = r - 4294967296
    return wk_vm_box(r)
  if op == 84
    return wk_vm_box(x >> n)
  wk_vm_box((x & 4294967295) >> n)

-> wk_vm_arith(op, a, b)
  return js_bitor(a, b) if op == VM_BOR
  return js_bitand(a, b) if op == VM_BAND
  return js_bitxor(a, b) if op == VM_BXOR
  return js_shl(a, b) if op == VM_SHL
  return js_sar(a, b) if op == VM_SAR
  return js_shr(a, b) if op == VM_SHR
  return js_div(a, b) if op == VM_DIV
  js_mod(a, b)

-> wk_vm_loop(cp, regs, act, nodes, tp, nw) (i64 Array WkAct Array i64 i64)
  sb = wk_vm_base(wvalue_bits(regs) ## i64)
  pc = 0 ## i64
  while true
    op = raw_load_u64(cp, pc << 3) ## i64
    if op == VM_MOV
      raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3))
      pc += 3
    elsif op == VM_ADD
      ab = raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64
      bb = raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64
      if jsr_nn(ab, bb) != 0
        raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, jsr_fadd(ab, bb))
      else
        regs[raw_load_u64(cp, (pc + 1) << 3)] = js_add(wvalue_from_bits(ab), wvalue_from_bits(bb))
      pc += 4
    elsif op >= VM_JNLT && op <= VM_JNGE
      ab = raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64
      bb = raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64
      if jsr_nn(ab, bb) != 0
        if wk_vm_fcmp(op - VM_JNLT + VM_LT, ab, bb) == 2
          pc += 4
        else
          pc = raw_load_u64(cp, (pc + 3) << 3)
      elsif wk_vm_cmp(op - VM_JNLT + VM_LT, wvalue_from_bits(ab), wvalue_from_bits(bb)) == true
        pc += 4
      else
        pc = raw_load_u64(cp, (pc + 3) << 3)
    elsif op == VM_LOOP
      k = raw_load_u64(cp, (pc + 2) << 3)
      it = raw_load_u64(tp, (k + 2) << 3)
      if it == raw_load_u64(tp, (k + 1) << 3) || (it & 255) == 255
        pc = wk_vm_loop_head(cp, pc, act, nodes, tp)
        return act.rv if pc < 0
      else
        raw_store_u64(tp, (k + 2) << 3, it + 1)
        pc += 4
    elsif op == VM_JMP
      pc = raw_load_u64(cp, (pc + 1) << 3)
    elsif op == VM_INC || op == VM_DEC
      ab = raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64
      if jsr_num(ab) != 0
        if op == VM_INC
          raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, jsr_fadd(ab, WK_VM_ONE[0]))
        else
          raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, jsr_fsub(ab, WK_VM_ONE[0]))
      else
        regs[raw_load_u64(cp, (pc + 1) << 3)] = js_inc(js_tonumeric(wvalue_from_bits(ab)), op == VM_INC)
      pc += 3
    elsif op == VM_SUB || op == VM_MUL
      ab = raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64
      bb = raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64
      if jsr_nn(ab, bb) != 0
        if op == VM_SUB
          raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, jsr_fsub(ab, bb))
        else
          raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, jsr_fmul(ab, bb))
      elsif op == VM_SUB
        regs[raw_load_u64(cp, (pc + 1) << 3)] = js_sub(wvalue_from_bits(ab), wvalue_from_bits(bb))
      else
        regs[raw_load_u64(cp, (pc + 1) << 3)] = js_mul(wvalue_from_bits(ab), wvalue_from_bits(bb))
      pc += 4
    elsif op >= VM_BOR && op <= VM_MOD
      ab = raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64
      bb = raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64
      r = JSR_NOI32 ## i64
      if jsr_nn(ab, bb) != 0
        if op == VM_DIV
          r = jsr_fdiv(ab, bb)
        elsif op == VM_MOD
          r = wk_vm_int_mod(ab, bb)
          r = jsr_fmod(ab, bb) if r == JSR_NOI32
        else
          r = wk_vm_int_op(op, ab, bb)
      if r != JSR_NOI32
        raw_store_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3, r)
      else
        regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_arith(op, wvalue_from_bits(ab), wvalue_from_bits(bb))
      pc += 4
    elsif op == VM_GETP
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_getp(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 3) << 3)], act)
      pc += 4
    elsif op == VM_GETE
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_gete(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 4) << 3)], act)
      pc += 5
    elsif op == VM_JF
      if wk_vm_truthy(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64))
        pc += 3
      else
        pc = raw_load_u64(cp, (pc + 2) << 3)
    elsif op == VM_JT
      if wk_vm_truthy(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64))
        pc = raw_load_u64(cp, (pc + 2) << 3)
      else
        pc += 3
    elsif op == VM_POS
      act.pos = nodes[raw_load_u64(cp, (pc + 1) << 3)]
      pc += 2
    elsif op == VM_GETM
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_getm(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 3) << 3)], nodes[raw_load_u64(cp, (pc + 4) << 3)], act)
      pc += 5
    elsif op == VM_CALL
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_call(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 4) << 3)], act, raw_load_u64(cp, (pc + 5) << 3), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 6) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 7) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 8) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 9) << 3) << 3) ## i64))
      pc += 10
    elsif op == VM_SETP
      wk_vm_setp(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 3) << 3)], act)
      pc += 4
    elsif op == VM_SETE
      wk_vm_sete(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 4) << 3)], act)
      pc += 5
    elsif op == VM_RET
      return wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64)
    elsif op == VM_RETU
      return nil
    elsif op >= VM_LT && op <= VM_SNE
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_cmp(op, wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64))
      pc += 4
    elsif op == VM_JNSEQ || op == VM_JNSNE
      if wk_vm_cmp(op - VM_JNLT + VM_LT, wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64)) == true
        pc += 4
      else
        pc = raw_load_u64(cp, (pc + 3) << 3)
    elsif op == VM_JSEQ
      if js_seq(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64))
        pc = raw_load_u64(cp, (pc + 3) << 3)
      else
        pc += 4
    elsif op == VM_JNUL
      if js_nullish?(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64))
        pc += 3
      else
        pc = raw_load_u64(cp, (pc + 2) << 3)
    elsif op == VM_TDZ
      if wk_tdz?(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64))
        wk_read_ref_static(nodes[raw_load_u64(cp, (pc + 2) << 3)], act)
      pc += 3
    elsif op == VM_ENVGET || op == VM_ENVGETT
      v = js_env_get(wk_env_at(act, raw_load_u64(cp, (pc + 2) << 3)), raw_load_u64(cp, (pc + 3) << 3))
      if op == VM_ENVGETT && wk_tdz?(v)
        v = wk_read_ref_static(nodes[raw_load_u64(cp, (pc + 4) << 3)], act)
      regs[raw_load_u64(cp, (pc + 1) << 3)] = v
      pc += op == VM_ENVGET ? 4 : 5
    elsif op == VM_ENVSET
      js_env_set(wk_env_at(act, raw_load_u64(cp, (pc + 1) << 3)), raw_load_u64(cp, (pc + 2) << 3), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64))
      pc += 4
    elsif op == VM_FEGET
      regs[raw_load_u64(cp, (pc + 1) << 3)] = act.fe
      pc += 2
    elsif op == VM_GGET
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_gget(nodes[raw_load_u64(cp, (pc + 2) << 3)], act)
      pc += 3
    elsif op == VM_IDENT
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_read_ident(nodes[raw_load_u64(cp, (pc + 2) << 3)], act)
      pc += 3
    elsif op == VM_RREF
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_read_ref_static(nodes[raw_load_u64(cp, (pc + 2) << 3)], act)
      pc += 3
    elsif op == VM_WREF
      wk_write_ref_static(nodes[raw_load_u64(cp, (pc + 1) << 3)], wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), act, raw_load_u64(cp, (pc + 3) << 3) != 0)
      pc += 4
    elsif op == VM_THIS
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_this(nodes[raw_load_u64(cp, (pc + 2) << 3)], act)
      pc += 3
    elsif op == VM_BIN
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_bin(raw_load_u64(cp, (pc + 4) << 3), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 5) << 3)], act)
      pc += 6
    elsif op >= VM_NOT && op <= VM_TONUM
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_unary(op, wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64))
      pc += 3
    elsif op == VM_EVAL
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_ev(nodes[raw_load_u64(cp, (pc + 2) << 3)], act)
      pc += 3
    elsif op == VM_EXEC
      wk_ex(nodes[raw_load_u64(cp, (pc + 1) << 3)], act)
      sg = act.sig
      if sg == 0
        pc += 4
      else
        if sg == WK_RETURN
          wk_vm_close_iters(tp, nw, regs, 0) if nw > 0
          return act.rv
        act.sig = 0
        act.label = nil
        pc = sg == WK_BREAK ? raw_load_u64(cp, (pc + 2) << 3) : raw_load_u64(cp, (pc + 3) << 3)
    elsif op == VM_ENTER
      wk_scope_enter(nodes[raw_load_u64(cp, (pc + 1) << 3)], act)
      pc += 2
    elsif op == VM_LOOPI
      pc = wk_vm_loop_init(cp, pc, act, nodes, tp)
      if pc < 0
        return act.rv
    elsif op == VM_LOOPD
      js_check_deadline() if JS_DEADLINE_SEC[0] > ~0.0
      js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
      js_gc_backedge(act) if JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0]
      pc += 1
    elsif op == VM_FORN
      k = raw_load_u64(cp, (pc + 2) << 3)
      o = wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64)
      i = raw_load_u64(tp, (k + 1) << 3)
      md = raw_load_u64(tp, k << 3)
      if md == 3
        v = js_iter_step(o)
        if wk_same?(v, JS_ITER_DONE)
          raw_store_u64(tp, k << 3, 0)
          pc = raw_load_u64(cp, (pc + 4) << 3)
        else
          regs[raw_load_u64(cp, (pc + 3) << 3)] = v
          pc += 5
      elsif md == 1
        if i < o.size
          v = o[i]
          v = nil if wk_same?(v, JS_HOLE)
          raw_store_u64(tp, (k + 1) << 3, i + 1)
          regs[raw_load_u64(cp, (pc + 3) << 3)] = v
          pc += 5
        else
          pc = raw_load_u64(cp, (pc + 4) << 3)
      elsif i < o.size
        b = o.byte_at(i)
        w = b < 128 ? 1 : (b < 224 ? 2 : (b < 240 ? 3 : 4))
        w = o.size - i if i + w > o.size
        raw_store_u64(tp, (k + 1) << 3, i + w)
        regs[raw_load_u64(cp, (pc + 3) << 3)] = o.slice(i, w)
        pc += 5
      else
        pc = raw_load_u64(cp, (pc + 4) << 3)
    elsif op == VM_FORI
      pc = wk_vm_forof_init(cp, pc, sb, act, nodes, tp)
      return act.rv if pc < 0
    elsif op == VM_GETPA
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_getpa(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 3) << 3)], act)
      pc += 4
    elsif op == VM_THISA
      regs[raw_load_u64(cp, (pc + 1) << 3)] = act.this
      pc += 2
    elsif op == VM_OBJDEF
      wk_vm_objdef(regs[raw_load_u64(cp, (pc + 1) << 3)], regs[raw_load_u64(cp, (pc + 2) << 3)], wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 3) << 3) << 3) ## i64), raw_load_u64(cp, (pc + 4) << 3))
      pc += 5
    elsif op == VM_OBJNEW
      regs[raw_load_u64(cp, (pc + 1) << 3)] = js_new_object(js_realm().object_proto)
      pc += 2
    elsif op == VM_ARRPUT
      regs[raw_load_u64(cp, (pc + 1) << 3)].push(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64))
      pc += 3
    elsif op == VM_ARRNEW
      regs[raw_load_u64(cp, (pc + 1) << 3)] = []
      pc += 2
    elsif op == VM_ARREND
      a = regs[raw_load_u64(cp, (pc + 1) << 3)]
      if raw_load_u64(cp, (pc + 2) << 3) != 0
        js_mark_holey(a)
      else
        js_mark_array(a)
      pc += 3
    elsif op == VM_NEW
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_new(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), nodes[raw_load_u64(cp, (pc + 3) << 3)], act, raw_load_u64(cp, (pc + 4) << 3), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 5) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 6) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 7) << 3) << 3) ## i64), wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 8) << 3) << 3) ## i64))
      pc += 9
    elsif op == VM_TYPEOF
      regs[raw_load_u64(cp, (pc + 1) << 3)] = js_typeof(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64))
      pc += 3
    elsif op == VM_TSTR
      regs[raw_load_u64(cp, (pc + 1) << 3)] = js_template_string(wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64))
      pc += 3
    elsif op == VM_TPL
      regs[raw_load_u64(cp, (pc + 1) << 3)] = wk_vm_template(nodes[raw_load_u64(cp, (pc + 2) << 3)], regs, raw_load_u64(cp, (pc + 3) << 3))
      pc += 4
    elsif op == VM_OBJSPR
      js_copy_data_properties(regs[raw_load_u64(cp, (pc + 1) << 3)], wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), [])
      pc += 3
    elsif op == VM_ARRHOLE
      regs[raw_load_u64(cp, (pc + 1) << 3)].push(JS_HOLE)
      pc += 2
    elsif op == VM_ARRSPR
      js_append_iterable(regs[raw_load_u64(cp, (pc + 1) << 3)], wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64))
      pc += 3
    elsif op == VM_BIND
      wk_bind(nodes[raw_load_u64(cp, (pc + 1) << 3)], wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 2) << 3) << 3) ## i64), act, raw_load_u64(cp, (pc + 3) << 3) != 0)
      pc += 4
    elsif op == VM_ITEND
      k = raw_load_u64(cp, (pc + 1) << 3)
      if raw_load_u64(tp, k << 3) == 3
        raw_store_u64(tp, k << 3, 0)
        js_iter_close(regs[raw_load_u64(tp, (k + 2) << 3)])
      pc += 2
    elsif op == VM_ITALL
      wk_vm_close_iters(tp, nw, regs, 0)
      pc += 1
    elsif op == VM_SWLIT
      tbl = nodes[raw_load_u64(cp, (pc + 3) << 3)]
      pc = tbl[wk_vm_switch_ix(nodes[raw_load_u64(cp, (pc + 2) << 3)], wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64))]
    else
      js_throw(js_make_error("SyntaxError", "tier 0: bad register code " + op.to_s))
  nil

# Comparisons and strict equality (the walker's number fast paths, then the operators).
-> wk_vm_cmp(op, a, b)
  ab = wvalue_bits(a) ## i64
  bb = wvalue_bits(b) ## i64
  if jsr_nn(ab, bb) != 0
    return wvalue_from_bits(wk_vm_fcmp(op, ab, bb)) if op != VM_SNE
    return wvalue_from_bits(wk_vm_fcmp(VM_SEQ, ab, bb)) != true
  return js_lt(a, b) if op == VM_LT
  return js_gt(a, b) if op == VM_GT
  return js_le(a, b) if op == VM_LE
  return js_ge(a, b) if op == VM_GE
  return js_seq(a, b) if op == VM_SEQ
  !js_seq(a, b)

-> wk_vm_bin(c, a, b, e, act)
  if js_number?(a) && js_number?(b)
    return a / b if c == 4
  wk_check_relational(e, c, b, act) if c >= 21
  wk_binop_code(c, a, b, e.str)

-> wk_vm_unary(op, v)
  return !js_truthy(v) if op == VM_NOT
  return js_neg(v) if op == VM_NEG
  return js_plus(v) if op == VM_PLUS
  return js_bitnot(v) if op == VM_BITNOT
  js_tonumeric(v)

# A script-level binding read through its cell (no import, eval-introduced or dynamic scope).
-> wk_vm_plain_global?(b, jf)
  b = b ## JaBinding
  k = b.kind
  !jf.dynamic && k != :import && k != :dyn_eval

# o.k at compound assignment or update node e (member e.a), as wk_assign and wk_update
# read it: the nullish check names the member, the cache is the node's own.
-> wk_vm_getpa(o, e, act)
  e = e ## JsNode
  t = e.a ## JsNode
  wk_throw_nullish(o, act, t) if js_nullish?(o)
  js_getp_ic(o, t.b.str, wk_ic(e))

# A data property of an object literal (wk_object's plain case).
-> wk_vm_objdef(o, key, v, name)
  js_set_fn_name(v, key, nil) if name != 0
  o.define(key, v, ATTR_DEFAULT)
  nil

# new f(a0..) at node e (wk_new without spread).
-> wk_vm_new(f, e, act, n, a0, a1, a2, a3)
  wk_check_ctor(e, f, act)
  js_new(f, JS_IC_SCRATCH, n, a0, a1, a2, a3, nil)

# A template literal's string: its strings with the substitutions' strings (registers t0..).
-> wk_vm_template(e, regs, t0)
  e = e ## JsNode
  sb = StringBuffer()
  i = 0
  n = e.a.size
  while i < e.list.size
    sb.append(e.list[i].str)
    sb.append(regs[t0 + i]) if i < n
    i += 1
  r = sb.to_s
  ccall("w_value_free_w", sb)
  r

# The value of a plain global (ident node e): wk_read_ident's global case; a binding in its
# dead zone or missing takes wk_read_ident itself (which throws).
-> wk_vm_gget(e, act)
  e = e ## JsNode
  b = e.x.binding ## JaBinding
  c = wk_cell(b) ## JS:GlobalCell
  v = c.value
  return wk_read_ident(e, act) if wk_same?(v, JS_HOLE)
  return v if b.kind == :lexical
  js_gget(c)

# key of a plain array (no own named properties, one realm): its length, or what
# Array.prototype has (js_get_prim's array case, without the inline-cache probes that never
# match an array). JS_HOLE: the general path decides.
-> wk_vm_array_get(o, key)
  return JS_HOLE if (js_array_flags(o) & JS_AF_EXT) != 0 || JS_MULTI_REALM[0]
  return js_arr_len(o).to_f if key == "length"
  return JS_HOLE if key.size == 0 || (key.byte_at(0) >= 48 && key.byte_at(0) <= 57)
  js_proto_get_cached((js_realm() ## Realm).array_proto, key, o)

# o.k (member node e), as wk_member does once o is evaluated.
-> wk_vm_getp(o, e, act)
  e = e ## JsNode
  eb = e.b ## JsNode
  if js_array?(o)
    v = wk_vm_array_get(o, eb.str)
    return v if !wk_same?(v, JS_HOLE)
  wk_throw_nullish(o, act, e) if js_nullish?(o)
  js_getp_ic(o, eb.str, wk_ic(e))

# o[idx] (member node e).
-> wk_vm_gete(o, idx, e, act)
  if js_array?(o) && (js_array_flags(o) & 15) == JS_AF_ARRAY && js_number?(idx)
    ii = jsr_index(wvalue_bits(idx) ## i64)
    if ii >= 0 && ii < o.size
      return o[ii]
  wk_throw_nullish(o, act, e) if js_nullish?(o)
  js_getv(o, idx)

# The callee o.k of call node e (member node m), as wk_call_expr gets it.
-> wk_vm_getm(o, m, e, act)
  m = m ## JsNode
  mb = m.b ## JsNode
  if js_array?(o)
    v = wk_vm_array_get(o, mb.str)
    return v if !wk_same?(v, JS_HOLE)
  wk_throw_nullish(o, act, m) if js_nullish?(o)
  f = js_getp_ic(o, mb.str, wk_ic(m))
  wk_record_poly_site(e, o.shape, f) if jsr_inst(wvalue_bits(o) ## i64) != 0 && o.is_a?(JS:Base) && f.is_a?(JS:Function)
  f

# The call at node e with its arguments evaluated (wk_call_args).
-> wk_vm_call(f, this, e, act, n, a0, a1, a2, a3)
  act = act ## WkAct
  if (jsr_kind(wvalue_bits(f) ## i64) & 15) == KIND_FUNCTION
    act.pos = e
    c = f.code ## JS:Code
    vc = wk_vm_lean(c)
    return wk_vm_invoke(vc, c.node, f, this, n, a0, a1, a2, a3) if vc != nil
    return js_call(f, this, n, a0, a1, a2, a3, nil)
  wk_throw_not_callable(e, f, act) if !js_callable?(f)
  act.pos = e
  js_call(f, this, n, a0, a1, a2, a3, nil)

# The register code a call to c can enter directly (wk_vm_invoke), or nil when the call needs
# js_call's general dispatch: native or kernel code (or still deciding about it), a class,
# generator or async body, tail calls (their trampoline), a one-shot body, the profiler, a
# script deadline, new.target, another realm, or no direct-entry plan.
-> wk_vm_lean(c)
  c = c ## JS:Code
  return nil if c.entry != 0 || c.jit_fp != 0 || (c.flags & (CODE_CLASS | CODE_GEN | CODE_ASYNC)) != 0
  return nil if c.jit_state == 0 && JIT_ENABLED[0]
  return nil if JST_ENABLED[0] && (c.jst_state == 0 || c.jst_desc != nil)
  return nil if JS_PROF_ON[0] || JS_DEADLINE_SEC[0] > ~0.0 || JS_NEW_TARGET[0] != nil
  fr = c.realm
  return nil if fr != nil && !wk_same?(fr, JS_REALM[0])
  jf = c.node
  return nil if !jf.is_a?(JaFunc)
  jf = jf ## JaFunc
  vc = jf.vm
  return nil if vc == nil || vc == false || jf.has_tail || jf.one_shot || jf.unsupported0 != nil
  vc = vc ## WkCode
  return nil if vc.pl == nil
  vc

# wk_call_tier0 for a call wk_vm_lean allows: the depth and stack guard (anything unusual
# goes the general way, which syncs the bounds or throws), an activation, the direct entry.
-> wk_vm_invoke(vc, jf, f, this, argc, a0, a1, a2, a3)
  d = JS_CALL_DEPTH[0] + 1
  sp = jit_cur_sp()
  base = JIT_RT_TBL[155]
  lim = JIT_RT_TBL[156]
  if d > 4096 || base == 0 || lim <= 0 || sp > base || sp < lim || (base - sp) > JIT_RT_TBL[157]
    return wk_call_tier0(f, this, argc, a0, a1, a2, a3, nil)
  vc = vc ## WkCode
  jf = jf ## JaFunc
  saved_realm = JS_REALM[0]
  act = wk_act(jf, f, js_fenv(f), this, vc.nregs) ## WkAct
  caller = JS_CUR_ACT[0]
  act.args_in(argc, a0, a1, a2, a3, caller)
  JS_CUR_ACT[0] = act
  JS_CALL_DEPTH[0] = d
  r = nil
  begin
    r = wk_vm_enter(vc, jf, act, argc, a0, a1, a2, a3)
  rescue ex
    JS_CALL_DEPTH[0] = d - 1
    JS_CUR_ACT[0] = caller
    JS_REALM[0] = saved_realm
    wk_release(act)
    raise ex
  JS_CUR_ACT[0] = caller
  wk_release(act)
  JS_CALL_DEPTH[0] = d - 1
  JS_REALM[0] = saved_realm
  r

# o.k = v (assignment node e, op "=").
-> wk_vm_setp(o, v, e, act)
  e = e ## JsNode
  t = e.a ## JsNode
  wk_throw_nullish(o, act, e) if js_nullish?(o)
  js_setp_ic(o, t.b.str, v, wk_ic(t), act.f.strict)
  v

# o[k] = v (assignment node e, op "=").
-> wk_vm_sete(o, k, v, e, act)
  if js_array?(o) && (js_array_flags(o) & 15) == JS_AF_ARRAY && js_number?(k)
    ii = jsr_index(wvalue_bits(k) ## i64)
    if ii >= 0 && ii < o.size
      o[ii] = v
      return v
  wk_throw_nullish(o, act, e) if js_nullish?(o)
  js_setv(o, k, v, act.f.strict)
  v

# The case index wk_switch takes for d in an all-literal switch (n: no case, no default).
-> wk_vm_switch_ix(s, d)
  meta = wk_switch_meta(s)
  lmap = meta[1]
  if js_number?(d) || js_string?(d)
    if js_string?(d) || d == d
      k = js_number?(d) && d == ~0.0 ? ~0.0 : d
      hit = lmap[k]
      return hit != nil ? hit : meta[2]
  meta[2]

# A for-of over o starts: arrays and strings whose iteration is the built-in one (no
# @@iterator or next replaced, no return method to call on an early exit) step here, as
# wk_for_of's array path and the string iterator do; anything else runs in the walker
# (wk_for_of_from), and then the loop is over (or the function returned).
-> wk_vm_forof_init(cp, pc, sb, act, nodes, tp) (i64 i64 i64 WkAct Array i64)
  o = wvalue_from_bits(raw_load_u64(sb, raw_load_u64(cp, (pc + 1) << 3) << 3) ## i64)
  k = raw_load_u64(cp, (pc + 3) << 3)
  if o.is_a?(Array) && (jsr_aflags(wvalue_bits(o) ## i64) & 15) == JS_AF_ARRAY && js_array_iter_pristine?(o)
    raw_store_u64(tp, (k) << 3, 1)
    raw_store_u64(tp, (k + 1) << 3, 0)
    return pc + 5
  if js_string?(o) && js_string_iter_pristine?()
    sip = js_realm().intrinsics["%StringIteratorPrototype%"]
    if sip == nil || !jhas_property?(sip, "return")
      raw_store_u64(tp, (k) << 3, 2)
      raw_store_u64(tp, (k + 1) << 3, 0)
      return pc + 5
  if js_nullish?(o)
    # (the walker's TypeError, which quotes the loop's head and iterable)
    wk_for_of_from(nodes[raw_load_u64(cp, (pc + 2) << 3)], act, nil, act.env, o)
    return -1 if act.sig == WK_RETURN
    return raw_load_u64(cp, (pc + 4) << 3)
  r = raw_load_u64(cp, (pc + 1) << 3)
  act.locals[r] = js_get_iterator(o)
  raw_store_u64(tp, k << 3, 3)
  raw_store_u64(tp, (k + 2) << 3, r)
  pc + 5

# Loop entry: a loop the JIT already compiled runs there (wk_for / wk_while). Counters
# ctr[k ..k+2]: the loop's OSR fp, the iteration that tries OSR (-1: none), iterations.
-> wk_vm_loop_init(cp, pc, act, nodes, tp) (i64 i64 WkAct Array i64)
  s = nodes[raw_load_u64(cp, (pc + 1) << 3)] ## JsNode
  k = raw_load_u64(cp, (pc + 2) << 3)
  ofp = s.osr_fp
  if ofp > 0 && JS_DEADLINE_SEC[0] <= ~0.0 && JS_UI_PUMP_HOOK[0] == nil && !(act.f.has_tail && JS_CALL_DEPTH[0] >= 64) && !(JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0])
    rc = jit_run_osr_fp(ofp, act)
    return raw_load_u64(cp, (pc + 3) << 3) if rc == 0
    return -1 if rc == 2
  raw_store_u64(tp, (k) << 3, ofp)
  # (with the JIT off the OSR attempt would only return "deopt")
  thr = -1
  if ofp >= 0 && JIT_ENABLED[0]
    thr = ofp > 0 ? 0 : (wk_loop_heavy?(s.kind == :for ? s.d : s.b) ? 2 : WK_JIT_OSR_THRESH)
  raw_store_u64(tp, (k + 1) << 3, thr)
  raw_store_u64(tp, (k + 2) << 3, 0)
  pc + 4

WK_VM_ONE = i64[1]
WK_VM_ONE[0] = wvalue_bits(~1.0) ## i64

# An iteration starts at its OSR try or at every 256th: the walker's per-iteration deadline,
# UI pump and collector checks run once per 256 iterations here (their tick counters
# advance by 256, so the deadline clock and the pump keep their rates), then the OSR attempt.
-> wk_vm_loop_head(cp, pc, act, nodes, tp) (i64 i64 WkAct Array i64)
  k = raw_load_u64(cp, (pc + 2) << 3)
  it = raw_load_u64(tp, (k + 2) << 3)
  if (it & 255) == 255
    if JS_DEADLINE_SEC[0] > ~0.0
      JS_DEADLINE_TICKS[0] = JS_DEADLINE_TICKS[0] + 255
      js_check_deadline()
    if JS_UI_PUMP_HOOK[0] != nil
      JS_UI_PUMP_TICKS[0] = JS_UI_PUMP_TICKS[0] + 255
      js_ui_pump_maybe()
    js_gc_backedge(act) if JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0]
  if it == raw_load_u64(tp, (k + 1) << 3)
    raw_store_u64(tp, (k + 1) << 3, -1)
    if raw_load_u64(tp, (k) << 3) >= 0 && JS_DEADLINE_SEC[0] <= ~0.0 && !(act.f.has_tail && JS_CALL_DEPTH[0] >= 64)
      s = nodes[raw_load_u64(cp, (pc + 1) << 3)] ## JsNode
      rc = jit_try_osr(s, act)
      raw_store_u64(tp, (k) << 3, s.osr_fp)
      return raw_load_u64(cp, (pc + 3) << 3) if rc == 0
      return -1 if rc == 2
  raw_store_u64(tp, (k + 2) << 3, it + 1)
  pc + 4

# ---- compiling ----

WK_VM_ON = [Env.get("BLADE_JS_VM", "1") != "0"]
WK_VM_EAGER = [Env.get("BLADE_JS_VM", "1") == "2"]   # (tests: compile every body at its first call)

# The register code to run f's body with now, or false to walk it: a body is compiled at
# its second call, or at its first when it has a loop (BLADE_JS_VM=0: never).
-> wk_vm_ready(jf)
  jf = jf ## JaFunc
  c = jf.vm
  return c if c != nil
  return false if !WK_VM_ON[0]
  k = jf.vm_n + 1
  jf.vm_n = k
  return false if k < 2 && !WK_VM_EAGER[0] && !wk_vm_has_loop?(jf.node.b)
  wk_vm_code(jf)

# Does statement (list) n hold a loop outside nested functions?
-> wk_vm_has_loop?(n)
  if n.is_a?(Array)
    i = 0
    while i < n.size
      return true if wk_vm_has_loop?(n[i])
      i += 1
    return false
  return false if !n.is_a?(JsNode)
  k = n.kind
  return true if k == :for || k == :while || k == :do_while || k == :for_of || k == :for_in
  return false if k == :function || k == :arrow || k == :class || k == :class_decl || k == :function_decl
  return true if wk_vm_has_loop?(n.a) || wk_vm_has_loop?(n.b) || wk_vm_has_loop?(n.c) || wk_vm_has_loop?(n.d)
  n.list.is_a?(Array) && wk_vm_has_loop?(n.list)

# Is f's body one tier 0 compiles? (Not: generators and async functions, which the state
# machine runs; functions with sloppy direct eval or `with`, whose bindings move.)
-> wk_vm_code(jf)
  jf = jf ## JaFunc
  c = jf.vm
  return c if c != nil
  n = jf.node ## JsNode
  if jf.dynamic || jf.script || n.has?(F_GENERATOR) || n.has?(F_ASYNC) || (jf.body_scope != nil && jf.body_scope.has_dispose)
    jf.vm = false
    return false
  g = WkGen.new(jf)
  begin
    if jf.arrow && n.has?(F_EXPR_BODY)
      r = g.expr(n.b)
      g.emit2(VM_RET, r)
    else
      g.stmts(n.b)
      g.emit(VM_RETU)
    c = g.finish()
    wk_vm_entry_plan(c, jf)
    wk_vm_meta(c)
  rescue ex
    if !ex.is_a?(WkVmGiveUp)
      ccall("w_eputs", "\[js-vm] compile error in " + jf.name.to_s + ": " + ex.to_s) if WK_VM_DEBUG[0]
      raise ex
    c = false
  jf.vm = c
  if WK_VM_DEBUG[0]
    src = jf.analysis != nil && jf.analysis.src != nil ? jf.analysis.src : ""
    nd = jf.node
    txt = nd.pos >= 0 && nd.fin <= src.size && nd.fin > nd.pos ? src.slice(nd.pos, nd.fin - nd.pos > 160 ? 160 : nd.fin - nd.pos) : ""
    ccall("w_eputs", "\[js-vm] " + (c == false ? "walker for " : "compiled ") + jf.name.to_s + (c == false ? "" : " (" + c.code.size.to_s + " words, " + c.nregs.to_s + " registers)") + " :: " + txt)
    if c != false && Env.get("BLADE_JS_VM_DEBUG", "") == "1"
      sb = StringBuffer()
      i = 0
      while i < c.code.size
        sb.append(c.code[i].to_s + " ")
        i += 1
      ccall("w_eputs", "  " + sb.to_s + " | nlocals " + jf.nlocals.to_s + " kbase " + c.kbase.to_s + " consts " + c.consts.size.to_s)
  c

WK_VM_DEBUG = [Env.get("BLADE_JS_VM_DEBUG", "") == "1"]

# Raised by the compiler for a function it leaves to the walker as a whole.
+ WkVmGiveUp < Error
  -> new
    nil

# A labelled jump the register code cannot take (into or out of a statement the walker
# runs): the labelled statement being compiled is run by the walker instead.
+ WkVmLabelEscape < Error
  -> new
    nil

+ WkLoopCtx
  rw :brk, :cont, :is_loop, :labels, :kk
  -> new(@is_loop)
    @brk = []
    @cont = []
    @labels = []
    @kk = -1

+ WkGen
  rw :jf, :code, :nodes, :consts, :const_ix, :ntemp, :maxtemp, :loops, :inited, :nloops

  -> new(@jf)
    @code = []
    @nodes = []
    @consts = []
    @const_ix = {}
    @ntemp = 0
    @maxtemp = 0
    @loops = []
    @pending_labels = []
    @labeled_active = 0
    @forof_depth = 0
    @code_iters = false
    @inited = {}
    @nloops = 0

  -> emit(op)
    @code.push(op)
    nil
  -> emit2(op, a)
    @code.push(op)
    @code.push(a)
    nil
  -> emit3(op, a, b)
    @code.push(op)
    @code.push(a)
    @code.push(b)
    nil
  -> emit4(op, a, b, c)
    @code.push(op)
    @code.push(a)
    @code.push(b)
    @code.push(c)
    nil
  -> emit5(op, a, b, c, d)
    emit4(op, a, b, c)
    @code.push(d)
    nil

  -> here
    @code.size

  # A jump's target word, filled in later: returns its index in the code.
  -> hole
    @code.push(0)
    @code.size - 1

  -> patch(at, target)
    @code[at] = target
    nil

  -> node(n)
    @nodes.push(n)
    @nodes.size - 1

  -> nlocals
    @jf.nlocals

  # Temporaries are numbered after the locals and constants; finish() renumbers them.
  -> temp
    t = @ntemp
    @ntemp += 1
    @maxtemp = @ntemp if @ntemp > @maxtemp
    -1000000 - t

  -> free_to(mark)
    @ntemp = mark
    nil

  -> konst(v)
    key = "u"
    if v == true
      key = "t"
    elsif v == false
      key = "f"
    elsif wk_same?(v, JS_NULL)
      key = "N"
    elsif js_number?(v)
      key = "n" + (wvalue_bits(v) ## i64).to_s
    elsif js_string?(v)
      key = "s" + v
    elsif v != nil
      raise WkVmGiveUp.new
    k = @const_ix[key]
    if k == nil
      k = @consts.size
      @consts.push(v)
      @const_ix[key] = k
    -2000000 - k

  -> finish
    # (register nlocals stays free: OSR code returns its value there, jit_run_osr_fp)
    nl = @jf.nlocals + 1
    kb = nl
    tb = nl + @consts.size
    ops = @code
    out = i64[ops.size]
    i = 0
    while i < ops.size
      v = ops[i]
      if v <= -2000000
        v = kb + (-2000000 - v)
      elsif v <= -1000000
        v = tb + (-1000000 - v)
      out[i] = v
      i += 1
    wc = WkCode.new(out, @consts, kb, tb + @maxtemp, @nodes, @nloops)
    wc.iters = @code_iters
    wc

  # ---- statements ----

  -> stmts(list)
    i = 0
    while i < list.size
      stmt(list[i])
      i += 1
    nil

  # The walker runs statement s; a break or continue it ends with goes to the innermost
  # loop or switch (break) or loop (continue) around it here.
  -> exec(s)
    raise WkVmLabelEscape.new if @labeled_active > 0 && wk_vm_label_escape?(s)
    @code.push(VM_EXEC)
    @code.push(node(s))
    if @loops.size > 0
      @loops[@loops.size - 1].brk.push(hole())
    else
      @code.push(-1)
    lp = wk_vm_loop_ctx(@loops)
    if lp != nil
      lp.cont.push(hole())
    else
      @code.push(-1)
    nil

  -> stmt(s)
    s = s ## JsNode
    k = s.kind
    m = @ntemp
    if k == :expr_stmt
      expr_drop(s.a)
    elsif k == :var_decl
      var_decl(s)
    elsif k == :if
      cond_jump_false(s.a, -1)
      j = @code.size - 1
      stmt(s.b)
      if s.c != nil
        @code.push(VM_JMP)
        j2 = hole()
        patch(j, here())
        stmt(s.c)
        patch(j2, here())
      else
        patch(j, here())
    elsif k == :block
      block(s)
    elsif k == :return
      if s.a == nil
        emit(VM_ITALL) if @forof_depth > 0
        emit(VM_RETU)
      else
        r = expr(s.a)
        emit(VM_ITALL) if @forof_depth > 0
        emit2(VM_RET, r)
    elsif k == :for
      for_loop(s)
    elsif k == :while
      while_loop(s)
    elsif k == :do_while
      do_loop(s)
    elsif k == :for_of
      for_of(s)
    elsif k == :break && s.str == nil && @loops.size > 0
      @code.push(VM_JMP)
      @loops[@loops.size - 1].brk.push(hole())
    elsif k == :continue && s.str == nil && wk_vm_loop_ctx(@loops) != nil
      @code.push(VM_JMP)
      wk_vm_loop_ctx(@loops).cont.push(hole())
    elsif (k == :break || k == :continue) && s.str != nil
      labelled_jump(s, k == :break)
    elsif k == :labeled
      labeled(s)
    elsif k == :switch
      switch(s)
    elsif k == :empty
      nil
    elsif k == :function_decl
      jf = s.x
      exec(s) if jf.in_if || jf.annexb != nil
    else
      exec(s)
    free_to(m)
    nil

  -> var_decl(s)
    s = s ## JsNode
    if s.str == "using" || s.str == "await using"
      exec(s)
      return nil
    i = 0
    while i < s.list.size
      d = s.list[i] ## JsNode
      if d.a.kind != :ident
        if d.b == nil
          exec(s) if i == 0
          raise WkVmGiveUp.new if i > 0
          return nil
      i += 1
    i = 0
    while i < s.list.size
      d = s.list[i] ## JsNode
      if d.a.kind != :ident
        m = @ntemp
        emit4(VM_BIND, node(d.a), expr(d.b), s.str != "var" ? 1 : 0)
        free_to(m)
        i += 1
        next
      ref = d.a.x
      if d.b != nil
        m = @ntemp
        store(ref, expr(d.b), s.str != "var", d.a)
        free_to(m)
      elsif s.str != "var"
        store(ref, konst(nil), true, d.a)
      @inited[ref.binding] = true if s.str != "var"
      i += 1
    nil

  -> block(s)
    s = s ## JsNode
    sc = s.x
    if sc != nil && sc.is_a?(JaScope) && (sc.has_env? || sc.has_dispose)
      exec(s)
      return nil
    j = 0
    while j < s.list.size
      if wk_unwrap_labeled_fn(s.list[j]) != nil
        exec(s)
        return nil
      j += 1
    saved = @inited.dup
    emit2(VM_ENTER, node(sc)) if sc != nil && sc.is_a?(JaScope) && sc.tdz_bindings != nil
    stmts(s.list)
    @inited = saved
    nil

  # A loop the register code can run: no label (wk_labeled), no per-iteration environment,
  # no disposal scope, and no labelled break or continue inside.
  -> loop_ok?(s, fs)
    return false if fs != nil && fs.is_a?(JaScope) && (fs.has_env? || fs.has_dispose)
    @labeled_active > 0 || !wk_vm_labelled_jump?(s)

  -> loop_begin(lc)
    if lc.is_loop && @pending_labels.size > 0
      lc.labels = @pending_labels
      @pending_labels = []
    @loops.push(lc)
    nil

  # label: loop (labels nest). The loop is compiled with the labels on its context, so
  # labelled breaks and continues jump there; anything the register code cannot do with
  # them (another kind of labelled statement, a walker-run statement jumping out to a label
  # here, a loop that is not compiled) runs the whole statement in the walker.
  -> labeled(s0)
    s = s0 ## JsNode
    labels = []
    while s.kind == :labeled
      labels.push(s.str)
      s = s.a
    k = s.kind
    if k != :for && k != :while && k != :do_while && k != :for_of
      exec(s0)
      return nil
    # (a checkpoint to rewind to)
    c0 = @code.size
    t0 = @ntemp
    inited0 = @inited.dup
    fd0 = @forof_depth
    nl0 = @loops.size
    brks = []
    conts = []
    i = 0
    while i < nl0
      brks.push(@loops[i].brk.size)
      conts.push(@loops[i].cont.size)
      i += 1
    @labeled_active += 1
    @pending_labels = labels
    ok = true
    begin
      stmt(s)
    rescue ex
      raise ex if !ex.is_a?(WkVmLabelEscape)
      ok = false
    @labeled_active -= 1
    ok = false if @pending_labels.size > 0
    @pending_labels = []
    if !ok
      while @code.size > c0
        @code.pop
      while @loops.size > nl0
        @loops.pop
      i = 0
      while i < nl0
        lc = @loops[i]
        while lc.brk.size > brks[i]
          lc.brk.pop
        while lc.cont.size > conts[i]
          lc.cont.pop
        i += 1
      @ntemp = t0
      @inited = inited0
      @forof_depth = fd0
      exec(s0)
    nil

  # The context labelled l (innermost first), or nil.
  -> label_ctx(l)
    i = @loops.size - 1
    while i >= 0
      return i if @loops[i].labels.include?(l)
      i -= 1
    -1

  # break l / continue l: the for-of loops left on the way close their iterators.
  -> labelled_jump(s, is_break)
    i = label_ctx(s.str)
    if i < 0
      raise WkVmLabelEscape.new if @labeled_active > 0
      raise WkVmGiveUp.new
    j = @loops.size - 1
    while j > i
      emit2(VM_ITEND, @loops[j].kk) if @loops[j].kk >= 0
      j -= 1
    @code.push(VM_JMP)
    if is_break
      @loops[i].brk.push(hole())
    else
      @loops[i].cont.push(hole())
    nil

  -> loop_end(lc, brk_pc, cont_pc)
    @loops.pop
    i = 0
    while i < lc.brk.size
      patch(lc.brk[i], brk_pc)
      i += 1
    i = 0
    while i < lc.cont.size
      patch(lc.cont[i], cont_pc)
      i += 1
    nil

  -> for_loop(s)
    s = s ## JsNode
    fs = s.x
    if !loop_ok?(s, fs)
      exec(s)
      return nil
    saved = @inited.dup
    emit2(VM_ENTER, node(fs)) if fs != nil && fs.is_a?(JaScope) && fs.tdz_bindings != nil
    if s.a != nil
      if s.a.kind == :var_decl
        var_decl(s.a)
      else
        expr_drop(s.a)
    kk = @nloops * 3
    @nloops += 1
    nd = node(s)
    @code.push(VM_LOOPI)
    @code.push(nd)
    @code.push(kk)
    exit_at = hole()
    top = here()
    @code.push(VM_LOOP)
    @code.push(nd)
    @code.push(kk)
    exit2 = hole()
    exits = [exit_at, exit2]
    if s.b != nil
      cond_jump_false(s.b, -1)
      exits.push(@code.size - 1)
    lc = WkLoopCtx.new(true)
    loop_begin(lc)
    stmt(s.d)
    cont = here()
    expr_drop(s.c) if s.c != nil
    @code.push(VM_JMP)
    @code.push(top)
    out = here()
    loop_end(lc, out, cont)
    i = 0
    while i < exits.size
      patch(exits[i], out)
      i += 1
    @inited = saved
    nil

  # for (decl x of e) / for (x of e) with a plain binding (patterns, using, await: walker).
  -> for_of(s)
    s = s ## JsNode
    fs = s.x
    h = s.a ## JsNode
    tgt = nil
    init = false
    pat = nil
    if h.kind == :var_decl && h.str != "using" && h.str != "await using" && h.list.size == 1 && h.list[0].b == nil
      if h.list[0].a.kind == :ident
        tgt = h.list[0].a
        init = true
      else
        pat = h.list[0].a
        init = true
    elsif h.kind == :ident
      tgt = h
    elsif h.kind != :var_decl
      pat = h
    if (tgt == nil && pat == nil) || s.has?(F_AWAIT) || !loop_ok?(s, fs)
      exec(s)
      return nil
    @code_iters = true
    saved = @inited.dup
    tdz = fs != nil && fs.is_a?(JaScope) && fs.tdz_bindings != nil
    emit2(VM_ENTER, node(fs)) if tdz
    r = expr(s.b)
    o = temp()
    emit3(VM_MOV, o, r)
    kk = @nloops * 3
    @nloops += 1
    @code.push(VM_FORI)
    @code.push(o)
    @code.push(node(s))
    @code.push(kk)
    exit_at = hole()
    top = here()
    v = temp()
    @code.push(VM_FORN)
    @code.push(o)
    @code.push(kk)
    @code.push(v)
    exit2 = hole()
    emit2(VM_ENTER, node(fs)) if tdz
    if pat != nil
      emit4(VM_BIND, node(pat), v, init ? 1 : 0)
    else
      store(tgt.x, v, init, tgt)
      @inited[tgt.x.binding] = true if init && h.str != "var"
    lc = WkLoopCtx.new(true)
    lc.kk = kk
    loop_begin(lc)
    @forof_depth += 1
    stmt(s.d)
    @forof_depth -= 1
    @code.push(VM_JMP)
    @code.push(top)
    # (a break leaves through the iterator's close)
    brk = here()
    emit2(VM_ITEND, kk)
    out = here()
    loop_end(lc, brk, top)
    patch(exit_at, out)
    patch(exit2, out)
    @inited = saved
    nil

  -> while_loop(s)
    s = s ## JsNode
    if !loop_ok?(s, nil)
      exec(s)
      return nil
    kk = @nloops * 3
    @nloops += 1
    nd = node(s)
    @code.push(VM_LOOPI)
    @code.push(nd)
    @code.push(kk)
    exit_at = hole()
    top = here()
    @code.push(VM_LOOP)
    @code.push(nd)
    @code.push(kk)
    exit2 = hole()
    cond_jump_false(s.a, -1)
    exit3 = @code.size - 1
    lc = WkLoopCtx.new(true)
    loop_begin(lc)
    saved = @inited.dup
    stmt(s.b)
    @inited = saved
    @code.push(VM_JMP)
    @code.push(top)
    out = here()
    loop_end(lc, out, top)
    patch(exit_at, out)
    patch(exit2, out)
    patch(exit3, out)
    nil

  -> do_loop(s)
    s = s ## JsNode
    if !loop_ok?(s, nil)
      exec(s)
      return nil
    top = here()
    emit(VM_LOOPD)
    lc = WkLoopCtx.new(true)
    loop_begin(lc)
    saved = @inited.dup
    stmt(s.a)
    @inited = saved
    cont = here()
    r = expr(s.b)
    emit3(VM_JT, r, top)
    out = here()
    loop_end(lc, out, cont)
    nil

  -> switch(s)
    s = s ## JsNode
    bs = s.x
    meta = wk_switch_meta(s)
    if meta[0] || (bs != nil && bs.is_a?(JaScope) && (bs.has_env? || bs.has_dispose)) || wk_vm_labelled_jump?(s)
      exec(s)
      return nil
    d = expr(s.a)
    if wk_vm_reads_local?(s.a)
      t = temp()
      emit3(VM_MOV, t, d)
      d = t
    emit2(VM_ENTER, node(bs)) if bs != nil && bs.is_a?(JaScope) && bs.tdz_bindings != nil
    n = s.list.size
    starts = []
    tbl = nil
    swl = -1
    jumps = []
    if meta[1] != nil
      tbl = i64[n + 1]
      @code.push(VM_SWLIT)
      @code.push(d)
      @code.push(node(s))
      @code.push(node(tbl))
    else
      i = 0
      while i < n
        c = s.list[i] ## JsNode
        if c.a != nil
          m = @ntemp
          r = expr(c.a)
          @code.push(VM_JSEQ)
          @code.push(d)
          @code.push(r)
          jumps.push([i, hole()])
          free_to(m)
        i += 1
      @code.push(VM_JMP)
      swl = hole()
    lc = WkLoopCtx.new(false)
    loop_begin(lc)
    saved = @inited.dup
    i = 0
    while i < n
      # (a case is entered by a jump: nothing declared in the cases before it is known set)
      @inited = saved.dup
      starts.push(here())
      stmts(s.list[i].list)
      i += 1
    @inited = saved
    out = here()
    loop_end(lc, out, -1)
    dflt = out
    i = 0
    while i < n
      dflt = starts[i] if s.list[i].a == nil
      i += 1
    if tbl != nil
      i = 0
      while i < n
        tbl[i] = starts[i]
        i += 1
      tbl[n] = out
      # (meta[2] is the default's index, or n when there is none)
    else
      i = 0
      while i < jumps.size
        patch(jumps[i][1], starts[jumps[i][0]])
        i += 1
      patch(swl, dflt)
    nil

  # ---- expressions ----

  # Evaluates e for its effects only.
  -> expr_drop(e)
    e = e ## JsNode
    k = e.kind
    if k == :update && e.a.kind == :ident
      update_ident(e, false)
      return nil
    if k == :assign && e.a.kind == :ident
      assign_ident(e)
      return nil
    m = @ntemp
    expr(e)
    free_to(m)
    nil

  # A register holding e's value: a local's own register, a constant's, or a temporary.
  -> expr(e)
    e = e ## JsNode
    k = e.kind
    if k == :num
      return konst(e.a)
    if k == :string
      return konst(e.str)
    if k == :true
      return konst(true)
    if k == :false
      return konst(false)
    if k == :null
      return konst(JS_NULL)
    if k == :ident
      return ident(e)
    if k == :binary
      return binary(e)
    if k == :member
      return member(e)
    if k == :call
      return call(e)
    if k == :assign
      return assign(e)
    if k == :update
      return update(e)
    if k == :unary
      return unary(e)
    if k == :logical
      return logical(e)
    if k == :cond
      return cond(e)
    if k == :this
      t = temp()
      jf = @jf
      if !jf.arrow && !jf.script && jf.mod_rec == nil && (jf.this_binding == nil || jf.this_binding.slot < 0) && !jf.derived
        emit2(VM_THISA, t)
      else
        emit3(VM_THIS, t, node(e))
      return t
    if k == :object
      return object(e)
    if k == :array
      return array(e)
    if k == :new
      return new_expr(e)
    if k == :template
      return template(e)
    eval(e)

  # {k: v, k, ...o} (data properties only; methods, accessors, computed keys and __proto__
  # leave the literal to the walker).
  -> object(e)
    e = e ## JsNode
    i = 0
    while i < e.list.size
      p = e.list[i] ## JsNode
      if p.kind != :spread
        return eval(e) if p.has?(F_COMPUTED) || p.has?(F_METHOD) || p.str == "get" || p.str == "set"
        k = p.a ## JsNode
        return eval(e) if k.kind != :ident && k.kind != :string && k.kind != :num
        return eval(e) if wk_prop_key(k) == "__proto__" && !p.has?(F_SHORTHAND)
      i += 1
    o = temp()
    emit2(VM_OBJNEW, o)
    i = 0
    while i < e.list.size
      p = e.list[i] ## JsNode
      m = @ntemp
      if p.kind == :spread
        emit3(VM_OBJSPR, o, expr(p.a))
      else
        kr = konst(wk_prop_key(p.a))
        v = expr(p.b)
        nm = wk_anonymous_fn?(p.b) && !(p.b.kind == :class && wk_class_has_static_name?(p.b)) ? 1 : 0
        @code.push(VM_OBJDEF)
        @code.push(o)
        @code.push(kr)
        @code.push(v)
        @code.push(nm)
      free_to(m)
      i += 1
    o

  -> array(e)
    e = e ## JsNode
    a = temp()
    emit2(VM_ARRNEW, a)
    holes = 0
    i = 0
    while i < e.list.size
      x = e.list[i]
      m = @ntemp
      if x == nil
        emit2(VM_ARRHOLE, a)
        holes = 1
      elsif x.kind == :spread
        emit3(VM_ARRSPR, a, expr(x.a))
      else
        emit3(VM_ARRPUT, a, expr(x))
      free_to(m)
      i += 1
    emit3(VM_ARREND, a, holes)
    a

  -> new_expr(e)
    e = e ## JsNode
    n = e.list.size
    return eval(e) if n > 4 || wk_has_spread?(e.list)
    ce = node(e)
    emit2(VM_POS, ce)
    f = expr(e.a)
    f = keep_args(f, e.list)
    args = []
    i = 0
    while i < n
      r = expr(e.list[i])
      rest = []
      j = i + 1
      while j < n
        rest.push(e.list[j])
        j += 1
      r = keep_args(r, rest)
      args.push(r)
      i += 1
    u = konst(nil)
    while args.size < 4
      args.push(u)
    d = temp()
    @code.push(VM_NEW)
    @code.push(d)
    @code.push(f)
    @code.push(ce)
    @code.push(n)
    @code.push(args[0])
    @code.push(args[1])
    @code.push(args[2])
    @code.push(args[3])
    d

  # `s0${a}s1...`: each substitution's string as it is evaluated, then the concatenation.
  -> template(e)
    e = e ## JsNode
    n = e.a.size
    t0 = @ntemp
    i = 0
    while i < n
      temp()
      i += 1
    i = 0
    while i < n
      m = @ntemp
      emit3(VM_TSTR, -1000000 - (t0 + i), expr(e.a[i]))
      free_to(m)
      i += 1
    d = temp()
    emit4(VM_TPL, d, node(e), -1000000 - t0)
    d

  -> eval(e)
    t = temp()
    emit3(VM_EVAL, t, node(e))
    t

  # Where binding b of ref lives for this function: [:local, lidx], [:env, hops, slot],
  # [:fe] or nil (the general path).
  -> where(ref)
    ref = ref ## JaRef
    b = ref.binding ## JaBinding
    return nil if b == nil
    k = b.kind
    return nil if k == :import || k == :dyn_eval || k == :this || b.global?
    f = @jf
    if !wk_same?(b.scope.func, f)
      return [:fe] if wk_same?(f.single, b)
      return nil if b.slot < 0
      return [:env, wk_hops(ref), b.slot]
    return [:env, wk_hops(ref), b.slot] if b.slot >= 0
    return [:local, b.lidx] if b.lidx >= 0
    nil

  # Can a read of b see its dead zone here? (let/const/class not known to be initialized.)
  -> tdz?(b)
    k = b.kind
    return false if k != :let && k != :const && k != :class && k != :class_inner && k != :param
    return false if @inited[b] == true
    true

  -> ident(e)
    e = e ## JsNode
    ref = e.x ## JaRef
    w = where(ref)
    if w == nil
      b = ref.binding
      if b != nil && b.global? && b.kind == :global && b.writes == 0 && e.str == "undefined" && !@jf.dynamic
        return konst(nil)
      t = temp()
      if b != nil && b.global?
        emit3(wk_vm_plain_global?(b, @jf) ? VM_GGET : VM_IDENT, t, node(e))
      else
        emit3(VM_RREF, t, node(ref))
      return t
    b = ref.binding
    if w[0] == :local
      emit3(VM_TDZ, w[1], node(ref)) if tdz?(b)
      return w[1]
    t = temp()
    if w[0] == :fe
      emit2(VM_FEGET, t)
      return t
    if tdz?(b)
      @code.push(VM_ENVGETT)
      @code.push(t)
      @code.push(w[1])
      @code.push(w[2])
      @code.push(node(ref))
    else
      emit4(VM_ENVGET, t, w[1], w[2])
    t

  # Ident node e read as wk_read_ref_static reads it (a callee, an assignment's current value).
  -> read_ref(e)
    e = e ## JsNode
    ref = e.x ## JaRef
    return ident(e) if where(ref) != nil
    t = temp()
    b = ref.binding
    if b != nil && b.global? && wk_vm_plain_global?(b, @jf)
      emit3(VM_GGET, t, node(e))
      return t
    emit3(VM_RREF, t, node(ref))
    t

  # Writes register r to ref's binding (init: a declaration's initialization).
  -> store(ref, r, init, at)
    ref = ref ## JaRef
    w = where(ref)
    b = ref.binding
    k = b == nil ? nil : b.kind
    if w == nil || w[0] == :fe || k == :self || (!init && (k == :const || k == :class_inner))
      emit4(VM_WREF, node(ref), r, init ? 1 : 0)
      return nil
    if w[0] == :local
      emit3(VM_TDZ, w[1], node(ref)) if !init && tdz?(b)
      emit3(VM_MOV, w[1], r) if w[1] != r
      return nil
    if !init && tdz?(b)
      emit4(VM_WREF, node(ref), r, 0)
      return nil
    emit4(VM_ENVSET, w[1], w[2], r)
    nil

  # May an assignment write b's register in place (no dead zone to check, not constant,
  # not a function expression's own name)?
  -> writable?(b)
    k = b.kind
    !tdz?(b) && k != :const && k != :class_inner && k != :self

  # The register of local binding ref when it is one (its value read in place), else nil.
  -> local_reg(ref)
    w = where(ref)
    return nil if w == nil || w[0] != :local
    w[1]

  -> assign_ident(e)
    e = e ## JsNode
    t = e.a ## JsNode
    ref = t.x ## JaRef
    op = e.str
    b = ref.binding
    if op == "&&=" || op == "||=" || op == "??=" || (b != nil && b.global? && op == "=" && @jf.strict)
      return eval(e)
    if op == "="
      lr = local_reg(ref)
      if lr != nil && writable?(b)
        r = expr_into(e.b, lr)
        emit3(VM_MOV, lr, r) if r != lr
        return lr
      r = expr(e.b)
      store(ref, r, false, t)
      return r
    c = WK_AOPS[op]
    cur = read_ref(t)
    if wk_vm_writes?(e.b, b)
      c2 = temp()
      emit3(VM_MOV, c2, cur)
      cur = c2
    rhs = expr(e.b)
    lr = local_reg(ref)
    dst = (lr != nil && writable?(b)) ? lr : temp()
    binop(c, dst, cur, rhs, e)
    store(ref, dst, false, t) if dst != lr
    dst

  -> assign(e)
    e = e ## JsNode
    t = e.a ## JsNode
    op = e.str
    if t.kind == :ident
      return assign_ident(e)
    if t.kind == :member && op == "=" && t.a.kind != :super && t.b.kind != :private_name
      o = expr(t.a)
      o = keep_args(o, t.has?(F_COMPUTED) ? [t.b, e.b] : [e.b])
      if t.has?(F_COMPUTED)
        kr = expr(t.b)
        kr = keep(kr, e.b)
        v = expr(e.b)
        @code.push(VM_SETE)
        @code.push(o)
        @code.push(kr)
        @code.push(v)
        @code.push(node(e))
        return v
      v = expr(e.b)
      emit4(VM_SETP, o, v, node(e))
      return v
    if t.kind == :member && !t.has?(F_COMPUTED) && t.a.kind != :super && t.b.kind != :private_name && WK_AOPS[op] != nil
      # o.k op= v: o, its current o.k, v, the operator, then the store
      o = expr(t.a)
      o = keep_args(o, [e.b])
      cur = temp()
      emit4(VM_GETPA, cur, o, node(e))
      rhs = expr(e.b)
      v = temp()
      binop(WK_AOPS[op], v, cur, rhs, e)
      emit4(VM_SETP, o, v, node(e))
      return v
    if op == "=" && (t.kind == :array_pattern || t.kind == :object_pattern)
      v = expr(e.b)
      v = keep_args(v, [t])
      emit4(VM_BIND, node(t), v, 0)
      return v
    eval(e)

  # r, copied to a temporary when it is a local's register that `later` may write before r is used.
  -> keep(r, later)
    if r >= 0 && r < @jf.nlocals && wk_vm_writes_any_local?(later)
      t = temp()
      emit3(VM_MOV, t, r)
      return t
    r

  # e's value, computed straight into register dst when e is an operator over operands
  # already in registers (no other write can come between).
  -> expr_into(e, dst)
    e = e ## JsNode
    if e.kind == :binary && e.a.kind != :private_name && e.a.kind != :binary
      c = WK_OPS[e.str]
      a = expr(e.a)
      a = keep(a, e.b)
      b = expr(e.b)
      binop(c, dst, a, b, e)
      return dst
    expr(e)

  -> binop(c, d, a, b, e)
    if c == 1
      emit4(VM_ADD, d, a, b)
    elsif c == 2
      emit4(VM_SUB, d, a, b)
    elsif c == 3
      emit4(VM_MUL, d, a, b)
    elsif c == 6
      emit4(VM_LT, d, a, b)
    elsif c == 7
      emit4(VM_GT, d, a, b)
    elsif c == 8
      emit4(VM_LE, d, a, b)
    elsif c == 9
      emit4(VM_GE, d, a, b)
    elsif c == 10
      emit4(VM_SEQ, d, a, b)
    elsif c == 11
      emit4(VM_SNE, d, a, b)
    elsif c == 4 || c == 5 || (c >= 14 && c <= 19)
      emit4(WK_VM_ARITH[c], d, a, b)
    else
      @code.push(VM_BIN)
      @code.push(d)
      @code.push(a)
      @code.push(b)
      @code.push(c)
      @code.push(node(e))
    nil

  -> binary(e)
    e = e ## JsNode
    if e.a.kind == :private_name
      return eval(e)
    c = WK_OPS[e.str]
    a = expr(e.a)
    a = keep(a, e.b)
    b = expr(e.b)
    t = temp()
    binop(c, t, a, b, e)
    t

  # Jumps to target (a hole filled by the caller when -1) when e is falsy, with the
  # comparison fused into the jump for the relational and strict-equality operators.
  -> cond_jump_false(e, target)
    e = e ## JsNode
    m = @ntemp
    if e.kind == :binary && e.a.kind != :private_name
      c = WK_OPS[e.str]
      jop = -1
      jop = VM_JNLT if c == 6
      jop = VM_JNGT if c == 7
      jop = VM_JNLE if c == 8
      jop = VM_JNGE if c == 9
      jop = VM_JNSEQ if c == 10
      jop = VM_JNSNE if c == 11
      if jop >= 0
        a = expr(e.a)
        a = keep(a, e.b)
        b = expr(e.b)
        emit4(jop, a, b, target)
        free_to(m)
        return nil
    if e.kind == :unary && e.str == "!"
      r = expr(e.a)
      emit3(VM_JT, r, target)
      free_to(m)
      return nil
    r = expr(e)
    emit3(VM_JF, r, target)
    free_to(m)
    nil

  -> member(e)
    e = e ## JsNode
    if e.has?(F_ARGS_LEN) || e.a.kind == :super || e.b.kind == :private_name
      return eval(e)
    o = expr(e.a)
    t = temp()
    if e.has?(F_COMPUTED)
      o = keep(o, e.b)
      i = expr(e.b)
      emit5(VM_GETE, t, o, i, node(e))
      return t
    emit4(VM_GETP, t, o, node(e))
    t

  -> call(e)
    e = e ## JsNode
    c = e.a ## JsNode
    n = e.list.size
    return eval(e) if e.has?(F_TAIL) || n > 4 || wk_has_spread?(e.list) || c.kind == :super || c.kind == :chain || (e.d != nil && e.d.is_a?(JaScope))
    ce = node(e)
    emit2(VM_POS, ce)
    f = -1
    this = konst(nil)
    if c.kind == :member
      return eval(e) if c.a.kind == :super || c.b.kind == :private_name || c.has?(F_COMPUTED)
      o = expr(c.a)
      o = keep_args(o, e.list)
      f = temp()
      @code.push(VM_GETM)
      @code.push(f)
      @code.push(o)
      @code.push(node(c))
      @code.push(ce)
      this = o
    else
      f = c.kind == :ident ? read_ref(c) : expr(c)
      f = keep_args(f, e.list)
    args = []
    i = 0
    while i < n
      r = expr(e.list[i])
      rest = []
      j = i + 1
      while j < n
        rest.push(e.list[j])
        j += 1
      r = keep_args(r, rest)
      args.push(r)
      i += 1
    u = konst(nil)
    while args.size < 4
      args.push(u)
    d = temp()
    @code.push(VM_CALL)
    @code.push(d)
    @code.push(f)
    @code.push(this)
    @code.push(ce)
    @code.push(n)
    @code.push(args[0])
    @code.push(args[1])
    @code.push(args[2])
    @code.push(args[3])
    d

  -> keep_args(r, list)
    i = 0
    while i < list.size
      if r >= 0 && r < @jf.nlocals && wk_vm_writes_any_local?(list[i])
        t = temp()
        emit3(VM_MOV, t, r)
        return t
      i += 1
    r

  -> update_ident(e, want)
    e = e ## JsNode
    t = e.a ## JsNode
    ref = t.x ## JaRef
    b = ref.binding
    lr = local_reg(ref)
    op = e.str == "++" ? VM_INC : VM_DEC
    if lr != nil && b.kind != :const && b.kind != :class_inner && b.kind != :self
      emit3(VM_TDZ, lr, node(ref)) if tdz?(b)
      if !want || e.has?(F_PREFIX)
        emit3(op, lr, lr)
        return lr
      old = temp()
      emit3(VM_TONUM, old, lr)
      emit3(op, lr, old)
      return old
    if !want && where(ref) != nil
      cur = read_ref(t)
      nv = temp()
      emit3(op, nv, cur)
      store(ref, nv, false, t)
      return nv
    eval(e)

  -> update(e)
    e = e ## JsNode
    return update_ident(e, true) if e.a.kind == :ident
    t = e.a ## JsNode
    if t.kind == :member && !t.has?(F_COMPUTED) && t.a.kind != :super && t.b.kind != :private_name
      o = expr(t.a)
      cur = temp()
      emit4(VM_GETPA, cur, o, node(e))
      old = temp()
      emit3(VM_TONUM, old, cur)
      nv = temp()
      emit3(e.str == "++" ? VM_INC : VM_DEC, nv, old)
      emit4(VM_SETP, o, nv, node(e))
      return e.has?(F_PREFIX) ? nv : old
    eval(e)

  -> unary(e)
    e = e ## JsNode
    op = e.str
    uop = -1
    uop = VM_NOT if op == "!"
    uop = VM_NEG if op == "-"
    uop = VM_PLUS if op == "+"
    uop = VM_BITNOT if op == "~"
    if op == "typeof" && (e.a.kind != :ident || where(e.a.x) != nil)
      uop = VM_TYPEOF
    return eval(e) if uop < 0
    r = expr(e.a)
    t = temp()
    emit3(uop, t, r)
    t

  # a && b, a || b, a ?? b: the result register gets a, then b when it decides.
  -> logical(e)
    e = e ## JsNode
    t = temp()
    a = expr(e.a)
    emit3(VM_MOV, t, a)
    op = e.str
    jop = op == "&&" ? VM_JF : (op == "||" ? VM_JT : VM_JNUL)
    emit3(jop, t, -1)
    j = @code.size - 1
    b = expr(e.b)
    emit3(VM_MOV, t, b)
    patch(j, here())
    t

  -> cond(e)
    e = e ## JsNode
    t = temp()
    cond_jump_false(e.a, -1)
    j = @code.size - 1
    r = expr(e.b)
    emit3(VM_MOV, t, r)
    @code.push(VM_JMP)
    j2 = hole()
    patch(j, here())
    r2 = expr(e.c)
    emit3(VM_MOV, t, r2)
    patch(j2, here())
    t

-> wk_vm_loop_ctx(loops)
  k = loops.size - 1
  while k >= 0
    return loops[k] if loops[k].is_loop
    k -= 1
  nil

# Does subtree n contain a labelled break or continue (the register code jumps only to
# its own loops; a labelled jump leaves to the walker)?
-> wk_vm_labelled_jump?(n)
  return false if !n.is_a?(JsNode)
  k = n.kind
  return true if (k == :break || k == :continue) && n.str != nil
  return false if k == :function || k == :arrow || k == :class || k == :class_decl || k == :function_decl
  return true if wk_vm_labelled_jump?(n.a) || wk_vm_labelled_jump?(n.b) || wk_vm_labelled_jump?(n.c) || wk_vm_labelled_jump?(n.d)
  if n.list.is_a?(Array)
    i = 0
    while i < n.list.size
      return true if wk_vm_labelled_jump?(n.list[i])
      i += 1
  false

# Does statement n (run by the walker) contain a labelled break or continue to a label it
# does not itself define (one of the register code's loops)?
-> wk_vm_label_escape?(n)
  used = []
  defined = []
  wk_vm_labels_in(n, used, defined)
  i = 0
  while i < used.size
    return true if !defined.include?(used[i])
    i += 1
  false

-> wk_vm_labels_in(n, used, defined)
  return nil if !n.is_a?(JsNode)
  k = n.kind
  return nil if k == :function || k == :arrow || k == :class || k == :class_decl || k == :function_decl
  used.push(n.str) if (k == :break || k == :continue) && n.str != nil
  defined.push(n.str) if k == :labeled
  wk_vm_labels_in(n.a, used, defined)
  wk_vm_labels_in(n.b, used, defined)
  wk_vm_labels_in(n.c, used, defined)
  wk_vm_labels_in(n.d, used, defined)
  if n.list.is_a?(Array)
    i = 0
    while i < n.list.size
      wk_vm_labels_in(n.list[i], used, defined)
      i += 1
  nil

# Can evaluating n assign binding b (an assignment, update or declaration naming it)?
-> wk_vm_writes?(n, b)
  return false if !n.is_a?(JsNode)
  k = n.kind
  return false if k == :function || k == :arrow || k == :class
  if (k == :assign || k == :update) && n.a.is_a?(JsNode) && n.a.kind == :ident
    return true if n.a.x != nil && wk_same?(n.a.x.binding, b)
  return true if k == :assign && n.a.is_a?(JsNode) && n.a.kind != :ident && n.a.kind != :member
  return true if wk_vm_writes?(n.a, b) || wk_vm_writes?(n.b, b) || wk_vm_writes?(n.c, b) || wk_vm_writes?(n.d, b)
  if n.list.is_a?(Array)
    i = 0
    while i < n.list.size
      return true if wk_vm_writes?(n.list[i], b)
      i += 1
  false

# Can evaluating n assign any binding (any assignment, update or pattern)?
-> wk_vm_writes_any_local?(n)
  return false if !n.is_a?(JsNode)
  k = n.kind
  return false if k == :function || k == :arrow || k == :class
  return true if k == :assign || k == :update
  return true if wk_vm_writes_any_local?(n.a) || wk_vm_writes_any_local?(n.b) || wk_vm_writes_any_local?(n.c) || wk_vm_writes_any_local?(n.d)
  if n.list.is_a?(Array)
    i = 0
    while i < n.list.size
      return true if wk_vm_writes_any_local?(n.list[i])
      i += 1
  false

-> wk_vm_reads_local?(n)
  n.is_a?(JsNode) && n.kind == :ident
