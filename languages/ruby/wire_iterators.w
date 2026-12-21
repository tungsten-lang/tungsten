# Expand iterator calls before bytecode generation. Each expansion uses
# private locals for arguments, the receiver and the induction variable.
# Nothing in the expanded program can call Ruby or modify a guest object,
# so an execution guard can replay the entire original method.
+ RbWireIterators
  ro :sites, :wrappers, :targets, :times, :each_array

  -> new(@vm, @receiver)
    @serial = 0
    @sites = 0
    @wrappers = 0
    @targets = {}
    @times = false
    @each_array = false
    @relay = nil
    @depth = 0
    @nodes = 0

  -> fresh
    @serial += 1
    RbNode.new(:var, "#iterator" + @serial.to_s)

  -> bind(out, value)
    v = fresh()
    out.push(RbNode.new(:assign, v, value))
    v

  -> method_ok?(m)
    m != nil && !m.undefined && m.native_fn == nil && !m.is_closure && m.activated == nil &&
      m.body != nil && m.body.size > 0 && m.body.size <= 24 && m.params.size <= 8

  -> lower(m)
    return nil if !method_ok?(m)
    scope = {}
    i = 0
    while i < m.params.size
      p = m.params[i]
      return nil if p[0] != :req
      scope[p[1]] = RbNode.new(:var, p[1])
      i += 1
    out = []
    result = method_body(m, scope, out)
    return nil if result == nil || @sites == 0
    out.push(result)
    comp = RbCompiler.new(m.name, m.params)
    comp.prescan_locals(out)
    return nil if comp.failed
    dest = comp.alloc_reg()
    comp.compile_stmts(out, dest)
    return nil if comp.failed
    comp.emit(RB_OP_RET, dest)
    bc = comp.finish()
    return nil if bc == nil || bc.nops > 160 || bc.frame_size > 64
    bc.arity = m.params.size
    bc

  -> method_body(m, scope, out)
    body = m.body ## array
    i = 0
    while i + 1 < body.size
      return nil if !statement(body[i], scope, out, true)
      i += 1
    expr(body[i], scope, out)

  # Only already-bound captures may be assigned in a block. An implicit
  # block-local variable would need to start out nil on every iteration.
  -> statements(body, scope, out)
    return false if body == nil || body.size > 24
    i = 0
    while i < body.size
      return false if !statement(body[i], scope, out, false)
      i += 1
    true

  -> statement(node, scope, out, declare)
    @nodes += 1
    return false if @nodes > 192
    n = node ## RbNode
    case n.kind
    when :assign
      return false if n.a.kind != :var
      if n.b.kind == :assign
        return false if !statement(n.b, scope, out, declare)
        v = scope[n.b.a.a]
      else
        v = expr(n.b, scope, out)
      return false if v == nil
      if !scope.has_key?(n.a.a)
        return false if !declare
        scope[n.a.a] = fresh()
      out.push(RbNode.new(:assign, scope[n.a.a], v))
    when :compound_assign
      return false if n.b.kind != :var || !scope.has_key?(n.b.a)
      v = expr(n.c, scope, out)
      return false if v == nil
      out.push(RbNode.new(:compound_assign, n.a, scope[n.b.a], v))
    when :if, :while
      # A loop condition is evaluated repeatedly. Never hoist a call
      # out of it, even when its arguments look invariant.
      test = expr(n.a, scope, nil)
      return false if test == nil
      body = []
      return false if !statements(n.b, scope, body)
      if n.kind == :while
        out.push(RbNode.new(:while, test, body, n.c, n.d))
      else
        other = []
        return false if n.c != nil && !statements(n.c, scope, other)
        out.push(RbNode.new(:if, test, body, other))
    when :call
      return iterator(n, scope, out)
    else
      return false
    true

  -> iterator(n, scope, out)
    spec = n.c
    block = spec[3]
    return false if n.a == nil || block == nil || spec[0].size != 0 || spec[1].size != 0 || spec[2] != nil
    return false if block.a.size > 1 || @sites >= 6
    array = n.b == "each"
    if array
      return false if @vm.c_array.lookup_method("each") != nil
      @each_array = true
    else
      return false if n.b != "times" || @vm.c_integer.lookup_method("times") != nil
      @times = true
    recv = expr(n.a, scope, nil)
    return false if recv == nil
    @sites += 1
    source = bind(out, recv)
    bound = array ? RbNode.new(:call, source, "size", [[], [], nil, nil]) : source
    counter = bind(out, RbNode.new(:int, 0))
    body = []
    inner = scope.dup()
    if block.a.size > 0
      p = block.a[0]
      return false if p[0] != :req
      item = array ? RbNode.new(:index, source, [counter]) : counter
      inner[p[1]] = bind(body, item)
    return false if !statements(block.b, inner, body)
    body.push(RbNode.new(:compound_assign, "+=", counter, RbNode.new(:int, 1)))
    out.push(RbNode.new(:while, RbNode.new(:binary_op, "<", counter, bound), body))
    true

  # Wrapper method locals cannot escape. Inline calls on self with
  # positional arguments, preserving evaluation order and lexical yield.
  -> wrapper(n, scope, out)
    return nil if out == nil || @wrappers >= 4 || @depth >= 2 || n.a != nil
    spec = n.c
    return nil if spec[1].size != 0 || spec[2] != nil || spec[0].size > 8
    target = @vm.lookup_method_on(@receiver, n.b)
    return nil if !method_ok?(target) || target.params.size != spec[0].size
    @targets[n.b] = target
    local = {}
    i = 0
    while i < target.params.size
      param = target.params[i]
      return nil if param[0] != :req
      value = expr(spec[0][i], scope, nil)
      return nil if value == nil
      local[param[1]] = bind(out, value)
      i += 1
    blk = spec[3]
    if blk != nil
      return nil if blk.a.size != 1 || blk.a[0][0] != :req || blk.b.size != 1
    prev = @relay
    @relay = blk == nil ? nil : [blk, scope, false]
    @wrappers += 1
    @depth += 1
    result = method_body(target, local, out)
    result = nil if @relay != nil && !@relay[2]
    @depth -= 1
    @relay = prev
    result

  -> expr(node, scope, out)
    @nodes += 1
    return nil if @nodes > 192 || node == nil
    n = node ## RbNode
    case n.kind
    when :int then return n
    when :var then return scope[n.a]
    when :binary_op
      l = expr(n.b, scope, out)
      r = expr(n.c, scope, out)
      return nil if l == nil || r == nil
      return RbNode.new(:binary_op, n.a, l, r)
    when :call
      return wrapper(n, scope, out)
    when :yield
      return nil if @relay == nil || out == nil || n.a.size != 1 || n.b.size > 0
      v = expr(n.a[0], scope, nil)
      return nil if v == nil
      blk = @relay[0]
      @relay[2] = true
      inner = @relay[1].dup()
      inner[blk.a[0][1]] = bind(out, v)
      return expr(blk.b[0], inner, nil)
    nil

