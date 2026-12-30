# cinder/elf64 — Pure-Tungsten 64-bit ELF relocatable object (.o) writer (x86_64 & AArch64).
#
# Emits standards-compliant 64-bit little-endian `ET_REL` ELF objects directly from ByteBufs:
#   - `.text` (`SHT_PROGBITS`, `SHF_ALLOC | SHF_EXECINSTR`)
#   - `.rodata` (`SHT_PROGBITS`, `SHF_ALLOC`)
#   - `.data` (`SHT_PROGBITS`, `SHF_ALLOC | SHF_WRITE`)
#   - `.bss` (`SHT_NOBITS`, `SHF_ALLOC | SHF_WRITE`)
#   - `.tbss` (`SHT_NOBITS`, `SHF_ALLOC | SHF_WRITE | SHF_TLS`)
#   - `.note.GNU-stack` (`SHT_PROGBITS`, non-executable stack marker)
#   - `.symtab` (locals strictly before `sh_info` globals, `STV_HIDDEN` support)
#   - `.strtab`, `.shstrtab`, and `.rela.text` / `.rela.rodata` / `.rela.data` (`Elf64_Rela`).

use ./buf
use ./a64
use ./x64

ELF_EM_X86_64  = 62
ELF_EM_AARCH64 = 183

ESEC_UNDEF  = 0
ESEC_TEXT   = 1
ESEC_RODATA = 2
ESEC_DATA   = 3
ESEC_BSS    = 4
ESEC_TBSS   = 5

ESYM_LOCAL  = 0
ESYM_GLOBAL = 1
ESYM_HIDDEN = 2
ESYM_UNDEF  = 3
ESYM_WEAK   = 4

ESTT_NOTYPE = 0
ESTT_OBJECT = 1
ESTT_FUNC   = 2
ESTT_TLS    = 6

# ELF64 AArch64 relocation types (when emitting ELF64 for Linux ARM64!)
ELF_R_AARCH64_ABS64               = 257
ELF_R_AARCH64_ADR_PREL_PG_HI21    = 275
ELF_R_AARCH64_ADD_ABS_LO12_NC     = 277
ELF_R_AARCH64_CALL26              = 283
ELF_R_AARCH64_ADR_GOT_PAGE        = 311
ELF_R_AARCH64_LD64_GOT_LO12_NC    = 312
ELF_R_AARCH64_TLSLE_HI12          = 549
ELF_R_AARCH64_TLSLE_LO12          = 551

-> elf_align_up(val, pow2)
  (val + (pow2 - 1)) & (0 - pow2)

+ Elf64Writer
  rw :machine, :text, :rodata, :data, :lto_payload
  rw :bss_size, :tbss_size
  rw :sym_names, :sym_bind, :sym_type, :sym_sec, :sym_off, :sym_size, :sym_map
  rw :text_rel_off, :text_rel_sym, :text_rel_kind, :text_rel_add
  rw :ro_rel_off, :ro_rel_sym, :ro_rel_add
  rw :data_rel_off, :data_rel_sym, :data_rel_add
  rw :sites   # calls with a source position (see `ll_sites.w`)

  -> new(@machine = 62)
    @text = ByteBuf.new(65536)
    @rodata = ByteBuf.new(65536)
    @data = ByteBuf.new(4096)
    @lto_payload = ByteBuf.new(0)
    @bss_size = 0
    @tbss_size = 0

    @sym_names = []
    @sym_bind = []
    @sym_type = []
    @sym_sec = []
    @sym_off = []
    @sym_size = []
    @sym_map = {}

    @text_rel_off = []
    @text_rel_sym = []
    @text_rel_kind = []
    @text_rel_add = []

    @ro_rel_off = []
    @ro_rel_sym = []
    @ro_rel_add = []

    @data_rel_off = []
    @data_rel_sym = []
    @data_rel_add = []
    @sites = []

  -> ensure_sym(name)
    idx = @sym_map[name]
    return idx if idx != nil
    idx = @sym_names.size()
    @sym_names.push(name)
    @sym_bind.push(ESYM_UNDEF)
    @sym_type.push(ESTT_NOTYPE)
    @sym_sec.push(ESEC_UNDEF)
    @sym_off.push(0)
    @sym_size.push(0)
    @sym_map[name] = idx
    idx

  -> define_sym(name, sec_id, off, size = 0, binding = ESYM_LOCAL, st_type = ESTT_OBJECT)
    idx = ensure_sym(name)
    @sym_bind[idx] = binding
    @sym_type[idx] = st_type
    @sym_sec[idx] = sec_id
    @sym_off[idx] = off
    @sym_size[idx] = size
    idx

  -> alloc_bss(name, size, align_pow2 = 8, binding = ESYM_LOCAL)
    @bss_size = elf_align_up(@bss_size, align_pow2)
    off = @bss_size
    sz = size > 0 ? size : 1
    @bss_size += sz
    define_sym(name, ESEC_BSS, off, sz, binding, ESTT_OBJECT)
    off

  -> alloc_tls_bss(name, size, align_pow2 = 8, binding = ESYM_LOCAL)
    @tbss_size = elf_align_up(@tbss_size, align_pow2)
    off = @tbss_size
    sz = size > 0 ? size : 1
    @tbss_size += sz
    define_sym(name, ESEC_TBSS, off, sz, binding, ESTT_TLS)
    off

  -> add_text_reloc(off, sym, kind, addend = 0)
    ensure_sym(sym)
    # Undefined TLS symbols also require STT_TLS on the referencing side.
    if (@machine == ELF_EM_X86_64 && kind == CREL_X64_TPOFF32) || (@machine == ELF_EM_AARCH64 && (kind == CREL_A64_TLSLE_HI12 || kind == CREL_A64_TLSLE_LO12))
      idx = @sym_map[sym]
      @sym_type[idx] = ESTT_TLS if @sym_type[idx] == ESTT_NOTYPE
    @text_rel_off.push(off)
    @text_rel_sym.push(sym)
    @text_rel_kind.push(kind)
    @text_rel_add.push(addend)
    nil

  -> add_const_ptr_reloc(off, sym, addend = 0)
    ensure_sym(sym)
    @ro_rel_off.push(off)
    @ro_rel_sym.push(sym)
    @ro_rel_add.push(addend)
    nil

  -> add_data_ptr_reloc(off, sym, addend = 0)
    ensure_sym(sym)
    @data_rel_off.push(off)
    @data_rel_sym.push(sym)
    @data_rel_add.push(addend)
    nil

  -> map_text_rel_type(kind)
    if @machine == ELF_EM_X86_64
      return kind
    return ELF_R_AARCH64_CALL26           if kind == CREL_A64_BRANCH26
    return ELF_R_AARCH64_ADR_PREL_PG_HI21 if kind == CREL_A64_PAGE21
    return ELF_R_AARCH64_ADD_ABS_LO12_NC  if kind == CREL_A64_PAGEOFF12
    return ELF_R_AARCH64_ADR_GOT_PAGE     if kind == CREL_A64_GOT_PAGE21
    return ELF_R_AARCH64_LD64_GOT_LO12_NC if kind == CREL_A64_GOT_PAGEOFF12
    return ELF_R_AARCH64_TLSLE_HI12       if kind == CREL_A64_TLSLE_HI12
    return ELF_R_AARCH64_TLSLE_LO12       if kind == CREL_A64_TLSLE_LO12
    ELF_R_AARCH64_ABS64

  -> emit_shdr(out, sh_name, sh_type, sh_flags, sh_addr, sh_offset, sh_size, sh_link, sh_info, sh_addralign, sh_entsize)
    out.put_u32_le(sh_name)
    out.put_u32_le(sh_type)
    out.put_u64_le(sh_flags)
    out.put_u64_le(sh_addr)
    out.put_u64_le(sh_offset)
    out.put_u64_le(sh_size)
    out.put_u32_le(sh_link)
    out.put_u32_le(sh_info)
    out.put_u64_le(sh_addralign)
    out.put_u64_le(sh_entsize)
    nil

  -> set_lto_ir(ir_str)
    return nil if ir_str == nil
    ir_len = cinder_blen(ir_str)
    @lto_payload = ByteBuf.new(ir_len + 24)
    @lto_payload.put_ascii("CNDRLTO1")
    @lto_payload.put_u32_le(0)
    @lto_payload.put_u32_le(ir_len)
    @lto_payload.put_ascii(ir_str)
    @lto_payload.align_to(8, 0)
    nil

  -> build_bytes
    @text.align_to(16, 0x90)
    @rodata.align_to(32, 0)
    @data.align_to(16, 0)
    @bss_size = elf_align_up(@bss_size, 16)
    @tbss_size = elf_align_up(@tbss_size, 16)

    # Fixed ELF section indices:
    #   0: "" (SHT_NULL)
    #   1: .text
    #   2: .rodata
    #   3: .data
    #   4: .bss
    #   5: .tbss
    #   6: .note.GNU-stack
    #   7: .symtab
    #   8: .strtab
    #   9: .shstrtab
    #  10: .rela.text
    #  11: .rela.rodata
    #  12: .rela.data

    # Partition symbols: Entry 0 = NULL local symbol, then all MSYM_LOCAL, then globals/undefs!
    locals = []
    globals = []
    ns = @sym_names.size()
    i = 0
    while i < ns
      b = @sym_bind[i]
      if @sym_sec[i] != ESEC_UNDEF && b == ESYM_LOCAL
        locals.push(i)
      else
        globals.push(i)
      i += 1

    strtab = ByteBuf.new(ns * 24 + 16)
    strtab.put_u8(0)
    symtab = ByteBuf.new((1 + ns) * 24 + 16)

    # Symbol 0: STN_UNDEF (24 zero bytes)
    symtab.put_zeros(24)

    final_idx = {}
    cur_sym_idx = 1

    li = 0
    while li < locals.size()
      orig = locals[li]
      nm = @sym_names[orig]
      final_idx[nm] = cur_sym_idx
      cur_sym_idx += 1
      strx = strtab.put_cstr(nm)
      st_info = @sym_type[orig] & 0xF   # STB_LOCAL = 0
      symtab.put_u32_le(strx)
      symtab.put_u8(st_info)
      symtab.put_u8(0)
      symtab.put_u16_le(@sym_sec[orig])
      symtab.put_u64_le(@sym_off[orig])
      symtab.put_u64_le(@sym_size[orig])
      li += 1

    first_global_sym = cur_sym_idx

    gi = 0
    while gi < globals.size()
      orig = globals[gi]
      nm = @sym_names[orig]
      final_idx[nm] = cur_sym_idx
      cur_sym_idx += 1
      strx = strtab.put_cstr(nm)
      b = @sym_bind[orig]
      stb = b == ESYM_WEAK ? 2 : 1                   # STB_WEAK = 2, STB_GLOBAL = 1
      st_info = (stb << 4) | (@sym_type[orig] & 0xF)
      st_other = (b == ESYM_HIDDEN) ? 2 : 0          # STV_HIDDEN = 2
      shndx = (b == ESYM_UNDEF || @sym_sec[orig] == ESEC_UNDEF) ? 0 : @sym_sec[orig]
      sval = shndx == 0 ? 0 : @sym_off[orig]
      symtab.put_u32_le(strx)
      symtab.put_u8(st_info)
      symtab.put_u8(st_other)
      symtab.put_u16_le(shndx)
      symtab.put_u64_le(sval)
      symtab.put_u64_le(@sym_size[orig])
      gi += 1

    strtab.align_to(8, 0)

    # Encode .rela.text, .rela.rodata, .rela.data (each entry = 24 bytes: r_offset, r_info, r_addend)
    abs64_type = @machine == ELF_EM_X86_64 ? CREL_X64_64 : ELF_R_AARCH64_ABS64

    rela_text = ByteBuf.new(@text_rel_off.size() * 24 + 16)
    ri = 0
    while ri < @text_rel_off.size()
      sidx = final_idx[@text_rel_sym[ri]]
      rtype = map_text_rel_type(@text_rel_kind[ri])
      rela_text.put_u64_le(@text_rel_off[ri])
      rela_text.put_u64_le((sidx << 32) | (rtype & 0xFFFFFFFF))
      rela_text.put_u64_le(@text_rel_add[ri])
      ri += 1

    rela_ro = ByteBuf.new(@ro_rel_off.size() * 24 + 16)
    ri = 0
    while ri < @ro_rel_off.size()
      sidx = final_idx[@ro_rel_sym[ri]]
      rela_ro.put_u64_le(@ro_rel_off[ri])
      rela_ro.put_u64_le((sidx << 32) | abs64_type)
      rela_ro.put_u64_le(@ro_rel_add[ri])
      ri += 1

    rela_data = ByteBuf.new(@data_rel_off.size() * 24 + 16)
    ri = 0
    while ri < @data_rel_off.size()
      sidx = final_idx[@data_rel_sym[ri]]
      rela_data.put_u64_le(@data_rel_off[ri])
      rela_data.put_u64_le((sidx << 32) | abs64_type)
      rela_data.put_u64_le(@data_rel_add[ri])
      ri += 1

    has_lto = @lto_payload.len > 0

    # Section header string table (.shstrtab)
    shstr = ByteBuf.new(256)
    shstr.put_u8(0)
    nm_text      = shstr.put_cstr(".text")
    nm_rodata    = shstr.put_cstr(".rodata")
    nm_data      = shstr.put_cstr(".data")
    nm_bss       = shstr.put_cstr(".bss")
    nm_tbss      = shstr.put_cstr(".tbss")
    nm_gnustack  = shstr.put_cstr(".note.GNU-stack")
    nm_symtab    = shstr.put_cstr(".symtab")
    nm_strtab    = shstr.put_cstr(".strtab")
    nm_shstrtab  = shstr.put_cstr(".shstrtab")
    nm_rela_text = shstr.put_cstr(".rela.text")
    nm_rela_ro   = shstr.put_cstr(".rela.rodata")
    nm_rela_data = shstr.put_cstr(".rela.data")
    nm_lto       = has_lto ? shstr.put_cstr(".cinder.lto") : 0
    shstr.align_to(8, 0)

    # Assemble ELF64 file: 64-byte Elf64_Ehdr -> sections -> (13 or 14) * 64-byte Elf64_Shdr
    out = ByteBuf.new(64 + @text.len + @rodata.len + @data.len + @lto_payload.len + symtab.len + strtab.len + rela_text.len + rela_ro.len + rela_data.len + 1024)

    # Elf64_Ehdr (64 bytes; patch e_shoff at offset 40 once sections are written)
    out.put_u8(0x7F); out.put_u8(0x45); out.put_u8(0x4C); out.put_u8(0x46)
    out.put_u8(2)     # ELFCLASS64
    out.put_u8(1)     # ELFDATA2LSB
    out.put_u8(1)     # EV_CURRENT
    out.put_u8(0)     # ELFOSABI_NONE
    out.put_zeros(8)
    out.put_u16_le(1) # ET_REL
    out.put_u16_le(@machine)
    out.put_u32_le(1) # EV_CURRENT
    out.put_u64_le(0) # e_entry
    out.put_u64_le(0) # e_phoff
    out.put_u64_le(0) # e_shoff (patched below at byte 40)
    out.put_u32_le(0) # e_flags
    out.put_u16_le(64) # e_ehsize
    out.put_u16_le(0)  # e_phentsize
    out.put_u16_le(0)  # e_phnum
    out.put_u16_le(64) # e_shentsize
    out.put_u16_le(has_lto ? 14 : 13) # e_shnum
    out.put_u16_le(9)  # e_shstrndx = 9

    out.align_to(64, 0)
    off_text = out.len
    out.put_buf(@text)

    out.align_to(32, 0)
    off_rodata = out.len
    out.put_buf(@rodata)

    out.align_to(16, 0)
    off_data = out.len
    out.put_buf(@data)

    off_bss = out.len
    off_tbss = out.len
    off_gnustack = out.len

    out.align_to(8, 0)
    off_symtab = out.len
    out.put_buf(symtab)

    off_strtab = out.len
    out.put_buf(strtab)

    off_shstrtab = out.len
    out.put_buf(shstr)

    out.align_to(8, 0)
    off_rela_text = out.len
    out.put_buf(rela_text)

    off_rela_ro = out.len
    out.put_buf(rela_ro)

    off_rela_data = out.len
    out.put_buf(rela_data)

    off_lto = 0
    if has_lto
      out.align_to(8, 0)
      off_lto = out.len
      out.put_buf(@lto_payload)

    out.align_to(8, 0)
    shoff = out.len
    out.patch_u64_le(40, shoff)

    # Emit all 13 (or 14 with .cinder.lto) Elf64_Shdr entries (64 bytes each):
    # SHT_NULL=0, SHT_PROGBITS=1, SHT_SYMTAB=2, SHT_STRTAB=3, SHT_RELA=4, SHT_NOBITS=8
    # SHF_WRITE=0x1, SHF_ALLOC=0x2, SHF_EXECINSTR=0x4, SHF_INFO_LINK=0x40, SHF_TLS=0x400
    emit_shdr(out, 0,            0, 0,       0, 0,             0,              0, 0,                0,  0)
    emit_shdr(out, nm_text,      1, 0x6,     0, off_text,      @text.len,      0, 0,                64, 0)
    emit_shdr(out, nm_rodata,    1, 0x2,     0, off_rodata,    @rodata.len,    0, 0,                32, 0)
    emit_shdr(out, nm_data,      1, 0x3,     0, off_data,      @data.len,      0, 0,                16, 0)
    emit_shdr(out, nm_bss,       8, 0x3,     0, off_bss,       @bss_size,      0, 0,                16, 0)
    emit_shdr(out, nm_tbss,      8, 0x403,   0, off_tbss,      @tbss_size,     0, 0,                16, 0)
    emit_shdr(out, nm_gnustack,  1, 0x0,     0, off_gnustack,  0,              0, 0,                1,  0)
    emit_shdr(out, nm_symtab,    2, 0x0,     0, off_symtab,    symtab.len,     8, first_global_sym, 8,  24)
    emit_shdr(out, nm_strtab,    3, 0x0,     0, off_strtab,    strtab.len,     0, 0,                1,  0)
    emit_shdr(out, nm_shstrtab,  3, 0x0,     0, off_shstrtab,  shstr.len,      0, 0,                1,  0)
    emit_shdr(out, nm_rela_text, 4, 0x40,    0, off_rela_text, rela_text.len,  7, 1,                8,  24)
    emit_shdr(out, nm_rela_ro,   4, 0x40,    0, off_rela_ro,   rela_ro.len,    7, 2,                8,  24)
    emit_shdr(out, nm_rela_data, 4, 0x40,    0, off_rela_data, rela_data.len,  7, 3,                8,  24)
    if has_lto
      emit_shdr(out, nm_lto,     1, 0x0,     0, off_lto,       @lto_payload.len, 0, 0,              8,  0)

    out

  -> write_file(path)
    build_bytes().write_file(path)

