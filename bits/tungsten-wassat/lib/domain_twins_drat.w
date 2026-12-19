# For each equivalence class introduce the disjunction of its signed
# choices. All members have the same exclusions in other rows, so a
# single true class propagates all the exclusions of its representative.
use domain_twins
use projected_drat

# Keep the sign bit of a full exclusion word in the native i64.
-> wassat_twins_columns(masks, offset, columns) (i64[] i64 i32[]) i64
  bits = masks[offset] ## i64
  n = 0 ## i64
  one = 1 ## i64
  while bits != 0
    bit = wassat_block_ctz64(bits) ## i64
    columns[n] = bit
    bits ^= one << bit
    n += 1
  n

+ WassatTwinsDRAT
  -> new(@out,@deadline)

  -> prove(f)
    nc = f["flat_ncl"]
    return false if nc < 2 || nc > 20000000 || f["flat_lits_bits"] == 32
    width = 0; lens = f["flat_lens"]; i = 0
    while i < nc
      width = lens[i] if lens[i] > width
      i += 1
    wassat_domain_twins_refute(f,width,i64[3],self)

  -> derive(width,rows,pos,sign,reps,sizes,masks,limits)
    n = 64*rows; labels = i32[n]
    inputs = i32[width*rows]; cells = []; i = 0
    while i < n
      cells.push([]); i += 1
    v = 1
    while v < pos.size
      if pos[v] != 0
        p = pos[v]-1
        inputs[p] = sign[v]
        cells[reps[n+p]].push(sign[v])
      v += 1
    last = pos.size-1; i = 0
    while i < rows
      line = []; j = 0
      while j < sizes[i]
        k = 64*i+j; xs = cells[k]
        if xs.size == 1
          labels[k] = xs[0]
        else
          last += 1; labels[k] = last
          @out.row(xs,0-last)
          xs.each -> (x) @out.clause(last,0-x)
        line.push(labels[k]); j += 1
      @out.row(line); i += 1
    k = 0; columns = i32[64]
    while k < n
      if cells[k].size > 1
        return false if clock_ms() >= @deadline
        v = reps[k]; j = 0
        while j < rows
          word = 0
          while word*64 < width
            count = wassat_twins_columns(masks,2*(v*rows+j)+word,columns)
            while count > 0
              count -= 1
              x = inputs[j*width+64*word+columns[count]]
              @out.clause(0-labels[k],0-x)
            word += 1
          j += 1
      k += 1
    # Close the previous child whenever the search returns to its
    # parent. Its siblings cover all choices left by unit propagation.
    path = []; i = 1
    while i < limits[0]
      code = limits[4+i]; depth = code / n
      while path.size >= depth
        @out.row(path); path.pop
      path.push(0-labels[code % n])
      i += 1
    while !path.empty?
      @out.row(path); path.pop
    @out.clause
    true
