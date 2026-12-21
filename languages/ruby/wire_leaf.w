# Inline a small integer helper at the sole send in an otherwise native
# region. No arbitrary Ruby call or new allocation can observe the helper
# halfway through. A miss always resumes at the original send.
+ RbWireLeafPath
  ro :ops
  rw :branch, :yes, :no, :result, :ty

  -> new
    @ops = []
    @branch = nil

# A receiver exists only during expansion. Keep its input path for
# guards, never the particular object seen during compilation.
+ RbWireLeafReceiver
  ro :source, :value

  -> new(@source, @value)
    @links = {}

  -> link(name)
    value = @value.read_field(name)
    return nil if !rb_wire_object?(value)
    if @links[name] == nil
      child = RbWireSource.new(-1, @source, name)
      @links[name] = RbWireLeafReceiver.new(child, value)
    @links[name]

# Branches may share a caller, so this continuation is immutable.
+ RbWireLeafFrame
  ro :code, :owner, :base, :parent, :resume, :dst, :depth

  -> new(@code, @owner, @base = 0, @parent = nil, @resume = -1, @dst = -1)
    @depth = @parent == nil ? 0 : @parent.depth + 1

  -> accepts?(callee)
    return false if @depth >= 3 || callee.nops > 24 || callee.wire_entry != 0
    frame = self
    while frame != nil
      return false if wvalue_bits(frame.code) == wvalue_bits(callee)
      frame = frame.parent
    true

