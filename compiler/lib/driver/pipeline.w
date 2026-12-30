
-> kind_is_inline(k)
  # Kinds whose schema entry maps a field to OFFSET_INLINE (256) — i.e.
  # the data lives in the W_PACKED_NODE's 32-bit offset bits, no arena
  # slot. Listed alphabetically; cross-check against ast_schema.w's
  # slab_offset_table_data when adding new inline kinds.
  if k == :char
    return true
  if k == :codepoint
    return true
  if k == :color
    return true
  if k == :lambda_arity
    return true
  if k == :parg
    return true
  if k == :regex_capture
    return true
  if k == :superscript
    return true
  false

-> bit_width_of(n)
  if n <= 0
    return 0
  bits = 0
  v = n
  while v > 0
    v = v >> 1
    bits = bits + 1
  bits

# --ast-stats: dump slab AST node counts after a compile. Wrapped in a
# function so the ccall_nobox is not at module top level (the C VM
# stage 0 that runs this during bootstrap is touchy about top-level
# ccall_nobox). The 0 is a placeholder — ccall_nobox has no zero-arg form.
# Recursively tally AST node kinds into `counts` (kind symbol -> count).
-> count_kinds(node, counts)
  k = ast_kind(node)
  if k == nil
    return nil
  if counts[k] == nil
    counts[k] = 0
  counts[k] = counts[k] + 1
  if k == :var
    g_ast_stats_varnames[node.name] = true
  kids = ast_children(node)
  if kids.size() == 2
    k1 = ast_kind(kids[0])
    k2 = ast_kind(kids[1])
    if g_ast_stats_same_kind[k] == nil
      g_ast_stats_same_kind[k] = {total: 0, same: 0}
    g_ast_stats_same_kind[k][:total] = g_ast_stats_same_kind[k][:total] + 1
    if k1 == k2
      g_ast_stats_same_kind[k][:same] = g_ast_stats_same_kind[k][:same] + 1
  parent_offset = ccall("w_node_offset_extern", node)
  parent_sclass = ccall_nobox("w_node_size_class_extern", node)
  i = 0
  while i < kids.size()
    kid = kids[i]
    kid_kind = ast_kind(kid)
    if kind_is_inline(kid_kind)
      g_ast_stats_meta[:child_inline] = g_ast_stats_meta[:child_inline] + 1
    else
      kid_sclass = ccall_nobox("w_node_size_class_extern", kid)
      kid_offset = ccall("w_node_offset_extern", kid)
      delta = parent_offset - kid_offset
      if kid_sclass != parent_sclass
        g_ast_stats_meta[:cross_arena] = g_ast_stats_meta[:cross_arena] + 1
        abs_delta = delta
        if abs_delta < 0
          abs_delta = 0 - abs_delta
        cbucket = bit_width_of(abs_delta)
        if g_ast_stats_delta_cross[cbucket] == nil
          g_ast_stats_delta_cross[cbucket] = 0
        g_ast_stats_delta_cross[cbucket] = g_ast_stats_delta_cross[cbucket] + 1
      else
        if delta < 0
          g_ast_stats_meta[:negative_delta] = g_ast_stats_meta[:negative_delta] + 1
        else
          g_ast_stats_meta[:same_arena_real] = g_ast_stats_meta[:same_arena_real] + 1
          bucket = bit_width_of(delta)
          if g_ast_stats_delta[bucket] == nil
            g_ast_stats_delta[bucket] = 0
          g_ast_stats_delta[bucket] = g_ast_stats_delta[bucket] + 1
    count_kinds(kid, counts)
    i += 1
  nil

-> dump_ast_stats
  ccall_nobox("w_ast_stats_dump", 0)
  << "--- AST stats: nodes by kind (loaded parse tree) ---"
  ks = g_ast_stats_counts.keys()
  i = 0
  while i < ks.size()
    << "KINDCOUNT " + ks[i].to_s() + " " + g_ast_stats_counts[ks[i]].to_s()
    i += 1
  << "DISTINCT var_names " + g_ast_stats_varnames.keys().size().to_s()
  << "--- AST stats: parent->child edges ---"
  << "META same_arena_real " + g_ast_stats_meta[:same_arena_real].to_s()
  << "META cross_arena " + g_ast_stats_meta[:cross_arena].to_s()
  << "META child_inline " + g_ast_stats_meta[:child_inline].to_s()
  << "META negative_delta " + g_ast_stats_meta[:negative_delta].to_s()
  bks = g_ast_stats_delta.keys()
  i = 0
  while i < bks.size()
    << "DELTA_BITS " + bks[i].to_s() + " " + g_ast_stats_delta[bks[i]].to_s()
    i += 1
  << "--- AST stats: cross-layout-class |delta| histogram ---"
  cbks = g_ast_stats_delta_cross.keys()
  i = 0
  while i < cbks.size()
    << "DELTA_CROSS_BITS " + cbks[i].to_s() + " " + g_ast_stats_delta_cross[cbks[i]].to_s()
    i += 1
  << "--- AST stats: 2-child same-kind by parent kind ---"
  sks = g_ast_stats_same_kind.keys()
  i = 0
  while i < sks.size()
    pk = sks[i]
    rec = g_ast_stats_same_kind[pk]
    << "SAMEKIND " + pk.to_s() + " " + rec[:same].to_s() + "/" + rec[:total].to_s()
    i += 1

# ── Incremental compile cache ─────────────────────────────────────────────
# `tungsten compile` / `-o` re-lowered and re-linked byte-identical inputs
# every run (identical self-compile retires an identical 53.6B instructions).
# Cache the final binary + sidemap keyed by (compiler binary identity,
# codegen-relevant flags, entry path) and validated by the loader's
# (path, mtime_ns) manifest of every file the build read — the same
# freshness rule the ruby AST cache uses. Compiled-runtime only (the C VM
# lacks the w_executable_path ccall, and bootstrap stages must not share
# entries across compiler binaries — exe path+mtime is part of the
# identity). TUNGSTEN_INCREMENTAL=0 disables (the PGO post-step sets it:
# a cache hit would skip the very work being profiled).

-> incremental_cache_enabled?
  if env("TUNGSTEN_INCREMENTAL") == "0"
    return false
  runtime_identity() == "compiled-runtime"

