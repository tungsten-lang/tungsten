# Check results and passing test selections occupy separate, replaceable
# slots. Store no CLI or environment values in the record, just the key.
-> feedback_trace(status)
  if env("TUNGSTEN_FEEDBACK_TRACE") == "1"
    ccall("w_eputs", "check cache: " + status)
  nil

-> feedback_slot(path, kind, detailed)
  if !incremental_cache_enabled?() || (detailed && kind == "check") || program_ast_hook[:fn] != nil
    return nil
  if kind == "check" && env("TUNGSTEN_CHECK_CACHE") == "0"
    return nil
  if env("DEBUG_AUTOLOAD") == "1" || env("DEBUG_LOADS") == "1" || ast_stats
    return nil
  dir = compiler_cache_dir()
  exe = ccall("w_executable_path")
  if exe == nil || dir == nil || !ensure_driver_dir(dir)
    return nil
  digest = digest_file64(exe)
  if digest == nil
    return nil
  context = StringBuffer(2048)
  context << core_abi_field(kind)
  context << core_abi_field(exe)
  context << core_abi_field(u64_hex(digest))
  context << core_abi_field(File.expand_path("."))
  context << core_abi_field(path)
  context << core_abi_field(incremental_root_context())
  target = detect_target()
  context << core_abi_field(target[:os])
  context << core_abi_field(target[:arch])
  context << core_abi_field(target[:features].join(","))
  units = unit_names_registry_path()
  if units != nil
    unit_hash = digest_file64(units)
    if unit_hash == nil
      return nil
    context << core_abi_field(units)
    context << core_abi_field(u64_hex(unit_hash))
  options = argv()
  context << core_abi_field(options.size())
  i = 0
  while i < options.size()
    context << core_abi_field(options[i])
    i += 1
  names = ccall("w_env_keys").sort()
  i = 0
  while i < names.size()
    name = names[i]
    i += 1
    if name == "TUNGSTEN_FEEDBACK_TRACE"
      next
    if name.starts_with?("TUNGSTEN_") || name.starts_with?("CINDER_") || name in ("HOME" "BIT_HOME" "PWD" "PATH" "SDKROOT")
      if name.index("REPORT") != nil || name.index("TRACE") != nil || name.index("DEBUG_") != nil || name.index("EXPLAIN") != nil
        return nil
      context << core_abi_field(name)
      context << core_abi_field(env(name))
  if kind == "affected"
    identity = incremental_identity(path, path)
    if identity == nil || extra_c_includes().size() != 0 || runtime_archive != nil
      return nil
    context << core_abi_field(identity)
    context << core_abi_field(link_artifact_cache_dependency_identity())
  key = wyhash64_hex_string(context.to_s())
  file = dir + "/" + kind + "-v1-" + key + ".twc"
  previous = ccall("w_core_cache_read", file)
  if type(previous) != "Hash" || previous[:key] != key
    previous = nil
  {path: file, key: key, previous: previous}

-> feedback_publish(slot, record)
  record[:key] = slot[:key]
  ccall("w_core_cache_write", slot[:path], record)
  nil

-> feedback_current?(record, changes = nil)
  if type(record) != "Hash" || record[:incomplete] == true || type(record[:sources]) != "Hash" || type(record[:probes]) != "Hash" || record[:sources].size() == 0
    return false
  sources = record[:sources]
  paths = sources.keys()
  i = 0
  while i < paths.size()
    path = paths[i]
    source = read_file(path)
    if source == nil
      return false
    if wyhash64_hex_string(source) != sources[path]
      if changes == nil
        return false
      changes[path] = source
    i += 1
  probes = record[:probes]
  paths = probes.keys()
  i = 0
  while i < paths.size()
    if file?(paths[i]) != probes[paths[i]]
      return false
    i += 1
  true

-> affected_cleanup(binary)
  ccall("__w_unlink", binary) if file?(binary)
  ccall("__w_unlink", binary + ".sidemap") if file?(binary + ".sidemap")
  nil

# Never put a selected subset into a normal run/irbin slot. Only a zero
# child status can advance this baseline. Checks never open it.
-> run_affected_program(path)
  slot = feedback_slot(path, "affected", verbose)
  if slot != nil
    previous = slot[:previous]
    if previous != nil && type(previous[:count]) == "Int" && previous[:count] > 0 && type(previous[:keys]) == "Hash" && feedback_current?(previous)
      replay_deprecations(previous[:deprecations])
      ccall("w_eputs", "affected: selected 0/" + previous[:count].to_s() + " (unchanged)")
      return 0
    affected_state[:active] = true
    affected_state[:previous] = previous
    affected_state[:inputs] = {sources: {}, probes: {}}
  binary = file_temp_for(compiled_run_output_path(path) + ".affected")
  if binary == nil
    raise "could not create temporary test binary"
  status = 1
  begin
    if compile_one(path, binary, false, verbose, intern_algo, false, true, false)
      selected = affected_state[:selected]
      inputs = affected_state[:inputs]
      if selected == nil
        ccall("w_eputs", "affected: running full file (selection unavailable)")
      else
        ccall("w_eputs", "affected: selected " + selected.size().to_s() + "/" + inputs[:count].to_s() + " guards " + selected.join(","))
      if affected_state[:empty] == true
        status = 0
      else
        status = ccall("w_run_argv", [binary])
      if status == 0 && selected != nil && loader_toolchain_state[:split_warning] != true && feedback_current?(inputs)
        inputs[:deprecations] = g_incremental[:deprecations]
        feedback_publish(slot, inputs)
  rescue err
    affected_cleanup(binary)
    raise err
  affected_cleanup(binary)
  if status >= 256
    return 128 + (status - 256)
  if status < 0
    ccall("w_eputs", "affected: could not run test binary")
    return 1
  status
