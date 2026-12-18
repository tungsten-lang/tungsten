use wire_native
use wire_values
use wire_leaf

# Use the same boxed array allocators as Tungsten's literal lowering.
# The symbol addresses are linked into the CLI even under full LTO.
fn rb_wire_array_address(count) (i64) i64
  ll <<~IR
    %empty = icmp eq i64 %count, 0
    %fn = select i1 %empty, ptr @w_array_new_empty, ptr @w_array_new_uninit_sized
    %address = ptrtoint ptr %fn to i64
    ret i64 %address
  IR

# Only simple assignment constructors qualify. The normal Class#new
# path must have observed the generic allocator, and reopening the
# class invalidates the dispatch cache like any other method change.
+ RbWireConstructor
  -> new(@keys, @args)
    nil

  -> .resolve(vm, klass, argc)
    return nil if klass.struct_members != nil
    return nil if !klass.initialized || klass.attached != nil
    return nil if vm.lookup_method_on(klass, "new") != nil
    init = klass.lookup_method("initialize")
    if init == nil
      return argc == 0 ? RbWireConstructor.new([], []) : nil
    return nil if init.undefined || init.native_fn != nil
    code = vm.method_bytecode(init)
    return nil if code == nil || code.arity != argc || code.nops > 32
    words = code.instructions ## i64[]
    source = {}
    keys = []
    args = []
    i = 0
    while i < argc
      source[i] = i
      i += 1
    pc = 0
    while pc < code.nops
      op = words[pc * 4]
      a = words[pc * 4 + 1]
      b = words[pc * 4 + 2]
      case op
      when RB_OP_MOV
        source[a] = source[b]
      when RB_OP_IVAR_SET
        return nil if source[b] == nil
        keys.push(code.names[a])
        args.push(source[b])
      when RB_OP_RET
        return RbWireConstructor.new(keys, args)
      else
        return nil
      pc += 1
    nil

  # The last assignment to a field wins. An unset reader returns nil.
  -> argument(key)
    i = @keys.size - 1
    while i >= 0
      return @args[i] if @keys[i] == key
      i -= 1
    -1

  -> allocate(machine, klass, stack, base, scope)
    vm = machine ## RbVM
    space = vm.space ## RbObjectSpace
    obj = space.track(RbObject.new(klass), scope) ## RbObject
    fields = obj.ivars ## hash
    regs = stack ## array
    keys = @keys ## array
    args = @args ## array
    i = 0 ## i64
    while i < keys.size
      fields[keys[i]] = regs[base + args[i]]
      i += 1
    obj

