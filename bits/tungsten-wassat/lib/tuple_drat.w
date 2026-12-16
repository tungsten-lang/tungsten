# Lift a table constraint on short words into an explicit domain for
# each word. Every new literal names one bit pattern. Resolve on the
# bits to prove exhaustiveness, then search the resulting binary CSP.
use branch_drat

+ WassatTupleDRAT
  -> new(@formula,@out,@deadline)
    @nv = @formula["nvars"]; @last = @nv
    @clauses = []; @nlits = 0

  -> add(row)
    @clauses.push(row); @nlits += row.size
    @out.row(row)

  -> exhaust(bits,choices,depth,prefix)
    if depth < @width
      x = bits[depth]
      exhaust(bits,choices,depth+1,prefix+[x])
      exhaust(bits,choices,depth+1,prefix+[-x])
    @out.row(prefix+choices) if depth > 0

  -> domain(bits)
    choices = []; value = 0
    while value < (1 << @width)
      @last += 1; z = @last; choices.push(z)
      i = 0; row = [z]
      while i < @width
        x = bits[i]
        x = 0-x if (value & (1 << i)) == 0
        @out.clause(-z,x); row.push(-x)
        i += 1
      @out.row(row); value += 1
    exhaust(bits,choices,0,[])
    add(choices)
    i = 0
    while i < choices.size
      j = 0
      while j < i
        add([0-choices[i],0-choices[j]])
        j += 1
      i += 1

  # An original clause must prohibit a complete value of either one
  # word or two distinct words. No inferred graph edges are needed.
  -> forbid(c)
    return false unless c.size == @width || c.size == 2*@width
    a = @owner[c[0].abs]; b = 0; ma = 0; mb = 0; x = 0; y = 0
    c.each -> (lit)
      v = lit.abs; g = @owner[v]
      if g == a
        ma |= @bit[v]
        x |= @bit[v] if lit < 0
      else
        b = g if b == 0
        return false if b != g
        mb |= @bit[v]
        y |= @bit[v] if lit < 0
    size = 1 << @width
    return false if ma != size-1
    row = [0-(@nv+(a-1)*size+1+x)]
    if b != 0
      return false if mb != size-1
      row.push(0-(@nv+(b-1)*size+1+y))
    add(row)
    true

  -> prove
    return false if @nv < 4 || @nv > 384 || @formula["flat_ncl"] > 500000
    input = wassat_formula_clauses(@formula)
    @width = 7
    input.each -> (c) @width = c.size if c.size < @width
    return false if @width < 2 || @width > 6 || (1 << @width)+@width > @nv+4
    @owner = i64[@nv+1]; @bit = i64[@nv+1]; groups = []
    input.each -> (c)
      next unless c.size == @width && @owner[c[0].abs] == 0
      bits = c.map -> (x) x.abs
      bits = bits.sort; i = 0
      bits.each -> (v)
        return false if @owner[v] != 0
        @owner[v] = groups.size+1; @bit[v] = 1 << i; i += 1
      groups.push(bits)
    return false if groups.size*@width != @nv || groups.size > 64
    groups.each -> (bits) domain(bits)
    input.each -> (c)
      return false unless forbid(c)
    @out.start_prefix
    s = Wassat.new(@last,@clauses,0,0)
    begin
      s.branch_search(@clauses,@nlits,@out,@deadline)
    ensure
      s.release_arenas
