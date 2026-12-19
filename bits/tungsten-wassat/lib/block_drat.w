# Select one column per row. Under a selector exactly d columns remain
# for d rows and each column can be used only once. The number of rows
# choosing the upper half therefore has the parity of the available
# upper columns. Cross-group exclusions constrain the same bits in pairs.
use block_parity
use residue_drat

+ WassatResidueDRAT
  -> block_or(xs)
    z = fresh
    @out.row(xs,0-z)
    xs.each -> (x) @out.clause(z,0-x)
    z

  # A small pigeonhole proof under the selector and the requested row
  # bits. With at most one column left, propagation finishes the proof.
  -> overfull(rows,depth,cols,used,guard)
    if depth+1 < cols.size
      i = 0
      while i < cols.size
        mask = 1 << i
        if (mask & used) == 0
          x = @columns[rows[depth]][cols[i]]
          overfull(rows,depth+1,cols,used | mask,guard+[0-x])
        i += 1
    @out.row(guard)

  -> half_limit(first,d,high,cols,selector)
    mask = 0
    while mask < (1 << d)
      if popcount(mask) == cols.size+1
        guard = [0-selector]; rows = []; j = 0
        while j < d
          if (mask & (1 << j)) != 0
            rows.push(first+j)
            x = @bits[first+j]
            guard.push(high ? 0-x : x)
          j += 1
        overfull(rows,0,cols,0,guard)
      mask += 1

  -> block_rows(g,first,ci)
    d = @degree[g]; offset = @start[g]; width = @columns[first].size
    buckets = []; b = offset
    while b < @start[g+1]
      buckets.push([]); b += 1
    i = 0
    while i < @lens[ci]
      return false if clock_ms() >= @deadline
      s = @lits[@offs[ci]+i]
      allowed = ((1 << width)-1) ^ @forbid[s*@rows+@active[first]]
      part = ctz(allowed) / (2*d)
      buckets[part].push(s)
      lo = []; hi = []; j = 0
      while j < 2*d
        col = part*2*d+j
        if (allowed & (1 << col)) != 0
          if j < d
            lo.push(col)
          else
            hi.push(col)
        j += 1
      half_limit(first,d,true,hi,s)
      half_limit(first,d,false,lo,s)
      i += 1
    flags = []; part = 0
    buckets.each -> (bucket)
      z = block_or(bucket)
      @blocks.push(z); flags.push(z)
      i = 0
      while i < d
        j = 0
        while j < width
          @out.clause(0-z,0-@columns[first+i][j]) if j / (2*d) != part
          j += 1
        i += 1
      value = @parity[offset+part]; mask = 0
      while (value == 1 || value == 2) && mask < (1 << d)
        if (popcount(mask) & 1) != value-1
          row = []; j = 0
          while j < d
            x = @bits[first+j]
            row.push((mask & (1 << j)) == 0 ? x : 0-x)
            j += 1
          bucket.each -> (s) @out.row(row,0-s)
          @out.row(row,0-z)
        mask += 1
      part += 1
    @out.row(flags)
    true

  # Prove each forbidden bit pair by splitting on the first row's
  # original choice. Both block flags are assumptions of the lemma.
  -> pair_mask(p,q,a,b)
    g = @group[p]; h = @group[q]
    m = @degree[g]; n = @degree[h]
    left = (a-@start[g])*2*m; right = (b-@start[h])*2*n
    result = 0; u = 0
    while u < 2
      v = 0
      while v < 2
        ok = false; i = 0
        while i < m && !ok
          x = @columns[p][left+u*m+i]
          bad = @forbid[x*@rows+@active[q]]
          j = 0
          while j < n && !ok
            ok = (bad & (1 << (right+v*n+j))) == 0
            j += 1
          i += 1
        if ok
          result |= 1 << (u ^ v)
        else
          guard = [0-@blocks[a],0-@blocks[b],u == 0 ? @bits[p] : 0-@bits[p],v == 0 ? @bits[q] : 0-@bits[q]]
          i = 0
          while i < m
            @out.row(guard,0-@columns[p][left+u*m+i])
            i += 1
          @out.row(guard)
        v += 1
      u += 1
    if result == 0
      @out.clause(0-@blocks[a],0-@blocks[b],@bits[p])
      @out.clause(0-@blocks[a],0-@blocks[b])
    result

  # Add the guarded XOR equations to a sparse tree. The XOR gates
  # are unconditional. Each equation is used only under its block flags.
  -> block_sum(guard)
    base = 1
    while base < @bits.size
      base *= 2
    tree = i64[2*base]; parity = 0; first = 0; g = 0
    while g < @groups
      mask = @parity[@chosen[g]]
      return false if mask != 1 && mask != 2
      parity ^= mask-1
      xs = []; i = 0
      while i < @degree[g]
        x = @bits[first]; xs.push(x)
        toggle(tree,base+first,x)
        first += 1; i += 1
      split(xs,0,guard+[parity == 1 ? tree[1] : 0-tree[1]])
      g += 1
    p = 0
    while p < @bits.size
      q = @mate[p]
      if q != 0
        a = @chosen[@group[p]]; b = @chosen[@group[q]]
        mask = @pair[p][a*@side+b]
        return false if mask != 1 && mask != 2
        parity ^= mask-1
        toggle(tree,base+p,@bits[p]); toggle(tree,base+q,@bits[q])
        row = guard
        row = guard+[parity == 1 ? tree[1] : 0-tree[1]] if tree[1] != 0
        return false if tree[1] == 0 && parity == 0
        split([@bits[p],@bits[q]],0,row)
      p += 1
    tree[1] == 0 && parity == 1

  -> select_blocks(g,guard)
    return false if clock_ms() >= @deadline
    return block_sum(guard) if g == @groups
    a = @start[g]
    while a < @start[g+1]
      ok = @parity[a] != 0; j = 0
      while j < g && ok
        ok = @rel[a*@side+@chosen[j]] != 0
        j += 1
      if ok
        @chosen[g] = a
        return false unless select_blocks(g+1,guard+[0-@blocks[a]])
      a += 1
    @out.row(guard)
    true

  -> blocks(first,sizes,@active,total,@group,@degree,@start,@forbid,@rel,@parity,selectors,@mate,@groups)
    @lits = @formula["flat_lits"]; @offs = @formula["flat_offs"]; @lens = @formula["flat_lens"]
    @rows = first.size; @side = @start[@groups]
    @bits = []; @columns = []; @blocks = []; @pair = []
    p = 0
    while p < total
      d = @degree[@group[p]]
      return false if d > 7 || @side > 128
      r = @active[p]; lo = []; hi = []; xs = []; j = 0
      while j < sizes[r]
        x = @lits[@offs[first[r]]+j]
        xs.push(x)
        if (j / d)%2 == 0
          lo.push(x)
        else
          hi.push(x)
        j += 1
      z = block_or(hi)
      @out.row(lo,z)
      @bits.push(z); @columns.push(xs); @pair.push(i8[@side*@side])
      p += 1
    g = 0; p = 0
    while g < @groups
      return false unless block_rows(g,p,selectors[g])
      p += @degree[g]; g += 1
    p = 0
    while p < total
      q = @mate[p]
      if q != 0
        g = @group[p]; h = @group[q]; a = @start[g]
        while a < @start[g+1]
          b = @start[h]
          while b < @start[h+1]
            @pair[p][a*@side+b] = pair_mask(p,q,a,b)
            b += 1
          a += 1
      p += 1
    @chosen = i32[@groups]
    select_blocks(0,[])