# ==============================================================================
# Direct Linux ELF64 (`x86_64` & `aarch64`) `ET_DYN` PIE Dynamic Executable Linker
# ==============================================================================
#
# Links one or more ELF64 `ET_REL` `.o` objects (in-memory `ByteBuf` or `.o` files) and
# GNU/BSD `!<arch>\n` `.a` static archives directly into a runnable Linux `ET_DYN` PIE
# dynamic executable — ZERO `ld`, `ld.lld`, `clang`, `gcc`, `Scrt1.o`, `crti.o`, or `crtn.o`!
#
# Emits:
#   - `PT_PHDR`, `PT_INTERP` (`/lib64/ld-linux-x86-64.so.2` or `/lib/ld-linux-aarch64.so.1`),
#     `PT_LOAD` (RX), `PT_LOAD` (RW, `vaddr = foff + 0x10000` for 4K/16K/64K page compatibility!),
#     `PT_DYNAMIC`, optional `PT_TLS`, and `PT_GNU_STACK`.
#   - Synthesized PIE `_start` entry stub calling `__libc_start_main(main, argc, argv, ...)`.
#   - `.interp`, `.dynsym`, `.dynstr`, `.hash` (SysV), `.gnu.version`, `.gnu.version_r`,
#     `.rela.dyn`, `.rela.plt`, `.plt`,
#     `.text`, `.rodata`, `.tdata`, `.init_array`, `.dynamic`, `.got`, `.data`, `.bss`, `.shstrtab`.

ELF_EXEC_RW_SKEW = 0x10000

EEXEC_SKIP       = 0
EEXEC_TEXT       = 1
EEXEC_RODATA     = 2
EEXEC_DATA       = 3
EEXEC_BSS        = 4
EEXEC_TDATA      = 5
EEXEC_TBSS       = 6
EEXEC_INIT_ARRAY = 7

# Dynamic relocation constants
ELF_R_X86_64_GLOB_DAT      = 6
ELF_R_X86_64_JUMP_SLOT     = 7
ELF_R_X86_64_RELATIVE      = 8

ELF_R_AARCH64_PREL64       = 260
ELF_R_AARCH64_PREL32       = 261
ELF_R_AARCH64_LDST8_LO12   = 278
ELF_R_AARCH64_JUMP26       = 282
ELF_R_AARCH64_LDST16_LO12  = 284
ELF_R_AARCH64_LDST32_LO12  = 285
ELF_R_AARCH64_LDST64_LO12  = 286
ELF_R_AARCH64_LDST128_LO12 = 299
ELF_R_AARCH64_GLOB_DAT     = 1025
ELF_R_AARCH64_JUMP_SLOT    = 1026
ELF_R_AARCH64_RELATIVE     = 1027

-> elf_read_cstr_z(bb, off, limit)
  e = off
  while e < limit && bb.read_u8(e) != 0
    e += 1
  bb.slice_ascii(off, e - off)

# The glibc version to request for an import whose oldest definition behaves
# differently from the current one, or nil. ld.so binds an import that names no
# version to the oldest definition: `realpath` then rejects a NULL buffer,
# `sched_getaffinity` takes two arguments, and `pthread_cond_*` uses the
# condition variables of LinuxThreads. The names are those that glibc's
# libc.abilist gives a newer version for a change in behavior, not for a move
# between libraries. `memcpy` is left out: its old version is `memmove`.
-> elf_glibc_version(machine, name)
  case name
  when "fmemopen"
    return "GLIBC_2.22"
  when "quick_exit"
    return "GLIBC_2.24"
  when "glob", "glob64"
    return "GLIBC_2.27"
  # arm64 starts at glibc 2.17, after the changes below.
  return nil if machine != ELF_EM_X86_64
  case name
  when "realpath"
    return "GLIBC_2.3"
  when "pthread_cond_init", "pthread_cond_destroy", "pthread_cond_wait", "pthread_cond_timedwait", "pthread_cond_signal", "pthread_cond_broadcast"
    return "GLIBC_2.3.2"
  when "nftw", "nftw64", "timer_create", "timer_delete", "timer_gettime", "timer_settime", "timer_getoverrun"
    return "GLIBC_2.3.3"
  when "regexec", "sched_getaffinity", "sched_setaffinity", "pthread_getaffinity_np", "pthread_setaffinity_np", "pthread_attr_getaffinity_np", "pthread_attr_setaffinity_np"
    return "GLIBC_2.3.4"
  when "lio_listio", "lio_listio64"
    return "GLIBC_2.4"
  when "posix_spawn", "posix_spawnp"
    return "GLIBC_2.15"
  nil

# Standard ELF SysV symbol hash (`elf_hash`)
-> elf_sysv_hash(name)
  h = 0
  n = cinder_blen(name)
  i = 0
  while i < n
    h = ((h << 4) + (name.byte_at(i) & 0xFF)) & 0xFFFFFFFF
    g = h & 0xF0000000
    if g != 0
      h = (h ^ (g >> 24)) & 0x0FFFFFFF
    i += 1
  h & 0xFFFFFFFF

+ ElfObjSec
  rw :name, :sh_type, :sh_flags, :foff, :size, :align_pow2, :out_kind
  rw :rela_foff, :rela_count, :out_off, :out_vaddr
  rw :ds_enabled, :atom_starts, :atom_ends, :atom_live, :atom_out_off
  rw :sym_to_atom, :rel_atom, :atom_rel_head, :rel_next

  -> new(@name, @sh_type, @sh_flags, @foff, @size, @align_pow2, @out_kind)
    @rela_foff = 0
    @rela_count = 0
    @out_off = 0
    @out_vaddr = 0
    @ds_enabled = false
    @atom_starts = nil
    @atom_ends = nil
    @atom_live = nil
    @atom_out_off = nil
    @sym_to_atom = nil
    @rel_atom = nil
    @atom_rel_head = nil
    @rel_next = nil

