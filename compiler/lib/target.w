# Compile-time target detection and predicate matching for platform guards.

# Which C compiler drives the final .ll → binary step (and compiles the
# runtime objects programs link). Explicit TUNGSTEN_CC wins. Otherwise prefer
# an LLVM clang >= 22 when one is installed: its loop vectorizer splits
# associative reductions (and vectorizes headerless-small-array reductions
# with natural alignment) where older clang's cost model declines, ~2.3x on
# such loops, matching rustc's LLVM 22. Falls back to plain `clang` (system
# default) when no newer clang is found, so other machines are unaffected.
# bin/commands/toolchain.sh is the same rule for the shell side of the
# toolchain (bootstrap, doctor, and build.w's runtime archive for the
# compiler itself); scripts/test-host-cc-rule.sh keeps the two in step.
host_cc_memo = {}

# Target layout/attribute probing shells out through clang twice. A compiler
# process normally targets one exact configuration for many files, so retain
# that answer in memory. The driver may additionally provide its compiler
# cache directory; native compilers then persist the checksummed answer for the
# current local civil day. The short lifetime deliberately bounds staleness
# for an auto-selected clang without running another subprocess merely to ask
# clang for its version before consulting the cache.
target_probe_cache_state = {
  entries: {},
  persistent_dir: nil,
  memory_hits: 0,
  disk_hits: 0,
  misses: 0,
  stores: 0,
  last_source: :none,
  native_memory_hits: 0,
  native_disk_hits: 0,
  native_misses: 0,
  native_stores: 0,
  last_native_source: :none
}

-> target_probe_cache_configure(dir)
  target_probe_cache_state[:persistent_dir] = dir
  nil

-> target_probe_cache_enabled?
  env("TUNGSTEN_TARGET_CACHE") != "0"

-> target_probe_disk_cache_enabled?
  target_probe_cache_state[:persistent_dir] != nil && env("TUNGSTEN_TARGET_DISK_CACHE") != "0" && runtime_identity() == "compiled-runtime"

-> target_probe_cache_field(value)
  text = value == nil ? "" : value.to_s()
  text.size().to_s() + ":" + text

-> target_probe_cache_key(cc, cross, march)
  text = StringBuffer(256)
  text << "target-probe-v1"
  text << target_probe_cache_field(cc)
  text << target_probe_cache_field(cross)
  text << target_probe_cache_field(march)
  text << target_probe_cache_field(env("TUNGSTEN_CC"))
  text << target_probe_cache_field(env("TUNGSTEN_TARGET"))
  text << target_probe_cache_field(env("TUNGSTEN_CPU"))
  text << target_probe_cache_field(env("TUNGSTEN_MARCH_ARGS"))
  text.to_s()

-> target_probe_cache_path(key)
  dir = target_probe_cache_state[:persistent_dir]
  if dir == nil
    return nil
  dir + "/target-probe-v1-" + wyhash64_hex_string(key) + ".twc"

-> target_probe_cache_today
  # A packed Date is an immediate WValue and is supported by the checksummed
  # compiler graph serializer. Comparing it directly gives the on-disk cache
  # a local-calendar-day lifetime without spawning `date` or adding a clock
  # conversion to the language surface.
  ccall("w_date_today")

-> target_probe_cache_entry_valid?(entry, key)
  type(entry) == "Hash" && entry[:version] == "target-probe-v1" && entry[:key] == key && entry[:day] == target_probe_cache_today() && type(entry[:datalayout]) == "String" && entry[:datalayout] != "" && type(entry[:triple]) == "String" && entry[:triple] != "" && type(entry[:fn_attrs]) == "String"

-> target_probe_cache_result(entry)
  {datalayout: entry[:datalayout], triple: entry[:triple], fn_attrs: entry[:fn_attrs]}

