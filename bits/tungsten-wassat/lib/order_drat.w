# Project a word sorting miter through a common unsigned threshold T.
# Choose the smaller member of the first unequal output pair for T.
# Copies and muxes preserve [word > T]. Comparators are constrained
# only when their operands lie on opposite sides of the threshold.
use projection
use circuit_miters

+ WassatOrderDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]; @last = @nv

  -> base(i)
    @plan[4+2*@n+i]

  -> conjunction(xs)
    @last += 1; z = @last
    xs.each -> (x) @out.clause(-z,x)
    opposites = xs.map -> (x) 0-x
    @out.row(opposites,z)
    z

  # Priority encoders for the first differing bit, MSB first in each
  # pair. Two selectors at that bit encode the two possible directions.
  -> selectors
    @choices = []; @groups = []; earlier = []; d0 = @nv-@n-@n*@k
    i = 0
    while i < @n
      a = @plan[4+2*i]; b = @plan[5+2*i]
      group = []; j = @k-1
      while j >= 0
        d = d0+i*@k+j
        prefix = earlier.map -> (x) 0-x
        u = base(a)+j; v = base(b)+j
        x = conjunction(prefix+[d,u,-v])
        y = conjunction(prefix+[d,-u,v])
        @choices.push([x,a,b,j]); @choices.push([y,b,a,j])
        group.push(x); group.push(y)
        row = earlier+[-d,x,y]
        @out.row(row,u); @out.row(row)
        earlier.push(d); j -= 1
      @groups.push(0-conjunction(group.map -> (x) 0-x))
      i += 1
    earlier.each -> (d) @out.row(@groups,-d)
    @out.row(@groups)

  # The selectors are pairwise inconsistent by unit propagation, so
  # defining each bit of T by guarded equivalences is a RAT extension.
  -> thresholds
    @last += 1; @out.clause(@last); zero = 0-@last
    bits = []; j = 0
    while j < @k
      @last += 1; t = @last; bits.push(t)
      @choices.each -> (c)
        x = c[0]; v = base(c[2])+j
        @out.clause(-t,-x,v); @out.clause(t,-x,-v)
      j += 1
    @above = i64[@plan[2]]; i = 0
    while i < @plan[2]
      # At a tie, retain the comparison of the less significant bits.
      prev = zero; j = 0
      while j < @k
        a = base(i)+j; b = 0-bits[j]; @last += 1; z = @last
        @out.clause(z,-a,-b); @out.clause(-z,a,b)
        @out.clause(z,-a,-prev); @out.clause(-z,a,prev)
        @out.clause(z,-b,-prev); @out.clause(-z,b,prev)
        prev = z; j += 1
      @above[i] = prev; i += 1

  # Split only on tied high bits. For a comparison, an unequal bit
  # determines either the comparator or the order of the predicates.
  # A copy (or a mux with a fixed select) propagates the other input.
  -> split(row,a,b,j)
    if j >= 0
      u = a+j
      if b != 0
        v = b+j
        split(row+[u,v],a,b,j-1); @out.row(row,u)
        split(row+[-u,-v],a,b,j-1); @out.row(row,-u)
      else
        split(row+[u],a,0,j-1)
        split(row+[-u],a,0,j-1)
    @out.row(row)

  -> transfer(dst,src,guard)
    x = @above[dst]; y = @above[src]
    rows = [[x,-y],[-x,y]]
    rows.each -> (r)
      r.push(guard) if guard != 0
      split(r,base(src),0,@k-1)
      @projection.add(r)

  -> project
    scalar = i8[@nv+1]; p = 4+2*@n+@plan[2]; i = 0
    while i < @plan[3]
      return false if clock_ms() >= @deadline
      op = @plan[p]; dst = @plan[p+1]; a = @plan[p+2]; b = @plan[p+3]
      if op == 1
        transfer(dst,a,0)
      elsif op == 2
        transfer(dst,b,a); transfer(dst,@plan[p+4],-a)
      elsif op == 3
        x = @above[a]; y = @above[b]
        rows = [[-x,y,dst],[x,-y,-dst]]
        rows.each -> (r)
          split(r,base(a),base(b),@k-1)
          @projection.add(r)
      else
        scalar[dst] = 1
      i += 1; p += 5
    wassat_formula_clauses(@formula).each -> (c)
      m = 0
      c.each -> (x) m = x.abs if x.abs > m
      @projection.add(c) if scalar[m] != 0
    @choices.each -> (c)
      q = c[0]; a = c[1]; b = c[2]
      # T equals b. For a, only the bits above the selected one can tie.
      split([-q,0-@above[b]],base(b),0,@k-1)
      split([-q,@above[a]],base(b)+c[3]+1,0,@k-2-c[3])
    i = 0
    while i < @n
      x = @above[@plan[4+2*i]]; y = @above[@plan[5+2*i]]
      @projection.add([0-@groups[i],x,y])
      @projection.add([0-@groups[i],-x,-y])
      i += 1
    @projection.add(@groups)
    @projection.solve(@deadline,2000000)

  -> prove
    nc = @formula["flat_ncl"]
    return false if @nv < 32 || @nv > 50000 || nc < 2 || nc > 200000
    lits = @formula["flat_lits"]; offs = @formula["flat_offs"]; lens = @formula["flat_lens"]
    return false unless lens[nc-1] == 1 && lits[offs[nc-1]] == @nv
    @plan = i64[6*@nv+20]
    return false if wassat_word_sort_decode(lits,offs,lens,@nv,nc,@plan) == 0
    @n = @plan[0]; @k = @plan[1]
    return false if @k > 8
    selectors
    thresholds
    @projection = WassatProjection.new(@out,@last)
    project
