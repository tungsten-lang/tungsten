# Gate elimination for two-output Boolean circuits. Work with pairs
# of truth table rows. A gate can distinguish two rows only if one
# of its arguments distinguishes them. Restrict a repeated primary
# input to zero, bypass two gates and refute the shorter circuit.
use synthesis_bound
use projected_drat

-> wassat_synth_emit(st,path,n,buf,file) (i64[] i64[] i64 u8[] String) bool
  if st[5] >= 1048576
    return false unless wassat_append_bytes_n(file,buf,st[5])
    st[5] = 0
    return false if clock_ms() >= st[2]
  st[5] = wassat_drat_put(buf,st[5],buf.size,path,0,n,0)
  st[5] >= 0

# Branch on a source pair, then on one representative of each
# nonzero input pattern. All equal patterns propagate the same bit.
# The last slots must supply the missing targets. Their distinctions
# force the truth table up to inversion and exclude every source pair
# that cannot compute it.
-> wassat_synth_tree(st,pairs,bits,goal,pins,r,missing,path,n,buf,file) (i64[] i64[] i64[] i64[] i64[] i64 i64 i64[] i64 u8[] String) bool
  return false if missing == 0
  if st[1]-r <= popcount(missing)
    if missing == 3 && st[1]-r == 2
      path[n] = 0-goal[2*r]
      return wassat_synth_emit(st,path,n+1,buf,file)
    return true
  p = st[0]+r ## i64
  j = 1 ## i64
  index = 0 ## i64
  while j < p
    i = 0 ## i64
    while i < j
      a = pins[i] ## i64
      b = pins[j] ## i64
      x = a & (b ^ -1) ## i64
      y = b & (a ^ -1) ## i64
      z = a & b ## i64
      options = (x == 0 ? 0 : 4) + (y == 0 ? 0 : 2) + (z == 0 ? 0 : 1) ## i64
      mask = options ## i64
      path[n] = 0-pairs[64*r+index]
      index += 1
      while true
        depth = n ## i64
        depth += 1 if i != p-2 || j != p-1
        word = 0 ## i64
        if (mask & 4) != 0
          path[depth] = 0-bits[16*r+ctz(x)]; depth += 1; word |= x
        if (mask & 2) != 0
          path[depth] = 0-bits[16*r+ctz(y)]; depth += 1; word |= y
        if (mask & 1) != 0
          path[depth] = 0-bits[16*r+ctz(z)]; depth += 1; word |= z
        pins[p] = word
        rest = missing ## i64
        rest &= 2 if word == st[3]
        rest &= 1 if word == st[4]
        return false unless wassat_synth_tree(st,pairs,bits,goal,pins,r+1,rest,path,depth,buf,file)
        if depth > n
          return false unless wassat_synth_emit(st,path,depth,buf,file)
        break if mask == 0
        mask = (mask-1) & options
      i += 1
    j += 1
  true

