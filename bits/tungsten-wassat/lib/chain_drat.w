# Lift the monotone formula chain argument into the original CNF.
# Define internal nodes by extension, then transport truth through
# one selector layer at a time, from the leaves back up to the root.
use formula_chain
use projected_drat

+ WassatChainDRAT
  -> new(@formula,@out,@deadline)
    @last = @formula["nvars"]

  -> layer(t)
    levels = []; h = 0
    while h <= @depth
      levels.push([]); h += 1
    i = 0
    while i < @width
      levels[@depth].push(1+t*@width+i); i += 1
    h = @depth-1
    while h >= 0
      sign = h%2 == 0 ? 1 : -1
      i = 0
      while i < levels[h+1].size
        @last += 1; z = @last; children = []; j = 0
        while j < @fan
          x = sign*levels[h+1][i+j]; children.push(x)
          @out.clause(z,-x); j += 1
        @out.row(children,0-z)
        levels[h].push(sign*z); i += @fan
      h -= 1
    levels

  -> transport(before,after,level,i,base)
    a = 0
    while a < @fan
      b = 0
      while b < @fan
        guard = base+wassat_chain_pair(a,b)
        src = @fan*i+(level%2 == 0 ? a : b)
        dst = @fan*i+(level%2 == 0 ? b : a)
        h = @depth-1
        while h > level
          span = before[h].size/before[level+1].size
          j = 0
          while j < span
            @out.clause(0-guard,0-before[h][src*span+j],after[h][dst*span+j])
            j += 1
          h -= 1
        b += 1
      # The same symmetric selector covers forward choices at OR
      # nodes and backward choices at AND nodes.
      if level%2 == 0
        @out.clause(0-before[level+1][@fan*i+a],after[level][i])
      else
        @out.clause(0-before[level][i],after[level+1][@fan*i+a])
      a += 1

  -> prove
    m = i64[32]
    return false unless wassat_chain_refute(@formula,m,i64[2],@deadline) == -1
    @depth = m[4]; @fan = m[5]; @width = m[7]
    pairs = @fan*(@fan+1)/2; gates = (@width-1)/(@fan-1)
    old = layer(0); @out.clause(old[0][0])
    t = 0
    while t < m[6]*@depth
      return false if clock_ms() >= @deadline
      cur = layer(t+1); level = @depth-1-(t%@depth)
      i = 0
      while i < old[level].size
        base = m[8]+1+((t/@depth)*gates+(old[level].size-1)/(@fan-1)+i)*pairs
        transport(old,cur,level,i,base)
        i += 1
      h = level
      while h >= 0
        i = 0
        while i < old[h].size
          @out.clause(0-old[h][i],cur[h][i]); i += 1
        h -= 1
      @out.clause(cur[0][0])
      old = cur; t += 1
    @out.clause
    true
