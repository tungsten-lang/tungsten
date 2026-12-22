# Local SAT sweeping for gate closure. Simulating a word of patterns only
# proposes equalities. To merge x with y we must refute both x & !y and
# !x & y using a subset of the actual gate equations. Omitted drivers are
# free inputs. In particular a small cone, a simulation collision or a
# cyclic choice of drivers can cost a merge but cannot license one.
use xorshift

WASSAT_SWEEP_GATES = 96
WASSAT_SWEEP_NODES = 48

# Keep one driver per variable. All literals use closure's 2*v + sign
# encoding. The arena holds output, signed fan-in (+ AND, - XOR), inputs.
# A parity equation can drive any of its variables. Prefer an AND driver,
# then orient each parity towards the largest remaining free variable.
-> wassat_sweep_collect(n, ty, lhs, offs, lens, ar, rep, tt, driver, buf) (i64 i64[] i64[] i64[] i64[] i64[] i64[] i64 i32[] i32[])
  p = 1
  kind = 1
  while kind <= 2
    i = 0
    while i < n
      if ty[i] == kind
        y = wassat_gc_find(rep,lhs[i])
        v = y >> 1
        if v != (tt >> 1) && driver[v] == 0
          k = lens[i]
          j = 0
          ok = true
          while j < k && ok
            a = wassat_gc_find(rep,ar[offs[i]+j])
            u = a >> 1
            if u == v || (kind == 2 && u > v && u != (tt >> 1) && driver[u] == 0)
              ok = false
            buf[p+2+j] = a
            j += 1
          if ok
            driver[v] = p
            buf[p] = y
            buf[p+1] = kind == 1 ? k : 0-k
            p += k+2
      i += 1
    kind += 1
  p

# Postorder with an explicit stack. Leave a back edge as a free input
# for simulation. The SAT test uses the equation even on a back edge.
-> wassat_sweep_order(nv, driver, buf, order) (i64 i32[] i32[] i32[])
  marks = i8[nv+2]
  stack = i32[nv+2]
  next_pin = i32[nv+2]
  n = 0
  root = 1
  while root <= nv
    if driver[root] != 0 && marks[root] == 0
      stack[0] = root
      marks[root] = 1
      top = 0
      while top >= 0
        v = stack[top]
        p = driver[v]
        j = next_pin[v]
        if j == buf[p+1].abs
          order[n] = v
          n += 1
          top -= 1
        else
          next_pin[v] = j+1
          u = buf[p+2+j] >> 1
          if driver[u] != 0 && marks[u] == 0
            marks[u] = 1
            top += 1
            stack[top] = u
    root += 1
  z = ccall("w_value_free_w",next_pin)
  z = ccall("w_value_free_w",stack)
  z = ccall("w_value_free_w",marks)
  n

-> wassat_sweep_put(x, val, trail, state) (i64 i8[] i32[] i64[]) bool
  return val[x] > 0 if val[x] != 0
  val[x] = 1
  val[x ^ 1] = -1
  trail[state[0]] = x
  state[0] += 1
  true

-> wassat_sweep_back(mark, val, trail, state) (i64 i8[] i32[] i64[])
  while state[0] > mark
    state[0] -= 1
    x = trail[state[0]]
    val[x] = 0
    val[x ^ 1] = 0
  0

# Return true only for an actual conflict or two refuted children.
# state[0] is the trail size, state[1] the remaining node budget.
# In proof mode record both tiny trees in preorder. A zero is a
# propagation leaf. Each visited node uses one slot, including leaves.
-> wassat_sweep_conflict(buf, cone, n, val, trail, state) (i32[] i32[] i64 i8[] i32[] i64[]) bool
  return false if state[1] <= 0
  state[1] -= 1
  slot = 0
  if state.size > 2
    slot = state[2]
    state[slot] = 0
    state[2] += 1
  again = true
  choice = 0
  while again
    before = state[0]
    choice = 0
    i = 0
    while i < n
      p = cone[i]
      y = buf[p]
      k = buf[p+1]
      unknown = 0
      pin = 0
      if k > 0
        j = 0
        while j < k && unknown >= 0
          a = buf[p+2+j]
          if val[a] < 0
            unknown = -1
          elsif val[a] == 0
            unknown += 1
            pin = a
          j += 1
        if unknown <= 0
          x = unknown < 0 ? y ^ 1 : y
          return true unless wassat_sweep_put(x,val,trail,state)
        elsif val[y] > 0
          j = 0
          while j < k
            return true unless wassat_sweep_put(buf[p+2+j],val,trail,state)
            j += 1
        elsif val[y] < 0
          if unknown == 1
            return true unless wassat_sweep_put(pin ^ 1,val,trail,state)
          elsif choice == 0
            choice = pin ^ 1
      else
        # XOR of all the inputs and the signed output must be even.
        parity = 0
        j = 0
        while j <= 0-k
          a = j == 0 ? y : buf[p+1+j]
          if val[a] == 0
            unknown += 1
            pin = a
          elsif val[a] > 0
            parity ^= 1
          j += 1
        if unknown == 0
          return true if parity != 0
        elsif unknown == 1
          return true unless wassat_sweep_put(pin ^ (1-parity),val,trail,state)
        elsif val[y] != 0 && choice == 0
          choice = pin
      i += 1
    again = state[0] != before
  return false if choice == 0
  state[slot] = choice if slot > 0
  mark = state[0]
  z = wassat_sweep_put(choice,val,trail,state)
  return false unless wassat_sweep_conflict(buf,cone,n,val,trail,state)
  z = wassat_sweep_back(mark,val,trail,state)
  z = wassat_sweep_put(choice ^ 1,val,trail,state)
  wassat_sweep_conflict(buf,cone,n,val,trail,state)