+ WassatSynthesisDRAT
  -> new(@out,@deadline)

  -> fresh
    @last += 1
    @last

  -> either(xs)
    z = fresh
    xs.each -> (x) @out.clause(z,0-x)
    @out.row(xs,0-z)
    z

  -> both(xs)
    z = fresh; row = [z]
    xs.each -> (x)
      @out.clause(0-z,x)
      row.push(0-x)
    @out.row(row)
    z

  -> difference(a,b)
    z = fresh
    @out.clause(0-z,a,b); @out.clause(0-z,0-a,0-b)
    @out.clause(z,0-a,b); @out.clause(z,a,0-b)
    z

  -> truth(i,u)
    @plan.names[32*i+u]

  -> controls
    @pairs = []; @use_pin = []
    @n.times -> (i) @use_pin.push([])
    @gates.times -> (g)
      start = @plan.start[2*g]; other = @plan.start[2*g+1]
      choices = []
      (@n+g).times -> (i)
        j = i+1
        while j < @n+g
          choices.push([both([start+i,other+j]),i,j])
          j += 1
        @out.row(choices.map -> (p) p[0],0-start-i)
      @pairs.push(choices)
      @out.row(choices.map -> (p) p[0])
      @n.times -> (i) @use_pin[i].push(either([start+i,other+i]))

  # A case chooses the first two gates reading pin f. They must
  # exist whenever two of the port indicators for f are true.
  -> cases(f)
    feed = @use_pin[f]; tags = []; pairs = []
    @gates.times -> (j)
      j.times -> (i)
        cond = [feed[i],feed[j]]
        j.times -> (k) cond.push(0-feed[k]) if k != i
        c = both(cond)
        tags.each -> (d) @out.clause(0-c,0-d)
        tags.push(c); pairs.push([c,i,j])
    repeat = either(tags)
    @gates.times -> (j)
      j.times -> (i)
        @out.exclude_all(feed[0...j],0,[repeat,0-feed[i],0-feed[j]])
    @cases.push(pairs); @repeat.push(repeat)

  # Prove row separation on the original gates. For a pair of
  # selected sources split on their row values and the result. The
  # shared function bit then forces both results to agree.
  -> distinctions
    @delta = []
    (@n+@gates).times -> (i)
      line = i64[1024]
      @rows.times -> (u)
        u.times -> (v)
          p = u*32+v
          line[p] = difference(truth(i,u),truth(i,v))
          if i >= @n
            @pairs[i-@n].each -> (pair)
              a = pair[1]; b = pair[2]
              if ((u^v) & (1<<a)) == 0 || a >= @n
                if ((u^v) & (1<<b)) == 0 || b >= @n
                  xs = [truth(i,u)]
                  xs.push(truth(a,u)) if a >= @n
                  xs.push(truth(b,u)) if b >= @n
                  @out.exclude_all(xs,0,[0-pair[0],0-line[p],@delta[a][p],@delta[b][p]])
      @delta.push(line)
    @ports = []
    @gates.times -> (g)
      sides = []
      2.times -> (t)
        start = @plan.start[2*g+t]; line = i64[1024]
        @rows.times -> (u)
          u.times -> (v)
            p = u*32+v; parts = []
            (@n+g).times -> (i) parts.push(both([start+i,@delta[i][p]]))
            z = either(parts); line[p] = z
            (@n+g).times -> (i) @out.clause(0-start-i,0-z,@delta[i][p])
        sides.push(line)
      @ports.push(sides)
      @rows.times -> (u)
        u.times -> (v)
          p = u*32+v
          row = [0-@delta[@n+g][p],sides[0][p],sides[1][p]]
          @pairs[g].each -> (pair) @out.row(row,0-pair[0])
          @out.row(row)

  -> targets
    @target = [@plan.target(2*@gates),@plan.target(2*@gates+1)]
    @rows.times -> (u)
      u.times -> (v)
        2.times -> (t)
          if ((@target[t]>>u) & 1) != ((@target[t]>>v) & 1)
            @gates.times -> (g) @out.clause(0-@plan.start[2*@gates+t]-g,@delta[@n+g][32*u+v])

  # If neither argument of gate zero occurs again, every output
  # distinction on those two pins has to pass through gate zero.
  # Enumerate its four table bits to discharge this possibility.
  -> repeated
    @pairs[0].each -> (pair)
      a = pair[1]; b = pair[2]
      row = [0-pair[0],@repeat[a],@repeat[b]]
      mask = (1<<a) | (1<<b)
      @rows.times -> (u)
        u.times -> (v)
          if ((u^v) & (mask ^ -1)) == 0 && (((@target[0]>>u)^(@target[0]>>v)|(@target[1]>>u)^(@target[1]>>v)) & 1) != 0
            p = 32*u+v
            clause = row+[@delta[@n][p]]
            g = 1
            while g < @gates
              @out.row(clause,0-@delta[@n+g][p])
              g += 1
            @out.row(clause)
      @out.exclude_all([@plan.table[0],@plan.table[1],@plan.table[2],@plan.table[3]],0,row)
    @out.row(@repeat)

  # Slot r is the r-th gate left after bypassing the two chosen
  # gates. Its truth table is normalized to zero at row zero. The
  # distinction for u,v is the xor of their normalized values.
  -> slots(f)
    @keep = []; @drop = []
    @gates.times -> (g)
      dropped = []; kept = []
      @length.times -> (r) kept.push([])
      @cases[f].each -> (c)
        if g == c[1] || g == c[2]
          dropped.push(c[0])
        else
          r = g
          r -= 1 if g > c[1]
          r -= 1 if g > c[2]
          kept[r].push(c[0])
      @drop.push(either(dropped))
      @keep.push(kept.map -> (xs) either(xs))
      @length.times -> (r)
        @cases[f].each -> (c)
          @out.clause(0-c[0],0-@keep[g][r]) unless kept[r].include?(c[0])
    @dist = []
    @n.times -> (i) @dist.push(@delta[i]) if i != f
    @length.times -> (r)
      guards = []
      3.times -> (d) guards.push(@keep[r+d][r])
      @out.row(guards,0-@repeat[f])
      3.times -> (d)
        d.times -> (e) @out.clause(0-guards[d],0-guards[e])
      line = i64[1024]
      @points.each -> (p)
        parts = []
        3.times -> (d) parts.push(both([guards[d],@delta[@n+r+d][p]]))
        z = either(parts); line[p] = z
        3.times -> (d) @out.clause(0-guards[d],0-z,@delta[@n+r+d][p])
        if p%32 != 0
          a = line[p-p%32]; b = line[(p%32)*32]
          [[0-z,a,b],[0-z,0-a,0-b],[z,0-a,b],[z,a,0-b]].each -> (xs)
            3.times -> (d)
              @out.exclude_all([truth(@n+r+d,0)],0,xs+[0-guards[d]])
            @out.row(xs,0-@repeat[f])
      @dist.push(line)

  # A bypassed gate can only lose distinctions from the other
  # operand. Trace that operand through any earlier bypass as well.
  # The provider of every input must precede its consumer.
  -> providers(f)
    @source = []
    @n.times -> (i)
      line = i64[@width+@length]
      j = i
      j -= 1 if i > f
      j = 0 if i == f
      line[j] = @yes
      @source.push(line)
    @gates.times -> (g)
      line = i64[@width+@length]
      line.size.times -> (k)
        members = []
        if k >= @width && k-@width <= g && g <= k-@width+2
          members.push(@keep[g][k-@width])
        @pairs[g].each -> (pair)
          if pair[1] == f || pair[2] == f
            pin = pair[1]+pair[2]-f
            q = @source[pin][k]
            if q != 0
              z = both([@drop[g],pair[0],q])
              members.push(z)
              @points.each -> (p)
                @out.clause(0-z,0-@delta[@n+g][p],@dist[k][p])
        if members.size != 0
          z = either(members)
          line[k] = z
          @points.each -> (p) @out.clause(0-z,0-@delta[@n+g][p],@dist[k][p])
      @source.push(line)
      @cases[f].each -> (c)
        count = @width+g+1
        count -= 1 if g >= c[1]
        count -= 1 if g >= c[2]
        row = [0-c[0]]
        count.times -> (k) row.push(line[k]) if line[k] != 0
        if g == c[1] || g == c[2]
          @pairs[g].each -> (pair) @out.row(row,0-pair[0])
        @out.row(row)

  # Collect sources by compact index. For a gate port the signal
  # need only dominate all observed input distinctions. For a final
  # output it must distinguish every pair required by the target.
  -> drivers(group,base,count,n,observed,target)
    start = @plan.start[group]; line = []
    n.times -> (k)
      members = []
      count.times -> (i)
        q = @source[base+i][k]
        if q != 0
          z = both([start+i,q])
          members.push(z)
          @points.each -> (p)
            if target < 0
              @out.clause(0-z,0-observed[p],@dist[k][p])
            elsif separates(target,p)
              @out.clause(0-z,@dist[k][p])
      x = either(members)
      line.push(x)
      @points.each -> (p)
        if target < 0
          @out.clause(0-x,0-observed[p],@dist[k][p])
        elsif separates(target,p)
          @out.clause(0-x,@dist[k][p])
    line

  -> separates(target,p)
    (((@target[target] >> (p/32)) ^ (@target[target] >> (p%32))) & 1) != 0

  -> required(line,group,guard,count)
    row = line[0...count]
    (@n+group/2).times -> (i) @out.row(row+[0-@plan.start[group]-i],0-guard)
    @out.row(row,0-guard)

  -> inputs(f)
    ports = []
    @gates.times -> (g)
      pair = []
      2.times -> (t)
        line = drivers(2*g+t,0,@n+g,@dist.size,@ports[g][t],-1)
        @cases[f].each -> (c)
          if g != c[1] && g != c[2]
            r = g
            r -= 1 if g > c[1]
            r -= 1 if g > c[2]
            required(line,2*g+t,c[0],@width+r)
        @length.times -> (r)
          if r <= g && g <= r+2
            @out.row(line[0...@width+r],0-@keep[g][r])
        pair.push(line)
      ports.push(pair)
    ports

  # A slot chooses an unordered pair. If both ports route to
  # the same source, any other source can serve as the second one.
  -> pairs(f,ports)
    @choices = []
    @length.times -> (r)
      n = @width+r; groups = []
      (n*n).times -> (k) groups.push([])
      3.times -> (d)
        g = r+d
        n.times -> (i)
          n.times -> (j)
            a = i; b = j
            b = i == 0 ? 1 : 0 if i == j
            if a > b
              tmp = a; a = b; b = tmp
            z = both([@keep[g][r],ports[g][0][i],ports[g][1][j]])
            groups[b*n+a].push(z)
            @points.each -> (p)
              @out.clause(0-z,0-@dist[@width+r][p],@dist[a][p],@dist[b][p])
      line = []
      n.times -> (b)
        b.times -> (a)
          x = either(groups[b*n+a]); line.push(x)
          @points.each -> (p)
            @out.clause(0-x,0-@dist[@width+r][p],@dist[a][p],@dist[b][p])
      3.times -> (d)
        g = r+d
        n.times -> (i) @out.row(line+[0-ports[g][0][i]],0-@keep[g][r])
        @out.row(line,0-@keep[g][r])
      @out.row(line,0-@repeat[f])
      @choices.push(line)

  -> outputs(f)
    @goals = []
    2.times -> (t)
      group = 2*@gates+t
      line = drivers(group,@n,@gates,@dist.size,nil,t)
      @gates.times -> (g)
        @cases[f].each -> (c) @out.row(line+[0-@plan.start[group]-g],0-c[0])
        @out.row(line+[0-@plan.start[group]-g],0-@repeat[f])
      @out.row(line,0-@repeat[f])
      @width.times -> (i) @out.clause(0-line[i])
      slots = line[@width...line.size]
      @out.row(slots,0-@repeat[f])
      @goals.push(slots)
    @length.times -> (r)
      @out.clause(0-@repeat[f],0-@goals[0][r],0-@goals[1][r])

  -> restrict(x,f)
    word = 0
    @size.times -> (i)
      u = i+((i>>f)<<f)
      word |= (((x>>u)^x) & 1)<<i
    word

  -> prepare(f)
    @points = []; rows = []
    @size.times -> (i)
      u = i+((i>>f)<<f)
      rows.each -> (v) @points.push(32*u+v)
      rows.push(u)
    words = []
    @width.times -> (j) words.push(wassat_synth_pin(@width,j))
    goals = @target.map -> (x) restrict(x,f)
    return false if goals[0] == goals[1]
    goals.each -> (x)
      return false if x == 0 || words.include?(x)
    slots(f)
    providers(f)
    pairs(f,inputs(f))
    outputs(f)
    @models.push([rows,words,goals,@dist,@choices,@goals])
    true

  # Copy the small circuit interface to fresh variables. A checker
  # can now drop all links to the much larger routing proof.
  -> copy(x)
    z = fresh
    @out.clause(z,0-x); @out.clause(0-z,x)
    z

  -> project(f)
    model = @models[f]; rows = model[0]; words = model[1]; targets = model[2]
    dist = model[3]; choices = model[4]; goals = model[5]
    enable = copy(@repeat[f])
    pairs = i64[64*@length]; bits = i64[16*@length]; goal = i64[2*@length]
    pins = i64[@width+@length]
    @width.times -> (i) pins[i] = words[i]
    2.times -> (t)
      row = [0-enable]
      @length.times -> (r)
        y = copy(goals[t][r]); row.push(y)
        goal[2*r+t] = y
      @out.row(row)
    signals = []
    @length.times -> (r)
      @out.clause(0-enable,0-goal[2*r],0-goal[2*r+1])
      row = [0-enable]
      choices[r].each_with_index -> (x,i)
        z = copy(x); pairs[64*r+i] = z; row.push(z)
      @out.row(row)
      sig = i64[256]
      @size.times -> (u)
        u.times -> (v)
          p = 16*u+v
          z = copy(dist[@width+r][32*rows[u]+rows[v]])
          sig[p] = z
          if v == 0
            bits[16*r+u] = z
          else
            a = bits[16*r+u]; b = bits[16*r+v]
            @out.clause(0-enable,0-z,a,b); @out.clause(0-enable,0-z,0-a,0-b)
            @out.clause(0-enable,z,0-a,b); @out.clause(0-enable,z,a,0-b)
          2.times -> (t)
            if (((targets[t]>>u)^(targets[t]>>v)) & 1) != 0
              @out.clause(0-goal[2*r+t],z)
          index = 0
          (@width+r).times -> (b)
            b.times -> (a)
              x = pairs[64*r+index]; index += 1
              skip = false
              clause = [0-x,0-z]
              [a,b].each -> (i)
                if i < @width
                  skip = true if (((words[i]>>u)^(words[i]>>v)) & 1) != 0
                else
                  clause.push(signals[i-@width][p])
              @out.row(clause) unless skip
      signals.push(sig)
    @programs.push([pairs,bits,goal,pins,targets])
    enable

  -> prove(f)
    @last = f["nvars"]
    return false if @last < 8 || @last > 1024 || f["flat_lits_bits"] == 32
    return false if f["flat_ncl"] < 64 || f["flat_ncl"] > 500000
    @plan = WassatSynthesis.new(@last)
    work = i64[5]; work[1] = @deadline
    return false unless @plan.refute(f,work) && @plan.exclusive
    @n = @plan.n; @gates = @plan.gates; @rows = 1<<@n
    @length = @gates-2; @width = @n-1; @size = 1<<@width
    @yes = fresh; @out.clause(@yes)
    controls
    @cases = []; @repeat = []; @models = []; @programs = []
    @n.times -> (f) cases(f)
    distinctions
    targets
    repeated
    @n.times -> (f)
      return false if clock_ms() >= @deadline || !prepare(f)
    boundary = @last
    enables = []
    @n.times -> (f) enables.push(project(f))
    @out.row(enables)
    @out.flush
    return false unless wassat_append_text(@out.path,"c wassat separate [boundary]\n")
    @out.start_prefix
    st = i64[8]; st[0] = @width; st[1] = @length; st[2] = @deadline
    buf = u8[1049600]; path = i64[32]
    @n.times -> (f)
      program = @programs[f]
      st[3] = program[4][0]; st[4] = program[4][1]
      path[0] = 0-enables[f]
      return false unless wassat_synth_tree(st,program[0],program[1],program[2],program[3],0,3,path,1,buf,@out.path)
      return false unless wassat_append_bytes_n(@out.path,buf,st[5])
      st[5] = 0
      @out.clause(path[0]); @out.flush
    @out.clause
    true
