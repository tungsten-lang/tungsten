# Coverage is attached to code as it is loaded. Toggling measurement does
# not retroactively instrument callers or a file that called Coverage.start.
RB_COVERAGE_METHODS = "start running? supported? result peek_result".split(" ")
RB_COVERAGE_MODES = "lines oneshot_lines methods branches eval".split(" ")

+ RbCoverageFile
  ro :lines, :methods, :branches, :oneshot

  -> new
    @lines = []
    @oneshot = []
    @methods = {}
    @branches = {}
    @source = {}
    @serial = 0

  -> source(text, first)
    offset = 0
    line = first
    while offset < text.size
      last = text.index("\n", offset)
      last = text.size if last == nil
      @source[line] = text.slice(offset, last - offset)
      offset = last + 1
      line += 1
    while @lines.size < line - 1
      @lines.push(nil)

  -> position(node)
    first = node.line
    last = node.end_line == nil ? first : node.end_line
    start_text = @source[first]
    end_text = @source[last]
    column = 0
    if start_text != nil
      while column < start_text.size && (start_text.byte_at(column) == 32 || start_text.byte_at(column) == 9)
        column += 1
    finish = end_text == nil ? 0 : end_text.size
    while finish > 0 && end_text.byte_at(finish - 1) <= 32
      finish -= 1
    [first, column, last, finish]

  -> prepare(node)
    line = node.line
    return nil if line < 1 || line > @lines.size
    @lines[line - 1] = 0 if @lines[line - 1] == nil

  -> hit(line)
    return nil if line < 1 || line > @lines.size || @lines[line - 1] == nil
    @oneshot.push(line) if @lines[line - 1] == 0
    @lines[line - 1] += 1

  -> label(kind, span)
    label = [RbSym.new(kind), @serial] + span
    @serial += 1
    label

  -> branch(node, kind, arms)
    key = label(kind, position(node))
    options = []
    arms.each ->(arm)
      body = arm[1]
      span = position(node)
      if body != nil && body.size > 0
        left = position(body[0])
        right = position(body.last)
        span = [left[0], left[1], right[2], right[3]]
      options.push([label(arm[0], span), 0])
    @branches[wvalue_bits(node) ## int] = [key, options]

  -> reset
    i = 0
    while i < @lines.size
      @lines[i] = 0 if @lines[i] != nil
      i += 1
    @oneshot = []
    @methods.each ->(id, entry) entry[1] = 0
    @branches.each ->(id, entry)
      entry[1].each ->(arm) arm[1] = 0

  -> snapshot(modes)
    return @lines.dup() if modes.size == 0
    result = RbHash.new()
    result.set(RbSym.new("lines"), @lines.dup()) if modes["lines"]
    result.set(RbSym.new("oneshot_lines"), @oneshot.dup()) if modes["oneshot_lines"]
    if modes["methods"]
      methods = RbHash.new()
      @methods.each ->(id, entry) methods.set(entry[0].dup(), entry[1])
      result.set(RbSym.new("methods"), methods)
    if modes["branches"]
      branches = RbHash.new()
      @branches.each ->(id, entry)
        counts = RbHash.new()
        entry[1].each ->(arm) counts.set(arm[0].dup(), arm[1])
        branches.set(entry[0].dup(), counts)
      result.set(RbSym.new("branches"), branches)
    result

+ RbCoverage
  ro :running, :mod

  -> new(@vm)
    @running = false
    @files = {}
    @sites = {}
    @modes = {}
    @mod = RbModule.new("Coverage")

  -> start(args, kw)
    @vm.raise_exc("RuntimeError", "coverage measurement is already setup") if @running
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    opts = kw
    if args.size == 1
      value = args[0]
      opts = {}
      if value.is_a?(RbSym) && value.name == "all"
        opts = {"lines" => true, "methods" => true, "branches" => true, "eval" => true}
      else
        hash = @vm.require_hash(value, @vm.top_env)
        hash.entries.each ->(pair) opts[pair[0].name] = pair[1] if pair[0].is_a?(RbSym)
    @modes = {}
    RB_COVERAGE_MODES.each ->(name) @modes[name] = true if rb_truthy?(opts[name])
    if @modes["lines"] && @modes["oneshot_lines"]
      @vm.raise_exc("RuntimeError", "cannot enable lines and oneshot_lines simultaneously")
    @running = true
    nil

  -> dispatch(name, args, kw, env)
    case name
    when "start" then return start(args, kw)
    when "running?" then return @running
    when "supported?"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      if !args[0].is_a?(RbSym)
        @vm.raise_exc("TypeError", "wrong argument type " + @vm.class_of(args[0]).name + " (expected Symbol)")
      return RB_COVERAGE_MODES.include?(args[0].name)
    @vm.raise_exc("RuntimeError", "coverage measurement is not enabled") if !@running
    stop = name == "result" && (kw.size == 0 || rb_truthy?(kw["stop"]))
    clear = name == "result" && (kw.size == 0 || rb_truthy?(kw["clear"]))
    if stop && !clear
      @vm.builtin_warning("stop implies clear", env)
    out = RbHash.new(@vm)
    @files.each ->(path, file)
      out.set(RbString.new(path), file.snapshot(@modes))
      file.reset() if clear && !stop
    if stop
      @running = false
      @files = {}
      @sites = {}
    out

  -> register(ast, src, path, first = 1, evaluated = false)
    return nil if !@running || (evaluated && !@modes["eval"])
    file = @files[path]
    if file == nil
      file = RbCoverageFile.new()
      @files[path] = file
    file.source(src, first)
    statements(file, ast.a)

  -> statements(file, body)
    return nil if body == nil
    body.each ->(node)
      if node.is_a?(RbNode)
        if node.kind != :begin && node.kind != :begin_hook
          file.prepare(node)
          @sites[wvalue_bits(node) ## int] = [node, file]
        walk(file, node)

  -> walk(file, node)
    if node.is_a?(Array)
      node.each ->(entry) walk(file, entry)
      return nil
    return nil if !node.is_a?(RbNode)
    case node.kind
    when :class_def, :method_def, :for
      statements(file, node.c)
    when :block, :lambda, :module_def, :singleton_class
      statements(file, node.b)
    when :begin, :begin_hook
      statements(file, node.a)
      if node.b != nil
        node.b.each ->(clause) statements(file, clause[2])
      statements(file, node.c)
      statements(file, node.d)
    when :if, :while
      if @modes["branches"]
        @sites[wvalue_bits(node) ## int] = [node, file]
        if node.kind == :if
          file.branch(node, "if", [["then", node.b], ["else", node.c]])
        else
          file.branch(node, node.c ? "until" : "while", [["body", node.b]])
      statements(file, node.b)
      statements(file, node.c) if node.kind == :if
    when :case, :case_in
      arms = []
      node.b.each ->(clause)
        body = clause[node.kind == :case ? 1 : 2]
        arms.push([node.kind == :case ? "when" : "in", body])
        statements(file, body)
      statements(file, node.c)
      if @modes["branches"]
        arms.push(["else", node.c])
        @sites[wvalue_bits(node) ## int] = [node, file]
        file.branch(node, "case", arms)
    else
      walk(file, node.a)
      walk(file, node.b)
      walk(file, node.c)
      walk(file, node.d)

  -> hit(node)
    entry = @sites[wvalue_bits(node) ## int]
    entry[1].hit(node.line) if entry != nil

  -> branch(node, index)
    return nil if !@modes["branches"]
    id = wvalue_bits(node) ## int
    entry = @sites[id]
    return nil if entry == nil
    arm = entry[1].branches[id][1][index]
    arm[1] += 1

  -> define_method(node, owner)
    return nil if !@modes["methods"]
    id = wvalue_bits(node) ## int
    entry = @sites[id]
    return nil if entry == nil
    file = entry[1]
    file.methods[id] = [[owner, RbSym.new(node.a)] + file.position(node), 0]

  -> call(node)
    return nil if !@modes["methods"] || node == nil
    id = wvalue_bits(node) ## int
    entry = @sites[id]
    return nil if entry == nil
    method = entry[1].methods[id]
    method[1] += 1 if method != nil
