# Capacity of a group of courses sharing one or two teachers. Decoding
# suggests a witness. The refutation below rechecks the actual choices,
# minimum hours, time conflicts and (when needed) maximum working days
# by unit propagation on the original clauses. No other property of the
# schedule, of the counter layout or of the variable order is assumed.
use solver

# Each trial starts at the original root closure. Only the copied clause
# array and private watches may be permuted across trials.
-> wassat_teacher_conflict(lits, offs, lens, head, links, sign, trail, st, assume, n) (i64[] i64[] i64[] i32[] i32[] i8[] i32[] i64[] i32[] i64) bool
  size = st[1] ## i64
  while size > st[2]
    size -= 1
    x = trail[size] ## i64
    sign[x > 0 ? x : -x] = 0
  st[0] = size
  st[1] = size
  i = 0 ## i64
  while i < n
    x = assume[i]
    v = x > 0 ? x : -x ## i64
    return false if v == 0 || v >= sign.size
    val = x > 0 ? 1 : -1 ## i64
    if sign[v] == 0
      sign[v] = val
      trail[st[1]] = x
      st[1] += 1
    elsif sign[v] != val
      return true
    i += 1
  wassat_flat_lucky_prop(lits,offs,lens,head,links,sign,trail,st) == -1

# Every course needs h periods if every set of n-h+1 omissions
# conflicts. This bounds the enumeration to h <= 3.
-> wassat_teacher_check(lits, offs, lens, head, links, sign, trail, st, slots, teachers, hours, flags, day, shape, deadline) (i64[] i64[] i64[] i32[] i32[] i8[] i32[] i64[] i32[] i32[] i32[] i32[] i32[] i64[] i64) bool
  rows = shape[0] ## i64
  k = shape[1] ## i64
  n = shape[2] ## i64
  nd = shape[3] ## i64
  assume = i32[64]
  i = 0 ## i64
  while i < rows
    return false if clock_ms() >= deadline
    a = 0 ## i64
    while a < k
      assume[a] = -teachers[k*i+a]
      a += 1
    return false unless wassat_teacher_conflict(lits,offs,lens,head,links,sign,trail,st,assume,k)
    a = 0
    while a < n
      b = hours[i] == 3 ? a+1 : n ## i64
      while b <= n
        break if b == n && hours[i] == 3
        p = 0 ## i64
        len = 0 ## i64
        while p < n
          if p != a && p != b
            assume[len] = -slots[i*n+p]
            len += 1
          p += 1
        return false unless wassat_teacher_conflict(lits,offs,lens,head,links,sign,trail,st,assume,len)
        b += 1
      a += 1
    i += 1
  # A teacher cannot teach two of these courses in the same period.
  # A lesson also forces the corresponding working-day flag.
  t = 0 ## i64
  while t < k
    if nd > 0
      d = 0 ## i64
      while d < nd
        assume[d] = flags[t*nd+d]
        d += 1
      return false unless wassat_teacher_conflict(lits,offs,lens,head,links,sign,trail,st,assume,nd)
    p = 0
    while p < n
      return false if clock_ms() >= deadline
      i = 0
      while i < rows
        assume[0] = teachers[i*k+t]
        assume[1] = slots[i*n+p]
        if nd > 0
          assume[2] = -flags[t*nd+day[p]]
          return false unless wassat_teacher_conflict(lits,offs,lens,head,links,sign,trail,st,assume,3)
        j = 0 ## i64
        while j < i
          assume[2] = teachers[j*k+t]
          assume[3] = slots[j*n+p]
          return false unless wassat_teacher_conflict(lits,offs,lens,head,links,sign,trail,st,assume,4)
          j += 1
        i += 1
      p += 1
    t += 1
  true

