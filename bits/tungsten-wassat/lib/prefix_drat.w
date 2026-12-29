# Unary counters on a growing prefix. Each call adds the same input to
# a node and exactly one of its children.
+ WassatPrefixDRAT
  ro :last

  -> new(@out,@one)
    @last = @one

  -> threshold(row,k)
    return @one if k <= 0
    k <= row.size ? row[k-1] : 0-@one

  -> fresh
    @last += 1
    @last

  -> advance(old,x,limit)
    row = []; k = 1
    while k <= old.size+1 && k <= limit
      a = threshold(old,k); b = threshold(old,k-1)
      z = fresh
      @out.clause(z,-a); @out.clause(z,-b,-x)
      @out.clause(-z,a,b); @out.clause(-z,a,x)
      if k > 1
        prev = row[k-2]
        @out.clause(-z,prev,x); @out.clause(-z,prev)
      row.push(z); k += 1
    row

  # If both children have at most p and q true inputs respectively,
  # the parent has at most p+q. On x=false use the previous prefix's
  # same inequality. On x=true decrease the affected child's bound by
  # one. A missing threshold denotes the constant false.
  -> combine(old,a,b,x,limit,left,right)
    row = advance(old,x,limit)
    p = 0
    while p <= left && p < row.size
      l = threshold(a,p+1); q = 0
      while q <= right && p+q < row.size
        r = threshold(b,q+1); z = row[p+q]
        @out.clause(-z,l,r,x); @out.clause(-z,l,r)
        q += 1
      p += 1
    row
