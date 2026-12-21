# Ruby methods -> Cinder WIRE -> native code. Specialized code makes no
# Ruby calls and can roll back a whole region. Loops requiring Ruby
# services use wire_calls.w and resume from the last committed PC.
use ../../bits/tungsten-cinder/lib/wire_module

-> rb_wire_type(value)
  return :i64 if value.is_a?(Integer) && !value.is_a?(BigInt)
  return :f64 if value.is_a?(Float)
  nil

-> rb_wire_hash_type?(ty)
  ty == :ihash || ty == :dense_hash || ty == :range_hash || ty == :indexed_hash || ty == :empty_hash

# Classify the full key sequence. Consecutive keys in insertion order
# need only an origin. A bounded span can map offsets to positions.
-> rb_wire_key_range(entries, n)
  return nil if n == 0
  pairs = entries ## array
  first = pairs[0] ## array
  return nil if rb_wire_type(first[0]) != :i64
  origin = first[0] ## i64
  lo = origin
  hi = origin
  dense = true
  i = 1 ## i64
  while i < n
    pair = pairs[i] ## array
    key = pair[0]
    return nil if !key.is_a?(Integer) || key.is_a?(BigInt)
    k = key ## i64
    dense = false if k != origin + i
    lo = k if k < lo
    hi = k if k > hi
    return nil if hi - lo >= 4 * n
    i += 1
  [lo, dense ? 0 : hi - lo + 1]

# Object types name the input supplying a receiver, never a particular
# instance. A read-only link such as @policy can supply another receiver.
+ RbWireSource
  -> new(@index, @parent = nil, @name = nil)
    nil

  -> resolve(recv, registers, start)
    stack = registers ## array
    if @parent != nil
      obj = @parent.resolve(recv, stack, start)
      return nil if !rb_wire_object?(obj)
      return obj.read_field(@name)
    @index < 0 ? recv : stack[start + @index]

+ RbWireField
  ro :source, :name, :reg, :ty, :input
  rw :written

  -> new(@source, @name, @reg, @ty, @input)
    @written = false

-> rb_wire_object?(v)
  v.is_a?(RbObject) || v.is_a?(RbModule)

# The expected target is fixed in the native body. Cache a successful
# lookup only for ordinary instances, where class and method epoch fully
# determine it. A singleton, class or module still needs full lookup.
+ RbWireHelper
  ro :source

  -> new(@name, @argc, @explicit, @target, @source)
    @klass = nil
    @epoch = -1

  -> matches?(machine, receiver)
    vm = machine ## RbVM
    klass = nil
    if receiver.is_a?(RbObject)
      obj = receiver ## RbObject
      klass = obj.klass if obj.singleton_cls == nil
      if klass != nil && wvalue_bits(klass) == wvalue_bits(@klass) && @epoch == vm.method_epoch
        return true
    elsif !receiver.is_a?(RbModule)
      return false
    target = vm.direct_target(receiver, @name, @argc, @explicit, true)
    return false if wvalue_bits(target) != wvalue_bits(@target)
    @klass = klass
    @epoch = vm.method_epoch
    true

# A raise in an inlined callee resolves the exception class there, but
# matches rescue clauses in the caller. Only fold a transfer if neither
# operation can invoke Ruby. Constant writes need not bump method_epoch.
+ RbWireRescue
  ro :source
  rw :handler

  -> new(@source, @name, @constant, @scope, @region, @catch_scope)
    @handler = nil

  -> resolve(vm, receiver)
    return nil if vm.space.tracing
    if @name == nil
      klass = vm.constants["ZeroDivisionError"]
      return nil if !klass.is_a?(RbClass)
      return @region.unbound_handler(vm, klass, @catch_scope)
    return nil if !rb_wire_object?(receiver) || @scope.activated != nil
    return nil if vm.lexical_method(receiver, @name, @scope) != nil
    klass = @constant == nil ? vm.constants["RuntimeError"] : vm.names.lexical(@constant, @scope, true)
    return nil if !vm.errors.plain_constructor?(klass)
    @region.unbound_handler(vm, klass, @catch_scope)

# Normalize the immutable bytecode without expanding fused instruction pairs.
# The second instruction is already present and can itself be a jump target.
+ RbWireOp
  ro :kind, :dst, :left, :right, :literal, :invert
  rw :target
  rw :small_left, :small_right, :safe, :paired

  -> new(@kind, @dst, @left = -1, @right = -1, @literal = nil, @target = -1, @invert = false)
    @safe = false
    @paired = false
    @small_left = false
    @small_right = @right < 0

  -> .decode(bc, pc)
    words = bc.instructions ## i64[]
    i = pc * 4
    op = words[i]
    a = words[i + 1]
    b = words[i + 2]
    c = words[i + 3]
    case op
    when RB_OP_RET then RbWireOp.new(:ret, -1, a)
    when RB_OP_MOV then RbWireOp.new(:mov, a, b)
    when RB_OP_SIZE then RbWireOp.new(:size, a, b)
    when RB_OP_IDX_GET then RbWireOp.new(:get, a, b, c)
    when RB_OP_IDX_SET then RbWireOp.new(:set, -1, a, b, c)
    when RB_OP_INT then RbWireOp.new(:literal, a, -1, -1, b)
    when RB_OP_CONST then RbWireOp.new(:literal, a, -1, -1, bc.consts[b])
    when RB_OP_JMP then RbWireOp.new(:jump, -1, -1, -1, nil, a)
    when RB_OP_JMP_FALSE, RB_OP_JMP_TRUE
      RbWireOp.new(:test, -1, a, -1, nil, b, op == RB_OP_JMP_FALSE)
    when RB_OP_JGE, RB_OP_JGT, RB_OP_JLT, RB_OP_JLE
      cmp = op == RB_OP_JGE || op == RB_OP_JLT ? :lt : :le
      RbWireOp.new(cmp, -1, a, b, nil, c, op == RB_OP_JGE || op == RB_OP_JGT)
    when RB_OP_JGE_IMM, RB_OP_JGT_IMM, RB_OP_JLT_IMM, RB_OP_JLE_IMM
      cmp = op == RB_OP_JGE_IMM || op == RB_OP_JLT_IMM ? :lt : :le
      RbWireOp.new(cmp, -1, a, -1, b, c, op == RB_OP_JGE_IMM || op == RB_OP_JGT_IMM)
    when RB_OP_LT then RbWireOp.new(:lt, a, b, c)
    when RB_OP_LE then RbWireOp.new(:le, a, b, c)
    when RB_OP_GT then RbWireOp.new(:gt, a, b, c)
    when RB_OP_GE then RbWireOp.new(:ge, a, b, c)
    when RB_OP_EQ then RbWireOp.new(:eq, a, b, c)
    when RB_OP_NEQ then RbWireOp.new(:ne, a, b, c)
    when RB_OP_EQ_IMM then RbWireOp.new(:eq, a, b, -1, c)
    when RB_OP_LT_IMM then RbWireOp.new(:lt, a, b, -1, c)
    when RB_OP_LE_IMM then RbWireOp.new(:le, a, b, -1, c)
    when RB_OP_NEG then RbWireOp.new(:neg, a, b)
    when RB_OP_ADD then RbWireOp.new(:add, a, b, c)
    when RB_OP_SUB then RbWireOp.new(:sub, a, b, c)
    when RB_OP_MUL, RB_OP_MUL_ADD then RbWireOp.new(:mul, a, b, c)
    when RB_OP_DIV then RbWireOp.new(:div, a, b, c)
    when RB_OP_MOD then RbWireOp.new(:mod, a, b, c)
    when RB_OP_MOD_IMM then RbWireOp.new(:mod, a, b, -1, c)
    when RB_OP_ADD_IMM, RB_OP_ADD_BRANCH then RbWireOp.new(:add, a, b, -1, c)
    when RB_OP_SUB_IMM then RbWireOp.new(:sub, a, b, -1, c)
    when RB_OP_MUL_IMM, RB_OP_MUL_IMM_ADD then RbWireOp.new(:mul, a, b, -1, c)
    when RB_OP_BIT_AND then RbWireOp.new(:band, a, b, c)
    when RB_OP_BIT_OR then RbWireOp.new(:bor, a, b, c)
    when RB_OP_BIT_XOR then RbWireOp.new(:bxor, a, b, c)
    when RB_OP_BIT_AND_IMM then RbWireOp.new(:band, a, b, -1, c)
    when RB_OP_BIT_OR_IMM then RbWireOp.new(:bor, a, b, -1, c)
    when RB_OP_BIT_XOR_IMM then RbWireOp.new(:bxor, a, b, -1, c)
    else nil

  # Inline helpers have their own register window. SET carries its value
  # register in the fourth operand, where arithmetic keeps a literal.
  -> relocate(base)
    @dst += base if @dst >= 0
    @left += base if @left >= 0
    @right += base if @right >= 0
    @literal += base if @kind == :set

  -> reads?(reg)
    @left == reg || @right == reg || (@kind == :set && @literal == reg)

  -> result_type(state)
    return :resume if @kind == :resume
    return :jump if @kind == :jump
    return :boxed if @kind == :boxed
    return :bool if @kind == :flag
    return :optional_int if @kind == :unset
    return @literal if @kind == :source
    return rb_wire_type(@literal) if @kind == :literal
    l = state[@left]
    if @kind == :recur
      return l == :i64 && (@right < 0 || state[@right] == :i64) ? :i64 : nil
    return l == @literal ? l : nil if @kind == :check_source || @kind == :put
    if @kind == :size || @kind == :get || @kind == :set
      return nil if l != :ivec && l != :fvec && !rb_wire_hash_type?(l)
      return :i64 if @kind == :size
      return nil if state[@right] != :i64
      element = l == :fvec ? :f64 : :i64
      return nil if @kind == :set && state[@literal] != element
      return element
    return l == nil ? nil : :bool if @kind == :test
    return l if @kind == :mov
    return nil if l != :i64 && l != :f64
    return l if @kind == :ret || @kind == :neg
    r = @right < 0 ? :i64 : state[@right]
    return nil if r != :i64 && r != :f64
    case @kind
    when :zero_divisor then l == :i64 && r == :i64 ? :bool : nil
    when :lt, :le, :gt, :ge, :eq, :ne then :bool
    when :band, :bor, :bxor, :mod then l == :i64 && r == :i64 ? :i64 : nil
    else l == :f64 || r == :f64 ? :f64 : :i64

# Absolute bounds for a single pre-tested counted loop. The two branches
# must be the entry jump and the back edge. In particular, no path can
# bypass the increment, change the limit, or re-enter after the final test.
RB_WIRE_BUDGET = 16777216
RB_WIRE_MAG = 140737488355328

# One lazy index per eligible hash. The first words describe
# the current invocation. Entry i has four words at RECORDS + 4*i:
# key, saved integer (or pending value), last write epoch, undo list slot.
# Entry zero holds the dense origin and the missing-key default.
# Only general indexes have buckets after the records.
RB_WIRE_HASH_CAP = 65536
RB_WIRE_INITIAL_CAP = 2048
RB_WIRE_MIN_CAP = 16
RB_WIRE_PROBES = 16
RB_WIRE_COUNT = 0
RB_WIRE_BASE = 1
RB_WIRE_PAIRS = 2
RB_WIRE_EPOCH = 3
RB_WIRE_UNDO = 4
RB_WIRE_MASK = 5
RB_WIRE_RECORDS = 6
RB_WIRE_KEYS = RB_WIRE_RECORDS
RB_WIRE_VALUES = RB_WIRE_RECORDS + 1
RB_WIRE_STAMPS = RB_WIRE_RECORDS + 2
RB_WIRE_LOG = RB_WIRE_RECORDS + 3
RB_WIRE_BUCKETS = RB_WIRE_RECORDS + 4

-> rb_wire_hash_capacity(n)
  cap = RB_WIRE_MIN_CAP
  while cap < n
    cap *= 2
  cap

