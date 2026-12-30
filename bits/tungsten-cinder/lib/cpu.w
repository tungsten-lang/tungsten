# cinder/cpu — the machine Cinder generates code for.
#
# A `CinderCpu` names a chip (`apple-m6`, its variant `pro`/`max`/`ultra`, its
# generation 6) and carries the instruction features the backends may emit,
# under LLVM's feature names (`cssc`, `faminmax`, `lut`, `fp8`, ...).
#
# `native` reads both from the hardware rather than from a table: on macOS
# from `hw.optional.arm.FEAT_*`, `machdep.cpu.brand_string` and
# `hw.cpufamily`; on Linux from `/proc/cpuinfo`. A chip newer than the table
# below is still named from its brand string and still gets every feature its
# kernel reports. Named CPUs (`-mcpu=apple-m5`) use the feature sets LLVM
# defines for them, so output for another machine is reproducible.
#
# A `CinderTuning` is the per-chip performance profile: knobs the optimizer
# reads (today the inline thresholds). Its defaults are the generic values;
# `tungsten autotune --cinder` measures a chip and writes its profile to the
# build store (`autotune/cinder-<chip>.tune`), which Cinder then loads for that
# chip. `-mtune=CHIP` selects another chip's profile.

# hw.cpufamily -> chip, for when the brand string is unavailable. Sources:
# XNU osfmk/mach/machine.h (M1-M4), LLVM TargetParser/Host.cpp (M5), and the
# value an M6 reports (no public constant yet).
CINDER_APPLE_FAMILIES = {
  0x1b588bb3 => "apple-m1",
  0xda33d83d => "apple-m2",
  0xfa33415e => "apple-m3", 0x5f4dea93 => "apple-m3", 0x72015832 => "apple-m3",
  0x6f5129ac => "apple-m4", 0x17d5b93a => "apple-m4",
  0x1d5a87e8 => "apple-m5", 0xf76c5b1a => "apple-m5",
  0x6d0ccb0c => "apple-m6"
}

# Feature sets of named CPUs, as LLVM defines them (`clang -mcpu=X -###`).
CINDER_CPU_BASE_ARM = ["fp-armv8", "neon"]
CINDER_CPU_APPLE_M1 = ["aes", "complxnum", "crc", "dotprod", "fp16fml", "fullfp16", "jsconv", "lse", "pauth", "ras", "rcpc", "rdm", "sha2", "sha3"]
CINDER_CPU_APPLE_M2 = ["bf16", "fpac", "i8mm"]
CINDER_CPU_APPLE_M4 = ["sme", "sme2", "sme-f64f64", "sme-i16i64", "wfxt"]
CINDER_CPU_APPLE_M5 = ["cssc", "hbc", "mte", "sme2p1", "sme-b16b16", "sme-f16f16", "sve-b16b16"]
CINDER_CPU_APPLE_M6 = ["cpa", "faminmax", "fp8", "lut", "pauth-lr", "sme-f8f16", "sme-f8f32", "sme-lutv2"]
CINDER_CPU_BASE_X64 = ["sse2"]

# sysctl `hw.optional.arm.FEAT_<X>` names whose LLVM name is not just <x>
# lowercased with `_` -> `-`.
CINDER_SYSCTL_FEATURE_NAMES = {
  "CRC32" => "crc", "FHM" => "fp16fml", "FP16" => "fullfp16", "SHA256" => "sha2",
  "SHA512" => "sha3", "FCMA" => "complxnum", "JSCVT" => "jsconv", "LRCPC" => "rcpc",
  "LRCPC2" => "rcpc-immo", "RDM" => "rdm", "PAuth_LR" => "pauth-lr"
}