# A day flag is identified by its course and by the gate shared with
# the selected teacher. Give all periods in a column the same day.
-> wassat_teacher_calendar(lits, offs, lens, nc, days, times, slots, first, teachers, flags, day, width, shape) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i64 i32[] i32[] i32[] i32[] i64[]) bool
  nd = shape[3] ## i64
  ids = i32[days.size]
  ci = 0 ## i64
  count = 0 ## i64
  while ci < nc
    if lens[ci] >= 5 && lens[ci] <= 16
      j = offs[ci] ## i64
      d = 0 ## i64
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        if x < 0
          break if days[-x] != first || d != 0
          d = -x
        else
          break if times[x] != first
        j += 1
      if d > 0 && j == offs[ci]+lens[ci]
        return false if count >= nd || ids[d] != 0
        ids[d] = count+1
        j = offs[ci]
        while j < offs[ci]+lens[ci]
          x = lits[j]
          if x > 0
            day[slots[x]] = count
            width[count] += 1
          j += 1
        count += 1
    ci += 1
  return false if count != nd
  ci = 0
  while ci < nc
    if lens[ci] == 3
      d = 0
      t = -1 ## i64
      flag = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+3
        x = lits[j]
        if x > 0
          flag = x
        elsif ids[-x] > 0
          d = ids[-x]
        elsif -x == teachers[0]
          t = 0
        elsif shape[1] == 2 && -x == teachers[1]
          t = 1
        j += 1
      flags[t*nd+d-1] = flag if t >= 0 && d > 0 && flag > 0
    ci += 1
  true

# Emit the same counting argument in VeriPB. A fresh variable for each
# (course, teacher, period) represents the conjunction of the teacher
# choice and the course time. The checker derives the implications by RUP.
+ WassatTeacherProof
  -> new(nc)
    @last = nc
    @out = StringBuffer()
    @out.append("pseudo-Boolean proof version 3.0\n")

  -> step(text)
    @out.append(text)
    @out.append(" ;\n")
    @last += 1
    @last

  -> add(ids, divisor)
    @out.append("pol [ids[0]]")
    j = 1
    while j < ids.size
      @out.append(" [ids[j]] +")
      j += 1
    @out.append(" [divisor] d") if divisor > 1
    step("")

  # For h=3 first derive a lower bound of two after omitting each
  # individual period. Each sum counts every remaining term once per
  # other omission. Divide by that multiplicity and round upwards.
  -> minimum(slots, base, n, h)
    terms = []
    p = 0
    while p < n
      terms.push(" 1 x[slots[base+p]]")
      p += 1
    pairs = i64[n*n]
    ids = []
    i = 0
    while i < n
      parts = []
      j = h == 3 ? 0 : n
      while j <= n
        break if j == n && h == 3
        if j < i
          parts.push(pairs[j*n+i])
        elsif j != i
          @out.append("rup")
          p = 0
          while p < n
            @out.append(terms[p]) if p != i && p != j
            p += 1
          id = step(" >= 1")
          pairs[i*n+j] = id if j < n
          parts.push(id)
        j += 1
      ids.push(h == 3 ? add(parts,n-2) : parts[0])
      i += 1
    add(ids,n-1)

  # Lift the pair exclusions to one clique inequality by adding
  # (r-1) copies of the previous bound to the next r exclusions.
  -> capacity(terms)
    prev = 0
    r = 1
    while r < terms.size
      ids = []
      ids.push("[prev] [r-1] *") if r > 1
      j = 0
      while j < r
        ids.push(step("rup 1 [terms[j]] 1 [terms[r]] >= 1"))
        j += 1
      prev = r == 1 ? ids[0] : add(ids,r)
      r += 1
    prev

  -> emit(slots, teachers, hours, flags, day, width, shape)
    rows = shape[0]
    k = shape[1]
    n = shape[2]
    nd = shape[3]
    ids = []
    i = 0
    while i < rows
      ids.push(minimum(slots,i*n,n,hours[i]))
      i += 1
    p = 0
    while p < n
      i = 0
      while i < rows
        x = slots[i*n+p]
        clause = "rup 1 ~x[x]"
        t = 0
        while t < k
          a = teachers[i*k+t]
          z = "z[i]t[t]p[p]"
          step("red 1 x[a] 1 x[x] 2 ~[z] >= 2 : [z] -> 0")
          step("red 1 ~x[a] 1 ~x[x] 1 [z] >= 1 : [z] -> 1")
          clause += " 1 [z]"
          t += 1
        ids.push(step("[clause] >= 1"))
        i += 1
      t = 0
      while t < k
        terms = []
        i = 0
        while i < rows
          terms.push("~z[i]t[t]p[p]")
          i += 1
        # Adding the complement of "working" to the clique gives
        # at most one lesson if working, and none on a day off.
        terms.push("x[flags[t*nd+day[p]]]") if nd > 0
        ids.push(capacity(terms))
        t += 1
      p += 1
    if nd > 0
      t = 0
      while t < k
        @out.append("rup")
        d = 0
        while d < nd
          @out.append(" 1 ~x[flags[t*nd+d]]")
          d += 1
        id = step(" >= 1")
        ids.push("[id] [shape[4]] *")
        d = 0
        while d < nd
          extra = shape[4]-width[d]
          ids.push("x[flags[t*nd+d]] [extra] *") if extra > 0
          d += 1
        t += 1
    last = add(ids,1)
    @out.append("output NONE ;\nconclusion UNSAT : [last] ;\nend pseudo-Boolean proof ;\n")
    @out.to_s

