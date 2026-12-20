# Certify the two graphs used by trace_prefix. The first graph
# normalizes the original signed gates. The second computes the
# projected checks with word comparisons pushed through mux banks.
# Only primary inputs are shared between the two extension graphs.
use trace_prefix
use projected_drat

+ WassatTraceDRAT
  -> new(@out)

  -> begin_graph(@n,@base)
    # Monotone extension IDs let the checker retain just the newest
    # pivot's occurrence lists. The projected gates interleave with
    # equivalence literals, so keep their IDs in a separate table.
    @one = @n+1; @last = @one
    @mapped = i32[2*@n+1]
    @out.clause(@one)
    @next = @base
    @bits = {}

  -> wire(x)
    return @one if x == 0
    return 0-@one if x > @m
    return x if x.abs < @base
    x > 0 ? x+@one : x-@one

  # Projected index 1 is true. The remaining pins are shifted by one.
  -> projected(x)
    return x*@one if x.abs == 1
    if x.abs <= @base
      return x > 0 ? x-1 : x+1
    wassat_tp_edge(@mapped,x)

  -> conjunction(z,a,b)
    @out.clause(z,0-a,0-b)
    @out.clause(0-z,a); @out.clause(0-z,b)

  # Only prove the implications licensed by the input polarity.
  # If a common predicate was factored out, fix the selector first.
  -> gate(g,st,v,z,mode)
    @m = st[0]
    while @next <= @m
      conjunction(wire(@next),wire(g[2*@next]),wire(g[2*@next+1]))
      @next += 1
    t = wire(z)
    if (mode & 2) != 0
      @out.clause(0-v,t,wire(st[2])) if st[2] != 0
      @out.clause(0-v,t)
    if (mode & 4) != 0
      @out.clause(v,0-t,wire(st[2])) if st[2] != 0
      @out.clause(v,0-t)

  # Guard i is the disjunction of checks i through the end. A later
  # guard implies all earlier guards, so each earlier lemma is still
  # available when the projection encounters a shared subexpression.
  -> suffixes(@m,checks)
    @last = @one+@m
    @next = @base+1
    @guards = []
    row = []
    checks.each -> (v)
      @guards.push(0)
      row.push(wire(v))
    @out.row(row)
    i = checks.size
    suffix = 0-@one
    while i > 0
      i -= 1; @last += 1
      conjunction(@last,0-row[i],0-suffix)
      suffix = 0-@last
      @guards[i] = suffix
    @out.clause(suffix)

  -> stage(i)
    @guard = @guards[i]

  -> shifted(x)
    return x*@one if x.abs == 1
    wire(x > 0 ? x-1 : x+1)

  # Replay the equality forest before using any frozen pin. A
  # comparison of equal or opposite inputs needs a split on one bit.
  -> links(i,st,j)
    stage(i)
    while j < st[0]
      p = 3+3*j
      a = shifted(st[p]); b = shifted(st[p+1])
      if st[p+2] != 0
        x = shifted(st[p+2])
        @out.clause(0-@guard,0-a,b,x)
        @out.clause(0-@guard,a,0-b,x)
      @out.clause(0-@guard,0-a,b)
      @out.clause(0-@guard,a,0-b)
      j += 1

  -> sync(g,top)
    while @next <= top
      @last += 1; @mapped[@next] = @last
      conjunction(projected(@next),projected(g[2*@next]),projected(g[2*@next+1]))
      @next += 1

  -> bind(v,z)
    a = wire(v); b = projected(z)
    @out.clause(0-@guard,0-a,b)
    @out.clause(0-@guard,a,0-b)

  # One canonical equivalence literal for a pair of source bits.
  -> equality(x,y)
    a = wire(x); b = wire(y)
    return @one if a == b
    return 0-@one if a == 0-b
    key = (a+4*@n)*(8*@n+1)+b
    return @bits[key] if @bits.has_key?(key)
    @last += 1; z = @last
    @out.clause(z,a,b); @out.clause(z,0-a,0-b)
    @out.clause(0-z,a,0-b); @out.clause(0-z,0-a,b)
    @bits[key] = z
    z

  -> imply(a,b,x)
    @out.clause(0-@guard,0-a,b,x)
    @out.clause(0-@guard,0-a,b)

  -> match_bit(x,y,v)
    q = equality(x,y); a = wire(v)
    imply(q,a,wire(x))
    imply(a,q,wire(x))

  -> leaf(x,y,v)
    imply(equality(x,y),projected(v),wire(x))

  # If the bank selector chooses this arm, equality on one parent
  # bit implies equality on the child bit and conversely. Fix x to
  # propagate through both comparisons and resolve it out afterwards.
  -> arm(a,b,x,guard)
    @out.row([0-@guard,0-a,b,x],guard)
    @out.clause(0-@guard,0-a,b,guard)

  -> compare(xs,ys,branch,z)
    v = projected(z); row = [v,0-@guard]
    i = 0
    while i < xs.size
      x = wire(xs[i])
      q = equality(xs[i],ys[i])
      row.push(0-q)
      if branch == nil
        imply(v,q,x)
      else
        c = wire(branch[0])
        arm(q,equality(xs[i],branch[1][i]),x,0-c)
        arm(q,equality(xs[i],branch[2][i]),x,c)
        arm(v,q,x,c)
        arm(v,q,x,0-c)
        @out.clause(0-@guard,0-v,q)
      i += 1
    @out.row(row,wire(branch[0])) if branch != nil
    @out.row(row)

  # Each check implies its suffix guard. Transfer the disjunction
  # to the projected graph so shared units there are also RUP.
  -> link(v,z)
    @out.clause(0-wire(v),projected(z))

  -> start(solver,live,n,@nv,outputs)
    row = []
    outputs.each -> (z) row.push(projected(z))
    @out.row(row)
    @forward = i32[@last+1]
    v = 1
    while v <= n
      @forward[projected(v)] = live[v] if live[v] != 0
      v += 1
    @out.start_case(0)
    @out.flush
    solver.stream_proofs(nil,@out.segment)

  # Retain the learned database between checks, but only keep one
  # slice of the temporary proof. Drop deletions during translation.
  -> transfer(solver,done)
    solver.flush_proof_sinks
    solver.close_proof_sinks
    @out.lift(@forward,@nv)
    if done
      @out.clause
    else
      @out.start_case(0)
      solver.stream_proofs(nil,@out.segment)
