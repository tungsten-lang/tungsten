# Certify a pair of weighted reductions one column at a time. Each
# prefix has unary count bits. Swapping adjacent bits or replacing an
# adder's inputs by two copies of its carry and one sum bit changes
# only the intermediate prefixes. Keep the old final count in place.
use adder_conservation
use projected_drat

+ WassatAdderDRAT
  -> new(@out,nv,@deadline)
    @one = nv+1; @zero = 0-@one; @last = @one

  ro :last

  -> fresh
    @last += 1
    @last

  -> at(row,k)
    return @one if k <= 0
    k > row.size ? @zero : row[k-1]

  # z counts at least k hits, using threshold k-1 when x is true.
  # A fresh z defines a mux. For an existing z, prove the same four
  # clauses by splitting on the inputs of the old local computation.
  -> mux(z,x,lo,hi,split)
    if split == nil
      @out.clause(z,x,-lo); @out.clause(z,0-x,0-hi)
      @out.clause(0-z,x,lo); @out.clause(0-z,0-x,hi)
    else
      @out.exclude_all(split,0,[z,x,0-lo])
      @out.exclude_all(split,0,[z,0-x,0-hi])
      @out.exclude_all(split,0,[0-z,x,lo])
      @out.exclude_all(split,0,[0-z,0-x,hi])

  -> step(row,x,reuse = nil,split = nil)
    next_row = []; k = 1
    width = row.size+1
    width = reuse.size if reuse != nil && reuse.size > width
    while k <= width
      if reuse == nil
        z = fresh
        next_row.push(z)
      else
        z = at(reuse,k)
      mux(z,x,at(row,k),at(row,k-1),split)
      k += 1
    next_row

  # With x fixed, adjacent mux outputs inherit the previous ordering.
  -> ordered(row,x)
    j = 1
    while j < row.size
      @out.clause(0-row[j],row[j-1],x)
      @out.clause(0-row[j],row[j-1])
      j += 1

  -> equal(x,y,split = nil)
    return if x == y
    if split == nil
      @out.clause(0-x,y); @out.clause(x,0-y)
    else
      @out.exclude_all(split,0,[0-x,y])
      @out.exclude_all(split,0,[x,0-y])

  -> same(a,b,split = nil)
    k = 1
    while k <= a.size || k <= b.size
      equal(at(a,k),at(b,k),split)
      k += 1

  -> swap(bits,rows,j)
    x = bits[j]; y = bits[j+1]
    rows[j+1] = step(rows[j],y)
    step(rows[j+1],x,rows[j+2],[y])
    bits[j] = y; bits[j+1] = x

  # Move the operands to the front of the unconsumed suffix. A half
  # adder needs an extra slot for the second copy of its carry.
  -> compress(bits,rows,pos,xs,sum,carry)
    i = pos
    xs.each -> (x)
      j = i
      while j < bits.size && bits[j] != x
        j += 1
      return false if j == bits.size
      while j > i
        j -= 1
        swap(bits,rows,j)
      i += 1
    if xs.size == 2
      bits.push(0); rows.push(nil)
      j = bits.size-1
      while j >= pos+2
        bits[j] = bits[j-1]; rows[j+1] = rows[j]
        j -= 1
    bits[pos] = carry; bits[pos+1] = carry; bits[pos+2] = sum
    rows[pos+1] = step(rows[pos],carry)
    rows[pos+2] = step(rows[pos+1],carry)
    step(rows[pos+2],sum,rows[pos+3],xs)
    true

  # After each pair of identical inputs, thresholds 2k-1 and 2k
  # agree. Reading only the even thresholds gives the unary counter
  # for the next column, with one copy of each carry.
  -> halve(bits,rows,pos)
    carries = []; halves = [[]]; i = 0
    while i < pos
      x = bits[i]; row = rows[i+2]; half = []; k = 1
      while k <= i+2
        equal(at(row,k),at(row,k+1),[x])
        half.push(at(row,k+1))
        k += 2
      step(halves[halves.size-1],x,half,[])
      carries.push(x); halves.push(half)
      i += 2
    bit = pos == bits.size ? @zero : bits[pos]
    total = rows[bits.size]; k = 2
    while k <= total.size || k <= pos
      equal(at(total,k),at(rows[pos],k),[bit])
      k += 2
    [carries,halves,bit]

  -> reduce(state,ops,pos = 0)
    bits = state[0]; rows = state[1]
    remaining = ops.size
    while remaining > 0
      before = remaining
      ops.each -> (op)
        return nil if clock_ms() >= @deadline || bits.size > 128
        if op[2] != 0
          ok = true
          op[0].each -> (x)
            j = pos
            while j < bits.size && bits[j] != x
              j += 1
            ok = false if j == bits.size
          if ok
            return nil unless compress(bits,rows,pos,op[0],op[1],op[2])
            op[2] = 0; remaining -= 1; pos += 2
      return nil if remaining == before
    return nil if bits.size > pos+1
    halve(bits,rows,pos)

  -> append(state,x)
    bits = state[0]; rows = state[1]
    rows.push(step(rows[bits.size],x))
    bits.push(x)
    rows[bits.size]

  -> wire(x,side)
    v = @wires[side*32768+x.abs]
    x < 0 ? 0-v : v

  # An interned XOR may also occur in a different association. Only
  # replay local implementations whose outputs propagate from this cut.
  -> local(x,xs,depth)
    return true if xs.include?(x) || xs.include?(0-x)
    return false if depth == 0 || @gate[x.abs] == 0
    local(@ga[x.abs],xs,depth-1) && local(@gb[x.abs],xs,depth-1)

  -> prove(@wires,products,lowest,rank,ops,additions,units,@gate,@ga,@gb)
    @out.clause(@one)
    a = [[],[[]]]; b = [[],[[]]]
    w = 0
    while w <= rank
      products.each -> (p)
        if p[1] == w+lowest
          x = wire(p[0],0); y = wire(p[0],1)
          equal(x,y)
          same(append(a,x),append(b,y),[x])
      groups = [[],[]]
      additions.each -> (op)
        if op[1] == w
          side = op[0]; p = op[2]
          xs = []; j = 0
          while j < ops[p+1]
            xs.push(wire(ops[p+2+j],side))
            j += 1
          s = wire(ops[p+5],side); c = wire(ops[p+6],side)
          return false unless local(s,xs,10) && local(c,xs,10)
          groups[side].push([xs,s,c])
      a = reduce(a,groups[0]); b = reduce(b,groups[1])
      return false if a == nil || b == nil
      # Equal even thresholds give equal carry counts. Opposite
      # parities would then force every successive odd threshold.
      same(a[1][a[0].size],b[1][b[0].size])
      equal(a[2],b[2])
      w += 1
    return false unless a[2].abs == units[0].abs && b[2].abs == units[1].abs
    @out.clause
    true
