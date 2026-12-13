# Reconstruct the weights of two scrambled operands from the adders
# computing low + high in a split multiplier. The bottom bit of low is
# fixed to one. Only the two positive nontriviality clauses identify
# operand membership. Gate ranges suggest where to isolate the adders.

# In each operand, look for a separate late block of gates reading
# primary inputs. Keep its clauses for probing. A wire used outside
# that block is a candidate output. Carry temporaries stay internal.
-> wassat_adder_cut(lits,offs,lens,nv,width,part,drop,side,uses) (i64[] i64[] i64[] i64 i64 i8[] i64[] i8[] i32[]) i64
  count = 0; ci = 0
  while ci < drop.size
    if lens[ci] == width-1
      count += 1
      return 0 if count > 2
      p = offs[ci]
      while p < offs[ci]+lens[ci]
        v = lits[p]; p += 1
        return 0 if v < 1 || v > 2*width || part[v] != 0
        part[v] = count
    ci += 1
  return 0 unless count == 2
  gate = i8[nv+1]; ci = 0
  while ci < drop.size
    p = offs[ci]; hi = 0; mask = 0
    while p < offs[ci]+lens[ci]
      v = lits[p]; p += 1; v = -v if v < 0
      hi = v if v > hi
      mask |= part[v]
    side[ci] = mask; drop[ci] = hi
    gate[hi] = 1 if mask != 0
    ci += 1
  split = 0; last = 2*width; v = last+1
  while v <= nv
    if gate[v] != 0
      split = v if v-last > width
      last = v
    v += 1
  return 0 if split == 0 || last-split > 4*width
  ci = 0
  while ci < drop.size
    if drop[ci] >= split && side[ci] != 0
      return 0 if side[ci] == 3
      drop[ci] = 1
    else
      side[ci] = 0; drop[ci] = 0
      p = offs[ci]
      while p < offs[ci]+lens[ci]
        v = lits[p]; p += 1; v = -v if v < 0
        uses[v] += 1
    ci += 1
  split

# Keep the short CDCL queries reproducible under both clause and
# literal shuffles. Sort each row by variable, then use stable counting
# passes from right to left for lexicographic order on signed literals.
# The key zero is reserved for a row ending before the current column.
-> wassat_adder_clauses(lits,offs,lens,nv,drop)
  sorted = i32[lits.size]; order = i32[drop.size]; tmp = i32[drop.size]
  width = 0; n = 0; ci = 0
  while ci < drop.size
    if drop[ci] == 0
      order[n] = ci; n += 1
      width = lens[ci] if lens[ci] > width
      start = offs[ci]; p = start
      while p < start+lens[ci]
        x = lits[p]; v = x < 0 ? -x : x; j = p
        while j > start
          y = sorted[j-1]; u = y < 0 ? -y : y
          break if u < v || (u == v && y <= x)
          sorted[j] = y; j -= 1
        sorted[j] = x; p += 1
    ci += 1
  counts = i32[2*nv+2]
  while width > 0
    width -= 1; k = 0
    while k < counts.size
      counts[k] = 0; k += 1
    i = 0
    while i < n
      ci = order[i]; i += 1
      key = width < lens[ci] ? nv+1+sorted[offs[ci]+width] : 0
      counts[key] += 1
    k = 1
    while k < counts.size
      counts[k] += counts[k-1]; k += 1
    while i > 0
      i -= 1; ci = order[i]
      key = width < lens[ci] ? nv+1+sorted[offs[ci]+width] : 0
      counts[key] -= 1; tmp[counts[key]] = ci
    swap = order; order = tmp; tmp = swap
  clauses = []; i = 0
  while i < n
    ci = order[i]; i += 1; p = offs[ci]; row = []
    while p < offs[ci]+lens[ci]
      row.push(sorted[p]); p += 1
    clauses.push(row)
  clauses

