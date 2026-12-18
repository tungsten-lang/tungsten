# Ruby's option scanner stops at the first script argument. A short option
# taking a value consumes the rest of its word (including in -ne and -naF).
+ RbCommandLine
  -> new(@vm)
    @argv = @vm.constants["ARGV"]
    @globals = @vm.globals
    @paths = []
    @requires = []
    @code = nil
    @syntax = false
    @switches = false
    @search = false
    @extract = false
    @show_version = false
    @version_only = false
    @internal = nil
    @external = nil
    @features = {}
    @from_env = false

  -> error(message)
    @vm.raise_exc("RuntimeError", message)

  -> argument(rest, args, flag)
    return rest if rest.size > 0
    error("missing argument for " + flag) if args.size == 0
    args.shift().data

  -> encoding(which, name)
    return if name == ""
    enc = @vm.encodings.lookup(name)
    previous = which == "external" ? @external : @internal
    error("default " + which + " encoding already set") if previous != nil && previous != enc
    if which == "external"
      @external = enc
    else
      @internal = enc
    @vm.call_method(@vm.c_encoding, "default_" + which + "=", [enc], RB_EMPTY_KW, nil, @vm.top_env)

  -> encodings(value)
    colon = value.index(":")
    if colon == nil
      encoding("external", value)
    else
      encoding("external", value.slice(0, colon))
      tail = value.slice(colon + 1, value.size - colon - 1)
      extra = tail.index(":")
      error("extra argument for --encoding: " + tail.slice(extra + 1, tail.size - extra - 1)) if extra != nil
      encoding("internal", tail)

  -> warning(value)
    if value.starts_with?(":")
      name = value.slice(1, value.size - 1)
      enabled = !name.starts_with?("no-")
      name = name.slice(3, name.size - 3) if !enabled
      @vm.warnings[name] = enabled
    else
      @globals["$VERBOSE"] = value == "0" ? nil : value != "1"
      @vm.warnings["deprecated"] = @globals["$VERBOSE"] == true
      @vm.warnings["experimental"] = value != "0"

  -> feature(name, enabled)
    key = name.gsub("_", "-")
    key = "gems" if key == "gem"
    case key
    when "frozen-string-literal", "all"
      @vm.freeze_literals = enabled
      if key == "all"
        @features["gems"] = enabled
        @features["did-you-mean"] = enabled
    when "rubyopt", "gem", "gems", "did-you-mean", "error-highlight", "syntax-suggest"
      @features[key] = enabled
    else
      option = enabled ? "--enable" : "--disable"
      @vm.write_output(2, "warning: unknown argument for " + option + ": " + name + "\n")

  -> long_option(word, args)
    if word.starts_with?("--enable-") || word.starts_with?("--enable=") || word.starts_with?("--disable-") || word.starts_with?("--disable=")
      enabled = word.starts_with?("--enable")
      offset = enabled ? 9 : 10
      word.slice(offset, word.size - offset).split(",").each ->(item) feature(item, enabled)
      return
    eq = word.index("=")
    key = eq == nil ? word : word.slice(0, eq)
    value = eq == nil ? "" : word.slice(eq + 1, word.size - eq - 1)
    case key
    when "--encoding" then encodings(argument(value, args, key))
    when "--external-encoding" then encoding("external", argument(value, args, key))
    when "--internal-encoding" then encoding("internal", argument(value, args, key))
    when "--backtrace-limit"
      limit = argument(value, args, key)
      error("invalid backtrace limit") if limit.to_i.to_s != limit
      @vm.errors.backtrace_limit = limit.to_i
    when "--debug" then @globals["$DEBUG"] = true
    when "--verbose" then @globals["$VERBOSE"] = true
    when "--version"
      @show_version = true
      @version_only = true
    else
      error("invalid option " + word)

  -> add_paths(value, expand)
    value.split(":").each ->(item)
      @paths.push(RbString.new(expand ? File.expand_path(item) : item)) if item.size > 0

  -> short_options(word, args)
    i = 1
    while i < word.size
      flag = word.slice(i, 1)
      i += 1
      rest = word.slice(i, word.size - i)
      if @from_env && !"IdvwWrEUK".include?(flag)
        error("invalid switch in RUBYOPT: -" + flag)
      case flag
      when "a" then @globals["$-a"] = true
      when "c" then @syntax = true
      when "d"
        @globals["$DEBUG"] = true
        @globals["$VERBOSE"] = true
      when "l"
        @globals["$-l"] = true
        @globals["$\\"] = @globals["$/"]
      when "n", "p"
        @vm.enable_input_loop()
        @globals["$-p"] = true if flag == "p"
      when "s" then @switches = true
      when "S" then @search = true
      when "U" then encoding("internal", "UTF-8")
      when "w" then warning("2")
      when "v"
        @show_version = true
        @globals["$VERBOSE"] = true
      when "0"
        number = 0
        start = i
        while i < word.size && i < start + 3 && word.byte_at(i) >= 48 && word.byte_at(i) < 56
          number = number * 8 + word.byte_at(i) - 48
          i += 1
        sep = number == 0 && i > start ? "" : rb_byte_string(number & 255)
        @globals["$/"] = number > 255 ? nil : RbString.new(sep, RB_ENC_BINARY, true)
      when "K"
        names = {"A" => "BINARY", "N" => "BINARY", "E" => "EUC-JP", "U" => "UTF-8", "S" => "Windows-31J"}
        key = rest.size == 0 ? "" : rest.slice(0, 1).upcase
        if names.has_key?(key)
          @vm.source_encoding = names[key]
          encoding("external", names[key])
        i += 1
      when "i", "x", "W"
        if flag == "i"
          @globals["$-i"] = RbString.new(rest)
        elsif flag == "x"
          @extract = true
          Dir.chdir(rest) if rest.size > 0
        else
          warning(rest)
        break
      when "C", "X", "E", "F", "I", "e", "r"
        value = argument(rest, args, "-" + flag)
        case flag
        when "C", "X"
          error("Can't chdir to " + value) if !File.directory?(value)
          Dir.chdir(value)
        when "E" then encodings(value)
        when "F" then @globals["$;"] = @vm.rb_make_regexp(value)
        when "I" then add_paths(value, true)
        when "e" then @code = (@code == nil ? "" : @code) + value + "\n"
        when "r" then @requires.push(value)
        break
      else
        error("invalid option -" + flag)

  -> scan(args)
    while args.size > 0
      word = args[0].data
      break if word.size < 2 || !word.starts_with?("-")
      args.shift()
      break if word == "--"
      if word.starts_with?("--")
        if @from_env && !word.starts_with?("--enable") && !word.starts_with?("--disable") && !word.starts_with?("--encoding")
          error("invalid switch in RUBYOPT: " + word)
        long_option(word, args)
      else
        short_options(word, args)

  -> switches
    while @argv.size > 0 && @argv[0].data.starts_with?("-")
      flag = @argv.shift().data
      break if flag == "--"
      eq = flag.index("=")
      name = flag.slice(1, (eq == nil ? flag.size : eq) - 1).gsub("-", "_")
      @globals["$" + name] = eq == nil ? true : RbString.new(flag.slice(eq + 1, flag.size - eq - 1))

  -> script_name
    return "-e" if @code != nil
    return "-" if @argv.size == 0
    path = @argv.shift().data
    if @search && !path.include?("/")
      dirs = Env.get("PATH", "").split(":")
      i = 0
      while i < dirs.size
        file = File.expand_path(path, dirs[i])
        return file if File.file?(file)
        i += 1
    path

  -> script_source(path)
    source = read_file(path)
    @vm.raise_exc("LoadError", "No such file or directory -- " + path) if source == nil
    if @extract || source.starts_with?("#!")
      offset = 0
      lines = 0
      while offset < source.size
        end_at = source.index("\n", offset)
        end_at = source.size if end_at == nil
        line = source.slice(offset, end_at - offset)
        if line.starts_with?("#!") && line.include?("ruby")
          return "\n" * lines + source.slice(offset, source.size - offset)
        lines += 1
        offset = end_at + 1
      @vm.raise_exc("LoadError", "no Ruby script found in input")
    source

  -> run
    use_opts = true
    @argv.each ->(arg)
      if ["--disable=rubyopt", "--disable-rubyopt", "--disable=all", "--disable-all"].include?(arg.data)
        use_opts = false
    if use_opts
      env_args = []
      Env.get("RUBYOPT", "").gsub("\t", " ").split(" ").each ->(item)
        env_args.push(RbString.new(item)) if item.size > 0
      @from_env = true
      scan(env_args)
      @from_env = false
    scan(@argv)
    add_paths(Env.get("RUBYLIB", ""), false)
    while @paths.size > 0
      @vm.load_path.unshift(@paths.pop())
    if @show_version
      @vm.write_output(1, @vm.constants["RUBY_DESCRIPTION"].data + "\n")
      return if @version_only || (@code == nil && @argv.size == 0)
    path = script_name()
    switches() if @switches
    @vm.processes.argv0 = RbString.new(path, RB_ENC_UTF8, true)
    @globals["$0"] = RbString.new(path)
    @globals["$PROGRAM_NAME"] = @globals["$0"]
    source = nil
    if path == "-"
      @code = @vm.call_method(@globals["$stdin"], "read", [], RB_EMPTY_KW, nil, @vm.top_env).data
    elsif @code == nil
      source = script_source(path)
    @vm.rb_require("rubygems") if @features["gems"]
    @vm.rb_require("did_you_mean") if @features["did-you-mean"]
    @requires.each ->(name) @vm.rb_require(name)
    if @syntax
      @vm.rb_parse_safe(@code == nil ? source : @code, path)
      @vm.write_output(1, "Syntax OK\n")
    elsif @code != nil
      @vm.eval_source(@code, path, true)
    else
      @vm.eval_file(path, true, nil, source)
