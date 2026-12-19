# Name each nontrivial BDD node by a fresh mux. A complemented edge
# is just a negated literal. Replay each conjunction by Shannon expansion
# on the first remaining input and resolve the two cofactor lemmas.
use ordered_bdd
use projected_drat

+ WassatOrderedBDD
  -> literal(edge)
    x = @labels[edge/2]
    (edge & 1) == 0 ? x : 0-x

  -> define_nodes(gate)
    @labels = i32[@work[0]]; @labels[0] = -1
    @pins = i32[@nv+1025]
    v = 2
    while v <= @nv
      if gate[3*v] == 0
        k = @value[v]/2
        @pins[@nodes[3*k]] = v
        @labels[k] = v
      v += 1
    k = 1
    while k < @work[0]
      return false if (k & 4095) == 0 && clock_ms() >= @work[3]
      if @labels[k] == 0
        x = @pins[@nodes[3*k]]
        lo = literal(@nodes[3*k+1]); hi = literal(@nodes[3*k+2])
        return false if x == 0 || lo == 0 || hi == 0
        z = @nv+k; @labels[k] = z
        @out.clause(-z,x,lo); @out.clause(-z,-x,hi)
        @out.clause(z,x,-lo); @out.clause(z,-x,-hi)
      k += 1
    true

  -> child(e, level, side)
    i = 3*(e/2)
    return e if e < 2 || @nodes[i] != level
    @nodes[i+side] ^ (e & 1)

  # Each cached pair determines its unique reduced product. A collision
  # costs a fresh derivation, never an unproved equality.
  -> product(x,y,z)
    return true if x < 2 || y < 2 || (x ^ y) < 2
    return false if wassat_rel_stop(@work)
    p = 2*(wassat_rel_hash(0,x,y) & (@proved.size/2-1))
    return true if @proved[p] == x && @proved[p+1] == y
    level = @nodes[3*(x/2)].min(@nodes[3*(y/2)])
    return false unless product(child(x,level,1),child(y,level,1),child(z,level,1))
    return false unless product(child(x,level,2),child(y,level,2),child(z,level,2))
    a = literal(x); b = literal(y); r = literal(z); pin = @pins[level]
    @out.clause(-r,a,pin); @out.clause(-r,a)
    @out.clause(-r,b,pin); @out.clause(-r,b)
    @out.clause(r,-a,-b,pin); @out.clause(r,-a,-b)
    @proved[p] = x; @proved[p+1] = y
    true

  -> derive(gate, @out)
    return false unless define_nodes(gate)
    @proved = i32[@cache.size]
    v = 2
    while v <= @nv
      return false if (v & 4095) == 0 && clock_ms() >= @work[3]
      a = gate[3*v]; b = gate[3*v+1]; c = gate[3*v+2]
      if a != 0
        u = @value[v]; r = literal(u)
        if c == 0
          return false unless product(edge(a),edge(b),u)
        else
          # Expand the same two guarded products as in solve. For
          # equal branches the selector split alone proves the gate.
          if edge(b) != edge(c)
            x = edge(a); lo = both(x^1,edge(c)); hi = both(x,edge(b))
            return false if @work[2] != 0
            return false unless product(x^1,edge(c),lo) && product(x,edge(b),hi)
            return false unless product(lo^1,hi^1,u^1)
          @out.clause(-v,r,a); @out.clause(v,-r,a)
        @out.clause(-v,r); @out.clause(v,-r)
      v += 1
    @out.clause
    true