# What decides the machine code of a Cinder-linked build besides the .ll: the
# cinder executable (by mtime, as the runtime archive above), its flags, and
# the chip tuning profiles autotune writes to the store's autotune/ directory
# (by that directory's mtime: profiles are published by rename).
-> incremental_cinder_identity
  bin = cinder_executable_path()
  bin_m = bin == nil ? nil : file_mtime_ns(bin)
  store = tungsten_build_store_dir()
  tune_m = store == nil ? nil : file_mtime_ns(store + "/autotune")
  tf = incremental_env_s("CINDER_TUNE_FILE")
  tf_m = tf == "" ? nil : file_mtime_ns(tf)
  parts = ["cinder", bin_m == nil ? "missing" : bin_m.to_s(), tune_m == nil ? "-" : tune_m.to_s(), incremental_env_s("CINDER_OPT_FLAGS"), tf, tf_m == nil ? "-" : tf_m.to_s()]
  parts.join(":")

-> incremental_env_s(name)
  v = env(name)
  if v == nil
    return ""
  v

# Split the emitted module and compile the parts with parallel clang -c.
# Returns the space-joined .o paths, or nil for "use the single-TU path"
# (missing toolchain, or any split/compile failure). Uses Homebrew LLVM's
# llvm-split + clang: llvm-split without -preserve-locals promotes module-
# local symbols so partitions distribute (with it, every function glued to
# the shared globals lands in one partition and nothing parallelizes), and
# its bitcode output needs a matching-version clang to read.
-> parallel_codegen_objects(ll_path, verbose)
  llvm_prefix = driver_homebrew_prefix("llvm")
  if llvm_prefix == ""
    return nil
  llvm_bin = llvm_prefix + "/bin"
  if !file?(llvm_bin + "/llvm-split") || !file?(llvm_bin + "/clang")
    return nil
  parts = 14
  prefix = ll_path + ".part"
  q_ll = dev_runtime_shell_quote(ll_path)
  q_prefix = dev_runtime_shell_quote(prefix)
  if system(dev_runtime_shell_quote(llvm_bin + "/llvm-split") + " -j " + parts.to_s() + " -o " + q_prefix + " " + q_ll) != true
    return nil
  # Stale part objects from a previous run would satisfy the existence
  # check below even when a clang job fails (sh's bare `wait` exits 0
  # regardless of job status) — clear them so every .o linked was
  # produced by THIS spawn. Each job also touches a .ok marker AFTER its
  # clang succeeds; requiring the marker rejects truncated objects from
  # jobs killed mid-write, which still leave a .o on disk.
  system("rm -f " + q_prefix + "*.o " + q_prefix + "*.ok")
  flags = profile_opt_flag() + clang_loop_flags() + " " + debug_compile_flag() + " " + march_flags() + " -fmerge-all-constants "
  on macos
    flags = flags + "-fveclib=Darwin_libsystem_m "
  cmd = StringBuffer(1024)
  objs = StringBuffer(512)
  i = 0
  while i < parts
    part = prefix + i.to_s()
    if !file?(part)
      return nil
    cmd << dev_runtime_shell_quote(llvm_bin + "/clang")
    cmd << " "
    cmd << flags
    cmd << "-c -x ir "
    cmd << dev_runtime_shell_quote(part)
    cmd << " -o "
    cmd << dev_runtime_shell_quote(part + ".o")
    cmd << " && touch "
    cmd << dev_runtime_shell_quote(part + ".ok")
    cmd << " & "
    objs << dev_runtime_shell_quote(part + ".o")
    objs << " "
    i += 1
  cmd << "wait"
  if system(cmd.to_s()) != true
    return nil
  i = 0
  while i < parts
    if !file?(prefix + i.to_s() + ".o") || !file?(prefix + i.to_s() + ".ok")
      return nil
    i += 1
  # Success: the split bitcode inputs and job markers served their purpose;
  # only the .o files feed the link. Leaving parts behind leaked ~15 files
  # per build when ll_path is a stable (--ll / source-adjacent) location.
  i = 0
  while i < parts
    system("rm -f " + dev_runtime_shell_quote(prefix + i.to_s()) + " " + dev_runtime_shell_quote(prefix + i.to_s() + ".ok"))
    i += 1
  objs.to_s()

# Runtime source (path, mtime_ns) rows for the incremental manifest. The
# cached binary embeds runtime objects, and their rebuild happens AFTER the
# cache probe, so a touched runtime source must invalidate cached binaries
# here, over exactly the file set the runtime objects are keyed by
# (dev_runtime_tree_files).
-> incremental_runtime_entries
  if native_w_runtime_available?() && runtime_identity() == "compiled-runtime"
    owner_root = compiler_image_owner_root()
    rt_dir = owner_root + "/core/runtime"
    ents = ccall("__w_file_read_dir", rt_dir)
    if ents != nil
      wfiles = []
      ei = 0
      while ei < ents.size()
        nm = ents[ei]
        wfiles.push(nm) if nm.ends_with?(".w")
        ei += 1
      wfiles = wfiles.sort()
      entries = []
      bi = 0
      while bi < wfiles.size()
        p = rt_dir + "/" + wfiles[bi]
        mt = file_mtime_ns(p)
        if mt != nil
          entries.push([p, mt])
        bi += 1
      return entries
  runtime_dir = resolve_runtime_dir
  runtime_root = dev_runtime_source_identity(runtime_dir, runtime_identity())
  files = dev_runtime_tree_files(runtime_root)
  entries = []
  bi = 0
  while bi < files.size()
    p = runtime_root + "/" + files[bi]
    mt = file_mtime_ns(p)
    if mt != nil
      entries.push([p, mt])
    bi += 1
  entries

# Which toolchain a compile resolves against, when nothing else in the
# identity says so. Each checkout used to own its cache directory, which made
# "this checkout" part of every key without anyone writing it down; the build
# store is shared, so it is written down here. With TUNGSTEN_ROOT unset,
# core/ and runtime/ are found through the cwd; a Bitfile in the cwd is the
# project root for programs outside any project; and the runtime directory is
# the one whose sources get linked in.
-> incremental_root_context
  parts = []
  root = env("TUNGSTEN_ROOT")
  if root == nil || root == ""
    parts.push("cwd=" + driver_cwd())
  if file?("Bitfile")
    parts.push("project=" + driver_cwd())
  parts.push("runtime=" + dev_runtime_source_identity(resolve_runtime_dir, runtime_identity()))
  parts.join(";")

-> incremental_abs_path(p)
  if p.starts_with?("/")
    return p
  pwd = driver_cwd()
  if pwd == ""
    return p
  pwd + "/" + p

-> incremental_cache_slot(file_path, out_path, identity)
  dir = compiler_cache_dir()
  if !ensure_driver_dir(dir)
    return nil
  # Hash ABSOLUTE paths AND the full identity into the slot name: verbatim
  # paths overflowed NAME_MAX on deep trees (every store failed "File name
  # too long"), relative invocations from two projects must not share a
  # slot, and folding the identity in keeps differently-configured builds
  # (--dev vs default, -D defines, env knobs) in separate slots — two
  # concurrent writers can then never pair one config's manifest with the
  # other's binary. The identity line in the manifest stays as a self-check.
  key = incremental_abs_path(file_path) + "__" + incremental_abs_path(out_path) + "|" + identity
  dir + "/irbin-" + wyhash64_hex_string(key)

