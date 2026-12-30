# spec: compiled -- native Mach-O dead stripping uses typed relocation arrays
use ../lib/cinder

-> check_reloc_index()
  starts = i64[0]
  starts.push(0)
  starts.push(12)
  starts.push(24)
  starts.push(40)
  # Descending, repeated (paired relocations), boundary and out-of-order.
  offsets = [44, 40, 40, 36, 0, 12, 44, 4, 24]
  expected = [3, 3, 3, 2, 0, 1, 3, 0, 2]
  buf = ByteBuf.new(128)
  offsets.each ->(off)
    buf.put_u32_le(off)
    buf.put_u32_le(0)
  heads = i32[4]
  live = u8[4]
  i = 0
  while i < 4
    heads[i] = -1 ## i32
    live[i] = (i & 1) ## u8
    i += 1
  n = offsets.size()
  owners = i32[n]
  links = i32[n]
  macho_index_relocs(buf.raw_ptr(), n, starts, owners, heads, links)
  i = n - 1
  while i >= 0
    atom = expected[i]
    if owners[i] != atom || heads[atom] != i
      raise "lost or misplaced Mach-O relocation"
    heads[atom] = links[i]
    i -= 1
  if macho_skip_dead_relocs(owners, live, 3) != 5 || macho_skip_dead_relocs(owners, live, 7) != n
    raise "skipped a live Mach-O relocation"

# GMP's ARM64 divider uses GOT loads for an object-local lookup table.
# Give two objects the same table name and symbol index. Each pair of
# relocations needs one slot, rebased to that object's own constant.
-> check_local_got()
  linker = MachO64ExecLinker.new()
  ["main", "helper"].each ->(name)
    obj = MachO64Writer.new()
    obj.define_sym("table", MSEC_CONST, 0, MSYM_LOCAL)
    obj.rodata.put_u64_le(name == "main" ? 11 : 22)
    obj.define_sym(name, MSEC_TEXT, 0, MSYM_GLOBAL, true)
    obj.text.put_u32_le(0x90000000)  # adrp x0, table@GOTPAGE
    obj.text.put_u32_le(0xF9400000)  # ldr x0, [x0, table@GOTPAGEOFF]
    obj.text.put_u32_le(0xD65F03C0)  # ret
    obj.add_text_reloc(0, "table", CREL_A64_GOT_PAGE21)
    obj.add_text_reloc(4, "table", CREL_A64_GOT_PAGEOFF12)
    if !linker.add_obj_buf(name, obj.build_bytes())
      raise "failed to parse local GOT input"
  exe = linker.link_to_buf("local-got")
  sec = exe.slice_ascii(0, exe.len).index("__got")
  if sec == nil || exe.read_u64_le(sec + 40) != 16
    raise "expected two distinct local GOT slots"
  off = exe.read_u32_le(sec + 48)
  i = 0
  while i < 2
    fixup = exe.read_u64_le(off + i * 8)
    target = linker.explicit_objs[i].sym_vaddr[0] - MACHO_TEXT_VMADDR
    if (fixup & (1 << 63)) != 0 || (fixup & 0xFFFFFFFFF) != target
      raise "local GOT slot must rebase to its own table"
    i += 1

# Test final displacements in both directions. Only a BL to a plain
# in-section B may be rewritten. A function pointer still sees the B.
-> check_forward_call()
  buf = ByteBuf.new(64)
  buf.put_u32_le(0x94000002)  # BL +8
  buf.put_u32_le(0xD65F03C0)  # RET
  buf.put_u32_le(0x17FFFFFF)  # B -4
  buf.put_u32_le(0x97FFFFFE)  # BL -8
  buf.put_u32_le(0xD65F03C0)
  ptr = buf.raw_ptr()
  raise "backward tail" if macho_forward_call(ptr, buf.len, 0) != 1 || buf.read_u32_le(0) != 0x94000001
  raise "entry changed" if buf.read_u32_le(8) != 0x17FFFFFF
  buf.patch_u32_le(4, 0x14000003)  # B +12
  raise "backward call" if macho_forward_call(ptr, buf.len, 12) != 1 || buf.read_u32_le(12) != 0x94000001
  raise "plain jump" if macho_forward_call(ptr, buf.len, 8) != 0
  raise "unaligned" if macho_forward_call(ptr, buf.len, 3) != 0
  raise "end of text" if macho_forward_call(ptr, buf.len, buf.len) != 0
  [0x94000001, 0x54000020, 0x14000000, 0x14000004, 0x17FFFFFE].each ->(ins)
    buf.patch_u32_le(4, ins)
    raise "unsafe target" if macho_forward_call(ptr, buf.len, 0) != 0 || buf.read_u32_le(0) != 0x94000001

check_forward_call()
check_reloc_index()
check_local_got()
<< "Cinder Mach-O relocation checks passed"