-> target_probe_cache_lookup(key)
  if !target_probe_cache_enabled?
    target_probe_cache_state[:last_source] = :disabled
    return nil
  entry = target_probe_cache_state[:entries][key]
  if entry != nil
    target_probe_cache_state[:memory_hits] = target_probe_cache_state[:memory_hits] + 1
    target_probe_cache_state[:last_source] = :memory
    return target_probe_cache_result(entry)
  if target_probe_disk_cache_enabled?
    path = target_probe_cache_path(key)
    loaded = ccall("w_core_cache_read", path)
    if target_probe_cache_entry_valid?(loaded, key)
      target_probe_cache_state[:entries][key] = loaded
      target_probe_cache_state[:disk_hits] = target_probe_cache_state[:disk_hits] + 1
      target_probe_cache_state[:last_source] = :disk
      return target_probe_cache_result(loaded)
  target_probe_cache_state[:misses] = target_probe_cache_state[:misses] + 1
  target_probe_cache_state[:last_source] = :miss
  nil

-> target_probe_cache_store(key, result)
  if !target_probe_cache_enabled? || result[:datalayout] == "" || result[:triple] == ""
    return result
  entry = {
    version: "target-probe-v1",
    key: key,
    day: target_probe_cache_today(),
    datalayout: result[:datalayout],
    triple: result[:triple],
    fn_attrs: result[:fn_attrs]
  }
  target_probe_cache_state[:entries][key] = entry
  if target_probe_disk_cache_enabled?
    path = target_probe_cache_path(key)
    if ccall("w_core_cache_write", path, entry) == true
      target_probe_cache_state[:stores] = target_probe_cache_state[:stores] + 1
  result

-> target_probe_cache_verbose_text
  source = target_probe_cache_state[:last_source]
  if source == :none
    return nil
  text = "  target probe cache: " + source.to_s() + " (" + target_probe_cache_state[:memory_hits].to_s() + " memory, " + target_probe_cache_state[:disk_hits].to_s() + " disk, " + target_probe_cache_state[:misses].to_s() + " misses)"
  native_source = target_probe_cache_state[:last_native_source]
  if native_source != :none
    text = text + "; native CPU " + native_source.to_s()
  text

# Native ARM flags need the selected compiler even for a frontend check.
# Keep the normal PATH search and cache only confirmed positive probes, on
# the same daily schedule as target layout. Never execute a path from disk.
-> target_tool_probe_key(kind, path)
  if !target_probe_cache_enabled?() || !target_probe_disk_cache_enabled?() || !path.starts_with?("/")
    return nil
  stat = file_stat_data(path, true)
  if stat == nil || stat.size() < 13 || stat[11] == nil || stat[12] == nil
    return nil
  "host-tool-v1:" + kind + target_probe_cache_field(path) + target_probe_cache_field(stat[7]) + target_probe_cache_field(stat[11]) + target_probe_cache_field(stat[12])

-> target_tool_confirmed?(key)
  if key == nil
    return false
  entry = ccall("w_core_cache_read", target_probe_cache_path(key))
  type(entry) == "Hash" && entry[:confirmed] == key && entry[:day] == target_probe_cache_today()

-> target_tool_confirm(key)
  if key != nil
    ccall("w_core_cache_write", target_probe_cache_path(key), {confirmed: key, day: target_probe_cache_today()})
  nil

-> target_homebrew_formula_prefix(formula)
  key = ("brew:" + formula).to_sym()
  cached = host_cc_memo[key]
  if cached != nil
    return cached
  probe = nil
  conventional = nil
  if formula == "llvm" && target_probe_disk_cache_enabled?()
    brew = capture("command -v brew 2>/dev/null").strip()
    if brew.ends_with?("/bin/brew")
      conventional = brew.slice(0, brew.size() - 9) + "/opt/llvm"
      probe = target_tool_probe_key("llvm-prefix", brew)
      if target_tool_confirmed?(probe) && file?(conventional + "/bin/clang")
        host_cc_memo[key] = conventional
        return conventional
  prefix = capture("brew --prefix " + formula + " 2>/dev/null").strip()
  if prefix == conventional
    target_tool_confirm(probe)
  host_cc_memo[key] = prefix
  prefix

# LLVM major version from a clang's --version banner ("clang version 23.1.5",
# "Ubuntu clang version 22.1.8"); 0 for Apple clang, whose numbering is not
# LLVM's, or anything unrecognised.
-> host_cc_llvm_major(cc)
  banner = capture("\"" + cc + "\" --version 2>/dev/null | head -n 1").strip()
  if banner == "" || banner.starts_with?("Apple")
    return 0
  at = banner.index("clang version ")
  if at == nil
    return 0
  i = at + 14
  digits = ""
  while i < banner.size() && banner.slice(i, 1) >= "0" && banner.slice(i, 1) <= "9"
    digits = digits + banner.slice(i, 1)
    i = i + 1
  if digits == "" || i >= banner.size() || banner.slice(i, 1) != "."
    return 0
  digits.to_i()