# Freshness is mtime-based for source manifests, while the identity covers the
# compiler/linker executables, target flags, optional features, and ambient SDK
# paths. `tungsten --clear-cache` remains the escape hatch for a tool that lies
# about both its contents and filesystem identity.
# Ask the C preprocessor for the actual dependency graph. Package companions
# can include arbitrary local/system headers, so the environment's source-path
# string alone cannot identify a reusable binary.
-> incremental_c_include_identity
  includes = extra_c_includes()
  return "" if includes.size() == 0
  rows = []
  includes.each ->(source)
    return nil if !file?(source)
    cmd = dev_runtime_shell_quote(host_c_compiler()) + " -M -MT tungsten_extra_c -I" + dev_runtime_shell_quote(resolve_runtime_dir())
    build_defines.keys().each ->(key)
      cmd += " " + dev_runtime_shell_quote("-D" + key + "=" + build_defines[key])
    cmd += " " + dev_runtime_shell_quote(source) + " 2>/dev/null"
    text = capture(cmd)
    return nil if text == nil || !text.starts_with?("tungsten_extra_c:")
    text = text.slice(17, text.size()).replace("\\\n", "")
    words = []
    word = ""
    escaped = false
    i = 0
    while i < text.size()
      c = text.slice(i, 1)
      if escaped
        word += c
        escaped = false
      elsif c == "\\"
        escaped = true
      elsif c == " " || c == "\t" || c == "\n" || c == "\r"
        words.push(word) if word != ""
        word = ""
      else
        word += c
      i += 1
    words.push(word) if word != ""
    return nil if words.size() == 0
    words.each ->(path)
      mt = file_mtime_ns(path)
      return nil if mt == nil
      rows.push(path + ":" + mt.to_s())
  rows.sort().join("|")

# The embedded Info.plist (--info-plist) by its contents: a changed plist
# relinks, and the same plist under another path still shares the link.
-> info_plist_identity
  if info_plist_path == ""
    return "no-info-plist"
  text = read_file(info_plist_path)
  if text == nil
    return "info-plist-missing"
  "info-plist:" + text.size().to_s() + ":" + wyhash64_hex_string(text)

-> incremental_identity(file_path, out_path)
  exe = ccall("w_executable_path")
  em = file_mtime_ns(exe)
  if em == nil
    return nil
  runtime_kind = runtime_identity()
  use_cinder = cinder_backend_selected?()
  cc_identity = nil
  ar_identity = nil
  if use_cinder
    cbin = cinder_executable_path()
    cm = cbin != nil ? file_mtime_ns(cbin) : nil
    cc_identity = "cinder:" + (cbin == nil ? "" : cbin) + ":" + (cm == nil ? "0" : cm.to_s())
    ar_identity = "cinder-native-ar"
  else
    cc_identity = dev_runtime_cc_identity(host_c_compiler(), runtime_kind)
    ar_identity = dev_runtime_ar_identity(archive_tool(), runtime_kind)
  if cc_identity == nil || ar_identity == nil
    return nil
  c_includes = incremental_c_include_identity()
  return nil if c_includes == nil
  defs = ""
  # Sorted deliberately (NOT an iteration-order workaround): -D flags may
  # arrive in any order across invocations, and the cache identity string
  # must not change when they do.
  dk = build_defines.keys().sort()
  dki = 0
  while dki < dk.size()
    defs = defs + dk[dki] + "=" + build_defines[dk[dki]] + ";"
    dki += 1
  ra = runtime_archive == nil ? "" : runtime_archive
  ram = ""
  if ra != ""
    ramv = file_mtime_ns(ra)
    ram = ramv == nil ? "missing" : ramv.to_s()
  tuning = use_cinder ? incremental_cinder_identity() : clang_loop_flags()
  if !use_cinder
    order = clang_dispatch_order_path()
    if order != nil
      tuning += "|order=" + wyhash64_hex_string(read_file(order))
  ["irbin-v7-root-context", tuning, incremental_root_context(), c_includes, incremental_abs_path(file_path), incremental_abs_path(out_path), exe, em.to_s(), cc_identity, ar_identity, release_mode.to_s(), debug_enabled.to_s(), cpu_target_mode, march_flags(), dev_mode.to_s(), fast_mode.to_s(), math_mode.to_s(), opt_level_override, extra_opt_flags.join(","), frame_pointers.to_s(), intern_algo, no_lto.to_s(), explicit_lto.to_s() + ":" + full_lto.to_s(), cross_target, cross_sysroot, ra, ram, perf_instrument_mode.to_s(), incremental_env_s("TUNGSTEN_PERF_INSTRUMENT"), incremental_env_s("SDKROOT"), incremental_env_s("MACOSX_DEPLOYMENT_TARGET"), incremental_env_s("CPATH"), incremental_env_s("C_INCLUDE_PATH"), incremental_env_s("CPLUS_INCLUDE_PATH"), incremental_env_s("LIBRARY_PATH"), incremental_env_s("PKG_CONFIG_PATH"), incremental_env_s("PKG_CONFIG_LIBDIR"), incremental_env_s("TLS"), incremental_env_s("TUNGSTEN_TLS"), incremental_env_s("TUNGSTEN_TLS_CFLAGS"), incremental_env_s("TUNGSTEN_TLS_LDFLAGS"), incremental_env_s("TUNGSTEN_TLS_PREFIX"), tls_ldflags(), incremental_env_s("TUNGSTEN_GPU_DIALECTS"), incremental_env_s("TUNGSTEN_CLANG_OPT"), incremental_env_s("TUNGSTEN_MARCH_ARGS"), incremental_env_s("TUNGSTEN_CARRY_UNROLL"), incremental_env_s("TUNGSTEN_LOOP_LANES"), incremental_env_s("TUNGSTEN_REVERSE_LOOPS"), incremental_env_s("TUNGSTEN_FLOAT_PARAMS"), incremental_env_s("TUNGSTEN_UNROLL_LOOPS"), incremental_env_s("TUNGSTEN_FREE"), incremental_env_s("TUNGSTEN_LOOP_RELEASE"), incremental_env_s("TUNGSTEN_PARAM_INFER"), incremental_env_s("TUNGSTEN_DEMOTE_TOP_LEVEL"), incremental_env_s("TUNGSTEN_MIMALLOC"), incremental_env_s("TUNGSTEN_LLVM_FASTCC"), incremental_env_s("TUNGSTEN_BOUNDS_CHECKS"), incremental_env_s("TUNGSTEN_PARALLEL_CODEGEN"), incremental_env_s("TUNGSTEN_CORE_REACHABILITY"), incremental_env_s("TUNGSTEN_LAZY_CONTENT_HASH"), incremental_env_s("TUNGSTEN_DYNAMIC_EXPORTS"), incremental_env_s("TUNGSTEN_C_INCLUDES"), incremental_env_s("TUNGSTEN_DEFINES"), incremental_env_s("TUNGSTEN_SERVICE_BINDINGS"), incremental_env_s("BIT_HOME"), incremental_env_s("TUNGSTEN_ROOT"), incremental_env_s("TUNGSTEN_CC"), incremental_env_s("TUNGSTEN_AR"), incremental_env_s("TUNGSTEN_BACKEND"), incremental_env_s("TUNGSTEN_SYMBOL_PREFIX_HEX"), info_plist_identity(), defs].join("|")