+ RbWireIteratorGuard
  -> new(vm, recv, expansion)
    @targets = expansion.targets
    @times = expansion.times
    @each_array = expansion.each_array
    @epoch = vm.method_epoch
    @klass = @targets.size > 0 && recv.is_a?(RbObject) ? vm.lookup_class(recv) : nil

  -> valid?(machine, recv)
    vm = machine ## RbVM
    return false if vm.call_depth >= 240 || vm.space.tracing || vm.stack_top + 256 > vm.reg_stack.size
    klass = @targets.size > 0 && recv.is_a?(RbObject) ? vm.lookup_class(recv) : nil
    if @epoch == vm.method_epoch
      return true if @targets.size == 0 || (klass != nil && wvalue_bits(klass) == wvalue_bits(@klass))
    else
      return false if !vm.wire.iterator_basic?(vm)
      return false if @times && vm.c_integer.lookup_method("times") != nil
      return false if @each_array && vm.c_array.lookup_method("each") != nil
    @targets.each ->(name, expected)
      return false if wvalue_bits(vm.lookup_method_on(recv, name)) != wvalue_bits(expected)
    @epoch = vm.method_epoch
    @klass = klass
    true

# Reuse an installed block when a method only initializes an accumulator,
# runs Integer#times and returns that local. Resolve captures to argument
# positions once. Never retain an invocation's arguments or environment.
+ RbWireCopyCaller
  ro :code, :count, :limit, :indexes

  -> new(@code, @count, @limit, @indexes, @initial)
    @epoch = nil

  -> .bind(method, cache)
    m = method ## RbMethod
    return nil if m.is_closure || m.activated != nil || m.body == nil || m.body.size != 3
    init = m.body[0] ## RbNode
    iterator = m.body[1] ## RbNode
    result = m.body[2] ## RbNode
    return nil if init.kind != :assign || init.a.kind != :var || result.kind != :var || result.a != init.a.a
    return nil if iterator.kind != :call || iterator.b != "times" || iterator.a == nil
    spec = iterator.c
    return nil if spec[0].size != 0 || spec[1].size != 0 || spec[2] != nil || spec[3] == nil
    node = spec[3]
    entry = cache[rb_array_key(node.b)]
    return nil if entry == nil || wvalue_bits(entry[0]) != wvalue_bits(node.b) || wvalue_bits(entry[1]) != wvalue_bits(node.a)
    bc = entry[3] ## RbBytecode
    return nil if bc.needs_scope || entry[2]
    params = {}
    i = 0
    while i < m.params.size
      p = m.params[i]
      return nil if p[0] != :req || p[1] == result.a || params.has_key?(p[1])
      params[p[1]] = i
      i += 1
    count = iterator.a.kind == :int ? iterator.a.a : nil
    limit = iterator.a.kind == :var ? params[iterator.a.a] : nil
    return nil if count == nil && limit == nil
    indexes = []
    if bc.copy_plan != nil
      return nil if init.b.kind != :array || init.b.a.size != 0 || bc.copy_plan.output != result.a
      sources = bc.copy_plan.sources
      i = 0
      while i < sources.size
        index = params[sources[i]]
        return nil if index == nil
        indexes.push(index)
        i += 1
      initial = nil
    else
      plan = bc.block_plan
      return nil if !plan || !plan.address || !plan.single || plan.source == nil || plan.captures[0] != result.a
      return nil if init.b.kind != :int || rb_wire_type(init.b.a) != :i64 || !params.has_key?(plan.source)
      initial = init.b.a
      indexes.push(params[plan.source])
    RbWireCopyCaller.new(bc, count, limit, indexes, initial)

  -> run(machine, recv, offset, arguments)
    vm = machine ## RbVM
    jit = vm.wire ## RbWireJit
    args = arguments ## array
    bc = @code ## RbBytecode
    return nil if vm.stack_top + bc.frame_size > vm.reg_stack.size || !vm.plain_array_copies?()
    n = @limit == nil ? @count : args[@limit]
    return nil if rb_wire_type(n) != :i64 || n < 1 || n > RB_WIRE_BUDGET / @indexes.size
    if @epoch != vm.method_epoch
      return nil if vm.c_integer.lookup_method("times") != nil
      return nil if @initial == nil && vm.c_array.lookup_method(bc.copy_plan.writer) != nil
      @epoch = vm.method_epoch
    if @initial != nil
      src = args[@indexes[0]]
      return nil if !jit.iterator_basic?(vm) || !jit.arrays_ok || !jit.boxed_array?(vm, src) || src.size < 256
      return jit.run_copy_read(bc.block_plan.address, n, @initial, src)
    if @indexes.size == 1
      src = args[@indexes[0]]
      return nil if !jit.boxed_array?(vm, src) || src.size < 256
      rows = jit.repeat_views(src, n)
      return rows if rows != nil
    inputs = []
    i = 0
    while i < @indexes.size
      src = args[@indexes[i]]
      return nil if !jit.boxed_array?(vm, src) || src.size < 256
      inputs.push(src)
      i += 1
    out = []
    jit.append_copies(out, inputs, n, nil)
    out