+ RbWireLeaf
  ro :input, :guards, :body, :branches, :global, :frame_size, :nested

  -> new(@input, guard, @fields, @integer_methods)
    @guards = [guard]
    @expanded = 0
    @branches = 0
    @nested = 0
    @arithmetic = false
    @global = nil

  # Slot zero holds an optional pending global. Distinct input paths
  # need distinct slots even when both receivers have the same class.
  -> field(source, name)
    i = 0
    while i < @fields.size
      f = @fields[i]
      return f if f.source == source && f.name == name
      i += 1
    f = RbWireField.new(source, name, @fields.size + 1, :i64, true)
    @fields.push(f)
    f

  -> decode(vm, code, receiver)
    source = @guards[0].source
    if code.is_a?(RbMethod)
      # direct_target only admits a generated reader at arity zero.
      @frame_size = 1
      @body = RbWireLeafPath.new()
      @body.result = 0
      @body.ty = :i64
      @body.ops.push(RbWireOp.new(:load_field, 0, -1, -1, field(source, code.attr_ivar).reg))
      return true
    bc = code ## RbBytecode
    return false if bc.rescues != nil || bc.nops > 24 || bc.frame_size > 64
    @frame_size = bc.frame_size
    types = Array.new(64, nil)
    types[0] = :i64 if bc.arity == 1
    frame = RbWireLeafFrame.new(bc, RbWireLeafReceiver.new(source, receiver))
    @body = path(vm, frame, 0, types)
    # Do not specialize an arbitrary identity method on integer inputs.
    @body != nil && (@arithmetic || bc.arity == 0)

  -> load(part, types, owner, name, dst)
    link = owner.link(name)
    if link != nil
      # Object values can only supply guarded receivers. They are never
      # consumed as integers, tested for truth or returned to the VM.
      types[dst] = link
    else
      types[dst] = :i64
      part.ops.push(RbWireOp.new(:load_field, dst, -1, -1, field(owner.source, name).reg))

  -> copy(part, types, dst, src)
    ty = types[src]
    return false if ty == nil
    types[dst] = ty
    part.ops.push(RbWireOp.new(:mov, dst, src)) if !ty.is_a?(RbWireLeafReceiver)
    true

  # A primitive has no bytecode target. Its receiver has already been
  # checked at the argument, field load or preceding arithmetic operation.
  -> integer_call(vm, part, types, name, dst, src)
    case name
    when "abs", "magnitude" then kind = :abs
    when "succ", "next" then kind = :add
    when "pred" then kind = :sub
    when "zero?", "even?" then kind = :eq
    when "odd?" then kind = :ne
    when "positive?" then kind = :gt
    when "negative?" then kind = :lt
    else
      return false
    return false if vm.c_integer.lookup_method(name) != nil
    @integer_methods.push(name) if !@integer_methods.include?(name)
    @arithmetic = true
    if name == "even?" || name == "odd?"
      part.ops.push(RbWireOp.new(:band, dst, src, -1, 1))
      src = dst
    step = kind == :add || kind == :sub
    part.ops.push(RbWireOp.new(kind, dst, src, -1, step ? 1 : 0))
    types[dst] = step || kind == :abs ? :i64 : :bool
    true

  # Use a fresh register window above the caller. Siblings reuse this
  # space, so clear its type facts before copying the actual arguments.
  -> enter(frame, target, owner, pc, dst, args, types, part)
    return nil if target.rescues != nil || !frame.accepts?(target)
    base = frame.base + frame.code.frame_size
    limit = base + target.frame_size
    return nil if limit > 64
    @frame_size = limit if limit > @frame_size
    @expanded += target.arity
    @nested += 1
    i = 0
    while i < target.frame_size
      if i < target.arity
        return nil if !copy(part, types, base + i, args + i)
      else
        types[base + i] = nil
      i += 1
    RbWireLeafFrame.new(target, owner, base, frame, pc + 1, dst)

  # Trace through nested returns into the caller on each arm. This gives
  # a shared tail independent values and pending writes on each path.
  # Bound all visited instructions and argument copies per outer target.
  -> path(vm, frame, pc, types)
    part = RbWireLeafPath.new()
    while pc < frame.code.nops
      @expanded += 1
      return nil if @expanded > 48
      bc = frame.code ## RbBytecode
      words = bc.instructions ## i64[]
      op = words[pc * 4]
      a = words[pc * 4 + 1]
      b = words[pc * 4 + 2]
      base = frame.base
      dst = base + a
      if op == RB_OP_RET
        if frame.parent == nil
          part.result = dst
          part.ty = types[dst]
          return nil if part.ty == nil || part.ty.is_a?(RbWireLeafReceiver)
          return part
        return nil if !copy(part, types, frame.dst, dst)
        pc = frame.resume
        frame = frame.parent
        next
      if op == RB_OP_CALL_SELF || op == RB_OP_SEND
        explicit = op == RB_OP_SEND
        c = words[pc * 4 + 3]
        spec = bc.aux[pc]
        argc = explicit ? spec[1] : spec
        name = bc.names[explicit ? c : b]
        owner = explicit ? types[base + b] : frame.owner
        if explicit && argc == 0 && owner == :i64
          return nil if !integer_call(vm, part, types, name, dst, base + b)
          pc += 1
          next
        return nil if !owner.is_a?(RbWireLeafReceiver)
        target = vm.direct_target(owner.value, name, argc, explicit, argc == 0)
        return nil if target == nil
        @guards.push(RbWireHelper.new(name, argc, explicit, target, owner.source))
        if target.is_a?(RbMethod)
          load(part, types, owner, target.attr_ivar, dst)
        else
          args = base + (explicit ? spec[0] : c)
          frame = enter(frame, target, owner, pc, dst, args, types, part)
          return nil if frame == nil
          pc = 0
          next
      elsif op == RB_OP_SELF
        types[dst] = frame.owner
      elsif op == RB_OP_IVAR_GET
        load(part, types, frame.owner, bc.names[b], dst)
      elsif op == RB_OP_IVAR_SET
        return nil if types[base + b] != :i64 || frame.owner.link(bc.names[a]) != nil
        f = field(frame.owner.source, bc.names[a])
        f.written = true
        part.ops.push(RbWireOp.new(:store_field, -1, base + b, -1, f.reg))
      elsif op == RB_OP_GVAR_SET
        name = bc.names[b]
        return nil if types[dst] != :i64 || (@global != nil && @global != name) || !vm.wire_global?(name)
        @global = name
        part.ops.push(RbWireOp.new(:store_field, -1, dst, -1, 0))
      elsif op == RB_OP_BOOL || op == RB_OP_NIL
        ty = op == RB_OP_BOOL ? :bool : :nil
        types[dst] = ty
        part.ops.push(RbWireOp.new(ty, dst, -1, -1, b))
      elsif op == RB_OP_MOV
        return nil if !copy(part, types, dst, base + b)
      else
        ins = RbWireOp.decode(bc, pc)
        return nil if ins == nil
        # A back edge would bypass the enclosing region's fuel check.
        return nil if ins.target >= 0 && (ins.target <= pc || ins.target >= bc.nops)
        ins.relocate(base)
        case ins.kind
        when :jump
          pc = ins.target
          next
        when :test
          return nil if types[ins.left].is_a?(RbWireLeafReceiver)
        when :literal
          return nil if rb_wire_type(ins.literal) != :i64 || ins.literal < -RB_WIRE_MAG || ins.literal >= RB_WIRE_MAG
        when :neg, :add, :sub, :mul, :band, :bor, :bxor, :lt, :le, :gt, :ge, :eq, :ne
          @arithmetic = true
        else
          return nil
        ty = ins.result_type(types)
        return nil if ty == nil
        if ins.target >= 0
          yes = ins.invert ? pc + 1 : ins.target
          no = ins.invert ? ins.target : pc + 1
          # Zero is truthy in Ruby. Only a boolean needs a machine test.
          if ins.kind == :test && types[ins.left] != :bool
            pc = types[ins.left] == :nil ? no : yes
            next
          @branches += 1
          part.branch = ins
          part.yes = path(vm, frame, yes, types.dup())
          return nil if part.yes == nil
          part.no = path(vm, frame, no, types)
          return part.no == nil ? nil : part
        types[ins.dst] = ty
        part.ops.push(ins)
      pc += 1
    nil

  # A plain reader can reuse the boxed value checked at native entry.
  -> reader_slot
    return nil if @body.branch != nil || @body.ops.size != 1
    op = @body.ops[0]
    op.kind == :load_field && op.dst == @body.result ? op.literal : nil