# Linux aarch64 `/proc/cpuinfo` Features names whose LLVM name differs.
CINDER_LINUX_FEATURE_NAMES = {
  "fp" => "fp-armv8", "asimd" => "neon", "atomics" => "lse", "fphp" => "fullfp16",
  "asimddp" => "dotprod", "asimdfhm" => "fp16fml", "lrcpc" => "rcpc", "crc32" => "crc",
  "asimdrdm" => "rdm", "fcma" => "complxnum", "jscvt" => "jsconv", "f8cvt" => "fp8",
  "paca" => "pauth"
}

+ CinderCpu
  ro :arch, :name, :variant, :generation, :family, :subfamily, :features

  -> new(@arch, @name, @features, @variant = "", @generation = 0, @family = 0, @subfamily = 0)

  -> has?(feature)
    @features[feature] == true

  # The chip's display name: "apple-m6", "apple-m6-pro", "generic".
  -> chip
    @variant == "" ? @name : (@name + "-" + @variant)

  -> feature_list
    out = []
    @features.keys.each ->(k)
      out.push(k) if @features[k] == true
    out.sort()

  # Apply LLVM-style `+feat,-feat` edits. Returns false on a malformed entry.
  -> apply_mattr(spec)
    return true if spec == nil || spec == ""
    parts = spec.split(",")
    i = 0
    while i < parts.size()
      p = parts[i].strip()
      if p.size() >= 2 && p.starts_with?("+")
        @features[p.slice(1, p.size() - 1)] = true
      elsif p.size() >= 2 && p.starts_with?("-")
        @features.delete(p.slice(1, p.size() - 1))
      elsif p != ""
        return false
      i += 1
    true

  # Everything that decides which instructions this CPU gets, for cache keys.
  -> identity
    @arch + ":" + chip() + ":" + feature_list().join(",")

-> cinder_feature_set(lists)
  fs = {}
  li = 0
  while li < lists.size()
    l = lists[li]
    i = 0
    while i < l.size()
      fs[l[i]] = true
      i += 1
    li += 1
  fs

# The generation N of an "Apple MN[ Pro|Max|Ultra]" brand string, or 0.
-> cinder_apple_generation(brand)
  return 0 if brand == nil || !brand.starts_with?("Apple M")
  i = 7
  n = 0
  while i < brand.size() && brand[i] >= "0" && brand[i] <= "9"
    n = n * 10 + brand[i].to_i()
    i += 1
  n

-> cinder_apple_variant(brand)
  return "" if brand == nil
  return "ultra" if brand.index(" Ultra") != nil
  return "max" if brand.index(" Max") != nil
  return "pro" if brand.index(" Pro") != nil
  ""

# A named CPU, or nil when the name is unknown. Names are LLVM's: `generic`,
# `apple-m1` .. `apple-m6` (and the matching `apple-a14` .. `apple-a20`).
-> cinder_named_cpu(arch, name)
  if arch == "x86_64"
    return CinderCpu.new(arch, "generic", cinder_feature_set([CINDER_CPU_BASE_X64])) if name == "generic" || name == "x86-64"
    return nil
  return CinderCpu.new(arch, "generic", cinder_feature_set([CINDER_CPU_BASE_ARM])) if name == "generic"
  aliases = {"apple-a14" => "apple-m1", "apple-a15" => "apple-m2", "apple-a16" => "apple-m3", "apple-a17" => "apple-m3", "apple-a18" => "apple-m4", "apple-a19" => "apple-m5", "apple-a20" => "apple-m6"}
  nm = aliases[name] != nil ? aliases[name] : name
  gen = nm.starts_with?("apple-m") ? nm.slice(7, nm.size() - 7).to_i() : 0
  return nil if gen < 1 || gen > 6
  lists = [CINDER_CPU_BASE_ARM, CINDER_CPU_APPLE_M1]
  lists.push(CINDER_CPU_APPLE_M2) if gen >= 2
  lists.push(CINDER_CPU_APPLE_M4) if gen >= 4
  lists.push(CINDER_CPU_APPLE_M5) if gen >= 5
  lists.push(CINDER_CPU_APPLE_M6) if gen >= 6
  CinderCpu.new(arch, nm, cinder_feature_set(lists), "", gen)

