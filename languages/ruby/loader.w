# Kernel.load searches for an exact file. Kernel.require searches source
# files before native extensions across the entire load path, and publishes
# the selected path only after evaluation succeeds.
+ RbLoader
  ro :extensions

  -> new(@vm, @files, @extension)
    @pending = {}
    @extensions = RbExtensions.new(@vm)
    @aliases = {}

  -> missing(path)
    exc = RbException.new("LoadError", "cannot load such file -- " + path, @vm.constants["LoadError"])
    exc.ivars["@path"] = RbString.new(path)
    raise RbSignal.new(:raise, nil, 0, exc)

  -> relative(name, env)
    site = env.call_site
    file = site != nil && site.filename != nil ? site.filename : @vm.file_stack.last
    if file == "(eval)" || file == "-e" || file.starts_with?("(eval at ")
      @vm.raise_exc("LoadError", "cannot infer basepath")
    file = @vm.source_path(file)
    real = env.real_path != nil && !env.eval_source ? env.real_path : File.realpath(file)
    file = real == nil ? File.expand_path(file) : real
    slash = file.rindex("/")
    base = slash == 0 ? "/" : file.slice(0, slash)
    File.expand_path(name, base)

  -> roots(name, load)
    if name.starts_with?("/") || name.starts_with?("./") || name.starts_with?("../") || name.starts_with?("~/")
      return [File.expand_path(".")]
    dirs = []
    @vm.load_path.each ->(entry)
      dir = File.expand_path(@files.path_string(entry, @vm.top_env).data)
      real = File.realpath(dir)
      dirs.push(real == nil ? dir : real)
    dirs.push(File.expand_path(".")) if load
    dirs

  -> load(name, wrap)
    dirs = roots(name, true)
    i = 0
    while i < dirs.size
      path = File.expand_path(name, dirs[i])
      if File.file?(path)
        @vm.eval_file(path, false, wrap)
        return true
      i += 1
    missing(name)

  -> scope(wrap)
    target = @vm.c_object
    receiver = @vm.main_obj
    scopes = [target]
    if rb_truthy?(wrap)
      target = wrap.is_a?(RbModule) ? wrap : RbModule.new("")
      if !wrap.is_a?(RbModule)
        target.module_class = @vm.c_module
        target.name = "#<Module:0x" + (wvalue_bits(target) & 0xffffffffffff).to_s(16) + ">"
      scopes.push(target)
      receiver = RbObject.new(@vm.c_object)
      receiver.ivars = @vm.main_obj.ivars.dup()
      sc = @vm.singleton_class_of(receiver)
      @vm.singleton_class_of(@vm.main_obj).copy_into(sc)
      sc.includes.unshift(target)
    frame = RbEnv.new(nil, receiver, nil, 0, scopes, target)
    frame.visibility[0] = "private"
    frame

  -> loaded?(path)
    i = 0
    features = @vm.loaded_features
    while i < features.size
      entry = features[i]
      return true if entry.is_a?(RbString) && entry.data == path
      i += 1
    false

  -> candidates(name)
    if name.ends_with?(".rb") || name.ends_with?(@extension)
      files = [name]
    elsif name.ends_with?(".so")
      files = [name.slice(0, name.size - 3) + @extension]
    else
      files = [name + ".rb", name + @extension]
    files

  -> resolve_feature_path(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
    name = @files.path_string(args[0], env).data
    dirs = roots(name, false)
    files = candidates(name)
    i = 0
    while i < files.size
      j = 0
      while j < dirs.size
        path = File.expand_path(files[i], dirs[j])
        if File.file?(path)
          return [RbSym.new(path.ends_with?(".rb") ? "rb" : "so"), RbString.new(path)]
        j += 1
      i += 1
    nil

  -> require(name)
    dirs = roots(name, false)
    files = candidates(name)
    k = 0
    while k < files.size
      file = files[k]
      return false if loaded?(file)
      found = nil
      i = 0
      while i < dirs.size
        path = File.expand_path(file, dirs[i])
        return false if loaded?(path)
        if found == nil && File.file?(path)
          found = path
        i += 1
      if found != nil
        return evaluate(found)
      k += 1
    return false if loaded?(name)
    missing(name)

  # An autoload may have been entered via a direct require of the same
  # file. The loading thread sees its own definitions immediately. Other
  # threads see the registration until the file has finished evaluating.
  -> registration(file)
    name = file.ends_with?(".rb") ? file : file + ".rb"
    dirs = roots(name, false)
    i = 0
    while i < dirs.size
      path = File.expand_path(name, dirs[i])
      return @pending[path] if @pending.has_key?(path)
      return :provided if loaded?(path)
      if @pending.size > 0
        real = File.realpath(path)
        return @pending[real] if real != nil && @pending.has_key?(real)
      i += 1
    nil

  -> visible?(file)
    state = registration(file)
    state == nil || (state != :provided && state[0] != @vm.tasks.thread_task())

  -> defer_constant(mod, name)
    state = registration(mod.autoloads[name])
    return false if state == nil || state == :provided || state[0] != @vm.tasks.thread_task()
    state[2].push([mod, name, mod.locations[name]])
    true

  -> location(mod, name)
    if mod.autoloads.has_key?(name)
      state = registration(mod.autoloads[name])
      if state != nil && state != :provided && state[0] != @vm.tasks.thread_task()
        i = 0
        while i < state[2].size
          entry = state[2][i]
          return entry[2] if entry[0] == mod && entry[1] == name
          i += 1
    mod.locations[name]

  # The real path is the lock identity. Preserve the path used by __FILE__
  # in $LOADED_FEATURES and respect changes the program makes to that array.
  -> evaluate(path)
    key = File.realpath(path)
    key = path if key == nil
    owner = @vm.tasks.thread_task()
    while @pending.has_key?(key)
      active = @pending[key]
      if active[0] == owner
        if @vm.globals["$VERBOSE"] == true
          @vm.builtin_warning("circular require considered harmful - " + path, @vm.top_env)
        return false
      waiter = @vm.tasks.current
      active[1].push(waiter)
      begin
        @vm.tasks.pause(nil)
      ensure
        active[1].delete(waiter)
    return false if @aliases.has_key?(key) && loaded?(@aliases[key])
    waiters = []
    assignments = []
    @pending[key] = [owner, waiters, assignments]
    success = false
    begin
      if path.ends_with?(@extension)
        @extensions.load(key)
      else
        @vm.eval_file(path)
      @vm.loaded_features.push(RbString.new(path))
      @aliases[key] = path
      success = true
    ensure
      assignments.each ->(entry)
        mod = entry[0]
        name = entry[1]
        if success
          mod.autoloads.delete(name)
        else
          mod.constants.delete(name)
          @vm.constants.delete(name) if mod == @vm.c_object
          mod.locations[name] = entry[2]
      @pending.delete(key)
      waiters.each ->(task) task.waiting = false
    true
