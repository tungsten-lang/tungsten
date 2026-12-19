# Ordered decision diagrams over mutually exclusive sets of inputs.
# At each level, a true node needs at least k true inputs in its prefix.
# Fully visited cliques contribute at most one each. Keep a disjunction
# only for each partially visited clique, and prove the residual bound
# in CNF. Proof size depends exponentially on the number of open cliques.
use projected_drat

+ WassatThresholdDRAT
  -> new(formula, @out, @deadline)
    @nv = formula["nvars"]; @nc = formula["flat_ncl"]
    @lits = formula["flat_lits"]; @offs = formula["flat_offs"]; @lens = formula["flat_lens"]

  # Accept a pair of forced literals, a two-input disjunction, or
  # a split with one earlier child per branch. Additional clauses
  # on a split (e.g. its consensus clause) are unnecessary.
  -> node(v, i, count)
    return false if @level[v] != 0 || count < 2
    a = @lits[@offs[i]+1]; b = @lits[@offs[i+1]+1]
    if @lens[i] == 2 && @lens[i+1] == 2
      if a.abs >= @root || b.abs >= @root
        child = a.abs >= @root ? a : b
        x = a.abs >= @root ? b : a
        return false if child < @root || @level[child] == 0 || x.abs >= @root
        depth = @level[child]+1; k = @need[child] + (x > 0 ? 1 : 0)
        x = x.abs
      else
        x = a.abs.max(b.abs); y = a.abs.min(b.abs)
        return false if x == y || (@input[1] != 0 && @input[1] != y)
        @input[1] = y; depth = 2; k = (a > 0 ? 1 : 0) + (b > 0 ? 1 : 0)
    elsif @lens[i] == 3 && @lens[i+1] == 3
      lo = @lits[@offs[i]+2]; hi = @lits[@offs[i+1]+2]
      if lo.abs < @root && hi.abs < @root
        # One of the two clauses must require a positive leaf.
        if a > 0 && lo > 0
          x = a.max(lo); y = a.min(lo)
        elsif b > 0 && hi > 0
          x = b.max(hi); y = b.min(hi)
        else
          return false
        return false if x == y || (@input[1] != 0 && @input[1] != y)
        @input[1] = y; depth = 2; k = 1
      else
        return false if a <= 0 || a >= @root || a != -b || lo < @root || hi < @root
        return false if @level[lo] == 0 || @level[lo] != @level[hi]
        x = a; depth = @level[lo]+1; k = @need[lo].min(@need[hi]+1)
    else
      return false
    return false if depth >= @root || (@input[depth] != 0 && @input[depth] != x)
    @input[depth] = x; @level[v] = depth; @need[v] = k
    @link[v] = @head[depth]; @head[depth] = v
    true

  -> decode
    i = 0
    while i < @nc-1
      # Ignore constraints outside the proof, including extra
      # at-least-one clauses over the leaves.
      if @lens[i] < 2 || @lens[i] > 3
        i += 1
        next
      v = 0-@lits[@offs[i]]
      if v >= @root
        j = i+1
        while j < @nc-1 && @lens[j] >= 2 && @lits[@offs[j]] == -v
          j += 1
        return false unless node(v,i,j-i)
        i = j
      else
        y = 0-@lits[@offs[i]+1]
        if @lens[i] == 2 && v > 0 && y > 0 && y < @root
          @edge[v*@root+y] = 1; @edge[y*@root+v] = 1
        i += 1
    return false unless @level[@root] == @root-1
    seen = i8[@root]; i = 1
    while i < @root
      x = @input[i]
      return false if x == 0 || seen[x] != 0
      seen[x] = 1; i += 1
    true

  -> partition
    first = i32[@root]; prior = i32[@root]
    x = 1; groups = 0
    while x < @root
      g = 1
      while g <= groups
        y = first[g]
        while y != 0 && @edge[x*@root+y] != 0
          y = prior[y]
        break if y == 0
        g += 1
      groups = g if g > groups
      @owner[x] = g; @left[g] += 1; prior[x] = first[g]; first[g] = x
      x += 1
    groups

  # Split a bound clause on the new leaf. When x holds it excludes
  # the previous disjunction for its own group. Under either value
  # the child bound then propagates a conflict.
  -> bound(v, x, open, k)
    return 0 if k <= 0
    if k > open.size
      @out.clause(0-v,x); @out.clause(0-v)
      return 0
    n = open.size-k+1
    mask = (1 << n)-1
    while mask < (1 << open.size)
      row = [0-v]; j = 0
      while j < open.size
        row.push(open[j]) if (mask & (1 << j)) != 0
        j += 1
      @out.row(row,x); @out.row(row)
      # Next combination of n open groups.
      low = mask & (0-mask); carry = mask+low
      mask = carry + (mask ^ carry)/(4*low)
    0

  -> prove
    return false if @nv < 3 || @nv > 1000000 || @nc < 3 || @nc > 3000000 || @lens[@nc-1] != 1
    @root = @lits[@offs[@nc-1]]
    return false if @root < 3 || @root > 8193
    @level = i32[@nv+1]; @need = i32[@nv+1]; @link = i32[@nv+1]
    @input = i32[@root]; @head = i32[@root]; @edge = i8[@root*@root]
    @owner = i32[@root]; @left = i32[@root]
    return false unless decode
    groups = partition
    return false if @need[@root] <= groups
    active = i32[groups+1]; done = 0; last = @nv; depth = 1
    while depth < @root
      return false if clock_ms() >= @deadline
      x = @input[depth]; g = @owner[x]; prev = active[g]
      @out.clause(0-x,0-prev) if prev != 0
      @left[g] -= 1
      if @left[g] == 0
        done += 1; active[g] = 0
      elsif prev == 0
        active[g] = x
      else
        last += 1; active[g] = last
        @out.clause(0-last,prev,x); @out.clause(last,0-prev); @out.clause(last,0-x)
      open = []; j = 1
      while j <= groups
        open.push(active[j]) if active[j] != 0
        j += 1
      return false if open.size > 15
      v = @head[depth]
      while v != 0
        bound(v,x,open,@need[v]-done)
        v = @link[v]
      depth += 1
    @out.clause
    true
