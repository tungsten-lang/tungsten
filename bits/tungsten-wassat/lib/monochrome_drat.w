# A failed choice in the hitting-set search proves the disjunction of
# the negated decisions on its path. A short monochromatic scope excludes
# its last vertex by propagation. The earlier siblings exclude themselves
# by their path clauses. Thus a failed target is a propagation conflict,
# even when its last remaining candidate was forced several levels up.
use monochrome_cover
use projected_drat

-> wassat_monochrome_drat(f,writer,deadline)
  n = f["nvars"]; scopes = f["flat_ncl"]
  return false if n < 4 || n > 252 || scopes < 2 || scopes > 32768
  ls = f["flat_lits"]; os = f["flat_offs"]; ns = f["flat_lens"]
  offs = i64[scopes+1]; elems = i64[f["flat_nlits"]]
  forbid = i8[scopes]; widths = i64[2]; seen = i32[n+1]
  s = 0; used = 0
  while s < scopes
    size = ns[s]; start = os[s]
    return false if size < 3 || size > 28
    sign = ls[start] > 0 ? 1 : 0
    return false if widths[sign] != 0 && widths[sign] != size
    widths[sign] = size; forbid[s] = sign
    i = 0
    while i < size
      x = ls[start+i]
      v = sign == 1 ? x : 0-x
      return false if v < 1 || v > n || seen[v] == s+1
      seen[v] = s+1; elems[used] = v-1; used += 1; i += 1
    s += 1; offs[s] = used
  return false if widths[0] == widths[1]
  color = widths[1] < widths[0] ? 1 : 0
  width = widths[color]
  return false if width != 3 && width != 4

  # Keep original variable numbers, with no reflection or component
  # renaming. The leading byte enables recording. Each decision then
  # contributes its vertex on descent and a zero on successful return.
  index = i64[n]
  n.times -> (i) index[i] = i
  m = i64[18]; m[2] = 250000000; m[10] = deadline
  trace = u8[1]
  status = wassat_mcover_component(i8[n],offs,elems,forbid,i64[scopes],index,i64[n],0,n,scopes,color,width,m,trace)
  return false unless status == -1

  writer.marker("c wassat tree\n")
  path = []; i = 1
  while i < trace.size
    return false if (i & 65535) == 0 && clock_ms() >= deadline
    x = trace[i]
    if x == 0
      writer.row(path)
      path.pop
    else
      path.push(color == 1 ? x : 0-x)
    i += 1
  writer.clause
  true
