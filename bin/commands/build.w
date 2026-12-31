# tungsten build — self-host build orchestrator.
#
# Port of bin/commands/build.rb (Ruby) to Tungsten. Runs as a compiled
# binary (bin/commands/build), exec'd by bin/tungsten's `build` arm and by
# bin/commands/bootstrap.sh's chain step. Compiled-only: Process.spawn and
# the w_setenv/__w_mkdir_p externs are not in the interpreter whitelist.
#
# Pipeline: preflight -> runtime archive -> stage 0 (C VM) -> stage 1 ->
# stage 2 -> byte-identity verify (stage1 .ll == stage2 .ll) -> install
# through the content-addressed signed cache -> release artifacts -> bits.
#
# Per-file digests are SHA-256 via the native crypto extern.
#
# Everything this build can reuse lives in the build store, one directory
# shared by every checkout, worktree and installed toolchain of a user
# (default ~/.tungsten/cache; see "Build store" in AGENTS.md):
#   stages/     stage-0 VMs, stage-1/2 compilers with their .ll, build
#               runtime archives, system-dependency probes
#   compilers/  finished compilers by content, the compiler images built
#               from them, and the index from a source fingerprint to both
#   bits/       bit executables by a fingerprint of everything they read
#   compile/    the compiler's own incremental artifacts (TUNGSTEN_CACHE_DIR
#               replaces this one directory)
# A store entry's name covers everything that determines its bytes, and the
# stage compilers, images and in-checkout bits are compiled from the checkout
# root with relative paths so those bytes do not depend on where the checkout
# is. What a checkout keeps for itself is state, not cache: bin/tungsten-compiler
# (a copy of a store entry), build/compiler-build.profile,
# build/compiler-images/, and each bit's bin/.

# ── Constants ───────────────────────────────────────────────────

ROOT = File.expand_path(env("TUNGSTEN_ROOT") != nil && env("TUNGSTEN_ROOT") != "" ? env("TUNGSTEN_ROOT") : __DIR__ + "/../..")
COMPILER_BIN = ROOT + "/bin/tungsten-compiler"
RUNTIME_DIR = ROOT + "/runtime"
BUILD_CC_MEMO = {}
GEM_EXE = ROOT + "/implementations/ruby/exe/ruby-tungsten"
CUSTOM_RUBY = ROOT + "/src/patched/ruby/current/ruby"
C_INTERP = ROOT + "/implementations/c/build/tungsten-c"
C_INTERP_DIR = ROOT + "/implementations/c"
SPINEL_BIN = ROOT + "/src/patched/spinel/spinel"
SPINEL_RUNTIME = ROOT + "/src/patched/spinel/lib/libspinel_rt.a"

# The build store root: TUNGSTEN_BUILD_STORE, else TUNGSTEN_HOME/cache, else
# HOME/.tungsten/cache (the toolchain root stands in for a missing home, as in
# bin/tungsten). The same policy as compiler_cache_dir in
# compiler/lib/driver/link.w and bin/commands/store.sh.
-> build_store_root
  override = env("TUNGSTEN_BUILD_STORE")
  if override != nil && override.strip != ""
    return File.expand_path(override.strip)
  home = env("TUNGSTEN_HOME")
  if home != nil && home.strip != ""
    return File.expand_path(home.strip + "/cache")
  home = env("HOME")
  if home != nil && home.strip != ""
    return File.expand_path(home.strip + "/.tungsten/cache")
  ROOT + "/.tungsten/cache"

BUILD_STORE_DIR = build_store_root()
STAGE_STORE_DIR = BUILD_STORE_DIR + "/stages"
COMPILER_STORE_DIR = BUILD_STORE_DIR + "/compilers"
BIT_STORE_DIR = BUILD_STORE_DIR + "/bits"
# Per-checkout state (which compiler is installed here, how it was built).
CHECKOUT_STATE_DIR = ROOT + "/build"
STORE_SH = ROOT + "/bin/commands/store.sh"

# ── Small helpers ───────────────────────────────────────────────

-> shq(s)
  "'" + s.gsub("'", "'\\''") + "'"

build_homebrew_prefix_memo = {}

-> build_homebrew_prefix(formula)
  key = formula == "" ? :root : formula.to_sym()
  cached = build_homebrew_prefix_memo[key]
  if cached != nil
    return cached
  cmd = "brew --prefix"
  if formula != ""
    cmd = cmd + " " + shq(formula)
  prefix = capture(cmd + " 2>/dev/null").strip
  build_homebrew_prefix_memo[key] = prefix
  prefix

# substring test via slice scan — portable across core versions (contains?
# is a recent alias; a fresh stage-1 compiler may carry an older core).
-> str_has?(s, sub)
  if sub.size == 0
    return true
  limit = s.size - sub.size
  i = 0
  while i <= limit
    if s.slice(i, sub.size) == sub
      return true
    i = i + 1
  false

-> eputs(msg)
  ccall("w_eputs", msg)

# /bin/sh -c with the child's real exit status.
-> sh(cmd)
  a = []
  a.push("/bin/sh")
  a.push("-c")
  a.push(cmd)
  Process.spawn(a).wait

-> sh_ok(cmd)
  sh(cmd) == 0

# Named make_dirs, NOT mkdir_p: top-level fns compile under `__w_<name>`
# (the seam namespace that lets source fns override weak runtime
# defaults), so a fn named mkdir_p wrapping ccall("__w_mkdir_p") binds
# the ccall to itself. The compiler diagnoses that self-binding now
# (lowering/calls.w); the rename here is the by-design resolution.
-> make_dirs(path)
  ccall("__w_mkdir_p", path)

-> executable?(path)
  system("test -x " + shq(path) + " -a ! -d " + shq(path))

-> regular_file?(path)
  system("test -f " + shq(path))

-> pid_string
  capture("/bin/sh -c 'echo $PPID'").strip

# SHA-256 over the file bytes (native w_crypto_sha256_hex; binary-safe,
# deterministic across processes — Digest.*64 wyhash is not usable here).
-> file_sha(path)
  bytes = read_file_bytes(path)
  if bytes == nil
    return "missing:" + path
  Digest.sha256(bytes)

# Copy through a temp file in the destination's directory and rename it into
# place: a reader sees the old file or the new one, never part of one, and a
# destination that is executing keeps its inode. `cp -c` asks APFS for a
# copy-on-write clone, so installing a store entry into a checkout costs no
# disk; it falls back to an ordinary copy on other filesystems.
-> atomic_copy(src, dst)
  tmp = dst + "." + PID + ".tmp"
  if !sh_ok("{ cp -c -p " + shq(src) + " " + shq(tmp) + " 2>/dev/null || cp -p " + shq(src) + " " + shq(tmp) + "; } && mv -f " + shq(tmp) + " " + shq(dst))
    sh_ok("rm -f " + shq(tmp))
    return false
  true

# The store is swept by age (bin/commands/cache_gc.sh), so an entry that is
# being used must look recent: renew its mtime, at most once a day. Nothing
# in the store compares an entry's mtime with a source's.
-> store_renew(paths)
  if paths.size == 0
    return true
  cmd = "find"
  i = 0
  while i < paths.size
    cmd = cmd + " " + shq(paths[i])
    i = i + 1
  sh_ok(cmd + " -type f -mtime +0 -exec touch {} + >/dev/null 2>&1")

# Undo the bootstrap Cinder's stay in bin/ after a failed build: the checkout
# keeps the Cinder it had, or none if it had none.
-> put_back_cinder(previous, cinder_bin)
  if regular_file?(previous)
    return atomic_copy(previous, cinder_bin)
  sh_ok("rm -f " + shq(cinder_bin))

# True when the file's bytes contain the given path. Store entries shared
# between checkouts must not: one that names the checkout it was built in
# (a baked __DIR__, an absolute source name) is only right there.
-> file_mentions?(path, needle)
  if needle == "" || !regular_file?(path)
    return false
  sh_ok("LC_ALL=C grep -q -F -e " + shq(needle) + " " + shq(path))

-> atomic_write(contents, dst)
  tmp = dst + "." + PID + ".tmp"
  if !write_file(tmp, contents)
    return false
  if !sh_ok("mv -f " + shq(tmp) + " " + shq(dst))
    sh_ok("rm -f " + shq(tmp))
    return false
  true

-> same_file_content?(left, right)
  if !regular_file?(left) || !regular_file?(right)
    return false
  if file_size(left) != file_size(right)
    return false
  sh_ok("cmp -s " + shq(left) + " " + shq(right))

-> optional_cache_complete?(path)
  regular_file?(path) || regular_file?(path + ".missing")

-> publish_optional_file(source, cached)
  marker = cached + ".missing"
  if regular_file?(source)
    atomic_copy(source, cached)
    sh_ok("rm -f " + shq(marker))
  else
    tmp = marker + "." + PID + ".tmp"
    write_file(tmp, "missing\n")
    sh_ok("rm -f " + shq(cached) + " && mv -f " + shq(tmp) + " " + shq(marker))

-> restore_optional_file(cached, destination)
  if regular_file?(cached)
    atomic_copy(cached, destination)
  else
    sh_ok("rm -f " + shq(destination))

-> resolve_executable(command)
  if str_has?(command, "/")
    return command
  path_env = env("PATH")
  if path_env == nil
    return command
  dirs = path_env.split(":")
  i = 0
  while i < dirs.size
    candidate = dirs[i] + "/" + command
    if executable?(candidate)
      return candidate
    i = i + 1
  command

-> sibling_tool(command, tool)
  resolved = resolve_executable(command)
  slash = last_slash(resolved)
  if slash < 0
    return nil
  candidate = resolved.slice(0, slash) + "/" + tool
  if executable?(candidate)
    return candidate
  nil

-> last_slash(s)
  i = s.size - 1
  while i >= 0
    if s.slice(i, 1) == "/"
      return i
    i = i - 1
  -1

-> dirname_of(path)
  slash = last_slash(path)
  if slash < 0
    return "."
  if slash == 0
    return "/"
  path.slice(0, slash)

-> basename_of(path)
  slash = last_slash(path)
  path.slice(slash + 1, path.size - slash - 1)

# "path:size:mtime_ns" identity for a tool binary (build.rb tool_identity).
-> tool_identity(command)
  resolved = resolve_executable(command)
  size = file_size(resolved)
  mtime = file_mtime_ns(resolved)
  if size == nil || mtime == nil
    return resolved
  resolved + ":" + size.to_s + ":" + mtime.to_s

-> env_or_empty(name)
  v = env(name)
  if v == nil
    return ""
  v

-> split_ws(s)
  parts = s.split(" ")
  out = []
  i = 0
  while i < parts.size
    p = parts[i].strip
    if p != ""
      out.push(p)
    i = i + 1
  out

-> array_contains?(arr, value)
  i = 0
  while i < arr.size
    if arr[i] == value
      return true
    i = i + 1
  false

-> uniq_strings(arr)
  out = []
  i = 0
  while i < arr.size
    if !array_contains?(out, arr[i])
      out.push(arr[i])
    i = i + 1
  out

-> join_tab(arr)
  arr.join("\t")

-> ms(millis)
  millis.to_s + "ms"

-> rj(s, w)
  out = "" + s
  while out.size < w
    out = " " + out
  out

-> aligned_ms(millis)
  rj(ms(millis), 6)

-> project_relative_path(path)
  prefix = ROOT + "/"
  if path.starts_with?(prefix)
    return path.slice(prefix.size, path.size - prefix.size)
  path

# Env pair lists ride as parallel arrays; construction order is fixed, so
# the joined identity string is deterministic without sorting.
-> env_prefix(keys, vals)
  out = ""
  i = 0
  while i < keys.size
    out = out + keys[i] + "=" + shq(vals[i]) + " "
    i = i + 1
  out

-> env_kv_join(keys, vals)
  parts = []
  i = 0
  while i < keys.size
    parts.push(keys[i] + "=" + vals[i])
    i = i + 1
  join_tab(parts)

# ── Color / output ──────────────────────────────────────────────

-> color_on?
  if env("NO_COLOR") != nil
    return false
  if env("CLICOLOR_FORCE") != nil
    return true
  env("CI") == nil

PID = pid_string()
USE_COLOR = color_on?()
BOLD = USE_COLOR ? "\e[1m" : ""
DIM = USE_COLOR ? "\e[2m" : ""
GREEN = USE_COLOR ? "\e[32m" : ""
RED = USE_COLOR ? "\e[31m" : ""
BRIGHT_RED = USE_COLOR ? "\e[91m" : ""
RESET = USE_COLOR ? "\e[0m" : ""

# ── build_flags port (CPU resolution + ~/.tungsten/config) ─────

-> cpu_alias(value)
  if value == "v1"
    return "x86-64-v1"
  if value == "v2"
    return "x86-64-v2"
  if value == "v3"
    return "x86-64-v3"
  if value == "v4"
    return "x86-64-v4"
  value

-> valid_cpu_char?(c, first)
  if c >= "a" && c <= "z"
    return true
  if c >= "0" && c <= "9"
    return true
  if first
    return false
  c == "_" || c == "." || c == "+" || c == "-"

# Returns the normalized name, or nil on an invalid name (caller dies).
-> normalize_cpu(cpu)
  value = cpu.strip.downcase
  value = cpu_alias(value)
  if value == ""
    return nil
  i = 0
  while i < value.size
    if !valid_cpu_char?(value.slice(i, 1), i == 0)
      return nil
    i = i + 1
  value

-> strip_config_comment(line)
  # strip trailing "  # ..." / "  ; ..." comments
  i = 0
  while i < line.size
    c = line.slice(i, 1)
    if (c == "#" || c == ";") && i > 0
      prev = line.slice(i - 1, 1)
      if prev == " " || prev == "\t"
        return line.slice(0, i)
    i = i + 1
  line

-> configured_value(key)
  path = env_or_empty("TUNGSTEN_CONFIG")
  if path == ""
    home = env_or_empty("HOME")
    path = home + "/.tungsten/config"
  text = read_file(path)
  if text == nil
    return nil
  section = ""
  lines = text.split("\n")
  i = 0
  while i < lines.size
    line = strip_config_comment(lines[i]).strip
    if line != "" && !line.starts_with?("#") && !line.starts_with?(";")
      if line.starts_with?("[") && line.ends_with?("]")
        section = line.slice(1, line.size - 2).strip
      elsif section == "build" && line.starts_with?(key)
        rest = line.slice(key.size, line.size - key.size).strip
        if rest.starts_with?("=")
          value = rest.slice(1, rest.size - 1).strip
          if value.size >= 2
            f = value.slice(0, 1)
            l = value.slice(value.size - 1, 1)
            if (f == "\"" && l == "\"") || (f == "'" && l == "'")
              value = value.slice(1, value.size - 2)
          return value
    i = i + 1
  nil

-> configured_cpu
  from_env = env_or_empty("TUNGSTEN_CPU").strip
  if from_env != ""
    return normalize_cpu(from_env)
  value = configured_value("cpu")
  if value == nil
    return nil
  normalize_cpu(value)

-> host_is_x86?
  m = capture("uname -m").strip
  m == "x86_64" || m == "amd64" || m == "i386" || m == "i486" || m == "i586" || m == "i686"

-> x86_target?(target)
  if target == ""
    return host_is_x86?()
  target.starts_with?("x86_64") || target.starts_with?("amd64")

-> march(cpu, target)
  out = []
  if cpu.starts_with?("x86-64-v") && cpu.size == 9
    out.push("-march=" + cpu)
    out.push("-mtune=generic")
  elsif cpu == "native" && x86_target?(target)
    out.push("-march=native")
    out.push("-mtune=native")
  else
    out.push("-mcpu=" + cpu)
  out

# ── argv parsing (mirrors build.rb order) ───────────────────────

-> die(msg)
  eputs(msg)
  exit(1)

args = argv()

# --compiler-dir NAME (space form only), else TUNGSTEN_COMPILER, else "compiler"
compiler_dir_name = env_or_empty("TUNGSTEN_COMPILER")
if compiler_dir_name == ""
  compiler_dir_name = "compiler"
filtered = []
i = 0
while i < args.size
  if args[i] == "--compiler-dir"
    if i + 1 >= args.size
      die("--compiler-dir requires a value")
    compiler_dir_name = args[i + 1]
    i = i + 2
  else
    filtered.push(args[i])
    i = i + 1
args = filtered

TUNGSTEN_W = ROOT + "/" + compiler_dir_name + "/tungsten.w"

if array_contains?(args, "--help") || array_contains?(args, "-h")
  << "Usage: tungsten build \[options]"
  << "       tungsten install \[options]   (equivalent to `tungsten build --install`)"
  << ""
  << "Bootstrap the self-hosted Tungsten compiler and (on --release) build bit entry points."
  << "Default bootstrap: implementations/c (the C bytecode VM)."
  << "In a Tungsten checkout (this one or another clone/worktree), bootstrap that checkout's compiler."
  << "Anywhere else, build the nearest project or bit (its Bitfile): executables into bin/, and on macOS"
  << "each `app` line as bin/<Name>.app (Info.plist, icon, the executable in Contents/MacOS)."
  << "  --which   Print what would be built (self, checkout, bit or none) and the folder, then exit"
  << "Executable profile: \"release\" selects an optimized default; --debug overrides it. debug: true keeps it and adds --debug."
  << ""
  << "Options:"
  << "  -1          Build only the stage-1 compiler (never installed)"
  << "  -2          Reuse the existing stage-1 binary and build stage 2"
  << "  --force     Ignore cached stage binaries and rebuild"
  << "  --pgo       Build the compiler with profile-guided optimization"
  << "  --strict    Fail (exit 1, install nothing) when stage 1 and stage 2 emit different LLVM IR."
  << "              Implied when CI is set and by --install, --pgo, --target, and --portable."
  << "  --no-bits   Skip compiling bit entry points on --release builds"
  << "  --release   -O3, full LTO, no dev checks, reduced runtime metadata, and build bits"
  << "  --install   Build (--release + bits), tick VERSION.local, and install to TUNGSTEN_HOME"
  << "  --debug     Include debug symbols, safety checks, and runtime metadata"
  << "  --no-debug  Omit debug symbols and development checks (release default)"
  << "  --cpu CPU   Target CPU (v1/v2/v3/v4/native aliases accepted; default: \[build] cpu or native)"
  << "  --native    Shorthand for --cpu native (default for host builds; overrides \[build] cpu)"
  << "  --target T  Build for target triple T (overrides default native CPU; combine with --cpu)"
  << "  --portable  Build x86-64-v2 and x86-64-v3 release artifacts"
  << "  --fast      Enable fast, non-IEEE floating-point optimization"
  << "  -h, --help  Show this help"
  << ""
  << "Developer options (bootstrap maintainers; not needed day-to-day):"
  << "  -0          Build only the Spinel stage-0 compiler (implies --spinel)"
  << "  --spinel    Bootstrap stage 1 via Spinel stage-0 instead of the C VM"
  << "  --ruby      Bootstrap stage 1 via the Ruby interpreter"
  << "              (or set TUNGSTEN_BOOTSTRAP=ruby|spinel)"
  exit(0)

# ── Preflight (port of Tungsten::Doctor.build_preflight) ────────

# The C compiler for everything this build compiles and links: the runtime,
# the stage compilers and the programs they build (it is handed down as
# TUNGSTEN_CC). TUNGSTEN_CC or ~/.tungsten/config's [build] cc when given,
# else the rule every program link uses (host_c_compiler in
# compiler/lib/target.w), as bin/commands/toolchain.sh implements it.
-> preflight_cc
  cc = env_or_empty("TUNGSTEN_CC").strip
  if cc != ""
    return cc
  from_config = configured_value("cc")
  if from_config != nil && from_config != ""
    return from_config
  if BUILD_CC_MEMO[:cc] == nil
    chosen = capture("bash " + shq(ROOT + "/bin/commands/toolchain.sh") + " cc 2>/dev/null").strip
    BUILD_CC_MEMO[:cc] = chosen == "" ? "clang" : chosen
  BUILD_CC_MEMO[:cc]

-> pgo_profdata_tool
  cc = preflight_cc()

  # Ask the selected compiler first. This is important on macOS, where PATH
  # can select Homebrew Clang while `xcrun` selects Apple's llvm-profdata;
  # their raw-profile formats need not be compatible.
  reported = capture(shq(cc) + " --print-prog-name=llvm-profdata 2>/dev/null").strip
  if reported != ""
    resolved = resolve_executable(reported)
    if executable?(resolved)
      return resolved

  sibling = sibling_tool(cc, "llvm-profdata")
  if sibling != nil
    return sibling

  fallback = resolve_executable("llvm-profdata")
  if executable?(fallback)
    return fallback

  if IS_DARWIN
    xcrun = capture("xcrun -f llvm-profdata 2>/dev/null").strip
    if xcrun != "" && executable?(xcrun)
      return xcrun

  "llvm-profdata"

-> tool_on_path?(name)
  if executable?(name)
    return true
  sh_ok("command -v " + shq(name) + " > /dev/null 2>&1")

-> linker_ok?(cc)
  out = "/tmp/tungsten-lld-check-" + PID
  ok = sh_ok("printf 'int main(void){return 0;}' | " + shq(cc) + " -fuse-ld=lld -x c - -o " + shq(out) + " > /dev/null 2>&1")
  sh_ok("rm -f " + shq(out))
  ok

-> header_ok?(name, cflags, cc)
  sh_ok("printf '#include <" + name + ">\\n' | " + shq(cc) + " " + cflags + " -E -x c - > /dev/null 2>&1")

-> cpu_supported?(cpu, cc)
  flags = march(cpu, "")
  out = "/tmp/tungsten-cpu-check-" + PID + ".o"
  ok = sh_ok("printf 'int main(void){return 0;}\\n' | " + shq(cc) + " " + flags.join(" ") + " -x c - -c -o " + shq(out) + " > /dev/null 2>&1")
  sh_ok("rm -f " + shq(out))
  ok

-> zstd_probe_cflags
  out = capture("pkg-config --cflags libzstd 2>/dev/null").strip
  if out != ""
    return out
  prefix = build_homebrew_prefix("")
  if prefix != "" && regular_file?(prefix + "/include/zstd.h")
    return "-I" + prefix + "/include"
  ""

os_name = capture("uname -s").strip
IS_DARWIN = os_name == "Darwin"
IS_LINUX = os_name == "Linux"
PLATFORM = capture("uname -sm").strip

preflight_missing_names = []
preflight_missing_hints = []
pf_cc = preflight_cc()
if !tool_on_path?(pf_cc)
  preflight_missing_names.push("clang")
  preflight_missing_hints.push(IS_LINUX ? "sudo apt-get install clang-22 lld-22" : "brew install llvm")
else
  pf_cpu = configured_cpu()
  if pf_cpu == nil
    pf_cpu = "native"
  if !cpu_supported?(pf_cpu, pf_cc)
    preflight_missing_names.push("configured CPU " + pf_cpu)
    preflight_missing_hints.push(IS_LINUX ? "install LLVM/Clang 22+ or choose a supported \[build] cpu" : "brew install llvm; set \[build] cc to $(brew --prefix llvm)/bin/clang")
if !tool_on_path?("make")
  preflight_missing_names.push("make")
  preflight_missing_hints.push(IS_LINUX ? "sudo apt-get install build-essential" : "xcode-select --install")
# lld links ELF: every Linux program, and a macOS host's --target build for
# a Linux triple. A native macOS link uses the system linker (ld64), so lld
# is not required there.
pf_target = nil
pi = 0
while pi < args.size
  if args[pi] == "--target" && pi + 1 < args.size
    pf_target = args[pi + 1]
  elsif args[pi].starts_with?("--target=")
    pf_target = args[pi].slice(9, args[pi].size - 9)
  pi = pi + 1
pf_needs_lld = IS_LINUX || (pf_target != nil && pf_target.index("apple") == nil && pf_target.index("darwin") == nil)
if pf_needs_lld && !linker_ok?(pf_cc)
  preflight_missing_names.push("lld (clang -fuse-ld=lld)")
  preflight_missing_hints.push(IS_LINUX ? "sudo apt-get install lld-22" : "brew install lld")

if preflight_missing_names.size > 0
  eputs(BOLD + BRIGHT_RED + "✗ Cannot build — missing required tool(s):" + RESET)
  i = 0
  while i < preflight_missing_names.size
    eputs("  " + BRIGHT_RED + preflight_missing_names[i] + RESET + " — install with:")
    eputs("    " + DIM + preflight_missing_hints[i] + RESET)
    i = i + 1
  eputs("")
  eputs("Then re-run " + BOLD + "bin/tungsten build" + RESET + ". Full check: " + BOLD + "bin/tungsten doctor" + RESET + ".")
  exit(1)

