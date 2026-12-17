# Select the first word outside the proposed closed set. Transfer
# that step to a single copy of the transition circuit. The final
# CDCL proof checks both the initial condition and closure, so the
# simulation that proposed the invariant is outside the trusted base.
use word_reach
use projection

# Room for two 65,536-node templates, the 4,096 start codes, the
# pigeonhole reductions for at most 23 slots and the selector gates.
WASSAT_REACH_PROOF_EXTRA = 350000

+ WassatReachDRAT
  -> new(@f,@out,@deadline)
    @nv = @f["nvars"]; @last = @nv

  -> decode
    ls = @f["flat_lits"]; os = @f["flat_offs"]; ns = @f["flat_lens"]
    nc = @f["flat_ncl"]; nu = 0; i = 0
    while i < nc
      nu += 1 if ns[i] == 1
      i += 1
    return false if nu < 12 || nu%4 != 0 || nu > 96
    @n = nu/4; @size = @n-1
    return false if @nv < 20*@n+1
    @g = i32[4*(@nv+1)]; @support = i64[@nv+1]
    @primary = i32[20*@n+1]; @units = i32[nu]; @values = i32[@size]
    return false unless wassat_reach_decode(ls,os,ns,@nv,nc,@n,@g,@primary,@units,@support,@deadline)
    return false unless wassat_reach_values(@n,@g,@primary,@units,@values)
    @defs = i32[4*65536]; @uses = i8[65536]; @roots = i8[65536]
    @ids = i32[@nv+1]; @closed = i32[4096]; m = i64[14]; m[11] = @deadline
    return false unless wassat_reach_program(@n,@g,@units,@primary,@support,@defs,@uses,@roots,m,@ids)
    @nodes = m[2]
    wassat_reach_closure(@values,@defs,@uses,@roots,m,@closed)

  -> fresh
    @last += 1
    @last

  # A complete truth table need not propagate like the usual gate CNF.
  # Supply missing short implications by RUP. After falsifying one,
  # there is at most one input left to assign, so UP sees the conflict.
  -> strengthen
    short = i8[@nv+1]; ls = @f["flat_lits"]; os = @f["flat_offs"]; ns = @f["flat_lens"]
    i = 0
    while i < @f["flat_ncl"]
      if ns[i] == 2
        x = ls[os[i]].abs; y = ls[os[i]+1].abs
        v = x > y ? x : y
        short[v] |= @g[4*v+1] == x+y-v ? 1 : 2
      elsif ns[i] == 4
        v = 0; j = 0
        while j < 4
          x = ls[os[i]+j].abs
          v = x if x > v
          j += 1
        short[v] |= 4
      i += 1
    v = 1
    while v <= @nv
      h = @g[4*v]; a = @g[4*v+1]; b = @g[4*v+2]; c = @g[4*v+3]
      if c != 0 && (short[v] & 4) != 0
        b = 0-b if (h & 2) != 0
        c = 0-c if (h & 1) != 0
        @out.clause(v,0-a,0-b); @out.clause(0-v,0-a,b)
        @out.clause(v,a,0-c); @out.clause(0-v,a,c)
      elsif c == 0 && h > 0 && h != 102 && h != 153
        a = 0-a if h == 68 || h == 17
        b = 0-b if h == 34 || h == 17
        @out.clause(0-v,a) if (short[v] & 1) == 0
        @out.clause(0-v,b) if (short[v] & 2) == 0
      v += 1

  -> any_of(xs,project = false)
    return 0-@one if xs.empty?
    return xs[0] if xs.size == 1
    z = fresh
    if project
      @proj.add([0-z]+xs)
      xs.each -> (x) @proj.add([z,0-x])
    else
      @out.row(xs,0-z)
      xs.each -> (x) @out.clause(z,0-x)
    z

  -> both(a,b)
    0-any_of([0-a,0-b])

  -> bits(start,n)
    xs = []; i = 0
    while i < n
      xs.push(@primary[start+i]); i += 1
    xs

  -> copy(xs)
    xs.map -> (x)
      z = fresh
      @out.clause(-z,x); @out.clause(z,-x)
      z

  -> equals(word,value,project)
    off = []; i = 0
    while i < 12
      x = word[i]
      off.push((value & (2048 >> i)) == 0 ? x : 0-x)
      i += 1
    0-any_of(off,project)

  -> codes(word,project)
    xs = []; i = 0
    while i < @size
      xs.push(equals(word,@values[i],project)); i += 1
    xs

  # The required-word assertions force every value to appear. If one
  # slot could be skipped the remaining slots would have to accommodate
  # all the values. Prove this pigeonhole contradiction for each slot.
  -> domains
    @slots = []; @codes = []; i = 0
    while i < @size
      word = bits(1+12*i,12)
      @slots.push(word); @codes.push(codes(word,false)); i += 1
    @slots.push(bits(@primary.size-12,12))
    stack = i32[64]; terms = i32[32]; by_value = []
    i = 0
    while i < @size
      row = @codes.map -> (xs) xs[i]
      count = wassat_reach_factors(0-@units[i+1],@g,stack,terms)
      j = 0
      while j < count
        v = 0-terms[j]
        slot = cttz(@support[v])
        @out.clause(0-v,row[slot]); j += 1
      @out.row(row); by_value.push(row); i += 1
    i = 0
    while i < @size
      return false if clock_ms() >= @deadline
      matrix = []
      by_value.each -> (row)
        xs = []; j = 0
        while j < @size
          xs.push(row[j]) if i != j
          j += 1
        matrix.push(xs)
      @last = @out.pigeonhole(matrix,@codes[i],@last)
      i += 1
    true

  # Enumerate the free word once. At each leaf at least one required
  # word is missing. If all slots were good that word could not appear.
  -> missing(depth,row)
    if depth < 12
      x = @free[depth]
      missing(depth+1,row+[x])
      missing(depth+1,row+[0-x])
    @out.row(row)

  -> invariant
    @free = copy(@slots[@size])
    inputs = []; i = 0
    while i < 4096
      inputs.push(equals(@free,i,true)); i += 1
    @reach = []; j = 0
    while j < @size
      starts = []; i = 0
      while i < 4096
        if @closed[i] > 0 && ((@closed[i]-1) & (1 << j)) != 0
          starts.push(inputs[i])
        i += 1
      @reach.push(any_of(starts,true)); j += 1
    @good = []; i = 0
    while i < @size
      options = []; j = 0
      while j < @size
        options.push(both(@reach[j],@codes[i][j])); j += 1
      @good.push(any_of(options)); i += 1
    @ok = @one; @bad = []; i = 1
    while i < @n
      x = @good[@order[i]]
      @bad.push(both(@ok,0-x)); @ok = both(@ok,x); i += 1
    j = 0
    while j < @size
      @codes.each -> (row) @out.clause(0-@ok,@reach[j],0-row[j])
      @out.clause(0-@ok,@reach[j]); j += 1
    missing(0,[0-@ok])
    @out.row(@bad)

  # Group disjuncts by operand slots in the same order as the circuit
  # decoder. Slot n-1 is the free word and sorts after all other slots.
  -> stages
    @order = []; @terms = []; @control = []
    stack = i32[4096]; terms = i32[4096]; seen = 0; i = 0
    while i < @n
      root = 0-@units[3*@n+i]
      fresh_slot = cttz(@support[root] & ((1 << @n)-1) & (-1 ^ seen))
      @order.push(fresh_slot)
      @control.push(bits(1+12*@size+8*cttz(@support[root] >> @n),8))
      count = wassat_reach_factors(root,@g,stack,terms)
      groups = {}; keys = []; j = 0
      while j < count
        x = 0-terms[j]; mask = @support[x] & seen
        unless groups.has_key?(mask)
          groups[mask] = []; keys.push(mask)
        groups[mask].push(x); j += 1
      @terms.push(keys.map -> (mask) [mask,groups[mask]])
      seen |= 1 << fresh_slot; i += 1

  # Select the first successful disjunction in the first bad stage.
  # Cases distinguish constants, unary and binary operations, and
  # whether the last operand is the free word.
  -> cases
    @choices = []; @kind = [[],[],[],[],[]]; @by_role = [[],[],[]]; i = 0
    while i < @n
      @by_role.each -> (role) role.push([])
      i += 1
    @all = []; i = 1
    while i < @n
      active = @bad[i-1]; prev = active; guards = []
      @by_role[0][i].push(active)
      @terms[i].each -> (group)
        mask = group[0]; roots = group[1]
        flag = any_of(roots)
        g = both(prev,flag); prev = both(prev,0-flag)
        guards.push(g); @all.push(g)
        kind = 2*popcount(mask)
        kind -= 1 if (mask & (1 << @size)) != 0
        @kind[kind].push(g)
        ids = [i]; r = 1
        while mask != 0
          v = cttz(mask); mask &= mask-1
          @by_role[r][v].push(g); ids.push(v); r += 1
        @choices.push([g,kind,ids,roots])
      @out.row(guards,0-active); i += 1
    @out.row(@all)
    @kinds = @kind.map -> (xs) any_of(xs)
    @proj.add(@kinds)

  # Each argument is a multiplexer with mutually exclusive guards.
  # The two sets of extension clauses resolve to those exclusions.
  -> select_input(role,sources)
    groups = @by_role[role]
    sel = groups.map -> (xs) any_of(xs)
    @sel[role] = sel
    i = 0
    while i < @n
      j = 0
      while j < i
        if !groups[i].empty? && !groups[j].empty?
          groups[i].each -> (g) @out.clause(0-g,0-sel[j])
          @out.clause(0-sel[i],0-sel[j])
        j += 1
      i += 1
    word = []; j = 0
    while j < sources[0].size
      z = fresh; word.push(z); i = 0
      while i < @n
        if !groups[i].empty?
          x = sources[i][j]
          @out.clause(-z,0-sel[i],x); @out.clause(z,0-sel[i],0-x)
        i += 1
      j += 1
    word

  -> gate(h,x,y,w)
    z = fresh
    if h == 102 || h == 153
      y = 0-y if h == 153
      @proj.add([z,x,0-y]); @proj.add([z,0-x,y])
      @proj.add([0-z,x,y]); @proj.add([0-z,0-x,0-y])
    elsif w != 0
      y = 0-y if (h & 2) != 0
      w = 0-w if (h & 1) != 0
      @proj.add([z,0-x,0-y]); @proj.add([0-z,0-x,y])
      @proj.add([z,x,0-w]); @proj.add([0-z,x,w])
    else
      x = 0-x if h == 68 || h == 17
      y = 0-y if h == 34 || h == 17
      @proj.add([0-z,x]); @proj.add([0-z,y]); @proj.add([z,0-x,0-y])
    z

  # Rebuild one circuit on formal arguments. For every subexpression
  # record just the selectors needed to identify those arguments.
  -> circuit(inputs,flags)
    @wire = i32[@nodes]; @mask = i8[@nodes]; @seen = i32[@nv+1]
    @ends = [[],[],[],[]]; v = 1
    while v <= inputs.size
      @wire[v] = inputs[v-1]
      @mask[v] = v <= 20 ? 1 : (v <= 32 ? 2 : 4)
      v += 1
    v = 45
    while v < @nodes
      if (@uses[v] & flags) != 0
        a = @defs[4*v+1]; b = @defs[4*v+2]; c = @defs[4*v+3]
        @mask[v] = @mask[a] | @mask[b] | @mask[c]
        @wire[v] = gate(@defs[4*v],@wire[a],@wire[b],@wire[c])
        bits_left = @roots[v] & flags
        while bits_left != 0
          @ends[cttz(bits_left)].push(@wire[v])
          bits_left &= bits_left-1
      v += 1

  # A product determines all its inputs when true. For parity and
  # conditional gates also split on one input (the selector for ITE).
  -> transfer(x,id)
    return true if id < 45
    # An original operand and its role determine the slot selector.
    # A control byte can instead be shared by several stages, each
    # with a different selector. Include that guard in the cache key.
    key = id
    key += 65536*@stage if (@mask[id] & 1) != 0
    return true if @seen[x] == key
    @seen[x] = key; @visits += 1
    if (@visits & 8191) == 0
      return false if @visits > 5000000 || clock_ms() >= @deadline
    j = 1
    while j <= 3
      v = @g[4*x+j]
      return false unless v == 0 || transfer(v,@defs[4*id+j])
      j += 1
    row = []; bits_left = @mask[id]
    while bits_left != 0
      row.push(0-@guards[cttz(bits_left)]); bits_left &= bits_left-1
    y = @wire[id]; h = @g[4*x]; a = row+[0-x,y]; b = row+[x,0-y]
    if h == 102 || h == 153 || @g[4*x+3] != 0
      @out.row(a,@g[4*x+1]); @out.row(b,@g[4*x+1])
    @out.row(a); @out.row(b)
    true

  -> initial
    knobs = copy(@control[0])
    circuit(@free+knobs,1)
    @stage = 0; @guards = [@one]
    @terms[0][0][1].each -> (x)
      return false unless transfer(x,@ids[x])
    @proj.add(@ends[0])
    @proj.add([0-knobs[0],0-knobs[1]])
    @proj.add([0-knobs[4],0-knobs[5]])
    true

  # Move a word domain through an active selector. The result is
  # outside the closed set. Earlier ordinary operands are inside.
  -> link_slot(g,slot,domain,result)
    j = 0
    while j < @size
      x = @codes[slot][j]; y = domain[j]
      @out.clause(0-g,0-x,y)
      @out.clause(0-g,0-y,result ? 0-@reach[j] : @reach[j])
      j += 1
    @out.row(domain,0-g)

  -> require_slot(t,domain,result)
    j = 0
    while j < @size
      @proj.add([0-t,0-domain[j],result ? 0-@reach[j] : @reach[j]])
      j += 1
    @proj.add([0-t]+domain)

  -> same_word(g,xs,project)
    j = 0
    while j < 12
      x = xs[j]; y = @free[j]
      if project
        @proj.add([0-g,0-x,y]); @proj.add([0-g,x,0-y])
      else
        @out.clause(0-g,0-x,y); @out.clause(0-g,x,0-y)
      j += 1

  -> step
    @sel = [[],[],[]]
    result = select_input(0,@order.map -> (i) @slots[i])
    knobs = select_input(0,@control)
    a = select_input(1,@slots); b = select_input(2,@slots)
    domain = codes(result,true)
    left = codes(a,true); right = codes(b,true)
    i = 1
    while i < @n
      g = @bad[i-1]
      link_slot(g,@order[i],domain,true)
      @out.clause(0-g,0-knobs[0],0-knobs[1])
      @out.clause(0-g,0-knobs[4],0-knobs[5])
      i += 1
    require_slot(@one,domain,true)
    @proj.add([0-knobs[0],0-knobs[1]])
    @proj.add([0-knobs[4],0-knobs[5]])
    circuit(result+knobs+a+b,14)
    @choices.each -> (choice)
      g = choice[0]; kind = choice[1]; ids = choice[2]
      @stage = ids[0]; @guards = []; r = 0
      while r < ids.size
        @guards.push(@sel[r][ids[r]]); r += 1
      choice[3].each -> (x)
        return false unless transfer(x,@ids[x])
      @out.row(@ends[ids.size],0-g)
      if kind == 1
        same_word(g,a,false)
      elsif kind >= 2
        link_slot(g,ids[1],left,false)
        same_word(g,b,false) if kind == 3
        link_slot(g,ids[2],right,false) if kind == 4
    i = 0
    while i < 5
      t = @kinds[i]
      @proj.add([0-t]+@ends[1+(i+1)/2])
      same_word(t,a,true) if i == 1
      require_slot(t,left,false) if i >= 2
      same_word(t,b,true) if i == 3
      require_slot(t,right,false) if i == 4
      i += 1
    true

  -> prove
    return false unless decode
    strengthen
    @one = fresh; @visits = 0
    @proj = WassatProjection.new(@out,@nv+WASSAT_REACH_PROOF_EXTRA)
    @proj.add([@one])
    stages
    return false unless domains
    invariant
    cases
    return false unless initial && step
    wassat_prof_note("reach transferred=[@visits]") if env("WASSAT_PROFILE") == "1"
    @proj.solve(@deadline,3000000)
