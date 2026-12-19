# An order-seven quasigroup proof. The decoder proposes a relabeling,
# line tables and selector trees. Every constraint sent to CDCL is
# derived on the original wires, including any symmetry restriction.
use selector_latin
use projection

+ WassatLatinDRAT
  -> new(@formula, @out, @deadline)
    @nv = @formula["nvars"]; @last = @nv
    @canonical = i64[@nv+1]; @m = i64[64]; @stop = i64[2]
    @m[9] = @deadline
    @cols = i64[7]; @symbols = i64[7]
    @lit = []; @rows = []; @keys = {}; @groups = []
    @digits = [0,1,2,3,4,5,6]

  -> fresh
    @last += 1
    @last

  -> q(a,b,c)
    1 + 49*a + 7*b + c

  -> translate(x)
    v = @canonical[x.abs]
    return 0 if v == 0
    wassat_qg_canonical_lit(x < 0 ? 0-v : v, @cols, @symbols)

  -> original(row)
    row.map -> (x) x < 0 ? 0-@lit[0-x] : @lit[x]

  -> keep(row)
    key = row.sort.join(",")
    if !@keys[key]
      @keys[key] = true
      @rows.push(row)
      @out.row(original(row))

  # Represent the absent symbol in each short cell by a fresh false
  # variable. Now relabeling all three axes acts on complete triples.
  -> align(state)
    # The decoder puts the more constrained axis first. Transpose its
    # cell labels as well, so the first seven tables always describe rows.
    if @m[36] != 0
      initial = i64[49]
      49.times -> (i) initial[(i%7)*7+i/7] = state[i]
      state = initial
      v = 1
      while v <= @nv
        x = @canonical[v]
        if x != 0
          p = x.abs-1
          y = q((p/7)%7,p/49,p%7)
          @canonical[v] = x < 0 ? 0-y : y
        v += 1
    return false if wassat_qg_align(state,@cols,@symbols) == 0
    v = 0
    while v <= 343
      @lit.push(0); v += 1
    v = 1
    while v <= @nv
      x = translate(v)
      if x != 0
        return false if @lit[x.abs] != 0
        @lit[x.abs] = x < 0 ? 0-v : v
      v += 1
    v = 1
    while v <= 343
      if @lit[v] == 0
        return false if (v-1) % 57 != 0
        @lit[v] = fresh
        keep([0-v])
      v += 1
    true

  # A repeated symbol leaves six other symbols to cover five cells.
  # In an exclusion encoding, first prove the missing coverage clauses.
  # Without symbol b the seven cells would share just six symbols.
  -> line(a,b,axis)
    xs = @digits.map -> (i) axis == 0 ? q(a,b,i) : (axis == 1 ? q(a,i,b) : q(i,a,b))
    if axis != 0 && @m[53] != 0
      matrix = []
      @digits.each -> (p)
        row = []
        @digits.each -> (d)
          row.push(@lit[axis == 1 ? q(a,p,d) : q(p,a,d)]) if d != b
        matrix.push(row)
      @last = @out.pigeonhole(matrix,original(xs),@last)
    keep(xs)
    i = 0
    while i < 7
      j = i+1
      while j < 7
        pair = [0-xs[i],0-xs[j]]
        if axis != 0 && @m[53] == 0 && @lit[xs[i]].abs <= @nv && @lit[xs[j]].abs <= @nv
          matrix = []
          @digits.each -> (d)
            if d != b
              row = []
              @digits.each -> (p)
                row.push(@lit[axis == 1 ? q(a,p,d) : q(p,a,d)]) if p != i && p != j
              matrix.push(row)
          @last = @out.pigeonhole(matrix,original(pair),@last)
        keep(pair)
        j += 1
      i += 1

  -> branch(parent, x)
    z = fresh
    @out.clause(-z,parent); @out.clause(-z,x)
    @out.clause(z,-parent,-x)
    z

  # Every unresolved clause contains the pivot. Define the conjunction
  # of each path by extension. Falsifying a leaf clause then rules out
  # its entire path by propagation, all the way up to the root.
  -> split(rows, parent, leaves, depth)
    return false if depth > 64 || clock_ms() >= @deadline
    candidates = nil
    rows.each -> (r)
      if r.empty?
        @out.clause(-parent)
        return true
      aux = r.select -> (x) @canonical[x.abs] == 0
      unless aux.empty?
        if candidates == nil
          candidates = aux.map -> (x) x.abs
        candidates = candidates.select -> (v) aux.include?(v) || aux.include?(0-v)
    if candidates == nil
      leaf = []
      rows.each -> (r)
        @out.row(r,0-parent)
        leaf.push(r.map -> (x) translate(x))
      leaves.push([parent,leaf])
      return true
    return false if candidates.empty?
    x = candidates.sort[0]
    left = branch(parent,x); right = branch(parent,0-x)
    @out.clause(-parent,left,right)
    choices = [x,0-x]
    i = 0
    while i < 2
      y = choices[i]; child = []
      rows.each -> (r)
        child.push(r.select -> (k) k != 0-y) unless r.include?(y)
      return false unless split(child,i == 0 ? left : right,leaves,depth+1)
      i += 1
    true

  -> leaf_key(leaf)
    parts = leaf.map -> (row) row.sort.join(",")
    parts.sort.join(";")

  -> remember(group, gate, leaf)
    key = leaf_key(leaf)
    if group[key] == nil
      group[key] = [@lit.size,leaf]
      @lit.push(gate)
    group[key][0]

  # Small leaves sometimes encode a disjunction of conjunctions.
  # Expand their truth tables so equivalent branches have the same
  # representation under a permutation. Each expansion is proved by
  # splitting on all remaining variables in postorder.
  -> cover(row, vars, i)
    if i < vars.size
      x = @lit[vars[i]]
      cover(row + [x],vars,i+1)
      cover(row + [0-x],vars,i+1)
    @out.row(row)

  -> expand(group, g, leaf)
    vars = []
    leaf.each -> (r)
      r.each -> (x)
        return remember(group,g,leaf) if x < 0
        vars.push(x) unless vars.include?(x)
    return remember(group,g,leaf) if vars.size > 6 || vars.empty?
    terms = []; ids = []; mask = 1
    while mask < (1 << vars.size)
      xs = []; j = 0
      while j < vars.size
        xs.push(vars[j]) if (mask & (1 << j)) != 0
        j += 1
      minimal = true
      terms.each -> (term)
        subset = term.all? -> (x) xs.include?(x)
        minimal = false if subset
      leaf.each -> (r)
        hit = r.any? -> (x) xs.include?(x)
        minimal = false unless hit
      if minimal
        terms.push(xs)
        units = xs.map -> (x) [x]
        entry = group[leaf_key(units)]
        if entry == nil
          z = fresh
          xs.each -> (x) @out.clause(0-z,@lit[x])
          neg = xs.map -> (x) 0-@lit[x]
          @out.row(neg,z)
          ids.push(remember(group,z,units))
        else
          ids.push(entry[0])
      mask += 1
    cover([0-g]+original(ids),vars,0)
    0

  -> selectors(lits,offs,lens,nc)
    heads = i64[128]; links = i64[nc]; scopes = i64[128]
    return false if wassat_qg_components(lits,offs,lens,nc,@nv,@canonical,heads,links,scopes,@m) == 0
    ci = 0
    while ci < nc
      row = []; j = 0
      while j < lens[ci]
        x = translate(lits[offs[ci]+j])
        break if x == 0
        row.push(x); j += 1
      keep(row) if j == lens[ci]
      ci += 1
    c = 0
    while c < @m[30]
      rows = []; link = heads[c]
      while link != 0
        ci = link-1; r = []; j = 0
        while j < lens[ci]
          r.push(lits[offs[ci]+j]); j += 1
        rows.push(r); link = links[ci]
      leaves = []; root = fresh
      @out.clause(root)
      return false unless split(rows,root,leaves,0)
      scope = scopes[c]; first = wassat_qg_ctz(scope)
      rm = 127 << (7*(first/7)); cm = 4432676798593 << (first%7)
      if (scope & rm) != scope && (scope & cm) != scope
        group = {}
        leaves.each -> (pair)
          if pair[1].size <= 8
            expand(group,pair[0],pair[1])
          else
            remember(group,pair[0],pair[1])
        ids = []
        group.values.each -> (entry)
          ids.push(entry[0])
          entry[1].each -> (r) keep([0-entry[0]] + r)
        return false if ids.empty?
        keep(ids)
        @groups.push(group)
      c += 1
    true

  # For each disallowed permutation, the seven chosen positions kill
  # every branch of at least one line-local tree. Keep column exclusions
  # for CDCL. Compress the rows only if all live permutations cube to I.
  -> exclusions(tables, tuples)
    line = 0; perm = i64[7]; f = i64[7]
    @cubic = true; excluded = []
    while line < 14
      base = 10*line; t = tables[base+9]
      limit = t+7*tables[base+7]; i = 0
      while i < 7
        perm[i] = i; i += 1
      more = 1
      while more != 0
        ok = t < limit; i = 0; row = []; missing = false
        while i < 7
          if ok && tuples[t+i] != perm[i]
            ok = false
          f[@cols[i]] = @symbols[perm[i]]
          x = wassat_qg_canonical_lit(1+7*tables[base+i]+perm[i],@cols,@symbols)
          row.push(0-x)
          missing = true if @lit[x].abs > @nv
          i += 1
        if ok
          if line < 7
            i = 0
            while i < 7
              @cubic = false if f[f[f[i]]] != i
              i += 1
          t += 7
        elsif !missing
          if line < 7
            excluded.push(row)
          else
            keep(row)
        more = wassat_qg_next_perm(perm)
      return false if t != limit || clock_ms() >= @deadline
      line += 1
    excluded.each -> (row)
      if @cubic
        @out.row(original(row))
      else
        keep(row)
    true

  # Complete a partial injection in postorder. The last unfilled
  # position is forced by the exact-one clauses. A positive consequent
  # is false throughout the failed branch.
  -> complete(a, positions, values, except, row)
    if wassat_qg_pop(positions) > 1
      i = wassat_qg_ctz(positions); bits = values
      while bits != 0
        d = wassat_qg_ctz(bits); bits &= bits-1
        x = @lit[q(a,i,d)]
        if x != except && x.abs <= @nv
          complete(a,positions & (positions-1),values ^ (1 << d),except,row+[0-x])
    @out.row(row)

  -> cycles
    @digits.each -> (a)
      @digits.each -> (b)
        @digits.each -> (d)
          if b != d
            @digits.each -> (e)
              if d != e
                row = [0-q(a,b,d),0-q(a,d,e)]
                row.push(q(a,e,b)) if b != e
                complete(a,127 ^ (1 << b) ^ (1 << d),127 ^ (1 << d) ^ (1 << e),@lit[q(a,e,b)],original(row))
                keep(row)

  # Match the complete set of projected clauses, including auxiliary
  # branches, under a transposition. Only exact matches authorize it.
  -> permutation(a,b)
    result = i64[@lit.size]; v = 1
    while v <= 343
      result[v] = wassat_qg_swap_lit(v,a,b)
      v += 1
    @groups.each -> (group)
      group.values.each -> (entry)
        leaf = []
        entry[1].each -> (r)
          leaf.push(r.map -> (x) wassat_qg_swap_lit(x,a,b))
        other = group[leaf_key(leaf)]
        return nil if other == nil
        result[entry[0]] = other[0]
    @rows.each -> (r)
      image = r.map -> (x) x < 0 ? 0-result[0-x] : result[x]
      return nil unless @keys[image.sort.join(",")]
    result

  # Normalize one link of the cycle containing zero. Exactly one case
  # literal holds. A fresh copy of every wire takes the value of its
  # preimage in that case. Mutual exclusion makes the definitions RAT.
  # Prove the new CNF first under each case and then unconditionally.
  -> normalize(pos)
    target = pos+1; cases = []; maps = []; j = target
    while j < 7
      mapping = permutation(j,target)
      return false if mapping == nil
      cases.push(@lit[q(0,pos,j)]); maps.push(mapping)
      j += 1
    @out.row(cases)
    renamed = [0]; v = 1
    while v < @lit.size
      z = fresh; renamed.push(z); i = 0
      while i < cases.size
        s = cases[i]; old = @lit[maps[i][v]]
        if old == s
          @out.clause(z,-s)
        else
          @out.clause(-z,-s,old)
          @out.clause(z,-s,-old)
        i += 1
      v += 1
    @lit = renamed
    @rows.each -> (r)
      row = original(r)
      cases.each -> (s) @out.row(row,0-s)
      @out.row(row)
    keep([q(0,pos,target)])
    true

  -> prove
    nc = @formula["flat_ncl"]; ls = @formula["flat_lits"]
    os = @formula["flat_offs"]; ns = @formula["flat_lens"]
    return false if @nv < 49 || @nv > 10000 || nc < 100 || nc > 100000 || ls.size > 1048576
    state = i64[2176*8]; tables = i64[140]; tuples = i64[14*4164*7]
    @m[52] = 1
    ok = wassat_qg_decode_native(ls,os,ns,@nv,nc,state,tables,tuples,i64[14*7*7*66],
      i64[16384],i64[16384],i64[131072],i64[7*64*2],i64[7*2],@canonical,@m,@stop)
    return false if ok == 0 || !align(state)
    if @m[36] != 0
      14.times -> (i)
        7.times -> (j)
          k = 10*i+j; p = tables[k]
          tables[k] = (p%7)*7+p/7
    @digits.each -> (a)
      @digits.each -> (b)
        line(a,b,0); line(a,b,1); line(a,b,2)
    lits = i64[ls.size]; offs = i64[nc]; lens = i64[nc]
    return false if wassat_qg_reduce(ls,os,ns,nc,i64[@nv+1],lits,offs,lens,@m,@stop) == 0
    return false unless selectors(lits,offs,lens,@m[21])
    return false unless exclusions(tables,tuples)
    cycles if @cubic
    # A second link can return to zero unless the cycle has length three.
    moves = 0; limit = @cubic ? 2 : 1
    while moves < limit && normalize(moves)
      moves += 1
    wassat_prof_note("Latin renamings=[moves]") if env("WASSAT_PROFILE") == "1"
    project = WassatProjection.new(@out,@last)
    @rows.each -> (row) project.add(original(row))
    project.solve(@deadline,5000000)
