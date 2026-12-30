# cinder/macho64_exec — Pure-Tungsten Direct macOS ARM64 `MH_EXECUTE` Linker
# & In-Process Hardware-Accelerated SHA-256 Ad-Hoc Code Signer.
#
# Links one or more Mach-O 64 relocatable objects (`MH_OBJECT` `.o` / in-memory `ByteBuf`)
# and BSD static archives (`!<arch>\n` `.a`, with lazy demand-driven member extraction)
# directly into a 16KB-page-aligned Apple Silicon `MH_EXECUTE` binary — ZERO invocations
# of `clang`, `ld`, `codesign`, `ar`, or `nm`!
#
# Emits:
#   - `__PAGEZERO` (`vmaddr = 0`, `vmsize = 0x100000000`)
#   - `__TEXT` (`__text`, `__stubs`, `__init_offsets`, `__const`) — RX (`0x5`)
#   - `__DATA_CONST` (`__got`, `__const`) — RW + `SG_READ_ONLY` (`0x10`)
#   - `__DATA` (`__data`, `__thread_vars`, `__thread_data`, `__thread_bss`, `__bss`) — RW (`0x3`)
#   - `__LINKEDIT` (`LC_DYLD_CHAINED_FIXUPS` `DYLD_CHAINED_PTR_64_OFFSET`,
#     `LC_DYLD_EXPORTS_TRIE`, `LC_FUNCTION_STARTS`, `LC_DATA_IN_CODE`, `LC_SYMTAB`,
#     `LC_DYSYMTAB`, and `LC_CODE_SIGNATURE` `CS_SuperBlob` / `CS_CodeDirectory` v0x20400)

use ./buf
use ./jit_mem
use ./a64
use ./macho64

MACHO_TEXT_VMADDR = 0x100000000
MACHO_PAGE_SIZE   = 0x4000       # 16384 B (Apple Silicon VM page size)
MACHO_CS_PAGESZ   = 0x1000       # 4096 B (`pageSize = 12` for AMFI `CS_CodeDirectory`)

# Output section buckets during Mach-O linking
MEXEC_SKIP       = 0
MEXEC_TEXT       = 1
MEXEC_RODATA     = 2
MEXEC_DATA_CONST = 3
MEXEC_DATA       = 4
MEXEC_TVARS      = 5
MEXEC_TDATA      = 6
MEXEC_MOD_INIT   = 7
MEXEC_TBSS       = 8
MEXEC_BSS        = 9

# ---- 1. Hardware-Accelerated SHA-256 & Big-Endian / ULEB128 Helpers ----

MACHO_SHA256_K = [
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
  0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
  0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
  0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
  0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
  0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
  0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
  0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2
]

MACHO_SHA256_FN_PTR = i64[3]

-> macho_rotr32(x, n) (i64 i64) i64
  u = x & 0xFFFFFFFF
  (((u >> n) | (u << (32 - n))) & 0xFFFFFFFF)

-> macho_sha256_sw_compress(st_ptr, data_ptr, nblocks) (i64 i64 i64) i64
  w = i64[64]
  k_tab = i64[64]
  ki = 0
  while ki < 64
    k_tab[ki] = MACHO_SHA256_K[ki] ## i64
    ki += 1
  bi = 0
  while bi < nblocks
    bp = data_ptr + (bi << 6)
    i = 0
    while i < 16
      b0 = cinder_load32(bp, i << 2)
      w[i] = ((b0 & 0xFF) << 24) | (((b0 >> 8) & 0xFF) << 16) | (((b0 >> 16) & 0xFF) << 8) | ((b0 >> 24) & 0xFF)
      i += 1
    while i < 64
      w15 = w[i - 15]
      w2  = w[i - 2]
      s0 = macho_rotr32(w15, 7) ^ macho_rotr32(w15, 18) ^ ((w15 >> 3) & 0x1FFFFFFF)
      s1 = macho_rotr32(w2, 17) ^ macho_rotr32(w2, 19) ^ ((w2 >> 10) & 0x003FFFFF)
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF
      i += 1
    a = cinder_load32(st_ptr, 0)
    b = cinder_load32(st_ptr, 4)
    c = cinder_load32(st_ptr, 8)
    d = cinder_load32(st_ptr, 12)
    e = cinder_load32(st_ptr, 16)
    f = cinder_load32(st_ptr, 20)
    g = cinder_load32(st_ptr, 24)
    h = cinder_load32(st_ptr, 28)
    i = 0
    while i < 64
      s1 = macho_rotr32(e, 6) ^ macho_rotr32(e, 11) ^ macho_rotr32(e, 25)
      ch = (e & f) ^ ((e ^ 0xFFFFFFFF) & g)
      t1 = (h + s1 + ch + k_tab[i] + w[i]) & 0xFFFFFFFF
      s0 = macho_rotr32(a, 2) ^ macho_rotr32(a, 13) ^ macho_rotr32(a, 22)
      maj = (a & b) ^ (a & c) ^ (b & c)
      t2 = (s0 + maj) & 0xFFFFFFFF
      h = g; g = f; f = e
      e = (d + t1) & 0xFFFFFFFF
      d = c; c = b; b = a
      a = (t1 + t2) & 0xFFFFFFFF
      i += 1
    cinder_store32(st_ptr, 0,  (cinder_load32(st_ptr, 0)  + a) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 4,  (cinder_load32(st_ptr, 4)  + b) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 8,  (cinder_load32(st_ptr, 8)  + c) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 12, (cinder_load32(st_ptr, 12) + d) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 16, (cinder_load32(st_ptr, 16) + e) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 20, (cinder_load32(st_ptr, 20) + f) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 24, (cinder_load32(st_ptr, 24) + g) & 0xFFFFFFFF)
    cinder_store32(st_ptr, 28, (cinder_load32(st_ptr, 28) + h) & 0xFFFFFFFF)
    bi += 1
  0

-> macho_sha256_init_ptrs
  return nil if MACHO_SHA256_FN_PTR[0] != 0
  # `CC_SHA256(data, len, md)` is exported by `/usr/lib/libSystem.B.dylib` (`libcommonCrypto`) on all macOS ARM64 hosts!
  MACHO_SHA256_FN_PTR[1] = cinder_resolve_c_sym("CC_SHA256")
  MACHO_SHA256_FN_PTR[2] = cinder_resolve_c_sym("w_sha256_hw_compress")
  MACHO_SHA256_FN_PTR[0] = 1
  nil

-> macho_put_u32_be(buf, v)
  buf.reserve(4)
  d = buf.data
  p = buf.len
  d[p]     = ((v >> 24) & 0xFF) ## u8
  d[p + 1] = ((v >> 16) & 0xFF) ## u8
  d[p + 2] = ((v >> 8) & 0xFF) ## u8
  d[p + 3] = (v & 0xFF) ## u8
  buf.len = p + 4
  nil

-> macho_put_u64_be(buf, v)
  macho_put_u32_be(buf, (v >> 32) & 0xFFFFFFFF)
  macho_put_u32_be(buf, v & 0xFFFFFFFF)
  nil

-> macho_store_u32_be_raw(dst_ptr, off, v)
  cinder_store8(dst_ptr, off,     (v >> 24) & 0xFF)
  cinder_store8(dst_ptr, off + 1, (v >> 16) & 0xFF)
  cinder_store8(dst_ptr, off + 2, (v >> 8) & 0xFF)
  cinder_store8(dst_ptr, off + 3, v & 0xFF)
  nil

