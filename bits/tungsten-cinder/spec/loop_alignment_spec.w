# spec: compiled -- inspect ARM64 branch targets and relocations
use ../lib/cinder

-> alignment(chip, macho, level, debug)
  cfg = CinderOptConfig.new(level)
  cfg.mcpu = "apple-m3"
  cfg.mtune = chip
  raise "ARM64 target" if !cfg.bind_target("arm64", false)
  cfg.debug = debug
  fn_ir = LLFunc.new("layout", false, false, LLTY_I64, [])
  LLA64FuncCompiler.new(fn_ir, nil, macho, cfg).a.loop_alignment

profile = CinderTuning.new("apple-m3-max")
raise "missing M3 Max alignment" if profile.macho_loop_alignment() != 8
raise "missing large caller alignment" if profile.macho_page_text_alignment() != 64
raise "changed ordinary alignment" if profile.macho_text_alignment() != 16
raise "missing M3 Max page fit" if profile.macho_page_fit() != 12288
raise "early split" if macho_page_fit_padding(0x11800, 0x3380, profile.macho_page_fit(), 12288) != 0x2800
raise "early split budget" if macho_page_fit_padding(0x11800, 0x3380, profile.macho_page_fit(), 8192) != 0
raise "single page fit" if macho_page_fit_padding(0x13c00, 12288, 4096, 1024) != 1024
raise "already aligned" if macho_page_fit_padding(0x14000, 16384, 4096, 4096) != 0
raise "exceeds page" if macho_page_fit_padding(0x13c00, 16388, 4096, 4096) != 0
raise "extra page" if macho_page_fit_padding(0x132c0, 0x7190, 4096, 4096) != 0xd40
raise "exact multiple" if macho_page_fit_padding(0x13c00, 32768, 4096, 1024) != 1024
raise "fits two pages" if macho_page_fit_padding(0x11000, 28672, 4096, 4096) != 0
raise "multi-page budget" if macho_page_fit_padding(0x132c0, 0x7190, 4096, 1024) != 0
raise "multi-page opt out" if macho_page_fit_padding(0x132c0, 0x7190, 0, 4096) != 0
raise "ordinary caller" if macho_page_fit_padding(0x13c00, 12284, 4096, 4096) != 0
raise "per-atom limit" if macho_page_fit_padding(0x12fc0, 12288, 4096, 8192) != 0
raise "cumulative limit" if macho_page_fit_padding(0x13c00, 12288, 4096, 1020) != 0
raise "small split" if macho_page_fit_padding(0x13f80, 416, 4096, 128) != 128
raise "small exact fit" if macho_page_fit_padding(0x13f80, 128, 4096, 128) != 0
raise "small padding limit" if macho_page_fit_padding(0x13bf0, 2048, 4096, 4096) != 0
raise "small cumulative limit" if macho_page_fit_padding(0x13f80, 416, 4096, 124) != 0
raise "small disabled" if macho_page_fit_padding(0x13f80, 416, 0, 128) != 0
disabled = CinderTuning.new("apple-m3-max").load_text("macho-page-fit=0")
raise "page fit opt out" if disabled.macho_page_fit() != 0 || disabled.identity() == profile.identity()
other = CinderTuning.new("apple-m5-max")
raise "unmeasured CPU alignment" if other.macho_page_text_alignment() != 4
other.load_text("macho-text-align=16\nmacho-loop-align=8")
raise "profile leaked across CPUs" if other.macho_page_text_alignment() != 16
raise "page fitting leaked across CPUs" if other.macho_page_fit() != 0
original = profile.identity()
profile.load_text("macho-loop-align=4")
raise "profile override" if profile.macho_loop_alignment() != 4 || original == profile.identity()
raise "ignored page fit override" if profile.macho_page_fit() != 0
raise "ignored alignment override" if profile.macho_page_text_alignment() != 16
profile.load_text("macho-loop-align=12")
raise "invalid alignment" if profile.macho_loop_alignment() != 4
profile.load_text("macho-loop-align=8\nmacho-text-align=4")
raise "weak linker alignment" if profile.macho_loop_alignment() != 4
raise "wrong architecture profile" if alignment("apple-m5-max", true, 3, false) != 4
raise "unexpected ELF padding" if alignment("apple-m3-max", false, 3, false) != 4
raise "unexpected O2 padding" if alignment("apple-m3-max", true, 2, false) != 4
raise "unexpected debug padding" if alignment("apple-m3-max", true, 3, true) != 4

