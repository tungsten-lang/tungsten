use lexer
use parser
use hashing
use name_hints

# Process-local parsed-file cache for compile-batch. Entries own pristine,
# unflattened slab ASTs; each load receives a deep clone before import
# expansion or lowering can attach analysis. A stat tuple is the cheap hit
# gate. If metadata changes, the already-required source read is fingerprinted
# so a touch without a content change can still reuse the parse.
loader_parse_cache_state = {
  enabled: false,
  entries: {},
  hits: 0,
  misses: 0,
  fingerprint_hits: 0,
  disk_hits: 0,
  disk_misses: 0,
  disk_fingerprint_hits: 0,
  disk_stores: 0,
  disk_bypasses: 0,
  # paths of the persistent entries this process restored: the driver renews
  # their mtimes so the store's age sweep keeps what is in use
  disk_used: [],
  exe_identity: nil
}

-> loader_enable_parse_cache
  loader_parse_cache_state[:enabled] = true
  nil

# The toolchain a compile uses is one root: core/ (Loader#find_core_root) and
# runtime/ (here) are both taken from TUNGSTEN_ROOT when it is set, and the
# compiler links that runtime (compiler/lib/driver/link.w). Without it the
# runtime is the cwd's (a checkout building itself, as the stage builds do)
# or this executable's own, beside its bin/.
-> resolve_runtime_dir
  root = env("TUNGSTEN_ROOT")
  if root != nil && root != "" && file?(root + "/runtime/wvalue.h")
    return root + "/runtime/"
  if file?("runtime/wvalue.h")
    return "runtime/"
  ccall("w_runtime_dir")

loader_toolchain_state = {split_checked: false}

# With TUNGSTEN_ROOT unset, core/ is the source's nearest checkout while
# runtime/ is the cwd's or the compiler's own: two trees when a source in one
# checkout is compiled from another, which mixes one tree's core with
# another's runtime. Say so once per process. (With TUNGSTEN_ROOT set both
# come from it.) Compiled runtime only: the stage-0 C VM has no expand_path,
# and the stage builds run from the root they build.
-> loader_warn_split_toolchain(core_root)
  if loader_toolchain_state[:split_checked] == true || core_root == nil || core_root == ""
    return nil
  loader_toolchain_state[:split_checked] = true
  if runtime_identity() != "compiled-runtime"
    return nil
  runtime_dir = resolve_runtime_dir()
  if !file?(runtime_dir + "/wvalue.h")
    return nil
  core_abs = File.expand_path(core_root)
  toolchain_abs = File.expand_path(runtime_dir + "/..")
  if core_abs == toolchain_abs
    return nil
  core_real = capture("cd '" + core_abs.gsub("'", "'\\''") + "' 2>/dev/null && pwd -P").strip()
  toolchain_real = capture("cd '" + toolchain_abs.gsub("'", "'\\''") + "' 2>/dev/null && pwd -P").strip()
  if core_real != "" && core_real == toolchain_real
    return nil
  loader_toolchain_state[:split_warning] = true
  ccall("w_eputs", "warning: compiling against core/ in " + core_abs + " but runtime/ in " + toolchain_abs + "; set TUNGSTEN_ROOT (bin/tungsten does) to use one toolchain for both")
  nil