-> cinder_sysctl_feature_name(feat)
  mapped = CINDER_SYSCTL_FEATURE_NAMES[feat]
  mapped != nil ? mapped : feat.downcase().gsub("_", "-")

# The host as macOS reports it: every `hw.optional.arm.FEAT_*` set to 1.
-> cinder_detect_macos_arm64
  brand = ccall("w_sysctl_str", "machdep.cpu.brand_string")
  fam_raw = ccall("w_sysctl_int", "hw.cpufamily")
  sub_raw = ccall("w_sysctl_int", "hw.cpusubfamily")
  family = fam_raw == nil ? 0 : (fam_raw & 0xffffffff)
  subfamily = sub_raw == nil ? 0 : sub_raw
  gen = cinder_apple_generation(brand)
  name = gen > 0 ? ("apple-m" + gen.to_s()) : ""
  if name == ""
    fam_name = CINDER_APPLE_FAMILIES[family]
    name = fam_name != nil ? fam_name : "apple-unknown"
    gen = fam_name != nil ? fam_name.slice(7, fam_name.size() - 7).to_i() : 0
  fs = cinder_feature_set([CINDER_CPU_BASE_ARM])
  # The FEAT_* keys are the kernel's own list; ask for each one it can report
  # rather than trusting a table, so an unknown chip still gets what it has.
  probe = ["AES", "PMULL", "SHA1", "SHA256", "SHA512", "SHA3", "CRC32", "LSE", "LSE2", "RDM", "DotProd", "FHM", "FP16", "BF16", "EBF16", "I8MM", "FCMA", "JSCVT", "LRCPC", "LRCPC2", "FlagM", "FlagM2", "FRINTTS", "SB", "DPB", "DPB2", "PAuth", "PAuth2", "FPAC", "FPACCOMBINE", "PAuth_LR", "BTI", "DIT", "CSSC", "HBC", "WFxT", "RPRES", "AFP", "ECV", "LUT", "FAMINMAX", "FP8", "FPMR", "CPA", "CPA2", "MTE", "MTE2", "MTE4", "SME", "SME2", "SME2p1", "SME_F64F64", "SME_I16I64", "SME_F16F16", "SME_B16B16", "SME_LUTv2", "SME_F8F16", "SME_F8F32", "SVE_B16B16"]
  i = 0
  while i < probe.size()
    v = ccall("w_sysctl_int", "hw.optional.arm.FEAT_" + probe[i])
    fs[cinder_sysctl_feature_name(probe[i])] = true if v != nil && v != 0
    i += 1
  CinderCpu.new("arm64", name, fs, cinder_apple_variant(brand), gen, family, subfamily)

# The host as Linux reports it in /proc/cpuinfo.
-> cinder_detect_linux(arch)
  txt = read_file("/proc/cpuinfo")
  key = arch == "x86_64" ? "flags" : "Features"
  fs = cinder_feature_set([arch == "x86_64" ? CINDER_CPU_BASE_X64 : CINDER_CPU_BASE_ARM])
  if txt != nil
    lines = txt.split("\n")
    li = 0
    while li < lines.size()
      ln = lines[li]
      if ln.starts_with?(key)
        colon = ln.index(":")
        if colon != nil
          toks = ln.slice(colon + 1, ln.size() - colon - 1).strip().split(" ")
          ti = 0
          while ti < toks.size()
            t = toks[ti].strip()
            if t != ""
              mapped = arch == "x86_64" ? nil : CINDER_LINUX_FEATURE_NAMES[t]
              fs[mapped != nil ? mapped : t] = true
            ti += 1
        break
      li += 1
  CinderCpu.new(arch, "native", fs)

CINDER_HOST_CPU = []

