# A word is the tuple of depths chosen by a key. Project the chart
# onto a selector for each legal word and a flag for each lock and
# depth. A lock accepts a word exactly when it contains all its bits.
use keychart_bound
use projected_drat

# Emit the decision path in postorder. After disproving every sibling
# except the last, the key's word clause forces the last choice. It
# therefore needs neither a guard literal nor a separate proof step.
# Only use domain removals which propagate in the projected formula.
-> wassat_chart_tree(st, grants, words, inside, supersets, open, denied, domains, left, level, guard, depth, bytes, path) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64[] i64 u8[] String) bool
  return false if left == 0
  if (st[4] & 4095) == 0 && clock_ms() >= st[5]
    return false
  st[4] += 1
  key = wassat_chart_pick(st,grants,domains,left,level,false) ## i64
  choices = domains[level*st[0]+key] ## i64
  choices &= st[56] if level == 0
  left ^= 1 << key
  while choices != 0
    index = ctz(choices) ## i64
    choices &= choices-1
    guard[depth] = 0-st[57]-key*st[3]-index
    next_depth = depth ## i64
    next_depth += 1 if choices != 0
    if wassat_chart_extend(st,words,grants,inside,supersets,open,denied,domains,left,level,key,index)
      return false unless wassat_chart_tree(st,grants,words,inside,supersets,open,denied,domains,left,level+1,guard,next_depth,bytes,path)
    if choices != 0
      if st[58] >= 1048576
        return false unless wassat_append_bytes_n(path,bytes,st[58])
        st[58] = 0
      st[58] = wassat_drat_put(bytes,st[58],bytes.size,guard,0,depth+1,0)
      return false if st[58] < 0
  true