+ Loader
  -> new(@verbose = false, @inputs = nil)
    @loaded_files = []
    @manifest_files = []
    @cacheable = false
    @runtime_id = nil
    @service_bindings = parse_service_bindings(env("TUNGSTEN_SERVICE_BINDINGS"))
    @service_bindings_id = canonical_service_bindings(@service_bindings)
    @autoload_registry = nil
    @contract_core_registry = nil
    @core_root = nil
    @autoload_loaded = {}
    @manifest_poisoned = false
    @manifest_wanted = false
    @parse_cache_hits_start = loader_parse_cache_state[:hits]
    @parse_cache_misses_start = loader_parse_cache_state[:misses]
    @parse_cache_fingerprint_hits_start = loader_parse_cache_state[:fingerprint_hits]
    @parse_cache_disk_hits_start = loader_parse_cache_state[:disk_hits]
    @parse_cache_disk_misses_start = loader_parse_cache_state[:disk_misses]
    @parse_cache_disk_fingerprint_hits_start = loader_parse_cache_state[:disk_fingerprint_hits]
    @parse_cache_disk_stores_start = loader_parse_cache_state[:disk_stores]
    @parse_cache_disk_bypasses_start = loader_parse_cache_state[:disk_bypasses]
    @persistent_parse_cache_identity = nil
    @persistent_parse_cache_probes = {}
    # Files whose `use` lines are being spliced right now, outermost first.
    # A `use` that resolves to one of them closes a cycle (E_LOAD_CYCLE).
    @use_stack = []

  # Successful checks must also notice a newly shadowing file, Bitfile
  # or lockfile. Keep negative probes as well as the bytes actually read.
  -> resolution_file?(path)
    found = file?(path)
    if @inputs != nil
      @inputs[:probes][path] = found
    found

  -> read_input(path)
    source = read_file(path)
    if @inputs != nil
      if source == nil
        @inputs[:incomplete] = true
      else
        @inputs[:sources][path] = wyhash64_hex_string(source)
    source

  -> memory_parse_cache_enabled?
    loader_parse_cache_state[:enabled] == true && env("TUNGSTEN_FRONTEND_PARSE_CACHE") != "0" && @runtime_id == "compiled-runtime"

  -> memory_parse_cache_stat(resolved)
    stat = File.stat(resolved)
    if stat == nil || stat.mtime_ns() == nil || stat.ctime_ns() == nil || stat.size() == nil
      return nil
    {mtime: stat.mtime_ns().to_s(), ctime: stat.ctime_ns().to_s(), size: stat.size().to_s()}

  -> memory_parse_cache_entry(resolved)
    entry = loader_parse_cache_state[:entries][resolved]
    if entry == nil || entry[:path] == nil || entry[:path].size() != resolved.size() || entry[:path] != resolved
      return nil
    entry

  -> read_memory_parse_cache(resolved)
    if @inputs != nil || !memory_parse_cache_enabled?
      return nil
    stat = memory_parse_cache_stat(resolved)
    entry = memory_parse_cache_entry(resolved)
    if stat == nil || entry == nil
      loader_parse_cache_state[:misses] = loader_parse_cache_state[:misses] + 1
      return nil
    if entry[:mtime] != stat[:mtime] || entry[:ctime] != stat[:ctime] || entry[:size] != stat[:size]
      loader_parse_cache_state[:misses] = loader_parse_cache_state[:misses] + 1
      return nil
    loader_parse_cache_state[:hits] = loader_parse_cache_state[:hits] + 1
    ast_deep_clone(entry[:ast])

  -> read_memory_parse_cache_fingerprint(resolved, source)
    if !memory_parse_cache_enabled?
      return nil
    entry = memory_parse_cache_entry(resolved)
    if entry == nil
      return nil
    fingerprint = wyhash64_hex_string(source)
    if entry[:fingerprint] != fingerprint
      return nil
    stat = memory_parse_cache_stat(resolved)
    if stat == nil
      return nil
    entry[:mtime] = stat[:mtime]
    entry[:ctime] = stat[:ctime]
    entry[:size] = stat[:size]
    loader_parse_cache_state[:hits] = loader_parse_cache_state[:hits] + 1
    loader_parse_cache_state[:fingerprint_hits] = loader_parse_cache_state[:fingerprint_hits] + 1
    ast_deep_clone(entry[:ast])

  -> write_memory_parse_cache(resolved, source, ast)
    if !memory_parse_cache_enabled?
      return ast
    stat = memory_parse_cache_stat(resolved)
    if stat == nil
      return ast
    loader_parse_cache_state[:entries][resolved] = {
      path: resolved,
      mtime: stat[:mtime],
      ctime: stat[:ctime],
      size: stat[:size],
      fingerprint: wyhash64_hex_string(source),
      ast: ast_deep_clone(ast)
    }
    ast

  # Persist pristine per-file packed ASTs for independent compiler processes
  # and parallel batch workers. Handles are reconstructed into the current
  # AST store by the runtime graph reader; raw arena offsets never cross the
  # process boundary. A small manifest is consulted first. Hits still read the
  # source to rebuild process-local location tables, but avoid lexing, parsing,
  # and materializing their large temporary Arrays.
  -> persistent_parse_cache_version
    "loader-parse-v1"

  -> persistent_parse_cache_enabled?
    @runtime_id == "compiled-runtime" && env("TUNGSTEN_FRONTEND_PARSE_CACHE") != "0" && env("TUNGSTEN_FRONTEND_DISK_CACHE") != "0"

  -> persistent_parse_compiler_identity
    if @persistent_parse_cache_identity == false
      return nil
    if @persistent_parse_cache_identity != nil
      return @persistent_parse_cache_identity
    cached = loader_parse_cache_state[:exe_identity]
    if cached == false
      @persistent_parse_cache_identity = false
      return nil
    if cached != nil
      @persistent_parse_cache_identity = cached
      return cached
    exe = ccall("w_executable_path")
    stat = File.stat(exe)
    digest = exe != nil && exe != "" ? digest_file64(exe) : nil
    if exe == nil || exe == "" || stat == nil || stat.size() == nil || digest == nil
      loader_parse_cache_state[:exe_identity] = false
      @persistent_parse_cache_identity = false
      return nil
    # Unit membership changes tokenization, including for unmodified imports.
    units = unit_names_registry_path()
    registry = units == nil ? nil : digest_file64(units)
    identity = ["compiler-bytes-v2", digest.to_s(), stat.size().to_s(), registry == nil ? "embedded" : u64_hex(registry)].join("|")
    loader_parse_cache_state[:exe_identity] = identity
    @persistent_parse_cache_identity = identity
    identity

  -> persistent_parse_cache_key(resolved)
    identity = persistent_parse_compiler_identity()
    if identity == nil
      return nil
    wyhash64_hex_string([persistent_parse_cache_version(), resolved, identity, w_ast_schema_hash_tungsten().to_s()].join("|"))

  -> persistent_parse_cache_paths(resolved)
    dir = cache_dir()
    key = persistent_parse_cache_key(resolved)
    if dir == nil || key == nil
      return nil
    base = dir + "/loader-parse-" + key
    {ast: base + ".twc", manifest: base + "-manifest.twc"}

  -> persistent_parse_manifest_base_valid?(manifest, resolved)
    type(manifest) == "Hash" && manifest[:version] == persistent_parse_cache_version() && manifest[:path] == resolved && manifest[:compiler] == persistent_parse_compiler_identity() && manifest[:schema_hash] == w_ast_schema_hash_tungsten() && manifest[:fingerprint] != nil && type(manifest[:file_id]) == "Int" && manifest[:file_id] > 0

  -> persistent_parse_stat_matches?(manifest, stat)
    stat != nil && manifest[:mtime] == stat[:mtime].to_s() && manifest[:ctime] == stat[:ctime].to_s() && manifest[:size] == stat[:size].to_s()

  -> persistent_parse_cache_stat(resolved)
    stat = File.stat(resolved)
    if stat == nil || stat.mtime_ns() == nil || stat.ctime_ns() == nil || stat.size() == nil
      return nil
    {mtime: stat.mtime_ns(), ctime: stat.ctime_ns(), size: stat.size()}

  -> persistent_parse_cache_worthwhile?(stat)
    if stat == nil
      return false
    configured = env("TUNGSTEN_FRONTEND_DISK_CACHE_MIN_BYTES")
    minimum = 2048
    if configured != nil && configured != ""
      minimum = configured.to_i()
      if minimum < 0
        minimum = 0
    stat[:size] >= minimum

  -> persistent_parse_restore(probe, source = nil)
    manifest = probe[:manifest]
    file_id = 0
    if source == nil && runtime_identity() == "compiled-runtime" && ccall_nobox("w_loc_line_for_offset", -99, 0) == 1
      file_id = ccall_nobox("w_loc_register_source_text", manifest[:path], nil)
    else
      if source == nil
        source = read_input(manifest[:path])
        if source == nil
          return nil
        source = ccall("w_algebra_rewrite_source", source)
      # Parser registers the post-shebang-rewrite source layout. Reconstruct the
      # same codepoint-indexed table in this process before restoring locations.
      location_source = strip_bash_shebang(source)
      file_id = ccall_nobox("w_loc_register_source_text", manifest[:path], location_source)
    if file_id <= 0
      return nil
    entry = ccall("w_core_cache_read_rebase_locations", probe[:ast_path], manifest[:file_id], file_id)
    if type(entry) != "Hash" || entry[:version] != persistent_parse_cache_version() || entry[:path] != manifest[:path] || entry[:compiler] != manifest[:compiler] || entry[:schema_hash] != w_ast_schema_hash_tungsten() || entry[:fingerprint] != manifest[:fingerprint] || entry[:file_id] != manifest[:file_id]
      return nil
    ast = entry[:ast]
    if ast == nil || !is_ast_node?(ast) || ast_kind(ast) != :program
      return nil
    ast

  -> accept_persistent_parse_cache(resolved, ast, stat, fingerprint)
    if memory_parse_cache_enabled?
      loader_parse_cache_state[:entries][resolved] = {
        path: resolved,
        mtime: stat[:mtime],
        ctime: stat[:ctime],
        size: stat[:size],
        fingerprint: fingerprint,
        ast: ast
      }
      return ast_deep_clone(ast)
    ast

  -> read_persistent_parse_cache(resolved)
    if !persistent_parse_cache_enabled?
      return nil
    stat = persistent_parse_cache_stat(resolved)
    if !persistent_parse_cache_worthwhile?(stat)
      @persistent_parse_cache_probes[resolved] = :bypass
      loader_parse_cache_state[:disk_bypasses] = loader_parse_cache_state[:disk_bypasses] + 1
      return nil
    paths = persistent_parse_cache_paths(resolved)
    if paths == nil
      @persistent_parse_cache_probes[resolved] = false
      return nil
    manifest = ccall("w_core_cache_read", paths[:manifest])
    if !persistent_parse_manifest_base_valid?(manifest, resolved)
      @persistent_parse_cache_probes[resolved] = false
      return nil
    probe = {manifest: manifest, ast_path: paths[:ast], manifest_path: paths[:manifest]}
    @persistent_parse_cache_probes[resolved] = probe
    if @inputs != nil || !persistent_parse_stat_matches?(manifest, stat)
      return nil
    ast = persistent_parse_restore(probe)
    if ast == nil
      @persistent_parse_cache_probes[resolved] = false
      return nil
    loader_parse_cache_state[:disk_hits] = loader_parse_cache_state[:disk_hits] + 1
    loader_parse_cache_state[:disk_used].push(probe[:ast_path])
    loader_parse_cache_state[:disk_used].push(probe[:manifest_path])
    accept_persistent_parse_cache(resolved, ast, stat, manifest[:fingerprint])

  -> read_persistent_parse_cache_fingerprint(resolved, source)
    if !persistent_parse_cache_enabled?
      return nil
    probe = @persistent_parse_cache_probes[resolved]
    if probe == :bypass
      return nil
    if probe == nil || probe == false
      loader_parse_cache_state[:disk_misses] = loader_parse_cache_state[:disk_misses] + 1
      return nil
    fingerprint = wyhash64_hex_string(source)
    manifest = probe[:manifest]
    if manifest[:fingerprint] != fingerprint
      loader_parse_cache_state[:disk_misses] = loader_parse_cache_state[:disk_misses] + 1
      return nil
    ast = persistent_parse_restore(probe, source)
    stat = persistent_parse_cache_stat(resolved)
    if ast == nil || stat == nil
      loader_parse_cache_state[:disk_misses] = loader_parse_cache_state[:disk_misses] + 1
      return nil
    if !persistent_parse_stat_matches?(manifest, stat)
      manifest[:mtime] = stat[:mtime].to_s()
      manifest[:ctime] = stat[:ctime].to_s()
      manifest[:size] = stat[:size].to_s()
      ccall("w_core_cache_write", probe[:manifest_path], manifest)
    loader_parse_cache_state[:disk_hits] = loader_parse_cache_state[:disk_hits] + 1
    loader_parse_cache_state[:disk_fingerprint_hits] = loader_parse_cache_state[:disk_fingerprint_hits] + 1
    loader_parse_cache_state[:disk_used].push(probe[:ast_path])
    accept_persistent_parse_cache(resolved, ast, stat, fingerprint)

  -> write_persistent_parse_cache(resolved, source, ast, file_id)
    if !persistent_parse_cache_enabled?
      return ast
    paths = persistent_parse_cache_paths(resolved)
    stat = persistent_parse_cache_stat(resolved)
    dir = cache_dir()
    if !persistent_parse_cache_worthwhile?(stat) || paths == nil || dir == nil || ccall("__w_mkdir_p", dir) != true
      return ast
    fingerprint = wyhash64_hex_string(source)
    entry = {version: persistent_parse_cache_version(), path: resolved, compiler: persistent_parse_compiler_identity(), schema_hash: w_ast_schema_hash_tungsten(), fingerprint: fingerprint, file_id: file_id, ast: ast}
    manifest = {version: persistent_parse_cache_version(), path: resolved, compiler: persistent_parse_compiler_identity(), schema_hash: w_ast_schema_hash_tungsten(), fingerprint: fingerprint, file_id: file_id, mtime: stat[:mtime].to_s(), ctime: stat[:ctime].to_s(), size: stat[:size].to_s()}
    if ccall("w_core_cache_write", paths[:ast], entry) == true && ccall("w_core_cache_write", paths[:manifest], manifest) == true
      loader_parse_cache_state[:disk_stores] = loader_parse_cache_state[:disk_stores] + 1
    ast

  -> parse_cache_verbose_text
    if !memory_parse_cache_enabled? && !persistent_parse_cache_enabled?
      return nil
    hits = loader_parse_cache_state[:hits] - @parse_cache_hits_start
    misses = loader_parse_cache_state[:misses] - @parse_cache_misses_start
    fingerprint_hits = loader_parse_cache_state[:fingerprint_hits] - @parse_cache_fingerprint_hits_start
    disk_hits = loader_parse_cache_state[:disk_hits] - @parse_cache_disk_hits_start
    disk_misses = loader_parse_cache_state[:disk_misses] - @parse_cache_disk_misses_start
    disk_fingerprint_hits = loader_parse_cache_state[:disk_fingerprint_hits] - @parse_cache_disk_fingerprint_hits_start
    disk_stores = loader_parse_cache_state[:disk_stores] - @parse_cache_disk_stores_start
    disk_bypasses = loader_parse_cache_state[:disk_bypasses] - @parse_cache_disk_bypasses_start
    if hits == 0 && misses == 0 && disk_hits == 0 && disk_misses == 0 && disk_stores == 0 && disk_bypasses == 0
      return nil
    text = "  frontend parse cache: memory " + hits.to_s() + " hits, " + misses.to_s() + " misses"
    if fingerprint_hits > 0 || disk_fingerprint_hits > 0
      text = text + " (" + fingerprint_hits.to_s() + "/" + disk_fingerprint_hits.to_s() + " fingerprint)"
    text = text + "; disk " + disk_hits.to_s() + " hits, " + disk_misses.to_s() + " misses, " + disk_stores.to_s() + " stores, " + disk_bypasses.to_s() + " small bypasses"
    text

  # Parse the shell-wrapper-exported TUNGSTEN_SERVICE_BINDINGS env var.
  # Format: "name1=bit1,name2=bit2". Missing/empty → empty hash.
  # e.g. "json=tungsten-json,yaml=tungsten-yaml" →
  #   {"json" => "tungsten-json", "yaml" => "tungsten-yaml"}
  -> parse_service_bindings(raw)
    bindings = {}
    if raw == nil || raw == ""
      return bindings
    pairs = raw.split(",")
    i = 0
    while i < pairs.size()
      pair = pairs[i]
      eq_idx = pair.index("=")
      if eq_idx != nil
        key = pair.slice(0, eq_idx)
        val = pair.slice(eq_idx + 1, pair.size() - eq_idx - 1)
        if key != "" && val != ""
          bindings[key] = val
      i += 1
    bindings

  -> canonical_service_bindings(bindings)
    # Sorted deliberately (NOT an iteration-order workaround): the env
    # string's pair order is caller-controlled, and the canonical form
    # must be identical regardless of how the pairs were written.
    keys = bindings.keys().sort()
    parts = []
    i = 0
    while i < keys.size()
      key = keys[i]
      parts.push(key + "=" + bindings[key])
      i += 1
    parts.join(",")

  -> begin_program_manifest
    @manifest_files = []
    @manifest_poisoned = false
    @runtime_id = runtime_identity()
    @cacheable = @runtime_id.starts_with?("ruby ")
    # Manifest recording engages for the ruby AST cache AND the compiled
    # driver's incremental binary/Core caches. Stage 0 implements the same
    # nanosecond file metadata boundary so its cold lowering order and Core
    # reachability decision remain byte-identical with the native stage.
    @manifest_wanted = @cacheable || @runtime_id in ("compiled-runtime" "tungsten-c")
    nil

  -> load_program_ast(path, from_file = nil, use_node = nil)
    resolved = resolve_path(path, from_file)

    if from_file == nil
      @loaded_files = []
      @use_stack = []
      begin_program_manifest()

      cached = read_ast_cache(resolved)
      if cached != nil
        # Cached programs have already been flattened/autoloaded, but contract
        # validation is deliberately not cached: its guarantees must survive a
        # compiler upgrade that tightens the closed-world checks.
        autoload_registry(resolved)
        validate_program_contracts(cached.expressions, resolved)
        return cached

    # A `use` resolving to a file whose expressions are still being spliced
    # is a cycle (a.w -> b.w -> a.w). The dedup below would swallow it
    # silently and the missing definitions would surface far downstream as
    # unresolved names; report it at the offending `use` instead. A file
    # used twice from two non-cyclic places is not on the stack and stays
    # a silent dedup.
    if @use_stack.include?(resolved)
      raise load_cycle_error(resolved, from_file, use_node)

    if @loaded_files.include?(resolved)
      return Tungsten:AST:Program.new([])

    @loaded_files.push(resolved)
    @use_stack.push(resolved)
    record_manifest_file(resolved)
    if @verbose && env("DEBUG_LOADS") == "1"
      << "  load " + display_path(resolved)

    ast = read_memory_parse_cache(resolved)
    if ast == nil
      ast = read_persistent_parse_cache(resolved)
    if ast == nil
      source = read_input(resolved)
      if source == nil
        raise compile_error(:E_LOAD_MISSING_FILE, "Could not load '" + path + "' (resolved to '" + resolved + "')", from_file, 1, 1)
      source = ccall("w_algebra_rewrite_source", source)
      ast = read_memory_parse_cache_fingerprint(resolved, source)
      if ast == nil
        ast = read_persistent_parse_cache_fingerprint(resolved, source)
      if ast == nil
        lexer = Lexer.new(source, resolved)
        token_count = lexer.tokenize()
        parser = Parser.new(token_count, lexer.packed_tokens, source, lexer.values, lexer.line_at, lexer.col_at, lexer.file).set_chars(lexer.chars)
        ast = parser.parse()
        write_memory_parse_cache(resolved, source, ast)
        write_persistent_parse_cache(resolved, source, ast, parser.file_id)
    validate_contract_locations(ast.expressions, resolved, from_file)

    expressions = []
    i = 0
    while i < ast.expressions.size()
      expr = ast.expressions[i]
      if ast_kind(expr) == :use
        imported = load_program_ast(expr.path, resolved, expr)
        imported.expressions.each -> (imported_expr)
          expressions.push(imported_expr)
      else
        # Explicit inclusion counts even without a subsequent reference.
        # Autoload can bring in unrelated declarations from the same file.
        if use_node != nil && ast_get(expr, :deprecation) != nil && ast_kind(expr) in (:module_def :class_def)
          ast_set(expr, :explicit_use, true)
        expressions.push(expr)
      i += 1
    @use_stack.pop

    ast = Tungsten:AST:Program.new(expressions)
    if from_file == nil
      # BigInt comparison and bitwise arithmetic are runtime support, not
      # demand-loaded class methods. Integer values can enter through opaque
      # native boundaries and runtime-internal callers without any BigInt name
      # or relevant syntax in the source AST. Always prepend the small native
      # support modules so every production binary supplies their strong
      # source seams; the runtime's weak C bodies remain only stage0/bootstrap
      # defaults and differential oracles. Loading these modules through the
      # normal path also records and deduplicates them.
      compare_support = load_program_ast("core/numeric/big_int_compare", resolved)
      bitwise_support = load_program_ast("core/numeric/big_int_bitwise", resolved)
      has_compare_support = compare_support != nil && compare_support.expressions.size() > 0
      has_bitwise_support = bitwise_support != nil && bitwise_support.expressions.size() > 0
      if has_compare_support || has_bitwise_support
        with_support = []
        if compare_support != nil
          compare_support.expressions.each -> (support_expr)
            with_support.push(support_expr)
        if bitwise_support != nil
          bitwise_support.expressions.each -> (support_expr)
            with_support.push(support_expr)
        expressions.each -> (program_expr)
          with_support.push(program_expr)
        expressions = with_support
        ast = Tungsten:AST:Program.new(expressions)
      ast = autoload_pass(ast, resolved)
      validate_program_contracts(ast.expressions, resolved)
      write_ast_cache(resolved, ast)
      lin_env = env("TUNGSTEN_AST_LINEARIZE")
      if @runtime_id == "compiled-runtime" && !memory_parse_cache_enabled? && lin_env != "0"
        disk_misses = loader_parse_cache_state[:disk_misses] - @parse_cache_disk_misses_start
        if lin_env == "1" || disk_misses > 0 || !persistent_parse_cache_enabled?
          ast = Tungsten:AST:Store.linearize(ast)
    ast

  -> tungsten_contract_name(node)
    if node == nil || !is_ast_node?(node) || ast_kind(node) != :call
      return nil
    receiver = node.receiver
    if receiver == nil || !is_ast_node?(receiver) || ast_kind(receiver) != :class_ref || receiver.name != "Tungsten"
      return nil
    if node.name in ("PROTECT_THE_CORE!" "STOP_THE_PRESS!" "LOCK_THE_DOORS!")
      return node.name
    nil

  # Contracts belong to the executable that owns the process. A dependency
  # may document that it works under a closed world, but it cannot silently
  # close its caller's method tables or opt the caller into Core assumptions.
  -> validate_contract_locations(expressions, resolved, from_file)
    i = 0
    while i < expressions.size()
      node = expressions[i]
      contract = tungsten_contract_name(node)
      if contract != nil
        if node.args == nil || node.args.size() != 0 || node.block != nil
          raise compile_error_for_node(:E_CONTRACT_ARITY, "Tungsten." + contract + " takes no arguments or block", resolved, node)
        if from_file != nil
          raise compile_error_for_node(:E_CONTRACT_DEPENDENCY, "Tungsten." + contract + " may only be declared by the entry program", resolved, node)
      i += 1
    nil

  -> loader_core_source?(node)
    path = ast_get(node, :source_path)
    if path == nil
      return false
    text = "" + path
    if text.starts_with?("core/runtime/") || text.index("/core/runtime/") != nil
      return false
    if @core_root != nil
      prefix = @core_root + "/core/"
      if text.size() >= prefix.size() && text.slice(0, prefix.size()) == prefix
        return true
    root = env("TUNGSTEN_ROOT")
    if root != nil
      prefix = root + "/core/"
      if text.size() >= prefix.size() && text.slice(0, prefix.size()) == prefix
        return true
    text.size() >= 5 && text.slice(0, 5) == "core/"

  -> definition_contract_key(node)
    kind = ast_kind(node)
    if kind in (:class_def :module_def :trait_def)
      return "type:" + node.name
    if kind in (:fn_def :method_def)
      arity = 0
      if node.params != nil
        arity = node.params.size()
      return "fn:" + node.name + "/" + arity.to_s()
    nil

  # PROTECT_THE_CORE! is a checked assertion, not an advisory hint. Reject a
  # user reopen/replacement before lowering can consume a stable Core fact.
  # STOP_THE_PRESS! is a type-universe barrier: later reopens of an already
  # known type may add methods, but no new class/module/trait name may appear.
  # LOCK_THE_DOORS! is the stronger source barrier: every definition must
  # precede it. The AOT compiler can then register the complete set and close
  # the runtime tables once, before executing user statements.
  -> validate_program_contracts(expressions, resolved)
    protect_core = false
    stop_seen = false
    lock_seen = false
    known_types = {}
    core_keys = {}
    i = 0
    while i < expressions.size()
      node = expressions[i]
      contract = tungsten_contract_name(node)
      if contract == "PROTECT_THE_CORE!"
        protect_core = true
      elsif contract == "STOP_THE_PRESS!"
        stop_seen = true
      elsif contract == "LOCK_THE_DOORS!"
        stop_seen = true
        lock_seen = true
      elsif lock_seen
        key = definition_contract_key(node)
        if key != nil
          path = ast_get(node, :source_path)
          if path == nil
            path = resolved
          raise compile_error_for_node(:E_CONTRACT_LOCK_ORDER, "method and type definitions must appear before Tungsten.LOCK_THE_DOORS!", path, node)
      elsif stop_seen && ast_kind(node) in (:class_def :module_def :trait_def) && known_types[node.name] != true
        path = ast_get(node, :source_path)
        if path == nil
          path = resolved
        raise compile_error_for_node(:E_CONTRACT_TYPE_ORDER, "new type definitions must appear before Tungsten.STOP_THE_PRESS!", path, node)
      key = definition_contract_key(node)
      if ast_kind(node) in (:class_def :module_def :trait_def)
        known_types[node.name] = true
      if key != nil && loader_core_source?(node)
        core_keys[key] = true
      i += 1

    if !protect_core
      return nil

    registry = @autoload_registry
    if registry == nil || registry.size() == 0
      registry = contract_core_registry(resolved)
    i = 0
    while i < expressions.size()
      node = expressions[i]
      key = definition_contract_key(node)
      if key != nil && !loader_core_source?(node)
        core_owned = core_keys[key] == true
        kind = ast_kind(node)
        if kind in (:class_def :module_def :trait_def)
          core_owned = core_owned || registry[node.name] != nil || node.name == "Tungsten"
        if core_owned
          path = ast_get(node, :source_path)
          if path == nil
            path = resolved
          raise compile_error_for_node(:E_CONTRACT_CORE_MUTATION, "Tungsten.PROTECT_THE_CORE! forbids replacing or reopening Core definition '" + node.name + "'", path, node)
      i += 1
    nil

  # Read Core ownership names even when the entry program explicitly `use`s
  # core/tungsten.w. The ordinary autoloader intentionally returns an empty
  # registry in that case, but PROTECT_THE_CORE still must recognize an
  # unloaded Core name as Core-owned.
  -> contract_core_registry(base_resolved)
    if @contract_core_registry != nil
      return @contract_core_registry
    if @core_root == nil
      parts = base_resolved.split("/")
      parts.pop()
      @core_root = find_core_root(parts.join("/"))
    registry = {}
    if @core_root == nil || @core_root == ""
      @contract_core_registry = registry
      return registry
    registry_path = @core_root + "/core/tungsten.w"
    source = read_input(registry_path)
    if source != nil
      lexer = Lexer.new(source, registry_path)
      token_count = lexer.tokenize()
      parser = Parser.new(token_count, lexer.packed_tokens, source, lexer.values, lexer.line_at, lexer.col_at, lexer.file).set_chars(lexer.chars)
      parsed = parser.parse()
      extract_autoload_entries(parsed.expressions, registry)
    @contract_core_registry = registry
    registry

  # Lazy iterative autoload. After the entry-file's recursive `:use` walk
  # produces `ast`, scan for unresolved class/trait references whose names
  # appear in core/tungsten.w's `auto :Name, "path"` registry. Load each
  # missing file once, append its expressions, and rescan — newly-loaded
  # files often introduce further references (e.g. core/array.w → Enumerable).
  -> autoload_pass(ast, base_resolved, fast_loaded = nil)
    # TUNGSTEN_C_FAST_PARSE bootstrap: the C fast-loader inlines the whole
    # use-graph itself, bypassing load_program_ast's bookkeeping, then
    # re-enters here. It hands the inlined file list over so this pass
    # doesn't re-load a module the flatten already included — a re-load
    # duplicates every definition in it (e.g. `use core/numeric/big_int`
    # at the compiler's top produced duplicate __bigint_* fns).
    if fast_loaded != nil
      @loaded_files = []
      @use_stack = []
      begin_program_manifest()
      manifest_seen = {}
      fli = 0
      while fli < fast_loaded.size()
        loaded_path = fast_loaded[fli]
        @loaded_files.push(loaded_path)
        # fast_loaded also carries relative aliases used solely for Loader's
        # duplicate-load checks. The first spelling for each file is its
        # canonical absolute path; only those belong in the source manifest.
        if loaded_path.starts_with?("/") && manifest_seen[loaded_path] != true
          record_manifest_file(loaded_path)
          manifest_seen[loaded_path] = true
        fli += 1
    if env("TUNGSTEN_RUNTIME_SLICE") == "1"
      return ast
    registry = autoload_registry(base_resolved)
    if registry == nil
      return ast
    @autoload_loaded = {}
    # Working copy, not an alias — `ast.expressions` is immutable once
    # frozen into the Program's slot, but this loop accumulates newly
    # autoloaded files into `expressions` across up to 64 iterations.
    # The function builds a fresh Program from `reordered` at the end
    # regardless, so `ast` itself is never written back to.
    expressions = []
    ast.expressions.each -> (e)
      expressions.push(e)
    user_count = expressions.size()
    # [start, count] per autoloaded file so the final reorder can reverse
    # at file granularity (see below).
    blocks = []
    iteration = 0
    # Deep autoload walk watermark: each iteration only recurses into
    # expressions appended since the last one. Re-walking already-scanned
    # expressions is pure waste — any autoload name they reference was either
    # collected in an earlier iteration (and is now loaded or marked in
    # @autoload_loaded, so consider_autoload_name filters it) or was never in
    # the registry. New pending names can only come from newly-loaded files.
    # The lighter whole-program passes (collect_defined_names, the array-
    # necessity analysis inside collect_unresolved_autoload_names) still see
    # everything. This turns the fixpoint from O(iterations x total AST) into
    # a single pass over each expression — the autoload walker was the hottest
    # function in a compile.
    walked = 0
    defined = {}
    defined_walked = 0
    while iteration < 64
      while defined_walked < expressions.size()
        de = expressions[defined_walked]
        if ast_kind(de) == :class_def && de.name != nil
          defined[de.name] = true
        elsif ast_kind(de) == :trait_def && de.name != nil
          defined[de.name] = true
        defined_walked += 1
      pending = collect_unresolved_autoload_names(expressions, walked, defined, registry)
      walked = expressions.size()
      if env("DEBUG_AUTOLOAD") == "1"
        ccall("w_eputs", "autoload iter " + iteration.to_s() + " pending=" + pending.size().to_s() + " exprs=" + expressions.size().to_s())
      if pending.size() == 0
        break
      pi = 0
      while pi < pending.size()
        name = pending[pi]
        if env("DEBUG_AUTOLOAD") == "1"
          ccall("w_eputs", "  pending name=" + name.to_s())
        if @autoload_loaded[name] != true
          @autoload_loaded[name] = true
          path = registry[name]
          # A core file the manifest names must load. A failure here (a
          # parse error, a missing file, a contract violation) is a broken
          # toolchain, so it is reported where it happened instead of being
          # skipped: a skipped load left the program without the class it
          # named, which surfaced far away as invalid IR (`@class.Integer`
          # undefined) or as a class silently missing its core methods,
          # and hid a lexer regression that broke every algebra class.
          loaded = load_program_ast("core/" + path, base_resolved)
          if loaded != nil
            block_start = expressions.size()
            li = 0
            while li < loaded.expressions.size()
              expressions.push(loaded.expressions[li])
              li += 1
            blocks.push([block_start, loaded.expressions.size()])
        pi += 1
      iteration += 1
    # Reorder so autoloaded class defs come before user code that inherits
    # from them: `+ Foo < Object` would otherwise reference @class.Object
    # before Object's class_new ran. Autoload pulls in top-down order
    # (user-referenced first, then their deps), so the deepest dependency
    # was loaded LAST — reversing the autoloaded tail puts roots first,
    # which is what class creation needs. The reverse is at FILE-BLOCK
    # granularity: each autoloaded file keeps its own declaration order
    # (an orchestrator like core/dynamics.w splices `use`d workers with
    # parents before children — an expression-level reverse would run
    # child class_new before its parent and leave a nil superclass).
    reordered = []
    bi = blocks.size() - 1
    while bi >= 0
      bstart = blocks[bi][0]
      bcount = blocks[bi][1]
      k = 0
      while k < bcount
        reordered.push(expressions[bstart + k])
        k += 1
      bi -= 1
    ui = 0
    while ui < user_count
      reordered.push(expressions[ui])
      ui += 1
    Tungsten:AST:Program.new(reordered)

  -> autoload_registry(base_resolved)
    if @autoload_registry != nil
      return @autoload_registry
    parts = base_resolved.split("/")
    parts.pop()
    base_dir = parts.join("/")
    project_root = find_core_root(base_dir)
    if project_root == ""
      return nil
    @core_root = project_root
    loader_warn_split_toolchain(project_root)
    registry_path = project_root + "/core/tungsten.w"
    if !resolution_file?(registry_path)
      return nil
    if @loaded_files.include?(registry_path)
      # Caller already loaded it — registry already merged inline, skip.
      @autoload_registry = {}
      return @autoload_registry
    source = read_input(registry_path)
    if source == nil
      return nil
    lexer = Lexer.new(source, registry_path)
    token_count = lexer.tokenize()
    parser = Parser.new(token_count, lexer.packed_tokens, source, lexer.values, lexer.line_at, lexer.col_at, lexer.file).set_chars(lexer.chars)
    parsed = parser.parse()
    registry = {}
    extract_autoload_entries(parsed.expressions, registry)
    @autoload_registry = registry
    autoload_class_names[:registry] = registry
    record_manifest_file(registry_path)
    registry

  -> extract_autoload_entries(exprs, registry)
    i = 0
    while i < exprs.size()
      e = exprs[i]
      if ast_kind(e) == :class_def && e.name == "Tungsten" && e.body != nil
        bj = 0
        while bj < e.body.size()
          n = e.body[bj]
          if ast_kind(n) == :call && n.name == "auto" && n.args != nil && n.args.size() == 2
            sym = n.args[0]
            path = n.args[1]
            if ast_kind(sym) == :symbol && ast_kind(path) == :string
              registry[sym.value] = path.value
          bj += 1
      i += 1

  -> collect_defined_names(exprs)
    defined = {}
    i = 0
    while i < exprs.size()
      e = exprs[i]
      if ast_kind(e) == :class_def && e.name != nil
        defined[e.name] = true
      elsif ast_kind(e) == :trait_def && e.name != nil
        defined[e.name] = true
      i += 1
    defined

  -> collect_unresolved_autoload_names(exprs, start, defined, registry)
    # Decide whether an array literal should pull in the Array class. The
    # literal alone needs Array only for class/Enumerable methods the runtime
    # WArray and the compiler's inline-iterator lowering don't cover (uniq,
    # zip, flatten, sort, +, <<, ==, …). A program that builds an array and
    # only ever drives it with inlined scalar iterators (any?/all?/none?/
    # count/find/detect) needs none of that — autoloading Array there drags
    # the whole Enumerable/Array/Hash tower (w_add / w_closure_new method
    # bodies) into a program that never calls them. `array_class_needed?` is
    # SOUND-by-overapproximation: it returns false ONLY when every array
    # literal is provably used in that inlined-iterator-only shape, and true
    # for anything it can't prove (unknown node, escape, non-safe method).
    if defined["Array"] == true || @autoload_loaded["Array"] == true || registry["Array"] == nil
      @array_needed = false
    else
      @array_needed = array_class_needed?(exprs)
    # Source-defined Array methods have no runtime fallback, and an Array can
    # enter through argv/a parameter without any literal or class reference.
    # Scan call names only until the first such method schedules Array. Later
    # autoload iterations see Array in @autoload_loaded and skip the guard.
    @array_source_method_unresolved = defined["Array"] != true && registry["Array"] != nil && @autoload_loaded["Array"] != true
    # Source-defined Float leaves have no runtime fallback. A Float can arrive
    # through a parameter or native call without a literal or class reference,
    # so schedule its class on the first matching method name.
    @float_source_method_unresolved = defined["Float"] != true && registry["Float"] != nil && @autoload_loaded["Float"] != true
    # Decimal's portable source leaves (normalization, reciprocal, and the
    # transcendental facade) likewise need the class even when a packed or
    # heap Decimal crosses an untyped boundary. Its primitive conversions and
    # rounding methods remain native IC rows and do not need this trigger.
    @decimal_source_method_unresolved = defined["Decimal"] != true && registry["Decimal"] != nil && @autoload_loaded["Decimal"] != true
    @regex_match_source_method_unresolved = defined["RegexMatch"] != true && registry["RegexMatch"] != nil && @autoload_loaded["RegexMatch"] != true
    # BigInt#to_i is likewise source-defined identity and a heap BigInt can
    # cross a parameter/native boundary without a literal in this AST.
    @bigint_to_i_unresolved = defined["BigInt"] != true && registry["BigInt"] != nil && @autoload_loaded["BigInt"] != true
    # The complete method list of the integer classes, and what the other real
    # numbers inherit: see the sends below.
    @integer_source_method_unresolved = registry["Int"] != nil && registry["BigInt"] != nil && (@autoload_loaded["Int"] != true || @autoload_loaded["BigInt"] != true)
    @real_source_method_unresolved = registry["Float"] != nil && registry["Decimal"] != nil && (@autoload_loaded["Float"] != true || @autoload_loaded["Decimal"] != true)
    # BigInts also cross literal, promotion, parameter, and native boundaries
    # without a reliable receiver-class node. Their five representation-only
    # predicates and in-place sign operations now live in source, so schedule
    # BigInt on the first matching spelling and collapse the guard for the
    # remainder of this walk/pass.
    @bigint_predicates_unresolved = defined["BigInt"] != true && registry["BigInt"] != nil && @autoload_loaded["BigInt"] != true
    # String and Symbol share runtime dispatch key 0xF9 and may arrive through
    # parameters, native calls, or rope-producing expressions. A one-shot
    # method-name gate is the sound registration boundary for their
    # deliberately tiny source facade.
    @string_source_method_unresolved = defined["String"] != true && registry["String"] != nil && @autoload_loaded["String"] != true
    # Opaque synchronization handles have no reliable receiver-class evidence
    # in the AST. Only the four bounded source leaves participate; ubiquitous
    # or hard-fatal native selectors deliberately keep their IC fallback.
    @atomic_source_method_unresolved = defined["Atomic"] != true && registry["Atomic"] != nil && @autoload_loaded["Atomic"] != true
    @channel_source_method_unresolved = defined["Channel"] != true && registry["Channel"] != nil && @autoload_loaded["Channel"] != true
    @thread_source_method_unresolved = defined["Thread"] != true && registry["Thread"] != nil && @autoload_loaded["Thread"] != true
    # Keep Mmap call-name triggers separate. size is common but already retained
    # under its deliberately tiny facade. The typed-view names are narrow
    # enough to cover unknown native/parameter boundaries without the unsound
    # provenance assumptions that `[]` or `close` would require.
    @mmap_size_unresolved = defined["Mmap"] != true && registry["Mmap"] != nil && @autoload_loaded["Mmap"] != true
    mmap_missing = defined["Mmap"] != true && registry["Mmap"] != nil && @autoload_loaded["Mmap"] != true
    big_array_missing = defined["BigArray"] != true && registry["BigArray"] != nil && @autoload_loaded["BigArray"] != true
    @mmap_typed_view_unresolved = mmap_missing || big_array_missing
    @big_array_view_unresolved = big_array_missing
    seen = {}
    pending = []
    i = start
    while i < exprs.size()
      collect_autoload_refs(exprs[i], defined, registry, seen, pending)
      i += 1
    pending

  # --- Array-autoload necessity analysis (see collect_unresolved_autoload_names) ---

  # Scalar/element-returning iterators the compiler inlines for a plain array
  # without consulting the Array class. Verified: each result is bool/int/an
  # element — never a fresh array — so the result can't transitively need the
  # class. `each` is excluded (it returns the array itself).
  -> arr_safe_iter?(name)
    name in ("any?" "all?" "none?" "count" "find" "detect")

  -> array_class_needed?(exprs)
    arr_vars = {}
    other_assign = {}
    collect_arr_literal_vars_list(exprs, arr_vars, other_assign)
    # A var assigned anything besides a scalar-element array literal is not a
    # clean array binding — drop it so its uses fall to the conservative path.
    names = arr_vars.keys()
    ni = 0
    while ni < names.size()
      if other_assign[names[ni]] == true
        arr_vars[names[ni]] = nil
      ni += 1
    st = {needed: false}
    scan_arr_safety_list(exprs, arr_vars, st)
    st[:needed]

  # True iff every element of an array literal is a scalar literal (so the
  # array is a flat int/string/… array, never an array-of-arrays whose
  # element results could themselves need the class).
  -> arr_literal_all_scalar?(node)
    els = node.elements
    if els == nil
      return true
    i = 0
    while i < els.size()
      e = els[i]
      if !is_ast_node?(e)
        return false
      if ast_kind(e) in (:int :float :string :bool :char :symbol :nil :decimal)
        nil
      else
        return false
      i += 1
    true

  -> collect_arr_literal_vars_list(nodes, arr_vars, other_assign)
    if nodes == nil
      return nil
    # A "list" field is not always a list: rescue_expr.body (postfix
    # `rescue`) holds a single packed node, and .size() on an AST node is
    # nil — `i < nil` raises in the compiled compiler. Route single nodes
    # through the node walker (which forwards real arrays back here),
    # mirroring the puts/value convention in scan_arr_safety_node.
    if is_ast_node?(nodes)
      collect_arr_literal_vars_node(nodes, arr_vars, other_assign)
      return nil
    i = 0
    while i < nodes.size()
      collect_arr_literal_vars_node(nodes[i], arr_vars, other_assign)
      i += 1

  -> collect_arr_literal_vars_node(node, arr_vars, other_assign)
    if !is_ast_node?(node)
      if type(node) == "Array"
        collect_arr_literal_vars_list(node, arr_vars, other_assign)
      return nil
    t = ast_kind(node)
    # @fastmath / @strictmath / Math.promote blocks are plain hash nodes that
    # answer only subscript access, not the method-style `.body` the recursion
    # below uses (calling `.body` on the hash raises). Recurse via subscript.
    if t in (:fastmath_block :strictmath_block :overflow_block)
      collect_arr_literal_vars_list(node[:body], arr_vars, other_assign)
      return nil
    if t == :assign && node.target != nil && ast_kind(node.target) == :var
      v = node.value
      if v != nil && is_ast_node?(v) && ast_kind(v) == :array && arr_literal_all_scalar?(v)
        arr_vars[node.target.name] = true
      else
        other_assign[node.target.name] = true
    if t == :compound_assign && node.target != nil && ast_kind(node.target) == :var
      other_assign[node.target.name] = true
    # Recurse into bodies/children to find nested assignments.
    collect_arr_literal_vars_list(node.body, arr_vars, other_assign)
    collect_arr_literal_vars_list(node.then_body, arr_vars, other_assign)
    collect_arr_literal_vars_list(node.else_body, arr_vars, other_assign)
    collect_arr_literal_vars_list(node.expressions, arr_vars, other_assign)
    if node.value != nil && is_ast_node?(node.value)
      collect_arr_literal_vars_node(node.value, arr_vars, other_assign)
    nil

  -> scan_arr_safety_list(nodes, arr_vars, st)
    if nodes == nil
      return nil
    if st[:needed] == true
      return nil
    i = 0
    while i < nodes.size()
      scan_arr_safety_node(nodes[i], arr_vars, st)
      i += 1

  -> scan_arr_safety_node(node, arr_vars, st)
    if st[:needed] == true
      return nil
    if node == nil
      return nil
    if !is_ast_node?(node)
      if type(node) == "Array"
        scan_arr_safety_list(node, arr_vars, st)
      return nil
    t = ast_kind(node)
    case t
    when :int, :float, :string, :bool, :nil, :symbol, :char, :decimal
      return nil
    when :var
      # An array-var reaching here is NOT a safe-iterator receiver (those are
      # consumed in the :call arm) — treat it as an escape that may need the class.
      if arr_vars[node.name] == true
        st[:needed] = true
      return nil
    when :array
      # An array literal anywhere except a tracked `V = [scalars]` assignment
      # (handled in :assign) is an unproven use.
      st[:needed] = true
      return nil
    when :program
      scan_arr_safety_list(node.expressions, arr_vars, st)
      return nil
    when :assign
      tgt = node.target
      val = node.value
      if tgt != nil && ast_kind(tgt) == :var && arr_vars[tgt.name] == true && val != nil && is_ast_node?(val) && ast_kind(val) == :array
        # The tracking assignment: literal is all-scalar (proven at collect
        # time), so nothing to flag.
        return nil
      scan_arr_safety_node(tgt, arr_vars, st)
      scan_arr_safety_node(val, arr_vars, st)
      return nil
    when :compound_assign
      scan_arr_safety_node(node.target, arr_vars, st)
      scan_arr_safety_node(node.value, arr_vars, st)
      return nil
    when :call
      recv = node.receiver
      recv_is_arr_var = recv != nil && is_ast_node?(recv) && ast_kind(recv) == :var && arr_vars[recv.name] == true
      if recv_is_arr_var && arr_safe_iter?(node.name)
        # Safe inlined iterator on a tracked array — scan args/block only.
        scan_arr_safety_list(node.args, arr_vars, st)
        scan_arr_safety_node(node.block, arr_vars, st)
        return nil
      scan_arr_safety_node(recv, arr_vars, st)
      scan_arr_safety_list(node.args, arr_vars, st)
      scan_arr_safety_node(node.block, arr_vars, st)
      return nil
    when :binary_op, :and, :or
      scan_arr_safety_node(node.left, arr_vars, st)
      scan_arr_safety_node(node.right, arr_vars, st)
      return nil
    when :unary_op, :not
      scan_arr_safety_node(node.operand, arr_vars, st)
      return nil
    when :fn_def, :method_def
      scan_arr_safety_list(node.params, arr_vars, st)
      scan_arr_safety_list(node.body, arr_vars, st)
      return nil
    when :param
      scan_arr_safety_node(node.default, arr_vars, st)
      return nil
    when :block
      scan_arr_safety_list(node.body, arr_vars, st)
      return nil
    when :puts
      # puts.value may be a single print-arg node or a list of them; the
      # node dispatcher handles both (it forwards arrays to the list walker).
      scan_arr_safety_node(node.value, arr_vars, st)
      return nil
    when :return, :next, :print
      scan_arr_safety_node(node.value, arr_vars, st)
      return nil
    else
      # Unknown / not-modeled node — conservatively assume Array may be needed.
      st[:needed] = true
      return nil

  -> collect_autoload_refs(node, defined, registry, seen, pending)
    if !is_ast_node?(node) || ast_kind(node) == nil
      return nil
    t = ast_kind(node)
    # @fastmath / @strictmath scoped blocks are plain hash nodes
    # ({node:, body:}) that only live until lowering. Recurse into the body
    # via subscript (hash nodes don't answer the method-style `.args` /
    # `.body` accessors the generic field-probe below uses — calling `.args`
    # on the hash raises) so class refs inside the block still autoload.
    if t in (:fastmath_block :strictmath_block :overflow_block)
      mblock_body = node[:body]
      if mblock_body != nil
        mbi = 0
        while mbi < mblock_body.size()
          collect_autoload_refs(mblock_body[mbi], defined, registry, seen, pending)
          mbi += 1
      return nil
    if t == :trait_include && node.name != nil
      consider_autoload_name(node.name, defined, registry, seen, pending)
    # A handler can receive a runtime failure (division by zero, undefined
    # method, ...), which the runtime raises as an instance of the matching
    # core error class WHEN that class is linked. Link the whole hierarchy
    # into any program that can rescue, so `rescue e: ZeroDivisionError`
    # and `e.message` work without the program naming the class first, and
    # so both engines see the same typed object. Programs without a handler
    # pay nothing — an unrescued failure is fatal either way.
    if t in (:begin :rescue_expr)
      err_names = runtime_error_class_names()
      eni = 0
      while eni < err_names.size()
        consider_autoload_name(err_names[eni], defined, registry, seen, pending)
        eni += 1
    if t == :class_def
      # `+ Name` is a reopen when Name is supplied by core. Load the core
      # definition before the user's body even though collect_defined_names
      # has already seen this declaration; otherwise the partial user class
      # suppresses autoload and replaces the primitive dispatch surface.
      consider_autoload_name(node.name, defined, registry, seen, pending, true)
      if node.superclass != nil
        consider_autoload_name(node.superclass, defined, registry, seen, pending)
    # Keep every call-specific autoload trigger in one arm. This walker visits
    # the complete AST, so repeatedly fetching `receiver`/`name` in separate
    # `t == :call` conditions is measurable on a self-host compile.
    if t == :call
      call_receiver = node.receiver
      call_name = node.name

      # Const/class-name receivers: `Array.new(...)` and
      # `ByteArray.from_array(...)` reach a class via a var receiver. A broken
      # core stub is handled by the tolerant-load block above.
      if call_receiver != nil && ast_kind(call_receiver) == :var
        consider_autoload_name(call_receiver.name, defined, registry, seen, pending)
      # ClassRef receiver — always a class reference.
      if call_receiver != nil && ast_kind(call_receiver) == :class_ref
        consider_autoload_name(call_receiver.name, defined, registry, seen, pending)

      # File's other operations stay compiler intrinsics and should not pull in
      # its full source facade. Mmap#size uniquely needs the Mmap type class,
      # which lives in core/mmap.w and is registered under Mmap itself.
      if call_receiver != nil && ast_kind(call_receiver) in (:var :class_ref) && call_receiver.name == "File" && call_name == "mmap"
        consider_autoload_name("Mmap", defined, registry, seen, pending)

      # A direct ccall can construct a value whose runtime type is visible only
      # after the call. Keep this scoped to exact known value-producing names.
      if call_receiver == nil && call_name in ("ccall" "ccall_rawargs") && node.args != nil && node.args.size() > 0
        target = node.args[0]
        if target != nil && ast_kind(target) == :string
          result_class = native_ccall_result_class(target.value)
          if result_class != nil
            consider_autoload_name(result_class, defined, registry, seen, pending)

      # argv() returns the process Array without a literal or class reference.
      if call_receiver == nil && call_name == "argv"
        consider_autoload_name("Array", defined, registry, seen, pending)

      # StringBuffer(...) is a compiler-recognized bare constructor rather
      # than a class receiver call, so its spelling is the only source-level
      # class reference. Its methods now include a source-defined size.
      if call_receiver == nil && call_name == "StringBuffer"
        consider_autoload_name("StringBuffer", defined, registry, seen, pending)

      # Every executable String source method lives in core/string.w.
      # Name-gate the complete surface behind a
      # one-shot latch: a false-positive Array#size/Object#to_s load is small,
      # while omitting any name makes a value crossing an erased/native
      # boundary fail only in compiled dispatch. String and Symbol share the
      # 0xF9 registration, so the same trigger covers both representations.
      if @string_source_method_unresolved && call_name in ("to_s" "empty?" "size" "length" "ord" "starts_with?" "ends_with?" "swapcase" "capitalize" "reverse" "chars" "bytes" "upcase" "downcase" "lpad" "rpad" "ljust" "rjust" "center" "delete" "squeeze" "tr" "ascii?" "blank?" "byte_at" "codepoints" "characters" "each_byte" "each_codepoint" "each_character" "each_line" "lines" "contains?" "count" "levenshtein" "__bytes_array" "nfc" "nfd" "nfkc" "nfkd" "nfkc_casefold" "normalize" "normalized?" "canonicalize" "canonically_equivalent?" "compat_equivalent?" "stream_safe" "valid_unicode?" "verify_unicode!" "casefold" "caseless_equal?" "casecmp" "casecmp?" "between?" "clamp" "unicode_upcase" "unicode_downcase" "unicode_titlecase" "display_width" "bidi_direction" "bidi_safe?" "scripts" "mixed_script?" "confusable_skeleton" "confusable?" "words" "unicode_words" "sentences" "line_breaks" "valid_identifier?" "encoding" "encode" "to_byte_array" "each_grapheme" "graphemes" "scan" "sub" "delete_prefix" "remove_prefix" "strip_prefix" "delete_suffix" "remove_suffix" "strip_suffix" "chomp" "partition" "rpartition" "split_once" "rsplit_once" "normalize_newlines" "lf" "indent" "dedent" "astralize" "__astral_cp" "camelize" "underscore" "snakecase" "dasherize" "humanize" "transliterate" "__cut_at_character" "__replacement_text" "__translit_fold" "parameterize" "lowercase" "uppercase" "includes?" "to_regex" "constantize" "[]=")
        consider_autoload_name("String", defined, registry, seen, pending)
        @string_source_method_unresolved = false
      if call_name in ("encoding" "encoding_id" "force_encoding" "encode" "to_byte_array" "valid_encoding?" "valid_utf8?" "valid_ascii?" "transcode" "decode" "to_string" "scrub")
        consider_autoload_name("ByteArray", defined, registry, seen, pending)
      # Lowering synthesizes a per-element call for these Symbol-to-proc forms
      # after this source-AST walk. Mirror that exact domain here so
      # :size/:length cannot bypass String registration.
      elsif @string_source_method_unresolved && call_name in ("map" "select" "reject" "count") && node.block == nil && call_receiver != nil && node.args != nil && node.args.size() == 1
        iteratee = node.args[0]
        if iteratee != nil && is_ast_node?(iteratee) && ast_kind(iteratee) == :symbol && iteratee.value in ("size" "length") && ast_kind(call_receiver) in (:range :array :var :call :map :calc)
          consider_autoload_name("String", defined, registry, seen, pending)
          @string_source_method_unresolved = false

      if @atomic_source_method_unresolved && call_name in ("increment" "decrement" "cas" "get" "set" "add" "load" "store" "exchange" "compare_exchange" "fetch_add" "fetch_sub")
        consider_autoload_name("Atomic", defined, registry, seen, pending)
        @atomic_source_method_unresolved = false
      if @channel_source_method_unresolved && call_name in ("recv" "send" "close" "receive" "try_send" "try_receive" "receive_result" "try_receive_result")
        consider_autoload_name("Channel", defined, registry, seen, pending)
        @channel_source_method_unresolved = false
      if @thread_source_method_unresolved && call_name in ("alive?" "join" "kill")
        consider_autoload_name("Thread", defined, registry, seen, pending)
        @thread_source_method_unresolved = false

      # These methods are source-defined after removal of their runtime ICs.
      # Arrays can arrive through argv, a parameter, or a native factory, so
      # no receiver-shape test can soundly cover every use.
      if @array_source_method_unresolved && call_name in ("clear" "join" "compact" "dup" "take" "drop" "reverse" "uniq" "minmax" "copy" "delete_at" "insert" "flatten")
        consider_autoload_name("Array", defined, registry, seen, pending)
        @array_source_method_unresolved = false

      if @float_source_method_unresolved && call_name in ("to_f" "to_i" "to_s" "abs" "nan?" "infinite?" "finite?" "sqrt" "ceil" "floor" "round" "sq" "truncate" "negate")
        consider_autoload_name("Float", defined, registry, seen, pending)
        @float_source_method_unresolved = false

      if @decimal_source_method_unresolved && call_receiver != nil && call_name in ("abs" "negate" "ceil" "floor" "round" "sq" "sqrt" "to_d" "to_f" "to_i" "to_s" "normalize" "reciprocal" "inv" "sin" "cos" "tan" "arcsin" "arccos" "arctan" "sinh" "cosh" "tanh" "arcsinh" "arccosh" "arctanh")
        consider_autoload_name("Decimal", defined, registry, seen, pending)
        @decimal_source_method_unresolved = false

      if @regex_match_source_method_unresolved && call_receiver != nil && call_name in ("match_data" "named_captures" "named_offsets" "post_match" "pre_match" "string" "to_regex")
        consider_autoload_name("RegexMatch", defined, registry, seen, pending)
        @regex_match_source_method_unresolved = false

      if @mmap_size_unresolved && call_name == "size"
        consider_autoload_name("Mmap", defined, registry, seen, pending)
        @mmap_size_unresolved = false

      if @mmap_typed_view_unresolved && call_name in ("as_u8" "as_u16" "as_u32" "as_u64" "as_i8" "as_i16" "as_i32" "as_i64" "as_f32" "as_f64")
        consider_autoload_name("Mmap", defined, registry, seen, pending)
        consider_autoload_name("BigArray", defined, registry, seen, pending)
        @mmap_typed_view_unresolved = false

      # The native view_at returns the same BigArray as the as_* leaves, so its result class must be loaded too
      # (2026-12-06: `.size` on a view raised "undefined method 'size' for BigArray" in a program that never called
      # as_*). Mmap's source class is not loaded for it: view_at stays a native boundary.
      if @big_array_view_unresolved && call_name == "view_at"
        consider_autoload_name("BigArray", defined, registry, seen, pending)
        @big_array_view_unresolved = false

      # Int/Integer leaf methods commonly receive literals or locals, which
      # carry no explicit class reference. The to_i spelling is shared with
      # source-only BigInt identity, so schedule that tiny class once as well.
      # The bitwise and division methods require an explicit receiver: a
      # receiverless call named "&" is BLOCK INVOCATION `&(args)` — gating
      # on it would autoload Integer/BigInt into every block-using program
      # (including the compiler itself, which broke stage identity).
      #
      # An integer that a program computes shows no more of its class than one
      # it is given, so every method of the integer classes is listed here:
      # their own, and those of Integer, Real, Number and Comparable. The
      # receiver can be a small or a big integer, so both classes are needed.
      # scripts/check-core-dispatch-contracts.rb compares the list with the
      # class sources.
      if @integer_source_method_unresolved && call_receiver != nil && call_name in ("abs" "abs!" "abs2" "between?" "binomial" "bit_count" "bit_length" "bit_set?" "cdiv" "cdivmod" "choose" "chr" "clamp" "clrbit" "cmod" "cmpabs" "combit" "congruent?" "cube" "digits" "divexact" "divisible?" "divisible_by?" "divmod" "double_factorial" "each_digit" "even?" "factor" "factorial" "fdiv" "fdivmod" "fib" "fib2" "fmod" "four?" "gcd" "gcdext" "hamdist" "hamming_distance" "invmod" "iroot" "iroot_rem" "isqrt" "isqrt_rem" "jacobi" "kronecker" "lcm" "legendre" "lucas" "lucas2" "max" "min" "modpow" "multifactorial" "neg!" "negate" "negative?" "next" "next_prime" "nextprime" "nonzero?" "odd?" "one" "one?" "perfect_power?" "perfect_square?" "popcount" "positive?" "pow" "powmod" "prev" "prev_prime" "prevprime" "prime?" "prime_12k?" "prime_30k?" "primorial" "remove_factor" "scan0" "scan1" "setbit" "sign" "size_in_base" "sizeinbase" "sq" "sqrt" "succ" "tdiv" "tdivmod" "tetrate" "three?" "tmod" "to_bytes" "to_f" "to_i" "to_s" "trailing_zeros" "tstbit" "two?" "zero" "zero?")
        consider_autoload_name("Int", defined, registry, seen, pending)
        consider_autoload_name("BigInt", defined, registry, seen, pending)
        @integer_source_method_unresolved = false

      # What a Float and a Decimal inherit from the same three.
      if @real_source_method_unresolved && call_receiver != nil && call_name in ("abs2" "between?" "clamp" "cube" "divmod" "max" "min" "negative?" "nonzero?" "one" "one?" "positive?" "sign" "zero" "zero?")
        consider_autoload_name("Float", defined, registry, seen, pending)
        consider_autoload_name("Decimal", defined, registry, seen, pending)
        @real_source_method_unresolved = false

      integer_op_send = call_receiver != nil && call_name in ("&" "|" "^" "/" "%" "divexact")
      if integer_op_send || call_name in ("to_i" "prev" "succ" "next" "zero?" "even?" "odd?" "negative?" "positive?" "sq" "sqrt" "gcd" "lcm" "chr" "pow" "modpow" "factorial" "primorial" "digits" "isqrt" "bit_length" "popcount" "bit_count" "to_s" "to_f" "abs" "prime?" "prime_12k?" "prime_30k?" "+" "-" "*")
        consider_autoload_name("Int", defined, registry, seen, pending)
        if call_name == "to_i" && @bigint_to_i_unresolved
          consider_autoload_name("BigInt", defined, registry, seen, pending)
          @bigint_to_i_unresolved = false
        # BigInt (and its base Int) supply the source bodies for these on a
        # bigint receiver. even?/odd?/... already loaded BigInt widely, so the
        # incremental cost of also loading it for the integer methods is small,
        # and it makes a standalone bigint-method program (e.g. `n.modpow(...)`
        # with no predicate) resolve instead of dispatching to Object.
        if @bigint_predicates_unresolved && (integer_op_send || call_name in ("zero?" "even?" "odd?" "negative?" "positive?" "neg!" "abs!" "abs" "gcd" "lcm" "pow" "modpow" "digits" "isqrt" "bit_length" "popcount" "bit_count" "prev" "succ" "next" "prime?" "to_f" "to_s" "+" "-" "*"))
          consider_autoload_name("BigInt", defined, registry, seen, pending)
          @bigint_predicates_unresolved = false

      # Legacy Base64 globals are source-defined bare calls.
      if call_receiver == nil && call_name in ("base64_encode" "base64_decode" "base64url_encode" "base64url_decode")
        consider_autoload_name("Base64", defined, registry, seen, pending)
    # A local BigInt annotation can lower infix arithmetic directly to
    # __w_bigint_*_src, even without a class reference or a method send.
    if t == :assign && @bigint_predicates_unresolved && node.type_hint in ("big" "bigint" "bignum")
      consider_autoload_name("BigInt", defined, registry, seen, pending)
      @bigint_predicates_unresolved = false
    # Standalone ClassRef (Integer as a bare expression): same.
    # An all-caps class (OS, HTTP, CSV) is a :var even when used as a
    # first-class value, without a call receiver to trigger autoload.
    if t == :class_ref || (t == :var && registry[node.name] != nil)
      consider_autoload_name(node.name, defined, registry, seen, pending)
      if node.name == "ARGV"
        consider_autoload_name("Array", defined, registry, seen, pending)
    if t == :var && node.name.ends_with?("!")
      consider_autoload_name("Int", defined, registry, seen, pending)
    if t == :var && node.name == "ARGV"
      consider_autoload_name("Array", defined, registry, seen, pending)
    # Literal-driven autoload: an array literal `[...]` needs Array's
    # class def (for Enumerable methods like zip/uniq that the runtime
    # WArray doesn't provide); a hash literal `{...}` needs Hash. Without
    # this, code that builds arrays via literals and then calls a pure
    # Enumerable method fails at runtime with "undefined method" because
    # array.w was never pulled in (the literal alone references no name).
    if t == :array && @array_needed != false
      consider_autoload_name("Array", defined, registry, seen, pending)
    # Typed-array constructors lower directly to WArray factories and carry no
    # Array class reference. Their public query leaves share Array's source
    # method table, so register it before the first dynamic dispatch.
    if t in (:typed_array :typed_array_new)
      consider_autoload_name("Array", defined, registry, seen, pending)
    if t in (:byte_array :byte_array_interp)
      consider_autoload_name("ByteArray", defined, registry, seen, pending)
    if t == :hash_literal
      consider_autoload_name("Hash", defined, registry, seen, pending)
    # IPv4/CIDR literals carry their runtime type without naming the IPv4
    # class in source. Once accessors and predicates have Tungsten bodies,
    # their class definition must still be registered before a literal-only
    # call such as `10.0.0.1.private?` reaches runtime dispatch.
    if t == :ip4 || t == :cidr4
      consider_autoload_name("IPv4", defined, registry, seen, pending)
    # IPv6/CIDR literals likewise carry their heap type without spelling the
    # class name; their accessors now require the source-defined type class.
    if t == :ip6 || t == :cidr6
      consider_autoload_name("IPv6", defined, registry, seen, pending)
    # Date and Datetime literals are packed Dates. Accessors live in
    # core/date.w, so a literal-only program registers Date even when the
    # source never names it.
    if t == :date || t == :datetime
      consider_autoload_name("Date", defined, registry, seen, pending)
    # A time literal lowers to Time.parse after this walk. The synthetic
    # ClassRef is not in the source AST, so register Time here or the call
    # receiver is nil.
    if t == :time
      consider_autoload_name("Time", defined, registry, seen, pending)
    # Rational literals are packed values whose accessors and conversions
    # live in core/numeric/rational.w.
    if t == :rational
      consider_autoload_name("Rational", defined, registry, seen, pending)
    if t == :color
      consider_autoload_name("Color", defined, registry, seen, pending)
    # UUID literals carry the runtime subtag without a class reference. Once
    # byte is source-defined, literal-only programs must register UUID's type
    # class before public dispatch.
    if t == :uuid
      consider_autoload_name("UUID", defined, registry, seen, pending)
    if t == :codepoint
      consider_autoload_name("Char", defined, registry, seen, pending)
    if t == :regex || t == :regex_capture
      consider_autoload_name("RegexMatch", defined, registry, seen, pending)
    # A range literal `(a..b)` references no class name, but its numeric
    # machinery — and the elementwise methods (`sq`, `cube`, …) the fused
    # pipeline's closed-form recognizer resolves by AST — lives on Number.
    # Pull it in so those method bodies are registered (mirrors Array/Hash).
    if t == :range
      consider_autoload_name("Number", defined, registry, seen, pending)
      consider_autoload_name("Range", defined, registry, seen, pending)
    # Closure values arrive from lambda/block literals, from `f(1, _)`
    # placeholders and `f/2` method references (both synthesized at
    # lowering, after this walk), and their source methods (`arity`,
    # `curry`) live in core/closure.w. Register the class whenever a
    # program can produce or interrogate a closure, so dispatch on a
    # closure receiver finds them without an explicit `use core/closure`.
    if t == :block || (t == :call && node.name in ("arity" "curry" "call"))
      consider_autoload_name("Closure", defined, registry, seen, pending)
    # A `/prime?` stage names no class, but the fused `range /prime? :count`
    # lowering (pipeline_fusion.w) counts through the sieve in
    # core/prime_sieve.w. Pull PrimeSieve in so that call resolves.
    if t == :map && node.func != nil && is_ast_node?(node.func) && ast_kind(node.func) in (:var :call) && node.func.name == "prime?"
      consider_autoload_name("PrimeSieve", defined, registry, seen, pending)
    # Recurse into EVERY child the schema declares, including nodes nested
    # inside child lists: elsif [condition, body] pairs, hash-literal
    # [key, value] entries, interpolation [tag, expr] parts, `with` bindings.
    # This walker used to probe a hand-kept field list; every position it
    # missed (rescue/ensure bodies, interpolation parts, trailing blocks,
    # postfix-rescue fallbacks, elsif arms, hash values, case subjects and
    # arms, unary operands, ...) silently left a class named only there nil
    # at runtime — an unresolved class is not a compile error.
    #
    # One exclusion: `range.each { }` (and the bare `1..N -> …` loop, which
    # parses to `each`) lowers to a native counting loop — no Range/Number
    # method is ever called. Walking the range receiver would autoload Range,
    # which `is Enumerable` and transitively drags in Array/Hash/Enumerable
    # (all their w_add/closure-bearing method bodies) into a program that
    # needs none of it. Skip the receiver for that one native form; every
    # other range use (`.to_a`, `.map`, pipeline `source`, …) still autoloads.
    if t == :call && node.name == "each" && node.block != nil && node.receiver != nil && ast_kind(node.receiver) == :range
      range_args = node.args
      if range_args != nil
        rai = 0
        while rai < range_args.size()
          collect_autoload_refs(range_args[rai], defined, registry, seen, pending)
          rai += 1
      collect_autoload_refs(node.block, defined, registry, seen, pending)
      return nil
    kids = ast_children_nested(node)
    ki = 0
    while ki < kids.size()
      collect_autoload_refs(kids[ki], defined, registry, seen, pending)
      ki += 1
    nil

  # Native runtime entry points whose WValue result has source-defined methods.
  # This is intentionally a return-type map, not a prefix match: helpers such
  # as w_ipv6_in_cidr returns Bool and must not autoload the address/Date classes.
  -> native_ccall_result_class(name)
    if name in ("w_date" "w_date_parse")
      return "Date"
    if name in ("w_color" "w_color_raw")
      return "Color"
    if name in ("w_ipv4" "w_ipv4_parse" "w_ipv4_from_octets")
      return "IPv4"
    if name in ("w_ipv6" "w_ipv6_from_string" "w_ipv6_parse" "w_ipv6_storage_clone" "w_ipv6_storage_from_words")
      return "IPv6"
    if name in ("w_mac" "w_mac_parse")
      return "MAC"
    if name in ("w_uuid_from_hex" "w_uuid_parse")
      return "UUID"
    if name in ("w_box_char" "w_char_new")
      return "Char"
    if name == "w_strbuf_new"
      return "StringBuffer"
    if name == "w_atomic_new"
      return "Atomic"
    if name in ("w_chan_new" "w_chan_new_unbounded")
      return "Channel"
    if name == "w_mutex_new"
      return "Mutex"
    if name in ("w_thread_spawn" "w_thread_spawn_slots")
      return "Thread"
    # Runtime-backed packed-array values can enter without a class reference
    # through low-level C factories. Once their public leaves live in source,
    # those exact value-producing calls must register the corresponding type
    # class before the first dynamic method dispatch. Do not prefix-match:
    # accessors such as w_big_array_size return Integer, not BigArray.
    if name in ("w_big_array_new" "w_big_array_view" "w_big_array_subview" "w_big_array_view_range")
      return "BigArray"
    if name in ("w_small_array_new" "w_small_array_new_value" "w_small_array_init")
      return "SmallArray"
    if name == "__w_file_mmap"
      return "Mmap"
    # Exact WArray-producing runtime entry points. Keep this a return-type map,
    # not a prefix match: w_array_size/w_array_get/etc. return other types.
    if name in ("w_array_new_empty" "w_array_new" "w_array_new_filled" "w_array_new_uninit" "w_array_new_uninit_sized" "w_array_new_inline" "w_array_new_aligned" "w_array_zeros" "w_array_dup" "w_array_dup_cow" "w_array_view_raw" "w_array_view" "w_array_view_range" "w_array_reinterpret" "w_array_copy_range" "w_array_reuse_or_new_empty" "w_bytes_new" "w_bool_array_new")
      return "Array"
    nil

  # The core error hierarchy (core/errors/exception.w, core/errors/error.w and
  # the subclasses registered in core/tungsten.w). Kept in step with the manifest
  # and with runtime/runtime.c's die_as / w_raise_error_named class names.
  -> runtime_error_class_names
    ["Exception", "Error", "ArgumentError", "RangeError", "TypeError", "NameError", "NoMethodError", "KeyError", "IndexError", "ZeroDivisionError", "OverflowError", "FrozenError", "NotImplementedError", "StopIteration", "IOError", "FileNotFound", "PermissionDenied", "EndOfFile", "NetworkError", "ConnectionRefused", "TimeoutError", "TLSError", "ParseError", "CancelledError", "AssertionError", "SystemExit", "Interrupt"]

  -> consider_autoload_name(name, defined, registry, seen, pending, force = false)
    if name == nil || name == 0 || type(name) != "String" || name == ""
      return nil
    if defined[name] == true && !force
      return nil
    if seen[name] == true
      return nil
    if registry[name] == nil
      return nil
    if @autoload_loaded[name] == true
      return nil
    if name == "Codepoint"
      consider_autoload_name("Char", defined, registry, seen, pending, force)
    if name == "ByteArray"
      consider_autoload_name("Array", defined, registry, seen, pending, force)
    seen[name] = true
    pending.push(name)
    nil

  -> cache_version
    # v31: every method of an integer loads its class.
    # v29: annotated declarations, explicit use and standalone constant autoload.
    # v28: the cache directory is shared between checkouts, so the key names
    # the toolchain root and the cwd that relative paths resolve against.
    # v27: installed packages can import bundled toolchain bit APIs.
    # v26: a time literal autoloads Time. v25 caches spliced the packed Date
    # class instead, so a cached program still called Time.parse on nil.
    "loader-ast-v31"

  # The compile/ directory of the shared build store, or TUNGSTEN_CACHE_DIR
  # when a run isolates itself. The same policy as the driver's
  # compiler_cache_dir (compiler/lib/driver/link.w), restated here because
  # the Loader also runs alone on the Ruby host. Entries are named by the
  # resolved source path and the host identity, so checkouts sharing the
  # directory never read each other's.
  -> cache_dir
    override = env("TUNGSTEN_CACHE_DIR")
    if override != nil && override != ""
      return override
    store = env("TUNGSTEN_BUILD_STORE")
    if store != nil && store != ""
      return store + "/compile"
    home = env("TUNGSTEN_HOME")
    if home != nil && home != ""
      return home + "/cache/compile"
    home = env("HOME")
    if home != nil && home != ""
      return home + "/.tungsten/cache/compile"
    root = env("TUNGSTEN_ROOT")
    if root != nil && root != ""
      return root + "/.tungsten/cache/compile"
    nil

  -> cache_key(resolved)
    bit_home = env("BIT_HOME")
    if bit_home == nil
      bit_home = ""
    project_root = find_project_root("")
    toolchain_root = env("TUNGSTEN_ROOT")
    if toolchain_root == nil
      toolchain_root = ""
    cwd = env("PWD")
    if cwd == nil
      cwd = ""
    digest_sha256(cache_version() + "|" + resolved + "|" + bit_home + "|" + project_root + "|" + @runtime_id + "|" + @service_bindings_id + "|" + toolchain_root + "|" + cwd)

  -> ast_cache_path(resolved)
    dir = cache_dir()
    if dir == nil
      return nil
    dir + "/loader-ast-" + cache_key(resolved) + ".memo"

  -> ast_manifest_path(resolved)
    dir = cache_dir()
    if dir == nil
      return nil
    dir + "/loader-ast-" + cache_key(resolved) + "-manifest.memo"

  -> read_ast_cache(resolved)
    if !@cacheable
      return nil

    manifest_path = ast_manifest_path(resolved)
    ast_path = ast_cache_path(resolved)
    if manifest_path == nil || ast_path == nil
      return nil

    manifest = cache_read(manifest_path)
    if !manifest_valid?(manifest, resolved)
      return nil

    ast = cache_read(ast_path)
    if ast == nil
      return nil

    if @verbose && env("DEBUG_LOADS") == "1"
      << "  ast cache hit " + display_path(resolved)
    ast

  -> write_ast_cache(resolved, ast)
    if !@cacheable
      return ast

    ast_path = ast_cache_path(resolved)
    manifest_path = ast_manifest_path(resolved)
    if ast_path == nil || manifest_path == nil
      return ast

    # v2: include schema_hash so the loader rejects caches whose
    # KIND_*/SC_*/STRIDE_* schema doesn't match the running compiler.
    # See compiler/lib/ast_schema.w:w_ast_schema_hash_tungsten.
    manifest = {version: cache_version(), runtime: @runtime_id, entry: resolved, service_bindings: @service_bindings_id, files: @manifest_files, schema_hash: w_ast_schema_hash_tungsten()}
    ast_written = cache_write(ast_path, ast)
    manifest_written = false
    if ast_written
      manifest_written = cache_write(manifest_path, manifest)
    if @verbose && env("DEBUG_LOADS") == "1" && ast_written && manifest_written
      << "  ast cache write " + display_path(resolved)
    ast

  -> display_path(path)
    parts = path.split("/")
    if parts.size() > 1
      parts.pop()
    base_dir = parts.join("/")
    project_root = find_project_root(base_dir)
    if project_root == "."
      cwd = env("PWD")
      if cwd != nil && cwd != ""
        project_root = cwd
    prefix = project_root + "/"
    if project_root != "" && path.starts_with?(prefix)
      return path.slice(prefix.size(), path.size() - prefix.size())
    path

  -> manifest_valid?(manifest, resolved)
    if type(manifest) != "Hash"
      return false
    if manifest[:version] != cache_version()
      return false
    if manifest[:runtime] != @runtime_id
      return false
    if manifest[:entry] != resolved
      return false
    if manifest[:service_bindings] != @service_bindings_id
      return false
    if manifest[:schema_hash] != w_ast_schema_hash_tungsten()
      return false

    files = manifest[:files]
    if type(files) != "Array"
      return false

    i = 0
    while i < files.size()
      entry = files[i]
      if type(entry) != "Array" || entry.size() != 2
        return false
      current = file_mtime_ns(entry[0])
      if current == nil || current != entry[1]
        return false
      i += 1

    true

  # Record (path, mtime_ns) for every loaded file — for the ruby AST cache
  # AND the compiled driver's incremental binary cache (which keys on this
  # manifest; the ruby-only @cacheable never engages there). A missing
  # mtime poisons both consumers.
  -> record_manifest_file(path)
    if @manifest_wanted != true
      return nil
    mtime = file_mtime_ns(path)
    if mtime == nil
      @cacheable = false
      @manifest_files = []
      @manifest_poisoned = true
      return nil
    @manifest_files.push([path, mtime])
    mtime

  # Driver accessors for the incremental compile cache.
  -> manifest_files
    if @manifest_poisoned == true || @manifest_wanted != true
      return nil
    @manifest_files

  # E_LOAD_CYCLE: `resolved` is already on the use-stack. Render the cycle
  # from its first occurrence (a.w -> b.w -> a.w) and locate the error at
  # the `use` node that closed it; callers without a node (the implicit
  # support-module loads) fall back to line 1 of the using file.
  -> load_cycle_error(resolved, from_file, use_node)
    chain = []
    in_cycle = false
    i = 0
    while i < @use_stack.size
      if @use_stack[i] == resolved
        in_cycle = true
      if in_cycle
        chain.push(display_path(@use_stack[i]))
      i += 1
    chain.push(display_path(resolved))
    message = "circular use: " + chain.join(" -> ")
    if use_node != nil && use_node.line != nil
      return compile_error_for_node(:E_LOAD_CYCLE, message, from_file, use_node)
    compile_error(:E_LOAD_CYCLE, message, from_file, 1, 1)

  -> resolve_path(path, from_file = nil)
    # Service registry: if `path` is a bare service name (no slash)
    # and the project Bitfile has `Tungsten[:<path>] = "<bit>"`,
    # rewrite the path to load the bit instead of the core stdlib.
    # Allows `use json` to pick up tungsten-json (or any other bound
    # bit) without callers having to know which implementation is
    # installed. Falls through to core/json.w when no binding is set.
    if !path.starts_with?("/") && path.index("/") == nil && @service_bindings[path] != nil
      path = @service_bindings[path]

    resolved = path
    base_dir = ""
    root_dir = ""

    if from_file != nil
      parts = from_file.split("/")
      parts.pop()
      base_dir = parts.join("/")
      if parts.last() == "lib"
        root_dir = parts[0...-1].join("/")
      else
        root_dir = base_dir

    # `core/` prefix: always resolves to <project_root>/core/<rest>.w.
    # Unambiguous — bits use this to reach back into the project's
    # canonical core classes regardless of their own location.
    if path.starts_with?("core/")
      project_root = find_core_root(base_dir)
      if project_root != ""
        core_path = project_root + "/" + path + ".w"
        if resolution_file?(core_path)
          return normalize_load_path(core_path)

    if !resolved.starts_with?("/")
      if resolved.starts_with?("lib/") && root_dir != ""
        resolved = root_dir + "/" + resolved
      elsif base_dir != ""
        resolved = base_dir + "/" + resolved

    if !resolved.ends_with?(".w") && !resolved.ends_with?(".w0")
      if resolution_file?(resolved + ".w") || from_file != nil || !resolution_file?(resolved)
        resolved += ".w"

    if resolution_file?(resolved)
      return core_module_path(normalize_load_path(resolved), base_dir)

    # Bit resolution
    bit_name = path.split("/").first().downcase()
    sub_parts = path.split("/")
    sub_parts.shift()
    sub_path = sub_parts.join("/")

    # Bit search order for `use`:
    #   1. project_root/vendor/bits  — `bit install` destination
    #   2. $BIT_HOME                — monorepo / local registry of bit sources
    #   3. project_root/bits        — in-tree bits layout
    project_root = find_project_root(base_dir)
    if project_root != ""
      found = resolve_bit(bit_name, sub_path, project_root + "/vendor/bits", project_root)
      if found != nil
        return found

    bit_home = env("BIT_HOME")
    if bit_home == nil || bit_home == ""
      tungsten_home = env("TUNGSTEN_HOME")
      if tungsten_home == nil || tungsten_home == ""
        home = env("HOME")
        if home != nil && home != ""
          tungsten_home = home + "/.tungsten"
      if tungsten_home != nil && tungsten_home != ""
        bit_home = tungsten_home + "/bits"
    if bit_home != nil && bit_home != ""
      found = resolve_bit(bit_name, sub_path, bit_home, project_root)
      if found != nil
        return found

    if project_root != ""
      found = resolve_bit(bit_name, sub_path, project_root + "/bits", project_root)
      if found != nil
        return found

    # Standard library: the NEAREST ancestor holding core/tungsten.w first,
    # then the Bitfile-anchored project root. find_core_root already carries
    # the TUNGSTEN_ROOT fallback bin/tungsten exports, so a script outside any
    # checkout (~/math/foo.w) still finds the installed core; find_project_root
    # keeps the SHALLOWEST Bitfile so bits reach past their own, which from a
    # checkout nested inside another (a git worktree under .claude/worktrees/)
    # names the OUTER repo — consulted first, it loaded the outer core/ next
    # to the inner one and every shared fn became a duplicate definition.
    # core/<path>.w is the canonical location; lib/<path>.w is the
    # backward-compat fallback from the lib/ → core/ migration.
    core_root = find_core_root(base_dir)
    roots = [core_root]
    if project_root != "" && project_root != core_root
      roots.push(project_root)
    ri = 0
    while ri < roots.size()
      root = roots[ri]
      if root != ""
        core_candidate = root + "/core/" + path + ".w"
        if resolution_file?(core_candidate)
          return normalize_load_path(core_candidate)
        lib_candidate = root + "/lib/" + path + ".w"
        if resolution_file?(lib_candidate)
          return normalize_load_path(lib_candidate)
      ri += 1

    # Bundled command/library APIs must remain available to packages installed
    # outside the source checkout. Project and registry resolutions above win.
    toolchain = env("TUNGSTEN_ROOT")
    if toolchain != nil && toolchain != "" && toolchain != project_root && !path.starts_with?(".") && !path.starts_with?("/")
      found = resolve_bit(bit_name, sub_path, toolchain + "/bits", toolchain)
      if found != nil
        return found

    resolved

  # Collapse `.` and `..` before recording a loaded file. Without this, the
  # same shared source can arrive through two valid spellings (for example
  # compiler/lib/../../languages/... and languages/...) and be parsed twice,
  # producing duplicate top-level definitions. This matters for programs that
  # intentionally load both the packed lexer and the reference RegexLexer.
  -> normalize_load_path(path)
    absolute = path.starts_with?("/")
    input = path.split("/")
    output = []
    i = 0
    while i < input.size()
      part = input[i]
      if part != "" && part != "."
        if part == ".."
          if output.size() > 0 && output.last() != ".."
            output.pop()
          elsif !absolute
            output.push(part)
        else
          output.push(part)
      i += 1
    normalized = output.join("/")
    if absolute
      return "/" + normalized
    # A relative entry can reach the installed Core through ../../core
    # and again through an absolute autoload. Give the same file one
    # identity on the use stack. Keep checkout-relative bootstrap paths.
    if normalized.starts_with?("core/") && @runtime_id == "compiled-runtime"
      root = env("TUNGSTEN_ROOT")
      if root != nil && root.starts_with?("/") && File.expand_path(normalized) == root + "/" + normalized
        return root + "/" + normalized
    normalized

  # A file under a checkout's core/ is a Core module, and Core is one tree
  # (find_core_root). Spell it by that tree: a source compiled by relative path
  # can reach core/x.w through `use ../../core/x` while the autoloader reaches
  # the same file by the root's absolute path, which defined it twice.
  -> core_module_path(path, base_dir)
    parts = path.split("/")
    i = parts.size() - 2
    while i >= 0
      if parts[i] == "core"
        checkout = i == 0 ? "" : parts[0...i].join("/") + "/"
        if resolution_file?(checkout + "core/tungsten.w")
          root = find_core_root(base_dir)
          candidate = root + "/" + parts[i...parts.size()].join("/")
          return root != "" && resolution_file?(candidate) ? normalize_load_path(candidate) : path
      i -= 1
    path

  -> bit_lock_fields(line)
    fields = []
    tail = line
    while fields.size() < 2
      first = tail.index("\"")
      if first == nil
        return fields
      tail = tail.slice(first + 1, tail.size() - first - 1)
      finish = tail.index("\"")
      if finish == nil
        return fields
      fields.push(tail.slice(0, finish))
      tail = tail.slice(finish + 1, tail.size() - finish - 1)
    fields

  -> locked_bit_version(bit_name, project_root)
    if project_root == nil || project_root == ""
      return nil
    lock_path = project_root + "/Bitfile.lock"
    if !resolution_file?(lock_path)
      return nil
    lines = read_input(lock_path).split("\n")
    i = 0
    while i < lines.size()
      line = lines[i].strip()
      if line.starts_with?("bit ") || line.starts_with?("dependency ")
        fields = bit_lock_fields(line)
        if fields.size() == 2
          locked_name = fields[0]
          if locked_name == bit_name || locked_name == "tungsten-" + bit_name
            version = fields[1]
            if version != "" && version.index("/") == nil && version != "." && version != ".."
              return version
      i += 1
    nil

  -> resolve_bit_package(package_dir, bit_name, sub_path, entry_file)
    candidate = package_dir + "/lib/" + entry_file
    if resolution_file?(candidate)
      return candidate
    if sub_path != ""
      namespace = bit_name.replace("tungsten-", "")
      candidate = package_dir + "/lib/" + namespace + "/" + sub_path + ".w"
      if resolution_file?(candidate)
        return candidate
    nil

  -> resolve_bit(bit_name, sub_path, bit_home, project_root = "")
    if sub_path == ""
      entry_file = bit_name.replace("tungsten-", "") + ".w"
    else
      entry_file = sub_path + ".w"

    # Global installs are immutable and versioned:
    #   $BIT_HOME/<package>/<version>/
    # A project lock selects the exact directory. Without a project lock,
    # `bit install` maintains a `current` symlink for standalone scripts.
    locked_version = locked_bit_version(bit_name, project_root)
    package_names = [bit_name]
    if !bit_name.starts_with?("tungsten-")
      package_names.push("tungsten-" + bit_name)
    i = 0
    while i < package_names.size()
      package_root = bit_home + "/" + package_names[i]
      if locked_version != nil
        found = resolve_bit_package(package_root + "/" + locked_version, bit_name, sub_path, entry_file)
        if found != nil
          return found
      found = resolve_bit_package(package_root + "/current", bit_name, sub_path, entry_file)
      if found != nil
        return found
      i += 1

    if bit_name.starts_with?("tungsten-")
      candidate = bit_home + "/" + bit_name + "/lib/" + entry_file
      if resolution_file?(candidate)
        return candidate
      # Application-sized bits may keep internal modules under the same
      # namespace as their public entry, e.g. tungsten-metaflip exposes
      # lib/metaflip.w and lib/metaflip/scheme.w. Preserve the historical flat
      # lookup above, then admit that physical namespace for submodules.
      if sub_path != ""
        namespace = bit_name.replace("tungsten-", "")
        candidate = bit_home + "/" + bit_name + "/lib/" + namespace + "/" + sub_path + ".w"
        if resolution_file?(candidate)
          return candidate

    # Try exact: bit_home/<name>/lib/<name>.w
    exact = bit_home + "/" + bit_name + "/lib/" + entry_file
    if resolution_file?(exact)
      return exact
    if sub_path != ""
      namespace = bit_name.replace("tungsten-", "")
      namespaced = bit_home + "/" + bit_name + "/lib/" + namespace + "/" + sub_path + ".w"
      if resolution_file?(namespaced)
        return namespaced
    # Try tungsten-prefixed: bit_home/tungsten-<name>/lib/<name>.w
    prefixed = bit_home + "/tungsten-" + bit_name + "/lib/" + entry_file
    if resolution_file?(prefixed)
      return prefixed
    if sub_path != ""
      namespaced = bit_home + "/tungsten-" + bit_name + "/lib/" + bit_name + "/" + sub_path + ".w"
      if resolution_file?(namespaced)
        return namespaced
    nil

  # A source the toolchain writes for itself (the `-e` program) lives in the
  # compiler cache's run/ directory, inside the build store. The store
  # belongs to no project and no toolchain, yet by default it sits in
  # ~/.tungsten, where an installed toolchain keeps its own core/ and
  # Bitfile: walking up from the source would compile a checkout's `-e`
  # against the installed toolchain's core while linking the checkout's
  # runtime. Such a source is resolved as if it lay in the toolchain root
  # that is running it.
  -> store_anchor_dir(dir)
    store = cache_dir()
    if store == nil || dir == ""
      return dir
    store = store + "/run"
    if !(dir == store || dir.starts_with?(store + "/"))
      return dir
    root = env("TUNGSTEN_ROOT")
    if root != nil && root != ""
      return root
    ""

  -> find_project_root(dir)
    dir = store_anchor_dir(dir)
    # Source-ancestry-first: walk up from the source file's directory
    # looking for a Bitfile. If the source file's tree has one,
    # use it — this isolates tmpdir spec fixtures from the repo root
    # they were chdir'd to.
    #
    # Only fall back to CWD-relative "." if source ancestry has no
    # Bitfile at all (typical case: compiling /tmp/foo.w while the
    # shell is sitting in the project root).
    if dir != ""
      parts = dir.split("/")
      result = ""
      i = parts.size()
      while i > 0
        candidate = parts[0...i].join("/")
        if resolution_file?(candidate + "/Bitfile")
          result = candidate
        i -= 1
      if result != ""
        return result
    if resolution_file?("Bitfile")
      return "."
    ""

  # Like find_project_root, but anchored on `core/tungsten.w` (the stdlib
  # autoload manifest) rather than a Bitfile. A bit carries its own Bitfile
  # but no `core/` of its own, so stdlib autoload and `core/…` resolution
  # must reach *past* the bit to the surrounding project root that actually
  # holds core/. find_project_root would stop at the bit's Bitfile and miss
  # it — which silently disabled all core autoload inside bits.
  -> find_core_root(dir)
    dir = store_anchor_dir(dir)
    # An explicit toolchain wins, as it does for runtime/ (resolve_runtime_dir):
    # a source inside another checkout, or under an older install's tree, is
    # compiled against the core of the toolchain that links it.
    root = env("TUNGSTEN_ROOT")
    if root != nil && root != "" && resolution_file?(root + "/core/tungsten.w")
      return root
    # Unset: the source's nearest checkout, then the cwd's, then the
    # compiler's own (nested worktrees resolve to themselves).
    if dir != ""
      parts = dir.split("/")
      i = parts.size()
      while i > 0
        candidate = parts[0...i].join("/")
        # NEAREST ancestor wins. The walk used to continue upward and keep
        # the SHALLOWEST match, so a checkout nested inside another
        # (git worktrees under .claude/worktrees/, a vendored repo) silently
        # compiled the OUTER repo's core/ — stage identity checks then raced
        # against concurrent edits in the outer tree.
        if resolution_file?(candidate + "/core/tungsten.w")
          return candidate
        i -= 1
    if resolution_file?("core/tungsten.w")
      return "."
    # Self-located install root: a directly-invoked compiler binary (no
    # bin/tungsten wrapper exporting TUNGSTEN_ROOT) compiling a file whose
    # ancestry and cwd both lack core/. The binary knows its own path; walk
    # up from it exactly like the source-ancestry walk above. Compiled
    # runtime only -- the C VM stage-0 lacks the w_executable_path ccall.
    if runtime_identity() == "compiled-runtime"
      exe = ccall("w_executable_path")
      if exe != nil && exe != ""
        eparts = exe.split("/")
        ei = eparts.size() - 1
        while ei > 0
          ecand = eparts[0...ei].join("/")
          if resolution_file?(ecand + "/core/tungsten.w")
            return ecand
          ei -= 1
    ""
