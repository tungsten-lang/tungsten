# Certify two aligned trees of binary adders. A local clause group may
# have a carry out with negative weight in the reverse sum trace. Moving
# that bit to the output side gives a small unsigned adder to replay.
use sum_trace
use adder_drat

+ WassatCountWord
  ro :bits, :left, :right, :size, :levels
  -> new(@bits,@left,@right,@levels)
    @size = @left == nil ? 1 : @left.size+@right.size

# Unused terms on the boundary may participate in a triple at a parent.
# The last prefix row counts how many of those terms are false.
+ WassatCountBound
  ro :limit, :bits, :rows
  -> new(@limit,@bits,@rows)

+ WassatSumDRAT
  -> new(@out,nv,@deadline)
    @one = nv+1; @zero = 0-@one
    @counter = WassatAdderDRAT.new(@out,nv,@deadline)
    @previous = nil; @current = nil

  -> start_word(base,width,bound)
    root = []; i = 0
    while i < width
      root.push(base+width-1-i)
      i += 1
    @candidate = [root,bound,[]]
    @valid = true
    @carry = 0

  -> identity(vars,size,weight,coef)
    return unless @valid
    # A negative incoming carry continues the preceding word.
    first = @carry == 0; i = 0
    while i < size
      if weight[vars[i]] < 0
        @valid = false if @carry != vars[i]
        @carry = 0
      i += 1
    groups = @candidate[2]
    groups.push([{},[],[]]) if first
    if @carry != 0 || groups.empty? || groups.size > 512
      @valid = false
      return
    group = groups[groups.size-1]
    pos = []; neg = []; extra = []; i = 0
    while i < size
      x = vars[i]; w = weight[x]; k = coef[i]
      if w > 0
        @valid = false if group[0].has_key?(w)
        group[0][w] = x
      elsif w == 0 && k > 0
        group[1].push([k,x])
      elsif w == 0 && k < 0
        @valid = false if @carry != 0
        @carry = x
      if k > 0
        pos.push([k,x])
      elsif k < 0
        neg.push([0-k,x])
      else
        extra.push(x)
      i += 1
    group[2].push([pos,neg,extra])

  -> finish_word
    @previous = @current
    @current = @valid && @carry == 0 ? @candidate : nil

  -> combine(@scale,@other)
    @triples = []

  -> charge(a,b,c)
    @triples.push([0-a,0-b,0-c])

  # Prove every output bit under every assignment to the inputs.
  # A complete assignment disagreeing with the local identity falsifies
  # an original clause. Resolve away the other output and auxiliary bits.
  -> replay(eq)
    inputs = eq[0]; outputs = eq[1]
    mask = 0
    outputs.each -> (term)
      w = term[0]
      return false if (w & (w-1)) != 0 || (w & mask) != 0
      mask |= w
    pattern = 0
    while pattern < (1 << inputs.size)
      guard = []; value = 0; j = 0
      inputs.each -> (term)
        on = (pattern & (1 << j)) != 0
        value += term[0] if on
        guard.push(on ? 0-term[1] : term[1])
        j += 1
      outputs.each -> (target)
        split = eq[2]+[]
        outputs.each -> (term) split.push(term[1]) if term[1] != target[1]
        x = target[1]
        @out.exclude_all(split,0,guard+[(value & target[0]) != 0 ? x : 0-x])
      pattern += 1
    true

  # Threshold k is the disjunction of exact words k, k+1, ...
  # Thus adjacent thresholds of opposite sign fix the word's bits.
  -> thresholds(bits)
    levels = []; k = 0
    while k < (1 << bits.size)
      levels.push(0); k += 1
    above = @zero
    while k > 0
      k -= 1
      z = @counter.fresh; wrong = []; i = 0
      bits.each -> (x)
        y = (k & (1 << i)) == 0 ? 0-x : x
        @out.clause(0-z,y)
        wrong.push(0-y); i += 1
      @out.row(wrong,z)
      v = @counter.fresh
      @out.clause(v,0-z); @out.clause(v,0-above)
      @out.clause(0-v,z,above)
      levels[k] = v
      above = v
    @out.exclude_all(bits,0,[levels[0]])
    levels

  -> ge(word,k)
    return @one if k <= 0
    k >= word.levels.size ? @zero : word.levels[k]

  # The two preceding grid entries force both children to equal their
  # upper bounds if the parent exceeds the sum of those bounds.
  -> add_bounds(word)
    l = word.left; r = word.right
    i = 0
    while i <= l.size
      j = 0
      while j <= r.size
        @out.clause(ge(l,i+1),ge(r,j+1),0-ge(word,i+j+1))
        j += 1
      i += 1

  -> tree(plan)
    owners = {}; groups = plan[2]; i = groups.size
    root = nil
    while i > 0
      i -= 1
      return nil if clock_ms() >= @deadline
      group = groups[i]; bits = []; w = 1
      while group[0].has_key?(w)
        bits.push(group[0][w]); w *= 2
      return nil if bits.empty? || bits.size != group[0].size || bits.size > 10
      low = []
      group[1].each -> (term) low.push(term[1]) if term[0] == 1
      return nil if low.size != 2
      children = []; terms = {}
      low.sort.each -> (x)
        child = owners.has_key?(x) ? owners[x] : WassatCountWord.new([x],nil,nil,[@one,x])
        children.push(child); w = 1
        child.bits.each -> (v)
          return nil if terms.has_key?(v)
          terms[v] = w; w *= 2
      return nil if terms.size != group[1].size
      group[1].each -> (term)
        return nil if !terms.has_key?(term[1]) || terms[term[1]] != term[0]
        terms[term[1]] = 0
      group[2].each -> (eq) return nil unless replay(eq)
      root = WassatCountWord.new(bits,children[0],children[1],thresholds(bits))
      return nil if root.size >= (1 << bits.size)
      owners[bits[0]] = root
      add_bounds(root)
    return nil if root == nil || root.bits != plan[0]
    @out.exclude_all(root.bits,0,[ge(root,plan[1])])
    root

  -> at(rows,k)
    @counter.at(rows[rows.size-1],k)

  # Append the right prefix to the left count. For each choice of the
  # last bit, the preceding prefix gives the corresponding upper bound.
  -> concatenate(left,right)
    rows = left.rows+[]; k = 0
    right.bits.each -> (x)
      k += 1
      rows.push(@counter.step(rows[rows.size-1],x))
      @counter.ordered(rows[rows.size-1],x)
      i = 0
      while i <= left.bits.size
        j = 0
        while j <= k
          row = [at(left.rows,i+1),@counter.at(right.rows[k],j+1),0-at(rows,i+j+1)]
          @out.row(row,x)
          @out.row(row)
          j += 1
        i += 1
    rows

  # Move a complete triple to the end. One of its terms is false by
  # resolution, so its three complemented bits increase the count by
  # at least one. The residual prefix is available to the next merge.
  -> gather(bits,rows)
    n = bits.size; taken = 0
    @triples.each -> (triple)
      present = 0
      triple.each -> (x)
        j = 0
        while j < n && bits[j] != x
          j += 1
        present += 1 if j < n
      if present == 3
        @out.row(triple)
        triple.each -> (x)
          j = 0
          while j < n && bits[j] != x
            j += 1
          n -= 1
          while j < n
            @counter.swap(bits,rows,j)
            @counter.ordered(rows[j+1],bits[j])
            j += 1
        k = 0
        while k <= n
          @out.exclude_all(triple,0,[0-@counter.at(rows[n],k),@counter.at(rows[n+3],k+1)])
          k += 1
        taken += 1
    taken

  # For each lower bound on B and each lower bound on false boundary
  # bits, certify A + 2B + false <= limit. Split the B count between
  # the children, then do the same for the false bits.
  -> envelope(a,b,node,left,taken)
    j = 0
    while j <= b.size
      return false if clock_ms() >= @deadline
      u = 0
      while u <= node.bits.size
        target = [0-ge(a,node.limit-2*j-u+1),0-ge(b,j),0-at(node.rows,u)]
        if left == nil
          @out.exclude_all([a.bits[0],b.bits[0]],0,target)
        else
          # Smaller splits have already been excluded, so a new
          # upper bound on the left fixes its count. The parent
          # threshold forces the rest onto the right. The final
          # split needs no upper bound, which discharges the clause.
          i = 0
          while i <= j && i <= b.left.size
            clause = target
            clause = target+[ge(b.left,i+1)] if i < j && i < b.left.size
            k = 0
            while k <= u+taken && k <= left.bits.size
              if k < u+taken && k < left.bits.size
                @out.row(clause,at(left.rows,k+1))
              else
                @out.row(clause)
              k += 1
            i += 1
        u += 1
      j += 1
    true

  -> merge(a,b)
    return nil if a.size != b.size || clock_ms() >= @deadline
    if a.size == 1
      bits = [0-a.bits[0],0-b.bits[0],0-b.bits[0]]; rows = [[]]
      bits.each -> (x)
        rows.push(@counter.step(rows[rows.size-1],x))
        @counter.ordered(rows[rows.size-1],x)
      result = WassatCountBound.new(3,bits,rows)
      return nil unless envelope(a,b,result,nil,0)
      return result
    left = merge(a.left,b.left); right = merge(a.right,b.right)
    return nil if left == nil || right == nil
    bits = left.bits+right.bits
    return nil if bits.size > 24
    rows = concatenate(left,right)
    taken = gather(bits,rows)
    n = bits.size-3*taken
    # At larger subtrees the unconditional bound suffices if the
    # root still closes. Dropping boundary terms only loses strength.
    n = 0 if a.size >= 32
    result = WassatCountBound.new(left.limit+right.limit-taken,bits.slice(0,n),rows.slice(0,n+1))
    return nil unless envelope(a,b,result,left,taken)
    result

  -> prove
    return false if @previous == nil || @current == nil || @scale+@other != 3
    @out.clause(@one)
    first = @scale == 2 ? @previous : @current
    second = @scale == 2 ? @current : @previous
    a = tree(first); b = tree(second)
    return false if a == nil || b == nil
    result = merge(a,b)
    return false if result == nil || result.limit >= first[1]+2*second[1]
    @out.clause
    true