# Unit propagate the isolated adder with all inputs false except a and b.
# The return mask indexes the candidate outputs, in arbitrary order.
-> wassat_adder_probe(lits,offs,lens,ids,n,inputs,outputs,val,a,b) (i64[] i64[] i64[] i32[] i64 i32[] i32[] i8[] i64 i64) i64
  i = 0
  while i < val.size
    val[i] = 0; i += 1
  i = 0
  while i < inputs.size
    v = inputs[i]; val[v] = v == a || v == b ? 1 : -1; i += 1
  changed = true
  while changed
    changed = false; i = 0
    while i < n
      ci = ids[i]; i += 1
      p = offs[ci]; unit = 0; open = 0
      while p < offs[ci]+lens[ci]
        x = lits[p]; p += 1
        v = x < 0 ? -x : x
        if val[v] == 0
          open += 1; unit = x
          break if open > 1
        elsif (val[v] > 0) == (x > 0)
          open = 2
          break
      return -1 if open == 0
      if open == 1
        v = unit < 0 ? -unit : unit
        val[v] = unit > 0 ? 1 : -1
        changed = true
  mask = 0; i = 0
  while i < outputs.size
    value = val[outputs[i]]
    return -1 if value == 0
    mask |= 1 << i if value > 0
    i += 1
  mask

# From a base sum of one, toggling the high half's bottom bit changes
# two bits. Every other input toggles one output. Find the pair that
# toggles bit i, then set both to generate a carry into bit i+1.
-> wassat_adder_order(lits,offs,lens,part,side,uses,split,which,word,sum) (i64[] i64[] i64[] i8[] i8[] i32[] i64 i64 i32[] i32[]) i64
  ids = i32[side.size]; n = 0; ci = 0; live = i8[part.size]
  while ci < side.size
    if side[ci] == which
      return 0 if n >= 4096
      ids[n] = ci; n += 1
      p = offs[ci]
      while p < offs[ci]+lens[ci]
        v = lits[p]; p += 1; v = -v if v < 0
        return 0 if v < split && part[v] != which
        live[v] = 1
    ci += 1
  inputs = i32[word.size-1]; outputs = i32[sum.size]; ni = 0; no = 0; v = 1
  while v < part.size
    if part[v] == which
      return 0 if live[v] == 0 || ni >= inputs.size
      inputs[ni] = v; ni += 1
    elsif live[v] != 0 && uses[v] != 0
      return 0 if no >= outputs.size
      outputs[no] = v; no += 1
    v += 1
  return 0 unless ni == inputs.size && no == outputs.size
  val = i8[part.size]; delta = i32[ni]
  base = wassat_adder_probe(lits,offs,lens,ids,n,inputs,outputs,val,0,0)
  return 0 if base <= 0 || (base & (base-1)) != 0
  k = no-1; carry = 0; i = 0
  while i < ni
    bits = wassat_adder_probe(lits,offs,lens,ids,n,inputs,outputs,val,inputs[i],0)
    return 0 if bits < 0
    delta[i] = bits ^ base
    if (delta[i] & base) != 0
      return 0 if word[k] != 0
      word[k] = inputs[i]; carry = bits
    i += 1
  seen = 0; bit = 0; mask = base
  while bit <= k
    return 0 if mask <= 0 || (mask & (mask-1)) != 0 || (mask & seen) != 0
    seen |= mask; i = 0
    while i < no
      sum[bit] = outputs[i] if mask == (1 << i)
      i += 1
    if bit > 0 && bit < k
      # Within a matched pair try the earlier input in the low half.
      i = 0; a = 0; b = 0
      while i < ni
        if delta[i] == mask
          return 0 if b != 0
          b = a; a = inputs[i]
        i += 1
      return 0 if b == 0
      word[bit] = b; word[bit+k] = a
      carry = wassat_adder_probe(lits,offs,lens,ids,n,inputs,outputs,val,a,b) ^ base
    mask = carry; bit += 1
  1