# This machine's CPU, detected once per process.
-> cinder_host_cpu
  return CINDER_HOST_CPU[0] if CINDER_HOST_CPU.size() > 0
  arch = "arm64"
  on x86_64
    arch = "x86_64"
  cpu = nil
  on macos
    cpu = arch == "arm64" ? cinder_detect_macos_arm64() : cinder_named_cpu(arch, "generic")
  on linux
    cpu = cinder_detect_linux(arch)
  cpu = cinder_named_cpu(arch, "generic") if cpu == nil
  CINDER_HOST_CPU.push(cpu)
  cpu

# Resolve `-mcpu` / `-mattr` for a target. `mcpu` "" means `native` when the
# target is this host and `generic` otherwise, so a cross build never picks up
# the build machine's extensions. Returns nil (after printing why) for a name
# Cinder does not know or a native request for another machine.
-> cinder_resolve_cpu(arch, is_host, mcpu = "", mattr = "")
  name = (mcpu == nil || mcpu == "") ? (is_host ? "native" : "generic") : mcpu
  # Tungsten uses Clang-style -mcpu=CHIP+feat+noother. Apply these
  # before Cinder's optional -mattr overrides.
  parts = name.split("+")
  name = parts[0]
  cpu = nil
  if name == "native"
    if !is_host
      ccall("w_eputs", "cinder: -mcpu=native names this machine, not the " + arch + " target; pass a CPU name")
      return nil
    host = cinder_host_cpu()
    fs = {}
    host.features.keys.each ->(k)
      fs[k] = host.features[k]
    cpu = CinderCpu.new(host.arch, host.name, fs, host.variant, host.generation, host.family, host.subfamily)
  else
    cpu = cinder_named_cpu(arch, name)
    if cpu == nil
      ccall("w_eputs", "cinder: unknown CPU '" + name + "' for " + arch + " (known: generic, apple-m1 .. apple-m6)")
      return nil
  i = 1
  while i < parts.size()
    feature = parts[i]
    if feature.starts_with?("no")
      cpu.features.delete(feature.slice(2, feature.size() - 2))
    elsif feature != ""
      cpu.features[feature] = true
    i += 1
  if !cpu.apply_mattr(mattr)
    ccall("w_eputs", "cinder: malformed -mattr '" + mattr + "' (expected +feat,-feat)")
    return nil
  cpu

# ---- OS version -------------------------------------------------------------

# "27.2" -> "27.2.0"; keeps at most three numeric components.
-> cinder_normalize_os_version(v)
  parts = v.strip().split(".")
  out = []
  i = 0
  while i < parts.size() && out.size() < 3
    p = parts[i]
    j = 0
    while j < p.size() && p[j] >= "0" && p[j] <= "9"
      j += 1
    break if j == 0
    out.push(p.slice(0, j).to_i().to_s())
    break if j < p.size()
    i += 1
  out.push("0") if out.size() == 0
  while out.size() < 3
    out.push("0")
  out.join(".")

# The macOS release programs built here run on by default: MACOSX_DEPLOYMENT_TARGET
# when set (as clang honors it), else the running release.
-> cinder_host_macos_version
  dep = env("MACOSX_DEPLOYMENT_TARGET")
  return cinder_normalize_os_version(dep) if dep != nil && dep != ""
  v = ccall("w_sysctl_str", "kern.osproductversion")
  return cinder_normalize_os_version(v) if v != nil && v != ""
  v = capture("sw_vers -productVersion 2>/dev/null").strip()
  v != "" ? cinder_normalize_os_version(v) : "11.0.0"

# Mach-O's packed version: X.Y.Z -> X<<16 | Y<<8 | Z.
-> cinder_macho_version_u32(v)
  parts = cinder_normalize_os_version(v).split(".")
  (parts[0].to_i() << 16) | ((parts[1].to_i() & 255) << 8) | (parts[2].to_i() & 255)

# ---- Tuning profiles --------------------------------------------------------

