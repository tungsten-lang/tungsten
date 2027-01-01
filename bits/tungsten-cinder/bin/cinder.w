# bin/cinder.w — CLI entry point for Cinder (`bits/tungsten-cinder`).

use ../lib/cinder

-> cinder_usage
  << "cinder " + CINDER_VERSION + " — Pure-Tungsten Native Backend, JIT & Mach-O/ELF64 Compiler"
  << ""
  << "Usage:"
  << "  cinder compile <input.w|.ll|.c|.o|.a>... \[options\] \[-c\] \[-o <output>\]"
  << "  cinder run <input.w> \[options\] \[-- <args...>\]"
  << "  cinder build-runtime \[--target TRIPLE\] \[-o <archive.a>\]"
  << "  cinder verify-stages <input.w|.ll|.o|.a>... \[options\]"
  << "  cinder info \[--target TRIPLE\] \[-mcpu=CPU\] \[-mattr=...\] \[-mtune=CHIP\]"
  << ""
  << "Optimization & Codegen Options:"
  << "  -O0, -O1, -O2, -O3   Optimization level (default: -O2; -O0 blazing-fast baseline)"
  << "  --lto, -flto         Enable Cross-File Link-Time Optimization (embeds Fat-LTO IR with -c)"
  << "  --full-lto, -flto=full  Monolithic whole-program Cross-File LTO"
  << "  --no-lto, -fno-lto   Disable Link-Time Optimization"
  << "  -Ofast, --fast       Fast FP math (FMA contraction, reciprocal const fdiv)"
  << "  -ffast-math / -fno-fast-math"
  << "  --strict-math        Strict IEEE 754 floating-point (disable FP contraction)"
  << "  --debug, -g          Keep frame pointers, symbols, and un-stripped internal helpers"
  << "  --wire-function SYM  Compile one raw i64 WIRE function (-c --no-debug, macOS arm64)"
  << "  --no-debug           Omit debug metadata, allow leaf frame elim & dead helper GC"
  << "  --\[no-\]frame-pointers, -f\[no-\]omit-frame-pointer"
  << "  -f<pass>, -fno-<pass>  Enable or disable individual optimization passes:"
  << "                         always-inline, inline, lto-internalize, ipa-sccp, const-fold,"
  << "                         sroa, jump-threading, if-conversion, gvn, licm, strength-reduce, carry-chains,"
  << "                         simd, unroll-loops, dce, lto-dce, peephole, reg-promote, leaf-frame-elim"
  << "  --opt-passes=LIST    Comma-separated explicit pass list or +/-pass overrides"
  << "  --print-passes       Print enabled pass pipeline and per-pass transformation counts"
  << ""
  << "Target CPU Options:"
  << "  -mcpu=CPU            native (default for this host), generic (default for other targets),"
  << "                       apple-m1 .. apple-m6 (or apple-a14 .. apple-a20)"
  << "  -mattr=+FEAT,-FEAT   Add or remove instruction features (LLVM names: cssc, faminmax, ...)"
  << "  -mtune=CHIP          Use CHIP's tuning profile (e.g. apple-m6-pro) instead of the target CPU's"
  << ""
  << "Driver Options:"
  << "  --direct-link        Link Mach-O 64 / ELF64 executables directly in pure Tungsten (default: auto)"
  << "  --system-ld          Link via host system linker (ld / ld.lld) instead of Cinder direct linker"
  << "  -c                   Emit relocatable object file (.o) only, skip linking"
  << "  -j N, --jobs N       Compile functions in N worker processes (default on macOS: one per CPU, at most 12;"
  << "                       elsewhere 1; CINDER_JOBS=N sets the default; 1 = single process). Same output for every N."
  << "  -o, --out FILE       Output binary or object path"
  << "  --target TRIPLE      Target triple (arm64-apple-macosx\[X.Y\], x86_64-unknown-linux-gnu, aarch64-unknown-linux-gnu);"
  << "                       default: this host, at MACOSX_DEPLOYMENT_TARGET or the running macOS release"
  << "  --runtime ARCHIVE    Use an explicit static runtime archive (.a)"
  << "  --info-plist FILE    Embed Info.plist in __TEXT,__info_plist (macOS)"
  << "  -v, --verbose        Print phase timings and output sizes"
  << "  -h, --help           Show this help"
  nil