# A forward branch, a backedge and a relocation span the new padding.
# Neither branch should land on the NOP.
a = CinderA64.new()
a.loop_alignment = 8
target = a.new_label()
a.b(target)
a.bind_loop(target)
a.bl_sym("step")
a.b_cond(CC_NE, target)
raise "fixups failed" if !a.patch_fixups()
raise "unexpected padding" if a.byte_len() != 16 || a.buf.read_u32_le(4) != 0xd503201f
raise "forward edge" if a.buf.read_u32_le(0) != 0x14000002
raise "call reloc" if a.rel_off[0] != 8
raise "backedge" if a.buf.read_u32_le(12) != 0x54ffffe1
again = a.new_label()
a.bind_loop(again)
raise "padded an aligned label" if a.labels[again] != 16

# Exercise the allocator's natural-loop analysis and the rotated call
# loop. Each iteration after the first jumps past the setup and padding.
ir = <<~LLVM
  declare i64 @step(i64)
  define i64 @feedback(i64 %n, i64 %seed, i64 %extra) {
  entry:
    br label %head
  head:
    %i = phi i64 [ 0, %entry ], [ %inc, %body ]
    %x = phi i64 [ %seed, %entry ], [ %next, %body ]
    %more = icmp slt i64 %i, %n
    br i1 %more, label %body, label %done
  body:
    %next = call i64 @step(i64 %x)
    %inc = add i64 %i, 1
    br label %head
  done:
    %out = xor i64 %x, %extra
    ret i64 %out
  }