# Content-addressed final-link cache. The early irbin cache deliberately keys
# source and output paths so it can skip every compiler phase. This cache keys
# the actual emitted LLVM instead, after lowering/emission have established
# that two builds are semantically the same link input.
# Every runtime file (dev_runtime_tree_files: the companions a program links
# only when its IR needs them, and runtime/sources.txt, included) by mtime.
-> link_artifact_cache_dependency_identity
  rows = []
  runtime = incremental_runtime_entries()
  i = 0
  while i < runtime.size()
    rows.push(runtime[i][0] + ":" + runtime[i][1].to_s())
    i += 1
  rows.join("|")

-> link_artifact_cache_runtime_identity(runtime_objs)
  if runtime_objs == nil
    return "runtime-source"
  if runtime_objs.index("/*.o") != nil
    # compile-batch creates this private path afresh. Its selected sources,
    # compiler, flags, and mtimes are already represented by the identity.
    return "batch-runtime-objects"
  # The store's archive is named by its content and has its mtime renewed
  # while in use, so its path is its identity. A caller-supplied archive
  # (--runtime) is identified by path and mtime.
  if runtime_archive == nil || runtime_objs != runtime_archive
    return incremental_abs_path(runtime_objs)
  mt = file_mtime_ns(runtime_objs)
  incremental_abs_path(runtime_objs) + ":" + (mt == nil ? "missing" : mt.to_s())

-> link_artifact_cache_slot(ll_text, runtime_objs, needs_zstd)
  if session_mode || !incremental_cache_enabled?() || env("TUNGSTEN_LINK_CACHE") == "0"
    return nil
  # A path-valued C include can itself include arbitrary headers. Reusing only
  # from its own mtime would be unsound, so leave FFI builds on the ordinary
  # linker path until a depfile-backed C graph exists.
  if extra_c_includes().size() > 0
    return nil
  base = incremental_identity("", "")
  cache_dir = compiler_cache_dir()
  if base == nil || !ensure_driver_dir(cache_dir)
    return nil

  flags = [tls_cflags(), tls_ldflags(),
           http2_ldflags(), mimalloc_link_flags()]
  if needs_zstd
    flags.push(zstd_cflags())
    flags.push(zstd_ldflags())
  identity = ["link-artifact-v1", ll_text.size().to_s(),
              wyhash64_hex_string(ll_text), base,
              link_artifact_cache_runtime_identity(runtime_objs),
              link_artifact_cache_dependency_identity(), flags.join("|")].join("|")
  cache_dir + "/linkbin-" + wyhash64_hex_string(identity) + ".bin"

-> driver_copy_file_atomic(src, dst, executable = false)
  if runtime_identity() == "compiled-runtime"
    data = read_file(src)
    return false if data == nil
    tmp = dst + ".tmp." + clock.to_s()
    write_file(tmp, data)
    file_chmod(tmp, 493) if executable  # 0o755
    if file_rename(tmp, dst) != true
      ccall("__w_unlink", tmp) if file?(tmp)
      return false
    return true
  q_tmp = dev_runtime_shell_quote(dst + ".tmp.") + "$$"
  system("cp -p " + dev_runtime_shell_quote(src) + " " + q_tmp + " && mv -f " + q_tmp + " " + dev_runtime_shell_quote(dst)) == true

-> link_artifact_cache_try_reuse(slot, out_path)
  if !file?(slot)
    return false
  if !driver_copy_file_atomic(slot, out_path, true)
    return false
  raw_path = env("PATH")
  if raw_path != nil && raw_path != ""
    system("touch " + dev_runtime_shell_quote(slot))
  true

-> link_artifact_cache_store(slot, out_path)
  driver_copy_file_atomic(out_path, slot, true)
  nil

# Valid cached slot for this identity? Reads the manifest and revalidates
# every recorded (path, mtime_ns). Any surprise → miss (rebuild).
-> incremental_manifest_valid?(slot, identity)
  warnings = []
  manifest = read_file(slot + ".manifest")
  if manifest == nil
    return false
  lines = manifest.split("\n")
  # >= 2: identity line plus at least one file row. A store always records
  # the runtime base sources, so a rowless manifest is truncation damage.
  if lines.size() < 2 || lines[0] != identity || lines[1].index("\t") == nil
    return false
  i = 1
  while i < lines.size()
    line = lines[i]
    if line.starts_with?("warning: ")
      warnings.push(line)
    elsif line != ""
      tab = line.index("\t")
      if tab == nil
        return false
      mt = line.slice(0, tab)
      pathpart = line.slice(tab + 1, line.size() - tab - 1)
      cur = file_mtime_ns(pathpart)
      if cur == nil || cur.to_s() != mt
        return false
    i += 1
  if !file?(slot + ".bin")
    return false
  g_incremental[:deprecations] = warnings
  true

# A warm build bypasses lowering. Replay only on a confirmed hit, after
# every dependency and the installed binary have passed validation.
-> replay_deprecations(warnings)
  return if warnings == nil
  warnings.each -> (warning)
    ccall("w_eputs", warning)

# Manifest check plus install: on success the cached binary + sidemap land
# at out_path.
-> incremental_try_reuse(slot, identity, out_path, verbose)
  if !incremental_manifest_valid?(slot, identity)
    return false
  # Install via a unique temp + rename: an out_path that is currently
  # EXECUTING keeps its inode (an in-place cp truncates it — on macOS the
  # running process dies SIGKILL from code-sign invalidation).
  if !driver_copy_file_atomic(slot + ".bin", out_path, true)
    return false
  replay_deprecations(g_incremental[:deprecations])
  # In use: keep the store's age sweep away (renewed at most once a day).
  raw_path = env("PATH")
  if raw_path != nil && raw_path != ""
    system("(find " + dev_runtime_shell_quote(slot + ".bin") + " " + dev_runtime_shell_quote(slot + ".manifest") + " " + dev_runtime_shell_quote(slot + ".sidemap") + " -type f -mtime +0 -exec touch {} + >/dev/null 2>&1 &)")
  if file?(slot + ".sidemap")
    driver_copy_file_atomic(slot + ".sidemap", out_path + ".sidemap", false)
  else
    # No cached sidemap: drop any stale one a previous non-cached build
    # left beside out_path, or crash reports symbolize against old code.
    if runtime_identity() == "compiled-runtime"
      ccall("__w_unlink", out_path + ".sidemap") if file?(out_path + ".sidemap")
    else
      system("rm -f " + dev_runtime_shell_quote(out_path + ".sidemap"))
  true

