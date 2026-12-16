# Refute regular (4,5) graphs by splitting on the common neighbors
# of two nonadjacent vertices. Use the degree counters and the clique
# clauses to derive the covering inequalities on either side of the cut.
use ramsey_regular
use projected_drat
use preprocess

+ WassatRegularDRAT
  -> new(@f,@out,@deadline)
    @nv = @f["nvars"]; @nc = @f["flat_ncl"]; @last = @nv
    @ls = @f["flat_lits"]; @os = @f["flat_offs"]; @ns = @f["flat_lens"]
    @edge = i64[301]; @stats = i64[4]
    @stride = 26+22*51+47

  -> edge(x,y)
    a = x < y ? x : y; b = x < y ? y : x
    @edge[1+b*(b-1)/2+a]

  -> lemma(row)
    @out.row(row,0-@guard)

  -> keep(row)
    lemma(row)
    @extra.push(row)

  # z = a OR (b AND c). Build prefix thresholds with unconditional
  # definitions so every extension pivots on the newest variable.
  -> gate(a,b,c)
    @last += 1; z = @last
    @out.clause(z,-a); @out.clause(z,-b,-c)
    @out.clause(-z,a,b); @out.clause(-z,a,c)
    z

  -> counter(xs,width)
    rows = [[@one]]
    xs.each -> (x)
      prev = rows[rows.size-1]; cur = [@one]; k = 1
      while k <= width && k <= prev.size
        cur.push(gate(k == prev.size ? 0-@one : prev[k],x,prev[k-1]))
        # Make a true threshold imply the preceding lower threshold
        # even when the current input bit is still unassigned.
        if k > 1
          @out.clause(0-cur[k],prev[k-1])
          @out.clause(0-cur[k],cur[k-1])
        k += 1
      rows.push(cur)
    rows

  -> threshold(rows,i,k)
    k < rows[i].size ? rows[i][k] : 0-@one

  -> prefix(v,t,k)
    ci = @nc-(25-v)*@stride+26+(t-2)*51+4*(k-1)-1
    wassat_regular_wire(@ls,@os,@ns,ci,false)

  # Exclude k simultaneous hits. For the joint hits, asserting the
  # conjunctions first makes the underlying clique conflict propagate.
  -> exclude(xs,k,first,row)
    if k > 0
      i = first
      while i+k <= xs.size
        exclude(xs,k-1,i+1,row+[0-xs[i]])
        i += 1
    else
      lemma(row)

  -> cap(xs,k,first,row)
    if k > 1 && first+k <= xs.size
      x = xs[first]
      cap(xs,k-1,first+1,row+[0-x])
      cap(xs,k,first+1,row+[x])
    lemma(row)

  # The original prefix includes the two anchors, exactly one of
  # which is adjacent. Bound its sum by the inside and outside sums,
  # splitting on the latest edge at each induction step.
  -> split_degree(v,inside,outside)
    i = 0; o = 0; j = 2
    while j < 25
      if j != v
        x = edge(v,j)
        if (@side[j] & @side[v]) != 0
          i += 1
        else
          o += 1
        t = i+o+2
        a = 0
        while a <= o && a <= 7
          b = 0
          while b <= i && b <= 4 && a+b <= 10
            if a+b < i+o && (t < 24 || a+b == 10)
              k = a+b+2
              if t == 24
                full = @one
              else
                full = prefix(v,t,k)
              row = [0-full,threshold(outside,o,a+1),threshold(inside,i,b+1)]
              lemma(row+[x]); lemma(row)
            b += 1
          a += 1
      j += 1

  # A vertex in the exclusive neighborhood has eleven remaining
  # incident edges. At most four can be inside its anchor's neighborhood
  # because five would form an independent set. Hence at least seven
  # go outside. With exactly seven outside, four must be inside.
  -> vertex(v)
    own = []; other = []; j = 2
    while j < 25
      if j != v
        if (@side[j] & @side[v]) != 0
          own.push(edge(v,j))
        else
          other.push(edge(v,j))
      j += 1
    inside = counter(own,5); outside = counter(other,8)
    exclude(own,5,0,[])
    cap(own,5,0,[0-inside[11][5]])
    split_degree(v,inside,outside)
    lemma([outside[11][7]])
    lemma([outside[11][8],inside[11][4]])
    [own,other,inside,outside]

  # Count joint hits and track any uncovered position. On every
  # prefix of length i, a+b hits require a+b-i joint hits, plus one
  # more if a position was missed. The two new input bits give four
  # propagation cases. The final split literal is implicit in RUP.
  -> intersect(xs,ys,left,right,joint,miss)
    i = 1
    while i <= 11
      x = xs[i-1]; y = ys[i-1]
      a = 0
      while a <= 8 && a <= i
        b = 0
        while b <= 8 && b <= i
          h = 0
          while h <= 1
            k = a+b-i+h
            if k >= 1 && k <= 4
              row = [0-left[i][a],0-right[i][b],threshold(joint,i,k)]
              row.push(0-miss[i]) if h == 1
              lemma(row+[x,y]); lemma(row+[x]); lemma(row+[0-x,y]); lemma(row)
            h += 1
          b += 1
        a += 1
      i += 1

  # An internal edge already has one common neighbor, the anchor.
  # Four more outside would give five independent common neighbors.
  # Its two endpoints must therefore cover all eleven outside positions
  # and have exactly seven outside hits apiece (7+7-3 = 11).
  -> pair(u,v)
    e = edge(u,v); a = @vertices[u]; b = @vertices[v]
    xs = a[1]; ys = b[1]; both = []; miss = [0-@one]; i = 0
    while i < 11
      both.push(gate(0-@one,xs[i],ys[i]))
      miss.push(gate(miss[i],0-xs[i],0-ys[i]))
      i += 1
    joint = counter(both,4)
    exclude(both,4,0,[0-e])
    cap(both,4,0,[0-e,0-joint[11][4]])
    intersect(xs,ys,a[3],b[3],joint,miss)
    lemma([0-e,0-miss[11]])
    i = 0
    while i < 11
      keep([0-e,xs[i],ys[i]])
      i += 1
    endpoints = [a,b]
    endpoints.each -> (p)
      lemma([0-e,0-p[3][11][8]])
      lemma([0-e,p[2][11][4]])
      rest = p[0].select -> (x) x != e
      at_least(rest,8,0,[0-e])

  -> at_least(xs,k,first,row)
    if k == 0
      keep(row)
    else
      i = first
      while i+k <= xs.size
        at_least(xs,k-1,i+1,row+[xs[i]])
        i += 1

  -> covers(q)
    groups = [[],[]]; @side = i64[25]; @vertices = {}
    j = 2
    while j < 25
      @side[j] = 3
      if j <= q
        @side[j] = 0
      elsif j <= 12
        @side[j] = 2; groups[1].push(j)
      elsif j <= 24-q
        @side[j] = 1; groups[0].push(j)
      j += 1
    groups.each -> (group)
      group.each -> (v) @vertices[v] = vertex(v)
      group.each -> (u)
        group.each -> (v)
          pair(u,v) if u < v

  -> subsets(xs,k,first = 0)
    return [[]] if k == 0
    result = []; i = first
    while i+k <= xs.size
      tail = subsets(xs,k-1,i+1)
      tail.each -> (ys) result.push([xs[i]]+ys)
      i += 1
    result

  # Six neighbors in D (the vertices adjacent to neither anchor)
  # can have neither a triangle nor an independent triple. Split the
  # five edges incident to the first one. Three equal bits close by
  # propagation through the input clique clauses.
  -> six(xs,yes,no,row)
    if yes < 3 && no < 3
      x = edge(xs[0],xs[1+yes+no])
      six(xs,yes+1,no,row+[0-x])
      six(xs,yes,no+1,row+[x])
    lemma(row)

  # A common neighbor z meeting k others in S can meet at most
  # 4-k vertices in each exclusive part. Of its ten remaining
  # neighbors at least 2+k must therefore belong to D. Derive this
  # using two thresholds of the original incidence counter.
  -> common(q)
    d = []; b = []; a = []; s = []; j = 2
    while j < 25
      if j <= q
        d.push(j)
      elsif j <= 12
        b.push(j)
      elsif j <= 24-q
        a.push(j)
      else
        s.push(j)
      j += 1
    triples = subsets(d,3); sixes = subsets(d,6)
    s.each -> (z)
      dz = d.map -> (v) edge(z,v)
      bz = b.map -> (v) edge(z,v)
      az = a.map -> (v) edge(z,v)
      sz = []
      s.each -> (w)
        sz.push(edge(z,w)) if z != w
        if z < w
          triples.each -> (vs)
            row = [0-edge(z,w)]
            vs.each -> (v)
              row.push(0-edge(z,v)); row.push(0-edge(w,v))
            keep(row)
      sixes.each -> (vs)
        row = vs.map -> (v) 0-edge(z,v)
        six(vs,0,0,row)
        @extra.push(row)
      cap(dz,6,0,[0-prefix(z,q+1,8)])
      exclude(az+sz,5,0,[])
      exclude(bz+sz,5,0,[])
      cap(az+sz,5,0,[prefix(z,13,8)])
      k = 4
      while k >= 1
        sets = subsets(sz,k)
        sets.each -> (vs)
          row = vs.map -> (x) 0-x
          cap(bz,5-k,0,row+[prefix(z,q+1,k+4)])
          if k == 4
            keep(row)
          else
            at_least(dz,q-2-k,0,row)
        k -= 1

  -> subproblem
    count = @nc+@extra.size; n = @f["flat_nlits"]
    lits = i64[n+12*@extra.size]; offs = i64[count+1]; lens = i64[count]
    i = 0
    while i < n
      lits[i] = @ls[i]; i += 1
    ci = 0
    while ci < @nc
      offs[ci] = @os[ci]; lens[ci] = @ns[ci]; ci += 1
    @extra.each -> (r)
      offs[ci] = n; lens[ci] = r.size; ci += 1
      r.each -> (x)
        lits[n] = x; n += 1
    offs[count] = n
    wassat_rewritten_cnf(@nv,lits,offs,lens,count,n)

  -> search
    @out.flush
    @out.start_case(@guard)
    f = subproblem
    pre = WassatPreprocess.new(@nv,[],WASSAT_PROOF_DRAT,f)
    pre.enable_flat_proof_output; pre.force_full_pipeline
    art = pre.run_light_flat(f)
    art = pre.run_heavy if art["status"] == 0
    if art["drat_bpos"] > 0
      raise "cannot write Ramsey prefix" unless wassat_append_bytes_n(@out.segment,art["drat_bytes"],art["drat_bpos"])
    status = art["status"]
    if status == 0
      s = Wassat.new(@nv,[],WASSAT_PROOF_DRAT,0,true)
      s.want_kissat_search; s.load_flat(art)
      s.enable_chrono; s.enable_stable_only; s.enable_recent_learning
      s.stream_proofs(nil,@out.segment)
      pre.release_arenas
      begin
        conflicts = 0
        while clock_ms() < @deadline && conflicts < 3000000
          r = s.solve_budget(20000)
          status = r["status"]
          break if status != 0 || r["conflicts"] <= conflicts
          conflicts = r["conflicts"]
        s.flush_proof_sinks if status == -1
      ensure
        s.close_proof_sinks
        s.release_arenas
    else
      pre.release_arenas
    return false unless status == -1
    @out.lift(@identity,@nv)
    true

  # The optional lexicographic constraints are not part of regular
  # graph recognition. Check every proposed anchor assignment by failed
  # literal propagation on the original clauses before relying on it.
  -> anchors
    @fixed = []; j = 1
    while j < 25
      x = edge(0,j); x = 0-x if j <= 12
      return false unless @probe.propagation_snapshot(@fixed+[0-x],nil,@stats) == -1
      @out.clause(x); @fixed.push(x); j += 1
    true

  -> cases
    return false unless anchors
    q = 1
    while q <= 12
      return false if clock_ms() >= @deadline
      wassat_prof_note("regular common=[q] extensions=[@last-@nv]") if env("WASSAT_PROFILE") == "1"
      @guard = q == 12 ? @one : edge(1,q+1)
      assumed = q == 12 ? @fixed : @fixed+[@guard]
      @extra = []; closed = false
      j = 2
      while j < 25
        if @probe.propagation_snapshot(assumed,nil,@stats) == -1
          closed = true
          break
        x = edge(1,j)
        x = 0-x if j <= q || (j > 12 && j <= 24-q)
        return false unless @probe.propagation_snapshot(assumed+[0-x],nil,@stats) == -1
        lemma([x]); assumed = assumed+[x]
        j += 1
      unless closed
        @extra = assumed.map -> (x) [x]
        covers(q) if q >= 4 && q <= 9
        common(q) if q == 8 || q == 9
        return false unless search
      @out.clause(0-@guard)
      @fixed.push(0-@guard) if q < 12
      q += 1
    @out.clause
    true

  -> prove
    work = i64[6]; work[0] = @deadline
    return false unless wassat_regular_decode_edges(@ls,@os,@ns,@nv,@nc,12,work,@edge)
    @identity = i64[@nv+1]; i = 1
    while i <= @nv
      @identity[i] = i; i += 1
    @last += 1; @one = @last; @out.clause(@one)
    @probe = Wassat.new(@nv,wassat_formula_clauses(@f),0,0)
    begin
      cases
    ensure
      @probe.release_arenas