LLVM
mod_info = ll_scan_module_and_emit_globals(ir, MachO64Writer.new(), true)
src = cinder_heap_str_ptr(wvalue_bits(ir) ## i64)
func = ll_parse_function(ir, src, mod_info, mod_info.fn_spans[0], false)
ll_assign_stack_slots(func, true)
raise "wrong loop header" if func.loop_headers == nil || func.loop_headers.size() != 1 || !func.loop_headers[1]
cfg = CinderOptConfig.new(3)
cfg.mcpu = "apple-m3"
cfg.mtune = "apple-m3-max"
raise "ARM64 target" if !cfg.bind_target("arm64", false)
cc = LLA64FuncCompiler.new(func, mod_info, true, cfg)
raise "tuning did not reach emitter" if cc.a.loop_alignment != cfg.tuning().macho_loop_alignment()
# Exercise the eight-byte layout even with a local profile override.
cc.a.loop_alignment = 8
code = cc.compile()
backedges = 0
code.fix_off.each_with_index ->(off, i)
  to = code.labels[code.fix_lbl[i]]
  if to < off && code.fix_kind[i] == FX_A64_B19
    raise "unaligned body" if (to & 7) != 0
    backedges += 1
raise "missing feedback backedge" if backedges != 1

# With both call-loop promotion and latch rotation disabled, the
# backedge uses the ordinary block label.
cfg.disable_pass("peephole")
plain = LLA64FuncCompiler.new(func, mod_info, true, cfg)
plain.a.loop_alignment = 8
generic = plain.compile()
head = plain.blk_labels[1]
raise "unaligned generic header" if (generic.labels[head] & 7) != 0
raise "missing generic backedge" if !generic.fix_lbl.include?(head)

# A continuation can branch to a lower block number without a cycle.
acyclic = <<~LLVM
  define i64 @join(i64 %n) {
  entry:
    %zero = icmp eq i64 %n, 0
    br i1 %zero, label %done, label %next
  done:
    ret i64 %n
  next:
    br label %done
  }
LLVM
info = ll_scan_module_and_emit_globals(acyclic, MachO64Writer.new(), true)
ptr = cinder_heap_str_ptr(wvalue_bits(acyclic) ## i64)
other = ll_parse_function(acyclic, ptr, info, info.fn_spans[0], false)
ll_assign_stack_slots(other, true)
raise "spurious header" if other.loop_headers != nil

# A rotated sparse loop jumps to the switch body on the second trip.
# Check the destination, including when the first comparison misses.
sparse_ir = <<~LLVM
  define i64 @sparse_loop(i64 %n, i64 %seed) {
  entry:
    %counter = alloca i64, align 8
    %state = alloca i64, align 8
    store i64 0, ptr %counter, align 8
    store i64 %seed, ptr %state, align 8
    br label %head
  head:
    %i = load i64, ptr %counter, align 8
    %x = load i64, ptr %state, align 8
    %more = icmp slt i64 %i, %n
    br i1 %more, label %body, label %done
  body:
    %key = and i64 %x, 63
    switch i64 %key, label %miss [
      i64 1, label %a
      i64 9, label %b
      i64 18, label %c
      i64 63, label %d
    ]
  a:
    br label %join
  b:
    br label %join
  c:
    br label %join
  d:
    br label %join
  miss:
    br label %join
  join:
    %step = phi i64 [ 8, %a ], [ 9, %b ], [ 45, %c ], [ 2, %d ], [ 1, %miss ]
    %next = add i64 %x, %step
    %inc = add i64 %i, 1
    store i64 %inc, ptr %counter, align 8
    store i64 %next, ptr %state, align 8
    br label %head
  done:
    ret i64 %x
  }
LLVM
info = ll_scan_module_and_emit_globals(sparse_ir, MachO64Writer.new(), true)
ptr = cinder_heap_str_ptr(wvalue_bits(sparse_ir) ## i64)
sparse = ll_parse_function(sparse_ir, ptr, info, info.fn_spans[0], false)
# Use the compiler's block order. In handwritten SSA a forward PHI
# reference can number the join before the arms and disable layout.
ll_pass_sroa(sparse)
ll_assign_stack_slots(sparse, true)
cfg = CinderOptConfig.new(3)
cfg.mcpu = "apple-m3"
cfg.mtune = "apple-m3-max"
raise "sparse target" if !cfg.bind_target("arm64", false)
cc = LLA64FuncCompiler.new(sparse, info, true, cfg)
cc.a.loop_alignment = 8
code = cc.compile()
body = cc.blk_labels[sparse.blocks[1].insts.last().v1]
raise "sparse alignment" if (code.labels[body] & 31) != 0
# Function-local padding alone does not survive dead stripping when
# an atom starts at 16 mod 32. Check both object writer paths with a
# deliberately misaligned predecessor, including the visibility bit.
raise "ordinary alignment" if CinderA64.new().function_alignment != 8
raise "missing atom alignment" unless code.function_alignment == 64
raise "unexpected external reference" unless code.rel_off.empty?()
[false, true].each ->(worker_path)
  writer = MachO64Writer.new()
  writer.text.put_u64_le(0)
  offsets = {}
  if worker_path
    scratch = ByteBuf.new(8192)
    region = scratch.raw_ptr()
    used = lla64_par_put_func(region, 16, 8192, 42, sparse, code, {})
    raise "worker record" if used <= 16
    par = LLA64ParResults.new()
    par.regions.push(region)
    par.names.push([])
    par.stripped.push([])
    lla64_par_emit(par, [0, 16], writer, true, offsets, {}, nil)
  else
    lla64_emit_func_to_writer(writer, true, sparse, code, offsets, {})
  offset = offsets[sparse.name][0]
  raise "misaligned sparse atom" if offset != 64 || ((offset + code.labels[body]) & 31) != 0
  sym = writer.sym_map[macho_mangle(sparse.name)]
  raise "worker changed visibility" if writer.sym_bind[sym] != MSYM_GLOBAL
back = false
code.fix_off.each_with_index ->(off, i)
  back = true if code.fix_lbl[i] == body && off > code.labels[body] && code.fix_kind[i] == FX_A64_B19
raise "missing sparse backedge" if !back
if cinder_host_arch() == "arm64"
  fp = cinder_jit_emit_buf(code.buf)
  raise "sparse JIT" if fp == 0
  [0, 1, 9, 18, 63, 65].each ->(seed)
    x = seed
    [0, 1, 2, 3, 4, 5, 6].each ->(n)
      raise "sparse result [seed] [n]" if cinder_raw_call2(fp, n, seed) != x
      key = x & 63
      x += key == 1 ? 8 : (key == 9 ? 9 : (key == 18 ? 45 : (key == 63 ? 2 : 1)))

<< "PASS ARM64 loop alignment"
