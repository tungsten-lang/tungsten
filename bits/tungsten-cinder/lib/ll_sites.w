# The return address of every call that has a source position, so an uncaught error can say which line it came
# from without the program doing anything for it while it runs.
#
# The compiler attaches `!w.at !{i32 LINE, i32 COLUMN}` to a call (`ll_call_site`), and a third operand,
# `!"PATH"`, when the call is not in the file its function starts in. `LLInst.at` carries that
# through the optimizer and the inliner. The assembler records it after the call instruction as an entry of
# kind `CREL_SITE` in its relocation list, which already travels with the code from worker processes, and the
# writer collects the entries in `sites`. Nothing is added to the code.
#
# `__w_pc_table` replaces the empty one in the module (compiler/lib/emitter/analysis.w), which
# core/runtime/exceptions_io.w reads:
#   u64 number of functions, u64 address of the rows, u64 address of the names
#   per function, in no particular order: u64 address, u32 first row, u32 number of rows
# A row is u32 return address - function address, u32 line, u32 column, u32 offset of the name of the function
# whose source holds the call, or of `=` and the path of its file. Rows of a function are in address order.
use ./buf
use ./macho64
use ./elf64

-> ll_emit_site_table(writer, is_macho)
  sites = writer.sites
  n = sites.size()
  return nil if n == 0
  rows = ByteBuf.new(n * 16 + 16)
  names = ByteBuf.new(4096)
  name_off = {}
  fns = []   # [name, first row, rows]
  cur = nil
  i = 0
  while i < n
    s = sites[i]
    if cur == nil || cur[0] != s[0]
      cur = [s[0], i, 0]
      fns.push(cur)
    cur[2] = cur[2] + 1
    off = name_off[s[2]]
    if off == nil
      off = names.len
      name_off[s[2]] = off
      names.put_cstr(s[2])
    rows.put_u32_le(s[1])
    rows.put_u32_le(s[3] >> 12)
    rows.put_u32_le(s[3] & 4095)
    rows.put_u32_le(off)
    i += 1

  writer.rodata.align_to(8, 0)
  rows_at = writer.rodata.len
  writer.rodata.put_buf(rows)
  names_at = writer.rodata.len
  writer.rodata.put_buf(names)
  buf = is_macho ? writer.const_data : writer.data
  buf.align_to(8, 0)
  at = buf.len
  if is_macho
    writer.define_sym("__w_pc_rows", MSEC_CONST, rows_at, MSYM_LOCAL)
    writer.define_sym("__w_pc_names", MSEC_CONST, names_at, MSYM_LOCAL)
    writer.define_sym("__w_pc_table", MSEC_DATA_CONST, at, MSYM_LOCAL)
  else
    writer.define_sym("__w_pc_rows", ESEC_RODATA, rows_at, rows.len, ESYM_LOCAL, ESTT_OBJECT)
    writer.define_sym("__w_pc_names", ESEC_RODATA, names_at, names.len, ESYM_LOCAL, ESTT_OBJECT)
    writer.define_sym("__w_pc_table", ESEC_DATA, at, 24 + fns.size() * 16, ESYM_LOCAL, ESTT_OBJECT)
  buf.put_u64_le(fns.size())
  ll_put_site_ptr(writer, buf, is_macho, "__w_pc_rows")
  ll_put_site_ptr(writer, buf, is_macho, "__w_pc_names")
  i = 0
  while i < fns.size()
    f = fns[i]
    ll_put_site_ptr(writer, buf, is_macho, f[0])
    buf.put_u32_le(f[1])
    buf.put_u32_le(f[2])
    i += 1
  nil

-> ll_put_site_ptr(writer, buf, is_macho, sym)
  if is_macho
    writer.add_const_ptr_reloc(buf.len, sym, 0)
  else
    writer.add_data_ptr_reloc(buf.len, sym, 0)
  buf.put_u64_le(0)
  nil
