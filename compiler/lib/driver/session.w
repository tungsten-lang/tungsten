# One compiler per client. Eligible native tests also keep a runner alive,
# with protocol input separate from the program’s standard input.
-> session_object(slot, ir)
  tmp = slot[:path] + ".tmp"
  ll = slot[:path] + ".ll"
  write_file(ll, ir)
  rc = ccall("w_run_argv", [cinder_executable_path(), "compile", "-O3", "--no-debug", "--no-lto", "-c", ll, "-o", tmp])
  ccall("__w_unlink", ll)
  if rc != 0 || !file?(tmp) || file_rename(tmp, slot[:path]) != true
    return false
  digest = digest_file64(slot[:path])
  if digest == nil
    return false
  slot[:digest] = u64_hex(digest)
  true

# Record both the unchanged source lines and the parsed file with the open
# bodies removed. Either comparison alone misses cases such as indentation
# changing the ownership of a following statement, or a line directive.
-> session_shape(path, source, slots, methods)
  if source == nil || ccall("w_algebra_rewrite_source", source) != source
    return nil
  lexer = Lexer.new(source, path)
  count = lexer.tokenize()
  parser = Parser.new(count, lexer.packed_tokens, source, lexer.values, lexer.line_at, lexer.col_at, lexer.file).set_chars(lexer.chars)
  ast = parser.parse()
  lines = source.split("\n")
  text = StringBuffer(1024)
  found = 0
  i = 0
  while i < ast.expressions.size()
    node = ast.expressions[i]
    i += 1
    slot = ast_kind(node) == :method_def ? slots[node.line] : nil
    if slot == nil
      text << core_abi_field(ast_to_canonical(node))
      next
    if node.body == nil || node.body.size() != 1 || node.line >= lines.size() || slot[:signature] != incremental_library_cache_definition_row(node, nil) || !session_expression?(node.body[0], node.line + 1)
      return nil
    text << core_abi_field(slot[:signature])
    methods[slot[:id]] = node
    lines[node.line] = ""
    found += 1
  if found != slots.size()
    return nil
  text << core_abi_field(lines.join("\n"))
  text.to_s()

-> session_seal(record)
  files = {}
  record[:files] = files
  slots = record[:slots]
  i = 0
  while i < slots.size()
    slot = slots[i]
    source = slot[:source]
    if files[source] == nil
      files[source] = {slots: {}}
    files[source][:slots][slot[:line]] = slot
    i += 1
  paths = files.keys()
  i = 0
  while i < paths.size()
    file = files[paths[i]]
    source = read_file(paths[i])
    if source == nil || wyhash64_hex_string(source) != record[:sources][paths[i]]
      return false
    methods = {}
    file[:shape] = session_shape(paths[i], source, file[:slots], methods)
    if file[:shape] != nil
      indices = file[:slots].keys()
      j = 0
      while j < indices.size()
        original = file[:slots][indices[j]]
        original[:body] = ast_to_canonical(methods[original[:id]].body)
        j += 1
    i += 1
  feedback_current?(record)

# Lower the actual replacement through the ordinary typed frontend. No
# expression interpreter, no parsing or rewriting machine instructions.
-> session_replacements(record, changes, host)
  paths = changes.keys()
  updates = []
  i = 0
  while i < paths.size()
    path = paths[i]
    i += 1
    file = record[:files][path]
    if file == nil || file[:shape] == nil
      return nil
    methods = {}
    if session_shape(path, changes[path], file[:slots], methods) != file[:shape]
      return nil
    lines = file[:slots].keys()
    j = 0
    while j < lines.size()
      slot = file[:slots][lines[j]]
      j += 1
      node = methods[slot[:id]]
      if node == nil
        return nil
      body = ast_to_canonical(node.body)
      if slot[:body] == body
        next
      # Outside names might resolve in the full program. Let its normal
      # resolver and diagnostic boundary handle those changes.
      locals = {}
      k = 0
      while k < node.params.size()
        locals[node.params[k].name] = true
        k += 1
      if !entry_wire_tree(node.body, StringBuffer(128), locals, [])
        return nil
      leaf = Tungsten:AST:Program.new([node])
      mod = lower_ast(leaf, path, false, fast_mode, build_defines, math_mode, false, nil, host, host)
      if mod[:raw_abi_flags_memo] == nil || !session_leaf?(mod, node) || mod[:functions].size() != 2
        return nil
      func = mod[:functions][1]
      ir = session_leaf_ir(func, node, slot[:id])
      if ir == nil
        return nil
      updates.push([slot, ir, body])
  updates

