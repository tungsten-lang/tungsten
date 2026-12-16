# Binary matrix products. Change the unknown basis by adding one
# coordinate to another under a Boolean control, with the inverse
# change on the other factor. A pair of dot product terms then changes
# by the same bit. Prove this locally and carry it through the XORs.
use projected_drat
use tensor_bound

+ WassatRankDRAT
  -> new(@formula, @out, @deadline)
    @nv = @formula["nvars"]; @last = @nv
    @a = []; @b = []; @dots = []; @history = []

  -> product(x,y)
    @last += 1; z = @last
    @out.clause(-z,x); @out.clause(-z,y); @out.clause(z,-x,-y)
    z

  -> plus(x,y)
    @last += 1; z = @last
    @out.clause(z,x,-y); @out.clause(z,-x,y)
    @out.clause(-z,x,y); @out.clause(-z,-x,-y)
    z

  # The first child makes the other decision unit when the parent
  # clause is tested. Only the first child needs a separate addition.
  -> branches(row,xs,i)
    if i < xs.size
      x = xs[i]; child = row+[x]
      branches(child,xs,i+1)
      @out.row(child)
      branches(row+[0-x],xs,i+1)

  -> derive(row,xs)
    branches(row,xs,0)
    @out.row(row)

  # y = x XOR delta, with zero denoting an unchanged wire.
  -> relate(x,y,delta,xs,guard = 0)
    row = guard == 0 ? [] : [guard]
    if delta == 0
      derive(row+[x,0-y],xs); derive(row+[0-x,y],xs)
    else
      derive(row+[x,y,0-delta],xs); derive(row+[0-x,0-y,0-delta],xs)
      derive(row+[0-x,y,delta],xs); derive(row+[x,0-y,delta],xs)

  -> dot(a,b)
    terms = []; sums = []; k = 0
    while k < @width
      x = product(a[k],b[k])
      terms.push(x); sums.push(k == 0 ? x : plus(sums[k-1],x))
      k += 1
    [terms,sums]

  -> value(cell)
    cell[1][@width-1]

  -> move(old,a,b,s,d,g)
    # a[d] and b[s] have already changed. a[s] and b[d] are
    # untouched. Between the two positions exactly one delta is live.
    delta = product(g,product(a[s],b[d]))
    carry = 0; terms = old[0]; sums = old[1]; k = 0
    while k < @width
      if k == s || k == d || carry != 0
        x = terms[k]
        if k == s || k == d
          terms[k] = product(a[k],b[k])
          common = k == s ? a[s] : b[d]
          relate(x,terms[k],delta,[common,g])
          carry = carry == 0 ? delta : 0
        if k == 0
          sums[k] = terms[k]
        else
          cur = plus(sums[k-1],terms[k])
          relate(sums[k],cur,carry,carry == 0 ? [x,delta] : [x])
          sums[k] = cur
      k += 1

  -> change(s,d,g,p)
    before = []; i = 0
    while i < @size
      a = @a[i]; b = @b[i]
      before.push([a[d],b[s]])
      a[d] = plus(a[d],product(g,a[s]))
      b[s] = plus(b[s],product(g,b[d]))
      i += 1
    @history.push([s,d,g,before]) if @size == @width
    i = p
    while i < @size
      j = @size == @width ? 0 : p
      while j < @size
        move(@dots[i][j],@a[i],@b[j],s,d,g)
        j += 1
      i += 1

  # Preserve the rows already reduced to unit vectors. Their dot
  # products fix the corresponding coordinates of every row of B.
  -> reduce
    p = 0
    while p < @width
      return false if clock_ms() >= @deadline
      row = @a[p]; h = p+1
      while h < @width
        pivot = row[p]; x = row[h]
        change(h,p,0-pivot,p)
        derive([0-x,row[p]],[pivot])
        change(p,h,x,p)
        derive([0-row[h]],[x])
        h += 1
      # B[p] is zero on all earlier coordinates. The diagonal
      # product is one, forcing the only remaining pivot to be one.
      @out.clause(row[p])
      h = 0
      while h < p && @size == @width
        x = row[h]
        change(p,h,x,p)
        derive([0-row[h]],[x])
        h += 1
      j = @size == @width ? 0 : p
      while j < @size
        y = @b[j][p]
        @out.clause(j == p ? y : 0-y)
        j += 1
      p += 1
    true

  # The tensor recognizer checks parity by cancellation. Also require
  # that setting all product wires exposes every parity gate by UP.
  -> exposed(ls,os,start,outputs)
    known = {}
    outputs.each -> (x) known[x.abs] = true
    i = 0
    while i < @width-2
      off = os[start+4*(@width+i)]; j = 0; missing = 0
      while j < 3
        v = ls[off+j].abs
        unless known.has_key?(v)
          return false if missing != 0
          missing = v
        j += 1
      known[missing] = true
      i += 1
    true

  # Find a permutation minor of order t+1 in a flattening of a sum
  # of t products. The row indexed by two axes uses ANDs of their
  # factors. The other axis supplies the column vectors.
  -> tensor(meta)
    @width = meta[3]; @size = @width+1
    return false if @width > 12
    ls = @formula["flat_lits"]; os = @formula["flat_offs"]; ns = @formula["flat_lens"]
    nc = @formula["flat_ncl"]; stride = 8*(@width-1); cells = nc / stride
    factors = i32[3*cells*@width]; bits = i8[cells]; labels = i32[3*cells]; dims = i64[3]
    return false unless wassat_tensor_equations(ls,os,ns,@nv,nc,@width,factors,bits)
    return false unless wassat_tensor_axes(factors,@width,cells,labels,dims)
    d = meta[5]; u = (d+1)%3; v = (d+2)%3
    count = dims[u]*dims[v]
    ids = i64[cells]; rows = i64[count]; i = 0
    while i < cells
      r = labels[3*i+u]*dims[v]+labels[3*i+v]; c = labels[3*i+d]
      ids[r*dims[d]+c] = i
      rows[r] |= 1 << c if bits[i] != 0
      i += 1
    cols = []; selected = []; taken = 0; r = 0
    while r < count && cols.size < @size
      mask = rows[r]
      if mask > 0 && (mask & (mask-1)) == 0 && (taken & mask) == 0
        taken |= mask; c = cttz(mask)
        selected.push(r); cols.push(c)
        base = 3*@width*ids[r*dims[d]+c]; a = []; b = []; k = 0
        while k < @width
          a.push(factors[base+d*@width+k])
          b.push(product(factors[base+u*@width+k],factors[base+v*@width+k]))
          k += 1
        @a.push(a); @b.push(b)
      r += 1
    return false if @a.size != @size
    i = 0
    while i < @size
      line = []; j = 0
      while j < @size
        start = stride*ids[selected[j]*dims[d]+cols[i]]
        cell = dot(@a[i],@b[j]); outputs = []; k = 0
        while k < @width
          z = 0-ls[os[start+4*k]]
          relate(z,cell[0][k],0,[])
          outputs.push(z); k += 1
        return false unless exposed(ls,os,start,outputs)
        x = value(cell)
        derive([i == j ? x : 0-x],outputs)
        line.push(cell); j += 1
      @dots.push(line); i += 1
    return false unless reduce
    @out.clause
    true

  -> prove
    meta = i64[6]
    if wassat_tensor_refute(@formula["flat_lits"],@formula["flat_offs"],@formula["flat_lens"],@nv,@formula["flat_ncl"],meta)
      return tensor(meta)
    inverse