# Inline one array producer and one reduction, with an optional prefix
# update. The intermediate is a private local. A side exit can replay the
# original method because no Ruby code can see the partial result.
+ RbWireCopyLoop
  -> new(@body, @sources, @count, @limit, @seed, @seed_owner, @update, @change, @variable, @writer, @target)
    @epoch = nil

  -> .block_code(cache, node, name)
    return nil if node.kind != :call || node.b != name || node.a == nil
    spec = node.c
    return nil if spec[0].size != 0 || spec[1].size != 0 || spec[2] != nil || spec[3] == nil
    blk = spec[3]
    entry = cache[rb_array_key(blk.b)]
    return nil if entry == nil || entry[2] || wvalue_bits(entry[0]) != wvalue_bits(blk.b) ||
                  wvalue_bits(entry[1]) != wvalue_bits(blk.a) || entry[3].needs_scope
    entry[3]

  -> .bind(vm, m, recv, cache)
    if m.is_closure || m.activated != nil || m.body == nil || m.body.size < 4 || m.body.size > 6
      return nil
    body = m.body ## array
    params = {}
    i = 0
    while i < m.params.size
      p = m.params[i]
      return nil if p[0] != :req || params.has_key?(p[1])
      params[p[1]] = i
      i += 1
    first = body[0]
    return nil if first.kind != :assign || first.a.kind != :var || params.has_key?(first.a.a)
    local = first.a.a
    last = body.size - 1
    init = body[last - 2]
    each = body[last - 1]
    return nil if init.kind != :assign || init.a.kind != :var || params.has_key?(init.a.a) || init.a.a == local
    return nil if body[last].kind != :var || body[last].a != init.a.a
    reduce = RbWireCopyLoop.block_code(cache, each, "each")
    return nil if reduce == nil || each.a.kind != :var || each.a.a != local
    plan = reduce.block_plan
    return nil if !plan || !plan.rows || !plan.single || plan.captures[0] != init.a.a || !plan.array_address
    sources = []
    target = nil
    count = nil
    limit = nil
    if first.b.kind == :array && first.b.a.size == 0
      return nil if last < 4
      node = body[1]
      varying = node.kind == :call && node.b == "each"
      producer = RbWireCopyLoop.block_code(cache, node, varying ? "each" : "times")
      return nil if producer == nil || producer.copy_plan == nil || producer.copy_plan.output != local
      writer = producer.copy_plan.writer
      if varying
        return nil if producer.arity != 1 || producer.copy_plan.sources != [:item] || node.a.kind != :var
        sources.push(params[node.a.a])
        limit = :each
      else
        producer.copy_plan.sources.each ->(name)
          sources.push(params[name])
      times = node.a
      at = 2
    elsif first.b.kind == :call && first.b.a == nil
      call = first.b
      spec = call.c
      return nil if spec[1].size != 0 || spec[2] != nil || spec[3] != nil
      target = vm.lookup_method_on(recv, call.b)
      return nil if target == nil || target.native_fn != nil || target.undefined || target.name != call.b
      return nil if target.params.size != spec[0].size || !vm.wire_enabled?(target.def_env)
      producer = RbWireCopyCaller.bind(target, cache)
      return nil if producer == nil || producer.code.copy_plan == nil
      writer = producer.code.copy_plan.writer
      # Unused arguments must also be side-effect free.
      i = 0
      while i < spec[0].size
        arg = spec[0][i]
        return nil if arg.kind != :int && (arg.kind != :var || !params.has_key?(arg.a))
        i += 1
      i = 0
      while i < producer.indexes.size
        arg = spec[0][producer.indexes[i]]
        return nil if arg.kind != :var
        sources.push(params[arg.a])
        i += 1
      times = producer.limit == nil ? RbNode.new(:int, producer.count) : spec[0][producer.limit]
      at = 1
    else
      return nil
    return nil if sources.size == 0 || sources.include?(nil) || sources.size > 4
    count = times.a if times.kind == :int
    limit = params[times.a] if times.kind == :var && limit != :each
    return nil if count == nil && limit == nil
    seed_owner = nil
    value = init.b
    if value.kind == :call && value.b == "[]" && value.a != nil && value.a.kind == :var
      spec = value.c
      return nil if limit == :each || spec[0].size != 1 || spec[1].size != 0 || spec[2] != nil || spec[3] != nil
      i = 0
      while i < sources.size
        seed_owner = i if sources[i] == params[value.a.a]
        i += 1
      return nil if seed_owner == nil
      value = spec[0][0]
    return nil if value.kind != :int || rb_wire_type(value.a) != :i64
    update = nil
    change = 0
    variable = nil
    if at < last - 2
      return nil if at + 1 != last - 2 || sources.size != 1 || limit == :each
      op = body[at]
      return nil if op.kind != :call || op.b != "times" || op.a == nil || op.c[3] == nil
      return nil if op.c[0].size != 0 || op.c[1].size != 0 || op.c[2] != nil
      if op.a.kind == :var && params.has_key?(op.a.a)
        variable = params[op.a.a]
      elsif op.a.kind == :int
        change = op.a.a
      else
        return nil
      # A zero trip count may have left this block completely cold.
      update = [op, local]
    RbWireCopyLoop.new(reduce, sources, count, limit, value.a, seed_owner, update, change, variable, writer, target)

  -> run(machine, recv, offset, arguments)
    vm = machine ## RbVM
    jit = vm.wire ## RbWireJit
    args = arguments ## array
    return nil if vm.stack_top + 256 > vm.reg_stack.size || !vm.plain_array_copies?()
    return nil if !jit.iterator_basic?(vm) || !jit.arrays_ok
    varying = @limit == :each
    if varying
      inputs = args[@sources[0]]
      return nil if !jit.boxed_array?(vm, inputs)
      n = inputs.size
    else
      n = @limit == nil ? @count : args[@limit]
    k = @variable == nil ? @change : args[@variable]
    return nil if rb_wire_type(n) != :i64 || n < 1 || n > RB_WIRE_BUDGET / @sources.size
    return nil if rb_wire_type(k) != :i64 || k < 0 || k > n
    if @epoch != vm.method_epoch
      return nil if vm.c_integer.lookup_method("times") != nil || vm.c_array.lookup_method(@writer) != nil
      return nil if vm.c_array.lookup_method("each") != nil
      @epoch = vm.method_epoch
      @klass = nil
    if @target != nil
      klass = recv.is_a?(RbObject) && recv.singleton_cls == nil ? recv.klass : nil
      if klass == nil || wvalue_bits(klass) != wvalue_bits(@klass)
        return nil if wvalue_bits(vm.lookup_method_on(recv, @target.name)) != wvalue_bits(@target)
        @klass = klass
    if k > 0 && @writes == nil
      @writes = jit.compile_copy_loop(@body, @sources.size, @seed, @seed_owner, @update)
    elsif k == 0 && @reads == nil
      @reads = jit.compile_copy_loop(@body, varying ? 0 : @sources.size, @seed, @seed_owner, nil)
    address = k > 0 ? @writes : @reads
    return nil if !address
    owners = []
    i = 0
    length = varying ? n : @sources.size
    while i < length
      src = varying ? inputs[i] : args[@sources[i]]
      return nil if !jit.boxed_array?(vm, src) || src.size < 256
      ptr = rb_array_key(src) & -16
      owner = k == n ? src : jit.copy_owner(src, ptr, raw_load_u8(ptr, 0), src.size)
      return nil if owner == nil
      owners.push(owner)
      i += 1
    jit.run_copy_loop(address, owners, varying ? 1 : n, k)