+ WassatChartDRAT
  -> new(@out,@deadline)

  -> fresh
    @last += 1
    @last

  -> positions(mask)
    bits = []
    while mask != 0
      bits.push(ctz(mask))
      mask &= mask-1
    bits

  # With all selectors false, resolve the ternary choices from the
  # last position to the first. Invalid jumps propagate immediately.
  -> exhaust(xs,base,d,prev,path)
    if d < @stride
      v = 0
      while v < 3
        if (v-prev).abs <= 1
          exhaust(xs,base,d+3,v,path+[0-base-d-v])
        v += 1
    @out.row(xs+path)

  -> select
    rows = []
    @n.times -> (k)
      base = 1+@st[8+k]*@stride
      row = []
      @count.times -> (j)
        x = fresh
        row.push(x); clause = [x]
        @bits[j].each -> (d)
          @out.clause(0-x,base+d)
          clause.push(0-base-d)
        @out.row(clause)
      exhaust(row,base,0,1,[])
      rows.push(row)
    rows

  -> add(row,g)
    if g != 0
      @out.row(row,g); @out.row(row,0-g)
    @out.row(row)

  # At each conditional renaming, both cofactors already have these
  # clauses on the old wires. Re-establish them on the new wires.
  -> project(rows,flags,g)
    @n.times -> (k)
      add(rows[k],g) if g != 0
      @locks.times -> (l)
        allow = (@grants[k] & (1 << l)) != 0
        @count.times -> (j)
          x = rows[k][j]
          reject = [0-x]
          @bits[j].each -> (d)
            y = flags[l][d]
            if allow
              add([0-x,y],g)
            else
              reject.push(0-y)
          add(reject,g) unless allow

  -> rename(d,op)
    pos = d/3; v = d%3
    v = 2-v if (op & 1) != 0
    pos = @stride/3-1-pos if (op & 2) != 0
    3*pos+v

  -> mux(g,x,y)
    z = fresh
    @out.clause(-z,-g,y); @out.clause(z,-g,-y)
    @out.clause(-z,g,x); @out.clause(z,g,-x)
    z

  # Reverse positions and/or reflect depths to minimize the first
  # key's word. Define each switch from the initial selectors, so
  # at most one transformation is enabled. No symmetry assumption
  # is made about extra clauses outside the projection.
  -> orient(rows,flags,anchor)
    original = rows[anchor]
    perm = []; best = i64[@count]; which = i64[@count]
    @count.times -> (j) best[j] = @words[j]
    4.times -> (op)
      map = []
      @count.times -> (j)
        w = 0
        @bits[j].each -> (d) w |= 1 << rename(d,op)
        if w < best[j]
          best[j] = w; which[j] = op
        i = 0
        while i < @count && @words[i] != w
          i += 1
        map.push(i)
      perm.push(map)
    op = 1
    while op <= 3
      g = fresh; row = [0-g]
      @count.times -> (j)
        if which[j] == op
          row.push(original[j])
          @out.clause(g,0-original[j])
      @out.row(row)
      @boundary = @last
      @n.times -> (k)
        xs = []
        @count.times -> (j) xs.push(mux(g,rows[k][j],rows[k][perm[op][j]]))
        rows[k] = xs
      @locks.times -> (l)
        ys = []
        @stride.times -> (d) ys.push(mux(g,flags[l][d],flags[l][rename(d,op)]))
        flags[l] = ys
      project(rows,flags,g)
      op += 1
    @count.times -> (j)
      if (@st[56] & (1 << j)) == 0
        y = rows[anchor][j]
        original.each -> (x) @out.clause(0-x,0-y)
        @out.clause(0-y)

  # Forward and backward propagation through every partition of a
  # word. If a denied word lacks two depths, an authorized key that
  # would supply both must be excluded, even when neither depth alone
  # has been excluded.
  -> subsets(rows,flags,hits)
    @locks.times -> (l)
      hit = i64[hits.size]; m = 1
      while m < hits.size
        if hits[m] != 0
          if (m & (m-1)) == 0
            hit[m] = flags[l][ctz(m)]
          else
            z = fresh; hit[m] = z
            positions(m).each -> (d) @out.clause(0-z,flags[l][d])
            row = [z]
            positions(m).each -> (d) row.push(0-flags[l][d])
            @out.row(row)
            a = (m-1) & m
            while a > m-a
              @out.clause(z,0-hit[a],0-hit[m-a])
              @out.clause(0-z,hit[a]); @out.clause(0-z,hit[m-a])
              a = (a-1) & m
        m += 1
      @n.times -> (k)
        @count.times -> (j)
          z = hit[@words[j]]
          @out.clause(0-rows[k][j],(@grants[k] & (1 << l)) == 0 ? 0-z : z)

  -> prove(f)
    nc = f["flat_ncl"]; @last = f["nvars"]
    return false if nc < 32 || nc > 100000 || @last > 100000 || f["flat_lits_bits"] == 32
    @st = i64[59]; @grants = i64[48]; @words = i64[64]
    return false unless wassat_chart_read(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc,@grants,@st)
    @n = @st[0]; @locks = @st[1]; @stride = @st[2]
    @st[56] = wassat_chart_words(@stride,@words,@st)
    @count = @st[3]; @bits = []
    @count.times -> (j) @bits.push(positions(@words[j]))
    rows = select; flags = []
    @locks.times -> (l)
      line = []
      @stride.times -> (d) line.push(1+@st[7]+l*@stride+d)
      flags.push(line)
    project(rows,flags,0)
    size = 1 << @stride; inside = i64[size]; supersets = i64[size]
    wassat_chart_subsets(@st,@words,inside,supersets)
    left = (1 << @n)-1; domains = i64[(@n+1)*@n]
    @n.times -> (k) domains[k] = (1 << @count)-1
    anchor = wassat_chart_pick(@st,@grants,domains,left,0,false)
    orient(rows,flags,anchor)
    subsets(rows,flags,supersets)
    @out.flush
    return false unless wassat_append_text(@out.path,"c wassat separate [@boundary]\n")
    @out.start_prefix
    @st[5] = @deadline; @st[57] = rows[0][0]
    open = i64[(@n+1)*@locks]; denied = i64[(@n+1)*@locks]
    buf = u8[1049600]
    return false unless wassat_chart_tree(@st,@grants,@words,inside,supersets,open,denied,domains,left,0,i64[@n],0,buf,@out.path)
    return false unless wassat_append_bytes_n(@out.path,buf,@st[58])
    @out.clause
    true