# Every compiler this build runs uses the same store, however it was named.
ccall("w_setenv", "TUNGSTEN_BUILD_STORE", BUILD_STORE_DIR)

# ── Mode flags ──────────────────────────────────────────────────

if array_contains?(args, "--ruby-bootstrap")
  eputs("--ruby-bootstrap has been renamed to --ruby")
  exit(1)

ruby_bootstrap_requested = array_contains?(args, "--ruby") || env_or_empty("TUNGSTEN_BOOTSTRAP") == "ruby"
spinel_requested = array_contains?(args, "--spinel") || env_or_empty("TUNGSTEN_BOOTSTRAP") == "spinel"
stage0_only = array_contains?(args, "-0")
stage1_only = array_contains?(args, "-1")
stage2_only = array_contains?(args, "-2")
pgo_build = array_contains?(args, "--pgo")
force_build = array_contains?(args, "--force")
skip_bits_requested = array_contains?(args, "--no-bits")
install_requested = array_contains?(args, "--install")
strict_requested = array_contains?(args, "--strict")

# -0 (Spinel stage0) only makes sense in Spinel mode. Auto-promote.
if stage0_only
  spinel_requested = true

spinel_available = executable?(SPINEL_BIN) && regular_file?(SPINEL_RUNTIME)

if ruby_bootstrap_requested && spinel_requested
  eputs("--ruby and --spinel are mutually exclusive — using --spinel")
  ruby_bootstrap_requested = false

if spinel_requested && !spinel_available
  eputs("Spinel not found at " + SPINEL_BIN + " — `--spinel` requested but unavailable. Run `rake deps` to install Spinel.")
  exit(1)

use_spinel_bootstrap = spinel_requested
use_c_bootstrap = !ruby_bootstrap_requested && !spinel_requested

sh_ok("bash " + shq(ROOT + "/bin/commands/cache_gc.sh") + " " + shq(BUILD_STORE_DIR))
# Checkouts from before the store moved to TUNGSTEN_HOME/cache still write their
# compile cache to TUNGSTEN_HOME/build/compile, which the store sweep never
# reached; sweep it too (same age rule, its own size cap). Nothing else under
# TUNGSTEN_HOME/build is touched: compiler-images and the build profile live there.
LEGACY_COMPILE_DIR = File.expand_path((env_or_empty("TUNGSTEN_HOME").strip == "" ? env_or_empty("HOME").strip + "/.tungsten" : env_or_empty("TUNGSTEN_HOME").strip) + "/build/compile")
if file_directory?(LEGACY_COMPILE_DIR) && LEGACY_COMPILE_DIR != File.expand_path(BUILD_STORE_DIR + "/compile")
  sh_ok("TUNGSTEN_CACHE_MAX_SIZE_MB=" + shq(env_or_empty("TUNGSTEN_LEGACY_CACHE_MAX_SIZE_MB").strip == "" ? "5000" : env_or_empty("TUNGSTEN_LEGACY_CACHE_MAX_SIZE_MB").strip) + " bash " + shq(ROOT + "/bin/commands/cache_gc.sh") + " " + shq(LEGACY_COMPILE_DIR))
make_dirs(STAGE_STORE_DIR)
make_dirs(COMPILER_STORE_DIR)
make_dirs(BIT_STORE_DIR)
make_dirs(CHECKOUT_STATE_DIR)

# Per-invocation scratch root (PID-scoped: concurrent builds must not
# clobber each other's in-flight stage output or emitted .ll).
build_scratch_dir = "/tmp/tungsten-build-" + PID
sh_ok("rm -rf " + shq(build_scratch_dir))
make_dirs(build_scratch_dir)
BUILD_SCRATCH_DIR = build_scratch_dir

# ── Value flags + validations ───────────────────────────────────

-> take_value_flag(arg_list, name)
  # returns [value_or_nil, remaining_args]; supports --name X and --name=X
  out = []
  value = nil
  prefix = name + "="
  i = 0
  while i < arg_list.size
    a = arg_list[i]
    if value == nil && a.starts_with?(prefix)
      value = a.slice(prefix.size, a.size - prefix.size)
      i = i + 1
    elsif value == nil && a == name
      if i + 1 >= arg_list.size
        eputs(name + " requires a value")
        exit(1)
      value = arg_list[i + 1]
      i = i + 2
    else
      out.push(a)
      i = i + 1
  r = []
  r.push(value)
  r.push(out)
  r

release_mode = array_contains?(args, "--release")
full_lto_requested = array_contains?(args, "--full-lto")
native_mode = array_contains?(args, "--native")
portable_mode = array_contains?(args, "--portable")
debug_requested = array_contains?(args, "--debug")
no_debug_requested = array_contains?(args, "--no-debug")
tv = take_value_flag(args, "--cpu")
cpu_name = tv[0]
args = tv[1]
tv = take_value_flag(args, "--target")
target_triple_opt = tv[0]
args = tv[1]
tv = take_value_flag(args, "--sysroot")
target_sysroot_opt = tv[0]
args = tv[1]
fast_mode = array_contains?(args, "--fast") || array_contains?(args, "-fast")
cinder_requested = array_contains?(args, "--cinder")
clang_requested = array_contains?(args, "--clang")

target_triple = target_triple_opt == nil ? "" : target_triple_opt
target_sysroot = target_sysroot_opt == nil ? "" : target_sysroot_opt

if cinder_requested && clang_requested
  eputs("--cinder and --clang are mutually exclusive")
  exit(1)

if debug_requested && no_debug_requested
  eputs("--debug and --no-debug are mutually exclusive")
  exit(1)
if portable_mode && (native_mode || cpu_name != nil)
  eputs("--portable selects the x86-64-v2/v3 release set and cannot be combined with --native or --cpu")
  exit(1)
if target_triple != "" && native_mode
  eputs("--target cannot be combined with --native; name a target CPU with --cpu")
  exit(1)
if target_sysroot != "" && target_triple == ""
  eputs("--sysroot requires --target")
  exit(1)
if stage0_only && (portable_mode || target_triple != "")
  eputs("-0 cannot emit release artifacts; build at least stage 1")
  exit(1)

if install_requested
  if debug_requested
    eputs("--install requires an optimized release build and cannot be combined with --debug")
    exit(1)
  if skip_bits_requested
    eputs("--install requires building bit entry points and cannot be combined with --no-bits")
    exit(1)
  if stage0_only || stage1_only || stage2_only
    eputs("--install requires a full stage-1/stage-2 verified build")
    exit(1)
  if portable_mode || target_triple != ""
    eputs("--install installs a host-native compiler and cannot be combined with --portable or --target")
    exit(1)
  if cpu_name != nil && normalize_cpu(cpu_name) != "native" && normalize_cpu(cpu_name) != configured_cpu()
    eputs("--install requires a host-native CPU (cannot be combined with --cpu " + cpu_name + ")")
    exit(1)
  release_mode = true

debug_enabled = debug_requested || (!no_debug_requested && !release_mode && !portable_mode)
lto_flag = full_lto_requested ? "-flto=full" : "-flto=thin"

# Stage identity (stage 1 .ll == stage 2 .ll) proves the compiler reproduces
# itself. A plain local build only warns on a mismatch and still installs
# stage 2: a developer in the middle of a two-step bootstrap change needs a
# compiler to take the second step with. Every build whose result leaves this
# checkout, or that nobody is reading, fails instead: an automated run (CI
# set to anything but empty, 0 or false), --strict, --install, --pgo, and the
# release artifacts of --target / --portable.
strict_identity_reason = ""
ci_value = env_or_empty("CI").strip.downcase
if strict_requested
  strict_identity_reason = "--strict"
elsif ci_value != "" && ci_value != "0" && ci_value != "false"
  strict_identity_reason = "CI is set"
elsif install_requested
  strict_identity_reason = "--install"
elsif pgo_build
  strict_identity_reason = "--pgo"
elsif portable_mode || target_triple != ""
  strict_identity_reason = "a release artifact build"
strict_identity = strict_identity_reason != ""

# Called when the two stages' .ll differ (or one is missing). Returns only on
# the lenient local path.
-> stage_identity_mismatch(stage1_ll, stage2_ll)
  eputs("    " + RED + (strict_identity ? "ERROR" : "WARNING") + RESET + " stage 1 and stage 2 .ll differ!")
  if regular_file?(stage1_ll) && regular_file?(stage2_ll)
    eputs("    " + DIM + "stage 1 .ll: " + file_sha(stage1_ll) + "  " + stage1_ll + RESET)
    eputs("    " + DIM + "stage 2 .ll: " + file_sha(stage2_ll) + "  " + stage2_ll + RESET)
  else
    eputs("    " + DIM + "missing emitted .ll for one or both stages (a cached stage that kept no .ll: rebuild with --force)" + RESET)
  if strict_identity
    eputs("    " + DIM + "stage 2 was not installed: a mismatch is fatal here (" + strict_identity_reason + ")" + RESET)
    exit(1)
  eputs("    " + DIM + "installing stage 2 anyway (local build); CI, --strict, --install, --pgo and release artifacts fail here" + RESET)

# Host CPU always resolves for the host stages; when --target is set, an
# explicit --cpu belongs to that target instead of overriding the host.
explicit_cpu = nil
target_cpu_name = nil
if cpu_name != nil
  normalized_cpu = normalize_cpu(cpu_name)
  if normalized_cpu == nil
    die("invalid CPU name: " + cpu_name)
  if target_triple == ""
    explicit_cpu = normalized_cpu
  else
    target_cpu_name = normalized_cpu
if target_triple == "" && native_mode
  if explicit_cpu != nil && explicit_cpu != "native"
    die("--native conflicts with --cpu " + explicit_cpu)
  explicit_cpu = "native"
host_cpu_name = explicit_cpu
if host_cpu_name == nil
  host_cpu_name = configured_cpu()
if host_cpu_name == nil
  host_cpu_name = "native"

march_flags = march(host_cpu_name, "")

# Hand the resolved target to every bootstrap host (the stage-0 C VM
# cannot setenv itself; compiler IR must match the runtime objects).
ccall("w_setenv", "TUNGSTEN_MARCH_ARGS", march_flags.join(" "))

stage_flags = []
if release_mode
  stage_flags.push("--release")
stage_flags.push("--cpu")
stage_flags.push(host_cpu_name)
stage_flags.push(debug_enabled ? "--debug" : "--no-debug")
if fast_mode
  stage_flags.push("--fast")

program_flags = []
if release_mode
  program_flags.push("--release")
program_flags.push("--cpu")
program_flags.push(host_cpu_name)
program_flags.push(debug_enabled ? "--debug" : "--no-debug")
if fast_mode
  program_flags.push("--fast")

-> flags_to_cmd(flags)
  out = ""
  i = 0
  while i < flags.size
    out = out + " " + shq(flags[i])
    i = i + 1
  out

STAGE_FLAGS_CMD = flags_to_cmd(stage_flags)
PROGRAM_FLAGS_CMD = flags_to_cmd(program_flags)

# A fresh-clone bootstrap has already paid for the host runtime, C VM, and
# canonical stage-1 compiler before it can compile this orchestrator. Carry
# those immutable artifacts across the exec boundary so the full build starts
# at stage 2 instead of rebuilding the same three phases. The handoff is
# private to one bootstrap invocation and is accepted only when its profile
# exactly matches this build's resolved host profile.
handoff_path = env_or_empty("TUNGSTEN_BOOTSTRAP_HANDOFF")
handoff_runtime = ""
handoff_stage0 = ""
handoff_stage1 = ""
handoff_stage1_ll = ""
handoff_stage1_sidemap = ""
handoff_profile = host_cpu_name + "|" + (release_mode ? "1" : "0") + "|" + (debug_enabled ? "1" : "0") + "|" + (fast_mode ? "1" : "0") + "|" + (portable_mode ? "1" : "0") + "|" + target_triple
if handoff_path != ""
  if !handoff_path.starts_with?("/")
    handoff_path = ROOT + "/" + handoff_path
  handoff_text = read_file(handoff_path)
  if handoff_text != nil
    handoff_lines = handoff_text.split("\n")
    if handoff_lines.size >= 7 && handoff_lines[0] == "tungsten-bootstrap-handoff-v1" && handoff_lines[1] == handoff_profile
      handoff_stage0 = handoff_lines[2]
      handoff_runtime = handoff_lines[3]
      handoff_stage1 = handoff_lines[4]
      handoff_stage1_ll = handoff_lines[5]
      if handoff_lines[6] != "-"
        handoff_stage1_sidemap = handoff_lines[6]
    else
      eputs(DIM + "ignoring incompatible bootstrap handoff" + RESET)

# ── Toolchain identity material ─────────────────────────────────

-> ambient_toolchain_identity
  keys = []
  keys.push("SDKROOT")
  keys.push("MACOSX_DEPLOYMENT_TARGET")
  keys.push("CPATH")
  keys.push("C_INCLUDE_PATH")
  keys.push("CPLUS_INCLUDE_PATH")
  keys.push("LIBRARY_PATH")
  keys.push("PKG_CONFIG_PATH")
  keys.push("PKG_CONFIG_LIBDIR")
  parts = []
  i = 0
  while i < keys.size
    parts.push(keys[i] + "=" + env_or_empty(keys[i]))
    i = i + 1
  join_tab(parts)

AMBIENT_TOOLCHAIN = ambient_toolchain_identity()

# TLS=1 / TUNGSTEN_TLS=1 asks for TLS in the programs a compiler builds. The
# toolchain itself (the stage compilers, their images, the bits) is built on
# a runtime without TLS, and a TLS=1 link refuses such a runtime, so the
# switch is taken out of this build's environment, and said so: nothing built
# here is quietly given the stub in a TLS build's name.
if env("TLS") != nil || env("TUNGSTEN_TLS") != nil
  eputs("tungsten build: TLS=1 is not applied to the toolchain's own build: the compiler and the bits are built without TLS (the programs they compile with TLS=1 get it)")
  ccall("w_unsetenv", "TLS")
  ccall("w_unsetenv", "TUNGSTEN_TLS")

# The compiler switches this build inherited from its environment
# (TUNGSTEN_FREE=0, TUNGSTEN_DEFINES, the cache and BIGINT toggles, ...: see
# tungsten_tuning_environment in bin/commands/store.sh, the one list both this
# driver and bootstrap.sh use). They change what the stages, images and bits
# contain, so they are part of every key in the shared store. Empty in a
# plain environment, and then it adds nothing to a key.
TUNING_ENV = capture("bash " + shq(STORE_SH) + " tuning-environment 2>/dev/null").strip
TUNING_KEY = TUNING_ENV == "" ? "" : "\ntuning-environment\n" + TUNING_ENV

# ── System-dep probes with a marker-fingerprint cache ───────────
# (port of cached_system_deps: one text file per probe in the store's
# stages/, line 1 = fingerprint, remaining lines = the cached value; the
# probes describe the host, so every checkout shares them)

-> marker_fingerprint(marker_paths)
  common = []
  brew = build_homebrew_prefix("")
  if brew != ""
    common.push(brew + "/include")
    common.push(brew + "/lib")
    common.push(brew + "/lib/pkgconfig")
  common.push("/usr/local/include")
  common.push("/usr/local/lib")
  common.push("/usr/local/lib/pkgconfig")
  common.push("/usr/local/share/pkgconfig")
  common.push("/usr/include")
  common.push("/usr/include/zstd.h")
  common.push("/usr/lib")
  common.push("/usr/lib/pkgconfig")
  common.push("/usr/share/pkgconfig")
  extra = capture("ls -d /usr/lib/*/pkgconfig /usr/lib/*/pkgconfig/*.pc 2>/dev/null").split("\n")
  i = 0
  while i < extra.size
    if extra[i].strip != ""
      common.push(extra[i].strip)
    i = i + 1
  all = uniq_strings(marker_paths + common)
  parts = []
  i = 0
  while i < all.size
    p = all[i]
    m = file_mtime_ns(p)
    if m == nil
      parts.push(p + ":missing")
    else
      parts.push(p + ":" + m.to_s)
    i = i + 1
  probe_env = "PATH=" + env_or_empty("PATH") + "|PKG_CONFIG_PATH=" + env_or_empty("PKG_CONFIG_PATH") + "|PKG_CONFIG_LIBDIR=" + env_or_empty("PKG_CONFIG_LIBDIR") + "|HOMEBREW_PREFIX=" + env_or_empty("HOMEBREW_PREFIX")
  Digest.sha256(parts.join("|") + "\n" + probe_env + "\n" + tool_identity("pkg-config") + "\n" + tool_identity("brew"))

-> cached_probe_read(name, fingerprint)
  path = STAGE_STORE_DIR + "/system-deps-" + name + ".txt"
  text = read_file(path)
  if text == nil
    return nil
  lines = text.split("\n")
  if lines.size < 1 || lines[0] != fingerprint
    return nil
  out = []
  i = 1
  while i < lines.size
    out.push(lines[i])
    i = i + 1
  out

-> cached_probe_write(name, fingerprint, value_lines)
  path = STAGE_STORE_DIR + "/system-deps-" + name + ".txt"
  atomic_write(fingerprint + "\n" + value_lines.join("\n") + "\n", path)

-> probe_zstd
  markers = []
  brew = build_homebrew_prefix("")
  if brew != ""
    markers.push(brew + "/include/zstd.h")
    markers.push(brew + "/lib/libzstd.dylib")
    markers.push(brew + "/lib/libzstd.a")
  fp = marker_fingerprint(markers)
  cached = cached_probe_read("zstd", fp)
  if cached != nil && cached.size >= 2
    return cached
  cflags = split_ws(capture("pkg-config --cflags libzstd 2>/dev/null"))
  libs = split_ws(capture("pkg-config --libs libzstd 2>/dev/null"))
  if cflags.size == 0 && brew != "" && regular_file?(brew + "/include/zstd.h")
    cflags = []
    cflags.push("-I" + brew + "/include")
  if libs.size == 0
    if brew != "" && (regular_file?(brew + "/lib/libzstd.dylib") || regular_file?(brew + "/lib/libzstd.a"))
      libs = []
      libs.push("-L" + brew + "/lib")
      libs.push("-lzstd")
    elsif cflags.size > 0
      libs = []
      libs.push("-lzstd")
  # Linux: zstd on default paths needs only -lzstd at link.
  if libs.size == 0 && IS_LINUX
    if regular_file?("/usr/include/zstd.h") || capture("ls /usr/lib/*/libzstd.so* 2>/dev/null").strip != ""
      libs = []
      libs.push("-lzstd")
  value = []
  value.push(cflags.join(" "))
  value.push(libs.join(" "))
  cached_probe_write("zstd", fp, value)
  value

# The OpenSSL prefix of a TLS=1 build ("" when there is none). One rule decides
# it: the compiler's `openssl_lookup` (compiler/lib/driver/ir.w), which
# bin/commands/toolchain.sh implements for everything outside the compiler.
# Not cached: the answer follows the environment (TUNGSTEN_TLS_PREFIX).
-> probe_openssl_prefix
  capture("bash " + shq(ROOT + "/bin/commands/toolchain.sh") + " openssl prefix 2>/dev/null").strip

# ── System install helpers (tungsten install / build --install) ─

# How this checkout's bin/tungsten-compiler was built. Per checkout, not in
# the store: two checkouts can install the same compiler from different
# commits, with or without their bits.
BUILD_PROFILE_PATH = CHECKOUT_STATE_DIR + "/compiler-build.profile"

# Local installs are numbered in VERSION.local (gitignored): <today> for the first
# install of the day, then <today>.1, <today>.2, … VERSION itself names a managed
# release (set by hand and tagged with `tungsten release`) and is never written here.
-> version_day_revision(ver_raw, today)
  if ver_raw == nil
    return -1
  ver = ver_raw.strip
  if ver == today
    return 0
  prefix = today + "."
  if !ver.starts_with?(prefix)
    return -1
  suffix = ver.slice(prefix.size, ver.size - prefix.size).strip
  if suffix == ""
    return -1
  i = 0
  while i < suffix.size
    c = suffix.slice(i, 1)
    if c < "0" || c > "9"
      return -1
    i = i + 1
  suffix.to_i

-> next_release_version(root_ver, home_ver, today)
  rev_root = version_day_revision(root_ver, today)
  rev_home = version_day_revision(home_ver, today)
  max_rev = rev_root > rev_home ? rev_root : rev_home
  if max_rev < 0
    return today
  today + "." + (max_rev + 1).to_s

-> profile_field(text, key)
  if text == nil
    return ""
  prefix = key + "="
  lines = text.split("\n")
  i = 0
  while i < lines.size
    line = lines[i].strip
    if line.starts_with?(prefix)
      return line.slice(prefix.size, line.size - prefix.size)
    i = i + 1
  ""

-> verify_last_build_installable
  if !executable?(COMPILER_BIN)
    eputs(RED + "tungsten install: no compiler at " + COMPILER_BIN + " — run `bin/tungsten build --release` or `bin/tungsten install`" + RESET)
    exit(1)
  profile_text = read_file(BUILD_PROFILE_PATH)
  if profile_text == nil
    eputs(RED + "tungsten install: no build profile for " + COMPILER_BIN + " — run `bin/tungsten build --release` first, or `bin/tungsten install`" + RESET)
    exit(1)
  recorded_sha = profile_field(profile_text, "compiler_sha256")
  installable = profile_field(profile_text, "installable")
  verified = profile_field(profile_text, "verified")
  if recorded_sha != file_sha(COMPILER_BIN)
    eputs(RED + "tungsten install: " + COMPILER_BIN + " does not match the last recorded build — run `bin/tungsten build --release` first, or `bin/tungsten install`" + RESET)
    exit(1)
  if verified != "1"
    eputs(RED + "tungsten install: last compiler build failed stage 1 == stage 2 verification and cannot be installed" + RESET)
    exit(1)
  if installable != "1"
    failed_bits = profile_field(profile_text, "bits_failed")
    if failed_bits != ""
      eputs(RED + "tungsten install: last build at " + COMPILER_BIN + " cannot be installed: " + failed_bits.split(",").join(", ") + " failed to build — fix that, then run `bin/tungsten build --release --install`" + RESET)
      exit(1)
    eputs(RED + "tungsten install: last build at " + COMPILER_BIN + " is a dev build (not --release with bits) — run `bin/tungsten build --release` first, or `bin/tungsten install`" + RESET)
    exit(1)
  true