# A collision-free index can omit the probe loop. The emitted comparison
# still checks the full key, even after a replacement or a layout change.
fn rb_wire_distinct_buckets(entries, n, cap) (w64[] i64 i64) bool
  mask = 2 * cap - 1
  occupied = u8[2 * cap]
  i = 0 ## i64
  while i < n
    pair = entries[i] ## array
    key = pair[0]
    return false if !key.is_a?(Integer) || key.is_a?(BigInt)
    slot = (key ## i64) & mask
    return false if occupied[slot] != 0
    occupied[slot] = 1
    i += 1
  true

+ RbWireLoop
  ro :entry, :test, :limit, :size_reg, :deferred

  -> new(@ops, @states, width)
    @entry = -1
    @test = -1
    @size_reg = -1
    @deferred = -1
    @bounds = Array.new(width, RB_WIRE_MAG)

  -> prove
    pc = 0
    while pc < @ops.size
      ins = @ops[pc]
      if ins.target >= 0
        if @entry < 0 && ins.kind == :jump && ins.target > pc
          @entry = pc
        elsif @entry >= 0 && @test < 0 && ins.target == @entry + 1 && !ins.invert && (ins.kind == :lt || ins.kind == :le)
          @test = pc
        else
          return false
      return false if (ins.kind == :ret || ins.kind == :resume) && @test < 0
      pc += 1
    return false if @test < 0
    cmp = @ops[@test]
    counter = cmp.left
    return false if @states[@test][counter] != :i64
    return false if cmp.right >= 0 && @states[@test][cmp.right] != :i64
    first_test = @ops[@entry].target
    if first_test != @test
      # a.length is invariant even with in-bounds element writes.
      return false if cmp.right < 0
      if first_test == @test - 2
        copy = @ops[first_test]
        return false if copy.kind != :mov || copy.dst != counter
        counter = copy.left
      elsif first_test != @test - 1
        return false
      size = @ops[@test - 1]
      return false if size.kind != :size || size.dst != cmp.right || size.dst == counter
      return false if rb_wire_hash_type?(@states[@test - 1][size.left])
      @size_reg = size.left
      return false if @size_reg == size.dst || @size_reg == cmp.left || size.dst == cmp.left
    constants = Array.new(@bounds.size, nil)
    pc = 0
    while pc < @entry
      ins = @ops[pc]
      if ins.dst >= 0
        c = nil
        c = ins.literal if ins.kind == :literal && rb_wire_type(ins.literal) == :i64
        c = constants[ins.left] if ins.kind == :mov
        c = -constants[ins.left] if ins.kind == :neg && constants[ins.left] != nil
        constants[ins.dst] = c
      pc += 1
    init = constants[counter]
    return false if init == nil || init < -2147483647 || init > 2147483647
    step = 0
    pc = @entry + 1
    while pc < first_test
      ins = @ops[pc]
      if ins.dst == counter
        return false if step != 0 || ins.kind != :add || ins.left != counter || ins.right >= 0
        step = ins.literal
        return false if step <= 0 || step > 65535
      return false if ins.dst >= 0 && ins.dst == (@size_reg >= 0 ? @size_reg : cmp.right)
      pc += 1
    return false if step == 0
    # The original counter spends one check on entry and one after each
    # iteration. A single signed comparison can enforce the same budget.
    trips = RB_WIRE_BUDGET - 2
    @limit = init + trips * step - (cmp.kind == :le ? 1 : 0)
    return false if cmp.right < 0 && cmp.literal > @limit
    @bounds[counter] = init.abs() + trips * step
    if @size_reg >= 0 && cmp.kind == :lt && init >= 0
      pc = @entry + 1
      while pc < first_test && @ops[pc].dst != counter
        ins = @ops[pc]
        if (ins.kind == :get || ins.kind == :set) && ins.left == @size_reg && ins.right == counter
          ins.safe = true
        pc += 1
    analyze_body(first_test)
    true

  # An accumulator used only for the numeric return can stay in i64 until
  # exit. Bound the entire sum first, including any cancellation.
  -> reduction?(pc, delta)
    # 2^37 per iteration * <2^24 trips, plus a signed 48-bit seed.
    return false if delta > 137438953472
    ins = @ops[pc]
    reg = ins.dst
    return false if reg == ins.right || ins.left == ins.right
    last = @ops[@ops.size - 1]
    return false if last.kind != :ret
    if @test + 3 == @ops.size
      copy = @ops[@test + 1]
      return false if copy.kind != :mov || copy.left != reg || copy.dst != last.left
    elsif @test + 2 != @ops.size || last.left != reg
      return false
    # Compound assignment can save the old accumulator in a temporary
    # before evaluating the RHS. No other instruction may observe it.
    saved = ins.left == reg
    i = @entry + 1
    while i <= @test
      op = @ops[i]
      if i != pc
        if i < pc && !saved && op.kind == :mov && op.left == reg && op.dst == ins.left
          saved = true
        else
          return false if op.dst == reg || op.reads?(reg)
          return false if ins.left != reg && (op.reads?(ins.left) || op.dst == ins.left)
      i += 1
    saved

  -> analyze_body(end_pc)
    pc = @entry + 1
    while pc < end_pc
      ins = @ops[pc]
      if ins.dst >= 0
        bound = RB_WIRE_MAG
        if ins.result_type(@states[pc]) == :i64
          if ins.kind == :literal
            bound = ins.literal.abs()
          elsif ins.kind == :mov || ins.kind == :neg
            bound = @bounds[ins.left]
          elsif ins.kind == :add || ins.kind == :sub || ins.kind == :mul
            x = @bounds[ins.left]
            y = ins.right < 0 ? ins.literal.abs() : @bounds[ins.right]
            if ins.kind == :mul
              ins.small_left = x < 2147483648
              ins.small_right = y < 2147483648
              bound = x * y if ins.small_left && ins.small_right
            else
              bound = x + y
              if bound >= RB_WIRE_MAG && reduction?(pc, y)
                @deferred = @ops[@ops.size - 1].left
                ins.safe = true
            ins.safe = true if bound < RB_WIRE_MAG
          elsif (ins.kind == :band || ins.kind == :mod) && ins.right < 0 && ins.literal >= 0
            bound = ins.literal
          elsif ins.kind == :size
            bound = 2147483647
        @bounds[ins.dst] = bound < RB_WIRE_MAG ? bound : RB_WIRE_MAG
      pc += 1

# A helper can acquire a constant bound only after its argument copies
# have been inserted. Follow those copies within a single basic block.
+ RbWireUnroller
  -> new(@ops)
    @incoming = Array.new(@ops.size, 0)
    @ops.each ->(ins)
      @incoming[ins.target] += 1 if ins.target >= 0

  -> constant(pc, reg)
    while pc > 0 && @incoming[pc] == 0
      pc -= 1
      ins = @ops[pc]
      return nil if ins.target >= 0 || ins.kind == :ret
      if ins.dst == reg
        return ins.literal if ins.kind == :literal && rb_wire_type(ins.literal) == :i64
        return nil if ins.kind != :mov
        reg = ins.left
    nil

  # Require exactly one way into the body and no way out before the
  # comparison. The counter must advance once and the limit stay fixed.
  -> trips(entry, test)
    return nil if test <= entry + 1
    cmp = @ops[test]
    return nil if cmp.target != entry + 1 || cmp.invert || (cmp.kind != :lt && cmp.kind != :le)
    return nil if @incoming[test] != 1 || @incoming[entry + 1] != 1
    start = constant(entry, cmp.left)
    limit = cmp.right < 0 ? cmp.literal : constant(entry, cmp.right)
    return nil if start == nil || limit == nil || start.abs() > 2147483647 || limit.abs() > 2147483647
    step = 0
    i = entry + 1
    while i < test
      ins = @ops[i]
      return nil if ins.target >= 0 || ins.kind == :ret || (i > entry + 1 && @incoming[i] > 0)
      return nil if ins.dst >= 0 && ins.dst == cmp.right
      if ins.dst == cmp.left
        return nil if step != 0 || ins.kind != :add || ins.left != cmp.left || ins.right >= 0
        step = ins.literal
        return nil if step <= 0 || step > 65535
      i += 1
    return nil if step == 0
    span = limit - start + (cmp.kind == :le ? 1 : 0)
    span <= 0 ? 0 : (span + step - 1) / step

  -> expand(entries)
    offsets = Array.new(@ops.size, nil)
    out = []
    pc = 0
    while pc < @ops.size
      offsets[pc] = out.size
      ins = @ops[pc]
      if entries.has_key?(pc)
        test = ins.target
        n = trips(pc, test)
        if n != nil && n <= 8 && n * (test - pc - 1) <= 48
          # Each copy gets independent bound, pairing and safety flags.
          while n > 0
            i = pc + 1
            while i < test
              op = @ops[i]
              out.push(RbWireOp.new(op.kind, op.dst, op.left, op.right, op.literal))
              i += 1
            n -= 1
          pc = test + 1
          next
      out.push(ins)
      pc += 1
    return @ops if out.size > 192
    out.each ->(ins)
      ins.target = offsets[ins.target] if ins.target >= 0
    out

+ RbWireCompiler
  ro :rescue_guards
  ro :helpers, :writes, :indexed, :hash_writes, :hashed, :reused, :counted, :fields, :stack_need
  ro :register_args, :outputs, :origins, :width, :boxed_outputs, :size_input, :recursive

  -> new(@vm, @bc, @types, @recv, @stack, @start, @region, @yield_plan = nil)
    @outputs = nil
    @boxed_outputs = 0
    @origins = []
    @fields = []
    @stack_need = 0
    @ops = []
    @helpers = []
    @rescue_guards = nil
    @protected_region = nil
    @inline_loops = {}
    @writes = false
    @hash_writes = false
    @hashed = 0
    @reused = 0
    @indexed = 0
    @prefix = @yield_plan == nil ? 0 : @yield_plan.names.size
    @width = @bc.frame_size + @prefix
    @recursive = @bc.wire_recursive ? @bc : nil
    @straight = true
    @work = []

  # Hints select an inlining candidate. The full control-flow analysis
  # must subsequently prove the same receiver on every incoming path.
  -> append(ins)
    @ops.push(ins)
    @straight = false if ins.target >= 0 || ins.kind == :ret || ins.kind == :resume
    @hints[ins.dst] = ins.result_type(@hints) if ins.dst >= 0

  -> field(source, name, writing, reg)
    obj = source.resolve(@recv, @stack, @start)
    return false if !rb_wire_object?(obj)
    entry = nil
    i = 0
    while i < @fields.size
      f = @fields[i]
      if f.source == source && f.name == name
        entry = f
        break
      i += 1
    if entry == nil
      # An unconditional initial assignment defines a field even on a
      # fresh object. Never speculate about a conditional first write.
      input = !writing || !@straight
      if input
        v = obj.read_field(name)
        ty = rb_wire_type(v)
        ty = RbWireSource.new(-1, source, name) if rb_wire_object?(v)
      else
        ty = @hints[reg]
        return false if ty != :i64 && ty != :f64
      return false if ty == nil || @width >= 64
      entry = RbWireField.new(source, name, @width, ty, input)
      @fields.push(entry)
      @hints[@width] = ty
      @width += 1
    if writing
      return false if entry.ty.is_a?(RbWireSource)
      entry.written = true
      append(RbWireOp.new(:put, entry.reg, reg, -1, entry.ty))
    else
      append(RbWireOp.new(:mov, reg, entry.reg))
    true

  # A separate register window for each expansion isolates assignments
  # to arguments. A bounded depth also cuts off indirect recursion.
  -> inline_call(code, owner, pc, base, explicit, depth, stack_need)
    return false if depth >= 3
    words = code.instructions ## i64[]
    i = pc * 4
    dst = words[i + 1] + base
    b = words[i + 2]
    c = words[i + 3]
    name = code.names[explicit ? c : b]
    spec = code.aux[pc]
    argc = explicit ? spec[1] : spec
    args = base + (explicit ? spec[0] : c)
    source = explicit ? @hints[base + b] : owner
    return false if !source.is_a?(RbWireSource)
    receiver = source.resolve(@recv, @stack, @start)
    return false if !rb_wire_object?(receiver)
    callee = @vm.direct_target(receiver, name, argc, explicit, true)
    return false if callee == nil || callee == @bc || callee == code
    append(RbWireOp.new(:check_source, -1, base + b, -1, source)) if explicit
    @helpers.push(RbWireHelper.new(name, argc, explicit, callee, source))
    if callee.is_a?(RbMethod)
      if argc == 0
        return field(source, callee.attr_ivar, false, dst)
      return false if !field(source, callee.attr_ivar, true, args)
      append(RbWireOp.new(:mov, dst, args))
      return true
    return false if callee.rescues != nil || callee.nops > 24 || callee.nops == 0 || callee.wire_entry != 0
    child = @width
    @width += callee.frame_size
    return false if @width > 64
    need = stack_need + callee.frame_size
    @stack_need = need if need > @stack_need
    i = 0
    while i < argc
      append(RbWireOp.new(:mov, child + i, args + i))
      i += 1
    expand_body(callee, source, child, depth + 1, need, dst)

  # Resolve the target against the outermost offsets. A helper's
  # exceptional edge bypasses its return and the pending assignment.
  -> rescue_edge(guard, kind, left = -1, right = -1)
    guard.handler = guard.resolve(@vm, guard.source.resolve(@recv, @stack, @start))
    return false if guard.handler == nil
    @rescue_guards = [] if @rescue_guards == nil
    @rescue_guards.push(guard)
    jump = RbWireOp.new(kind, -1, left, right, nil, guard.handler.first)
    @root_branches.push(jump)
    append(jump)
    true

  # Recognize only contiguous temporary arguments for raise/fail.
  # Skipped PCs have no offsets, so any branch into the middle rejects
  # the compilation. The exceptional edge belongs to the outer method
  # even when the call was inlined through several register windows.
  -> expand_raise(code, owner, pc)
    words = code.instructions ## i64[]
    reg = words[4 * pc + 1]
    return nil if reg < code.local_names.size
    pos = pc
    constant = nil
    if words[4 * pc] == RB_OP_CONST_GET
      constant = code.names[words[4 * pc + 2]]
      pos += 1
    return nil if pos >= code.nops || words[4 * pos] != RB_OP_STR_LIT || words[4 * pos + 1] != reg + pos - pc
    pos += 1
    if constant != nil && pos < code.nops && words[4 * pos] == RB_OP_ARRAY_NEW
      return nil if words[4 * pos + 1] != reg + 2 || words[4 * pos + 3] != 0
      pos += 1
    return nil if pos >= code.nops || words[4 * pos] != RB_OP_CALL_SELF || words[4 * pos + 3] != reg
    name = code.names[words[4 * pos + 2]]
    return nil if (name != "raise" && name != "fail") || code.aux[pos] != pos - pc
    if @protected_region == nil
      # A whole-method miss reconstructs the exact stack before the
      # escaping call. It may invoke an override instead of raising.
      append(RbWireOp.new(:resume, -1))
      return pos + 1
    guard = RbWireRescue.new(owner, name, constant, code.def_env, @protected_region, @bc.def_env)
    return nil if !rescue_edge(guard, :jump)
    pos + 1

  # Branch targets in each method are local bytecode PCs. Resolve just
  # this expansion's jumps after its nested calls have settled their own
  # offsets. An inlined return joins the caller at the end of this body.
  -> expand_body(code, owner, base, depth, stack_need, dst)
    partial = depth == 0 && @region != nil
    first = partial ? @region.first : code.wire_entry
    stop = partial ? @region.stop : code.nops
    offsets = Array.new(stop + 1, nil)
    branches = []
    @root_branches = branches if depth == 0 && code.rescue_table != nil
    # A new invocation of an inline helper starts with nil locals, even
    # inside a loop. Backedges within the helper skip this initialization.
    if depth > 0 && @region == nil && @yield_plan == nil
      i = code.arity
      while i < code.local_names.size
        append(RbWireOp.new(:unset, base + i))
        i += 1
    words = code.instructions ## i64[]
    whole = @region == nil && @yield_plan == nil && @recursive == nil && @bc.wire_entry == 0
    pc = first
    while pc < stop
      offsets[pc] = @ops.size
      if partial && @region.exits.has_key?(pc)
        # Leave expression evaluation to Ruby, including allocation,
        # calls and exceptions. Inlined helpers still return locally.
        append(RbWireOp.new(:resume, -1, -1, -1, pc))
        pc = @region.exits[pc]
        next
      if whole
        @protected_region = code.rescue_table[pc] if depth == 0 && code.rescue_table != nil
        op = words[pc * 4]
        if op == RB_OP_RETRY
          ins = RbWireOp.new(:jump, -1, -1, -1, nil, words[pc * 4 + 1])
          branches.push(ins)
          append(ins)
          pc += 1
          next
        if @protected_region != nil && (op == RB_OP_DIV || op == RB_OP_MOD)
          # If the handler cannot be folded the usual division guard
          # restarts bytecode on zero. Float division never takes this edge.
          guard = RbWireRescue.new(owner, nil, nil, code.def_env, @protected_region, @bc.def_env)
          rescue_edge(guard, :zero_divisor, base + words[pc * 4 + 2], base + words[pc * 4 + 3])
        if op == RB_OP_CONST_GET || op == RB_OP_STR_LIT
          pc = expand_raise(code, owner, pc)
          return false if pc == nil
          next
      if !expand(code, owner, pc, base, depth, stack_need, dst, branches)
        return false
      return false if @ops.size > 192
      pc += 1
    offsets[pc] = @ops.size
    # No branch may enter a skipped expression or re-enter setup.
    append(RbWireOp.new(:resume, -1, -1, -1, stop)) if partial
    i = 0
    while i < branches.size
      ins = branches[i]
      return false if ins.target < first || ins.target > stop || offsets[ins.target] == nil
      ins.target = offsets[ins.target]
      i += 1
    true

  -> expand(code, owner, pc, base, depth, stack_need, dst, branches)
    words = code.instructions ## i64[]
    i = pc * 4
    op = words[i]
    a = words[i + 1]
    b = words[i + 2]
    if @recursive != nil
      # Only pure, direct self recursion can restart from the original
      # arguments after a miss. No callbacks or observable writes.
      if op == RB_OP_CALL_SELF
        return false if code.names[b] != code.name || code.aux[pc] != code.arity
        arg = words[i + 3]
        append(RbWireOp.new(:recur, a, arg, code.arity == 2 ? arg + 1 : -1))
        return true
      if op == RB_OP_SEND || op == RB_OP_SELF || op == RB_OP_IVAR_GET || op == RB_OP_IVAR_SET
        return false
    if @yield_plan != nil
      # Only register arithmetic can run without the method and block
      # activations. No sends, access to self, or observable stores.
      if op == RB_OP_YIELD
        body = @yield_plan.body
        return false if depth != 0 || words[i + 3] < body.arity
        child = @width
        @width += body.frame_size
        return false if @width > 64
        append(RbWireOp.new(:mov, child, base + b)) if body.arity == 1
        return expand_body(body, nil, child, 1, 0, base + a)
      if op == RB_OP_ENV_GET || op == RB_OP_ENV_SET
        return false if depth != 1
        index = @yield_plan.indexes[code.names[b]]
        return false if index == nil
        if op == RB_OP_ENV_SET
          @yield_plan.writes[index] = true
          append(RbWireOp.new(:put, index, base + a, -1, :i64))
        else
          append(RbWireOp.new(:mov, base + a, index))
        return true
      if op == RB_OP_NIL && depth == 0 && pc == code.nops - 2 && @yield_plan.returns_nil
        # A successful nil return needs a nonzero boxed success word.
        append(RbWireOp.new(:literal, base + a, -1, -1, 0))
        return true
      if op == RB_OP_CALL_SELF || op == RB_OP_SEND || op == RB_OP_SELF || op == RB_OP_IVAR_GET || op == RB_OP_IVAR_SET
        return false
    if op == RB_OP_CALL_SELF || op == RB_OP_SEND
      return inline_call(code, owner, pc, base, op == RB_OP_SEND, depth, stack_need)
    if op == RB_OP_IVAR_GET
      return field(owner, code.names[b], false, base + a)
    if op == RB_OP_IVAR_SET
      return field(owner, code.names[a], true, base + b)
    if op == RB_OP_SELF
      append(RbWireOp.new(:source, base + a, -1, -1, owner))
      return true
    if @region == nil && @yield_plan == nil
      if op == RB_OP_BOOL
        append(RbWireOp.new(:flag, base + a, -1, -1, b))
        return true
      if op == RB_OP_NIL
        append(RbWireOp.new(:unset, base + a))
        return true
    if @region != nil
      if op == RB_OP_NIL || op == RB_OP_BOOL || (op == RB_OP_CONST && rb_wire_type(code.consts[b]) == nil)
        # The constant pool owns object literals for this code's lifetime.
        literal = op == RB_OP_CONST ? code.consts[b] : (op == RB_OP_BOOL ? b != 0 : nil)
        append(RbWireOp.new(:boxed, base + a, -1, -1, literal))
        return true
    ins = RbWireOp.decode(code, pc)
    return false if ins == nil
    return false if @recursive != nil && ins.target >= 0 && ins.target <= pc
    return false if depth == 0 && @region != nil && ins.kind == :ret
    @inline_loops[@ops.size] = true if depth > 0 && ins.kind == :jump && ins.target > pc
    ins.relocate(base) if base > 0
    if depth > 0 && ins.kind == :ret
      append(RbWireOp.new(:mov, dst, ins.left))
      return true if pc + 1 == code.nops
      ins = RbWireOp.new(:jump, -1, -1, -1, nil, code.nops)
    elsif ins.target >= 0 && (ins.target >= code.nops || ins.target < code.wire_entry)
      return false
    branches.push(ins) if ins.target >= 0
    append(ins)
    true

  # Bytecode can keep arbitrary objects live across a region. Do not
  # guard or stage those objects just because the loop uses another
  # collection. An unconditional definition also kills the input. After
  # a branch, a conditional write may still need the old value at exit.
  -> region_input?(reg)
    straight = true
    i = 0
    while i < @ops.size
      ins = @ops[i]
      return true if ins.reads?(reg)
      return !straight if ins.dst == reg
      straight = false if ins.target >= 0
      i += 1
    false

  # A local used only for Ruby truth tests or copies needs no type
  # guard. In particular, copying a collection must not require numeric
  # elements or build a hash index. Trace demand backwards through
  # copies, killing it on definition. A temporary can hold an array
  # index at one PC and an unrelated Ruby object later in the loop.
  -> region_inputs
    # The expanded register window is capped at 64 slots.
    n = @ops.size ## i64
    typed = i64[n + 1]
    one = 1 ## i64
    changed = true
    while changed
      changed = false
      pc = n
      while pc > 0
        pc -= 1
        ins = @ops[pc] ## RbWireOp
        need = typed[pc + 1] ## i64
        need = 0 if ins.kind == :jump || ins.kind == :resume
        need = need | typed[ins.target] if ins.target >= 0
        read = ins.kind != :test
        if ins.dst >= 0
          bit = one << (ins.dst ## i64)
          read = (need & bit) != 0 if ins.kind == :mov
          need = need ^ bit if (need & bit) != 0
        need = need | (one << (ins.left ## i64)) if read && ins.left >= 0
        need = need | (one << (ins.right ## i64)) if ins.right >= 0
        need = need | (one << (ins.literal ## i64)) if ins.kind == :set
        if need != typed[pc]
          typed[pc] = need
          changed = true
    i = 0 ## i64
    while i < @types.size
      if !region_input?(i)
        @types[i] = nil
      elsif (typed[0] & (one << i)) == 0 || @types[i] == nil
        @types[i] = :boxed
      i += 1

  # A read-only array used exclusively for items[index].size can be
  # staged as an array of lengths. The index and its bounds check stay
  # in the loop. Neither the receiver copy nor the item may escape.
  -> project_sizes(pc)
    get = @ops[pc - 1]
    size = @ops[pc]
    locals = @bc.local_names.size
    return false if get.kind != :get || get.dst < locals || size.left != get.dst || @leaders[pc]
    src = get.left
    from = pc - 1
    while src >= locals && from > 0
      return false if @leaders[from]
      from -= 1
      op = @ops[from]
      return false if op.target >= 0
      if op.dst == src
        return false if op.kind != :mov || op.left >= locals
        src = op.left
    return false if src >= @types.size || @types[src] != :ivec
    i = 0
    while i < @ops.size
      op = @ops[i]
      return false if op.kind == :set || op.dst == src
      return false if op.reads?(src) && (i != from || op.right == src)
      return false if op.reads?(get.left) && (i != pc - 1 || op.right == get.left)
      return false if op.reads?(get.dst) && i != pc
      i += 1
    @size_input = src
    @ops[pc] = RbWireOp.new(:mov, size.dst, get.dst)
    true

  -> prepare
    @hints = Array.new(64, nil)
    i = 0
    while i < @types.size
      @hints[i] = @types[i]
      i += 1
    return false if @width > 64 || !expand_body(@bc, RbWireSource.new(-1), @prefix, 0, 0, -1)
    return false if @ops.size == 0 || @ops.size > 192
    @ops = RbWireUnroller.new(@ops).expand(@inline_loops) if @inline_loops.size > 0
    n = @ops.size
    @states = Array.new(n, nil)
    @leaders = Array.new(n, false)
    @blocks = Array.new(n, nil)
    @slots = Array.new(@width, nil)
    @floats = Array.new(@width, nil)
    pc = 0
    while pc < n
      ins = @ops[pc]
      if ins.target >= 0
        return false if ins.target >= n
        @leaders[ins.target] = true
        @leaders[pc + 1] = true if pc + 1 < n
      pc += 1
    pc = 1
    while pc < n
      break if @ops[pc].kind == :size && project_sizes(pc)
      pc += 1
    region_inputs() if @region != nil
    true

  # A join of distinct initialized values can still be copied as a
  # WValue. An uninitialized temporary stays unreadable on every path.
  -> merge(pc, state)
    prev = @states[pc]
    if prev == nil
      @states[pc] = state.dup()
      @work.push(pc)
      return nil
    changed = false
    i = 0
    while i < prev.size
      if prev[i] != nil && prev[i] != state[i]
        joined = @region != nil && state[i] != nil ? :boxed : nil
        if (prev[i] == :i64 && state[i] == :optional_int) || (prev[i] == :optional_int && state[i] == :i64)
          joined = :optional_int
        if prev[i] != joined
          prev[i] = joined
          changed = true
      i += 1
    @work.push(pc) if changed

  -> analyze
    n = @ops.size
    initial = Array.new(@width, nil)
    i = 0
    while i < @types.size
      initial[i] = @types[i]
      i += 1
    # Only named locals start as Ruby nil. Unlike inlined helpers,
    # loop-carried locals must keep their value across the backedge.
    if @region == nil && @yield_plan == nil && @bc.local_names != nil
      while i < @bc.local_names.size
        initial[i] = :optional_int if region_input?(i)
        i += 1
    @fields.each ->(f)
      initial[f.reg] = f.ty if f.input
    @leaders[0] = true
    merge(0, initial)
    has_return = false
    while @work.size > 0
      pc = @work.pop()
      ins = @ops[pc]
      state = @states[pc].dup()
      # The direct whole-method ABI has no receiver argument. A region
      # can stage self, which can be false or nil even in an Object method.
      if ins.kind == :test && state[ins.left].is_a?(RbWireSource) && @region == nil
        return false
      ty = ins.result_type(state)
      return false if ty == nil
      return false if @recursive != nil && ty == :f64
      if ins.kind == :ret || ins.kind == :resume
        has_return = true if ins.kind == :ret || @region != nil
        next
      state[ins.dst] = ty if ins.dst >= 0
      if ins.kind == :test && state[ins.left] == :optional_int
        # On the truthy edge the tested value is an integer, including
        # zero. The false edge still needs a fallback before arithmetic.
        truthy = state.dup()
        truthy[ins.left] = :i64
        merge(ins.target, ins.invert ? state : truthy)
        state = truthy if ins.invert
      elsif ins.target >= 0
        merge(ins.target, state)
      if ins.kind != :jump
        return false if pc + 1 >= n
        merge(pc + 1, state)
    @outputs = [] if @region != nil
    pc = 0
    while pc < n
      ins = @ops[pc]
      if @outputs != nil && @states[pc] != nil && ins.dst >= 0 && ins.dst < @bc.local_names.size
        @outputs.push(ins.dst) if !@outputs.include?(ins.dst)
      if @states[pc] != nil && (ins.kind == :get || ins.kind == :set || ins.kind == :size)
        if rb_wire_hash_type?(@states[pc][ins.left])
          @hash_writes = true if ins.kind == :set
          @hashed += 1
        else
          @writes = true if ins.kind == :set
          @indexed += 1 if ins.kind != :size
      pc += 1
    @boxed = Array.new(@width, false)
    has_return && (@outputs == nil || plan_writeback())

  # Keep original Ruby values alongside native representations only
  # where a join or an exit can observe them. Native hash indexes and
  # staged arrays are never Ruby references.
  -> plan_writeback
    pc = 0
    while pc < @ops.size
      state = @states[pc]
      ins = @ops[pc]
      if state != nil
        if ins.kind == :resume
          i = 0
          while i < @outputs.size
            reg = @outputs[i]
            ty = state[reg]
            return false if ty == nil
            @boxed[reg] = true if ty != :i64 && ty != :f64
            i += 1
        elsif ins.left >= 0 && state[ins.left] == :boxed
          @boxed[ins.left] = true
        elsif ins.kind == :test && state[ins.left].is_a?(RbWireSource)
          @boxed[ins.left] = true
      pc += 1
    # An identity can travel through several copies. Numbers and
    # comparisons can be boxed at the copy itself.
    changed = true
    while changed
      changed = false
      pc = 0
      while pc < @ops.size
        ins = @ops[pc]
        if @states[pc] != nil && ins.kind == :mov && @boxed[ins.dst] && !@boxed[ins.left]
          ty = @states[pc][ins.left]
          if ty != :i64 && ty != :f64 && ty != :bool
            @boxed[ins.left] = true
            changed = true
        pc += 1
    @outputs.each ->(reg) @boxed_outputs += 1 if @boxed[reg]
    true

  -> slot(reg, ty)
    slots = ty == :f64 ? @floats : (ty == :boxed ? @values : @slots)
    slots[reg] = @wf.new_slot(ty == :f64 ? :f64 : :i64) if slots[reg] == nil
    slots[reg]

  -> block
    @wf.new_block("b" + @wf.blocks.size.to_s)

  -> guard(ok)
    cont = block()
    @wf.emit_cond_br(ok, cont, @miss)
    @wf.set_block(cont)

  # Ruby integers promote. Inline values are signed 48-bit, so add/sub
  # fit in i64. Prove a product fits BEFORE multiplying by restricting
  # both factors to signed 32-bit. Check the result before its next use.
  -> in_range(value, bias)
    offset = @wf.emit_bin(:add_i64, value, @wf.emit_const_i64(bias))
    @wf.emit_cmp(:icmp_i64, :ult, offset, @wf.emit_const_i64(bias * 2))

  -> checked(value)
    guard(in_range(value, 140737488355328))
    value

  # Hardware division truncates toward zero. For opposite signs and a
  # nonzero remainder Ruby rounds down and gives % the divisor's sign.
  -> integer_division(ins, x, y)
    zero = @wf.emit_const_i64(0)
    guard(@wf.emit_cmp(:icmp_i64, :ne, y, zero))
    q = @wf.emit_bin(:sdiv_i64, x, y)
    rem = @wf.emit_bin(:sub_i64, x, @wf.emit_bin(:mul_i64, q, y))
    opposite = @wf.emit_cmp(:icmp_i64, :slt, @wf.emit_bin(:xor_i64, x, y), zero)
    adjust = @wf.emit_bin(:and_i64, opposite, @wf.emit_cmp(:icmp_i64, :ne, rem, zero))
    if ins.kind == :mod || ins.paired
      modulo = @wf.emit_bin(:add_i64, rem, @wf.emit_sel(:select_i64, adjust, y, zero, :i64))
      return modulo if ins.kind == :mod
      @remainder = modulo
    checked(@wf.emit_bin(:sub_i64, q, adjust))

  -> binary(ins, x, y, floating)
    kind = ins.kind
    case kind
    when :zero_divisor then @wf.emit_cmp(:icmp_i64, :eq, y, @wf.emit_const_i64(0))
    when :lt then @wf.emit_cmp(floating ? :fcmp_f64 : :icmp_i64, floating ? :olt : :slt, x, y)
    when :le then @wf.emit_cmp(floating ? :fcmp_f64 : :icmp_i64, floating ? :ole : :sle, x, y)
    when :gt then @wf.emit_cmp(floating ? :fcmp_f64 : :icmp_i64, floating ? :ogt : :sgt, x, y)
    when :ge then @wf.emit_cmp(floating ? :fcmp_f64 : :icmp_i64, floating ? :oge : :sge, x, y)
    when :eq, :ne
      eq = @wf.emit_cmp(floating ? :fcmp_f64 : :icmp_i64, floating ? :oeq : :eq, x, y)
      kind == :eq ? eq : @wf.emit_bin(:xor_i64, eq, @wf.emit_const_i64(1))
    when :band then @wf.emit_bin(:and_i64, x, y)
    when :bor then @wf.emit_bin(:or_i64, x, y)
    when :bxor then @wf.emit_bin(:xor_i64, x, y)
    when :add, :sub
      return @wf.emit_bin(kind == :add ? :fadd_f64 : :fsub_f64, x, y, :f64) if floating
      result = @wf.emit_bin(kind == :add ? :add_i64 : :sub_i64, x, y)
      ins.safe ? result : checked(result)
    when :div, :mod then floating ? @wf.emit_bin(:fdiv_f64, x, y, :f64) : integer_division(ins, x, y)
    when :mul
      return @wf.emit_bin(:fmul_f64, x, y, :f64) if floating
      guard(in_range(x, 2147483648)) if !ins.small_left
      guard(in_range(y, 2147483648)) if !ins.small_right && ins.left != ins.right
      result = @wf.emit_bin(:mul_i64, x, y)
      ins.safe ? result : checked(result)

  -> checked_index(array, pos)
    n = @wf.emit_arr_len(array)
    negative = @wf.emit_cmp(:icmp_i64, :slt, pos, @wf.emit_const_i64(0))
    pos = @wf.emit_sel(:select_i64, negative, @wf.emit_bin(:add_i64, pos, n), pos, :i64)
    guard(@wf.emit_cmp(:icmp_i64, :ult, pos, n))
    pos

  # Read-only methods use the actual WArray including its slice offset.
  # A writer instead sees a private, fully type-checked numeric buffer.
  -> array_access(ins, state, array)
    return @wf.emit_arr_len(array) if ins.kind == :size
    pos = @wf.emit_load_slot(slot(ins.right, :i64))
    pos = checked_index(array, pos) if !ins.safe
    fp = state[ins.left] == :fvec
    bits = @writes && fp ? -64 : 64
    ptr = @wf.emit_arr_ptr(array, bits)
    if ins.kind == :set
      item = @wf.emit_load_slot(slot(ins.literal, state[ins.literal]))
      @wf.emit_ta_set(ptr, pos, item, bits)
      return nil
    raw = @wf.emit_ta_get(ptr, pos, bits)
    return raw if @writes
    number_value(raw, fp)

  -> number_value(raw, fp)
    # Match __wv_is_double? and __wv_is_int? in core/runtime/wvalue.w.
    if fp
      ieee = @wf.emit_bin(:sub_i64, raw, @wf.emit_const_i64(281474976710656))
      guard(@wf.emit_cmp(:icmp_i64, :ule, ieee, @wf.emit_const_i64(-4503599627370496)))
      return @wf.emit_un(:unbox_float, raw, :f64)
    int_value(raw)

  -> int_value(raw)
    tag = @wf.emit_bin(:lshr_i64, raw, @wf.emit_const_i64(48))
    guard(@wf.emit_cmp(:icmp_i64, :eq, tag, @wf.emit_const_i64(65530)))
    integer_payload(raw)

  -> integer_payload(raw)
    shift = @wf.emit_const_i64(16)
    @wf.emit_bin(:ashr_i64, @wf.emit_bin(:shl_i64, raw, shift), shift)

  -> box_int(value)
    payload = @wf.emit_bin(:and_i64, value, @wf.emit_const_i64(281474976710655))
    @wf.emit_bin(:or_i64, payload, @wf.emit_const_i64(-1688849860263936))

  -> box_float(value)
    # Match __wv_box_f64. Cinder applies the tag bias but a negative
    # NaN payload could otherwise look like a non-numeric WValue.
    ordered = @wf.emit_cmp(:fcmp_f64, :oeq, value, value)
    boxed = @wf.emit_un(:nanbox_float, value, :i64)
    @wf.emit_sel(:select_i64, ordered, boxed, @wf.emit_const_i64(0x7FF9_0000_0000_0000), :i64)

  -> hash_word(ptr, offset)
    @wf.emit_ta_get(ptr, @wf.emit_const_i64(offset), 64)

  -> record(entry, field)
    offset = @wf.emit_bin(:shl_i64, entry, @wf.emit_const_i64(2))
    @wf.emit_bin(:add_i64, offset, @wf.emit_const_i64(field))

  # At most one undo record per live pair, even across many iterations.
  # Only tagged inline integers can be replaced without a GC barrier.
  -> store_pair(ptr, entry, pair, item, old)
    stamp = record(entry, RB_WIRE_STAMPS)
    prev = @wf.emit_ta_get(ptr, stamp, 64)
    epoch = hash_word(ptr, RB_WIRE_EPOCH)
    save = block()
    write = block()
    @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :eq, prev, epoch), write, save)
    @wf.set_block(save)
    old = int_value(hash_word(pair, 1)) if old == nil
    count = @wf.emit_bin(:add_i64, hash_word(ptr, RB_WIRE_UNDO), @wf.emit_const_i64(1))
    @wf.emit_ta_set(ptr, record(entry, RB_WIRE_VALUES), old, 64)
    @wf.emit_ta_set(ptr, stamp, epoch, 64)
    @wf.emit_ta_set(ptr, record(count, RB_WIRE_LOG), entry, 64)
    @wf.emit_ta_set(ptr, @wf.emit_const_i64(RB_WIRE_UNDO), count, 64)
    @wf.emit_br(write)
    @wf.set_block(write)
    @wf.emit_ta_set(pair, @wf.emit_const_i64(1), box_int(item), 64)

  -> probe_hash(ptr, key, mask)
    zero = @wf.emit_const_i64(0)
    one = @wf.emit_const_i64(1)
    buckets = @wf.emit_bin(:add_i64, @wf.emit_bin(:add_i64, mask, mask), @wf.emit_const_i64(RB_WIRE_BUCKETS + 2))
    first = @wf.emit_bin(:and_i64, key, mask)
    cursor = @wf.new_slot(:i64)
    @wf.emit_store_slot(cursor, first)
    probe = block()
    advance = block()
    ready = block()
    @wf.emit_br(probe)
    @wf.set_block(probe)
    pos = @wf.emit_load_slot(cursor)
    bucket = @wf.emit_bin(:add_i64, @wf.emit_bin(:and_i64, pos, mask), buckets)
    entry = @wf.emit_ta_get(ptr, bucket, 64)
    missing = @wf.emit_cmp(:icmp_i64, :eq, entry, zero)
    stored = @wf.emit_ta_get(ptr, record(entry, RB_WIRE_KEYS), 64)
    match = @wf.emit_cmp(:icmp_i64, :eq, stored, key)
    @wf.emit_cond_br(@wf.emit_bin(:or_i64, missing, match), ready, advance)
    @wf.set_block(advance)
    following = @wf.emit_bin(:add_i64, pos, one)
    @wf.emit_store_slot(cursor, following)
    limit = @wf.emit_bin(:add_i64, first, @wf.emit_const_i64(RB_WIRE_PROBES))
    @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :ult, following, limit), probe, @miss)
    @wf.set_block(ready)

    [bucket, entry, missing]

  -> live_pair(ptr, idx)
    entries = @wf.emit_arr_ptr(hash_word(ptr, RB_WIRE_PAIRS), 64)
    @wf.emit_arr_ptr(@wf.emit_ta_get(entries, idx, 64), 64)

  -> pending_access(ins, ptr, key, mask, found, item)
    bucket = found[0]
    entry = found[1]
    missing = found[2]
    if ins.kind == :get
      value = @wf.emit_ta_get(ptr, record(entry, RB_WIRE_VALUES), 64)
      guard(@wf.emit_cmp(:icmp_i64, :ne, value, @wf.emit_const_i64(RB_WIRE_MAG)))
      return value
    count = @wf.emit_bin(:add_i64, hash_word(ptr, RB_WIRE_COUNT), missing)
    cap = @wf.emit_bin(:lshr_i64, @wf.emit_bin(:add_i64, mask, @wf.emit_const_i64(1)), @wf.emit_const_i64(1))
    guard(@wf.emit_cmp(:icmp_i64, :ule, count, cap))
    dest = @wf.emit_sel(:select_i64, missing, count, entry, :i64)
    @wf.emit_ta_set(ptr, @wf.emit_const_i64(RB_WIRE_COUNT), count, 64)
    @wf.emit_ta_set(ptr, bucket, dest, 64)
    @wf.emit_ta_set(ptr, record(dest, RB_WIRE_KEYS), key, 64)
    @wf.emit_ta_set(ptr, record(dest, RB_WIRE_VALUES), item, 64)
    nil

  -> hash_access(ins, table, kind)
    ptr = @wf.emit_arr_ptr(table, 64)
    return hash_word(ptr, RB_WIRE_COUNT) if ins.kind == :size
    key = @wf.emit_load_slot(slot(ins.right, :i64))
    writing = ins.kind == :set
    item = writing ? @wf.emit_load_slot(slot(ins.literal, :i64)) : nil
    # Local value numbers match copies too, including a saved receiver
    # and key in h[k] = h[k] + 1. Nothing can insert between the probes.
    receiver_id = @numbers[ins.left]
    key_id = @numbers[ins.right]
    reuse = writing && @lookup != nil && @receiver_id == receiver_id && @key_id == key_id
    @receiver_id = receiver_id
    @key_id = key_id
    @reused += 1 if reuse
    # For populated tables specialize on existing keys. A missing key
    # leaves the whole operation, including default handling, to Ruby.
    if kind == :dense_hash || kind == :range_hash || kind == :indexed_hash
      if reuse
        idx = @lookup[0]
        pair = @lookup[1]
      else
        if kind == :dense_hash || kind == :range_hash
          idx = @wf.emit_bin(:sub_i64, key, hash_word(ptr, RB_WIRE_KEYS))
          if kind == :range_hash
            span = @wf.emit_un(:neg_i64, hash_word(ptr, RB_WIRE_MASK))
            guard(@wf.emit_cmp(:icmp_i64, :ult, idx, span))
            start = record(hash_word(ptr, RB_WIRE_BASE), RB_WIRE_BUCKETS)
            row = @wf.emit_ta_get(ptr, @wf.emit_bin(:add_i64, start, idx), 64)
            idx = @wf.emit_bin(:sub_i64, row, @wf.emit_const_i64(1))
        else
          offset = @wf.emit_bin(:and_i64, key, hash_word(ptr, RB_WIRE_MASK))
          bucket = @wf.emit_bin(:add_i64, hash_word(ptr, RB_WIRE_LOG), offset)
          row = @wf.emit_ta_get(ptr, bucket, 64)
          stored = @wf.emit_ta_get(ptr, record(row, RB_WIRE_KEYS), 64)
          guard(@wf.emit_cmp(:icmp_i64, :eq, stored, key))
          idx = @wf.emit_bin(:sub_i64, row, @wf.emit_const_i64(1))
        guard(@wf.emit_cmp(:icmp_i64, :ult, idx, hash_word(ptr, RB_WIRE_BASE)))
        pair = live_pair(ptr, idx)
      if !writing
        value = int_value(hash_word(pair, 1))
        @lookup = [idx, pair, value]
        return value
      entry = @wf.emit_bin(:add_i64, idx, @wf.emit_const_i64(1))
      store_pair(ptr, entry, pair, item, reuse ? @lookup[2] : nil)
      return nil

    mask = kind == :empty_hash ? @wf.emit_const_i64(2 * RB_WIRE_INITIAL_CAP - 1) : hash_word(ptr, RB_WIRE_MASK)
    found = reuse ? @lookup : probe_hash(ptr, key, mask)
    @lookup = found if !writing
    return pending_access(ins, ptr, key, mask, found, item) if kind == :empty_hash

    # One unsigned test separates existing pairs from missing keys and
    # insertions. Only a live entry may dereference the VM's pair array.
    live = block()
    pending = block()
    done = block()
    entry = found[1]
    idx = @wf.emit_bin(:sub_i64, entry, @wf.emit_const_i64(1))
    result = @wf.new_slot(:i64) if !writing
    @wf.emit_cond_br(@wf.emit_cmp(:icmp_i64, :ult, idx, hash_word(ptr, RB_WIRE_BASE)), live, pending)
    @wf.set_block(live)
    pair = live_pair(ptr, idx)
    if writing
      store_pair(ptr, entry, pair, item, nil)
    else
      @wf.emit_store_slot(result, int_value(hash_word(pair, 1)))
    @wf.emit_br(done)
    @wf.set_block(pending)
    value = pending_access(ins, ptr, key, mask, found, item)
    @wf.emit_store_slot(result, value) if !writing
    @wf.emit_br(done)
    @wf.set_block(done)
    return @wf.emit_load_slot(result) if !writing
    nil

  # The invocation stages the original reference in a separate input
  # word. It stays rooted in the Ruby frame for the entire native call.
  -> original(source)
    index = @width + 1 + @origins.size
    @origins.push(source)
    @wf.emit_ta_get(@ip, @wf.emit_const_i64(index), 64)

  -> boxed_value(v, ty)
    return box_int(v) if ty == :i64
    return box_float(v) if ty == :f64
    if ty == :bool
      yes = @wf.emit_const_i64(wvalue_bits(true) ## i64)
      no = @wf.emit_const_i64(wvalue_bits(false) ## i64)
      return @wf.emit_sel(:select_i64, v, yes, no, :i64)
    v

  # The last two parameters carry remaining guest depth and shared work
  # fuel. A failed child propagates its sentinel before any further math.
  -> recursive_call(args)
    depth = @recursive.arity
    guard(@wf.emit_cmp(:icmp_i64, :sgt, depth, @wf.emit_const_i64(0)))
    # Apply the same guarded argument return as the register VM. The
    # depth check still counts the elided frame against Ruby's stack.
    if @recursive.return_guard
      words = @recursive.instructions ## i64[]
      cmp = words[0] == RB_OP_JGE_IMM ? :slt : :sle
      done = block()
      descend = block()
      result = @wf.new_slot(:i64)
      @wf.emit_store_slot(result, args[words[5]])
      base = @wf.emit_cmp(:icmp_i64, cmp, args[words[1]], @wf.emit_const_i64(words[2]))
      @wf.emit_cond_br(base, done, descend)
      @wf.set_block(descend)
    args.push(@wf.emit_bin(:sub_i64, depth, @wf.emit_const_i64(1)))
    args.push(depth + 1)
    child = @wf.emit_call_c(@wf.name, args, :i64)
    guard(@wf.emit_cmp(:icmp_i64, :ne, child, @wf.emit_const_i64(RB_WIRE_MAG)))
    return child if !@recursive.return_guard
    @wf.emit_store_slot(result, child)
    @wf.emit_br(done)
    @wf.set_block(done)
    @wf.emit_load_slot(result)

  -> value(ins, state, ty)
    return @remainder if ins.paired && ins.kind == :mod
    # All integer results have passed the signed 48-bit range guard.
    # Reserve the first out-of-range value for nil in this representation.
    return @wf.emit_const_i64(RB_WIRE_MAG) if ins.kind == :unset
    return @wf.emit_const_i64(ins.literal) if ins.kind == :flag
    return @wf.emit_const_i64(wvalue_bits(ins.literal) ## i64) if ins.kind == :boxed
    if ins.kind == :literal
      return ty == :f64 ? @wf.emit_const_f64(ins.literal) : @wf.emit_const_i64(ins.literal)
    lt = state[ins.left]
    if ins.kind == :test && lt != :bool
      if lt == :optional_int
        raw = @wf.emit_load_slot(slot(ins.left, lt))
        return @wf.emit_cmp(:icmp_i64, :ne, raw, @wf.emit_const_i64(RB_WIRE_MAG))
      return @wf.emit_const_i64(1) if lt != :boxed && !lt.is_a?(RbWireSource)
      raw = @wf.emit_load_slot(slot(ins.left, :boxed))
      present = @wf.emit_cmp(:icmp_i64, :ne, raw, @wf.emit_const_i64(wvalue_bits(nil) ## i64))
      truth = @wf.emit_cmp(:icmp_i64, :ne, raw, @wf.emit_const_i64(wvalue_bits(false) ## i64))
      return @wf.emit_bin(:and_i64, present, truth)
    x = @wf.emit_load_slot(slot(ins.left, lt))
    if ins.kind == :recur
      args = [x]
      args.push(@wf.emit_load_slot(slot(ins.right, :i64))) if ins.right >= 0
      return recursive_call(args)
    return x if ins.kind == :mov || ins.kind == :put || ins.kind == :test || ins.kind == :ret
    return hash_access(ins, x, lt) if rb_wire_hash_type?(lt)
    return array_access(ins, state, x) if ins.kind == :get || ins.kind == :set || ins.kind == :size
    if ins.kind == :neg
      return lt == :f64 ? @wf.emit_un(:fneg_f64, x, :f64) : checked(@wf.emit_un(:neg_i64, x))
    rt = ins.right < 0 ? :i64 : state[ins.right]
    y = ins.right < 0 ? @wf.emit_const_i64(ins.literal) : @wf.emit_load_slot(slot(ins.right, rt))
    # Every integer reaching here is exactly representable in binary64.
    floating = lt == :f64 || rt == :f64
    if floating
      x = @wf.emit_un(:sitofp_i64_f64, x, :f64) if lt == :i64
      y = @wf.emit_un(:sitofp_i64_f64, y, :f64) if rt == :i64
    binary(ins, x, y, floating)

  -> guard_trip_count
    cmp = @ops[@counted.test]
    return nil if cmp.right < 0
    if @counted.size_reg >= 0
      bound = @wf.emit_arr_len(@wf.emit_load_slot(slot(@counted.size_reg, :i64)))
    else
      bound = @wf.emit_load_slot(slot(cmp.right, :i64))
    guard(@wf.emit_cmp(:icmp_i64, :sle, bound, @wf.emit_const_i64(@counted.limit)))

  -> emit_instruction(pc)
    ins = @ops[pc]
    state = @states[pc]
    if @counted != nil
      guard_trip_count() if pc == @counted.entry
    elsif ins.target >= 0 && ins.target <= pc
      # Bound time away from VM polling even for a nonterminating Ruby loop.
      left = @wf.emit_bin(:sub_i64, @wf.emit_load_slot(@fuel), @wf.emit_const_i64(1))
      @wf.emit_store_slot(@fuel, left)
      guard(@wf.emit_cmp(:icmp_i64, :sgt, left, @wf.emit_const_i64(0)))
    if ins.kind == :resume && @region == nil
      @wf.emit_br(@miss)
      return nil
    if ins.kind == :jump
      @wf.emit_br(@blocks[ins.target])
      return nil
    ty = ins.result_type(state)
    # An adjacent quotient and remainder can share a hardware divide.
    # Only reuse if both operands are still live and no branch can enter.
    if ins.kind == :div && ty == :i64 && !@leaders[pc + 1]
      mod = @ops[pc + 1]
      if mod.kind == :mod && mod.left == ins.left && mod.right == ins.right && ins.dst != ins.left && ins.dst != ins.right
        ins.paired = true
        mod.paired = true
    # Receiver markers describe guarded access paths, never raw storage.
    marker = ty.is_a?(RbWireSource)
    v = marker || ins.kind == :resume ? nil : value(ins, state, ty)
    if ins.kind == :ret || ins.kind == :resume
      if ins.kind == :resume
        # Inputs are dead now. Reuse their scratch words for boxed
        # outputs, leaving the real frame intact on every guard exit.
        @outputs.each ->(reg)
          repr = @boxed[reg] ? :boxed : state[reg]
          bits = boxed_value(@wf.emit_load_slot(slot(reg, repr)), repr)
          @wf.emit_ta_set(@ip, @wf.emit_const_i64(reg), bits, 64)
        result = box_int(@wf.emit_const_i64(ins.literal))
      else
        v = checked(v) if @counted != nil && @counted.deferred == ins.left
        result = @recursive != nil ? v : (ty == :f64 ? box_float(v) : box_int(v))
        if @yield_plan != nil
          # Stage captures after the last possible guard, before RET.
          @yield_plan.writes.each ->(index, _)
            word = box_int(@wf.emit_load_slot(slot(index, :i64)))
            @wf.emit_ta_set(@ip, @wf.emit_const_i64(index), word, 64)
      @fields.each ->(f)
        if f.written
          output = @wf.emit_load_slot(slot(f.reg, f.ty))
          is_fp = f.ty == :f64
          @wf.emit_ta_set(is_fp ? @fp : @ip, @wf.emit_const_i64(f.reg + 1), output, is_fp ? -64 : 64)
      @wf.emit_ret(result)
    elsif ins.target >= 0
      jump = @blocks[ins.target]
      fall = @blocks[pc + 1]
      @wf.emit_cond_br(v, ins.invert ? fall : jump, ins.invert ? jump : fall)
    else
      @wf.emit_store_slot(slot(ins.dst, ty), v) if ins.dst >= 0 && !marker
      if ins.dst >= 0 && @boxed[ins.dst] && ty != :boxed
        if ins.kind == :source
          raw = original(ins.literal)
        elsif marker || rb_wire_hash_type?(ty) || ty == :ivec || ty == :fvec
          raw = @wf.emit_load_slot(slot(ins.left, :boxed))
        else
          raw = boxed_value(v, ty)
        @wf.emit_store_slot(slot(ins.dst, :boxed), raw)
      @wf.emit_br(@blocks[pc + 1]) if @leaders[pc + 1]

  -> lower
    return nil if !prepare() || !analyze()
    if @recursive != nil
      return lower_recursive()
    plan = RbWireLoop.new(@ops, @states, @width)
    @counted = plan.prove() ? plan : nil
    # Scalar methods need no host staging. Check boxed arguments in
    # native code, directly in the VM's read-only register window.
    @register_args = @outputs == nil && @helpers.size == 0 && @fields.size == 0 && @rescue_guards == nil
    @types.each ->(ty)
      @register_args = false if ty != :i64 && ty != :f64
    params = @register_args ? ["stack", "start"] : ["ints", "floats"]
    @wf = WireFunc.new("ruby_" + @bc.name, params, [:i64, :i64], [0, 0], :i64, :raw)
    @values = Array.new(@width, nil)
    @miss = @wf.new_block("fallback")
    @ip = @wf.emit_arr_ptr(0, 64)
    @fp = @wf.emit_arr_ptr(1, -64) if !@register_args
    i = 0
    while i < @types.size
      if @types[i] != nil && !@types[i].is_a?(RbWireSource)
        fp = @types[i] == :f64
        if @register_args
          pos = @wf.emit_bin(:add_i64, 1, @wf.emit_const_i64(i))
          input = number_value(@wf.emit_ta_get(@ip, pos, 64), fp)
        else
          input = @wf.emit_ta_get(fp ? @fp : @ip, @wf.emit_const_i64(i), fp ? -64 : 64)
        @wf.emit_store_slot(slot(i, @types[i]), input)
      if @boxed[i] && @types[i] != nil && @types[i] != :boxed
        @wf.emit_store_slot(slot(i, :boxed), original(RbWireSource.new(i)))
      i += 1
    @fields.each ->(f)
      if f.input && !f.ty.is_a?(RbWireSource)
        fp = f.ty == :f64
        input = @wf.emit_ta_get(fp ? @fp : @ip, @wf.emit_const_i64(f.reg + 1), fp ? -64 : 64)
        @wf.emit_store_slot(slot(f.reg, f.ty), input)
      if @boxed[f.reg] && f.ty.is_a?(RbWireSource)
        @wf.emit_store_slot(slot(f.reg, :boxed), original(f.ty))
    if @counted == nil
      @fuel = @wf.new_slot(:i64)
      @wf.emit_store_slot(@fuel, @wf.emit_const_i64(RB_WIRE_BUDGET))
    emit_body(0)

  -> lower_recursive
    n = @recursive.arity
    params = n == 1 ? ["arg", "depth", "fuel"] : ["arg", "second", "depth", "fuel"]
    @wf = WireFunc.new("ruby_recursive", params, Array.new(n + 2, :i64), Array.new(n + 2, 0), :i64, :raw)
    @miss = @wf.new_block("fallback")
    counter = @wf.emit_arr_ptr(n + 1, 64)
    zero = @wf.emit_const_i64(0)
    left = @wf.emit_ta_get(counter, zero, 64)
    guard(@wf.emit_cmp(:icmp_i64, :sgt, left, zero))
    @wf.emit_ta_set(counter, zero, @wf.emit_bin(:sub_i64, left, @wf.emit_const_i64(1)), 64)
    @wf.emit_store_slot(slot(0, :i64), 0)
    @wf.emit_store_slot(slot(1, :i64), 1) if n == 2
    emit_body(RB_WIRE_MAG)

  -> emit_body(failure)
    i = @types.size
    while i < @width
      if @states[0][i] == :optional_int
        @wf.emit_store_slot(slot(i, :i64), @wf.emit_const_i64(RB_WIRE_MAG))
      i += 1
    pc = 0
    while pc < @ops.size
      @blocks[pc] = block() if @leaders[pc] && @states[pc] != nil
      pc += 1
    @numbers = Array.new(@width, nil) if @hashed > 0
    @wf.emit_br(@blocks[0])
    @wf.set_block(@miss)
    @wf.emit_ret(@wf.emit_const_i64(failure))
    pc = 0
    while pc < @ops.size
      if @states[pc] != nil
        @wf.set_block(@blocks[pc]) if @leaders[pc]
        if @hashed > 0 && @leaders[pc]
          @lookup = nil
          i = 0
          while i < @width
            @numbers[i] = i
            i += 1
        emit_instruction(pc)
        if @hashed > 0
          ins = @ops[pc]
          @lookup = nil if ins.kind == :set
          if ins.dst >= 0
            @numbers[ins.dst] = ins.kind == :mov ? @numbers[ins.left] : @width + pc
      pc += 1
    @wf

# The array parameters carry their storage types into the copy loops.
# In particular, converting an erased buffer with "## f64[]" would make
# a second allocation and leave the original scratch array unchanged.
fn rb_wire_stage_int(ary, buf, n) (w64[] i64[] i64) bool
  k = 0
  while k < n
    v = ary[k]
    return false if !v.is_a?(Integer) || v.is_a?(BigInt)
    buf[k] = v ## i64
    k += 1
  true

fn rb_wire_stage_float(ary, buf, n) (w64[] f64[] i64) bool
  k = 0
  while k < n
    v = ary[k]
    return false if !v.is_a?(Float)
    buf[k] = v ## f64
    k += 1
  true

fn rb_wire_commit_int(ary, buf, n) (w64[] i64[] i64) i64
  k = 0
  while k < n
    ary[k] = buf[k]
    k += 1
  k

fn rb_wire_commit_float(ary, buf, n) (w64[] f64[] i64) i64
  k = 0
  while k < n
    ary[k] = buf[k]
    k += 1
  k

# Build the key index once. Never cache the value or a raw slot address.
# All pairs are internal two-element boxed arrays made by RbHash.
fn rb_wire_index_hash(entries, buf, n, cap) (w64[] i64[] i64 i64) bool
  mask = 2 * cap - 1
  buckets = RB_WIRE_BUCKETS + 4 * cap
  # Entry zero never needs an undo slot. Keep the bucket offset here.
  buf[RB_WIRE_LOG] = buckets
  buf[RB_WIRE_MASK] = mask
  i = 0 ## i64
  while i <= mask
    buf[buckets + i] = 0
    i += 1
  i = 0
  while i < n
    pair = entries[i] ## array
    k = pair[0]
    return false if !k.is_a?(Integer) || k.is_a?(BigInt)
    key = k ## i64
    pos = key & mask
    limit = pos + RB_WIRE_PROBES
    while buf[buckets + (pos & mask)] != 0
      pos += 1
      return false if pos >= limit
    i += 1
    buf[buckets + (pos & mask)] = i
    buf[RB_WIRE_KEYS + 4 * i] = key
    buf[RB_WIRE_STAMPS + 4 * i] = 0
  buf[RB_WIRE_EPOCH] = 0
  true

# The JIT cannot invoke Ruby while these writes are live. On failure
# restore each touched pair once, before the VM retries any instruction.
fn rb_wire_undo_hash(entries, buf) (w64[] i64[]) i64
  i = buf[RB_WIRE_UNDO]
  while i > 0
    entry = buf[RB_WIRE_LOG + 4 * i]
    pair = entries[entry - 1] ## array
    pair[1] = buf[RB_WIRE_VALUES + 4 * entry]
    i -= 1
  i

+ RbWireCode
  ro :iterator_guard
  -> new(@address, types, compiler, @jit, @iterator_guard = nil)
    @recursive = compiler.recursive
    if @recursive != nil
      @budget = i64[1]
      return nil
    @register_args = compiler.register_args
    return nil if @register_args
    # Source paths are already recorded on fields and helper sites. The
    # argument loop needs only the guard kind, even for object arguments.
    @types = types.map ->(ty) ty.is_a?(RbWireSource) ? :object : ty
    @fields = compiler.fields
    @outputs = compiler.outputs
    @origins = compiler.origins
    @base = compiler.width + 1
    @helpers = compiler.helpers
    @rescue_guards = compiler.rescue_guards
    @writes = compiler.writes
    @hash_writes = compiler.hash_writes
    @size_input = compiler.size_input
    @stack_need = compiler.stack_need
    n = @types.size + 1
    n = @fields.last.reg + 2 if @fields.size > 0
    n = @base + @origins.size if @origins.size > 0
    @ints = i64[n]
    @floats = f64[n]
    @scratch = Array.new(n, nil)

  # A direct native entry has no Ruby callbacks. Only read-only ones
  # can share a result across iterations with identical inputs.
  -> repeatable?(available)
    return false if @recursive != nil
    return true if @register_args
    return false if @writes || @hash_writes || @stack_need > available
    i = 0
    while i < @fields.size
      return false if @fields[i].written
      i += 1
    true

  # Writers need a single journal or scratch buffer per object. Aliased
  # readers must use the same index so neither can replace the other's.
  -> unaliased?(registers, offset, index, a, reading = false)
    stack = registers ## array
    start = offset ## i64
    types = @types ## array
    j = 0
    while j < index
      # A boxed copy only observes identity or truth, never storage.
      if types[j] != nil && types[j] != :boxed && (!reading || types[j] != types[index])
        return false if wvalue_bits(stack[start + j]) == wvalue_bits(a)
      j += 1
    true

  -> stage(stack, start, index, a, fp)
    scratch = @scratch ## array
    ary = a ## array
    n = ary.size ## i64
    return false if n > 65536 || !unaliased?(stack, start, index, a)
    buf = scratch[index]
    if buf == nil || buf.size != n
      buf = fp ? f64[n] : i64[n]
      scratch[index] = buf
    fp ? rb_wire_stage_float(ary, buf, n) : rb_wire_stage_int(ary, buf, n)

  # Refresh on every invocation, including after mutation of an element.
  # Bound speculative work on arrays a loop may barely touch.
  -> stage_sizes(vm, index, items)
    ary = items ## array
    return false if ary.size > 256
    buf = @scratch[index]
    if buf == nil || buf.size != ary.size
      buf = Array.new(ary.size, 0)
      @scratch[index] = buf
    i = 0
    while i < ary.size
      item = ary[i]
      if item.is_a?(Array)
        return false if !vm.wire_array?(rb_array_key(item), false)
        buf[i] = item.size
      elsif item.is_a?(RbHash)
        return false if !@jit.hashes_ok || !vm.wire_hash?(item, false)
        buf[i] = item.size
      elsif item.is_a?(RbString)
        return false if !vm.wire_string?(item) || vm.c_string.lookup_method("size") != nil || vm.c_string.lookup_method("length") != nil
        return false if item.byte_size() > 4096
        buf[i] = item.char_length()
      else
        return false
      i += 1
    true

  # A zero mask denotes consecutive keys. A negative mask holds the
  # negated span of a direct-address table. Positive masks are probes.
  -> position_index(hash, n, table, dense)
    h = hash ## RbHash
    if table != nil
      cached = table ## i64[]
      mask = cached[RB_WIRE_MASK]
      if dense && mask == 0
        return table if !@hash_writes || cached.size > RB_WIRE_BUCKETS
      elsif !dense && mask < 0
        return table
    range = rb_wire_key_range(h.entries, n)
    return nil if range == nil || (dense && range[1] != 0)
    span = dense ? 0 : (range[1] == 0 ? n : range[1])
    size = RB_WIRE_BUCKETS + span
    size += 4 * n if @hash_writes || !dense
    buf = i64[size]
    buf[RB_WIRE_KEYS] = range[0]
    buf[RB_WIRE_MASK] = -span
    buf[RB_WIRE_EPOCH] = 0
    if !dense
      pairs = h.entries ## array
      start = RB_WIRE_BUCKETS + 4 * n
      origin = range[0] ## i64
      i = 0 ## i64
      while i < n
        pair = pairs[i] ## array
        offset = (pair[0] ## i64) - origin
        buf[start + offset] = i + 1
        i += 1
    h.wire_index = buf
    @jit.indexes += 1
    buf

  -> bind_hash(index, hash, ints)
    h = hash ## RbHash
    types = @types ## array
    scratch = @scratch ## array
    n = h.size
    return false if n > RB_WIRE_HASH_CAP || (types[index] == :empty_hash && n != 0)
    fallback = h.default_val
    return false if fallback != nil && rb_wire_type(fallback) != :i64
    table = h.wire_index
    if types[index] == :dense_hash || types[index] == :range_hash
      table = position_index(h, n, table, types[index] == :dense_hash)
      return false if table == nil
    elsif table != nil
      # A different method may have attached a positional index only.
      cached = table ## i64[]
      table = nil if cached[RB_WIRE_MASK] <= 0
    if table == nil
      # Empty hashes are common in counting loops. Reuse the method's
      # insertion buffer instead of attaching an empty index to each one.
      cap = n == 0 ? RB_WIRE_INITIAL_CAP : rb_wire_hash_capacity(n)
      table = scratch[index] if n == 0
      if table == nil
        table = i64[RB_WIRE_BUCKETS + 6 * cap]
      return false if !rb_wire_index_hash(h.entries, table, n, cap)
      if n == 0
        scratch[index] = table
      else
        h.wire_index = table
        @jit.indexes += 1
    buf = table ## i64[]
    buf[RB_WIRE_COUNT] = n
    buf[RB_WIRE_BASE] = n
    if n > 0
      buf[RB_WIRE_PAIRS] = wvalue_bits(h.entries) ## i64
    buf[RB_WIRE_VALUES] = fallback == nil ? RB_WIRE_MAG : fallback
    buf[RB_WIRE_EPOCH] += 1
    buf[RB_WIRE_UNDO] = 0
    words = ints ## i64[]
    words[index] = wvalue_bits(table) ## i64
    true

  -> finish_hash(index, hash, success)
    h = hash ## RbHash
    scratch = @scratch ## array
    table = h.wire_index
    table = scratch[index] if table == nil
    buf = table ## i64[]
    i = buf[RB_WIRE_BASE]
    # New keys exist only in the index until the whole method succeeds.
    # After either outcome its positions need rebuilding if it grew.
    h.wire_index = nil if buf[RB_WIRE_COUNT] != i
    if !success
      if buf[RB_WIRE_UNDO] > 0
        @jit.restored += buf[RB_WIRE_UNDO]
        rb_wire_undo_hash(h.entries, buf)
      return nil
    while i < buf[RB_WIRE_COUNT]
      i += 1
      h.set(buf[RB_WIRE_KEYS + 4 * i], buf[RB_WIRE_VALUES + 4 * i])

  -> finish_collections(jit, registers, offset, success)
    stack = registers ## array
    start = offset ## i64
    types = @types ## array
    scratch = @scratch ## array
    i = 0
    while i < types.size
      buf = scratch[i]
      if rb_wire_hash_type?(types[i])
        finish_hash(i, stack[start + i], success) if @hash_writes
      elsif success && buf != nil
        ary = stack[start + i] ## array
        jit.detach_array(ary)
        n = ary.size ## i64
        if types[i] == :ivec
          rb_wire_commit_int(ary, buf, n)
        else
          rb_wire_commit_float(ary, buf, n)
      i += 1

  -> run_recursive(vm, recv, stack, start)
    bc = @recursive ## RbBytecode
    # The same method body can run under an alias or on a subclass whose
    # recursive send resolves elsewhere. Recheck the actual dispatch.
    return nil if wvalue_bits(vm.direct_target(recv, bc.name, bc.arity, false)) != wvalue_bits(bc)
    a = stack[start]
    return nil if rb_wire_type(a) != :i64
    remaining = (stack.size - vm.stack_top) / bc.frame_size
    remaining = 128 if remaining > 128
    @budget[0] = RB_WIRE_BUDGET
    counter = wvalue_bits(@budget) ## i64
    if bc.arity == 1
      raw = cinder_raw_call3(@address, a, remaining, counter)
    else
      b = stack[start + 1]
      return nil if rb_wire_type(b) != :i64
      raw = cinder_raw_call4(@address, a, b, remaining, counter)
    raw == RB_WIRE_MAG ? nil : raw

  -> run(machine, recv, offset, inputs = nil)
    vm = machine ## RbVM
    if @iterator_guard != nil
      return nil if !@iterator_guard.valid?(vm, recv)
    stack = (inputs == nil ? vm.reg_stack : inputs) ## array
    start = offset ## i64
    return run_recursive(vm, recv, stack, start) if @recursive != nil
    if @register_args
      return wvalue_from_bits(cinder_raw_call2(@address, wvalue_bits(stack) ## i64, start))
    types = @types ## array
    fields = @fields ## array
    helpers = @helpers ## array
    scratch = @scratch ## array
    jit = @jit ## RbWireJit
    return nil if @stack_need > 0 && vm.stack_top + @stack_need > stack.size
    j = 0
    while j < helpers.size
      helper = helpers[j] ## RbWireHelper
      source = helper.source ## RbWireSource
      return nil if !helper.matches?(vm, source.resolve(recv, stack, start))
      j += 1
    if @rescue_guards != nil
      j = 0
      while j < @rescue_guards.size
        guard = @rescue_guards[j] ## RbWireRescue
        receiver = guard.source.resolve(recv, stack, start)
        return nil if guard.resolve(vm, receiver) != guard.handler
        j += 1
    ints = @ints ## i64[]
    floats = @floats ## f64[]
    j = 0
    while j < fields.size
      field = fields[j] ## RbWireField
      source = field.source ## RbWireSource
      obj = source.resolve(recv, stack, start)
      return nil if !rb_wire_object?(obj) || (field.written && obj.frozen)
      if field.input
        val = vm.read_ivar(obj, field.name)
        if field.ty != :i64 && field.ty != :f64
          return nil if !rb_wire_object?(val)
        else
          return nil if rb_wire_type(val) != field.ty
          if field.ty == :i64
            ints[field.reg + 1] = val ## i64
          else
            floats[field.reg + 1] = val ## f64
      # Two access paths to a writable field must share its native slot.
      k = 0
      while k < j
        other = fields[k] ## RbWireField
        if (field.written || other.written) && field.name == other.name
          return nil if wvalue_bits(other.source.resolve(recv, stack, start)) == wvalue_bits(obj)
        k += 1
      j += 1
    i = 0 ## i64
    while i < types.size
      v = stack[start + i]
      ty = types[i]
      if ty == :boxed
        ints[i] = wvalue_bits(v) ## i64
      elsif ty == :i64
        return nil if !v.is_a?(Integer) || v.is_a?(BigInt)
        ints[i] = v ## i64
      elsif ty == :f64
        return nil if !v.is_a?(Float)
        floats[i] = v ## f64
      elsif ty == nil || ty == :object
        return nil if ty != nil && !rb_wire_object?(v)
      elsif rb_wire_hash_type?(ty)
        return nil if !jit.hashes_ok || !vm.wire_hash?(v, @hash_writes)
        return nil if !unaliased?(stack, start, i, v, !@hash_writes)
        return nil if !bind_hash(i, v, ints)
      else
        # WArrayMetaView.ebits == 65 denotes boxed WValue slots.
        return nil if !jit.arrays_ok || ((wvalue_bits(v) >> 48) & 65535) != 65524
        key = rb_array_key(v)
        return nil if !vm.wire_array?(key, @writes) || raw_load_u8(key & -16, 1) != 65
        if @size_input == i
          return nil if !stage_sizes(vm, i, v)
          v = scratch[i]
        elsif @writes
          return nil if !stage(stack, start, i, v, ty == :fvec)
          v = scratch[i]
        ints[i] = wvalue_bits(v) ## i64
      i += 1
    j = 0
    while j < @origins.size
      source = @origins[j] ## RbWireSource
      ints[@base + j] = wvalue_bits(source.resolve(recv, stack, start)) ## i64
      j += 1
    result = wvalue_from_bits(cinder_raw_call2(@address, wvalue_bits(ints) ## i64, wvalue_bits(floats) ## i64))
    finish_collections(jit, stack, start, result != nil) if @writes || @hash_writes
    return nil if result == nil
    j = 0
    while j < fields.size
      field = fields[j] ## RbWireField
      if field.written
        source = field.source ## RbWireSource
        obj = source.resolve(recv, stack, start)
        if field.ty == :i64
          vm.write_ivar(obj, field.name, ints[field.reg + 1])
        else
          vm.write_ivar(obj, field.name, floats[field.reg + 1])
      j += 1
    if @outputs != nil
      outputs = @outputs ## array
      j = 0
      while j < outputs.size
        reg = outputs[j] ## i64
        stack[start + reg] = wvalue_from_bits(ints[reg])
        j += 1
    result

use wire_calls
use wire_blocks
use wire_iterators

# copy_owner already checked the boxed WArray layout. Compare the first
# live slot without dispatching through Array#raw_ptr for every owner.
fn rb_wire_first_slot(ptr) (i64) i64
  Tungsten.inline!
  (ptr_load_u64(ptr + 16) ## i64) + ((raw_load_u32(ptr, 4) ## i64) << 3)

+ RbWireJit
  ro :compiled, :calls, :misses, :rejected, :arrays_ok, :hashes_ok, :warmup_limit
  rw :block_entries, :yield_methods
  rw :indexes, :restored, :blocks, :yields, :callbacks, :direct_sends, :constructors

  -> new(@threshold = 0)
    @compiled = 0
    @recursive_methods = 0
    @protected_loops = 0
    @rescue_edges = 0
    @encoder_options = nil
    @warmup_limit = @threshold > 0 ? @threshold : RB_WIRE_WARM_CALLS
    @delayed = 0
    @late = 0
    @indexes = 0
    @restored = 0
    @calls = 0
    @misses = 0
    @rejected = 0
    @bytes = 0
    @epoch = -1
    @basic = false
    @arrays_ok = false
    @hashes_ok = false
    @hashed = 0
    @reused = 0
    @indexed = 0
    @inlined = 0
    @fields = 0
    @counted = 0
    @blocks = 0
    @yields = 0
    @folded = 0
    @block_cache = {}
    @block_hits = 0
    @block_entries = 0
    @block_kernels = 0
    @block_iterations = 0
    @block_misses = 0
    @block_values = 0
    @block_branches = 0
    @block_multi = 0
    @block_writes = 0
    @block_direct = 0
    @buffer_hits = 0
    @bulk_copies = 0
    @shared_copies = 0
    @detachments = 0
    @copy_storage = nil
    @other_storage = nil
    @storage_transfers = 0
    @copy_batches = 0
    @batch_copies = 0
    @copy_loops = 0
    @copy_runs = 0
    @private_copies = 0
    @header_batches = 0
    @native_headers = 0
    @row_reads = 0
    @row_writes = 0
    @virtual_copies = 0
    @share_window = 0
    @write_window = 0
    @eager_left = 0
    @eager_copies = 0
    @iterator_kernels = 0
    @iterator_sites = 0
    @iterator_wrappers = 0
    @iterator_calls = 0
    @iterator_misses = 0
    @yield_methods = 0
    @yield_kernels = 0
    @yield_hits = 0
    @yield_misses = 0
    @regions = 0
    @region_calls = 0
    @early_exits = 0
    @value_loops = 0
    @break_exits = 0
    @boxed_locals = 0
    @call_loops = 0
    @callbacks = 0
    @direct_sends = 0
    @constructors = 0
    @native_new = 0
    @native_readers = 0
    @native_text = 0
    @scalar = 0
    @memoized = 0
    @keyed = 0
    @batched = 0
    @avoided = 0
    @leaf_sends = 0
    @leaf_targets = 0
    @leaf_branches = 0
    @leaf_nested = 0
    @integer_calls = 0
    @bounded = 0
    @receiver_choices = 0
    @compact = 0
    @observed = 0
    @size_vectors = 0
    @literal_buffers = 0
    @allocations = 0
    @array_reads = 0

  # Cache instructions, never an invocation's scope. A local name
  # absent from one binding may be captured in another (e.g. eval).
  -> cached_block(body, params, scope, relay)
    entry = @block_cache[rb_array_key(body)]
    return nil if entry == nil || wvalue_bits(entry[0]) != wvalue_bits(body) ||
                  wvalue_bits(entry[1]) != wvalue_bits(params) || entry[2] != relay
    env = scope ## RbEnv
    guards = entry[4] ## array
    i = 0
    while i < guards.size
      return nil if env.has?(guards[i]) != guards[i + 1]
      i += 2
    entry[3]

  -> block_code(procedure, relay)
    pr = procedure ## RbProc
    cached = cached_block(pr.body, pr.params, pr.env, relay)
    if cached != nil
      @block_hits += 1
      return cached
    bc = rb_compile_block_bytecode(pr, relay)
    if bc != nil
      bc.copy_plan = RbWireCopyPlan.scan(bc) if bc.profile_sends && bc.names.include?("dup")
      @block_cache = {} if @block_cache.size >= 256
      guards = []
      bc.outer_names.each ->(name, present)
        guards.push(name)
        guards.push(present)
      @block_cache[rb_array_key(pr.body)] = [pr.body, pr.params, relay, bc, guards]
    bc

  # An installed numeric kernel cannot see the literal Proc, a caller
  # frame or a break target. On a miss return the bytecode so the VM can
  # materialize them and run the block once through the ordinary path.
  -> literal(machine, recv, name, node, scope)
    vm = machine ## RbVM
    env = scope ## RbEnv
    times = name == "times"
    mapping = !times && name != "each"
    if times
      return nil if !recv.is_a?(Integer) || recv < 8 || recv > RB_WIRE_BUDGET || vm.c_integer.lookup_method(name) != nil
      n = recv
    else
      return nil if mapping && !(name in ("map" "collect" "map!" "collect!" "filter_map"))
      return nil if !recv.is_a?(Array) || recv.size < (mapping ? 256 : 8) || vm.c_array.lookup_method(name) != nil
      n = recv.size
      return nil if !vm.wire_array?(rb_array_key(recv), name == "map!" || name == "collect!")
    return nil if !vm.wire_enabled?(env) || vm.space.tracing
    code = cached_block(node.b, node.a, env, !mapping && env.block != nil)
    return nil if code == nil
    bc = code ## RbBytecode
    if !mapping && bc.copy_plan != nil
      return nil if !copy_batch?(vm, bc, env, n, times ? nil : recv)
      @block_hits += 1
      @block_direct += 1
      return recv
    if !mapping && n < 32
      # Short loops first promote through call_proc. Only enter the
      # guarded row paths here, leaving small numeric loops alone.
      return nil if bc.arity != 1 || bc.needs_scope
      if bc.block_plan == nil
        plan = RbWireBlockPlan.scan(bc)
        bc.block_plan = plan == nil ? false : plan
      return nil if !bc.block_plan || (times ? bc.block_plan.column == nil : !bc.block_plan.rows)
      return nil if !block_batch?(vm, bc, env, 0, n, times ? nil : recv)
      @block_hits += 1
      @block_direct += 1
      return recv
    if times && bc.arity == 0 && !(bc.block_plan && bc.block_plan.source != nil)
      # A warmed invariant helper can supply the first term too.
      return nil if bc.needs_scope || !reduce_times?(vm, bc, env, env.self_obj, n)
      @blocks += 1
      @block_hits += 1
      @block_direct += 1
      return recv
    if mapping
      return nil if !bc.block_map
      @block_hits += 1
      result = block_map(vm, bc, recv, name == "map!" || name == "collect!")
      return bc if result == nil
      @block_direct += 1
      return result
    plan = bc.block_plan
    return nil if !plan || !(times ? plan.address : plan.array_address)
    @block_hits += 1
    return bc if !block_batch?(vm, bc, env, 0, n, times ? nil : recv)
    @blocks += 1 if times
    @block_direct += 1
    recv

  -> basic?(integer_cls, float_cls)
    ops = ["+", "-", "*", "/", "%", "-@", "<", "<=", ">", ">=", "==", "!=", "&", "|", "^"]
    i = 0
    while i < ops.size
      return false if integer_cls.lookup_method(ops[i]) != nil || float_cls.lookup_method(ops[i]) != nil
      i += 1
    true

  -> encode(wf, arch, recursive = false)
    # Tier 1 emits separate Float operations with no fast-math passes.
    if arch == "arm64"
      # These scalar operations require only baseline ARM64. Resolving
      # the host CPU would probe for optional bit-count and fused FP
      # instructions that this tier doesn't emit.
      if @encoder_options == nil
        @encoder_options = cinder_opt_for_tier(1)
        @encoder_options.bound_cpu = cinder_named_cpu(arch, "generic")
    if recursive
      options = arch == "arm64" ? @encoder_options : cinder_opt_for_tier(1)
      unit = WireModule.new("ruby")
      unit.add_func(wf)
      result = wire_link_module(unit, options, false)[wf.name]
    elsif arch == "arm64"
      result = WireA64Compiler.new(wf, 1, @encoder_options).compile()
    else
      result = WireX64Compiler.new(wf, 1).compile()
    return nil if result[0] == 0
    @bytes += result[1]
    result

  -> encode_block(wf, whole_method = false)
    return nil if wf == nil || @compiled + @block_kernels >= 128
    arch = cinder_host_arch()
    return nil if arch != "arm64" && arch != "x86_64"
    result = encode(wf, arch)
    return nil if result == nil
    if whole_method
      @compiled += 1
    else
      @block_kernels += 1
    result[0]

  -> invoke_yield(machine, code, procedure, args)
    vm = machine ## RbVM
    bc = code ## RbBytecode
    body = vm.warm_block(procedure)
    return nil if body == nil || vm.stack_top + bc.frame_size + body.frame_size > vm.reg_stack.size
    refresh(vm) if @epoch != vm.method_epoch
    return nil if !@block_basic
    variants = bc.yield_variants ## array
    i = 0
    while i < variants.size
      entry = variants[i] ## RbWireYieldPlan
      break if wvalue_bits(entry.body) == wvalue_bits(body)
      i += 1
    if i == variants.size
      return nil if i >= 4
      # An unusual argument on a cold call must not poison this site.
      j = 0
      while j < args.size
        return nil if rb_wire_type(args[j]) == nil
        j += 1
      entry = RbWireYieldPlan.new(bc, body)
      entry.address = encode_block(entry.lower(vm, bc, args))
      @yield_kernels += 1 if entry.address != nil
      variants.push(entry)
    return nil if entry.address == nil
    result = entry.run(procedure.env, args)
    if result == nil
      @yield_misses += 1
    else
      @yield_hits += 1
    result

  # Integer transforms need neither a copied argument vector nor a
  # materialized binding. A zero return asks for normal block execution.
  -> block_value(machine, code, item)
    bc = code ## RbBytecode
    vm = machine ## RbVM
    return nil if bc.block_scalar == false || rb_wire_type(item) != :i64 || vm.stack_top + bc.frame_size > vm.reg_stack.size
    refresh(vm) if @epoch != vm.method_epoch
    return nil if !@block_basic
    if bc.block_scalar == nil
      return nil if bc.arity != 1 || bc.profile_sends
      compiler = RbWireBlockCompiler.new(bc, nil, nil)
      address = encode_block(compiler.lower(false))
      bc.block_scalar = address == nil ? false : address
      return nil if address == nil
    value = wvalue_from_bits(cinder_raw_call1(bc.block_scalar, item))
    @block_values += 1 if value != nil
    value

  -> boxed_array?(vm, items, writes = false)
    return false if ((wvalue_bits(items) >> 48) & 65535) != 65524
    key = rb_array_key(items)
    vm.wire_array?(key, writes) && raw_load_u8(key & -16, 1) == 65

  # Only non-escaping buffers whose elements are always immediate
  # integers can be reused. Avoid pinning a large one-off allocation.
  -> integer_buffer(n)
    if @block_buffer != nil && @block_buffer.size >= n
      @buffer_hits += 1
      return @block_buffer
    buffer = Array.new(n, nil)
    @block_buffer = buffer if n <= 65536
    buffer

  # The host range copier knows about shifted starts and borrowed views.
  # Keep indexed snapshots separate from integer_buffer. They can contain
  # guest objects in the untouched positions.
  -> copy_array(items)
    @bulk_copies += 1
    ccall("w_array_copy_range", items, 0, items.size, true)

  # Both the source and its duplicates must detach on a write. Transfer
  # the external allocation to a private host array without moving any
  # slots. Keep the allocation base (including a shifted prefix) on the
  # owner so the host collector frees the correct pointer exactly once.
  # WArray offsets and flags are defined in runtime/runtime.h.
  -> share_storage(src, ptr, flags, n)
    return nil if (ccall_nobox("w_rt_array_has_views", wvalue_bits(src)) & 0xffffffff) != 0
    if (flags & 64) == 0
      base = ptr_load_u64(ptr + 16) ## i64
      storage = wvalue_from_bits(ccall_nobox("w_array_view_raw", base, 65 ## i64, 0 ## i64))
      owner = rb_array_key(storage) & -16
      ptr_store_u32(owner + 4, raw_load_u32(ptr, 4))
      ptr_store_u32(owner + 8, n ## u32)
      ptr_store_u32(owner + 12, raw_load_u32(ptr, 12))
      raw_store_u8(owner, 0, (raw_load_u8(owner, 0) & 128) | 2)
    else
      # Inline slots belong to the header itself. Promote them once.
      storage = copy_array(src)
      ptr_store_u32(ptr + 4, 0 ## u32)
      ptr_store_u32(ptr + 12, n ## u32)
      ptr_store_u64(ptr + 16, (storage ## array).raw_ptr() ## u64)
    # Preserve the GC's no-pool bit. Register the original as a view
    # too, so no Ruby-side table is responsible for storage lifetime.
    raw_store_u8(ptr, 0, (flags & 128) | 4)
    ccall_nobox("w_register_view", wvalue_bits(storage), wvalue_bits(src))
    @storage_transfers += 1 if (flags & 64) == 0
    storage

  -> duplicate_array(items)
    src = items ## array
    n = src.size
    ptr = rb_array_key(src) & -16
    flags = raw_load_u8(ptr, 0)
    kind = flags & 127
    if n < 256 || raw_load_u8(ptr, 1) != 65 || (kind != 2 && kind != 66 && kind != 4)
      return copy_array(src)
    # Allocating a view and then immediately detaching it costs more
    # than an eager copy. Periodically sample again after a write burst.
    if @share_window >= 64
      @eager_left = 256 if @write_window >= 48
      @share_window = 0
      @write_window = 0
    if @eager_left > 0
      @eager_left -= 1
      @eager_copies += 1
      return copy_array(src)
    storage = copy_owner(src, ptr, flags, n)
    return copy_array(src) if storage == nil
    @shared_copies += 1
    @share_window += 1
    ccall("w_array_view", storage, 0, n)

  -> copy_owner(items, ptr, flags, n)
    src = items ## array
    kind = flags & 127
    return nil if kind != 2 && kind != 66 && kind != 4
    if kind == 4
      # Avoid the registry's reverse lookup on a hot backing. A live
      # owner pins these slots, so their address cannot be recycled.
      storage = @copy_storage ## array
      slots = rb_wire_first_slot(ptr)
      if storage == nil || storage.size != n || slots != rb_wire_first_slot(rb_array_key(storage) & -16)
        storage = @other_storage ## array
        # After eviction or collection the host resolves a view's root.
        storage = src if storage == nil || storage.size != n || slots != rb_wire_first_slot(rb_array_key(storage) & -16)
    else
      storage = share_storage(src, ptr, flags, n)
      return nil if storage == nil
      # Cache by allocated capacity, not length. A shifted array can
      # retain a much larger buffer. Bound the two entries to 1 MiB.
      if raw_load_u32(rb_array_key(storage) & -16, 12) <= 65536
        @other_storage = @copy_storage
        @copy_storage = storage
    storage

  -> clear_copy_storage
    @copy_storage = nil
    @other_storage = nil

  # Preflight the entire block before touching the output. A rejected
  # later source must not cause an earlier append to be repeated.
  -> copy_batch?(machine, code, scope, count, items)
    vm = machine ## RbVM
    bc = code ## RbBytecode
    plan = bc.copy_plan ## RbWireCopyPlan
    env = scope ## RbEnv
    sources = plan.sources ## array
    if count < 1 || count > RB_WIRE_BUDGET / sources.size || !vm.plain_array_copies?()
      return false
    return false if vm.stack_top + bc.frame_size > vm.reg_stack.size
    dest = env.get(plan.output)
    return false if !boxed_array?(vm, dest, true) || vm.c_array.lookup_method(plan.writer) != nil
    out = dest ## array
    return false if out.size + count * sources.size > 2147483647
    if items != nil
      return false if bc.arity != 1 || !sources.include?(:item) || wvalue_bits(items) == wvalue_bits(out) || !boxed_array?(vm, items)
    inputs = []
    i = 0
    while i < sources.size
      if sources[i] == :item
        return false if items == nil
        rows = items ## array
        j = 0
        while j < count
          src = rows[j]
          return false if !boxed_array?(vm, src) || src.size < 256 || wvalue_bits(src) == wvalue_bits(out)
          j += 1
        inputs.push(nil)
      else
        src = env.get(sources[i])
        return false if !boxed_array?(vm, src) || src.size < 256 || wvalue_bits(src) == wvalue_bits(out)
        inputs.push(src)
      i += 1
    append_copies(out, inputs, count, items)

  -> run_copy_read(address, n, initial, src)
    raw = wvalue_bits(src) ## i64
    result = wvalue_from_bits(cinder_raw_call4(address, 0, n, initial, raw))
    if result != nil
      @virtual_copies += n
      @block_iterations += n
    result

  -> record_shares(total)
    @shared_copies += total
    @share_window += total
    if @share_window > 64
      @write_window = 0
      @share_window = 1 + (@share_window - 1) % 64

  # A returning, single-source producer needs only the result and the
  # owner. Avoid constructing source and owner vectors on this path.
  -> repeat_views(src, n)
    return nil if @eager_left > 0 || @write_window >= 48
    ptr = rb_array_key(src) & -16
    storage = copy_owner(src, ptr, raw_load_u8(ptr, 0), src.size)
    return nil if storage == nil
    rows = Array.new(n, nil)
    made = ccall_nobox("w_array_fill_views", wvalue_bits(storage), wvalue_bits(rows), 0 ## i64, 1 ## i64, n ## i64)
    return nil if made == 0
    @copy_batches += 1
    @batch_copies += n
    @header_batches += 1
    @native_headers += n
    record_shares(n)
    rows

  -> append_copies(dest, sources, count, items)
    out = dest ## array
    inputs = sources ## array
    # A repeated source needs one ownership lookup. Leave adaptive
    # policy transitions and previously aliased buffers to duplicate_array.
    total = count * sources.size
    shared = items == nil && @eager_left == 0 && @write_window < 48
    if shared
      owners = []
      i = 0
      while i < inputs.size
        src = inputs[i]
        ptr = rb_array_key(src) & -16
        owner = copy_owner(src, ptr, raw_load_u8(ptr, 0), src.size)
        if owner == nil
          shared = false
          break
        owners.push(owner)
        i += 1
    detach_array(out)
    start = out.size ## i64
    stop = start + (total ## i64)
    out[stop - 1] = nil
    at = start
    if shared
      j = 0
      while j < owners.size
        owner = owners[j]
        made = ccall_nobox("w_array_fill_views", wvalue_bits(owner), wvalue_bits(out),
                           (start + j) ## i64, owners.size ## i64, count ## i64)
        if made == 0
          # Nonstandard output layout. The host declined before writing.
          at = start + j
          while at < stop
            out[at] = ccall("w_array_view", owner, 0, owner.size)
            at += owners.size
        else
          @header_batches += 1
          @native_headers += count
        j += 1
      record_shares(total)
    else
      i = 0
      while i < count
        j = 0
        while j < inputs.size
          src = inputs[j]
          out[at] = duplicate_array(src == nil ? items[i] : src)
          at += 1
          j += 1
        i += 1
    @copy_batches += 1
    @batch_copies += total
    true

  # A view (WArray flag 4) aliases its owner on ordinary element writes.
  # Growth detaches it via the host allocator and unregisters the view.
  # Restore the length before returning to Ruby, preserving array identity.
  -> detach_array(items)
    return nil if @shared_copies == 0
    ptr = rb_array_key(items) & -16
    return nil if (raw_load_u8(ptr, 0) & 4) == 0 || raw_load_u8(ptr, 1) != 65
    ccall("w_array_push", items, nil)
    ccall("w_array_pop", items)
    @detachments += 1
    @write_window += 1 if @share_window > 0

  # The boxed scratch buffer is private and contains only live values.
  # Grow through the host setter so borrowed and shifted arrays detach
  # correctly. Resolve the live slot addresses only after any growth.
  -> commit_array(receiver, buffer, count, append)
    return nil if count == 0
    detach_array(receiver)
    dest = receiver ## array
    src = buffer ## array
    offset = 0
    if append
      offset = dest.size
      dest[offset + count - 1] = nil
    raw_memcpy(dest.raw_ptr() + offset * 8, src.raw_ptr(), count * 8)

  # Map writes only to a private result. Never publish a partially
  # filled array, including when an integer promotes partway through.
  -> block_map(machine, code, items, inplace)
    vm = machine ## RbVM
    bc = code ## RbBytecode
    n = items.size
    return nil if n > RB_WIRE_BUDGET || bc.block_map == false || !boxed_array?(vm, items, inplace)
    return nil if vm.stack_top + bc.frame_size > vm.reg_stack.size || vm.space.tracing
    refresh(vm) if @epoch != vm.method_epoch
    return nil if !@block_basic
    if bc.block_map == nil
      compiler = RbWireBlockCompiler.new(bc, nil, nil)
      address = encode_block(compiler.lower(true))
      bc.block_map = address == nil ? false : address
      return nil if address == nil
    output = inplace ? integer_buffer(n) : Array.new(n, nil)
    return nil if !boxed_array?(vm, output)
    ok = cinder_raw_call4(bc.block_map, wvalue_bits(items) ## i64, n, wvalue_bits(output) ## i64, 0)
    if ok == 0
      @block_misses += 1
      return nil
    @block_iterations += n
    if inplace
      commit_array(items, output, n, false)
      @block_writes += n
      return items
    output

  # Guard all inputs before entering native code. On a miss Ruby can
  # retry the entire range with the original array and lexical binding.
  -> block_batch?(machine, code, scope, first, limit, items = nil)
    vm = machine ## RbVM
    bc = code ## RbBytecode
    env = scope ## RbEnv
    return false if bc.block_plan == false || limit <= first || limit > RB_WIRE_BUDGET
    if bc.copy_plan != nil
      return first == 0 && copy_batch?(vm, bc, env, limit, items)
    return false if bc.arity != 1 && (items != nil || !bc.profile_sends)
    if bc.block_plan == nil
      candidate = RbWireBlockPlan.scan(bc)
      bc.block_plan = candidate == nil ? false : candidate
      return false if candidate == nil
    plan = bc.block_plan ## RbWireBlockPlan
    array = items != nil
    if plan.column != nil
      return false if array || first != 0
      refresh(vm) if @epoch != vm.method_epoch
      return false if !@arrays_ok
    if plan.rows || plan.source != nil
      return false if array != plan.rows || vm.space.tracing || first != 0
      refresh(vm) if @epoch != vm.method_epoch
      return false if !@arrays_ok || !@block_basic
      if plan.rows
        return false if !vm.plain_array_rows?(items) || bc.arity != 1
      else
        src = env.get(plan.source)
        return false if !vm.plain_array_copies?() || !boxed_array?(vm, src) || src.size < 256
    address = array ? plan.array_address : plan.address
    return false if address == false
    available = vm.reg_stack.size - vm.stack_top - bc.frame_size
    return false if available < 0
    if plan.single
      total = env.get(plan.captures[0])
      return false if rb_wire_type(total) != :i64
    else
      state = plan.captures.size > 0 ? [] : nil
      j = 0
      while j < plan.captures.size
        v = env.get(plan.captures[j])
        return false if rb_wire_type(v) != :i64
        state.push(v)
        j += 1
    return false if array && !boxed_array?(vm, items)
    if plan.writer != nil
      dest = env.get(plan.output)
      return false if vm.space.tracing || !boxed_array?(vm, dest, true) || vm.lookup_method_on(dest, plan.writer) != nil
      return false if array && wvalue_bits(items) == wvalue_bits(dest)
      if plan.column != nil
        # Preflight before committing anything. Rows may be repeated,
        # but cannot overwrite the vector used to find subsequent rows.
        rows = dest ## array
        return false if limit > rows.size
        j = 0
        while j < limit
          row = rows[j]
          return false if !boxed_array?(vm, row, true) || wvalue_bits(row) == wvalue_bits(rows) || plan.column >= row.size
          j += 1
      indexed = plan.writer == "[]=" && plan.column == nil
      return false if indexed && (dest.size == 0 || dest.size > RB_WIRE_BUDGET)
      return false if !indexed && dest.size + limit - first > 2147483647
    refresh(vm) if @epoch != vm.method_epoch
    return false if !@block_basic
    inner = nil
    if plan.relay || plan.callable != nil
      nested = plan.relay ? env.block : env.get(plan.callable)
      return false if !nested.is_a?(RbProc) || nested.params.size != 1
      return false if !plan.relay && vm.lookup_method_on(nested, "call") != nil
      inner = vm.warm_block(nested)
      return false if inner == nil || (plan.inner != nil && wvalue_bits(plan.inner) != wvalue_bits(inner))
      available -= inner.frame_size
      return false if available < 0
    if address == nil
      plan.work += limit - first
      return false if plan.work < 256 && !plan.rows && plan.source == nil && plan.column == nil
      compiler = RbWireBlockCompiler.new(bc, inner, plan)
      address = encode_block(compiler.lower(array))
      if array
        plan.array_address = address == nil ? false : address
      else
        plan.address = address == nil ? false : address
      return false if address == nil
      plan.install(compiler, inner)
    invariant = 0
    if plan.helper != nil
      args = plan.arguments
      target = vm.direct_target(nested.self_obj, plan.helper, args.size, false)
      return false if target == nil || !target.wire_direct || !vm.wire_enabled?(target.def_env)
      available -= target.frame_size
      native = target.wire_code ## RbWireCode
      return false if available < 0 || !native.repeatable?(available)
      start = vm.stack_top ## i64
      stack = vm.reg_stack ## array
      i = 0
      while i < args.size
        stack[start + i] = args[i]
        i += 1
      invariant = native.run(vm, nested.self_obj, start)
      return false if rb_wire_type(invariant) != :i64
    if plan.writer != nil
      # Indexed stores may skip or revisit positions. Preserve untouched
      # elements. Appends need space for at most one value per trip.
      buffer = indexed ? copy_array(dest) : integer_buffer(limit - first)
      return false if !boxed_array?(vm, buffer)
    source = array ? (wvalue_bits(items) ## i64) : first
    input = plan.single ? total : (wvalue_bits(state) ## i64)
    aux = plan.writer == nil ? invariant : (wvalue_bits(buffer) ## i64)
    aux = (wvalue_bits(src) ## i64) if plan.source != nil
    aux = (wvalue_bits(vm.load_path) ## i64) if plan.rows
    result = wvalue_from_bits(cinder_raw_call4(address, source, limit, input, aux))
    if result == nil
      @block_misses += 1
      return false
    if plan.writer != nil && result > 0
      if plan.column != nil
        values = buffer ## array
        col = plan.column ## i64
        j = 0
        while j < result
          row = rows[j] ## array
          detach_array(row)
          row[col] = values[j]
          j += 1
        @row_writes += result
      else
        commit_array(dest, buffer, indexed ? dest.size : result, !indexed)
      @block_writes += result
    if plan.single
      env.set(plan.captures[0], result)
    else
      j = 0
      while j < plan.captures.size
        name = plan.captures[j]
        env.set(name, state[j]) if plan.writes.has_key?(name)
        j += 1
    @row_reads += limit - first if plan.rows
    @virtual_copies += limit - first if plan.source != nil
    @block_branches += limit - first if plan.branched
    @block_multi += limit - first if plan.writes.size > 1
    @block_iterations += limit - first
    if plan.helper != nil
      @calls += limit - first
      @folded += limit - first - 1
    true

  # A method with literal iterator blocks has no ordinary bytecode
  # entry. Use its boxed argument vector directly on a native hit.
  -> iterator_entry(machine, method, recv, args)
    m = method ## RbMethod
    vm = machine ## RbVM
    code = m.iterator_code
    if code == nil
      refresh(vm) if @epoch != vm.method_epoch
      types = []
      i = 0
      while i < args.size
        ty = args[i].is_a?(Array) ? :ivec : rb_wire_type(args[i])
        return nil if ty != :i64 && ty != :ivec
        types.push(ty)
        i += 1
      code = RbWireCopyCaller.bind(m, @block_cache)
      code = RbWireCopyLoop.bind(vm, m, recv, @block_cache) if code == nil
      code = compile_iterators(vm, m, recv, args, 0, types) if code == nil
      m.iterator_code = code == nil ? false : code
      return nil if code == nil
    return nil if args.size > 0 && raw_load_u8(rb_array_key(args) & -16, 1) != 65
    result = code.run(vm, recv, 0, args)
    if result == nil
      @iterator_misses += 1
    else
      @iterator_calls += 1
    result

  -> compile_copy_loop(body, width, seed, seed_owner, update)
    code = nil
    if update != nil
      code = RbWireCopyLoop.block_code(@block_cache, update[0], "times")
      return nil if code == nil || code.block_plan == nil
      plan = code.block_plan
      return false if !plan || plan.column == nil || plan.output != update[1] || plan.captures.size > 0
    compiler = RbWireBlockCompiler.new(body, nil, body.block_plan)
    address = encode_block(compiler.lower_copies(width, seed, seed_owner, code), true)
    return false if address == nil
    @copy_loops += 1
    address

  -> run_copy_loop(address, owners, n, changes)
    total = n * owners.size
    rows = Array.new(total, nil)
    result = wvalue_from_bits(cinder_raw_call4(address, wvalue_bits(rows), wvalue_bits(owners), n, changes))
    return nil if result == nil
    @copy_runs += 1
    @copy_batches += 1
    @batch_copies += total
    @row_reads += total
    @row_writes += changes
    @block_iterations += total + changes
    if total > changes
      @header_batches += owners.size
      @native_headers += total - changes
      record_shares(total - changes)
    if changes > 0
      @bulk_copies += changes
      @private_copies += changes
      @block_writes += changes
    result

  -> iterator_basic?(vm)
    refresh(vm) if @epoch != vm.method_epoch
    @block_basic

  -> compile_iterators(machine, m, recv, stack, start, types, whole_method = false)
    vm = machine ## RbVM
    return nil if !@block_basic || @compiled + @block_kernels >= 128
    i = 0
    while i < types.size
      return nil if types[i] != :i64 && types[i] != :ivec
      i += 1
    expansion = RbWireIterators.new(vm, recv)
    bc = expansion.lower(m)
    return nil if bc == nil
    compiler = RbWireCompiler.new(vm, bc, types, recv, stack, start, nil)
    address = encode_block(compiler.lower(), whole_method)
    return nil if address == nil
    @iterator_kernels += 1
    @iterator_sites += expansion.sites
    @iterator_wrappers += expansion.wrappers
    guard = RbWireIteratorGuard.new(vm, recv, expansion)
    RbWireCode.new(address, types, compiler, self, guard)

  -> compile(vm, bc, recv, stack, start, region, leaf_only = false)
    # Cinder retains executable code in a slab for the process lifetime.
    size = region != nil ? region.stop - region.first : bc.nops
    return nil if @compiled + @block_kernels >= 128 || size > 192 || bc.frame_size > 64
    arch = cinder_host_arch()
    return nil if arch != "arm64" && arch != "x86_64"
    types = []
    i = 0
    inputs = bc.wire_entry == 0 && region == nil ? bc.arity : bc.local_names.size
    while i < inputs
      arg = stack[start + i]
      ty = rb_wire_type(arg)
      # Boxed flags may change truthiness at the next invocation. Only
      # copies and truth tests accept this type in a whole method.
      if region == nil && i < bc.arity && (arg == nil || arg == true || arg == false)
        ty = :boxed
      ty = RbWireSource.new(i) if rb_wire_object?(arg)
      if arg.is_a?(RbHash) && arg.size > RB_WIRE_HASH_CAP
        return nil if region == nil
        ty = nil
      elsif arg.is_a?(RbHash)
        ty = :ihash
        ty = :empty_hash if i >= bc.arity && arg.size == 0
        if arg.size >= RB_WIRE_MIN_CAP
          range = rb_wire_key_range(arg.entries, arg.size)
          if range != nil
            ty = range[1] == 0 ? :dense_hash : :range_hash
          elsif rb_wire_distinct_buckets(arg.entries, arg.size, rb_wire_hash_capacity(arg.size))
            ty = :indexed_hash
      if arg.is_a?(Array)
        ty = arg.size > 0 && arg[0].is_a?(Float) ? :fvec : :ivec
      # An unsupported value can pass untouched to the continuation.
      # Any native read of an unknown input fails type analysis.
      return nil if ty == nil && region == nil && (i < bc.arity || arg != nil)
      types.push(ty)
      i += 1
    compiler = RbWireCompiler.new(vm, bc, types, recv, stack, start, region)
    wf = leaf_only ? nil : compiler.lower()
    if wf == nil && region == nil && bc.wire_entry == 0 && bc.iterator_source != nil
      return compile_iterators(vm, bc.iterator_source, recv, stack, start, types, true)
    calls = nil
    if wf == nil && region != nil
      calls = RbWireCallCompiler.new(bc, region, vm, stack, start, recv)
      wf = calls.lower()
      return nil if leaf_only && calls.leaf == nil
      @avoided += 1 if calls.avoided
    return nil if wf == nil
    result = encode(wf, arch, bc.wire_recursive)
    return nil if result == nil
    @compiled += 1
    @recursive_methods += 1 if bc.wire_recursive
    @regions += 1 if region != nil
    @value_loops += 1 if region != nil && region.valued
    if calls != nil
      @literal_buffers += 1 if calls.collection != nil
      @compact += calls.native.compact
      @receiver_choices += 1 if calls.choice != nil
      @bounded += 1 if calls.bounded
      @observed += 1 if calls.values.observed
      if calls.leaf != nil
        @leaf_sends += 1
        @leaf_targets += calls.leaf.targets.size
        @leaf_branches += calls.leaf.branches
        @leaf_nested += calls.leaf.nested
        @integer_calls += calls.leaf.integer_methods.size
        @fields += calls.leaf.fields.size
      @call_loops += 1 if calls.spans > 0
      @allocations += calls.allocations
      @array_reads += calls.array_reads
      @native_new += calls.native.objects
      @native_readers += calls.native.readers
      @native_text += calls.native.strings
      @scalar += 1 if calls.values.creation != nil
      @memoized += calls.values.memo.size
      @keyed += calls.values.keyed.size
      @batched += 1 if calls.values.append != nil
      return RbWireCallCode.new(result[0], calls)
    @protected_loops += 1 if bc.rescue_table != nil
    @rescue_edges += compiler.rescue_guards.size if compiler.rescue_guards != nil
    @size_vectors += 1 if compiler.size_input != nil
    @boxed_locals += compiler.boxed_outputs
    @indexed += compiler.indexed
    @hashed += compiler.hashed
    @reused += compiler.reused
    @inlined += compiler.helpers.size
    @fields += compiler.fields.size
    @counted += 1 if compiler.counted != nil
    RbWireCode.new(result[0], types, compiler, self)

  -> refresh(vm)
    @basic = basic?(vm.c_integer, vm.c_float)
    @block_basic = @basic && vm.c_integer.lookup_method("!") == nil && vm.c_nil_class.lookup_method("!") == nil &&
                   vm.c_true_class.lookup_method("!") == nil && vm.c_false_class.lookup_method("!") == nil
    cls = vm.c_array
    @arrays_ok = cls.lookup_method("[]") == nil && cls.lookup_method("[]=") == nil &&
                 cls.lookup_method("size") == nil && cls.lookup_method("length") == nil
    cls = vm.c_hash
    @hashes_ok = cls.lookup_method("[]") == nil && cls.lookup_method("[]=") == nil &&
                 cls.lookup_method("size") == nil && cls.lookup_method("length") == nil &&
                 cls.lookup_method("default") == nil && vm.c_integer.lookup_method("hash") == nil &&
                 vm.c_integer.lookup_method("eql?") == nil
    @epoch = vm.method_epoch

  # Only a target lookup can get here. A negative PC is a side exit
  # from executed code and must never retry the region. Keep the last
  # matching variant first. Limit cold compilation to three more attempts,
  # one per four unsatisfied lookups, even for megamorphic callers.
  -> other_target(vm, bc, recv, start, region, env)
    versions = region.alternatives
    if versions != nil
      i = 0
      while i < versions.size
        code = versions[i] ## RbWireCallCode
        pc = code.run(vm, bc, recv, start, env, self)
        if pc != :target_miss
          versions[i] = region.code
          region.code = code
          return pc
        i += 1
    return nil if region.target_misses >= 12
    region.target_misses += 1
    return nil if region.target_misses % 4 != 0
    code = compile(vm, bc, recv, vm.reg_stack, start, region, true)
    return nil if code == nil
    if versions == nil
      versions = []
      region.alternatives = versions
    versions.push(region.code)
    region.code = code
    pc = code.run(vm, bc, recv, start, env, self)
    pc == :target_miss ? nil : pc

  # Compile only a path that Ruby actually reached. A different arm
  # can still compile if this region has unsupported instructions.
  -> invoke_region(machine, bytecode, recv, start, site, env)
    vm = machine ## RbVM
    bc = bytecode ## RbBytecode
    region = site ## RbWireRegion
    refresh(vm) if @epoch != vm.method_epoch
    if !@basic
      @misses += 1
      return nil
    if region.code == nil
      region.code = compile(vm, bc, recv, vm.reg_stack, start, region)
      if region.code == nil
        region.rejected = true
        bc.wire_hits = -1 if bc.wire_regions.size == 1
        @rejected += 1
        return nil
    if region.code.is_a?(RbWireCallCode)
      loop_code = region.code ## RbWireCallCode
      pc = loop_code.run(vm, bc, recv, start, env, self)
      pc = other_target(vm, bc, recv, start, region, env) if pc == :target_miss
      if pc != nil && pc < 0
        @misses += 1
        return -1 - pc
    else
      native = region.code ## RbWireCode
      pc = native.run(vm, recv, start)
    if pc == nil
      @misses += 1
    else
      @calls += 1
      @region_calls += 1
      if pc != region.stop
        if region.breaks.has_key?(pc)
          @break_exits += 1
        else
          @early_exits += 1
    pc

  # One call per remaining yield is an estimate. Several thousand VM
  # iterations or dozens of block calls can pay for a cold compilation.
  # Reconsider at the start of another batch, however short it is.
  -> late_in_batch?(bc, batch)
    return false if batch == nil || !bc.simple_loop || batch.left >= RB_WIRE_WARM_CALLS
    return false if bc.wire_wait != nil && wvalue_bits(bc.wire_wait) != wvalue_bits(batch)
    # Bound the delay for a hot caller nested inside a single yield.
    return false if bc.wire_hits >= 2 * RB_WIRE_WARM_CALLS
    return false if batch.left * bc.wire_work >= 4096 * (bc.wire_hits - 1)
    bc.wire_wait = batch
    @late += 1
    true

  # Fold an invariant integer reduction in a promoted times block.
  # Require the entire body: load capture, load invariant args, self
  # call, add, store capture, return. Nothing may observe partial sums.
  -> reduce_times?(machine, block, scope, receiver, count)
    bc = block ## RbBytecode
    vm = machine ## RbVM
    return false if @epoch != vm.method_epoch || !@basic || bc.local_names.size != 0 || bc.nops < 6
    words = bc.instructions ## i64[]
    last = (bc.nops - 5) * 4
    return false if words[0] != RB_OP_ENV_GET || words[last] != RB_OP_CALL_SELF
    sum = words[1]
    name = bc.names[words[2]]
    return false if words[last + 4] != RB_OP_ADD || words[last + 5] != sum ||
                    words[last + 6] != sum || words[last + 7] != words[last + 1]
    return false if words[last + 8] != RB_OP_ENV_SET || words[last + 9] != sum ||
                    bc.names[words[last + 10]] != name || words[last + 12] != RB_OP_MOV || words[last + 16] != RB_OP_RET
    argc = bc.aux[bc.nops - 5]
    return false if bc.nops != argc + 6 || words[last + 1] == sum
    env = scope ## RbEnv
    total = env.get(name)
    return false if rb_wire_type(total) != :i64 || rb_wire_type(count) != :i64
    target = vm.direct_target(receiver, bc.names[words[last + 2]], argc, false) ## RbBytecode
    return false if target == nil || !target.wire_direct || !vm.wire_enabled?(target.def_env)
    native = target.wire_code ## RbWireCode
    stack = vm.reg_stack ## array
    start = vm.stack_top ## i64
    available = stack.size - start - bc.frame_size - target.frame_size
    return false if available < 0 || !native.repeatable?(available)
    i = 0
    while i < argc
      pc = 4 + 4 * i
      return false if words[pc + 1] != words[last + 3] + i || words[pc + 1] == sum
      if words[pc] == RB_OP_ENV_GET
        key = bc.names[words[pc + 2]]
        return false if key == name
        stack[start + i] = env.get(key)
      elsif words[pc] == RB_OP_INT
        stack[start + i] = words[pc + 2]
      else
        return false
      i += 1
    if argc > 0
      arg = stack[start + argc - 1]
      return false if arg.is_a?(RbHash) && arg.keyword_args
    step = native.run(vm, receiver, start)
    return false if rb_wire_type(step) != :i64
    # With a constant step the sum is monotone. Bound both the
    # multiplication and every addition before committing anything.
    return false if step == -RB_WIRE_MAG || total == -RB_WIRE_MAG
    return false if step.abs() > (RB_WIRE_MAG - 1 - total.abs()) / count
    env.set(name, total + count * step)
    @calls += count
    @folded += count - 1
    true

  # A backedge can encompass an entire iterator. Once an inner helper
  # has graduated, its caller need not wait for 512 outer iterations.
  -> warm_iterator?(vm, bc, recv)
    return false if bc.iterator_source == nil || bc.wire_entry != 0 || bc.wire_hits != 3
    words = bc.instructions ## i64[]
    pc = 0
    while pc < bc.nops
      if words[4 * pc] == RB_OP_CALL_SELF
        target = vm.lookup_method_on(recv, bc.names[words[4 * pc + 2]])
        return true if target != nil && target.iterator_code
      pc += 1
    false

  -> invoke(machine, bytecode, recv, start)
    vm = machine ## RbVM
    bc = bytecode ## RbBytecode
    code = bc.wire_code
    if code == nil
      if bc.wire_recursive
        return nil if rb_wire_type(vm.reg_stack[start]) != :i64
        return nil if bc.arity == 2 && rb_wire_type(vm.reg_stack[start + 1]) != :i64
      bc.wire_hits += 1
      if @threshold > 0
        return nil if bc.wire_hits < @threshold
      elsif bc.wire_recursive
        return nil if bc.wire_hits < RB_WIRE_WARM_CALLS
      else
        bc.wire_profile = i64[bc.nops] if bc.wire_hits == 1 && bc.profile_sends
        return nil if bc.wire_hits < 3
        # A rarely taken branch may skip every loop. Wait for real
        # work, but let a frequently called small loop graduate too.
        if bc.wire_work == 0 || (bc.wire_work < RB_WIRE_HOT_TRIPS && bc.wire_hits < RB_WIRE_WARM_CALLS &&
           !warm_iterator?(vm, bc, recv)) ||
           late_in_batch?(bc, vm.wire_batch)
          @delayed += 1
          return nil
        bc.wire_wait = nil
    # Operator lookups guard installed code and compilation. Cold
    # bytecode executions already perform their own method checks.
    refresh(vm) if @epoch != vm.method_epoch
    if !@basic
      @misses += 1
      return nil
    if code == nil
      code = compile(vm, bc, recv, vm.reg_stack, start, nil)
      if code == nil
        if bc.wire_regions != nil
          bc.wire_partial = true
          return nil
        bc.wire_hits = -1
        @rejected += 1
        return nil
      bc.wire_code = code
      # Whether the caller's argument window is enough is fixed at
      # installation. A partial caller always owns a continuation frame.
      bc.wire_direct = bc.wire_entry == 0 && !bc.wire_partial && (!bc.needs_scope || bc.rescue_table != nil)
    native = code ## RbWireCode
    result = native.run(vm, recv, start)
    if bc.iterator_source != nil && native.iterator_guard != nil
      if result == nil
        @iterator_misses += 1
      else
        @iterator_calls += 1
    if result == nil
      @misses += 1
    else
      @calls += 1
    result

  -> report
    counts = "ruby-wire compiled=" + @compiled.to_s + " calls=" + @calls.to_s + " misses=" + @misses.to_s
    counts += " rejected=" + @rejected.to_s + " bytes=" + @bytes.to_s + " indexed=" + @indexed.to_s
    counts += " recursive=" + @recursive_methods.to_s
    counts += " protected_loops=" + @protected_loops.to_s + " rescue_edges=" + @rescue_edges.to_s
    counts += " inlined=" + @inlined.to_s + " counted=" + @counted.to_s + " fields=" + @fields.to_s
    counts += " hashed=" + @hashed.to_s + " reused=" + @reused.to_s + " indexes=" + @indexes.to_s
    counts += " restored=" + @restored.to_s + " blocks=" + @blocks.to_s
    counts += " regions=" + @regions.to_s + " region_calls=" + @region_calls.to_s
    counts += " early_exits=" + @early_exits.to_s + " value_loops=" + @value_loops.to_s
    counts += " break_exits=" + @break_exits.to_s + " boxed_locals=" + @boxed_locals.to_s
    counts += " call_loops=" + @call_loops.to_s + " callbacks=" + @callbacks.to_s
    counts += " delayed=" + @delayed.to_s + " allocations=" + @allocations.to_s
    counts += " array_reads=" + @array_reads.to_s + " direct_sends=" + @direct_sends.to_s
    counts += " constructors=" + @constructors.to_s + " native_new=" + @native_new.to_s
    counts += " native_readers=" + @native_readers.to_s + " native_text=" + @native_text.to_s
    counts += " scalar=" + @scalar.to_s + " memoized=" + @memoized.to_s + " batched=" + @batched.to_s
    counts += " keyed=" + @keyed.to_s
    counts += " leaf_sends=" + @leaf_sends.to_s + " leaf_targets=" + @leaf_targets.to_s
    counts += " leaf_branches=" + @leaf_branches.to_s
    counts += " leaf_nested=" + @leaf_nested.to_s
    counts += " integer_methods=" + @integer_calls.to_s + " size_vectors=" + @size_vectors.to_s
    counts += " literal_buffers=" + @literal_buffers.to_s
    counts += " compact_new=" + @compact.to_s + " receiver_choices=" + @receiver_choices.to_s
    counts += " bounded=" + @bounded.to_s
    counts += " observed=" + @observed.to_s + " folded=" + @folded.to_s + " yields=" + @yields.to_s
    counts += " block_entries=" + @block_entries.to_s + " block_hits=" + @block_hits.to_s + " yield_methods=" + @yield_methods.to_s
    counts += " block_kernels=" + @block_kernels.to_s + " block_iterations=" + @block_iterations.to_s
    counts += " block_misses=" + @block_misses.to_s + " block_values=" + @block_values.to_s
    counts += " block_branches=" + @block_branches.to_s + " block_multi=" + @block_multi.to_s + " block_writes=" + @block_writes.to_s
    counts += " yield_kernels=" + @yield_kernels.to_s + " yield_hits=" + @yield_hits.to_s + " yield_misses=" + @yield_misses.to_s
    counts += " block_direct=" + @block_direct.to_s + " buffer_hits=" + @buffer_hits.to_s + " bulk_copies=" + @bulk_copies.to_s
    counts += " copy_batches=" + @copy_batches.to_s + " batch_copies=" + @batch_copies.to_s
    counts += " copy_loops=" + @copy_loops.to_s + " copy_runs=" + @copy_runs.to_s + " private_copies=" + @private_copies.to_s
    counts += " header_batches=" + @header_batches.to_s + " native_headers=" + @native_headers.to_s
    counts += " row_reads=" + @row_reads.to_s + " row_writes=" + @row_writes.to_s + " virtual_copies=" + @virtual_copies.to_s
    counts += " storage_transfers=" + @storage_transfers.to_s
    counts += " shared_copies=" + @shared_copies.to_s + " detachments=" + @detachments.to_s + " eager_copies=" + @eager_copies.to_s
    counts += " iterator_kernels=" + @iterator_kernels.to_s + " iterator_sites=" + @iterator_sites.to_s
    counts += " iterator_wrappers=" + @iterator_wrappers.to_s + " iterator_calls=" + @iterator_calls.to_s + " iterator_misses=" + @iterator_misses.to_s
    counts += " late=" + @late.to_s
    ccall("w_eputs", counts + " avoided=" + @avoided.to_s)
