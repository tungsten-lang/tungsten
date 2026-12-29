# Split a family on an odd ground set into the smaller subsets and the
# complements of the larger ones. Within either half we need only the
# layers of sizes zero through four. Every used graph edge is checked.
use prefix_drat

-> wassat_layer_drat_dimension(n,k,edge)
  return 0 if n < 32 || n > 512 || (n & (n-1)) != 0
  d = ctz(n)
  return 0 if (d & 1) == 0
  bound = d/2
  bound = (d*bound+bound)/3 if d >= 7
  bound = (d*(d-1)*(d-2)/6+3*bound)/4 if d >= 9
  return 0 if k <= 2*(1+bound)
  a = 0
  while a < n
    choices = (n-1) ^ a
    while choices != 0
      b = choices & (0-choices); choices ^= b
      return 0 if edge[(a+1)*(n+1)+(a|b)+1] == 0
      remove = a
      while remove != 0
        c = remove & (0-remove); remove ^= c
        return 0 if edge[(a+1)*(n+1)+((a|b)^c)+1] == 0
    a += 1
  d

# Each leaf counts a packing. Two inputs with intersecting masks are
# mutually exclusive by propagation on the original clauses and the
# witness definitions. A tree of prefix counters sums the leaf bounds.
+ WassatLayerPacking
  ro :total

  -> new(@out,@counter,@groups,@capacity)
    @inputs = []; @masks = []; @rows = []; @leaves = i64[@groups]
    @groups.times -> (i)
      @inputs.push([]); @masks.push([])
    (4*@groups).times -> (i) @rows.push([])
    @total = []

  -> add(group,x,mask)
    @inputs[group].push(x); @masks[group].push(mask)
    extend(1,0,@groups,group,x)
    @total = @rows[1]
    0

  -> extend(node,lo,hi,group,x)
    if hi-lo == 1
      @leaves[group] = node
      @rows[node] = @counter.advance(@rows[node],x,@capacity+1)
      return 0
    mid = (lo+hi)/2; child = 2*node
    if group < mid
      extend(child,lo,mid,group,x)
    else
      extend(child+1,mid,hi,group,x)
    @rows[node] = @counter.combine(@rows[node],@rows[child],@rows[child+1],x,
                                    (hi-lo)*@capacity+1,(mid-lo)*@capacity,(hi-mid)*@capacity)
    0

  # Forbid overflow under each compatible choice. Earlier siblings
  # exclude skipped inputs. The remaining inputs conflict with a choice.
  -> exclude(group,first,used,path,guard)
    i = first
    while i < @inputs[group].size
      mask = @masks[group][i]
      if (mask & used) == 0
        path.push(0-@inputs[group][i])
        exclude(group,i+1,used|mask,path,guard)
        path.pop
      i += 1
    @out.row(path,guard)
    0

  -> finish
    @groups.times -> (g)
      row = @rows[@leaves[g]]
      exclude(g,0,0,[],0-row[@capacity]) if row.size > @capacity
    0

+ WassatLayerSide
  ro :row, :cap

  -> new(@out,@counter,@d,@flip)
    @all = (1 << @d)-1
    @pairs = WassatLayerPacking.new(@out,@counter,1,@d/2)
    @small = WassatLayerPacking.new(@out,@counter,1,1)
    @pair_cap = @d/2
    @three_cap = (@d*@pair_cap+@pair_cap)/3
    @triples = WassatLayerPacking.new(@out,@counter,@d,@pair_cap)
    @groups = @d*(@d-1)*(@d-2)/6
    @shadows = WassatLayerPacking.new(@out,@counter,@groups,1)
    @index = i64[@all+1]; i = 0; g = 0
    while i <= @all
      if popcount(i) == 3
        @index[i] = g; g += 1
      i += 1
    @four_cap = (@groups+3*@three_cap)/4
    @cap = 1+(@d == 5 ? @pair_cap : (@d == 7 ? @three_cap : @four_cap))
    @three = []; @four = []; @row = []

  # An odd number of points cannot have a perfect matching. Branch
  # on the partner of the first unused point. Each edge is a four-set
  # containing the fixed pair. Its alternatives share a triple.
  -> unmatched(pair,free,path)
    a = free & (0-free)
    rest = free ^ a
    while rest != 0
      b = rest & (0-rest); rest ^= b
      x = ((pair|a|b)^@flip)+1
      path.push(0-x)
      unmatched(pair,free^a^b,path)
      path.pop
    @out.row(path)
    0

  # Give a selected pair at least one unused triple containing it.
  # Define y iff the pair is selected and no selected four-set covers
  # this triple. The triple itself then conflicts with the pair. Two
  # different pairs in the same triple also conflict with each other.
  -> witnesses(x,pair)
    path = [0-x]
    bits = @all ^ pair
    while bits != 0
      bit = bits & (0-bits); bits ^= bit
      triple = pair|bit
      y = @counter.fresh
      @out.clause(0-y,x)
      reverse = [y,0-x]; rest = @all ^ triple
      while rest != 0
        b = rest & (0-rest); rest ^= b
        z = ((triple|b)^@flip)+1
        @out.clause(0-y,0-z); reverse.push(z)
      @out.row(reverse)
      path.push(y)
      @shadows.add(@index[triple],y,1)
    unmatched(pair,@all^pair,path)

  # A prefix with i selections, at most p of them cheap, occupies at
  # least cost*i-discount*p slots. Split on the newest input. All of
  # its slots are appended together, so propagation proves either step.
  -> transfer(old,x,cheap,limit,slots,cost,discount,capacity)
    row = @counter.advance(old,x,limit+1)
    i = 1
    while i <= row.size
      p = 0
      while p <= capacity && cost*i > discount*p
        used = (cost*i-discount*p).min(slots[1]+1)
        a = @counter.threshold(cheap,p+1)
        b = @counter.threshold(slots[0],used)
        @out.clause(0-row[i-1],a,b,x)
        @out.clause(0-row[i-1],a,b)
        p += 1
      i += 1
    row

  -> add(x)
    mask = (x-1)^@flip
    k = popcount(mask)
    @small.add(0,x,1) if k <= 1
    @pairs.add(0,x,mask) if k == 2
    if @d >= 7 && (k == 2 || k == 3)
      # Through any point the triples form a matching. A pair uses
      # one other point and a shared dummy point. Thus 2P+3T <= d*floor(d/2).
      bits = mask
      while bits != 0
        bit = bits & (0-bits); bits ^= bit
        endpoints = mask ^ bit
        endpoints |= @all+1 if k == 2
        @triples.add(ctz(bit),x,endpoints)
      @three = transfer(@three,x,@pairs.total,@three_cap,[@triples.total,@d*@pair_cap],3,1,@pair_cap)
    if @d >= 9 && k >= 2
      # Each four-set occupies its four triples. P+T+4Q <= C(d,3).
      if k == 2
        witnesses(x,mask)
      elsif k == 3
        @shadows.add(@index[mask],x,1)
      else
        bits = mask
        while bits != 0
          bit = bits & (0-bits); bits ^= bit
          @shadows.add(@index[mask^bit],x,1)
      @four = transfer(@four,x,@three,@four_cap,[@shadows.total,@groups],4,3,@three_cap)
    rest = @d == 5 ? @pairs.total : (@d == 7 ? @three : @four)
    @row = @counter.combine(@row,@small.total,rest,x,@cap+1,1,@cap-1)
    0

  -> finish
    @small.finish; @pairs.finish
    @triples.finish if @d >= 7
    @shadows.finish if @d >= 9
    0
