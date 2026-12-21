# Propose a complete labeling for directed argumentation graphs. A
# selected vertex defeats its successors. No selected vertex may be
# defeated, and every attacker of a selected vertex must be defeated.
# Only full clause replay can accept a proposal.
use solver
use xorshift
use block_csp

# Popcount the neighbors whose penalty changes on insertion. The two sets in
# each union are disjoint by construction.
-> wassat_defense_gain(i, outputs, inputs, both, live, broken, idle) (i64 i64[] i64[] i64[] i64[] i64[] i64[]) i64
  total = 0 ## i64
  words = live.size ## i64
  start = i * words ## i64
  k = 0 ## i64
  while k + 4 <= words
    o0 = outputs[start + k] ## i64
    o1 = outputs[start + k + 1] ## i64
    o2 = outputs[start + k + 2] ## i64
    o3 = outputs[start + k + 3] ## i64
    id0 = idle[k] ## i64
    id1 = idle[k + 1] ## i64
    id2 = idle[k + 2] ## i64
    id3 = idle[k + 3] ## i64
    total += wassat_block_pop64((o0 & live[k]) | (inputs[start + k] & id0)) - wassat_block_pop64((o0 & broken[k]) | (both[start + k] & id0))
    total += wassat_block_pop64((o1 & live[k + 1]) | (inputs[start + k + 1] & id1)) - wassat_block_pop64((o1 & broken[k + 1]) | (both[start + k + 1] & id1))
    total += wassat_block_pop64((o2 & live[k + 2]) | (inputs[start + k + 2] & id2)) - wassat_block_pop64((o2 & broken[k + 2]) | (both[start + k + 2] & id2))
    total += wassat_block_pop64((o3 & live[k + 3]) | (inputs[start + k + 3] & id3)) - wassat_block_pop64((o3 & broken[k + 3]) | (both[start + k + 3] & id3))
    k += 4
  while k < words
    out = outputs[start + k] ## i64
    id = idle[k] ## i64
    rises = (out & live[k]) | (inputs[start + k] & id) ## i64
    drops = (out & broken[k]) | (both[start + k] & id) ## i64
    total += wassat_block_pop64(rises) - wassat_block_pop64(drops)
    k += 1
  total

# Popcount the neighbors whose penalty changes on removal. Bit-for-bit
# equivalent to scanning outgoing and incoming adjacency lists.
-> wassat_defense_rem_gain(i, outputs, inputs, both, live_rem, sole_att, sole_tgt0, sole_tgt1) (i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[]) i64
  total = 0 ## i64
  words = live_rem.size ## i64
  start = i * words ## i64
  k = 0 ## i64
  while k + 4 <= words
    o0 = outputs[start + k] ## i64
    o1 = outputs[start + k + 1] ## i64
    o2 = outputs[start + k + 2] ## i64
    o3 = outputs[start + k + 3] ## i64
    total += wassat_block_pop64(o0 & sole_att[k]) - wassat_block_pop64((o0 & live_rem[k]) | (inputs[start + k] & sole_tgt0[k]) | (both[start + k] & sole_tgt1[k]))
    total += wassat_block_pop64(o1 & sole_att[k + 1]) - wassat_block_pop64((o1 & live_rem[k + 1]) | (inputs[start + k + 1] & sole_tgt0[k + 1]) | (both[start + k + 1] & sole_tgt1[k + 1]))
    total += wassat_block_pop64(o2 & sole_att[k + 2]) - wassat_block_pop64((o2 & live_rem[k + 2]) | (inputs[start + k + 2] & sole_tgt0[k + 2]) | (both[start + k + 2] & sole_tgt1[k + 2]))
    total += wassat_block_pop64(o3 & sole_att[k + 3]) - wassat_block_pop64((o3 & live_rem[k + 3]) | (inputs[start + k + 3] & sole_tgt0[k + 3]) | (both[start + k + 3] & sole_tgt1[k + 3]))
    k += 4
  while k < words
    out = outputs[start + k] ## i64
    rises = out & sole_att[k] ## i64
    drops = (out & live_rem[k]) | (inputs[start + k] & sole_tgt0[k]) | (both[start + k] & sole_tgt1[k]) ## i64
    total += wassat_block_pop64(rises) - wassat_block_pop64(drops)
    k += 1
  total

