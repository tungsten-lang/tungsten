# cinder/driver — End-to-end Cinder `.ll` / `.w` -> `.o` -> Native Executable Driver.
#
# Compiles `.ll` IR directly to Mach-O 64 `.o` (macOS ARM64) or ELF64 `.o` (Linux x86_64 / AArch64)
# in pure Tungsten, and links executables directly with the OS linker (`ld` on macOS,
# `ld.lld` / `ld` on Linux) — ZERO `clang`, `opt`, `llc`, or `as` subprocesses!

use ./jit_mem
use ./opt_config
use ./macho64
use ./macho64_exec
use ./elf64
use ./ll_a64
use ./ll_x64
use ./ll_a64_reuse
use ./lto

-> cinder_shq(s)
  "'" + s.gsub("'", "'\\''") + "'"

# This host as a target: its architecture, OS and, on macOS, the OS version
# programs are built for (MACOSX_DEPLOYMENT_TARGET, else the running release).
-> cinder_default_target
  os = cinder_host_os()
  arch = cinder_host_arch()
  if os == "macos"
    return "arm64-apple-macosx" + cinder_host_macos_version()
  if arch == "x86_64"
    return "x86_64-unknown-linux-gnu"
  "aarch64-unknown-linux-gnu"

# The minimum macOS a Mach-O target names: `arm64-apple-macosx15.4` -> "15.4.0",
# or this host's version when the triple has none.
-> cinder_triple_macos_version(tgt)
  at = tgt.index("macosx")
  skip = 6
  if at == nil
    at = tgt.index("macos")
    skip = 5
  if at != nil
    v = tgt.slice(at + skip, tgt.size() - at - skip)
    return cinder_normalize_os_version(v) if v != "" && v[0] >= "0" && v[0] <= "9"
  cinder_host_macos_version()

# Parse & validate a target triple into `[arch, os, norm_triple, os_version]` (`arch`: "arm64"|"x86_64",
# `os`: "macos"|"linux", `os_version`: the minimum macOS as "X.Y.Z", "" on Linux),
# or print an error and return nil for unsupported architectures/OSes!
-> cinder_parse_target(target_triple)
  tgt = target_triple == "" ? cinder_default_target() : target_triple.strip().downcase()
  arch = ""
  if tgt.starts_with?("arm64") || tgt.starts_with?("aarch64")
    arch = "arm64"
  elsif tgt.starts_with?("x86_64") || tgt.starts_with?("amd64")
    arch = "x86_64"
  else
    ccall("w_eputs", "cinder: unsupported target architecture in triple: " + target_triple)
    return nil
  os = ""
  if tgt.index("apple") != nil || tgt.index("darwin") != nil || tgt.index("macos") != nil
    os = "macos"
  elsif tgt.index("linux") != nil
    os = "linux"
  else
    ccall("w_eputs", "cinder: unsupported target OS in triple: " + target_triple)
    return nil
  if arch == "x86_64" && os == "macos"
    ccall("w_eputs", "cinder: unsupported target combination (Mach-O x86_64 emitter unavailable): " + target_triple)
    return nil
  [arch, os, tgt, os == "macos" ? cinder_triple_macos_version(tgt) : ""]

# Bind `cfg` to a parsed target: its CPU (-mcpu/-mattr; native only for this
# host) and its minimum OS version. Returns false when the CPU does not resolve.
-> cinder_bind_target(cfg, pt)
  h_arch = cinder_host_arch()
  h_arch = "arm64" if h_arch == "aarch64"
  cfg.os_version = pt[3]
  cfg.bind_target(pt[0], pt[0] == h_arch && pt[1] == cinder_host_os())

# Compile an in-memory `.ll` IR string directly to a binary `.o` object file (`Mach-O 64` or `ELF64`).
# When `embed_lto_ir` is true (`-c -flto` / `-c --lto`), embeds the `CNDRLTO1` Fat-LTO section!
-> cinder_compile_ll_str_to_obj(src, obj_path, target_triple = "", opt_cfg = nil, embed_lto_ir = false)
  t0 = clock
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  pt = cinder_parse_target(target_triple)
  return [false, 0, 0] if pt == nil
  return [false, 0, 0] if !cinder_bind_target(cfg, pt)
  is_x64 = pt[0] == "x86_64"
  is_mac = pt[1] == "macos"
  ok = false
  nbytes = 0
  if is_x64
    w = cinder_compile_ll_x64(src, cfg)
    w.set_lto_ir(src) if embed_lto_ir
    b = w.build_bytes()
    nbytes = b.len
    ok = b.write_file(obj_path)
  else
    w = cinder_compile_ll_a64(src, is_mac, cfg)
    w.set_lto_ir(src) if embed_lto_ir
    tb0 = clock
    b = w.build_bytes()
    tb1 = clock
    nbytes = b.len
    ok = b.write_file(obj_path)
    tb2 = clock
    if env("CINDER_PROFILE") == "1"
      ms_bb = ((tb1 - tb0) * ~1000.0).to_i()
      ms_wf = ((tb2 - tb1) * ~1000.0).to_i()
      ccall("w_eputs", "\[cinder-profile\] macho_emit (ms): build_bytes=" + ms_bb.to_s() + " write_file=" + ms_wf.to_s() + " obj_bytes=" + nbytes.to_s())
  [ok, ((clock - t0) * ~1000.0).to_i(), nbytes]

# Compile an LLVM IR `.ll` file directly to a binary `.o` object file (`Mach-O 64` or `ELF64`).
# Returns `[ok_bool, elapsed_ms_i64, out_bytes_i64]`.
-> cinder_compile_ll_to_obj(ll_path, obj_path, target_triple = "", opt_cfg = nil)
  src = read_file(ll_path)
  if src == nil
    ccall("w_eputs", "cinder: cannot read " + ll_path)
    return [false, 0, 0]
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  cinder_compile_ll_str_to_obj(src, obj_path, target_triple, cfg, cfg.lto_enabled?())

# Inspect `.ll` text for optional Tungsten companion bridges & system libraries (matching `compiler/lib/driver/ir.w`)
-> cinder_detect_ll_link_needs(ll_text)
  # Method names for dynamic dispatch can be string data, unlike symbol references.
  needs = {
    lexchars:    ll_text.index("lchs") != nil || ll_text.index("lexchars") != nil || cinder_ll_has_code?(ll_text, "@w_lexchar_"),
    unicode:     cinder_ll_has_code?(ll_text, "@w_string_normalize") || cinder_ll_has_code?(ll_text, "@w_string_grapheme_next") || cinder_ll_has_code?(ll_text, "@w_approx_eq") || cinder_ll_has_code?(ll_text, "@w_unicode_"),
    prime:       cinder_ll_has_code?(ll_text, "@w_prime_") || cinder_ll_has_code?(ll_text, "@w_primes_") || cinder_ll_has_code?(ll_text, "@w_bigint_prime"),
    blas:        cinder_ll_has_code?(ll_text, "@w_blas_") || cinder_ll_has_code?(ll_text, "@w_array_cos_") || cinder_ll_has_code?(ll_text, "@w_array_sin_") || cinder_ll_has_code?(ll_text, "@w_array_sqrt_") || cinder_ll_has_code?(ll_text, "@w_array_exp_") || cinder_ll_has_code?(ll_text, "@w_array_log_") || cinder_ll_has_code?(ll_text, "@w_array_tan_"),
    sparse:      cinder_ll_has_code?(ll_text, "@w_sparse_"),
    bridges:     cinder_ll_has_code?(ll_text, "@w_metal_") || cinder_ll_has_code?(ll_text, "@w_gfx_") || cinder_ll_has_code?(ll_text, "@w_hid_") || cinder_ll_has_code?(ll_text, "@w_fused_gpu_run") || cinder_ll_has_code?(ll_text, "@w_gpu_"),
    quartz:      cinder_ll_has_code?(ll_text, "@w_cg_"),
    media:       cinder_ll_has_code?(ll_text, "@w_media_"),
    credentials: cinder_ll_has_code?(ll_text, "@w_cred_"),
    wtensor:     cinder_ll_has_code?(ll_text, "@w_tensor_"),
    sci_io:      cinder_ll_has_code?(ll_text, "@w_sci_"),
    zstd:        cinder_ll_has_code?(ll_text, "@ZSTD_decompress") || cinder_ll_has_code?(ll_text, "@w_zstd_") || cinder_ll_has_code?(ll_text, "@w_slab_init_static_zstd"),
    gc:          cinder_ll_has_code?(ll_text, "@w_gc_enable("),
    dyn_exp:     env("TUNGSTEN_DYNAMIC_EXPORTS") == "1" || cinder_ll_has_code?(ll_text, "@w_jit_load_object("),
    http2:       cinder_ll_has_code?(ll_text, "@w_h2_") || cinder_ll_has_code?(ll_text, "@nghttp2_"),
    tls:         cinder_ll_has_code?(ll_text, "@SSL_CTX_") || cinder_ll_has_code?(ll_text, "@OPENSSL_")
  }
  needs

# Locate Tungsten root directory (normalized so `loader_core_source?` matches Core paths cleanly)
-> cinder_tungsten_root
  r = env("TUNGSTEN_ROOT")
  return File.expand_path(r) if r != nil && r != ""
  return File.expand_path(".") if file?("core/runtime/program_slice.w") || file?("runtime/wvalue.h")
  rt = ccall("w_runtime_dir")
  return File.expand_path(rt + "/..") if rt != nil && rt != ""
  File.expand_path(".")

G_CINDER_LINK_MEMO = {}

-> cinder_u64_hex(h)
  hex = "0123456789abcdef"
  sb = StringBuffer(16)
  sh = 60
  while sh >= 0
    sb << hex.slice((h >> sh) & 15, 1)
    sh -= 4
  sb.to_s()