-> session_refresh(record, host)
  changes = {}
  if record == nil || !feedback_current?(record, changes)
    return false
  if host
    i = 0
    while i < record[:slots].size()
      cached = record[:slots][i]
      digest = digest_file64(cached[:path])
      if digest == nil || u64_hex(digest) != cached[:digest]
        return false
      i += 1
  if changes.size() == 0
    native_session[:mode] = host ? "reuse" : "check-hit"
    return true
  updates = session_replacements(record, changes, host)
  if updates == nil
    return false
  i = 0
  while i < updates.size()
    slot = updates[i][0]
    ir = updates[i][1]
    if host && !session_object(slot, ir)
      return false
    slot[:body] = updates[i][2]
    i += 1
  paths = changes.keys()
  i = 0
  while i < paths.size()
    record[:sources][paths[i]] = wyhash64_hex_string(changes[paths[i]])
    i += 1
  native_session[:mode] = (host ? "patch objects=" : "check-edit leaves=") + updates.size().to_s()
  true

-> session_build(path, objects)
  session_stop()
  if objects
    pair = session_pair(0) ## i64
    if pair < 0
      objects = false
    else
      native_session[:client] = pair & 4294967295
      native_session[:server] = pair >> 32
  record = {sources: {}, probes: {}, slots: []}
  native_session[:inputs] = record
  native_session[:objects] = objects
  native_session[:building] = true
  ok = compile_one(path, native_session[:binary], false, verbose, intern_algo, false, true, false)
  native_session[:building] = false
  session_emitter[:setup] = nil
  slots = record[:slots]
  if !ok
    if slots.size() > 0
      return session_build(path, false)
    return false
  if slots.size() > 0
    i = 0
    while i < slots.size()
      slot = slots[i]
      if !session_object(slot, slot[:ir])
        return session_build(path, false)
      i += 1
    session_start()
  else
    session_stop()
  record[:deprecations] = g_incremental[:deprecations]
  native_session[:ready] = session_seal(record)
  native_session[:mode] = "link core=" + native_session[:core] + " slots=" + slots.size().to_s()
  true

-> session_run(path)
  runtime_key = link_artifact_cache_dependency_identity()
  if native_session[:ready] != true || native_session[:runtime_key] != runtime_key || !session_refresh(native_session[:inputs], true)
    native_session[:runtime_key] = runtime_key
    target = detect_target()
    objects = env("TUNGSTEN_SESSION_OBJECTS") != "0" && cinder_backend_selected?() && target[:arch] == "arm64" && target[:os] == "macos" && native_session[:disabled] != true
    if !session_build(path, objects)
      return 1
  else
    replay_deprecations(native_session[:inputs][:deprecations])
  session_execute()

-> session_check(input)
  record = native_session[:check]
  if verbose || env("TUNGSTEN_CHECK_CACHE") == "0" || record == nil || record[:path] != input || !session_refresh(record, false)
    native_session[:mode] = "check-full"
    native_session[:check] = nil
    record = {path: input, sources: {}, probes: {}, slots: []}
    loader = Loader.new(verbose, record)
    ast = loader.load_program_ast(input)
    mod = lower_ast(ast, input, verbose, fast_mode, build_defines, math_mode, false, loader.manifest_files())
    gpu = gpu_preflight(ast, input)
    if gpu[:kernels].size() == 0 && loader_toolchain_state[:split_warning] != true
      record[:deprecations] = ast_get(ast, :deprecation_warnings)
      session_catalog(mod, ast, record, false)
      if session_seal(record)
        native_session[:check] = record
  else
    replay_deprecations(record[:deprecations])
  << "200 OK"
  0

# One compiler, one set of command line flags and one toolchain per
# session. Unit names are initialized before the first command is read.
-> session_toolchain
  key = StringBuffer(256)
  key << core_abi_field(cpu_target_mode)
  key << core_abi_field(env("TUNGSTEN_MARCH_ARGS"))
  key << core_abi_field(File.expand_path("."))
  paths = [ccall("w_executable_path"), cinder_executable_path(), unit_names_registry_path()]
  i = 0
  while i < paths.size()
    path = paths[i]
    i += 1
    if path != nil
      key << core_abi_field(path)
      st = File.stat(path)
      if st != nil
        key << core_abi_field(st.mtime_ns())
        key << core_abi_field(st.ctime_ns())
        key << core_abi_field(st.size())
  key.to_s()

-> session_request(command, path)
  if native_session[:toolchain] != session_toolchain()
    raise "toolchain changed, restart --session"
  if command == "run"
    return session_run(path)
  if command == "check" || command.starts_with?("check ")
    input = command == "check" ? path : command.slice(6, command.size() - 6)
    return session_check(input)
  ccall("w_eputs", "expected run, check, check PATH or quit")
  2