CINDER_TUNING_KNOBS = ["inline-threshold-o1", "inline-threshold-o2", "inline-threshold-o3", "macho-text-align", "macho-loop-align", "macho-page-fit"]
# These tables describe throughput in femtoseconds per 64-bit word.
# Columns are LDP at leads 1,2,4 followed by LDR at the same leads.
# Rebuild with bench/schedule_profile.rb and the M3 Max schedule.csv.
CINDER_LOAD_ORDERS = ["ldp-1", "ldp-2", "ldp-4", "ldr-1", "ldr-2", "ldr-4"]
CINDER_M3_SUM = [74089, 76473, 75758, 74565, 74863, 75161]
CINDER_M3_XOR_SUM = [87857, 87976, 89049, 87619, 86486, 86665]
["macho-sum-", "macho-xor-", "elf-sum-", "elf-xor-"].each ->(prefix)
  CINDER_LOAD_ORDERS.each ->(order)
    CINDER_TUNING_KNOBS.push(prefix + order)

# Checked integer_schedule.rb and branch controls, in femtoseconds
# per operation. Each choice compares measurements of the same loop.
CINDER_M3_INTEGER = {
  "address-index" => 1523733,
  "address-pair" => 2079487,
  "carry-ahead" => 278473,
  "carry-interleave" => 277996,
  "data-branch" => 3434539,
  "data-select" => 645876,
  "mul1-madd" => 833035,
  "mul1-split" => 1116037,
  "mul4-madd" => 277042,
  "mul4-split" => 277042,
  "stable-branch" => 621200,
  "stable-select" => 641704
}
CINDER_M3_INTEGER.keys().each ->(name)
  CINDER_TUNING_KNOBS.push("macho-" + name)
  CINDER_TUNING_KNOBS.push("elf-" + name)