-> wassat_sweep_add(x, driver, stamps, epoch, cone, n) (i64 i32[] i32[] i64 i32[] i64)
  v = x >> 1
  return n if driver[v] == 0 || stamps[v] == epoch || n >= cone.size
  stamps[v] = epoch
  cone[n] = driver[v]
  n+1

-> wassat_sweep_prove(x, y, driver, buf, stamps, epoch, cone, val, trail, state) (i64 i64 i32[] i32[] i32[] i64 i32[] i8[] i32[] i64[]) bool
  n = wassat_sweep_add(x,driver,stamps,epoch,cone,0)
  n = wassat_sweep_add(y,driver,stamps,epoch,cone,n)
  i = 0
  while i < n && n < cone.size
    p = cone[i]
    k = buf[p+1].abs
    j = 0
    while j < k
      n = wassat_sweep_add(buf[p+2+j],driver,stamps,epoch,cone,n)
      j += 1
    i += 1
  state[2] = 3 if state.size > 2
  sign = 0
  while sign <= 1
    state[1] = WASSAT_SWEEP_NODES
    failed = true
    if wassat_sweep_put(x ^ sign,val,trail,state) && wassat_sweep_put(y ^ sign ^ 1,val,trail,state)
      failed = wassat_sweep_conflict(buf,cone,n,val,trail,state)
    elsif state.size > 2
      state[state[2]] = 0
      state[2] += 1
    z = wassat_sweep_back(0,val,trail,state)
    return false unless failed
    sign += 1
  true

# Substitute only previously proved equalities in the local gate copy.
# The closure's own representative can have the opposite orientation.
-> wassat_sweep_word(p, buf, subst, words) (i64 i32[] i32[] i64[]) i64
  k = buf[p+1]
  word = k > 0 ? -1 : 0
  j = 0
  while j < k.abs
    x = buf[p+2+j]
    a = subst[x >> 1] ^ (x & 1)
    buf[p+2+j] = a
    sample = words[a >> 1] ^ (0-(a & 1))
    if k > 0
      word &= sample
    else
      word ^= sample
    j += 1
  word ^ (0-(buf[p] & 1))

-> wassat_gc_sweep(nv, rep, st, ga, gmeta, deadline, proof)
  ng = gmeta[0]
  tt = (nv+1) << 1
  driver = i32[nv+2]
  buf = i32[1+2*ng+gmeta[1]]
  z = wassat_sweep_collect(ng,ga[0],ga[1],ga[2],ga[3],ga[4],rep,tt,driver,buf)
  order = i32[nv+2]
  count = wassat_sweep_order(nv,driver,buf,order)
  cap = 128
  while cap < 2*nv+4
    cap = cap << 1
  table = i32[cap]
  words = i64[nv+2]
  subst = i32[nv+2]
  rng = i64[1]
  rng[0] = 88172645
  v = 1
  while v <= nv
    subst[v] = 2*v
    high = wassat_xorshift32(rng)
    words[v] = (high << 32) | wassat_xorshift32(rng)
    v += 1
  subst[nv+1] = tt
  words[nv+1] = -1
  cone = i32[WASSAT_SWEEP_GATES]
  stamps = i32[nv+2]
  val = i8[tt+2]
  trail = i32[nv+2]
  state = i64[proof == nil ? 2 : 3+2*WASSAT_SWEEP_NODES]
  val[tt] = 1
  val[tt+1] = -1
  start = st[0]
  i = 0
  while i < count && st[1] == 0
    break if (i & 255) == 0 && deadline > 0 && clock_ms() >= deadline
    v = order[i]
    word = wassat_sweep_word(driver[v],buf,subst,words)
    words[v] = word
    # Store signed codes so opposite words share a candidate bucket.
    sign = word & 1
    key = word ^ (0-sign)
    y = tt | (1-sign)
    slot = (key ^ (key >> 17) ^ (key >> 37)) & (cap-1)
    if key != 0
      y = table[slot] ^ sign
      table[slot] = (v << 1) | sign
    if y > 1 && wassat_sweep_prove(2*v,y,driver,buf,stamps,i+1,cone,val,trail,state)
      proof.swept(2*v,y,state) if proof != nil
      subst[v] = y
      z = wassat_gc_merge(rep,ga[9],st,nv+1,2*v,y)
      table[slot] = y ^ sign if key != 0
    i += 1
  z = ccall("w_value_free_w",state)
  z = ccall("w_value_free_w",trail)
  z = ccall("w_value_free_w",val)
  z = ccall("w_value_free_w",stamps)
  z = ccall("w_value_free_w",cone)
  z = ccall("w_value_free_w",rng)
  z = ccall("w_value_free_w",subst)
  z = ccall("w_value_free_w",words)
  z = ccall("w_value_free_w",table)
  z = ccall("w_value_free_w",order)
  z = ccall("w_value_free_w",buf)
  z = ccall("w_value_free_w",driver)
  st[0] - start