-> install_to_system_location
  verify_last_build_installable()
  home_dir = env_or_empty("HOME").strip
  if home_dir == ""
    home_dir = ROOT
  tungsten_home = env_or_empty("TUNGSTEN_HOME").strip
  if tungsten_home == ""
    tungsten_home = home_dir + "/.tungsten"
  tungsten_bin = env_or_empty("TUNGSTEN_BIN").strip
  if tungsten_bin == ""
    tungsten_bin = home_dir + "/.local/bin"

  # VERSION (the managed release) is left alone; the local install number goes to
  # VERSION.local (gitignored), continuing from the checkout's and the home's.
  today = capture("date +%Y.%m.%d").strip
  release_ver = read_file(ROOT + "/VERSION")
  release_ver = release_ver == nil ? "dev" : release_ver.strip
  home_local = read_file(tungsten_home + "/VERSION.local")
  home_local = read_file(tungsten_home + "/VERSION") if home_local == nil
  new_version = next_release_version(read_file(ROOT + "/VERSION.local"), home_local, today)
  if !atomic_write(new_version + "\n", ROOT + "/VERSION.local")
    die("tungsten install: failed to update " + ROOT + "/VERSION.local")

  wc_src = ROOT + "/bin/tungsten.w"
  wc_out = ROOT + "/bin/tungsten.wc"
  if regular_file?(wc_src)
    wc_cmd = "cd " + shq(ROOT) + " && BIT_HOME=" + shq(ROOT + "/bits") + " TUNGSTEN_ROOT=" + shq(ROOT) + " " + shq(COMPILER_BIN) + " compile " + shq(wc_src) + " --out " + shq(wc_out) + " --no-lto >/dev/null 2>&1"
    if sh_ok(wc_cmd) && IS_DARWIN
      sh_ok("codesign --force -s - " + shq(wc_out) + " >/dev/null 2>&1")

  << ""
  << BOLD + "==> Install: system toolchain" + RESET
  if File.expand_path(tungsten_home) != ROOT
    make_dirs(tungsten_home)
    make_dirs(tungsten_home + "/build")
    make_dirs(tungsten_home + "/bits")
    atomic_copy(ROOT + "/VERSION", tungsten_home + "/VERSION")
    atomic_copy(ROOT + "/VERSION.local", tungsten_home + "/VERSION.local")
    if regular_file?(ROOT + "/Bitfile")
      atomic_copy(ROOT + "/Bitfile", tungsten_home + "/Bitfile")
    sync_dirs = ["bin", "compiler", "core", "data", "doc", "languages", "runtime"]
    si = 0
    while si < sync_dirs.size
      d = sync_dirs[si]
      si = si + 1
      if file_directory?(ROOT + "/" + d)
        if !sh_ok("rsync -a --delete --exclude '.DS_Store' --exclude '*.dSYM' " + shq(ROOT + "/" + d + "/") + " " + shq(tungsten_home + "/" + d + "/"))
          die("tungsten install: failed to sync " + d + " to " + tungsten_home)
    # The installed toolchain reads the same build store as this checkout
    # (TUNGSTEN_HOME/cache), so runtime objects are not copied; what it needs
    # of its own is the pair of compiler images that go with its compiler.
    if file_directory?(CHECKOUT_STATE_DIR + "/compiler-images")
      make_dirs(tungsten_home + "/build/compiler-images")
      sh_ok("rsync -a --delete --exclude '.DS_Store' --exclude '*.dSYM' " + shq(CHECKOUT_STATE_DIR + "/compiler-images/") + " " + shq(tungsten_home + "/build/compiler-images/"))
    if regular_file?(BUILD_PROFILE_PATH)
      atomic_copy(BUILD_PROFILE_PATH, tungsten_home + "/build/compiler-build.profile")
    bundled_bits = capture("find " + shq(ROOT + "/bits") + " -mindepth 1 -maxdepth 1 -type d 2>/dev/null | LC_ALL=C sort").split("\n")
    bi = 0
    while bi < bundled_bits.size
      bp = bundled_bits[bi].strip
      bi = bi + 1
      if bp != ""
        bname = basename_of(bp)
        make_dirs(tungsten_home + "/bits/" + bname)
        # a bit's own build/ is its build output (gitignored, and it can be many gigabytes): never installed
        sh_ok("rsync -a --delete --exclude '/build/' --exclude '.DS_Store' --exclude '*.dSYM' " + shq(bp + "/") + " " + shq(tungsten_home + "/bits/" + bname + "/"))
    if IS_DARWIN
      sh_ok("codesign --force -s - " + shq(tungsten_home + "/bin/tungsten-compiler") + " >/dev/null 2>&1")

  make_dirs(tungsten_bin)
  sh_ok("ln -sf " + shq(tungsten_home + "/bin/tungsten") + " " + shq(tungsten_bin + "/tungsten"))
  if regular_file?(tungsten_home + "/bin/wit")
    sh_ok("ln -sf " + shq(tungsten_home + "/bin/wit") + " " + shq(tungsten_bin + "/wit"))
  << "    " + GREEN + "version" + RESET + "   " + release_ver + " (local " + new_version + ")"
  << "    " + GREEN + "home" + RESET + "      " + tungsten_home
  << "    " + GREEN + "linked" + RESET + "    " + tungsten_bin + "/tungsten -> " + tungsten_home + "/bin/tungsten"
  if regular_file?(tungsten_home + "/bin/wit")
    << "    " + GREEN + "linked" + RESET + "    " + tungsten_bin + "/wit -> " + tungsten_home + "/bin/wit"
  true

# ── Runtime archive ─────────────────────────────────────────────

<< ""
# what to build from the current directory (before any work: another checkout builds itself, and nothing is built where
# there is nothing to build)
TARGET_CWD = capture("pwd -P").strip
target = build_target(TARGET_CWD, ROOT)
if install_requested
  if target[:kind] == "bit"
    die("tungsten install must be run from the Tungsten repository root")
  elsif target[:kind] == "none"
    target = {kind: "self", dir: ROOT}
if array_contains?(args, "--which")
  << target[:kind] + " " + target[:dir]
  exit(target[:kind] == "none" ? 1 : 0)
if target[:kind] == "none"
  die(build_target_none_message(TARGET_CWD))
if target[:kind] == "checkout"
  # another checkout builds (or installs) itself, with its own CLI and compiler
  original = argv()
  if install_requested
    delegated = shq(target[:dir] + "/bin/tungsten") + " install"
    dropped_install = false
    di = 0
    while di < original.size
      if !dropped_install && original[di] == "--install"
        dropped_install = true
      else
        delegated = delegated + " " + shq(original[di])
      di = di + 1
  else
    delegated = shq(target[:dir] + "/bin/tungsten") + " build"
    di = 0
    while di < original.size
      delegated = delegated + " " + shq(original[di])
      di = di + 1
  << DIM + "tungsten build: " + target[:dir] + " is a Tungsten checkout: building it with its own bin/tungsten" + RESET
  exit(sh("cd " + shq(target[:dir]) + " && " + delegated))

# a project's Bitfile can name the Tungsten main it needs (tungsten_main): checked before any work
if target[:kind] == "bit" && target[:dir] != ROOT
  check_tungsten_main(target[:dir])

<< BOLD + "==> Runtime: pure-Tungsten runtime (core/runtime/*.w)" + RESET
t_runtime_start = clock_ms()

openssl_prefix = ""
tls_flags = []
http2_flags = []
http2_libs = []
zstd_cflags = []
zstd_libs = []
zstd_available = false

runtime_cc = preflight_cc()
runtime_ar = env_or_empty("TUNGSTEN_AR")
if runtime_ar == ""
  sib = sibling_tool(runtime_cc, "llvm-ar")
  runtime_ar = sib == nil ? "ar" : sib
runtime_ranlib = env_or_empty("TUNGSTEN_RANLIB")
if runtime_ranlib == ""
  sib = sibling_tool(runtime_cc, "llvm-ranlib")
  runtime_ranlib = sib == nil ? "" : sib

toolchain_keys = []
toolchain_vals = []
toolchain_keys.push("TUNGSTEN_CC")
toolchain_vals.push(runtime_cc)
toolchain_keys.push("TUNGSTEN_AR")
toolchain_vals.push(runtime_ar)
if runtime_ranlib != ""
  toolchain_keys.push("TUNGSTEN_RANLIB")
  toolchain_vals.push(runtime_ranlib)

# Pure-Tungsten runtime (core/runtime/*.w + runtime/*.h FFI headers).
runtime_cache_schema = "bootstrap-runtime-w-v2"
fast_clang_flags = []
if fast_mode
  fast_clang_flags.push("-ffast-math")
profile_cflags = []
profile_cflags.push(release_mode ? "-O3" : "-O1")
profile_cflags.push(debug_enabled ? "-g" : "-DNDEBUG")
cc_flags = profile_cflags + []
cc_flags.push("-pthread")
cc_flags = cc_flags + march_flags + fast_clang_flags
cc_flags.push("-c")
sanitize_flags = split_ws(env_or_empty("TUNGSTEN_SANITIZE"))
cc_flags = cc_flags + sanitize_flags
if IS_LINUX
  cc_flags.push("-D_DEFAULT_SOURCE")

runtime_dependency_files = []
runtime_w_tree = capture("find " + shq(ROOT + "/core/runtime") + " -type f -name '*.w' -print 2>/dev/null").split("\n")
i = 0
while i < runtime_w_tree.size
  if runtime_w_tree[i].strip != ""
    runtime_dependency_files.push(runtime_w_tree[i].strip)
  i = i + 1
runtime_tree = capture("find " + shq(RUNTIME_DIR) + " -path " + shq(RUNTIME_DIR + "/tests") + " -prune -o -type f \\( -name '*.c' -o -name '*.h' -o -name '*.inc' -o -name '*.m' -o -name sources.txt \\) -print 2>/dev/null").split("\n")
i = 0
while i < runtime_tree.size
  if runtime_tree[i].strip != ""
    runtime_dependency_files.push(runtime_tree[i].strip)
  i = i + 1
runtime_dependency_files = uniq_strings(runtime_dependency_files)
runtime_dependency_files = capture("printf '%s\\n' " + flags_to_cmd(runtime_dependency_files) + " | LC_ALL=C sort").split("\n")
filtered_deps = []
i = 0
while i < runtime_dependency_files.size
  if runtime_dependency_files[i].strip != ""
    filtered_deps.push(runtime_dependency_files[i].strip)
  i = i + 1
runtime_dependency_files = filtered_deps

-> digest_file_list(paths)
  buf = StringBuffer(paths.size * 48)
  i = 0
  while i < paths.size
    buf << project_relative_path(paths[i])
    buf << "\t"
    buf << file_sha(paths[i])
    buf << "\n"
    i = i + 1
  Digest.sha256(buf.to_s)

runtime_deps_digest = digest_file_list(runtime_dependency_files)
runtime_compile_key = Digest.sha256(runtime_cache_schema + "\n" + runtime_deps_digest + "\n" + join_tab(march_flags) + "\n" + PLATFORM + "\n" + tool_identity(runtime_cc) + "\n" + tool_identity(runtime_ar) + "\n" + AMBIENT_TOOLCHAIN + TUNING_KEY)
runtime_archive = STAGE_STORE_DIR + "/bootstrap-runtime-w-" + runtime_compile_key + ".a"
runtime_handoff_ready = handoff_runtime != "" && regular_file?(handoff_runtime)
if runtime_handoff_ready
  runtime_archive = handoff_runtime

runtime_env_contents = "runtime-env-v2\n\n\n\n\n" + (IS_DARWIN ? "Darwin" : (IS_LINUX ? "Linux" : "")) + "\n" + runtime_cc + "\n" + runtime_ar + "\n" + runtime_ranlib + "\n"
runtime_env_manifest = STAGE_STORE_DIR + "/runtime-env-" + Digest.sha256(runtime_env_contents) + ".env"
runtime_current_manifest = CHECKOUT_STATE_DIR + "/runtime-current.manifest"

if force_build
  << DIM + "--force: rebuilding all requested phases" + RESET

if runtime_handoff_ready
  << "    " + GREEN + "REUSED" + RESET + " bootstrap runtime " + DIM + aligned_ms(clock_ms() - t_runtime_start) + RESET
elsif target[:kind] == "bit"
  << "    " + DIM + "skip" + RESET + "    runtime archive " + DIM + "(not needed to build a bit)" + RESET
elsif !force_build && regular_file?(runtime_archive)
  store_renew([runtime_archive])
  << "    " + GREEN + "CACHED" + RESET + " runtime " + DIM + aligned_ms(clock_ms() - t_runtime_start) + RESET
else
  << "    " + DIM + "ready" + RESET + "  pure-Tungsten slice " + DIM + "(built on demand after Stage 0)" + RESET

atomic_write(runtime_env_contents, runtime_env_manifest)
# A bit is built without an archive, so it leaves the checkout's last one named.
if target[:kind] != "bit"
  atomic_write(runtime_archive + "\n" + runtime_env_manifest + "\n", runtime_current_manifest)

t_runtime_end = clock_ms()

-> ensure_bootstrap_runtime_w(c_interp_path, stage_entry, stage_cd, lex_table_path, runtime_archive_path, rt_cc, rt_ar, rt_march_flags, force_flag)
  if !force_flag && regular_file?(runtime_archive_path)
    store_renew([runtime_archive_path])
    return runtime_archive_path
  t_rt = clock_ms()
  rt_tmp = ccall("__w_mkdtemp", "tungsten-rtw")
  if rt_tmp == nil
    die(RED + "Failed to create pure-Tungsten runtime temp dir" + RESET)
  rt_ll = rt_tmp + "/runtime_w.ll"
  rt_o = rt_tmp + "/runtime_w.o"
  rt_out = rt_tmp + "/runtime_w.out"
  rt_log = rt_tmp + "/emit.log"
  emit_cmd = stage_cd + "TUNGSTEN_RUNTIME_SLICE=1 TUNGSTEN_INCREMENTAL=0 TUNGSTEN_C_FAST_PARSE=0 TUNGSTEN_LEX64_TABLE=" + shq(lex_table_path) + " TUNGSTEN_LL_PATH=" + shq(rt_ll) + " " + shq(c_interp_path) + " " + shq(stage_entry) + " compile --emit-ll --release --no-debug core/runtime/program_slice.w --out " + shq(rt_out) + " > " + shq(rt_log) + " 2>&1"
  if !sh_ok(emit_cmd) || !regular_file?(rt_ll)
    log = read_file(rt_log)
    if log != nil
      eputs(log)
    sh_ok("rm -rf " + shq(rt_tmp))
    eputs(RED + "Failed to emit pure-Tungsten bootstrap runtime IR" + RESET)
    exit(1)
  cc_cmd = shq(rt_cc) + " -O2 -DNDEBUG" + flags_to_cmd(rt_march_flags) + " -Wno-override-module -c -x ir " + shq(rt_ll) + " -o " + shq(rt_o)
  if !sh_ok(cc_cmd)
    sh_ok("rm -rf " + shq(rt_tmp))
    eputs(RED + "Failed to compile pure-Tungsten bootstrap runtime object" + RESET)
    exit(1)
  tmp_ar = rt_tmp + "/" + basename_of(runtime_archive_path)
  if !sh_ok(shq(rt_ar) + " rcs " + shq(tmp_ar) + " " + shq(rt_o))
    sh_ok("rm -rf " + shq(rt_tmp))
    eputs(RED + "Failed to archive pure-Tungsten bootstrap runtime" + RESET)
    exit(1)
  make_dirs(STAGE_STORE_DIR)
  if !atomic_copy(tmp_ar, runtime_archive_path)
    sh_ok("rm -rf " + shq(rt_tmp))
    eputs(RED + "Failed to add pure-Tungsten runtime archive to build store (" + STAGE_STORE_DIR + ")" + RESET)
    exit(1)
  sh_ok("rm -rf " + shq(rt_tmp))
  << "    " + GREEN + "built" + RESET + "  runtime-w " + DIM + aligned_ms(clock_ms() - t_rt) + RESET
  runtime_archive_path

# compiler_probe_env — the compiler skips its own pkg-config probes.
probe_keys = []
probe_vals = []
probe_keys.push("TUNGSTEN_ZSTD_CFLAGS")
probe_vals.push(zstd_cflags.join(" "))
probe_keys.push("TUNGSTEN_ZSTD_LDFLAGS")
probe_vals.push(zstd_libs.join(" "))
probe_keys.push("TUNGSTEN_HTTP2_LDFLAGS")
probe_vals.push(http2_libs.join(" "))
probe_keys.push("TUNGSTEN_OS")
probe_vals.push(IS_DARWIN ? "Darwin" : (IS_LINUX ? "Linux" : ""))
i = 0
while i < toolchain_keys.size
  probe_keys.push(toolchain_keys[i])
  probe_vals.push(toolchain_vals[i])
  i = i + 1

bootstrap_compiler_clang_opt = env_or_empty("TUNGSTEN_CLANG_OPT")
if bootstrap_compiler_clang_opt == ""
  opt_level = release_mode ? "-O3" : "-O2"
  debug_part = debug_enabled ? " -g" : ""
  fast_part = fast_mode ? " -ffast-math" : ""
  bootstrap_compiler_clang_opt = opt_level + debug_part + fast_part

# ── tree_sha / bit helpers ──────────────────────────────────────

# SHA over source files under the given roots (dirs pruned: .git .bundle
# .cache node_modules tmp; extensions: .rb .w .c .h .m .gemspec .lock),
# 16 hex chars. find|sort gives a deterministic walk.
-> tree_sha_files(path)
  full = path.starts_with?("/") ? path : ROOT + "/" + path
  if file_directory?(full)
    finder = "find " + shq(full) + " \\( -name .git -o -name .bundle -o -name .cache -o -name node_modules -o -name tmp \\) -prune -o -type f \\( -name '*.rb' -o -name '*.w' -o -name '*.c' -o -name '*.h' -o -name '*.m' -o -name '*.gemspec' -o -name '*.lock' \\) -print 2>/dev/null | LC_ALL=C sort"
    listing = capture(finder).split("\n")
    out = []
    i = 0
    while i < listing.size
      if listing[i].strip != ""
        out.push(listing[i].strip)
      i = i + 1
    return out
  if regular_file?(full)
    single = []
    single.push(full)
    return single
  []

-> tree_sha(paths)
  buf = StringBuffer(4096)
  i = 0
  while i < paths.size
    files = tree_sha_files(paths[i])
    j = 0
    while j < files.size
      buf << project_relative_path(files[j])
      buf << "\t"
      buf << file_sha(files[j])
      buf << "\n"
      j = j + 1
    i = i + 1
  Digest.sha256(buf.to_s).slice(0, 16)

-> find_bit_root(dir)
  d = dir
  while d != "/" && d != ""
    if regular_file?(d + "/Bitfile")
      return d
    d = dirname_of(d)
  nil

# ── What `tungsten build` builds from here (2026-11-04) ────────
# In a checkout of the Tungsten repository (any clone or worktree, known by
# its own root markers, not by its path) it is that checkout's self-host
# build: this checkout's as before, another checkout's through that
# checkout's own bin/tungsten. Anywhere else it is the nearest project or bit
# above the current directory (its Bitfile), or a clear error.

-> checkout_markers
  ["compiler/tungsten.w", "core/tungsten.w", "bin/commands/build.w"]

-> checkout_root?(d)
  ms = checkout_markers()
  i = 0
  while i < ms.size
    if !regular_file?(d + "/" + ms[i])
      return false
    i = i + 1
  true

-> find_checkout_root(dir)
  d = dir
  while d != "/" && d != ""
    if checkout_root?(d)
      return d
    d = dirname_of(d)
  nil

# {kind: "self" | "checkout" | "bit" | "none", dir:}
-> build_target(cwd, root)
  co = find_checkout_root(cwd)
  if co != nil
    if co != root
      return {kind: "checkout", dir: co}
    bit = find_bit_root(cwd)
    if bit != nil && bit != root && bit.starts_with?(root + "/")
      return {kind: "bit", dir: bit}
    return {kind: "self", dir: root}
  bit = find_bit_root(cwd)
  if bit != nil
    return {kind: "bit", dir: bit}
  {kind: "none", dir: cwd}

-> build_target_none_message(cwd)
  "tungsten build: nothing to build in " + cwd + "\n" + "  looked for a Bitfile (a project or bit manifest) in this folder and every folder above it, and for a Tungsten checkout (" + checkout_markers().join(", ") + ")\n" + "  make a project with `bit new NAME` (or add a Bitfile), or run it inside a Tungsten checkout to build the compiler"

# Extract quoted strings from Bitfile include/includes lines.
-> extract_quoted(text)
  out = []
  i = 0
  current = nil
  quote = ""
  while i < text.size
    c = text.slice(i, 1)
    if current == nil
      if c == "\"" || c == "'"
        current = ""
        quote = c
    elsif c == quote
      out.push(current)
      current = nil
    elsif c == "\\" && i + 1 < text.size
      following = text.slice(i + 1, 1)
      if following == quote || following == "\\"
        current = current + following
        i = i + 1
      else
        current = current + c
    else
      current = current + c
    i = i + 1
  out

-> strip_bitfile_comment(line)
  i = 0
  quote = ""
  while i < line.size
    c = line.slice(i, 1)
    if quote != ""
      if c == "\\"
        i = i + 1
      elsif c == quote
        quote = ""
    elsif c == "\"" || c == "'"
      quote = c
    elsif c == "#"
      if i == 0 || line.slice(i - 1, 1) == " " || line.slice(i - 1, 1) == "\t"
        return line.slice(0, i)
    i = i + 1
  line

-> bitfile_includes(bit_root)
  bitfile = bit_root + "/Bitfile"
  text = read_file(bitfile)
  if text == nil
    return []
  includes = []
  lines = text.split("\n")
  in_includes_list = false
  i = 0
  while i < lines.size
    line = strip_bitfile_comment(lines[i])
    stripped = line.strip
    if in_includes_list
      q = extract_quoted(line)
      j = 0
      while j < q.size
        includes.push(q[j])
        j = j + 1
      if str_has?(line, "]")
        in_includes_list = false
    elsif stripped.starts_with?("include ") || stripped.starts_with?("include\t")
      q = extract_quoted(line)
      j = 0
      while j < q.size
        includes.push(q[j])
        j = j + 1
    elsif stripped.starts_with?("includes")
      q = extract_quoted(line)
      j = 0
      while j < q.size
        includes.push(q[j])
        j = j + 1
      if !str_has?(line, "]")
        in_includes_list = true
    i = i + 1
  out = []
  i = 0
  while i < includes.size
    p = includes[i]
    abs = p.starts_with?("/") ? p : bit_root + "/" + p
    out.push(File.expand_path(abs))
    i = i + 1
  uniq_strings(out)

# Application bits can keep a side-effect-free lib entry separate from their
# command. Respect explicit executable sources; retain the historical entry
# point convention for older manifests without executable declarations.
-> bit_option_tail(line, name)
  marker = name + ":"
  quote = ""
  i = 0
  while i < line.size
    c = line.slice(i, 1)
    if quote != ""
      if c == "\\"
        i = i + 1
      elsif c == quote
        quote = ""
    elsif c == "\"" || c == "'"
      quote = c
    elsif line.slice(i, marker.size) == marker
      if i == 0 || line.slice(i - 1, 1) == "," || line.slice(i - 1, 1) == " " || line.slice(i - 1, 1) == "\t"
        return line.slice(i + marker.size, line.size - i - marker.size).strip
    i = i + 1
  nil

-> bit_option_value(line, name)
  tail = bit_option_tail(line, name)
  if tail == nil
    return nil
  if tail.starts_with?("\"") || tail.starts_with?("'")
    values = extract_quoted(tail)
    if values.size == 0
      die("Missing value for executable " + name)
    return values[0]
  comma = tail.index(",")
  if comma != nil
    tail = tail.slice(0, comma)
  tail.strip

-> bit_valid_opt_level(level)
  level == "" || level == "0" || level == "1" || level == "2" || level == "3" || level == "s" || level == "z"

-> bit_entry_points(bit_root)
  entries = []
  manifest = read_file(bit_root + "/Bitfile")
  if manifest != nil
    lines = manifest.split("\n")
    i = 0
    while i < lines.size
      line = strip_bitfile_comment(lines[i]).strip
      i = i + 1
      if line.starts_with?("executable ") || line.starts_with?("executable\t")
        quoted = extract_quoted(line)
        if quoted.size == 0 || quoted[0] == ""
          die("Invalid executable declaration in " + bit_root + "/Bitfile")
        name = quoted[0]
        source = "lib/" + name + ".w"
        source_value = bit_option_value(line, "source")
        if source_value != nil
          if source_value == ""
            die("Executable source is missing in " + bit_root + "/Bitfile")
          source = source_value
        if !bit_relative_path?(name) || !bit_relative_path?(source)
          die("Executable name and source must be package-relative paths in " + bit_root + "/Bitfile")
        profile = bit_option_value(line, "profile")
        if profile != nil
          if profile != "release" && profile != "debug"
            die("Executable profile must be release or debug in " + bit_root + "/Bitfile")
        else
          profile = ""
        native = bit_option_value(line, "native")
        if native != nil && native != "true" && native != "false"
          die("Executable native must be true or false in " + bit_root + "/Bitfile")
        opt_level = bit_option_value(line, "opt_level")
        if opt_level == nil
          opt_level = ""
        if !bit_valid_opt_level(opt_level)
          die("Executable opt_level must be 0, 1, 2, 3, s, or z in " + bit_root + "/Bitfile")
        cflags = bit_option_value(line, "cflags")
        if cflags == nil
          cflags = ""
        else
          cflags_tail = bit_option_tail(line, "cflags")
          if !cflags_tail.starts_with?("\"") && !cflags_tail.starts_with?("'")
            die("Executable cflags must be a quoted whitespace-separated flag string in " + bit_root + "/Bitfile")
        debug = bit_option_value(line, "debug")
        if debug != nil && debug != "true" && debug != "false"
          die("Executable debug must be true or false in " + bit_root + "/Bitfile")
        backend = bit_option_value(line, "backend")
        if backend == nil
          backend = ""
        elsif backend != "cinder" && backend != "clang"
          die("Executable backend must be cinder or clang in " + bit_root + "/Bitfile")
        entries.push({name: name, source: source, profile: profile, native: native == "true", opt_level: opt_level, cflags: cflags, debug: debug == "true", backend: backend})
  if entries.size == 0
    name = basename_of(bit_root)
    if name.starts_with?("tungsten-")
      name = name.slice(9, name.size - 9)
    entries.push({name: name, source: "lib/" + name + ".w", profile: "", native: false, opt_level: "", cflags: "", debug: false, backend: "", implied: true})
  entries

-> bit_relative_path?(path)
  if path == "" || path.starts_with?("/")
    return false
  parts = path.split("/")
  i = 0
  while i < parts.size
    if parts[i] == ".." || parts[i] == ""
      return false
    i = i + 1
  true

# An executable's profile is a default for that entry only. Explicit build
# flags still win, and a caller-provided bit clang override remains exact.
-> bit_profile_release(profile, explicit_release, explicit_debug)
  profile == "release" && !explicit_release && !explicit_debug

