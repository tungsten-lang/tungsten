# Struct and Data use fixed member slots, independent of Ruby instance
# variables. Subclasses inherit the layout and may override initialize.
+ RbRecords
  -> new(@vm, @names)
    @inspecting = {}
    @comparing = {}
    @hashing = {}
    @recursive_hash = false
    @vm.c_struct.includes.push(@vm.c_enumerable)
    ([@vm.c_struct, @vm.c_data]).each ->(base)
      (["initialize", "members", "==", "eql?", "hash", "to_h", "inspect", "to_s", "deconstruct", "deconstruct_keys"]).each ->(name)
        install(base, name)
    (["[]", "[]=", "each", "each_pair", "size", "length", "to_a", "values", "values_at", "dig", "select", "filter"]).each ->(name)
      install(@vm.c_struct, name)
    install(@vm.c_data, "with")

  -> install(owner, name)
    fn = ->(obj, args, kw, block)
      dispatch(obj, name, args, kw, block)
    owner.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)

  -> accessor(owner, key, setter)
    slot = "__field__" + key
    method = setter ? key + "=" : key
    fn = ->(obj, args, kw, block)
      if args.size != (setter ? 1 : 0)
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      if setter
        @vm.check_ivar_write(obj)
        obj.ivars[slot] = args[0]
      obj.ivars[slot]
    owner.methods[method] = RbMethod.new(method, setter ? [[:req, nil]] : [], nil, nil, owner, fn)

  -> define_class(base, args, kw, block, env, data = false)
    data = data || base == @vm.c_data
    cls = RbClass.new("", base)
    cls.name = "#<Class:0x" + (wvalue_bits(cls) & 0xffffffffffff).to_s(16) + ">"
    cls.is_data_class = data
    cls.struct_members = []
    name = nil
    i = 0
    if !data && args.size > 0 && !args[0].is_a?(RbSym)
      name = @names.validate(base, @vm.require_string(args[0], env).data) if args[0] != nil
      i = 1
    if kw.size > 0
      @vm.raise_exc("ArgumentError", "unknown keyword") if data || kw.size != 1 || !kw.has_key?("keyword_init")
      cls.keyword_init = rb_truthy?(kw["keyword_init"]) if kw["keyword_init"] != nil
    while i < args.size
      key = @names.string_name(args[i], env)
      @vm.raise_exc("ArgumentError", "duplicate member: " + key) if cls.struct_members.include?(key)
      @vm.raise_exc("ArgumentError", "invalid data member: " + key) if key.ends_with?("=")
      cls.struct_members.push(key)
      accessor(cls, key, false)
      accessor(cls, key, true) if !data
      i += 1
    meta = @vm.singleton_class_of(cls)
    install(meta, "members")
    install(meta, "keyword_init?") if !data
    @names.assign(base, name, cls, env.call_site) if name != nil
    if block != nil
      @vm.dispatch_builtin(cls, "class_eval", [], RB_EMPTY_KW, block, env)
    cls

  -> string_keywords(args, kw)
    merged = kw.dup()
    args[0].entries.each ->(entry)
      merged[@names.string_name(entry[0], @vm.top_env)] = entry[1]
    merged

  -> construct(cls, args, kw, block, env)
    obj = RbObject.new(cls)
    if cls.is_data_class && args.size == 1 && args[0].is_a?(RbHash) && args[0].keyword_args
      kw = string_keywords(args, kw)
      args = []
    if cls.is_data_class && args.size > 0
      if args.size > cls.struct_members.size || kw.size > 0
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      kw = {}
      i = 0
      while i < args.size
        kw[cls.struct_members[i]] = args[i]
        i += 1
      args = []
    @vm.call_method(obj, "initialize", args, kw, block, env)
    obj

  -> keyword_error(type, keys)
    plural = keys.size > 1 ? "s" : ""
    @vm.raise_exc("ArgumentError", type + " keyword" + plural + ": :" + keys.join(", :"))

  -> initialize_record(obj, args, kw)
    cls = obj.klass
    members = cls.struct_members
    @vm.check_ivar_write(obj)
    named = cls.is_data_class || cls.keyword_init == true || (cls.keyword_init == nil && kw.size > 0 && args.size == 0)
    if named
      if args.size == 1 && args[0].is_a?(RbHash) && !cls.is_data_class
        kw = {}
        args[0].entries.each ->(entry) kw[rb_to_s(entry[0])] = entry[1]
      elsif args.size > 0
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      missing = []
      unknown = []
      kw.each ->(key, value) unknown.push(key) if !members.include?(key)
      members.each ->(key) missing.push(key) if !kw.has_key?(key)
      keyword_error("missing", missing) if cls.is_data_class && missing.size > 0
      if unknown.size > 0
        keyword_error("unknown", unknown) if cls.is_data_class
        @vm.raise_exc("ArgumentError", "unknown keywords: " + unknown.join(", "))
      members.each ->(key) obj.ivars["__field__" + key] = kw[key]
    else
      return initialize_slots(obj, @vm.with_keyword_hash(args, kw))
    obj.frozen = true if cls.is_data_class
    nil

  -> initialize_slots(obj, args)
    @vm.check_ivar_write(obj)
    members = obj.klass.struct_members
    @vm.raise_exc("ArgumentError", "struct size differs") if args.size > members.size
    i = 0
    while i < members.size
      obj.ivars["__field__" + members[i]] = i < args.size ? args[i] : nil
      i += 1
    obj.frozen = true if obj.klass.is_data_class
    nil

  -> field(members, arg, soft = false)
    if arg.is_a?(RbString) || arg.is_a?(RbSym)
      key = rb_to_s(arg)
      return key if members.include?(key)
      return nil if soft
      @vm.raise_exc("NameError", "no member '" + key + "' in struct")
    idx = @vm.rb_to_int(arg, @vm.top_env)
    idx += members.size if idx < 0
    return members[idx] if idx >= 0 && idx < members.size
    return nil if soft
    direction = idx < 0 ? "small" : "large"
    @vm.raise_exc("IndexError", "offset " + rb_to_s(arg) + " too " + direction + " for struct(size:" + members.size.to_s + ")")

  -> values(obj)
    out = []
    obj.klass.struct_members.each ->(key) out.push(obj.ivars["__field__" + key])
    out

  -> equal(obj, other, strict)
    return false if !other.is_a?(RbObject) || other.klass != obj.klass
    return true if wvalue_bits(obj) == wvalue_bits(other)
    pair = wvalue_bits(obj).to_s + ":" + wvalue_bits(other).to_s
    return true if @comparing.has_key?(pair)
    @comparing[pair] = true
    begin
      rb_value_equal?(values(obj), values(other), strict, nil, @vm)
    ensure
      @comparing.delete(pair)

  -> inspect(obj)
    id = wvalue_bits(obj)
    cls = obj.klass
    prefix = cls.is_data_class ? "#<data" : "#<struct"
    prefix += " " + cls.name if !cls.name.starts_with?("#")
    if @inspecting.has_key?(id)
      prefix += " " + cls.name if cls.name.starts_with?("#") && cls.is_data_class
      return RbString.new(prefix + ":...>")
    @inspecting[id] = true
    begin
      parts = []
      cls.struct_members.each ->(key)
        label = rb_symbol_literal?(key) ? key : rb_inspect(RbString.new(key))
        parts.push(label + "=" + @vm.hash_inspect_item(obj.ivars["__field__" + key], @vm.top_env))
      RbString.new(prefix + (parts.size > 0 ? " " + parts.join(", ") : "") + ">")
    ensure
      @inspecting.delete(id)

  -> dispatch(obj, name, args, kw, block)
    cls = obj.is_a?(RbClass) ? obj : obj.klass
    members = cls.struct_members
    env = @vm.top_env
    if name == "deconstruct_keys" && args.size != 1
      @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 1)")
    if (name == "select" || name == "filter" || name == "each" || name == "each_pair") && args.size > 0
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    case name
    when "initialize" then return initialize_record(obj, args, kw)
    when "members" then return members.map ->(key) RbSym.new(key)
    when "keyword_init?" then return cls.keyword_init
    when "size", "length" then return members.size
    when "to_a", "values", "deconstruct" then return values(obj)
    when "==", "eql?" then return equal(obj, args[0], name == "eql?")
    when "inspect", "to_s" then return inspect(obj)
    when "hash"
      id = wvalue_bits(obj)
      @recursive_hash = false if @hashing.size == 0
      if @hashing.has_key?(id)
        @recursive_hash = true
        return 0
      @hashing[id] = true
      begin
        code = rb_hash_code([wvalue_bits(cls)] + values(obj), nil, @vm)
        return @recursive_hash ? rb_hash_code(wvalue_bits(cls)) : code
      ensure
        @hashing.delete(id)
    when "[]", "[]=", "dig"
      want = name == "[]=" ? 2 : 1
      if args.size < want || (name != "dig" && args.size > want)
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      key = field(members, args[0], name == "dig")
      return nil if key == nil
      slot = "__field__" + key
      if name == "[]="
        @vm.check_ivar_write(obj)
        obj.ivars[slot] = args[1]
      value = obj.ivars[slot]
      if name == "dig" && args.size > 1 && value != nil
        if !@vm.has_builtin_method?(value, "dig") && @vm.lookup_method_on(value, "dig") == nil
          @vm.raise_exc("TypeError", @vm.class_of(value).name + " does not have #dig method")
        return @vm.call_method(value, "dig", args.slice(1, args.size - 1), RB_EMPTY_KW, nil, env)
      return value
    when "values_at"
      args.each ->(arg) field(members, arg) if arg.is_a?(Integer)
      return @vm.call_method(values(obj), "values_at", args, RB_EMPTY_KW, nil, env)
    when "each", "each_pair", "filter", "select"
      if block == nil
        en = RbEnumerator.new(nil, obj, name)
        en.size_arg = members.size
        return en
      selecting = name == "select" || name == "filter"
      result = []
      members.each ->(key)
        val = obj.ivars["__field__" + key]
        arg = name == "each_pair" ? [RbSym.new(key), val] : val
        returned = @vm.call_proc(block, [arg])
        result.push(val) if selecting && rb_truthy?(returned)
      return selecting ? result : obj
    when "to_h", "deconstruct_keys"
      out = RbHash.new(@vm)
      if name == "deconstruct_keys" && args[0] != nil
        keys = args[0]
        @vm.raise_exc("TypeError", "expected Array or nil") if !keys.is_a?(Array)
        return out if keys.size > members.size
        pos = 0
        while pos < keys.size
          k = keys[pos]
          pos += 1
          if cls.is_data_class && !k.is_a?(RbString) && !k.is_a?(RbSym)
            if @vm.lookup_method_on(k, "to_str") == nil
              @vm.raise_exc("TypeError", rb_inspect(k) + " is not a symbol nor a string")
            str = @vm.call_method(k, "to_str", [], RB_EMPTY_KW, nil, env)
            if !str.is_a?(RbString)
              @vm.raise_exc("TypeError", "can't convert " + @vm.class_of(k).name + " into String")
            k = str
          key = field(members, k, true)
          break if key == nil
          out.set(k, obj.ivars["__field__" + key])
        return out
      members.each ->(key)
        val = obj.ivars["__field__" + key]
        sym = RbSym.new(key)
        if block == nil
          out.set(sym, val)
        else
          value = @vm.call_proc(block, [sym, val])
          pair = @vm.try_array(value, env)
          @vm.raise_exc("TypeError", "wrong element type " + @vm.class_of(value).name) if pair == nil
          @vm.raise_exc("ArgumentError", "element has wrong array length") if pair.size != 2
          out.set(pair[0], pair[1])
      return out
    when "with"
      if args.size == 1 && args[0].is_a?(RbHash) && args[0].keyword_args
        kw = string_keywords(args, kw)
        args = []
      @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 0)") if args.size > 0
      return obj if kw.size == 0
      fields = {}
      members.each ->(key) fields[key] = obj.ivars["__field__" + key]
      kw.each ->(key, value) fields[key] = value
      return construct(cls, [], fields, nil, env)
    nil
