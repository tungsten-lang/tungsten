# Read complete ordered definitions from either flat parser. Gate slots
# (a,b,0) mean a & b and (a,b,c) mean a ? b : c. A gap is a free input.
# Require a true constant at the start and an assertion on the last gate.
-> wassat_ordered_gates(f, gate, units, deadline)
  n = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  ls = f["flat_lits"]; cs = f["flat_offs"]; cl = f["flat_lens"]
  compact = f["flat_lits_bits"] == 32
  return false if n < 3 || nc < 5 || nl < nc || units.size < 2 || gate.size < 3*(n+1)
  return false if ls.size < nl || cs.size < nc
  if compact
    return false if cs.size <= nc || cs[nc] != nl
  else
    return false if cl.size < nc
  p = 0; c = 0; last = 1; count = 0
  while c < nc
    return false if (c & 4095) == 0 && clock_ms() >= deadline
    return false if p >= nl || cs[c] != p
    size = compact ? cs[c+1]-p : cl[c]
    x = ls[p]
    if size == 1
      return false if count >= units.size || x == 0 || x.abs > n
      units[count] = x
      count += 1
      c += 1
      p += 1
      next
    return false if size != 3 || c+3 >= nc || p+7 >= nl || cs[c+1] != p+3
    y = ls[p+1]; z = ls[p+2]
    return false if x == 0 || y == 0 || z == 0
    if cs[c+2] == p+5
      # (x | y | z), (-z | -x), (-z | -y) define z = !x & !y.
      return false if !compact && (cl[c+1] != 2 || cl[c+2] != 2)
      return false if ls[p+3] != -z || ls[p+4] != -x || ls[p+5] != -z || ls[p+6] != -y
      return false if z <= last || z > n || x.abs >= z || y.abs >= z
      gate[3*z] = -x; gate[3*z+1] = -y
      last = z
      c += 3
      p += 7
    else
      # (-v | y | z), (-v | -y | t) and their converses under
      # each selector value define v = if y then t else z.
      return false if c+4 >= nc || p+12 >= nl || cs[c+2] != p+6 || cs[c+3] != p+9
      return false if !compact && (cl[c+1] != 3 || cl[c+2] != 3 || cl[c+3] != 3)
      v = -x; t = ls[p+5]
      return false if ls[p+3] != x || ls[p+4] != -y || ls[p+6] != v || ls[p+9] != v
      a = ls[p+7] == y && ls[p+8] == -z && ls[p+10] == -y && ls[p+11] == -t
      b = ls[p+7] == -y && ls[p+8] == -t && ls[p+10] == y && ls[p+11] == -z
      return false if !a && !b
      return false if v <= last || v > n || t == 0 || y.abs >= v || z.abs >= v || t.abs >= v
      gate[3*v] = y; gate[3*v+1] = t; gate[3*v+2] = z
      last = v
      c += 4
      p += 12
  last == n && p == nl && count == units.size && units[0] == 1 && units[count-1].abs == n && cs[nc-1] == nl-1