-> bit_profile_flags(profile, default_flags, explicit_release, explicit_debug)
  if profile == "" || explicit_release || explicit_debug
    return default_flags
  flags = []
  i = 0
  while i < default_flags.size
    flag = default_flags[i]
    if flag != "--debug" && flag != "--no-debug"
      flags.push(flag)
    i = i + 1
  if profile == "release"
    flags.push("--release")
    flags.push("--no-debug")
  else
    flags.push("--debug")
  flags

# `debug: true` on an executable line: the profile's optimization is kept and the compiler's --debug is added, so a runtime
# error's report names the source line and the Tungsten frames (an app's crash log; a release build's report otherwise shows
# only C frames, the Tungsten ones inlined into main). Explicit --debug or --no-debug on the command line still wins.
-> bit_debug_flags(flags, debug, explicit_debug)
  if !debug || explicit_debug
    return flags
  out = []
  i = 0
  while i < flags.size
    if flags[i] != "--debug" && flags[i] != "--no-debug"
      out.push(flags[i])
    i = i + 1
  out.push("--debug")
  out

-> bit_profile_clang_opt(profile, default_opt, configured_opt, explicit_release, explicit_debug, fast)
  if profile == "debug" && configured_opt == "" && !explicit_release && !explicit_debug
    return fast ? "-O0 -ffast-math" : "-O0"
  if configured_opt != "" || !bit_profile_release(profile, explicit_release, explicit_debug)
    return default_opt
  fast ? "-O3 -ffast-math" : "-O3"

-> bit_native_flags(default_flags, native, explicit_target)
  if !native || explicit_target
    return default_flags
  flags = []
  i = 0
  while i < default_flags.size
    flag = default_flags[i]
    if flag == "--cpu"
      i = i + 2
    else
      if flag != "--native"
        flags.push(flag)
      i = i + 1
  flags.push("--native")
  flags

-> bit_effective_backend(rec_backend)
  if CLI_BACKEND != ""
    return CLI_BACKEND
  env_be = env_or_empty("TUNGSTEN_BACKEND").strip
  if env_be != ""
    return env_be
  rec_backend == nil ? "" : rec_backend

-> bit_backend_flags(flags, backend)
  if backend != "cinder"
    return flags
  out = []
  i = 0
  while i < flags.size
    if flags[i] != "--cinder"
      out.push(flags[i])
    i = i + 1
  out.push("--cinder")
  out

-> bit_backend_env(backend)
  if backend == "cinder"
    return "TUNGSTEN_BACKEND=cinder "
  if backend == "clang"
    return "TUNGSTEN_BACKEND=clang "
  ""

# This is a token list, never shell source. Quote every token for the inner
# clang command as well as quoting the complete environment assignment.
# Explicit CLI optimization or an explicit environment override wins over
# both manifest opt_level and optimization switches embedded in cflags.
-> bit_cflags_opt(default_opt, cflags, opt_level, configured_opt, explicit_release, explicit_debug)
  if configured_opt != ""
    return default_opt
  result = default_opt
  tokens = split_ws(cflags.replace("\t", " ").replace("\r", " ").replace("\n", " "))
  i = 0
  while i < tokens.size
    token = tokens[i]
    optimization_override = explicit_release || explicit_debug || opt_level != ""
    if !(optimization_override && ["-O", "-O0", "-O1", "-O2", "-O3", "-Os", "-Oz", "-Og", "-Ofast", "-O4"].include?(token))
      result = result + " " + shq(token)
    i = i + 1
  if !explicit_release && !explicit_debug && opt_level != ""
    result = result + " -O" + opt_level
  result

# ── the Tungsten a project needs (2026-11-04) ─────────────────
# A Bitfile can name the oldest Tungsten main it builds correctly with:
#     tungsten_main "<commit>"                          the runtime/ and core/ this build compiles against (ROOT) must contain it
#     tungsten_main "<commit>", compiler: "<commit>"    and the compiler must have been built from a tree that contains that one
#                                                       (its build record, else its file time: built before the commit, it lacks it)
# A toolchain older than that stops the build before anything is replaced, saying what to run instead (an app built against a
# runtime without the application-menu fix ran with no Quit and gave no sign of it).
-> bitfile_tungsten_main(bit_root)
  text = read_file(bit_root + "/Bitfile")
  if text == nil
    return nil
  lines = text.split("\n")
  i = 0
  while i < lines.size
    line = strip_bitfile_comment(lines[i]).strip
    i = i + 1
    if line.starts_with?("tungsten_main ") || line.starts_with?("tungsten_main\t")
      q = extract_quoted(line)
      if q.size == 0 || q[0] == ""
        die("Invalid tungsten_main declaration in " + bit_root + "/Bitfile (tungsten_main \"<commit>\", compiler: \"<commit>\" optional)")
      c = bit_option_value(line, "compiler")
      return {main: q[0], compiler: c == nil ? "" : c}
  nil

-> root_git(args)
  capture("git -C " + shq(ROOT) + " " + args + " 2>/dev/null").strip

-> root_git_ok(args)
  sh_ok("git -C " + shq(ROOT) + " " + args + " >/dev/null 2>&1")

# "<short> <date> <subject>" of a commit in ROOT
-> root_commit_label(c)
  root_git("log -1 --format=" + shq("%h (%cd, %s)") + " --date=format:" + shq("%Y-%m-%d %H:%M") + " " + shq(c + "^{commit}"))

-> check_tungsten_main(bit_root)
  need = bitfile_tungsten_main(bit_root)
  if need == nil
    return true
  name = basename_of(bit_root)
  if !root_git_ok("rev-parse --git-dir")
    << "    " + DIM + "note" + RESET + "    " + name + " needs Tungsten main " + need[:main] + "; " + ROOT + " is not a git checkout, so this cannot be checked"
    return true
  wants = [need[:main]]
  if need[:compiler] != ""
    wants.push(need[:compiler])
  wi = 0
  while wi < wants.size
    if !root_git_ok("cat-file -e " + shq(wants[wi] + "^{commit}"))
      eputs(RED + "tungsten build: " + name + " needs Tungsten main at or after " + wants[wi] + ", a commit " + ROOT + " does not have; nothing was built" + RESET)
      eputs("  update that checkout to main (git -C " + ROOT + " merge --ff-only main), or build with a Tungsten worktree at main: <worktree>/bin/tungsten build")
      exit(1)
    wi = wi + 1
  if !root_git_ok("merge-base --is-ancestor " + shq(need[:main]) + " HEAD")
    eputs(RED + "tungsten build: " + name + " needs Tungsten main at or after " + root_commit_label(need[:main]) + "; the runtime and core in " + ROOT + " are at " + root_commit_label("HEAD") + "; nothing was built" + RESET)
    eputs("  update that checkout to main (git -C " + ROOT + " merge --ff-only main), or build with a Tungsten worktree at main: <worktree>/bin/tungsten build")
    exit(1)
  said = "Tungsten " + root_git("rev-parse --short HEAD") + " has " + need[:main]
  if need[:compiler] != ""
    rec = ""
    prof = read_file(BUILD_PROFILE_PATH)
    if prof != nil && profile_field(prof, "compiler_sha256") == file_sha(COMPILER_BIN)
      rec = profile_field(prof, "commit")
    ok = false
    how = ""
    if rec != ""
      ok = root_git_ok("merge-base --is-ancestor " + shq(need[:compiler]) + " " + shq(rec))
      how = "built from " + root_commit_label(rec)
    else
      ct = root_git("log -1 --format=%ct " + shq(need[:compiler] + "^{commit}")).to_i
      mt = file_mtime_ns(COMPILER_BIN) / 1000000000
      ok = mt >= ct
      how = "built " + capture("date -r " + mt.to_s + " " + shq("+%Y-%m-%d %H:%M")).strip
    if !ok
      eputs(RED + "tungsten build: " + name + " needs a compiler built at or after " + root_commit_label(need[:compiler]) + "; " + COMPILER_BIN + " was " + how + "; nothing was built" + RESET)
      eputs("  rebuild that compiler: cd " + ROOT + " && bin/tungsten build")
      exit(1)
    said = said + ", its compiler " + need[:compiler]
  << "    " + GREEN + "ok" + RESET + "      " + said
  true

CWD = capture("pwd -P").strip
bit_root_found = target[:kind] == "bit" ? target[:dir] : find_bit_root(CWD)
bit_only = bit_root_found != nil && bit_root_found != ROOT
if install_requested && bit_only
  die("tungsten install must be run from the Tungsten repository root")
skip_bits = skip_bits_requested || (!bit_only && (!release_mode || stage0_only || stage1_only || stage2_only))
host_native_cpu = host_cpu_name == "native" || (cpu_name == nil && host_cpu_name == configured_cpu())
installable_build = !bit_only && release_mode && !debug_enabled && host_native_cpu && target_triple == "" && !portable_mode && !stage0_only && !stage1_only && !stage2_only && !skip_bits

# ── install_compiler (content-addressed signed cache) ───────────

-> macho64_u32_le(b, off)
  b.byte_at(off) | (b.byte_at(off + 1) << 8) | (b.byte_at(off + 2) << 16) | (b.byte_at(off + 3) << 24)

-> macho64_has_code_signature?(path)
  if !regular_file?(path)
    return false
  f = File.open(path, "rb")
  if f == nil
    return false
  b = f.read(16384)
  f.close
  if b == nil
    return false
  blen = ccall_nobox("w_string_byte_length", b) ## i64
  if blen < 32
    return false
  magic = macho64_u32_le(b, 0)
  if magic != 0xFEEDFACF
    return false
  ncmds = macho64_u32_le(b, 16)
  off = 32
  ci = 0
  while ci < ncmds && off + 16 <= blen
    cmd = macho64_u32_le(b, off)
    cmdsize = macho64_u32_le(b, off + 4)
    if cmdsize < 8
      break
    if cmd == 0x1D
      datasize = macho64_u32_le(b, off + 12)
      if datasize > 0
        return true
    off = off + cmdsize
    ci = ci + 1
  false

-> codesign_ok(path)
  if !IS_DARWIN
    return true
  if macho64_has_code_signature?(path)
    return true
  sh_ok("codesign --force -s - " + shq(path) + " >/dev/null 2>&1")

-> symlink?(path)
  system("test -L " + shq(path))

# Facts later phases need from earlier ones. A Hash because a function that
# assigns a top-level name gets a local instead.
build_state = {}

# The finished compiler goes into the store's compilers/ under a digest of
# its bytes and its sidemap's, signed once, and this checkout's
# bin/tungsten-compiler becomes a copy of that entry (a clone where the
# filesystem can make one). A copy rather than a link into the store: the
# compiler finds runtime/ and its images from its own real location, release
# packaging and `tungsten install` treat it as a file, and sweeping the store
# can never take a checkout's compiler away. A symlink left by the old
# worktree hook is always replaced.
-> install_compiler(src, label, announce)
  sidemap = src + ".sidemap"
  sidemap_sha = regular_file?(sidemap) ? file_sha(sidemap) : "missing:sidemap"
  install_sha = Digest.sha256(file_sha(src) + ":" + sidemap_sha)
  build_state[:compiler_id] = install_sha
  make_dirs(COMPILER_STORE_DIR)
  signed_cache = COMPILER_STORE_DIR + "/" + install_sha
  signed_sidemap_cache = signed_cache + ".sidemap"
  installed_sidemap = COMPILER_BIN + ".sidemap"
  if executable?(signed_cache) && optional_cache_complete?(signed_sidemap_cache)
    store_renew([signed_cache, signed_sidemap_cache, signed_sidemap_cache + ".missing"])
  else
    tmp_cache = signed_cache + "." + PID + ".tmp"
    sh_ok("cp " + shq(src) + " " + shq(tmp_cache) + " && chmod 755 " + shq(tmp_cache))
    if !codesign_ok(tmp_cache)
      eputs(RED + "codesign failed for " + COMPILER_BIN + RESET)
      sh_ok("rm -f " + shq(tmp_cache))
      exit(1)
    sh_ok("mv -f " + shq(tmp_cache) + " " + shq(signed_cache))
    publish_optional_file(sidemap, signed_sidemap_cache)
  sidemap_matches = false
  if regular_file?(signed_sidemap_cache)
    sidemap_matches = same_file_content?(signed_sidemap_cache, installed_sidemap)
  else
    sidemap_matches = !regular_file?(installed_sidemap)
  if executable?(COMPILER_BIN) && !symlink?(COMPILER_BIN) && same_file_content?(signed_cache, COMPILER_BIN) && sidemap_matches
    return true
  if !atomic_copy(signed_cache, COMPILER_BIN)
    eputs(RED + "could not install " + COMPILER_BIN + " from " + signed_cache + RESET)
    exit(1)
  # A newly installed compiler is newer than everything built with the last
  # one (the launchers compare times); the store entry's own time is not.
  sh_ok("chmod 755 " + shq(COMPILER_BIN) + " && touch " + shq(COMPILER_BIN))
  # Warm macOS's first-exec malware-scan cache for the installed compiler
  # (w_preflight exits at the top of main under TUNGSTEN_PREFLIGHT). Waited
  # for, not detached: see preflight_linked_binary in
  # compiler/lib/driver/link.w. A checkout can be removed right after its
  # build, and the scan must not be left running against a path that is gone.
  on macos
    sh_ok("TUNGSTEN_PREFLIGHT=1 " + shq(COMPILER_BIN) + " </dev/null >/dev/null 2>&1")
  restore_optional_file(signed_sidemap_cache, installed_sidemap)
  if announce
    suffix = label == "" ? "" : " " + DIM + "(" + label + ")" + RESET
    mode_note = installable_build ? " " + DIM + "(installable)" + RESET : " " + DIM + "(dev — not installable)" + RESET
    << "    " + GREEN + "staged" + RESET + "    " + COMPILER_BIN + suffix + mode_note
  true

# ── Stage entries in the store ──────────────────────────────────

# The checkout's physical path, for the "does this artifact name the checkout
# it was built in?" checks.
ROOT_REAL = capture("cd " + shq(ROOT) + " && pwd -P").strip

-> names_this_checkout?(path)
  file_mentions?(path, ROOT + "/") || (ROOT_REAL != "" && ROOT_REAL != ROOT && file_mentions?(path, ROOT_REAL + "/"))

# Copy a complete stage entry (binary, .ll, sidemap or its .missing marker)
# out of the store. False when a part is missing or vanishes while it is
# copied; the caller then builds the stage.
-> restore_stage(cached, out_bin, out_ll)
  if !(executable?(cached) && regular_file?(cached + ".ll") && optional_cache_complete?(cached + ".sidemap"))
    return false
  store_renew([cached, cached + ".ll", cached + ".sidemap", cached + ".sidemap.missing"])
  if !sh_ok("cp " + shq(cached) + " " + shq(out_bin) + " && cp " + shq(cached + ".ll") + " " + shq(out_ll))
    return false
  restore_optional_file(cached + ".sidemap", out_bin + ".sidemap")
  executable?(out_bin) && regular_file?(out_ll)

# Publish a stage for every checkout whose stage identity matches. Each file
# is renamed into place whole; the sidemap (or its marker) goes last because
# readers require all three. A stage that names this checkout's path is not
# published: its key does not cover the path.
-> publish_stage(built_bin, built_ll, cached, label)
  if names_this_checkout?(built_bin) || names_this_checkout?(built_ll) || names_this_checkout?(built_bin + ".sidemap")
    << "    " + DIM + "note" + RESET + "    " + label + " names " + ROOT + " and is not shared through the build store"
    return false
  atomic_copy(built_bin, cached)
  if regular_file?(built_ll)
    atomic_copy(built_ll, cached + ".ll")
  publish_optional_file(built_bin + ".sidemap", cached + ".sidemap")
  true

# ── Stage 0: C VM build key + build ─────────────────────────────

-> c_vm_dependency_files
  files = []
  patterns = capture("ls " + shq(C_INTERP_DIR) + "/src/*.c " + shq(C_INTERP_DIR) + "/src/*.inc " + shq(C_INTERP_DIR) + "/include/*.h " + shq(C_INTERP_DIR) + "/include/*.inc 2>/dev/null").split("\n")
  i = 0
  while i < patterns.size
    if patterns[i].strip != ""
      files.push(patterns[i].strip)
    i = i + 1
  files.push(C_INTERP_DIR + "/Makefile")
  files.push(RUNTIME_DIR + "/wvalue.h")
  files.push(RUNTIME_DIR + "/ast_schema_generated.h")
  files.push(RUNTIME_DIR + "/wire_schema_table.h")
  files = uniq_strings(files)
  sorted = capture("printf '%s\\n' " + flags_to_cmd(files) + " | LC_ALL=C sort").split("\n")
  out = []
  i = 0
  while i < sorted.size
    if sorted[i].strip != ""
      out.push(sorted[i].strip)
    i = i + 1
  out

-> make_assignments_key
  makeflags = env_or_empty("MAKEFLAGS")
  parts = split_ws(makeflags)
  keep = []
  i = 0
  while i < parts.size
    p = parts[i]
    if str_has?(p, "=") && !p.starts_with?("--jobserver")
      keep.push(p)
    i = i + 1
  if keep.size == 0
    return ""
  capture("printf '%s\\n' " + flags_to_cmd(keep) + " | LC_ALL=C sort").strip.gsub("\n", "\t")

-> c_vm_build_key
  dep_digest = digest_file_list(c_vm_dependency_files())
  cc = env_or_empty("CC")
  cc_for_identity = cc == "" ? "clang" : cc
  Digest.sha256(dep_digest + "\n" + PLATFORM + "\n" + tool_identity(cc_for_identity) + "\n" + env_or_empty("CC") + "\n" + env_or_empty("CFLAGS") + "\n" + env_or_empty("CPPFLAGS") + "\n" + env_or_empty("ARCH_FLAGS") + "\n" + env_or_empty("LDFLAGS") + "\n" + AMBIENT_TOOLCHAIN + "\n" + make_assignments_key())

-> c_vm_make_jobs
  makeflags = env_or_empty("MAKEFLAGS")
  parts = split_ws(makeflags)
  i = 0
  while i < parts.size
    if parts[i] == "-j" || parts[i].starts_with?("-j") || parts[i].starts_with?("--jobs")
      return ""
    i = i + 1
  requested = env_or_empty("TUNGSTEN_BUILD_JOBS")
  jobs = requested == "" ? System.cpu_count : requested.to_i
  if jobs < 1
    jobs = 1
  if jobs > 8
    jobs = 8
  " -j " + jobs.to_s

# Returns [verb, elapsed_ms, identity_binary, key]
-> ensure_c_interp(force_build)
  key = c_vm_build_key()
  # Keyed by the VM's sources, tools and flags, so every checkout with the
  # same VM shares one build. Make compiles it in a scratch directory inside
  # this checkout, by relative source names.
  cached_binary = STAGE_STORE_DIR + "/c-vm-" + key
  scratch_build_dir = "build/identity-" + key + "-build-" + PID
  verb = "cached"
  elapsed = 0
  if !force_build && executable?(cached_binary)
    store_renew([cached_binary])
  if force_build || !executable?(cached_binary)
    t_start = clock_ms()
    log_path = "/tmp/tungsten-c-vm-build-" + PID + ".log"
    sh_ok("rm -rf " + shq(C_INTERP_DIR + "/" + scratch_build_dir))
    make_cmd = "make -B" + c_vm_make_jobs() + " -C " + shq(C_INTERP_DIR) + " BUILD_DIR=" + shq(scratch_build_dir) + " > " + shq(log_path) + " 2>&1"
    if !sh_ok(make_cmd)
      log = read_file(log_path)
      if log != nil
        eputs(log)
      sh_ok("rm -rf " + shq(C_INTERP_DIR + "/" + scratch_build_dir))
      eputs("Failed to build implementations/c (make -C " + C_INTERP_DIR + ")")
      exit(1)
    verb = "built"
    elapsed = clock_ms() - t_start
    make_dirs(dirname_of(cached_binary))
    atomic_copy(C_INTERP_DIR + "/" + scratch_build_dir + "/tungsten-c", cached_binary)
    sh_ok("chmod 755 " + shq(cached_binary))
    sh_ok("rm -rf " + shq(C_INTERP_DIR + "/" + scratch_build_dir))
  if !executable?(cached_binary)
    eputs("C VM build produced no executable at " + cached_binary)
    exit(1)
  # The conventional developer path. Its directory used to exist because the
  # VM was compiled there; a checkout that took the VM from the store has
  # never run make.
  if !same_file_content?(cached_binary, C_INTERP)
    make_dirs(dirname_of(C_INTERP))
    atomic_copy(cached_binary, C_INTERP)
    sh_ok("chmod 755 " + shq(C_INTERP))
  r = []
  r.push(verb)
  r.push(elapsed.to_s)
  r.push(cached_binary)
  r.push(key)
  r

# ── PGO post-step ───────────────────────────────────────────────

PGO_TRAINING_VERSION = "compiler-pgo-v2"

-> run_pgo_post_step(stage2_bin, label, pgo_scratch_dir, probe_prefix, compile_flags_cmd, compile_env_prefix)
  << ""
  pgo_label = label == "" ? "" : " (" + label + ")"
  << BOLD + "==> PGO: profile-guided optimization" + pgo_label + RESET
  t_pgo_start = clock_ms()
  pgo_training_version = PGO_TRAINING_VERSION
  pgo_dir = pgo_scratch_dir + "/pgo"
  pgo_profdata = pgo_dir + "/default.profdata"
  pgo_instrumented = pgo_dir + "/tungsten-instrumented"
  pgo_optimized = pgo_dir + "/tungsten-pgo"
  make_dirs(pgo_dir)
  pgo_fast_flag = FAST_MODE ? " -ffast-math" : ""
  << "    " + DIM + "instrumenting..." + RESET
  instr_env = probe_prefix + compile_env_prefix + "TUNGSTEN_CLANG_OPT=" + shq("-O3 -fprofile-generate=" + pgo_dir + " -mllvm -vp-counters-per-site=8" + pgo_fast_flag) + " TUNGSTEN_INCREMENTAL=0 "
  if sh(STAGE_CD + instr_env + shq(stage2_bin) + " compile " + shq(STAGE_ENTRY) + " --out " + shq(pgo_instrumented) + compile_flags_cmd) != 0
    eputs(RED + "PGO instrumentation build failed" + RESET)
    exit(1)
  sh_ok("rm -f " + shq(pgo_dir) + "/*.profraw")
  << "    " + DIM + "profiling " + pgo_training_version + "..." + RESET

  # Train the compiler executable, not clang. `--emit-ll` avoids spending the
  # PGO build on four irrelevant target links while still exercising the full
  # frontend, lowering, mid-end, reachability, and emitter paths. Keep this
  # corpus short and source-controlled: changes are deliberate profile-version
  # changes, and every input must exist in a release checkout.
  training_labels = ["self", "numeric", "string", "debug"]
  training_sources = [TUNGSTEN_W, ROOT + "/compiler/test/fixtures/pgo_protected_numeric.w", ROOT + "/compiler/test/fixtures/pgo_string_slice.w", ROOT + "/compiler/test/fixtures/core_abi_stable_b.w"]
  training_flags = ["--release --native --fast --no-debug", "--release --native --fast --no-debug", "--release --native --fast --no-debug", "--debug --frame-pointers --native --fast"]
  i = 0
  while i < training_sources.size
    training_ll = pgo_dir + "/train-" + training_labels[i] + ".ll"
    profile_path = pgo_dir + "/train-" + training_labels[i] + "-%p.profraw"
    profile_env = "LLVM_PROFILE_FILE=" + shq(profile_path) + " TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LL_PATH=" + shq(training_ll) + " "
    training_cmd = "cd " + shq(ROOT) + " && " + profile_env + shq(pgo_instrumented) + " compile " + shq(training_sources[i]) + " --out " + shq(pgo_dir + "/train-" + training_labels[i]) + " --emit-ll " + training_flags[i]
    if sh(training_cmd) != 0
      eputs(RED + "PGO profiling run failed" + RESET + " (" + training_labels[i] + ")")
      exit(1)
    i = i + 1

  # The spec/build workload is batch-shaped. A single-process shard trains the
  # persistent Core hit, parsed-AST reuse, rendered-function reuse, locked type
  # facts, no-raise, and serial batch orchestration paths without introducing
  # scheduler-dependent worker counts into the profile.
  batch_ll_dir = pgo_dir + "/batch-ll"
  make_dirs(batch_ll_dir)
  batch_sources = [
    ROOT + "/compiler/test/fixtures/core_abi_stable_a.w",
    ROOT + "/compiler/test/fixtures/core_abi_stable_b.w",
    ROOT + "/compiler/test/fixtures/core_abi_stable_stop.w",
    ROOT + "/compiler/test/fixtures/closed_world_dispatch.w",
    ROOT + "/compiler/test/fixtures/locked_class_set_receiver.w",
    ROOT + "/compiler/test/fixtures/locked_return_class_sets.w",
    ROOT + "/compiler/test/fixtures/locked_no_raise_rescue.w",
    ROOT + "/compiler/test/fixtures/pgo_protected_numeric.w"
  ]
  batch_profile = pgo_dir + "/train-batch-%p.profraw"
  batch_env = "LLVM_PROFILE_FILE=" + shq(batch_profile) + " TUNGSTEN_INCREMENTAL=0 "
  batch_cmd = "cd " + shq(ROOT) + " && " + batch_env + shq(pgo_instrumented) + " compile-batch --emit-ll --jobs 1 --batch-worker-dir " + shq(batch_ll_dir) + " --release --native --fast --no-debug"
  i = 0
  while i < batch_sources.size
    batch_cmd = batch_cmd + " " + shq(batch_sources[i])
    i = i + 1
  if sh(batch_cmd) != 0
    eputs(RED + "PGO profiling run failed" + RESET + " (batch)")
    exit(1)
  llvm_profdata = pgo_profdata_tool()
  << "    " + DIM + "merging with " + llvm_profdata + RESET
  raws = capture("ls " + shq(pgo_dir) + "/*.profraw 2>/dev/null").split("\n")
  raw_count = 0
  raw_cmd = ""
  i = 0
  while i < raws.size
    if raws[i].strip != ""
      raw_count = raw_count + 1
      raw_cmd = raw_cmd + " " + shq(raws[i].strip)
    i = i + 1
  if raw_count == 0 || !sh_ok(shq(llvm_profdata) + " merge -sparse" + raw_cmd + " -o " + shq(pgo_profdata))
    eputs(RED + "llvm-profdata merge failed" + RESET)
    exit(1)
  << "    " + DIM + "optimizing..." + RESET
  opt_env = probe_prefix + compile_env_prefix + "TUNGSTEN_CLANG_OPT=" + shq("-O3 -fprofile-use=" + pgo_profdata + " -Wno-profile-instr-unprofiled -Werror=profile-instr-out-of-date -Werror=backend-plugin" + pgo_fast_flag) + " TUNGSTEN_INCREMENTAL=0 "
  if sh(STAGE_CD + opt_env + shq(stage2_bin) + " compile " + shq(STAGE_ENTRY) + " --out " + shq(pgo_optimized) + compile_flags_cmd) != 0
    eputs(RED + "PGO optimization build failed" + RESET)
    exit(1)
  << "    " + DIM + "PGO: " + ms(clock_ms() - t_pgo_start) + RESET
  << ""
  pgo_optimized

