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
  ro :compact, :first, :second, :keys

  -> new(@keys, @args)
    # The last write wins, but repeated names retain their first position.
    if @keys.size == 2 && @keys[0] == @keys[1]
      @keys = [@keys[0]]
      @args = [@args[1]]
    @compact = @keys.size == 1 || @keys.size == 2
    if @compact
      @first = @args[0]
      @second = @args[1] if @keys.size == 2

  -> .resolve(vm, klass, argc)
    return nil if klass.struct_members != nil
    return nil if !klass.initialized || klass.attached != nil
    return nil if vm.lookup_method_on(klass, "new") != nil
    init = klass.lookup_method("initialize")
    if init == nil
      return argc == 0 ? RbWireConstructor.new([], []) : nil
    return nil if init.undefined || init.native_fn != nil
    code = vm.method_bytecode(init)
    return nil if code == nil || code.rescues != nil || code.arity != argc || code.nops > 32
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

  -> allocate(heap, klass, stack, start, scope)
    space = heap ## RbObjectSpace
    regs = stack ## array
    base = start ## i64
    keys = @keys ## array
    if @compact
      first = regs[base + (@first ## i64)]
      second = @second == nil ? nil : regs[base + (@second ## i64)]
      return space.track(RbObject.new(klass).init_fields(keys, first, second), scope)
    args = @args ## array
    obj = space.track(RbObject.new(klass), scope) ## RbObject
    fields = obj.ivars ## hash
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
      regs[fp + @dst] = target.allocate(vm.space, receiver, regs, base, scope)
      jit.constructors += 1
    elsif argc == 0 && target.is_a?(RbMethod)
      regs[fp + @dst] = obj.read_field(target.attr_ivar)
    else
      regs[fp + @dst] = vm.run_direct(target, receiver, base, @site, scope)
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
  ro :collection, :choice, :bounded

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
    @bounded = false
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
    literal = -1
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
        literal = pc
        @allocations += 1
        @ops[pc] = RbWireOp.new(:array, words[pc * 4 + 1], words[pc * 4 + 2], -1, words[pc * 4 + 3])
      when RB_OP_HASH_NEW
        interesting = true
        literal = pc
      when RB_OP_SEND, RB_OP_CALL_SELF, RB_OP_STR_LIT, RB_OP_SHL, RB_OP_SHL_LITERAL, RB_OP_MATCH, RB_OP_TO_I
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
    if literal >= 0
      i = 4 * literal
      plan = RbWireLiteral.new(words[i + 2], words[i + 3], words[i] == RB_OP_HASH_NEW)
      if plan.lower(@ops, @targets, @region, @bc.local_names.size, literal, words[i + 1])
        @collection = plan
        @array_reads = plan.reads if !plan.table
    fresh_values() if @collection == nil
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

  # Recognize a conditional expression that selects between the two
  # guarded inputs. Only copies may intervene between the join and the
  # send. Prove that neither arm nor the join has an unrelated entry.
  -> receiver_choice(pc, test)
    return nil if @leaf == nil || @leaf.targets.size != 2 || pc + 4 >= @stop || test.target != pc + 3
    left = @ops[pc + 1]
    skip = @ops[pc + 2]
    right = @ops[pc + 3]
    return nil if left.kind != :mov || right.kind != :mov || left.dst != right.dst
    return nil if skip.kind != :jump || skip.target != pc + 4
    a = @leaf.targets[0].input
    b = @leaf.targets[1].input
    return nil if !(left.left == a && right.left == b || left.left == b && right.left == a)
    i = @first
    while i < @stop
      dest = @ops[i].target
      return nil if dest > pc && dest <= pc + 4 && i != pc && i != pc + 2
      i += 1
    copies = {}
    copies[left.dst] = true
    i = pc + 4
    while i < @stop
      return nil if i > pc + 4 && @targets.has_key?(i)
      op = @ops[i]
      if op.kind == :leaf
        return nil if !copies[op.left]
        return test.invert ? [left, right, i] : [right, left, i]
      return nil if op.kind != :mov
      copies[op.dst] = copies[op.left]
      i += 1
    nil

  # Register allocation can reuse a scratch slot later in the loop.
  # Follow forward jumps but stop at conditional branches and reads.
  -> overwritten?(reg, pc)
    while pc < @stop
      op = @ops[pc]
      return false if op == nil || op.reads?(reg)
      if op.kind == :jump && op.target > pc
        pc = op.target
        next
      return false if op.target >= 0
      return false if op.kind in (:capture :construct :resume)
      return true if op.dst == reg
      pc += 1
    false

  -> dead_on_both_arms?(reg, pc)
    overwritten?(reg, pc + 1) && overwritten?(reg, @ops[pc].target)

  # A comparison feeding only a forward test needs no boxed boolean.
  # Never cross another entry or a possible exit. In particular a mask
  # followed by an immediate comparison can fail only at the mask.
  -> fuse_tests
    uses = Array.new(@bc.frame_size, 0)
    pc = @first
    while pc < @stop
      op = @ops[pc]
      uses[op.left] += 1 if op.left >= 0
      uses[op.right] += 1 if op.right >= 0
      if op.kind == :capture
        i = 0
        while i < @collection.count
          uses[@collection.base + i] += 1
          i += 1
      pc += 1
    pc = @first
    while pc + 1 < @stop
      pc += 1
      test = @ops[pc]
      next if test.kind != :test || test.target <= pc || @targets.has_key?(pc)
      cmp = @ops[pc - 1]
      next if cmp.dst != test.left || cmp.dst < @bc.local_names.size
      next if !(cmp.kind in (:lt :le :gt :ge :eq :ne))
      choice = receiver_choice(pc, test)
      next if uses[cmp.dst] != 1 && !dead_on_both_arms?(cmp.dst, pc)
      start = pc - 1
      branch = RbWireOp.new(cmp.kind, -1, cmp.left, cmp.right, cmp.literal, test.target, test.invert)
      if cmp.right < 0 && start > @first && !@targets.has_key?(start)
        mask = @ops[start - 1]
        if mask.kind == :band && mask.dst == cmp.left && mask.dst >= @bc.local_names.size &&
           (uses[mask.dst] == 1 || mask.dst == cmp.dst || dead_on_both_arms?(mask.dst, pc))
          start -= 1
          branch = RbWireOp.new(:masked, -1, mask.left, mask.right, [mask.literal, cmp], test.target, test.invert)
      @ops[start] = branch
      @stops[start] = pc + 1
      if choice != nil
        @choice = choice
        @choice_pc = start
        branch.target = pc + 4
        @stops[start] = branch.target

  -> stack_word(index)
    pos = @wf.emit_bin(:add_i64, 1, @wf.emit_const_i64(index))
    @wf.emit_ta_get(@ptr, pos, 64)

  -> put_word(index, raw)
    pos = @wf.emit_bin(:add_i64, 1, @wf.emit_const_i64(index))
    @wf.emit_ta_set(@ptr, pos, raw, 64)

  # Without a callback or safepoint only the exit can observe the
  # register window. Let Cinder keep its busiest slots in registers.
  -> read_reg(index)
    return stack_word(index) if @window == nil
    value = @wf.emit_load_slot(@window[index])
    @integers[index] ? box_int(value) : value

  -> read_integer(index)
    return @payloads[index] if @payloads != nil && @payloads[index] != nil
    return @wf.emit_load_slot(@window[index]) if @window != nil && @integers[index]
    return integer_payload(read_reg(index)) if @known != nil && @known[index]
    int_value(read_reg(index))

  # Keep type facts only until the next bytecode join. A successful
  # reader or length query produced an integer even when the register
  # held something else on an earlier iteration.
  -> remember(ins)
    return nil if ins.dst < 0
    case ins.kind
    when :mov
      @known[ins.dst] = @integers[ins.left] || @known[ins.left]
    when :leaf
      @known[ins.dst] = @choice != nil && @leaf.targets[0].reader_slot() != nil && @leaf.targets[1].reader_slot() != nil
    when :text
      @known[ins.dst] = @values.observed && ins.literal.name in ("bytesize" "length" "size")
    else
      @known[ins.dst] = ins.kind in (:add :sub :mul :div :mod :neg :band :bor :bxor)

  -> integer_result(index, value)
    @payload = value
    @window != nil && @integers[index] ? value : box_int(value)

  -> write_reg(index, raw)
    return put_word(index, raw) if @window == nil
    @dirty[index] = true
    @wf.emit_store_slot(@window[index], raw)

  -> cache_window
    # Only checked integer arithmetic may redefine an unboxed local.
    # Check the input tag before entering the region, so a miss here
    # leaves the original stack intact even if the loop has zero trips.
    @integers = Array.new(@bc.frame_size, false)
    incompatible = {}
    incompatible[@choice[0].dst] = true if @choice != nil
    pc = @first
    while pc < @stop
      op = @ops[pc]
      case op.kind
      when :add, :sub, :mul, :div, :mod, :neg, :band, :bor, :bxor, :lt, :le, :gt, :ge, :eq, :ne, :masked
        @integers[op.left] = true
        @integers[op.right] = true if op.right >= 0
      when :leaf
        @integers[op.right] = true if op.right >= 0
      if op.dst >= 0
        case op.kind
        when :add, :sub, :mul, :div, :mod, :neg, :band, :bor, :bxor
          nil
        else
          incompatible[op.dst] = true
      pc = @stops[pc]
    @miss = side_exit(@first)
    @window = []
    @dirty = Array.new(@bc.frame_size, false)
    @resume_pc = @wf.new_slot(:i64)
    @flush = block()
    while @window.size < @bc.frame_size
      index = @window.size
      value = stack_word(index)
      if @integers[index] && index < @bc.local_names.size && !incompatible.has_key?(index) && rb_wire_type(@stack[@start + index]) == :i64
        value = int_value(value)
      else
        @integers[index] = false
      slot = @wf.new_slot(:i64)
      @wf.emit_store_slot(slot, value)
      @window.push(slot)

  # Prove one increment per trip even when a send only occurs on
  # one branch. All internal jumps must go forward and land no later
  # than the increment. Both operands are guarded, unboxed locals.
  -> bound_window
    return false if @stop - @first < 4
    # The region may include the unconditional counter initializer.
    head = @first
    seed = @ops[head]
    head += 1 if seed.kind == :literal
    entry = @ops[head]
    test = @ops[@stop - 1]
    step = @ops[@stop - 2]
    return false if entry == nil || test == nil || step == nil
    return false if entry.kind != :jump || entry.target != @stop - 1
    return false if test.kind != :lt || test.target != head + 1 || test.invert
    index = test.left
    return false if @choice != nil && @choice[0].dst == index
    return false if test.right < 0 || !@integers[test.right] || test.right == index
    if head == @first
      return false if !@integers[index]
    else
      return false if seed.dst != index || rb_wire_type(seed.literal) != :i64
    return false if step.kind != :add || step.dst != index || step.left != index || step.right >= 0 || step.literal != 1
    pc = head + 1
    while pc < @stop - 2
      op = @ops[pc]
      return false if op.dst == index || op.dst == test.right || op.kind == :resume
      return false if op.target >= 0 && (op.target <= pc || op.target > @stop - 2)
      pc = @stops[pc]
    return false if pc != @stop - 2
    # The difference of two signed 48-bit inputs fits in i64. Check
    # the budget before effects. Zero and negative trips also pass.
    start = head == @first ? read_integer(index) : @wf.emit_const_i64(seed.literal)
    trips = @wf.emit_bin(:sub_i64, read_integer(test.right), start)
    guard(@wf.emit_cmp(:icmp_i64, :slt, trips, @wf.emit_const_i64(RB_WIRE_BUDGET - 1)))
    pc = head + 1
    while pc < @stop - 1
      op = @ops[pc]
      # Inside the body, index + 1 is at most the guarded limit.
      op.safe = true if op.kind == :add && op.left == index && op.right < 0 && op.literal == 1
      pc = @stops[pc]
    true

  -> resume_at(pc)
    value = @wf.emit_const_i64(pc)
    return @wf.emit_ret(value) if @window == nil
    @wf.emit_store_slot(@resume_pc, value)
    @wf.emit_br(@flush)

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
    resume_at(-1 - pc)
    @wf.set_block(current)
    exit_block

  # Callback-free regions can use the third argument for a private
  # boxed array. Its count starts at boxed zero. Fuel bounds the count
  # well below the i48 limit, so increment the payload directly.
  -> saved(index)
    @wf.emit_ta_get(@scratch, @wf.emit_const_i64(index), 64)

  -> save(index, raw)
    @wf.emit_ta_set(@scratch, @wf.emit_const_i64(index), raw, 64)

  -> check_positional(site)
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

  -> snapshot(site)
    check_positional(site)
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
    if @values.observed
      case ins.literal.name
      when "bytesize" then return saved(1)
      when "length", "size" then return saved(3)
      when "empty?"
        empty = @wf.emit_cmp(:icmp_i64, :eq, saved(1), @wf.emit_const_i64(wvalue_bits(0) ## i64))
        return boxed_value(empty, :bool)
      # Inputs are invariant and the entry guard checked mutability
      # and encoding. Record only the appends we actually reach.
      save(0, @wf.emit_bin(:add_i64, saved(0), @wf.emit_const_i64(1)))
      save(1, @wf.emit_bin(:add_i64, saved(1), integer_payload(saved(2))))
      if @values.observed == :characters
        save(3, @wf.emit_bin(:add_i64, saved(3), integer_payload(saved(4))))
      return read_reg(ins.left)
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
        # Entry validated every field. Only checked integer writes can
        # change a saved value before the next visit to this site.
        regs[op.dst] = pending[slot] == nil ? integer_payload(saved(slot)) : pending[slot]
      when :store_field then pending[op.literal] = x
      when :neg then regs[op.dst] = checked(@wf.emit_un(:neg_i64, x))
      when :abs
        negative = @wf.emit_cmp(:icmp_i64, :slt, x, @wf.emit_const_i64(0))
        regs[op.dst] = checked(@wf.emit_sel(:select_i64, negative, @wf.emit_un(:neg_i64, x), x, :i64))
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
    arg = ins.right < 0 ? nil : read_integer(ins.right)
    targets = @leaf.targets
    if @choice != nil
      a = targets[0].reader_slot()
      b = targets[1].reader_slot()
      if a != nil && b != nil
        first = @wf.emit_cmp(:icmp_i64, :eq, read_reg(ins.left), read_reg(targets[0].input))
        write_reg(ins.dst, @wf.emit_sel(:select_i64, first, saved(a), saved(b), :i64))
        @wf.emit_br(after)
        return nil
    i = 0
    while i < targets.size
      target = targets[i]
      if target.input >= 0 && (@choice == nil || i == 0)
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
      resume_at(pc)
      return nil
    if !@bounded && ins.target >= 0 && ins.target <= pc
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
        site = ins.literal
        if site.ctor.compact
          check_positional(site)
          first = read_reg(site.base + site.ctor.first)
          second = site.ctor.second == nil ? @wf.emit_const_i64(0) : read_reg(site.base + site.ctor.second)
          raw = @wf.emit_call_c("ruby_wire_small", [plan, first, second], :i64)
        else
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
      if @window != nil && @integers[ins.left]
        @payload = read_integer(ins.left)
        raw = box_int(@payload)
      else
        raw = read_reg(ins.left)
    when :array
      raw = array_literal(ins)
    when :capture
      i = 0
      while i < @collection.count
        save(1 + i, read_reg(@collection.base + i))
        i += 1
      save(0, @wf.emit_const_i64(wvalue_bits(1) ## i64))
      raw = @wf.emit_const_i64(wvalue_bits(nil) ## i64)
    when :saved_item
      raw = saved(1 + ins.literal)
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
      x = read_integer(ins.left)
      if ins.kind == :neg
        raw = integer_result(ins.dst, checked(@wf.emit_un(:neg_i64, x)))
      elsif ins.kind == :masked
        mask = ins.right < 0 ? @wf.emit_const_i64(ins.literal[0]) : read_integer(ins.right)
        cmp = ins.literal[1]
        cond = binary(cmp, @wf.emit_bin(:and_i64, x, mask), @wf.emit_const_i64(cmp.literal), false)
      else
        y = ins.right < 0 ? @wf.emit_const_i64(ins.literal) : read_integer(ins.right)
        cond = binary(ins, x, y, false)
        if ins.target < 0
          case ins.kind
          when :eq, :ne, :lt, :le, :gt, :ge then raw = boxed_value(cond, :bool)
          else raw = integer_result(ins.dst, cond)
    if pc == @choice_pc
      yes = @choice[0]
      no = @choice[1]
      write_reg(yes.dst, @wf.emit_sel(:select_i64, cond, read_reg(yes.left), read_reg(no.left), :i64))
      @wf.emit_br(after)
    elsif ins.target >= 0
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
      wire_register_jit_sym("ruby_wire_small", rb_wire_primitive_address(4))
      wire_register_jit_sym("ruby_wire_reader", rb_wire_primitive_address(1))
      wire_register_jit_sym("ruby_wire_positional", rb_wire_primitive_address(3))
    if @native.strings > 0
      wire_register_jit_sym("ruby_wire_text", rb_wire_primitive_address(2))
    if @allocations > 0 && @collection == nil
      wire_register_jit_sym("ruby_wire_empty", rb_wire_array_address(0))
      wire_register_jit_sym("ruby_wire_array", rb_wire_array_address(1))
    wire_register_jit_sym("ruby_wire_callback", rb_wire_callback_address(0)) if @spans > 0
    @wf = WireFunc.new("ruby_calls_" + @bc.name, ["stack", "start", "callback"], [:i64, :i64, :i64], [0, 0, 0], :i64, :raw)
    @ptr = @wf.emit_arr_ptr(0, 64)
    @values = RbWireLoopValues.new(@ops, @region, @bc.local_names.size)
    if @spans == 0 && @allocations == 0 && (@native.objects > 0 || @native.strings > 0)
      @values.analyze()
    if @collection != nil || @values.creation != nil || @values.append != nil || (@leaf != nil && (@leaf.global != nil || @leaf.fields.size > 0))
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
    if (@leaf != nil || @collection != nil || @values.append != nil) && @bc.frame_size <= 16
      fuse_tests()
      cache_window()
      @bounded = bound_window() if @leaf != nil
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
      if @window != nil && (pc == @first || @targets.has_key?(pc))
        @known = Array.new(@bc.frame_size, false)
        @payloads = Array.new(@bc.frame_size, nil)
      # The frame still holds boxed scratch values for exact side exits.
      # Reuse their integer payloads until a join or a redefinition.
      @payload = nil
      instruction(pc, ins, @stops[pc])
      if @window != nil
        remember(ins)
        @payloads[ins.dst] = @payload if ins.dst >= 0
      pc = @stops[pc]
    @wf.set_block(@blocks[@stop])
    resume_at(@stop)
    if @window != nil
      @wf.set_block(@flush)
      i = 0
      while i < @window.size
        put_word(i, read_reg(i)) if @dirty[i]
        i += 1
      @wf.emit_ret(@wf.emit_load_slot(@resume_pc))
    @wf

+ RbWireCallCode
  -> new(@address, compiler)
    @leaf = compiler.leaf
    @collection = compiler.collection
    @stops = compiler.stops
    @sends = compiler.sends
    @native = compiler.native.used?() ? compiler.native : nil
    @allocating = compiler.allocations > 0 || compiler.native.objects > 0 || compiler.native.strings > 0
    @reads = compiler.array_reads > 0
    @calls = compiler.spans > 0
    @creation = compiler.values.creation
    @local = compiler.values.local
    @append = compiler.values.append
    @observed = compiler.values.observed

  # Commit exactly the completed operations, even on a side exit. The
  # register frame is again authoritative before any Ruby code can run.
  -> buffered(machine, registers, start)
    vm = machine ## RbVM
    stack = registers ## array
    space = vm.space ## RbObjectSpace
    creation = @creation ## RbWireOp
    return nil if creation != nil && !space.can_elide?()
    site = (creation == nil ? nil : creation.literal) ## RbWireNewSite
    if @observed
      other = @append.right < 0 ? nil : stack[start + @append.right]
      state = @append.literal.lengths(stack[start + @append.left], other, @observed == :characters)
      return nil if state == nil
    else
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
    elsif @append != nil
      count -= 1 if !@observed
      return pc if count <= 0
      value = stack[start + @append.left]
      other = @append.right < 0 ? nil : stack[start + @append.right]
      if wvalue_bits(value) != wvalue_bits(other)
        @append.literal.append_more(value, other, count, @observed == :characters ? state[3] : nil)
    pc

  -> run(machine, code, recv, start, env, jit)
    vm = machine ## RbVM
    bc = code ## RbBytecode
    stack = vm.reg_stack ## array
    return @leaf.run(vm, recv, start, @address) if @leaf != nil
    if @collection != nil
      literal = @collection ## RbWireLiteral
      return nil if vm.space.tracing || (literal.table ? !jit.hashes_ok : !jit.arrays_ok)
      state = Array.new(literal.count + 1, 0)
      pc = cinder_raw_call3(@address, wvalue_bits(stack) ## i64, start, wvalue_bits(state) ## i64)
      stack[start + literal.local] = literal.materialize(vm, state) if state[0] != 0
      return pc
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
