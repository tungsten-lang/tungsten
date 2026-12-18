# [] and values_at follow Array slicing rules, except a negative index can
# only access a capture. The offset methods reject negative indices outright.
+ RbMatchMethods
  -> new(@vm, @arrays, @symbols)

  -> index(match, key, env)
    if key.is_a?(RbString) || key.is_a?(RbSym)
      name = rb_to_s(key)
      pos = match.regexp.capture_index(name, match.md)
      if pos == nil
        @vm.raise_exc("IndexError", "undefined group name reference: " + name)
      return pos
    @vm.rb_to_int(key, env)

  -> group(match, key, env)
    idx = index(match, key, env)
    return nil if idx <= -match.md.size || idx >= match.md.size
    match.get_group(idx)

  -> named(match, symbols, keys)
    h = RbHash.new(@vm)
    names = match.regexp.named_groups
    if keys == nil
      names.each ->(name, i)
        key = symbols ? @symbols.intern(name) : RbString.new(name)
        h.set(key, match.get_group(name))
    else
      if !keys.is_a?(Array)
        @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(keys).name + " (expected Array)")
      return h if keys.size > names.size
      i = 0
      while i < keys.size
        sym = keys[i]
        if !sym.is_a?(RbSym)
          @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(sym).name + " (expected Symbol)")
        break if !names.has_key?(sym.name)
        h.set(sym, match.get_group(sym.name))
        i += 1
    h

  -> dispatch(match, name, args, kw, env)
    case name
    when "[]"
      if args.size == 1 && !args[0].is_a?(RbRange)
        return [true, group(match, args[0], env)]
      return [true, @arrays.slice(match.to_a(), args, false, env)]
    when "values_at"
      indexes = []
      args.each ->(key)
        if key.is_a?(RbRange)
          indexes.push(key)
        else
          idx = index(match, key, env)
          indexes.push(idx == -match.md.size ? match.md.size : idx)
      return [true, @arrays.values(match.to_a(), name, indexes, nil, env)]
    when "regexp" then return [true, match.regexp]
    when "string" then return [true, match.snapshot()]
    when "length", "size" then return [true, match.md.size]
    when "to_s" then return [true, match.get_group(0)]
    when "captures", "deconstruct" then return [true, match.captures()]
    when "named_captures" then return [true, named(match, rb_truthy?(kw["symbolize_names"]), nil)]
    when "deconstruct_keys"
      if args.size != 1
        @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 1)")
      return [true, named(match, true, args[0])]
    when "names"
      out = []
      match.regexp.named_groups.each ->(k, v) out.push(RbString.new(k))
      return [true, out]
    when "begin", "end", "offset", "bytebegin", "byteend", "byteoffset", "match", "match_length"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      idx = index(match, args[0], env)
      if idx < 0 || idx >= match.md.size
        @vm.raise_exc("IndexError", "index " + idx.to_s + " out of matches")
      return [true, match.get_group(idx)] if name == "match"
      left = match.begin_pos(idx)
      right = match.end_pos(idx)
      return [true, left == nil ? nil : right - left] if name == "match_length"
      if name.starts_with?("byte")
        left = match.byte_pos(left)
        right = match.byte_pos(right)
      return [true, left] if name.ends_with?("begin")
      return [true, right] if name.ends_with?("end")
      return [true, [left, right]]
    when "pre_match" then return [true, match.pre_match()]
    when "post_match" then return [true, match.post_match()]
    when "to_a" then return [true, match.to_a()]
    when "dup", "clone"
      copy = match.copy()
      @vm.ivars_for(match).each ->(k, val) @vm.write_ivar(copy, k, val)
      return [true, copy]
    else
      return [false, nil]