FAST_MODE = fast_mode

# ── Bootstrap compiler ──────────────────────────────────────────

t0 = clock_ms()
t1 = t0
t2 = t0

probe_env_prefix = env_prefix(probe_keys, probe_vals)
probe_env_kv = env_kv_join(probe_keys, probe_vals)
toolchain_env_prefix = env_prefix(toolchain_keys, toolchain_vals)

compiler_source_paths = []
compiler_source_paths.push(compiler_dir_name + "/tungsten.w")
# tungsten.w is a dozen lines over the driver; the driver is the compiler.
compiler_source_paths.push(compiler_dir_name + "/tungsten_driver.w")
compiler_source_paths.push(compiler_dir_name + "/lib")
compiler_source_paths.push("core")
compiler_source_paths.push("languages/tungsten/lexers")
compiler_source_paths.push("data/unit_names.txt")
compiler_source_paths.push("data/units.tsv")

stage_verified = false

# The stage compilers are compiled from the checkout root, with a relative
# entry path and TUNGSTEN_ROOT unset. The loader then finds core/ and
# runtime/ through the cwd and every source name the compiler embeds (the
# file names in its own error locations) is relative: compiler/lib/x.w, not
# /home/me/worktree-7/compiler/lib/x.w. The stage keys hash contents under
# relative names, so with this the bytes depend on nothing the keys leave
# out, and a stage built in one checkout is right for every checkout with
# the same sources.
STAGE_ENTRY = compiler_dir_name + "/tungsten.w"
# Without TUNGSTEN_ROOT the lexer looks for its unit-name registry beside the
# executable, which the stage-0 VM cannot ask for and a stage binary in /tmp
# does not have; name the file instead. It is read when a compiler starts,
# not compiled in (its content is hashed with the compiler sources).
STAGE_UNIT_NAMES = env_or_empty("TUNGSTEN_UNIT_NAMES") == "" ? "TUNGSTEN_UNIT_NAMES=" + shq(ROOT + "/data/unit_names.txt") + " " : ""
STAGE_CD = "cd " + shq(ROOT) + " && env -u TUNGSTEN_ROOT " + STAGE_UNIT_NAMES

if !bit_only
  stage1 = build_scratch_dir + "/tungsten.wc"
  stage2 = build_scratch_dir + "/tungsten-self-hosted.wc"
  stage_ll_dir = build_scratch_dir + "/ll"
  bootstrap_ll_tag = "c"
  if use_spinel_bootstrap
    bootstrap_ll_tag = "spinel"
  elsif !use_c_bootstrap
    bootstrap_ll_tag = pgo_build ? "pgo-ruby" : "ruby"
  stage1_ll = stage_ll_dir + "/stage1-" + bootstrap_ll_tag + ".ll"
  stage2_ll = stage_ll_dir + "/stage2-" + bootstrap_ll_tag + ".ll"
  make_dirs(stage_ll_dir)

  lex_table_path = env_or_empty("TUNGSTEN_LEX64_TABLE")
  if lex_table_path == ""
    lex_table_path = ROOT + "/languages/tungsten/tungsten.lex64"

  if use_c_bootstrap
    # v6: pure-Tungsten runtime + zero-C Cinder Stage 2 + path-independent stages.
    c_stage_cache_schema = "c-stage-content-v6"
    c_stage1_sources_sha = tree_sha(compiler_source_paths)
    << ""
    << BOLD + "==> Stage 0: implementations/c VM" + RESET
    if handoff_stage0 != "" && executable?(handoff_stage0)
      vm_verb = "reused"
      vm_elapsed = 0
      c_interp_for_build = handoff_stage0
      c_vm_key_for_build = "bootstrap-" + file_sha(handoff_stage0)
    else
      vm = ensure_c_interp(force_build)
      vm_verb = vm[0]
      vm_elapsed = vm[1].to_i
      c_interp_for_build = vm[2]
      c_vm_key_for_build = vm[3]
    verb_str = vm_verb == "cached" ? GREEN + "CACHED" + RESET : (vm_verb == "reused" ? GREEN + "REUSED" + RESET : GREEN + "built " + RESET)
    << "    " + verb_str + " stage0 " + DIM + aligned_ms(vm_elapsed) + RESET

    requested_manifest = env_or_empty("TUNGSTEN_BUILD_MANIFEST")
    if requested_manifest != ""
      if !runtime_handoff_ready
        ensure_bootstrap_runtime_w(c_interp_for_build, STAGE_ENTRY, STAGE_CD, lex_table_path, runtime_archive, runtime_cc, runtime_ar, march_flags, force_build)
      if !requested_manifest.starts_with?("/")
        requested_manifest = ROOT + "/" + requested_manifest
      make_dirs(dirname_of(requested_manifest))
      atomic_write("tungsten-build-manifest-v1\n" + c_interp_for_build + "\n" + runtime_archive + "\n" + runtime_env_manifest + "\n", requested_manifest)

    << ""
    << BOLD + "==> Stage 1: implementations/c VM compiles tungsten.w" + RESET
    stage1_started = clock_ms()
    # The fast C parser reproduces the canonical parser's AST contract at the
    # stage-1 IR boundary. The focused parity gate compares both paths, and the
    # build's stage-1/stage-2 comparison remains the final fixed-point proof.
    s1_keys = probe_keys + []
    s1_vals = probe_vals + []
    s1_keys.push("TUNGSTEN_C_FAST_PARSE")
    stage1_fast_parse = env_or_empty("TUNGSTEN_C_FAST_PARSE")
    if stage1_fast_parse == ""
      stage1_fast_parse = "1"
    s1_vals.push(stage1_fast_parse)
    s1_keys.push("TUNGSTEN_CLANG_OPT")
    s1_vals.push("-O0")
    # The identity takes the environment as it stands here: values only. The
    # lexer table is passed by path, which is this checkout's; its CONTENT is
    # in the identity (file_sha(lex_table_path)), and the path would make two
    # checkouts with identical sources build the same stage twice.
    s1_identity_env = env_kv_join(s1_keys, s1_vals)
    s1_keys.push("TUNGSTEN_LEX64_TABLE")
    s1_vals.push(lex_table_path)
    c_stage1_identity = Digest.sha256(c_stage1_sources_sha + "\n" + c_stage_cache_schema + "\n" + runtime_compile_key + "\n" + c_vm_key_for_build + "\n" + file_sha(c_interp_for_build) + "\n" + file_sha(lex_table_path) + "\n" + compiler_dir_name + "\n" + join_tab(stage_flags) + "\n" + env_or_empty("TUNGSTEN_MARCH_ARGS") + "\n" + env_or_empty("TUNGSTEN_CARRY_UNROLL") + "\n" + AMBIENT_TOOLCHAIN + "\n" + s1_identity_env + TUNING_KEY)
    c_stage1_cached = STAGE_STORE_DIR + "/c-vm-stage1-" + c_stage1_identity
    stage1_handoff_ready = handoff_stage1 != "" && executable?(handoff_stage1) && handoff_stage1_ll != "" && regular_file?(handoff_stage1_ll)
    if stage1_handoff_ready
      atomic_copy(handoff_stage1, stage1)
      atomic_copy(handoff_stage1_ll, stage1_ll)
      if handoff_stage1_sidemap != "" && regular_file?(handoff_stage1_sidemap)
        atomic_copy(handoff_stage1_sidemap, stage1 + ".sidemap")
      else
        sh_ok("rm -f " + shq(stage1 + ".sidemap"))
      t1 = clock_ms()
      << "    " + GREEN + "REUSED" + RESET + " bootstrap stage1 " + DIM + aligned_ms(t1 - stage1_started) + RESET
    elsif (!force_build || stage2_only) && restore_stage(c_stage1_cached, stage1, stage1_ll)
      t1 = clock_ms()
      << "    " + GREEN + "CACHED" + RESET + " stage1 " + DIM + aligned_ms(t1 - stage1_started) + " (" + c_stage1_identity.slice(0, 16) + ")" + RESET
    else
      if !runtime_handoff_ready
        ensure_bootstrap_runtime_w(c_interp_for_build, STAGE_ENTRY, STAGE_CD, lex_table_path, runtime_archive, runtime_cc, runtime_ar, march_flags, force_build)
      sh_ok("rm -f " + shq(stage1_ll))
      # -O0 stage-1 link: the binary is throwaway (only produces Cinder + stage 2).
      s1_force_env = force_build ? "TUNGSTEN_SHARD_CACHE=0 " : ""
      s1_env = env_prefix(s1_keys, s1_vals) + s1_force_env + "TUNGSTEN_LL_DIR=" + shq(stage_ll_dir) + " TUNGSTEN_LL_PATH=" + shq(stage1_ll) + " "
      stage1_log = build_scratch_dir + "/stage1.log"
      stage1_link = " --clang --runtime " + shq(runtime_archive) + " --no-lto"
      s1_cmd = STAGE_CD + s1_env + shq(c_interp_for_build) + " " + shq(STAGE_ENTRY) + " compile " + shq(STAGE_ENTRY) + " --out " + shq(stage1) + STAGE_FLAGS_CMD + stage1_link + " > " + shq(stage1_log) + " 2>&1"
      if !sh_ok(s1_cmd)
        log = read_file(stage1_log)
        if log != nil
          eputs(log)
        eputs(RED + "Stage 1 (C VM) failed" + RESET)
        exit(1)
      if !codesign_ok(stage1)
        eputs(RED + "codesign failed for C VM stage 1" + RESET)
        exit(1)
      publish_stage(stage1, stage1_ll, c_stage1_cached, "stage 1")
      t1 = clock_ms()
      << "    " + GREEN + "built " + RESET + " stage1 " + DIM + aligned_ms(t1 - stage1_started) + RESET

    if stage1_only
      t2 = t1
      << ""
      install_compiler(stage1, "C VM stage 1", true)
    else
      << ""
      << BOLD + "==> Cinder: zero-C direct compiler & linker" + RESET
      cinder_started = clock_ms()
      cinder_bin = ROOT + "/bits/tungsten-cinder/bin/cinder"
      cinder_entry = "bits/tungsten-cinder/bin/cinder.w"
      cinder_sources_sha = tree_sha(["bits/tungsten-cinder/bin/cinder.w", "bits/tungsten-cinder/lib"])
      cinder_key = Digest.sha256("cinder-v1\n" + cinder_sources_sha + "\n" + c_stage1_identity + "\n" + file_sha(stage1) + "\n" + runtime_compile_key + "\n" + PLATFORM + "\n" + env_or_empty("TUNGSTEN_MARCH_ARGS") + TUNING_KEY)
      cinder_cached = STAGE_STORE_DIR + "/cinder-v1-" + cinder_key
      if !force_build && executable?(cinder_cached)
        store_renew([cinder_cached])
        if !same_file_content?(cinder_cached, cinder_bin)
          make_dirs(dirname_of(cinder_bin))
          atomic_copy(cinder_cached, cinder_bin)
          sh_ok("chmod 755 " + shq(cinder_bin))
        << "    " + GREEN + "CACHED" + RESET + " cinder " + DIM + aligned_ms(clock_ms() - cinder_started) + " (" + cinder_key.slice(0, 16) + ")" + RESET
      else
        make_dirs(dirname_of(cinder_bin))
        # A Cinder built from these sources compiles the one to install, never
        # the one this checkout happens to hold: that one may be too old for
        # what the sources now need, and the result would depend on it. Stage 1
        # links through bin/cinder, so the first one stands there meanwhile; a
        # failure puts the previous one back.
        if !runtime_handoff_ready
          ensure_bootstrap_runtime_w(c_interp_for_build, STAGE_ENTRY, STAGE_CD, lex_table_path, runtime_archive, runtime_cc, runtime_ar, march_flags, false)
        cinder_boot = build_scratch_dir + "/cinder-boot"
        cinder_boot_log = build_scratch_dir + "/cinder-boot.log"
        cb_cmd = STAGE_CD + probe_env_prefix + "TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LEX64_TABLE=" + shq(lex_table_path) + " " + shq(stage1) + " compile " + shq(cinder_entry) + " --out " + shq(cinder_boot) + " --clang --runtime " + shq(runtime_archive) + " --release --no-debug --no-lto > " + shq(cinder_boot_log) + " 2>&1"
        if !sh_ok(cb_cmd) || !regular_file?(cinder_boot)
          log = read_file(cinder_boot_log)
          if log != nil
            eputs(log)
          eputs(RED + "Bootstrap Cinder compile failed" + RESET)
          exit(1)
        codesign_ok(cinder_boot)
        cinder_previous = build_scratch_dir + "/cinder-previous"
        if executable?(cinder_bin) && !atomic_copy(cinder_bin, cinder_previous)
          die("could not keep a copy of " + cinder_bin)
        atomic_copy(cinder_boot, cinder_bin)
        sh_ok("chmod 755 " + shq(cinder_bin))
        cinder_self = build_scratch_dir + "/cinder-self"
        cinder_log = build_scratch_dir + "/cinder.log"
        cs_cmd = STAGE_CD + probe_env_prefix + "TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LEX64_TABLE=" + shq(lex_table_path) + " " + shq(stage1) + " compile " + shq(cinder_entry) + " --out " + shq(cinder_self) + " --release --no-debug --no-lto > " + shq(cinder_log) + " 2>&1"
        if !sh_ok(cs_cmd) || !regular_file?(cinder_self)
          log = read_file(cinder_log)
          if log != nil
            eputs(log)
          eputs(RED + "Cinder self-compile failed" + RESET)
          put_back_cinder(cinder_previous, cinder_bin)
          exit(1)
        if !codesign_ok(cinder_self)
          eputs(RED + "codesign failed for Cinder" + RESET)
          put_back_cinder(cinder_previous, cinder_bin)
          exit(1)
        atomic_copy(cinder_self, cinder_bin)
        sh_ok("chmod 755 " + shq(cinder_bin))
        if !names_this_checkout?(cinder_self)
          make_dirs(STAGE_STORE_DIR)
          atomic_copy(cinder_self, cinder_cached)
          sh_ok("chmod 755 " + shq(cinder_cached))
        << "    " + GREEN + "built " + RESET + " cinder " + DIM + aligned_ms(clock_ms() - cinder_started) + RESET

      << ""
      << BOLD + "==> Stage 2: Stage-1 binary compiles tungsten.w (zero-C Cinder)" + RESET
      stage2_started = clock_ms()
      s2_keys = probe_keys + []
      s2_vals = probe_vals + []
      s2_keys.push("TUNGSTEN_CLANG_OPT")
      s2_vals.push(bootstrap_compiler_clang_opt)
      # (as for stage 1: the lexer table's path is not part of the identity)
      s2_identity_env = env_kv_join(s2_keys, s2_vals)
      s2_keys.push("TUNGSTEN_LEX64_TABLE")
      s2_vals.push(lex_table_path)
      cinder_bin_sha = regular_file?(cinder_bin) ? file_sha(cinder_bin) : "missing"
      c_stage2_identity = Digest.sha256(c_stage1_identity + "\n" + file_sha(stage1) + "\n" + cinder_bin_sha + "\n" + c_stage1_sources_sha + "\n" + c_stage_cache_schema + "\n" + runtime_compile_key + "\n" + join_tab(stage_flags) + "\n" + env_or_empty("TUNGSTEN_MARCH_ARGS") + "\n" + AMBIENT_TOOLCHAIN + "\n" + s2_identity_env)
      c_stage2_cached = STAGE_STORE_DIR + "/c-vm-stage2-" + c_stage2_identity
      if !force_build && restore_stage(c_stage2_cached, stage2, stage2_ll)
        t2 = clock_ms()
        << "    " + GREEN + "CACHED" + RESET + " stage2 " + DIM + aligned_ms(t2 - stage2_started) + " (" + c_stage2_identity.slice(0, 16) + ")" + RESET
      else
        sh_ok("rm -f " + shq(stage2_ll))
        s2_force_env = force_build ? "TUNGSTEN_SHARD_CACHE=0 " : ""
        s2_env = env_prefix(s2_keys, s2_vals) + s2_force_env + "TUNGSTEN_LL_DIR=" + shq(stage_ll_dir) + " TUNGSTEN_LL_PATH=" + shq(stage2_ll) + " "
        stage2_log = build_scratch_dir + "/stage2.log"
        stage2_link = release_mode ? "" : " --no-lto"
        s2_cmd = STAGE_CD + s2_env + shq(stage1) + " compile " + shq(STAGE_ENTRY) + " --out " + shq(stage2) + STAGE_FLAGS_CMD + stage2_link + " > " + shq(stage2_log) + " 2>&1"
        s2_status = sh(s2_cmd)
        if s2_status != 0
          log = read_file(stage2_log)
          if log != nil
            eputs(log)
          eputs(RED + "Stage 2 failed" + RESET + " (exit " + s2_status.to_s + ")")
          exit(1)
        t2 = clock_ms()
        if !regular_file?(stage2)
          eputs(RED + "Stage 2 produced no output" + RESET + " " + DIM + "(" + stage2 + ")" + RESET)
          eputs("    " + DIM + "stage 1 binary at " + stage1 + " ran cleanly but didn't write the output file —" + RESET)
          eputs("    " + DIM + "likely emit_ir or link_binary in compiler/tungsten.w bottomed out under the" + RESET)
          eputs("    " + DIM + "C VM. Check " + stage2_log + " for cinder/runtime errors." + RESET)
          exit(1)
        publish_stage(stage2, stage2_ll, c_stage2_cached, "stage 2")
        << "    " + GREEN + "built " + RESET + " stage2 " + DIM + aligned_ms(t2 - stage2_started) + RESET

      << ""
      verify_started = clock_ms()
      verified = same_file_content?(stage1_ll, stage2_ll)
      stage_verified = verified
      verify_elapsed = clock_ms() - verify_started
      if verified
        << "    " + GREEN + "VERIFIED" + RESET + " " + DIM + "stage 1 .ll == stage 2 .ll (" + ms(verify_elapsed) + ")" + RESET
      else
        # Lenient local builds warn and ship stage 2 anyway (the developer
        # keeps an installed compiler); strict builds exit here.
        stage_identity_mismatch(stage1_ll, stage2_ll)

      << ""
      if pgo_build && target_triple == "" && !portable_mode
        pgo_binary = run_pgo_post_step(stage2, "C VM + PGO", build_scratch_dir, probe_env_prefix, STAGE_FLAGS_CMD, "")
        install_compiler(pgo_binary, "C VM + PGO", true)
      else
        install_compiler(stage2, "C VM", true)
  elsif use_spinel_bootstrap
    stage1 = build_scratch_dir + "/tungsten-stage1"
    stage2 = build_scratch_dir + "/tungsten-stage2"
    spinel_dir = ROOT + "/implementations/spinel"
    spinel_build_dir = spinel_dir + "/build"
    spinel_bootstrap = spinel_dir + "/bin/bootstrap"
    spinel_build_stage0 = spinel_dir + "/bin/build_stage0"
    spinel_runtime = spinel_build_dir + "/runtime-stage0.a"
    spinel_stage0_log = spinel_build_dir + "/build_stage0.log"
    spinel_stage0_status = spinel_build_dir + "/tungsten-stage0.status"
    spinel_stage1_ll = spinel_build_dir + "/stage1-spinel.ll"
    spinel_stage2_ll = spinel_build_dir + "/stage2-spinel.ll"
    spinel_stage2_ll_dir = spinel_build_dir + "/stage2-ll"
    spinel_stage2_status = spinel_build_dir + "/tungsten-stage2.status"
    spinel_env = ""
    if env_or_empty("TUNGSTEN_CLANG_OPT") == ""
      spinel_env = spinel_env + "TUNGSTEN_CLANG_OPT=-O1 "
    sp_gc = env_or_empty("SP_GC_DISABLE")
    spinel_env = spinel_env + "SP_GC_DISABLE=" + shq(sp_gc == "" ? "1" : sp_gc) + " "
    if force_build
      spinel_env = spinel_env + "TUNGSTEN_SPINEL_FORCE_STAGE0=1 "
    if fast_mode
      spinel_env = spinel_env + "TUNGSTEN_SPINEL_FAST=1 "

    if stage0_only
      << ""
      << BOLD + "==> Compiler: Spinel stage 0" + RESET
      stage0_started = clock_ms()
      if !sh_ok(spinel_env + shq(spinel_build_stage0) + " > " + shq(spinel_stage0_log) + " 2>&1")
        log = read_file(spinel_stage0_log)
        if log != nil
          eputs(log)
        eputs(RED + "Spinel stage0 preparation failed" + RESET)
        exit(1)
      t1 = clock_ms()
      t2 = t1
      stage0_status = "built"
      st = read_file(spinel_stage0_status)
      if st != nil
        stage0_status = st.strip
      if stage0_status == "cached"
        << "    " + GREEN + "CACHED" + RESET + " stage0 " + DIM + aligned_ms(t1 - stage0_started) + RESET
      else
        << "    " + GREEN + "built" + RESET + "  stage0 " + DIM + aligned_ms(t1 - stage0_started) + RESET
    elsif stage2_only
      << ""
      << BOLD + "==> Stage 2: Spinel stage-1 binary compiles tungsten.w" + RESET
      if !executable?(stage1)
        eputs(RED + "No Spinel stage-1 binary at " + stage1 + " — run full build first" + RESET)
        exit(1)
      if !sh_ok(spinel_env + shq(spinel_build_stage0) + " > /dev/null")
        eputs(RED + "Spinel stage0 preparation failed" + RESET)
        exit(1)
      make_dirs(spinel_stage2_ll_dir)
      tmp_ll = spinel_stage2_ll_dir + "/tungsten.ll"
      sh_ok("rm -f " + shq(tmp_ll))
      spinel_link = release_mode ? "" : " --runtime " + shq(spinel_runtime) + " --no-lto"
      s2_cmd = spinel_env + "TUNGSTEN_LL_DIR=" + shq(spinel_stage2_ll_dir) + " TUNGSTEN_LL_PATH=" + shq(tmp_ll) + " " + shq(stage1) + " compile compiler/tungsten.w" + spinel_link + STAGE_FLAGS_CMD + " --out " + shq(stage2)
      s2_status = sh(s2_cmd)
      if s2_status != 0
        eputs(RED + "Stage 2 failed" + RESET + " (exit " + s2_status.to_s + ")")
        exit(1)
      if regular_file?(tmp_ll)
        sh_ok("cp " + shq(tmp_ll) + " " + shq(spinel_stage2_ll))
      write_file(spinel_stage2_status, "built\n")
    else
      << ""
      label = stage1_only ? "Spinel bootstrap (stage 1 only)" : "Spinel bootstrap"
      << BOLD + "==> Compiler: " + label + RESET
      sp_env = spinel_env + "TUNGSTEN_SPINEL_STAGE2=" + shq(stage2) + " "
      if force_build
        sp_env = sp_env + "TUNGSTEN_SPINEL_FORCE_STAGE2=1 "
      if stage1_only
        sp_env = sp_env + "TUNGSTEN_SPINEL_STAGE1_ONLY=1 "
      if sh(sp_env + shq(spinel_bootstrap)) != 0
        eputs(RED + "Spinel bootstrap failed" + RESET)
        exit(1)

    if !stage0_only
      if regular_file?(spinel_stage1_ll)
        sh_ok("cp " + shq(spinel_stage1_ll) + " " + shq(stage1_ll))
      if regular_file?(spinel_stage2_ll)
        sh_ok("cp " + shq(spinel_stage2_ll) + " " + shq(stage2_ll))
      t1 = clock_ms()
      t2 = t1
      if stage1_only
        t2 = t1
      else
        << ""
        << BOLD + "==> Verify: stage 1 .ll == stage 2 .ll" + RESET
        verify_started = clock_ms()
        verified = same_file_content?(stage1_ll, stage2_ll)
        stage_verified = verified
        verify_elapsed = clock_ms() - verify_started
        if verified
          << "    " + GREEN + "VERIFIED" + RESET + " " + DIM + "stage 1 .ll == stage 2 .ll (" + ms(verify_elapsed) + ")" + RESET
        else
          eputs("    " + RED + "ERROR" + RESET + " stage 1 and stage 2 .ll differ!")
          if regular_file?(stage1_ll) && regular_file?(stage2_ll)
            eputs("    " + DIM + "stage 1 .ll: " + file_sha(stage1_ll) + RESET)
            eputs("    " + DIM + "stage 2 .ll: " + file_sha(stage2_ll) + RESET)
          else
            eputs("    " + DIM + "missing emitted .ll for one or both stages" + RESET)
          exit(1)
        t2 = clock_ms()
        stage2_status = "built"
        st = read_file(spinel_stage2_status)
        if st != nil
          stage2_status = st.strip
        if stage2_status == "built"
          << ""
        install_compiler(stage2, stage2_only ? "Spinel stage 2" : "Spinel", stage2_status == "built")
  else
    # ── Ruby bootstrap path (developer option --ruby) ───────────
    legacy_lex_table = lex_table_path
    stage1_input_paths = []
    stage1_input_paths.push("implementations/ruby")
    i = 0
    while i < compiler_source_paths.size
      stage1_input_paths.push(compiler_source_paths[i])
      i = i + 1
    stage1_input_paths.push("runtime")
    stage1_input_paths.push("bin/tungsten")
    stage1_input_paths.push("bin/commands/build.w")
    stage1_input_sha = tree_sha(stage1_input_paths)
    # The Ruby host compiles by absolute path, so these stages name the
    # checkout they were built in; its path is part of their key and they are
    # not shared between checkouts.
    stage1_sha = Digest.sha256(stage1_input_sha + ":" + runtime_compile_key + ":" + file_sha(legacy_lex_table) + ":" + env_or_empty("TUNGSTEN_CARRY_UNROLL") + ":" + ROOT + TUNING_KEY).slice(0, 16)
    stage1_cached = STAGE_STORE_DIR + "/ruby-stage1-" + stage1_sha

    if !stage2_only
      if !force_build && executable?(stage1_cached)
        sh_ok("cp " + shq(stage1_cached) + " " + shq(stage1))
        << ""
        << BOLD + "==> Stage 1: cached" + RESET + " " + DIM + "(" + stage1_sha + ")" + RESET
        t1 = clock_ms()
      else
        ruby_label = executable?(CUSTOM_RUBY) ? "custom Ruby" : "system Ruby"
        s1_env = toolchain_env_prefix + "TUNGSTEN_LL_DIR=" + shq(stage_ll_dir) + " TUNGSTEN_LL_PATH=" + shq(stage1_ll) + " "
        if executable?(CUSTOM_RUBY)
          custom_gem_dir = ROOT + "/build/ruby/lib/ruby/gems/4.0.0"
          s1_env = s1_env + "GEM_HOME=" + shq(custom_gem_dir) + " GEM_PATH=" + shq(custom_gem_dir) + " "
          s1_cmd = s1_env + shq(CUSTOM_RUBY) + " " + shq(GEM_EXE) + " " + shq(TUNGSTEN_W) + " -- compile -v " + shq(TUNGSTEN_W) + " --out " + shq(stage1) + STAGE_FLAGS_CMD
        else
          s1_cmd = s1_env + shq(GEM_EXE) + " " + shq(TUNGSTEN_W) + " -- compile -v " + shq(TUNGSTEN_W) + " --out " + shq(stage1) + STAGE_FLAGS_CMD
        << ""
        << BOLD + "==> Stage 1: " + ruby_label + " compiles tungsten.w" + RESET
        sh_ok("rm -f " + shq(stage1_ll))
        if sh(s1_cmd) != 0
          eputs(RED + "Stage 1 failed" + RESET)
          exit(1)
        if !codesign_ok(stage1)
          eputs(RED + "codesign failed for stage 1" + RESET)
          exit(1)
        atomic_copy(stage1, stage1_cached)
        t1 = clock_ms()
        << "    " + DIM + "Stage 1: " + aligned_ms(t1 - t0) + RESET
    else
      t1 = t0
      if !regular_file?(stage1)
        eputs(RED + "No stage-1 binary at " + stage1 + " — run full build first" + RESET)
        exit(1)
      << BOLD + "==> Skipping Stage 1" + RESET + " " + DIM + "(reusing " + stage1 + ")" + RESET

    if stage1_only
      t2 = t1
    else
      stage2_input_paths = []
      i = 0
      while i < compiler_source_paths.size
        stage2_input_paths.push(compiler_source_paths[i])
        i = i + 1
      stage2_input_paths.push("runtime")
      stage2_input_paths.push("bin/tungsten")
      stage2_input_paths.push("bin/commands/build.w")
      stage2_input_sha = tree_sha(stage2_input_paths)
      stage2_sha = Digest.sha256(stage1_sha + ":" + stage2_input_sha + ":" + bootstrap_compiler_clang_opt).slice(0, 16)
      stage2_cached = STAGE_STORE_DIR + "/ruby-stage2-" + stage2_sha

      if !force_build && executable?(stage2_cached)
        sh_ok("cp " + shq(stage2_cached) + " " + shq(stage2))
        << ""
        << BOLD + "==> Stage 2: cached" + RESET + " " + DIM + "(" + stage2_sha + ")" + RESET
        t2 = clock_ms()
      else
        << ""
        << BOLD + "==> Stage 2: Stage-1 binary compiles tungsten.w" + RESET
        sh_ok("rm -f " + shq(stage2_ll))
        s2_env = toolchain_env_prefix + "TUNGSTEN_LL_DIR=" + shq(stage_ll_dir) + " TUNGSTEN_LL_PATH=" + shq(stage2_ll) + " TUNGSTEN_CLANG_OPT=" + shq(bootstrap_compiler_clang_opt) + " "
        s2_status = sh(s2_env + shq(stage1) + " compile -v " + shq(TUNGSTEN_W) + " --out " + shq(stage2) + STAGE_FLAGS_CMD)
        if s2_status != 0
          eputs(RED + "Stage 2 failed" + RESET + " (exit " + s2_status.to_s + ")")
          exit(1)
        sh_ok("cp " + shq(stage2) + " " + shq(stage2_cached))
        t2 = clock_ms()
        << "    " + DIM + "Stage 2: " + aligned_ms(t2 - t1) + RESET
      << ""

      verify_started = clock_ms()
      verified = same_file_content?(stage1_ll, stage2_ll)
      stage_verified = verified
      verify_elapsed = clock_ms() - verify_started
      if verified
        << "    " + GREEN + "VERIFIED" + RESET + " " + DIM + "stage 1 .ll == stage 2 .ll (" + ms(verify_elapsed) + ")" + RESET
      else
        stage_identity_mismatch(stage1_ll, stage2_ll)

      if pgo_build && target_triple == "" && !portable_mode
        pgo_binary = run_pgo_post_step(stage2, "PGO", build_scratch_dir, probe_env_prefix, STAGE_FLAGS_CMD, "")
        install_compiler(pgo_binary, "PGO", true)
      else
        << ""
        install_compiler(stage2, "", true)