-> incremental_store(slot, identity, out_path, sidemap_path, file_path)
  files = g_incremental[:manifest]
  if files == nil
    return nil
  parts = [identity]
  i = 0
  while i < files.size()
    parts.push(files[i][1].to_s() + "\t" + incremental_abs_path(files[i][0]))
    i += 1
  # Every runtime file, the gated companions (metal.m, quartz.c, ...) that
  # link_binary compiles into the binary included.
  rt = incremental_runtime_entries
  ri = 0
  while ri < rt.size()
    parts.push(rt[ri][1].to_s() + "\t" + rt[ri][0])
    ri += 1
  # @gpu sidecars are emitted next to the SOURCE; recording them as rows
  # means a deleted sidecar mtimes to nil at probe time and forces the
  # rebuild that regenerates it.
  gpu_exts = [".metal", ".cu"]
  gi = 0
  while gi < gpu_exts.size()
    gp = file_path.replace(".w", gpu_exts[gi])
    gm = file_mtime_ns(gp)
    if gm != nil
      parts.push(gm.to_s() + "\t" + incremental_abs_path(gp))
    gi += 1
  if g_incremental[:deprecations] != nil
    g_incremental[:deprecations].each -> (warning)
      parts.push(warning)
  # Unique staging names (concurrent writers of the same slot must never
  # interleave into one temp file) and manifest-last, atomic-rename
  # publication: a reader sees either the old pair or the new pair.
  nonce = clock.to_s()
  mtmp = slot + ".manifest.tmp." + nonce
  write_file(mtmp, parts.join("\n") + "\n")
  if driver_copy_file_atomic(out_path, slot + ".bin", true)
    if file?(sidemap_path)
      driver_copy_file_atomic(sidemap_path, slot + ".sidemap", false)
    elsif runtime_identity() == "compiled-runtime"
      ccall("__w_unlink", slot + ".sidemap") if file?(slot + ".sidemap")
    else
      system("rm -f " + dev_runtime_shell_quote(slot + ".sidemap"))
    if runtime_identity() == "compiled-runtime"
      file_rename(mtmp, slot + ".manifest")
    else
      system("mv -f " + dev_runtime_shell_quote(mtmp) + " " + dev_runtime_shell_quote(slot + ".manifest"))
  else
    if runtime_identity() == "compiled-runtime"
      ccall("__w_unlink", mtmp) if file?(mtmp)
    else
      system("rm -f " + dev_runtime_shell_quote(mtmp))
  nil

# TUNGSTEN_DEPFILE=PATH: after a successful build, write the absolute path of
# every source file the loader read (the entry, what it `use`s, and the core
# and bit modules those pull in), one per line. `tungsten build` asks for it
# to fingerprint a bit executable by the content of exactly those files. A
# build restored from the incremental cache read nothing and writes nothing.
-> write_build_depfile(path)
  files = g_incremental[:manifest]
  if files == nil
    return nil
  rows = StringBuffer(files.size() * 64)
  i = 0
  while i < files.size()
    rows << incremental_abs_path(files[i][0])
    rows << "\n"
    i += 1
  write_file(path, rows.to_s())
  nil

-> compile_one(file_path, out_path, emit_wire, verbose, intern_algo, emit_ll_only_arg = false, quiet = false, preflight = true)
  if out_path == nil
    out_path = file_path.ends_with?(".w") ? file_path.replace(".w", ".wc") : (file_path + ".wc")

  # Cache probe: full binary path only (no --emit-wire/--emit-ll/--ll and
  # no TUNGSTEN_LL_PATH/TUNGSTEN_LL_DONE_MARKER — those flows consume
  # intermediate artifacts a cache hit would never produce).
  incr_slot = nil
  incr_id = nil
  if !session_mode && !affected_mode && !emit_wire && !emit_ll_only_arg && !keep_ll && incremental_env_s("TUNGSTEN_LL_PATH") == "" && incremental_env_s("TUNGSTEN_LL_DONE_MARKER") == "" && incremental_cache_enabled?
    incr_id = incremental_identity(file_path, out_path)
    if incr_id != nil
      incr_slot = incremental_cache_slot(file_path, out_path, incr_id)
    if incr_slot != nil && incr_id != nil
      if incremental_try_reuse(incr_slot, incr_id, out_path, verbose)
        if !quiet
          << ""
          << "Built [out_path] (cache)"
        return true

  implicit_ll = uses_implicit_ll_path() ## bool
  sidemap_path = out_path + ".sidemap"
  ll_path = emit_ir(file_path, emit_wire, verbose, intern_algo, sidemap_path, emit_ll_only_arg, build_defines)

  if ll_path == nil
    return true

  if emit_ll_only_arg
    if implicit_ll && !retire_implicit_ll_path(ll_path, file_path, true)
      return false
    return true

  ok = link_binary(ll_path, out_path, runtime_archive, verbose, preflight)
  if implicit_ll
    keep_ll_file = keep_implicit_ll?(ok)
    if !retire_implicit_ll_path(ll_path, file_path, keep_ll_file)
      ok = false
    elsif !ok
      ccall("w_eputs", "LLVM IR kept at " + implicit_ll_kept_path(file_path))

  if ok
    if !quiet
      << ""
      << "Built [out_path]"
    if incr_slot != nil && incr_id != nil
      incremental_store(incr_slot, incr_id, out_path, sidemap_path, file_path)
    depfile = incremental_env_s("TUNGSTEN_DEPFILE")
    if depfile != ""
      write_build_depfile(depfile)

  ok

# `run` and `-e` use the ordinary lowering/WIRE/LLVM path. Stable per-source
# output names let the existing incremental binary cache make repeated runs
# cheap; only the tiny exit-status sidecar is invocation-specific.
-> compiled_run_dir
  dir = compiler_cache_dir() + "/run"
  if !ensure_driver_dir(dir)
    raise "could not create compiled-run cache directory: [dir]"
  dir

-> compiled_run_output_path(source_path)
  identity = incremental_abs_path(source_path)
  compiled_run_dir() + "/" + wyhash64_hex_string(identity) + ".wc"

