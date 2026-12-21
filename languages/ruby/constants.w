# All constant writes, including autoload registrations, go through the same
# owner. The owner is distinct from the module used to start a lookup.
+ RbConstants
  -> new(@vm, @root)

  -> registered?(mod, name)
    mod.autoloads.has_key?(name) && @vm.loader.visible?(mod.autoloads[name])

  -> defined_here?(mod, name)
    mod.constants.has_key?(name) || registered?(mod, name)

  -> owner(mod, name, inherit = true, fallback = false)
    return mod if defined_here?(mod, name)
    return nil if !inherit
    chain = mod.ancestors()
    i = 0
    while i < chain.size
      candidate = chain[i]
      return candidate if defined_here?(candidate, name)
      i += 1
    if fallback && !mod.is_a?(RbClass)
      return owner(@root, name)
    nil

  -> name_error(mod, name, msg, original = nil)
    exc = RbException.new("NameError", msg, @vm.constants["NameError"])
    exc.ivars["__receiver__"] = mod
    exc.ivars["__name__"] = original == nil ? RbSym.new(name) : original
    raise RbSignal.new(:raise, nil, 0, exc)

  -> valid_name?(name)
    valid = name.size > 0
    i = 0
    while i < name.size
      b = name.byte_at(i)
      if b >= 128
        pair = rb_read_scalar(name, i, RB_ENC_UTF8)
        if pair[0] == nil || (i == 0 && !Codepoint.new(pair[0]).uppercase?())
          valid = false
          break
        i += pair[1]
      elsif (b >= 65 && b <= 90) || (i != 0 && ((b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95))
        i += 1
      else
        valid = false
        break
    valid

  -> validate(mod, name)
    name_error(mod, name, "wrong constant name " + name) if !valid_name?(name)
    name

  -> string_name(arg, env)
    return arg.name if arg.is_a?(RbSym)
    text = @vm.require_string(arg, env)
    return text.data if text.encoding == RB_ENC_UTF8 || text.data.ascii?()
    rb_transcode(@vm, text.data, text.encoding, RB_ENC_UTF8, RB_EMPTY_KW)

  -> identifier(mod, arg, env)
    validate(mod, string_name(arg, env))

  -> path(mod, name)
    mod == @root ? name : mod.name + "::" + name

  -> remember(mod, name, node)
    if node != nil
      file = node.filename == nil ? @vm.file_stack[@vm.file_stack.size - 1] : node.filename
      mod.locations[name] = [file, node.line]

  -> added(mod, name, node)
    if @vm.lookup_method_on(mod, "const_added") != nil
      @vm.call_at(node, mod, "const_added", [RbSym.new(name)], RB_EMPTY_KW, nil, @vm.top_env)

  -> assign(mod, name, value, node)
    @vm.raise_exc("FrozenError", "can't modify frozen module") if mod.frozen
    if mod.constants.has_key?(name)
      @vm.builtin_warning("already initialized constant " + path(mod, name), @vm.top_env)
    if mod.autoloads.has_key?(name) && !@vm.loader.defer_constant(mod, name)
      mod.autoloads.delete(name)
    mod.deprecated_constants.delete(name)
    if node != nil && (node.kind == :const_ref || node.kind == :const_path) && node.c != nil && !name.ascii?()
      mod.constant_encodings[name] = @vm.encodings.lookup(node.c)
    mod.constants[name] = value
    @vm.constants[name] = value if mod == @root
    remember(mod, name, node)
    if value.is_a?(RbModule) && value != mod && value.attached == nil
      permanent = !mod.temporary && !mod.name.starts_with?("#<")
      anonymous = value.name.starts_with?("#<") && value.name.ends_with?(">")
      if !permanent && value.name == path(mod, name)
        value.temporary = true
        value.naming_parent = mod
        value.naming_key = name
      elsif anonymous || (permanent && (value.temporary || value.name.starts_with?("#<")))
        value.naming_parent = permanent ? nil : mod
        value.naming_key = name
        rename(value, path(mod, name), !permanent)
      elsif value.temporary && value.naming_parent == nil
        value.naming_parent = mod
        value.naming_key = name
    added(mod, name, node)
    value

  -> anonymous_name(mod)
    kind = mod.is_a?(RbClass) ? "Class" : "Module"
    "#<" + kind + ":0x" + (wvalue_bits(mod) & 0xffffffffffff).to_s(16) + ">"

  -> rename(mod, name, temporary, clearing = false, seen = nil)
    seen = {} if seen == nil
    identity = wvalue_bits(mod) ## int
    return nil if seen.has_key?(identity)
    seen[identity] = true
    previous = mod.name + "::"
    mod.name = name
    mod.temporary = temporary
    mod.constants.each ->(key, member)
      if member.is_a?(RbModule) && member != mod
        if member.name == previous + key || (member.naming_parent == mod && member.naming_key == key)
          member.naming_parent = temporary ? mod : nil
          member.naming_key = key
          updated = clearing ? anonymous_name(member) : name + "::" + key
          rename(member, updated, temporary, clearing, seen)

  -> set_temporary(mod, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    if !mod.temporary && !mod.name.starts_with?("#<")
      @vm.raise_exc("RuntimeError", "can't change permanent name")
    if args[0] == nil
      mod.naming_parent = nil
      rename(mod, anonymous_name(mod), true, true)
      return mod
    name = @vm.require_string(args[0], env).data
    @vm.raise_exc("ArgumentError", "empty class/module name") if name.size == 0
    body = name.starts_with?("::") ? name.slice(2, name.size - 2) : name
    valid = body.size > 0 && !body.ends_with?("::") && !body.include?("::::")
    body.split("::").each ->(part) valid = false if !valid_name?(part)
    if valid
      @vm.raise_exc("ArgumentError", "the temporary name must not be a constant path to avoid confusion")
    rename(mod, name, true)
    mod

  # Literal A::X skips constants on Object itself, but modules included
  # by Object are still in A's ancestor chain. Reflection uses owner().
  -> qualified_owner(mod, name)
    found = owner(mod, name)
    if found == @root && mod != @root
      past_root = false
      mod.ancestors().each ->(candidate)
        return candidate if past_root && defined_here?(candidate, name)
        past_root = true if candidate == @root
      return nil
    found

  -> private_error(found, name)
    name_error(found, name, "private constant " + path(found, name) + " referenced")

  -> uninitialized(mod, name, env)
    label = ""
    if mod != @root
      value = @vm.call_method(mod, "name", [], RB_EMPTY_KW, nil, env)
      value = @vm.call_method(mod, "inspect", [], RB_EMPTY_KW, nil, env) if value == nil
      label = rb_to_s(value) + "::"
    name_error(mod, name, "uninitialized constant " + label + name)

  -> missing(mod, name, env, hidden = nil)
    hook = @vm.lookup_method_on(mod, "const_missing")
    if hook != nil && hook.builtin_name != "const_missing"
      return @vm.call_method(mod, "const_missing", [RbSym.new(name)], RB_EMPTY_KW, nil, env)
    private_error(hidden, name) if hidden != nil
    uninitialized(mod, name, env)

  -> load(mod, name)
    return nil if !registered?(mod, name)
    file = mod.autoloads[name]
    @vm.call_method(@vm.main_obj, "require", [RbString.new(file)], RB_EMPTY_KW, nil, @vm.top_env)
    if mod.autoloads[name] == file
      mod.autoloads.delete(name)
      if !mod.constants.has_key?(name) && @vm.globals["$VERBOSE"] == true
        @vm.builtin_warning("Expected " + file + " to define " + path(mod, name) + " but it didn't", @vm.top_env)

  -> get(mod, name, env, inherit = true, qualified = false, fallback = false)
    found = qualified ? qualified_owner(mod, name) : owner(mod, name, inherit, fallback)
    return missing(mod, name, env) if found == nil
    if qualified && found.private_constants.has_key?(name)
      return missing(mod, name, env, found)
    if registered?(found, name)
      load(found, name)
      return get(mod, name, env, inherit, qualified, fallback)
    @vm.deprecated_constant(found, name, env) if found.deprecated_constants.has_key?(name)
    found.constants[name]

  # A speculative rescue must not fire autoload, const_missing or a
  # deprecation warning. A quiet miss repeats ordinary lookup in Ruby.
  -> lexical(name, env, quiet = false)
    origin = @root
    if env.cref != nil && env.cref.size > 0
      origin = env.cref[env.cref.size - 1]
      i = env.cref.size - 1
      while i >= 0
        mod = env.cref[i]
        if i != 0 || mod != @root || origin == @root
          if registered?(mod, name)
            return nil if quiet
            load(mod, name)
            return lexical(name, env)
          if mod.constants.has_key?(name)
            return nil if quiet && mod.deprecated_constants.has_key?(name)
            @vm.deprecated_constant(mod, name, env) if mod.deprecated_constants.has_key?(name)
            return mod.constants[name]
        i -= 1
      if origin != @root
        found = owner(origin, name)
        if found != nil && registered?(found, name)
          return nil if quiet
          load(found, name)
          return lexical(name, env)
        return nil if quiet && found != nil && found.deprecated_constants.has_key?(name)
        return get(found, name, env) if found != nil
        return nil if quiet && origin.is_a?(RbClass)
        return missing(origin, name, env) if origin.is_a?(RbClass)
    found = owner(@root, name)
    if quiet
      return nil if found == nil || registered?(found, name) || found.deprecated_constants.has_key?(name)
      return found.constants[name]
    return get(@root, name, env) if found != nil
    missing(origin, name, env)

  -> query(mod, op, args, env)
    if args.size == 0 || args.size > 2
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    inherit = args.size == 1 || rb_truthy?(args[1])
    raw = args[0]
    name = string_name(raw, env)
    return validate(mod, name) if name.size == 0 || name.ends_with?("::") || (raw.is_a?(RbSym) && name.index("::") != nil)
    if name.starts_with?("::")
      mod = @root
      name = name.slice(2, name.size - 2)
    parts = name.split("::")
    i = 0
    while i < parts.size
      key = validate(mod, parts[i])
      last = i == parts.size - 1
      found = owner(mod, key, inherit, i == 0)
      if last
        return found != nil if op == "const_defined?"
        if op == "const_source_location"
          return nil if found == nil && !mod.locations.has_key?(key)
          loc = found == nil ? mod.locations[key] : @vm.loader.location(found, key)
          return [] if loc == nil
          return [RbString.new(loc[0]), loc[1]]
      if found == nil && op != "const_get"
        return op == "const_defined?" ? false : nil
      value = get(mod, key, env, inherit, false, i == 0)
      return value if last
      @vm.raise_exc("TypeError", key + " does not refer to class/module") if !value.is_a?(RbModule)
      mod = value
      i += 1

  -> dispatch(mod, op, args, env)
    if op == "const_defined?" || op == "const_get" || op == "const_source_location"
      return query(mod, op, args, env)
    if op == "private_constant" || op == "public_constant" || op == "deprecate_constant"
      args.each ->(arg)
        key = identifier(mod, arg, env)
        name_error(mod, key, "constant " + path(mod, key) + " not defined") if !defined_here?(mod, key)
        if op == "deprecate_constant"
          mod.deprecated_constants[key] = true
        elsif op == "private_constant"
          mod.private_constants[key] = true
        else
          mod.private_constants.delete(key)
      return mod
    count = op == "const_set" || op == "autoload" ? 2 : 1
    if args.size != count && !(op == "autoload?" && args.size == 2)
      @vm.raise_exc("ArgumentError", "wrong number of arguments")
    name = identifier(mod, args[0], env)
    case op
    when "const_set"
      return assign(mod, name, args[1], env.call_site)
    when "remove_const"
      if !defined_here?(mod, name)
        name_error(mod, name, "constant " + path(mod, name) + " not defined")
      old = mod.constants[name]
      @vm.deprecated_constant(mod, name, env) if mod.deprecated_constants.has_key?(name)
      mod.deprecated_constants.delete(name)
      mod.constants.delete(name)
      mod.autoloads.delete(name)
      mod.locations.delete(name)
      mod.constant_encodings.delete(name)
      mod.private_constants.delete(name)
      @vm.constants.delete(name) if mod == @root
      return old
    when "autoload?"
      target = owner(mod, name, args.size == 1 || rb_truthy?(args[1]))
      return nil if target == nil || !registered?(target, name)
      return RbString.new(target.autoloads[name], RB_ENC_UTF8, true)
    when "autoload"
      file = args[1]
      if !file.is_a?(RbString) && @vm.lookup_method_on(file, "to_path") != nil
        file = @vm.call_method(file, "to_path", [], RB_EMPTY_KW, nil, env)
      feature = @vm.require_string(file, env).data
      @vm.raise_exc("ArgumentError", "empty file name") if feature.size == 0
      if !mod.constants.has_key?(name)
        @vm.raise_exc("FrozenError", "can't modify frozen module") if mod.frozen
        mod.autoloads[name] = feature
        remember(mod, name, env.call_site)
        added(mod, name, env.call_site)
      return nil