# ── Release artifacts (cross / portable) ────────────────────────

artifact_targets = []
artifact_cpus = []
artifact_release_flags = []
if !bit_only
  if portable_mode
    portable_target = target_triple != "" ? target_triple : (IS_DARWIN ? "x86_64-apple-macos" : "x86_64-unknown-linux-gnu")
    if !portable_target.starts_with?("x86_64-") && !portable_target.starts_with?("x86_64_")
      eputs("--portable is the x86-64 release set; target must be an x86_64 triple")
      exit(1)
    artifact_targets.push(portable_target)
    artifact_cpus.push("x86-64-v2")
    artifact_release_flags.push("1")
    artifact_targets.push(portable_target)
    artifact_cpus.push("x86-64-v3")
    artifact_release_flags.push("1")
  elsif target_triple != ""
    artifact_targets.push(target_triple)
    artifact_cpus.push(target_cpu_name == nil ? "" : target_cpu_name)
    artifact_release_flags.push(release_mode ? "1" : "0")

-> sanitize_target_label(target)
  out = ""
  i = 0
  while i < target.size
    c = target.slice(i, 1)
    ok = (c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "_" || c == "." || c == "+" || c == "-"
    out = out + (ok ? c : "_")
    i = i + 1
  out

# PGO executes an instrumented compiler built with the artifact's exact target
# and CPU flags. It therefore requires a matching host OS and architecture.
# Tagged CI deliberately assigns every release target to such a runner;
# cross-target builds must omit --pgo.
-> pgo_target_matches_host?(target)
  os_matches = (IS_DARWIN && str_has?(target, "apple")) || (IS_LINUX && str_has?(target, "linux"))
  if !os_matches
    return false
  host_arch = capture("uname -m").strip
  if host_arch == "x86_64" || host_arch == "amd64"
    return target.starts_with?("x86_64-") || target.starts_with?("x86_64_")
  if host_arch == "arm64" || host_arch == "aarch64"
    return target.starts_with?("arm64-") || target.starts_with?("arm64_") || target.starts_with?("aarch64-") || target.starts_with?("aarch64_")
  false

if artifact_targets.size > 0
  << ""
  << BOLD + "==> Release artifacts" + RESET
  ai = 0
  while ai < artifact_targets.size
    artifact_target = artifact_targets[ai]
    artifact_cpu = artifact_cpus[ai]
    artifact_release = artifact_release_flags[ai] == "1"
    cpu_label = artifact_cpu == "" ? "default" : artifact_cpu
    out_dir = ROOT + "/build/releases/" + sanitize_target_label(artifact_target) + "/" + cpu_label
    out_bin = out_dir + "/tungsten-compiler"
    make_dirs(out_dir)
    artifact_flags = ""
    if artifact_release
      artifact_flags = artifact_flags + " --release"
    artifact_flags = artifact_flags + (debug_enabled ? " --debug" : " --no-debug")
    artifact_flags = artifact_flags + " --target " + shq(artifact_target)
    if artifact_cpu != ""
      artifact_flags = artifact_flags + " --cpu " + shq(artifact_cpu)
    if target_sysroot != ""
      artifact_flags = artifact_flags + " --sysroot " + shq(target_sysroot)
    if fast_mode
      artifact_flags = artifact_flags + " --fast"
    artifact_opt = artifact_release ? "-O3" : "-O0"
    if fast_mode
      artifact_opt = artifact_opt + " -ffast-math"
    if pgo_build
      if !pgo_target_matches_host?(artifact_target)
        eputs(RED + "--pgo release artifacts require a matching host OS and architecture: " + artifact_target + RESET)
        exit(1)
      artifact_pgo_dir = build_scratch_dir + "/release-" + sanitize_target_label(artifact_target) + "-" + sanitize_target_label(cpu_label)
      pgo_binary = run_pgo_post_step(stage2, "release " + artifact_target + "/" + cpu_label, artifact_pgo_dir, probe_env_prefix, artifact_flags, "TUNGSTEN_MARCH_ARGS='' ")
      atomic_copy(pgo_binary, out_bin)
      sh_ok("chmod 755 " + shq(out_bin))
    else
      art_cmd = STAGE_CD + probe_env_prefix + "TUNGSTEN_MARCH_ARGS='' TUNGSTEN_CLANG_OPT=" + shq(artifact_opt) + " " + shq(COMPILER_BIN) + " compile " + shq(STAGE_ENTRY) + " --out " + shq(out_bin) + artifact_flags
      if sh(art_cmd) != 0
        eputs(RED + "Failed to build " + artifact_target + "/" + cpu_label + RESET)
        exit(1)
    if str_has?(artifact_target, "apple")
      if !codesign_ok(out_bin)
        eputs(RED + "Failed to ad-hoc sign " + artifact_target + "/" + cpu_label + RESET)
        exit(1)
    pgo_stamp = out_bin + ".pgo"
    if pgo_build
      atomic_write("tungsten-compiler-pgo-v1\nprofile=" + PGO_TRAINING_VERSION + "\ncompiler_sha256=" + file_sha(out_bin) + "\n", pgo_stamp)
    else
      sh_ok("rm -f " + shq(pgo_stamp))
    << "    " + GREEN + "built" + RESET + " " + project_relative_path(out_bin)

    # The artifact's compiler images. The host's own (below) are built for
    # this machine's CPU, so a package cannot ship those: these are the same
    # sources and the same release/no-LTO profile as `build-image`
    # (build_compiler_image in compiler/lib/driver/link.w), compiled for the
    # artifact's target and CPU and written beside it.
    # scripts/package-release.sh installs them as the package's
    # build/compiler-images, where the packaged compiler looks. Like the
    # artifact compiler (and build-image) they are compiled from the root by
    # relative path with TUNGSTEN_ROOT unset, so a package does not carry the
    # building checkout's path; their incremental entries live in the build
    # store under the compiler's usual keys.
    # Cinder, the packaged compiler's default backend, is built the same way:
    # the one in this checkout's bits/tungsten-cinder/bin is for this CPU too.
    image_out_dir = out_dir + "/compiler-images"
    make_dirs(image_out_dir)
    image_flags = " --release --no-debug --no-lto --target " + shq(artifact_target)
    if artifact_cpu != ""
      image_flags = image_flags + " --cpu " + shq(artifact_cpu)
    if target_sysroot != ""
      image_flags = image_flags + " --sysroot " + shq(target_sysroot)
    artifact_image_kinds = ["repl", "metal", "cinder"]
    ik = 0
    while ik < artifact_image_kinds.size
      image_kind = artifact_image_kinds[ik]
      ik = ik + 1
      image_source = compiler_dir_name + "/" + (image_kind == "repl" ? "repl" : "tungsten_" + image_kind) + ".w"
      image_out = image_out_dir + "/tungsten-" + image_kind
      image_label = image_kind + " compiler image"
      if image_kind == "cinder"
        image_source = "bits/tungsten-cinder/bin/cinder.w"
        image_out = out_dir + "/cinder"
        image_label = "cinder backend"
      image_log = build_scratch_dir + "/artifact-image-" + sanitize_target_label(cpu_label) + "-" + image_kind + ".log"
      image_cmd = STAGE_CD + probe_env_prefix + "TUNGSTEN_MARCH_ARGS='' TUNGSTEN_INCREMENTAL=1 TUNGSTEN_LL_PATH='' TUNGSTEN_CLANG_OPT=" + shq(artifact_opt) + " " + shq(COMPILER_BIN) + " compile " + shq(image_source) + " --out " + shq(image_out) + image_flags + " > " + shq(image_log) + " 2>&1"
      t_image = clock_ms()
      if !sh_ok(image_cmd) || !executable?(image_out)
        log = read_file(image_log)
        if log != nil
          eputs(log)
        eputs(RED + "Failed to build the " + image_label + " for " + artifact_target + "/" + cpu_label + RESET)
        exit(1)
      if str_has?(artifact_target, "apple")
        if !codesign_ok(image_out)
          eputs(RED + "Failed to ad-hoc sign the " + image_label + " for " + artifact_target + "/" + cpu_label + RESET)
          exit(1)
      << "    " + GREEN + "built" + RESET + " " + project_relative_path(image_out) + " " + DIM + ms(clock_ms() - t_image) + RESET
    ai = ai + 1

# ── Compiler images ─────────────────────────────────────────────
# The REPL (bin/wit) and Metal images are products of this build, never of a
# launch: delegate_compiler_image only execs what is installed in this
# checkout's build/compiler-images. Each is the compiler's own sources plus
# one wrapper, compiled by the compiler just installed, so it is fingerprinted
# by that compiler and those sources (with the flags and C toolchain) and kept
# in the store's compilers/: a checkout whose compiler and sources match
# installs the image instead of compiling it for a minute. A miss goes through
# the ordinary incremental compile (`build-image`).

t3 = t_runtime_start
t4 = t_runtime_end

# One fingerprint of every source the compiler and its images are built from,
# computed by the same script the worktree hook uses to find a compiler for a
# fresh checkout (bin/commands/store.sh), so the two can never disagree.
-> compiler_source_fingerprint
  cached = build_state[:source_fingerprint]
  if cached != nil
    return cached
  fp = ""
  if compiler_dir_name == "compiler"
    fp = capture("bash " + shq(STORE_SH) + " compiler-fingerprint " + shq(ROOT) + " 2>/dev/null").strip
    if fp.size != 64
      fp = ""
  build_state[:source_fingerprint] = fp
  fp

-> current_compiler_id
  id = build_state[:compiler_id]
  if id != nil
    return id
  if !executable?(COMPILER_BIN)
    return ""
  sidemap = COMPILER_BIN + ".sidemap"
  # an installed compiler is the signed copy; identify it by what is on disk
  id = "installed:" + file_sha(COMPILER_BIN) + ":" + (regular_file?(sidemap) ? file_sha(sidemap) : "missing:sidemap")
  build_state[:compiler_id] = id
  id

images_built = 0
image_ids = {}
if !stage0_only && !stage1_only && !bit_only
  << ""
  << BOLD + "==> Compiler images" + RESET
  image_dir = CHECKOUT_STATE_DIR + "/compiler-images"
  make_dirs(image_dir)
  # `build-image` always passes `--release --native --no-debug --no-lto`, so do
  # not leak `-g` from the default compiler stage flags into image links unless
  # the caller explicitly requested `--debug` or `TUNGSTEN_CLANG_OPT`.
  image_clang_opt = env_or_empty("TUNGSTEN_CLANG_OPT")
  if image_clang_opt == ""
    image_opt_level = release_mode ? "-O3" : "-O2"
    image_debug_part = debug_requested ? " -g" : ""
    image_fast_part = fast_mode ? " -ffast-math" : ""
    image_clang_opt = image_opt_level + image_debug_part + image_fast_part
  image_kinds = ["metal", "repl"]
  pending_images = []
  ii = 0
  while ii < image_kinds.size
    kind = image_kinds[ii]
    ii = ii + 1
    image = image_dir + "/tungsten-" + kind
    source_fp = compiler_source_fingerprint()
    image_store = ""
    image_key = ""
    if source_fp != "" && current_compiler_id() != ""
      image_key = Digest.sha256("compiler-image-v1\n" + kind + "\n" + current_compiler_id() + "\n" + source_fp + "\n" + image_clang_opt + "\n" + probe_env_kv + "\n" + env_or_empty("TUNGSTEN_MARCH_ARGS") + "\n" + runtime_compile_key + "\n" + AMBIENT_TOOLCHAIN + "\n" + tool_identity(runtime_cc) + TUNING_KEY)
      image_store = COMPILER_STORE_DIR + "/image-" + kind + "-" + image_key
      image_ids[kind] = image_key
    t_image = clock_ms()
    if image_store != "" && !force_build && executable?(image_store) && optional_cache_complete?(image_store + ".sidemap")
      store_renew([image_store, image_store + ".sidemap", image_store + ".sidemap.missing"])
      installed = same_file_content?(image_store, image) || atomic_copy(image_store, image)
      if installed
        if !regular_file?(image_store + ".sidemap") || !same_file_content?(image_store + ".sidemap", image + ".sidemap")
          restore_optional_file(image_store + ".sidemap", image + ".sidemap")
        << "    " + GREEN + "CACHED" + RESET + "  build/compiler-images/tungsten-" + kind + " " + DIM + ms(clock_ms() - t_image) + " (" + image_key.slice(0, 16) + ")" + RESET
        images_built = images_built + 1
        next
    pending_images.push({kind: kind, image: image, image_store: image_store, image_log: build_scratch_dir + "/image-" + kind + ".log"})

  if pending_images.size > 0
    image_force_env = force_build ? "TUNGSTEN_SHARD_CACHE=0 " : ""
    image_shard_env = pending_images.size > 1 ? "TUNGSTEN_SHARD_JOBS=8 TUNGSTEN_MIDEND_JOBS=4 " : ""
    image_procs = []
    image_starts = []
    # An image compile and the compiles it starts need several GB together.
    # TUNGSTEN_BUILD_JOBS=1 builds one image at a time.
    images_at_once = env_or_empty("TUNGSTEN_BUILD_JOBS") == "1" ? 1 : pending_images.size
    pi = 0
    while pi < pending_images.size
      while image_procs.size < pending_images.size && image_procs.size < pi + images_at_once
        next_image = pending_images[image_procs.size]
        image_cmd = "cd " + shq(ROOT) + " && TUNGSTEN_ROOT=" + shq(ROOT) + " " + probe_env_prefix + image_force_env + image_shard_env + "TUNGSTEN_CLANG_OPT=" + shq(image_clang_opt) + " " + shq(COMPILER_BIN) + " build-image " + next_image[:kind] + " > " + shq(next_image[:image_log]) + " 2>&1"
        sa = ["/bin/sh", "-c", image_cmd]
        image_starts.push(clock_ms())
        image_procs.push(Process.spawn(sa))
      item = pending_images[pi]
      kind = item[:kind]
      image = item[:image]
      image_store = item[:image_store]
      image_log = item[:image_log]
      status = image_procs[pi].wait
      if status == 0
        << "    " + GREEN + "built" + RESET + "   build/compiler-images/tungsten-" + kind + " " + DIM + ms(clock_ms() - image_starts[pi]) + RESET
        images_built = images_built + 1
        if image_store != "" && regular_file?(image)
          if names_this_checkout?(image) || names_this_checkout?(image + ".sidemap")
            << "    " + DIM + "note" + RESET + "    the " + kind + " image names " + ROOT + " and is not shared through the build store"
            image_ids[kind] = ""
          elsif !force_build && executable?(image_store) && optional_cache_complete?(image_store + ".sidemap")
            store_renew([image_store, image_store + ".sidemap", image_store + ".sidemap.missing"])
          else
            atomic_copy(image, image_store)
            publish_optional_file(image + ".sidemap", image_store + ".sidemap")
      else
        log = read_file(image_log)
        if log != nil
          eputs(log)
        eputs(RED + "failed to build the " + kind + " compiler image (status " + status.to_s + ", see " + image_log + ")" + RESET)
        exit(1)
      pi = pi + 1

# ── Bits ────────────────────────────────────────────────────────

bit_cross_target = bit_only && target_triple != ""
bit_darwin_target = bit_cross_target ? (str_has?(target_triple, "apple") || str_has?(target_triple, "darwin")) : IS_DARWIN
bit_program_flags = program_flags
bit_march_flags = march_flags
if bit_cross_target
  bit_program_flags = []
  if release_mode
    bit_program_flags.push("--release")
  bit_program_flags.push("--target")
  bit_program_flags.push(target_triple)
  if target_cpu_name != nil
    bit_program_flags.push("--cpu")
    bit_program_flags.push(target_cpu_name)
  if target_sysroot != ""
    bit_program_flags.push("--sysroot")
    bit_program_flags.push(target_sysroot)
  bit_program_flags.push(debug_enabled ? "--debug" : "--no-debug")
  if fast_mode
    bit_program_flags.push("--fast")
  bit_march_flags = target_cpu_name == nil ? [] : march(target_cpu_name, target_triple)

bit_clang_opt = env_or_empty("TUNGSTEN_BITS_CLANG_OPT")
if bit_clang_opt == ""
  bit_clang_opt = release_mode ? "-O3" : "-O0"
if fast_mode && !array_contains?(split_ws(bit_clang_opt), "-ffast-math")
  bit_clang_opt = bit_clang_opt + " -ffast-math"
link_flags = []
link_flags.push(bit_clang_opt)
link_flags.push(debug_enabled ? "-g" : "-DNDEBUG")
link_flags = link_flags + bit_march_flags
link_flags.push(lto_flag)
if bit_darwin_target
  link_flags.push("-Wl,-dead_strip")
else
  link_flags.push("-fuse-ld=lld")
  link_flags.push("-Wl,--gc-sections")
link_libs = []
if tls_flags.size > 0
  link_libs.push("-L" + openssl_prefix + "/lib")
  link_libs.push("-lssl")
  link_libs.push("-lcrypto")
link_libs = link_libs + http2_libs

runtime_dep_shas = []
i = 0
while i < runtime_dependency_files.size
  runtime_dep_shas.push(file_sha(runtime_dependency_files[i]))
  i = i + 1
# Optional native companions (graphics, media, sparse, ...) are linked by the
# compiler on demand, outside the base runtime archive. The package stamp must
# see their sources too, or a bridge-only edit incorrectly skips compilation.
companion_roots = [ROOT + "/core/runtime", RUNTIME_DIR]
companion_tree_key = tree_sha(companion_roots)
BIT_CROSS_TARGET = bit_cross_target
BIT_DARWIN_TARGET = bit_darwin_target
BIT_CLANG_OPT = bit_clang_opt
BIT_LINK_FLAGS = link_flags
BIT_LINK_LIBS = link_libs
PROGRAM_FLAGS = bit_program_flags
RELEASE_MODE = release_mode
DEBUG_REQUESTED = debug_requested
NO_DEBUG_REQUESTED = no_debug_requested
FORCE_BUILD = force_build
EXPLICIT_TARGET = native_mode || cpu_name != nil || target_triple != "" || portable_mode
CLI_BACKEND = cinder_requested ? "cinder" : (clang_requested ? "clang" : "")
runtime_key = Digest.sha256("native-companions-v1\n" + companion_tree_key + "\n" + runtime_dep_shas.join(":") + "\n" + join_tab(cc_flags) + "\n" + runtime_cc + "\n" + runtime_ar + "\n" + runtime_ranlib + "\n" + join_tab(link_flags) + "\n" + join_tab(link_libs))
BIT_RUNTIME_KEY = runtime_key

# The .w files an entry point reaches through relative or absolute `use` lines that lie outside the bit's own tree (a shared
# engine next door: `use ../../engine/notation`), transitively. Only used when the compiler reports no dependency file (the
# fallback manifest below); a real compile lists every file it read.
-> bit_external_uses(bit_path, entry)
  out = []
  seen = {}
  todo = [entry]
  root = bit_path + "/"
  while todo.size > 0
    f = todo.pop
    if seen.has_key?(f)
      next
    seen[f] = 1
    text = read_file(f)
    if text == nil
      next
    lines = text.split("\n")
    li = 0
    while li < lines.size
      l = lines[li].strip
      li = li + 1
      if l.slice(0, 4) != "use "
        next
      t = l.slice(4, l.size - 4).strip
      sp = t.index(" ")
      if sp != nil
        t = t.slice(0, sp)
      if t.slice(0, 1) != "." && t.slice(0, 1) != "/"
        next
      if t.slice(t.size - 2, 2) != ".w"
        t = t + ".w"
      if t.slice(0, 1) != "/"
        t = dirname_of(f) + "/" + t
      if !regular_file?(t)
        next
      t = capture("cd " + shq(dirname_of(t)) + " && pwd -P").strip + "/" + basename_of(t)
      if t.slice(0, root.size) != root && !out.include?(t)
        out.push(t)
      todo.push(t)
  out

# ── Bit executables in the build store ──────────────────────────
# A bit executable is stored under two fingerprints.
#
# The first (bit_static_key) covers what is known before compiling: the bit's name and entry point, its Bitfile and C
# includes, the compiler binary, the runtime and companion sources with their flags, the lexer tables and unit data the
# compiler reads, and every flag that reaches the compiler or clang. It names a directory, bits/<name>-<key>/.
#
# The second is a manifest of the sources the compiler actually read to build it: the entry, everything it `use`s, and
# the core and bit modules those pull in, each with the SHA-256 of its contents. The compiler writes that list
# (TUNGSTEN_DEPFILE); paths inside the toolchain root are recorded relative to it, so the manifest reads the same in any
# checkout. In the directory:
#     <M>.deps      a manifest (M is its digest)
#     <M>           the executable built from exactly those contents, if it names no checkout path
#     <M>@<P>       the executable, if it does (a baked __DIR__, a project outside the toolchain): P digests the paths
# A lookup takes the first manifest whose every row matches the files as they are in THIS checkout, so two worktrees with
# the same sources and compiler share one build, and a worktree where any file the bit reads differs (an edited
# core/string.w, a different argon) matches no manifest and builds its own. The bit's bin/<name> is a copy of the entry.

BIT_STORE_SCHEMA = "bit-store-v1"
bit_file_sha_memo = {}

-> memo_file_sha(path)
  cached = bit_file_sha_memo[path]
  if cached != nil
    return cached
  sha = file_sha(path)
  bit_file_sha_memo[path] = sha
  sha

-> bit_inside_toolchain?(bit_path)
  bit_path.starts_with?(ROOT + "/")

# Where an executable that names a checkout path is right: this toolchain root and this bit root.
-> bit_location_tag(bit_path)
  Digest.sha256(ROOT + "\n" + bit_path).slice(0, 16)

-> bit_static_key(bit_path, entry, name, runtime_key_arg, link_flags_arg, link_libs_arg, bit_clang_opt_arg, compiler_flags_arg, info_plist_text = "", backend = "")
  buf = StringBuffer(1024)
  buf << BIT_STORE_SCHEMA
  buf << "\n"
  buf << name
  buf << "\n"
  buf << (entry.starts_with?(bit_path + "/") ? entry.slice(bit_path.size + 1, entry.size - bit_path.size - 1) : entry)
  buf << "\n"
  buf << (bit_inside_toolchain?(bit_path) ? "toolchain:" + project_relative_path(bit_path) : "project")
  buf << "\n"
  buf << file_sha(bit_path + "/Bitfile")
  includes = bitfile_includes(bit_path)
  i = 0
  while i < includes.size
    inc = []
    inc.push(includes[i])
    buf << tree_sha(inc)
    i = i + 1
  buf << "\n"
  buf << memo_file_sha(COMPILER_BIN)
  buf << runtime_key_arg
  buf << memo_file_sha(ROOT + "/languages/tungsten/tungsten.lex64")
  buf << memo_file_sha(ROOT + "/data/unit_names.txt")
  buf << memo_file_sha(ROOT + "/data/units.tsv")
  buf << "\n"
  buf << join_tab(link_flags_arg)
  buf << "\n"
  buf << join_tab(link_libs_arg)
  buf << "\n"
  buf << bit_clang_opt_arg
  buf << "\n"
  buf << join_tab(compiler_flags_arg)
  buf << "\n"
  # the Info.plist embedded for an `app` line (bit_app_info_plist), by its contents
  # (absent, the key is what it was before this line existed)
  if info_plist_text != ""
    buf << "info-plist:" + Digest.sha256(info_plist_text) + "\n"
  if backend != "clang"
    buf << "backend:cinder\n"
    buf << memo_file_sha(ROOT + "/bits/tungsten-cinder/bin/cinder") + "\n"
    buf << env_or_empty("CINDER_LINKER") + "\n"
    buf << env_or_empty("CINDER_OPT_FLAGS") + "\n"
  else
    buf << "backend:clang\n"
  buf << probe_env_kv
  buf << "\n"
  buf << (BIT_CROSS_TARGET ? env_or_empty("TUNGSTEN_TARGET_MARCH_ARGS") : env_or_empty("TUNGSTEN_MARCH_ARGS"))
  buf << "\n"
  buf << PLATFORM
  buf << "\n"
  # A shared store can contain native executables from different Apple chips.
  if IS_DARWIN && (compiler_flags_arg.include?("--native") || compiler_flags_arg.include?("native"))
    buf << ccall("w_sysctl_str", "machdep.cpu.brand_string").to_s()
    buf << "\n"
  buf << tool_identity(runtime_cc)
  buf << "\n"
  buf << AMBIENT_TOOLCHAIN
  buf << TUNING_KEY
  Digest.sha256(buf.to_s).slice(0, 32)

# "r TAB path-relative-to-ROOT" or "a TAB absolute-path" for one source file.
-> bit_manifest_label(path)
  if path.starts_with?(ROOT + "/")
    return "r\t" + path.slice(ROOT.size + 1, path.size - ROOT.size - 1)
  if ROOT_REAL != "" && path.starts_with?(ROOT_REAL + "/")
    return "r\t" + path.slice(ROOT_REAL.size + 1, path.size - ROOT_REAL.size - 1)
  "a\t" + path

-> bit_manifest_path(label)
  tab = label.index("\t")
  if tab == nil
    return nil
  kind = label.slice(0, tab)
  rest = label.slice(tab + 1, label.size - tab - 1)
  if kind == "r"
    return ROOT + "/" + rest
  if kind == "a"
    return rest
  nil

# The manifest text for a list of source files: sorted "sha256 TAB label" rows under a header line.
-> bit_manifest_text(paths, complete)
  rows = []
  seen = {}
  i = 0
  while i < paths.size
    path = paths[i].strip
    i = i + 1
    if path == "" || seen.has_key?(path)
      next
    seen[path] = 1
    rows.push(memo_file_sha(path) + "\t" + bit_manifest_label(path))
  rows = rows.sort
  (complete ? "tungsten-bit-deps-v1 complete" : "tungsten-bit-deps-v1 partial") + "\n" + rows.join("\n") + "\n"

# Does every file a manifest lists have, here and now, the contents it lists?
-> bit_manifest_current?(text)
  lines = text.split("\n")
  if lines.size < 2 || !lines[0].starts_with?("tungsten-bit-deps-v1 ")
    return false
  i = 1
  while i < lines.size
    line = lines[i]
    i = i + 1
    if line == ""
      next
    tab = line.index("\t")
    if tab == nil
      return false
    path = bit_manifest_path(line.slice(tab + 1, line.size - tab - 1))
    if path == nil || memo_file_sha(path) != line.slice(0, tab)
      return false
  true

# The store executable for this bit as its sources are now, or nil. A manifest written without the compiler's
# dependency list ("partial": it covers only the bit's own tree) is honoured only for the location that wrote it.
-> bit_store_lookup(dir, bit_path)
  manifests = capture("ls " + shq(dir) + "/*.deps 2>/dev/null").split("\n")
  tag = bit_location_tag(bit_path)
  i = 0
  while i < manifests.size
    mpath = manifests[i].strip
    i = i + 1
    if mpath == ""
      next
    text = read_file(mpath)
    if text == nil || !bit_manifest_current?(text)
      next
    base = mpath.slice(0, mpath.size - 5)
    shared = text.starts_with?("tungsten-bit-deps-v1 complete\n")
    if shared && executable?(base) && optional_cache_complete?(base + ".sidemap")
      store_renew([base, base + ".sidemap", base + ".sidemap.missing", mpath])
      return base
    local_entry = base + "@" + tag
    if executable?(local_entry) && optional_cache_complete?(local_entry + ".sidemap")
      store_renew([local_entry, local_entry + ".sidemap", local_entry + ".sidemap.missing", mpath])
      return local_entry
  nil

# Publish a freshly compiled executable. Returns the store path, or "" when it could not be stored.
-> bit_store_publish(dir, bit_path, entry, built, depfile)
  make_dirs(dir)
  complete = false
  paths = []
  dep_text = depfile == "" ? nil : read_file(depfile)
  if dep_text != nil && dep_text.strip != ""
    paths = dep_text.split("\n")
    complete = true
  else
    # no dependency list (a compiler that does not write one): the bit's own tree and the files it reaches by path
    paths = tree_sha_files(bit_path) + bit_external_uses(bit_path, entry)
    paths.push(entry)
  text = bit_manifest_text(paths, complete)
  m = Digest.sha256(text).slice(0, 32)
  base = dir + "/" + m
  target = base
  if !complete || names_this_checkout?(built) || file_mentions?(built, bit_path + "/") || names_this_checkout?(built + ".sidemap") || file_mentions?(built + ".sidemap", bit_path + "/")
    target = base + "@" + bit_location_tag(bit_path)
  # The first complete entry stays. Two builders that both missed can produce different bytes for the same inputs
  # (a warm or a cold Core snapshot changes the code layout, not the behaviour), and replacing one entry under a
  # reader would pair one build's executable with the other's sidemap. The name already says which sources it was
  # built from, so a complete entry without its manifest only lacks the manifest. The caller installs the entry.
  # `--force` replaces it.
  if !FORCE_BUILD && executable?(target) && optional_cache_complete?(target + ".sidemap")
    store_renew([target, target + ".sidemap", target + ".sidemap.missing"])
    if !regular_file?(base + ".deps") && !atomic_write(text, base + ".deps")
      return ""
    return target
  if !atomic_copy(built, target)
    return ""
  sh_ok("chmod 755 " + shq(target))
  publish_optional_file(built + ".sidemap", target + ".sidemap")
  # the manifest last: a reader that finds it finds the executable and its sidemap
  if !atomic_write(text, base + ".deps")
    return ""
  target

# Beside the installed bin/<name> goes <name>.deps, the manifest of the store entry it is a copy of, and the copy is
# given the current time. The launchers (bin/tungsten.w ensure_bit_binary) run bin/<name> without asking this driver as
# long as no file in the manifest, and not the compiler, is newer than it.
-> bit_install_manifest(store_path, out_bin, renew_mtime = true)
  # <M> or <M>@<16 hex digits>: the manifest is <M>.deps either way
  base = store_path
  if base.size > 17 && base.slice(base.size - 17, 1) == "@"
    base = base.slice(0, base.size - 17)
  # The executable and its sidemap come from one entry: when the store kept another builder's entry, install it.
  if !same_file_content?(store_path, out_bin) && atomic_copy(store_path, out_bin)
    sh_ok("chmod 755 " + shq(out_bin))
    renew_mtime = true
  if regular_file?(store_path + ".sidemap")
    if !same_file_content?(store_path + ".sidemap", out_bin + ".sidemap")
      atomic_copy(store_path + ".sidemap", out_bin + ".sidemap")
  elsif regular_file?(store_path + ".sidemap.missing")
    sh_ok("rm -f " + shq(out_bin + ".sidemap"))
  if regular_file?(base + ".deps")
    if !same_file_content?(base + ".deps", out_bin + ".deps")
      atomic_copy(base + ".deps", out_bin + ".deps")
  else
    sh_ok("rm -f " + shq(out_bin + ".deps"))
  if renew_mtime
    sh_ok("touch " + shq(out_bin) + " " + shq(out_bin + ".deps") + " 2>/dev/null")

-> bit_compile_command(this_bit_root, entry, out_bin, bit_clang_opt_arg, compiler_flags_arg, toolchain_prefix, depfile, log_path, extra_env = "", info_plist_path = "")
  includes = bitfile_includes(this_bit_root)
  plist_flag = info_plist_path == "" ? "" : " --info-plist " + shq(info_plist_path)
  cross_march_env = BIT_CROSS_TARGET ? "TUNGSTEN_MARCH_ARGS='' " : ""
  common_env = probe_env_prefix + toolchain_prefix + cross_march_env + extra_env + "TUNGSTEN_CLANG_OPT=" + shq(bit_clang_opt_arg) + " TUNGSTEN_INCREMENTAL=0 TUNGSTEN_LINK_CACHE=1 TUNGSTEN_DEPFILE=" + shq(depfile) + " "
  sh_ok("rm -f " + shq(depfile))
  if bit_inside_toolchain?(this_bit_root)
    build_env = common_env + "BIT_HOME=bits "
    if includes.size > 0
      rel_includes = []
      ri = 0
      while ri < includes.size
        rel_includes.push(project_relative_path(includes[ri]))
        ri = ri + 1
      build_env = build_env + "TUNGSTEN_C_INCLUDES=" + shq(rel_includes.join(":")) + " "
    return STAGE_CD + build_env + shq(COMPILER_BIN) + " compile " + shq(project_relative_path(entry)) + " --out " + shq(out_bin) + flags_to_cmd(compiler_flags_arg) + plist_flag + " > " + shq(log_path) + " 2>&1"
  build_env = common_env + "TUNGSTEN_ROOT=" + shq(ROOT) + " BIT_HOME=" + shq(ROOT + "/bits") + " "
  if includes.size > 0
    build_env = build_env + "TUNGSTEN_C_INCLUDES=" + shq(includes.join(":")) + " "
  "cd " + shq(ROOT) + " && " + build_env + shq(COMPILER_BIN) + " compile " + shq(entry) + " --out " + shq(out_bin) + flags_to_cmd(compiler_flags_arg) + plist_flag + " > " + shq(log_path) + " 2>&1"

-> finish_bit_compile_result(this_bit_root, out_bin, log_path, ok, t_bit)
  bit_name = basename_of(this_bit_root)
  if !ok || !regular_file?(out_bin)
    reason = ""
    log = read_file(log_path)
    if log != nil
      log_lines = log.split("\n")
      j = 0
      while j < log_lines.size && reason == ""
        stripped = log_lines[j].strip
        if stripped != ""
          reason = stripped
        j = j + 1
    suffix = reason == "" ? "compilation failed" : "compilation failed: " + reason
    << "    " + DIM + "skip" + RESET + "    " + bit_name + " " + DIM + "(" + suffix + ")" + RESET
    return false
  sh_ok("chmod 755 " + shq(out_bin))
  << "    " + GREEN + "built" + RESET + "   " + project_relative_path(out_bin) + " " + DIM + ms(clock_ms() - t_bit) + RESET
  true

-> compile_bit(this_bit_root, entry, out_bin, bit_clang_opt_arg, compiler_flags_arg, toolchain_prefix, depfile, info_plist_path = "", backend = "")
  t_bit = clock_ms()
  bit_name = basename_of(this_bit_root)
  log_path = BUILD_SCRATCH_DIR + "/bit-" + bit_name + "-" + basename_of(out_bin) + ".log"
  extra_env = (FORCE_BUILD ? "TUNGSTEN_SHARD_CACHE=0 " : "") + bit_backend_env(backend)
  cmd = bit_compile_command(this_bit_root, entry, out_bin, bit_clang_opt_arg, compiler_flags_arg, toolchain_prefix, depfile, log_path, extra_env, info_plist_path)
  ok = sh_ok(cmd)
  finish_bit_compile_result(this_bit_root, out_bin, log_path, ok, t_bit)

# One executable of one bit: "skip" (bin/<name> is already the store entry for these sources), "store" (installed from
# the store without compiling), "built", or "failed".
-> build_bit_entry(bit_path, rec, toolchain_prefix)
  entry = bit_path + "/" + rec[:source]
  out_bin = bit_path + "/bin/" + rec[:name]
  entry_backend = bit_effective_backend(rec[:backend])
  entry_flags = bit_profile_flags(rec[:profile], PROGRAM_FLAGS, RELEASE_MODE, DEBUG_REQUESTED)
  entry_flags = bit_debug_flags(entry_flags, rec[:debug], DEBUG_REQUESTED || NO_DEBUG_REQUESTED)
  entry_flags = bit_native_flags(entry_flags, rec[:native], EXPLICIT_TARGET)
  entry_flags = bit_backend_flags(entry_flags, entry_backend)
  entry_clang_opt = bit_profile_clang_opt(rec[:profile], BIT_CLANG_OPT, env_or_empty("TUNGSTEN_BITS_CLANG_OPT"), RELEASE_MODE, DEBUG_REQUESTED, FAST_MODE)
  entry_clang_opt = bit_cflags_opt(entry_clang_opt, rec[:cflags], rec[:opt_level], env_or_empty("TUNGSTEN_BITS_CLANG_OPT"), RELEASE_MODE, DEBUG_REQUESTED)
  if !regular_file?(entry)
    return "missing"
  plist_text = bit_app_info_plist(bit_path, rec[:name])
  key = bit_static_key(bit_path, entry, rec[:name], BIT_RUNTIME_KEY, BIT_LINK_FLAGS, BIT_LINK_LIBS, entry_clang_opt, entry_flags, plist_text, entry_backend)
  dir = BIT_STORE_DIR + "/" + basename_of(rec[:name]) + "-" + key
  make_dirs(dirname_of(out_bin))
  if !FORCE_BUILD
    hit = bit_store_lookup(dir, bit_path)
    if hit != nil
      if executable?(out_bin) && !symlink?(out_bin) && same_file_content?(hit, out_bin)
        bit_install_manifest(hit, out_bin, false)
        << "    " + DIM + "skip" + RESET + "    " + project_relative_path(out_bin)
        return "skip"
      if atomic_copy(hit, out_bin)
        sh_ok("chmod 755 " + shq(out_bin))
        bit_install_manifest(hit, out_bin)
        << "    " + GREEN + "CACHED" + RESET + "  " + project_relative_path(out_bin) + " " + DIM + "(" + key.slice(0, 16) + ")" + RESET
        return "store"
  depfile = BUILD_SCRATCH_DIR + "/bit-" + basename_of(bit_path) + "-" + basename_of(rec[:name]) + ".deps"
  plist_path = write_bit_info_plist(bit_path, rec[:name], plist_text)
  if plist_path == nil
    return "failed"
  if !compile_bit(bit_path, entry, out_bin, entry_clang_opt, entry_flags, toolchain_prefix, depfile, plist_path, entry_backend)
    sh_ok("rm -f " + shq(depfile))
    return "failed"
  stored = bit_store_publish(dir, bit_path, entry, out_bin, depfile)
  sh_ok("rm -f " + shq(depfile))
  if stored == ""
    sh_ok("rm -f " + shq(out_bin + ".deps"))
    << "    " + DIM + "note" + RESET + "    " + project_relative_path(out_bin) + " could not be added to the build store (" + dir + ")"
  else
    bit_install_manifest(stored, out_bin)
  "built"

# ── macOS .app targets: `app "Name", executable: "exe", id: "org.example.name", icon: "res/icon.png",
#    documents: "ext1 ext2", version: "0.1", photos_usage: "why it adds to Photos", resources: "res/fonts res/x.dat",
#    sign: "Developer ID Application: Name (TEAMID)", entitlements: "res/app.entitlements",
#    provisioning_profile: "res/app.provisionprofile"`
#    in a Bitfile (2026-11-04; resources: 2026-11-21; signing: 2026-11-22) ─────────
-> bit_apps(bit_root)
  apps = []
  manifest = read_file(bit_root + "/Bitfile")
  if manifest == nil
    return apps
  lines = manifest.split("\n")
  i = 0
  while i < lines.size
    line = strip_bitfile_comment(lines[i]).strip
    i = i + 1
    if line.starts_with?("app ") || line.starts_with?("app\t")
      quoted = extract_quoted(line)
      if quoted.size == 0 || quoted[0] == ""
        die("Invalid app declaration in " + bit_root + "/Bitfile")
      name = quoted[0]
      exe = bit_option_value(line, "executable")
      if exe == nil || exe == ""
        die("An app needs executable: in " + bit_root + "/Bitfile")
      id = bit_option_value(line, "id")
      if id == nil || id == ""
        id = "local." + exe
      icon = bit_option_value(line, "icon")
      if icon == nil
        icon = ""
      docs = bit_option_value(line, "documents")
      if docs == nil
        docs = ""
      # package-relative files or directories copied into Contents/Resources/<basename>
      res = bit_option_value(line, "resources")
      resources = []
      if res != nil
        res.split(" ").each ->(r)
          if r.strip != ""
            if !bit_relative_path?(r.strip)
              die("App resources must be package-relative paths in " + bit_root + "/Bitfile")
            resources.push(r.strip)
      version = bit_option_value(line, "version")
      if version == nil || version == ""
        version = "0.1"
      # CFBundleVersion (the About panel's build): the Bitfile's build:, else the time of this build
      build = bit_option_value(line, "build")
      explicit_build = build == nil ? "" : build
      if build == nil || build == ""
        build = capture("date +%Y%m%d.%H%M").strip
      if !bit_relative_path?(exe) || (icon != "" && !bit_relative_path?(icon))
        die("App executable and icon must be package-relative paths in " + bit_root + "/Bitfile")
      photos = bit_option_value(line, "photos_usage")
      # Code signing: sign: names a keychain identity ("Developer ID Application: ..." or
      # "Apple Development: ..."; default "-", ad hoc), entitlements: a package-relative .plist and
      # provisioning_profile: a package-relative .provisionprofile embedded as
      # Contents/embedded.provisionprofile (2026-11-22)
      sign = bit_option_value(line, "sign")
      if sign == nil || sign == ""
        sign = "-"
      ents = bit_option_value(line, "entitlements")
      if ents == nil
        ents = ""
      prof = bit_option_value(line, "provisioning_profile")
      if prof == nil
        prof = ""
      if (ents != "" && !bit_relative_path?(ents)) || (prof != "" && !bit_relative_path?(prof))
        die("App entitlements and provisioning_profile must be package-relative paths in " + bit_root + "/Bitfile")
      apps.push({name: name, exe: exe, id: id, icon: icon, documents: docs, version: version, build: build, explicit_build: explicit_build, resources: resources, photos: photos, sign: sign, entitlements: ents, profile: prof})
  apps

-> plist_escape(s)
  s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

# The bundle's Info.plist, or (embedded) the one linked into the bare executable as its __TEXT,__info_plist section.
# The embedded one names the app (CFBundleName is what the menu bar shows for a bare executable) and has no icon,
# document types or package type, and its contents must not change between builds of the same sources: they key the
# bits store (bit_static_key), so its CFBundleVersion is the Bitfile's build:, else the version, never the build time.
-> app_info_plist(app, has_icon, embedded = false)
  b = StringBuffer(2048)
  b << "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  b << "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
  b << "<plist version=\"1.0\">\n<dict>\n"
  keys = ["CFBundleName", "CFBundleDisplayName", "CFBundleIdentifier", "CFBundleExecutable", "CFBundlePackageType", "CFBundleShortVersionString", "CFBundleVersion", "CFBundleInfoDictionaryVersion", "LSMinimumSystemVersion"]
  vals = [app[:name], app[:name], app[:id], basename_of(app[:exe]), "APPL", app[:version], app[:build], "6.0", "13.0"]
  if embedded
    keys = ["CFBundleName", "CFBundleDisplayName", "CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion", "CFBundleInfoDictionaryVersion", "LSMinimumSystemVersion"]
    vals = [app[:name], app[:name], app[:id], basename_of(app[:exe]), app[:version], app[:explicit_build] != "" ? app[:explicit_build] : app[:version], "6.0", "13.0"]
  i = 0
  while i < keys.size
    b << "  <key>" + keys[i] + "</key><string>" + plist_escape(vals[i]) + "</string>\n"
    i = i + 1
  b << "  <key>NSHighResolutionCapable</key><true/>\n"
  if app[:photos] != nil && app[:photos] != ""
    b << "  <key>NSPhotoLibraryAddUsageDescription</key><string>" + plist_escape(app[:photos]) + "</string>\n"
  if embedded
    b << "</dict>\n</plist>\n"
    return b.to_s
  if has_icon
    b << "  <key>CFBundleIconFile</key><string>" + plist_escape(app[:name]) + "</string>\n"
  # each document extension: a document type the app owns (Editor, LSHandlerRank Owner) and an exported type
  # <id>.<ext> (UTExportedTypeDeclarations) that names the extension, so Finder routes the files to the app (2026-11-04: an
  # extension alone left Finder's double-click unrouted to the program; the runtime's delegate takes application:openURLs:)
  exts = split_ws(app[:documents])
  if exts.size > 0
    b << "  <key>CFBundleDocumentTypes</key>\n  <array>\n"
    i = 0
    while i < exts.size
      uti = app[:id] + "." + exts[i]
      label = app[:name] + " document"
      if exts.size > 1
        label = app[:name] + " ." + exts[i] + " document"
      b << "    <dict><key>CFBundleTypeName</key><string>" + plist_escape(label) + "</string>"
      b << "<key>CFBundleTypeRole</key><string>Editor</string>"
      b << "<key>LSHandlerRank</key><string>Owner</string>"
      b << "<key>LSItemContentTypes</key><array><string>" + plist_escape(uti) + "</string></array>"
      b << "<key>CFBundleTypeExtensions</key><array><string>" + plist_escape(exts[i]) + "</string></array></dict>\n"
      i = i + 1
    b << "  </array>\n"
    b << "  <key>UTExportedTypeDeclarations</key>\n  <array>\n"
    i = 0
    while i < exts.size
      uti = app[:id] + "." + exts[i]
      label = app[:name] + " document"
      if exts.size > 1
        label = app[:name] + " ." + exts[i] + " document"
      b << "    <dict><key>UTTypeIdentifier</key><string>" + plist_escape(uti) + "</string>"
      b << "<key>UTTypeDescription</key><string>" + plist_escape(label) + "</string>"
      b << "<key>UTTypeConformsTo</key><array><string>public.data</string><string>public.content</string></array>"
      b << "<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>" + plist_escape(exts[i]) + "</string></array></dict></dict>\n"
      i = i + 1
    b << "  </array>\n"
  b << "</dict>\n</plist>\n"
  b.to_s

# The Info.plist to embed in the executable <name> of a bit, or "" when no `app` line names it (or off macOS). Running
# the bare executable then shows the app's name in the menu bar, as bin/<Name>.app does (2026-11-21).
-> bit_app_info_plist(bit_path, name)
  if !BIT_DARWIN_TARGET
    return ""
  apps = bit_apps(bit_path)
  i = 0
  while i < apps.size
    if basename_of(apps[i][:exe]) == basename_of(name)
      return app_info_plist(apps[i], false, true)
    i = i + 1
  ""

# Write that plist into this build's scratch directory for --info-plist: its path, "" for none, nil when it could not.
-> write_bit_info_plist(bit_path, name, text)
  if text == ""
    return ""
  path = BUILD_SCRATCH_DIR + "/info-plist-" + basename_of(bit_path) + "-" + basename_of(name) + ".plist"
  if !atomic_write(text, path)
    eputs(RED + "could not write " + path + RESET)
    return nil
  path

# bin/<Name>.app: Contents/MacOS/<exe> (the built executable), Contents/Info.plist, Contents/Resources/<Name>.icns (from a
# PNG with sips + iconutil), Contents/Resources/<basename> for each `resources:` path (mirrored with rsync), signed ad hoc. The app links the system frameworks it uses (AppKit, Metal, QuartzCore, …), which
# need no copying; nothing else is embedded.
-> bundle_app(bit_root, app)
  if !IS_DARWIN || !BIT_DARWIN_TARGET
    << "    " + DIM + "skip" + RESET + "    " + app[:name] + ".app " + DIM + "(macOS only)" + RESET
    return true
  t_app = clock_ms()
  exe = bit_root + "/bin/" + basename_of(app[:exe])
  if !executable?(exe)
    exe = bit_root + "/" + app[:exe]
  if !executable?(exe)
    eputs(RED + "app " + app[:name] + ": no executable " + app[:exe] + " (declare it with `executable` in the Bitfile)" + RESET)
    return false
  bundle = bit_root + "/bin/" + app[:name] + ".app"
  contents = bundle + "/Contents"
  make_dirs(contents + "/MacOS")
  make_dirs(contents + "/Resources")
  out_exe = contents + "/MacOS/" + basename_of(app[:exe])
  if !atomic_copy(exe, out_exe)
    return false
  sh_ok("chmod 755 " + shq(out_exe))
  has_icon = false
  if app[:icon] != ""
    src = bit_root + "/" + app[:icon]
    if !regular_file?(src)
      eputs(RED + "app " + app[:name] + ": no icon " + app[:icon] + RESET)
      return false
    set = "/tmp/tungsten-build-" + PID + "-" + app[:name] + ".iconset"
    sh_ok("rm -rf " + shq(set))
    make_dirs(set)
    sizes = [16, 32, 128, 256, 512]
    ok = true
    i = 0
    while i < sizes.size
      z = sizes[i]
      ok = ok && sh_ok("sips -z " + z.to_s + " " + z.to_s + " " + shq(src) + " --out " + shq(set + "/icon_" + z.to_s + "x" + z.to_s + ".png") + " >/dev/null 2>&1")
      ok = ok && sh_ok("sips -z " + (z * 2).to_s + " " + (z * 2).to_s + " " + shq(src) + " --out " + shq(set + "/icon_" + z.to_s + "x" + z.to_s + "@2x.png") + " >/dev/null 2>&1")
      i = i + 1
    ok = ok && sh_ok("iconutil -c icns " + shq(set) + " -o " + shq(contents + "/Resources/" + app[:name] + ".icns") + " >/dev/null 2>&1")
    if !ok
      eputs(RED + "app " + app[:name] + ": could not make the icon from " + app[:icon] + RESET)
      return false
    has_icon = true
  rs = app[:resources]
  ri = 0
  while rs != nil && ri < rs.size
    src = bit_root + "/" + rs[ri]
    dst = contents + "/Resources/" + basename_of(rs[ri])
    if !system("test -e " + shq(src))
      eputs(RED + "app " + app[:name] + ": no resource " + rs[ri] + RESET)
      return false
    copied = system("test -d " + shq(src)) ? sh_ok("rsync -a --delete " + shq(src + "/") + " " + shq(dst + "/")) : atomic_copy(src, dst)
    if !copied
      eputs(RED + "app " + app[:name] + ": could not copy resource " + rs[ri] + RESET)
      return false
    ri = ri + 1
  atomic_write(app_info_plist(app, has_icon), contents + "/Info.plist")
  atomic_write("APPL????", contents + "/PkgInfo")
  if !sign_app_bundle(bit_root, app, bundle)
    return false
  # everything above is replaced inside Contents/, which leaves the bundle directory's own mtime where it was, and that
  # is the date Finder and `ls bin` show for the app: give it this build's (the signature does not cover it)
  sh_ok("touch " + shq(bundle))
  # an app with document types tells Launch Services at once (its Info.plist's types, not the copy it cached at the last
  # launch), so Finder's double-click routes the files to it; harmless when it fails (it registers at its next launch)
  if app[:documents] != ""
    sh_ok("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f " + shq(bundle) + " >/dev/null 2>&1")
  << "    " + GREEN + "built" + RESET + "   " + project_relative_path(bundle) + " " + DIM + ms(clock_ms() - t_app) + RESET
  true

# Entitlements macOS honours only in a signature backed by a provisioning profile. AMFI kills an ad hoc
# signed process that claims one at launch ("The file is adhoc signed but contains restricted
# entitlements", AppleMobileFileIntegrityError -424), so an ad hoc build leaves them out.
-> restricted_entitlement?(key)
  key.starts_with?("com.apple.developer.") || key == "com.apple.application-identifier" || key == "application-identifier" || key == "keychain-access-groups" || key == "com.apple.security.application-groups"

-> entitlement_keys(text)
  keys = []
  rest = text
  while true
    k = rest.index("<key>")
    if k == nil
      return keys
    e = rest.index("</key>", k)
    if e == nil
      return keys
    keys.push(rest.slice(k + 5, e - k - 5).strip)
    rest = rest.slice(e + 6, rest.size - e - 6)
  keys

# Sign bin/<Name>.app: ad hoc by default; with the Bitfile's sign: identity, hardened runtime and a
# secure timestamp, its entitlements: and the provisioning_profile: embedded first. An ad hoc
# signature drops entitlements that need a profile (and says so) instead of building an app that
# cannot launch.
-> sign_app_bundle(bit_root, app, bundle)
  if !IS_DARWIN
    return true
  identity = app[:sign] == nil ? "-" : app[:sign]
  if app[:profile] != nil && app[:profile] != ""
    src = bit_root + "/" + app[:profile]
    if !regular_file?(src) || !atomic_copy(src, bundle + "/Contents/embedded.provisionprofile")
      eputs(RED + "app " + app[:name] + ": no provisioning profile " + app[:profile] + RESET)
      return false
  else
    sh_ok("rm -f " + shq(bundle + "/Contents/embedded.provisionprofile"))
  ents_arg = ""
  if app[:entitlements] != nil && app[:entitlements] != ""
    src = bit_root + "/" + app[:entitlements]
    text = read_file(src)
    if text == nil
      eputs(RED + "app " + app[:name] + ": no entitlements file " + app[:entitlements] + RESET)
      return false
    restricted = []
    entitlement_keys(text).each ->(k)
      if restricted_entitlement?(k)
        restricted.push(k)
    if identity == "-" && restricted.size > 0
      << "    " + DIM + "note" + RESET + "    " + app[:name] + ".app signed ad hoc without " + app[:entitlements] + DIM + " (" + restricted.join(", ") + " need sign: and provisioning_profile:)" + RESET
    else
      ents_arg = " --entitlements " + shq(src)
  opts = identity == "-" ? "" : " --options runtime --timestamp"
  if !sh_ok("codesign --force -s " + shq(identity) + opts + ents_arg + " " + shq(bundle) + " >/dev/null 2>&1")
    eputs(RED + "codesign failed for " + bundle + (identity == "-" ? "" : " (identity " + identity + ")") + RESET)
    return false
  true

-> bit_short_name(bit_path)
  name = basename_of(bit_path)
  if name.starts_with?("tungsten-")
    return name.slice(9, name.size - 9)
  name

<< ""
t5 = clock_ms()
bits_built = 0
bits_skipped = 0
bits_failed = 0
failed_bit_names = []

if skip_bits
  << BOLD + "==> Bits: skipped" + RESET
elsif bit_only
  short_name = bit_short_name(bit_root_found)
  << BOLD + "==> Building " + basename_of(bit_root_found) + RESET
  entries = bit_entry_points(bit_root_found)
  ei = 0
  while ei < entries.size
    outcome = build_bit_entry(bit_root_found, entries[ei], toolchain_env_prefix)
    ei = ei + 1
    if outcome == "skip" || outcome == "store"
      bits_skipped = bits_skipped + 1
    elsif outcome == "built"
      bits_built = bits_built + 1
    else
      if outcome == "missing"
        eputs(RED + "missing executable source in " + bit_root_found + RESET)
      exit(1)
  apps = bit_apps(bit_root_found)
  ai = 0
  while ai < apps.size
    if !bundle_app(bit_root_found, apps[ai])
      exit(1)
    ai = ai + 1
else
  << BOLD + "==> Bits: compiling entry points" + RESET
  bit_dirs = capture("find " + shq(ROOT + "/bits") + " -mindepth 1 -maxdepth 1 -type d 2>/dev/null | LC_ALL=C sort").split("\n")
  pending_bits = []
  bi = 0
  while bi < bit_dirs.size
    bit_path = bit_dirs[bi].strip
    bi = bi + 1
    eligible = bit_path != "" && file_directory?(bit_path + "/bin")
    if eligible
      entries = bit_entry_points(bit_path)
      ei = 0
      while ei < entries.size
        rec = entries[ei]
        ei = ei + 1
        entry = bit_path + "/" + rec[:source]
        out_bin = bit_path + "/bin/" + rec[:name]
        entry_backend = bit_effective_backend(rec[:backend])
        entry_flags = bit_profile_flags(rec[:profile], PROGRAM_FLAGS, RELEASE_MODE, DEBUG_REQUESTED)
        entry_flags = bit_debug_flags(entry_flags, rec[:debug], DEBUG_REQUESTED || NO_DEBUG_REQUESTED)
        entry_flags = bit_native_flags(entry_flags, rec[:native], EXPLICIT_TARGET)
        entry_flags = bit_backend_flags(entry_flags, entry_backend)
        entry_clang_opt = bit_profile_clang_opt(rec[:profile], BIT_CLANG_OPT, env_or_empty("TUNGSTEN_BITS_CLANG_OPT"), RELEASE_MODE, DEBUG_REQUESTED, FAST_MODE)
        entry_clang_opt = bit_cflags_opt(entry_clang_opt, rec[:cflags], rec[:opt_level], env_or_empty("TUNGSTEN_BITS_CLANG_OPT"), RELEASE_MODE, DEBUG_REQUESTED)
        if !regular_file?(entry)
          bits_skipped = bits_skipped + 1
          # A Bitfile without `executable` lines implies lib/<name>.w; a bit
          # that has neither is a library, not a failed
          # build. A declared executable whose source is missing still fails.
          if rec[:implied] != true
            bits_failed = bits_failed + 1
            failed_bit_names.push(basename_of(bit_path)) if !array_contains?(failed_bit_names, basename_of(bit_path))
            << "    " + RED + "missing" + RESET + " " + project_relative_path(entry)
        else
          plist_text = bit_app_info_plist(bit_path, rec[:name])
          key = bit_static_key(bit_path, entry, rec[:name], BIT_RUNTIME_KEY, BIT_LINK_FLAGS, BIT_LINK_LIBS, entry_clang_opt, entry_flags, plist_text, entry_backend)
          dir = BIT_STORE_DIR + "/" + basename_of(rec[:name]) + "-" + key
          make_dirs(dirname_of(out_bin))
          cached_done = false
          if !FORCE_BUILD
            hit = bit_store_lookup(dir, bit_path)
            if hit != nil
              if executable?(out_bin) && !symlink?(out_bin) && same_file_content?(hit, out_bin)
                bit_install_manifest(hit, out_bin, false)
                << "    " + DIM + "skip" + RESET + "    " + project_relative_path(out_bin)
                bits_skipped = bits_skipped + 1
                cached_done = true
              elsif atomic_copy(hit, out_bin)
                sh_ok("chmod 755 " + shq(out_bin))
                bit_install_manifest(hit, out_bin)
                << "    " + GREEN + "CACHED" + RESET + "  " + project_relative_path(out_bin) + " " + DIM + "(" + key.slice(0, 16) + ")" + RESET
                bits_skipped = bits_skipped + 1
                cached_done = true
          if !cached_done
            depfile = BUILD_SCRATCH_DIR + "/bit-" + basename_of(bit_path) + "-" + basename_of(rec[:name]) + ".deps"
            log_path = BUILD_SCRATCH_DIR + "/bit-" + basename_of(bit_path) + "-" + basename_of(out_bin) + ".log"
            plist_path = write_bit_info_plist(bit_path, rec[:name], plist_text)
            if plist_path == nil
              bits_skipped = bits_skipped + 1
              bits_failed = bits_failed + 1
              failed_bit_names.push(basename_of(bit_path)) if !array_contains?(failed_bit_names, basename_of(bit_path))
            else
              pending_bits.push({bit_path: bit_path, entry: entry, out_bin: out_bin, entry_clang_opt: entry_clang_opt, entry_flags: entry_flags, dir: dir, depfile: depfile, log_path: log_path, info_plist: plist_path, backend: entry_backend})

  if pending_bits.size > 0
    max_bit_jobs = 4
    if pending_bits.size < max_bit_jobs
      max_bit_jobs = pending_bits.size
    bit_shard_jobs = System.cpu_count / max_bit_jobs
    if bit_shard_jobs < 2
      bit_shard_jobs = 2
    if bit_shard_jobs > 8
      bit_shard_jobs = 8
    bit_extra_env = (FORCE_BUILD ? "TUNGSTEN_SHARD_CACHE=0 " : "") + (max_bit_jobs > 1 ? ("TUNGSTEN_SHARD_JOBS=" + bit_shard_jobs.to_s + " ") : "")
    bit_procs = Array.new(pending_bits.size)
    bit_starts = Array.new(pending_bits.size)
    next_launch = 0
    next_retire = 0
    while next_retire < pending_bits.size
      while next_launch < pending_bits.size && (next_launch - next_retire) < max_bit_jobs
        jb = pending_bits[next_launch]
        bcmd = bit_compile_command(jb[:bit_path], jb[:entry], jb[:out_bin], jb[:entry_clang_opt], jb[:entry_flags], toolchain_env_prefix, jb[:depfile], jb[:log_path], bit_extra_env + bit_backend_env(jb[:backend]), jb[:info_plist])
        bit_starts[next_launch] = clock_ms()
        bit_procs[next_launch] = Process.spawn(["/bin/sh", "-c", bcmd])
        next_launch = next_launch + 1
      rb = pending_bits[next_retire]
      rstatus = bit_procs[next_retire].wait
      ok = finish_bit_compile_result(rb[:bit_path], rb[:out_bin], rb[:log_path], rstatus == 0, bit_starts[next_retire])
      if !ok
        sh_ok("rm -f " + shq(rb[:depfile]))
        bits_skipped = bits_skipped + 1
        bits_failed = bits_failed + 1
        failed_bit_names.push(basename_of(rb[:bit_path])) if !array_contains?(failed_bit_names, basename_of(rb[:bit_path]))
      else
        stored = bit_store_publish(rb[:dir], rb[:bit_path], rb[:entry], rb[:out_bin], rb[:depfile])
        sh_ok("rm -f " + shq(rb[:depfile]))
        if stored == ""
          sh_ok("rm -f " + shq(rb[:out_bin] + ".deps"))
          << "    " + DIM + "note" + RESET + "    " + project_relative_path(rb[:out_bin]) + " could not be added to the build store (" + rb[:dir] + ")"
        else
          bit_install_manifest(stored, rb[:out_bin])
        bits_built = bits_built + 1
      next_retire = next_retire + 1

t6 = clock_ms()

if !bit_only && !stage0_only && !stage1_only && executable?(COMPILER_BIN)
  is_installable = installable_build && stage_verified && bits_failed == 0
  profile_text = "tungsten-compiler-build-v1\ncompiler_sha256=" + file_sha(COMPILER_BIN) + "\ninstallable=" + (is_installable ? "1" : "0") + "\nverified=" + (stage_verified ? "1" : "0") + "\nrelease=" + (release_mode ? "1" : "0") + "\ncpu=" + host_cpu_name + "\ndebug=" + (debug_enabled ? "1" : "0") + "\npgo=" + (pgo_build ? "1" : "0") + "\n"
  # the commit the compiler was built from (projects' `tungsten_main ..., compiler:` checks read it)
  built_from = root_git("rev-parse HEAD")
  if built_from != ""
    profile_text = profile_text + "commit=" + built_from + "\n"
  source_fp = compiler_source_fingerprint()
  if source_fp != ""
    profile_text = profile_text + "source=" + source_fp + "\n"
  # the bits that failed: `install` names them instead of calling this a dev build
  if failed_bit_names.size > 0
    profile_text = profile_text + "bits_failed=" + failed_bit_names.join(",") + "\n"
  atomic_write(profile_text, BUILD_PROFILE_PATH)

  # Tell other checkouts which compiler these sources build: the worktree
  # hook and the launcher (bin/commands/store.sh install-compiler) look a
  # fresh checkout's source fingerprint up here and install the compiler and
  # images it names, so a checkout never runs a compiler built from sources
  # other than its own. Only a verified, ordinary host build is recorded.
  compiler_id = build_state[:compiler_id]
  plain_build = stage_verified && !fast_mode && sanitize_flags.size == 0 && target_triple == "" && !portable_mode && TUNING_ENV == ""
  if plain_build && source_fp != "" && compiler_id != nil && !compiler_id.starts_with?("installed:") && executable?(COMPILER_STORE_DIR + "/" + compiler_id)
    record = "tungsten-compiler-record-v1\ncompiler=" + compiler_id + "\n"
    kinds = ["repl", "metal"]
    ki = 0
    while ki < kinds.size
      image_id = image_ids[kinds[ki]]
      if image_id != nil && image_id != "" && executable?(COMPILER_STORE_DIR + "/image-" + kinds[ki] + "-" + image_id) && optional_cache_complete?(COMPILER_STORE_DIR + "/image-" + kinds[ki] + "-" + image_id + ".sidemap")
        record = record + kinds[ki] + "=" + image_id + "\n"
      ki = ki + 1
    record = record + "release=" + (release_mode ? "1" : "0") + "\ncpu=" + host_cpu_name + "\ndebug=" + (debug_enabled ? "1" : "0") + "\npgo=" + (pgo_build ? "1" : "0") + "\n"
    make_dirs(COMPILER_STORE_DIR + "/by-source")
    atomic_write(record, COMPILER_STORE_DIR + "/by-source/" + source_fp)

if install_requested
  install_to_system_location()

if handoff_path != ""
  sh_ok("rm -f " + shq(handoff_path))

# ── Summary ─────────────────────────────────────────────────────

<< ""
if bit_only
  << BOLD + "==> Done" + RESET + " " + DIM + "(runtime " + ms(t4 - t3) + ", compile " + ms(t6 - t5) + ")" + RESET
else
  bits_summary = skip_bits ? "skipped" : bits_built.to_s + " built"
  if bits_skipped > 0
    bits_summary = bits_summary + ", " + bits_skipped.to_s + " skipped"
  if bits_failed > 0
    bits_summary = bits_summary + ", " + bits_failed.to_s + " failed"
  << BOLD + "==> Done" + RESET + " " + DIM + "(compiler " + ms(t2 - t0) + ", runtime " + ms(t4 - t3) + ", bits: " + bits_summary + " " + ms(t6 - t5) + ")" + RESET
<< ""