# The eval file is content-addressed, so every writer writes identical bytes;
# the temp + rename only guarantees a concurrent reader never sees a
# truncated file mid-write.
-> materialize_eval_source(code)
  dir = compiled_run_dir()
  path = dir + "/eval-" + wyhash64_hex_string(code) + ".w"
  if !file?(path) || read_file(path) != code
    tmp = path + ".tmp." + clock.to_s()
    write_file(tmp, code)
    if runtime_identity() == "compiled-runtime"
      file_rename(tmp, path)
    else
      system("mv -f " + dev_runtime_shell_quote(tmp) + " " + dev_runtime_shell_quote(path))
  path

# Not ".lock": compilers that share this directory and predate the file lock
# use that name for a directory, and wait for as long as it exists.
-> run_lock_path(binary)
  binary + ".flock"

# Serialize concurrent builds of one cache binary. The lock belongs to this
# process and the kernel releases it when the process ends or execs, because a
# compile does not always return here: gpu_preflight hands a @gpu program over
# to the metal compiler image, some errors exit, and a build can be killed.
# Returns nil when there is no lock to take; the build then runs unlocked.
-> acquire_run_lock(lock_path)
  # The bootstrap hosts have no lock primitive, and never race on a run.
  return nil if runtime_identity() != "compiled-runtime"
  lock = ccall("__w_file_lock", lock_path)
  lock < 0 ? nil : lock

-> release_run_lock(lock)
  if lock != nil
    ccall("__w_file_unlock", lock)
  nil

-> kick_run_cache_gc(binary)
  raw_path = env("PATH")
  return nil if raw_path == nil || raw_path == ""
  renew = StringBuffer(512)
  renew << "find "
  renew << dev_runtime_shell_quote(binary)
  renew << " "
  renew << dev_runtime_shell_quote(binary + ".id")
  renew << " "
  renew << dev_runtime_shell_quote(binary + ".sidemap")
  renew << " "
  renew << dev_runtime_shell_quote(run_lock_path(binary))
  slot = g_incremental[:run_slot]
  if slot != nil
    renew << " "
    renew << dev_runtime_shell_quote(slot + ".bin")
    renew << " "
    renew << dev_runtime_shell_quote(slot + ".manifest")
    renew << " "
    renew << dev_runtime_shell_quote(slot + ".sidemap")
  renew << " -type f -mtime +0 -exec touch {} + ; "
  sweep = "true"
  script = resolve_runtime_dir + "../bin/commands/cache_gc.sh"
  if file?(script)
    isolated = env("TUNGSTEN_CACHE_DIR")
    dir = (isolated != nil && isolated != "") ? isolated : tungsten_build_store_dir()
    if dir != nil
      sweep = "bash " + dev_runtime_shell_quote(script) + " " + dev_runtime_shell_quote(dir)
  system("({ " + renew.to_s() + sweep + "; } >/dev/null 2>&1 &)")
  nil

# Warm-run fast path: when the incremental manifest says the slot is
# current AND that exact identity is what was last published onto the run
# binary, skip every copy and rename and exec the existing inode. macOS
# validates a binary's code signature on the first exec of fresh file
# content (~200ms); re-executing an already-validated inode costs ~4ms, so
# a warm run must not rewrite the published file at all.
-> run_cache_current?(source_path, stage, binary)
  if keep_ll || incremental_env_s("TUNGSTEN_LL_PATH") != "" || incremental_env_s("TUNGSTEN_LL_DONE_MARKER") != "" || !incremental_cache_enabled?
    return false
  id = incremental_identity(source_path, stage)
  if id == nil
    return false
  slot = incremental_cache_slot(source_path, stage, id)
  if slot == nil
    return false
  g_incremental[:run_slot] = slot
  if !incremental_manifest_valid?(slot, id)
    return false
  if !file?(binary)
    return false
  read_file(binary + ".id") == id

-> publish_run_binary(source_path, stage, binary)
  if runtime_identity() == "compiled-runtime"
    if file_rename(stage, binary) != true
      return false
    if file?(stage + ".sidemap")
      file_rename(stage + ".sidemap", binary + ".sidemap")
  else
    if system("mv -f " + dev_runtime_shell_quote(stage) + " " + dev_runtime_shell_quote(binary)) != true
      return false
    system("mv -f " + dev_runtime_shell_quote(stage + ".sidemap") + " " + dev_runtime_shell_quote(binary + ".sidemap") + " 2>/dev/null")
  raw_path = env("PATH")
  if raw_path != nil && raw_path != "" && file_directory?(stage + ".dSYM")
    system("rm -rf " + dev_runtime_shell_quote(stage + ".dSYM"))
  # Same guard as the compile_one probe: identity needs ccalls the stage-0
  # VM does not provide, and without the cache the .id stamp is useless.
  if incremental_cache_enabled?
    id = incremental_identity(source_path, stage)
    if id != nil
      write_file(binary + ".id", id)
  true

# Returns the child's exact exit code, or 128+signal for a signal death.
# Builds land in a sibling .stage file under the lock and are renamed onto
# the final name, so an already-running instance keeps its old inode — a
# concurrent `run` of the same script can never truncate a binary that is
# executing. The child is spawned directly from argv: no shell, no quoting,
# no job-control chatter on stderr. The staged build is linked without a
# preflight: the file is renamed at once, and the exec below is its first run.
-> run_compiled_program(source_path, run_args)
  binary = compiled_run_output_path(source_path)
  stage = binary + ".stage"
  lock = acquire_run_lock(run_lock_path(binary))
  ok = false
  begin
    if run_cache_current?(source_path, stage, binary)
      replay_deprecations(g_incremental[:deprecations])
      ok = true
    else
      ok = compile_one(source_path, stage, false, verbose, intern_algo, false, true, false)
      if ok
        ok = publish_run_binary(source_path, stage, binary)
  rescue err
    release_run_lock(lock)
    raise err
  release_run_lock(lock)
  if !ok
    return 1
  kick_run_cache_gc(binary)

  child_argv = [binary]
  i = 0
  while i < run_args.size()
    child_argv.push(run_args[i])
    i += 1
  status = ccall("w_run_argv", child_argv)
  if status >= 256
    return 128 + (status - 256)
  if status < 0
    ccall("w_eputs", "run: could not execute [binary]")
    return 1
  status