# The memory high-water mark belongs to the compiler, not to the clean
# native runner. exec preserves the parent PID, socket and stdin. Transfer
# only manifests and process handles via a single-use, checksummed file in
# the private host directory. Never serialize an AST, mutable WIRE or JIT
# address. The first request after renewal still validates every input.
fn session_pid() () i64
  ll <<~IR
    entry:
      %pid = call i32 @getpid()
      %id = zext i32 %pid to i64
      ret i64 %id
  IR

# The CLI derives TUNGSTEN_MARCH_ARGS from native/explicit CPU selection.
# Inheriting that derived value would turn "native" into "custom" at the
# next startup and invalidate the Cinder runtime archive.
-> session_reexec(marker)
  if cpu_target_mode != "custom"
    ccall("w_unsetenv", "TUNGSTEN_MARCH_ARGS")
  ccall("w_setenv", "TUNGSTEN_SESSION_RENEW", marker)
  Process.exec([ccall("w_executable_path")] + argv())
  ccall("w_unsetenv", "TUNGSTEN_SESSION_RENEW")
  false

-> session_checkpoint(dir)
  if native_session[:runner] == nil || native_session[:ready] != true
    return false
  state = {owner: session_pid(), toolchain: native_session[:toolchain], runner: native_session[:runner].pid,
           client: native_session[:client], runtime_key: native_session[:runtime_key],
           inputs: native_session[:inputs], check: native_session[:check]}
  if ccall("w_core_cache_write", dir + "/resume.twc", state) != true
    return false
  session_reexec(dir)

-> session_resume(dir)
  if !dir.split("/").last().starts_with?("tungsten-session.")
    raise "invalid native session directory"
  state = ccall("w_core_cache_read", dir + "/resume.twc")
  if type(state) != "Hash" || state[:owner] != session_pid() || state[:toolchain] != session_toolchain() || type(state[:runner]) != "Int" || state[:runner] <= 0 || type(state[:client]) != "Int" || state[:client] < 3
    raise "invalid native session checkpoint"
  ccall("__w_unlink", dir + "/resume.twc")
  native_session[:runner] = Process.new(state[:runner])
  native_session[:client] = state[:client]
  native_session[:runtime_key] = state[:runtime_key]
  native_session[:inputs] = state[:inputs]
  native_session[:check] = state[:check]
  records = [state[:inputs], state[:check]]
  i = 0
  while i < records.size()
    record = records[i]
    i += 1
    if record != nil
      # Slot updates and object digest checks must share one record.
      j = 0
      while j < record[:slots].size()
        slot = record[:slots][j]
        record[:files][slot[:source]][:slots][slot[:line]] = slot
        j += 1
  native_session[:ready] = true
  nil

-> run_native_session(path)
  resume = env("TUNGSTEN_SESSION_RENEW")
  if resume != nil
    ccall("w_unsetenv", "TUNGSTEN_SESSION_RENEW")
  dir = nil
  if resume != nil && resume != "1"
    session_resume(resume)
    dir = resume
  else
    dir = ccall("__w_mkdtemp", "tungsten-session.")
  if dir == nil
    raise "could not create private session directory"
  native_session[:dir] = dir
  native_session[:binary] = dir + "/host"
  native_session[:toolchain] = session_toolchain()
  loader_enable_parse_cache()
  if resume == nil
    ccall("w_eputs", "session ready")
  renew = false
  while true
    command = ccall("w_read_line_stdin")
    if command == nil || command == "quit"
      break
    native_session[:mode] = "error"
    status = 1
    begin
      status = session_request(command, path)
    rescue err
      native_session[:building] = false
      session_stop()
      native_session[:check] = nil
      session_emitter[:setup] = nil
      if !report_frontend_error(err, path)
        ccall("w_eputs", err.to_s())
    ccall("w_flush")
    # Same high-water policy as a batch worker. Finish cleanup before
    # handing stdin and the command line to the fresh compiler.
    renew = Process.memory_footprint > batch_worker_memory_mb * 1048576 && native_session[:toolchain] == session_toolchain()
    ccall("w_eputs", "session done " + status.to_s() + " " + native_session[:mode] + (renew ? " renew" : ""))
    if renew
      session_checkpoint(dir)
      break
  session_stop()
  affected_cleanup(native_session[:binary])
  names = ccall("__w_file_read_dir", dir)
  if names != nil
    i = 0
    while i < names.size()
      name = names[i]
      if name == "resume.twc" || (name.starts_with?("leaf") && (name.ends_with?(".o") || name.ends_with?(".o.tmp") || name.ends_with?(".o.ll")))
        ccall("__w_unlink", dir + "/" + name)
      i += 1
  ccall("__w_rmdir", dir)
  if renew
    session_reexec("1")
    raise "could not renew compiler session"
  0
