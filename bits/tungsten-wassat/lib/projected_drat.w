# Lift RUP additions from a compact CNF to the original variables. A
# projected clause is implied under the cofactor and optional second
# assumption. Prefix every lemma with their negations, including the
# final empty clause. Keep all additions across queries and ignore
# deletions. This is valid for RUP, not for arbitrary RAT additions.
use solver
use drat_output

# A guard can also occur inside the lifted lemma, and counter
# endpoints can name the same constant. Keep first occurrences in
# order (the first literal can be a RAT pivot). Leave the source
# intact because the next lemma can reuse its prefix.
-> wassat_projected_unique(src,n,dst,seen) (i64[] i64 i64[] i8[]) i64
  count = 0 ## i64
  i = 0 ## i64
  result = 0 ## i64
  while i < n
    x = src[i] ## i64
    v = x.abs ## i64
    if v >= seen.size
      result = 0-v
      break
    sign = x < 0 ? -1 : 1
    if seen[v] == 0
      seen[v] = sign
      dst[count] = x; count += 1
    elsif seen[v] != sign
      break
    i += 1
  result = count if i == n
  while count > 0
    count -= 1
    seen[dst[count].abs] = 0
  result

+ WassatProjectedDRAT
  ro :path, :segment
  ro :closed, :compressed

  -> new(@path, @segment, nv, compressed = false)
    @compressed = compressed
    @limit = nv
    @clause = i64[nv+4]
    @unique = i64[nv+4]
    @seen = i8[nv+1]
    @bytes = u8[1048576 + 12*(nv+4)]
    @used = 0
    @guard = 0
    @closed = false

  -> append(bytes,n)
    raise "cannot append projected DRAT" unless wassat_drat_chunk(@path,bytes,n,@compressed)

  -> flush
    if @used > 0
      append(@bytes,@used)
      @used = 0
    0

  -> emit(n)
    width = wassat_projected_unique(@clause,n,@unique,@seen)
    while width < 0
      @seen = i8[2*(1-width)]
      width = wassat_projected_unique(@clause,n,@unique,@seen)
    return 0 if width == 0 && n != 0
    @closed = true if n == 0
    flush if @used >= 1048576
    @used = wassat_drat_put(@bytes, @used, @bytes.size, @unique, 0, width, 0)
    raise "projected DRAT clause overflow" if @used < 0
    0

  -> clause(a = 0, b = 0, c = 0, d = 0)
    @clause[0] = a; @clause[1] = b; @clause[2] = c; @clause[3] = d
    emit(a == 0 ? 0 : (b == 0 ? 1 : (c == 0 ? 2 : (d == 0 ? 3 : 4))))

  # Cook's pigeonhole reduction under one or two assumptions. Gates
  # are unconditional, the row clauses carry the failed assumptions.
  -> pigeonhole(matrix, guard, last)
    q = matrix
    while q.size > 2
      next_rows = []; m = q.size-1; i = 0
      while i < m
        row = []; j = 0
        while j < m-1
          a = q[i][j]; b = q[i][m-1]; c = q[m][j]; last += 1; z = last
          self.clause(z,-a); self.clause(z,-b,-c)
          self.clause(-z,a,b); self.clause(-z,a,c)
          row.push(z); j += 1
        self.row(guard + row)
        next_rows.each -> (prior)
          j = 0
          while j < m-1
            a = row[j]; b = prior[j]
            self.clause(-a,-b,q[m][j]); self.clause(-a,-b)
            j += 1
        next_rows.push(row); i += 1
      q = next_rows
    self.row(guard)
    last

  -> row(xs, guard = 0)
    n = 0
    if guard != 0
      @clause[0] = guard; n += 1
    i = 0
    while i < xs.size
      @clause[n] = xs[i]; i += 1; n += 1
    emit(n)

  # The caller has established that fixing these variables makes
  # the negated clause inconsistent by propagation. Resolve the
  # two children at every branch, ending with the requested clause.
  -> exclude_all(xs,i,clause)
    if i < xs.size
      exclude_all(xs,i+1,clause+[xs[i]])
      exclude_all(xs,i+1,clause+[0-xs[i]])
    self.row(clause)

  # Visit the subsets of false inputs in postorder. Every skipped
  # input is forced true by a previous clause containing just that
  # input and a subset of this prefix. The resulting complete input
  # propagates through all gates to a failed assertion.
  -> exclude_inputs(inputs,n,deadline,i = 0,depth = 0)
    return false if i < 12 && clock_ms() >= deadline
    while i < n
      @clause[depth] = inputs[i]
      i += 1
      return false unless exclude_inputs(inputs,n,deadline,i,depth+1)
    emit(depth)
    true

  # Consume a private query's scratch row before the mapping is released.
  -> mapped_row(xs, n, prefix = nil)
    base = prefix == nil ? 0 : prefix.size
    raise "oversized lifted clause" if n+base > @clause.size
    i = 0
    while i < base
      @clause[i] = prefix[i]
      i += 1
    i = 0
    while i < n
      @clause[base+i] = xs[i]
      i += 1
    emit(n+base)

  # A sweep has two implication trees per equivalence. Each tree
  # records the prefix of every refuted left child in postorder.
  -> implication(control, a, b, state, pos, last)
    base = control == 0 ? 0 : 1
    @clause[0] = 0-control
    @clause[base] = 0-a; @clause[base+1] = b
    base += b == 0 ? 1 : 2
    while pos < last
      width = state[pos]
      pos += 1
      i = 0
      while i < width
        @clause[base+i] = state[pos+i]
        i += 1
      emit(base+width)
      pos += width
    emit(base)

  -> start_case(guard, second = 0)
    @guard = guard
    @second = second
    raise "cannot initialize projected DRAT" unless write_file(@segment, "")

  # A forward checker can try the following small set of projected
  # premises first. This comment changes no DRAT inference.
  -> start_projection
    marker("c wassat projection\n")

  # The first verified unit returns the checker to ordinary DRAT.
  -> start_subtree
    marker("c wassat subtree\n")

  -> marker(text)
    flush
    text.size.times -> (i) @bytes[i] = text.byte_at(i)
    @used = text.size

  -> start_prefix
    flush
    raise "cannot start prefix proof" unless wassat_append_text(@path,"c wassat prefix\n")

  # The solver streams its native ASCII format, including preprocessing
  # and failed-assumption cores. Never use a partial line as a lemma.
  -> lift(forward, count, data = nil, pos = nil, collapsed = nil, rows = 0, prefix = nil)
    reverse = i64[count+1]
    v = 1
    upper = @guard == 0 ? forward.size-1 : @limit
    while v <= upper
      if forward[v] != 0
        k = forward[v]
        raise "bad projection" if k < 1 || k > count || reverse[k] != 0
        reverse[k] = v
      v += 1
    @clause[0] = 0-@guard
    # If two different wires of a clause become one literal, propagation
    # on the original can stall with both wires unset. First derive the
    # shorter clause under the cofactor using the proved equivalences.
    c = 0
    while c < rows
      if collapsed[c] != 0
        n = 1
        p = pos[c]
        while p < pos[c+1]
          x = data[p]
          @clause[n] = x < 0 ? 0-reverse[0-x] : reverse[x]
          n += 1; p += 1
        emit(n)
      c += 1
    base = @guard == 0 ? 0 : 1
    if @second != 0 && @second != @guard
      @clause[1] = 0-@second
      base += 1
    if prefix != nil
      prefix.each -> (x)
        @clause[base] = x; base += 1
    translate_segment(reverse,count,base,false)

  # A one-to-one renaming of an entire search preserves deletions.
  # A guarded query only lifts RUP additions, as before.
  -> translate_segment(reverse,count,base,whole)
    # The segment is private and closed before translation. Release
    # each view before the next search slice truncates the file.
    mapping = File.mmap(@segment)
    begin
      return 0 if mapping.size == 0
      translate_bytes(mapping.as_u8,reverse,count,base,whole)
    ensure
      mapping.close

  -> translate_bytes(text,reverse,count,base,whole)
    i = 0 ## i64
    limit = text.size ## i64
    while i < limit
      deletion = text[i] == 100
      if deletion
        unless whole
          while i < limit && text[i] != 10
            i += 1
          i += 1
          next
        raise "bad deletion" if i+1 >= limit || text[i+1] != 32
        i += 2
      n = base
      while true
        raise "incomplete projected proof" if i >= limit
        neg = text[i] == 45
        i += 1 if neg
        start = i
        x = 0 ## i64
        while i < limit && text[i] >= 48 && text[i] <= 57
          x = 10*x + text[i]-48
          raise "literal outside projection" if x > count
          i += 1
        raise "invalid projection literal" if start == i || i == limit
        if x == 0
          raise "bad end of projection clause" unless text[i] == 10
          i += 1
          if whole
            raise "empty deletion" if deletion && n == 0
            flush if @used >= 1048576
            @used = wassat_drat_put(@bytes,@used,@bytes.size,@clause,0,n,deletion ? 1 : 0)
            raise "translated proof overflow" if @used < 0
            @closed = true if n == 0
          else
            emit(n)
          # A failed assumption can already refute the whole
          # formula. In an unguarded stream that ends the proof,
          # even if the private solver ran further queries.
          return 0 if n == 0
          break
        y = reverse == nil ? x : reverse[x]
        raise "missing projection wire" if y == 0 || n >= @clause.size || text[i] != 32
        @clause[n] = neg ? 0-y : y
        n += 1
        i += 1
    0
