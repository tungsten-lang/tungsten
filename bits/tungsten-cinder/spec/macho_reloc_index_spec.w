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

check_reloc_index()
<< "Cinder Mach-O relocation checks passed"
