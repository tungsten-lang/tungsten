# Check the bounded floating-point operations against the original CNF.
# All words are little-endian arrays of SAT literals, with 1 denoting true.
# Local definitions introduce only fresh, total Boolean functions. They
# cannot by themselves restrict an assignment of the original variables.
use float_products
use float_guards
use float_bound

+ WassatFloatWords
  -> new(@graph,@owner,@deadline)
    @clauses = wassat_query_box(@owner)
    @ids = wassat_query_i32(@owner,@graph.n+1)
    @steps = []
    @valid = true

  -> clause(c)
    wassat_query_keep(@owner,c,8*c.size)
    @clauses.push(c)

  -> both(x,y)
    return -1 if x == -1 || y == -1 || x == 0-y
    return y if x == 1 || x == y
    return x if y == 1
    @size += 1
    v = @size
    self.clause([0-v,x])
    self.clause([0-v,y])
    self.clause([v,0-x,0-y])
    v

  -> either(x,y)
    0-self.both(0-x,0-y)

  -> different(x,y)
    return -1 if x == y
    return 1 if x == 0-y
    return (0-x)*y if x.abs == 1 || y.abs == 1
    @size += 1
    v = @size
    self.clause([v,x,0-y])
    self.clause([v,0-x,y])
    self.clause([0-v,x,y])
    self.clause([0-v,0-x,0-y])
    v

  -> choose(t,x,y)
    return x if x == y || t == 1
    return y if t == -1
    return 0-self.different(t,x) if x == 0-y
    return self.both(0-t,y) if x == -1
    return self.either(t,y) if x == 1
    return self.both(t,x) if y == -1
    return self.either(0-t,x) if y == 1
    @size += 1
    v = @size
    self.clause([v,0-t,0-x])
    self.clause([0-v,0-t,x])
    self.clause([v,t,0-y])
    self.clause([0-v,t,y])
    v

  -> constant(value,n)
    word = []
    j = 0
    while j < n
      word.push(((value >> j) & 1) != 0 ? 1 : -1)
      j += 1
    word

  -> part(x,at,n)
    word = []
    j = 0
    while j < n
      word.push(x[at+j])
      j += 1
    word

  -> extend(x,n,sign = false)
    pad = sign ? x[x.size-1] : -1
    word = []
    j = 0
    while j < n
      word.push(j < x.size ? x[j] : pad)
      j += 1
    word

  -> nonzero(x)
    t = -1
    x.each -> (v)
      t = self.either(t,v)
    t

  -> select_word(t,x,y)
    word = []
    j = 0
    while j < x.size
      word.push(self.choose(t,x[j],y[j]))
      j += 1
    word

  -> add(x,y,subtract = false)
    carry = subtract ? 1 : -1
    word = []
    j = 0
    while j < x.size
      a = x[j]
      b = subtract ? 0-y[j] : y[j]
      diff = self.different(a,b)
      word.push(self.different(carry,diff))
      carry = self.choose(diff,carry,a)
      j += 1
    word

  -> less(x,y,signed = false)
    t = -1
    j = 0
    while j < x.size
      t = self.choose(self.different(x[j],y[j]),y[j],t)
      j += 1
    signed ? self.different(t,self.different(x[j-1],y[j-1])) : t

  -> shift(x,count,right)
    word = x
    j = 0
    while j < count.size
      delta = right ? 1 << j : 0-(1 << j)
      tmp = []
      k = 0
      while k < x.size
        p = k+delta
        tmp.push(p >= 0 && p < x.size ? word[p] : -1)
        k += 1
      word = self.select_word(count[j],tmp,word)
      j += 1
    word

  -> source(base,n)
    x = []
    j = 0
    while j < n
      v = @ids[base+j]
      @valid = false if v == 0
      x.push(v)
      j += 1
    x

  # Check every bit of a proposed auxiliary word before using it to
  # justify any subsequent range assumption.
  -> check(id,expected)
    actual = self.source(@graph.start[id],expected.size)
    diff = []
    j = 0
    while j < expected.size
      diff.push(self.different(actual[j],expected[j]))
      j += 1
    @steps.push([id,diff])
    actual

  -> unpack(e,m)
    nz = self.nonzero(e)
    exp = self.add(self.add(e,self.extend([0-nz],8)),self.constant(-127,8))
    mant = self.part(m,0,23)
    mant.push(nz)
    [exp,mant]

  # Binary search for the highest set bit. The count for zero is w-1.
  -> leading(x)
    depth = x.size == 48 ? 6 : 5
    value = self.extend(x,1 << depth)
    code = self.constant(0,depth)
    k = depth
    while k > 0
      k -= 1
      h = 1 << k
      top = self.part(value,h,h)
      code[k] = self.nonzero(top)
      value = self.select_word(code[k],top,self.part(value,0,h))
    self.add(self.constant(x.size-1,depth),code,true)

  -> normalize(id,x,ex,adjust)
    w = x.size
    p = w == 48 ? 10 : 9
    count = self.leading(x)
    up = self.shift(x,count,false)
    biased = self.add(self.extend(ex,p,true),self.constant(adjust,p))
    exp = self.add(biased,self.extend(count,p),true)
    gap = self.add(self.constant(-126,p),exp,true)
    sub = self.less(self.constant(0,p),gap,true)
    actual = self.check(id,self.select_word(sub,self.constant(-127,p),exp))
    cap = self.constant(w-1,p)
    amount = self.select_word(self.less(gap,cap),gap,cap)
    down = self.check(id+1,self.extend(amount,w))
    m = self.check(id+2,self.select_word(sub,self.shift(up,down,true),up))
    # Round to nearest, ties to even.
    high = self.part(m,w-24,24)
    sticky = self.nonzero(self.part(m,0,w-25))
    inc = self.both(m[w-25],self.either(sticky,high[0]))
    rounded = self.add(self.extend(high,25),self.extend([inc],25))
    result = self.add(actual,self.extend([rounded[24]],p))
    normal = self.either(rounded[23],rounded[24])
    frac = self.part(rounded,0,23)
    overflow = self.both(self.either(normal,self.nonzero(frac)),0-self.less(result,self.constant(128,p),true))
    flag = self.check(id+3,[overflow])
    e = self.select_word(normal,self.add(self.part(result,0,8),self.constant(127,8)),self.constant(0,8))
    # Use the finite range lemma only AFTER the four checks above.
    # Magnitudes stay below 71, so the biased exponent is at most 133.
    @steps.push([0-id,[0-flag[0],0-self.less(self.constant(133,8),e)]])
    [e,frac]

  -> multiply(id,term)
    x = self.source(@graph.input+32*term[0],32)
    fields = self.unpack(self.part(x,23,8),self.part(x,0,23))
    raw = []
    term[4].each -> (wire)
      if wire == -1
        raw.push(-1)
      else
        v = @ids[wire.abs]
        @valid = false if v == 0
        raw.push(wire > 0 ? v : 0-v)
    result = self.normalize(id,raw,fields[0],term[2])
    result.push(term[3] == 1 ? 0-x[31] : x[31])
    result

  -> accumulate(id,prev,term,initial = -1)
    sign = initial
    a = self.constant(-126,8)
    u = self.constant(0,24)
    if prev != nil
      sign = prev[2]
      fields = self.unpack(prev[0],prev[1])
      a = fields[0]
      u = fields[1]
    other = term[2]
    fields = self.unpack(term[0],term[1])
    d = fields[0]
    v = fields[1]
    low = self.less(a,d,true)
    ex = self.check(id,self.select_word(low,d,a))
    diff = self.add(a,d,true)
    delta = self.check(id+1,self.select_word(low,self.add(self.constant(0,8),diff,true),diff))
    big = self.check(id+2,self.select_word(low,v,u))
    small = self.check(id+3,self.select_word(low,u,v))
    limit = self.constant(26,8)
    shift = self.select_word(self.less(delta,limit),delta,limit)
    amt = self.check(id+4,self.extend(shift,24))
    # The verified shift is at most 26. Retain the low six bits.
    sh = self.part(amt,0,6)
    hi = self.extend([-1,-1,-1]+big,29)
    left = self.add(self.constant(26,6),sh,true)
    sticky = self.nonzero(self.shift(small,left,false))
    shifted = self.shift([-1,-1]+small,sh,true)
    lo = self.extend([sticky]+shifted,29)
    same = 0-self.different(sign,other)
    total = self.check(id+5,self.select_word(same,self.add(hi,lo),self.add(hi,lo,true)))
    negative = total[28]
    negated = self.add(self.constant(0,29),total,true)
    value = self.check(id+6,self.select_word(negative,negated,total))
    polarity = self.check(id+7,[self.choose(low,other,sign)])
    result = self.normalize(id+8,value,ex,2)
    result.push(self.different(polarity[0],negative))
    result

  -> inputs
    @size = @graph.local(0,@ids,@clauses,@owner)
    j = 0
    while j < @graph.width
      x = self.source(@graph.input+32*j,31)
      # IEEE binary32 encodings in magnitude order, through +10.
      bad = self.less(self.constant(1092616192,31),x)
      @steps.push([0,[bad]])
      j += 1
    self.verify

  -> inequality(r,row)
    @size = @graph.local(65536 | (1 << r),@ids,@clauses,@owner)
    products = []
    j = 0
    while j < @graph.width
      x = self.source(@graph.input+32*j,31)
      self.clause([0-self.less(self.constant(1092616192,31),x)])
      j += 1
    j = @graph.width
    while j > 0
      j -= 1
      products.push(self.multiply(@graph.product(r,j),row[0][j]))
    sum = nil
    j = 0
    while j < @graph.width
      sum = self.accumulate(@graph.adder(r,j),sum,products[@graph.width-1-j],@graph.initial_sign)
      j += 1
    # Negative magnitudes run in descending order. Both encodings of
    # zero compare on the same side of the nonzero bound.
    sign = sum[2]
    word = []
    magnitude = sum[1]+sum[0]
    magnitude.each -> (bit)
      word.push(self.different(bit,sign))
    word.push(0-sign)
    bound = self.constant(row[1] ^ (row[1] >= 2147483648 ? 4294967295 : 2147483648),32)
    bad = row[2] ? self.less(bound,word) : self.less(word,bound)
    @steps.push([0,[bad]])
    self.verify

  -> verify
    return false unless @valid && clock_ms() < @deadline
    solver = Wassat.new(@size,@clauses,WASSAT_PROOF_NONE)
    solver.disable_walk
    solver.disable_inprocess
    begin
      i = 0
      while i < @steps.size
        step = @steps[i]
        j = 0
        while j < step[1].size
          lit = step[1][j]
          unit = lit
          if step[0] >= 0
            return false if clock_ms() >= @deadline
            result = solver.solve_assuming_budget([lit],200000)
            if result["status"] != -1
              wassat_prof_note("float query inconclusive field=[step[0]] lit=[lit] status=[result["status"]]")
              return false
            unit = 0-lit
          z = solver.install_pruning_clause([unit],false,true)
          j += 1
        i += 1
    ensure
      z = solver.release_arenas
    true

