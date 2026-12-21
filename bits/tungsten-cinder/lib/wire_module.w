use ./wire_a64
use ./wire_x64

# Encode a module in one slab. Local calls use PC-relative relocations so forward
# references and recursion never resolve to an older entry in G_WIRE_JIT_SYMS.
# Returns `{func_name => [fn_ptr_i64, code_bytes_i64, compile_us_i64]}`.
-> wire_compile_module_opt(wmod, opt_cfg = nil)
  wire_link_module(wmod, opt_cfg != nil ? opt_cfg : CinderOptConfig.new(2), true)

# An embedding VM may own private code versions with identical names.
# Resolve calls in the slab, but only publish externally callable modules.
-> wire_link_module(wmod, cfg, publish)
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
        address = base + offsets[wf.name]
        compiled[wf.name][0] = publish ? wire_register_jit_sym(wf.name, address) : address
  cfg.print_report("wire-module") if cfg.print_passes
  compiled
