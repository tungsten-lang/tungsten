# cinder/lto — Cross-File Link-Time Optimization (LTO) Merger, Fat-Object / Archive
# Extractor, Whole-Program Internalizer, and Hot-Runtime LTO Bridge.
#
# Architecture:
#   1. Fat-LTO Relocatable Objects (`-c -flto` / `-c --lto`):
#      - Embeds a `CNDRLTO1` IR section (`__DWARF,__cinder_lto` with `S_ATTR_DEBUG` on Mach-O 64;
#        non-alloc `.cinder.lto` on ELF64) alongside native `.text`/`.rodata`/`.data`/`.symtab`.
#      - Standard `ar`, `ranlib`, `nm`, `otool`, `readelf`, and non-LTO `ld` work out of the box!
#   2. Binary Object & Static Archive Reader (`cinder_extract_lto_from_file`, `cinder_extract_lto_from_archive`):
#      - Inspects Mach-O 64 `.o`, ELF64 `.o`, standalone `.clto`, and BSD/GNU `!<arch>\n` `.a`
#        static archives (including BSD `#1/<len>` extended member names) in pure Tungsten.
#   3. Multi-Module IR Linker & Interprocedural Optimizer (`cinder_lto_merge_modules`):
#      - Alpha-renames `internal`/`private` functions, globals, constants (`@.str.*`), and TLS
#        variables (`@.ic` -> `@.ic.m<k>`) across secondary modules to eliminate name collisions.
#      - Normalizes per-module `attributes #N` (`alwaysinline` / `noinline`) directly onto
#        `define` headers so `#0` attribute groups from distinct files never collide.
#      - Merges multiple `@__static_slab` interned string slabs into ONE unified 32-byte-aligned
#        OS-`mmap`'d `@__static_slab` in `__TEXT,__const` / `.rodata`, rewriting secondary
#        mode-6 `0xFFF9...C` immediate `WValue` slot indices in-place!
#      - Deduplicates repeated Core seams across multi-`.w` LTO builds and chains secondary
#        module top-level initializers (`@__clto_init_m<k>`) into `@main`.
#      - Performs Whole-Program Internalization (`-flto-internalize`) and Dead Global Data
#        Elimination (`-flto-dce`), unlocking single-caller inline boosts, cross-file constant
#        return folding (`-fipa-sccp`), and 100% dead-function stripping.
#   4. Runtime Hot-Boundary LTO Module (`cinder_runtime_hot_lto_ir`):
#      - Supplies `alwaysinline` IR for the runtime's small hot functions: the BigInt size
#        finishers (`w_bigint_*_finish_raw`), indexing, symbol tests and cached method calls.
#        Allocating and releasing BigInts (`w_bigint_alloc_hot*`, `w_bigint_release_dead_raw`)
#        stays in the runtime archive, which owns the per-thread pool they use.

use ./buf
use ./macho64
use ./elf64
use ./opt_config
use ./ll_parser
use ./lto_strings

# ---- 1. Binary Fat-LTO `.o` & `.a` Archive Readers ----

-> cinder_has_lto_magic?(bb, off)
  return false if bb == nil || off < 0 || off + 16 > bb.len
  bb.read_u8(off) == 67 && bb.read_u8(off + 1) == 78 && bb.read_u8(off + 2) == 68 && bb.read_u8(off + 3) == 82 &&
    bb.read_u8(off + 4) == 76 && bb.read_u8(off + 5) == 84 && bb.read_u8(off + 6) == 79 && bb.read_u8(off + 7) == 49

-> cinder_decode_lto_payload(bb, off, max_len)
  return nil if !cinder_has_lto_magic?(bb, off)
  ir_len = bb.read_u32_le(off + 12)
  return nil if ir_len < 0 || 16 + ir_len > max_len || off + 16 + ir_len > bb.len
  bb.slice_ascii(off + 16, ir_len)

# Read up to `max_n` NUL-padded ASCII bytes from `bb` at `off`
-> cinder_read_fixed_cstr(bb, off, max_n)
  e = 0
  while e < max_n && off + e < bb.len && bb.read_u8(off + e) != 0
    e += 1
  bb.slice_ascii(off, e)

CINDER_RT_IMPORTS = "; cinder runtime imports v1\n"

# Extract embedded LTO IR string from `bb[base_off .. base_off + obj_len)` (`Mach-O 64`, `ELF64`, or raw `CNDRLTO1`).
# Returns `ir_str` or `nil` if the object is a plain native non-LTO object.
-> cinder_extract_lto_from_slice(bb, base_off, obj_len)
  return nil if bb == nil || obj_len < 16 || base_off < 0 || base_off + obj_len > bb.len

  # 1. Raw `CNDRLTO1` container
  if cinder_has_lto_magic?(bb, base_off)
    return cinder_decode_lto_payload(bb, base_off, obj_len)

  magic = bb.read_u32_le(base_off)

  # 2. Mach-O 64 `MH_OBJECT` (`0xFEEDFACF`)
  if magic == 0xFEEDFACF && obj_len >= 32
    ncmds = bb.read_u32_le(base_off + 16)
    cmd_off = base_off + 32
    limit = base_off + obj_len
    ci = 0
    while ci < ncmds && cmd_off + 8 <= limit
      cmd = bb.read_u32_le(cmd_off)
      cmdsize = bb.read_u32_le(cmd_off + 4)
      break if cmdsize < 8 || cmd_off + cmdsize > limit
      if cmd == 0x19 && cmdsize >= 72
        nsects = bb.read_u32_le(cmd_off + 64)
        si = 0
        sec_off = cmd_off + 72
        while si < nsects && sec_off + 80 <= cmd_off + cmdsize
          sectname = cinder_read_fixed_cstr(bb, sec_off, 16)
          if sectname == "__cinder_lto" || sectname == "__lto"
            sz = bb.read_u64_le(sec_off + 40)
            foff = bb.read_u32_le(sec_off + 48)
            if sz >= 16 && foff >= 0 && base_off + foff + sz <= limit
              ir = cinder_decode_lto_payload(bb, base_off + foff, sz)
              return ir if ir != nil
          sec_off += 80
          si += 1
      cmd_off += cmdsize
      ci += 1
    return nil

  # 3. ELF64 `ET_REL` (`0x464C457F`)
  if magic == 0x464C457F && obj_len >= 64 && bb.read_u8(base_off + 4) == 2
    shoff = bb.read_u64_le(base_off + 40)
    shentsize = bb.read_u16_le(base_off + 58)
    shnum = bb.read_u16_le(base_off + 60)
    shstrndx = bb.read_u16_le(base_off + 62)
    limit = base_off + obj_len
    if shoff > 0 && shentsize >= 64 && shnum > 0 && shstrndx < shnum && base_off + shoff + shnum * shentsize <= limit
      shstr_hdr = base_off + shoff + shstrndx * shentsize
      shstr_off = bb.read_u64_le(shstr_hdr + 24)
      shstr_sz  = bb.read_u64_le(shstr_hdr + 32)
      si = 0
      while si < shnum
        sh = base_off + shoff + si * shentsize
        nm_idx = bb.read_u32_le(sh)
        s_off  = bb.read_u64_le(sh + 24)
        s_sz   = bb.read_u64_le(sh + 32)
        if s_sz >= 16 && base_off + s_off + s_sz <= limit
          if shstr_off + nm_idx < limit
            snm = cinder_read_fixed_cstr(bb, base_off + shstr_off + nm_idx, 32)
            if snm == ".cinder.lto"
              ir = cinder_decode_lto_payload(bb, base_off + s_off, s_sz)
              return ir if ir != nil
        si += 1
    return nil

  nil

-> cinder_extract_lto_from_file(path)
  bb = cinder_read_raw_file_buf(path)
  return nil if bb == nil
  ir = cinder_extract_lto_from_slice(bb, 0, bb.len)
  ir != nil && ir.starts_with?(CINDER_RT_IMPORTS) ? nil : ir

# Inspect a Unix static archive `.a` (`!<arch>\n`):
# Returns `[lto_ir_list, has_native_members_bool]`, or nil for an invalid archive.
# A runtime import payload only describes part of its member. Ordinary
# archive inputs must still link the complete native member.
-> cinder_extract_lto_from_archive(ar_path, imports_only = false)
  cinder_extract_lto_members(cinder_read_raw_file_buf(ar_path), imports_only)

-> cinder_extract_lto_members(bb, imports_only)
  return nil if bb == nil || bb.len < 8
  return nil if bb.slice_ascii(0, 8) != "!<arch>\n"

  irs = []
  has_native = false
  pos = 8
  limit = bb.len
  while pos + 60 <= limit
    raw_name = bb.slice_ascii(pos, 16).strip()
    sz_str = bb.slice_ascii(pos + 48, 10).strip()
    mem_sz = sz_str.to_i()
    break if mem_sz < 0
    data_start = pos + 60
    data_len = mem_sz
    next_pos = data_start + mem_sz
    next_pos += 1 if (next_pos & 1) == 1
    break if data_start + mem_sz > limit

    # Handle BSD `#1/<len>` extended member names
    real_name = raw_name
    if raw_name.starts_with?("#1/")
      ext_len = raw_name.slice(3, raw_name.size() - 3).to_i()
      if ext_len > 0 && ext_len <= data_len
        real_name = cinder_read_fixed_cstr(bb, data_start, ext_len)
        data_start += ext_len
        data_len -= ext_len

    # Skip archive symbol-table / string-table pseudo-members
    is_symdef = real_name == "/" || real_name == "//" || real_name == "/SYM64/" ||
                real_name.starts_with?("__.SYMDEF")
    if !is_symdef && data_len >= 16
      ir = cinder_extract_lto_from_slice(bb, data_start, data_len)
      if ir != nil && ir.starts_with?(CINDER_RT_IMPORTS) == imports_only
        irs.push(ir)
      else
        has_native = true
    pos = next_pos
  [irs, has_native]

# ---- 2. Multi-Module IR Rewriter, Slab Merger & Whole-Program Internalizer ----

-> lto_is_ident_tail_byte?(b)
  return true if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
  b == 95 || b == 46 || b == 36 || b == 58 || b == 45

