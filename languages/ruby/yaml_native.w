# Psych's Ruby visitors handle tags, object construction, aliases and
# safe loading. This bridge only converts libyaml events and UTF-8 bytes.
# libyaml 0.2, LP64: parser 480 bytes, emitter 432, event 104. Pointers
# to input and output buffers are confined to one synchronous operation.
+ RbYAML
  -> new(@vm)
    @functions = {}
    @handle = nil

  -> install
    paths = []
    on macos
      paths = ["/opt/homebrew/opt/libyaml/lib/libyaml-0.2.dylib", "/usr/local/opt/libyaml/lib/libyaml-0.2.dylib", "libyaml-0.2.dylib"]
    on linux
      paths = ["libyaml-0.so.2"]
    paths.each ->(file)
      @handle = ccall("w_dlopen", file) if @handle == nil || @handle == 0
    @vm.raise_exc("LoadError", "Psych requires libyaml 0.2") if @handle == nil || @handle == 0
    functions = "get_version parser_initialize parser_set_input_string parser_set_encoding parser_parse parser_delete event_delete " +
                "emitter_initialize emitter_set_output_string emitter_set_unicode emitter_set_indent emitter_set_width " +
                "emitter_set_canonical emitter_emit emitter_delete stream_start_event_initialize stream_end_event_initialize " +
                "document_start_event_initialize document_end_event_initialize alias_event_initialize scalar_event_initialize " +
                "sequence_start_event_initialize sequence_end_event_initialize mapping_start_event_initialize mapping_end_event_initialize"
    functions.split(" ").each ->(name)
      fp = ccall("w_dlsym", @handle, "yaml_" + name)
      @vm.raise_exc("LoadError", "libyaml missing yaml_" + name) if fp == nil || fp == 0
      @functions[name] = fp
    version = ByteArray.new(12)
    ptr = ossl_ptr(version)
    ossl_c3(@functions["get_version"], ptr, ptr + 4, ptr + 8)
    parts = [ossl_ld32(ptr, 0), ossl_ld32(ptr, 4), ossl_ld32(ptr, 8)]
    version.size
    @vm.raise_exc("LoadError", "unsupported libyaml ABI") if parts[0] != 0 || parts[1] != 2
    mod = RbModule.new("YamlNative")
    mod.constants["VERSION"] = parts
    owner = @vm.singleton_class_of(mod)
    reader = ->(recv, args, kw, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
      parse(@vm.require_string(args[0], @vm.top_env).data, number(args[1], 0, 3))
    owner.methods["parse"] = RbMethod.new("parse", [[:splat, nil]], nil, nil, owner, reader)
    writer = ->(recv, args, kw, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 4
      emit(args[0], number(args[1], 0, 100), number(args[2], -1, 2147483647), flag(args[3]))
    owner.methods["emit"] = RbMethod.new("emit", [[:splat, nil]], nil, nil, owner, writer)
    mod

  -> number(arg, low, high)
    @vm.raise_exc("ArgumentError", "invalid YAML event parameter") if !arg.is_a?(Integer) || arg < low || arg > high
    arg

  -> flag(value)
    rb_truthy?(value) ? 1 : 0

  -> string(ptr, length = nil)
    return nil if ptr == 0
    if length == nil
      length = 0
      while ossl_ld8(ptr, length) != 0
        length += 1
    return RbString.new("") if length == 0
    bits = rb_pages_read(ptr, 0, length)
    @vm.raise_exc("NoMemoryError", "cannot allocate YAML string") if bits == 0
    RbString.new(wvalue_from_bits(bits), RB_ENC_UTF8)

  -> unpack_event(ptr, kind)
    case kind
    when 1 then return [ossl_ld32(ptr, 8)]
    when 3
      ver = ossl_ld64(ptr, 8)
      version = ver == 0 ? [] : [ossl_ld32(ver, 0), ossl_ld32(ver, 4)]
      tags = []
      tag = ossl_ld64(ptr, 16)
      while tag < ossl_ld64(ptr, 24)
        tags.push([string(ossl_ld64(tag, 0)), string(ossl_ld64(tag, 8))])
        tag += 16
      return [version, tags, ossl_ld32(ptr, 32) != 0]
    when 4 then return [ossl_ld32(ptr, 8) != 0]
    when 5 then return [string(ossl_ld64(ptr, 8))]
    when 6
      value = string(ossl_ld64(ptr, 24), ossl_ld64(ptr, 32))
      return [value, string(ossl_ld64(ptr, 8)), string(ossl_ld64(ptr, 16)), ossl_ld32(ptr, 40) != 0, ossl_ld32(ptr, 44) != 0, ossl_ld32(ptr, 48)]
    when 7, 9
      return [string(ossl_ld64(ptr, 8)), string(ossl_ld64(ptr, 16)), ossl_ld32(ptr, 24) != 0, ossl_ld32(ptr, 28)]
    else
      return []

  -> parse(source, encoding)
    input = ossl_in(source)
    state = ByteArray.new(480)
    event = ByteArray.new(104)
    parser = ossl_ptr(state)
    ptr = ossl_ptr(event)
    @vm.raise_exc("NoMemoryError", "cannot allocate YAML parser") if ossl_c1(@functions["parser_initialize"], parser) == 0
    events = []
    error = nil
    begin
      ossl_c3(@functions["parser_set_input_string"], parser, ossl_ptr(input), input.size)
      ossl_c2(@functions["parser_set_encoding"], parser, encoding) if encoding != 0
      while true
        if ossl_c2(@functions["parser_parse"], parser, ptr) == 0
          problem = string(ossl_ld64(parser, 8))
          context = string(ossl_ld64(parser, 56))
          error = [ossl_ld64(parser, 40) + 1, ossl_ld64(parser, 48) + 1, ossl_ld64(parser, 16), problem, context]
          break
        kind = ossl_ld32(ptr, 0)
        begin
          location = [ossl_ld64(ptr, 64), ossl_ld64(ptr, 72), ossl_ld64(ptr, 88), ossl_ld64(ptr, 96)]
          events.push([kind, unpack_event(ptr, kind), location, ossl_ld64(ptr, 80)])
        ensure
          ossl_c1(@functions["event_delete"], ptr)
        break if kind == 2
    ensure
      ossl_c1(@functions["parser_delete"], parser)
      state.size
      input.size
      event.size
    return [events, error]

  -> tuple(value, length)
    if !value.is_a?(Array) || value.size != length
      @vm.raise_exc("ArgumentError", "invalid YAML event")
    value

  -> pin(value, buffers)
    return 0 if value == nil
    data = @vm.require_string(value, @vm.top_env).data
    @vm.raise_exc("ArgumentError", "invalid YAML identifier") if data.include?(rb_byte_string(0))
    buffer = ossl_cstr_new(data)
    buffers.push(buffer)
    ossl_ptr(buffer)

  -> document(ptr, args)
    tuple(args, 3)
    version = ByteArray.new(8)
    ver = 0
    if args[0] != nil && args[0] != []
      pair = tuple(args[0], 2)
      ver = ossl_ptr(version)
      ossl_st32(ver, 0, number(pair[0], 0, 255))
      ossl_st32(ver, 4, number(pair[1], 0, 255))
    tags = args[1] == nil ? [] : args[1]
    @vm.raise_exc("TypeError", "expected YAML tag directives") if !tags.is_a?(Array)
    buffers = []
    directives = ByteArray.new(tags.size * 16)
    start = tags.empty?() ? 0 : ossl_ptr(directives)
    i = 0
    while i < tags.size
      pair = tuple(tags[i], 2)
      @vm.raise_exc("ArgumentError", "invalid tag directive") if pair[0] == nil || pair[1] == nil
      ossl_st64(start, i * 16, pin(pair[0], buffers))
      ossl_st64(start, i * 16 + 8, pin(pair[1], buffers))
      i += 1
    ok = ossl_c5(@functions["document_start_event_initialize"], ptr, ver, start, start + directives.size, flag(args[2]))
    buffers.size
    directives.size
    version.size
    ok

  -> pack_event(ptr, item)
    tuple(item, 2)
    kind = number(item[0], 1, 10)
    args = item[1]
    buffers = []
    case kind
    when 1
      tuple(args, 1)
      return ossl_c2(@functions["stream_start_event_initialize"], ptr, number(args[0], 0, 3))
    when 2 then return ossl_c1(@functions["stream_end_event_initialize"], ptr)
    when 3 then return document(ptr, args)
    when 4
      tuple(args, 1)
      return ossl_c2(@functions["document_end_event_initialize"], ptr, flag(args[0]))
    when 5
      tuple(args, 1)
      @vm.raise_exc("ArgumentError", "missing YAML alias") if args[0] == nil
      ok = ossl_c2(@functions["alias_event_initialize"], ptr, pin(args[0], buffers))
    when 6
      tuple(args, 6)
      data = @vm.require_string(args[0], @vm.top_env).data
      @vm.raise_exc("RangeError", "YAML scalar too large") if data.size > 2147483647
      value = ossl_cstr_new(data)
      anchor = pin(args[1], buffers)
      tag = pin(args[2], buffers)
      plain = flag(args[3])
      quoted = flag(args[4])
      @vm.raise_exc("ArgumentError", "missing YAML tag") if tag == 0 && plain == 0 && quoted == 0
      ok = ossl_c8(@functions["scalar_event_initialize"], ptr, anchor, tag, ossl_ptr(value), data.size, plain, quoted, number(args[5], 0, 5))
      value.size
    when 7, 9
      tuple(args, 4)
      anchor = pin(args[0], buffers)
      tag = pin(args[1], buffers)
      implicit = flag(args[2])
      @vm.raise_exc("ArgumentError", "missing YAML tag") if tag == 0 && implicit == 0
      key = kind == 7 ? "sequence_start_event_initialize" : "mapping_start_event_initialize"
      ok = ossl_c5(@functions[key], ptr, anchor, tag, implicit, number(args[3], 0, 2))
    when 8 then return ossl_c1(@functions["sequence_end_event_initialize"], ptr)
    when 10 then return ossl_c1(@functions["mapping_end_event_initialize"], ptr)
    buffers.size
    ok

  -> emit(events, indent, width, canonical)
    @vm.raise_exc("TypeError", "expected YAML events") if !events.is_a?(Array)
    capacity = 4096
    while true
      state = ByteArray.new(432)
      event = ByteArray.new(104)
      written = ByteArray.new(8)
      output = ByteArray.new(capacity)
      emitter = ossl_ptr(state)
      ptr = ossl_ptr(event)
      @vm.raise_exc("NoMemoryError", "cannot allocate YAML emitter") if ossl_c1(@functions["emitter_initialize"], emitter) == 0
      begin
        ossl_c4(@functions["emitter_set_output_string"], emitter, ossl_ptr(output), capacity, ossl_ptr(written))
        ossl_c2(@functions["emitter_set_unicode"], emitter, 1)
        ossl_c2(@functions["emitter_set_indent"], emitter, indent)
        ossl_c2(@functions["emitter_set_width"], emitter, width)
        ossl_c2(@functions["emitter_set_canonical"], emitter, canonical)
        i = 0
        while i < events.size
          @vm.raise_exc("ArgumentError", "invalid YAML event") if pack_event(ptr, events[i]) == 0
          # yaml_emitter_emit takes ownership even when the write fails.
          if ossl_c2(@functions["emitter_emit"], emitter, ptr) == 0
            break if ossl_ld32(emitter, 0) == 6 && ossl_ld64(ossl_ptr(written), 0) == capacity
            @vm.raise_exc("RuntimeError", "YAML emitter error: " + ossl_read_cstr(ossl_ld64(emitter, 8)))
          i += 1
        if i == events.size
          return string(ossl_ptr(output), ossl_ld64(ossl_ptr(written), 0))
      ensure
        ossl_c1(@functions["emitter_delete"], emitter)
        state.size
        event.size
        written.size
        output.size
      capacity *= 2
      @vm.raise_exc("RangeError", "YAML output too large") if capacity > 2147483647
