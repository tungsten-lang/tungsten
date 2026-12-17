# Use three free rounds and the fixed partition of a design. Name
# groups by their member in the first fixed class, then name classes
# by the entry in the first column. Both permutations are constructed
# in DRAT. No symmetry assumption or arithmetic obstruction is an axiom.
use verify
use ../projection

+ WassatDesignDRAT
  -> new(@f,@out,@deadline)
    @last = @f["nvars"]

  -> fresh
    @last += 1
    @last

  -> conclude(row,project)
    if project
      @proj.add(row)
    else
      @out.row(row)

  # Prove a clause by cases over a previously established disjunction.
  -> split(row,guards,project = false)
    guards.each -> (x) @out.row(row,0-x)
    conclude(row,project)

  # A fresh literal for the value selected by an at-most-one vector.
  # Every nontrivial resolvent on z is a guard exclusion.
  -> mux(guards,values)
    z = fresh
    @ix.each -> (i)
      @out.clause(z,0-guards[i],0-values[i])
      @out.clause(0-z,0-guards[i],values[i])
    z

  -> distinct(xs)
    @ix.each -> (i)
      @ix.each -> (j)
        @out.clause(0-xs[i],0-xs[j]) if j < i

  # A square matrix with occupied rows and disjoint columns cannot
  # omit a column. Omitting it would fit q pigeons into q-1 holes.
  -> cover(rows)
    @ix.each -> (c)
      col = rows.map -> (row) row[c]
      reduced = rows.map -> (row)
        rest = []
        @ix.each -> (j) rest.push(row[j]) if j != c
        rest
      @last = @out.pigeonhole(reduced,col,@last)

  -> flag(r,p,t)
    a = p < t ? p : t
    b = p < t ? t : p
    @d["equalities"][r*@n*@n+a*@n+b]

  -> word(r,p)
    w = @d["grid"][r*@n+p]-1
    bits = [0,0,0]; i = 0
    while i < 3
      v = @d["words"][3*w+i]
      bits[@d["coordinates"][v]] = @d["phases"][v] == 0 ? v : 0-v
      i += 1
    bits

  -> total(bits,row,depth)
    if depth < 3
      x = bits[depth]
      total(bits,row+[x],depth+1)
      total(bits,row+[0-x],depth+1)
    @out.row(row)

  -> labels(r,domains)
    mask = 0
    @players.each -> (p) mask |= domains[@d["grid"][r*@n+p]-1]
    codes = []; i = 0
    while i < 8
      codes.push(i) if (mask & (1 << i)) != 0
      i += 1
    i = 0
    while codes.size < @q
      codes.push(i) if (mask & (1 << i)) == 0
      i += 1
    @players.map -> (p)
      bits = word(r,p)
      xs = codes.map -> (c)
        z = fresh; row = [z]; i = 0
        while i < 3
          x = (c & (1 << i)) == 0 ? 0-bits[i] : bits[i]
          @out.clause(0-z,x); row.push(0-x); i += 1
        @out.row(row)
        z
      total(bits,xs,0)
      xs

  # A member of each class selects the first-class player with the
  # same label. Establish every needed implication to the original
  # comparison flags, even when the input only defines them one way.
  -> names(r,domains)
    lab = labels(r,domains)
    first = @classes[0]
    anchors = first.map -> (p) lab[p]
    @ix.each -> (j) distinct(anchors.map -> (xs) xs[j])
    cover(anchors)
    match = @players.map -> (p)
      xs = anchors.map -> (ys) mux(lab[p],ys)
      split(xs,lab[p])
      @ix.each -> (j)
        @ix.each -> (c)
          @out.clause(0-xs[j],0-anchors[j][c],lab[p][c])
          split([0-xs[j],0-xs[c]],lab[p]) if c < j
      xs
    # Resolve the self-match against the player's label domain before
    # using these diagonal entries to fix the first row of each square.
    @ix.each -> (j) @out.clause(match[first[j]][j])
    @players.each -> (p)
      @players.each -> (t)
        if p < t
          e = flag(r,p,t)
          @ix.each -> (j) split([0-match[p][j],0-match[t][j],e],anchors[j])
    @classes.each -> (group)
      rows = group.map -> (p) match[p]
      @ix.each -> (j) distinct(rows.map -> (xs) xs[j])
      cover(rows)
    match

  # For a fixed class, tabulate the bijection from round r to s.
  # Both orientations select the same player.
  -> relation(group,r,s)
    @ix.map -> (j)
      choice = group.map -> (p) r[p][j]
      @ix.map -> (k)
        other = group.map -> (p) s[p][k]
        z = mux(choice,other)
        @ix.each -> (i)
          @out.clause(0-z,0-other[i],choice[i])
        z

  -> local_lines(mat,group,r,s)
    @ix.each -> (j)
      row = mat[j]
      col = mat.map -> (xs) xs[j]
      left = group.map -> (p) r[p][j]
      right = group.map -> (p) s[p][j]
      split(row,left); split(col,right)
      @ix.each -> (k)
        @ix.each -> (h)
          if h < k
            split([0-row[k],0-row[h]],left)
            split([0-col[k],0-col[h]],right)

  # If two classes contain the same pair of names, their selected
  # players meet twice. Exhaust the two player choices by resolution.
  -> squares(r,s)
    mats = @classes.map -> (group)
      mat = relation(group,r,s)
      local_lines(mat,group,r,s)
      mat
    @ix.each -> (j)
      plane = mats.map -> (mat) mat[j]
      @ix.each -> (k)
        @ix.each -> (a)
          @ix.each -> (b)
            if b < a
              row = [0-plane[a][k],0-plane[b][k]]
              guards = @classes[b].map -> (p) r[p][j]
              @classes[a].each -> (p) split(row+[0-r[p][j]],guards)
              @out.row(row)
      cover(plane)
    mats

  # If any two of (column, color), (column, value), (color, value)
  # occur, the third occurs on the very same player. After reordering,
  # use the choice of the original class as the case split instead.
  -> compose(tables,original)
    @ix.each -> (i)
      @ix.each -> (j)
        guards = @order[i]
        if original != nil
          guards = @classes[i].map -> (p) original[p][j]
        @ix.each -> (k)
          @ix.each -> (h)
            a = tables[0][i][j][k]
            b = tables[1][i][j][h]
            c = tables[2][i][k][h]
            split([0-a,0-b,c],guards,original == nil)
            split([0-a,b,0-c],guards,original == nil)
            split([a,0-b,0-c],guards,original == nil)

  -> line(xs,guards)
    split(xs,guards,true)
    @ix.each -> (i)
      @ix.each -> (j)
        split([0-xs[i],0-xs[j]],guards,true) if j < i

  -> normalize(mats)
    table = @ix.map -> (i)
      @ix.map -> (j)
        @ix.map -> (k)
          xs = mats.map -> (mat) mat[j][k]
          z = mux(@order[i],xs)
          @proj.wire(z)
          z
    @ix.each -> (i)
      @ix.each -> (j)
        line(table[i][j],@order[i])
        line(table[i].map -> (xs) xs[j],@order[i])
        across = table.map -> (mat) mat[i][j]
        old = mats.map -> (mat) mat[i][j]
        split(across,old,true)
        @ix.each -> (a)
          @ix.each -> (b)
            split([0-across[a],0-across[b]],@order[a],true) if b < a
        @proj.add([table[i][j][j]]) if i == 0
    table

  -> prove
    m = i64[64]; m[2] = @deadline; stop = i64[2]
    @d = wassat_affine_design_decode(@f,m,stop)
    return false if @d == nil || @d["rounds"] != 6
    layout = {}
    return false unless wassat_affine_design_verify(@f,@d,m,stop,layout) == -1
    @q = @d["rounds"]; @n = @d["players"]
    @ix = []; @players = []; @classes = []; ids = {}; p = 0
    while p < @n
      root = wassat_affine_design_gauge_root(p+1,layout["parent"])
      unless ids.has_key?(root)
        ids[root] = @classes.size; @ix.push(@classes.size); @classes.push([])
      @classes[ids[root]].push(p); @players.push(p)
      p += 1
    @proj = WassatProjection.new(@out,@last+100000)
    x = names(0,layout["domains"])
    y = names(1,layout["domains"])
    z = names(2,layout["domains"])
    a = squares(x,y)
    tables = [a,squares(x,z),squares(y,z)]
    return false if clock_ms() >= @deadline
    @order = @ix.map -> (i)
      a.map -> (mat) mat[0][i]
    compose(tables,x)
    reduced = tables.map -> (mats) normalize(mats)
    @ix.each -> (j) @proj.add([reduced[0][j][0][j]])
    compose(reduced,nil)
    @proj.solve(@deadline,1000000)