+ ElfInputObj
  rw :name, :bb, :base_off, :obj_len, :machine, :valid, :has_exotic_reloc
  rw :sections
  rw :sym_names, :sym_bind, :sym_type, :sym_vis, :sym_shndx, :sym_val, :sym_size, :sym_vaddr
  rw :ext_defs       # `[sym_name, sym_idx, is_weak]`
  rw :common_defs    # `[sym_name, size, align_pow2]`
  rw :needed_undefs  # `[sym_name, is_weak, st_type]`

  -> new(@name, @bb, @base_off, @obj_len, @machine)
    @valid = false
    @has_exotic_reloc = false
    @sections = []
    @sym_names = []
    @sym_bind = []
    @sym_type = []
    @sym_vis = []
    @sym_shndx = []
    @sym_val = []
    @sym_size = []
    @sym_vaddr = []
    @ext_defs = []
    @common_defs = []
    @needed_undefs = []

  -> supported_reloc?(rtype)
    if @machine == ELF_EM_X86_64
      return true if rtype == 0 || rtype == 1 || rtype == 2 || rtype == 4 || rtype == 9
      return true if rtype == 10 || rtype == 11 || rtype == 23 || rtype == 24 || rtype == 41 || rtype == 42
      return false
    return true if rtype == 0 || rtype == 257 || rtype == 260 || rtype == 261
    return true if rtype == 275 || rtype == 277 || rtype == 278 || rtype == 282 || rtype == 283
    return true if rtype == 284 || rtype == 285 || rtype == 286 || rtype == 299
    return true if rtype == 311 || rtype == 312 || rtype == 549 || rtype == 551
    false

  -> parse
    return false if @bb == nil || @obj_len < 64 || @base_off < 0 || @base_off + @obj_len > @bb.len
    return false if @bb.read_u32_le(@base_off) != 0x464C457F
    return false if @bb.read_u8(@base_off + 4) != 2 || @bb.read_u8(@base_off + 5) != 1
    e_type = @bb.read_u16_le(@base_off + 16)
    e_mach = @bb.read_u16_le(@base_off + 18)
    return false if e_type != 1 || e_mach != @machine

    limit = @base_off + @obj_len
    shoff = @bb.read_u64_le(@base_off + 40)
    shent = @bb.read_u16_le(@base_off + 58)
    shnum = @bb.read_u16_le(@base_off + 60)
    shstr = @bb.read_u16_le(@base_off + 62)
    return false if shoff <= 0 || shent < 64 || shnum <= 0 || @base_off + shoff + shnum * shent > limit

    shstr_off = 0
    shstr_sz = 0
    if shstr < shnum
      shs_h = @base_off + shoff + shstr * shent
      shstr_off = @bb.read_u64_le(shs_h + 24)
      shstr_sz = @bb.read_u64_le(shs_h + 32)

    symtab_sh = -1
    si = 0
    while si < shnum
      sh = @base_off + shoff + si * shent
      nm_idx = @bb.read_u32_le(sh)
      s_type = @bb.read_u32_le(sh + 4)
      s_flgs = @bb.read_u64_le(sh + 8)
      s_foff = @bb.read_u64_le(sh + 24)
      s_size = @bb.read_u64_le(sh + 32)
      s_algn = @bb.read_u64_le(sh + 48)
      snm = (nm_idx < shstr_sz && @base_off + shstr_off + nm_idx < limit) ? elf_read_cstr_z(@bb, @base_off + shstr_off + nm_idx, @base_off + shstr_off + shstr_sz) : ""

      al_p2 = s_algn <= 1 ? 1 : (s_algn > 4096 ? 4096 : s_algn)
      # Normalize non-power-of-two alignments defensively
      if (al_p2 & (al_p2 - 1)) != 0
        p = 1
        while p < al_p2 && p < 4096
          p = p << 1
        al_p2 = p

      kind = EEXEC_SKIP
      if s_type == 2
        symtab_sh = si
      elsif (s_flgs & 0x2) != 0 && snm != ".eh_frame" && !snm.starts_with?(".eh_frame.") && !snm.starts_with?(".note.")
        if (s_flgs & 0x4) != 0
          kind = EEXEC_TEXT
        elsif (s_flgs & 0x400) != 0
          kind = s_type == 8 ? EEXEC_TBSS : EEXEC_TDATA
        elsif s_type == 14 || snm == ".init_array" || snm.starts_with?(".init_array.")
          kind = EEXEC_INIT_ARRAY
        elsif (s_flgs & 0x1) != 0
          kind = s_type == 8 ? EEXEC_BSS : EEXEC_DATA
        else
          kind = s_type == 8 ? EEXEC_BSS : EEXEC_RODATA
      @sections.push(ElfObjSec.new(snm, s_type, s_flgs, s_foff, s_size, al_p2, kind))
      si += 1

    # Attach `SHT_RELA` (`4`) tables to their target sections (`sh_info`); promote relocated `.rodata` to `.data` (RW)!
    si = 0
    while si < shnum
      sh = @base_off + shoff + si * shent
      s_type = @bb.read_u32_le(sh + 4)
      if s_type == 4
        r_foff = @bb.read_u64_le(sh + 24)
        r_size = @bb.read_u64_le(sh + 32)
        t_idx = @bb.read_u32_le(sh + 44)
        if t_idx > 0 && t_idx < shnum && r_size > 0
          return false if @base_off + r_foff + r_size > limit
          t_sec = @sections[t_idx]
          if t_sec.out_kind != EEXEC_SKIP
            t_sec.rela_foff = r_foff
            t_sec.rela_count = r_size / 24
            if t_sec.out_kind == EEXEC_RODATA
              t_sec.out_kind = EEXEC_DATA
      si += 1

    if symtab_sh >= 0
      sh = @base_off + shoff + symtab_sh * shent
      sym_foff = @bb.read_u64_le(sh + 24)
      sym_sz   = @bb.read_u64_le(sh + 32)
      str_idx  = @bb.read_u32_le(sh + 40)
      return false if str_idx >= shnum || @base_off + sym_foff + sym_sz > limit
      str_h = @base_off + shoff + str_idx * shent
      str_foff = @bb.read_u64_le(str_h + 24)
      str_sz   = @bb.read_u64_le(str_h + 32)
      return false if @base_off + str_foff + str_sz > limit
      sbase = @base_off + str_foff
      slim  = sbase + str_sz

      nsyms = sym_sz / 24
      yi = 0
      while yi < nsyms
        ent = @base_off + sym_foff + yi * 24
        st_name  = @bb.read_u32_le(ent)
        st_info  = @bb.read_u8(ent + 4)
        st_other = @bb.read_u8(ent + 5)
        st_shndx = @bb.read_u16_le(ent + 6)
        st_val   = @bb.read_u64_le(ent + 8)
        st_sz    = @bb.read_u64_le(ent + 16)
        nm = st_name < str_sz ? elf_read_cstr_z(@bb, sbase + st_name, slim) : ""
        sb = (st_info >> 4) & 0xF     # 0=LOCAL, 1=GLOBAL, 2=WEAK
        st = st_info & 0xF
        sv = st_other & 0x3

        @sym_names.push(nm)
        @sym_bind.push(sb)
        @sym_type.push(st)
        @sym_vis.push(sv)
        @sym_shndx.push(st_shndx)
        @sym_val.push(st_val)
        @sym_size.push(st_sz)
        @sym_vaddr.push(0)

        if sb != 0 && nm != ""
          if st_shndx == 0xFFF2
            al_c = st_val <= 1 ? 8 : (st_val > 4096 ? 4096 : st_val)
            @common_defs.push([nm, st_sz, al_c])
          elsif st_shndx == 0xFFF1
            @ext_defs.push([nm, yi, sb == 2])
          elsif st_shndx > 0 && st_shndx < @sections.size()
            if @sections[st_shndx].out_kind != EEXEC_SKIP
              @ext_defs.push([nm, yi, sb == 2])
        yi += 1

    # Scan relocations of kept sections to collect actually-referenced undefined external symbols
    seen_u = {}
    si = 0
    while si < @sections.size()
      sec = @sections[si]
      if sec.out_kind != EEXEC_SKIP && sec.rela_count > 0
        ri = 0
        while ri < sec.rela_count
          ro = @base_off + sec.rela_foff + ri * 24
          r_info = @bb.read_u64_le(ro + 8)
          r_sym  = (r_info >> 32) & 0xFFFFFFFF
          r_type = r_info & 0xFFFFFFFF
          if !supported_reloc?(r_type)
            @has_exotic_reloc = true
          if r_sym > 0 && r_sym < @sym_names.size()
            if @sym_shndx[r_sym] == 0
              unm = @sym_names[r_sym]
              if unm != "" && seen_u[unm] == nil
                seen_u[unm] = true
                @needed_undefs.push([unm, @sym_bind[r_sym] == 2, @sym_type[r_sym]])
          ri += 1
      si += 1

    @valid = true
    true

# Parse BSD (`#1/<len>`) and GNU (`//` long-name table) `!<arch>\n` `.a` archives of ELF64 objects.
-> elf_parse_archive_buf(bb, ar_label, machine)
  return nil if bb == nil || bb.len < 8
  return nil if bb.slice_ascii(0, 8) != "!<arch>\n"
  members = []
  gnu_strtab_off = -1
  gnu_strtab_len = 0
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

    if raw_name == "//"
      gnu_strtab_off = dstart
      gnu_strtab_len = dlen
      pos = npos
      next

    rname = raw_name
    if raw_name.starts_with?("#1/")
      elen = raw_name.slice(3, raw_name.size() - 3).to_i()
      if elen > 0 && elen <= dlen
        rname = elf_read_cstr_z(bb, dstart, dstart + elen)
        dstart += elen
        dlen -= elen
    elsif raw_name.starts_with?("/") && raw_name != "/" && raw_name != "/SYM64/" && gnu_strtab_off >= 0
      goff = raw_name.slice(1, raw_name.size() - 1).to_i()
      if goff >= 0 && goff < gnu_strtab_len
        ge = gnu_strtab_off + goff
        glim = gnu_strtab_off + gnu_strtab_len
        while ge < glim && bb.read_u8(ge) != 47 && bb.read_u8(ge) != 10 && bb.read_u8(ge) != 0
          ge += 1
        rname = bb.slice_ascii(gnu_strtab_off + goff, ge - (gnu_strtab_off + goff))
    elsif rname.ends_with?("/") && rname != "/"
      rname = rname.slice(0, rname.size() - 1)

    is_symdef = rname == "/" || rname == "/SYM64/" || rname.starts_with?("__.SYMDEF")
    if !is_symdef && dlen >= 64
      return nil if bb.read_u32_le(dstart) != 0x464C457F
      obj = ElfInputObj.new(ar_label + "(" + rname + ")", bb, dstart, dlen, machine)
      return nil if !obj.parse()
      members.push(obj)
    pos = npos
  members

-> elf_ensure_dynsym(snm, sb, st, is_def, dynsym_list, dynsym_idx_map)
  idx = dynsym_idx_map[snm]
  if idx == nil
    idx = dynsym_list.size() + 1
    dynsym_idx_map[snm] = idx
    dynsym_list.push([snm, sb, st, is_def])
  idx

-> elf_ensure_plt(snm, plt_syms, plt_idx_map, weak_undef_map, dynsym_list, dynsym_idx_map)
  pi = plt_idx_map[snm]
  if pi == nil
    pi = plt_syms.size()
    plt_idx_map[snm] = pi
    plt_syms.push(snm)
    sb = weak_undef_map[snm] == true ? 2 : 1
    elf_ensure_dynsym(snm, sb, ESTT_FUNC, false, dynsym_list, dynsym_idx_map)
  pi

-> elf_ensure_got(snm, is_def, got_syms, got_idx_map, weak_undef_map, undef_type_map, dynsym_list, dynsym_idx_map)
  gi = got_idx_map[snm]
  if gi == nil
    gi = got_syms.size()
    got_idx_map[snm] = gi
    got_syms.push([snm, is_def])
    if !is_def
      sb = weak_undef_map[snm] == true ? 2 : 1
      st = undef_type_map[snm] != nil ? undef_type_map[snm] : ESTT_NOTYPE
      elf_ensure_dynsym(snm, sb, st, false, dynsym_list, dynsym_idx_map)
  gi

-> elf_put_dyn(dyn_buf, tag, val)
  dyn_buf.put_u64_le(tag)
  dyn_buf.put_u64_le(val)
  nil

-> elf_put_phdr(out, p_type, p_flags, p_off, p_va, p_filesz, p_memsz, p_align)
  out.put_u32_le(p_type)
  out.put_u32_le(p_flags)
  out.put_u64_le(p_off)
  out.put_u64_le(p_va)
  out.put_u64_le(p_va)
  out.put_u64_le(p_filesz)
  out.put_u64_le(p_memsz)
  out.put_u64_le(p_align)
  nil

-> elf_put_shdr(out, snm, stype, sflgs, saddr, soff, ssz, slnk, sinf, salgn, sentsz)
  out.put_u32_le(snm)
  out.put_u32_le(stype)
  out.put_u64_le(sflgs)
  out.put_u64_le(saddr)
  out.put_u64_le(soff)
  out.put_u64_le(ssz)
  out.put_u32_le(slnk)
  out.put_u32_le(sinf)
  out.put_u64_le(salgn)
  out.put_u64_le(sentsz)
  nil