# Parse the complete program and run lowering/type inference, but deliberately
# stop before CFG construction, ownership, LLVM emission, runtime compilation,
# or linking. This is the same stage-2 frontend used by executable builds, so
# `tungsten -c` cannot accept a different language from `tungsten compile`.
-> check_one(file_path, verbose = false)
  slot = feedback_slot(file_path, "check", verbose)
  if slot != nil && feedback_current?(slot[:previous])
    feedback_trace("hit")
    replay_deprecations(slot[:previous][:deprecations])
  else
    feedback_trace(slot == nil ? "bypass" : "miss")
    inputs = slot == nil ? nil : {probes: {}, sources: {}}
    loader = Loader.new(verbose, inputs)
    ast = loader.load_program_ast(file_path)
    lower_ast(ast, file_path, verbose, fast_mode, build_defines, math_mode, false, loader.manifest_files())
    gpu = gpu_preflight(ast, file_path)
    if slot != nil && gpu[:kernels].size() == 0 && loader_toolchain_state[:split_warning] != true && feedback_current?(inputs)
      inputs[:deprecations] = ast_get(ast, :deprecation_warnings)
      feedback_publish(slot, inputs)
  << "200 OK"
  true

# The text of the program at `path`; the loader says the same when it is missing.
-> read_program(path)
  source = read_file(path)
  if source == nil
    raise compile_error(:E_LOAD_MISSING_FILE, "Could not load '" + path + "' (resolved to '" + path + "')", nil, nil, nil)
  source

# Frontend-only modes (`--lex` / `--ast`) run before the command dispatcher,
# so they need the same structured-error boundary as check/run/compile.
-> report_frontend_error(err, source_path)
  if type(err) == "Hash" && err[:rt] == :compile_error
    ccall("w_flush")
    ccall("w_eputs", emit_compile_error(err))
    return true
  if type(err) == "String"
    ccall("w_flush")
    ccall("w_eputs", format_runtime_error(err, source_path))
    return true
  false

# Choose deterministic process-level parallelism for compile-batch. Each
# worker owns a disjoint contiguous source shard and therefore its own parser,
# AST/WIRE arenas, and emitter metadata counters. The parent alone compiles a
# runtime (when needed) and links, so parallel lowering does not multiply the
# runtime build or change final link order.
-> batch_parallel_job_count(file_count)
  if file_count < 2 || batch_worker_dir != nil || runtime_identity() != "compiled-runtime"
    return 1
  if emit_wire || tags_mode || ast_stats || keep_ll
    return 1
  if incremental_env_s("TUNGSTEN_LL_PATH") != "" || incremental_env_s("TUNGSTEN_LL_DONE_MARKER") != "" || incremental_env_s("TUNGSTEN_METAL_PATH") != "" || incremental_env_s("TUNGSTEN_SSA_REPORT") != ""
    return 1
  if env("TUNGSTEN_BATCH_PARALLEL") == "0"
    return 1

  requested = batch_jobs
  explicit = requested > 0
  if !explicit
    configured = env("TUNGSTEN_BATCH_JOBS")
    if configured != nil && configured != "" && configured != "auto"
      requested = configured.to_i()
      explicit = requested > 0

  if !explicit
    cpus = ccall("w_cpu_count")
    if cpus < 1
      cpus = 1
    # One worker per ~16 entries amortizes compiler startup and preserves the
    # in-worker parsed-AST/render caches. Eight was the measured knee on the
    # 150-program suite and bounds aggregate memory on larger hosts.
    requested = (file_count + 15) / 16
    if requested > cpus
      requested = cpus
    if requested > 8
      requested = 8
  if requested < 1
    requested = 1
  if requested > file_count
    requested = file_count
  if requested > 32
    requested = 32
  requested

-> batch_parallel_worker_options
  options = []
  if no_lto
    options.push("--no-lto")
  if explicit_lto
    options.push("--lto")
  if full_lto
    options.push("--full-lto")
  if frame_pointers
    options.push("--frame-pointers")
  if release_mode
    options.push("--release")
  if debug_requested
    options.push("--debug")
  if no_debug_requested
    options.push("--no-debug")
  if native_mode
    options.push("--native")
  elsif cpu_explicit
    options.push("--cpu")
    options.push(cpu_name)
  if cross_target != ""
    options.push("--target")
    options.push(cross_target)
  if cross_sysroot != ""
    options.push("--sysroot")
    options.push(cross_sysroot)
  if dev_mode
    options.push("--dev")
  if opt_level_override != ""
    options.push(opt_level_override)
  if fast_mode
    options.push("--fast")
  if math_mode == :strict
    options.push("--strict-math")
  efi = 0
  while efi < extra_opt_flags.size()
    options.push(extra_opt_flags[efi])
    efi += 1
  if intern_algo != "raw"
    options.push("--intern")
    options.push(intern_algo)
  if verbose
    options.push("--verbose")
  if clang_mode
    options.push("--clang")
  elsif cinder_mode
    options.push("--cinder")
  if batch_out_dir != nil && batch_out_dir != ""
    options.push("--batch-out-dir")
    options.push(batch_out_dir)
  define_keys = build_defines.keys().sort()
  i = 0
  while i < define_keys.size()
    options.push("-D" + define_keys[i] + "=" + build_defines[define_keys[i]])
    i += 1
  options

-> batch_output_binary(source)
  if batch_out_dir != nil && batch_out_dir != ""
    name = source
    slash = name.rindex("/")
    if slash != nil
      name = name.slice(slash + 1, name.size() - slash - 1)
    if name.ends_with?(".w")
      name = name.slice(0, name.size() - 2)
    return batch_out_dir + "/" + name
  source.replace(".w", ".wc")

-> batch_parallel_files_unique?(files)
  seen = {}
  i = 0
  while i < files.size()
    prior = seen[files[i]]
    if prior != nil && prior == files[i]
      return false
    seen[files[i]] = files[i]
    i += 1
  true

# A worker frees nothing between programs, and a program that uses a large
# library takes 1 GB. One that has grown past its limit therefore hands the
# rest of its shard, from file FIRST on, to a fresh copy of itself, which keeps
# the process id and the logs. The parent finds a program that failed before
# the change by its missing output. Returns when there is no need, or no way.
-> batch_worker_renew(first)
  return nil if Process.memory_footprint < batch_worker_memory_mb * 1048576
  if verbose
    << "  batch worker: file [first] on in a fresh process"
  ccall("w_flush")
  exec_args = [ccall("w_executable_path")]
  worker_args = argv()
  ai = 0
  while ai < worker_args.size()
    if worker_args[ai] == "--batch-worker-from"
      ai += 2
    else
      exec_args.push(worker_args[ai])
      ai += 1
  exec_args.push("--batch-worker-from")
  exec_args.push(first.to_s())
  Process.exec(exec_args)
  nil

