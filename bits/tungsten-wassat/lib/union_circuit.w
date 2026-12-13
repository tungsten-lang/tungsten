# SAT-only proposal for circuits computing every all-but-one union.
# The synthesis variables are sorted bit sets. Every set is the union
# of two smaller sets or singleton inputs. The requested outputs have
# one bit missing and can be formed in one final union.
use model_proposal

# Keep distinct internal wires in descending lexicographic order.
-> wassat_union_insert(words, count, value, width) (i64[] i64 i64 i64) i64
  return count if popcount(value) < 2 || popcount(value) >= width-1
  i = 0 ## i64
  while i < count && words[i] > value
    i += 1
  return count if i < count && words[i] == value
  return -1 if count >= words.size
  j = count ## i64
  while j > i
    words[j] = words[j-1]
    j -= 1
  words[i] = value
  count+1

# Merge adjacent inputs, recursively compute complements of the pairs,
# then add the sibling back. An unpaired input passes through unchanged.
-> wassat_union_tree(inputs, outputs, words, count, width) (i64[] i64[] i64[] i64 i64) i64
  n = inputs.size ## i64
  if n == 2
    outputs[0] = inputs[1]
    outputs[1] = inputs[0]
    return count
  pairs = i64[(n+1) / 2]
  rest = i64[pairs.size]
  i = 0 ## i64
  while i < n
    x = inputs[i] ## i64
    x |= inputs[i+1] if i+1 < n
    pairs[i / 2] = x
    count = wassat_union_insert(words,count,x,width)
    return -1 if count < 0
    i += 2
  count = wassat_union_tree(pairs,rest,words,count,width)
  return -1 if count < 0
  i = 0
  while i < n
    x = rest[i / 2] | (pairs[i / 2] ^ inputs[i])
    outputs[i] = x
    count = wassat_union_insert(words,count,x,width)
    return -1 if count < 0
    i += 1
  count

# A flag asserting a lexicographic comparison guards one clause per
# column. The most significant column has two data literals, the others
# also have a prefix flag. A data bit occurs once per opposing operand,
# whereas each prefix occurs in only one comparison clause.
-> wassat_union_roles(lits, offs, lens, nc, unit, asserted, freq) (i64[] i64[] i64[] i64 i8[] i64[] i64[]) i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 1
      x = lits[offs[ci]] ## i64
      unit[x < 0 ? -x : x] = x < 0 ? -1 : 1
    ci += 1
  bits = 0 ## i64
  ci = 0
  while ci < nc
    if lens[ci] == 3 || lens[ci] == 4
      off = offs[ci] ## i64
      j = off ## i64
      while j < off+lens[ci]
        x = lits[j]
        v = x < 0 ? -x : x ## i64
        if unit[v]*x < 0
          if asserted[ci] != 0
            asserted[ci] = 0
            break
          asserted[ci] = v
        j += 1
      if asserted[ci] != 0
        j = off
        while j < off+lens[ci]
          x = lits[j]
          v = x < 0 ? -x : x
          if v != asserted[ci]
            freq[v] += 1
            bits += 1 if freq[v] == 3
          j += 1
    ci += 1
  bits

# Recover data polarity from repeated OR gates on pairs of operands.
# XOR definitions occur in balanced polarities and cancel in this vote.
# Their outputs also mark the leaves of the prefix conjunctions.
-> wassat_union_index(lits, offs, lens, nc, nv, asserted, freq, phase, leaf, head, links) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i8[] i64[] i64[]) i64
  ci = 0 ## i64
  while ci < nc
    off = offs[ci] ## i64
    if lens[ci] == 2
      j = 0 ## i64
      while j < 2
        key = nv-lits[off+j] ## i64
        links[2*ci+j] = head[key]
        head[key] = 2*ci+j+1
        j += 1
    elsif lens[ci] == 3 && asserted[ci] == 0
      aux = 0 ## i64
      j = off
      while j < off+3
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        if freq[v] < 3
          if aux != 0
            aux = 0
            break
          aux = v
        j += 1
      if aux != 0
        leaf[aux] = 1
        j = off
        while j < off+3
          x = lits[j]
          v = x < 0 ? -x : x
          phase[v] += x < 0 ? -1 : 1 if v != aux
          j += 1
    ci += 1
  0

