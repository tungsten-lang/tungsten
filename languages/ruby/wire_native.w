# Small native primitives called directly from Cinder. Arguments are raw
# register words. No primitive may dispatch Ruby or raise through a JIT
# frame. A zero result from construct/text means resume at the same PC.
fn rb_wire_construct(plan, stack, start) (i64 i64 i64) i64
  Tungsten.export!("w_rb_wire_construct", "i64", keep: true)
  site = wvalue_from_bits(plan) ## RbWireNewSite
  result = site.create(wvalue_from_bits(stack), start)
  wvalue_bits(result) ## i64

# Field order and argument positions were resolved by the compiler.
fn rb_wire_small(plan, first, second) (i64 i64 i64) i64
  Tungsten.export!("w_rb_wire_small", "i64", keep: true)
  site = wvalue_from_bits(plan) ## RbWireNewSite
  result = site.small(wvalue_from_bits(first), wvalue_from_bits(second))
  wvalue_bits(result) ## i64

fn rb_wire_reader(receiver, key) (i64 i64) i64
  Tungsten.export!("w_rb_wire_reader", "i64", keep: true)
  obj = wvalue_from_bits(receiver) ## RbObject
  wvalue_bits(obj.read_field(wvalue_from_bits(key))) ## i64

fn rb_wire_text(plan, receiver, other) (i64 i64 i64) i64
  Tungsten.export!("w_rb_wire_text", "i64", keep: true)
  site = wvalue_from_bits(plan) ## RbWireTextSite
  result = site.apply(wvalue_from_bits(receiver), wvalue_from_bits(other))
  wvalue_bits(result) ## i64

fn rb_wire_positional(raw) (i64) i64
  Tungsten.export!("w_rb_wire_positional", "i64", keep: true)
  value = wvalue_from_bits(raw)
  return 0 if value.is_a?(RbHash) && value.keyword_args
  1

fn rb_wire_primitive_address(which) (i64) i64
  ll <<~IR
    %new = icmp eq i64 %which, 0
    %reader = icmp eq i64 %which, 1
    %text = icmp eq i64 %which, 2
    %small = icmp eq i64 %which, 4
    %other_arg = select i1 %small, ptr @w_rb_wire_small, ptr @w_rb_wire_positional
    %arg = select i1 %text, ptr @w_rb_wire_text, ptr %other_arg
    %other = select i1 %reader, ptr @w_rb_wire_reader, ptr %arg
    %fn = select i1 %new, ptr @w_rb_wire_construct, ptr %other
    %address = ptrtoint ptr %fn to i64
    ret i64 %address
  IR