+ CinderTuning
  ro :chip, :source, :values

  -> new(@chip, @source = "builtin")
    @values = {"inline-threshold-o1" => 15, "inline-threshold-o2" => 75, "inline-threshold-o3" => 120}
    # Minimum alignment of live Mach-O text atoms after dead stripping.
    # Larger floors hurt other loops in the M3 Max placement sweep.
    @values["macho-text-align"] = @chip == "apple-m3-max" ? 16 : 4
    @values["macho-loop-align"] = @chip == "apple-m3-max" ? 8 : 4

    # Fit a three-quarter-page caller even when its entry lands early
    # in a page. Total padding is still limited to 1/64 of text.
    @values["macho-page-fit"] = @chip == "apple-m3-max" ? 12288 : 0

    m3 = @chip == "apple-m3" || @chip.starts_with?("apple-m3-")
    i = 0
    CINDER_M3_INTEGER.keys().each ->(name)
      @values["macho-" + name] = m3 ? CINDER_M3_INTEGER[name] : 0
      @values["elf-" + name] = 0
    while i < CINDER_LOAD_ORDERS.size()
      order = CINDER_LOAD_ORDERS[i]
      @values["macho-sum-" + order] = m3 ? CINDER_M3_SUM[i] : 0
      @values["macho-xor-" + order] = m3 ? CINDER_M3_XOR_SUM[i] : 0
      @values["elf-sum-" + order] = 0
      @values["elf-xor-" + order] = 0
      i += 1

  -> macho_text_alignment
    n = get("macho-text-align")
    n == 16 || n == 32 || n == 64 ? n : 4

  # Large callers on the M3 Max are sensitive to their start modulo 64.
  # Keep the ordinary floor for other chips and explicit alignment changes.
  -> macho_page_text_alignment
    floor = macho_text_alignment()
    @chip == "apple-m3-max" && floor == 16 && macho_loop_alignment() == 8 ? 64 : floor

  # Maximum extra bytes per atom. An explicit change to the alignment
  # profile disables page fitting. The linker also caps overall growth.
  -> macho_page_fit
    n = get("macho-page-fit")
    return 0 if @chip != "apple-m3-max" || macho_text_alignment() != 16 || macho_loop_alignment() != 8
    n > 0 && n <= 12288 ? n : 0

  # Both the object writer and the final linker must preserve the base
  # alignment. The writer guarantees eight bytes for compiled functions.
  -> macho_loop_alignment
    get("macho-loop-align") == 8 && macho_text_alignment() >= 8 ? 8 : 4

  # Keep the old selection for unmeasured targets, incomplete pairs
  # and ties within 2%. A profile changes order, never ISA legality.
  -> prefer?(macho, first, second, fallback = false)
    prefix = macho ? "macho-" : "elf-"
    x = get(prefix + first)
    y = get(prefix + second)
    return fallback if x == nil || y == nil || x <= 0 || y <= 0 || x > 1000000000 || y > 1000000000
    return true if x * 102 < y * 100
    return false if y * 102 < x * 100
    fallback

  # Score only complete profiles. Prefer fewer instructions when costs
  # are within 2%, then the smallest load lead (shorter live ranges).
  # A zero or invalid entry disables the model for that kernel.
  -> reduction_schedule(macho, mapped)
    prefix = (macho ? "macho-" : "elf-") + (mapped ? "xor-" : "sum-")
    costs = []
    best = 0
    CINDER_LOAD_ORDERS.each ->(order)
      cost = get(prefix + order)
      return [4, true] if cost <= 0 || cost > 1000000000
      costs.push(cost)
      best = cost if best == 0 || cost < best
    i = 0
    while costs[i] * 100 > best * 102
      i += 1
    [1 << (i % 3), i < 3]

  -> get(knob)
    @values[knob]

  # Read `knob=value` lines; unknown knobs and comments are ignored.
  -> load_text(txt)
    lines = txt.split("\n")
    i = 0
    while i < lines.size()
      ln = lines[i].strip()
      eq = ln.index("=")
      if !ln.starts_with?("#") && eq != nil
        k = ln.slice(0, eq).strip()
        v = ln.slice(eq + 1, ln.size() - eq - 1).strip()
        @values[k] = v.to_i() if CINDER_TUNING_KNOBS.include?(k) && v != ""
      i += 1
    self

  -> to_text
    out = "# cinder tuning profile for " + @chip + "\n"
    i = 0
    while i < CINDER_TUNING_KNOBS.size()
      out += CINDER_TUNING_KNOBS[i] + "=" + get(CINDER_TUNING_KNOBS[i]).to_s() + "\n"
      i += 1
    out

  -> identity
    @chip + "@" + to_text().split("\n").slice(1, CINDER_TUNING_KNOBS.size()).join(",")

-> cinder_tuning_store_dir
  store = env("TUNGSTEN_BUILD_STORE")
  if store == nil || store == ""
    th = env("TUNGSTEN_HOME")
    if th == nil || th == ""
      hm = env("HOME")
      th = (hm != nil && hm != "") ? (hm + "/.tungsten") : "/tmp/.tungsten"
    store = th + "/cache"
  store + "/autotune"

-> cinder_tuning_path(chip)
  cinder_tuning_store_dir() + "/cinder-" + chip + ".tune"

CINDER_TUNING_MEMO = {}

# The profile for `chip` ("apple-m6-pro"): CINDER_TUNE_FILE if set, else the
# store's profile for the chip, else for its base chip ("apple-m6"), else the
# builtin defaults.
-> cinder_tuning_for(chip)
  memo = CINDER_TUNING_MEMO[chip]
  return memo if memo != nil
  t = CinderTuning.new(chip)
  explicit = env("CINDER_TUNE_FILE")
  candidates = []
  if explicit != nil && explicit != ""
    candidates.push(explicit)
  else
    candidates.push(cinder_tuning_path(chip))
    parts = chip.split("-")
    candidates.push(cinder_tuning_path(parts[0] + "-" + parts[1])) if parts.size() >= 3
  i = 0
  while i < candidates.size()
    txt = read_file(candidates[i])
    if txt != nil
      t = CinderTuning.new(chip, candidates[i]).load_text(txt)
      break
    i += 1
  CINDER_TUNING_MEMO[chip] = t
  t
