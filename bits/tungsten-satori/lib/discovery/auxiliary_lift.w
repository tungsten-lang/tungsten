# A two-step nilpotent ideal U + Z with U = V^r and [U,U] in Z.
# The stabilizer H acts by derivations. In the displayed splitting
# auxiliary vectors are z - T(z), so [U,U] has coordinates T(z), z.
# Equivariant T preserves the decomposition as H-modules. An arbitrary
# T only preserves the specified H subalgebra and the input action.
+ AuxiliaryLift
  ro :mode, :copies, :basis, :rules, :width, :table, :start, :n

  -> new(@mode,@copies,@square,@m)
    @d = @square.d
    @rules = []
    @free = @mode == :free_complement
    @width = @free ? 0 : (@copies == 1 ? @d*(@d-1)/2 : @d*@d)*(@m+@d)
    @basis = []
    size = @free ? @d*(@d-1)/2 : @m+@d
    size.times -> (i) @basis.push(i)
    @start = @m+size
    @n = @start+@copies*@d

  # Choose one free variable of the reduced system. The unused lower
  # triangle is not part of the domain of an alternating projection.
  -> projection(search,adjoint)
    ordered = @copies > 1
    system = BilinearMapKernel.new(@square,@m,adjoint,ordered)
    if system.full?()
      if !ordered
        search.absent = [adjoint,system]
      return nil
    w = system.width
    free = nil
    values = []
    (@d*@d).times -> (ij)
      values.push({})
      if free == nil && (ordered || ij / @d < ij % @d)
        w.times -> (k)
          id = ij*w+k
          if free == nil && system.pivots[id] == nil
            free = id
    values[free / w][free % w] = Q_ONE
    system.pivots.each -> (id,pair)
      q = pair[0][free]
      if q != nil
        values[id / w][id % w] = q_neg(q)
    values

  # Under the change of basis each input coordinate x_i becomes
  # x_i - T(z)_i and each central output z contributes z + T(z).
  # Transport sparse elementary wedges instead of multiplying dense
  # change-of-basis matrices for every triple.
  -> shear(z,i)
    @in[i][z] = Q_NEG_ONE
    @out[z][i] = Q_ONE

  -> add(i,j,k,q)
    @in[i].each -> (a,u)
      @in[j].each -> (b,v)
        if a != b
          scale = q_mul(q,q_mul(u,v))
          if a < b
            insert(a,b,k,scale)
          else
            insert(b,a,k,q_neg(scale))

  -> insert(a,b,k,q)
    row = @table[a][b]
    if row == nil
      row = {}
      @table[a][b] = row
    poly_add_scaled!(row,@out[k],q)

  -> wedge(i,j)
    @m+i*(2*@d-i-1)/2+j-i-1

  -> exterior(a,input,i,j,q)
    if i < j
      add(a,input,wedge(i,j),q)
    elsif i > j
      add(a,input,wedge(j,i),q_neg(q))

  # H acts on the auxiliary coordinates by exterior square or by
  # adjoint plus the input representation, respectively.
  -> generate(a)
    adj = @square.adjoint(a)
    op = @square.action(a)
    adj.each_with_index -> (col,i)
      col.each -> (k,q)
        if a < i
          add(a,i,k,q)
        if !@free
          add(a,@m+i,@m+k,q)
    op.each_with_index -> (col,i)
      col.each -> (k,q)
        @copies.times -> (b) add(a,@start+b*@d+i,@start+b*@d+k,q)
        if !@free
          add(a,2*@m+i,2*@m+k,q)
      if @free
        j = i+1
        while j < @d
          input = wedge(i,j)
          col.each -> (k,q) exterior(a,input,k,j,q)
          op[j].each -> (k,q) exterior(a,input,i,k,q)
          j += 1

  -> discover(search,d)
    if @m == 0 || @d < 2
      return nil
    if !@free
      product = projection(search,false)
      if product == nil
        return nil
      moment = projection(search,true)
      if moment == nil
        return nil
    @table = []
    @in = []
    @out = []
    @n.times -> (i)
      @table.push(Array.new(@n,nil))
      @in.push({i => Q_ONE})
      @out.push({i => Q_ONE})
    if @free
      # The first elementary wedge has nonzero images in H and V.
      shear(@m,0)
      shear(@m,@start)
    else
      @m.times -> (i) shear(@m+i,i)
      @d.times -> (i) shear(2*@m+i,@start+i)
    @m.times -> (a) generate(a)
    @d.times -> (i)
      j = @copies == 1 ? i+1 : 0
      while j < @d
        x = @start+i
        y = @n-@d+j
        if @free
          add(x,y,wedge(i,j),Q_ONE)
        else
          moment[i*@d+j].each -> (k,q) add(x,y,@m+k,q)
          product[i*@d+j].each -> (k,q) add(x,y,2*@m+k,q)
        j += 1
    @table.each_with_index -> (row,i)
      row.each_with_index -> (entry,j)
        if i < j && entry != nil
          if entry.empty?()
            row[j] = nil
          else
            @table[j][i] = poly_scale(entry,Q_NEG_ONE)
    search.lie.realize(self) ? self : nil