-> host_cc_usable?(cc)
  if capture("test -x \"" + cc + "\" && echo y").strip() != "y"
    return false
  key = target_tool_probe_key("llvm22", cc)
  if target_tool_confirmed?(key)
    return true
  if host_cc_llvm_major(cc) < 22
    return false
  target_tool_confirm(key)
  true

# The first LLVM clang >= 22 among: clang-N on PATH, highest N (up to 40)
# first; Homebrew's llvm; Homebrew's llvm@N, highest N first. Else `clang`.
-> host_c_compiler
  cc = env("TUNGSTEN_CC")
  if cc != nil && cc != ""
    return cc
  cached = host_cc_memo[:cc]
  if cached != nil
    return cached
  chosen = "clang"
  found = capture("v=40; while test $v -ge 22; do command -v clang-$v 2>/dev/null; v=$((v - 1)); done").split("\n")
  fi = 0
  while fi < found.size() && chosen == "clang"
    c = found[fi].strip()
    if c != "" && host_cc_usable?(c)
      chosen = c
    fi = fi + 1
  if chosen == "clang"
    prefix = target_homebrew_formula_prefix("llvm")
    if prefix != "" && host_cc_usable?(prefix + "/bin/clang")
      chosen = prefix + "/bin/clang"
  if chosen == "clang"
    brew_root = target_homebrew_formula_prefix("")
    if brew_root != ""
      versions = capture("ls -d \"" + brew_root + "\"/opt/llvm@* 2>/dev/null | sed 's/.*llvm@//' | grep -E '^\[0-9\]+$' | sort -rn").split("\n")
      vi = 0
      while vi < versions.size() && chosen == "clang"
        v = versions[vi].strip()
        if v != "" && host_cc_usable?(brew_root + "/opt/llvm@" + v + "/bin/clang")
          chosen = brew_root + "/opt/llvm@" + v + "/bin/clang"
        vi = vi + 1
  host_cc_memo[:cc] = chosen
  chosen

# Ask clang for this chip by name when possible. If its CPU table lags
# the host, keep native tuning and spell out the extra extensions. Cinder
# reads the host directly and does not depend on clang's CPU table.
native_cpu_memo = {}

# Both bootstrap stages must use the same kernel query. A sandbox can
# block the sysctl command while still allowing sysctlbyname.
-> target_apple_brand
  if native_cpu_memo[:brand] == nil
    if runtime_identity() in ("compiled-runtime" "tungsten-c")
      brand = ccall("w_sysctl_str", "machdep.cpu.brand_string")
      native_cpu_memo[:brand] = brand == nil ? "" : brand
    else
      native_cpu_memo[:brand] = capture("sysctl -n machdep.cpu.brand_string 2>/dev/null").strip()
  native_cpu_memo[:brand]

-> target_native_cpu_cache_key(cc)
  key = "native-arm-cpu-v4" + target_probe_cache_field(cc) + target_probe_cache_field(env("TUNGSTEN_CC"))
  on macos && arm64
    key += target_probe_cache_field(target_apple_brand())
  key

-> target_native_cpu_cache_path(key)
  dir = target_probe_cache_state[:persistent_dir]
  if dir == nil
    return nil
  dir + "/native-arm-cpu-v4-" + wyhash64_hex_string(key) + ".twc"

-> target_native_cpu_cache_entry_valid?(entry, key)
  type(entry) == "Hash" && entry[:version] == "native-arm-cpu-v4" && entry[:key] == key && entry[:day] == target_probe_cache_today() && type(entry[:flags]) == "String" && entry[:flags] != ""