-> batch_parallel_emit(files, jobs, worker_options)
  root = capture("mktemp -d " + dev_runtime_shell_quote(implicit_ll_root() + "/batch-emit.XXXXXX") + " 2>/dev/null").strip()
  if root == ""
    return {ok: false, root: nil, jobs: [], message: "could not create parallel batch scratch directory"}
  exe = ccall("w_executable_path")
  if exe == nil || exe == ""
    return {ok: false, root: root, jobs: [], message: "compiler executable path is unavailable"}

  workers = []
  base = files.size() / jobs
  extra = files.size() % jobs
  start = 0
  wi = 0
  spawn_error = nil
  while wi < jobs && spawn_error == nil
    count = base
    if wi < extra
      count += 1
    dir = root + "/worker-" + wi.to_s()
    out_log = root + "/worker-" + wi.to_s() + ".out"
    err_log = root + "/worker-" + wi.to_s() + ".err"
    if system("mkdir -p " + dev_runtime_shell_quote(dir)) != true
      spawn_error = "could not create worker directory " + dir
    else
      argv = [exe, "compile-batch", "--emit-ll", "--jobs", "1", "--batch-worker-dir", dir]
      oi = 0
      while oi < worker_options.size()
        argv.push(worker_options[oi])
        oi += 1
      fi = 0
      while fi < count
        argv.push(files[start + fi])
        fi += 1
      cmd = StringBuffer(256 + count * 64)
      ai = 0
      while ai < argv.size()
        if ai > 0
          cmd << " "
        cmd << dev_runtime_shell_quote(argv[ai])
        ai += 1
      cmd << " >"
      cmd << dev_runtime_shell_quote(out_log)
      cmd << " 2>"
      cmd << dev_runtime_shell_quote(err_log)
      begin
        process = Process.spawn(["/bin/sh", "-c", cmd.to_s()])
        workers.push({process: process, dir: dir, out_log: out_log, err_log: err_log, start: start, count: count})
      rescue err
        spawn_error = err.to_s()
    start += count
    wi += 1

  if spawn_error != nil
    i = 0
    while i < workers.size()
      workers[i][:process].kill()
      workers[i][:process].wait()
      i += 1
    return {ok: false, root: root, jobs: [], message: "parallel worker spawn failed: " + spawn_error}

  failed = false
  i = 0
  while i < workers.size()
    status = workers[i][:process].wait()
    workers[i][:status] = status
    if status != 0
      failed = true
    i += 1

  # Replay worker logs in source-shard order, not completion order.
  i = 0
  while i < workers.size()
    out_log = workers[i][:out_log]
    if file?(out_log)
      out_text = read_file(out_log)
      if out_text != nil && out_text != ""
        ccall("w_print", out_text)
      ccall("__w_unlink", out_log)
    err_log = workers[i][:err_log]
    if file?(err_log)
      err_text = read_file(err_log)
      if err_text != nil && err_text != ""
        ccall("w_eputs", err_text)
      ccall("__w_unlink", err_log)
    i += 1

  emitted = []
  i = 0
  while i < workers.size()
    worker = workers[i]
    li = 0
    while li < worker[:count]
      source = files[worker[:start] + li]
      ll = worker[:dir] + "/" + li.to_s() + ".ll"
      if !file?(ll) || !file?(ll + ".done")
        failed = true
      emitted.push({ll: ll, bin: batch_output_binary(source), source: source, implicit_ll: true})
      li += 1
    i += 1

  if failed
    return {ok: false, root: root, jobs: emitted, message: "one or more parallel batch workers failed"}
  {ok: true, root: root, jobs: emitted, message: nil}

# Parent-side parallel clang. Emission workers already produced .ll;
# linking them serially is the remaining wall-time tail. Each child is
# the same compiler in --batch-link-worker mode so the clang command,
# runtime archive, and companion gating stay identical to compile_one.
-> batch_parallel_link(ll_jobs, runtime_objs, jobs, verbose)
  if ll_jobs.size() < 2 || jobs < 2 || runtime_identity() != "compiled-runtime"
    return nil
  exe = ccall("w_executable_path")
  if exe == nil || exe == ""
    return nil
  root = capture("mktemp -d " + dev_runtime_shell_quote(implicit_ll_root() + "/batch-link.XXXXXX") + " 2>/dev/null").strip()
  if root == ""
    return nil

  workers = []
  base = ll_jobs.size() / jobs
  extra = ll_jobs.size() % jobs
  start = 0
  wi = 0
  spawn_error = nil
  worker_options = batch_parallel_worker_options()
  runtime_arg = ""
  if runtime_objs != nil
    runtime_arg = runtime_objs.to_s()
  while wi < jobs && spawn_error == nil
    count = base
    if wi < extra
      count += 1
    out_log = root + "/worker-" + wi.to_s() + ".out"
    err_log = root + "/worker-" + wi.to_s() + ".err"
    argv = [exe, "compile-batch", "--batch-link-worker", "--jobs", "1"]
    if runtime_arg != ""
      argv.push("--batch-runtime-objs")
      argv.push(runtime_arg)
    oi = 0
    while oi < worker_options.size()
      argv.push(worker_options[oi])
      oi += 1
    fi = 0
    while fi < count
      job = ll_jobs[start + fi]
      argv.push(job[:ll])
      argv.push(job[:bin])
      fi += 1
    cmd = StringBuffer(256 + count * 64)
    ai = 0
    while ai < argv.size()
      if ai > 0
        cmd << " "
      cmd << dev_runtime_shell_quote(argv[ai])
      ai += 1
    cmd << " >"
    cmd << dev_runtime_shell_quote(out_log)
    cmd << " 2>"
    cmd << dev_runtime_shell_quote(err_log)
    begin
      process = Process.spawn(["/bin/sh", "-c", cmd.to_s()])
      workers.push({process: process, out_log: out_log, err_log: err_log, start: start, count: count})
    rescue err
      spawn_error = err.to_s()
    start += count
    wi += 1

  if spawn_error != nil
    i = 0
    while i < workers.size()
      workers[i][:process].kill()
      workers[i][:process].wait()
      i += 1
    system("rm -rf " + dev_runtime_shell_quote(root))
    return {ok: false, failed: ll_jobs.size(), message: "parallel link spawn failed: " + spawn_error}

  failed = 0
  i = 0
  while i < workers.size()
    status = workers[i][:process].wait()
    if status != 0
      failed += 1
    out_log = workers[i][:out_log]
    if file?(out_log)
      out_text = read_file(out_log)
      if out_text != nil && out_text != ""
        ccall("w_print", out_text)
      ccall("__w_unlink", out_log)
    err_log = workers[i][:err_log]
    if file?(err_log)
      err_text = read_file(err_log)
      if err_text != nil && err_text != ""
        ccall("w_eputs", err_text)
      ccall("__w_unlink", err_log)
    i += 1
  system("rmdir " + dev_runtime_shell_quote(root) + " 2>/dev/null")
  {ok: failed == 0, failed: failed, message: nil}
