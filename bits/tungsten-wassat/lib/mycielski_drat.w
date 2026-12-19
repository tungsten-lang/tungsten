# Replace every vertex in the apex color with its shadow's color.
# Adjacent vertices cannot both switch. Each fold preserves a proper
# coloring of the smaller graph and reserves another distinct color.
use mycielski
use projected_drat

+ WassatMycielskiDRAT
  -> new(@formula,@out,@deadline)
    @last = @formula["nvars"]

  -> conjunction(bits)
    @last += 1; z = @last; back = [z]
    bits.each -> (x)
      @out.clause(-z,x)
      back.push(0-x)
    @out.row(back)
    z

  -> cover(v,k,row)
    if k < 3
      x = @labels[1+3*v+k]
      cover(v,k+1,row+[x]); cover(v,k+1,row+[0-x])
    @out.row(row)

  -> initial(v)
    row = []
    8.times -> (d)
      if (@labels[0] & (1 << d)) != 0
        bits = []
        3.times -> (k)
          x = @labels[1+3*v+k]
          bits.push((d & (1 << k)) == 0 ? 0-x : x)
        row.push(conjunction(bits))
    cover(v,0,row)
    row

  -> exclude(a,b)
    @colors.times -> (d) @out.clause(0-a[d],0-b[d])

  -> same(a,b)
    neg = []
    @colors.times -> (d) neg.push(0-conjunction([a[d],b[d]]))
    0-conjunction(neg)

  -> recolor(old,shadow,hit)
    row = []
    @colors.times -> (d)
      @last += 1; z = @last; x = old[d]; y = shadow[d]
      @out.clause(-z,-hit,y); @out.clause(z,-hit,-y)
      @out.clause(-z,hit,x); @out.clause(z,hit,-x)
      row.each -> (p)
        @out.clause(-p,-z,hit); @out.clause(-p,-z)
      row.push(z)
    @out.row(row,hit); @out.row(row)
    row

  -> prove
    return false if @last > 10000 || @formula["flat_ncl"] > 40000
    trace = {}
    meta = wassat_mycielski_refute(@formula,i64[2],@deadline,trace)
    return false unless meta[0] == -1
    @labels = trace["labels"]; adj = trace["adj"]; levels = trace["levels"]
    n = meta[2]; @colors = meta[4]; vertices = []; reserved = []
    n.times -> (i)
      row = initial(i)
      i.times -> (j) exclude(row,vertices[j]) if adj[512*i+j] != 0
      vertices.push(row)
    base = 0
    while n > 2
      return false if clock_ms() >= @deadline
      base += 512; n = (n-1)/2
      apex = vertices[levels[base+2*n]]
      reserved.push(apex)
      hits = []
      n.times -> (i)
        v = levels[base+i]; u = levels[base+n+i]
        h = same(vertices[v],apex)
        hits.push(h)
        row = recolor(vertices[v],vertices[u],h)
        reserved.each -> (used) exclude(row,used)
        i.times -> (j)
          w = levels[base+j]
          if adj[512*v+w] != 0
            # The apex has some color. In each case simultaneous
            # switches would place that color on adjacent vertices.
            apex.each -> (c) @out.clause(-h,0-hits[j],-c)
            @out.clause(-h,0-hits[j])
            @colors.times -> (d)
              @out.clause(0-row[d],0-vertices[w][d],h)
              @out.clause(0-row[d],0-vertices[w][d])
        vertices[v] = row
    reserved.push(vertices[levels[base]])
    reserved.push(vertices[levels[base+1]])
    @out.pigeonhole(reserved[0..@colors],[],@last)
    true
