# Balanced square grids. Choose one color occurring at least ceil(n²/4)
# times. A row with h such cells consumes C(h,2) different column pairs,
# at least q*h-C(q+1,2) for every integer q. No two rows can use the
# same pair. Count just the selected color, sharing the proof across
# all four choices.
use occupancy_drat
use rectangle_bound

+ WassatOccupancyDRAT
  # If two colors occur at most a and b times in a prefix then their
  # union occurs at most a+b times. Only consider bounds that can
  # contribute to the final split at 2*limit-1.
  -> upper(xs,ys,a,b,total,limit)
    i = 1
    while i <= xs.size
      x = xs[i-1]; y = ys[i-1]; p = 0
      while p < limit && p <= i
        q = 2*limit-2-(xs.size-i)-p
        q = 0 if q < 0
        while q < limit && p+q < i
          row = [at(a[i],p+1),at(b[i],q+1),0-at(total[i],p+q+1)]
          @out.row(row,0-x); @out.row(row,0-y); @out.row(row)
          q += 1
        p += 1
      i += 1

  # A guard identifies the first color to reach the threshold.
  -> select_color(colors)
    cap = 2*@limit-1; triggers = []; counts = []; i = 0
    while i < 4
      a = colors[i]; b = colors[i+1]
      left = count(a,@limit); right = count(b,@limit)
      counts.push(left); counts.push(right)
      triggers.push(at(left[a.size],@limit)); triggers.push(at(right[b.size],@limit))
      bits = []; j = 0
      while j < a.size
        bits.push(0-both(0-a[j],0-b[j])); j += 1
      total = count(bits,cap)
      upper(a,b,left,right,total,@limit)
      if i == 0
        first = total; pair = bits
      else
        # Both pairs cannot occupy fewer than cap cells. For any
        # prefix, at least one count reaches its share.
        j = 1
        while j <= a.size
          @out.clause(pair[j-1],bits[j-1])
          p = j > cap ? j-cap+1 : 1
          while p <= j && p <= cap
            row = [at(first[j],p),at(total[j],j-p+1)]
            @out.row(row,0-bits[j-1]); @out.row(row)
            p += 1
          j += 1
      i += 2
    @out.row(triggers)
    @guards = []; prev = @one
    triggers.each -> (x)
      @guards.push(both(prev,x))
      prev = both(prev,0-x)
    @out.row(@guards)
    @chosen = []; j = 0
    while j < @side*@side
      @last += 1; z = @last; i = 0
      while i < 4
        g = @guards[i]; x = colors[i][j]
        @out.clause(z,-g,-x); @out.clause(-z,-g,x)
        i += 1
      @chosen.push(z); j += 1
    @cells = count(@chosen,@limit)
    i = 0
    while i < 4
      g = @guards[i]; j = 1
      while j <= @chosen.size
        h = 1
        while h <= @cells[j].size
          row = [0-g,0-at(counts[i][j],h),at(@cells[j],h)]
          @out.row(row,0-@chosen[j-1]); @out.row(row)
          h += 1
        j += 1
      @out.clause(-g,at(@cells[@chosen.size],@limit))
      i += 1
    @out.clause(at(@cells[@chosen.size],@limit))

  # A new selected cell produces one new pair for every earlier
  # selected cell. Combine this with the pairs already forced before
  # that cell, by induction on the second position of the pair.
  -> line_bound(xs,local,added,cap)
    i = 2
    while i <= @side
      x = xs[i-1]; start = (i-1)*(i-2)/2; h = 2
      while h <= i
        past = (h-1)*(h-2)/2
        need = h*(h-1)/2
        break if past >= cap
        j = 1
        while j < i
          k = 1
          while k <= j && k < h && past+k <= cap
            row = [0-x,0-at(added[start],past),0-at(local[j],k),at(added[start+j],past+k)]
            @out.row(row,0-xs[j-1]); @out.row(row)
            k += 1
          j += 1
        bound = need > cap ? cap : need
        row = [0-at(local[i],h),at(added[start+i-1],bound)]
        @out.row(row,0-x); @out.row(row)
        h += 1
      i += 1
    # Once the cap is reached, larger counts inherit the bound.
    h = 1
    while h <= @side
      @out.clause(0-at(local[@side],h),at(added[@pairs],@slope*h-@cost))
      h += 1

  -> union_bound(bits,added)
    if @rows.empty?
      @total = added; @occupied = bits
    else
      union = []; i = 0
      bits.each -> (x)
        @rows.each -> (row)
          y = row[i]
          @guards.each -> (g) @out.clause(0-g,0-x,0-y)
          @out.clause(-x,-y)
        y = @occupied[i]
        @out.clause(-x,-y)
        union.push(0-both(0-x,0-y)); i += 1
      result = count(union,@pairs)
      i = 1
      while i <= @pairs
        a = 0
        while a <= @total[i].size
          b = 0
          while b <= added[i].size && a+b <= i+1
            if a+b > 0
              row = [0-at(@total[i],a),0-at(added[i],b),at(result[i],a+b)]
              @out.row(row,0-@occupied[i-1]) if a > 0
              @out.row(row,0-bits[i-1]) if b > 0
              @out.row(row)
            b += 1
          a += 1
        i += 1
      @total = result; @occupied = union
    @rows.push(bits)

  # At most b hits in this row leave at least a-b in earlier rows.
  # Resolve the alternatives for b to obtain the affine bound at
  # every row boundary. The last bound exceeds the entire capacity.
  -> accumulate_line(r,local)
    base = (r-1)*@side; j = 1
    while j <= @side
      a = 1
      while a <= @cells[base+j].size
        b = 0
        while b < a && b <= j
          row = [0-at(@cells[base+j],a),at(local[j],b+1),at(@cells[base],a-b)]
          @out.row(row,0-@chosen[base+j-1]); @out.row(row)
          b += 1
        a += 1
      j += 1
    a = 1
    while a <= @cells[base+@side].size
      need = @slope*a-r*@cost
      if need > 0
        x = at(@cells[base+@side],a); y = at(@total[@pairs],need)
        b = 0
        while b < @side
          @out.clause(-x,y,at(local[@side],b+1))
          b += 1
        @out.clause(-x,y)
      a += 1

  -> dense_grid(shape)
    @side = shape/2048
    @pairs = @side*(@side-1)/2
    @slope = @side/4; @cost = @slope*(@slope+1)/2
    @limit = (@side*@side+3)/4
    return false if @slope*@limit-@side*@cost <= @pairs
    layout = i32[@nv]
    status = wassat_rectangle_check(@lits,@offs,@lens,@nv,@nc,shape,i64[32],i64[4],@deadline,layout)
    return false unless status == -1
    start
    colors = [[],[],[],[]]; j = 0
    while j < @nv
      colors[j%4].push(layout[j]); j += 1
    select_color(colors)
    r = 0
    while r < @side
      return false if clock_ms() >= @deadline
      xs = []; bits = []; i = 0
      while i < @side
        x = @chosen[r*@side+i]
        xs.each -> (y) bits.push(both(x,y))
        xs.push(x); i += 1
      local = count(xs,@side); cap = @slope*@side-@cost
      added = count(bits,cap)
      line_bound(xs,local,added,cap)
      union_bound(bits,added)
      r += 1
      accumulate_line(r,local)
    @out.clause
    true