-> target_native_cpu_cache_lookup(key)
  if !target_probe_cache_enabled?
    target_probe_cache_state[:last_native_source] = :disabled
    return nil
  entry = target_probe_cache_state[:entries][key]
  if target_native_cpu_cache_entry_valid?(entry, key)
    target_probe_cache_state[:native_memory_hits] = target_probe_cache_state[:native_memory_hits] + 1
    target_probe_cache_state[:last_native_source] = :memory
    return entry[:flags]
  if target_probe_disk_cache_enabled?
    loaded = ccall("w_core_cache_read", target_native_cpu_cache_path(key))
    if target_native_cpu_cache_entry_valid?(loaded, key)
      target_probe_cache_state[:entries][key] = loaded
      target_probe_cache_state[:native_disk_hits] = target_probe_cache_state[:native_disk_hits] + 1
      target_probe_cache_state[:last_native_source] = :disk
      return loaded[:flags]
  target_probe_cache_state[:native_misses] = target_probe_cache_state[:native_misses] + 1
  target_probe_cache_state[:last_native_source] = :miss
  nil

-> target_native_cpu_cache_store(key, flags)
  if !target_probe_cache_enabled? || flags == nil || flags == ""
    return flags
  entry = {version: "native-arm-cpu-v4", key: key, day: target_probe_cache_today(), flags: flags}
  target_probe_cache_state[:entries][key] = entry
  if target_probe_disk_cache_enabled?
    if ccall("w_core_cache_write", target_native_cpu_cache_path(key), entry) == true
      target_probe_cache_state[:native_stores] = target_probe_cache_state[:native_stores] + 1
  flags

-> native_arm_cpu_flags
  cached = native_cpu_memo[:flags]
  if cached != nil
    return cached
  cc = host_c_compiler()
  cache_key = target_native_cpu_cache_key(cc)
  cached = target_native_cpu_cache_lookup(cache_key)
  if cached != nil
    native_cpu_memo[:flags] = cached
    return cached
  flags = "-mcpu=native"
  target = detect_target()
  if target[:os] == "macos" && target[:arch] == "arm64"
    gen = apple_m_generation(target_apple_brand())
    name = "apple-m" + gen.to_s()
    if gen > 0 && host_cc_supports_mcpu?(name)
      flags = "-mcpu=" + name
    elsif gen >= 5
      flags = "-mcpu=native+sme2p1+sme-f16f16+sme-b16b16+cssc+wfxt+hbc"
  native_cpu_memo[:flags] = target_native_cpu_cache_store(cache_key, flags)
  native_cpu_memo[:flags]

# The generation N of an "Apple MN[ Pro|Max|Ultra]" brand string, or 0.
-> apple_m_generation(brand)
  return 0 if !brand.starts_with?("Apple M")
  i = 7
  n = 0
  while i < brand.size() && brand[i] >= "0" && brand[i] <= "9"
    n = n * 10 + brand[i].to_i()
    i += 1
  n

# A clean `-fsyntax-only` run prints nothing; an unknown -mcpu value is an
# error on both clang ("unsupported argument") and gcc ("unknown value").
-> host_cc_supports_mcpu?(cpu)
  cc = host_c_compiler()
  out = capture("\"" + cc + "\" -mcpu=" + cpu + " -fsyntax-only -x c /dev/null 2>&1")
  out.index("error") == nil

# LLVM's llvm.minimumnum/llvm.maximumnum intrinsics (IEEE-754-2019
# minimumNumber/maximumNumber: NaN treated as missing data) lower to single
# fminnm/fmaxnm instructions on AArch64. Probe by parsing+ISel'ing a module
# that calls the f64 form — an older host clang rejects it at parse with
# "unknown intrinsic", and the fused-pipeline reduce combine then keeps its
# boxed compare-select fallback. Memoized per process alongside the cc.
-> host_cc_supports_llvm_fminmaxnum?
  cached = host_cc_memo[:llvm_fminmaxnum]
  if cached != nil
    return cached == :yes
  if env("TUNGSTEN_BACKEND") != "clang"
    t = detect_target()
    if (t[:os] == "macos" && t[:arch] == "arm64") || (t[:os] == "linux" && (t[:arch] == "x86_64" || t[:arch] == "arm64"))
      host_cc_memo[:llvm_fminmaxnum] = :yes
      return true
  cc = host_c_compiler()
  probe = "declare double @llvm.maximumnum.f64(double, double)\ndefine double @w_probe(double %a, double %b) {\n  %r = call double @llvm.maximumnum.f64(double %a, double %b)\n  ret double %r\n}\n"
  out = capture("printf %s '" + probe + "' | \"" + cc + "\" -x ir - -S -o /dev/null 2>&1")
  ok = out.index("error") == nil && out.index("not found") == nil
  host_cc_memo[:llvm_fminmaxnum] = ok ? :yes : :no
  ok