+ RbWireLeafSite
  ro :targets, :global, :fields, :branches, :nested, :integer_methods

  -> new
    @targets = []
    @integer_methods = []
    @epoch = -1
    @fields = []
    @global = nil
    @need = 0
    @nested = 0
    @branches = 0

  -> add(vm, receiver, name, input, argc)
    return true if !rb_wire_object?(receiver)
    target = vm.direct_target(receiver, name, argc, input >= 0, argc == 0)
    return true if target == nil
    return false if @targets.size == 2
    guard = RbWireHelper.new(name, argc, input >= 0, target, RbWireSource.new(input))
    leaf = RbWireLeaf.new(input, guard, @fields, @integer_methods)
    return false if !leaf.decode(vm, target, receiver)
    return false if @global != nil && leaf.global != nil && @global != leaf.global
    @global = leaf.global if leaf.global != nil
    @need = leaf.frame_size if leaf.frame_size > @need
    @branches += leaf.branches
    @nested += leaf.nested
    @targets.push(leaf)
    true

  -> run(machine, recv, start, address)
    vm = machine ## RbVM
    stack = vm.reg_stack ## array
    return nil if vm.stack_top + @need > stack.size
    if @epoch != vm.method_epoch
      i = 0
      while i < @integer_methods.size
        return nil if vm.c_integer.lookup_method(@integer_methods[i]) != nil
        i += 1
      @epoch = vm.method_epoch
    i = 0
    while i < @targets.size
      leaf = @targets[i] ## RbWireLeaf
      guards = leaf.guards ## array
      k = 0
      while k < guards.size
        helper = guards[k] ## RbWireHelper
        receiver = helper.source.resolve(recv, stack, start)
        # Only this pre-entry miss can try another compiled target.
        return :target_miss if !helper.matches?(vm, receiver)
        k += 1
      i += 1
    if @global == nil && @fields.size == 0
      return cinder_raw_call3(address, wvalue_bits(stack) ## i64, start, 0)
    return nil if @global != nil && !vm.wire_global?(@global)
    pending = Array.new(@fields.size + 1, nil)
    i = 0
    while i < @fields.size
      f = @fields[i] ## RbWireField
      obj = f.source.resolve(recv, stack, start)
      return nil if f.written && obj.frozen
      # An alias would let one guard arm see the other arm's stale slot.
      j = 0
      while j < i
        other = @fields[j] ## RbWireField
        if (f.written || other.written) && f.name == other.name
          return nil if wvalue_bits(obj) == wvalue_bits(other.source.resolve(recv, stack, start))
        j += 1
      value = vm.read_ivar(obj, f.name)
      return nil if rb_wire_type(value) != :i64
      pending[f.reg] = value
      i += 1
    # No hooks, allocations or other Ruby calls in this region. Commit
    # only completed sends, including on a side exit at a later send.
    result = cinder_raw_call3(address, wvalue_bits(stack) ## i64, start, wvalue_bits(pending) ## i64)
    i = 0
    while i < @fields.size
      f = @fields[i] ## RbWireField
      if f.written
        vm.write_ivar(f.source.resolve(recv, stack, start), f.name, pending[f.reg])
      i += 1
    vm.globals[@global] = pending[0] if @global != nil && pending[0] != nil
    result
