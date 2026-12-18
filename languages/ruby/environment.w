# ENV reads the live process environment. Iterators snapshot the keys so
# the guest can change or remove variables while a block is executing.
RB_ENV_EACH = "each each_pair each_key each_value delete_if keep_if select filter reject select! filter! reject!".split(" ")
RB_ENV_METHODS = RB_ENV_EACH + '[] []= store fetch delete key? has_key? include? member? value? has_value? assoc rassoc key size length empty? keys values to_s inspect to_a to_h to_hash slice except invert shift clear clone dup rehash update merge! replace values_at'.split(" ")

+ RbEnvironment
  -> new(@vm, @obj, @encodings)
    @vm.singleton_class_of(@obj).includes.push(@vm.c_enumerable)

  -> string(value)
    return nil if value == nil
    enc = @encodings.internal
    enc = @encodings.lookup("locale") if enc == nil
    RbString.new(value, enc, true)

  -> text(value, env)
    str = @vm.require_string(value, env)
    @vm.raise_exc("ArgumentError", "bad environment variable: contains null byte") if str.data.index("\0") != nil
    str.data

  -> read(name)
    return nil if name.size == 0 || name.include?("=")
    Env.get(name, nil)

  -> snapshot
    hash = RbHash.new(@vm)
    Env.each ->(k, v)
      hash.set(string(k), string(v))
    hash

  -> store(key, value, env)
    name = text(key, env)
    if value == nil
      Env.delete(name) if name.size > 0 && !name.include?("=")
    else
      data = text(value, env)
      if name.size == 0 || name.include?("=")
        @vm.raise_exc("Errno::EINVAL", "Invalid argument - setenv(" + name + ")")
      Env.set(name, data)
    value

  -> lookup(op, args, block, env)
    key = args[0]
    name = text(key, env)
    raw = read(name)
    if op == "fetch" && block != nil && args.size > 1
      @vm.builtin_warning("block supersedes default value argument", env)
    case op
    when '[]' then return string(raw)
    when "assoc" then return raw == nil ? nil : [string(name), string(raw)]
    when "delete", "fetch"
      if raw != nil
        Env.delete(name) if op == "delete"
        return string(raw)
      return @vm.call_proc(block, [key]) if block != nil
      return nil if op == "delete"
      return args[1] if args.size > 1
      @vm.missing_key(@obj, key)
    else
      return raw != nil

  -> update(op, args, block, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if op == "replace" && args.size != 1
    old = op == "replace" ? Env.keys() : []
    keep = {}
    args.each ->(arg)
      table = arg == @obj ? snapshot() : @vm.require_hash(arg, env)
      table.entries.each ->(pair)
        key = @vm.require_string(pair[0], env)
        value = pair[1]
        if block != nil && op != "replace"
          prev = read(key.data)
          value = @vm.call_proc(block, [key, string(prev), value]) if prev != nil
        store(key, value, env)
        keep[key.data] = true if op == "replace"
    old.each ->(key) Env.delete(key) if !keep.has_key?(key)
    @obj

  -> iterate(op, block)
    return RbEnumerator.new(nil, @obj, op) if block == nil
    selecting = op == "select" || op == "filter" || op == "reject"
    reject = op == "reject" || op == "reject!" || op == "delete_if"
    changed = false
    output = RbHash.new(@vm)
    pairs = snapshot().entries
    i = 0
    while i < pairs.size
      pair = pairs[i]
      i += 1
      if op.starts_with?("each")
        item = op == "each_key" ? pair[0] : (op == "each_value" ? pair[1] : pair)
        @vm.call_proc(block, [item])
      else
        keep = rb_truthy?(@vm.call_proc(block, pair)) != reject
        if selecting
          output.set(pair[0], pair[1]) if keep
        elsif !keep
          Env.delete(pair[0].data)
          changed = true
    return output if selecting
    op.ends_with?("!") && !changed ? nil : @obj

  -> dispatch(op, args, kw, block, env)
    return iterate(op, block) if RB_ENV_EACH.include?(op)
    case op
    when "clone", "dup"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 0 || kw.size > 0
      @vm.raise_exc("TypeError", "Cannot " + op + " ENV, use ENV.to_h to get a copy of ENV as a hash")
    when "to_s" then return RbString.new("ENV", RB_ENC_ASCII)
    when "size", "length" then return Env.size()
    when "empty?" then return Env.empty?()
    when "rehash" then return nil
    when "clear"
      Env.keys().each ->(k) Env.delete(k)
      return @obj
    when "shift"
      names = Env.keys()
      return nil if names.size == 0
      name = names[0]
      old = Env.get(name)
      Env.delete(name)
      return [string(name), string(old)]
    when "update", "replace", "merge!"
      return update(op, @vm.with_keyword_hash(args, kw), block, env)
    when '[]=', "store"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
      return store(args[0], args[1], env)
    when '[]', "fetch", "delete", "assoc", "key?", "has_key?", "include?", "member?"
      if args.size < 1 || args.size > (op == "fetch" ? 2 : 1)
        @vm.raise_exc("ArgumentError", "wrong number of arguments")
      return lookup(op, args, block, env)
    when "slice", "values_at"
      selected = RbHash.new(@vm)
      list = []
      args.each ->(key)
        raw = read(text(key, env))
        if op == "slice"
          selected.set(key, string(raw)) if raw != nil
        else
          list.push(string(raw))
      return op == "slice" ? selected : list
    when "rassoc", "value?", "has_value?", "key"
      value = args[0]
      if op != "key" && !value.is_a?(RbString) && @vm.lookup_method_on(value, "to_str") == nil
        return nil
      args = [@vm.require_string(value, env)]
    @vm.call_method(snapshot(), op, args, kw, block, env)