# detect_target is called once per class definition and once per @on
# guard during lowering — 260+ times per compile of tungsten.w. Each
# uncached call spawns `uname -s` + `uname -m` subprocesses (~8ms each,
# ~2.2s per stage under the C VM bootstrap AND again in stage 2).
# The result is deterministic for the life of the process, so memoize.
# The cache is a top-level HASH mutated from inside the function —
# rebinding a top-level name from a function body does NOT write
# through in the compiled engine (it shadows locally), but mutating a
# container read from the global does.
detect_target_memo = {}

-> detect_target
  cached = detect_target_memo[:target]
  if cached != nil
    return cached
  # Cross-compilation: `on` guards, embedded-asm selection and the link recipe
  # describe the code-generation TARGET, so a `--target=<triple>` build reads
  # os/arch from the triple instead of asking the host. The same variable is
  # how an image that cannot spawn `uname` (wasm32-wasi) names itself.
  cross = env("TUNGSTEN_TARGET")
  if cross != nil && cross != ""
    detect_target_memo[:target] = target_from_triple(cross)
    return detect_target_memo[:target]
  os = "unknown"
  arch = "unknown"
  if runtime_identity() == "compiled-runtime"
    on macos
      os = "macos"
    on linux
      os = "linux"
    on freebsd
      os = "freebsd"
    on arm64
      arch = "arm64"
    on x86_64
      arch = "x86_64"
  if os == "unknown" || arch == "unknown"
    os_raw = capture("uname -s").strip()
    arch_raw = capture("uname -m").strip()

    case os_raw
    when "Darwin"
      os = "macos"
    when "Linux"
      os = "linux"
    when "FreeBSD"
      os = "freebsd"

    case arch_raw
    when "x86_64", "amd64"
      arch = "x86_64"
    when "arm64", "aarch64"
      arch = "arm64"

  features = detect_features(os, arch)
  # Native tuning, never inherited by target_from_triple or generic builds.
  # Use the same resolved -mcpu as the binary and Core cache keys.
  if os == "macos" && arch == "arm64" && env("TUNGSTEN_MARCH_ARGS") == "-mcpu=apple-m3"
    features.push("apple_m3_max") if target_apple_brand() == "Apple M3 Max"
  detect_target_memo[:target] = { os: os, arch: arch, features: features }
  detect_target_memo[:target]

# os/arch designators for an LLVM triple (`x86_64-apple-darwin`,
# `aarch64-unknown-linux-gnu`, `wasm32-wasi`, …). The arch is the first
# component; the os is recognised anywhere after it because the vendor
# component is optional.
-> target_from_triple(triple)
  parts = triple.split("-")
  arch = "unknown"
  case parts[0]
  when "x86_64", "amd64"
    arch = "x86_64"
  when "arm64", "aarch64", "arm64e"
    arch = "arm64"
  when "wasm32", "wasm64"
    arch = parts[0]

  os = "unknown"
  i = 1
  while i < parts.size()
    part = parts[i]
    if part.starts_with?("darwin") || part.starts_with?("macos")
      os = "macos"
    elsif part.starts_with?("linux")
      os = "linux"
    elsif part.starts_with?("freebsd")
      os = "freebsd"
    elsif part.starts_with?("wasi")
      os = "wasi"
    i += 1

  { os: os, arch: arch, features: detect_features(os, arch) }

# The last feature modifier wins, including explicit +nocssc overrides.
-> target_arm_cssc?(march)
  return false if march == nil || march == ""
  enabled = false
  flags = march.split(" ")
  i = 0
  while i < flags.size()
    parts = flags[i].split("+")
    if parts.size() > 0 && parts[0].starts_with?("-mcpu=")
      chip = parts[0].slice(6, parts[0].size() - 6)
      enabled = chip == "apple-a19" || chip == "apple-a20" || (chip.starts_with?("apple-m") && chip.slice(7, chip.size() - 7).to_i() >= 5)
    j = 1
    while j < parts.size()
      enabled = true if parts[j] == "cssc"
      enabled = false if parts[j] == "nocssc"
      j += 1
    i += 1
  enabled