+ Elf64ExecLinker
  rw :machine, :explicit_objs, :archives, :needed_libs, :export_dynamic

  -> new(@machine = 62)
    @explicit_objs = []
    @archives = []
    @needed_libs = ["libc.so.6", "libm.so.6", "libpthread.so.0", "libdl.so.2"]
    @export_dynamic = false

  -> add_needed_lib(soname)
    return nil if soname == nil || soname == ""
    i = 0
    while i < @needed_libs.size()
      return nil if @needed_libs[i] == soname
      i += 1
    @needed_libs.push(soname)
    nil

  # libssl and libcrypto carry their major in the soname (libssl.so.4,
  # libssl.so.3), and the unversioned name exists only with the development
  # package. A TLS=1 link names its OpenSSL with -L (the compiler's
  # `openssl_lookup`; none for the system's own): record the soname found
  # there, OpenSSL 4 before 3, so the program loads the major it was linked
  # against. Unverified on Linux as of 2026-12-07 (written on macOS).
  -> openssl_soname(lib_short, lib_dirs)
    dirs = lib_dirs + ["/usr/lib/x86_64-linux-gnu", "/usr/lib/aarch64-linux-gnu", "/usr/lib64", "/usr/lib"]
    di = 0
    while di < dirs.size()
      majors = ["4", "3"]
      mi = 0
      while mi < majors.size()
        name = "lib" + lib_short + ".so." + majors[mi]
        return name if file?(dirs[di] + "/" + name)
        mi += 1
      di += 1
    "lib" + lib_short + ".so"

  -> map_flag_to_soname(lib_short, lib_dirs = [])
    return openssl_soname(lib_short, lib_dirs) if lib_short == "ssl" || lib_short == "crypto"
    return "libc.so.6"       if lib_short == "c"
    return "libm.so.6"       if lib_short == "m"
    return "libpthread.so.0" if lib_short == "pthread"
    return "libdl.so.2"      if lib_short == "dl"
    return "libz.so.1"       if lib_short == "z"
    "lib" + lib_short + ".so"

  -> add_obj_buf(name, bb)
    obj = ElfInputObj.new(name, bb, 0, bb.len, @machine)
    return false if !obj.parse()
    return false if obj.has_exotic_reloc
    @explicit_objs.push(obj)
    true

  -> add_obj_file(path)
    bb = cinder_read_raw_file_buf(path)
    return false if bb == nil
    add_obj_buf(path, bb)

  -> add_archive_file(path)
    bb = cinder_read_raw_file_buf(path)
    return false if bb == nil
    mems = elf_parse_archive_buf(bb, path, @machine)
    return false if mems == nil
    @archives.push(mems)
    true

  -> apply_link_options(needs, extra_link_args)
    if needs != nil
      @export_dynamic = true if needs[:dyn_exp] == true
      if needs[:native_w_rt] != true
        add_needed_lib("libzstd.so.1") if needs[:zstd] == true
        add_needed_lib("libopenblas.so.0") if needs[:blas] == true
        if needs[:tls] == true
          add_needed_lib(openssl_soname("ssl", []))
          add_needed_lib(openssl_soname("crypto", []))
        add_needed_lib("libnghttp2.so.14") if needs[:http2] == true

    if extra_link_args != nil && extra_link_args != ""
      # Simple quote-aware split
      n = cinder_blen(extra_link_args)
      i = 0
      toks = []
      while i < n
        while i < n && (extra_link_args.byte_at(i) == 32 || extra_link_args.byte_at(i) == 9)
          i += 1
        break if i >= n
        sb = StringBuffer(32)
        while i < n && extra_link_args.byte_at(i) != 32 && extra_link_args.byte_at(i) != 9
          b = extra_link_args.byte_at(i)
          if b == 39
            i += 1
            while i < n && extra_link_args.byte_at(i) != 39
              sb << extra_link_args.slice(i, 1)
              i += 1
            i += 1 if i < n
          elsif b == 34
            i += 1
            while i < n && extra_link_args.byte_at(i) != 34
              sb << extra_link_args.slice(i, 1)
              i += 1
            i += 1 if i < n
          else
            sb << extra_link_args.slice(i, 1)
            i += 1
        toks.push(sb.to_s())

      lib_dirs = []
      ti = 0
      while ti < toks.size()
        tk = toks[ti]
        if tk == "-L" && ti + 1 < toks.size()
          lib_dirs.push(toks[ti + 1])
          ti += 1
        elsif tk.starts_with?("-L") && tk.size() > 2
          lib_dirs.push(tk.slice(2, tk.size() - 2))
        elsif tk == "-l" && ti + 1 < toks.size()
          add_needed_lib(map_flag_to_soname(toks[ti + 1], lib_dirs))
          ti += 1
        elsif tk.starts_with?("-l") && tk.size() > 2
          add_needed_lib(map_flag_to_soname(tk.slice(2, tk.size() - 2), lib_dirs))
        elsif tk == "--export-dynamic" || tk == "-rdynamic"
          @export_dynamic = true
        elsif (tk == "--info-plist" || tk == "-info-plist") && ti + 1 < toks.size()
          ti += 1
        elsif tk == "-sectcreate" && ti + 3 < toks.size()
          ti += 3
        elsif tk.ends_with?(".o")
          return false if !add_obj_file(tk)
        elsif tk.ends_with?(".a")
          return false if !add_archive_file(tk)
        elsif tk.index(".so") != nil && !tk.starts_with?("-")
          add_needed_lib(tk)
        ti += 1
    true

  # Synthesize minimal PIE `_start` entry object calling `__libc_start_main(main, argc, argv, 0, 0, rtld_fini, stack_end)`!
  -> build_start_stub_obj
    w = Elf64Writer.new(@machine)
    if @machine == ELF_EM_X86_64
      ax = CinderX64.new(64)
      ax.xor_rr32(X64_RBP, X64_RBP)          # xorl %ebp, %ebp
      ax.mov_rr(X64_R9, X64_RDX)             # movq %rdx, %r9 (arg6: rtld_fini)
      ax.pop_r(X64_RSI)                      # popq %rsi      (arg2: argc)
      ax.mov_rr(X64_RDX, X64_RSP)            # movq %rsp, %rdx (arg3: argv)
      ax.and_ri(X64_RSP, -16)                # andq $-16, %rsp
      ax.push_r(X64_RAX)                     # 16B alignment pad
      ax.push_r(X64_RSP)                     # arg7 on stack: stack_end
      ax.xor_rr32(X64_R8, X64_R8)            # arg5: fini = NULL
      ax.xor_rr32(X64_RCX, X64_RCX)          # arg4: init = NULL
      ax.addr_sym_local(X64_RDI, "main", 0)  # arg1: &main (PIE rip-relative!)
      ax.call_sym("__libc_start_main")
      ax.ud2()
      w.text.put_buf(ax.buf)
      w.define_sym("_start", ESEC_TEXT, 0, ax.byte_len(), ESYM_GLOBAL, ESTT_FUNC)
      ri = 0
      while ri < ax.rel_off.size()
        w.add_text_reloc(ax.rel_off[ri], ax.rel_sym[ri], ax.rel_kind[ri], ax.rel_add[ri])
        ri += 1
    else
      aa = CinderA64.new(64)
      aa.movz_x(R_FP, 0)                     # mov x29, #0
      aa.movz_x(R_LR, 0)                     # mov x30, #0
      aa.mov_r(R_X5, R_X0)                   # arg6: rtld_fini = x0
      aa.ldr_x(R_X1, R_SP, 0)                # arg2: argc = [sp]
      aa.add_i(R_X2, R_SP, 8)                # arg3: argv = sp + 8
      aa.mov_sp(R_X6, R_SP)                  # arg7: stack_end = sp
      aa.and_xi(R_X7, R_X6, -16)
      aa.mov_sp(R_SP, R_X7)                  # 16B align sp
      aa.movz_x(R_X3, 0)                     # arg4: init = NULL
      aa.movz_x(R_X4, 0)                     # arg5: fini = NULL
      aa.addr_sym_local(R_X0, "main", 0)     # arg1: &main
      aa.bl_sym("__libc_start_main")
      aa.emit(0xD4200020)                    # brk #1
      w.text.put_buf(aa.buf)
      w.define_sym("_start", ESEC_TEXT, 0, aa.byte_len(), ESYM_GLOBAL, ESTT_FUNC)
      ri = 0
      while ri < aa.rel_off.size()
        w.add_text_reloc(aa.rel_off[ri], aa.rel_sym[ri], aa.rel_kind[ri], aa.rel_add[ri])
        ri += 1
    st_obj = ElfInputObj.new("<cinder_start>", w.build_bytes(), 0, 0, @machine)
    st_obj.obj_len = st_obj.bb.len
    st_obj.parse()
    st_obj

  -> link_to_buf
    return nil if @explicit_objs.size() == 0

    # ---- Step 1: Prepend `_start` stub (unless user supplied `_start`) & resolve `.a` archives ----
    has_user_start = false
    oi = 0
    while oi < @explicit_objs.size()
      ed = @explicit_objs[oi].ext_defs
      di = 0
      while di < ed.size()
        has_user_start = true if ed[di][0] == "_start"
        di += 1
      oi += 1

    active_objs = []
    defined_map = {}     # sym_name => [active_idx, sym_idx, is_weak]
    common_map  = {}     # sym_name => [size, align_pow2]
    undef_queue = ["_start", "main"]
    queued_set  = {"_start" => true, "main" => true}

    if !has_user_start
      st_o = build_start_stub_obj()
      active_objs.push(st_o)
      defined_map["_start"] = [0, st_o.ext_defs[0][1], false]
      ui = 0
      while ui < st_o.needed_undefs.size()
        unm = st_o.needed_undefs[ui][0]
        if queued_set[unm] == nil
          queued_set[unm] = true
          undef_queue.push(unm)
        ui += 1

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

    ar_provider = {}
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
          ar_provider[snm] = [ai, mi, mkey] if ar_provider[snm] == nil
          di += 1
        ci = 0
        while ci < mobj.common_defs.size()
          snm = mobj.common_defs[ci][0]
          ar_provider[snm] = [ai, mi, mkey] if ar_provider[snm] == nil
          ci += 1
        mi += 1
      ai += 1

    qi = 0
    while qi < undef_queue.size()
      want = undef_queue[qi]
      qi += 1
      if defined_map[want] == nil && common_map[want] == nil
        prov = ar_provider[want]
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

    if defined_map["_start"] == nil || (!has_user_start && defined_map["main"] == nil)
      ccall("w_eputs", "cinder direct-link (elf64): undefined entry symbol main")
      return nil

    # Linker-synthesized ELF symbols (`__dso_handle`, `_DYNAMIC`, `__bss_start`, `_edata`, `_end`)
    builtin_syms = {"__dso_handle" => true, "_DYNAMIC" => true, "__bss_start" => true, "_edata" => true, "_end" => true}

    # ---- Step 1b: Function-Atom Dead-Stripping (`--gc-sections` over `.text` symbols) ----
    do_dead_strip = env("CINDER_NO_DEAD_STRIP") != "1"
    if do_dead_strip
      # Check if any object has a section-symbol relocation targeting a `.text` section
      obj_has_sec_text_rel = Array.new(active_objs.size(), false)
      oi = 0
      while oi < active_objs.size()
        obj = active_objs[oi]
        nsym_o = obj.sym_names.size()
        si = 0
        while si < obj.sections.size()
          sec = obj.sections[si]
          if sec.out_kind != EEXEC_SKIP && sec.rela_count > 0
            ri = 0
            while ri < sec.rela_count
              ro = obj.base_off + sec.rela_foff + ri * 24
              r_sym = ((obj.bb.read_u64_le(ro + 8) >> 32) & 0xFFFFFFFF)
              if r_sym > 0 && r_sym < nsym_o && obj.sym_type[r_sym] == 3
                shx_t = obj.sym_shndx[r_sym]
                if shx_t > 0 && shx_t < obj.sections.size() && obj.sections[shx_t].out_kind == EEXEC_TEXT
                  obj_has_sec_text_rel[oi] = true
              ri += 1
          si += 1
        oi += 1

      oi = 0
      while oi < active_objs.size()
        obj = active_objs[oi]
        if !obj_has_sec_text_rel[oi]
          nsym_o = obj.sym_names.size()
          si = 0
          while si < obj.sections.size()
            sec = obj.sections[si]
            if sec.out_kind == EEXEC_TEXT && sec.size > 0 && nsym_o > 1
              s_offs = i64[0]
              s_idxs = i64[0]
              sy = 1
              while sy < nsym_o
                if obj.sym_shndx[sy] == si && obj.sym_type[sy] != 3
                  off = obj.sym_val[sy]
                  if off >= 0 && off < sec.size
                    s_offs.push(off)
                    s_idxs.push(sy)
                sy += 1
              n_ts = s_offs.size()
              if n_ts > 0
                k_h = (n_ts >> 1) - 1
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
                end_h = n_ts - 1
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

                nrel = sec.rela_count
                r_atom = i32[nrel]
                r_next = i32[nrel]
                ri = 0
                while ri < nrel
                  ra = obj.bb.read_u64_le(obj.base_off + sec.rela_foff + ri * 24)
                  lo = 0
                  hi = n_atoms - 1
                  while lo < hi
                    mid = (lo + hi + 1) >> 1
                    if a_starts[mid] <= ra
                      lo = mid
                    else
                      hi = mid - 1
                  r_atom[ri] = lo ## i32
                  r_next[ri] = a_head[lo]
                  a_head[lo] = ri ## i32
                  ri += 1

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

      live_q_o = i32[0]
      live_q_s = i32[0]
      live_q_a = i32[0]

      seed_names = ["_start", "main"]
      if @export_dynamic
        seed_names = defined_map.keys
      sni = 0
      while sni < seed_names.size()
        srec = defined_map[seed_names[sni]]
        if srec != nil
          sobj = active_objs[srec[0]]
          ssh = sobj.sym_shndx[srec[1]]
          if ssh > 0 && ssh < sobj.sections.size()
            ssec = sobj.sections[ssh]
            if ssec.ds_enabled
              said = ssec.sym_to_atom[srec[1]] ## i64
              if said >= 0 && ssec.atom_live[said] == 0
                ssec.atom_live[said] = 1 ## u8
                live_q_o.push(srec[0] ## i32)
                live_q_s.push(ssh ## i32)
                live_q_a.push(said ## i32)
        sni += 1

      oi = 0
      while oi < active_objs.size()
        obj = active_objs[oi]
        nsym_o = obj.sym_names.size()
        si = 0
        while si < obj.sections.size()
          sec = obj.sections[si]
          if sec.ds_enabled
            if sec.atom_live[0] != 0
              live_q_o.push(oi ## i32)
              live_q_s.push(si ## i32)
              live_q_a.push(0 ## i32)
          elsif sec.out_kind != EEXEC_SKIP && sec.rela_count > 0
            ri = 0
            while ri < sec.rela_count
              ro = obj.base_off + sec.rela_foff + ri * 24
              r_sym = ((obj.bb.read_u64_le(ro + 8) >> 32) & 0xFFFFFFFF)
              if r_sym > 0 && r_sym < nsym_o
                t_oi = oi
                t_sy = r_sym
                if obj.sym_bind[r_sym] != 0
                  rec_t = defined_map[obj.sym_names[r_sym]]
                  if rec_t != nil
                    t_oi = rec_t[0]
                    t_sy = rec_t[1]
                  else
                    t_oi = -1
                if t_oi >= 0
                  tobj = active_objs[t_oi]
                  tsh = tobj.sym_shndx[t_sy]
                  if tsh > 0 && tsh < tobj.sections.size()
                    tsec = tobj.sections[tsh]
                    if tsec.ds_enabled
                      taid = tsec.sym_to_atom[t_sy] ## i64
                      if taid >= 0 && tsec.atom_live[taid] == 0
                        tsec.atom_live[taid] = 1 ## u8
                        live_q_o.push(t_oi ## i32)
                        live_q_s.push(tsh ## i32)
                        live_q_a.push(taid ## i32)
              ri += 1
          si += 1
        oi += 1

      lqi = 0
      while lqi < live_q_o.size()
        c_oi = live_q_o[lqi] ## i64
        c_si = live_q_s[lqi] ## i64
        c_ai = live_q_a[lqi] ## i64
        lqi += 1
        c_obj = active_objs[c_oi]
        c_sec = c_obj.sections[c_si]
        c_nsym = c_obj.sym_names.size()
        ri = c_sec.atom_rel_head[c_ai] ## i64
        while ri >= 0
          ro = c_obj.base_off + c_sec.rela_foff + ri * 24
          r_sym = ((c_obj.bb.read_u64_le(ro + 8) >> 32) & 0xFFFFFFFF)
          if r_sym > 0 && r_sym < c_nsym
            t_oi = c_oi
            t_sy = r_sym
            if c_obj.sym_bind[r_sym] != 0
              rec_t = defined_map[c_obj.sym_names[r_sym]]
              if rec_t != nil
                t_oi = rec_t[0]
                t_sy = rec_t[1]
              else
                t_oi = -1
            if t_oi >= 0
              tobj = active_objs[t_oi]
              tsh = tobj.sym_shndx[t_sy]
              if tsh > 0 && tsh < tobj.sections.size()
                tsec = tobj.sections[tsh]
                if tsec.ds_enabled
                  taid = tsec.sym_to_atom[t_sy] ## i64
                  if taid >= 0 && tsec.atom_live[taid] == 0
                    tsec.atom_live[taid] = 1 ## u8
                    live_q_o.push(t_oi ## i32)
                    live_q_s.push(tsh ## i32)
                    live_q_a.push(taid ## i32)
          ri = c_sec.rel_next[ri] ## i64

    # ---- Step 2: Pre-scan kept relocations to size `.plt`, `.got`, `.rela.plt`, `.rela.dyn`, & `.dynsym` ----
    plt_syms = []
    plt_idx_map = {}
    got_syms = []
    got_idx_map = {}
    dynsym_list = []          # `[name, st_bind, st_type, is_defined, def_vaddr_key]`
    dynsym_idx_map = {}       # `name` => 1-based index in `.dynsym`
    weak_undef_map = {}
    undef_type_map = {}
    n_data_relas = 0          # count of `.rela.dyn` entries from `.data` / `.init_array`

    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      ui = 0
      while ui < obj.needed_undefs.size()
        nu = obj.needed_undefs[ui]
        weak_undef_map[nu[0]] = true if nu[1]
        undef_type_map[nu[0]] = nu[2] if nu[2] != 0
        ui += 1

      si = 0
      while si < obj.sections.size()
        sec = obj.sections[si]
        if sec.out_kind != EEXEC_SKIP && sec.rela_count > 0
          ri = 0
          while ri < sec.rela_count
            if sec.ds_enabled && sec.atom_live[sec.rel_atom[ri] ## i64] == 0
              ri += 1
              next
            ro = obj.base_off + sec.rela_foff + ri * 24
            r_info = obj.bb.read_u64_le(ro + 8)
            r_sym  = (r_info >> 32) & 0xFFFFFFFF
            r_type = r_info & 0xFFFFFFFF
            if r_sym > 0 && r_sym < obj.sym_names.size()
              snm = obj.sym_names[r_sym]
              is_loc = obj.sym_bind[r_sym] == 0 && obj.sym_shndx[r_sym] != 0
              is_def = is_loc || defined_map[snm] != nil || common_map[snm] != nil || builtin_syms[snm] != nil
              if @machine == ELF_EM_X86_64
                if r_type == 2 || r_type == 4
                  elf_ensure_plt(snm, plt_syms, plt_idx_map, weak_undef_map, dynsym_list, dynsym_idx_map) if !is_def
                elsif r_type == 9 || r_type == 41 || r_type == 42
                  elf_ensure_got(snm, is_def, got_syms, got_idx_map, weak_undef_map, undef_type_map, dynsym_list, dynsym_idx_map)
                elsif r_type == 1
                  n_data_relas += 1
                  if !is_def
                    sb = weak_undef_map[snm] == true ? 2 : 1
                    st = undef_type_map[snm] != nil ? undef_type_map[snm] : ESTT_NOTYPE
                    elf_ensure_dynsym(snm, sb, st, false, dynsym_list, dynsym_idx_map)
              else
                if r_type == ELF_R_AARCH64_CALL26 || r_type == ELF_R_AARCH64_JUMP26
                  elf_ensure_plt(snm, plt_syms, plt_idx_map, weak_undef_map, dynsym_list, dynsym_idx_map) if !is_def
                elsif r_type == ELF_R_AARCH64_ADR_GOT_PAGE || r_type == ELF_R_AARCH64_LD64_GOT_LO12_NC
                  elf_ensure_got(snm, is_def, got_syms, got_idx_map, weak_undef_map, undef_type_map, dynsym_list, dynsym_idx_map)
                elsif r_type == ELF_R_AARCH64_ABS64
                  n_data_relas += 1
                  if !is_def
                    sb = weak_undef_map[snm] == true ? 2 : 1
                    st = undef_type_map[snm] != nil ? undef_type_map[snm] : ESTT_NOTYPE
                    elf_ensure_dynsym(snm, sb, st, false, dynsym_list, dynsym_idx_map)
            ri += 1
        si += 1
      oi += 1

    # Add exported defined symbols to `.dynsym` (`main` always, plus all non-hidden globals if `@export_dynamic`)
    if defined_map["main"] != nil
      elf_ensure_dynsym("main", 1, ESTT_FUNC, true, dynsym_list, dynsym_idx_map)
    if @export_dynamic
      dkeys_e = defined_map.keys
      di = 0
      while di < dkeys_e.size()
        enm = dkeys_e[di]
        erec = defined_map[enm]
        eobj = active_objs[erec[0]]
        if eobj.sym_vis[erec[1]] == 0
          elf_ensure_dynsym(enm, erec[2] ? 2 : 1, eobj.sym_type[erec[1]], true, dynsym_list, dynsym_idx_map)
        di += 1

    # ---- Step 3: Concatenate Kept Input Sections ----
    text_buf   = ByteBuf.new(65536)
    rodata_buf = ByteBuf.new(32768)
    tdata_buf  = ByteBuf.new(256)
    init_buf   = ByteBuf.new(64)
    data_buf   = ByteBuf.new(4096)
    tbss_total = 0
    bss_total  = 0
    tls_align  = 16

    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      si = 0
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k == EEXEC_TEXT
          fill_b = @machine == ELF_EM_X86_64 ? 0x90 : 0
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
                if @machine == ELF_EM_AARCH64 && (text_buf.len & 3) == 0
                  while (text_buf.len & (al_a - 1)) != 0
                    text_buf.put_u32_le(0xD503201F)
                else
                  text_buf.align_to(al_a, fill_b)
                a_oo[ai_c] = text_buf.len
                alen = en_o - st_o
                if alen > 0
                  text_buf.reserve(alen)
                  cinder_raw_memcpy(text_buf.raw_ptr() + text_buf.len, obj_src_base + st_o, alen)
                  text_buf.len += alen
              ai_c += 1
          else
            if @machine == ELF_EM_AARCH64 && sec.align_pow2 >= 4 && (text_buf.len & 3) == 0
              while (text_buf.len & (sec.align_pow2 - 1)) != 0
                text_buf.put_u32_le(0xD503201F)
            else
              text_buf.align_to(sec.align_pow2, fill_b)
            sec.out_off = text_buf.len
            if sec.size > 0
              text_buf.reserve(sec.size)
              cinder_raw_memcpy(text_buf.raw_ptr() + text_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
              text_buf.len += sec.size
        elsif k == EEXEC_RODATA
          rodata_buf.align_to(sec.align_pow2, 0)
          sec.out_off = rodata_buf.len
          if sec.size > 0
            rodata_buf.reserve(sec.size)
            cinder_raw_memcpy(rodata_buf.raw_ptr() + rodata_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            rodata_buf.len += sec.size
        elsif k == EEXEC_TDATA
          tls_align = sec.align_pow2 if sec.align_pow2 > tls_align
          tdata_buf.align_to(sec.align_pow2, 0)
          sec.out_off = tdata_buf.len
          if sec.size > 0
            tdata_buf.reserve(sec.size)
            cinder_raw_memcpy(tdata_buf.raw_ptr() + tdata_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            tdata_buf.len += sec.size
        elsif k == EEXEC_TBSS
          tls_align = sec.align_pow2 if sec.align_pow2 > tls_align
          tbss_total = elf_align_up(tbss_total, sec.align_pow2)
          sec.out_off = tbss_total
          tbss_total += sec.size
        elsif k == EEXEC_INIT_ARRAY
          init_buf.align_to(8, 0)
          sec.out_off = init_buf.len
          if sec.size > 0
            init_buf.reserve(sec.size)
            cinder_raw_memcpy(init_buf.raw_ptr() + init_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            init_buf.len += sec.size
        elsif k == EEXEC_DATA
          data_buf.align_to(sec.align_pow2, 0)
          sec.out_off = data_buf.len
          if sec.size > 0
            data_buf.reserve(sec.size)
            cinder_raw_memcpy(data_buf.raw_ptr() + data_buf.len, obj.bb.raw_ptr() + obj.base_off + sec.foff, sec.size)
            data_buf.len += sec.size
        elsif k == EEXEC_BSS
          bss_total = elf_align_up(bss_total, sec.align_pow2)
          sec.out_off = bss_total
          bss_total += sec.size
        si += 1
      oi += 1

    common_bss_off = {}
    ckeys = common_map.keys
    cki = 0
    while cki < ckeys.size()
      cnm = ckeys[cki]
      if defined_map[cnm] == nil
        ci = common_map[cnm]
        bss_total = elf_align_up(bss_total, ci[1])
        common_bss_off[cnm] = bss_total
        bss_total += (ci[0] > 0 ? ci[0] : 1)
      cki += 1

    has_tls = tdata_buf.len > 0 || tbss_total > 0
    has_init = init_buf.len > 0
    n_plt = plt_syms.size()
    n_got_extra = got_syms.size()
    total_rela_dyn_entries = n_got_extra + n_data_relas
    total_rela_plt_entries = n_plt

    # ---- Step 4: Pre-build `.interp`, `.dynstr`, `.hash`, & Size `.dynamic` / `.plt` / `.got` ----
    interp_str = @machine == ELF_EM_X86_64 ? "/lib64/ld-linux-x86-64.so.2" : "/lib/ld-linux-aarch64.so.1"
    interp_buf = ByteBuf.new(32)
    interp_buf.put_cstr(interp_str)

    dynstr_buf = ByteBuf.new(dynsym_list.size() * 20 + @needed_libs.size() * 24 + 32)
    dynstr_buf.put_u8(0)
    needed_str_offs = []
    li = 0
    while li < @needed_libs.size()
      needed_str_offs.push(dynstr_buf.put_cstr(@needed_libs[li]))
      li += 1
    dynsym_str_offs = []
    yi = 0
    while yi < dynsym_list.size()
      dynsym_str_offs.push(dynstr_buf.put_cstr(dynsym_list[yi][0]))
      yi += 1

    # Build `.gnu.version` (one u16 per `.dynsym` entry: 0 = local, 1 = no
    # version, else an index into `.gnu.version_r`) and `.gnu.version_r`
    # (one `Elf64_Verneed` for libc, one `Elf64_Vernaux` per version).
    libc_str_off = 0
    li = 0
    while li < @needed_libs.size()
      libc_str_off = needed_str_offs[li] if @needed_libs[li] == "libc.so.6"
      li += 1
    ver_names = []
    ver_idx_map = {}
    versym_buf = ByteBuf.new((1 + dynsym_list.size()) * 2 + 8)
    versym_buf.put_u16_le(0)
    yi = 0
    while yi < dynsym_list.size()
      ver_idx = 1
      if libc_str_off > 0 && !dynsym_list[yi][3]
        ver_name = elf_glibc_version(@machine, dynsym_list[yi][0])
        if ver_name != nil
          if ver_idx_map[ver_name] == nil
            ver_idx_map[ver_name] = ver_names.size() + 2
            ver_names.push(ver_name)
          ver_idx = ver_idx_map[ver_name]
      versym_buf.put_u16_le(ver_idx)
      yi += 1
    has_versions = ver_names.size() > 0
    verneed_buf = ByteBuf.new(16 + ver_names.size() * 16 + 8)
    if has_versions
      verneed_buf.put_u16_le(1)                  # vn_version
      verneed_buf.put_u16_le(ver_names.size())   # vn_cnt
      verneed_buf.put_u32_le(libc_str_off)       # vn_file
      verneed_buf.put_u32_le(16)                 # vn_aux
      verneed_buf.put_u32_le(0)                  # vn_next
      vi = 0
      while vi < ver_names.size()
        verneed_buf.put_u32_le(elf_sysv_hash(ver_names[vi]))            # vna_hash
        verneed_buf.put_u16_le(0)                                       # vna_flags
        verneed_buf.put_u16_le(vi + 2)                                  # vna_other
        verneed_buf.put_u32_le(dynstr_buf.put_cstr(ver_names[vi]))      # vna_name
        verneed_buf.put_u32_le(vi + 1 < ver_names.size() ? 16 : 0)      # vna_next
        vi += 1

    # Build SysV `.hash` (`[nbucket, nchain, buckets..., chains...]`)
    nchain = dynsym_list.size() + 1
    nbucket = nchain < 4 ? 3 : ((nchain | 1))
    buckets = Array.new(nbucket, 0)
    chains = Array.new(nchain, 0)
    yi = 0
    while yi < dynsym_list.size()
      sym_i = yi + 1
      b_idx = elf_sysv_hash(dynsym_list[yi][0]) % nbucket
      chains[sym_i] = buckets[b_idx]
      buckets[b_idx] = sym_i
      yi += 1
    hash_buf = ByteBuf.new((2 + nbucket + nchain) * 4 + 8)
    hash_buf.put_u32_le(nbucket)
    hash_buf.put_u32_le(nchain)
    bi = 0
    while bi < nbucket
      hash_buf.put_u32_le(buckets[bi])
      bi += 1
    ci = 0
    while ci < nchain
      hash_buf.put_u32_le(chains[ci])
      ci += 1

    dynsym_bytes = (1 + dynsym_list.size()) * 24
    rela_dyn_bytes = total_rela_dyn_entries * 24
    rela_plt_bytes = total_rela_plt_entries * 24
    plt_bytes = n_plt > 0 ? (@machine == ELF_EM_X86_64 ? ((n_plt + 1) * 16) : (32 + n_plt * 16)) : 0
    # `.got` layout: `[&_dynamic, 0, 0]` (3 qwords) + `n_plt` jump slots + `n_got_extra` data/GOT slots
    got_bytes = (3 + n_plt + n_got_extra) * 8

    # Count `.dynamic` tags (`16` bytes each):
    #   DT_NEEDED * k + HASH, STRTAB, SYMTAB, STRSZ, SYMENT, PLTGOT, DEBUG, FLAGS, FLAGS_1, NULL (10)
    #   + (RELA, RELASZ, RELAENT if rela_dyn_bytes >= 0 -> always emit 3)
    #   + (PLTRELSZ, PLTREL, JMPREL -> 3 when rela_plt_bytes > 0)
    #   + (INIT_ARRAY, INIT_ARRAYSZ -> 2 when has_init)
    #   + (VERSYM, VERNEED, VERNEEDNUM -> 3 when has_versions)
    n_dyn_tags = @needed_libs.size() + 13 + (rela_plt_bytes > 0 ? 3 : 0) + (has_init ? 2 : 0) + (has_versions ? 3 : 0)
    dynamic_bytes = n_dyn_tags * 16

    # ---- Step 5: Compute Exact File & Virtual Memory Layout (`ET_DYN` PIE) ----
    # Program Headers: PT_PHDR, PT_INTERP, PT_LOAD(RX), PT_LOAD(RW), PT_DYNAMIC, [PT_TLS], PT_GNU_STACK
    phnum = 6 + (has_tls ? 1 : 0)
    phdr_bytes = phnum * 56

    cur = 64 + phdr_bytes
    off_interp = cur
    cur += interp_buf.len

    cur = elf_align_up(cur, 8)
    off_dynsym = cur
    cur += dynsym_bytes

    off_dynstr = cur
    cur += dynstr_buf.len

    cur = elf_align_up(cur, 4)
    off_hash = cur
    cur += hash_buf.len

    off_versym = 0
    off_verneed = 0
    if has_versions
      cur = elf_align_up(cur, 8)
      off_versym = cur
      cur += versym_buf.len
      cur = elf_align_up(cur, 8)
      off_verneed = cur
      cur += verneed_buf.len

    cur = elf_align_up(cur, 8)
    off_rela_dyn = cur
    cur += rela_dyn_bytes

    off_rela_plt = cur
    cur += rela_plt_bytes

    cur = elf_align_up(cur, 16)
    off_plt = cur
    cur += plt_bytes

    cur = elf_align_up(cur, 64)
    off_text = cur
    cur += text_buf.len

    cur = elf_align_up(cur, 32)
    off_rodata = cur
    cur += rodata_buf.len

    rx_end = cur

    # RW Segment (`vaddr = foff + ELF_EXEC_RW_SKEW` (`0x10000`) -> `vaddr == foff (mod 0x10000)`!)
    rw_foff = elf_align_up(rx_end, 4096)
    rw_foff = elf_align_up(rw_foff, tls_align) if has_tls && tls_align > 4096
    rw_vaddr = rw_foff + ELF_EXEC_RW_SKEW

    cur_rw = rw_foff
    off_tdata = cur_rw
    va_tdata = off_tdata + ELF_EXEC_RW_SKEW
    cur_rw += tdata_buf.len

    cur_rw = elf_align_up(cur_rw, 8)
    off_init = cur_rw
    va_init = off_init + ELF_EXEC_RW_SKEW
    cur_rw += init_buf.len

    cur_rw = elf_align_up(cur_rw, 8)
    off_dynamic = cur_rw
    va_dynamic = off_dynamic + ELF_EXEC_RW_SKEW
    cur_rw += dynamic_bytes

    cur_rw = elf_align_up(cur_rw, 8)
    off_got = cur_rw
    va_got = off_got + ELF_EXEC_RW_SKEW
    cur_rw += got_bytes

    cur_rw = elf_align_up(cur_rw, 16)
    off_data = cur_rw
    va_data = off_data + ELF_EXEC_RW_SKEW
    cur_rw += data_buf.len

    rw_filesz = cur_rw - rw_foff
    va_bss = elf_align_up(rw_vaddr + rw_filesz, 16)
    rw_memsz = (va_bss - rw_vaddr) + bss_total

    tls_memsz = elf_align_up(tdata_buf.len, tls_align < 8 ? 8 : tls_align) + tbss_total
    tbss_off_in_tls = elf_align_up(tdata_buf.len, tls_align < 8 ? 8 : tls_align)
    tls_block_aligned = elf_align_up(tls_memsz, tls_align)

    # ---- Step 6: Assign Final Virtual Addresses of All Input Sections & Symbols ----
    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      si = 0
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k == EEXEC_TEXT
          sec.out_vaddr = off_text + sec.out_off
        elsif k == EEXEC_RODATA
          sec.out_vaddr = off_rodata + sec.out_off
        elsif k == EEXEC_TDATA
          sec.out_vaddr = sec.out_off                  # offset within TLS template!
        elsif k == EEXEC_TBSS
          sec.out_vaddr = tbss_off_in_tls + sec.out_off # offset within TLS template!
        elsif k == EEXEC_INIT_ARRAY
          sec.out_vaddr = va_init + sec.out_off
        elsif k == EEXEC_DATA
          sec.out_vaddr = va_data + sec.out_off
        elsif k == EEXEC_BSS
          sec.out_vaddr = va_bss + sec.out_off
        si += 1

      yi = 0
      while yi < obj.sym_names.size()
        shx = obj.sym_shndx[yi]
        if shx == 0xFFF1
          obj.sym_vaddr[yi] = obj.sym_val[yi]
        elsif shx > 0 && shx < obj.sections.size()
          s_o = obj.sections[shx]
          if s_o.out_kind != EEXEC_SKIP
            if s_o.ds_enabled
              s_aid = s_o.sym_to_atom[yi] ## i64
              if s_aid >= 0 && s_o.atom_live[s_aid] != 0
                obj.sym_vaddr[yi] = off_text + s_o.atom_out_off[s_aid] + (obj.sym_val[yi] - s_o.atom_starts[s_aid])
            else
              obj.sym_vaddr[yi] = s_o.out_vaddr + obj.sym_val[yi]
        yi += 1
      oi += 1

    global_vaddr = {
      "__dso_handle" => rw_vaddr,
      "_DYNAMIC"     => va_dynamic,
      "__bss_start"  => va_bss,
      "_edata"       => va_bss,
      "_end"         => va_bss + bss_total
    }
    dkeys = defined_map.keys
    di = 0
    while di < dkeys.size()
      snm = dkeys[di]
      rec = defined_map[snm]
      global_vaddr[snm] = active_objs[rec[0]].sym_vaddr[rec[1]]
      di += 1
    cvk = common_bss_off.keys
    cvi = 0
    while cvi < cvk.size()
      cnm = cvk[cvi]
      global_vaddr[cnm] = va_bss + common_bss_off[cnm]
      cvi += 1

    entry_vaddr = global_vaddr["_start"]

    # ---- Step 7: Emit `.plt`, `.got`, `.rela.plt`, `.rela.dyn`, & Patch All Relocations ----
    plt_buf = ByteBuf.new(plt_bytes + 16)
    got_buf = ByteBuf.new(got_bytes + 16)
    rela_plt_buf = ByteBuf.new(rela_plt_bytes + 16)
    rela_dyn_buf = ByteBuf.new(rela_dyn_bytes + 16)

    # Reserved GOT header `[&_dynamic, 0, 0]`
    got_buf.put_u64_le(va_dynamic)
    got_buf.put_u64_le(0)
    got_buf.put_u64_le(0)

    if n_plt > 0
      if @machine == ELF_EM_X86_64
        # PLT[0] (16 bytes): pushq got+8(%rip); jmpq *got+16(%rip); nopl 0(%rax)
        plt_buf.put_u8(0xFF); plt_buf.put_u8(0x35)
        plt_buf.put_u32_le((va_got + 8) - (off_plt + 6))
        plt_buf.put_u8(0xFF); plt_buf.put_u8(0x25)
        plt_buf.put_u32_le((va_got + 16) - (off_plt + 12))
        plt_buf.put_u8(0x0F); plt_buf.put_u8(0x1F); plt_buf.put_u8(0x40); plt_buf.put_u8(0x00)

        pi = 0
        while pi < n_plt
          psym = plt_syms[pi]
          p_va = off_plt + (pi + 1) * 16
          g_va = va_got + (3 + pi) * 8
          # jmpq *g_va(%rip)
          plt_buf.put_u8(0xFF); plt_buf.put_u8(0x25)
          plt_buf.put_u32_le(g_va - (p_va + 6))
          # pushq $pi
          plt_buf.put_u8(0x68); plt_buf.put_u32_le(pi)
          # jmpq PLT[0]
          plt_buf.put_u8(0xE9); plt_buf.put_u32_le(off_plt - (p_va + 16))

          got_buf.put_u64_le(p_va + 6)
          ds_idx = dynsym_idx_map[psym]
          rela_plt_buf.put_u64_le(g_va)
          rela_plt_buf.put_u64_le((ds_idx << 32) | ELF_R_X86_64_JUMP_SLOT)
          rela_plt_buf.put_u64_le(0)
          pi += 1
      else
        # AArch64 PLT[0] (32 bytes)
        g2_va = va_got + 16
        pd0 = ((g2_va & -4096) - (off_plt & -4096)) >> 12
        plt_buf.put_u32_le(0xA9BF7BF0)   # stp x16, x30, [sp, #-16]!
        plt_buf.put_u32_le(0x90000010 | ((pd0 & 3) << 29) | (((pd0 >> 2) & 0x7FFFF) << 5))
        plt_buf.put_u32_le(0xF9400211 | (((g2_va & 0xFFF) >> 3) << 10))
        plt_buf.put_u32_le(0x91000210 | ((g2_va & 0xFFF) << 10))
        plt_buf.put_u32_le(0xD61F0220)   # br x17
        plt_buf.put_u32_le(0xD503201F); plt_buf.put_u32_le(0xD503201F); plt_buf.put_u32_le(0xD503201F)

        pi = 0
        while pi < n_plt
          psym = plt_syms[pi]
          p_va = off_plt + 32 + pi * 16
          g_va = va_got + (3 + pi) * 8
          pdi = ((g_va & -4096) - (p_va & -4096)) >> 12
          plt_buf.put_u32_le(0x90000010 | ((pdi & 3) << 29) | (((pdi >> 2) & 0x7FFFF) << 5))
          plt_buf.put_u32_le(0xF9400211 | (((g_va & 0xFFF) >> 3) << 10))
          plt_buf.put_u32_le(0x91000210 | ((g_va & 0xFFF) << 10))
          plt_buf.put_u32_le(0xD61F0220)

          got_buf.put_u64_le(off_plt)
          ds_idx = dynsym_idx_map[psym]
          rela_plt_buf.put_u64_le(g_va)
          rela_plt_buf.put_u64_le((ds_idx << 32) | ELF_R_AARCH64_JUMP_SLOT)
          rela_plt_buf.put_u64_le(0)
          pi += 1

    # Extra `.got` entries (`GLOB_DAT` for external, `RELATIVE` for internal)
    rel_type_relative = @machine == ELF_EM_X86_64 ? ELF_R_X86_64_RELATIVE : ELF_R_AARCH64_RELATIVE
    rel_type_globdat  = @machine == ELF_EM_X86_64 ? ELF_R_X86_64_GLOB_DAT : ELF_R_AARCH64_GLOB_DAT
    rel_type_abs64    = @machine == ELF_EM_X86_64 ? CREL_X64_64 : ELF_R_AARCH64_ABS64

    gi = 0
    while gi < n_got_extra
      ge = got_syms[gi]
      gsym = ge[0]
      g_va = va_got + (3 + n_plt + gi) * 8
      gv = global_vaddr[gsym]
      if gv != nil
        got_buf.put_u64_le(gv)
        rela_dyn_buf.put_u64_le(g_va)
        rela_dyn_buf.put_u64_le(rel_type_relative)
        rela_dyn_buf.put_u64_le(gv)
      else
        got_buf.put_u64_le(0)
        ds_idx = dynsym_idx_map[gsym]
        rela_dyn_buf.put_u64_le(g_va)
        rela_dyn_buf.put_u64_le((ds_idx << 32) | rel_type_globdat)
        rela_dyn_buf.put_u64_le(0)
      gi += 1

    # Apply section relocations across all `active_objs`
    oi = 0
    while oi < active_objs.size()
      obj = active_objs[oi]
      si = 0
      while si < obj.sections.size()
        sec = obj.sections[si]
        k = sec.out_kind
        if k != EEXEC_SKIP && sec.rela_count > 0
          t_buf = k == EEXEC_TEXT ? text_buf : (k == EEXEC_INIT_ARRAY ? init_buf : data_buf)
          ri = 0
          while ri < sec.rela_count
            if sec.ds_enabled && sec.atom_live[sec.rel_atom[ri] ## i64] == 0
              ri += 1
              next
            ro = obj.base_off + sec.rela_foff + ri * 24
            r_off  = obj.bb.read_u64_le(ro)
            r_info = obj.bb.read_u64_le(ro + 8)
            r_add  = obj.bb.read_u64_le(ro + 16)
            r_sym  = (r_info >> 32) & 0xFFFFFFFF
            r_type = r_info & 0xFFFFFFFF

            boff = sec.ds_enabled ? (sec.atom_out_off[sec.rel_atom[ri] ## i64] + (r_off - sec.atom_starts[sec.rel_atom[ri] ## i64])) : (sec.out_off + r_off)
            pc   = sec.ds_enabled ? (off_text + boff) : (sec.out_vaddr + r_off)

            snm = r_sym > 0 ? obj.sym_names[r_sym] : ""
            is_loc = r_sym > 0 && obj.sym_bind[r_sym] == 0 && obj.sym_shndx[r_sym] != 0
            is_def = false
            s_va = 0
            if is_loc
              is_def = true
              s_va = obj.sym_vaddr[r_sym]
            elsif snm != "" && global_vaddr[snm] != nil
              is_def = true
              s_va = global_vaddr[snm]

            if @machine == ELF_EM_X86_64
              if r_type == 2 || r_type == 4
                dest = is_def ? (s_va + r_add) : ((off_plt + (plt_idx_map[snm] + 1) * 16) + r_add)
                t_buf.patch_u32_le(boff, dest - pc)
              elsif r_type == 9 || r_type == 41 || r_type == 42
                g_va = va_got + (3 + n_plt + got_idx_map[snm]) * 8
                t_buf.patch_u32_le(boff, (g_va + r_add) - pc)
              elsif r_type == 23
                # Local-Exec x86_64 TLS: `%fs:0` sits at `+tls_block_aligned`!
                tp_off = (s_va + r_add) - tls_block_aligned
                t_buf.patch_u32_le(boff, tp_off)
              elsif r_type == 24
                t_buf.patch_u64_le(boff, (s_va + r_add) - pc)
              elsif r_type == 10 || r_type == 11
                t_buf.patch_u32_le(boff, s_va + r_add)
              elsif r_type == 1
                if is_def
                  val64 = s_va + r_add
                  t_buf.patch_u64_le(boff, val64)
                  rela_dyn_buf.put_u64_le(pc)
                  rela_dyn_buf.put_u64_le(ELF_R_X86_64_RELATIVE)
                  rela_dyn_buf.put_u64_le(val64)
                else
                  t_buf.patch_u64_le(boff, 0)
                  ds_idx = dynsym_idx_map[snm]
                  rela_dyn_buf.put_u64_le(pc)
                  rela_dyn_buf.put_u64_le((ds_idx << 32) | CREL_X64_64)
                  rela_dyn_buf.put_u64_le(r_add)
            else
              if r_type == ELF_R_AARCH64_CALL26 || r_type == ELF_R_AARCH64_JUMP26
                dest = is_def ? (s_va + r_add) : (off_plt + 32 + plt_idx_map[snm] * 16)
                insn = t_buf.read_u32_le(boff)
                wdiff = (dest - pc) >> 2
                t_buf.patch_u32_le(boff, (insn & 0xFC000000) | (wdiff & 0x03FFFFFF))
              elsif r_type == ELF_R_AARCH64_ADR_PREL_PG_HI21
                dest = s_va + r_add
                insn = t_buf.read_u32_le(boff)
                pdiff = ((dest & -4096) - (pc & -4096)) >> 12
                t_buf.patch_u32_le(boff, (insn & 0x9F00001F) | ((pdiff & 3) << 29) | (((pdiff >> 2) & 0x7FFFF) << 5))
              elsif r_type == ELF_R_AARCH64_ADD_ABS_LO12_NC
                dest = s_va + r_add
                insn = t_buf.read_u32_le(boff)
                t_buf.patch_u32_le(boff, (insn & 0xFFC003FF) | ((dest & 0xFFF) << 10))
              elsif r_type == ELF_R_AARCH64_LDST8_LO12 || r_type == ELF_R_AARCH64_LDST16_LO12 || r_type == ELF_R_AARCH64_LDST32_LO12 || r_type == ELF_R_AARCH64_LDST64_LO12 || r_type == ELF_R_AARCH64_LDST128_LO12
                scale = r_type == 278 ? 0 : (r_type == 284 ? 1 : (r_type == 285 ? 2 : (r_type == 286 ? 3 : 4)))
                dest = s_va + r_add
                insn = t_buf.read_u32_le(boff)
                t_buf.patch_u32_le(boff, (insn & 0xFFC003FF) | (((dest & 0xFFF) >> scale) << 10))
              elsif r_type == ELF_R_AARCH64_ADR_GOT_PAGE
                g_va = va_got + (3 + n_plt + got_idx_map[snm]) * 8
                insn = t_buf.read_u32_le(boff)
                pdiff = ((g_va & -4096) - (pc & -4096)) >> 12
                t_buf.patch_u32_le(boff, (insn & 0x9F00001F) | ((pdiff & 3) << 29) | (((pdiff >> 2) & 0x7FFFF) << 5))
              elsif r_type == ELF_R_AARCH64_LD64_GOT_LO12_NC
                g_va = va_got + (3 + n_plt + got_idx_map[snm]) * 8
                insn = t_buf.read_u32_le(boff)
                t_buf.patch_u32_le(boff, (insn & 0xFFC003FF) | (((g_va & 0xFFF) >> 3) << 10))
              elsif r_type == ELF_R_AARCH64_TLSLE_HI12 || r_type == ELF_R_AARCH64_TLSLE_LO12
                tp_off = elf_align_up(16, tls_align) + s_va + r_add
                insn = t_buf.read_u32_le(boff)
                imm12 = r_type == ELF_R_AARCH64_TLSLE_HI12 ? ((tp_off >> 12) & 0xFFF) : (tp_off & 0xFFF)
                t_buf.patch_u32_le(boff, (insn & 0xFFC003FF) | (imm12 << 10))
              elsif r_type == ELF_R_AARCH64_PREL32
                t_buf.patch_u32_le(boff, (s_va + r_add) - pc)
              elsif r_type == ELF_R_AARCH64_PREL64
                t_buf.patch_u64_le(boff, (s_va + r_add) - pc)
              elsif r_type == ELF_R_AARCH64_ABS64
                if is_def
                  val64 = s_va + r_add
                  t_buf.patch_u64_le(boff, val64)
                  rela_dyn_buf.put_u64_le(pc)
                  rela_dyn_buf.put_u64_le(ELF_R_AARCH64_RELATIVE)
                  rela_dyn_buf.put_u64_le(val64)
                else
                  t_buf.patch_u64_le(boff, 0)
                  ds_idx = dynsym_idx_map[snm]
                  rela_dyn_buf.put_u64_le(pc)
                  rela_dyn_buf.put_u64_le((ds_idx << 32) | rel_type_abs64)
                  rela_dyn_buf.put_u64_le(r_add)
            ri += 1
        si += 1
      oi += 1

    # ---- Step 8: Finalize `.dynsym`, `.dynamic`, Section Indices, & Emit Complete ELF64 Binary ----
    # Assign 1-based section header indices so `.dynsym` & `SHT_RELA` `sh_link`/`sh_info` match exactly!
    #   0: NULL
    #   1: .interp
    #   2: .dynsym
    #   3: .dynstr
    #   4: .hash
    #   5: .rela.dyn
    #   6: .rela.plt
    #   7: .plt
    #   8: .text
    #   9: .rodata
    #  [opt: .tdata]
    #  [opt: .init_array]
    #  next: .dynamic
    #  next: .got
    #  next: .data
    #  next: .bss
    #  [opt: .gnu.version, .gnu.version_r]
    #  last: .shstrtab
    sh_idx_cur = 10
    sh_idx_tdata = 0
    if has_tls
      sh_idx_tdata = sh_idx_cur; sh_idx_cur += 1
    sh_idx_init = 0
    if has_init
      sh_idx_init = sh_idx_cur; sh_idx_cur += 1
    sh_idx_dynamic  = sh_idx_cur; sh_idx_cur += 1
    sh_idx_got      = sh_idx_cur; sh_idx_cur += 1
    sh_idx_data     = sh_idx_cur; sh_idx_cur += 1
    sh_idx_bss      = sh_idx_cur; sh_idx_cur += 1
    sh_idx_cur += 2 if has_versions
    sh_idx_shstrtab = sh_idx_cur; sh_idx_cur += 1
    total_shnum = sh_idx_cur

    dynsym_buf = ByteBuf.new(dynsym_bytes + 16)
    dynsym_buf.put_zeros(24)   # STN_UNDEF
    yi = 0
    while yi < dynsym_list.size()
      ds = dynsym_list[yi]
      dnm = ds[0]
      st_info = ((ds[1] & 0xF) << 4) | (ds[2] & 0xF)
      shndx = 0
      sval = 0
      if ds[3] && global_vaddr[dnm] != nil
        sval = global_vaddr[dnm]
        shndx = sval < rw_vaddr ? 8 : sh_idx_data
      dynsym_buf.put_u32_le(dynsym_str_offs[yi])
      dynsym_buf.put_u8(st_info)
      dynsym_buf.put_u8(0)
      dynsym_buf.put_u16_le(shndx)
      dynsym_buf.put_u64_le(sval)
      dynsym_buf.put_u64_le(0)
      yi += 1

    # Pad `rela_dyn_buf` to exact reserved `rela_dyn_bytes` if any duplicate/skipped reloc occurred
    if rela_dyn_buf.len < rela_dyn_bytes
      rela_dyn_buf.put_zeros(rela_dyn_bytes - rela_dyn_buf.len)

    dyn_buf = ByteBuf.new(dynamic_bytes + 16)
    li = 0
    while li < needed_str_offs.size()
      elf_put_dyn(dyn_buf, 1, needed_str_offs[li])       # DT_NEEDED
      li += 1
    elf_put_dyn(dyn_buf, 4,  off_hash)                   # DT_HASH
    elf_put_dyn(dyn_buf, 5,  off_dynstr)                 # DT_STRTAB
    elf_put_dyn(dyn_buf, 6,  off_dynsym)                 # DT_SYMTAB
    elf_put_dyn(dyn_buf, 10, dynstr_buf.len)             # DT_STRSZ
    elf_put_dyn(dyn_buf, 11, 24)                         # DT_SYMENT
    elf_put_dyn(dyn_buf, 7,  off_rela_dyn)               # DT_RELA
    elf_put_dyn(dyn_buf, 8,  rela_dyn_buf.len)           # DT_RELASZ
    elf_put_dyn(dyn_buf, 9,  24)                         # DT_RELAENT
    if rela_plt_bytes > 0
      elf_put_dyn(dyn_buf, 3,  va_got)                   # DT_PLTGOT
      elf_put_dyn(dyn_buf, 2,  rela_plt_buf.len)         # DT_PLTRELSZ
      elf_put_dyn(dyn_buf, 20, 7)                        # DT_PLTREL = DT_RELA
      elf_put_dyn(dyn_buf, 23, off_rela_plt)             # DT_JMPREL
    else
      elf_put_dyn(dyn_buf, 3,  va_got)                   # DT_PLTGOT
    if has_init
      elf_put_dyn(dyn_buf, 25, va_init)                  # DT_INIT_ARRAY
      elf_put_dyn(dyn_buf, 27, init_buf.len)             # DT_INIT_ARRAYSZ
    if has_versions
      elf_put_dyn(dyn_buf, 0x6FFFFFF0, off_versym)       # DT_VERSYM
      elf_put_dyn(dyn_buf, 0x6FFFFFFE, off_verneed)      # DT_VERNEED
      elf_put_dyn(dyn_buf, 0x6FFFFFFF, 1)                # DT_VERNEEDNUM
    elf_put_dyn(dyn_buf, 21, 0)                          # DT_DEBUG
    elf_put_dyn(dyn_buf, 30, 8)                          # DT_FLAGS = DF_BIND_NOW
    elf_put_dyn(dyn_buf, 0x6FFFFFFB, 0x08000001)         # DT_FLAGS_1 = DF_1_PIE | DF_1_NOW
    elf_put_dyn(dyn_buf, 0,  0)                          # DT_NULL

    shstr_buf = ByteBuf.new(256)
    shstr_buf.put_u8(0)
    sn_interp   = shstr_buf.put_cstr(".interp")
    sn_dynsym   = shstr_buf.put_cstr(".dynsym")
    sn_dynstr   = shstr_buf.put_cstr(".dynstr")
    sn_hash     = shstr_buf.put_cstr(".hash")
    sn_rela_dyn = shstr_buf.put_cstr(".rela.dyn")
    sn_rela_plt = shstr_buf.put_cstr(".rela.plt")
    sn_plt      = shstr_buf.put_cstr(".plt")
    sn_text     = shstr_buf.put_cstr(".text")
    sn_rodata   = shstr_buf.put_cstr(".rodata")
    sn_tdata    = has_tls ? shstr_buf.put_cstr(".tdata") : 0
    sn_init     = has_init ? shstr_buf.put_cstr(".init_array") : 0
    sn_dynamic  = shstr_buf.put_cstr(".dynamic")
    sn_got      = shstr_buf.put_cstr(".got")
    sn_data     = shstr_buf.put_cstr(".data")
    sn_bss      = shstr_buf.put_cstr(".bss")
    sn_versym   = has_versions ? shstr_buf.put_cstr(".gnu.version") : 0
    sn_verneed  = has_versions ? shstr_buf.put_cstr(".gnu.version_r") : 0
    sn_shstrtab = shstr_buf.put_cstr(".shstrtab")
    shstr_buf.align_to(8, 0)

    out = ByteBuf.new(rw_foff + rw_filesz + shstr_buf.len + total_shnum * 64 + 128)

    # 1. `Elf64_Ehdr` (64 bytes; `ET_DYN = 3` PIE)
    out.put_u8(0x7F); out.put_u8(0x45); out.put_u8(0x4C); out.put_u8(0x46)
    out.put_u8(2)                    # ELFCLASS64
    out.put_u8(1)                    # ELFDATA2LSB
    out.put_u8(1)                    # EV_CURRENT
    out.put_u8(0)                    # ELFOSABI_NONE
    out.put_zeros(8)
    out.put_u16_le(3)                # ET_DYN (PIE executable!)
    out.put_u16_le(@machine)
    out.put_u32_le(1)
    out.put_u64_le(entry_vaddr)      # e_entry = _start
    out.put_u64_le(64)               # e_phoff = 64
    out.put_u64_le(0)                # e_shoff (patched at +40 below)
    out.put_u32_le(0)                # e_flags
    out.put_u16_le(64)               # e_ehsize
    out.put_u16_le(56)               # e_phentsize
    out.put_u16_le(phnum)            # e_phnum
    out.put_u16_le(64)               # e_shentsize
    out.put_u16_le(total_shnum)      # e_shnum
    out.put_u16_le(sh_idx_shstrtab)  # e_shstrndx

    # 2. Program Headers (`Elf64_Phdr` * `phnum`)
    elf_put_phdr(out, 6, 4, 64, 64, phdr_bytes, phdr_bytes, 8)                                     # PT_PHDR
    elf_put_phdr(out, 3, 4, off_interp, off_interp, interp_buf.len, interp_buf.len, 1)             # PT_INTERP
    elf_put_phdr(out, 1, 5, 0, 0, rx_end, rx_end, ELF_EXEC_RW_SKEW)                                # PT_LOAD (RX)
    elf_put_phdr(out, 1, 6, rw_foff, rw_vaddr, rw_filesz, rw_memsz, ELF_EXEC_RW_SKEW)              # PT_LOAD (RW)
    elf_put_phdr(out, 2, 6, off_dynamic, va_dynamic, dyn_buf.len, dyn_buf.len, 8)                  # PT_DYNAMIC
    if has_tls
      elf_put_phdr(out, 7, 4, off_tdata, va_tdata, tdata_buf.len, tls_memsz, tls_align)            # PT_TLS
    elf_put_phdr(out, 0x6474E551, 6, 0, 0, 0, 0, 16)                                               # PT_GNU_STACK

    # 3. RX Segment Payloads
    out.put_buf(interp_buf)
    out.align_to(8, 0)
    out.put_buf(dynsym_buf)
    out.put_buf(dynstr_buf)
    out.align_to(4, 0)
    out.put_buf(hash_buf)
    out.align_to(8, 0)
    if has_versions
      out.put_buf(versym_buf)
      out.align_to(8, 0)
      out.put_buf(verneed_buf)
      out.align_to(8, 0)
    out.put_buf(rela_dyn_buf)
    out.put_buf(rela_plt_buf)
    out.align_to(16, 0)
    out.put_buf(plt_buf)
    out.align_to(64, 0)
    out.put_buf(text_buf)
    out.align_to(32, 0)
    out.put_buf(rodata_buf)

    # 4. Pad to `rw_foff` and emit RW Segment Payloads
    out.put_zeros(rw_foff - out.len)
    out.put_buf(tdata_buf)
    out.align_to(8, 0)
    out.put_buf(init_buf)
    out.align_to(8, 0)
    out.put_buf(dyn_buf)
    out.align_to(8, 0)
    out.put_buf(got_buf)
    out.align_to(16, 0)
    out.put_buf(data_buf)

    # 5. `.shstrtab` & `Elf64_Shdr` table
    out.align_to(8, 0)
    off_shstrtab = out.len
    out.put_buf(shstr_buf)
    out.align_to(8, 0)
    shoff_final = out.len
    out.patch_u64_le(40, shoff_final)

    elf_put_shdr(out, 0,           0,  0x0,   0,            0,            0,                0, 0,          0,  0)
    elf_put_shdr(out, sn_interp,   1,  0x2,   off_interp,   off_interp,   interp_buf.len,   0, 0,          1,  0)
    elf_put_shdr(out, sn_dynsym,   11, 0x2,   off_dynsym,   off_dynsym,   dynsym_buf.len,   3, 1,          8,  24)
    elf_put_shdr(out, sn_dynstr,   3,  0x2,   off_dynstr,   off_dynstr,   dynstr_buf.len,   0, 0,          1,  0)
    elf_put_shdr(out, sn_hash,     5,  0x2,   off_hash,     off_hash,     hash_buf.len,     2, 0,          4,  4)
    elf_put_shdr(out, sn_rela_dyn, 4,  0x2,   off_rela_dyn, off_rela_dyn, rela_dyn_buf.len, 2, 0,          8,  24)
    elf_put_shdr(out, sn_rela_plt, 4,  0x42,  off_rela_plt, off_rela_plt, rela_plt_buf.len, 2, sh_idx_got, 8,  24)
    elf_put_shdr(out, sn_plt,      1,  0x6,   off_plt,      off_plt,      plt_buf.len,      0, 0,          16, 16)
    elf_put_shdr(out, sn_text,     1,  0x6,   off_text,     off_text,     text_buf.len,     0, 0,          64, 0)
    elf_put_shdr(out, sn_rodata,   1,  0x2,   off_rodata,   off_rodata,   rodata_buf.len,   0, 0,          32, 0)
    if has_tls
      elf_put_shdr(out, sn_tdata,  1,  0x403, va_tdata,     off_tdata,    tdata_buf.len,    0, 0,          tls_align, 0)
    if has_init
      elf_put_shdr(out, sn_init,   14, 0x3,   va_init,      off_init,     init_buf.len,     0, 0,          8,  8)
    elf_put_shdr(out, sn_dynamic,  6,  0x3,   va_dynamic,   off_dynamic,  dyn_buf.len,      3, 0,          8,  16)
    elf_put_shdr(out, sn_got,      1,  0x3,   va_got,       off_got,      got_buf.len,      0, 0,          8,  8)
    elf_put_shdr(out, sn_data,     1,  0x3,   va_data,      off_data,     data_buf.len,     0, 0,          16, 0)
    elf_put_shdr(out, sn_bss,      8,  0x3,   va_bss,       off_data + data_buf.len, bss_total, 0, 0,      16, 0)
    if has_versions
      elf_put_shdr(out, sn_versym,  0x6FFFFFFF, 0x2, off_versym,  off_versym,  versym_buf.len,  2, 0,      2,  2)
      elf_put_shdr(out, sn_verneed, 0x6FFFFFFE, 0x2, off_verneed, off_verneed, verneed_buf.len, 3, 1,      8,  0)
    elf_put_shdr(out, sn_shstrtab, 3,  0x0,   0,            off_shstrtab, shstr_buf.len,    0, 0,          1,  0)

    out

  -> link_to_file(out_path)
    b = link_to_buf()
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