args = argv()
if args.size() == 0
  cinder_usage()
  exit 0

cmd = "compile"
in_paths = []
out_path = nil
emit_obj = false
wire_function = nil
target_triple = ""
verbose = false
run_args = []
in_run_args = false
extra_link_parts = []
opt_cfg = cinder_opt_from_env(2)
# Only the command compiles functions in worker processes; `-j`/`--jobs` or CINDER_JOBS override the default.
opt_cfg.jobs = cinder_par_default_jobs() if opt_cfg.jobs == 1

i = 0
while i < args.size()
  a = args[i]
  if in_run_args
    run_args.push(a)
  elsif a == "--"
    in_run_args = true
  elsif a == "-h" || a == "--help" || a == "help"
    cinder_usage()
    exit 0
  elsif a == "--version"
    << "cinder " + CINDER_VERSION
    exit 0
  elsif (a == "compile" || a == "run" || a == "verify-stages" || a == "build-runtime" || a == "info") && in_paths.size() == 0
    cmd = a
  elsif a == "--wire-function"
    i += 1
    if i >= args.size() || args[i] == "" || wire_function != nil
      ccall("w_eputs", "cinder: --wire-function requires one symbol")
      exit 1
    wire_function = args[i]
  elsif a == "-c"
    emit_obj = true
  elsif a == "-v" || a == "--verbose"
    verbose = true
  elsif a == "-o" || a == "--out"
    i += 1
    out_path = args[i]
  elsif a.starts_with?("-o=")
    out_path = a.slice(3, a.size() - 3)
  elsif a.starts_with?("--out=")
    out_path = a.slice(6, a.size() - 6)
  elsif a == "--target"
    i += 1
    target_triple = args[i]
  elsif a.starts_with?("--target=")
    target_triple = a.slice(9, a.size() - 9)
  elsif a == "--runtime"
    i += 1
    ccall("w_setenv", "TUNGSTEN_RUNTIME_ARCHIVE", args[i])
  elsif a.starts_with?("--runtime=")
    ccall("w_setenv", "TUNGSTEN_RUNTIME_ARCHIVE", a.slice(10, a.size() - 10))
  elsif a == "--info-plist"
    i += 1
    extra_link_parts.push("--info-plist " + cinder_shq(args[i]))
  elsif a.starts_with?("--info-plist=")
    extra_link_parts.push("--info-plist " + cinder_shq(a.slice(13, a.size() - 13)))
  elsif a == "-framework" || a == "-L" || a == "-l"
    i += 1
    extra_link_parts.push(a + " " + cinder_shq(args[i]))
  elsif a.starts_with?("-L") || a.starts_with?("-l")
    extra_link_parts.push(cinder_shq(a))
  elsif a == "-j" || a == "--jobs"
    i += 1
    jn = i < args.size() ? args[i].to_i() : 1
    opt_cfg.jobs = jn < 1 ? 1 : (jn > 64 ? 64 : jn)
  elsif a.starts_with?("--jobs=") || (a.starts_with?("-j") && a.size() > 2 && a.byte_at(2) >= 48 && a.byte_at(2) <= 57)
    j0 = a.starts_with?("--jobs=") ? 7 : 2
    jn = a.slice(j0, a.size() - j0).to_i()
    opt_cfg.jobs = jn < 1 ? 1 : (jn > 64 ? 64 : jn)
  elsif opt_cfg.apply_arg(a)
    nil
  elsif a.starts_with?("-")
    ccall("w_eputs", "cinder: unknown option: " + a)
    exit 1
  elsif cmd == "run" && in_paths.size() >= 1
    run_args.push(a)
  else
    in_paths.push(a)
  i += 1

if wire_function != nil && (cmd != "compile" || !emit_obj || in_paths.size() != 1 || !in_paths[0].ends_with?(".w") || opt_cfg.debug || opt_cfg.lto_enabled?() || extra_link_parts.size() != 0)
  ccall("w_eputs", "cinder: --wire-function requires -c --no-debug, one .w input and no LTO")
  exit 1