-> detect_features(os, arch)
  features = []

  if os == "linux"
    if file?("/proc/sys/kernel/io_uring_disabled") || file?("/proc/sys/kernel/io_uring_group")
      features.push("io_uring")

  # Keep in sync with target.rb detect_features — an `@on(metal)` guard must
  # resolve identically under the Ruby and compiled bootstraps or byte-identity
  # can drift.
  if os == "macos"
    if file?("/System/Library/Frameworks/Metal.framework/Metal")
      features.push("metal")

  if arch == "arm64" && target_arm_cssc?(env("TUNGSTEN_MARCH_ARGS"))
    features.push("cssc")

  features

-> builtin_llvm_target_defaults(cross = nil)
  t = (cross != nil && cross != "") ? target_from_triple(cross) : detect_target()
  if t[:os] == "macos" && t[:arch] == "arm64"
    return {
      datalayout: "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32",
      triple: (cross != nil && cross != "") ? cross : "arm64-apple-macosx14.0.0"
    }
  if t[:os] == "macos" && t[:arch] == "x86_64"
    return {
      datalayout: "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128",
      triple: (cross != nil && cross != "") ? cross : "x86_64-apple-macosx14.0.0"
    }
  if t[:os] == "linux" && t[:arch] == "x86_64"
    return {
      datalayout: "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128",
      triple: (cross != nil && cross != "") ? cross : "x86_64-unknown-linux-gnu"
    }
  if t[:os] == "linux" && t[:arch] == "arm64"
    return {
      datalayout: "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32",
      triple: (cross != nil && cross != "") ? cross : "aarch64-unknown-linux-gnu"
    }
  { datalayout: "", triple: cross != nil ? cross : "" }

-> detect_llvm_target
  cc = host_c_compiler()
  # Cross-compilation: TUNGSTEN_TARGET (set by `--target=<triple>`) retargets
  # codegen. Probe the target's datalayout+triple by asking clang to lower an
  # empty TU FOR that triple — LLVM's codegen is fully retargetable. When an
  # explicit --cpu accompanies it, the same probe stamps target-cpu/features
  # for that target rather than leaking host attributes.
  cross = env("TUNGSTEN_TARGET")
  march = target_probe_march(cross)
  cache_key = target_probe_cache_key(cc, cross, march)
  cached = target_probe_cache_lookup(cache_key)
  if cached != nil
    return cached
  tflag = ""
  if cross != nil && cross != ""
    tflag = " --target=" + cross
  datalayout = ""
  triple = ""
  fn_attrs = ""
  raw_path = env("PATH")
  if (raw_path != nil && raw_path != "") || cc.starts_with?("/")
    out = capture("echo '' | " + cc + tflag + " -x c - -emit-llvm -S -o - 2>/dev/null")
    lines = out.replace("\r", "").split("\n")
    li = 0
    while li < lines.size()
      ln = lines[li]
      if datalayout == "" && ln.starts_with?("target datalayout = \"")
        q1 = ln.index("\"")
        if q1 != nil
          q2 = ln.index("\"", q1 + 1)
          if q2 != nil
            datalayout = ln.slice(q1 + 1, q2 - q1 - 1)
      elsif triple == "" && ln.starts_with?("target triple = \"")
        q1 = ln.index("\"")
        if q1 != nil
          q2 = ln.index("\"", q1 + 1)
          if q2 != nil
            triple = ln.slice(q1 + 1, q2 - q1 - 1)
      if datalayout != "" && triple != ""
        break
      li = li + 1
    if datalayout != "" && triple != ""
      fn_attrs = detect_target_fn_attrs(cross, march)
      return target_probe_cache_store(cache_key, { datalayout: datalayout, triple: triple, fn_attrs: fn_attrs })

  # Zero-C / empty-PATH fallback: synthesize canonical LLVM datalayout & triple
  # without invoking clang (do not persist into the clang-probed disk cache).
  defs = builtin_llvm_target_defaults(cross)
  res = { datalayout: defs[:datalayout], triple: defs[:triple], fn_attrs: "" }
  target_probe_cache_state[:entries][cache_key] = {
    version: "target-probe-v1", key: cache_key, day: target_probe_cache_today(),
    datalayout: res[:datalayout], triple: res[:triple], fn_attrs: ""
  }
  res