-> wassat_teacher_group(lits, offs, lens, courses, key, choices, hours, times, slots, data, picked, need, matrix, index) (i64[] i64[] i64[] i64[] i32[] i32[] i32[] i32[] i32[] i64[] i32[] i32[] i32[] i32[]) i64
  n = courses[2] ## i64
  nd = courses[3] ## i64
  start = 1 ## i64
  while start <= courses[0]
    row = choices[start]-1 ## i64
    return 0 if row < 0
    k = lens[row] ## i64
    if (k == 1 || k == 2) && index[start] == 0
      a = key[lits[offs[row]]] ## i64
      b = key[lits[offs[row]+k-1]] ## i64
      count = 0 ## i64
      demand = 0 ## i64
      c = start ## i64
      while c <= courses[0] && count < 64
        ci = choices[c]-1 ## i64
        return 0 if ci < 0
        if lens[ci] == k && (hours[c] == 2 || hours[c] == 3)
          x = lits[offs[ci]] ## i64
          y = lits[offs[ci]+k-1] ## i64
          if key[x] == b && key[y] == a
            tmp = x ## i64
            x = y
            y = tmp
          if key[x] == a && key[y] == b
            picked[k*count] = x
            picked[k*count+k-1] = y
            need[count] = hours[c]
            demand += hours[c]
            count += 1
            index[c] = count
        c += 1
      # With one day off, the longest day is at least the ceiling
      # of the mean. Use the actual maximum in the final check.
      ceiling = (n+nd-1) / nd ## i64
      if count >= 2 && (demand > k*n || demand > k*(nd-1)*ceiling) && index[start] == 1
        data[0] = count
        data[1] = k
        data[2] = n
        data[3] = demand > k*n ? 0 : nd
        data[5] = demand
        v = 1 ## i64
        while v < times.size
          r = index[times[v]] ## i64
          matrix[(r-1)*n+slots[v]] = v if r > 0
          v += 1
        return start
      c = start
      while c <= courses[0]
        index[c] = 0
        c += 1
    start += 1
  0

-> wassat_teacher_bound(formula, courses, key, choices, hours, times, days, slots, deadline, emit, proof = nil)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  shape = i64[6]
  picked = i32[128]
  need = i32[64]
  matrix = i32[64*64]
  index = i32[courses[0]+1]
  first = wassat_teacher_group(lits,offs,lens,courses,key,choices,hours,times,slots,shape,picked,need,matrix,index)
  return nil if first == 0 || clock_ms() >= deadline
  flags = i32[24]
  day = i32[64]
  width = i32[12]
  if shape[3] > 0
    return nil unless wassat_teacher_calendar(lits,offs,lens,nc,days,times,slots,first,picked,flags,day,width,shape)
    d = 0
    while d < shape[3]
      shape[4] = width[d] if width[d] > shape[4]
      d += 1
    return nil if shape[5] <= shape[1]*shape[4]*(shape[3]-1)
  # Check every premise before returning an answer in either mode.
  return nil if lits.size > 32000000
  copy = i64[lits.size]
  wassat_copy_prefix_i64(lits,copy,lits.size)
  head = i32[2*nv+4]
  links = i32[2*nc]
  trail = i32[nv+2]
  sign = i8[nv+1]
  st = i64[16]
  return nil unless wassat_flat_lucky_init(copy,offs,lens,head,links,sign,trail,st,nc,nv) == 0
  st[14] = 250000000
  return nil unless wassat_teacher_check(copy,offs,lens,head,links,sign,trail,st,matrix,picked,need,flags,day,shape,deadline)
  return proof.teacher_rows(matrix,picked,need,flags,day,shape) if proof != nil
  return WassatTeacherProof.new(nc).emit(matrix,picked,need,flags,day,width,shape) if emit
  {"lane": "course_capacity", "meta": shape}