+ WassatDefenseWalk
  -> new(@n)
    @edge = i8[@n*@n]
    @state = i8[@n]
    @selected = i8[@n]
    @before = i32[@n+1]
    @after = i32[@n+1]
    @attackers = i32[@n]
    @targets = i32[@n]
    @bad = i32[@n+1]
    @index = i32[@n]
    @cost = i32[@n]
    @bias = f64[@n]
    @changed = i32[@n]
    @dense = false
    @target = 0
    @count = 0
    @size = 0
    @free = 0
    @words = (@n+63) / 64
    @outputs = i64[@words*@n]
    @inputs = i64[@words*@n]
    @both = i64[@words*@n]
    @live = i64[@words]
    @idle = i64[@words]
    @broken = i64[@words]
    @live_rem = i64[@words]
    @sole_att = i64[@words]
    @sole_tgt0 = i64[@words]
    @sole_tgt1 = i64[@words]

  # Three adjacent banks of in, out and undecided indicators. Each
  # (-out[v] in[u] ...) row lists the potential attackers of v.
  -> read(lits, offs, lens, nc) (i64[] i64[] i64[] i64) bool
    labels = i8[@n]
    seen = i8[@n]
    ci = 0
    while ci < nc
      p = offs[ci]; width = lens[ci]
      ci += 1
      if width == 1
        x = lits[p]
        if x > 0 && x <= @n
          @state[x-1] = 1
        elsif x > @n && x <= 2*@n
          @state[x-1-@n] = -1
        next
      if width == 3
        x = lits[p]
        if x > 0 && x <= @n && lits[p+1] == x+@n && lits[p+2] == x+2*@n
          labels[x-1] = 1
      j = p
      v = -1
      while j < p+width
        x = lits[j]
        if x < -@n && x >= -2*@n && v == -1
          v = -x-@n-1
        elsif x <= 0 || x > @n
          break
        j += 1
      next if j != p+width || v < 0 || seen[v] != 0
      seen[v] = 1
      j = p
      while j < p+width
        u = lits[j]-1
        if u >= 0
          return false if u == v
          @edge[u*@n+v] = 1
        j += 1
    i = 0
    while i < @n
      if @state[i] == 1
        j = 0
        while j < @n
          @state[j] = -1 if @edge[i*@n+j] != 0
          j += 1
      i += 1
    i = 0
    while i < @n
      if @state[i] == 0
        return false if labels[i] == 0 || seen[i] == 0
        @free += 1
      i += 1
    @free > 0

  # Store sorted neighborhoods for both directions. Keep the full
  # matrix for reciprocal edges and for completing the fixed labels.
  -> neighbors
    i = 0
    while i < @n
      if @state[i] == 0
        j = 0
        while j < @n
          if @state[j] == 0 && @edge[i*@n+j] != 0
            @outputs[i*@words+j / 64] |= 1 << (j & 63)
            if @edge[j*@n+i] != 0
              @both[j*@words+i / 64] |= 1 << (i & 63)
            else
              @inputs[j*@words+i / 64] |= 1 << (i & 63)
            @after[i+1] += 1
            @before[j+1] += 1
          j += 1
      i += 1
    i = 0
    while i < @n
      @before[i+1] += @before[i]
      @after[i+1] += @after[i]
      i += 1
    @ins = i32[@before[@n]]
    @outs = i32[@after[@n]]
    i = 0
    while i < @n
      if @state[i] == 0
        @idle[i / 64] |= 1 << (i & 63)
        a = @before[i]; b = @after[i]
        j = 0
        while j < @n
          if @state[j] == 0
            if @edge[i*@n+j] != 0
              @outs[b] = j
              b += 1
            if @edge[j*@n+i] != 0
              @ins[a] = j
              a += 1
          j += 1
      i += 1
    0

  # Damped estimate of the chance that no attacker is selected.
  # This is only a preference for the walk, never a forced value.
  -> preferences
    tmp = f64[@n]
    i = 0
    while i < @n
      @bias[i] = ~0.1
      i += 1
    round = 0
    while round < 300
      i = 0
      while i < @n
        p = ~1.0 ## f64
        j = @before[i]
        while j < @before[i+1]
          p *= ~1.0-@bias[@ins[j]]
          j += 1
        tmp[i] = ~0.6*@bias[i]+~0.4*p
        i += 1
      i = 0
      while i < @n
        @bias[i] = tmp[i]
        i += 1
      round += 1
    # In a dense graph an extra attacker often blocks many competing
    # labels. Bias the walk more strongly toward well-defended vertices.
    @dense = @ins.size > 30*@free
    @target = @free*7 / 100
    strength = @dense ? ~0.66 : ~0.38
    i = 0
    while i < @n
      p = @bias[i]
      p = ~0.001 if p < ~0.001
      @bias[i] = strength*Math.log(p / ~0.11)
      @bias[i] += ~0.25 if @dense
      i += 1
    0

  -> cost(taken, incoming, outgoing) (i64 i64 i64) i64
    return incoming.min(4) if taken != 0
    incoming == 0 && outgoing > 0 ? 1 : 0

  -> update(i) (i64) i64
    sel = @selected[i] ## i64
    att = @attackers[i] ## i64
    tgt = @targets[i] ## i64
    c = cost(sel, att, tgt)
    word = i / 64
    bit = 1 << (i & 63)
    nb = -1 ^ bit
    @live[word] = (@live[word] & nb) | (sel != 0 && c < 4 ? bit : 0)
    @live_rem[word] = (@live_rem[word] & nb) | (sel != 0 && att >= 1 && att <= 4 ? bit : 0)
    @idle[word] = (@idle[word] & nb) | (sel == 0 && att == 0 && tgt == 0 ? bit : 0)
    @broken[word] = (@broken[word] & nb) | (sel == 0 && c != 0 ? bit : 0)
    @sole_att[word] = (@sole_att[word] & nb) | (sel == 0 && att == 1 && tgt > 0 ? bit : 0)
    @sole_tgt0[word] = (@sole_tgt0[word] & nb) | (sel == 0 && tgt == 1 && att == 0 ? bit : 0)
    @sole_tgt1[word] = (@sole_tgt1[word] & nb) | (sel == 0 && tgt == 1 && att == 1 ? bit : 0)
    @cost[i] = c
    pos = @index[i]
    if c != 0 && pos == 0
      @count += 1
      @bad[@count] = i
      @index[i] = @count
    elsif c == 0 && pos != 0
      @bad[pos] = @bad[@count]
      @index[@bad[pos]] = pos
      @count -= 1
      @index[i] = 0
    0

  -> toggle_argument(i, step) (i64 i64) i64
    @changed[i] = step
    @selected[i] ^= 1
    d = 2*@selected[i]-1
    @size += d
    j = @after[i]
    while j < @after[i+1]
      u = @outs[j]
      @attackers[u] += d
      update(u)
      j += 1
    j = @before[i]
    while j < @before[i+1]
      u = @ins[j]
      @targets[u] += d
      update(u)
      j += 1
    update(i)

  # Score just the affected neighbors. A reciprocal edge can change
  # both counts. Avoid charging twice on removal and favor taking a
  # free endpoint of a mutual attack on insertion.
  -> score(i, step, adjustment) (i64 i64 f64) f64
    # A short tabu penalty discourages immediately undoing a repair.
    # It remains possible to reverse it if the other moves are worse.
    penalty = @dense && @changed[i] > step-8 ? 1 : 0
    bias = @bias[i]+adjustment
    if @selected[i] == 0
      add = cost(1,@attackers[i],@targets[i])-@cost[i]
      add += wassat_defense_gain(i,@outputs,@inputs,@both,@live,@broken,@idle)
      gain = add+penalty ## f64
      return gain-bias
    e = cost(0,@attackers[i],@targets[i])-@cost[i]
    e += wassat_defense_rem_gain(i,@outputs,@inputs,@both,@live_rem,@sole_att,@sole_tgt0,@sole_tgt1)
    delta = e+penalty ## f64
    delta+bias

  -> draw(rng, limit) (i64[] i64) i64
    (wassat_xorshift32(rng)*limit) >> 32

  -> search(deadline, limit, work) (i64 i64 i64[]) bool
    rng = i64[1]
    rng[0] = 424
    choices = i32[2*@n]
    random_rate = @dense ? 72 : 186
    step = 1
    while step <= limit
      if step%400000 == 1 || @size < 3
        return false if clock_ms() >= deadline
        j = 0
        while j < @n
          toggle_argument(j,step) if @selected[j] != 0
          j += 1
        j = 0
        while j < @free
          x = draw(rng,@n)
          if @state[x] == 0 && @attackers[x] == 0 && @targets[x] == 0 && @selected[x] == 0
            toggle_argument(x,step)
          j += 1
      work[0] = step
      return @size > 0 if @count == 0
      return false if (step & 8191) == 0 && clock_ms() >= deadline
      x = @bad[1+draw(rng,@count)]
      len = 0
      if @selected[x] != 0
        choices[0] = x
        len = 1
      j = @before[x]
      while j < @before[x+1]
        u = @ins[j]
        if @selected[x] == 0 || @selected[u] != 0
          choices[len] = u
          len += 1
        j += 1
      if @selected[x] == 0
        j = @after[x]
        while j < @after[x+1]
          u = @outs[j]
          if @selected[u] != 0
            choices[len] = u
            len += 1
          j += 1
      return false if len == 0
      choice = choices[draw(rng,len)]
      if draw(rng,1000) >= random_rate
        # Sparse selections leave the walk stuck removing arguments.
        # Dense selections collide. Vary the insertion preference with
        # the distance from a soft target of 7% of the free vertices.
        distance = @target-@size ## f64
        adjustment = @dense ? ~0.04*distance : ~0.0
        best = ~1000000.0 ## f64
        j = 0
        while j < len
          noise = draw(rng,65536) ## f64
          value = score(choices[j],step,adjustment)+noise / ~65536.0
          if value < best
            choice = choices[j]
            best = value
          j += 1
      toggle_argument(choice,step)
      step += 1
    false

  # Close the selected set under defense. An argument whose every
  # attacker is defeated is in. Its own targets must then be out.
  -> complete
    i = 0
    while i < @n
      @state[i] = 1 if @selected[i] != 0
      i += 1
    changed = true
    while changed
      changed = false
      i = 0
      while i < @n
        if @state[i] == 0
          defended = true
          j = 0
          while j < @n
            if @edge[j*@n+i] != 0
              if @state[j] == 1
                @state[i] = -1
                changed = true
                break
              defended = false if @state[j] == 0
            j += 1
          if @state[i] == 0 && defended
            @state[i] = 1
            changed = true
        i += 1
    model = i64[3*@n]
    i = 0
    while i < @n
      model[i] = @state[i] == 1 ? i+1 : -i-1
      model[@n+i] = @state[i] == -1 ? @n+i+1 : -@n-i-1
      model[2*@n+i] = @state[i] == 0 ? 2*@n+i+1 : -2*@n-i-1
      i += 1
    model

-> wassat_defense_model(f, deadline, work, limit = 1000000000)
  n = f["nvars"] / 3
  nc = f["flat_ncl"]
  return nil if n < 3 || n > 1024 || 3*n != f["nvars"] || nc > 500000 || f["flat_lits_bits"] == 32
  return nil if work.size < 1 || clock_ms() >= deadline
  graph = WassatDefenseWalk.new(n)
  return nil unless graph.read(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc)
  graph.neighbors
  graph.preferences
  return nil unless graph.search(deadline,limit,work)
  model = graph.complete
  return nil unless wassat_model_satisfies?(f,model)
  model