-> lto_format_sym_ref(nm)
  # Quote identifiers that contain characters outside standard bare LLVM identifier syntax
  need_q = false
  n = cinder_blen(nm)
  i = 0
  while i < n
    b = nm.byte_at(i)
    ok = (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b == 46 || b == 36 || (i > 0 && b >= 48 && b <= 57)
    if !ok
      need_q = true
      break
    i += 1
  need_q ? ("@\"" + nm + "\"") : ("@" + nm)

# Rewrite `@<sym>` tokens on a single IR line outside `c"..."` string literals according to `rename_map` (`old_nm => new_nm`),
# and optionally shift mode-6 static slab `u0xfff9...c` immediates by `slab_slot_delta`!
-> lto_rewrite_line_syms_and_slab(line, rename_map, slab_slot_delta)
  has_renames = rename_map != nil && rename_map.size() > 0
  return line if !has_renames && slab_slot_delta <= 0
  n = cinder_blen(line)
  return line if n == 0
  # Fast check: if no `@` and (slab_slot_delta == 0 or no `fff9` / `-19703248369745`), nothing to rewrite!
  has_at = line.index("@") != nil
  has_slab_imm = slab_slot_delta > 0 && (line.index("fff9") != nil || line.index("FFF9") != nil)
  return line if (!has_renames || !has_at) && !has_slab_imm

  # Preserve untouched spans verbatim. Allocate output only when a
  # reference or slab slot actually changes.
  sb = nil
  copied = 0
  i = 0
  in_cstr = false
  while i < n
    b = line.byte_at(i)
    if in_cstr
      if b == 34
        in_cstr = false
      elsif b == 92 && i + 1 < n
        i += 1
      i += 1
      next

    # Detect start of `c"..."` byte literal (do NOT rewrite `@` inside `c"..."`!)
    if b == 99 && i + 1 < n && line.byte_at(i + 1) == 34
      in_cstr = true
      i += 2
      next

    # Skip `; comment` tail verbatim
    break if b == 59

    # Rewrite `@"..."` or `@ident`
    if has_renames && b == 64 && i + 1 < n
      if line.byte_at(i + 1) == 34
        q_end = i + 2
        while q_end < n && line.byte_at(q_end) != 34
          q_end += (line.byte_at(q_end) == 92 ? 2 : 1)
        if q_end < n
          raw_tok = line.slice(i, q_end - i + 1)
          sym_nm = ll_clean_sym(raw_tok)
          rep = rename_map[sym_nm]
          if rep != nil
            sb = StringBuffer(n + 32) if sb == nil
            sb << line.slice(copied, i - copied)
            sb << lto_format_sym_ref(rep)
            copied = q_end + 1
          i = q_end + 1
          next
      else
        e = i + 1
        while e < n && lto_is_ident_tail_byte?(line.byte_at(e))
          e += 1
        if e > i + 1
          sym_nm = line.slice(i + 1, e - i - 1)
          rep = rename_map[sym_nm]
          if rep != nil
            sb = StringBuffer(n + 32) if sb == nil
            sb << line.slice(copied, i - copied)
            sb << lto_format_sym_ref(rep)
            copied = e
          i = e
          next

    # Rewrite mode-6 slab `u0xfff9...c` / `0xfff9...c` hex immediates when `slab_slot_delta > 0`
    if has_slab_imm && ((b == 117 && i + 19 <= n && line.slice(i, 7).downcase() == "u0xfff9") || (b == 48 && i + 18 <= n && line.slice(i, 6).downcase() == "0xfff9"))
      pfx_len = b == 117 ? 3 : 2
      he = i + pfx_len
      while he < n
        hb = line.byte_at(he)
        break if !((hb >= 48 && hb <= 57) || (hb >= 65 && hb <= 70) || (hb >= 97 && hb <= 102))
        he += 1
      tok = line.slice(i, he - i)
      imm_v = ll_parse_i64(tok)
      if ((imm_v >> 48) & 0xFFFF) == 0xFFF9 && (imm_v & 0xF) == 0xC
        old_slot = (imm_v >> 4) & 0xFFFFFF
        if old_slot > 0
          new_imm = imm_v + (slab_slot_delta << 4)
          sb = StringBuffer(n + 32) if sb == nil
          sb << line.slice(copied, i - copied)
          sb << new_imm.to_s()
          copied = he
          i = he
          next

    i += 1
  return line if sb == nil
  sb << line.slice(copied, n - copied)
  sb.to_s()

-> lto_rewrite_text_syms_and_slab(txt, rename_map, slab_slot_delta)
  return txt if slab_slot_delta <= 0 && (rename_map == nil || rename_map.size() == 0)
  return lto_rewrite_line_syms_and_slab(txt, rename_map, slab_slot_delta) if txt.index("\n") == nil
  parts = txt.split("\n")
  sb = StringBuffer(cinder_blen(txt) + 32)
  pi = 0
  while pi < parts.size()
    sb << "\n" if pi > 0
    sb << lto_rewrite_line_syms_and_slab(parts[pi], rename_map, slab_slot_delta)
    pi += 1
  sb.to_s()

LTO_SC = i64[4]

# End of the run of bare-identifier bytes (`lto_is_ident_tail_byte?`) starting at `i`.
-> lto_ident_tail_end(tp, i, n) (i64 i64 i64) i64
  while i < n
    b = ll_load_u8_raw(tp, i)
    break if !((b >= 48 && b <= 58) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b == 46 || b == 36 || b == 45)
    i += 1
  i

# The next `@ident` / `@"..."` reference in the bytes `[i, n)` at `tp`, outside `c"..."` literals and `;` comments.
# out[0] = 1 with the identifier's start and length in out[1], out[2], or out[0] = 2 with the start (the `@`)
# and length of the quoted token. Returns the position after the reference, or -1 when there is none left.
-> lto_next_sym_ref(out, tp, i, n) (i64[] i64 i64 i64) i64
  # Only `@`, `;` and `"` matter; `lo` is where the scan last resumed, and a `c` before a quote opens a literal
  # only when the scan passes over it (`@xc"` ends the identifier `xc` at the quote).
  lo = i
  while i < n
    i = ll_find_any3(tp, i, n, 64, 59, 34)
    return -1 if i >= n
    b = ll_load_u8_raw(tp, i)
    if b == 64
      if i + 1 < n
        if ll_load_u8_raw(tp, i + 1) == 34
          q = i + 2
          while q < n && ll_load_u8_raw(tp, q) != 34
            q += (ll_load_u8_raw(tp, q) == 92 ? 2 : 1)
          if q < n
            out[0] = 2
            out[1] = i
            out[2] = q - i + 1
            return q + 1
        else
          e = lto_ident_tail_end(tp, i + 1, n)
          if e > i + 1
            out[0] = 1
            out[1] = i + 1
            out[2] = e - i - 1
            return e
      i += 1
    elsif b == 59
      i = ll_find_nl(tp, i, n)
    elsif i > lo && ll_load_u8_raw(tp, i - 1) == 99
      # c"...": to the closing quote, a backslash taking the byte after it along
      i += 1
      while i < n
        c = ll_load_u8_raw(tp, i)
        break if c == 34
        i += ((c == 92 && i + 1 < n) ? 2 : 1)
      i += 1
    else
      i += 1
    lo = i
  -1

# Reuse the module scanner for whole bodies without slab fixups.
# Only a renamed symbol needs new bytes. Comments and quoted literals
# stay in the untouched ranges between those symbols.
-> lto_rename_body(text, ren)
  n = cinder_blen(text)
  return text if ren == nil || ren.size() == 0
  return text if text.index("@") == nil
  return lto_rewrite_text_syms_and_slab(text, ren, 0) if n <= 16
  tp = cinder_heap_str_ptr(wvalue_bits(text) ## i64)
  sb = nil
  copied = 0
  pos = lto_next_sym_ref(LTO_SC, tp, 0, n)
  while pos >= 0
    start = LTO_SC[1]
    token = text.slice(start, LTO_SC[2])
    if LTO_SC[0] == 1
      start -= 1
    else
      token = ll_clean_sym(token)
    rep = ren[token]
    if rep != nil
      sb = StringBuffer(n + 32) if sb == nil
      sb << text.slice(copied, start - copied)
      sb << lto_format_sym_ref(rep)
      copied = pos
    pos = lto_next_sym_ref(LTO_SC, tp, pos, n)
  return text if sb == nil
  sb << text.slice(copied, n - copied)
  sb.to_s()

# `lto_next_sym_ref`, passing over an identifier whose bytes are those of the identifier last put in the same
# slot of `seen` (start and length per slot, slot by a hash of the bytes): a name the caller has recorded
# already. `seen` starts zeroed and belongs to one text; `mask` is its slot count minus one.
-> lto_next_unseen_sym_ref(seen, mask, out, tp, i, n) (i64[] i64 i64[] i64 i64 i64) i64
  i = lto_next_sym_ref(out, tp, i, n)
  while i >= 0
    return i if out[0] != 1
    st = out[1]
    ln = out[2]
    h = 40389
    k = 0
    while k < ln
      h = (h ^ ll_load_u8_raw(tp, st + k)) * 16777619
      k += 1
    slot = ((h ^ (h >> 17)) & mask) * 2
    same = 0
    if seen[slot + 1] == ln
      ps = seen[slot]
      k = 0
      while k < ln && ll_load_u8_raw(tp, ps + k) == ll_load_u8_raw(tp, st + k)
        k += 1
      same = 1 if k == ln
    if same == 0
      seen[slot] = st
      seen[slot + 1] = ln
      return i
    i = lto_next_sym_ref(out, tp, i, n)
  -1

# Collect all `@<ident>` / `@"..."` symbol references in `txt` into `out_set` (`sym_nm => true`),
# ignoring `c"..."` byte literals and `;` comments. When `skip_lhs_eq` is true, starts after `=`.
-> lto_collect_sym_refs(txt, skip_lhs_eq, out_set)
  n = cinder_blen(txt)
  return nil if n == 0 || txt.index("@") == nil
  i = 0
  if skip_lhs_eq
    eq_i = ll_index_outside_quotes(txt, 61, 0)
    i = eq_i >= 0 ? (eq_i + 1) : 0
  if n > 16
    tp = cinder_heap_str_ptr(wvalue_bits(txt) ## i64)
    if n >= 65536
      # A long text (the merged function bodies) names the same few thousand symbols millions of times: only a
      # name the filter has not just seen is cut out of the text and stored.
      seen = i64[65536]
      i = lto_next_unseen_sym_ref(seen, 32767, LTO_SC, tp, i, n)
      while i >= 0
        if LTO_SC[0] == 1
          out_set[txt.slice(LTO_SC[1], LTO_SC[2])] = true
        else
          out_set[ll_clean_sym(txt.slice(LTO_SC[1], LTO_SC[2]))] = true
        i = lto_next_unseen_sym_ref(seen, 32767, LTO_SC, tp, i, n)
      return nil
    i = lto_next_sym_ref(LTO_SC, tp, i, n)
    while i >= 0
      if LTO_SC[0] == 1
        out_set[txt.slice(LTO_SC[1], LTO_SC[2])] = true
      else
        out_set[ll_clean_sym(txt.slice(LTO_SC[1], LTO_SC[2]))] = true
      i = lto_next_sym_ref(LTO_SC, tp, i, n)
    return nil
  in_cstr = false
  while i < n
    b = txt.byte_at(i)
    if in_cstr
      if b == 34
        in_cstr = false
      elsif b == 92 && i + 1 < n
        i += 1
      i += 1
      next
    if b == 99 && i + 1 < n && txt.byte_at(i + 1) == 34
      in_cstr = true
      i += 2
      next
    if b == 59
      while i < n && txt.byte_at(i) != 10
        i += 1
      next
    if b == 64 && i + 1 < n
      if txt.byte_at(i + 1) == 34
        q_end = i + 2
        while q_end < n && txt.byte_at(q_end) != 34
          q_end += (txt.byte_at(q_end) == 92 ? 2 : 1)
        if q_end < n
          out_set[ll_clean_sym(txt.slice(i, q_end - i + 1))] = true
          i = q_end + 1
          next
      else
        e = i + 1
        while e < n && lto_is_ident_tail_byte?(txt.byte_at(e))
          e += 1
        if e > i + 1
          out_set[txt.slice(i + 1, e - i - 1)] = true
          i = e
          next
    i += 1
  nil

# An escaped byte needs at most three ASCII bytes. Write into the
# result array without creating a string for each digit.
-> lto_escape_bytes(src, off, len, out) (u8[] i64 i64 u8[]) i64
  i = off
  stop = off + len
  j = 0
  while i < stop
    b = src[i] ## i64
    if b >= 32 && b <= 126 && b != 34 && b != 92
      out[j] = b ## u8
      j += 1
    else
      hi = b >> 4
      lo = b & 15
      out[j] = 92 ## u8
      out[j + 1] = (hi < 10 ? hi + 48 : hi + 55) ## u8
      out[j + 2] = (lo < 10 ? lo + 48 : lo + 55) ## u8
      j += 3
    i += 1
  j

-> lto_encode_llvm_cbytes(bb, off, len)
  return "" if len <= 0
  out = u8[len * 3 + 1]
  n = lto_escape_bytes(bb.data, off, len, out)
  ccall("w_string_take_byte_array", out, n)

# Replace `#N` attribute group tags after `)` on a `define` header with explicit `alwaysinline` / `noinline`
-> lto_normalize_define_hdr(hdr_line, mod_attrs, force_internal)
  at = ll_index_outside_quotes(hdr_line, 64, 0)
  return hdr_line if at < 0
  lp = ll_index_outside_quotes(hdr_line, 40, at)
  return hdr_line if lp < 0
  rp = ll_matching_rparen(hdr_line, lp)
  pre = hdr_line.slice(0, at)
  sig = hdr_line.slice(at, rp - at + 1)
  post = hdr_line.slice(rp + 1, cinder_blen(hdr_line) - rp - 1)

  # Resolve `#N` attribute groups in `post`
  in_hint = nil
  if post.index("alwaysinline") != nil || pre.index("alwaysinline") != nil
    in_hint = :always
  elsif post.index("noinline") != nil || pre.index("noinline") != nil
    in_hint = :never
  else
    hi = post.index("#")
    while hi != nil
      hend = hi + 1
      while hend < post.size() && post.byte_at(hend) >= 48 && post.byte_at(hend) <= 57
        hend += 1
      if hend > hi + 1
        ag = mod_attrs[post.slice(hi, hend - hi)]
        in_hint = ag if ag != nil
      hi = post.index("#", hend)

  # Strip `#N` tokens and `local_unnamed_addr` / `unnamed_addr` from `post`
  post_clean = StringBuffer(64)
  ptoks = post.split(" ")
  pi = 0
  while pi < ptoks.size()
    tk = ptoks[pi].strip()
    if tk != "" && tk != "{" && !tk.starts_with?("#") && tk != "local_unnamed_addr" && tk != "unnamed_addr" && tk != "ssp" && !tk.starts_with?("uwtable") && !tk.starts_with?("memory(")
      post_clean << " "
      post_clean << tk
    pi += 1
  if in_hint == :always && post.index("alwaysinline") == nil && pre.index("alwaysinline") == nil
    post_clean << " alwaysinline"
  elsif in_hint == :never && post.index("noinline") == nil && pre.index("noinline") == nil
    post_clean << " noinline"
  post_clean << " {"

  # Normalize `pre` linkage (`dso_local`, `weak_odr`, `linkonce_odr`, optional `force_internal`)
  is_already_int = pre.index(" internal ") != nil || pre.index(" private ") != nil
  if force_internal && !is_already_int && pre.index("weak") == nil && pre.index("linkonce") == nil
    # Insert `internal ` right after `define `
    pre = "define internal " + pre.slice(7, pre.size() - 7).strip() + " "
  pre + sig + post_clean.to_s()

-> lto_is_runtime_callback_seam?(sym_nm)
  return true if sym_nm == "main"
  return true if sym_nm.starts_with?("__w_bigint_") && (sym_nm.ends_with?("_src") || sym_nm.ends_with?("_complete"))
  return true if sym_nm == "__w_fn_sym_strtab" || sym_nm == "__w_fn_sym_compact" || sym_nm == "__w_ic_site_sparse" || sym_nm == "__w_call_site_count"
  false

# Check whether secondary module `@main` has user initialization statements beyond standard boilerplate
-> lto_main_has_user_body?(body_str)
  lines = body_str.split("\n")
  i = 0
  while i < lines.size()
    ln = lines[i].strip()
    if ln != "" && !ln.ends_with?(":") && !ln.starts_with?(";") && ln != "}" && !ln.starts_with?("ret ")
      if ln.index("@w_preflight(") == nil && ln.index("@w_trace_tables(") == nil && ln.index("@w_slab_init_static(") == nil &&
         ln.index("@w_slab_freeze_safe(") == nil && ln.index("@w_scheduler_run(") == nil &&
         !ln.starts_with?("%t") || ln.index("call ") != nil
        if ln.index("@w_preflight(") == nil && ln.index("@w_trace_tables(") == nil && ln.index("@w_slab_init_static(") == nil &&
           ln.index("@w_slab_freeze_safe(") == nil && ln.index("@w_scheduler_run(") == nil
          return true
    i += 1
  false

# Resolve function-entry metadata before discarding module-local !IDs.
# Do not treat a handful of small samples as a hot training run.
-> lto_entry_profiles(src)
  marker = " = !{!\"function_entry_count\", i64 "
  pos = src.index(marker)
  return nil if pos == nil
  counts = {}
  peak = 0
  while pos != nil
    start = src.rindex("\n", pos)
    start = start == nil ? 0 : start + 1
    i = pos + marker.size()
    end = i
    while end < src.size() && src.byte_at(end) >= 48 && src.byte_at(end) <= 57
      end += 1
    if pos - start > 1 && pos - start <= 12 && src.byte_at(start) == 33 && end > i && end - i <= 18 && end < src.size() && src.byte_at(end) == 125
      value = src.slice(i, end - i).to_i()
      counts[src.slice(start, pos - start)] = value
      peak = value if value > peak
    pos = src.index(marker, i)
  counts[:peak] = peak
  counts

-> lto_apply_profile(hdr, counts)
  pos = hdr.index(" !prof !")
  return hdr if pos == nil || hdr.index(" hot ") != nil || hdr.index(" cold ") != nil
  stop = pos + 8
  while stop < hdr.size() && hdr.byte_at(stop) >= 48 && hdr.byte_at(stop) <= 57
    stop += 1
  count = counts[hdr.slice(pos + 7, stop - pos - 7)]
  return hdr if count == nil
  hint = ""
  if count == 0
    hint = " cold"
  elsif counts[:peak] >= 1000 && count >= counts[:peak] / 10
    hint = " hot"
  hdr.slice(0, pos) + hint + hdr.slice(stop, hdr.size() - stop)

# Merge `ir_modules` (`Array` of `.ll` strings) into a single whole-program `.ll` module!
# Performs cross-file symbol resolution, local alpha-renaming, `@__static_slab` fusion,
# `#N` attribute group normalization, whole-program internalization (`lto-internalize`),
# and dead private/internal global elimination (`lto-dce`).
-> cinder_lto_merge_modules(ir_modules, is_exe_link = true, opt_cfg = nil)
  return "" if ir_modules == nil || ir_modules.size() == 0
  cfg = opt_cfg != nil ? opt_cfg : CinderOptConfig.new(2)
  do_internalize = is_exe_link && !cfg.debug && cfg.pass_enabled?("lto-internalize") && env("TUNGSTEN_DYNAMIC_EXPORTS") != "1"
  do_gdce = !cfg.debug && cfg.pass_enabled?("lto-dce")

  # Single-module non-exe fast path
  if ir_modules.size() == 1 && !do_internalize
    return ir_modules[0]

  n_mods = ir_modules.size()
  merged_slab = ByteBuf.new(1024)
  merged_slab_slots = 0
  mod_slab_delta = Array.new(n_mods, 0)
  mod_attrs_list = []
  mod_body_ends = []
  mod_renames = []
  used_syms_all = {}
  defined_globals = {}
  defined_fns = {}
  declared_fns = {}

  # Pass 1: Scan each module's `attributes`, `@__static_slab`, `@llvm.used`, and `internal`/`private` symbols!
  mi = 0
  while mi < n_mods
    src = ir_modules[mi]
    src = src + "                        " if cinder_blen(src) <= 16
    src_ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
    limit = cinder_blen(src)
    attrs = {}
    ends = {}
    ren = {}
    pos = 0
    while pos < limit
      nl = ll_find_nl(src_ptr, pos, limit)
      llen = nl - pos
      llen -= 1 if llen > 0 && src.byte_at(pos + llen - 1) == 13
      b0 = llen > 0 ? src.byte_at(pos) : 0
      if llen == 0 || b0 == 59 || b0 == 33
        pos = nl + 1
        next
      line = src.slice(pos, llen).strip()
      if line.starts_with?("attributes ")
        eq_a = line.index("=")
        if eq_a != nil
          tag = line.slice(11, eq_a - 11).strip()
          if line.index("alwaysinline") != nil
            attrs[tag] = :always
          elsif line.index("noinline") != nil
            attrs[tag] = :never
        pos = nl + 1
        next
      if line.starts_with?("define ")
        # Only secondary modules rename local definitions. Remember
        # the extent of each body for the output pass over this text.
        if mi > 0
          at = ll_index_outside_quotes(line, 64, 0)
          pre = line.slice(0, at)
          if pre.index(" internal ") != nil || pre.index(" private ") != nil
            lp = ll_index_outside_quotes(line, 40, at)
            fn_nm = ll_clean_sym(line.slice(at, lp - at))
            ren[fn_nm] = "__clto.m" + mi.to_s() + "." + fn_nm
        body_end = ll_find_fn_end(src_ptr, pos, limit)
        ends[pos] = body_end
        pos = body_end
        next
      if line.starts_with?("@")
        eq = ll_index_outside_quotes(line, 61, 0)
        if eq > 0
          sym_nm = ll_clean_sym(line.slice(0, eq).strip())
          rhs = line.slice(eq + 1, cinder_blen(line) - eq - 1).strip()
          q0_i = rhs.index("\"")
          br0_i = rhs.index("\[")
          hlim = cinder_blen(rhs)
          hlim = q0_i if q0_i != nil && q0_i < hlim
          hlim = br0_i if br0_i != nil && br0_i < hlim
          rhs_hdr = rhs.slice(0, hlim)

          if sym_nm == "llvm.used" || sym_nm == "llvm.compiler.used"
            lb = ll_index_outside_quotes(rhs, 91, 0)
            lb2 = lb >= 0 ? ll_index_outside_quotes(rhs, 91, lb + 1) : -1
            rb2 = lb2 >= 0 ? ll_index_outside_quotes(rhs, 93, lb2 + 1) : -1
            if lb2 >= 0 && rb2 > lb2
              items = ll_split_top_commas(rhs.slice(lb2 + 1, rb2 - lb2 - 1))
              ii = 0
              while ii < items.size()
                at_i = ll_index_outside_quotes(items[ii], 64, 0)
                if at_i >= 0
                  unm = ll_clean_sym(items[ii].slice(at_i, cinder_blen(items[ii]) - at_i))
                  used_syms_all[unm] = true
                ii += 1
          elsif sym_nm == "__static_slab" && rhs.index("] c\"") != nil
            # Decode `@__static_slab` bytes and fuse into `merged_slab`!
            raw_line = src.slice(pos, llen)
            eq_raw = ll_index_outside_quotes(raw_line, 61, 0)
            rc_idx = raw_line.index("] c\"", eq_raw >= 0 ? eq_raw : 0)
            lb = rhs.index("\[")
            xi = rhs.index(" x ")
            n_exp = rhs.slice(lb + 1, xi - lb - 1).strip().to_i()
            tmp_b = ByteBuf.new(n_exp + 16)
            tmp_b.reserve(n_exp + 8)
            ndec = ll_decode_cbytes(tmp_b.raw_ptr(), src_ptr, pos + rc_idx + 4, pos + llen)
            tmp_b.len = ndec
            if ndec < n_exp
              tmp_b.put_zeros(n_exp - ndec)
            slots_here = n_exp / 32
            if slots_here > 1
              if merged_slab_slots == 0
                merged_slab.put_zeros(32)
                merged_slab_slots = 1
              mod_slab_delta[mi] = merged_slab_slots - 1
              payload_bytes = (slots_here - 1) * 32
              merged_slab.reserve(payload_bytes + 8)
              cinder_raw_memcpy(merged_slab.raw_ptr() + merged_slab.len, tmp_b.raw_ptr() + 32, payload_bytes)
              merged_slab.len += payload_bytes
              merged_slab_slots += (slots_here - 1)
          elsif mi > 0 && (rhs_hdr.starts_with?("private ") || rhs_hdr.starts_with?("internal "))
            if sym_nm == ".ic"
              ren[sym_nm] = ".ic.m" + mi.to_s()
            else
              ren[sym_nm] = "__clto.m" + mi.to_s() + "." + sym_nm
          # Handle multiline `[ ... \n]` globals
          if rhs.ends_with?("\[")
            end_br = pos + llen
            while end_br < limit
              nl2 = ll_find_nl(src_ptr, end_br + 1, limit)
              if nl2 > end_br + 1 && src.byte_at(end_br + 1) == 93
                nl = nl2
                break
              end_br = nl2
      pos = nl + 1
    mod_attrs_list.push(attrs)
    mod_body_ends.push(ends)
    mod_renames.push(ren)
    mi += 1

  # Pass 2: Collect top-level declarations, globals (recording private/internal candidates for `lto-dce`),
  # module asm, aliases, and normalized function definitions across all modules!
  type_lines = []
  seen_types = {}
  mod_asm_out = []
  decl_lines = []
  local_count = 0
  global_bytes = 0
  global_entries = []   # [sym_nm, is_local_bool, rendered_text]
  alias_lines = []
  fn_chunks = []        # [fn_nm, rendered_fn_text]
  sec_inits = []        # `@__clto_init_m<k>` names needing invocation from `@main`

  mi = 0
  while mi < n_mods
    src = ir_modules[mi]
    src = src + "                        " if cinder_blen(src) <= 16
    src_ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
    limit = cinder_blen(src)
    attrs = mod_attrs_list[mi]
    ends = mod_body_ends[mi]
    importing = src.starts_with?(CINDER_RT_IMPORTS)
    profiles = cfg.opt_level >= 3 ? lto_entry_profiles(src) : nil
    ren = mod_renames[mi]
    sdelta = mod_slab_delta[mi]

    pos = 0
    while pos < limit
      nl = ll_find_nl(src_ptr, pos, limit)
      llen = nl - pos
      llen -= 1 if llen > 0 && src.byte_at(pos + llen - 1) == 13
      b0 = llen > 0 ? src.byte_at(pos) : 0
      if llen == 0 || b0 == 59 || b0 == 33
        pos = nl + 1
        next
      raw_line = src.slice(pos, llen)
      line = raw_line.strip()
      if line == "" || line.starts_with?("target ") || line.starts_with?("source_filename") || line.starts_with?("attributes ")
        pos = nl + 1
        next

      if line.starts_with?("%")
        eq_t = line.index(" = type ")
        if eq_t != nil
          tnm = line.slice(0, eq_t).strip()
          if seen_types[tnm] == nil
            seen_types[tnm] = true
            type_lines.push(line)
        pos = nl + 1
        next

      if line.starts_with?("module asm ")
        mod_asm_out.push(line)
        pos = nl + 1
        next

      if line.starts_with?("declare ")
        at = ll_index_outside_quotes(line, 64, 0)
        lp = at >= 0 ? ll_index_outside_quotes(line, 40, at) : -1
        if at >= 0 && lp > at
          dnm = ll_clean_sym(line.slice(at, lp - at))
          if declared_fns[dnm] == nil
            declared_fns[dnm] = line
            decl_lines.push([dnm, line])
        pos = nl + 1
        next

      if line.starts_with?("define ")
        at = ll_index_outside_quotes(line, 64, 0)
        lp = at >= 0 ? ll_index_outside_quotes(line, 40, at) : -1
        orig_fn = ll_clean_sym(line.slice(at, lp - at))
        body_start = nl + 1
        body_end = ends[pos]
        body_end = ll_find_fn_end(src_ptr, pos, limit) if body_end == nil
        raw_body = src.slice(body_start, body_end - body_start)

        # Deduplicate secondary `@main` or duplicate Core seams (`@__w_bigint_*_src`)
        emit_this_fn = true
        cur_ren = ren
        target_fn_nm = ren[orig_fn] != nil ? ren[orig_fn] : orig_fn

        if orig_fn == "main" && defined_fns["main"] == true
          if lto_main_has_user_body?(raw_body)
            init_nm = "__clto_init_m" + mi.to_s()
            target_fn_nm = init_nm
            line = "define internal i32 @" + init_nm + "() {"
            sec_inits.push(init_nm)
          else
            emit_this_fn = false
        elsif importing && used_syms_all[target_fn_nm] != nil
          # The archive owns externally retained definitions.
          emit_this_fn = false
        elsif defined_fns[target_fn_nm] == true
          # Strong definition already emitted in an earlier LTO module (e.g. shared Core seam or weak stub)
          emit_this_fn = false

        if emit_this_fn
          defined_fns[target_fn_nm] = true
          rw_hdr = lto_rewrite_line_syms_and_slab(line, cur_ren, 0)
          force_int = do_internalize && !lto_is_runtime_callback_seam?(target_fn_nm) && used_syms_all[target_fn_nm] == nil
          rw_hdr = lto_apply_profile(rw_hdr, profiles) if profiles != nil
          norm_hdr = lto_normalize_define_hdr(rw_hdr, attrs, force_int)

          bpos = body_start
          # Only slab data, the slab initializer and CRLF normalization
          # need the line-by-line path.
          shifts = sdelta > 0 && (raw_body.index("fff9") != nil || raw_body.index("FFF9") != nil)
          if !shifts && body_end - body_start > 16 && raw_body.index("\r") == nil && raw_body.index("@w_slab_init_static(ptr @__static_slab") == nil
            body = lto_rename_body(raw_body, cur_ren)
            body += "\n" if src.byte_at(body_end - 1) != 10
            fn_chunks.push([target_fn_nm, norm_hdr + "\n" + body])
            pos = body_end
            next
          body_sb = StringBuffer((body_end - body_start) + 64)
          while bpos < body_end
            bnl = ll_find_nl(src_ptr, bpos, body_end)
            bllen = bnl - bpos
            bllen -= 1 if bllen > 0 && src.byte_at(bpos + bllen - 1) == 13
            bln = src.slice(bpos, bllen)
            bstrip = bln.strip()
            # Rewrite `@w_slab_init_static(ptr @__static_slab, i32 <N>)` for fused slab!
            if bstrip.index("@w_slab_init_static(ptr @__static_slab") != nil
              if mi == 0 && merged_slab_slots > 0
                body_sb << "  call void @w_slab_init_static(ptr @__static_slab, i32 " + merged_slab_slots.to_s() + ")\n"
              elsif mi == 0
                body_sb << bln
                body_sb << "\n"
              # Elide duplicate `w_slab_init_static` in secondary modules!
            else
              body_sb << lto_rewrite_line_syms_and_slab(bln, cur_ren, sdelta)
              body_sb << "\n"
            bpos = bnl + 1
          fn_chunks.push([target_fn_nm, norm_hdr + "\n" + body_sb.to_s()])
        pos = body_end
        next

      if line.starts_with?("@")
        eq = ll_index_outside_quotes(line, 61, 0)
        if eq > 0
          orig_sym = ll_clean_sym(line.slice(0, eq).strip())
          rhs = line.slice(eq + 1, cinder_blen(line) - eq - 1).strip()
          q0_i = rhs.index("\"")
          br0_i = rhs.index("\[")
          hlim = cinder_blen(rhs)
          hlim = q0_i if q0_i != nil && q0_i < hlim
          hlim = br0_i if br0_i != nil && br0_i < hlim
          rhs_hdr = rhs.slice(0, hlim)

          # Advance `nl` across multiline `[ ... \n]` global initializers
          full_end = pos + llen
          if rhs.ends_with?("\[")
            end_br = full_end
            while end_br < limit
              nl2 = ll_find_nl(src_ptr, end_br + 1, limit)
              if nl2 > end_br + 1 && src.byte_at(end_br + 1) == 93
                nl = nl2
                full_end = nl2
                break
              end_br = nl2
          full_glob_txt = src.slice(pos, full_end - pos)

          if orig_sym != "llvm.used" && orig_sym != "llvm.compiler.used" && orig_sym != "__static_slab"
            target_sym = ren[orig_sym] != nil ? ren[orig_sym] : orig_sym
            if rhs_hdr.index("alias ") != nil
              if defined_globals[target_sym] == nil && defined_fns[target_sym] == nil
                defined_globals[target_sym] = true
                alias_lines.push(lto_rewrite_text_syms_and_slab(full_glob_txt, ren, 0))
            elsif rhs_hdr.starts_with?("external ")
              if defined_globals[target_sym] == nil
                defined_globals[target_sym] = :ext
                global_bytes += cinder_blen(full_glob_txt) + 1
                global_entries.push([target_sym, false, full_glob_txt, true])
            else
              if defined_globals[target_sym] != :def
                defined_globals[target_sym] = :def
                is_loc_g = rhs_hdr.starts_with?("private ") || rhs_hdr.starts_with?("internal ")
                rw_glob = lto_rewrite_text_syms_and_slab(full_glob_txt, ren, sdelta)
                local_count += 1 if is_loc_g
                global_bytes += cinder_blen(rw_glob) + 1
                global_entries.push([target_sym, is_loc_g, rw_glob, false])
      pos = nl + 1
    mi += 1

  # Inject calls to secondary module initializers (`@__clto_init_m<k>`) into `@main` if any exist!
  if sec_inits.size() > 0
    fi = 0
    while fi < fn_chunks.size()
      if fn_chunks[fi][0] == "main"
        mtxt = fn_chunks[fi][1]
        inj = StringBuffer(128)
        si = 0
        while si < sec_inits.size()
          inj << "  call i32 @" + sec_inits[si] + "()\n"
          si += 1
        fz_idx = mtxt.index("call i64 @w_slab_freeze_safe()")
        if fz_idx != nil
          nl_fz = mtxt.index("\n", fz_idx)
          fn_chunks[fi][1] = mtxt.slice(0, nl_fz + 1) + inj.to_s() + mtxt.slice(nl_fz + 1, mtxt.size() - nl_fz - 1)
        else
          eb_idx = mtxt.index("\n")
          nl_eb = mtxt.index("\n", eb_idx + 1)
          fn_chunks[fi][1] = mtxt.slice(0, nl_eb + 1) + inj.to_s() + mtxt.slice(nl_eb + 1, mtxt.size() - nl_eb - 1)
        break
      fi += 1

  # Build combined function text first so `lto-dce` can check which private/internal globals are referenced!
  # In large modules, repeatedly growing a buffer sized by function
  # count copies megabytes of IR. The normalized sizes are exact here.
  fn_bytes = 0
  fi = 0
  while fi < fn_chunks.size()
    fn_bytes += cinder_blen(fn_chunks[fi][1]) + 1
    fi += 1
  fns_sb = StringBuffer(fn_bytes + 1)
  fi = 0
  while fi < fn_chunks.size()
    fns_sb << fn_chunks[fi][1]
    fns_sb << "\n"
    fi += 1
  all_fns_text = fns_sb.to_s()

  # Assemble final merged `.ll` module!
  out_sb = StringBuffer(fn_bytes + global_bytes + merged_slab.len * 3 + 4096)
  ti = 0
  while ti < type_lines.size()
    out_sb << type_lines[ti]
    out_sb << "\n"
    ti += 1
  mi = 0
  while mi < mod_asm_out.size()
    out_sb << mod_asm_out[mi]
    out_sb << "\n"
    mi += 1

  # Emit `declare` ONLY for symbols not defined in any merged LTO module!
  di = 0
  while di < decl_lines.size()
    dnm = decl_lines[di][0]
    if defined_fns[dnm] == nil && defined_globals[dnm] != :def
      out_sb << decl_lines[di][1]
      out_sb << "\n"
    di += 1

  # Emit unified `@__static_slab` if present!
  if merged_slab_slots > 0
    esc = lto_encode_llvm_cbytes(merged_slab, 0, merged_slab.len)
    out_sb << "@__static_slab = private constant \[" + merged_slab.len.to_s() + " x i8] c\"" + esc + "\", align 32\n"

  # Compute root-reachable symbols for `lto-dce` across functions, `@llvm.used`, aliases, and exported globals!
  live_sym_refs = {}
  # Only a private global can be discarded by this reachability walk.
  if do_gdce && local_count > 0
    lto_collect_sym_refs(all_fns_text, false, live_sym_refs)
    uk = used_syms_all.keys
    uki = 0
    while uki < uk.size()
      live_sym_refs[uk[uki]] = true
      uki += 1
    ai_r = 0
    while ai_r < alias_lines.size()
      lto_collect_sym_refs(alias_lines[ai_r], true, live_sym_refs)
      ai_r += 1
    gi_r = 0
    while gi_r < global_entries.size()
      ge_r = global_entries[gi_r]
      gnm_r = ge_r[0]
      if !ge_r[3] && (!ge_r[1] || gnm_r == ".ic" || gnm_r.starts_with?(".ic.m"))
        lto_collect_sym_refs(ge_r[2], true, live_sym_refs)
      gi_r += 1
    # Follow each reachable local initializer once. The live set doubles
    # as a visited set, including for cycles and reverse-ordered chains.
    locals = {}
    pending = []
    gi_p = 0
    while gi_p < global_entries.size()
      ge_p = global_entries[gi_p]
      if !ge_p[3] && ge_p[1]
        gnm_p = ge_p[0]
        locals[gnm_p] = ge_p[2]
        pending.push(gnm_p) if live_sym_refs[gnm_p] != nil
      gi_p += 1
    while pending.size() > 0
      init = locals[pending.pop()]
      next if init.index("@", 1) == nil
      refs = {}
      lto_collect_sym_refs(init, true, refs)
      names = refs.keys
      ri = 0
      while ri < names.size()
        name = names[ri]
        if live_sym_refs[name] == nil
          live_sym_refs[name] = true
          pending.push(name) if locals[name] != nil
        ri += 1

  # Emit globals (dropping `external` declarations satisfied by a merged definition, and dead local globals under `lto-dce`)
  gi = 0
  while gi < global_entries.size()
    ge = global_entries[gi]
    gnm = ge[0]
    is_loc_g = ge[1]
    gtxt = ge[2]
    is_ext_decl = ge[3]
    if is_ext_decl && defined_globals[gnm] == :def
      gi += 1
      next
    if do_gdce && is_loc_g && gnm != ".ic" && !gnm.starts_with?(".ic.m") && live_sym_refs[gnm] == nil
      gi += 1
      next
    out_sb << gtxt
    out_sb << "\n"
    gi += 1

  # Emit `@llvm.used` if non-empty
  if used_syms_all.size() > 0
    u_keys = used_syms_all.keys
    u_parts = []
    ui = 0
    while ui < u_keys.size()
      u_parts.push("ptr " + lto_format_sym_ref(u_keys[ui]))
      ui += 1
    out_sb << "@llvm.used = appending global \[" + u_parts.size().to_s() + " x ptr] \[" + u_parts.join(", ") + "]\n"

  ai = 0
  while ai < alias_lines.size()
    out_sb << alias_lines[ai]
    out_sb << "\n"
    ai += 1

  out_sb << all_fns_text
  # Metadata numbers are local to each input. Preserve the array tags
  # only if every module attaching TBAA agrees on both definitions.
  if ir_modules[0].index(LL_WARRAY_TBAA) != nil
    compatible = true
    mi = 1
    while mi < n_mods
      src = ir_modules[mi]
      if src.index("!tbaa ") != nil && src.index(LL_WARRAY_TBAA) == nil
        compatible = false
        break
      mi += 1
    out_sb << LL_WARRAY_TBAA if compatible
  # Skip the helper entirely for ordinary programs. This cheap prefilter
  # recognizes the frontend's spelling. The optimizer checks the parsed
  # call, its types and the runtime ABI before redirecting it.
  if is_exe_link && cfg.lto_enabled?() && cfg.opt_level >= 3 && merged_slab_slots > 0 && cfg.pass_enabled?("inline") && cfg.pass_enabled?("always-inline")
    if declared_fns["w_string_from_codes"] != nil && defined_fns["w_string_from_codes"] == nil && all_fns_text.index("i64 -3)") != nil
      if defined_fns["__cinder_ascii_distance"] == nil && defined_globals["__cinder_ascii_distance"] == nil && declared_fns["__cinder_ascii_distance"] == nil
        out_sb << "declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)\n" if declared_fns["llvm.memset.p0.i64"] == nil
        out_sb << cinder_ascii_distance_ir()
  out_sb.to_s()

# The native member remains the definition of every runtime export. Its
# payload is a small set of optional inlining bodies, never a replacement
# for the member. Resolve the helper names from this build's module index.
CINDER_RT_ALIAS = "__cinder_rt."
CINDER_RT_POOL = "__w_rt_bigint_cache"
CINDER_RT_MALLOC = "cvar.WRuntimeWord.malloc"
CINDER_RT_ROOTS = ["w_rt_bigint_from_u64", "w_bigint_release_extern", "w_value_free", "w_bigint_tdiv", "w_bigint_divexact",
  "w_bigint_sub_equal_top_finish_raw", "w_decimal_width_i64", "w_decimal_byte_i64", "w_bit_shl"]

# Each public root is a forwarding wrapper around a generated function.
# Follow that first edge and then only alwaysinline helpers. A private
# symbol outside this closure needs a native definition in the same object.
-> cinder_embed_runtime_imports(src, mod, writer)
  todo = []
  seen = {}
  entries = {}
  i = 0
  while i < CINDER_RT_ROOTS.size()
    # The shift body shares the recycler and lets caller constants
    # eliminate the overloaded dispatcher. Older slices may omit it.
    root_name = CINDER_RT_ROOTS[i]
    if root_name != "w_bit_shl" || mod.sym_to_id[root_name] != nil && mod.fn_span_by_sym_id[mod.sym_to_id[root_name]] != nil
      todo.push(root_name)
    i += 1
  out = StringBuffer(16384)
  out << CINDER_RT_IMPORTS
  ren = {}
  i = 0
  while i < todo.size()
    name = todo[i]
    i += 1
    return nil if todo.size() > 512
    next if seen[name] != nil || name.starts_with?("llvm.")
    seen[name] = true
    sid = mod.sym_to_id[name]
    return nil if sid == nil
    root = CINDER_RT_ROOTS.include?(name)
    idx = mod.fn_span_by_sym_id[sid]
    if idx == nil
      return nil if root
      if mod.sym_kind[sid] == LLSYM_EXT_FN
        # The one-limb miss path calls the external allocator. Preserve
        # its ABI and linkage instead of creating a private alias.
        if name == "malloc"
          sym = writer.sym_map[macho_mangle(name)]
          return nil if sym == nil || writer.sym_bind[sym] != MSYM_UNDEF
          out << "declare ptr @malloc(i64)\n"
          next
        # Module assembly kernels have a declaration and a local definition.
        ren[name] = CINDER_RT_ALIAS + name
        next
      # The runtime itself calls malloc through a word of its own, which the
      # heap guard replaces.
      if name == CINDER_RT_MALLOC
        out << "@" + name + " = external global ptr, align 8\n"
        ren[name] = CINDER_RT_ALIAS + name
        next
      # Use the archive's TLS descriptor. A second definition would give
      # allocation and release different per-thread pools.
      return nil if name != CINDER_RT_POOL || mod.sym_kind[sid] != LLSYM_TLS
      bytes = mod.local_storage_bytes[sid]
      return nil if bytes == nil || bytes <= 0 || (bytes & 7) != 0
      out << "@" + name + " = external thread_local global \[" + (bytes / 8).to_s() + " x i64\], align 8\n"
      ren[name] = CINDER_RT_ALIAS + name
      next
    span = mod.fn_spans[idx]
    hdr = lto_normalize_define_hdr(span[0], mod.attr_groups, false)
    if !root && entries[name] == nil && hdr.index("alwaysinline") == nil
      # Retain out-of-line calls through hidden aliases. Do not duplicate
      # the slow allocation paths, or expose private compiler names.
      ren[name] = CINDER_RT_ALIAS + name
      next
    return nil if hdr.index("noinline") != nil || span[2] - span[1] > 16384
    body = src.slice(span[1], span[2] - span[1])
    if hdr.index("alwaysinline") == nil
      hdr = hdr.gsub("inlinehint ", "")
      hdr = hdr.slice(0, hdr.size() - 1) + "alwaysinline {"
    if root && (name == "w_value_free" || name == "w_rt_bigint_from_u64")
      hdr = hdr.slice(0, hdr.size() - 1) + "\"cinder-runtime-integer\" {"
    out << hdr
    out << "\n"
    out << body
    out << "\n"
    refs = {}
    lto_collect_sym_refs(body, false, refs)
    names = refs.keys
    j = 0
    while j < names.size()
      entries[names[j]] = true if root
      todo.push(names[j])
      j += 1
  # Bail out if code generation discarded a required helper. A public function
  # such as w_zero_division gets an alias like the private ones.
  names = ren.keys
  i = 0
  while i < names.size()
    name = names[i]
    sym = writer.sym_map[macho_mangle(name)]
    return nil if sym == nil
    # A cold call (e.g. division by zero) can target a public runtime
    # definition. Pin the imported call to the same text via the hidden
    # alias, leaving the exported binding and the data/TLS rules intact.
    if writer.sym_bind[sym] != MSYM_LOCAL
      sid = mod.sym_to_id[name]
      return nil if writer.sym_bind[sym] != MSYM_GLOBAL || sid == nil || mod.sym_kind[sid] != LLSYM_DEF_FN || mod.fn_span_by_sym_id[sid] == nil
    section = MSEC_TEXT
    section = MSEC_TVARS if name == CINDER_RT_POOL
    section = MSEC_DATA if name == CINDER_RT_MALLOC
    return nil if writer.sym_sec[sym] != section
    i += 1
  i = 0
  while i < names.size()
    name = names[i]
    sym = writer.sym_map[macho_mangle(name)]
    writer.define_sym(ren[name], writer.sym_sec[sym], writer.sym_off[sym], MSYM_HIDDEN)
    i += 1
  writer.set_lto_ir(lto_rename_body(out.to_s(), ren))

# ---- 3. Runtime Hot-Boundary Fat-LTO Module (`cinder-rt-lto-v1`) ----
#
# `alwaysinline` LLVM IR for small runtime functions that programs call often, so that
# `--cinder --lto` and `cinder compile -flto` can inline them.

# An IR module can contain the compiler's own probes as string data. Check
# only lines with a match. LLVM escapes embedded quotes as \22, so we can
# skip a whole quoted token, including repeated matches in a large slab.
-> cinder_ll_has_code?(text, needle)
  cinder_ll_count_code(text, needle, 1) != 0

-> cinder_ll_count_code(text, needle, limit, sites = nil)
  count = 0
  found = text.index(needle)
  start = 0
  while found != nil
    nl = text.rindex("\n", found)
    start = nl + 1 if nl != nil && nl >= start
    while start < found
      b = text.byte_at(start)
      if b == 34 || b == 59
        stop = text.index(b == 34 ? "\"" : "\n", start + 1)
        return count if stop == nil
        start = stop + 1
      else
        start += 1
    if start == found
      sites.push(found) if sites != nil
      count += 1
      return count if count >= limit
      start += needle.size()
    found = text.index(needle, start)
  count

# Declarations, comments and strings do not justify opening the archive.
# The exact and truncating division dispatchers share one expansion
# budget, including when the module calls both of them.
-> cinder_needs_runtime_imports?(src, selected = nil)
  # The imported recycler can promote its TLS base for the whole caller.
  # Keep its address inside the runtime when a caller may change workers.
  return false if cinder_ll_has_code?(src, "call i64 @w_goroutine_spawn(") || cinder_ll_has_code?(src, "call i64 @w_scheduler_start(")
  count = cinder_ll_count_code(src, "call i64 @w_bigint_divexact(", 9)
  count += cinder_ll_count_code(src, "call i64 @w_bigint_tdiv(", 9 - count) if count <= 8
  if count > 8
    return false if selected == nil
    return cinder_select_divisions(src, selected)
  return true if count > 0
  cinder_ll_has_code?(src, "call i64 @w_rt_bigint_from_u64(") || cinder_ll_has_code?(src, "call void @w_bigint_release_extern(") || cinder_ll_has_code?(src, "call i64 @w_decimal_width_i64(") || cinder_ll_has_code?(src, "call i64 @w_bigint_sub_equal_top_finish_raw(")

# When there are too many dispatchers, buy only sites in callers with
# loop-carried values. A PHI is a profitability hint, never a proof.
# Cold sites continue to resolve to the archive's public symbol. Require
# ordinary external declarations and decline ambiguous module bindings.
-> cinder_select_divisions(src, selected)
  return false if src.index("__cinder_div.") != nil || src.index("@llvm.used") != nil || src.index("@llvm.compiler.used") != nil
  return false if src.index(" = phi ") == nil || src.index("module asm ") != nil
  positions = []
  cinder_ll_count_code(src, "call i64 @w_bigint_", 65536, positions)
  last = -1
  hot = false
  positions.each ->(pos)
    next if src.slice(pos + 19, 5) != "tdiv(" && src.slice(pos + 19, 9) != "divexact("
    header = src.rindex("\ndefine ", pos)
    next if header == nil
    if header != last
      last = header
      phi = src.index(" = phi ", header)
      stop = src.index("\n}", header)
      hot = phi != nil && stop != nil && phi < stop
    if hot
      selected.push(pos + 10)
      break if selected.size() == 8
  selected.size() > 0

-> cinder_split_divisions(src, payload, sites)
  ren = {}
  info = ll_scan_module_and_emit_globals(src, MachO64Writer.new(), true)
  ptr = cinder_heap_str_ptr(wvalue_bits(src) ## i64)
  ctx = LLInlineContext.new(src, ptr, info, nil)
  ["w_bigint_divexact", "w_bigint_tdiv"].each ->(name)
    return nil if info.sym_to_id[name] != nil && !lla64_runtime_import?(ctx, name)
    return nil if payload.index("@" + name + "(") == nil
    ren[name] = "__cinder_div." + name
  out = StringBuffer(src.size() + 128)
  offset = 0
  sites.each ->(pos)
    out << src.slice(offset, pos - offset)
    out << "__cinder_div."
    offset = pos
  out << src.slice(offset, src.size() - offset)
  [out.to_s(), lto_rename_body(payload, ren)]

# The compiler itself embeds this header in @__static_slab. Only a
# definition at the start of a line identifies the runtime module.
-> lto_defines_hot_allocator?(src)
  marker = "define i64 @w_bigint_alloc_hot("
  pos = src.index(marker)
  while pos != nil
    i = pos
    while i > 0 && (src.byte_at(i - 1) == 32 || src.byte_at(i - 1) == 9)
      i -= 1
    return true if i == 0 || src.byte_at(i - 1) == 10
    pos = src.index(marker, pos + 1)
  false

-> cinder_ll_needs_rt_hot_lto?(ll_text)
  return false if ll_text == nil || lto_defines_hot_allocator?(ll_text)
  return true if cinder_ll_has_code?(ll_text, "_finish_raw(") || cinder_ll_has_code?(ll_text, "@__w_band_fast(") || cinder_ll_has_code?(ll_text, "@w_fast_idx_get(")
  return true if cinder_ll_has_code?(ll_text, "@w_index_raw_i64(") || cinder_ll_has_code?(ll_text, "@w_fast_idx_set(")
  return true if cinder_ll_has_code?(ll_text, "@w_method_call_pic_")
  return true if cinder_ll_has_code?(ll_text, "@w_method_call_cached_") || cinder_ll_has_code?(ll_text, "@w_fast_sym_") || cinder_ll_has_code?(ll_text, "@w_hash_get(") || cinder_ll_has_code?(ll_text, "@w_hash_set(") || cinder_ll_has_code?(ll_text, "@w_fast_size(") || cinder_ll_has_code?(ll_text, "@w_fast_to_s(") || cinder_ll_has_code?(ll_text, "@__w_lt_fast(")
  return true if cinder_ll_has_code?(ll_text, "call i64 @w_bigint_gcd(") || cinder_ll_has_code?(ll_text, "call i64 @w_array_sort(")
  return true if cinder_ll_has_code?(ll_text, "call i64 @w_bigint_popcount(") || cinder_ll_has_code?(ll_text, "call i64 @w_bigint_hamdist(")
  return true if cinder_ll_has_code?(ll_text, "call i64 @w_bigint_perfect_square_p(") || cinder_ll_has_code?(ll_text, "call i64 @w_bigint_cmpabs(")
  return true if cinder_ll_has_code?(ll_text, "call i64 @w_bigint_bit_length(") || cinder_ll_has_code?(ll_text, "call i64 @w_bigint_tstbit(")
  return true if cinder_ll_has_code?(ll_text, "call i64 @w_bigint_scan0(") || cinder_ll_has_code?(ll_text, "call i64 @w_bigint_scan1(")
  # A standalone conversion loop may have no other native call sites.
  cinder_ll_has_code?(ll_text, "call i64 @w_to_i64(") && (cinder_ll_has_code?(ll_text, "call i64 @w_int(") || cinder_ll_has_code?(ll_text, "call i64 @w_u64(") || cinder_ll_has_code?(ll_text, "call i64 @w_rt_bigint_from_u64("))

-> cinder_runtime_hot_lto_ir(include_native_ic = true, compact_calls = false)
  sb = StringBuffer(8192)
  # 4. Direct 2-arg size-publication finishers `(i64 %v, i64 %size) -> %v`
  two_arg_finishers = [
    "sqr2", "sqr3", "sqr4", "sqr5", "sqr6", "sqr7", "sqr8",
    "mul2", "mul3", "mul4",
    "mul1_2", "mul1_3", "mul1_4", "mul1_5", "mul1_6", "mul1_7", "mul1_8"
  ]
  fi = 0
  while fi < two_arg_finishers.size()
    fnm = "w_bigint_" + two_arg_finishers[fi] + "_finish_raw"
    sb << "define i64 @" + fnm + "(i64 %v, i64 %sz) alwaysinline {\n"
    sb << "entry:\n"
    sb << "  %ptr_i = and i64 %v, 281474976710640\n"
    sb << "  %sp_i = add i64 %ptr_i, 4\n"
    sb << "  %sp = inttoptr i64 %sp_i to ptr\n"
    sb << "  %sz32 = trunc i64 %sz to i32\n"
    sb << "  store i32 %sz32, ptr %sp, align 4\n"
    sb << "  ret i64 %v\n"
    sb << "}\n\n"
    fi += 1

  # 5. Direct 1-arg top-limb normalization finishers `(i64 %v) -> %v` (`size = W - (limbs[W-1] == 0)`)
  one_arg_finishers = [
    ["mul5", 10], ["mul6", 12], ["mul7", 14], ["mul8", 16],
    ["mul12", 24], ["mul15", 30], ["mul16", 32], ["mul17", 34], ["mul21", 42], ["mul24", 48],
    ["sqr16", 32]
  ]
  oi = 0
  while oi < one_arg_finishers.size()
    fnm = "w_bigint_" + one_arg_finishers[oi][0] + "_finish_raw"
    wlen = one_arg_finishers[oi][1]
    top_byte_off = 16 + (wlen - 1) * 8
    sb << "define i64 @" + fnm + "(i64 %v) alwaysinline {\n"
    sb << "entry:\n"
    sb << "  %ptr_i = and i64 %v, 281474976710640\n"
    sb << "  %tp_i = add i64 %ptr_i, " + top_byte_off.to_s() + "\n"
    sb << "  %tp = inttoptr i64 %tp_i to ptr\n"
    sb << "  %top = load i64, ptr %tp, align 8\n"
    sb << "  %isz = icmp eq i64 %top, 0\n"
    sb << "  %dec = zext i1 %isz to i64\n"
    sb << "  %sz = sub i64 " + wlen.to_s() + ", %dec\n"
    sb << "  %sp_i = add i64 %ptr_i, 4\n"
    sb << "  %sp = inttoptr i64 %sp_i to ptr\n"
    sb << "  %sz32 = trunc i64 %sz to i32\n"
    sb << "  store i32 %sz32, ptr %sp, align 4\n"
    sb << "  ret i64 %v\n"
    sb << "}\n\n"
    oi += 1

  # 6. `mul1_<N>_finish_raw(i64 %v, i64 %carry)`: `r->limbs[N] = carry; r->size = N + (carry != 0); return v;`
  mul1_wide = [16, 24, 32, 40, 48, 64]
  mi = 0
  while mi < mul1_wide.size()
    wn = mul1_wide[mi]
    fnm = "w_bigint_mul1_" + wn.to_s() + "_finish_raw"
    c_off = 16 + wn * 8
    sb << "define i64 @" + fnm + "(i64 %v, i64 %carry) alwaysinline {\n"
    sb << "entry:\n"
    sb << "  %ptr_i = and i64 %v, 281474976710640\n"
    sb << "  %cp_i = add i64 %ptr_i, " + c_off.to_s() + "\n"
    sb << "  %cp = inttoptr i64 %cp_i to ptr\n"
    sb << "  store i64 %carry, ptr %cp, align 8\n"
    sb << "  %nz = icmp ne i64 %carry, 0\n"
    sb << "  %inc = zext i1 %nz to i64\n"
    sb << "  %sz = add i64 " + wn.to_s() + ", %inc\n"
    sb << "  %sp_i = add i64 %ptr_i, 4\n"
    sb << "  %sp = inttoptr i64 %sp_i to ptr\n"
    sb << "  %sz32 = trunc i64 %sz to i32\n"
    sb << "  store i32 %sz32, ptr %sp, align 4\n"
    sb << "  ret i64 %v\n"
    sb << "}\n\n"
    mi += 1

  # 7. Unboxed raw-i64 `<` Fixnum fast path (`w_int(%x) < %b` == `%x <s sext48(%b)` for all i64 `%x` when `%b` is Fixnum!)
  sb << "declare i64 @w_int(i64)\n"
  sb << "declare i64 @w_lt(i64, i64)\n"
  sb << "define i64 @__cinder_lt_raw_lhs(i64 %x, i64 %b) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %tb = lshr i64 %b, 48\n"
  sb << "  %ib = icmp eq i64 %tb, 65530\n"
  sb << "  br i1 %ib, label %fast, label %slow\n"
  sb << "fast:\n"
  sb << "  %sb = shl i64 %b, 16\n"
  sb << "  %pb = ashr i64 %sb, 16\n"
  sb << "  %c = icmp slt i64 %x, %pb\n"
  sb << "  %r = select i1 %c, i64 2, i64 1\n"
  sb << "  ret i64 %r\n"
  sb << "slow:\n"
  sb << "  %bx = call i64 @w_int(i64 %x)\n"
  sb << "  %sv = call i64 @w_lt(i64 %bx, i64 %b)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"

  # A non-negative Fixnum mask keeps only bits 0..46, even when the
  # raw left operand needs a BigInt. AND retains a subset of the tag
  # bits, so OR can restore the tag without another payload mask.
  raw_band = <<~LLVM
    declare i64 @w_bit_and(i64, i64)
    define i64 @__cinder_band_raw_lhs(i64 %x, i64 %b) alwaysinline {
    entry:
      %field = lshr i64 %b, 47
      %ok = icmp eq i64 %field, 131060
      br i1 %ok, label %fast, label %slow
    fast:
      %payload = and i64 %x, %b
      %result = or i64 %payload, -1688849860263936
      ret i64 %result
    slow:
      %boxed = call i64 @w_int(i64 %x)
      %fallback = call i64 @w_bit_and(i64 %boxed, i64 %b)
      ret i64 %fallback
    }

  LLVM
  sb << raw_band

  return sb.to_s() if !include_native_ic

  # Mirror WArrayMetaView, __slots_load_decoded and __slots_store_wv.
  # A store must pass the freeze check before changing any slot. Negative
  # indices, other slot encodings and non-array receivers keep the full
  # runtime dispatch and its original inline cache.
  # In integer context w_index_raw_i64 converts the result of w_hash_get.
  # Use that same lookup once and keep w_to_i64 for every non-Fixnum.
  indexed = <<~LLVM
    declare i64 @w_fast_idx_set(i64, i64, i64, ptr)
    define i64 @__cinder_loop_idx_set(i64 %recv, i64 %key, i64 %value, ptr %cache) alwaysinline {
    entry:
      %tag = lshr i64 %recv, 48
      %isarr = icmp eq i64 %tag, 65524
      %ktag = lshr i64 %key, 48
      %isint = icmp eq i64 %ktag, 65530
      %ok = and i1 %isarr, %isint
      br i1 %ok, label %bounds, label %slow
    bounds:
      %bits = and i64 %recv, 281474976710640
      %arr = inttoptr i64 %bits to ptr
      %flags = load i8, ptr %arr, align 1
      %frozen = and i8 %flags, 32
      %writable = icmp eq i8 %frozen, 0
      %np = getelementptr i8, ptr %arr, i64 8
      %len = load i32, ptr %np, align 4
      %n = zext i32 %len to i64
      %i = and i64 %key, 281474976710655
      %in = icmp ult i64 %i, %n
      %valid = and i1 %writable, %in
      br i1 %valid, label %slots, label %slow
    slots:
      %ep = getelementptr i8, ptr %arr, i64 1
      %ebits = load i8, ptr %ep, align 1
      %offp = getelementptr i8, ptr %arr, i64 4
      %start32 = load i32, ptr %offp, align 4
      %start = sext i32 %start32 to i64
      %pos = add i64 %i, %start
      %pp = getelementptr i8, ptr %arr, i64 16
      %data = load ptr, ptr %pp, align 8
      %boxed = icmp eq i8 %ebits, 65
      br i1 %boxed, label %values, label %packed
    values:
      %vp = getelementptr i64, ptr %data, i64 %pos
      store i64 %value, ptr %vp, align 8
      ret i64 %value
    packed:
      %raw = sub i64 %value, 281474976710656
      %double = icmp ule i64 %raw, -4503599627370496
      %single = icmp eq i8 %ebits, -32
      %wide = icmp eq i8 %ebits, -64
      %floats = or i1 %single, %wide
      %storefp = and i1 %double, %floats
      br i1 %storefp, label %fp, label %slow
    fp:
      br i1 %single, label %narrow, label %full
    narrow:
      %v = bitcast i64 %raw to double
      %f = fptrunc double %v to float
      %sp = getelementptr float, ptr %data, i64 %pos
      store float %f, ptr %sp, align 1
      ret i64 %value
    full:
      %dp = getelementptr i64, ptr %data, i64 %pos
      store i64 %raw, ptr %dp, align 1
      ret i64 %value
    slow:
      %other = call i64 @w_fast_idx_set(i64 %recv, i64 %key, i64 %value, ptr %cache)
      ret i64 %other
    }

    declare i64 @w_fast_idx_get(i64, i64, ptr)
    define i64 @__cinder_loop_idx_get(i64 %recv, i64 %key, ptr %cache) alwaysinline {
    entry:
      %tag = lshr i64 %recv, 48
      %isarr = icmp eq i64 %tag, 65524
      %ktag = lshr i64 %key, 48
      %isint = icmp eq i64 %ktag, 65530
      %ok = and i1 %isarr, %isint
      br i1 %ok, label %bounds, label %slow
    bounds:
      %bits = and i64 %recv, 281474976710640
      %arr = inttoptr i64 %bits to ptr
      %np = getelementptr i8, ptr %arr, i64 8
      %len = load i32, ptr %np, align 4
      %n = zext i32 %len to i64
      %i = and i64 %key, 281474976710655
      %valid = icmp ult i64 %i, %n
      br i1 %valid, label %slots, label %slow
    slots:
      %ep = getelementptr i8, ptr %arr, i64 1
      %ebits = load i8, ptr %ep, align 1
      %offp = getelementptr i8, ptr %arr, i64 4
      %start32 = load i32, ptr %offp, align 4
      %start = sext i32 %start32 to i64
      %pos = add i64 %i, %start
      %pp = getelementptr i8, ptr %arr, i64 16
      %data = load ptr, ptr %pp, align 8
      %boxed = icmp eq i8 %ebits, 65
      br i1 %boxed, label %values, label %packed
    values:
      %vp = getelementptr i64, ptr %data, i64 %pos
      %v = load i64, ptr %vp, align 8
      ret i64 %v
    packed:
      %isword = icmp eq i8 %ebits, 32
      br i1 %isword, label %words, label %checkbyte
    words:
      %wp = getelementptr i32, ptr %data, i64 %pos
      %word = load i32, ptr %wp, align 4
      %w64 = zext i32 %word to i64
      %w = or i64 %w64, -1688849860263936
      ret i64 %w
    checkbyte:
      %isbyte = icmp eq i8 %ebits, 8
      br i1 %isbyte, label %bytes, label %slow
    bytes:
      %bp = getelementptr i8, ptr %data, i64 %pos
      %byte = load i8, ptr %bp, align 1
      %b64 = zext i8 %byte to i64
      %b = or i64 %b64, -1688849860263936
      ret i64 %b
    slow:
      %other = call i64 @w_fast_idx_get(i64 %recv, i64 %key, ptr %cache)
      ret i64 %other
    }


    declare i64 @w_to_i64(i64)
    declare i64 @w_index_raw_i64(i64, i64)
    define i64 @__cinder_loop_index_i64(i64 %recv, i64 %key) alwaysinline {
    entry:
      %tag = and i64 %recv, -281474976710641
      %hash = icmp eq i64 %tag, 5
      br i1 %hash, label %lookup, label %slow
    lookup:
      %value = call i64 @w_hash_get(i64 %recv, i64 %key)
      %kind = lshr i64 %value, 48
      %fix = icmp eq i64 %kind, 65530
      br i1 %fix, label %unbox, label %convert
    unbox:
      %left = shl i64 %value, 16
      %right = ashr i64 %left, 16
      ret i64 %right
    convert:
      %raw = call i64 @w_to_i64(i64 %value)
      ret i64 %raw
    slow:
      %other = call i64 @w_index_raw_i64(i64 %recv, i64 %key)
      ret i64 %other
    }

  LLVM
  sb << indexed

  if compact_calls
    sb << "declare i64 @__rt_state_slot_addr()\n"
    sb << "declare i64 @__rt_class_table_addr()\n"

  # 8. Monomorphic Inline Cache (`w_method_call_cached_0/1/1_any/2/2_any`) & `w_fast_sym_get/set` hot paths!
  tag_mask_s = (0xFFFF_0000_0000_000F ## i64).to_s()
  sb << "declare i64 @__mcall_0_poly(i64, i64, ptr)\n"
  sb << "declare i64 @__mcall_1_poly(i64, i64, i64, ptr)\n"
  sb << "declare i64 @__mcall_2_poly(i64, i64, i64, i64, ptr)\n"
  sb << "declare i64 @__hash_probe_ptr(i64, i64)\n"
  sb << "declare i64 @__fast_sym_get_nonhash(i64, i64, ptr)\n"
  sb << "declare i64 @__fast_sym_set_slow(i64, i64, i64, ptr)\n\n"

  ic_defs = [
    ["w_method_call_cached_0", 0, "i64 %recv, i64 %name, ptr %cache", "i64 %recv", "__mcall_0_poly", "i64 %recv, i64 %name, ptr %cache"],
    ["w_method_call_cached_1", 1, "i64 %recv, i64 %name, i64 %a0, ptr %cache", "i64 %recv, i64 %a0", "__mcall_1_poly", "i64 %recv, i64 %name, i64 %a0, ptr %cache"],
    ["w_method_call_cached_1_any", 1, "i64 %recv, i64 %name, i64 %a0, ptr %cache", "i64 %recv, i64 %a0", "__mcall_1_poly", "i64 %recv, i64 %name, i64 %a0, ptr %cache"],
    ["w_method_call_cached_2", 2, "i64 %recv, i64 %name, i64 %a0, i64 %a1, ptr %cache", "i64 %recv, i64 %a0, i64 %a1", "__mcall_2_poly", "i64 %recv, i64 %name, i64 %a0, i64 %a1, ptr %cache"],
    ["w_method_call_cached_2_any", 2, "i64 %recv, i64 %name, i64 %a0, i64 %a1, ptr %cache", "i64 %recv, i64 %a0, i64 %a1", "__mcall_2_poly", "i64 %recv, i64 %name, i64 %a0, i64 %a1, ptr %cache"]
  ]
  # Mirror __ic_publish and the runtime's w_method_call_cached_*.
  # A caller may pass no cache. On a hit acquire the published key,
  # then recheck it after reading the payload in case a writer raced us.
  # ARM64 can emit these checks after register allocation. Keep the
  # original runtime entry points available for misses and tail calls.
  ici = 0
  while !compact_calls && ici < ic_defs.size()
    icd = ic_defs[ici]
    sb << "define i64 @" + icd[0] + "(" + icd[2] + ") alwaysinline {\n"
    sb << "entry:\n"
    sb << "  %m = and i64 %recv, " + tag_mask_s + "\n"
    sb << "  %isi = icmp eq i64 %m, 4\n"
    sb << "  %ge16 = icmp uge i64 %recv, 16\n"
    sb << "  %instance = and i1 %isi, %ge16\n"
    sb << "  %present = icmp ne ptr %cache, null\n"
    sb << "  %oki = and i1 %instance, %present\n"
    sb << "  br i1 %oki, label %chk, label %slow\n"
    sb << "chk:\n"
    sb << "  %opi = and i64 %recv, -16\n"
    sb << "  %op = inttoptr i64 %opi to ptr\n"
    sb << "  %cid16 = load i16, ptr %op, align 2\n"
    sb << "  %cid64 = zext i16 %cid16 to i64\n"
    sb << "  %key = or i64 %cid64, 4294967296\n"
    sb << "  %tk = load atomic i64, ptr %cache acquire, align 8\n"
    sb << "  %matched = icmp eq i64 %tk, %key\n"
    sb << "  %arp = getelementptr i8, ptr %cache, i64 8\n"
    sb << "  %ar = load atomic i32, ptr %arp acquire, align 4\n"
    sb << "  %fpp = getelementptr i8, ptr %cache, i64 16\n"
    sb << "  %fp = load atomic ptr, ptr %fpp acquire, align 8\n"
    sb << "  %again = load atomic i64, ptr %cache acquire, align 8\n"
    sb << "  %mtk = icmp eq i64 %again, %key\n"
    sb << "  %mar = icmp eq i32 %ar, " + icd[1].to_s() + "\n"
    sb << "  %fpi = ptrtoint ptr %fp to i64\n"
    sb << "  %mfp = icmp ne i64 %fpi, 0\n"
    sb << "  %stable = and i1 %matched, %mtk\n"
    sb << "  %ok1 = and i1 %stable, %mar\n"
    sb << "  %ok2 = and i1 %ok1, %mfp\n"
    sb << "  br i1 %ok2, label %hit, label %slow\n"
    sb << "hit:\n"
    sb << "  %rv = call i64 %fp(" + icd[3] + ")\n"
    sb << "  ret i64 %rv\n"
    sb << "slow:\n"
    sb << "  %sv = call i64 @" + icd[4] + "(" + icd[5] + ")\n"
    sb << "  ret i64 %sv\n"
    sb << "}\n\n"
    ici += 1

  sb << "define i64 @w_fast_sym_get(i64 %recv, i64 %sym, ptr %cache) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %m = and i64 %recv, " + tag_mask_s + "\n"
  sb << "  %ish = icmp eq i64 %m, 5\n"
  sb << "  br i1 %ish, label %hpath, label %other\n"
  sb << "hpath:\n"
  sb << "  %hpi = and i64 %recv, -16\n"
  sb << "  %hp = inttoptr i64 %hpi to ptr\n"
  sb << "  %shp = getelementptr i8, ptr %cache, i64 12\n"
  sb << "  %d32 = load i32, ptr %shp, align 4\n"
  sb << "  %up = getelementptr i8, ptr %hp, i64 12\n"
  sb << "  %u32 = load i32, ptr %up, align 4\n"
  sb << "  %inb = icmp ult i32 %d32, %u32\n"
  sb << "  br i1 %inb, label %chkk, label %probe\n"
  sb << "chkk:\n"
  sb << "  %d64 = zext i32 %d32 to i64\n"
  sb << "  %doff = shl i64 %d64, 3\n"
  sb << "  %kpp = getelementptr i8, ptr %hp, i64 16\n"
  sb << "  %kp = load ptr, ptr %kpp, align 8\n"
  sb << "  %ks = getelementptr i8, ptr %kp, i64 %doff\n"
  sb << "  %kv = load i64, ptr %ks, align 8\n"
  sb << "  %keq = icmp eq i64 %kv, %sym\n"
  sb << "  br i1 %keq, label %hit, label %probe\n"
  sb << "hit:\n"
  sb << "  %vpp = getelementptr i8, ptr %hp, i64 24\n"
  sb << "  %vp = load ptr, ptr %vpp, align 8\n"
  sb << "  %vs = getelementptr i8, ptr %vp, i64 %doff\n"
  sb << "  %vv = load i64, ptr %vs, align 8\n"
  sb << "  ret i64 %vv\n"
  sb << "probe:\n"
  sb << "  %dn = call i64 @__hash_probe_ptr(i64 %hpi, i64 %sym)\n"
  sb << "  %nf = icmp slt i64 %dn, 0\n"
  sb << "  br i1 %nf, label %ret0, label %phit\n"
  sb << "ret0:\n"
  sb << "  ret i64 0\n"
  sb << "phit:\n"
  sb << "  %dn32 = trunc i64 %dn to i32\n"
  sb << "  store i32 %dn32, ptr %shp, align 4\n"
  sb << "  %poff = shl i64 %dn, 3\n"
  sb << "  %vp2p = getelementptr i8, ptr %hp, i64 24\n"
  sb << "  %vp2 = load ptr, ptr %vp2p, align 8\n"
  sb << "  %vs2 = getelementptr i8, ptr %vp2, i64 %poff\n"
  sb << "  %vv2 = load i64, ptr %vs2, align 8\n"
  sb << "  ret i64 %vv2\n"
  sb << "other:\n"
  sb << "  %ov = call i64 @__fast_sym_get_nonhash(i64 %recv, i64 %sym, ptr %cache)\n"
  sb << "  ret i64 %ov\n"
  sb << "}\n\n"

  sb << "define i64 @w_fast_sym_set(i64 %recv, i64 %sym, i64 %val, ptr %cache) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %m = and i64 %recv, " + tag_mask_s + "\n"
  sb << "  %ish = icmp eq i64 %m, 5\n"
  sb << "  br i1 %ish, label %hpath, label %slow\n"
  sb << "hpath:\n"
  sb << "  %hpi = and i64 %recv, -16\n"
  sb << "  %hp = inttoptr i64 %hpi to ptr\n"
  sb << "  %flp = getelementptr i8, ptr %hp, i64 8\n"
  sb << "  %flw = load i32, ptr %flp, align 4\n"
  sb << "  %mut_m = and i32 %flw, 65281\n"
  sb << "  %ok_m = icmp eq i32 %mut_m, 0\n"
  sb << "  %gc_m = and i32 %flw, 1835008\n"
  sb << "  %ok_g = icmp ne i32 %gc_m, 262144\n"
  sb << "  %ok_w = and i1 %ok_m, %ok_g\n"
  sb << "  br i1 %ok_w, label %chks, label %slow\n"
  sb << "chks:\n"
  sb << "  %shp = getelementptr i8, ptr %cache, i64 12\n"
  sb << "  %d32 = load i32, ptr %shp, align 4\n"
  sb << "  %up = getelementptr i8, ptr %hp, i64 12\n"
  sb << "  %u32 = load i32, ptr %up, align 4\n"
  sb << "  %inb = icmp ult i32 %d32, %u32\n"
  sb << "  br i1 %inb, label %chkk, label %slow\n"
  sb << "chkk:\n"
  sb << "  %d64 = zext i32 %d32 to i64\n"
  sb << "  %doff = shl i64 %d64, 3\n"
  sb << "  %kpp = getelementptr i8, ptr %hp, i64 16\n"
  sb << "  %kp = load ptr, ptr %kpp, align 8\n"
  sb << "  %ks = getelementptr i8, ptr %kp, i64 %doff\n"
  sb << "  %kv = load i64, ptr %ks, align 8\n"
  sb << "  %keq = icmp eq i64 %kv, %sym\n"
  sb << "  br i1 %keq, label %hit, label %slow\n"
  sb << "hit:\n"
  sb << "  %vpp = getelementptr i8, ptr %hp, i64 24\n"
  sb << "  %vp = load ptr, ptr %vpp, align 8\n"
  sb << "  %vs = getelementptr i8, ptr %vp, i64 %doff\n"
  sb << "  store i64 %val, ptr %vs, align 8\n"
  sb << "  ret i64 %val\n"
  sb << "slow:\n"
  sb << "  %sv = call i64 @__fast_sym_set_slow(i64 %recv, i64 %sym, i64 %val, ptr %cache)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"

  # 9. `w_hash_get` & `w_hash_set` direct splitmix64 open-addressed fast paths (folds constant symbol keys at LTO!)
  sb << "declare i64 @__hash_get_slow(i64, i64)\n"
  sb << "declare i64 @__hash_set_slow(i64, i64, i64)\n"
  sb << "declare i64 @__hash_append_int(i64, i64, i64, i64)\n"
  sb << "declare i64 @__fast_size_slow(i64, ptr)\n"
  sb << "declare i64 @__fast_to_s_slow(i64, ptr)\n"
  sb << "declare i64 @w_int_to_s_fast(i64)\n\n"

  sb << "define i64 @w_hash_get(i64 %hash_val, i64 %key) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %hm = and i64 %hash_val, " + tag_mask_s + "\n"
  sb << "  %ish = icmp eq i64 %hm, 5\n"
  sb << "  br i1 %ish, label %chkkey, label %slow\n"
  sb << "chkkey:\n"
  sb << "  %hi = lshr i64 %key, 48\n"
  sb << "  %isfix = icmp eq i64 %hi, 65530\n"
  sb << "  %isstr = icmp eq i64 %hi, 65529\n"
  sb << "  %km1 = lshr i64 %key, 1\n"
  sb << "  %km = and i64 %km1, 7\n"
  sb << "  %isso = icmp ule i64 %km, 5\n"
  sb << "  %oks = and i1 %isstr, %isso\n"
  sb << "  %okk = or i1 %isfix, %oks\n"
  sb << "  br i1 %okk, label %probe, label %slow\n"
  sb << "probe:\n"
  sb << "  %s0 = lshr i64 %key, 30\n"
  sb << "  %x0 = xor i64 %key, %s0\n"
  sb << "  %x1 = mul i64 %x0, -4658895280553007687\n"
  sb << "  %s1 = lshr i64 %x1, 27\n"
  sb << "  %x2 = xor i64 %x1, %s1\n"
  sb << "  %x3 = mul i64 %x2, -7723592293110705685\n"
  sb << "  %s2 = lshr i64 %x3, 31\n"
  sb << "  %h = xor i64 %x3, %s2\n"
  sb << "  %hpi = and i64 %hash_val, -16\n"
  sb << "  %hp = inttoptr i64 %hpi to ptr\n"
  sb << "  %capp = getelementptr i8, ptr %hp, i64 4\n"
  sb << "  %cap32 = load i32, ptr %capp, align 4\n"
  sb << "  %cap64 = zext i32 %cap32 to i64\n"
  sb << "  %mask = sub i64 %cap64, 1\n"
  sb << "  %slot = and i64 %h, %mask\n"
  sb << "  %idxpp = getelementptr i8, ptr %hp, i64 32\n"
  sb << "  %idxp = load ptr, ptr %idxpp, align 8\n"
  sb << "  %soff = shl i64 %slot, 2\n"
  sb << "  %ie = getelementptr i8, ptr %idxp, i64 %soff\n"
  sb << "  %d32 = load i32, ptr %ie, align 4\n"
  sb << "  %d = sext i32 %d32 to i64\n"
  sb << "  %ge0 = icmp sge i64 %d, 0\n"
  sb << "  br i1 %ge0, label %chkk, label %chkemp\n"
  sb << "chkk:\n"
  sb << "  %doff = shl i64 %d, 3\n"
  sb << "  %kpp = getelementptr i8, ptr %hp, i64 16\n"
  sb << "  %kp = load ptr, ptr %kpp, align 8\n"
  sb << "  %ks = getelementptr i8, ptr %kp, i64 %doff\n"
  sb << "  %kv = load i64, ptr %ks, align 8\n"
  sb << "  %keq = icmp eq i64 %kv, %key\n"
  sb << "  br i1 %keq, label %hit, label %slow\n"
  sb << "hit:\n"
  sb << "  %vpp = getelementptr i8, ptr %hp, i64 24\n"
  sb << "  %vp = load ptr, ptr %vpp, align 8\n"
  sb << "  %vs = getelementptr i8, ptr %vp, i64 %doff\n"
  sb << "  %vv = load i64, ptr %vs, align 8\n"
  sb << "  ret i64 %vv\n"
  sb << "chkemp:\n"
  sb << "  %isemp = icmp eq i64 %d, -1\n"
  sb << "  br i1 %isemp, label %ret0, label %slow\n"
  sb << "ret0:\n"
  sb << "  ret i64 0\n"
  sb << "slow:\n"
  sb << "  %sv = call i64 @__hash_get_slow(i64 %hash_val, i64 %key)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"

  sb << "define i64 @w_hash_set(i64 %hash_val, i64 %key, i64 %val) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %hm = and i64 %hash_val, " + tag_mask_s + "\n"
  sb << "  %ish = icmp eq i64 %hm, 5\n"
  sb << "  br i1 %ish, label %chkmut, label %slow\n"
  sb << "chkmut:\n"
  sb << "  %hpi = and i64 %hash_val, -16\n"
  sb << "  %hp = inttoptr i64 %hpi to ptr\n"
  sb << "  %flp = getelementptr i8, ptr %hp, i64 8\n"
  sb << "  %flw = load i32, ptr %flp, align 4\n"
  sb << "  %mut_m = and i32 %flw, 65281\n"
  sb << "  %ok_m = icmp eq i32 %mut_m, 0\n"
  sb << "  %gc_m = and i32 %flw, 1835008\n"
  sb << "  %ok_g = icmp ne i32 %gc_m, 262144\n"
  sb << "  %ok_w = and i1 %ok_m, %ok_g\n"
  sb << "  br i1 %ok_w, label %chkkey, label %slow\n"
  sb << "chkkey:\n"
  sb << "  %hi = lshr i64 %key, 48\n"
  sb << "  %isfix = icmp eq i64 %hi, 65530\n"
  sb << "  %isstr = icmp eq i64 %hi, 65529\n"
  sb << "  %km1 = lshr i64 %key, 1\n"
  sb << "  %km = and i64 %km1, 7\n"
  sb << "  %isso = icmp ule i64 %km, 5\n"
  sb << "  %oks = and i1 %isstr, %isso\n"
  sb << "  %okk = or i1 %isfix, %oks\n"
  sb << "  br i1 %okk, label %probe, label %slow\n"
  sb << "probe:\n"
  sb << "  %s0 = lshr i64 %key, 30\n"
  sb << "  %x0 = xor i64 %key, %s0\n"
  sb << "  %x1 = mul i64 %x0, -4658895280553007687\n"
  sb << "  %s1 = lshr i64 %x1, 27\n"
  sb << "  %x2 = xor i64 %x1, %s1\n"
  sb << "  %x3 = mul i64 %x2, -7723592293110705685\n"
  sb << "  %s2 = lshr i64 %x3, 31\n"
  sb << "  %h = xor i64 %x3, %s2\n"
  sb << "  %capp = getelementptr i8, ptr %hp, i64 4\n"
  sb << "  %cap32 = load i32, ptr %capp, align 4\n"
  sb << "  %cap64 = zext i32 %cap32 to i64\n"
  sb << "  %mask = sub i64 %cap64, 1\n"
  sb << "  %slot = and i64 %h, %mask\n"
  sb << "  %idxpp = getelementptr i8, ptr %hp, i64 32\n"
  sb << "  %idxp = load ptr, ptr %idxpp, align 8\n"
  sb << "  %soff = shl i64 %slot, 2\n"
  sb << "  %ie = getelementptr i8, ptr %idxp, i64 %soff\n"
  sb << "  %d32 = load i32, ptr %ie, align 4\n"
  sb << "  %d = sext i32 %d32 to i64\n"
  sb << "  %ge0 = icmp sge i64 %d, 0\n"
  sb << "  br i1 %ge0, label %chkk, label %miss\n"
  sb << "chkk:\n"
  sb << "  %doff = shl i64 %d, 3\n"
  sb << "  %kpp = getelementptr i8, ptr %hp, i64 16\n"
  sb << "  %kp = load ptr, ptr %kpp, align 8\n"
  sb << "  %ks = getelementptr i8, ptr %kp, i64 %doff\n"
  sb << "  %kv = load i64, ptr %ks, align 8\n"
  sb << "  %keq = icmp eq i64 %kv, %key\n"
  sb << "  br i1 %keq, label %hit, label %miss\n"
  sb << "hit:\n"
  sb << "  %vpp = getelementptr i8, ptr %hp, i64 24\n"
  sb << "  %vp = load ptr, ptr %vpp, align 8\n"
  sb << "  %vs = getelementptr i8, ptr %vp, i64 %doff\n"
  sb << "  store i64 %val, ptr %vs, align 8\n"
  sb << "  ret i64 %val\n"
  # Only a writable immediate-integer miss reaches the append leaf.
  # Pass the SplitMix hash computed by the first probe.
  sb << "miss:\n"
  sb << "  br i1 %isfix, label %append, label %slow\n"
  sb << "append:\n"
  sb << "  %added = call i64 @__hash_append_int(i64 %hpi, i64 %key, i64 %val, i64 %h)\n"
  sb << "  %success = icmp ne i64 %added, 0\n"
  sb << "  br i1 %success, label %done, label %slow\n"
  sb << "done:\n"
  sb << "  ret i64 %val\n"
  sb << "slow:\n"
  sb << "  %sv = call i64 @__hash_set_slow(i64 %hash_val, i64 %key, i64 %val)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"

  # 10. `w_fast_size` & `w_fast_to_s` inline fast paths for String / Array / Hash / Fixnum!
  str_mask_s = (0xFFFF_0000_0000_0001 ## i64).to_s()
  str_tag_s  = (0xFFF9_0000_0000_0000 ## i64).to_s()
  fix_tag_s  = (0xFFFA_0000_0000_0000 ## i64).to_s()
  cinder_emit_fast_size(sb, str_mask_s, str_tag_s, fix_tag_s, tag_mask_s) if !compact_calls

  if compact_calls
    sb << cinder_decimal_size_ir()
    sb << "\n"
    sb << "define i64 @__cinder_fast_to_s(i64 %recv, ptr %cache) alwaysinline {\n"
  else
    sb << "define i64 @w_fast_to_s(i64 %recv, ptr %cache) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %hi = lshr i64 %recv, 48\n"
  sb << "  %isfix = icmp eq i64 %hi, 65530\n"
  sb << "  br i1 %isfix, label %fixp, label %chkstr\n"
  sb << "fixp:\n"
  sb << "  %sh = shl i64 %recv, 16\n"
  sb << "  %iv = ashr i64 %sh, 16\n"
  sb << "  %ts = call i64 @w_int_to_s_fast(i64 %iv)\n"
  sb << "  ret i64 %ts\n"
  sb << "chkstr:\n"
  sb << "  %sm0 = and i64 %recv, " + str_mask_s + "\n"
  sb << "  %isstr = icmp eq i64 %sm0, " + str_tag_s + "\n"
  sb << "  br i1 %isstr, label %retself, label %slow\n"
  sb << "retself:\n"
  sb << "  ret i64 %recv\n"
  sb << "slow:\n"
  sb << "  %sv = call i64 @__fast_to_s_slow(i64 %recv, ptr %cache)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"

  # 11. `w_value_free` & `w_array_new_uninit_sized` inline fast paths (GC-managed array skip & const-sized nursery alloc!)
  sb << "declare void @__w_value_free_slow(i64)\n"
  sb << "declare i64 @w_gc_alloc_fresh_wval_array(i64)\n"
  sb << "declare i64 @__arr_alloc_uninit_sized_slow(i64, i64)\n\n"

  sb << "define void @w_value_free(i64 %v) alwaysinline \"cinder-runtime-integer\" {\n"
  sb << "entry:\n"
  sb << "  %hi = lshr i64 %v, 48\n"
  sb << "  %isarr = icmp eq i64 %hi, 65524\n"
  sb << "  br i1 %isarr, label %arrp, label %chkimm\n"
  sb << "arrp:\n"
  sb << "  %api = and i64 %v, 281474976710655\n"
  sb << "  %ap = inttoptr i64 %api to ptr\n"
  sb << "  %hdr = load i32, ptr %ap, align 4\n"
  sb << "  %gf = and i32 %hdr, 16777216\n"
  sb << "  %isgc = icmp ne i32 %gf, 0\n"
  sb << "  br i1 %isgc, label %done, label %slow\n"
  sb << "chkimm:\n"
  sb << "  %isfix = icmp eq i64 %hi, 65530\n"
  sb << "  %islow = icmp ule i64 %v, 2\n"
  sb << "  %noop = or i1 %isfix, %islow\n"
  sb << "  br i1 %noop, label %done, label %slow\n"
  sb << "done:\n"
  sb << "  ret void\n"
  sb << "slow:\n"
  sb << "  call void @__w_value_free_slow(i64 %v)\n"
  sb << "  ret void\n"
  sb << "}\n\n"

  sb << "define i64 @w_array_new_uninit_sized(i64 %ebits, i64 %n) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %is65 = icmp eq i64 %ebits, 65\n"
  sb << "  %nm1 = sub i64 %n, 1\n"
  sb << "  %in16 = icmp ult i64 %nm1, 16\n"
  sb << "  %ok = and i1 %is65, %in16\n"
  sb << "  br i1 %ok, label %fast, label %slow\n"
  sb << "fast:\n"
  sb << "  %rv = call i64 @w_gc_alloc_fresh_wval_array(i64 %n)\n"
  sb << "  %nz = icmp ne i64 %rv, 0\n"
  sb << "  br i1 %nz, label %done, label %slow\n"
  sb << "done:\n"
  sb << "  ret i64 %rv\n"
  sb << "slow:\n"
  sb << "  %sv = call i64 @__arr_alloc_uninit_sized_slow(i64 %ebits, i64 %n)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"

  sb.to_s()

# A positive k-bit integer is in [2^(k-1), 2^k). Enclose log10(2)
# between 1292913986 / 2^32 and 1292913987 / 2^32. If the floors
# agree, every value in that interval has exactly the same number of
# digits. Lengths are capped so both products fit in a signed i64.
# Keep actual formatting at decimal boundaries and on other tags.
-> cinder_decimal_size_ir()
  ir = <<~LLVM
    declare i64 @w_fast_to_s(i64, ptr)
    declare i64 @w_fast_size(i64, ptr)
    declare i64 @llvm.ctlz.i64(i64, i1)
    define i64 @__cinder_decimal_size(i64 %v, ptr %str_ic, ptr %size_ic) alwaysinline {
    entry:
      %tag = lshr i64 %v, 47
      %positive = icmp eq i64 %tag, 131062
      %raw = and i64 %v, 140737488355327
      %low = and i64 %raw, 7
      %aligned = icmp eq i64 %low, 0
      %nonzero = icmp ne i64 %raw, 0
      %ok = and i1 %positive, %aligned
      %valid = and i1 %ok, %nonzero
      br i1 %valid, label %limbs, label %slow
    limbs:
      %p = inttoptr i64 %raw to ptr
      %np = getelementptr i8, ptr %p, i64 4
      %len = load i32, ptr %np, align 4
      %n = zext i32 %len to i64
      %last = sub i64 %n, 1
      %fits = icmp ult i64 %last, 67108864
      br i1 %fits, label %bits, label %slow
    bits:
      %base = getelementptr i8, ptr %p, i64 16
      %top = getelementptr i64, ptr %base, i64 %last
      %limb = load i64, ptr %top, align 8
      %norm = icmp ne i64 %limb, 0
      %zeros = call i64 @llvm.ctlz.i64(i64 %limb, i1 false)
      %width = shl i64 %n, 6
      %k = sub i64 %width, %zeros
      %km1 = sub i64 %k, 1
      %lo = mul i64 %km1, 1292913986
      %hi = mul i64 %k, 1292913987
      %a = lshr i64 %lo, 32
      %b = lshr i64 %hi, 32
      %same = icmp eq i64 %a, %b
      %exact = and i1 %norm, %same
      br i1 %exact, label %digits, label %slow
    digits:
      %count = add i64 %a, 1
      %result = or i64 %count, -1688849860263936
      ret i64 %result
    slow:
      %str = call i64 @w_fast_to_s(i64 %v, ptr %str_ic)
      %size = call i64 @w_fast_size(i64 %str, ptr %size_ic)
      ret i64 %size
    }
  LLVM
  ir

-> cinder_emit_fast_size(sb, str_mask_s, str_tag_s, fix_tag_s, tag_mask_s)
  str_ptr_mask = (0x0000_FFFF_FFFF_FFF0 ## i64).to_s()

  sb << "define i64 @w_fast_size(i64 %recv, ptr %cache) alwaysinline {\n"
  sb << "entry:\n"
  sb << "  %sm0 = and i64 %recv, " + str_mask_s + "\n"
  sb << "  %isstr = icmp eq i64 %sm0, " + str_tag_s + "\n"
  sb << "  br i1 %isstr, label %strp, label %chkarr\n"
  sb << "strp:\n"
  sb << "  %m1 = lshr i64 %recv, 1\n"
  sb << "  %mode = and i64 %m1, 7\n"
  sb << "  %isso = icmp ule i64 %mode, 5\n"
  sb << "  br i1 %isso, label %retsso, label %chkheap\n"
  sb << "retsso:\n"
  sb << "  %bs = or i64 %mode, " + fix_tag_s + "\n"
  sb << "  ret i64 %bs\n"
  sb << "chkheap:\n"
  sb << "  %ishs = icmp eq i64 %mode, 7\n"
  sb << "  br i1 %ishs, label %heaps, label %chkslab\n"
  sb << "heaps:\n"
  sb << "  %wsi = and i64 %recv, " + str_ptr_mask + "\n"
  sb << "  %ws = inttoptr i64 %wsi to ptr\n"
  sb << "  %lp = getelementptr i8, ptr %ws, i64 8\n"
  sb << "  %lf = load i32, ptr %lp, align 4\n"
  sb << "  %l32 = and i32 %lf, 2147483647\n"
  sb << "  %l64 = zext i32 %l32 to i64\n"
  sb << "  %bh = or i64 %l64, " + fix_tag_s + "\n"
  sb << "  ret i64 %bh\n"
  sb << "chkslab:\n"
  sb << "  %sc1 = lshr i64 %recv, 28\n"
  sb << "  %sc = and i64 %sc1, 63\n"
  sb << "  %scnz = icmp ne i64 %sc, 0\n"
  sb << "  br i1 %scnz, label %retslab, label %slow\n"
  sb << "retslab:\n"
  sb << "  %bsl = or i64 %sc, " + fix_tag_s + "\n"
  sb << "  ret i64 %bsl\n"
  sb << "chkarr:\n"
  sb << "  %hi = lshr i64 %recv, 48\n"
  sb << "  %isarr = icmp eq i64 %hi, 65524\n"
  sb << "  br i1 %isarr, label %arrp, label %chkh\n"
  sb << "arrp:\n"
  sb << "  %api = and i64 %recv, 281474976710640\n"
  sb << "  %ap = inttoptr i64 %api to ptr\n"
  sb << "  %azp = getelementptr i8, ptr %ap, i64 8\n"
  sb << "  %az32 = load i32, ptr %azp, align 4\n"
  sb << "  %az64 = zext i32 %az32 to i64\n"
  sb << "  %ba = or i64 %az64, " + fix_tag_s + "\n"
  sb << "  ret i64 %ba\n"
  sb << "chkh:\n"
  sb << "  %hm = and i64 %recv, " + tag_mask_s + "\n"
  sb << "  %ish = icmp eq i64 %hm, 5\n"
  sb << "  br i1 %ish, label %hp_ok, label %slow\n"
  sb << "hp_ok:\n"
  sb << "  %hpi = and i64 %recv, -16\n"
  sb << "  %hp = inttoptr i64 %hpi to ptr\n"
  sb << "  %hc32 = load i32, ptr %hp, align 4\n"
  sb << "  %hc64 = zext i32 %hc32 to i64\n"
  sb << "  %bha = or i64 %hc64, " + fix_tag_s + "\n"
  sb << "  ret i64 %bha\n"
  sb << "slow:\n"
  sb << "  %sv = call i64 @__fast_size_slow(i64 %recv, ptr %cache)\n"
  sb << "  ret i64 %sv\n"
  sb << "}\n\n"
  nil