-> wassat_fp_verify(graph,r,row,deadline)
  owner = wassat_query_storage()
  ok = false
  begin
    query = WassatFloatWords.new(graph,owner,deadline)
    ok = r < 0 ? query.inputs : query.inequality(r,row)
  ensure
    z = wassat_query_destroy(owner)
  ok

# Search only proposes the layout, words, coefficients and combination.
# Nothing can close the original until the input bounds, multiplier cuts
# and every row in that combination have been established.
-> wassat_float_refute(formula,deadline,guarded = false)
  n = formula["nvars"]
  return false if n < 3 || n > 1000000 || clock_ms() >= deadline
  return false if formula["flat_ncl"] < n || formula["flat_ncl"] > 6*n
  graph = guarded ? WassatGuardedFloat.new(formula) : WassatFloatCircuit.new(formula)
  return false unless graph.layout
  if guarded
    return false unless graph.project && graph.circuit
  return false unless wassat_fp_verify(graph,-1,nil,deadline)
  rows = graph.recover(deadline)
  return false if rows == nil
  certificate = []
  subset = wassat_fp_support(rows,graph.width,certificate)
  return false if subset == nil
  return false unless wassat_fp_verify_products(graph,rows,deadline)
  k = 0
  while k < subset.size
    r = subset[k]
    return false unless wassat_fp_verify(graph,r,rows[r],deadline)
    wassat_prof_note("float_bound verified row=[r]")
    k += 1
  if guarded && env("WASSAT_FLOAT_WITNESS") == "1"
    graph.witness(rows,subset,certificate[0])
  clock_ms() < deadline