if cmd == "info"
  pt = cinder_parse_target(target_triple)
  exit 1 if pt == nil || !cinder_bind_target(opt_cfg, pt)
  cpu = opt_cfg.cpu()
  tune = opt_cfg.tuning()
  << "cinder " + CINDER_VERSION
  << "  host_os:        " + cinder_host_os()
  << "  host_arch:      " + cinder_host_arch()
  << "  default_target: " + cinder_default_target()
  << "  target:         " + pt[2]
  << "  min_os:         " + (pt[3] == "" ? "-" : pt[3])
  << "  cpu:            " + cpu.chip()
  << "  generation:     " + cpu.generation.to_s()
  << "  cpufamily:      0x" + cpu.family.to_s(16) + " (subfamily " + cpu.subfamily.to_s() + ")"
  << "  features:       " + cpu.feature_list().join(" ")
  << "  tuning:         " + tune.chip + " (" + tune.source + ")"
  << "  tuning_file:    " + cinder_tuning_path(tune.chip)
  ki = 0
  while ki < CINDER_TUNING_KNOBS.size()
    << "  tune." + CINDER_TUNING_KNOBS[ki] + ": " + tune.get(CINDER_TUNING_KNOBS[ki]).to_s()
    ki += 1
  << "  jit_ready:      " + cinder_jit_ready?().to_s()
  << "  link_mode:      " + opt_cfg.link_mode.to_s()
  << "  default_opt:    " + opt_cfg.summary()
  exit 0

if cmd == "build-runtime"
  root = cinder_tungsten_root()
  ar_path = cinder_ensure_native_w_runtime_archive(root, target_triple, opt_cfg)
  if ar_path == ""
    ccall("w_eputs", "cinder: failed to build native Tungsten runtime archive")
    exit 1
  if out_path != nil && out_path != "" && out_path != ar_path
    bb = cinder_read_raw_file_buf(ar_path)
    if bb == nil || !bb.write_file(out_path)
      ccall("w_eputs", "cinder: failed to write runtime archive to " + out_path)
      exit 1
    << out_path
  else
    << ar_path
  exit 0

extra_link_args = extra_link_parts.join(" ")

# A TLS=1 link is never given a runtime without TLS (the message says which).
if cmd != "build-runtime" && !cinder_tls_archive_ok?(env("TUNGSTEN_RUNTIME_ARCHIVE"))
  exit 1

# A TLS=1 link calls OpenSSL from its runtime slice. The compiler passes the
# libraries it looked up; a link given none gets the same lookup's answer.
if cinder_tls_requested?() && !emit_obj && extra_link_args.index("-lssl") == nil
  tls_link_args = cinder_tls_link_args(cinder_tungsten_root())
  if tls_link_args != ""
    extra_link_args = extra_link_args == "" ? tls_link_args : extra_link_args + " " + tls_link_args

if in_paths.size() == 0
  if opt_cfg.print_passes
    << opt_cfg.summary()
    exit 0
  ccall("w_eputs", "cinder: missing input file")
  exit 1

if cmd == "verify-stages"
  ok = cinder_verify_stage_determinism_multi(in_paths, opt_cfg, target_triple, true)
  exit(ok ? 0 : 1)

if cmd == "run"
  tmp_bin = "/tmp/cinder_run_" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
  if !cinder_compile_inputs(in_paths, tmp_bin, false, target_triple, verbose, opt_cfg, extra_link_args)
    exit 1
  status = ccall("w_run_argv", [tmp_bin] + run_args)
  cinder_fast_unlink(tmp_bin)
  cinder_fast_unlink(tmp_bin + ".sidemap")
  if status < 0
    ccall("w_eputs", "cinder: could not execute " + tmp_bin)
    exit 1
  exit(status >= 256 ? 128 + (status - 256) : status)

if out_path == nil
  base = in_paths[0]
  if base.ends_with?(".w") || base.ends_with?(".c") || base.ends_with?(".o") || base.ends_with?(".a")
    base = base.slice(0, base.size() - 2)
  elsif base.ends_with?(".ll")
    base = base.slice(0, base.size() - 3)
  out_path = emit_obj ? (base + ".o") : base

if wire_function != nil
  if !cinder_compile_wire_object(in_paths[0], wire_function, out_path, target_triple, opt_cfg)
    ccall("w_eputs", "cinder: cannot emit direct WIRE object for " + wire_function)
    exit 1
  exit 0

if !cinder_compile_inputs(in_paths, out_path, emit_obj, target_triple, verbose, opt_cfg, extra_link_args)
  exit 1
exit 0
