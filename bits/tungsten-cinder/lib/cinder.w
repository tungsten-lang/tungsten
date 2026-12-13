# cinder — Pure-Tungsten Native Backend, In-Process JIT (ARM64 & x86_64),
# and Direct Binary Mach-O 64 / ELF64 Object & Executable Compiler.

use ./version
use ./buf
use ./jit_mem
use ./par
use ./cpu
use ./a64
use ./x64
use ./macho64
use ./macho64_exec
use ./elf64
use ./opt_config
use ./wire_ir
use ./wire_opt
use ./wire_a64
use ./wire_x64
use ./c_to_wire
use ./a64_asm
use ./ll_parser
use ./ll_opt
use ./ll_const_run
use ./ll_a64
use ./ll_x64
use ./lto
use ./driver

# Compile a `WireFunc` into executable JIT memory for the current host architecture
# using an explicit `CinderOptConfig` (`-O0..-O3`, `--fast`, `-f[no-]<pass>`, etc.)
# and optional `WireModule` context (`wmod`, used for cross-function inlining).
# Returns `[fn_ptr_i64, code_bytes_i64, compile_us_i64]`.
-> wire_compile_func_opt(wf, opt_cfg, wmod = nil)
  cfg = opt_cfg != nil ? opt_cfg : CinderOptConfig.new(2)
  need_clone = cfg.opt_level > 0 || cfg.pass_enabled?("always-inline")
  wf_in = need_clone ? wf.clone() : wf
  tier = cfg.opt_level >= 1 ? 2 : 1
  res = nil
  if cinder_host_arch() == "x86_64"
    c = WireX64Compiler.new(wf_in, tier, cfg, wmod)
    res = c.compile()
  else
    c = WireA64Compiler.new(wf_in, tier, cfg, wmod)
    res = c.compile()
  cfg.print_report("wire-jit:" + wf.name) if cfg.print_passes
  res

# Encode a module in one slab. Local calls use PC-relative relocations so forward
# references and recursion never resolve to an older entry in G_WIRE_JIT_SYMS.
# Returns `{func_name => [fn_ptr_i64, code_bytes_i64, compile_us_i64]}`.
-> wire_compile_module_opt(wmod, opt_cfg = nil)
  cfg = opt_cfg != nil ? opt_cfg : CinderOptConfig.new(2)
  # Clone the module so bottom-up optimization & transitive inlining (`A -> B -> C`) optimize
  # callees in-place before callers inline them, without mutating the caller's input `wmod`!
  need_clone = cfg.opt_level > 0 || cfg.pass_enabled?("always-inline")
  opt_mod = wmod
  if need_clone
    opt_mod = WireModule.new(wmod.name)
    mi = 0
    while mi < wmod.functions.size()
      opt_mod.add_func(wmod.functions[mi].clone())
      mi += 1
  compiled = {}
  offsets = {}
  opt_mod.functions.each ->(wf)
    if offsets[wf.name] != nil
      raise "Cinder JIT: duplicate function " + wf.name
    offsets[wf.name] = -1
  x64 = cinder_host_arch() == "x86_64"
  tier = cfg.opt_level >= 1 ? 2 : 1
  code = ByteBuf.new(512)
  calls = []
  ok = true
  fi = 0
  while fi < opt_mod.functions.size()
    wf = opt_mod.functions[fi]
    fi += 1
    t0 = ccall_nobox("__w_clock_ns_raw") ## i64
    code.align_to(16)
    offsets[wf.name] = code.len
    encoder = x64 ? WireX64Compiler.new(wf, tier, cfg, opt_mod, offsets) : WireA64Compiler.new(wf, tier, cfg, opt_mod, offsets)
    ok = false if !encoder.encode()
    asm = encoder.a
    ri = 0
    while ri < asm.rel_off.size()
      calls.push([code.len + asm.rel_off[ri], asm.rel_sym[ri]])
      ri += 1
    code.put_buf(asm.buf)
    t1 = ccall_nobox("__w_clock_ns_raw") ## i64
    compiled[wf.name] = [0, asm.byte_len(), (t1 - t0) / 1000]

  # The 64 MiB slab fits both ARM64 BL and x86-64 CALL rel32 ranges.
  if ok && code.len > 0 && code.len <= CINDER_JIT_SLAB_SIZE
    calls.each ->(site)
      off = site[0]
      delta = offsets[site[1]] - off
      code.patch_u32_le(off, x64 ? (delta - 4) : (0x94000000 | ((delta >> 2) & 0x03FFFFFF)))
    base = cinder_jit_emit_buf(code)
    if base != 0
      opt_mod.functions.each ->(wf)
        compiled[wf.name][0] = wire_register_jit_sym(wf.name, base + offsets[wf.name])
  cfg.print_report("wire-module") if cfg.print_passes
  compiled