fn cinder_fnv64_seed(n) (i64) u64
  (0xCBF29CE484222325 ## u64) ^ (n ## u64)

fn cinder_fnv64_raw(p, n) (i64, i64) u64
  cinder_fnv64_update(p, n, cinder_fnv64_seed(n))

fn cinder_fnv64_update(p, n, h) (i64 i64 u64) u64
  prime = 0x100000001B3 ## u64
  i = 0 ## i64
  while i + 8 <= n
    w = raw_load_u64(p, i)
    h = (h ^ w) * prime
    i = i + 8
  while i < n
    b = raw_load_u8(p, i) ## u64
    h = (h ^ b) * prime
    i = i + 1
  h

-> cinder_fnv64_hex(s)
  n = cinder_blen(s)
  tmp = ByteBuf.new(n + 1)
  tmp.put_ascii(s)
  h = cinder_fnv64_raw(tmp.raw_ptr() ## i64, tmp.len ## i64)
  cinder_u64_hex(h)

-> cinder_hash_file_content(path)
  file = cinder_open_raw_file(path)
  return "missing" if file == nil
  fp = file[0]; size = file[1]
  # Hash the compiler images a chunk at a time. Only the last read may
  # have a partial word, so the fingerprint is identical to a single read.
  chunk = size < 65536 ? size : 65536
  bb = ByteBuf.new(chunk)
  h = cinder_fnv64_seed(size ## i64) ## u64
  left = size
  while left > 0
    n = left < chunk ? left : chunk
    got = cinder_buf_call4(CINDER_STDIO_PTRS[6], bb.raw_ptr(), 1, n, fp)
    if got != n
      cinder_buf_call1(CINDER_STDIO_PTRS[3], fp)
      return "missing"
    h = cinder_fnv64_update(bb.raw_ptr() ## i64, n ## i64, h)
    left -= n
  cinder_buf_call1(CINDER_STDIO_PTRS[3], fp)
  cinder_u64_hex(h)

-> cinder_stat_sig(path)
  st = File.stat(path)
  st != nil ? (st.size().to_s() + ":" + st.mtime_ns().to_s()) : "0"

# Content-addressed digest of a directory's `.w` files (sorted, ZERO subprocesses, works with `PATH=""`).
-> cinder_dir_w_digest(dir_path, memo_tag)
  mkey = memo_tag + "|" + dir_path
  cached = G_CINDER_LINK_MEMO[mkey]
  return cached if cached != nil
  return "" if !file_directory?(dir_path)
  ents = ccall("__w_file_read_dir", dir_path)
  return "" if ents == nil
  files = []
  ei = 0
  while ei < ents.size()
    nm = ents[ei]
    files.push(nm) if nm.ends_with?(".w")
    ei += 1
  fi = 1
  while fi < files.size()
    cur = files[fi]
    j = fi - 1
    while j >= 0 && files[j] > cur
      files[j + 1] = files[j]
      j -= 1
    files[j + 1] = cur
    fi += 1
  sb = StringBuffer(files.size() * 48)
  fi = 0
  while fi < files.size()
    nm = files[fi]
    sb << nm
    sb << "="
    sb << cinder_hash_file_content(dir_path + "/" + nm)
    sb << "\n"
    fi += 1
  dig = cinder_fnv64_hex(sb.to_s())
  G_CINDER_LINK_MEMO[mkey] = dig
  dig

-> cinder_native_rt_digest(root)
  cinder_dir_w_digest(root + "/core/runtime", "native_rt_digest")

-> cinder_backend_digest(root)
  cinder_exe = ccall("w_executable_path")
  if cinder_exe != nil && file?(cinder_exe)
    # Both the runtime archive and the module object need this fingerprint.
    key = "backend|" + cinder_exe
    if G_CINDER_LINK_MEMO[key] == nil
      G_CINDER_LINK_MEMO[key] = cinder_hash_file_content(cinder_exe)
    return G_CINDER_LINK_MEMO[key]
  d = cinder_dir_w_digest(root + "/bits/tungsten-cinder/lib", "cinder_lib_digest")
  d != "" ? d : "no-cn"

-> cinder_native_rt_tuning_sig
  keys = [
    "TUNGSTEN_FREE", "TUNGSTEN_DEFINES", "TUNGSTEN_BOUNDS_CHECKS",
    "TUNGSTEN_LOOP_RELEASE", "TUNGSTEN_PARAM_INFER", "TUNGSTEN_DEMOTE_TOP_LEVEL",
    "TUNGSTEN_LLVM_FASTCC", "TUNGSTEN_CARRY_UNROLL", "TUNGSTEN_MARCH_ARGS"
  ]
  sb = StringBuffer(128)
  ki = 0
  while ki < keys.size()
    v = env(keys[ki])
    if v != nil && v != ""
      sb << keys[ki]
      sb << "="
      sb << v
      sb << ";"
    ki += 1
  sb.to_s()

# A TLS=1 build (the compiler's `tls_requested?`): its runtime slice is
# core/runtime/program_slice_tls.w, which calls OpenSSL directly, and its archive
# is named `runtime-w-v1-tls-<digest>.a` (the compiler's native_w_runtime_slice).
-> cinder_tls_requested?
  env("TLS") != nil || env("TUNGSTEN_TLS") != nil

-> cinder_native_rt_slice
  cinder_tls_requested?() ? "core/runtime/program_slice_tls.w" : "core/runtime/program_slice.w"

# The OpenSSL link flags of a TLS=1 link that was given none (`cinder compile`
# run by hand; the compiler passes its own). `bin/commands/toolchain.sh openssl`
# is the compiler's lookup in shell, so both link the same OpenSSL. "" when
# there is none: the link then fails on the undefined SSL_* symbols.
-> cinder_tls_link_args(root)
  memo = G_CINDER_LINK_MEMO["tls_link_args"]
  return memo if memo != nil
  flags = capture("bash " + cinder_shq(root + "/bin/commands/toolchain.sh") + " openssl ldflags 2>/dev/null").strip()
  G_CINDER_LINK_MEMO["tls_link_args"] = flags
  flags

# A TLS=1 link must never get the stub: an archive handed in from outside
# (TUNGSTEN_RUNTIME_ARCHIVE, --runtime) has to make the TLS slice's OpenSSL calls.
# bin/cinder.w asks once, before anything is compiled, and stops when it does not.
-> cinder_tls_archive_ok?(archive)
  return true if !cinder_tls_requested?() || archive == nil || archive == ""
  name = archive.split("/").last()
  return true if name.starts_with?("runtime-w-") && name.index("-tls-") != nil
  bytes = read_file(archive)
  return true if bytes != nil && bytes.index("SSL_CTX_new") != nil
  ccall("w_eputs", "cinder: TLS requested, but the runtime archive " + archive + " was built without TLS (its TLS entry points are the stub)")
  false

# Build (once, content-addressed, checkout-path-independent) and return the pure-Tungsten
# static runtime archive `runtime-w-v1-<digest>.a` from `core/runtime/program_slice.w`
# (`runtime-w-v1-tls-<digest>.a` from `program_slice_tls.w` for a TLS=1 build)!
# ZERO C compiler, ZERO `ar`, ZERO `ranlib`; warm hit is < 1 ms and works with `PATH=""`.
-> cinder_ensure_native_w_runtime_archive(root, target_triple = "", opt_cfg = nil)
  slice = cinder_native_rt_slice()
  return "" if !file?(root + "/" + slice)
  pt = cinder_parse_target(target_triple)
  return "" if pt == nil
  tgt = pt[2]
  is_x64 = pt[0] == "x86_64"
  is_mac = pt[1] == "macos"
  # Keep the runtime's fixed optimization policy, but compile its instructions
  # and its source guards for exactly the CPU of the module being linked.
  rt_cfg = CinderOptConfig.new(3)
  if opt_cfg != nil
    rt_cfg.mcpu = opt_cfg.mcpu
    rt_cfg.mattr = opt_cfg.mattr
    rt_cfg.mtune = opt_cfg.mtune
  return "" if !cinder_bind_target(rt_cfg, pt)
  tc = env("TUNGSTEN_COMPILER")
  tc = root + "/bin/tungsten-compiler" if tc == nil || tc == ""
  rt_dig = cinder_native_rt_digest(root)
  return "" if rt_dig == ""
  tc_sig = file?(tc) ? cinder_hash_file_content(tc) : "no-tc"
  cn_sig = cinder_backend_digest(root)
  tune_sig = cinder_native_rt_tuning_sig() + "|" + rt_cfg.tuning().identity()
  key = "runtime-w-v4|" + tgt + "|" + rt_cfg.cpu().identity() + "|" + rt_cfg.mtune + "|" + rt_dig + "|" + tc_sig + "|" + cn_sig + "|" + tune_sig
  tls_tag = ""
  if cinder_tls_requested?()
    key = key + "|tls"
    tls_tag = "tls-"
  ar_name = "runtime-w-v1-" + tls_tag + cinder_fnv64_hex(key) + ".a"
  comp_dir = cinder_comp_cache_dir(root)
  ar_path = comp_dir + "/" + ar_name

  memo_k = "native_rt_ar|" + ar_path
  if G_CINDER_LINK_MEMO[memo_k] != nil && file?(G_CINDER_LINK_MEMO[memo_k])
    return G_CINDER_LINK_MEMO[memo_k]
  if file?(ar_path)
    G_CINDER_LINK_MEMO[memo_k] = ar_path
    return ar_path

  # Reuse read-only from the default build store when isolated TUNGSTEN_CACHE_DIR is active
  def_dir = cinder_default_store_comp_dir(root)
  if def_dir != comp_dir
    def_ar = def_dir + "/" + ar_name
    if file?(def_ar)
      G_CINDER_LINK_MEMO[memo_k] = def_ar
      return def_ar

  return "" if !file?(tc)
  ccall("__w_mkdir_p", comp_dir)
  ts = (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  tmp_ll = comp_dir + "/runtime-w-build-" + ts + ".ll"
  tmp_out = comp_dir + "/runtime-w-build-" + ts + ".out"
  tmp_ar = ar_path + ".tmp." + ts

  # Compile from checkout root by relative path with TUNGSTEN_ROOT unset (using POSIX shell
  # builtins only so `PATH=""` works too!) so the archive bytes never embed `$ROOT/`.
  tgt_flag = target_triple != "" ? (" --target " + cinder_shq(target_triple)) : ""
  tgt_flag += cinder_frontend_cpu_flags(rt_cfg)
  un_env = ""
  if (env("TUNGSTEN_UNIT_NAMES") == nil || env("TUNGSTEN_UNIT_NAMES") == "") && file?(root + "/data/unit_names.txt")
    un_env = "TUNGSTEN_UNIT_NAMES=" + cinder_shq(root + "/data/unit_names.txt") + " "
  cmd = "cd " + cinder_shq(root) + " && unset TUNGSTEN_ROOT && " + un_env + "TUNGSTEN_RUNTIME_SLICE=1 TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_PATH=" + cinder_shq(tmp_ll) + " " + cinder_shq(tc) + " compile --emit-ll --release --no-debug" + tgt_flag + " " + slice + " --out " + cinder_shq(tmp_out)
  if !system(cmd)
    cinder_fast_unlink(tmp_ll)
    cinder_fast_unlink(tmp_ll + ".done")
    ccall("w_eputs", "cinder: failed to emit pure-Tungsten runtime slice IR")
    return ""
  ir_src = read_file(tmp_ll)
  cinder_fast_unlink(tmp_ll)
  cinder_fast_unlink(tmp_ll + ".done")
  return "" if ir_src == nil || ir_src == ""

  rt_cfg.debug = false
  rt_cfg.lto_mode = :none
  obj_bb = is_x64 ? cinder_compile_ll_x64(ir_src, rt_cfg).build_bytes() : cinder_compile_ll_a64(ir_src, is_mac, rt_cfg, false, true).build_bytes()
  if obj_bb == nil || obj_bb.len == 0
    ccall("w_eputs", "cinder: failed to compile pure-Tungsten runtime slice object")
    return ""
  ok_ar = cinder_write_static_archive([["runtime_w.o", obj_bb]], tmp_ar, is_mac && !is_x64)
  if ok_ar
    file_rename(tmp_ar, ar_path)
  cinder_fast_unlink(tmp_ar)
  if file?(ar_path)
    G_CINDER_LINK_MEMO[memo_k] = ar_path
    return ar_path
  ""

-> cinder_runtime_quick_stamp(root)
  if file?(root + "/core/runtime/program_slice.w")
    return cinder_native_rt_digest(root)
  sig = root + "|" + cinder_stat_sig(root + "/runtime/runtime.h") +
        "|" + cinder_stat_sig(root + "/runtime/wvalue.h")
  cinder_fnv64_hex(sig)

-> cinder_fast_unlink(path)
  return nil if path == nil || path == ""
  ccall("__w_unlink", path) if file?(path)
  nil

# Build (once, content-addressed) and return a tiny ~1 KB Mach-O/ELF minimal runtime `.o` providing
# `g_string_slab`, `w_preflight`, zero-copy `w_slab_init_static`, and `w_slab_freeze_safe` compiled
# directly in-process by Cinder (ZERO `cc` subprocesses!).
-> cinder_min_slab_rt_obj(root)
  comp_dir = cinder_comp_cache_dir(root)
  min_ir = "@.pf_env = private unnamed_addr constant \[19 x i8] c\"TUNGSTEN_PREFLIGHT\\00\", align 1\n" +
           "@g_string_slab = global \[128 x i8] zeroinitializer, align 8\n" +
           "declare ptr @getenv(ptr)\n" +
           "declare void @_exit(i32)\n" +
           "define void @w_preflight() {\n" +
           "entry:\n" +
           "  %p = call ptr @getenv(ptr @.pf_env)\n" +
           "  %n = icmp eq ptr %p, null\n" +
           "  br i1 %n, label %done, label %chk\n" +
           "chk:\n" +
           "  %c = load i8, ptr %p, align 1\n" +
           "  %z = icmp eq i8 %c, 0\n" +
           "  br i1 %z, label %done, label %quit\n" +
           "quit:\n" +
           "  call void @_exit(i32 0)\n" +
           "  ret void\n" +
           "done:\n" +
           "  ret void\n" +
           "}\n" +
           "define void @w_slab_init_static(ptr %data, i32 %total_slots) {\n" +
           "entry:\n" +
           "  %cur = load ptr, ptr @g_string_slab, align 8\n" +
           "  %has = icmp ne ptr %cur, null\n" +
           "  br i1 %has, label %done, label %init\n" +
           "init:\n" +
           "  store ptr %data, ptr @g_string_slab, align 8\n" +
           "  %p_ns = getelementptr inbounds i8, ptr @g_string_slab, i64 8\n" +
           "  store i32 %total_slots, ptr %p_ns, align 4\n" +
           "  %p_ss = getelementptr inbounds i8, ptr @g_string_slab, i64 84\n" +
           "  store i32 %total_slots, ptr %p_ss, align 4\n" +
           "  %p_ro = getelementptr inbounds i8, ptr @g_string_slab, i64 88\n" +
           "  store i8 1, ptr %p_ro, align 1\n" +
           "  ret void\n" +
           "done:\n" +
           "  ret void\n" +
           "}\n" +
           "define i64 @w_slab_freeze_safe() {\n" +
           "entry:\n" +
           "  %p_fr = getelementptr inbounds i8, ptr @g_string_slab, i64 80\n" +
           "  store i32 1, ptr %p_fr, align 4\n" +
           "  ret i64 0\n" +
           "}\n"
  min_o = comp_dir + "/cinder-minrt-v2-" + cinder_fnv64_hex(min_ir + "|" + cinder_default_target()) + ".o"
  return min_o if file?(min_o)
  ccall("__w_mkdir_p", comp_dir)
  ts = (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  tmp_o = min_o + ".tmp." + ts
  cfg_min = CinderOptConfig.new(2)
  cfg_min.debug = false
  cfg_min.lto_mode = :none
  res = cinder_compile_ll_str_to_obj(min_ir, tmp_o, "", cfg_min, false)
  file_rename(tmp_o, min_o) if res[0]
  cinder_fast_unlink(tmp_o)
  file?(min_o) ? min_o : ""

-> cinder_comp_cache_dir(root)
  comp_dir = env("TUNGSTEN_CACHE_DIR")
  return comp_dir if comp_dir != nil && comp_dir != ""
  store = env("TUNGSTEN_BUILD_STORE")
  if store == nil || store == ""
    th = env("TUNGSTEN_HOME")
    if th == nil || th == ""
      hm = env("HOME")
      th = (hm != nil && hm != "") ? (hm + "/.tungsten") : (root + "/.tungsten")
    store = th + "/cache"
  store + "/compile"

# Query or load cached macOS linker & runtime archive environment in < 0.05 ms (ZERO subprocesses when warm!).
# Returns `[rt_a, ld_bin, sdk, sdk_ver, rt_lib_flags, adhoc_flag]`.
-> cinder_macos_link_env(root, needs)
  comp_dir = cinder_comp_cache_dir(root)
  dep_target = env("MACOSX_DEPLOYMENT_TARGET")
  dep_key = (dep_target != nil && dep_target != "") ? dep_target : "default"
  variant = (needs[:zstd] ? "z1" : "z0") + "_" + (needs[:gc] ? "g1" : "g0") + (cinder_tls_requested?() ? "_t1" : "") + "_" + dep_key.gsub(".", "_") + "_" + cinder_runtime_quick_stamp(root)
  stamp_path = comp_dir + "/cinder-link-v3-" + variant + ".txt"

  mem = G_CINDER_LINK_MEMO[stamp_path]
  if mem != nil && mem[0] != "" && file?(mem[0])
    return mem

  cached_txt = read_file(stamp_path)
  if cached_txt != nil
    lines = cached_txt.split("\n")
    if lines.size() >= 6 && lines[0] != "" && file?(lines[0]) && lines[1] != ""
      rec = [lines[0], lines[1], lines[2], lines[3], lines[4], lines[5]]
      G_CINDER_LINK_MEMO[stamp_path] = rec
      return rec

  # Cold probe (runs once per build store / runtime rebuild, then persisted on disk!)
  rt_a = ""
  if needs[:native_w_rt] == true || (file?(root + "/core/runtime/program_slice.w") && env("CINDER_LEGACY_C_RT") != "1")
    rt_a = cinder_ensure_native_w_runtime_archive(root, "")
    needs[:native_w_rt] = true if rt_a != ""
  else
    zstd_chk = needs[:zstd] ? "ar t \"$f\" 2>/dev/null | grep -q '^slab_zstd\\.o$' && " : ""
    gc_chk = needs[:gc] ? "nm -g \"$f\" 2>/dev/null | grep -q 'w_gc_register_slow' && " : "! nm -u \"$f\" 2>/dev/null | grep -q 'w_gc_register_slow' && "
    lto_chk = "nm -g \"$f\" 2>/dev/null | grep -q 'w_bigint_alloc_hot_cold' && "
    probe_cmd = "sh -c 'for f in $(ls -t " + cinder_shq(comp_dir) + "/runtime-*.a 2>/dev/null); do if " + zstd_chk + gc_chk + lto_chk + "true; then tmp=$(mktemp -d); (cd \"$tmp\" && ar x \"$f\" runtime.o 2>/dev/null); if test -f \"$tmp/runtime.o\" && ! file \"$tmp/runtime.o\" | grep -qi bitcode; then rm -rf \"$tmp\"; echo \"$f\"; break; fi; rm -rf \"$tmp\"; fi; done'"
    rt_a = capture(probe_cmd).strip()
    if rt_a == ""
      warm_w = "/tmp/cinder_rt_warm_" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s() + ".w"
      warm_o = warm_w + ".bin"
      warm_src = "x = \"a\"\n"
      warm_src += "if false\n  ccall(\"w_gc_enable\")\n" if needs[:gc]
      write_file(warm_w, warm_src)
      tc = root + "/bin/tungsten-compiler"
      zflag = needs[:zstd] ? " --intern zstd" : ""
      system("TUNGSTEN_BACKEND=clang TUNGSTEN_ROOT=" + cinder_shq(root) + " " + cinder_shq(tc) + " compile --no-lto" + zflag + " " + cinder_shq(warm_w) + " -o " + cinder_shq(warm_o) + " >/dev/null 2>&1")
      cinder_fast_unlink(warm_w)
      cinder_fast_unlink(warm_o)
      cinder_fast_unlink(warm_o + ".sidemap")
      rt_a = capture(probe_cmd).strip()

  ld_bin = capture("xcrun --sdk macosx --find ld 2>/dev/null").strip()
  ld_bin = "/usr/bin/ld" if ld_bin == ""
  sdk = capture("xcrun --sdk macosx --show-sdk-path 2>/dev/null").strip()
  sdk_ver = dep_target
  if sdk_ver == nil || sdk_ver == ""
    sdk_ver = capture("xcrun --sdk macosx --show-sdk-version 2>/dev/null").strip()
  if sdk_ver == ""
    sdk_ver = capture("sw_vers -productVersion 2>/dev/null").strip()
  sdk_ver = "14.0.0" if sdk_ver == ""

  lib_sb = StringBuffer(192)
  hb = capture("brew --prefix 2>/dev/null").strip()
  if hb != "" && system("test -d " + cinder_shq(hb + "/lib"))
    lib_sb << " -L" + cinder_shq(hb + "/lib")
  if rt_a != "" && system("nm -u " + cinder_shq(rt_a) + " 2>/dev/null | grep -q '_mi_'")
    lib_sb << " -lmimalloc"
  if rt_a != "" && system("nm -u " + cinder_shq(rt_a) + " 2>/dev/null | grep -q '_SSL_'")
    ossl = cinder_tls_link_args(root)
    if ossl != ""
      lib_sb << " " + ossl
  if rt_a != "" && system("nm -u " + cinder_shq(rt_a) + " 2>/dev/null | grep -q '_nghttp2_'")
    ngh = capture("brew --prefix libnghttp2 2>/dev/null").strip()
    lib_sb << (ngh != "" ? (" -L" + cinder_shq(ngh + "/lib") + " -lnghttp2") : " -lnghttp2")
  if needs[:zstd] || (rt_a != "" && system("nm -u " + cinder_shq(rt_a) + " 2>/dev/null | grep -q '_ZSTD_'"))
    zst = capture("brew --prefix zstd 2>/dev/null").strip()
    lib_sb << (zst != "" ? (" -L" + cinder_shq(zst + "/lib") + " -lzstd") : " -lzstd")

  adhoc_flag = system(cinder_shq(ld_bin) + " -adhoc_codesign -v >/dev/null 2>&1") ? " -adhoc_codesign" : ""
  rec = [rt_a, ld_bin, sdk, sdk_ver, lib_sb.to_s(), adhoc_flag]
  if rt_a != ""
    write_file(stamp_path, rec[0] + "\n" + rec[1] + "\n" + rec[2] + "\n" + rec[3] + "\n" + rec[4] + "\n" + rec[5] + "\n")
    G_CINDER_LINK_MEMO[stamp_path] = rec
  rec

-> cinder_find_or_build_companion(comp_dir, root, needs, glob_pat, rel_src, extra_cflags)
  hit = capture("sh -c 'for f in $(ls -t " + cinder_shq(comp_dir) + "/" + glob_pat + " 2>/dev/null); do if ! file \"$f\" | grep -qi bitcode; then echo \"$f\"; break; fi; done'").strip()
  return hit if hit != ""
  src_full = root + "/runtime/" + rel_src
  return "" if !file?(src_full)
  out_c = comp_dir + "/cinder-comp-" + cinder_fnv64_hex(rel_src + "|" + extra_cflags + "|" + cinder_runtime_quick_stamp(root)) + ".o"
  return out_c if file?(out_c)
  cc_b = env("TUNGSTEN_CC")
  cc_b = "cc" if cc_b == nil || cc_b == ""
  gc_d = needs[:gc] ? "" : " -DW_COMPILE_NO_GC"
  ok_c = system(cinder_shq(cc_b) + " -O3 -DNDEBUG" + gc_d + " -I" + cinder_shq(root + "/runtime") + " " + extra_cflags + " -c " + cinder_shq(src_full) + " -o " + cinder_shq(out_c))
  ok_c ? out_c : ""

# Locate or build the runtime archive (`runtime-w-v1-*.a` in pure Tungsten, or legacy `runtime-*.a`)!
# An empty archive path is valid for a standalone executable. Return nil
# on a failed runtime build so neither linker can confuse it with that case.
# direct_macho is nil for the system linker, false for ELF and true for Mach-O.
-> cinder_find_runtime_objects(root, needs, target_triple = "", direct_macho = nil, cfg = nil)
  rt_ov = env("TUNGSTEN_RUNTIME_ARCHIVE")
  if rt_ov != nil && rt_ov != ""
    if !file?(rt_ov)
      ccall("w_eputs", "cinder: runtime archive not found: " + rt_ov)
      return nil
    needs[:native_w_rt] = true if rt_ov.index("runtime-w-") != nil
    return [rt_ov, []]
  if file?(root + "/core/runtime/program_slice.w") && env("CINDER_LEGACY_C_RT") != "1"
    w_ar = cinder_ensure_native_w_runtime_archive(root, target_triple, cfg)
    if w_ar == ""
      ccall("w_eputs", "cinder: failed to build native Tungsten runtime archive")
      return nil
    needs[:native_w_rt] = true
    return [w_ar, []]
  return cinder_find_legacy_runtime_direct(root, needs, direct_macho) if direct_macho != nil
  comp_dir = cinder_comp_cache_dir(root)
  is_mac = cinder_host_os() == "macos"
  rt_a = ""
  if is_mac
    rt_a = cinder_macos_link_env(root, needs)[0]
  else
    zstd_chk = needs[:zstd] ? "ar t \"$f\" 2>/dev/null | grep -q '^slab_zstd\\.o$' && " : ""
    gc_chk = needs[:gc] ? "nm -g \"$f\" 2>/dev/null | grep -q 'w_gc_register_slow' && " : "! nm -u \"$f\" 2>/dev/null | grep -q 'w_gc_register_slow' && "
    lto_chk = "nm -g \"$f\" 2>/dev/null | grep -q 'w_bigint_alloc_hot_cold' && "
    probe_cmd = "sh -c 'for f in $(ls -t " + cinder_shq(comp_dir) + "/runtime-*.a 2>/dev/null); do if " + zstd_chk + gc_chk + lto_chk + "true; then tmp=$(mktemp -d); (cd \"$tmp\" && ar x \"$f\" runtime.o 2>/dev/null); if test -f \"$tmp/runtime.o\" && ! file \"$tmp/runtime.o\" | grep -qi bitcode; then rm -rf \"$tmp\"; echo \"$f\"; break; fi; rm -rf \"$tmp\"; fi; done'"
    rt_a = capture(probe_cmd).strip()

  need_lex_warm = needs[:lexchars] && capture("ls -t " + cinder_shq(comp_dir) + "/companion-*lexchar*.o 2>/dev/null | head -n 1").strip() == ""
  need_uni_warm = needs[:unicode]  && capture("ls -t " + cinder_shq(comp_dir) + "/companion-*unicode*.o 2>/dev/null | head -n 1").strip() == ""
  need_prm_warm = needs[:prime]    && capture("ls -t " + cinder_shq(comp_dir) + "/companion-*ssmr*.o 2>/dev/null | head -n 1").strip() == ""
  if rt_a == "" || need_lex_warm || need_uni_warm || need_prm_warm
    # Warm the native runtime archive and any needed companion `.o`s once via `tungsten-compiler`
    warm_w = "/tmp/cinder_rt_warm_" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s() + ".w"
    warm_o = warm_w + ".bin"
    warm_src = "x = \"a\"\n"
    warm_src += "y = x.lchs()\n" if needs[:lexchars]
    warm_src += "z = ccall(\"w_string_normalize\", x, :nfc)\n" if needs[:unicode]
    warm_src += "p = 7.prime?()\n" if needs[:prime]
    warm_src += "if false\n  ccall(\"w_gc_enable\")\n" if needs[:gc]
    write_file(warm_w, warm_src)
    tc = root + "/bin/tungsten-compiler"
    zflag = needs[:zstd] ? " --intern zstd" : ""
    system("TUNGSTEN_BACKEND=clang TUNGSTEN_ROOT=" + cinder_shq(root) + " " + cinder_shq(tc) + " compile --no-lto" + zflag + " " + cinder_shq(warm_w) + " -o " + cinder_shq(warm_o) + " >/dev/null 2>&1")
    cinder_fast_unlink(warm_w)
    cinder_fast_unlink(warm_o)
    cinder_fast_unlink(warm_o + ".sidemap")
    if rt_a == ""
      rt_a = is_mac ? cinder_macos_link_env(root, needs)[0] : capture(probe_cmd).strip()

  companions = []
  if needs[:lexchars]
    c_lex = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*lexchar*.o", "lexchar_tables.c", "")
    companions.push(c_lex) if c_lex != ""
  if needs[:unicode]
    c_uni = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*unicode*.o", "unicode_tables.c", "")
    companions.push(c_uni) if c_uni != ""
  if needs[:prime]
    c_prm = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*ssmr*.o", "ssmr_witness.c", "")
    companions.push(c_prm) if c_prm != ""
  if needs[:blas]
    c_bls = is_mac ? cinder_find_or_build_companion(comp_dir, root, needs, "companion-*blas*.o", "blas_bridge.c", "-fno-finite-math-only") : cinder_find_or_build_companion(comp_dir, root, needs, "companion-*openblas*.o", "openblas_bridge.c", "")
    companions.push(c_bls) if c_bls != ""
  if needs[:sparse] && is_mac
    c_spr = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*sparse*.o", "sparse_bridge.c", "")
    companions.push(c_spr) if c_spr != ""
  if needs[:wtensor]
    c_ten = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*tensor*.o", "tensor_bridge.c", "")
    companions.push(c_ten) if c_ten != ""
  if needs[:sci_io]
    c_sci = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*sci_io*.o", "sci_io_native.c", "")
    companions.push(c_sci) if c_sci != ""
  if needs[:quartz]
    c_qtz = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*quartz*.o", "quartz.c", "")
    companions.push(c_qtz) if c_qtz != ""
  if needs[:bridges] && is_mac
    c_mtl = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*metal*.o", "metal.m", "")
    c_gfx = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*graphics*.o", "graphics.m", "")
    c_hid = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*hid_bridge*.o", "hid_bridge.m", "")
    companions.push(c_mtl) if c_mtl != ""
    companions.push(c_gfx) if c_gfx != ""
    companions.push(c_hid) if c_hid != ""
  if needs[:media]
    c_med = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*media_c*.o", "media/media.c", "")
    companions.push(c_med) if c_med != ""
    if is_mac
      c_avf = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*media_avf*.o", "media/media_avf.m", "")
      c_sys = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*media_sysdec*.o", "media/media_sysdec.m", "")
      companions.push(c_avf) if c_avf != ""
      companions.push(c_sys) if c_sys != ""
  if needs[:credentials] && is_mac
    c_crd = cinder_find_or_build_companion(comp_dir, root, needs, "companion-*credentials*.o", "credentials.m", "")
    companions.push(c_crd) if c_crd != ""

  [rt_a, companions]

# Check whether an LLVM IR module actually references any Tungsten C runtime symbol (`@w_*`, `@__w_*`, `@g_string_slab`).
# Pure C-free / standalone Cinder `.ll` modules calling `libSystem` / `libc` directly return `false`!
-> cinder_ll_uses_tungsten_runtime?(ll_text)
  return false if ll_text == nil
  cinder_ll_has_code?(ll_text, "@w_") || cinder_ll_has_code?(ll_text, "@__w_") || cinder_ll_has_code?(ll_text, "@g_string_slab")

-> cinder_default_store_comp_dir(root)
  store = env("TUNGSTEN_BUILD_STORE")
  if store == nil || store == ""
    th = env("TUNGSTEN_HOME")
    if th == nil || th == ""
      hm = env("HOME")
      th = (hm != nil && hm != "") ? (hm + "/.tungsten") : (root + "/.tungsten")
    store = th + "/cache"
  store + "/compile"

-> cinder_is_native_obj_file?(path, want_macho)
  bb = cinder_read_raw_file_buf(path)
  return false if bb == nil || bb.len < 32
  m = bb.read_u32_le(0)
  want_macho ? (m == 0xFEEDFACF) : (m == 0x464C457F)

-> cinder_scan_newest_companion(dirs, substr, want_macho)
  best_path = ""
  best_mt = -1
  di = 0
  while di < dirs.size()
    d = dirs[di]
    if d != "" && file_directory?(d)
      ents = ccall("__w_file_read_dir", d)
      if ents != nil
        ei = 0
        while ei < ents.size()
          nm = ents[ei]
          if nm.starts_with?("companion-") && nm.ends_with?(".o") && nm.index(substr) != nil
            full = d + "/" + nm
            st = File.stat(full)
            mt = st != nil ? st.mtime_ns() : 0
            if mt > best_mt && cinder_is_native_obj_file?(full, want_macho)
              best_mt = mt
              best_path = full
          ei += 1
    di += 1
  best_path

# Only legacy runtime builds need to find archive members and companions
# by name. A native slice must always come from the content-addressed store.
-> cinder_find_legacy_runtime_direct(root, needs, want_macho)
  memo_key = "direct_rt|" + (want_macho ? "mac|" : "elf|") + (needs[:zstd] ? "z1|" : "z0|") + (needs[:gc] ? "g1|" : "g0|") +
             (needs[:lexchars] ? "lx|" : "") + (needs[:unicode] ? "un|" : "") + (needs[:prime] ? "pr|" : "") +
             (needs[:blas] ? "bl|" : "") + (needs[:sparse] ? "sp|" : "") + (needs[:wtensor] ? "wt|" : "") +
             (needs[:sci_io] ? "sc|" : "") + (needs[:quartz] ? "qz|" : "") + (needs[:bridges] ? "br|" : "") +
             (needs[:media] ? "md|" : "") + (needs[:credentials] ? "cr|" : "") + cinder_runtime_quick_stamp(root)
  cached = G_CINDER_LINK_MEMO[memo_key]
  if cached != nil && cached[0] != "" && file?(cached[0])
    return cached

  comp_dir = cinder_comp_cache_dir(root)
  def_dir = cinder_default_store_comp_dir(root)
  dirs = comp_dir == def_dir ? [comp_dir] : [comp_dir, def_dir]

  # Gather candidate `runtime-*.a` files sorted newest-first by `mtime_ns`
  cands = []
  di = 0
  while di < dirs.size()
    d = dirs[di]
    if d != "" && file_directory?(d)
      ents = ccall("__w_file_read_dir", d)
      if ents != nil
        ei = 0
        while ei < ents.size()
          nm = ents[ei]
          if nm.starts_with?("runtime-") && nm.ends_with?(".a")
            full = d + "/" + nm
            st = File.stat(full)
            cands.push([full, st != nil ? st.mtime_ns() : 0])
          ei += 1
    di += 1

  # Insertion sort descending by `mtime_ns`
  ci = 1
  while ci < cands.size()
    cur = cands[ci]
    j = ci - 1
    while j >= 0 && cands[j][1] < cur[1]
      cands[j + 1] = cands[j]
      j -= 1
    cands[j + 1] = cur
    ci += 1

  rt_a = ""
  ci = 0
  while ci < cands.size()
    info = cinder_inspect_archive_native(cands[ci][0], want_macho)
    # info = [is_native, has_zstd, has_gc_def, has_gc_undef, has_hot_cold]
    if info[0] && info[4]
      ok_z = !needs[:zstd] || info[1]
      ok_g = needs[:gc] ? info[2] : !info[3]
      if ok_z && ok_g
        rt_a = cands[ci][0]
        break
    ci += 1

  # Fallback: accept any native `runtime-*.a` matching GC requirement if `has_hot_cold` differed
  if rt_a == ""
    ci = 0
    while ci < cands.size()
      info = cinder_inspect_archive_native(cands[ci][0], want_macho)
      if info[0] && (!needs[:zstd] || info[1]) && (needs[:gc] ? info[2] : !info[3])
        rt_a = cands[ci][0]
        break
      ci += 1

  companions = []
  if needs[:lexchars]
    p = cinder_scan_newest_companion(dirs, "lexchar", want_macho)
    companions.push(p) if p != ""
  if needs[:unicode]
    p = cinder_scan_newest_companion(dirs, "unicode", want_macho)
    companions.push(p) if p != ""
  if needs[:prime]
    p = cinder_scan_newest_companion(dirs, "ssmr", want_macho)
    companions.push(p) if p != ""
  if needs[:blas]
    p = cinder_scan_newest_companion(dirs, want_macho ? "blas" : "openblas", want_macho)
    companions.push(p) if p != ""
  if needs[:sparse] && want_macho
    p = cinder_scan_newest_companion(dirs, "sparse", want_macho)
    companions.push(p) if p != ""
  if needs[:wtensor]
    p = cinder_scan_newest_companion(dirs, "tensor", want_macho)
    companions.push(p) if p != ""
  if needs[:sci_io]
    p = cinder_scan_newest_companion(dirs, "sci_io", want_macho)
    companions.push(p) if p != ""
  if needs[:quartz]
    p = cinder_scan_newest_companion(dirs, "quartz", want_macho)
    companions.push(p) if p != ""
  if needs[:bridges] && want_macho
    p1 = cinder_scan_newest_companion(dirs, "metal", want_macho)
    p2 = cinder_scan_newest_companion(dirs, "graphics", want_macho)
    p3 = cinder_scan_newest_companion(dirs, "hid_bridge", want_macho)
    companions.push(p1) if p1 != ""
    companions.push(p2) if p2 != ""
    companions.push(p3) if p3 != ""
  if needs[:media]
    p = cinder_scan_newest_companion(dirs, "media_c", want_macho)
    companions.push(p) if p != ""
    if want_macho
      pa = cinder_scan_newest_companion(dirs, "media_avf", want_macho)
      ps = cinder_scan_newest_companion(dirs, "media_sysdec", want_macho)
      companions.push(pa) if pa != ""
      companions.push(ps) if ps != ""
  if needs[:credentials] && want_macho
    p = cinder_scan_newest_companion(dirs, "credentials", want_macho)
    companions.push(p) if p != ""

  # Only if cold store has NO prebuilt native runtime archive at all (and host OS matches), warm once!
  if rt_a == "" && ((want_macho && cinder_host_os() == "macos") || (!want_macho && cinder_host_os() != "macos"))
    fb = cinder_find_runtime_objects(root, needs)
    G_CINDER_LINK_MEMO[memo_key] = fb if fb != nil && fb[0] != ""
    return fb

  res = [rt_a, companions]
  G_CINDER_LINK_MEMO[memo_key] = res if rt_a != ""
  res

# Direct Pure-Tungsten Mach-O 64 `MH_EXECUTE` Linker + In-Process SHA-256 Code Signer!
# Returns `:ok`, `:fallback` (when an input `.o`/`.a` contains unsupported exotic relocations), or `:err`.
-> cinder_direct_link_macho_buf(obj_label, obj_bb, out_path, rt_archive, companions, needs, extra_link_args = "", cfg = nil, rt_buf = nil)
  lnk = MachO64ExecLinker.new(cfg == nil ? nil : cfg.tuning())
  lnk.forward_calls = cfg != nil && cfg.opt_level >= 3 && !cfg.debug && !cfg.frame_pointers && cfg.pass_enabled?("peephole")
  lnk.sdk_ver_u32 = cinder_macho_version_u32(cinder_macos_min_version(cfg)) if cfg != nil
  return :fallback if !lnk.add_obj_buf(obj_label, obj_bb)
  ci = 0
  while ci < companions.size()
    return :fallback if !lnk.add_obj_file(companions[ci])
    ci += 1
  if rt_archive != nil && rt_archive != ""
    return :fallback if !lnk.add_archive_file(rt_archive, rt_buf)
  return :fallback if !lnk.apply_link_options(needs, extra_link_args)
  lnk.link_to_file(out_path) ? :ok : :err

-> cinder_direct_link_macho(obj_path, out_path, rt_archive, companions, needs, extra_link_args = "")
  bb = cinder_read_raw_file_buf(obj_path)
  return false if bb == nil
  cinder_direct_link_macho_buf(obj_path, bb, out_path, rt_archive, companions, needs, extra_link_args) == :ok

# Direct Pure-Tungsten Linux ELF64 (`x86_64` & `aarch64`) `ET_DYN` PIE Dynamic Executable Linker!
# Returns `:ok`, `:fallback`, or `:err`.
-> cinder_direct_link_elf_buf(machine, obj_label, obj_bb, out_path, rt_archive, companions, needs, extra_link_args = "")
  lnk = Elf64ExecLinker.new(machine)
  return :fallback if !lnk.add_obj_buf(obj_label, obj_bb)
  ci = 0
  while ci < companions.size()
    return :fallback if !lnk.add_obj_file(companions[ci])
    ci += 1
  if rt_archive != nil && rt_archive != ""
    return :fallback if !lnk.add_archive_file(rt_archive)
  return :fallback if !lnk.apply_link_options(needs, extra_link_args)
  lnk.link_to_file(out_path) ? :ok : :err

-> cinder_direct_link_elf(machine, obj_path, out_path, rt_archive, companions, needs, extra_link_args = "")
  bb = cinder_read_raw_file_buf(obj_path)
  return false if bb == nil
  cinder_direct_link_elf_buf(machine, obj_path, bb, out_path, rt_archive, companions, needs, extra_link_args) == :ok

# The minimum macOS an executable is linked for: the bound target's, else this host's.
-> cinder_macos_min_version(cfg)
  (cfg != nil && cfg.os_version != "") ? cfg.os_version : cinder_host_macos_version()

# Link a Mach-O `.o` file directly into a macOS ARM64 executable using Apple `ld` (ZERO `clang`, ZERO warm probes!)
-> cinder_link_macho(obj_path, out_path, rt_archive, companions, needs, extra_link_args = "", opt_cfg = nil)
  root = cinder_tungsten_root()
  lenv = cinder_macos_link_env(root, needs)
  ld_bin = lenv[1]
  sdk = lenv[2]
  sdk_ver = lenv[3]
  rt_lib_flags = lenv[4]
  adhoc_flag = lenv[5]

  cmd = StringBuffer(512)
  cmd << cinder_shq(ld_bin)
  cmd << " -arch arm64 -platform_version macos " + cinder_macos_min_version(opt_cfg) + " " + sdk_ver
  if sdk != ""
    cmd << " -syslibroot "
    cmd << cinder_shq(sdk)
  cmd << " -dead_strip -dead_strip_dylibs -stack_size 0x8000000"
  cmd << adhoc_flag
  cmd << (needs[:dyn_exp] ? " -export_dynamic" : " -exported_symbol _main")
  cmd << " "
  cmd << cinder_shq(obj_path)
  ci = 0
  while ci < companions.size()
    cmd << " "
    cmd << cinder_shq(companions[ci])
    ci += 1
  if rt_archive != ""
    cmd << " "
    cmd << cinder_shq(rt_archive)
  if extra_link_args != ""
    # Translate `--info-plist <path>` to Apple ld `-sectcreate __TEXT __info_plist <path>`
    ltoks = macho_tokenize_link_args(extra_link_args)
    li = 0
    while li < ltoks.size()
      ltk = ltoks[li]
      if (ltk == "--info-plist" || ltk == "-info-plist") && li + 1 < ltoks.size()
        cmd << " -sectcreate __TEXT __info_plist "
        cmd << cinder_shq(ltoks[li + 1])
        li += 1
      else
        cmd << " "
        cmd << cinder_shq(ltk)
      li += 1
  if needs[:native_w_rt] != true
    fws_mac = []
    fw_seen = {}
    want_objc = false
    if needs[:bridges]
      ["Metal", "Foundation", "AppKit", "QuartzCore", "CoreGraphics", "CoreVideo", "IOKit", "CoreFoundation"].each ->(fw)
        if fw_seen[fw] == nil
          fw_seen[fw] = true
          fws_mac.push(fw)
      want_objc = true
    if needs[:blas] || needs[:sparse]
      if fw_seen["Accelerate"] == nil
        fw_seen["Accelerate"] = true
        fws_mac.push("Accelerate")
    if needs[:quartz]
      ["CoreGraphics", "CoreText", "ImageIO", "CoreFoundation"].each ->(fw)
        if fw_seen[fw] == nil
          fw_seen[fw] = true
          fws_mac.push(fw)
    if needs[:credentials]
      ["Foundation", "Security", "CoreFoundation"].each ->(fw)
        if fw_seen[fw] == nil
          fw_seen[fw] = true
          fws_mac.push(fw)
      want_objc = true
    if needs[:media]
      ["VideoToolbox", "CoreMedia", "CoreVideo", "AVFoundation", "AVFAudio", "AudioToolbox", "Foundation", "CoreFoundation"].each ->(fw)
        if fw_seen[fw] == nil
          fw_seen[fw] = true
          fws_mac.push(fw)
      want_objc = true
    fwi = 0
    while fwi < fws_mac.size()
      cmd << " -framework "
      cmd << fws_mac[fwi]
      fwi += 1
    if want_objc
      cmd << " -lobjc"
    cmd << rt_lib_flags
  cmd << " -lSystem -o "
  cmd << cinder_shq(out_path)
  ok = system(cmd.to_s())
  if ok && adhoc_flag == ""
    system("codesign --force -s - " + cinder_shq(out_path) + " >/dev/null 2>&1")
  ok

# Link an ELF64 `.o` file directly into a Linux executable using `ld.lld` / `ld` (ZERO `clang` or `gcc`!)
-> cinder_link_elf(obj_path, out_path, rt_archive, companions, needs, extra_link_args = "", opt_cfg = nil)
  ld_bin = capture("command -v ld.lld || command -v ld 2>/dev/null").strip()
  arch = cinder_host_arch()
  multi = arch == "x86_64" ? "x86_64-linux-gnu" : "aarch64-linux-gnu"
  dyn_ld = arch == "x86_64" ? "/lib64/ld-linux-x86-64.so.2" : "/lib/ld-linux-aarch64.so.1"

  lib_dir = "/usr/lib/" + multi
  if !system("test -f " + cinder_shq(lib_dir + "/crti.o"))
    lib_dir = "/usr/lib64"
  scrt1 = system("test -f " + cinder_shq(lib_dir + "/Scrt1.o")) ? (lib_dir + "/Scrt1.o") : (lib_dir + "/crt1.o")
  crti  = lib_dir + "/crti.o"
  crtn  = lib_dir + "/crtn.o"
  is_pie = scrt1.ends_with?("Scrt1.o")

  cmd = StringBuffer(512)
  cmd << cinder_shq(ld_bin)
  cmd << (is_pie ? " -pie" : "")
  cmd << " --eh-frame-hdr -dynamic-linker "
  cmd << cinder_shq(dyn_ld)
  cmd << " -z stack-size=134217728 --gc-sections "
  if (opt_cfg != nil && !opt_cfg.debug) || env("CINDER_DETERMINISTIC") == "1"
    cmd << "--build-id=none "
  cmd << "--export-dynamic " if needs[:dyn_exp]
  cmd << cinder_shq(scrt1) + " " + cinder_shq(crti) + " "
  cmd << cinder_shq(obj_path)
  ci = 0
  while ci < companions.size()
    cmd << " " + cinder_shq(companions[ci])
    ci += 1
  if rt_archive != ""
    cmd << " " + cinder_shq(rt_archive)
  if extra_link_args != ""
    cmd << " " + extra_link_args
  cmd << " -L" + cinder_shq(lib_dir) + " -L/lib/" + multi + " -L/usr/local/lib"
  if rt_archive != "" && system("nm -u " + cinder_shq(rt_archive) + " 2>/dev/null | grep -q 'mi_'")
    cmd << " -lmimalloc"
  if rt_archive != "" && system("nm -u " + cinder_shq(rt_archive) + " 2>/dev/null | grep -q 'SSL_'")
    cmd << " -lssl -lcrypto"
  if rt_archive != "" && system("nm -u " + cinder_shq(rt_archive) + " 2>/dev/null | grep -q 'nghttp2_'")
    cmd << " -lnghttp2"
  if needs[:zstd] || (rt_archive != "" && system("nm -u " + cinder_shq(rt_archive) + " 2>/dev/null | grep -q 'ZSTD_'"))
    cmd << " -lzstd"
  if needs[:blas]
    cmd << " -lopenblas"
  libgcc = capture("clang -print-libgcc-file-name 2>/dev/null || cc -print-libgcc-file-name 2>/dev/null").strip()
  if libgcc == "" || !system("test -f " + cinder_shq(libgcc))
    libgcc = capture("find /usr/lib/gcc -name libgcc.a 2>/dev/null | head -n 1").strip()
  cmd << " -lm -lpthread -ldl -lc "
  if libgcc != ""
    cmd << cinder_shq(libgcc) + " -lc "
  cmd << cinder_shq(crtn)
  cmd << " -o " + cinder_shq(out_path)
  system(cmd.to_s())

# The final LTO object depends on all IR inputs in merge order. Native
# libraries, companion objects and linker options are applied afterwards.
# Even a small caller can expand into several inlined runtime bodies.
# Standalone -c and pass timing always compile. TUNGSTEN_SHARD_CACHE=0
# bypasses both reads and writes.
-> cinder_module_object_path(root, modules, tgt, cfg, has_imports, reuse = nil)
  return "" if !cfg.lto_enabled?() || cfg.debug || cfg.print_passes || cfg.opt_level < 2
  return "" if env("TUNGSTEN_SHARD_CACHE") == "0"
  return "" if !has_imports && cinder_blen(modules[0]) < 262144
  backend = cinder_backend_digest(root)
  return "" if backend == "missing" || backend == "no-cn"
  cpu = cfg.cpu()
  flags = [backend, tgt, cfg.os_version, cpu.chip(), cpu.feature_list().join(","),
           cfg.tuning().identity(), LL_FAST_PARSE.to_s(), cfg.to_cli_args().join("\n"),
           env("TUNGSTEN_DYNAMIC_EXPORTS") == "1" ? "export" : "internal"]
  size = 1024
  modules.each ->(ir)
    size += cinder_blen(ir) + 8
  key = ByteBuf.new(size)
  flags.each ->(flag)
    key.put_u32_le(cinder_blen(flag))
    key.put_ascii(flag)
  reuse.configure(cinder_comp_cache_dir(root), key) if reuse != nil
  modules.each ->(ir)
    key.put_u64_le(cinder_blen(ir))
    key.put_ascii(ir)
  hash = cinder_object_checksum(key)
  name = ""
  i = 0
  while i < 32
    name += cinder_u64_hex(hash.read_u64_le(i))
    i += 8
  cinder_comp_cache_dir(root) + "/irshard-cinder-v1-" + name + ".bin"

-> cinder_object_checksum(bb)
  digest = ByteBuf.new(32)
  macho_sha256_chunk_into(digest.raw_ptr(), bb.raw_ptr(), bb.len, u32[8], u8[128])
  digest.len = 32
  digest

# One atomic file holds the object, its link requirements, their byte
# length and a SHA-256 over all of the preceding bytes.
# A truncated or damaged entry is a miss, never input to the linker.
-> cinder_read_module_object(path)
  bb = cinder_read_raw_file_buf(path)
  return nil if bb == nil || bb.len <= 36
  bb.len -= 32
  hash = cinder_object_checksum(bb)
  i = 0
  while i < 32
    return nil if bb.read_u64_le(bb.len + i) != hash.read_u64_le(i)
    i += 8
  n = bb.read_u32_le(bb.len - 4)
  return nil if n >= bb.len - 4
  info = bb.slice_ascii(bb.len - 4 - n, n)
  bb.len -= n + 4
  needs = cinder_detect_ll_link_needs("")
  needs.keys.each ->(k)
    needs[k] = info.index("|" + k.to_s() + "|") != nil
  file_touch(path)
  [bb, needs, info.index("|runtime|") != nil]

-> cinder_write_module_object(root, path, bb, needs, uses_rt)
  ccall("__w_mkdir_p", cinder_comp_cache_dir(root))
  tmp = file_temp_for(path)
  return nil if tmp == nil
  obj_len = bb.len
  bb.put_ascii(uses_rt ? "|runtime|" : "|")
  needs.keys.each ->(k)
    bb.put_ascii(k.to_s() + "|") if needs[k]
  bb.put_u32_le(bb.len - obj_len)
  hash = cinder_object_checksum(bb)
  bb.put_raw_ptr(hash.raw_ptr(), 32)
  ok = bb.write_file(tmp)
  bb.len = obj_len
  file_rename(tmp, path) if ok
  cinder_fast_unlink(tmp)
  nil

-> cinder_system_link(obj_path, out_path, rt_pair, needs, extra_args, cfg)
  return false if rt_pair == nil
  if cinder_host_os() == "macos"
    return cinder_link_macho(obj_path, out_path, rt_pair[0], rt_pair[1], needs, extra_args, cfg)
  cinder_link_elf(obj_path, out_path, rt_pair[0], rt_pair[1], needs, extra_args, cfg)

# Link an in-memory `.ll` module string all the way to a native executable via Cinder Direct Linker (or `--system-ld` fallback)!
-> cinder_link_ll_str_to_exe(src, label_for_err, out_path, explicit_rt_objs = "", verbose = false, opt_cfg = nil, target_triple = "")
  t0 = clock
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  pt = cinder_parse_target(target_triple)
  return false if pt == nil || !cinder_bind_target(cfg, pt)
  root = cinder_tungsten_root()

  # When LTO is enabled (`--lto` / `-flto` / `--full-lto`), merge any C includes and the cached
  # runtime hot-boundary Fat-LTO object (`cinder-rt-lto-v1.o`), and run Whole-Program Internalization!
  eff_src = src
  extra_native_args = explicit_rt_objs
  tmp_c_objs = []
  c_inc_raw = env("TUNGSTEN_C_INCLUDES")
  lto_mods = [src]
  # Evaluate only whole, self-contained programs using our runtime.
  if cinder_blen(src) <= 262144 && pt[0] == "arm64" && cfg.opt_level >= 3 && !cfg.debug && cfg.lto_enabled?() && cfg.pass_enabled?("ipa-sccp")
    rt_override = env("TUNGSTEN_RUNTIME_ARCHIVE")
    if (rt_override == nil || rt_override == "") && (c_inc_raw == nil || c_inc_raw == "") && explicit_rt_objs == "" && env("TUNGSTEN_DYNAMIC_EXPORTS") != "1" && env("CINDER_LEGACY_C_RT") != "1" && file?(root + "/core/runtime/program_slice.w")
      folded = ll_fold_closed_program(src, pt[1] == "macos")
      if folded != nil
        src = folded
        eff_src = src
        lto_mods[0] = src
  if c_inc_raw != nil && c_inc_raw != ""
    needs_pre = cinder_detect_ll_link_needs(src)
    c_parts = c_inc_raw.split(":")
    cpi = 0
    while cpi < c_parts.size()
      cp = c_parts[cpi].strip()
      if cp != ""
        if cp.ends_with?(".c")
          cc_bin = env("TUNGSTEN_CC")
          cc_bin = "cc" if cc_bin == nil || cc_bin == ""
          gc_def = needs_pre[:gc] ? "" : " -DW_COMPILE_NO_GC"
          merged_c_ok = false
          if cfg.lto_enabled?()
            c_ll = out_path + ".cinc" + cpi.to_s() + ".ll"
            ll_cmd = cinder_shq(cc_bin) + " -O2 -fno-vectorize -fno-slp-vectorize -DNDEBUG" + gc_def + " -I" + cinder_shq(root + "/runtime") + " -S -emit-llvm " + cinder_shq(cp) + " -o " + cinder_shq(c_ll) + " 2>/dev/null"
            if system(ll_cmd)
              c_ir = read_file(c_ll)
              cinder_fast_unlink(c_ll)
              # Merge C `.ll` directly when within Cinder's clean scalar/struct subset (no inline vector shuffle / landingpad)
              if c_ir != nil && c_ir.index("shufflevector ") == nil && c_ir.index("landingpad ") == nil && c_ir.index("getelementptr inbounds (") == nil
                lto_mods.push(c_ir)
                merged_c_ok = true
            cinder_fast_unlink(c_ll)
          if !merged_c_ok
            c_obj = out_path + ".cinc" + cpi.to_s() + ".o"
            cc_cmd = cinder_shq(cc_bin) + " -O3 -DNDEBUG" + gc_def + " -I" + cinder_shq(root + "/runtime") + " -c " + cinder_shq(cp) + " -o " + cinder_shq(c_obj)
            if !system(cc_cmd)
              ccall("w_eputs", "cinder: failed to compile TUNGSTEN_C_INCLUDES entry " + cp)
              return false
            tmp_c_objs.push(c_obj)
            extra_native_args = (extra_native_args == "" ? "" : (extra_native_args + " ")) + cinder_shq(c_obj)
        elsif cp.ends_with?(".m")
          c_obj = out_path + ".cinc" + cpi.to_s() + ".o"
          gc_def = needs_pre[:gc] ? "" : " -DW_COMPILE_NO_GC"
          cc_bin = env("TUNGSTEN_CC")
          cc_bin = "cc" if cc_bin == nil || cc_bin == ""
          cc_cmd = cinder_shq(cc_bin) + " -O3 -DNDEBUG" + gc_def + " -I" + cinder_shq(root + "/runtime") + " -c " + cinder_shq(cp) + " -o " + cinder_shq(c_obj)
          if !system(cc_cmd)
            ccall("w_eputs", "cinder: failed to compile TUNGSTEN_C_INCLUDES entry " + cp)
            return false
          tmp_c_objs.push(c_obj)
          extra_native_args = (extra_native_args == "" ? "" : (extra_native_args + " ")) + cinder_shq(c_obj)
        elsif cfg.lto_enabled?() && cp.ends_with?(".o")
          emb_ir = cinder_extract_lto_from_file(cp)
          if emb_ir != nil
            lto_mods.push(emb_ir)
          else
            extra_native_args = (extra_native_args == "" ? "" : (extra_native_args + " ")) + cinder_shq(cp)
        else
          extra_native_args = (extra_native_args == "" ? "" : (extra_native_args + " ")) + cinder_shq(cp)
      cpi += 1

  prof = env("CINDER_PROFILE") == "1"
  t_lto0 = clock
  compact_calls = false
  imports = nil
  if cfg.lto_enabled?() && pt[0] == "arm64" && pt[1] == "macos"
    sites = lto_mods.size() == 1 ? [] : nil
    imports = cinder_native_runtime_imports(src, root, target_triple, cfg, sites)
    if imports != nil && sites != nil && sites.size() > 0
      split = cinder_split_divisions(src, imports[0], sites)
      if split == nil
        imports = nil
      else
        lto_mods[0] = split[0]
        imports[0] = split[1]
    lto_mods.push(imports[0]) if imports != nil
  if cfg.lto_enabled?() && cinder_ll_needs_rt_hot_lto?(src)
    rt_env_ov = env("TUNGSTEN_RUNTIME_ARCHIVE")
    use_native_ic = (rt_env_ov != nil && rt_env_ov != "") || file?(root + "/core/runtime/program_slice.w")
    if use_native_ic && pt[0] == "arm64" && cfg.opt_level >= 3 && env("CINDER_LEGACY_C_RT") != "1"
      compact_calls = cfg.pass_enabled?("always-inline") && cfg.pass_enabled?("peephole")
    rt_hot_o = cinder_ensure_rt_hot_lto_obj(root, use_native_ic, compact_calls)
    rt_hot_ir = rt_hot_o != "" ? cinder_extract_lto_from_file(rt_hot_o) : cinder_runtime_hot_lto_ir(use_native_ic, compact_calls)
    lto_mods.push(rt_hot_ir) if rt_hot_ir != nil

  tgt = target_triple == "" ? cinder_default_target() : target_triple.downcase()
  is_x64 = tgt.starts_with?("x86_64") || tgt.starts_with?("amd64")
  is_mac = tgt.index("apple") != nil || tgt.index("darwin") != nil || tgt.index("macos") != nil
  is_cross = (is_mac != (cinder_host_os() == "macos")) || (is_x64 != (cinder_host_arch() == "x86_64"))
  keep_obj = env("CINDER_KEEP_OBJ") == "1"
  obj_path = out_path + ".cinder.o"

  reuse = nil
  if !is_x64 && cfg.jobs > 1 && env("CINDER_FUNCTION_CACHE") != "0" && env("TUNGSTEN_INCREMENTAL") != "0"
    reuse = LLA64Reuse.new()
  cache_path = cinder_module_object_path(root, lto_mods, tgt, cfg, imports != nil, reuse)
  reuse = nil if cache_path == ""
  cached = cache_path != "" ? cinder_read_module_object(cache_path) : nil
  if cached == nil && (cfg.lto_enabled?() || lto_mods.size() > 1)
    eff_src = cinder_lto_merge_modules(lto_mods, cfg.lto_enabled?(), cfg)
  t_lto1 = clock

  needs = cached != nil ? cached[1] : cinder_detect_ll_link_needs(eff_src)
  uses_rt = cached != nil ? cached[2] : cinder_ll_uses_tungsten_runtime?(eff_src)
  tb0 = clock
  bb_o = nil
  if cached != nil
    bb_o = cached[0]
    ccall("w_eputs", "\[cinder-profile\] reused LTO object") if prof
  else
    if is_x64
      bb_o = cinder_compile_ll_x64(eff_src, cfg).build_bytes()
    else
      bb_o = cinder_compile_ll_a64(eff_src, is_mac, cfg, compact_calls, false, reuse).build_bytes()
    if cache_path != "" && bb_o != nil && bb_o.len > 0
      cinder_write_module_object(root, cache_path, bb_o, needs, uses_rt)
  tb1 = clock
  if bb_o == nil || bb_o.len == 0
    ccall("w_eputs", "cinder: object emission failed for " + label_for_err)
    return false
  if prof
    ms_lm = ((t_lto1 - t_lto0) * ~1000.0).to_i()
    ms_bb = ((tb1 - tb0) * ~1000.0).to_i()
    ccall("w_eputs", "\[cinder-profile\] obj_emit (ms): lto_merge=" + ms_lm.to_s() + " build_bytes=" + ms_bb.to_s() + " obj_bytes=" + bb_o.len.to_s())

  t_codegen = clock
  try_direct = (cfg.link_mode != :system_ld) || is_cross
  ok_ld = false
  used_direct = false

  # Import lookup already resolved the archive for this target and configuration.
  resolved_rt = uses_rt ? nil : ["", []]
  if imports != nil && uses_rt
    needs[:native_w_rt] = true
    resolved_rt = [imports[1], []]
  if try_direct
    rt_pair_d = resolved_rt != nil ? resolved_rt : cinder_find_runtime_objects(root, needs, target_triple, is_mac && !is_x64, cfg)
    t_rt_d = clock
    d_res = :err
    if rt_pair_d != nil
      rt_a = rt_pair_d[0]
      comps = rt_pair_d[1]
      if is_mac && !is_x64
        # The import reader has already loaded this archive. Preserve the
        # exact bytes through the direct link, without a second file read.
        rt_buf = imports != nil && imports[1] == rt_a ? imports[2] : nil
        d_res = cinder_direct_link_macho_buf(label_for_err, bb_o, out_path, rt_a, comps, needs, extra_native_args, cfg, rt_buf)
      else
        elf_mach = is_x64 ? ELF_EM_X86_64 : ELF_EM_AARCH64
        d_res = cinder_direct_link_elf_buf(elf_mach, label_for_err, bb_o, out_path, rt_a, comps, needs, extra_native_args)
    if d_res == :ok
      ok_ld = true
      used_direct = true
      bb_o.write_file(obj_path) if keep_obj
      if prof
        t_ed = clock
        ccall("w_eputs", "\[cinder-profile\] direct_link (ms): find_rt=" + (((t_rt_d - t_codegen) * ~1000.0).to_i()).to_s() + " link_sign=" + (((t_ed - t_rt_d) * ~1000.0).to_i()).to_s())
    elsif rt_pair_d == nil || cfg.link_mode == :direct || is_cross
      ccall("w_eputs", "cinder: direct-link failed for " + label_for_err)
      ok_ld = false
    else
      try_direct = false

  if !try_direct && !used_direct
    if !bb_o.write_file(obj_path)
      ccall("w_eputs", "cinder: failed to write " + obj_path)
      return false
    rt_pair = resolved_rt != nil ? resolved_rt : cinder_find_runtime_objects(root, needs, target_triple, nil, cfg)
    t_rt = clock
    ok_ld = cinder_system_link(obj_path, out_path, rt_pair, needs, extra_native_args, cfg)
    cinder_fast_unlink(obj_path) if ok_ld && !keep_obj
    if prof
      t_eo = clock
      ccall("w_eputs", "\[cinder-profile\] os_ld (ms): find_rt=" + (((t_rt - t_codegen) * ~1000.0).to_i()).to_s() + " os_ld=" + (((t_eo - t_rt) * ~1000.0).to_i()).to_s())

  tci = 0
  while tci < tmp_c_objs.size()
    cinder_fast_unlink(tmp_c_objs[tci])
    tci += 1
  t_end = clock
  if verbose
    cg_ms = ((t_codegen - t0) * ~1000.0).to_i()
    ld_ms = ((t_end - t_codegen) * ~1000.0).to_i()
    ld_lbl = used_direct ? "direct-link" : "system-ld"
    << "  cinder codegen: " + cg_ms.to_s() + " ms | " + ld_lbl + ": " + ld_ms.to_s() + " ms (" + cfg.summary() + ")"
  ok_ld

# Only borrow bodies from the archive this link will use. The payload
# participates in the module object key along with the application IR.
-> cinder_native_runtime_imports(src, root, target_triple, cfg, sites = nil)
  return nil if cfg.opt_level < 3 || cfg.debug || !cfg.pass_enabled?("lto-internalize") || !cfg.pass_enabled?("always-inline")
  override = env("TUNGSTEN_RUNTIME_ARCHIVE")
  return nil if (override != nil && override != "") || env("TUNGSTEN_DYNAMIC_EXPORTS") == "1" || env("CINDER_LEGACY_C_RT") == "1"
  return nil if !cinder_needs_runtime_imports?(src, sites)
  archive = cinder_ensure_native_w_runtime_archive(root, target_triple, cfg)
  return nil if archive == ""
  bb = cinder_read_raw_file_buf(archive)
  imports = cinder_extract_lto_members(bb, true)
  imports != nil && imports[0].size() == 1 ? [imports[0][0], archive, bb] : nil

# Build (once, content-addressed) and return a cached Fat-LTO `.o` (`cinder-rt-lto-v1-<hash>.o` in `<store>/compile/`)
# containing the hot BigInt allocator/release/finisher inlineable boundaries!
-> cinder_ensure_rt_hot_lto_obj(root, include_native_ic = true, compact_calls = false)
  comp_dir = cinder_comp_cache_dir(root)
  ir_txt = cinder_runtime_hot_lto_ir(include_native_ic, compact_calls)
  obj_path = comp_dir + "/cinder-rt-lto-v1-" + cinder_fnv64_hex(ir_txt + "|" + cinder_default_target()) + ".o"
  return obj_path if file?(obj_path)
  ccall("__w_mkdir_p", comp_dir)
  tmp_o = obj_path + ".tmp." + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  cfg_lto = CinderOptConfig.new(2)
  cfg_lto.lto_mode = :thin
  res = cinder_compile_ll_str_to_obj(ir_txt, tmp_o, "", cfg_lto, true)
  file_rename(tmp_o, obj_path) if res[0]
  cinder_fast_unlink(tmp_o)
  file?(obj_path) ? obj_path : ""

# Link a `.ll` file all the way to a native executable via Cinder Direct Linker (or `--system-ld` fallback)!
-> cinder_link_ll_to_exe(ll_path, out_path, explicit_rt_objs = "", verbose = false, opt_cfg = nil, target_triple = "")
  src = read_file(ll_path)
  if src == nil
    ccall("w_eputs", "cinder: cannot read " + ll_path)
    return false
  cinder_link_ll_str_to_exe(src, ll_path, out_path, explicit_rt_objs, verbose, opt_cfg, target_triple)

# Build frontend flags for `tungsten-compiler compile --emit-ll` from `CinderOptConfig`.
-> cinder_frontend_cpu_flags(cfg)
  cpu = cfg.cpu()
  return "" if cpu.arch != "arm64"
  # The compiler's 'on arm64 with cssc' guards must also follow -mattr.
  name = cfg.mcpu == "" ? cpu.name : cfg.mcpu
  name = "native" if name == "apple-unknown"
  if cfg.mattr != ""
    name += cpu.has?("cssc") ? "+cssc" : "+nocssc"
  " --cpu " + cinder_shq(name)

-> cinder_frontend_flags(cfg, target_triple = "")
  sb = StringBuffer(128)
  if target_triple != ""
    sb << " --target "
    sb << cinder_shq(target_triple)
  if cfg != nil
    sb << cinder_frontend_cpu_flags(cfg)
    sb << " --fast" if cfg.fast_math
    sb << " --strict-math" if cfg.strict_math
    if cfg.debug
      sb << " --debug"
    else
      sb << " --no-debug"
    sb << " --frame-pointers" if cfg.frame_pointers
  sb.to_s()

# Explicit single-symbol mode. The frontend transfers packed instructions,
# never LLVM text. A rejected leaf cannot silently turn into a whole module.
-> cinder_compile_wire_object(src, symbol, out_path, target_triple, cfg)
  pt = cinder_parse_target(target_triple)
  return false if pt == nil || pt[0] != "arm64" || pt[1] != "macos" || !cinder_bind_target(cfg, pt)
  root = cinder_tungsten_root()
  tc = env("TUNGSTEN_COMPILER")
  tc = root + "/bin/tungsten-compiler" if tc == nil || tc == ""
  tmp = out_path + ".wire." + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  cmd = "TUNGSTEN_ROOT=" + cinder_shq(root) + " TUNGSTEN_WIRE_FUNCTION_PATH=" + cinder_shq(tmp)
  cmd += " TUNGSTEN_WIRE_FUNCTION=" + cinder_shq(symbol) + " " + cinder_shq(tc)
  cmd += " compile --emit-wire --release" + cinder_frontend_flags(cfg, target_triple)
  cmd += " " + cinder_shq(src) + " --out " + cinder_shq(tmp + ".unit")
  ok = system(cmd)
  data = ok ? ccall("w_core_cache_read", tmp) : nil
  cinder_fast_unlink(tmp)
  return false if data == nil || data[:version] != 1 || data[:function][:name] != symbol
  writer = cinder_compile_wire_leaf_a64(data[:function], data[:kinds], cfg)
  writer != nil && writer.build_bytes().write_file(out_path)

# Direct pure-Tungsten fast-path compiler for straight-line literal `.w` scripts (e.g. `<< "hello world"`):
#   - Parses `<< <literal>` scripts in < 0.05 ms without spawning `tungsten-compiler`.
#   - Packs all 6..61B interned string literals into a genuine 32B-slot `@__static_slab` inside
#     `__TEXT,__const` (Mach-O) / `.rodata` (ELF64) so the OS kernel mmaps it read-only from disk.
#   - Emits native `main` calling `w_preflight()`, `w_slab_init_static(@__static_slab, N)`,
#     `w_slab_freeze_safe()`, and `puts(...)` directly from `@__static_slab`.
# Returns `:ok`, `:err`, or `:fallback` (when script uses variables/calls/classes/imports/etc.).
-> cinder_try_fast_script_w(in_path, out_path, emit_obj_only, target_triple, verbose, cfg, extra_link_args = "")
  return :fallback if cfg.debug || (emit_obj_only && cfg.lto_enabled?()) || env("CINDER_NO_FAST_W") == "1"
  c_inc = env("TUNGSTEN_C_INCLUDES")
  return :fallback if c_inc != nil && c_inc != ""
  w_src = read_file(in_path)
  return :fallback if w_src == nil

  t0 = (ccall_nobox("__w_clock_ns_raw") ## i64)
  out_strs = []
  n_bytes = cinder_blen(w_src)
  pos = 0
  while pos < n_bytes
    nl = pos
    while nl < n_bytes && w_src.byte_at(nl) != 10
      nl += 1
    raw_ln = w_src.slice(pos, nl - pos)
    pos = nl + 1
    # Reject indented blocks (methods, ifs, loops) immediately
    if cinder_blen(raw_ln) > 0 && (raw_ln.byte_at(0) == 32 || raw_ln.byte_at(0) == 9)
      if raw_ln.strip() != "" && !raw_ln.strip().starts_with?("#")
        return :fallback
    ln = raw_ln.strip()
    next if ln == "" || ln.starts_with?("#")
    return :fallback if !ln.starts_with?("<<")
    after = ln.slice(2, cinder_blen(ln) - 2)
    return :fallback if cinder_blen(after) > 0 && after.byte_at(0) != 32 && after.byte_at(0) != 9
    expr = after.strip()
    c_idx = ll_index_outside_quotes(expr, 35, 0)
    expr = expr.slice(0, c_idx).strip() if c_idx >= 0
    return :fallback if expr == ""

    elen = cinder_blen(expr)
    if expr.starts_with?("\"") && expr.ends_with?("\"") && elen >= 2
      sb = StringBuffer(elen)
      ei = 1
      lim = elen - 1
      while ei < lim
        b = expr.byte_at(ei)
        return :fallback if b == 34
        # Let the frontend parse interpolation, including nested expressions.
        return :fallback if b == 91
        if b == 92
          return :fallback if ei + 1 >= lim
          nb = expr.byte_at(ei + 1)
          if nb == 110
            sb << "\n"
          elsif nb == 116
            sb << "\t"
          elsif nb == 114
            sb << "\r"
          elsif nb == 92
            sb << "\\"
          elsif nb == 34
            sb << "\""
          else
            return :fallback
          ei += 2
        else
          sb << expr.slice(ei, 1)
          ei += 1
      out_strs.push(sb.to_s())
    elsif expr == "true" || expr == "false"
      out_strs.push(expr)
    elsif expr == "nil"
      out_strs.push("")
    else
      # Signed decimal integer literal (`123`, `-42`, `1_000_000`)
      di = 0
      neg = false
      if expr.byte_at(0) == 45
        neg = true
        di = 1
      return :fallback if di >= elen || elen > 16
      acc = 0
      digits = 0
      while di < elen
        db = expr.byte_at(di)
        if db == 95
          return :fallback if digits == 0 || di + 1 >= elen
        elsif db >= 48 && db <= 57
          acc = acc * 10 + (db - 48)
          digits += 1
        else
          return :fallback
        di += 1
      return :fallback if digits == 0
      out_strs.push((neg ? (0 - acc) : acc).to_s())

  pt = cinder_parse_target(target_triple)
  return :err if pt == nil
  return :err if !cinder_bind_target(cfg, pt)
  is_x64 = pt[0] == "x86_64"
  is_mac = pt[1] == "macos"
  writer = is_x64 ? Elf64Writer.new(ELF_EM_X86_64) : (is_mac ? MachO64Writer.new(cfg.os_version) : Elf64Writer.new(ELF_EM_AARCH64))

  slab_strs = []
  slab_slot_by_str = {}
  oi = 0
  while oi < out_strs.size()
    s = out_strs[oi]
    bl = cinder_blen(s)
    if bl >= 6 && bl <= 61 && slab_slot_by_str[s] == nil
      slab_slot_by_str[s] = -1
      slab_strs.push(s)
    oi += 1

  slab_res = cinder_emit_static_slab(writer, is_mac && !is_x64, slab_strs)
  total_slots = slab_res[0]
  si = 0
  while si < slab_strs.size()
    slab_slot_by_str[slab_strs[si]] = slab_res[1][si]
    si += 1

  # Emit C strings in `.rodata` / `__TEXT,__const` for `< 6` or `> 61` byte strings
  cstr_sym_by_idx = {}
  oi = 0
  while oi < out_strs.size()
    s = out_strs[oi]
    bl = cinder_blen(s)
    if bl < 6 || bl > 61
      csym = ".cstr.hw." + oi.to_s()
      off = writer.rodata.len
      writer.rodata.put_ascii(s)
      writer.rodata.put_u8(0)
      if is_mac && !is_x64
        writer.define_sym(csym, MSEC_CONST, off, MSYM_LOCAL)
      else
        writer.define_sym(csym, ESEC_RODATA, off, bl + 1, ESYM_LOCAL, ESTT_OBJECT)
      cstr_sym_by_idx[oi] = csym
    oi += 1

  use_direct_fast = !emit_obj_only && (cfg.link_mode != :system_ld || (is_mac != (cinder_host_os() == "macos")) || (is_x64 != (cinder_host_arch() == "x86_64")))
  if use_direct_fast
    pf_off = writer.rodata.len
    writer.rodata.put_ascii("TUNGSTEN_PREFLIGHT")
    writer.rodata.put_u8(0)
    if is_mac && !is_x64
      writer.define_sym(".cstr.pf_env", MSEC_CONST, pf_off, MSYM_LOCAL)
    else
      writer.define_sym(".cstr.pf_env", ESEC_RODATA, pf_off, 19, ESYM_LOCAL, ESTT_OBJECT)

  if is_x64
    ax = CinderX64.new(256)
    ax.push_r(X64_RBP)
    ax.mov_rr(X64_RBP, X64_RSP)
    if use_direct_fast
      l_pf_ok = ax.new_label()
      ax.addr_sym_local(X64_RDI, ".cstr.pf_env", 0)
      ax.call_sym("getenv")
      ax.test_rr(X64_RAX, X64_RAX)
      ax.jcc(XCC_E, l_pf_ok)
      ax.load8_zext(X64_RCX, X64_RAX, 0)
      ax.cmp_ri(X64_RCX, 0)
      ax.jcc(XCC_E, l_pf_ok)
      ax.mov_imm64(X64_RDI, 0)
      ax.call_sym("_exit")
      ax.bind(l_pf_ok)
    else
      ax.call_sym("w_preflight")
      if total_slots > 1
        ax.addr_sym_local(X64_RDI, "__static_slab", 0)
        ax.mov_imm64(X64_RSI, total_slots)
        ax.call_sym("w_slab_init_static")
        ax.call_sym("w_slab_freeze_safe")
    oi = 0
    while oi < out_strs.size()
      s = out_strs[oi]
      sl = slab_slot_by_str[s]
      if sl != nil
        ax.addr_sym_local(X64_RDI, "__static_slab", sl * 32 + 2)
      else
        ax.addr_sym_local(X64_RDI, cstr_sym_by_idx[oi], 0)
      ax.call_sym("puts")
      oi += 1
    ax.mov_imm64(X64_RAX, 0)
    ax.pop_r(X64_RBP)
    ax.ret()
    ax.patch_fixups()
    writer.text.align_to(16, 0x90)
    writer.text.put_buf(ax.buf)
    writer.define_sym("main", ESEC_TEXT, 0, ax.byte_len(), ESYM_GLOBAL, ESTT_FUNC)
    ri = 0
    while ri < ax.rel_off.size()
      writer.add_text_reloc(ax.rel_off[ri], ax.rel_sym[ri], ax.rel_kind[ri], ax.rel_add[ri])
      ri += 1
  else
    aa = CinderA64.new(256)
    aa.stp_pre(29, 30, R_SP, -16)
    aa.mov_sp(29, R_SP)
    if use_direct_fast
      l_pf_ok = aa.new_label()
      aa.addr_sym_local(R_X0, ".cstr.pf_env", 0)
      aa.bl_sym(is_mac ? "_getenv" : "getenv")
      aa.cbz_x(R_X0, l_pf_ok)
      aa.ldrb(R_X1, R_X0, 0)
      aa.cbz_w(R_X1, l_pf_ok)
      aa.movz_x(R_X0, 0)
      aa.bl_sym(is_mac ? "__exit" : "_exit")
      aa.bind(l_pf_ok)
    else
      aa.bl_sym(is_mac ? "_w_preflight" : "w_preflight")
      if total_slots > 1
        aa.addr_sym_local(R_X0, "__static_slab", 0)
        aa.mov_imm64(R_X1, total_slots)
        aa.bl_sym(is_mac ? "_w_slab_init_static" : "w_slab_init_static")
        aa.bl_sym(is_mac ? "_w_slab_freeze_safe" : "w_slab_freeze_safe")
    oi = 0
    while oi < out_strs.size()
      s = out_strs[oi]
      sl = slab_slot_by_str[s]
      if sl != nil
        aa.addr_sym_local(R_X0, "__static_slab", sl * 32 + 2)
      else
        aa.addr_sym_local(R_X0, cstr_sym_by_idx[oi], 0)
      aa.bl_sym(is_mac ? "_puts" : "puts")
      oi += 1
    aa.movz_x(R_X0, 0)
    aa.ldp_post(29, 30, R_SP, 16)
    aa.ret()
    aa.patch_fixups()
    writer.text.align_to(8, 0)
    writer.text.put_buf(aa.buf)
    if is_mac
      writer.define_sym("main", MSEC_TEXT, 0, MSYM_GLOBAL)
    else
      writer.define_sym("main", ESEC_TEXT, 0, aa.byte_len(), ESYM_GLOBAL, ESTT_FUNC)
    ri = 0
    while ri < aa.rel_off.size()
      rk = aa.rel_kind[ri]
      if is_mac
        if rk == CREL_A64_BRANCH26
          writer.add_text_reloc_raw(aa.rel_off[ri], aa.rel_sym[ri], rk, aa.rel_add[ri])
        else
          writer.add_text_reloc(aa.rel_off[ri], aa.rel_sym[ri], rk, aa.rel_add[ri])
      else
        writer.add_text_reloc(aa.rel_off[ri], aa.rel_sym[ri], rk, aa.rel_add[ri])
      ri += 1

  if emit_obj_only
    b = writer.build_bytes()
    ok_o = b.write_file(out_path)
    t1 = (ccall_nobox("__w_clock_ns_raw") ## i64)
    if verbose && ok_o
      << "  cinder emitted " + b.len.to_s() + " bytes to " + out_path + " in " + ((t1 - t0) / 1000000).to_s() + " ms (" + cfg.summary() + ")"
    return ok_o ? :ok : :err

  needs = {
    lexchars: false, unicode: false, prime: false, blas: false, sparse: false,
    wtensor: false, sci_io: false, zstd: false, gc: false,
    dyn_exp: env("TUNGSTEN_DYNAMIC_EXPORTS") == "1", http2: false, tls: false
  }

  if use_direct_fast
    obj_bb = writer.build_bytes()
    t_cg = (ccall_nobox("__w_clock_ns_raw") ## i64)
    if env("CINDER_KEEP_OBJ") == "1"
      obj_bb.write_file(out_path + ".cinder.o")
    d_ok = false
    if is_mac && !is_x64
      d_ok = cinder_direct_link_macho_buf(in_path, obj_bb, out_path, "", [], needs, extra_link_args, cfg) == :ok
    else
      d_ok = cinder_direct_link_elf_buf(is_x64 ? ELF_EM_X86_64 : ELF_EM_AARCH64, in_path, obj_bb, out_path, "", [], needs, extra_link_args) == :ok
    t_end = (ccall_nobox("__w_clock_ns_raw") ## i64)
    if verbose && d_ok
      << "  cinder direct codegen: " + ((t_cg - t0) / 1000000).to_s() + " ms | direct-link: " + ((t_end - t_cg) / 1000000).to_s() + " ms (" + cfg.summary() + ")"
    return d_ok ? :ok : :err

  obj_path = out_path + ".cinder.o"
  if !writer.write_file(obj_path)
    return :err
  t_cg = (ccall_nobox("__w_clock_ns_raw") ## i64)
  root = cinder_tungsten_root()
  ok_ld = false
  if cinder_host_os() == "macos" && !needs[:dyn_exp] && extra_link_args == ""
    lenv = cinder_macos_link_env(root, needs)
    min_o = cinder_min_slab_rt_obj(root)
    if min_o != ""
      ld_cmd = StringBuffer(384)
      ld_cmd << cinder_shq(lenv[1])
      ld_cmd << " -arch arm64 -platform_version macos " + cinder_macos_min_version(cfg) + " " + lenv[3]
      if lenv[2] != ""
        ld_cmd << " -syslibroot " + cinder_shq(lenv[2])
      ld_cmd << " -dead_strip" + lenv[5] + " -exported_symbol _main "
      ld_cmd << cinder_shq(obj_path) + " " + cinder_shq(min_o)
      ld_cmd << " -lSystem -o " + cinder_shq(out_path)
      ok_ld = system(ld_cmd.to_s())
      if ok_ld && lenv[5] == ""
        system("codesign --force -s - " + cinder_shq(out_path) + " >/dev/null 2>&1")
    else
      rt_pair = cinder_find_runtime_objects(root, needs, target_triple, nil, cfg)
      ok_ld = cinder_system_link(obj_path, out_path, rt_pair, needs, extra_link_args, cfg)
  else
    rt_pair = cinder_find_runtime_objects(root, needs, target_triple, nil, cfg)
    ok_ld = cinder_system_link(obj_path, out_path, rt_pair, needs, extra_link_args, cfg)
  cinder_fast_unlink(obj_path) if ok_ld && env("CINDER_KEEP_OBJ") != "1"
  t_end = (ccall_nobox("__w_clock_ns_raw") ## i64)
  if verbose && ok_ld
    << "  cinder direct codegen: " + ((t_cg - t0) / 1000000).to_s() + " ms | ld: " + ((t_end - t_cg) / 1000000).to_s() + " ms (" + cfg.summary() + ")"
  ok_ld ? :ok : :err

# Lower a single `.w`, `.ll`, `.c`, Fat-LTO `.o`/`.clto`, or `.a` input into LTO IR modules
# and/or native object paths!
-> cinder_collect_input_unit(p, idx, scratch_prefix, target_triple, cfg, root, lto_irs, native_objs, temp_files)
  if p.ends_with?(".ll")
    ir = read_file(p)
    if ir == nil
      ccall("w_eputs", "cinder: cannot read " + p)
      return false
    lto_irs.push(ir)
    return true

  if p.ends_with?(".w")
    tc = root + "/bin/tungsten-compiler"
    tmp_ll = scratch_prefix + ".u" + idx.to_s() + ".ll"
    fe_flags = cinder_frontend_flags(cfg, target_triple)
    cmd = "TUNGSTEN_LL_PATH=" + cinder_shq(tmp_ll) + " BIT_HOME=" + cinder_shq(root + "/bits") + " TUNGSTEN_ROOT=" + cinder_shq(root) + " " + cinder_shq(tc) + " compile --emit-ll" + fe_flags + " " + cinder_shq(p) + " --out " + cinder_shq(scratch_prefix + ".u" + idx.to_s())
    if !system(cmd)
      cinder_fast_unlink(tmp_ll)
      cinder_fast_unlink(tmp_ll + ".done")
      return false
    ir = read_file(tmp_ll)
    if env("CINDER_KEEP_LL") != "1"
      cinder_fast_unlink(tmp_ll)
      cinder_fast_unlink(tmp_ll + ".done")
    return false if ir == nil
    lto_irs.push(ir)
    return true

  if p.ends_with?(".c")
    cc_bin = env("TUNGSTEN_CC")
    cc_bin = "cc" if cc_bin == nil || cc_bin == ""
    if cfg.lto_enabled?()
      tmp_ll = scratch_prefix + ".c" + idx.to_s() + ".ll"
      ll_cmd = cinder_shq(cc_bin) + " -O2 -fno-vectorize -fno-slp-vectorize -DNDEBUG -DW_COMPILE_NO_GC -I" + cinder_shq(root + "/runtime") + " -S -emit-llvm " + cinder_shq(p) + " -o " + cinder_shq(tmp_ll) + " 2>/dev/null"
      if system(ll_cmd)
        c_ir = read_file(tmp_ll)
        cinder_fast_unlink(tmp_ll)
        if c_ir != nil && c_ir.index("shufflevector ") == nil && c_ir.index("landingpad ") == nil && c_ir.index("getelementptr inbounds (") == nil
          lto_irs.push(c_ir)
          return true
      cinder_fast_unlink(tmp_ll)
    tmp_o = scratch_prefix + ".c" + idx.to_s() + ".o"
    if !system(cinder_shq(cc_bin) + " -O3 -DNDEBUG -I" + cinder_shq(root + "/runtime") + " -c " + cinder_shq(p) + " -o " + cinder_shq(tmp_o))
      ccall("w_eputs", "cinder: failed to compile " + p)
      return false
    temp_files.push(tmp_o)
    native_objs.push(tmp_o)
    return true

  if p.ends_with?(".o") || p.ends_with?(".clto")
    if cfg.lto_enabled?() || p.ends_with?(".clto")
      ir = cinder_extract_lto_from_file(p)
      if ir != nil
        lto_irs.push(ir)
        return true
      if p.ends_with?(".clto")
        ccall("w_eputs", "cinder: invalid LTO object " + p)
        return false
    native_objs.push(p)
    return true

  if p.ends_with?(".a")
    if cfg.lto_enabled?()
      ar_res = cinder_extract_lto_from_archive(p)
      if ar_res != nil && ar_res[0].size() > 0
        ai = 0
        while ai < ar_res[0].size()
          lto_irs.push(ar_res[0][ai])
          ai += 1
        native_objs.push(p) if ar_res[1]
        return true
    native_objs.push(p)
    return true

  ccall("w_eputs", "cinder: unsupported input file: " + p)
  false

# Compile one or more `.w`, `.ll`, `.c`, Fat-LTO `.o`, or `.a` inputs into `.o` or a native executable,
# performing full Cross-File Link-Time Optimization when `cfg.lto_enabled?()` or multiple IR units are given!
-> cinder_compile_inputs(in_paths, out_path, emit_obj_only = false, target_triple = "", verbose = false, opt_cfg = nil, extra_link_args = "")
  return false if in_paths == nil || in_paths.size() == 0
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  pt = cinder_parse_target(target_triple)
  return false if pt == nil
  return false if !cinder_bind_target(cfg, pt)

  # Fast single-input path when single `.ll` or straight-line `.w` script
  if in_paths.size() == 1
    p0 = in_paths[0]
    if p0.ends_with?(".ll")
      if emit_obj_only
        res = cinder_compile_ll_to_obj(p0, out_path, target_triple, cfg)
        if verbose && res[0]
          << "  cinder emitted " + res[2].to_s() + " bytes to " + out_path + " in " + res[1].to_s() + " ms (" + cfg.summary() + ")"
        return res[0]
      return cinder_link_ll_to_exe(p0, out_path, extra_link_args, verbose, cfg, target_triple)
    if p0.ends_with?(".w")
      fast_res = cinder_try_fast_script_w(p0, out_path, emit_obj_only, target_triple, verbose, cfg, extra_link_args)
      if fast_res != :fallback
        return fast_res == :ok

  root = cinder_tungsten_root()
  lto_irs = []
  native_objs = []
  temp_files = []
  pi = 0
  while pi < in_paths.size()
    if !cinder_collect_input_unit(in_paths[pi], pi, out_path + ".cinder", target_triple, cfg, root, lto_irs, native_objs, temp_files)
      ti = 0
      while ti < temp_files.size()
        cinder_fast_unlink(temp_files[ti]); ti += 1
      return false
    pi += 1

  ok = false
  if emit_obj_only
    if lto_irs.size() == 0
      ccall("w_eputs", "cinder: -c requires at least one compilable source/LTO input")
    else
      merged = lto_irs.size() == 1 ? lto_irs[0] : cinder_lto_merge_modules(lto_irs, false, cfg)
      res = cinder_compile_ll_str_to_obj(merged, out_path, target_triple, cfg, cfg.lto_enabled?())
      ok = res[0]
      if verbose && ok
        << "  cinder emitted " + res[2].to_s() + " bytes to " + out_path + " in " + res[1].to_s() + " ms (" + cfg.summary() + ")"
  else
    extra_sb = StringBuffer(128)
    has_extra_sb = extra_link_args != ""
    if has_extra_sb
      extra_sb << extra_link_args
    ni = 0
    while ni < native_objs.size()
      extra_sb << " " if has_extra_sb
      extra_sb << cinder_shq(native_objs[ni])
      has_extra_sb = true
      ni += 1
    if lto_irs.size() == 0
      # Pure native `.o` / `.a` link without IR modules!
      if native_objs.size() > 0
        needs_def = {
          lexchars: false, unicode: false, prime: false, blas: false, sparse: false,
          wtensor: false, sci_io: false, zstd: false, gc: false,
          dyn_exp: env("TUNGSTEN_DYNAMIC_EXPORTS") == "1", http2: false, tls: false
        }
        tgt_n = target_triple == "" ? cinder_default_target() : target_triple.downcase()
        is_x64_n = tgt_n.starts_with?("x86_64") || tgt_n.starts_with?("amd64")
        is_mac_n = tgt_n.index("apple") != nil || tgt_n.index("darwin") != nil || tgt_n.index("macos") != nil
        is_cross_n = (is_mac_n != (cinder_host_os() == "macos")) || (is_x64_n != (cinder_host_arch() == "x86_64"))
        first_o = native_objs[0]
        rest_sb = StringBuffer(128)
        has_rest_sb = extra_link_args != ""
        if has_rest_sb
          rest_sb << extra_link_args
        ni = 1
        while ni < native_objs.size()
          rest_sb << " " if has_rest_sb
          rest_sb << cinder_shq(native_objs[ni])
          has_rest_sb = true
          ni += 1
        used_d = false
        if cfg.link_mode != :system_ld || is_cross_n
          rt_d = cinder_find_runtime_objects(root, needs_def, target_triple, is_mac_n && !is_x64_n, cfg)
          first_bb = cinder_read_raw_file_buf(first_o)
          if rt_d == nil
            ok = false
            used_d = true
          elsif first_bb != nil
            dr = :err
            if is_mac_n && !is_x64_n
              dr = cinder_direct_link_macho_buf(first_o, first_bb, out_path, rt_d[0], rt_d[1], needs_def, rest_sb.to_s(), cfg)
            else
              dr = cinder_direct_link_elf_buf(is_x64_n ? ELF_EM_X86_64 : ELF_EM_AARCH64, first_o, first_bb, out_path, rt_d[0], rt_d[1], needs_def, rest_sb.to_s())
            if dr == :ok
              ok = true
              used_d = true
            elsif cfg.link_mode == :direct || is_cross_n
              ok = false
              used_d = true
        if !used_d
          rt_pair = cinder_find_runtime_objects(root, needs_def, target_triple, nil, cfg)
          ok = cinder_system_link(first_o, out_path, rt_pair, needs_def, rest_sb.to_s(), cfg)
    else
      merged_exe_ir = lto_irs.size() == 1 ? lto_irs[0] : cinder_lto_merge_modules(lto_irs, true, cfg)
      ok = cinder_link_ll_str_to_exe(merged_exe_ir, in_paths[0], out_path, extra_sb.to_s(), verbose, cfg, target_triple)

  ti = 0
  while ti < temp_files.size()
    cinder_fast_unlink(temp_files[ti]); ti += 1
  ok

# Compile a single `.w` or `.ll` input file to `.o` (`emit_obj_only = true`) or native executable!
-> cinder_compile_input(in_path, out_path, emit_obj_only = false, target_triple = "", verbose = false, opt_cfg = nil)
  cinder_compile_inputs([in_path], out_path, emit_obj_only, target_triple, verbose, opt_cfg)

# Stage 1 / Stage 2 machine-code determinism oracle across one or more inputs (`.w`, `.ll`, `.o`, `.a`)!
-> cinder_verify_stage_determinism_multi(in_paths, opt_cfg = nil, target_triple = "", verbose = false)
  cfg = opt_cfg != nil ? opt_cfg : cinder_opt_from_env(2)
  pt = cinder_parse_target(target_triple)
  return false if pt == nil
  return false if !cinder_bind_target(cfg, pt)
  root = cinder_tungsten_root()
  lto_irs = []
  native_objs = []
  temp_files = []
  scratch = "/tmp/cinder_verify_" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  pi = 0
  while pi < in_paths.size()
    if !cinder_collect_input_unit(in_paths[pi], pi, scratch, target_triple, cfg, root, lto_irs, native_objs, temp_files)
      ti = 0
      while ti < temp_files.size()
        cinder_fast_unlink(temp_files[ti]); ti += 1
      return false
    pi += 1
  ti = 0
  while ti < temp_files.size()
    cinder_fast_unlink(temp_files[ti]); ti += 1
  if lto_irs.size() == 0
    ccall("w_eputs", "cinder: verify-stages found no IR/LTO units in inputs")
    return false

  is_x64 = pt[0] == "x86_64"
  is_mac = pt[1] == "macos"

  cfg1 = cfg.clone()
  cfg2 = cfg.clone()
  src1 = (lto_irs.size() > 1 || cfg1.lto_enabled?()) ? cinder_lto_merge_modules(lto_irs, true, cfg1) : lto_irs[0]
  src2 = (lto_irs.size() > 1 || cfg2.lto_enabled?()) ? cinder_lto_merge_modules(lto_irs, true, cfg2) : lto_irs[0]
  b1 = is_x64 ? cinder_compile_ll_x64(src1, cfg1).build_bytes() : cinder_compile_ll_a64(src1, is_mac, cfg1).build_bytes()
  b2 = is_x64 ? cinder_compile_ll_x64(src2, cfg2).build_bytes() : cinder_compile_ll_a64(src2, is_mac, cfg2).build_bytes()

  if b1.len != b2.len
    ccall("w_eputs", "ERROR stage 1 .o (" + b1.len.to_s() + " B) != stage 2 .o (" + b2.len.to_s() + " B)")
    return false

  i = 0
  p1 = cinder_raw_u8_ptr(wvalue_bits(b1.data) ## i64)
  p2 = cinder_raw_u8_ptr(wvalue_bits(b2.data) ## i64)
  n = b1.len
  while i + 8 <= n
    if raw_load_u64(p1, i) != raw_load_u64(p2, i)
      break
    i += 8
  while i < n
    if raw_load_u8(p1, i) != raw_load_u8(p2, i)
      ccall("w_eputs", "ERROR stage 1 .o != stage 2 .o (first mismatch at byte " + i.to_s() + " of " + n.to_s() + ")")
      return false
    i += 1

  << "VERIFIED stage 1 .o == stage 2 .o (" + n.to_s() + " bytes, target=" + pt[2] + ", -O" + cfg.opt_level.to_s() + (cfg.lto_enabled?() ? ", lto=" + cfg.lto_mode.to_s() : "") + ")" if verbose
  true

-> cinder_verify_stage_determinism(in_path, opt_cfg = nil, target_triple = "", verbose = false)
  cinder_verify_stage_determinism_multi([in_path], opt_cfg, target_triple, verbose)
