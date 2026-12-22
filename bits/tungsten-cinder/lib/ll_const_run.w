# Bounded evaluation of small, closed integer programs at link time.
# Interpret the actual SSA operations, including the tag checks and overflow
# branches in the front end's arithmetic helpers. A taken slow path, unknown
# value, unexpected effect or exhausted budget leaves the whole module alone.
+ LLConstantRun
  -> new(@src, @info)
    @ptr = cinder_heap_str_ptr(wvalue_bits(@src) ## i64)
    @functions = {}
    @steps = 12000
    @outputs = []
    @phase = :entry
    @slots = {}
    @tables = []
    @owners = []

  -> value(values, kind, v)
    return ll_wrap_i64(v) if kind == LLOP_IMM
    return values[v] if kind == LLOP_VAL
    nil

  -> scalar(ins, values)
    ty = ins.ty
    return nil if ty != LLTY_I64 && ty != LLTY_I1
    op = ins.op
    a = value(values, ins.k0, ins.v0)
    return nil if a == nil
    if op == :select
      return value(values, ins.k1, ins.v1) if a == 1
      return value(values, ins.k2, ins.v2) if a == 0
      return nil
    b = value(values, ins.k1, ins.v1)
    return nil if b == nil
    return ll_eval_icmp_imm(ins.pred, a, b, ty) if op == :icmp
    if op == :and || op == :or || op == :xor
      x = op == :and ? (a & b) : (op == :or ? (a | b) : (a ^ b))
      return ty == LLTY_I1 ? (x & 1) : ll_wrap_i64(x)
    return nil if ty != LLTY_I64
    return ll_wrap_i64(a + b) if op == :add
    return ll_wrap_i64(a - b) if op == :sub
    return ll_wrap_i64(a * b) if op == :mul
    return nil if b < 0 || b >= 64
    return ll_wrap_i64(a << b) if op == :shl
    return ll_wrap_i64(a >> b) if op == :ashr
    return ll_wrap_i64((a & 0xFFFFFFFFFFFFFFFF) >> b) if op == :lshr
    nil

  # A memo table must be private, initialized here and used with just
  # one function. Never treat a load from arbitrary storage as constant.
  -> memo_call(args, values, depth)
    return nil if args.size() != 3 || args[0][0] != LLTY_PTR || args[0][1] != LLOP_VAL
    return nil if args[1][0] != LLTY_PTR || args[1][1] != LLOP_SYM || args[2][0] != LLTY_I64
    t = values[args[0][2]]
    return nil if t == nil || t < 0 || t >= @tables.size()
    target = args[1][2]
    return nil if @owners[t] != nil && @owners[t] != target
    @owners[t] = target
    x = value(values, args[2][1], args[2][2])
    return nil if x == nil
    table = @tables[t]
    cached = table[x]
    return cached if cached != nil
    r = execute(target, [x], depth + 1)
    table[x] = r if r != nil
    r

  -> invoke(ins, values, depth)
    return nil if ins.k0 != LLOP_SYM || ins.ty2 >= 0
    sid = ins.v0
    args = ins.extra != nil ? ins.extra : []
    if @info.sym_kind[sid] == LLSYM_DEF_FN
      return nil if ins.ty != LLTY_I64 || args.size() > 8
      actual = []
      i = 0
      while i < args.size()
        arg = args[i]
        return nil if arg[0] != LLTY_I64
        x = value(values, arg[1], arg[2])
        return nil if x == nil
        actual.push(x)
        i += 1
      return execute(sid, actual, depth + 1)
    return nil if @info.sym_kind[sid] != LLSYM_EXT_FN
    name = @info.sym_list[sid]
    return nil if @phase == :finished
    if name == "__w_memo_call1_i64" && ins.ty == LLTY_I64
      return memo_call(args, values, depth)
    return nil if depth != 0
    if name == "w_preflight" && @phase == :entry && args.size() == 0 && ins.ty == LLTY_VOID
      @phase = :setup
      return 0
    if name == "w_trace_tables" && @phase == :setup && ins.ty == LLTY_VOID
      return 0
    if name == "w_memo_init" && @phase == :setup && args.size() == 1 && ins.ty == LLTY_PTR
      return nil if args[0][0] != LLTY_PTR || args[0][1] != LLOP_IMM || args[0][2] != 0
      return nil if @tables.size() >= 16
      @tables.push({})
      @owners.push(nil)
      return @tables.size() - 1
    if name == "w_slab_freeze_safe" && @phase == :setup && args.size() == 0 && ins.ty == LLTY_I64
      @phase = :running
      return 0
    if name == "w_puts" && @phase == :running && args.size() == 1 && ins.ty == LLTY_I64
      return nil if args[0][0] != LLTY_I64 || @outputs.size() >= 16
      x = value(values, args[0][1], args[0][2])
      return nil if x == nil || (x >> 48) != -6
      @outputs.push((ll_wrap_i64(x << 16) >> 16).to_s())
      return 0
    if name == "w_scheduler_run" && @phase == :running && args.size() == 0 && ins.ty == LLTY_VOID
      @phase = :finished
      return 0
    nil

  # Read every incoming operand before writing any destinations. Backedges
  # can swap values, and every edge inspected counts against the budget.
  -> enter?(phis, prev, values)
    incoming = []
    i = 0
    while i < phis.size()
      phi = phis[i]
      return false if phi.ty != LLTY_I64 && phi.ty != LLTY_I1
      @steps -= phi.extra.size() + 1
      return false if @steps < 0
      x = nil
      j = 0
      while j < phi.extra.size()
        edge = phi.extra[j]
        if edge[0] == prev
          x = value(values, edge[1], edge[2])
          break
        j += 1
      return false if x == nil
      incoming.push(x)
      i += 1
    i = 0
    while i < phis.size()
      values[phis[i].dst] = incoming[i]
      i += 1
    true

  -> execute(sid, actual, depth)
    return nil if depth > 64
    f = @functions[sid]
    if f == nil
      idx = @info.fn_span_by_sym_id[sid]
      return nil if idx == nil || @functions.size() >= 24
      f = ll_parse_function(@src, @ptr, @info, @info.fn_spans[idx], false)
      return nil if f.n_vals > 512
      return nil if depth > 0 && f.ret_ty != LLTY_I64
      @functions[sid] = f
    return nil if f.n_params != actual.size() || (depth > 0 && !f.is_internal)
    values = Array.new(f.n_vals, nil)
    i = 0
    while i < actual.size()
      return nil if f.param_tys[i] != LLTY_I64
      values[i] = actual[i]
      i += 1
    bi = 0
    prev = -1
    while @steps > 0
      block = f.blocks[bi]
      return nil if block == nil
      return nil if block.phis.size() > 0 && !enter?(block.phis, prev, values)
      prev = bi
      ops = block.insts
      @steps -= ops.size() + 1
      return nil if @steps < 0
      i = 0
      while i < ops.size()
        ins = ops[i]
        op = ins.op
        if op == :ret
          return value(values, ins.k0, ins.v0)
        if op == :br
          bi = ins.v0
          break
        if op == :cond_br
          cond = value(values, ins.k0, ins.v0)
          return nil if cond != 0 && cond != 1
          bi = cond == 1 ? ins.v1 : ins.v2
          break
        if op == :call
          r = invoke(ins, values, depth)
        elsif op == :store && ins.ty == LLTY_PTR && ins.k1 == LLOP_SYM && ins.k0 == LLOP_VAL
          return nil if depth != 0 || @phase != :setup || @slots[ins.v1] != nil
          sym = @info.sym_list[ins.v1]
          return nil if !sym.ends_with?(".memo") || @src.index("\n@" + sym + " = internal global ptr null\n") == nil
          r = values[ins.v0]
          @slots[ins.v1] = r
        elsif op == :load && ins.ty == LLTY_PTR && ins.k0 == LLOP_SYM
          r = @slots[ins.v0]
        else
          r = scalar(ins, values)
        return nil if r == nil
        values[ins.dst] = r if ins.dst >= 0
        i += 1
      return nil if i == ops.size()
    nil

  -> rewrite
    sid = @info.sym_to_id["main"]
    return nil if sid == nil || @info.mod_asm_lines.size() > 0
    idx = @info.fn_span_by_sym_id[sid]
    return nil if idx == nil
    span = @info.fn_spans[idx]
    return nil if !span[0].starts_with?("define i32 @main()")
    status = execute(sid, [], 0)
    return nil if status != 0 || @phase != :finished || @outputs.size() == 0
    # No operation in the trace can start a task. Keep preflight and
    # freeze, and use the same stdout stream and writes as w_puts.
    lines = StringBuffer(512)
    decls = StringBuffer(256)
    decls << "declare i64 @__rt_stdout_ptr()\ndeclare i64 @fwrite(ptr, i64, i64, ptr)\ndeclare i32 @fputc(i32, ptr)\n"
    lines << "__entry:\n  call void @w_preflight()\n  %frozen = call i64 @w_slab_freeze_safe()\n"
    k = 0
    @outputs.each ->(digits)
      n = k.to_s()
      len = digits.size().to_s()
      decls << "@.__cinder_digits_" + n + " = private constant \[" + len + " x i8] c\"" + digits + "\"\n"
      lines << "  %stream" + n + " = call i64 @__rt_stdout_ptr()\n"
      lines << "  %out" + n + " = inttoptr i64 %stream" + n + " to ptr\n"
      lines << "  call i64 @fwrite(ptr @.__cinder_digits_" + n + ", i64 1, i64 " + len + ", ptr %out" + n + ")\n"
      lines << "  call i32 @fputc(i32 10, ptr %out" + n + ")\n"
      k += 1
    lines << "  ret i32 0\n}"
    @src.slice(0, span[1]) + lines.to_s() + @src.slice(span[2], cinder_blen(@src) - span[2]) + "\n" + decls.to_s()

-> ll_fold_closed_program(src, is_macho)
  return nil if cinder_blen(src) > 262144 || !src.starts_with?("; Tungsten compiled module (WIRE pipeline)")
  return nil if src.index("define i32 @main()") == nil || src.index("call i64 @w_puts(") == nil
  return nil if src.index(" asm ") != nil || src.index(" asm\t") != nil || src.index("llvm.global_") != nil
  return nil if src.index("volatile ") != nil || src.index("atomic ") != nil
  return nil if src.index(".__cinder_digits_") != nil
  writer = is_macho ? MachO64Writer.new() : Elf64Writer.new(ELF_EM_AARCH64)
  info = ll_scan_module_and_emit_globals(src, writer, is_macho)
  return nil if info.sym_to_id["__rt_stdout_ptr"] != nil || info.sym_to_id["fwrite"] != nil || info.sym_to_id["fputc"] != nil
  LLConstantRun.new(src, info).rewrite()