# Compile a `WireFunc` into executable JIT memory for the current host architecture
# (`"arm64"` -> `WireA64Compiler`, `"x86_64"` -> `WireX64Compiler`).
# `tier`:
#   - `1`: Blazing-fast single-pass baseline compile (`-O0` + `always-inline` only; does NOT mutate `wf`!).
#   - `2`: Full optimizing second-pass compile (`-O2`: inlining, constant folding/hoisting, slot SROA,
#          jump threading, LICM/GVN, Granlund-Montgomery strength reduction, carry chains & SIMD).
# Returns `[fn_ptr_i64, code_bytes_i64, compile_us_i64]`.
-> wire_compile_func_tier(wf, tier)
  cfg = cinder_opt_from_env(tier >= 2 ? 2 : 0)
  need_clone = tier >= 2 || cfg.opt_level > 0
  wf_in = need_clone ? wf.clone() : wf
  if cinder_host_arch() == "x86_64"
    c = WireX64Compiler.new(wf_in, tier, cfg)
    return c.compile()
  c = WireA64Compiler.new(wf_in, tier, cfg)
  c.compile()

-> wire_compile_func(wf)
  wire_compile_func_tier(wf, 2)

# Cross-architecture byte-only WIRE compilation with explicit `CinderOptConfig`.
# Returns `[ok_bool, ByteBuf]`.
-> wire_encode_func_for_arch_opt(wf, arch, opt_cfg, wmod = nil)
  cfg = (opt_cfg != nil ? opt_cfg : CinderOptConfig.new(2)).for_arch(arch)
  need_clone = cfg.opt_level > 0 || cfg.pass_enabled?("always-inline")
  wf_in = need_clone ? wf.clone() : wf
  tier = cfg.opt_level >= 1 ? 2 : 1
  if arch == "x86_64"
    cx = WireX64Compiler.new(wf_in, tier, cfg, wmod)
    ok = cx.encode()
    return [ok, cx.a.buf]
  ca = WireA64Compiler.new(wf_in, tier, cfg, wmod)
  ok = ca.encode()
  [ok, ca.a.buf]

# Cross-architecture byte-only WIRE compilation (for cross-testing both backends on any host!).
# Returns `[ok_bool, ByteBuf]`.
-> wire_encode_func_for_arch_tier(wf, arch, tier)
  cfg = cinder_opt_from_env(tier >= 2 ? 2 : 0).for_arch(arch)
  wf_in = (tier >= 2 || cfg.opt_level > 0) ? wf.clone() : wf
  if arch == "x86_64"
    cx = WireX64Compiler.new(wf_in, tier, cfg)
    ok = cx.encode()
    return [ok, cx.a.buf]
  ca = WireA64Compiler.new(wf_in, tier, cfg)
  ok = ca.encode()
  [ok, ca.a.buf]

-> wire_encode_func_for_arch(wf, arch)
  wire_encode_func_for_arch_tier(wf, arch, 2)

# Parse C source directly into a `WireModule`, optimize with `opt_cfg`, and JIT-compile
# every C function in-process (registering symbols in `G_WIRE_JIT_SYMS` + cross-inlining)!
# Returns `[wmod, compiled_map, parse_us_i64, codegen_us_i64]`.
-> cinder_compile_c_to_wire_jit(c_src, opt_cfg = nil)
  t0 = ccall_nobox("__w_clock_ns_raw") ## i64
  wmod = c_parse_to_wire_module(c_src)
  t1 = ccall_nobox("__w_clock_ns_raw") ## i64
  compiled = wire_compile_module_opt(wmod, opt_cfg)
  t2 = ccall_nobox("__w_clock_ns_raw") ## i64
  [wmod, compiled, (t1 - t0) / 1000, (t2 - t1) / 1000]