# One ordinary send at a span boundary. Retain two bytecode targets
# so alternating receiver classes do not evict one another on every
# iteration. Misses go to the unchanged VM instruction before effects.
+ RbWireSend
  -> new(code, pc)
    bc = code ## RbBytecode
    words = bc.instructions ## i64[]
    @dst = words[4 * pc + 1]
    @site = bc.sites[pc]
    @explicit = words[4 * pc] == RB_OP_SEND
    if @explicit
      @receiver = words[4 * pc + 2]
      @name = bc.names[words[4 * pc + 3]]
      args = bc.aux[pc]
      @base = args[0]
      @argc = args[1]
    else
      @name = bc.names[words[4 * pc + 2]]
      @base = words[4 * pc + 3]
      @argc = bc.aux[pc]
    @epoch = -1

  -> run(machine, recv, stack, fp, scope, compiler)
    vm = machine ## RbVM
    regs = stack ## array
    jit = compiler ## RbWireJit
    base = (fp ## i64) + (@base ## i64)
    argc = @argc ## i64
    if argc > 0
      last = regs[base + argc - 1]
      return false if !last.is_a?(Integer) && last.is_a?(RbHash) && last.keyword_args
    receiver = @explicit ? regs[fp + @receiver] : recv
    if receiver.is_a?(RbObject)
      obj = receiver ## RbObject
      key = obj.singleton_cls == nil ? obj.klass : obj.singleton_cls
      constructing = false
    elsif receiver.is_a?(RbClass) && @name == "new" && @explicit
      # A first construction needs normal allocator selection. Do not
      # cache that cold miss, since the method epoch need not change.
      return false if !receiver.ordinary_allocator || vm.loader.extensions.has_allocators || vm.space.tracing
      key = receiver
      constructing = true
    else
      return false
    if @epoch != vm.method_epoch
      @key = nil
      @other = nil
      @epoch = vm.method_epoch
    if wvalue_bits(key) == wvalue_bits(@key) && @ctor == constructing
      target = @target
    elsif wvalue_bits(key) == wvalue_bits(@other) && @other_ctor == constructing
      target = @other_target
    else
      if constructing
        target = RbWireConstructor.resolve(vm, key, @argc)
      else
        target = vm.direct_target(receiver, @name, @argc, @explicit, @argc == 0)
      @other = @key
      @other_ctor = @ctor
      @other_target = @target
      @key = key
      @ctor = constructing
      @target = target
    return false if target == nil
    if constructing
      regs[fp + @dst] = target.allocate(vm, receiver, regs, base, scope)
      jit.constructors += 1
    elsif argc == 0 && target.is_a?(RbMethod)
      regs[fp + @dst] = obj.ivars[target.attr_ivar]
    else
      regs[fp + @dst] = vm.run_direct(target, receiver, regs, base, @site, scope, nil)
    jit.direct_sends += 1
    true

# Cross into Tungsten with a raw PC. The context belongs to this
# invocation, including recursive calls through the same native code.
fn rb_wire_callback(context, pc) (i64 i64) i64
  Tungsten.export!("w_rb_wire_callback", "i64", keep: true)
  invocation = wvalue_from_bits(context) ## RbWireCallback
  invocation.resume(pc) ? 1 : 0

fn rb_wire_callback_address(dummy) (i64) i64
  ll <<~IR
    %address = ptrtoint ptr @w_rb_wire_callback to i64
    ret i64 %address
  IR

+ RbWireCallback
  ro :failure

  -> new(@vm, @bc, @recv, @stack, @start, @scope, @jit, @stops, @sends, @allocating, @native)
    @epoch = @vm.method_epoch
    @failure = nil

  -> resume(index)
    vm = @vm ## RbVM
    jit = @jit ## RbWireJit
    stops = @stops ## i64[]
    sends = @sends ## array
    pc = index ## i64
    # Catch signals before unwinding across the native frame. The
    # caller rethrows only after Cinder has returned to the VM.
    begin
      jit.callbacks += 1
      last = stops[pc]
      site = sends[pc] ## RbWireSend
      first = pc
      if site != nil && site.run(vm, @recv, @stack, @start, @scope, jit)
        first += 1
      if first < last
        vm.run_frame(@bc, @recv, @start, @scope, nil, first, last)
      return vm.method_epoch == @epoch && vm.wire_enabled?(@scope) && wvalue_bits(@stack) == wvalue_bits(vm.reg_stack) &&
             (!@allocating || !vm.space.tracing) && (@native == nil || @native.valid?())
    rescue signal
      @failure = signal
      false

# When a loop needs Ruby services, keep the real register frame as its
# only state. A synchronous call can allocate, raise, re-enter this code,
# change operator definitions or start tracing. Never keep an unboxed
# Ruby value or a speculative collection update across such a call.
+ RbWireCallCompiler < RbWireCompiler
  ro :stops, :allocations, :array_reads, :spans, :sends, :native, :avoided, :values, :leaf

  -> new(@bc, @region, @vm, @stack, @start, @receiver)
    @native = RbWireNativeSites.new(@vm, @bc)
    @first = @region.first
    @stop = @region.stop
    @ops = Array.new(@stop + 1, nil)
    @stops = i64[@stop + 1]
    @sends = Array.new(@stop + 1, nil)
    @targets = {}
    @allocations = 0
    @array_reads = 0
    @spans = 0
    @avoided = false
    @leaf = nil

  # Input values select a specialization, never prove a type. Native
  # new sites compare the actual class and text sites check the receiver.
  -> sample(reg, fact)
    if fact != nil
      return fact.literal if fact.kind == :class_literal
      return nil if fact.kind != :input
      reg = fact.dst
    return nil if reg >= @bc.local_names.size
    @stack[@start + reg]

  -> specialize(pc, facts, original)
    return original if original != nil && original.kind == :resume
    words = @bc.instructions ## i64[]
    op = words[4 * pc]
    a = words[4 * pc + 1]
    b = words[4 * pc + 2]
    c = words[4 * pc + 3]
    case op
    when RB_OP_CONST_GET
      return @native.class_literal(a, @bc.names[b])
    when RB_OP_STR_LIT
      lit = @bc.consts[b]
      frozen = c == 2 ? :chilled : c == 1
      site = RbWireTextSite.new(@vm, nil, lit[0], lit[1], frozen, @bc.sites[pc])
      return @native.text(a, -1, -1, site)
    when RB_OP_SEND
      name = @bc.names[c]
      args = @bc.aux[pc]
      source = facts[b]
      return @native.constructor(a, b, sample(b, source), args) if name == "new"
      return nil if args[1] != 0
      return @native.reader(a, b, source.literal, name) if source != nil && source.kind == :construct
      return nil if name != "bytesize" && name != "empty?"
    when RB_OP_SIZE then name = @bc.names[c]
    when RB_OP_NOT
      source = facts[b]
      return nil if source == nil || source.kind != :text || source.literal.name != "empty?"
      return @native.negate_empty(a, b)
    when RB_OP_TO_I then name = "to_i"
    when RB_OP_SHL, RB_OP_SHL_LITERAL then name = "<<"
    when RB_OP_ADD then name = "+"
    else
      return original
    source = facts[b]
    fresh = source != nil && source.kind == :text && source.literal.string_result?()
    if !fresh && !sample(b, source).is_a?(RbString)
      # A join loses the freshness proof, but a monomorphic bytecode
      # cache can still suggest a guarded operation. builtin_at uses
      # mask 2 for String alone. Ordinary sends cache the actual class.
      return original if op == RB_OP_ADD || @bc.ic_epoch[pc] != @vm.method_epoch
      cached = @bc.ic_cls[pc]
      if op == RB_OP_SEND
        return original if wvalue_bits(cached) != wvalue_bits(@vm.c_string)
      elsif cached != 2
        return original
    if op == RB_OP_SHL_LITERAL
      literal = @bc.sites[pc]
      enc = @vm.literal_encoding(literal.a, literal.c)
      site = RbWireTextSite.new(@vm, name, literal.a, enc)
    else
      site = RbWireTextSite.new(@vm, name)
    other = op == RB_OP_SHL || op == RB_OP_ADD ? c : -1
    @native.text(a, b, other, site)

  # A branch, join or Ruby call ends facts about fresh allocations.
  -> fresh_values
    facts = {}
    pending = nil
    pc = @first
    while pc < @stop
      if @targets.has_key?(pc)
        facts = {}
        pending = nil
      ins = specialize(pc, facts, @ops[pc])
      if pending != nil && ins != nil && ins.kind == :text && ins.literal.name == "<<" && ins.right < 0 && facts[ins.left] == pending
        lit = @bc.sites[pc]
        if pending.literal.join_literal(lit.a, @vm.literal_encoding(lit.a, lit.c))
          ins = RbWireOp.new(:mov, ins.dst, ins.left)
      if ins == nil || ins.kind != :mov
        pending = ins != nil && ins.kind == :text && ins.literal.name == nil ? ins : nil
      @ops[pc] = ins
      if ins != nil && (ins.kind == :get || ins.kind == :size)
        source = facts[ins.left]
        item = facts[ins.right]
        lowered = nil
        if source != nil && source.kind == :array
          n = source.literal
          if ins.kind == :size
            lowered = RbWireOp.new(:literal, ins.dst, -1, -1, n)
          elsif item != nil && item.kind == :literal && rb_wire_type(item.literal) == :i64
            index = item.literal
            index += n if index < 0
            if index >= 0 && index < n
              lowered = RbWireOp.new(:fresh_get, ins.dst, ins.left, -1, index)
            else
              lowered = RbWireOp.new(:literal, ins.dst, -1, -1, nil)
        @array_reads += 1 if lowered != nil
        @ops[pc] = lowered
        ins = lowered
      if ins == nil || ins.target >= 0 || ins.kind == :resume
        facts = {}
      elsif ins.kind == :mov
        source = facts[ins.left]
        facts[ins.dst] = source == nil ? RbWireOp.new(:input, ins.left) : source
      elsif ins.kind == :neg
        # The bytecode for a negative index applies unary minus to an
        # integer literal. Keep its normal operator and overflow guards.
        arg = facts[ins.left]
        facts[ins.dst] = nil
        if arg != nil && arg.kind == :literal && rb_wire_type(arg.literal) == :i64
          facts[ins.dst] = RbWireOp.new(:literal, ins.dst, -1, -1, -arg.literal)
      else
        facts[ins.dst] = ins
      pc = @region.exits.has_key?(pc) ? @region.exits[pc] : pc + 1

  # A join can lose a receiver's provenance even when it selects just
  # two inputs. Only unchanged locals may supply the identity guards.
  -> specialize_leaf
    return nil if @native.used?() || @allocations > 0 || @region.exits.size != 0
    words = @bc.instructions ## i64[]
    written = {}
    send = -1
    pc = @first
    while pc < @stop
      op = @ops[pc]
      if op == nil
        kind = words[pc * 4]
        return nil if send >= 0 || (kind != RB_OP_SEND && kind != RB_OP_CALL_SELF)
        send = pc
      elsif op.dst >= 0
        written[op.dst] = true
      pc += 1
    return nil if send < 0
    dst = words[4 * send + 1]
    b = words[4 * send + 2]
    c = words[4 * send + 3]
    site = RbWireLeafSite.new()
    if words[4 * send] == RB_OP_CALL_SELF
      argc = @bc.aux[send]
      return nil if argc > 1 || !site.add(@vm, @receiver, @bc.names[b], -1, argc)
      source = -1
      base = argc == 0 ? -1 : c
    else
      args = @bc.aux[send]
      argc = args[1]
      return nil if argc > 1
      source = b
      base = argc == 0 ? -1 : args[0]
      i = 0
      while i < @bc.local_names.size
        if i != dst && !written.has_key?(i)
          return nil if !site.add(@vm, @stack[@start + i], @bc.names[c], i, argc)
        i += 1
    return nil if site.targets.size == 0
    @leaf = site
    @ops[send] = RbWireOp.new(:leaf, dst, source, base)

  # Decode branches before grouping straight-line bytecode. No branch
  # can enter a callback halfway through, or skip part of an exit.
  -> plan
    words = @bc.instructions ## i64[]
    interesting = false
    pc = @first
    while pc < @stop
      if @region.exits.has_key?(pc)
        @ops[pc] = RbWireOp.new(:resume, -1)
        pc = @region.exits[pc]
        next
      op = words[pc * 4]
      case op
      when RB_OP_ARRAY_NEW
        interesting = true
        @allocations += 1
        @ops[pc] = RbWireOp.new(:array, words[pc * 4 + 1], words[pc * 4 + 2], -1, words[pc * 4 + 3])
      when RB_OP_SEND, RB_OP_CALL_SELF, RB_OP_HASH_NEW, RB_OP_STR_LIT, RB_OP_SHL, RB_OP_SHL_LITERAL, RB_OP_MATCH, RB_OP_TO_I
        interesting = true
      when RB_OP_RET, RB_OP_YIELD, RB_OP_ENV_GET, RB_OP_ENV_SET
        return false
      when RB_OP_NIL, RB_OP_BOOL
        @ops[pc] = RbWireOp.new(:literal, words[pc * 4 + 1], -1, -1, op == RB_OP_NIL ? nil : words[pc * 4 + 2] != 0)
      when RB_OP_IDX_SET
        # These may invoke Ruby and must see any intervening mutations.
        @ops[pc] = nil
      else
        ins = RbWireOp.decode(@bc, pc)
        @ops[pc] = ins
        if ins != nil && ins.target >= 0
          return false if ins.target < @first || ins.target > @stop
          @targets[ins.target] = true
      pc += 1
    fresh_values()
    return false if !interesting && @native.strings == 0
    specialize_leaf()
    @ops[@stop] = RbWireOp.new(:resume, -1)
    pc = @first
    while pc < @stop
      last = pc + 1
      if @region.exits.has_key?(pc)
        last = @region.exits[pc]
      elsif @ops[pc] == nil
        @spans += 1
        op = words[pc * 4]
        if op == RB_OP_SEND || op == RB_OP_CALL_SELF
          @sends[pc] = RbWireSend.new(@bc, pc)
        while last < @stop && !@targets.has_key?(last)
          ins = @ops[last]
          break if ins != nil && ins.kind != :mov && ins.kind != :literal
          last += 1
      @stops[pc] = last
      pc = last
    true

  -> read_reg(index)
    pos = @wf.emit_bin(:add_i64, 1, @wf.emit_const_i64(index))
    @wf.emit_ta_get(@ptr, pos, 64)

  -> write_reg(index, raw)
    pos = @wf.emit_bin(:add_i64, 1, @wf.emit_const_i64(index))
    @wf.emit_ta_set(@ptr, pos, raw, 64)

  # The register window holds the evaluated elements, including GC
  # roots. Fill all slots before publishing the new array. There are
  # no calls, side exits or safepoints between allocation and the store.
  -> array_literal(ins)
    n = ins.literal
    return @wf.emit_call_c("ruby_wire_empty", [], :i64) if n == 0
    args = [@wf.emit_const_i64(65), @wf.emit_const_i64(n)]
    arr = @wf.emit_call_c("ruby_wire_array", args, :i64)
    slots = @wf.emit_arr_ptr(arr, 64)
    i = 0
    while i < n
      @wf.emit_ta_set(slots, @wf.emit_const_i64(i), read_reg(ins.left + i), 64)
      i += 1
    arr

  # A guard failure returns the exact unexecuted PC. All earlier
  # effects are visible in the frame and must never be rolled back.
  -> side_exit(pc)
    exit_block = block()
    current = @wf.cur_block
    @wf.set_block(exit_block)
    @wf.emit_ret(@wf.emit_const_i64(-1 - pc))
    @wf.set_block(current)
    exit_block

  # Callback-free regions can use the third argument for a private
  # boxed array. Its count starts at boxed zero. Fuel bounds the count
  # well below the i48 limit, so increment the payload directly.
  -> saved(index)
    @wf.emit_ta_get(@scratch, @wf.emit_const_i64(index), 64)

  -> save(index, raw)
    @wf.emit_ta_set(@scratch, @wf.emit_const_i64(index), raw, 64)

  -> snapshot(site)
    # Check for keyword arguments before touching the old snapshot.
    # A small integer cannot be a keyword hash.
    if site.argc > 0
      last = read_reg(site.base + site.argc - 1)
      tag = @wf.emit_bin(:lshr_i64, last, @wf.emit_const_i64(48))
      check = block()
      ready = block()
      @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :eq, tag, @wf.emit_const_i64(65530)), ready, check)
      @wf.set_block(check)
      ok = @wf.emit_call_c("ruby_wire_positional", [last], :i64)
      guard(@wf.emit_cmp(:icmp_i64, :ne, ok, @wf.emit_const_i64(0)))
      @wf.emit_br(ready)
      @wf.set_block(ready)
    i = 0
    while i < site.argc
      save(i + 1, read_reg(site.base + i))
      i += 1
    save(0, @wf.emit_bin(:add_i64, saved(0), @wf.emit_const_i64(1)))
    @wf.emit_const_i64(wvalue_bits(nil) ## i64)

  -> text_call(ins, value, other)
    plan = @wf.emit_const_i64(wvalue_bits(ins.literal) ## i64)
    raw = @wf.emit_call_c("ruby_wire_text", [plan, value, other], :i64)
    guard(@wf.emit_cmp(:icmp_i64, :ne, raw, @wf.emit_const_i64(0)))
    raw

  # Retain two recent receiver/result pairs for changing locals. Check
  # the result word too, since the empty key can itself be a Ruby input.
  -> keyed_query(ins, value, slots)
    none = @wf.emit_const_i64(0)
    old_key = @wf.emit_load_slot(slots[0])
    old_value = @wf.emit_load_slot(slots[1])
    first = @wf.emit_cmp(:icmp_i64, :eq, value, old_key)
    second = @wf.emit_cmp(:icmp_i64, :eq, value, @wf.emit_load_slot(slots[2]))
    other = @wf.emit_sel(:select_i64, second, @wf.emit_load_slot(slots[3]), none, :i64)
    cached = @wf.emit_sel(:select_i64, first, old_value, other, :i64)
    @wf.emit_store_slot(slots[4], cached)
    fill = block()
    ready = block()
    @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :eq, cached, none), fill, ready)
    @wf.set_block(fill)
    raw = text_call(ins, value, none)
    @wf.emit_store_slot(slots[2], old_key)
    @wf.emit_store_slot(slots[3], old_value)
    @wf.emit_store_slot(slots[0], value)
    @wf.emit_store_slot(slots[1], raw)
    @wf.emit_store_slot(slots[4], raw)
    @wf.emit_br(ready)
    @wf.set_block(ready)
    @wf.emit_load_slot(slots[4])

  -> text_value(pc, ins)
    none = @wf.emit_const_i64(0)
    value = ins.left < 0 ? none : read_reg(ins.left)
    other = ins.right < 0 ? none : read_reg(ins.right)
    keyed = @values.keyed[pc]
    return keyed_query(ins, value, keyed) if keyed != nil
    slot = @values.memo[pc]
    if slot != nil
      # Lazily evaluate on the first executed trip, never at entry.
      # A zero slot is uninitialized. No successful helper returns zero.
      fill = block()
      ready = block()
      empty = @wf.emit_cmp(:icmp_i64, :eq, @wf.emit_load_slot(slot), none)
      @wf.emit_cond_br(empty, fill, ready)
      @wf.set_block(fill)
      @wf.emit_store_slot(slot, text_call(ins, value, other))
      @wf.emit_br(ready)
      @wf.set_block(ready)
      return @wf.emit_load_slot(slot)
    if @values.append != nil
      first = block()
      done = block()
      count = saved(0)
      empty = @wf.emit_cmp(:icmp_i64, :eq, count, box_int(none))
      # x << x grows its own source, so execute every append normally.
      if ins.right >= 0
        same = @wf.emit_cmp(:icmp_i64, :eq, value, other)
        empty = @wf.emit_bin(:or_i64, empty, same)
      @wf.emit_cond_br(empty, first, done)
      @wf.set_block(first)
      text_call(ins, value, other)
      @wf.emit_br(done)
      @wf.set_block(done)
      save(0, @wf.emit_bin(:add_i64, count, @wf.emit_const_i64(1)))
      return value
    text_call(ins, value, other)

  # Values in regs and pending are WIRE value IDs. Only write to the
  # invocation's scratch slots at a successful return. A miss anywhere
  # in an arm can retry the original send without replaying a write.
  -> leaf_body(part, regs, pending, dst, after)
    i = 0
    while i < part.ops.size
      op = part.ops[i]
      x = op.left < 0 ? nil : regs[op.left]
      case op.kind
      when :mov then regs[op.dst] = x
      when :literal, :bool then regs[op.dst] = @wf.emit_const_i64(op.literal)
      when :nil then regs[op.dst] = @wf.emit_const_i64(wvalue_bits(nil) ## i64)
      when :load_field
        slot = op.literal
        regs[op.dst] = pending[slot] == nil ? int_value(saved(slot)) : pending[slot]
      when :store_field then pending[op.literal] = x
      when :neg then regs[op.dst] = checked(@wf.emit_un(:neg_i64, x))
      else
        y = op.right < 0 ? @wf.emit_const_i64(op.literal) : regs[op.right]
        regs[op.dst] = binary(op, x, y, false)
      i += 1
    test = part.branch
    if test != nil
      cond = regs[test.left]
      if test.kind != :test
        right = test.right < 0 ? @wf.emit_const_i64(test.literal) : regs[test.right]
        cond = binary(test, cond, right, false)
      yes = block()
      no = block()
      @wf.emit_cond_br(cond, yes, no)
      @wf.set_block(yes)
      leaf_body(part.yes, regs.dup(), pending.dup(), dst, after)
      @wf.set_block(no)
      return leaf_body(part.no, regs, pending, dst, after)
    i = 0
    while i < pending.size
      save(i, box_int(pending[i])) if pending[i] != nil
      i += 1
    write_reg(dst, boxed_value(regs[part.result], part.ty))
    @wf.emit_br(after)

  -> leaf_send(pc, ins, after)
    @miss = side_exit(pc)
    arg = ins.right < 0 ? nil : int_value(read_reg(ins.right))
    targets = @leaf.targets
    i = 0
    while i < targets.size
      target = targets[i]
      if target.input >= 0
        hit = block()
        other = i + 1 < targets.size ? block() : @miss
        same = @wf.emit_cmp(:icmp_i64, :eq, read_reg(ins.left), read_reg(target.input))
        @wf.emit_cond_br(same, hit, other)
        @wf.set_block(hit)
      regs = Array.new(target.frame_size, nil)
      regs[0] = arg if arg != nil
      pending = Array.new(@leaf.fields.size + 1, nil)
      leaf_body(target.body, regs, pending, ins.dst, after)
      i += 1
      @wf.set_block(other) if i < targets.size

  -> instruction(pc, ins, last)
    after = @blocks[last]
    if ins == nil
      # A zero result stops after the already committed bytecode span.
      index = @wf.emit_const_i64(pc)
      result = @wf.emit_call_c("ruby_wire_callback", [2, index], :i64)
      ok = @wf.emit_cmp(:icmp_i64, :ne, result, @wf.emit_const_i64(0))
      @wf.emit_cond_br(ok, after, side_exit(last))
      return nil
    if ins.kind == :resume
      @wf.emit_ret(@wf.emit_const_i64(pc))
      return nil
    if ins.target >= 0 && ins.target <= pc
      @miss = side_exit(pc)
      left = @wf.emit_bin(:sub_i64, @wf.emit_load_slot(@fuel), @wf.emit_const_i64(1))
      @wf.emit_store_slot(@fuel, left)
      guard(@wf.emit_cmp(:icmp_i64, :sgt, left, @wf.emit_const_i64(0)))
    case ins.kind
    when :leaf
      return leaf_send(pc, ins, after)
    when :jump
      @wf.emit_br(@blocks[ins.target])
      return nil
    when :literal, :class_literal
      raw = @wf.emit_const_i64(wvalue_bits(ins.literal) ## i64)
    when :construct
      @miss = side_exit(pc)
      expected = @wf.emit_const_i64(wvalue_bits(ins.literal.klass) ## i64)
      guard(@wf.emit_cmp(:icmp_i64, :eq, read_reg(ins.left), expected))
      if @values.creation != nil
        raw = snapshot(ins.literal)
      else
        plan = @wf.emit_const_i64(wvalue_bits(ins.literal) ## i64)
        raw = @wf.emit_call_c("ruby_wire_construct", [plan, 0, 1], :i64)
        guard(@wf.emit_cmp(:icmp_i64, :ne, raw, @wf.emit_const_i64(0)))
    when :reader
      if @values.creation != nil
        arg = @values.creation.literal.ctor.argument(ins.literal)
        raw = arg < 0 ? @wf.emit_const_i64(wvalue_bits(nil) ## i64) : saved(1 + arg)
      else
        key = @wf.emit_const_i64(wvalue_bits(ins.literal) ## i64)
        raw = @wf.emit_call_c("ruby_wire_reader", [read_reg(ins.left), key], :i64)
    when :negate_empty
      no = @wf.emit_const_i64(wvalue_bits(false) ## i64)
      raw = boxed_value(@wf.emit_cmp(:icmp_i64, :eq, read_reg(ins.left), no), :bool)
    when :text
      @miss = side_exit(pc)
      raw = text_value(pc, ins)
    when :mov
      raw = read_reg(ins.left)
    when :array
      raw = array_literal(ins)
    when :fresh_get
      slots = @wf.emit_arr_ptr(read_reg(ins.left), 64)
      raw = @wf.emit_ta_get(slots, @wf.emit_const_i64(ins.literal), 64)
    when :test
      item = read_reg(ins.left)
      present = @wf.emit_cmp(:icmp_i64, :ne, item, @wf.emit_const_i64(wvalue_bits(nil) ## i64))
      truth = @wf.emit_cmp(:icmp_i64, :ne, item, @wf.emit_const_i64(wvalue_bits(false) ## i64))
      cond = @wf.emit_bin(:and_i64, present, truth)
    else
      @miss = side_exit(pc)
      x = int_value(read_reg(ins.left))
      if ins.kind == :neg
        raw = box_int(checked(@wf.emit_un(:neg_i64, x)))
      else
        y = ins.right < 0 ? @wf.emit_const_i64(ins.literal) : int_value(read_reg(ins.right))
        cond = binary(ins, x, y, false)
        if ins.target < 0
          case ins.kind
          when :eq, :ne, :lt, :le, :gt, :ge then raw = boxed_value(cond, :bool)
          else raw = box_int(cond)
    if ins.target >= 0
      dest = @blocks[ins.target]
      @wf.emit_cond_br(cond, ins.invert ? after : dest, ins.invert ? dest : after)
    else
      write_reg(ins.dst, raw)
      @wf.emit_br(after)

  # Short loops with a cached call or hash construction on most trips
  # spend their time crossing back into bytecode. Consult only sites
  # that still require Ruby after lowering, and only in adaptive mode.
  -> callback_bound?
    return false if @spans == 0 || @bc.wire_profile == nil || @bc.wire_work == 0
    return false if @stop - @first > 32 || @native.objects > 0 || @native.strings > 0 || @allocations > 0
    profile = @bc.wire_profile ## i64[]
    pc = @first
    while pc < @stop
      last = @stops[pc]
      if @ops[pc] == nil
        while pc < last
          return true if 2 * profile[pc] >= @bc.wire_work
          pc += 1
      pc = last
    false

  -> lower
    return nil if !plan()
    @avoided = callback_bound?()
    return nil if @avoided
    if @native.objects > 0
      wire_register_jit_sym("ruby_wire_construct", rb_wire_primitive_address(0))
      wire_register_jit_sym("ruby_wire_reader", rb_wire_primitive_address(1))
      wire_register_jit_sym("ruby_wire_positional", rb_wire_primitive_address(3))
    if @native.strings > 0
      wire_register_jit_sym("ruby_wire_text", rb_wire_primitive_address(2))
    if @allocations > 0
      wire_register_jit_sym("ruby_wire_empty", rb_wire_array_address(0))
      wire_register_jit_sym("ruby_wire_array", rb_wire_array_address(1))
    wire_register_jit_sym("ruby_wire_callback", rb_wire_callback_address(0)) if @spans > 0
    @wf = WireFunc.new("ruby_calls_" + @bc.name, ["stack", "start", "callback"], [:i64, :i64, :i64], [0, 0, 0], :i64, :raw)
    @ptr = @wf.emit_arr_ptr(0, 64)
    @values = RbWireLoopValues.new(@ops, @region, @bc.local_names.size)
    if @spans == 0 && @allocations == 0 && (@native.objects > 0 || @native.strings > 0)
      @values.analyze()
    if @values.creation != nil || @values.append != nil || (@leaf != nil && (@leaf.global != nil || @leaf.fields.size > 0))
      @scratch = @wf.emit_arr_ptr(2, 64)
    @values.memo.keys.each ->(pc)
      slot = @wf.new_slot(:i64)
      @values.memo[pc] = slot
      @wf.emit_store_slot(slot, @wf.emit_const_i64(0))
    @values.keyed.keys.each ->(pc)
      slots = []
      while slots.size < 5
        slot = @wf.new_slot(:i64)
        slots.push(slot)
        @wf.emit_store_slot(slot, @wf.emit_const_i64(0))
      @values.keyed[pc] = slots
    @fuel = @wf.new_slot(:i64)
    @wf.emit_store_slot(@fuel, @wf.emit_const_i64(RB_WIRE_BUDGET))
    @blocks = Array.new(@stop + 1, nil)
    pc = @first
    while pc < @stop
      @blocks[pc] = block()
      pc = @stops[pc]
    @blocks[@stop] = block()
    @wf.emit_br(@blocks[@first])
    pc = @first
    while pc < @stop
      ins = @ops[pc]
      return nil if ins != nil && ins.target >= 0 && @blocks[ins.target] == nil
      @wf.set_block(@blocks[pc])
      instruction(pc, ins, @stops[pc])
      pc = @stops[pc]
    @wf.set_block(@blocks[@stop])
    @wf.emit_ret(@wf.emit_const_i64(@stop))
    @wf

+ RbWireCallCode
  -> new(@address, compiler)
    @leaf = compiler.leaf
    @stops = compiler.stops
    @sends = compiler.sends
    @native = compiler.native.used?() ? compiler.native : nil
    @allocating = compiler.allocations > 0 || compiler.native.objects > 0 || compiler.native.strings > 0
    @reads = compiler.array_reads > 0
    @calls = compiler.spans > 0
    @creation = compiler.values.creation
    @local = compiler.values.local
    @append = compiler.values.append

  # Commit exactly the completed operations, even on a side exit. The
  # register frame is again authoritative before any Ruby code can run.
  -> buffered(machine, registers, start)
    vm = machine ## RbVM
    stack = registers ## array
    space = vm.space ## RbObjectSpace
    creation = @creation ## RbWireOp
    return nil if creation != nil && !space.can_elide?()
    site = (creation == nil ? nil : creation.literal) ## RbWireNewSite
    state = Array.new(site == nil ? 1 : 1 + site.argc, 0)
    pc = cinder_raw_call3(@address, wvalue_bits(stack) ## i64, start, wvalue_bits(state) ## i64)
    count = state[0]
    if site != nil && count > 0
      if @local == nil
        space.elided(count)
      else
        # Root argument references in the guest frame across track's GC.
        stack[start + @local] = state
        stack[start + @local] = site.materialize(state)
    elsif @append != nil && count > 1
      value = stack[start + @append.left]
      other = @append.right < 0 ? nil : stack[start + @append.right]
      if wvalue_bits(value) != wvalue_bits(other)
        @append.literal.append_more(value, other, count - 1)
    pc

  -> run(machine, code, recv, start, env, jit)
    vm = machine ## RbVM
    bc = code ## RbBytecode
    stack = vm.reg_stack ## array
    return @leaf.run(vm, recv, start, @address) if @leaf != nil
    return nil if (@reads && !jit.arrays_ok) || (@allocating && vm.space.tracing) || (@native != nil && !@native.valid?())
    return buffered(vm, stack, start) if @creation != nil || @append != nil
    return cinder_raw_call3(@address, wvalue_bits(stack) ## i64, start, 0) if !@calls
    # A bounded VM run can materialize the deferred method scope. Share
    # it between spans instead of rebuilding it for every dynamic send.
    scope = wvalue_bits(env) == wvalue_bits(bc.def_env) ? vm.bytecode_scope(bc, recv) : env
    callback = RbWireCallback.new(vm, bc, recv, stack, start, scope, jit, @stops, @sends, @allocating, @native)
    result = cinder_raw_call3(@address, wvalue_bits(stack) ## i64, start, wvalue_bits(callback) ## i64)
    raise callback.failure if callback.failure != nil
    result