+ RbWireNewSite
  ro :klass, :base, :argc, :ctor

  -> new(@vm, @klass, @ctor, @base, @argc, @scope)
    @init = @klass.lookup_method("initialize")
    @readers = {}
    @space = @vm.space
    @keys = @ctor.keys

  -> valid?
    return false if @vm.lookup_method_on(@klass, "new") != nil
    return false if @klass.lookup_method("initialize") != @init
    keys = @readers.keys
    i = 0
    while i < keys.size
      name = keys[i]
      return false if @klass.lookup_method(name) != @readers[name] || @readers[name].visibility != "public"
      i += 1
    true

  -> small(first, second)
    space = @space ## RbObjectSpace
    space.track(RbObject.new(@klass).init_fields(@keys, first, second), @scope)

  -> create(stack, start)
    regs = stack ## array
    offset = start ## i64
    base = offset + (@base ## i64)
    argc = @argc ## i64
    if argc > 0
      last = regs[base + argc - 1]
      return nil if last.is_a?(RbHash) && last.keyword_args
    ctor = @ctor ## RbWireConstructor
    ctor.allocate(@space, @klass, regs, base, @scope)

  -> materialize(snapshot)
    space = @space ## RbObjectSpace
    ctor = @ctor ## RbWireConstructor
    space.elided(snapshot[0] - 1)
    ctor.allocate(space, @klass, snapshot, 1, @scope)

  -> reader(name)
    m = @klass.lookup_method(name)
    return nil if m == nil || m.undefined || m.visibility != "public" || m.attr_ivar == nil || m.params.size != 0
    @readers[name] = m
    m.attr_ivar

+ RbWireTextSite
  ro :name

  -> new(@vm, @name, @bytes = nil, @encoding = nil, @frozen = nil, @site = nil)
    @joined = false

  -> valid?
    @name == nil || @vm.c_string.lookup_method(@name) == nil

  # The literal and its first append are separated only by register
  # copies. Each evaluation still creates a fresh, mutable Ruby object.
  -> join_literal(bytes, enc)
    return false if @name != nil || @frozen == true || @joined
    return false if @vm.literal_encoding(@bytes, @encoding) != enc || enc != RB_ENC_UTF8
    @bytes = @bytes + bytes
    @joined = true
    true

  -> string_result?
    @name == nil || @name == "<<" || @name == "+"

  # With an observer, validate before entering native code. Reject
  # effects (including warnings) that must happen on the first append.
  -> lengths(value, other, characters)
    return nil if !value.is_a?(RbString) || !@vm.wire_string?(value)
    text = value ## RbString
    return nil if text.frozen || text.native_storage != nil || text.chilled != nil
    if @bytes == nil
      return nil if !other.is_a?(RbString) || wvalue_bits(value) == wvalue_bits(other)
      chunk = other ## RbString
      return nil if chunk.encoding != text.encoding
      step = chunk.byte_size()
    else
      return nil if @encoding != text.encoding
      step = @bytes.size
    size = text.byte_size()
    # At most one append per trip. Both counts stay in boxed i48 range.
    return nil if size + step * RB_WIRE_BUDGET >= RB_WIRE_MAG
    return [0, size, step] if !characters
    enc = text.encoding
    if enc == RB_ENC_BINARY
      return [0, size, step, size, step]
    piece = @bytes == nil ? chunk.data : @bytes
    return [0, size, step, size, step] if enc.ascii_compatible?() && text.data.ascii?() && piece.ascii?()
    # Two broken strings can form one character at the join. Only
    # complete UTF-8 sequences have additive character counts here.
    return nil if enc != RB_ENC_UTF8 || !rb_valid_bytes?(text.data, enc) || !rb_valid_bytes?(piece, enc)
    chars = @bytes == nil ? chunk.char_length() : RbString.new(piece, enc).char_length()
    [0, size, step, text.char_length(), chars]

  # Tungsten's string repetition fills one buffer by doubling its
  # initialized prefix, without allocating intermediate strings.
  -> append_more(value, other, count, length)
    str = value ## RbString
    piece = (@bytes == nil ? other.data : @bytes) ## string
    bytes = count == 1 ? piece : piece * count
    if length == nil
      str.append_bytes(bytes)
    else
      str.append_measured(bytes, length)

  -> apply(value, other)
    vm = @vm ## RbVM
    if @name == nil
      if @joined
        return nil if @frozen == :chilled && vm.warnings["deprecated"] && vm.globals["$VERBOSE"] != nil
        return vm.literal_string(@bytes, @encoding, false, @site)
      return vm.literal_string(@bytes, @encoding, @frozen, @site)
    return nil if !value.is_a?(RbString) || !vm.wire_string?(value)
    str = value ## RbString
    case @name
    when "size", "length" then return str.char_length()
    when "bytesize", "empty?"
      size = str.byte_size()
      return @name == "bytesize" ? size : size == 0
    when "to_i"
      enc = str.encoding ## RbEncoding
      return nil if !enc.ascii_compatible?()
      return rb_read_integer(str.data, 10, false)
    if @bytes == nil
      return nil if !other.is_a?(RbString)
      right = other ## RbString
      return nil if right.encoding != str.encoding
      return RbString.new(str.data + right.data, str.encoding, false, nil) if @name == "+"
      bytes = right.data
    else
      return nil if @encoding != str.encoding
      bytes = @bytes
    # check_mut! can emit a warning through a user hook. Only consume
    # the chilled flag when the VM would unchill silently.
    return nil if str.frozen || str.native_storage != nil
    if str.chilled != nil
      return nil if vm.warnings["deprecated"] && vm.globals["$VERBOSE"] != nil
      str.chilled = nil
    str.append_bytes(bytes)

# Keep every boxed constant embedded in generated code reachable. Each
# entry and return from Ruby rechecks assumptions that can change without
# a method redefinition, including lexical constants and tracing.
+ RbWireNativeSites
  ro :objects, :readers, :strings, :compact

  -> new(@vm, @bc)
    @roots = []
    @constants = []
    @guards = []
    @negates = false
    @objects = 0
    @compact = 0
    @readers = 0
    @strings = 0
    @epoch = @vm.method_epoch

  -> used?
    @objects > 0 || @strings > 0 || @constants.size > 0

  -> valid?
    if @vm.method_epoch != @epoch
      return false if @negates && !boolean_negation?()
      i = 0
      while i < @guards.size
        return false if !@guards[i].valid?()
        i += 1
      @epoch = @vm.method_epoch
    return false if @objects > 0 && @vm.loader.extensions.has_allocators
    i = 0
    while i < @constants.size
      entry = @constants[i]
      return false if wvalue_bits(constant(entry[0])) != wvalue_bits(entry[1])
      i += 1
    true

  -> boolean_negation?
    @vm.c_true_class.lookup_method("!") == nil && @vm.c_false_class.lookup_method("!") == nil

  -> negate_empty(dst, reg)
    return nil if !boolean_negation?()
    @negates = true
    RbWireOp.new(:negate_empty, dst, reg)

  # Only use a direct lexical binding. Missing, inherited, deprecated
  # and autoloaded constants require ordinary Ruby lookup.
  -> constant(name)
    scope = @bc.def_env
    return nil if scope == nil
    owner = scope.cref == nil || scope.cref.size == 0 ? @vm.c_object : scope.cref.last
    return nil if owner.autoloads.has_key?(name) || owner.deprecated_constants.has_key?(name)
    owner.constants[name]

  -> class_literal(dst, name)
    klass = constant(name)
    return nil if !klass.is_a?(RbClass) || !klass.ordinary_allocator
    @constants.push([name, klass])
    RbWireOp.new(:class_literal, dst, -1, -1, klass)

  -> constructor(dst, receiver, klass, args)
    return nil if !klass.is_a?(RbClass) || !klass.ordinary_allocator || @vm.loader.extensions.has_allocators
    ctor = RbWireConstructor.resolve(@vm, klass, args[1])
    return nil if ctor == nil
    site = RbWireNewSite.new(@vm, klass, ctor, args[0], args[1], @bc.def_env)
    @objects += 1
    @compact += 1 if ctor.compact
    @guards.push(site)
    @roots.push(site)
    RbWireOp.new(:construct, dst, receiver, -1, site)

  -> reader(dst, receiver, ctor, name)
    key = ctor.reader(name)
    return nil if key == nil
    @roots.push(key)
    @readers += 1
    RbWireOp.new(:reader, dst, receiver, -1, key)

  -> text(dst, receiver, other, site)
    return nil if !site.valid?()
    @guards.push(site) if site.name != nil
    @strings += 1
    @roots.push(site)
    RbWireOp.new(:text, dst, receiver, other, site)