# Compute SHA-256 over `[src_ptr .. src_ptr + nbytes)` and store 32-byte digest at `dst_ptr`
# using preallocated `state_u32` (`u32[8]`) and `tail_u8` (`u8[128]`) — ZERO allocations per page!
-> macho_sha256_chunk_into(dst_ptr, src_ptr, nbytes, state_u32, tail_u8)
  macho_sha256_init_ptrs()
  fp_cc = MACHO_SHA256_FN_PTR[1]
  if fp_cc != 0
    cinder_raw_call3(fp_cc, src_ptr, nbytes, dst_ptr)
    return nil

  state_u32[0] = 0x6A09E667 ## u32
  state_u32[1] = 0xBB67AE85 ## u32
  state_u32[2] = 0x3C6EF372 ## u32
  state_u32[3] = 0xA54FF53A ## u32
  state_u32[4] = 0x510E527F ## u32
  state_u32[5] = 0x9B05688C ## u32
  state_u32[6] = 0x1F83D9AB ## u32
  state_u32[7] = 0x5BE0CD19 ## u32

  st_ptr = cinder_raw_u8_ptr(wvalue_bits(state_u32) ## i64)
  tl_ptr = cinder_raw_u8_ptr(wvalue_bits(tail_u8) ## i64)
  fp_hw = MACHO_SHA256_FN_PTR[2]

  full_blocks = nbytes >> 6
  if full_blocks > 0
    if fp_hw != 0
      cinder_raw_call3(fp_hw, st_ptr, src_ptr, full_blocks)
    else
      macho_sha256_sw_compress(st_ptr, src_ptr, full_blocks)

  rem = nbytes - (full_blocks << 6)
  tail_len = rem < 56 ? 64 : 128
  zi = 0
  while zi < tail_len
    tail_u8[zi] = 0 ## u8
    zi += 1
  if rem > 0
    cinder_raw_memcpy(tl_ptr, src_ptr + (full_blocks << 6), rem)
  tail_u8[rem] = 0x80 ## u8

  bit_len = nbytes << 3
  bi = 0
  while bi < 8
    tail_u8[tail_len - 1 - bi] = ((bit_len >> (bi * 8)) & 0xFF) ## u8
    bi += 1
  if fp_hw != 0
    cinder_raw_call3(fp_hw, st_ptr, tl_ptr, tail_len >> 6)
  else
    macho_sha256_sw_compress(st_ptr, tl_ptr, tail_len >> 6)

  hi = 0
  while hi < 8
    macho_store_u32_be_raw(dst_ptr, hi * 4, (state_u32[hi] ## i64) & 0xFFFFFFFF)
    hi += 1
  nil

-> macho_put_uleb128(buf, val)
  v = val
  if v == 0
    buf.put_u8(0)
    return nil
  while v != 0
    byte = v & 0x7F
    v = (v >> 7) & 0x01FFFFFFFFFFFFFF
    byte = byte | 0x80 if v != 0
    buf.put_u8(byte)
  nil

-> macho_uleb128_len(val)
  return 1 if val == 0
  v = val
  n = 0
  while v != 0
    v = (v >> 7) & 0x01FFFFFFFFFFFFFF
    n += 1
  n

-> macho_read_cstr_z(bb, off, limit)
  e = off
  while e < limit && bb.read_u8(e) != 0
    e += 1
  bb.slice_ascii(off, e - off)

-> macho_read_pad16_str(bb, off)
  e = 0
  while e < 16 && off + e < bb.len && bb.read_u8(off + e) != 0
    e += 1
  bb.slice_ascii(off, e)

-> macho_basename(path)
  n = cinder_blen(path)
  i = n - 1
  while i >= 0
    if path.byte_at(i) == 47
      return path.slice(i + 1, n - i - 1)
    i -= 1
  path

-> macho_framework_install_name(fw)
  ver = (fw == "Foundation" || fw == "AppKit") ? "C" : "A"
  "/System/Library/Frameworks/" + fw + ".framework/Versions/" + ver + "/" + fw

-> macho_read_cstr_ptr(ptr)
  return "" if ptr == 0
  tmp = ByteBuf.new(128)
  i = 0
  while i < 1024
    b = cinder_load8(ptr, i)
    break if b == 0
    tmp.put_u8(b)
    i += 1
  tmp.slice_ascii(0, tmp.len)

-> macho_dylib_stem(path)
  base = macho_basename(path)
  n = cinder_blen(base)
  i = 0
  while i < n
    if base.byte_at(i) == 46
      return base.slice(0, i)
    i += 1
  base

-> macho_umbrella_fw_prefix(path)
  pfx = "/System/Library/Frameworks/"
  return "" if !path.starts_with?(pfx)
  rest_start = cinder_blen(pfx)
  n = cinder_blen(path)
  marker = ".framework/"
  mlen = cinder_blen(marker)
  i = rest_start
  while i + mlen <= n
    if path.slice(i, mlen) == marker
      return path.slice(0, i + mlen)
    i += 1
  ""

# ---- Symbols for profilers (`CINDER_SYMBOL_MAP=<path>`, `CINDER_LOCAL_SYMBOLS=1`) ----
# The executable's `LC_SYMTAB` holds no local symbols (`nlocalsym = 0`), so `sample`/`atos` name every
# address after the nearest exported symbol. With either knob set, the input objects keep their local
# text-symbol names. `CINDER_SYMBOL_MAP` makes the linker write `<hex vmaddr> <hex size> <name>` for
# every live text symbol, sorted by address (vmaddr is unslid: `MACHO_TEXT_VMADDR`-based);
# `CINDER_LOCAL_SYMBOLS=1` also lists them as local symbols in the executable's `LC_SYMTAB`, so
# `sample`, `atos` and debuggers see them directly (`sample` merges leaf frames it names alike, so
# without them its self-time attribution is lost even with the map).

-> macho_symbol_map_path
  p = env("CINDER_SYMBOL_MAP")
  return nil if p == nil || p == ""
  p

-> macho_local_symbols_wanted?
  env("CINDER_LOCAL_SYMBOLS") == "1"

-> macho_assembler_temp_name?(nm)
  nm == "" || nm.starts_with?("ltmp") || nm.starts_with?("l_") || nm.starts_with?("L")

-> macho_hex(v)
  digits = "0123456789abcdef"
  return "0" if v == 0
  sb = StringBuffer(16)
  sh = 60
  started = false
  while sh >= 0
    d = (v >> sh) & 15
    started = true if d != 0
    sb << digits.slice(d, 1) if started
    sh -= 4
  sb.to_s()

# Every live text symbol in `[text_lo, text_end)` as `[addrs, names, ord]`, `ord` ascending by address.
-> macho_collect_text_symbols(active_objs, text_lo, text_end)
  addrs = i64[0]
  names = []
  oi = 0
  while oi < active_objs.size()
    obj = active_objs[oi]
    lnames = obj.sym_lnames
    nsym_s = obj.sym_names.size()
    nsec_s = obj.sections.size()
    sy = 0
    while sy < nsym_s
      nt = (obj.sym_ntype[sy] ## i64) & 0xFF
      ns = (obj.sym_nsect[sy] ## i64) & 0xFF
      if (nt & 0xE0) == 0 && (nt & 0x0E) == 0x0E && ns >= 1 && ns < nsec_s
        s_obj = obj.sections[ns]
        live = s_obj.out_kind == MEXEC_TEXT
        if live && s_obj.ds_enabled
          s_aid = s_obj.sym_to_atom[sy] ## i64
          live = s_aid >= 0 && s_obj.atom_live[s_aid] != 0
        nm = (nt & 0x01) != 0 ? obj.sym_names[sy] : (lnames != nil ? lnames[sy] : "")
        va = obj.sym_vaddr[sy]
        if live && nm != "" && va >= text_lo && va < text_end
          addrs.push(va)
          names.push(nm)
      sy += 1
    oi += 1

  # Heapsort an index permutation ascending by `(addr, index)`
  n = addrs.size()
  ord = i64[n]
  i = 0
  while i < n
    ord[i] = i
    i += 1
  k_h = (n >> 1) - 1
  end_h = n
  while true
    if k_h >= 0
      cur_h = k_h
      k_h -= 1
    else
      break if end_h <= 1
      end_h -= 1
      t = ord[0]; ord[0] = ord[end_h]; ord[end_h] = t
      cur_h = 0
    while true
      l_h = (cur_h << 1) + 1
      break if l_h >= end_h
      mx_h = l_h
      r_h = l_h + 1
      if r_h < end_h && (addrs[ord[r_h]] > addrs[ord[l_h]] || (addrs[ord[r_h]] == addrs[ord[l_h]] && ord[r_h] > ord[l_h]))
        mx_h = r_h
      break if addrs[ord[cur_h]] > addrs[ord[mx_h]] || (addrs[ord[cur_h]] == addrs[ord[mx_h]] && ord[cur_h] >= ord[mx_h])
      t = ord[cur_h]; ord[cur_h] = ord[mx_h]; ord[mx_h] = t
      cur_h = mx_h
  [addrs, names, ord]

-> macho_write_symbol_map(path, text_syms, text_end)
  addrs = text_syms[0]
  names = text_syms[1]
  ord = text_syms[2]
  n = addrs.size()
  sb = StringBuffer(n * 40 + 64)
  i = 0
  while i < n
    a = addrs[ord[i]]
    # Size runs to the next distinct address (aliases share the following symbol's start)
    j = i + 1
    while j < n && addrs[ord[j]] == a
      j += 1
    nxt = j < n ? addrs[ord[j]] : text_end
    sb << macho_hex(a)
    sb << " "
    sb << macho_hex(nxt - a)
    sb << " "
    sb << names[ord[i]]
    sb << "\n"
    i += 1
  write_file(path, sb.to_s())
  nil

# ---- 2. Mach-O 64 `MH_OBJECT` & BSD `.a` Static Archive Parser ----

# Cinder writes Mach-O relocations in descending address order. Adjacent
# records usually belong to the same function or its neighbor. Search
# just the remaining range on a jump, including unsorted third-party input.
-> macho_index_relocs(base, nrel, starts, owners, heads, links) (i64 i64 i64[] i32[] i32[] i32[]) i64
  last = starts.size() - 1
  owner = last
  i = 0
  while i < nrel
    addr = cinder_load32(base, i << 3)
    lo = owner
    hi = owner
    if addr < starts[owner]
      hi = owner - 1
      lo = addr >= starts[hi] ? hi : 0
    elsif owner < last && addr >= starts[owner + 1]
      lo = owner + 1
      hi = last
    while lo < hi
      mid = (lo + hi + 1) >> 1
      if starts[mid] <= addr
        lo = mid
      else
        hi = mid - 1
    owner = lo
    owners[i] = owner ## i32
    links[i] = heads[owner]
    heads[owner] = i ## i32
    i += 1
  0

# Skip a run without repeated section property lookups. The two passes
# still process every kept record in its original order, including pairs.
-> macho_skip_dead_relocs(owners, live, i) (i32[] u8[] i64) i64
  n = owners.size()
  while i < n && live[owners[i] ## i64] == 0
    i += 1
  i

+ MachOObjSec
  rw :sectname, :segname, :in_addr, :size, :foff, :align_pow2
  rw :reloff, :nreloc, :flags, :out_kind, :out_off, :out_vaddr
  rw :keep_layout
  rw :ds_enabled, :atom_starts, :atom_ends, :atom_live, :atom_out_off
  rw :sym_to_atom, :rel_atom, :atom_rel_head, :rel_next

  -> new(@sectname, @segname, @in_addr, @size, @foff, @align_pow2, @reloff, @nreloc, @flags, @out_kind)
    @out_off = 0
    @out_vaddr = 0
    @keep_layout = false
    @ds_enabled = false
    @atom_starts = nil
    @atom_ends = nil
    @atom_live = nil
    @atom_out_off = nil
    @sym_to_atom = nil
    @rel_atom = nil
    @atom_rel_head = nil
    @rel_next = nil

+ MachOInputObj
  rw :name, :bb, :base_off, :obj_len, :valid, :has_exotic_reloc, :hdr_flags, :has_text_sec_reloc
  rw :sections                  # 1-based (`sections[0] = nil`, `sections[1..nsects]`)
  rw :sym_names, :sym_ntype, :sym_nsect, :sym_ndesc, :sym_nval, :sym_vaddr
  rw :sym_lnames                # local text-symbol names, read only when `CINDER_SYMBOL_MAP` is set (else nil)
  rw :ext_defs                  # Array of `[sym_name, sym_idx, is_weak_def]`
  rw :common_defs               # Array of `[sym_name, size, align_pow2]`
  rw :needed_undefs             # Array of `[sym_name, is_weak_ref]` referenced by kept relocs
  rw :has_mod_init

  -> new(@name, @bb, @base_off, @obj_len)
    @valid = false
    @has_exotic_reloc = false
    @hdr_flags = 0
    @has_text_sec_reloc = false
    @sections = [nil]
    @sym_names = []
    @sym_ntype = u8[0]
    @sym_nsect = u8[0]
    @sym_ndesc = u16[0]
    @sym_nval = i64[0]
    @sym_vaddr = i64[0]
    @sym_lnames = nil
    @ext_defs = []
    @common_defs = []
    @needed_undefs = []
    @has_mod_init = false

  -> classify_section(segname, sectname, flags, nreloc)
    return MEXEC_SKIP if segname == "__DWARF" || (flags & 0x02000000) != 0
    return MEXEC_SKIP if sectname == "__eh_frame" || sectname == "__gcc_except_tab" || sectname == "__compact_unwind"
    stype = flags & 0xFF
    return MEXEC_MOD_INIT if stype == 0x09
    return MEXEC_TVARS    if stype == 0x13
    return MEXEC_TDATA    if stype == 0x11
    return MEXEC_TBSS     if stype == 0x12
    return MEXEC_BSS      if stype == 0x01 || stype == 0x0C
    if segname == "__TEXT"
      if (flags & 0x80000400) != 0 || sectname == "__text" || sectname == "__bnhot"
        return MEXEC_TEXT
      # Any read-only section with pointer relocations moves to `__DATA_CONST` so dyld can rebase it
      return nreloc > 0 ? MEXEC_DATA_CONST : MEXEC_RODATA
    if segname == "__DATA_CONST" || (segname == "__DATA" && sectname == "__const")
      return MEXEC_DATA_CONST
    MEXEC_DATA

  -> parse
    return false if @bb == nil || @obj_len < 32 || @base_off < 0 || @base_off + @obj_len > @bb.len
    magic = @bb.read_u32_le(@base_off)
    cputype = @bb.read_u32_le(@base_off + 4)
    filetype = @bb.read_u32_le(@base_off + 12)
    return false if magic != 0xFEEDFACF || cputype != 0x0100000C || filetype != 1

    ncmds = @bb.read_u32_le(@base_off + 16)
    @hdr_flags = @bb.read_u32_le(@base_off + 24)
    limit = @base_off + @obj_len
    cmd_off = @base_off + 32
    symoff = 0
    nsyms = 0
    stroff = 0
    strsize = 0

    ci = 0
    while ci < ncmds && cmd_off + 8 <= limit
      cmd = @bb.read_u32_le(cmd_off)
      cmdsize = @bb.read_u32_le(cmd_off + 4)
      break if cmdsize < 8 || cmd_off + cmdsize > limit
      if cmd == 0x19 && cmdsize >= 72
        nsects = @bb.read_u32_le(cmd_off + 64)
        soff = cmd_off + 72
        si = 0
        while si < nsects && soff + 80 <= cmd_off + cmdsize
          snm = macho_read_pad16_str(@bb, soff)
          gnm = macho_read_pad16_str(@bb, soff + 16)
          s_addr = @bb.read_u64_le(soff + 32)
          s_size = @bb.read_u64_le(soff + 40)
          s_foff = @bb.read_u32_le(soff + 48)
          s_algn = @bb.read_u32_le(soff + 52)
          s_roff = @bb.read_u32_le(soff + 56)
          s_nrel = @bb.read_u32_le(soff + 60)
          s_flgs = @bb.read_u32_le(soff + 64)
          al_sh = s_algn > 12 ? 12 : (s_algn < 0 ? 0 : s_algn)
          kind = classify_section(gnm, snm, s_flgs, s_nrel)
          @has_mod_init = true if kind == MEXEC_MOD_INIT && s_size > 0
          @has_exotic_reloc = true if snm.starts_with?("__objc_")
          @sections.push(MachOObjSec.new(snm, gnm, s_addr, s_size, s_foff, 1 << al_sh, s_roff, s_nrel, s_flgs, kind))
          soff += 80
          si += 1
      elsif cmd == 0x02 && cmdsize >= 24
        symoff = @bb.read_u32_le(cmd_off + 8)
        nsyms = @bb.read_u32_le(cmd_off + 12)
        stroff = @bb.read_u32_le(cmd_off + 16)
        strsize = @bb.read_u32_le(cmd_off + 20)
      cmd_off += cmdsize
      ci += 1

    if nsyms > 0
      return false if @base_off + symoff + nsyms * 16 > limit || @base_off + stroff + strsize > limit
      str_base = @base_off + stroff
      str_lim = str_base + strsize
      bb_raw = @bb.raw_ptr()
      @sym_names = Array.new(nsyms, "")
      @sym_ntype = u8[nsyms]
      @sym_nsect = u8[nsyms]
      @sym_ndesc = u16[nsyms]
      @sym_nval  = i64[nsyms]
      @sym_vaddr = i64[nsyms]
      want_lnames = macho_symbol_map_path() != nil || macho_local_symbols_wanted?()
      @sym_lnames = Array.new(nsyms, "") if want_lnames

      si = 0
      while si < nsyms
        ent = @base_off + symoff + (si << 4)
        strx = cinder_load32(bb_raw, ent)
        w4   = cinder_load32(bb_raw, ent + 4)
        ntype = w4 & 0xFF
        nsect = (w4 >> 8) & 0xFF
        ndesc = (w4 >> 16) & 0xFFFF
        nval  = cinder_load64(bb_raw, ent + 8)
        @sym_ntype[si] = ntype ## u8
        @sym_nsect[si] = nsect ## u8
        @sym_ndesc[si] = ndesc ## u16
        @sym_nval[si]  = nval

        # Only materialize String names for external (`N_EXT`) symbols — skips 15,000+ local `ltmp*` strings!
        if (ntype & 0xE0) == 0 && (ntype & 0x01) != 0 && strx < strsize
          nm = macho_read_cstr_z(@bb, str_base + strx, str_lim)
          @sym_names[si] = nm
          if nm != ""
            tf = ntype & 0x0E
            if tf == 0x0E && nsect >= 1 && nsect < @sections.size()
              if @sections[nsect].out_kind != MEXEC_SKIP
                @ext_defs.push([nm, si, (ndesc & 0x0080) != 0])
            elsif tf == 0x00 && nval > 0
              al_c = (ndesc >> 8) & 0x0F
              al_p2 = al_c > 0 ? (1 << (al_c > 12 ? 12 : al_c)) : 8
              @common_defs.push([nm, nval, al_p2])
            elsif tf == 0x00 && nval == 0 && nm.starts_with?("_objc_msgSend$")
              @has_exotic_reloc = true
        elsif want_lnames && (ntype & 0xE0) == 0 && (ntype & 0x0E) == 0x0E && strx < strsize && nsect >= 1 && nsect < @sections.size()
          # Local text symbol (static function): its name is kept apart from `@sym_names` so linking is unchanged
          if @sections[nsect].out_kind == MEXEC_TEXT
            lnm = macho_read_cstr_z(@bb, str_base + strx, str_lim)
            @sym_lnames[si] = lnm if !macho_assembler_temp_name?(lnm)
        si += 1

    # Collect actually-referenced undefined external symbols & validate relocation types on kept sections
    seen_undef = {}
    bb_raw2 = @bb.raw_ptr()
    sec_i = 1
    while sec_i < @sections.size()
      sec = @sections[sec_i]
      if sec.out_kind != MEXEC_SKIP && sec.nreloc > 0
        return false if @base_off + sec.reloff + sec.nreloc * 8 > limit
        ri = 0
        nrel = sec.nreloc
        rbase = @base_off + sec.reloff
        while ri < nrel
          ro = rbase + (ri << 3)
          r_addr = cinder_load32(bb_raw2, ro)
          r_info = cinder_load32(bb_raw2, ro + 4)
          if (r_addr & 0x80000000) != 0
            @has_exotic_reloc = true
          else
            r_sym = r_info & 0x00FFFFFF
            r_ext = (r_info >> 27) & 1
            r_type = (r_info >> 28) & 0xF
            if r_type > 10
              @has_exotic_reloc = true
            if r_ext == 0 && r_type != 10 && r_sym >= 1 && r_sym < @sections.size()
              @has_text_sec_reloc = true if @sections[r_sym].out_kind == MEXEC_TEXT
              # A section-relative reference cannot identify a single atom.
              @sections[r_sym].keep_layout = true if @sections[r_sym].out_kind == MEXEC_RODATA
            if r_ext == 1 && r_sym < nsyms
              st = (@sym_ntype[r_sym] ## i64) & 0xFF
              if (st & 0xE0) == 0 && (st & 0x0E) == 0x00 && @sym_nval[r_sym] == 0
                unm = @sym_names[r_sym]
                if unm != "" && seen_undef[unm] == nil
                  seen_undef[unm] = true
                  @needed_undefs.push([unm, ((@sym_ndesc[r_sym] ## i64) & 0x0040) != 0])
          ri += 1
      sec_i += 1

    @valid = true
    true

# Parse all `MH_OBJECT` members inside a BSD/GNU `!<arch>\n` archive buffer.
# Returns `Array` of `MachOInputObj`, or `nil` if not a valid Mach-O archive.
-> macho_parse_archive_buf(bb, ar_label)
  return nil if bb == nil || bb.len < 8
  return nil if bb.slice_ascii(0, 8) != "!<arch>\n"
  members = []
  pos = 8
  limit = bb.len
  while pos + 60 <= limit
    raw_name = bb.slice_ascii(pos, 16).strip()
    sz_str = bb.slice_ascii(pos + 48, 10).strip()
    mem_sz = sz_str.to_i()
    break if mem_sz < 0
    dstart = pos + 60
    dlen = mem_sz
    npos = dstart + mem_sz
    npos += 1 if (npos & 1) == 1
    break if dstart + mem_sz > limit

    rname = raw_name
    if raw_name.starts_with?("#1/")
      elen = raw_name.slice(3, raw_name.size() - 3).to_i()
      if elen > 0 && elen <= dlen
        rname = macho_read_cstr_z(bb, dstart, dstart + elen)
        dstart += elen
        dlen -= elen

    is_symdef = rname == "/" || rname == "//" || rname == "/SYM64/" || rname.starts_with?("__.SYMDEF")
    if !is_symdef && dlen >= 32
      magic = bb.read_u32_le(dstart)
      return nil if magic != 0xFEEDFACF
      obj = MachOInputObj.new(ar_label + "(" + rname + ")", bb, dstart, dlen)
      return nil if !obj.parse()
      members.push(obj)
    pos = npos
  members

# Pure-Tungsten zero-subprocess archive inspector used by `driver.w` to locate `runtime-*.a`!
# Returns `[is_native_macho_or_elf, has_zstd_member, has_gc_def, has_gc_undef, has_hot_lto_cold]`.
-> cinder_inspect_archive_native(path, want_macho)
  bb = cinder_read_raw_file_buf(path)
  return [false, false, false, false, false] if bb == nil || bb.len < 68
  return [false, false, false, false, false] if bb.slice_ascii(0, 8) != "!<arch>\n"

  has_zstd = false
  has_gc_def = false
  has_gc_undef = false
  has_hot_cold = false
  saw_obj = false

  pos = 8
  limit = bb.len
  while pos + 60 <= limit
    raw_name = bb.slice_ascii(pos, 16).strip()
    mem_sz = bb.slice_ascii(pos + 48, 10).strip().to_i()
    break if mem_sz < 0
    dstart = pos + 60
    dlen = mem_sz
    npos = dstart + mem_sz
    npos += 1 if (npos & 1) == 1
    break if dstart + mem_sz > limit

    rname = raw_name
    if raw_name.starts_with?("#1/")
      elen = raw_name.slice(3, raw_name.size() - 3).to_i()
      if elen > 0 && elen <= dlen
        rname = macho_read_cstr_z(bb, dstart, dstart + elen)
        dstart += elen
        dlen -= elen

    is_symdef = rname == "/" || rname == "//" || rname == "/SYM64/" || rname.starts_with?("__.SYMDEF")
    if !is_symdef && dlen >= 32
      has_zstd = true if rname == "slab_zstd.o" || rname == "runtime_w.o"
      magic = bb.read_u32_le(dstart)
      if want_macho
        return [false, false, false, false, false] if magic != 0xFEEDFACF
        saw_obj = true
        if rname == "runtime.o" || rname == "runtime_gc.o" || rname == "runtime_w.o"
          # Scan LC_SYMTAB of runtime.o / runtime_gc.o for GC & hot-cold symbols
          ncmds = bb.read_u32_le(dstart + 16)
          coff = dstart + 32
          ci = 0
          while ci < ncmds && coff + 8 <= dstart + dlen
            cmd = bb.read_u32_le(coff)
            cmdsz = bb.read_u32_le(coff + 4)
            break if cmdsz < 8
            if cmd == 0x02 && cmdsz >= 24
              symoff = bb.read_u32_le(coff + 8)
              nsyms = bb.read_u32_le(coff + 12)
              stroff = bb.read_u32_le(coff + 16)
              strsz = bb.read_u32_le(coff + 20)
              sbase = dstart + stroff
              slim = sbase + strsz
              si = 0
              while si < nsyms && dstart + symoff + (si + 1) * 16 <= dstart + dlen
                ent = dstart + symoff + si * 16
                sx = bb.read_u32_le(ent)
                nt = bb.read_u8(ent + 4)
                if sx < strsz && (nt & 0xE0) == 0 && (nt & 0x01) != 0
                  b0 = bb.read_u8(sbase + sx)
                  if b0 == 95
                    nm = macho_read_cstr_z(bb, sbase + sx, slim)
                    if nm == "_w_bigint_alloc_hot_cold" && (nt & 0x0E) == 0x0E
                      has_hot_cold = true
                    elsif nm == "_w_gc_register_slow"
                      if (nt & 0x0E) == 0x0E
                        has_gc_def = true
                      elsif (nt & 0x0E) == 0x00
                        has_gc_undef = true
                si += 1
            coff += cmdsz
            ci += 1
      else
        return [false, false, false, false, false] if magic != 0x464C457F
        saw_obj = true
        if rname == "runtime.o" || rname == "runtime_gc.o" || rname == "runtime_w.o"
          shoff = bb.read_u64_le(dstart + 40)
          shent = bb.read_u16_le(dstart + 58)
          shnum = bb.read_u16_le(dstart + 60)
          if shoff > 0 && shent >= 64 && dstart + shoff + shnum * shent <= dstart + dlen
            si = 0
            while si < shnum
              sh = dstart + shoff + si * shent
              sht = bb.read_u32_le(sh + 4)
              if sht == 2
                soff = bb.read_u64_le(sh + 24)
                ssz = bb.read_u64_le(sh + 32)
                sln = bb.read_u32_le(sh + 40)
                if sln < shnum
                  str_sh = dstart + shoff + sln * shent
                  stro = bb.read_u64_le(str_sh + 24)
                  strz = bb.read_u64_le(str_sh + 32)
                  ns = ssz / 24
                  ki = 1
                  while ki < ns
                    se = dstart + soff + ki * 24
                    sx = bb.read_u32_le(se)
                    shn = bb.read_u16_le(se + 6)
                    if sx < strz
                      nm = macho_read_cstr_z(bb, dstart + stro + sx, dstart + stro + strz)
                      if nm == "w_bigint_alloc_hot_cold" && shn != 0
                        has_hot_cold = true
                      elsif nm == "w_gc_register_slow"
                        if shn != 0
                          has_gc_def = true
                        else
                          has_gc_undef = true
                    ki += 1
              si += 1
    pos = npos

  [saw_obj, has_zstd, has_gc_def, has_gc_undef, has_hot_cold]

# ---- 3. Dylib Install Name Reader & Link Argument Parser ----

# Extract `LC_ID_DYLIB` (`0x0D`) install name from a `.dylib` file on disk (pure Tungsten).
-> macho_read_dylib_install_name(dylib_path)
  bb = cinder_read_raw_file_buf(dylib_path)
  return nil if bb == nil || bb.len < 32
  magic = bb.read_u32_le(0)
  base = 0
  if magic == 0xBEBAFECA || magic == 0xCAFEBABE
    # Fat universal binary (big-endian header): pick CPU_TYPE_ARM64 (`0x0100000C`) slice
    nfat = ((bb.read_u8(4) << 24) | (bb.read_u8(5) << 16) | (bb.read_u8(6) << 8) | bb.read_u8(7))
    fi = 0
    while fi < nfat && 8 + (fi + 1) * 20 <= bb.len
      fo = 8 + fi * 20
      cpu = (bb.read_u8(fo) << 24) | (bb.read_u8(fo + 1) << 16) | (bb.read_u8(fo + 2) << 8) | bb.read_u8(fo + 3)
      if cpu == 0x0100000C
        base = (bb.read_u8(fo + 8) << 24) | (bb.read_u8(fo + 9) << 16) | (bb.read_u8(fo + 10) << 8) | bb.read_u8(fo + 11)
        break
      fi += 1
  return nil if base + 32 > bb.len || bb.read_u32_le(base) != 0xFEEDFACF
  ncmds = bb.read_u32_le(base + 16)
  coff = base + 32
  ci = 0
  while ci < ncmds && coff + 8 <= bb.len
    cmd = bb.read_u32_le(coff)
    cmdsz = bb.read_u32_le(coff + 4)
    break if cmdsz < 8 || coff + cmdsz > bb.len
    if cmd == 0x0D && cmdsz >= 24
      noff = bb.read_u32_le(coff + 8)
      if noff < cmdsz
        return macho_read_cstr_z(bb, coff + noff, coff + cmdsz)
    coff += cmdsz
    ci += 1
  nil

# Tokenize shell-style link args (`-L'...' -lfoo -framework Bar '/path/to/x.o'`) without spawning a shell!
-> macho_tokenize_link_args(raw)
  toks = []
  return toks if raw == nil || raw == ""
  n = cinder_blen(raw)
  i = 0
  while i < n
    while i < n && (raw.byte_at(i) == 32 || raw.byte_at(i) == 9 || raw.byte_at(i) == 10)
      i += 1
    break if i >= n
    sb = StringBuffer(32)
    while i < n && raw.byte_at(i) != 32 && raw.byte_at(i) != 9 && raw.byte_at(i) != 10
      b = raw.byte_at(i)
      if b == 39
        i += 1
        while i < n && raw.byte_at(i) != 39
          sb << raw.slice(i, 1)
          i += 1
        i += 1 if i < n
      elsif b == 34
        i += 1
        while i < n && raw.byte_at(i) != 34
          if raw.byte_at(i) == 92 && i + 1 < n
            i += 1
          sb << raw.slice(i, 1)
          i += 1
        i += 1 if i < n
      elsif b == 92 && i + 1 < n
        sb << raw.slice(i + 1, 1)
        i += 2
      else
        sb << raw.slice(i, 1)
        i += 1
    toks.push(sb.to_s())
  toks

-> macho_resolve_lib_dylib(lib_name, search_dirs)
  return "/usr/lib/libSystem.B.dylib" if lib_name == "System" || lib_name == "c" || lib_name == "m" || lib_name == "pthread" || lib_name == "dl"
  return "/usr/lib/libobjc.A.dylib"   if lib_name == "objc"
  return "/usr/lib/libz.1.dylib"      if lib_name == "z"
  return "/usr/lib/libiconv.2.dylib"  if lib_name == "iconv"
  return "/usr/lib/libsqlite3.dylib"  if lib_name == "sqlite3"

  di = 0
  while di < search_dirs.size()
    cand = search_dirs[di] + "/lib" + lib_name + ".dylib"
    if file?(cand)
      inst = macho_read_dylib_install_name(cand)
      return (inst != nil && !inst.starts_with?("@")) ? inst : cand
    di += 1
  "/usr/lib/lib" + lib_name + ".dylib"

# ---- 4. Mach-O Export Trie Builder (`LC_DYLD_EXPORTS_TRIE`) ----

+ MachOTrieNode
  rw :term_flags, :term_off, :has_term, :edge_strs, :edge_kids, :byte_off

  -> new
    @has_term = false
    @term_flags = 0
    @term_off = 0
    @edge_strs = []
    @edge_kids = []
    @byte_off = 0

-> macho_trie_insert(nodes, node_id, suffix, flags, sym_off)
  nd = nodes[node_id]
  if suffix == ""
    nd.has_term = true
    nd.term_flags = flags
    nd.term_off = sym_off
    return nil

  b0 = suffix.byte_at(0)
  ei = 0
  while ei < nd.edge_strs.size()
    lbl = nd.edge_strs[ei]
    if lbl.byte_at(0) == b0
      # Compute common prefix length between `lbl` and `suffix`
      ll = cinder_blen(lbl)
      sl = cinder_blen(suffix)
      min_l = ll < sl ? ll : sl
      cp = 0
      while cp < min_l && lbl.byte_at(cp) == suffix.byte_at(cp)
        cp += 1
      if cp == ll
        return macho_trie_insert(nodes, nd.edge_kids[ei], suffix.slice(cp, sl - cp), flags, sym_off)
      # Split existing edge at `cp`
      old_kid = nd.edge_kids[ei]
      mid_id = nodes.size()
      mid_nd = MachOTrieNode.new()
      nodes.push(mid_nd)
      mid_nd.edge_strs.push(lbl.slice(cp, ll - cp))
      mid_nd.edge_kids.push(old_kid)
      nd.edge_strs[ei] = lbl.slice(0, cp)
      nd.edge_kids[ei] = mid_id
      rest = suffix.slice(cp, sl - cp)
      if rest == ""
        mid_nd.has_term = true
        mid_nd.term_flags = flags
        mid_nd.term_off = sym_off
      else
        leaf_id = nodes.size()
        leaf_nd = MachOTrieNode.new()
        leaf_nd.has_term = true
        leaf_nd.term_flags = flags
        leaf_nd.term_off = sym_off
        nodes.push(leaf_nd)
        mid_nd.edge_strs.push(rest)
        mid_nd.edge_kids.push(leaf_id)
      return nil
    ei += 1

  leaf_id = nodes.size()
  leaf_nd = MachOTrieNode.new()
  leaf_nd.has_term = true
  leaf_nd.term_flags = flags
  leaf_nd.term_off = sym_off
  nodes.push(leaf_nd)
  nd.edge_strs.push(suffix)
  nd.edge_kids.push(leaf_id)
  nil

# Build `LC_DYLD_EXPORTS_TRIE` `ByteBuf` from `[[sym_name, flags, vaddr_offset], ...]`.
-> macho_build_exports_trie(exports_list)
  nodes = [MachOTrieNode.new()]
  i = 0
  while i < exports_list.size()
    ex = exports_list[i]
    macho_trie_insert(nodes, 0, ex[0], ex[1], ex[2])
    i += 1

  # Fixed-point offset relaxation (converges in 2-3 iterations since ULEB128 offsets are monotonic)
  iter = 0
  changed = true
  while changed && iter < 8
    changed = false
    cur = 0
    ni = 0
    while ni < nodes.size()
      nd = nodes[ni]
      if nd.byte_off != cur
        nd.byte_off = cur
        changed = true
      sz = 0
      if nd.has_term
        tlen = macho_uleb128_len(nd.term_flags) + macho_uleb128_len(nd.term_off)
        sz += macho_uleb128_len(tlen) + tlen
      else
        sz += 1
      sz += 1
      ei = 0
      while ei < nd.edge_strs.size()
        sz += cinder_blen(nd.edge_strs[ei]) + 1 + macho_uleb128_len(nodes[nd.edge_kids[ei]].byte_off)
        ei += 1
      cur += sz
      ni += 1
    iter += 1

  out = ByteBuf.new(nodes.size() * 24 + 32)
  ni = 0
  while ni < nodes.size()
    nd = nodes[ni]
    if nd.has_term
      tlen = macho_uleb128_len(nd.term_flags) + macho_uleb128_len(nd.term_off)
      macho_put_uleb128(out, tlen)
      macho_put_uleb128(out, nd.term_flags)
      macho_put_uleb128(out, nd.term_off)
    else
      out.put_u8(0)
    out.put_u8(nd.edge_strs.size())
    ei = 0
    while ei < nd.edge_strs.size()
      out.put_ascii(nd.edge_strs[ei])
      out.put_u8(0)
      macho_put_uleb128(out, nodes[nd.edge_kids[ei]].byte_off)
      ei += 1
    ni += 1
  out.align_to(8, 0)
  out

# ---- 5. Sort Helper for Per-Page Chained Fixups ----

# Sort `[[seg_off, is_bind, payload_u64], ...]` ascending by `seg_off`
-> macho_sort_fixups(arr)
  i = 1
  while i < arr.size()
    cur = arr[i]
    j = i - 1
    while j >= 0 && arr[j][0] > cur[0]
      arr[j + 1] = arr[j]
      j -= 1
    arr[j + 1] = cur
    i += 1
  arr

# Encode `dyld_chained_starts_in_segment` and patch 64-bit `DYLD_CHAINED_PTR_64_OFFSET` chains in `seg_buf`!
# Buckets fixups by 16KB page first so sorting is O(N) even when input relocs are reverse-ordered!
-> macho_apply_segment_chains(seg_buf, seg_buf_foff_delta, seg_vmaddr, seg_filesize, fixups)
  page_count = seg_filesize > 0 ? ((seg_filesize + MACHO_PAGE_SIZE - 1) >> 14) : 1
  page_starts = Array.new(page_count, 0xFFFF)
  page_buckets = Array.new(page_count, nil)

  n = fixups.size()
  fi = 0
  while fi < n
    fx = fixups[fi]
    p_idx = fx[0] >> 14
    if p_idx >= 0 && p_idx < page_count
      bkt = page_buckets[p_idx]
      if bkt == nil
        bkt = [fx]
        page_buckets[p_idx] = bkt
      else
        bkt.push(fx)
    fi += 1

  seg_raw = seg_buf.raw_ptr()
  pi = 0
  while pi < page_count
    bkt = page_buckets[pi]
    if bkt != nil && bkt.size() > 0
      # Reverse if descending (clang/Cinder emit Mach-O relocs in reverse offset order) so insertion sort is O(k)!
      bn = bkt.size()
      if bn > 2 && bkt[0][0] > bkt[bn - 1][0]
        lo = 0; hi = bn - 1
        while lo < hi
          tmp = bkt[lo]; bkt[lo] = bkt[hi]; bkt[hi] = tmp
          lo += 1; hi -= 1
      macho_sort_fixups(bkt)
      page_starts[pi] = bkt[0][0] & 0x3FFF
      bi = 0
      while bi < bn
        cur_off = bkt[bi][0]
        is_bind = bkt[bi][1]
        val = bkt[bi][2]
        nxt_delta = (bi + 1 < bn) ? ((bkt[bi + 1][0] - cur_off) >> 2) : 0
        chained_qword = is_bind ? ((1 << 63) | ((nxt_delta & 0xFFF) << 51) | (val & 0xFFFFFF)) : (((nxt_delta & 0xFFF) << 51) | (val & 0xFFFFFFFFF))
        cinder_store64(seg_raw, cur_off - seg_buf_foff_delta, chained_qword)
        bi += 1
    pi += 1

  # Emit `dyld_chained_starts_in_segment`: 22 + 2*page_count bytes, padded to 8 bytes
  st = ByteBuf.new(32 + page_count * 2)
  raw_sz = 22 + page_count * 2
  aligned_sz = macho_align_up(raw_sz, 8)
  st.put_u32_le(aligned_sz)
  st.put_u16_le(MACHO_PAGE_SIZE)                  # page_size = 0x4000
  st.put_u16_le(6)                                # DYLD_CHAINED_PTR_64_OFFSET = 6
  st.put_u64_le(seg_vmaddr - MACHO_TEXT_VMADDR)   # segment_offset
  st.put_u32_le(0)                                # max_valid_pointer
  st.put_u16_le(page_count)
  pi = 0
  while pi < page_count
    st.put_u16_le(page_starts[pi])
    pi += 1
  st.align_to(8, 0)
  st

# ---- 6. Direct `MH_EXECUTE` Linker Engine ----

-> macho_ensure_import(snm, add_v, import_keys, import_key_map)
  k = add_v == 0 ? snm : (snm + "|" + add_v.to_s())
  idx = import_key_map[k]
  if idx == nil
    idx = import_keys.size()
    import_key_map[k] = idx
    import_keys.push([snm, add_v])
  idx

-> macho_ensure_got(snm, got_syms, got_idx_map, defined_map, common_map, builtin_hdr_syms, import_keys, import_key_map)
  gi = got_idx_map[snm]
  if gi == nil
    gi = got_syms.size()
    got_idx_map[snm] = gi
    got_syms.push(snm)
    if defined_map[snm] == nil && common_map[snm] == nil && builtin_hdr_syms[snm] == nil
      macho_ensure_import(snm, 0, import_keys, import_key_map)
  gi

-> macho_ensure_stub(snm, stub_syms, stub_idx_map, got_syms, got_idx_map, defined_map, common_map, builtin_hdr_syms, import_keys, import_key_map)
  si = stub_idx_map[snm]
  if si == nil
    si = stub_syms.size()
    stub_idx_map[snm] = si
    stub_syms.push(snm)
    macho_ensure_got(snm, got_syms, got_idx_map, defined_map, common_map, builtin_hdr_syms, import_keys, import_key_map)
  si

# Redirect a direct call through a local tail branch. Run after relocation
# so both forward and backward definitions have their final displacement.
# The entry point and any address-taken references keep their original PC.
-> macho_forward_call(buf, size, off) (i64 i64 i64) i64
  return 0 if off < 0 || off > size - 4 || (off & 3) != 0
  call = cinder_load32(buf, off)
  return 0 if (call & 0xfc000000) != 0x94000000
  target = off + (((call & 0x03ffffff) ^ 0x02000000) - 0x02000000) * 4
  return 0 if target < 0 || target + 4 > size
  jump = cinder_load32(buf, target)
  return 0 if (jump & 0xfc000000) != 0x14000000
  dest = target + (((jump & 0x03ffffff) ^ 0x02000000) - 0x02000000) * 4
  return 0 if dest < 0 || dest + 4 > size || dest == target || dest == off
  diff = (dest - off) >> 2
  return 0 if diff < -33554432 || diff > 33554431
  cinder_store32(buf, off, 0x94000000 | (diff & 0x03ffffff))
  1

-> macho_resolve_rel_target(obj_r, r_ext_b, r_sym_i, global_vaddr)
  if r_ext_b == 0
    if r_sym_i >= 1 && r_sym_i < obj_r.sections.size()
      s_t = obj_r.sections[r_sym_i]
      return [true, s_t.out_vaddr - s_t.in_addr, ""]
    return [true, 0, ""]
  nt_r = (obj_r.sym_ntype[r_sym_i] ## i64) & 0xFF
  if (nt_r & 0x01) == 0 && (nt_r & 0x0E) == 0x0E
    return [true, obj_r.sym_vaddr[r_sym_i], ""]
  snm_r = obj_r.sym_names[r_sym_i]
  gv = global_vaddr[snm_r]
  return [true, gv, snm_r] if gv != nil
  [false, 0, snm_r]

-> macho_emit_sec64(out, snm, gnm, addr, sz, foff, algn_sh, flgs, res1, res2)
  macho_put_pad16(out, snm)
  macho_put_pad16(out, gnm)
  out.put_u64_le(addr)
  out.put_u64_le(sz)
  out.put_u32_le(foff)
  out.put_u32_le(algn_sh)
  out.put_u32_le(0)
  out.put_u32_le(0)
  out.put_u32_le(flgs)
  out.put_u32_le(res1)
  out.put_u32_le(res2)
  out.put_u32_le(0)
  nil

# A small function can straddle two Apple VM pages even when just its
# entry fits on the first. Spend at most 1 KiB on these small gaps.
# Retain the larger allowance for functions that nearly fill a page.
-> macho_page_fit_padding(addr, size, limit, budget)
  if size < 12288
    return 0 if size < 64 || size > 4096
    limit = 1024 if limit > 1024
  elsif size > MACHO_PAGE_SIZE
    # Ignore the complete pages between the entry and the final
    # fragment. A nearly full last page can spill into one more page
    # for exactly the same reason as a nearly full single page.
    size = ((size - 1) & (MACHO_PAGE_SIZE - 1)) + 1
    return 0 if size < 12288
  remaining = MACHO_PAGE_SIZE - (addr & (MACHO_PAGE_SIZE - 1))
  return 0 if remaining >= size || remaining > limit || remaining > budget || (remaining & 3) != 0
  remaining

+ MachO64ExecLinker
  rw :forward_calls
  rw :explicit_objs, :archives, :dylibs, :export_dynamic, :sdk_ver_u32, :info_plist_buf
  rw :dlopen_handles, :p_dladdr, :dlinfo_arr, :sym_ord_cache

  -> new(tuning = nil)
    @min_text_align = tuning == nil ? 4 : tuning.macho_text_alignment()
    @page_text_align = tuning == nil ? 4 : tuning.macho_page_text_alignment()
    @page_fit = tuning == nil ? 0 : tuning.macho_page_fit()
    @forward_calls = false
    @explicit_objs = []
    @archives = []
    @dylibs = ["/usr/lib/libSystem.B.dylib"]
    @export_dynamic = false
    # LC_BUILD_VERSION minos/sdk: this host's release unless the driver sets
    # the target's (cinder_macos_min_version).
    @sdk_ver_u32 = cinder_macho_version_u32(cinder_host_macos_version())
    @info_plist_buf = nil
    @dlopen_handles = nil
    @p_dladdr = 0
    @dlinfo_arr = nil
    @sym_ord_cache = nil

  -> add_dylib(install_path)
    return nil if install_path == nil || install_path == ""
    i = 0
    while i < @dylibs.size()
      return nil if @dylibs[i] == install_path
      i += 1
    @dylibs.push(install_path)
    nil

  -> add_obj_buf(name, bb)
    obj = MachOInputObj.new(name, bb, 0, bb.len)
    return false if !obj.parse()
    return false if obj.has_exotic_reloc
    @explicit_objs.push(obj)
    true

  -> add_obj_file(path)
    bb = cinder_read_raw_file_buf(path)
    return false if bb == nil
    add_obj_buf(path, bb)

  -> add_archive_file(path, bb = nil)
    bb = cinder_read_raw_file_buf(path) if bb == nil
    return false if bb == nil
    members = macho_parse_archive_buf(bb, path)
    return false if members == nil
    @archives.push(members)
    true

  # Configure extra libraries/frameworks/objects from `needs` and `extra_link_args`
  -> apply_link_options(needs, extra_link_args)
    # No OpenSSL directory here: a TLS=1 link names its own with -L (the
    # compiler's `openssl_lookup`, or `toolchain.sh openssl` from cinder.w),
    # and an -L is searched before these.
    search_dirs = [
      "/opt/homebrew/lib",
      "/opt/homebrew/opt/zstd/lib",
      "/opt/homebrew/opt/libnghttp2/lib",
      "/usr/local/lib",
      "/usr/lib"
    ]
    if needs != nil
      @export_dynamic = true if needs[:dyn_exp] == true
      if needs[:native_w_rt] != true
        if needs[:zstd] == true
          add_dylib(macho_resolve_lib_dylib("zstd", search_dirs))
        if needs[:tls] == true
          add_dylib(macho_resolve_lib_dylib("ssl", search_dirs))
          add_dylib(macho_resolve_lib_dylib("crypto", search_dirs))
        if needs[:http2] == true
          add_dylib(macho_resolve_lib_dylib("nghttp2", search_dirs))
        if needs[:bridges]
          fws = ["Metal", "Foundation", "AppKit", "QuartzCore", "CoreGraphics", "CoreVideo", "IOKit", "CoreFoundation"]
          fi = 0
          while fi < fws.size()
            add_dylib(macho_framework_install_name(fws[fi]))
            fi += 1
          add_dylib("/usr/lib/libobjc.A.dylib")
        if needs[:blas] || needs[:sparse]
          add_dylib(macho_framework_install_name("Accelerate"))
        if needs[:quartz]
          qfws = ["CoreGraphics", "CoreText", "ImageIO", "CoreFoundation"]
          qi = 0
          while qi < qfws.size()
            add_dylib(macho_framework_install_name(qfws[qi]))
            qi += 1
        if needs[:credentials]
          cfws = ["Foundation", "Security", "CoreFoundation"]
          ci = 0
          while ci < cfws.size()
            add_dylib(macho_framework_install_name(cfws[ci]))
            ci += 1
          add_dylib("/usr/lib/libobjc.A.dylib")
        if needs[:media]
          mfws = ["VideoToolbox", "CoreMedia", "CoreVideo", "AVFoundation", "AVFAudio", "AudioToolbox", "Foundation", "CoreFoundation"]
          mi = 0
          while mi < mfws.size()
            add_dylib(macho_framework_install_name(mfws[mi]))
            mi += 1
          add_dylib("/usr/lib/libobjc.A.dylib")

    toks = macho_tokenize_link_args(extra_link_args)
    ti = 0
    while ti < toks.size()
      tk = toks[ti]
      if tk == "-L" && ti + 1 < toks.size()
        search_dirs.unshift(toks[ti + 1])
        ti += 1
      elsif tk.starts_with?("-L") && tk.size() > 2
        search_dirs.unshift(tk.slice(2, tk.size() - 2))
      elsif tk == "-l" && ti + 1 < toks.size()
        add_dylib(macho_resolve_lib_dylib(toks[ti + 1], search_dirs))
        ti += 1
      elsif tk.starts_with?("-l") && tk.size() > 2
        add_dylib(macho_resolve_lib_dylib(tk.slice(2, tk.size() - 2), search_dirs))
      elsif tk == "-framework" && ti + 1 < toks.size()
        fw = toks[ti + 1]
        add_dylib(macho_framework_install_name(fw))
        ti += 1
      elsif (tk == "--info-plist" || tk == "-info-plist") && ti + 1 < toks.size()
        plist_bb = cinder_read_raw_file_buf(toks[ti + 1])
        return false if plist_bb == nil
        @info_plist_buf = plist_bb
        ti += 1
      elsif tk == "-sectcreate" && ti + 3 < toks.size()
        if toks[ti + 1] == "__TEXT" && toks[ti + 2] == "__info_plist"
          plist_bb = cinder_read_raw_file_buf(toks[ti + 3])
          return false if plist_bb == nil
          @info_plist_buf = plist_bb
        ti += 3
      elsif tk == "-export_dynamic"
        @export_dynamic = true
      elsif tk.ends_with?(".o")
        return false if !add_obj_file(tk)
      elsif tk.ends_with?(".a")
        return false if !add_archive_file(tk)
      elsif tk.ends_with?(".dylib")
        inst = macho_read_dylib_install_name(tk)
        add_dylib(inst != nil ? inst : tk)
      ti += 1
    true

  # Map an owning dylib path from `dladdr` to our 1-based LC_LOAD_DYLIB ordinal,
  # or `0xFE` (`BIND_SPECIAL_DYLIB_FLAT_LOOKUP`) when the symbol lives in a
  # transitive/re-exported dylib not directly matched.
  -> match_owner_dylib_ordinal(fname)
    return 0xFE if fname == ""
    return 1 if fname == "/usr/lib/libSystem.B.dylib" || fname.starts_with?("/usr/lib/system/")
    di = 0
    while di < @dylibs.size()
      return di + 1 if @dylibs[di] == fname
      di += 1
    fw_pfx = macho_umbrella_fw_prefix(fname)
    if fw_pfx != ""
      di = 0
      while di < @dylibs.size()
        return di + 1 if @dylibs[di].starts_with?(fw_pfx)
        di += 1
    stem = macho_dylib_stem(fname)
    if stem.starts_with?("lib")
      di = 0
      while di < @dylibs.size()
        return di + 1 if macho_dylib_stem(@dylibs[di]) == stem
        di += 1
    0xFE

  # Resolve 1-based dylib ordinal (`1..N`) for imported symbol `sym_name` (`_puts` -> `"puts"`).
  # Uses `dladdr` on the resolved symbol address so two-level namespace bindings point to
  # the true owning library rather than a library that only transitively loads it.
  -> resolve_dylib_ordinal(sym_name)
    return 1 if @dylibs.size() <= 1
    return 0xFE if cinder_host_os() != "macos"
    @sym_ord_cache = {} if @sym_ord_cache == nil
    cached = @sym_ord_cache[sym_name]
    return cached if cached != nil
    if @dlopen_handles == nil
      @dlopen_handles = []
      p_dlopen = cinder_resolve_c_sym("dlopen")
      @p_dladdr = cinder_resolve_c_sym("dladdr")
      @dlinfo_arr = u8[32]
      di = 0
      while di < @dylibs.size()
        h = 0
        if p_dlopen != 0
          c_arr = cinder_str_to_cstr_u8(@dylibs[di])
          h = cinder_raw_call2(p_dlopen, cinder_raw_u8_ptr(wvalue_bits(c_arr) ## i64), 1)
        @dlopen_handles.push(h)
        di += 1

    c_sym = sym_name.starts_with?("_") ? sym_name.slice(1, cinder_blen(sym_name) - 1) : sym_name
    found_ptr = 0
    di = 0
    while di < @dlopen_handles.size()
      h = @dlopen_handles[di]
      if h != 0
        found = ccall("w_dlsym", h, c_sym)
        if found != nil && (found ## i64) != 0
          found_ptr = found ## i64
          break
      di += 1

    ord = 0xFE
    if found_ptr != 0 && @p_dladdr != 0
      info_ptr = cinder_raw_u8_ptr(wvalue_bits(@dlinfo_arr) ## i64)
      ok_da = cinder_raw_call2(@p_dladdr, found_ptr, info_ptr)
      if ok_da != 0
        fname_ptr = cinder_load64(info_ptr, 0)
        fname = macho_read_cstr_ptr(fname_ptr)
        ord = match_owner_dylib_ordinal(fname)
    @sym_ord_cache[sym_name] = ord
    ord

  # The text base depends on the load commands. Use its final address so
  # a page boundary in the buffer is also a page boundary in the image.
  # Limit cumulative padding to 1/64 of the regular text layout.
  -> layout_text(active_objs, text_base)
    text_buf = ByteBuf.new(65536)
    extra = 0
    limit = @page_fit
    min_text_align = @min_text_align
    page_text_align = @page_text_align
    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      si = 1
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k == MEXEC_TEXT
          if sec.ds_enabled
            sec.out_off = text_buf.len
            a_st = sec.atom_starts
            a_en = sec.atom_ends
            a_lv = sec.atom_live
            a_oo = sec.atom_out_off
            obj_src_base = obj.bb.raw_ptr() + obj.base_off + sec.foff
            na = a_st.size()
            ai_c = 0
            while ai_c < na
              if a_lv[ai_c] != 0
                st_o = a_st[ai_c]
                en_o = a_en[ai_c]
                al_a = (st_o & 63) == 0 ? 64 : ((st_o & 15) == 0 ? 16 : 4)
                al_a = min_text_align if al_a < min_text_align
                # The M3 Max layout sweep covered 4 to 32 KiB. A 12 KiB
                # threshold protects large callers without moving as many
                # unrelated loops. See benchmarks/blood/armreuse/thresholds.csv.
                al_a = page_text_align if al_a < page_text_align && en_o - st_o >= 12288
                if (text_buf.len & 3) == 0
                  while (text_buf.len & (al_a - 1)) != 0
                    text_buf.put_u32_le(0xD503201F)   # ARM64 NOP
                else
                  text_buf.align_to(al_a, 0)
                alen = en_o - st_o
                if limit > 0 && ((text_base + text_buf.len) & (MACHO_PAGE_SIZE - 1)) + alen > MACHO_PAGE_SIZE
                  pad = macho_page_fit_padding(text_base + text_buf.len, alen, limit, ((text_buf.len - extra) >> 6) - extra)
                  extra += pad
                  while pad > 0
                    text_buf.put_u32_le(0xD503201F)
                    pad -= 4
                a_oo[ai_c] = text_buf.len
                if alen > 0
                  text_buf.reserve(alen)
                  cinder_raw_memcpy(text_buf.raw_ptr() + text_buf.len, obj_src_base + st_o, alen)
                  text_buf.len += alen
              ai_c += 1
          else
            if (sec.align_pow2 >= 4) && ((text_buf.len & 3) == 0)
              while (text_buf.len & (sec.align_pow2 - 1)) != 0
                text_buf.put_u32_le(0xD503201F)   # ARM64 NOP
            else
              text_buf.align_to(sec.align_pow2, 0)
            sec.out_off = text_buf.len
            if sec.size > 0
              text_buf.reserve(sec.size)
              cinder_raw_memcpy(text_buf.raw_ptr() + text_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
              text_buf.len += sec.size
        si += 1
      oi += 1
    text_buf.align_to(4, 0)
    text_buf

  # Link all inputs into a signed `MH_EXECUTE` `ByteBuf` (`ident_name` used in `CS_CodeDirectory`).
  -> link_to_buf(ident_name = "a.out")
    return nil if @explicit_objs.size() == 0

    # ---- Step 1: Lazy demand-driven static archive (`.a`) member resolution ----
    active_objs = []
    defined_map = {}        # sym_name => [obj_idx_in_active, sym_idx_in_obj, is_weak_def]
    common_map = {}         # sym_name => [size, align_pow2]
    undef_queue = ["_main"]
    queued_set = {"_main" => true}

    oi = 0
    while oi < @explicit_objs.size()
      obj = @explicit_objs[oi]
      a_idx = active_objs.size()
      active_objs.push(obj)
      di = 0
      while di < obj.ext_defs.size()
        ed = obj.ext_defs[di]
        ex = defined_map[ed[0]]
        if ex == nil || (ex[2] && !ed[2])
          defined_map[ed[0]] = [a_idx, ed[1], ed[2]]
        di += 1
      ci = 0
      while ci < obj.common_defs.size()
        cd = obj.common_defs[ci]
        prev_c = common_map[cd[0]]
        if prev_c == nil || cd[1] > prev_c[1]
          common_map[cd[0]] = [cd[1], cd[2]]
        ci += 1
      ui = 0
      while ui < obj.needed_undefs.size()
        unm = obj.needed_undefs[ui][0]
        if queued_set[unm] == nil
          queued_set[unm] = true
          undef_queue.push(unm)
        ui += 1
      oi += 1

    # Index archive members by external defined / common symbol (first provider wins per archive)
    ar_sym_provider = {}
    ar_pulled = {}
    ai = 0
    while ai < @archives.size()
      mems = @archives[ai]
      mi = 0
      while mi < mems.size()
        mobj = mems[mi]
        mkey = ai * 1000000 + mi
        di = 0
        while di < mobj.ext_defs.size()
          snm = mobj.ext_defs[di][0]
          ar_sym_provider[snm] = [ai, mi, mkey] if ar_sym_provider[snm] == nil
          di += 1
        ci = 0
        while ci < mobj.common_defs.size()
          snm = mobj.common_defs[ci][0]
          ar_sym_provider[snm] = [ai, mi, mkey] if ar_sym_provider[snm] == nil
          ci += 1
        mi += 1
      ai += 1

    qi = 0
    while qi < undef_queue.size()
      want = undef_queue[qi]
      qi += 1
      if defined_map[want] == nil && common_map[want] == nil
        prov = ar_sym_provider[want]
        if prov != nil && ar_pulled[prov[2]] == nil
          ar_pulled[prov[2]] = true
          mobj = @archives[prov[0]][prov[1]]
          return nil if mobj.has_exotic_reloc
          a_idx = active_objs.size()
          active_objs.push(mobj)
          di = 0
          while di < mobj.ext_defs.size()
            ed = mobj.ext_defs[di]
            ex = defined_map[ed[0]]
            if ex == nil || (ex[2] && !ed[2])
              defined_map[ed[0]] = [a_idx, ed[1], ed[2]]
            di += 1
          ci = 0
          while ci < mobj.common_defs.size()
            cd = mobj.common_defs[ci]
            prev_c = common_map[cd[0]]
            if prev_c == nil || cd[1] > prev_c[1]
              common_map[cd[0]] = [cd[1], cd[2]]
            ci += 1
          ui = 0
          while ui < mobj.needed_undefs.size()
            unm = mobj.needed_undefs[ui][0]
            if queued_set[unm] == nil
              queued_set[unm] = true
              undef_queue.push(unm)
            ui += 1

    if defined_map["_main"] == nil
      ccall("w_eputs", "cinder direct-link: undefined entry symbol _main")
      return nil

    # Built-in Mach-O image header aliases (`__mh_execute_header` & `___dso_handle`)
    builtin_hdr_syms = {"__mh_execute_header" => true, "___dso_handle" => true}

    # ---- Step 1b: Atom Dead-Stripping (`MH_SUBSECTIONS_VIA_SYMBOLS`) ----
    # Split eligible code and constant sections at symbol boundaries and run
    # BFS reachability from `_main` (plus unsplit section references, `N_NO_DEAD_STRIP`, and
    # all external defs when `@export_dynamic` is set). Dead runtime functions are
    # completely omitted from `__text`, `__stubs`, `__got`, and `LC_DYLD_CHAINED_FIXUPS`!
    do_dead_strip = env("CINDER_NO_DEAD_STRIP") != "1"
    if do_dead_strip
      # 1. Partition each eligible section into sorted atoms and bucket its relocations.
      oi = 0
      while oi < active_objs.size()
        obj = active_objs[oi]
        if (obj.hdr_flags & 0x2000) != 0 && !obj.has_text_sec_reloc
          nsym_o = obj.sym_names.size()
          si = 1
          while si < obj.sections.size()
            sec = obj.sections[si]
            # Only split regular, relocation-free constants. Leave literal
            # pools, attributed sections and fixed layouts intact.
            split_data = sec.out_kind == MEXEC_RODATA && sec.sectname == "__const" && sec.flags == 0 && !sec.keep_layout
            split_atoms = sec.out_kind == MEXEC_TEXT || split_data
            if split_atoms && sec.size > 0 && nsym_o > 0
              # Collect each symbol and its offset within the section.
              s_offs = i64[0]
              s_idxs = i64[0]
              last_off = -1
              ordered = true
              sy = 0
              while sy < nsym_o
                nt = (obj.sym_ntype[sy] ## i64) & 0xFF
                ns = (obj.sym_nsect[sy] ## i64) & 0xFF
                if (nt & 0xE0) == 0 && (nt & 0x0E) == 0x0E && ns == si
                  off = obj.sym_nval[sy] - sec.in_addr
                  # N_ALT_ENTRY is an interior label, and a section-end
                  # symbol depends on the full layout. Keep both intact.
                  if ((obj.sym_ndesc[sy] ## i64) & 0x0200) != 0 || (split_data && (off < 0 || off >= sec.size))
                    split_atoms = false
                    break
                  if off >= 0 && off < sec.size
                    ordered = false if off < last_off
                    last_off = off
                    s_offs.push(off)
                    s_idxs.push(sy)
                sy += 1

              n_ts = s_offs.size()
              if n_ts > 0 && split_atoms
                # Iterative heapsort ascending by `(off, sy)` in O(n log n)
                # The object writer usually emits the constants in address
                # order. Equal offsets are already in symbol-index order.
                k_h = ordered ? -1 : ((n_ts >> 1) - 1)
                while k_h >= 0
                  cur_h = k_h
                  while true
                    l_h = (cur_h << 1) + 1
                    break if l_h >= n_ts
                    r_h = l_h + 1
                    mx_h = l_h
                    if r_h < n_ts && (s_offs[r_h] > s_offs[l_h] || (s_offs[r_h] == s_offs[l_h] && s_idxs[r_h] > s_idxs[l_h]))
                      mx_h = r_h
                    break if s_offs[cur_h] > s_offs[mx_h] || (s_offs[cur_h] == s_offs[mx_h] && s_idxs[cur_h] >= s_idxs[mx_h])
                    to = s_offs[cur_h]; s_offs[cur_h] = s_offs[mx_h]; s_offs[mx_h] = to
                    ti = s_idxs[cur_h]; s_idxs[cur_h] = s_idxs[mx_h]; s_idxs[mx_h] = ti
                    cur_h = mx_h
                  k_h -= 1
                end_h = ordered ? 0 : (n_ts - 1)
                while end_h > 0
                  to = s_offs[0]; s_offs[0] = s_offs[end_h]; s_offs[end_h] = to
                  ti = s_idxs[0]; s_idxs[0] = s_idxs[end_h]; s_idxs[end_h] = ti
                  cur_h = 0
                  while true
                    l_h = (cur_h << 1) + 1
                    break if l_h >= end_h
                    r_h = l_h + 1
                    mx_h = l_h
                    if r_h < end_h && (s_offs[r_h] > s_offs[l_h] || (s_offs[r_h] == s_offs[l_h] && s_idxs[r_h] > s_idxs[l_h]))
                      mx_h = r_h
                    break if s_offs[cur_h] > s_offs[mx_h] || (s_offs[cur_h] == s_offs[mx_h] && s_idxs[cur_h] >= s_idxs[mx_h])
                    to = s_offs[cur_h]; s_offs[cur_h] = s_offs[mx_h]; s_offs[mx_h] = to
                    ti = s_idxs[cur_h]; s_idxs[cur_h] = s_idxs[mx_h]; s_idxs[mx_h] = ti
                    cur_h = mx_h
                  end_h -= 1

                # Build unique atom boundaries + `sym_to_atom` map
                a_starts = i64[0]
                a_ends   = i64[0]
                s2a      = i32[nsym_o]
                sy = 0
                while sy < nsym_o
                  s2a[sy] = -1 ## i32
                  sy += 1
                has_prefix_anon = false
                if s_offs[0] > 0
                  a_starts.push(0)
                  has_prefix_anon = true
                prev_off = -1
                ti = 0
                while ti < n_ts
                  off = s_offs[ti]
                  if off != prev_off
                    a_starts.push(off)
                    prev_off = off
                  s2a[s_idxs[ti]] = (a_starts.size() - 1) ## i32
                  ti += 1
                n_atoms = a_starts.size()
                ai_s = 0
                while ai_s < n_atoms
                  a_ends.push(ai_s + 1 < n_atoms ? a_starts[ai_s + 1] : sec.size)
                  ai_s += 1

                a_live = u8[n_atoms]
                a_out  = i64[n_atoms]
                a_head = i32[n_atoms]
                ai_s = 0
                while ai_s < n_atoms
                  a_live[ai_s] = 0 ## u8
                  a_out[ai_s]  = 0
                  a_head[ai_s] = -1 ## i32
                  ai_s += 1
                if has_prefix_anon
                  a_live[0] = 1 ## u8

                nrel = sec.nreloc
                r_atom = i32[nrel]
                r_next = i32[nrel]
                if nrel > 0
                  macho_index_relocs(obj.bb.raw_ptr() + obj.base_off + sec.reloff, nrel, a_starts, r_atom, a_head, r_next)

                sec.ds_enabled    = true
                sec.atom_starts   = a_starts
                sec.atom_ends     = a_ends
                sec.atom_live     = a_live
                sec.atom_out_off  = a_out
                sec.sym_to_atom   = s2a
                sec.rel_atom      = r_atom
                sec.atom_rel_head = a_head
                sec.rel_next      = r_next
            si += 1
        oi += 1

      # 2. BFS reachability worklist (`live_q_o`, `live_q_s`, `live_q_a`)
      live_q_o = i32[0]
      live_q_s = i32[0]
      live_q_a = i32[0]

      # Seed `_main` (and all external symbols when `@export_dynamic` is set)
      m_rec = defined_map["_main"]
      if m_rec != nil
        m_o = active_objs[m_rec[0]]
        m_ns = (m_o.sym_nsect[m_rec[1]] ## i64) & 0xFF
        if m_ns >= 1 && m_ns < m_o.sections.size()
          m_sec = m_o.sections[m_ns]
          if m_sec.ds_enabled
            m_aid = m_sec.sym_to_atom[m_rec[1]] ## i64
            if m_aid >= 0 && m_sec.atom_live[m_aid] == 0
              m_sec.atom_live[m_aid] = 1 ## u8
              live_q_o.push(m_rec[0] ## i32)
              live_q_s.push(m_ns ## i32)
              live_q_a.push(m_aid ## i32)

      if @export_dynamic
        ed_keys = defined_map.keys
        edi = 0
        while edi < ed_keys.size()
          erec = defined_map[ed_keys[edi]]
          eo = active_objs[erec[0]]
          ens = (eo.sym_nsect[erec[1]] ## i64) & 0xFF
          if ens >= 1 && ens < eo.sections.size()
            esec = eo.sections[ens]
            if esec.ds_enabled
              eaid = esec.sym_to_atom[erec[1]] ## i64
              if eaid >= 0 && esec.atom_live[eaid] == 0
                esec.atom_live[eaid] = 1 ## u8
                live_q_o.push(erec[0] ## i32)
                live_q_s.push(ens ## i32)
                live_q_a.push(eaid ## i32)
          edi += 1

      # Seed from `N_NO_DEAD_STRIP` symbols and every kept non-dead-stripped section's relocs
      oi = 0
      while oi < active_objs.size()
        obj = active_objs[oi]
        nsym_o = obj.sym_names.size()
        si = 1
        while si < obj.sections.size()
          sec = obj.sections[si]
          if sec.ds_enabled
            # Seed any `N_NO_DEAD_STRIP` symbol or anonymous prefix atom already marked live
            if sec.atom_live[0] != 0
              live_q_o.push(oi ## i32)
              live_q_s.push(si ## i32)
              live_q_a.push(0 ## i32)
            sy = 0
            while sy < nsym_o
              if (((obj.sym_nsect[sy] ## i64) & 0xFF) == si) && (((obj.sym_ndesc[sy] ## i64) & 0x0020) != 0)
                said = sec.sym_to_atom[sy] ## i64
                if said >= 0 && sec.atom_live[said] == 0
                  sec.atom_live[said] = 1 ## u8
                  live_q_o.push(oi ## i32)
                  live_q_s.push(si ## i32)
                  live_q_a.push(said ## i32)
              sy += 1
          elsif sec.out_kind != MEXEC_SKIP && sec.nreloc > 0
            obj_raw_d = obj.bb.raw_ptr()
            r_base_d = obj.base_off + sec.reloff
            ri = 0
            while ri < sec.nreloc
              r_info = cinder_load32(obj_raw_d, r_base_d + (ri << 3) + 4)
              r_sym  = r_info & 0x00FFFFFF
              r_ext  = (r_info >> 27) & 1
              r_type = (r_info >> 28) & 0xF
              if r_ext == 1 && r_type != 10 && r_sym < nsym_o
                t_oi = oi
                t_sy = r_sym
                nt_t = (obj.sym_ntype[r_sym] ## i64) & 0xFF
                if (nt_t & 0x01) != 0
                  rec_t = defined_map[obj.sym_names[r_sym]]
                  if rec_t != nil
                    t_oi = rec_t[0]
                    t_sy = rec_t[1]
                  else
                    t_oi = -1
                if t_oi >= 0
                  tobj = active_objs[t_oi]
                  tnt = (tobj.sym_ntype[t_sy] ## i64) & 0xFF
                  tns = (tobj.sym_nsect[t_sy] ## i64) & 0xFF
                  if (tnt & 0xE0) == 0 && (tnt & 0x0E) == 0x0E && tns >= 1 && tns < tobj.sections.size()
                    tsec = tobj.sections[tns]
                    if tsec.ds_enabled
                      taid = tsec.sym_to_atom[t_sy] ## i64
                      if taid >= 0 && tsec.atom_live[taid] == 0
                        tsec.atom_live[taid] = 1 ## u8
                        live_q_o.push(t_oi ## i32)
                        live_q_s.push(tns ## i32)
                        live_q_a.push(taid ## i32)
              ri += 1
          si += 1
        oi += 1

      # Drain BFS worklist over live atoms
      lqi = 0
      while lqi < live_q_o.size()
        c_oi = live_q_o[lqi] ## i64
        c_si = live_q_s[lqi] ## i64
        c_ai = live_q_a[lqi] ## i64
        lqi += 1
        c_obj = active_objs[c_oi]
        c_sec = c_obj.sections[c_si]
        c_raw = c_obj.bb.raw_ptr()
        c_rbase = c_obj.base_off + c_sec.reloff
        c_nsym = c_obj.sym_names.size()
        ri = c_sec.atom_rel_head[c_ai] ## i64
        while ri >= 0
          r_info = cinder_load32(c_raw, c_rbase + (ri << 3) + 4)
          r_sym  = r_info & 0x00FFFFFF
          r_ext  = (r_info >> 27) & 1
          r_type = (r_info >> 28) & 0xF
          if r_ext == 1 && r_type != 10 && r_sym < c_nsym
            t_oi = c_oi
            t_sy = r_sym
            nt_t = (c_obj.sym_ntype[r_sym] ## i64) & 0xFF
            if (nt_t & 0x01) != 0
              rec_t = defined_map[c_obj.sym_names[r_sym]]
              if rec_t != nil
                t_oi = rec_t[0]
                t_sy = rec_t[1]
              else
                t_oi = -1
            if t_oi >= 0
              tobj = active_objs[t_oi]
              tnt = (tobj.sym_ntype[t_sy] ## i64) & 0xFF
              tns = (tobj.sym_nsect[t_sy] ## i64) & 0xFF
              if (tnt & 0xE0) == 0 && (tnt & 0x0E) == 0x0E && tns >= 1 && tns < tobj.sections.size()
                tsec = tobj.sections[tns]
                if tsec.ds_enabled
                  taid = tsec.sym_to_atom[t_sy] ## i64
                  if taid >= 0 && tsec.atom_live[taid] == 0
                    tsec.atom_live[taid] = 1 ## u8
                    live_q_o.push(t_oi ## i32)
                    live_q_s.push(tns ## i32)
                    live_q_a.push(taid ## i32)
          ri = c_sec.rel_next[ri] ## i64

    # ---- Step 2: Pre-scan kept relocations to size `__stubs`, `__got`, `__init_offsets`, & imports ----
    stub_syms = []
    stub_idx_map = {}       # sym_name => stub index `0..n_stubs-1`
    got_syms = []
    local_got = {}
    got_idx_map = {}        # sym_name => got index `0..n_got-1`
    weak_ref_map = {}
    import_keys = []        # Array of `[sym_name, addend_i64]`
    import_key_map = {}     # `"sym|add"` => import ordinal `0..n_imports-1`
    n_mod_inits = 0

    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      ui = 0
      while ui < obj.needed_undefs.size()
        nu = obj.needed_undefs[ui]
        weak_ref_map[nu[0]] = true if nu[1]
        ui += 1
      si = 1
      while si < obj.sections.size()
        sec = obj.sections[si]
        if sec.out_kind == MEXEC_MOD_INIT
          n_mod_inits += (sec.size >> 3)
        elsif sec.out_kind != MEXEC_SKIP && sec.nreloc > 0
          ri = 0
          has_sub = false
          obj_raw = obj.bb.raw_ptr()
          r_base = obj.base_off + sec.reloff
          nsym_o = obj.sym_names.size()
          while ri < sec.nreloc
            if sec.ds_enabled && sec.atom_live[sec.rel_atom[ri] ## i64] == 0
              has_sub = false
              ri = macho_skip_dead_relocs(sec.rel_atom, sec.atom_live, ri + 1)
              next
            ro = r_base + (ri << 3)
            r_addr = cinder_load32(obj_raw, ro)
            r_info = cinder_load32(obj_raw, ro + 4)
            r_sym = r_info & 0x00FFFFFF
            r_ext = (r_info >> 27) & 1
            r_type = (r_info >> 28) & 0xF
            if r_type == 1
              has_sub = true
            elsif r_type != 10
              if r_ext == 1 && r_sym < nsym_o
                nt_o = (obj.sym_ntype[r_sym] ## i64) & 0xFF
                snm = obj.sym_names[r_sym]
                is_def = (nt_o & 0x0E) == 0x0E || defined_map[snm] != nil || common_map[snm] != nil || builtin_hdr_syms[snm] != nil
                if r_type == MACHO_ARM64_RELOC_BRANCH26
                  macho_ensure_stub(snm, stub_syms, stub_idx_map, got_syms, got_idx_map, defined_map, common_map, builtin_hdr_syms, import_keys, import_key_map) if !is_def
                elsif r_type == MACHO_ARM64_RELOC_GOT_LOAD_PAGE21 || r_type == MACHO_ARM64_RELOC_GOT_LOAD_PAGEOFF12 || r_type == 7
                  if (nt_o & 0x0F) == 0x0E
                    # An external relocation can reference a local N_SECT
                    # symbol. Its name is omitted and can repeat across objects.
                    # Integer keys keep these slots separate from named imports.
                    key = (oi << 24) | r_sym
                    if got_idx_map[key] == nil
                      got_idx_map[key] = got_syms.size()
                      got_syms.push(key)
                      local_got[key] = [obj, r_sym]
                  else
                    macho_ensure_got(snm, got_syms, got_idx_map, defined_map, common_map, builtin_hdr_syms, import_keys, import_key_map)
                elsif r_type == MACHO_ARM64_RELOC_TLVP_LOAD_PAGE21 || r_type == MACHO_ARM64_RELOC_TLVP_LOAD_PAGEOFF12
                  macho_ensure_got(snm, got_syms, got_idx_map, defined_map, common_map, builtin_hdr_syms, import_keys, import_key_map) if !is_def
                elsif r_type == MACHO_ARM64_RELOC_UNSIGNED && !has_sub
                  is_tvar_init = sec.out_kind == MEXEC_TVARS && (r_addr % 24) == 16
                  if !is_def && !is_tvar_init
                    slot_add = cinder_load64(obj_raw, obj.base_off + sec.foff + r_addr)
                    macho_ensure_import(snm, slot_add, import_keys, import_key_map)
              has_sub = false
            ri += 1
        si += 1
      oi += 1

    # ---- Step 3: Lay out non-text sections to determine load command sizes ----
    rodata_buf = ByteBuf.new(32768)
    dconst_buf = ByteBuf.new(4096)
    data_buf   = ByteBuf.new(4096)
    tvars_buf  = ByteBuf.new(256)
    tdata_buf  = ByteBuf.new(256)
    tbss_total = 0
    tbss_align = 8
    tdata_align = 16
    bss_total  = 0

    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      si = 1
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k == MEXEC_RODATA
          rodata_buf.align_to(sec.align_pow2, 0)
          sec.out_off = rodata_buf.len
          if sec.ds_enabled
            # Copy contiguous runs and retain the offset modulo section
            # alignment, including for aligned fields inside each atom.
            i = 0
            while i < sec.atom_starts.size()
              if sec.atom_live[i] == 0
                i += 1
                next
              start = sec.atom_starts[i]
              pad = (start - rodata_buf.len) & (sec.align_pow2 - 1)
              rodata_buf.put_zeros(pad) if pad > 0
              delta = rodata_buf.len - start
              while i < sec.atom_starts.size() && sec.atom_live[i] != 0
                sec.atom_out_off[i] = sec.atom_starts[i] + delta
                i += 1
              size = sec.atom_ends[i - 1] - start
              rodata_buf.reserve(size)
              cinder_raw_memcpy(rodata_buf.raw_ptr() + rodata_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff + start, size)
              rodata_buf.len += size
          elsif sec.size > 0
            rodata_buf.reserve(sec.size)
            cinder_raw_memcpy(rodata_buf.raw_ptr() + rodata_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            rodata_buf.len += sec.size
        elsif k == MEXEC_DATA_CONST
          dconst_buf.align_to(sec.align_pow2, 0)
          sec.out_off = dconst_buf.len
          if sec.size > 0
            dconst_buf.reserve(sec.size)
            cinder_raw_memcpy(dconst_buf.raw_ptr() + dconst_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            dconst_buf.len += sec.size
        elsif k == MEXEC_DATA
          data_buf.align_to(sec.align_pow2, 0)
          sec.out_off = data_buf.len
          if sec.size > 0
            data_buf.reserve(sec.size)
            cinder_raw_memcpy(data_buf.raw_ptr() + data_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            data_buf.len += sec.size
        elsif k == MEXEC_TVARS
          tvars_buf.align_to(8, 0)
          sec.out_off = tvars_buf.len
          if sec.size > 0
            tvars_buf.reserve(sec.size)
            cinder_raw_memcpy(tvars_buf.raw_ptr() + tvars_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            tvars_buf.len += sec.size
        elsif k == MEXEC_TDATA
          tdata_align = sec.align_pow2 if sec.align_pow2 > tdata_align
          tdata_buf.align_to(sec.align_pow2 < 8 ? 8 : sec.align_pow2, 0)
          sec.out_off = tdata_buf.len
          if sec.size > 0
            tdata_buf.reserve(sec.size)
            cinder_raw_memcpy(tdata_buf.raw_ptr() + tdata_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            tdata_buf.len += sec.size
        elsif k == MEXEC_TBSS
          al_tb = sec.align_pow2 < 8 ? 8 : sec.align_pow2
          tbss_align = al_tb if al_tb > tbss_align
          tbss_total = macho_align_up(tbss_total, al_tb)
          sec.out_off = tbss_total
          tbss_total += sec.size
        elsif k == MEXEC_BSS
          bss_total = macho_align_up(bss_total, sec.align_pow2)
          sec.out_off = bss_total
          bss_total += sec.size
        si += 1
      oi += 1

    # Allocate tentative/common symbols not satisfied by any strong/weak section definition into `__DATA,__bss`
    common_vaddr_off = {}
    ckeys = common_map.keys
    cki = 0
    while cki < ckeys.size()
      cnm = ckeys[cki]
      if defined_map[cnm] == nil
        cinfo = common_map[cnm]
        bss_total = macho_align_up(bss_total, cinfo[1])
        common_vaddr_off[cnm] = bss_total
        bss_total += (cinfo[0] > 0 ? cinfo[0] : 1)
      cki += 1

    has_tls = tvars_buf.len > 0 || tdata_buf.len > 0 || tbss_total > 0
    if has_tls && tdata_buf.len == 0 && tbss_total == 0
      tbss_total = 8

    n_stubs = stub_syms.size()
    n_got = got_syms.size()
    has_dc_seg = n_got > 0 || dconst_buf.len > 0
    has_data_seg = data_buf.len > 0 || has_tls || bss_total > 0

    # ---- Step 4: Compute Exact Load Command Sizes & 16KB Segment Virtual Addresses ----
    has_plist = @info_plist_buf != nil && @info_plist_buf.len > 0
    text_nsects = 1 + (n_stubs > 0 ? 1 : 0) + (n_mod_inits > 0 ? 1 : 0) + (rodata_buf.len > 0 ? 1 : 0) + (has_plist ? 1 : 0)
    dc_nsects   = (n_got > 0 ? 1 : 0) + (dconst_buf.len > 0 ? 1 : 0)
    data_nsects = (data_buf.len > 0 ? 1 : 0) + (tvars_buf.len > 0 ? 1 : 0) + (tdata_buf.len > 0 ? 1 : 0) + (tbss_total > 0 ? 1 : 0) + (bss_total > 0 ? 1 : 0)

    # Load commands:
    #   LC_SEGMENT_64 (__PAGEZERO): 72
    #   LC_SEGMENT_64 (__TEXT):     72 + text_nsects * 80
    #   LC_SEGMENT_64 (__DATA_CONST): optional, 72 + dc_nsects * 80
    #   LC_SEGMENT_64 (__DATA):       optional, 72 + data_nsects * 80
    #   LC_SEGMENT_64 (__LINKEDIT): 72
    #   LC_DYLD_CHAINED_FIXUPS:     16
    #   LC_DYLD_EXPORTS_TRIE:       16
    #   LC_SYMTAB:                  24
    #   LC_DYSYMTAB:                80
    #   LC_LOAD_DYLINKER:           32 ("/usr/lib/dyld")
    #   LC_UUID:                    24
    #   LC_BUILD_VERSION:           24
    #   LC_SOURCE_VERSION:          16
    #   LC_MAIN:                    24
    #   LC_LOAD_DYLIB * k:          each macho_align_up(24 + len + 1, 8)
    #   LC_FUNCTION_STARTS:         16
    #   LC_DATA_IN_CODE:            16
    #   LC_CODE_SIGNATURE:          16
    ncmds = 15 + (has_dc_seg ? 1 : 0) + (has_data_seg ? 1 : 0) + @dylibs.size()
    sizeofcmds = 72 + (72 + text_nsects * 80) + 72 + 16 + 16 + 24 + 80 + 32 + 24 + 24 + 16 + 24 + 16 + 16 + 16
    sizeofcmds += (72 + dc_nsects * 80) if has_dc_seg
    sizeofcmds += (72 + data_nsects * 80) if has_data_seg
    di = 0
    while di < @dylibs.size()
      sizeofcmds += macho_align_up(24 + cinder_blen(@dylibs[di]) + 1, 8)
      di += 1

    hdr_end = macho_align_up(32 + sizeofcmds, 64)

    # `__TEXT` layout (`fileoff = 0`, `vmaddr = 0x100000000`)
    cur_t = hdr_end
    text_sec_foff = cur_t
    text_sec_vaddr = MACHO_TEXT_VMADDR + cur_t
    text_buf = layout_text(active_objs, text_sec_vaddr)
    cur_t += text_buf.len

    stubs_foff = macho_align_up(cur_t, 4)
    stubs_vaddr = MACHO_TEXT_VMADDR + stubs_foff
    cur_t = stubs_foff + n_stubs * 12

    init_foff = macho_align_up(cur_t, 4)
    init_vaddr = MACHO_TEXT_VMADDR + init_foff
    cur_t = init_foff + n_mod_inits * 4

    ro_foff = macho_align_up(cur_t, 32)
    ro_vaddr = MACHO_TEXT_VMADDR + ro_foff
    cur_t = ro_foff + rodata_buf.len

    plist_foff = cur_t
    plist_vaddr = MACHO_TEXT_VMADDR + plist_foff
    cur_t = plist_foff + @info_plist_buf.len if has_plist

    text_seg_size = macho_align_up(cur_t, MACHO_PAGE_SIZE)

    # `__DATA_CONST` layout
    cur_foff = text_seg_size
    cur_vmaddr = MACHO_TEXT_VMADDR + cur_foff

    dc_seg_foff = cur_foff
    dc_seg_vmaddr = cur_vmaddr
    got_foff = cur_foff
    got_vaddr = cur_vmaddr
    dconst_foff = cur_foff
    dconst_vaddr = cur_vmaddr
    dc_seg_size = 0
    if has_dc_seg
      cur_dc = dc_seg_foff
      got_foff = cur_dc
      got_vaddr = MACHO_TEXT_VMADDR + got_foff
      cur_dc += n_got * 8
      dconst_foff = macho_align_up(cur_dc, 16)
      dconst_vaddr = MACHO_TEXT_VMADDR + dconst_foff
      cur_dc = dconst_foff + dconst_buf.len
      dc_seg_end = macho_align_up(cur_dc, MACHO_PAGE_SIZE)
      dc_seg_size = dc_seg_end - dc_seg_foff
      cur_foff = dc_seg_end
      cur_vmaddr = dc_seg_vmaddr + dc_seg_size

    # `__DATA` layout
    data_seg_foff = cur_foff
    data_seg_vmaddr = cur_vmaddr
    data_sec_foff = cur_foff
    data_sec_vaddr = cur_vmaddr
    tvars_foff = cur_foff
    tvars_vaddr = cur_vmaddr
    tdata_foff = cur_foff
    tdata_vaddr = cur_vmaddr
    tbss_vaddr = cur_vmaddr
    bss_vaddr = cur_vmaddr
    data_seg_filesize = 0
    data_seg_vmsize = 0

    if has_data_seg
      cur_df = data_seg_foff
      has_file_data = data_buf.len > 0 || tvars_buf.len > 0 || tdata_buf.len > 0
      if data_buf.len > 0
        cur_df = macho_align_up(cur_df, 16)
        data_sec_foff = cur_df
        data_sec_vaddr = data_seg_vmaddr + (cur_df - data_seg_foff)
        cur_df += data_buf.len
      if tvars_buf.len > 0
        cur_df = macho_align_up(cur_df, 8)
        tvars_foff = cur_df
        tvars_vaddr = data_seg_vmaddr + (cur_df - data_seg_foff)
        cur_df += tvars_buf.len
      if tdata_buf.len > 0
        # The zero-fill offsets are relative to the start of the
        # combined TLS template when initialized data is present.
        tdata_align = tbss_align if tbss_align > tdata_align
        cur_df = macho_align_up(cur_df, tdata_align)
        tdata_foff = cur_df
        tdata_vaddr = data_seg_vmaddr + (cur_df - data_seg_foff)
        cur_df += tdata_buf.len

      cur_dv = data_seg_vmaddr + (cur_df - data_seg_foff)
      if tbss_total > 0
        cur_dv = macho_align_up(cur_dv, tbss_align)
        tbss_vaddr = cur_dv
        cur_dv += tbss_total
      if bss_total > 0
        cur_dv = macho_align_up(cur_dv, 16)
        bss_vaddr = cur_dv
        cur_dv += bss_total

      if has_file_data
        data_file_end = macho_align_up(cur_df, MACHO_PAGE_SIZE)
        data_seg_filesize = data_file_end - data_seg_foff
      else
        data_seg_filesize = 0
      raw_vmsz = cur_dv - data_seg_vmaddr
      data_seg_vmsize = macho_align_up(raw_vmsz > data_seg_filesize ? raw_vmsz : data_seg_filesize, MACHO_PAGE_SIZE)
      cur_foff = data_seg_foff + data_seg_filesize
      cur_vmaddr = data_seg_vmaddr + data_seg_vmsize

    le_seg_foff = cur_foff
    le_seg_vmaddr = cur_vmaddr
    tls_template_base = tdata_buf.len > 0 ? tdata_vaddr : tbss_vaddr

    # Assign 1-based final Mach-O section numbers for `LC_SYMTAB` `n_sect`
    fsec_idx = 1
    fsec_text = fsec_idx; fsec_idx += 1
    fsec_stubs = 0
    if n_stubs > 0
      fsec_stubs = fsec_idx; fsec_idx += 1
    fsec_init = 0
    if n_mod_inits > 0
      fsec_init = fsec_idx; fsec_idx += 1
    fsec_ro = 0
    if rodata_buf.len > 0
      fsec_ro = fsec_idx; fsec_idx += 1
    if has_plist
      fsec_idx += 1
    fsec_got = 0
    if n_got > 0
      fsec_got = fsec_idx; fsec_idx += 1
    fsec_dconst = 0
    if dconst_buf.len > 0
      fsec_dconst = fsec_idx; fsec_idx += 1
    fsec_data = 0
    if data_buf.len > 0
      fsec_data = fsec_idx; fsec_idx += 1
    fsec_tvars = 0
    if tvars_buf.len > 0
      fsec_tvars = fsec_idx; fsec_idx += 1
    fsec_tdata = 0
    if tdata_buf.len > 0
      fsec_tdata = fsec_idx; fsec_idx += 1
    fsec_tbss = 0
    if tbss_total > 0
      fsec_tbss = fsec_idx; fsec_idx += 1
    fsec_bss = 0
    if bss_total > 0
      fsec_bss = fsec_idx; fsec_idx += 1

    # ---- Step 5: Compute Final Virtual Addresses of Every Input Section & Symbol ----
    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      si = 1
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k == MEXEC_TEXT
          sec.out_vaddr = text_sec_vaddr + sec.out_off
        elsif k == MEXEC_RODATA
          sec.out_vaddr = ro_vaddr + sec.out_off
        elsif k == MEXEC_DATA_CONST
          sec.out_vaddr = dconst_vaddr + sec.out_off
        elsif k == MEXEC_DATA
          sec.out_vaddr = data_sec_vaddr + sec.out_off
        elsif k == MEXEC_TVARS
          sec.out_vaddr = tvars_vaddr + sec.out_off
        elsif k == MEXEC_TDATA
          sec.out_vaddr = tdata_vaddr + sec.out_off
        elsif k == MEXEC_TBSS
          sec.out_vaddr = tbss_vaddr + sec.out_off
        elsif k == MEXEC_BSS
          sec.out_vaddr = bss_vaddr + sec.out_off
        si += 1

      sy = 0
      nsym_s = obj.sym_names.size()
      nsec_s = obj.sections.size()
      while sy < nsym_s
        nt = (obj.sym_ntype[sy] ## i64) & 0xFF
        ns = (obj.sym_nsect[sy] ## i64) & 0xFF
        if (nt & 0xE0) == 0 && (nt & 0x0E) == 0x0E && ns >= 1 && ns < nsec_s
          s_obj = obj.sections[ns]
          if s_obj.out_kind != MEXEC_SKIP
            if s_obj.ds_enabled
              s_aid = s_obj.sym_to_atom[sy] ## i64
              if s_aid >= 0 && s_obj.atom_live[s_aid] != 0
                base_va = s_obj.out_kind == MEXEC_TEXT ? text_sec_vaddr : ro_vaddr
                obj.sym_vaddr[sy] = base_va + s_obj.atom_out_off[s_aid] + ((obj.sym_nval[sy] - s_obj.in_addr) - s_obj.atom_starts[s_aid])
            else
              obj.sym_vaddr[sy] = s_obj.out_vaddr + (obj.sym_nval[sy] - s_obj.in_addr)
        sy += 1
      oi += 1

    symmap_path = macho_symbol_map_path()
    text_syms = nil
    if symmap_path != nil || macho_local_symbols_wanted?()
      text_syms = macho_collect_text_symbols(active_objs, text_sec_vaddr, text_sec_vaddr + text_buf.len)
      macho_write_symbol_map(symmap_path, text_syms, text_sec_vaddr + text_buf.len) if symmap_path != nil

    global_vaddr = {"__mh_execute_header" => MACHO_TEXT_VMADDR, "___dso_handle" => MACHO_TEXT_VMADDR}
    global_fsec = {"__mh_execute_header" => fsec_text, "___dso_handle" => fsec_text}
    global_is_tls = {}

    dkeys = defined_map.keys
    dki = 0
    while dki < dkeys.size()
      snm = dkeys[dki]
      rec = defined_map[snm]
      d_obj = active_objs[rec[0]]
      d_sy = rec[1]
      global_vaddr[snm] = d_obj.sym_vaddr[d_sy]
      k_sec = d_obj.sections[(d_obj.sym_nsect[d_sy] ## i64) & 0xFF].out_kind
      if k_sec == MEXEC_TEXT
        global_fsec[snm] = fsec_text
      elsif k_sec == MEXEC_RODATA
        global_fsec[snm] = fsec_ro
      elsif k_sec == MEXEC_DATA_CONST
        global_fsec[snm] = fsec_dconst
      elsif k_sec == MEXEC_DATA
        global_fsec[snm] = fsec_data
      elsif k_sec == MEXEC_TVARS
        global_fsec[snm] = fsec_tvars
        global_is_tls[snm] = true
      elsif k_sec == MEXEC_TDATA
        global_fsec[snm] = fsec_tdata
      elsif k_sec == MEXEC_TBSS
        global_fsec[snm] = fsec_tbss
      elsif k_sec == MEXEC_BSS
        global_fsec[snm] = fsec_bss
      dki += 1

    cvkeys = common_vaddr_off.keys
    cvi = 0
    while cvi < cvkeys.size()
      cnm = cvkeys[cvi]
      global_vaddr[cnm] = bss_vaddr + common_vaddr_off[cnm]
      global_fsec[cnm] = fsec_bss
      cvi += 1

    main_vaddr = global_vaddr["_main"]

    # ---- Step 6: Emit `__stubs`, Build Segment Buffers, & Apply All Relocations ----
    stubs_buf = ByteBuf.new(n_stubs * 12 + 16)
    si = 0
    while si < n_stubs
      snm = stub_syms[si]
      g_idx = got_idx_map[snm]
      s_pc = stubs_vaddr + si * 12
      g_va = got_vaddr + g_idx * 8
      pdiff = ((g_va & -4096) - (s_pc & -4096)) >> 12
      stubs_buf.put_u32_le(0x90000010 | ((pdiff & 3) << 29) | (((pdiff >> 2) & 0x7FFFF) << 5))
      stubs_buf.put_u32_le(0xF9400210 | (((g_va & 0xFFF) >> 3) << 10))
      stubs_buf.put_u32_le(0xD61F0200)
      si += 1

    init_offsets_buf = ByteBuf.new(n_mod_inits * 4 + 16)

    # Assemble single contiguous segment payload buffers for `__DATA_CONST` and `__DATA` so
    # `macho_apply_segment_chains` patches chained pointers directly by segment offset!
    dc_seg_buf = ByteBuf.new(dc_seg_size + 16)
    dc_fixups = []   # `[seg_off, is_bind, payload]`
    if has_dc_seg
      dc_seg_buf.put_zeros(n_got * 8)
      dc_seg_buf.align_to(16, 0) if dconst_buf.len > 0
      dc_seg_buf.put_buf(dconst_buf)
      dc_seg_buf.put_zeros(dc_seg_size - dc_seg_buf.len)

      gi = 0
      while gi < n_got
        gsym = got_syms[gi]
        g_segoff = gi * 8
        local_ref = local_got[gsym]
        g_def = local_ref != nil ? local_ref[0].sym_vaddr[local_ref[1]] : global_vaddr[gsym]
        if g_def != nil
          dc_fixups.push([g_segoff, false, g_def - MACHO_TEXT_VMADDR])
        else
          imp_ord = macho_ensure_import(gsym, 0, import_keys, import_key_map)
          dc_fixups.push([g_segoff, true, imp_ord])
        gi += 1

    data_seg_buf = ByteBuf.new(data_seg_filesize + 16)
    data_fixups = []
    if data_seg_filesize > 0
      if data_buf.len > 0
        data_seg_buf.put_buf(data_buf)
      if tvars_buf.len > 0
        pad_tv = (tvars_foff - data_seg_foff) - data_seg_buf.len
        data_seg_buf.put_zeros(pad_tv) if pad_tv > 0
        data_seg_buf.put_buf(tvars_buf)
      if tdata_buf.len > 0
        pad_td = (tdata_foff - data_seg_foff) - data_seg_buf.len
        data_seg_buf.put_zeros(pad_td) if pad_td > 0
        data_seg_buf.put_buf(tdata_buf)
      if data_seg_buf.len < data_seg_filesize
        data_seg_buf.put_zeros(data_seg_filesize - data_seg_buf.len)

    text_raw_p = text_buf.raw_ptr()
    call_sites = []
    text_len = text_buf.len
    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      obj_raw = obj.bb.raw_ptr()
      si = 1
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k != MEXEC_SKIP && sec.nreloc > 0
          pending_add = 0
          has_sub = false
          sub_vaddr = 0
          ri = 0
          r_base = obj.base_off + sec.reloff
          while ri < sec.nreloc
            if sec.ds_enabled && sec.atom_live[sec.rel_atom[ri] ## i64] == 0
              pending_add = 0
              has_sub = false
              ri = macho_skip_dead_relocs(sec.rel_atom, sec.atom_live, ri + 1)
              next
            ro = r_base + (ri << 3)
            r_addr = cinder_load32(obj_raw, ro)
            r_info = cinder_load32(obj_raw, ro + 4)
            r_sym  = r_info & 0x00FFFFFF
            r_len  = (r_info >> 25) & 3
            r_ext  = (r_info >> 27) & 1
            r_type = (r_info >> 28) & 0xF

            if r_type == MACHO_ARM64_RELOC_ADDEND
              pending_add = (r_sym & 0x800000) != 0 ? (r_sym - 0x1000000) : r_sym
            elsif r_type == 1
              t_sub = macho_resolve_rel_target(obj, r_ext, r_sym, global_vaddr)
              has_sub = true
              sub_vaddr = t_sub[1]
            else
              tgt = macho_resolve_rel_target(obj, r_ext, r_sym, global_vaddr)
              is_def = tgt[0]
              t_va = tgt[1]
              snm = tgt[2]

              if k == MEXEC_MOD_INIT
                if r_type == MACHO_ARM64_RELOC_UNSIGNED && is_def
                  slot_add = cinder_load64(obj_raw, obj.base_off + sec.foff + r_addr)
                  fn_va = t_va + slot_add
                  init_offsets_buf.put_u32_le(fn_va - MACHO_TEXT_VMADDR)
              elsif k == MEXEC_TEXT
                toff = sec.ds_enabled ? (sec.atom_out_off[sec.rel_atom[ri] ## i64] + (r_addr - sec.atom_starts[sec.rel_atom[ri] ## i64])) : (sec.out_off + r_addr)
                pc = text_sec_vaddr + toff
                insn = cinder_load32(text_raw_p, toff)
                if r_type == MACHO_ARM64_RELOC_BRANCH26
                  dest_va = is_def ? (t_va + pending_add) : (stubs_vaddr + stub_idx_map[snm] * 12)
                  # Limit the second pass to resolved BL sites that already
                  # point at a B opcode. Its immediate may still be unpatched.
                  if @forward_calls && is_def && (insn & 0xFC000000) == 0x94000000
                    target = dest_va - text_sec_vaddr
                    if target >= 0 && target + 4 <= text_len && (target & 3) == 0 && (cinder_load32(text_raw_p, target) & 0xFC000000) == 0x14000000
                      call_sites.push(toff)
                  wdiff = (dest_va - pc) >> 2
                  cinder_store32(text_raw_p, toff, (insn & 0xFC000000) | (wdiff & 0x03FFFFFF))
                elsif r_type == MACHO_ARM64_RELOC_PAGE21
                  if !is_def
                    ccall("w_eputs", "cinder direct-link: undefined non-GOT symbol " + snm)
                    return nil
                  dest_va = t_va + pending_add
                  pdiff = ((dest_va & -4096) - (pc & -4096)) >> 12
                  cinder_store32(text_raw_p, toff, (insn & 0x9F00001F) | ((pdiff & 3) << 29) | (((pdiff >> 2) & 0x7FFFF) << 5))
                elsif r_type == MACHO_ARM64_RELOC_PAGEOFF12
                  dest_va = t_va + pending_add
                  pgoff = dest_va & 0xFFF
                  scale = 0
                  if (insn & 0x1F800000) != 0x11000000
                    sz_bits = (insn >> 30) & 3
                    vr_bit  = (insn >> 26) & 1
                    opc_b   = (insn >> 22) & 3
                    scale = (vr_bit == 1 && sz_bits == 0 && (opc_b & 2) != 0) ? 4 : sz_bits
                  imm12 = (pgoff >> scale) & 0xFFF
                  cinder_store32(text_raw_p, toff, (insn & 0xFFC003FF) | (imm12 << 10))
                elsif r_type == MACHO_ARM64_RELOC_GOT_LOAD_PAGE21 || r_type == MACHO_ARM64_RELOC_GOT_LOAD_PAGEOFF12 || r_type == 7
                  key = is_def && snm == "" ? (oi << 24) | r_sym : snm
                  g_va = got_vaddr + got_idx_map[key] * 8
                  if r_type == MACHO_ARM64_RELOC_GOT_LOAD_PAGE21
                    pdiff = ((g_va & -4096) - (pc & -4096)) >> 12
                    cinder_store32(text_raw_p, toff, (insn & 0x9F00001F) | ((pdiff & 3) << 29) | (((pdiff >> 2) & 0x7FFFF) << 5))
                  elsif r_type == MACHO_ARM64_RELOC_GOT_LOAD_PAGEOFF12
                    imm12 = ((g_va & 0xFFF) >> 3) & 0xFFF
                    cinder_store32(text_raw_p, toff, (insn & 0xFFC003FF) | (imm12 << 10))
                  elsif r_type == 7
                    cinder_store32(text_raw_p, toff, g_va - pc)
                elsif r_type == MACHO_ARM64_RELOC_TLVP_LOAD_PAGE21
                  dest_va = is_def ? t_va : (got_vaddr + got_idx_map[snm] * 8)
                  pdiff = ((dest_va & -4096) - (pc & -4096)) >> 12
                  cinder_store32(text_raw_p, toff, (insn & 0x9F00001F) | ((pdiff & 3) << 29) | (((pdiff >> 2) & 0x7FFFF) << 5))
                elsif r_type == MACHO_ARM64_RELOC_TLVP_LOAD_PAGEOFF12
                  if is_def
                    rd_rn = insn & 0x3FF
                    imm12 = t_va & 0xFFF
                    cinder_store32(text_raw_p, toff, 0x91000000 | (imm12 << 10) | rd_rn)
                  else
                    g_va = got_vaddr + got_idx_map[snm] * 8
                    imm12 = ((g_va & 0xFFF) >> 3) & 0xFFF
                    cinder_store32(text_raw_p, toff, (insn & 0xFFC003FF) | (imm12 << 10))
              else
                # Data / Const / TLV pointer relocations in `__DATA_CONST` or `__DATA`
                in_dc = (k == MEXEC_DATA_CONST)
                s_buf = in_dc ? dc_seg_buf : data_seg_buf
                s_fix = in_dc ? dc_fixups : data_fixups
                seg_base_va = in_dc ? dc_seg_vmaddr : data_seg_vmaddr
                seg_rel_off = (sec.out_vaddr - seg_base_va) + r_addr

                if has_sub
                  if r_len == 3
                    cur64 = s_buf.read_u64_le(seg_rel_off)
                    s_buf.patch_u64_le(seg_rel_off, cur64 + t_va - sub_vaddr)
                  else
                    cur32 = s_buf.read_u32_le(seg_rel_off)
                    s_buf.patch_u32_le(seg_rel_off, cur32 + t_va - sub_vaddr)
                elsif k == MEXEC_TVARS && (r_addr % 24) == 16
                  # 3rd qword of TLVDescriptor is plain byte offset from `tls_template_base`!
                  add64 = s_buf.read_u64_le(seg_rel_off)
                  s_buf.patch_u64_le(seg_rel_off, (t_va + add64) - tls_template_base)
                elsif r_type == MACHO_ARM64_RELOC_UNSIGNED && r_len == 3
                  add64 = s_buf.read_u64_le(seg_rel_off)
                  if is_def
                    s_fix.push([seg_rel_off, false, (t_va + add64) - MACHO_TEXT_VMADDR])
                  else
                    imp_ord = macho_ensure_import(snm, add64, import_keys, import_key_map)
                    s_fix.push([seg_rel_off, true, imp_ord])

              pending_add = 0
              has_sub = false
            ri += 1
        si += 1
      oi += 1

    i = 0
    while i < call_sites.size()
      macho_forward_call(text_raw_p, text_len, call_sites[i])
      i += 1

    # ---- Step 7: Build `__LINKEDIT` Payloads ----

    # 7a. `LC_DYLD_CHAINED_FIXUPS` (`0x80000034`)
    dc_starts_buf = (has_dc_seg && dc_fixups.size() > 0) ? macho_apply_segment_chains(dc_seg_buf, 0, dc_seg_vmaddr, dc_seg_size, dc_fixups) : nil
    da_starts_buf = (data_seg_filesize > 0 && data_fixups.size() > 0) ? macho_apply_segment_chains(data_seg_buf, 0, data_seg_vmaddr, data_seg_filesize, data_fixups) : nil

    # Segment indices: 0=__PAGEZERO, 1=__TEXT, [2=__DATA_CONST], [2/3=__DATA], [last=__LINKEDIT]
    n_segs = 3 + (has_dc_seg ? 1 : 0) + (has_data_seg ? 1 : 0)
    starts_img = ByteBuf.new(64 + (dc_starts_buf != nil ? dc_starts_buf.len : 0) + (da_starts_buf != nil ? da_starts_buf.len : 0))
    starts_img.put_u32_le(n_segs)
    cur_si_off = macho_align_up(4 + n_segs * 4, 8)
    dc_si_off = 0
    if dc_starts_buf != nil
      dc_si_off = cur_si_off
      cur_si_off += dc_starts_buf.len
    da_si_off = 0
    if da_starts_buf != nil
      da_si_off = cur_si_off
      cur_si_off += da_starts_buf.len

    starts_img.put_u32_le(0)                         # seg 0: __PAGEZERO
    starts_img.put_u32_le(0)                         # seg 1: __TEXT
    starts_img.put_u32_le(dc_si_off) if has_dc_seg   # seg 2: __DATA_CONST
    starts_img.put_u32_le(da_si_off) if has_data_seg # seg 2/3: __DATA
    starts_img.put_u32_le(0)                         # last: __LINKEDIT
    starts_img.align_to(8, 0)
    starts_img.put_buf(dc_starts_buf) if dc_starts_buf != nil
    starts_img.put_buf(da_starts_buf) if da_starts_buf != nil

    has_nonzero_imp_addend = false
    iki = 0
    while iki < import_keys.size()
      has_nonzero_imp_addend = true if import_keys[iki][1] != 0
      iki += 1
    imp_fmt = has_nonzero_imp_addend ? 2 : 1
    imp_buf = ByteBuf.new(import_keys.size() * 8 + 16)
    imp_syms_buf = ByteBuf.new(import_keys.size() * 20 + 16)
    imp_syms_buf.put_u8(0)
    imp_str_memo = {}
    has_weak_imp = false

    iki = 0
    while iki < import_keys.size()
      ik = import_keys[iki]
      isym = ik[0]
      iadd = ik[1]
      noff = imp_str_memo[isym]
      if noff == nil
        noff = imp_syms_buf.put_cstr(isym)
        imp_str_memo[isym] = noff
      ord = resolve_dylib_ordinal(isym)
      is_wk = weak_ref_map[isym] == true ? 1 : 0
      has_weak_imp = true if is_wk == 1
      info_u32 = (ord & 0xFF) | (is_wk << 8) | ((noff & 0x7FFFFF) << 9)
      imp_buf.put_u32_le(info_u32)
      imp_buf.put_u32_le(iadd & 0xFFFFFFFF) if imp_fmt == 2
      iki += 1

    starts_offset = 32
    imports_offset = macho_align_up(starts_offset + starts_img.len, 8)
    symbols_offset = imports_offset + imp_buf.len

    cf_buf = ByteBuf.new(symbols_offset + imp_syms_buf.len + 16)
    cf_buf.put_u32_le(0)                      # fixups_version = 0
    cf_buf.put_u32_le(starts_offset)
    cf_buf.put_u32_le(imports_offset)
    cf_buf.put_u32_le(symbols_offset)
    cf_buf.put_u32_le(import_keys.size())
    cf_buf.put_u32_le(imp_fmt)                # DYLD_CHAINED_IMPORT (1) or ADDEND (2)
    cf_buf.put_u32_le(0)                      # symbols_format = 0
    cf_buf.put_u32_le(0)                      # pad to 32B
    cf_buf.put_buf(starts_img)
    cf_buf.align_to(8, 0)
    cf_buf.put_buf(imp_buf)
    cf_buf.put_buf(imp_syms_buf)
    cf_buf.align_to(8, 0)

    # 7b. `LC_DYLD_EXPORTS_TRIE` (`0x80000033`)
    exp_list = [
      ["__mh_execute_header", 0, 0],
      ["_main", 0, main_vaddr - MACHO_TEXT_VMADDR]
    ]
    if @export_dynamic
      ek = dkeys
      eki = 0
      while eki < ek.size()
        enm = ek[eki]
        if enm != "_main" && enm != "__mh_execute_header"
          erec = defined_map[enm]
          eobj = active_objs[erec[0]]
          # Skip private_extern (`N_PEXT = 0x10`)
          if ((eobj.sym_ntype[erec[1]] ## i64) & 0x10) == 0
            eflags = global_is_tls[enm] == true ? 0x01 : 0
            exp_list.push([enm, eflags, global_vaddr[enm] - MACHO_TEXT_VMADDR])
        eki += 1
    exports_buf = macho_build_exports_trie(exp_list)

    # 7c. `LC_FUNCTION_STARTS` (`0x26`) — ULEB128 delta to `_main`
    fstarts_buf = ByteBuf.new(16)
    macho_put_uleb128(fstarts_buf, main_vaddr - MACHO_TEXT_VMADDR)
    fstarts_buf.align_to(8, 0)

    # 7d. `LC_SYMTAB` & `LC_DYSYMTAB` indirect symbol table
    # Emit `[locals..., extdefs..., undefs...]` (clean minimal symbol table: exported symbols + imported symbols;
    # the locals only with `CINDER_LOCAL_SYMBOLS=1`)
    ext_syms = [["__mh_execute_header", 0x1F, fsec_text, 0x0010, MACHO_TEXT_VMADDR], ["_main", 0x0F, fsec_text, 0, main_vaddr]]
    if @export_dynamic
      eki = 0
      while eki < dkeys.size()
        enm = dkeys[eki]
        if enm != "_main" && enm != "__mh_execute_header"
          erec = defined_map[enm]
          eobj = active_objs[erec[0]]
          if ((eobj.sym_ntype[erec[1]] ## i64) & 0x10) == 0
            ext_syms.push([enm, 0x0F, global_fsec[enm], 0, global_vaddr[enm]])
        eki += 1

    # `CINDER_LOCAL_SYMBOLS=1`: every live text symbol as a local (`N_SECT`) entry ahead of the extdefs
    n_loc = 0
    n_loc = text_syms[0].size() if text_syms != nil && macho_local_symbols_wanted?()

    undef_syms = []
    undef_sym_idx_map = {}
    base_undef_idx = n_loc + ext_syms.size()
    iki = 0
    while iki < import_keys.size()
      unm = import_keys[iki][0]
      if undef_sym_idx_map[unm] == nil
        undef_sym_idx_map[unm] = base_undef_idx + undef_syms.size()
        ord = resolve_dylib_ordinal(unm)
        wk_d = weak_ref_map[unm] == true ? 0x0040 : 0
        ndesc = ((ord & 0xFF) << 8) | wk_d
        undef_syms.push([unm, ndesc])
      iki += 1

    strtab_buf = ByteBuf.new((n_loc + ext_syms.size() + undef_syms.size()) * 20 + 16)
    strtab_buf.put_u8(0)
    symtab_buf = ByteBuf.new((n_loc + ext_syms.size() + undef_syms.size()) * 16 + 16)

    li = 0
    while li < n_loc
      l_ord = text_syms[2][li]
      sx = strtab_buf.put_cstr(text_syms[1][l_ord])
      symtab_buf.put_u32_le(sx)
      symtab_buf.put_u8(0x0E)       # N_SECT, local
      symtab_buf.put_u8(fsec_text)
      symtab_buf.put_u16_le(0)
      symtab_buf.put_u64_le(text_syms[0][l_ord])
      li += 1

    si = 0
    while si < ext_syms.size()
      es = ext_syms[si]
      sx = strtab_buf.put_cstr(es[0])
      symtab_buf.put_u32_le(sx)
      symtab_buf.put_u8(es[1])
      symtab_buf.put_u8(es[2])
      symtab_buf.put_u16_le(es[3])
      symtab_buf.put_u64_le(es[4])
      si += 1

    ui = 0
    while ui < undef_syms.size()
      us = undef_syms[ui]
      sx = strtab_buf.put_cstr(us[0])
      symtab_buf.put_u32_le(sx)
      symtab_buf.put_u8(0x01)       # N_UNDF | N_EXT
      symtab_buf.put_u8(0)
      symtab_buf.put_u16_le(us[1])
      symtab_buf.put_u64_le(0)
      ui += 1

    indir_buf = ByteBuf.new((n_stubs + n_got) * 4 + 16)
    si = 0
    while si < n_stubs
      indir_buf.put_u32_le(undef_sym_idx_map[stub_syms[si]])
      si += 1
    gi = 0
    while gi < n_got
      gs = got_syms[gi]
      u_idx = undef_sym_idx_map[gs]
      # 0x80000000 = INDIRECT_SYMBOL_LOCAL for rebased internal GOT slots
      indir_buf.put_u32_le(u_idx != nil ? u_idx : 0x80000000)
      gi += 1

    # Compute exact `__LINKEDIT` offsets
    le_cur = le_seg_foff
    cf_off = le_cur
    le_cur += cf_buf.len
    exp_off = le_cur
    le_cur += exports_buf.len
    fstarts_off = le_cur
    le_cur += fstarts_buf.len
    dic_off = le_cur
    symoff = le_cur
    le_cur += symtab_buf.len
    indiroff = (n_stubs + n_got) > 0 ? le_cur : 0
    le_cur += indir_buf.len
    stroff = le_cur
    le_cur += strtab_buf.len
    cs_off = macho_align_up(le_cur, 16)
    strtab_pad = cs_off - (stroff + strtab_buf.len)
    strtab_buf.put_zeros(strtab_pad) if strtab_pad > 0

    # Compute `LC_CODE_SIGNATURE` (`CS_SuperBlob` + `CS_CodeDirectory` v0x20400) exact byte size
    id_str = macho_basename(ident_name)
    id_str = "a.out" if id_str == ""
    id_len = cinder_blen(id_str) + 1
    n_cs_slots = (cs_off + MACHO_CS_PAGESZ - 1) >> 12
    cd_hash_off = 88 + id_len
    cd_len = cd_hash_off + n_cs_slots * 32
    sb_len = 20 + cd_len
    cs_datasize = macho_align_up(sb_len, 16)

    total_file_size = cs_off + cs_datasize
    le_seg_filesize = total_file_size - le_seg_foff
    le_seg_vmsize = macho_align_up(le_seg_filesize, MACHO_PAGE_SIZE)

    # ---- Step 8: Emit Complete `MH_EXECUTE` Binary ----
    out = ByteBuf.new(total_file_size + 64)

    hdr_flags = 0x00200085   # MH_NOUNDEFS | MH_DYLDLINK | MH_TWOLEVEL | MH_PIE
    hdr_flags = hdr_flags | 0x00800000 if has_tls
    hdr_flags = hdr_flags | 0x00010000 if has_weak_imp

    # 1. `mach_header_64` (32 bytes)
    out.put_u32_le(0xFEEDFACF)
    out.put_u32_le(0x0100000C)    # CPU_TYPE_ARM64
    out.put_u32_le(0)             # CPU_SUBTYPE_ARM64_ALL
    out.put_u32_le(2)             # MH_EXECUTE
    out.put_u32_le(ncmds)
    out.put_u32_le(sizeofcmds)
    out.put_u32_le(hdr_flags)
    out.put_u32_le(0)

    # 2. `LC_SEGMENT_64`: `__PAGEZERO`
    out.put_u32_le(0x19)
    out.put_u32_le(72)
    macho_put_pad16(out, "__PAGEZERO")
    out.put_u64_le(0)
    out.put_u64_le(MACHO_TEXT_VMADDR)
    out.put_u64_le(0)
    out.put_u64_le(0)
    out.put_u32_le(0)
    out.put_u32_le(0)
    out.put_u32_le(0)
    out.put_u32_le(0)

    # 3. `LC_SEGMENT_64`: `__TEXT`
    out.put_u32_le(0x19)
    out.put_u32_le(72 + text_nsects * 80)
    macho_put_pad16(out, "__TEXT")
    out.put_u64_le(MACHO_TEXT_VMADDR)
    out.put_u64_le(text_seg_size)
    out.put_u64_le(0)
    out.put_u64_le(text_seg_size)
    out.put_u32_le(5)
    out.put_u32_le(5)
    out.put_u32_le(text_nsects)
    out.put_u32_le(0)
    macho_emit_sec64(out, "__text", "__TEXT", text_sec_vaddr, text_buf.len, text_sec_foff, 6, 0x80000400, 0, 0)
    if n_stubs > 0
      macho_emit_sec64(out, "__stubs", "__TEXT", stubs_vaddr, n_stubs * 12, stubs_foff, 2, 0x80000408, 0, 12)
    if n_mod_inits > 0
      macho_emit_sec64(out, "__init_offsets", "__TEXT", init_vaddr, init_offsets_buf.len, init_foff, 2, 0x16, 0, 0)
    if rodata_buf.len > 0
      macho_emit_sec64(out, "__const", "__TEXT", ro_vaddr, rodata_buf.len, ro_foff, 5, 0, 0, 0)
    if has_plist
      macho_emit_sec64(out, "__info_plist", "__TEXT", plist_vaddr, @info_plist_buf.len, plist_foff, 0, 0, 0, 0)

    # 4. `LC_SEGMENT_64`: `__DATA_CONST` (optional)
    if has_dc_seg
      out.put_u32_le(0x19)
      out.put_u32_le(72 + dc_nsects * 80)
      macho_put_pad16(out, "__DATA_CONST")
      out.put_u64_le(dc_seg_vmaddr)
      out.put_u64_le(dc_seg_size)
      out.put_u64_le(dc_seg_foff)
      out.put_u64_le(dc_seg_size)
      out.put_u32_le(3)
      out.put_u32_le(3)
      out.put_u32_le(dc_nsects)
      out.put_u32_le(0x10)        # SG_READ_ONLY
      if n_got > 0
        macho_emit_sec64(out, "__got", "__DATA_CONST", got_vaddr, n_got * 8, got_foff, 3, 0x06, n_stubs, 0)
      if dconst_buf.len > 0
        macho_emit_sec64(out, "__const", "__DATA_CONST", dconst_vaddr, dconst_buf.len, dconst_foff, 4, 0, 0, 0)

    # 5. `LC_SEGMENT_64`: `__DATA` (optional)
    if has_data_seg
      out.put_u32_le(0x19)
      out.put_u32_le(72 + data_nsects * 80)
      macho_put_pad16(out, "__DATA")
      out.put_u64_le(data_seg_vmaddr)
      out.put_u64_le(data_seg_vmsize)
      out.put_u64_le(data_seg_foff)
      out.put_u64_le(data_seg_filesize)
      out.put_u32_le(3)
      out.put_u32_le(3)
      out.put_u32_le(data_nsects)
      out.put_u32_le(0)
      if data_buf.len > 0
        macho_emit_sec64(out, "__data", "__DATA", data_sec_vaddr, data_buf.len, data_sec_foff, 4, 0, 0, 0)
      if tvars_buf.len > 0
        macho_emit_sec64(out, "__thread_vars", "__DATA", tvars_vaddr, tvars_buf.len, tvars_foff, 3, 0x13, 0, 0)
      if tdata_buf.len > 0
        macho_emit_sec64(out, "__thread_data", "__DATA", tdata_vaddr, tdata_buf.len, tdata_foff, BitOps.trailing_zeros_u64(tdata_align ## u64), 0x11, 0, 0)
      if tbss_total > 0
        macho_emit_sec64(out, "__thread_bss", "__DATA", tbss_vaddr, tbss_total, 0, BitOps.trailing_zeros_u64(tbss_align ## u64), 0x12, 0, 0)
      if bss_total > 0
        macho_emit_sec64(out, "__bss", "__DATA", bss_vaddr, bss_total, 0, 4, 0x01, 0, 0)

    # 6. `LC_SEGMENT_64`: `__LINKEDIT`
    out.put_u32_le(0x19)
    out.put_u32_le(72)
    macho_put_pad16(out, "__LINKEDIT")
    out.put_u64_le(le_seg_vmaddr)
    out.put_u64_le(le_seg_vmsize)
    out.put_u64_le(le_seg_foff)
    out.put_u64_le(le_seg_filesize)
    out.put_u32_le(1)
    out.put_u32_le(1)
    out.put_u32_le(0)
    out.put_u32_le(0)

    # 7. `LC_DYLD_CHAINED_FIXUPS` (`0x80000034`)
    out.put_u32_le(0x80000034)
    out.put_u32_le(16)
    out.put_u32_le(cf_off)
    out.put_u32_le(cf_buf.len)

    # 8. `LC_DYLD_EXPORTS_TRIE` (`0x80000033`)
    out.put_u32_le(0x80000033)
    out.put_u32_le(16)
    out.put_u32_le(exp_off)
    out.put_u32_le(exports_buf.len)

    # 9. `LC_SYMTAB` (`0x02`)
    out.put_u32_le(0x02)
    out.put_u32_le(24)
    out.put_u32_le(symoff)
    out.put_u32_le(n_loc + ext_syms.size() + undef_syms.size())
    out.put_u32_le(stroff)
    out.put_u32_le(strtab_buf.len)

    # 10. `LC_DYSYMTAB` (`0x0B`)
    out.put_u32_le(0x0B)
    out.put_u32_le(80)
    out.put_u32_le(0)                      # ilocalsym
    out.put_u32_le(n_loc)                  # nlocalsym
    out.put_u32_le(n_loc)                  # iextdefsym
    out.put_u32_le(ext_syms.size())        # nextdefsym
    out.put_u32_le(n_loc + ext_syms.size()) # iundefsym
    out.put_u32_le(undef_syms.size())      # nundefsym
    out.put_u32_le(0); out.put_u32_le(0)   # toc
    out.put_u32_le(0); out.put_u32_le(0)   # modtab
    out.put_u32_le(0); out.put_u32_le(0)   # extrefsym
    out.put_u32_le(indiroff)
    out.put_u32_le(n_stubs + n_got)
    out.put_u32_le(0); out.put_u32_le(0)   # extrel
    out.put_u32_le(0); out.put_u32_le(0)   # locrel

    # 11. `LC_LOAD_DYLINKER` (`0x0E`, 32 bytes: "/usr/lib/dyld")
    out.put_u32_le(0x0E)
    out.put_u32_le(32)
    out.put_u32_le(12)
    out.put_ascii("/usr/lib/dyld")
    out.put_zeros(7)

    # 12. `LC_UUID` (`0x1B`, 24 bytes — deterministic content-seeded RFC 4122 v3 UUID)
    u_seed = ((text_buf.len * 0x517CC1B727220A95) ^ (rodata_buf.len * 0x2545F4914F6CDD1D) ^ main_vaddr) & 0x7FFFFFFFFFFFFFFF
    u_seed2 = ((import_keys.size() * 0x2545F4914F6CDD1D) ^ (total_file_size * 0x517CC1B727220A95)) & 0x7FFFFFFFFFFFFFFF
    out.put_u32_le(0x1B)
    out.put_u32_le(24)
    out.put_u32_le(u_seed & 0xFFFFFFFF)
    out.put_u16_le((u_seed >> 32) & 0xFFFF)
    out.put_u8(((u_seed >> 48) & 0x0F) | 0x30)
    out.put_u8((u_seed >> 56) & 0xFF)
    out.put_u8((u_seed2 & 0x3F) | 0x80)
    out.put_u8((u_seed2 >> 8) & 0xFF)
    out.put_u16_le((u_seed2 >> 16) & 0xFFFF)
    out.put_u32_le((u_seed2 >> 32) & 0xFFFFFFFF)

    # 13. `LC_BUILD_VERSION` (`0x32`, 24 bytes)
    out.put_u32_le(0x32)
    out.put_u32_le(24)
    out.put_u32_le(1)             # PLATFORM_MACOS
    out.put_u32_le(@sdk_ver_u32)  # minos
    out.put_u32_le(@sdk_ver_u32)  # sdk
    out.put_u32_le(0)             # ntools

    # 14. `LC_SOURCE_VERSION` (`0x2A`, 16 bytes)
    out.put_u32_le(0x2A)
    out.put_u32_le(16)
    out.put_u64_le(0)

    # 15. `LC_MAIN` (`0x80000028`, 24 bytes)
    out.put_u32_le(0x80000028)
    out.put_u32_le(24)
    out.put_u64_le(main_vaddr - MACHO_TEXT_VMADDR)
    out.put_u64_le(0x8000000)     # stacksize = 128 MB (matching Cinder ld flag `-stack_size 0x8000000`!)

    # 16. `LC_LOAD_DYLIB` (`0x0C`) for each linked dylib
    di = 0
    while di < @dylibs.size()
      dp = @dylibs[di]
      dl_cmd_sz = macho_align_up(24 + cinder_blen(dp) + 1, 8)
      out.put_u32_le(0x0C)
      out.put_u32_le(dl_cmd_sz)
      out.put_u32_le(24)          # name.offset
      out.put_u32_le(2)           # timestamp
      out.put_u32_le(0x00010000)  # current_version 1.0.0
      out.put_u32_le(0x00010000)  # compatibility_version 1.0.0
      out.put_ascii(dp)
      out.put_u8(0)
      out.align_to(8, 0)
      di += 1

    # 17. `LC_FUNCTION_STARTS` (`0x26`)
    out.put_u32_le(0x26)
    out.put_u32_le(16)
    out.put_u32_le(fstarts_off)
    out.put_u32_le(fstarts_buf.len)

    # 18. `LC_DATA_IN_CODE` (`0x29`)
    out.put_u32_le(0x29)
    out.put_u32_le(16)
    out.put_u32_le(dic_off)
    out.put_u32_le(0)

    # 19. `LC_CODE_SIGNATURE` (`0x1D`)
    out.put_u32_le(0x1D)
    out.put_u32_le(16)
    out.put_u32_le(cs_off)
    out.put_u32_le(cs_datasize)

    # Write `__TEXT` segment contents and pad to `text_seg_size`
    out.align_to(64, 0)
    out.put_buf(text_buf)
    if n_stubs > 0
      out.align_to(4, 0)
      out.put_buf(stubs_buf)
    if n_mod_inits > 0
      out.align_to(4, 0)
      out.put_buf(init_offsets_buf)
    if rodata_buf.len > 0
      out.align_to(32, 0)
      out.put_buf(rodata_buf)
    if has_plist
      out.put_buf(@info_plist_buf)
    out.put_zeros(text_seg_size - out.len)

    # Write `__DATA_CONST` and `__DATA` segment contents
    out.put_buf(dc_seg_buf) if has_dc_seg
    out.put_buf(data_seg_buf) if data_seg_filesize > 0

    # Write `__LINKEDIT` contents up to `cs_off` (`codeLimit`)
    out.put_buf(cf_buf)
    out.put_buf(exports_buf)
    out.put_buf(fstarts_buf)
    out.put_buf(symtab_buf)
    out.put_buf(indir_buf)
    out.put_buf(strtab_buf)

    # ---- Step 9: Emit In-Process SHA-256 Ad-Hoc `CS_SuperBlob` & `CS_CodeDirectory` ----
    # `CS_SuperBlob` (20 bytes, big-endian)
    macho_put_u32_be(out, 0xFADE0CC0)             # CSMAGIC_EMBEDDED_SIGNATURE
    macho_put_u32_be(out, sb_len)                 # length
    macho_put_u32_be(out, 1)                      # count = 1
    macho_put_u32_be(out, 0)                      # CSSLOT_CODEDIRECTORY = 0
    macho_put_u32_be(out, 20)                     # offset = 20

    # `CS_CodeDirectory` v0x20400 (88-byte header, big-endian)
    macho_put_u32_be(out, 0xFADE0C02)             # CSMAGIC_CODEDIRECTORY
    macho_put_u32_be(out, cd_len)                 # length
    macho_put_u32_be(out, 0x00020400)             # version = 0x20400 (supports execSeg)
    macho_put_u32_be(out, 0x00020002)             # flags = CS_ADHOC | CS_LINKER_SIGNED
    macho_put_u32_be(out, cd_hash_off)            # hashOffset
    macho_put_u32_be(out, 88)                     # identOffset
    macho_put_u32_be(out, 0)                      # nSpecialSlots = 0
    macho_put_u32_be(out, n_cs_slots)             # nCodeSlots
    macho_put_u32_be(out, cs_off)                 # codeLimit
    out.put_u8(32)                                # hashSize = 32 (SHA-256)
    out.put_u8(2)                                 # hashType = CS_HASHTYPE_SHA256 (2)
    out.put_u8(0)                                 # platform = 0
    out.put_u8(12)                                # pageSize = 12 (2^12 = 4096 B)
    macho_put_u32_be(out, 0)                      # spare2
    macho_put_u32_be(out, 0)                      # scatterOffset
    macho_put_u32_be(out, 0)                      # teamOffset
    macho_put_u32_be(out, 0)                      # spare3
    macho_put_u64_be(out, 0)                      # codeLimit64
    macho_put_u64_be(out, 0)                      # execSegBase = 0
    macho_put_u64_be(out, text_seg_size)          # execSegLimit = __TEXT.filesize
    macho_put_u64_be(out, 1)                      # execSegFlags = CS_EXECSEG_MAIN_BINARY (1)

    out.put_ascii(id_str)
    out.put_u8(0)

    hashes_file_off = out.len
    out.put_zeros(n_cs_slots * 32)
    out.align_to(16, 0)

    # Compute SHA-256 over every 4096-byte page `[0 .. cs_off)` directly in-place!
    raw_base = out.raw_ptr()
    st_u32 = u32[8]
    tl_u8 = u8[128]
    pi = 0
    while pi < n_cs_slots
      p_start = pi << 12
      p_len = (p_start + MACHO_CS_PAGESZ <= cs_off) ? MACHO_CS_PAGESZ : (cs_off - p_start)
      macho_sha256_chunk_into(raw_base + hashes_file_off + pi * 32, raw_base + p_start, p_len, st_u32, tl_u8)
      pi += 1

    out

  -> link_to_file(out_path)
    b = link_to_buf(out_path)
    return false if b == nil
    tmp_path = out_path + ".cinder.tmp." + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
    if !b.write_file(tmp_path)
      ccall("__w_unlink", tmp_path) if file?(tmp_path)
      return false
    file_chmod(tmp_path, 0o755)
    if !file_rename(tmp_path, out_path)
      ccall("__w_unlink", tmp_path) if file?(tmp_path)
      return false
    true

# ---- 7. Pure-Tungsten Static Archive (`.a`) Writer (ZERO `ar` / `ranlib` subprocesses!) ----

-> cinder_ar_put_field(buf, s, width)
  n = cinder_blen(s)
  if n >= width
    buf.put_ascii(s.slice(0, width))
  else
    buf.put_ascii(s)
    k = width - n
    while k > 0
      buf.put_u8(32)
      k -= 1
  nil

-> cinder_ar_put_hdr(buf, name, byte_size)
  cinder_ar_put_field(buf, name, 16)
  cinder_ar_put_field(buf, "0", 12)
  cinder_ar_put_field(buf, "0", 6)
  cinder_ar_put_field(buf, "0", 6)
  cinder_ar_put_field(buf, "100644", 8)
  cinder_ar_put_field(buf, byte_size.to_s(), 10)
  buf.put_u8(96)   # '`'
  buf.put_u8(10)   # '\n'
  nil

# Extract external defined symbol names from a Mach-O 64 or ELF64 `.o` ByteBuf.
-> cinder_extract_obj_ext_defs(bb, is_macho)
  defs = []
  return defs if bb == nil || bb.len < 64
  if is_macho
    return defs if bb.read_u32_le(0) != 0xFEEDFACF
    ncmds = bb.read_u32_le(16)
    off = 32
    ci = 0
    while ci < ncmds && off + 8 <= bb.len
      cmd = bb.read_u32_le(off)
      csz = bb.read_u32_le(off + 4)
      break if csz < 8 || off + csz > bb.len
      if cmd == 0x02 && csz >= 24
        symoff = bb.read_u32_le(off + 8)
        nsyms  = bb.read_u32_le(off + 12)
        stroff = bb.read_u32_le(off + 16)
        strsz  = bb.read_u32_le(off + 20)
        slim   = stroff + strsz
        raw_p  = bb.raw_ptr()
        si = 0
        while si < nsyms && symoff + (si + 1) * 16 <= bb.len
          ent = symoff + (si << 4)
          sx = cinder_load32(raw_p, ent)
          nt = cinder_load32(raw_p, ent + 4) & 0xFF
          nv = cinder_load64(raw_p, ent + 8)
          if (nt & 0xE0) == 0 && (nt & 0x01) != 0 && sx < strsz
            tf = nt & 0x0E
            if tf == 0x0E || (tf == 0x00 && nv > 0)
              nm = macho_read_cstr_z(bb, stroff + sx, slim)
              defs.push(nm) if nm != ""
          si += 1
      off += csz
      ci += 1
  else
    return defs if bb.read_u32_le(0) != 0x464C457F
    shoff = bb.read_u64_le(40)
    shent = bb.read_u16_le(58)
    shnum = bb.read_u16_le(60)
    si = 0
    while si < shnum && shoff + (si + 1) * shent <= bb.len
      sh = shoff + si * shent
      if bb.read_u32_le(sh + 4) == 2
        soff = bb.read_u64_le(sh + 24)
        ssz  = bb.read_u64_le(sh + 32)
        sln  = bb.read_u32_le(sh + 40)
        if sln < shnum
          str_h = shoff + sln * shent
          stro  = bb.read_u64_le(str_h + 24)
          strz  = bb.read_u64_le(str_h + 32)
          ns    = ssz / 24
          ki = 1
          while ki < ns && soff + (ki + 1) * 24 <= bb.len
            se = soff + ki * 24
            sx = bb.read_u32_le(se)
            st_i = bb.read_u8(se + 4)
            shn  = bb.read_u16_le(se + 6)
            if ((st_i >> 4) & 0xF) != 0 && shn != 0 && sx < strz
              nm = macho_read_cstr_z(bb, stro + sx, stro + strz)
              defs.push(nm) if nm != ""
            ki += 1
      si += 1
  defs

# Sort `[[sym_name, mem_idx], ...]` lexicographically ascending via heapsort (O(N log N)).
-> cinder_sort_ar_syms(arr)
  n = arr.size()
  return arr if n <= 1
  k = (n >> 1) - 1
  while k >= 0
    cur = k
    while true
      l = (cur << 1) + 1
      break if l >= n
      r = l + 1
      mx = l
      if r < n && arr[r][0] > arr[l][0]
        mx = r
      break if arr[cur][0] >= arr[mx][0]
      tmp = arr[cur]; arr[cur] = arr[mx]; arr[mx] = tmp
      cur = mx
    k -= 1
  en = n - 1
  while en > 0
    tmp = arr[0]; arr[0] = arr[en]; arr[en] = tmp
    cur = 0
    while true
      l = (cur << 1) + 1
      break if l >= en
      r = l + 1
      mx = l
      if r < en && arr[r][0] > arr[l][0]
        mx = r
      break if arr[cur][0] >= arr[mx][0]
      tmp = arr[cur]; arr[cur] = arr[mx]; arr[mx] = tmp
      cur = mx
    en -= 1
  arr

# Write a standard BSD (`__.SYMDEF SORTED` on Mach-O) or GNU (`/` on ELF) `!<arch>\n` static
# archive from `members = [[member_name_str, obj_ByteBuf], ...]` in pure Tungsten!
-> cinder_write_static_archive(members, out_path, is_macho)
  return false if members == nil || members.size() == 0
  sym_entries = []
  total_obj_bytes = 0
  mi = 0
  while mi < members.size()
    mbb = members[mi][1]
    total_obj_bytes += mbb.len + 128
    defs = cinder_extract_obj_ext_defs(mbb, is_macho)
    di = 0
    while di < defs.size()
      sym_entries.push([defs[di], mi])
      di += 1
    mi += 1

  cinder_sort_ar_syms(sym_entries) if is_macho
  nsyms = sym_entries.size()

  # Precompute string table and index member byte length to obtain exact member file offsets
  str_buf = ByteBuf.new(nsyms * 24 + 32)
  str_offs = i64[nsyms]
  si = 0
  while si < nsyms
    str_offs[si] = str_buf.len
    str_buf.put_ascii(sym_entries[si][0])
    str_buf.put_u8(0)
    si += 1
  str_buf.align_to(8, 0) if is_macho

  idx_hdr_and_body = 0
  idx_payload_sz = 0
  if is_macho
    # BSD `#1/20` (`__.SYMDEF SORTED\0\0\0\0`) + `u32 ranlib_bytes` + `nsyms * 8` + `u32 str_bytes` + `str_buf`
    idx_payload_sz = 20 + 4 + nsyms * 8 + 4 + str_buf.len
    idx_hdr_and_body = 60 + idx_payload_sz + (idx_payload_sz & 1)
  else
    # GNU `/` + `be32 nsyms` + `nsyms * be32` + `str_buf`
    idx_payload_sz = 4 + nsyms * 4 + str_buf.len
    idx_hdr_and_body = 60 + idx_payload_sz + (idx_payload_sz & 1)

  mem_offs = i64[members.size()]
  mem_ext_lens = i64[members.size()]
  cur_off = 8 + idx_hdr_and_body
  mi = 0
  while mi < members.size()
    mem_offs[mi] = cur_off
    mlen = members[mi][1].len
    if is_macho
      # Apple ld requires every 64-bit Mach-O archive member payload to start on an 8-byte
      # file boundary: use BSD extended name `#1/<ext_len>` padded with NULs to hit 8-byte alignment!
      mnm_len = cinder_blen(members[mi][0]) + 1
      data_mod = (cur_off + 60 + mnm_len) & 7
      ext_len = mnm_len + ((8 - data_mod) & 7)
      mem_ext_lens[mi] = ext_len
      total_sz = ext_len + mlen
      cur_off += 60 + total_sz + (total_sz & 1)
    else
      mem_ext_lens[mi] = 0
      cur_off += 60 + mlen + (mlen & 1)
    mi += 1

  out = ByteBuf.new(cur_off + 64)
  out.put_ascii("!<arch>\n")

  if is_macho
    cinder_ar_put_hdr(out, "#1/20", idx_payload_sz)
    out.put_ascii("__.SYMDEF SORTED")
    out.put_zeros(4)
    out.put_u32_le(nsyms * 8)
    si = 0
    while si < nsyms
      out.put_u32_le(str_offs[si])
      out.put_u32_le(mem_offs[sym_entries[si][1]])
      si += 1
    out.put_u32_le(str_buf.len)
    out.put_buf(str_buf)
    out.put_u8(10) if (idx_payload_sz & 1) == 1
  else
    cinder_ar_put_hdr(out, "/", idx_payload_sz)
    macho_put_u32_be(out, nsyms)
    si = 0
    while si < nsyms
      macho_put_u32_be(out, mem_offs[sym_entries[si][1]])
      si += 1
    out.put_buf(str_buf)
    out.put_u8(10) if (idx_payload_sz & 1) == 1

  mi = 0
  while mi < members.size()
    mnm = members[mi][0]
    mbb = members[mi][1]
    if is_macho
      ext_len = mem_ext_lens[mi]
      total_sz = ext_len + mbb.len
      cinder_ar_put_hdr(out, "#1/" + ext_len.to_s(), total_sz)
      out.put_ascii(mnm)
      out.put_zeros(ext_len - cinder_blen(mnm))
      out.put_buf(mbb)
      out.put_u8(10) if (total_sz & 1) == 1
    else
      cinder_ar_put_hdr(out, mnm + "/", mbb.len)
      out.put_buf(mbb)
      out.put_u8(10) if (mbb.len & 1) == 1
    mi += 1

  out.write_file(out_path)