# Ask clang what target-cpu / target-features / tune-cpu it would stamp
# on C code compiled with -march=native on this host, and return them as
# an LLVM function-attribute fragment. The emitter reuses this on every
# Tungsten function so LTO can inline runtime helpers (which carry the
# same attribute set from clang -march=native) into Tungsten-emitted
# code.
#
# Implementation: compile a 1-line empty probe through the real C→IR
# front end, then grep the `attributes #0 = { ... }` block for the
# target-cpu / target-features / tune-cpu keys. This captures the
# BACKEND-EXPANDED feature set (e.g. auto-added +v8.1a…+v8.6a from
# +v8.6a), which is what the runtime's functions will actually carry.
# The driver-level `clang -###` output is a subset and won't match.
-> target_probe_march(cross = nil)
  # Match the march the binary is actually built with. tungsten.w resolves the
  # profile/target flags into TUNGSTEN_MARCH_ARGS before lowering, so emitted
  # functions and the runtime use the same configured CPU feature set.
  march = env("TUNGSTEN_MARCH_ARGS")
  if march == nil || march == ""
    if cross == nil || cross == ""
      host_arch = detect_target()[:arch]
      if host_arch == "x86_64" || host_arch == "amd64"
        march = "-march=native -mtune=native"
      else
        march = native_arm_cpu_flags()
  march

-> detect_target_fn_attrs(cross = nil, march = nil)
  cc = host_c_compiler()
  if march == nil
    march = target_probe_march(cross)
  target_flag = ""
  if cross != nil && cross != ""
    target_flag = " --target=" + cross
  script = "echo 'void __tungsten_probe(void){}' | " + cc
  script = script + target_flag + " -O3 " + march + " -S -emit-llvm -xc - -o - 2>/dev/null"
  out = capture(script)
  lines = out.replace("\r", "").split("\n")
  li = 0
  while li < lines.size()
    ln = lines[li]
    if ln.starts_with?("attributes #0 ")
      toks = ln.split(" ")
      kept = []
      ti = 0
      while ti < toks.size()
        tk = toks[ti]
        if tk.starts_with?("\"target-cpu\"=") || tk.starts_with?("\"target-features\"=") || tk.starts_with?("\"tune-cpu\"=")
          kept.push(tk)
        ti = ti + 1
      return kept.join(" ")
    li = li + 1
  ""

-> normalize_designator(name)
  if name in ("amd64" "intel")
    return "x86_64"
  if name == "aarch64"
    return "arm64"
  name

-> evaluate_target_predicate(node, target)
  case ast_kind(node)
  when :target_designator
    name = normalize_designator(node.name)
    return target[:os] == name || target[:arch] == name
  when :target_and
    return evaluate_target_predicate(node.left, target) && evaluate_target_predicate(node.right, target)
  when :target_or
    return evaluate_target_predicate(node.left, target) || evaluate_target_predicate(node.right, target)
  when :target_not
    return !evaluate_target_predicate(node.expression, target)

  false

-> target_matches?(predicate, capabilities, target)
  if !evaluate_target_predicate(predicate, target)
    return false
  capabilities.size().times ->
    if !target[:features].include?(capabilities[i])
      return false

  true

-> expand_on_guards(body, target)
  # First pass: collect guarded method names, detect duplicates
  guarded_names = {}
  body.size().times ->
    expr = body[i]
    if ast_kind(expr) == :on_guard
      if target_matches?(expr.predicate, expr.capabilities, target)
        expr.body.size().times ->
          inner = expr.body[j]
          if ast_kind(inner) in (:method_def :fn_def)
            name = inner.name
            if guarded_names.has_key?(name)
              raise "ambiguous platform guard: multiple guarded definitions of '" + name + "' match the current target"
            guarded_names[name] = true

  # Second pass: inline matching guards, drop overridden fallbacks
  result = []
  body.size().times ->
    expr = body[i]
    if ast_kind(expr) == :on_guard
      if target_matches?(expr.predicate, expr.capabilities, target)
        expr.body.size().times ->
          result.push(expr.body[j])
    else
      if ast_kind(expr) in (:method_def :fn_def) && guarded_names.has_key?(expr.name)
        nil
      else
        result.push(expr)

  result