# The number of equality leaves implied by a prefix is the number
# of more significant columns. Follow signed binary implications.
-> wassat_union_depth(lits, offs, nv, unit, leaf, head, links, queue, seen, stamp, root) (i64[] i64[] i64 i8[] i8[] i64[] i64[] i64[] i64[] i64 i64) i64
  return 0 if root == 0
  queue[0] = root
  seen[nv+root] = stamp
  front = 0 ## i64
  back = 1 ## i64
  count = 0 ## i64
  visits = 0 ## i64
  while front < back
    x = queue[front] ## i64
    front += 1
    if leaf[x < 0 ? -x : x] != 0
      count += 1
    else
      e = head[nv+x]-1 ## i64
      while e >= 0
        visits += 1
        return -1 if visits > 512
        y = lits[offs[e / 2]+1-e%2] ## i64
        if seen[nv+y] != stamp && unit[y < 0 ? -y : y] == 0
          seen[nv+y] = stamp
          queue[back] = y
          back += 1
        e = links[e]-1
  count

# In all-pairs descending comparisons the number of times a bit is on
# the smaller side gives its operand index. Check the entire rectangle.
-> wassat_union_columns(lits, offs, lens, nc, nv, width, unit, asserted, freq, phase, inputs) (i64[] i64[] i64[] i64 i64 i64 i8[] i64[] i64[] i64[] i64[]) bool
  head = i64[2*nv+1]
  links = i64[2*nc]
  leaf = i8[nv+1]
  wassat_union_index(lits,offs,lens,nc,nv,asserted,freq,phase,leaf,head,links)
  seen = i64[2*nv+1]
  queue = i64[513]
  rank = i64[nv+1]
  column = i64[nv+1]
  ci = 0 ## i64
  while ci < nc
    if asserted[ci] != 0
      pos = 0 ## i64
      neg = 0 ## i64
      root = 0 ## i64
      j = offs[ci] ## i64
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        if freq[v] >= 3
          if x*phase[v] > 0
            pos = v
          else
            neg = v
        elsif v != asserted[ci]
          root = -x
        j += 1
      if pos != 0 && neg != 0
        rank[neg] += 1
        bit = width-wassat_union_depth(lits,offs,nv,unit,leaf,head,links,queue,seen,ci+1,root) ## i64
        return false if bit < 1 || bit > width
        return false if column[pos] != 0 && column[pos] != bit
        return false if column[neg] != 0 && column[neg] != bit
        column[pos] = bit
        column[neg] = bit
    ci += 1
  v = 1
  while v <= nv
    if freq[v] >= 3
      return false if column[v] == 0 || phase[v] == 0
      k = rank[v]*width+column[v]-1 ## i64
      return false if k >= inputs.size || inputs[k] != 0
      inputs[k] = phase[v] > 0 ? v : -v
    v += 1
  true

-> wassat_union_model(formula, max_width, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 100000 || nc < 1 || nc > 600000
  return nil if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  # The largest definition chooses an unordered pair of earlier
  # wires, including singleton inputs. Its own flag adds one literal.
  wires = 2
  while wires < 96 && 1+wires*(wires-1) / 2 < max_width
    wires += 1
  return nil if 1+wires*(wires-1) / 2 != max_width
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  unit = i8[nv+1]
  asserted = i64[nc]
  freq = i64[nv+1]
  bits = wassat_union_roles(lits,offs,lens,nc,unit,asserted,freq)
  width = 5
  while width <= 32 && width*(wires+1-width) != bits
    width += 1
  terms = wires+1-width
  return nil if width > 32 || terms < width || clock_ms() >= deadline
  words = i64[terms]
  single = i64[width]
  i = 0
  while i < width
    single[i] = 1<<i
    i += 1
  return nil if wassat_union_tree(single,i64[width],words,0,width) != terms
  inputs = i64[bits]
  phase = i64[nv+1]
  return nil unless wassat_union_columns(lits,offs,lens,nc,nv,width,unit,asserted,freq,phase,inputs)
  values = i8[nv+1]
  i = 0
  while i < bits
    x = inputs[i]
    on = (words[i / width] & (1<<(i%width))) != 0
    values[x < 0 ? -x : x] = on == (x > 0) ? 1 : -1
    i += 1
  model = wassat_proposal_complete(formula,values,deadline)
  return nil if model == nil
  {"lane": "union_circuit", "model": model, "meta": [width,terms]}
