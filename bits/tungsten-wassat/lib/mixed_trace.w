# Ordered traces can use AND, mux and XOR rows together. Complete
# one-sided definitions only if all later uses have the right polarity.
# Changing v from false to true is safe if uses are positive. The two
# rows with -v ensure that v could not be true on a false gate.
# Dually a gate with only positive output rows needs negative uses.
use guarded_gates

-> wassat_mixed_read(ls, cs, cl, nc, n, gate, deadline) (i64[] i64[] i64[] i64 i64 i32[] i64) bool
  return false if n < 3 || nc < 3 || cl[0] != 1 || cl[nc-1] != 1
  return false if ls[cs[0]] != 1 || ls[cs[nc-1]] != n
  mode = i8[n+1]
  i = 1 ## i64
  last = 1 ## i64
  parity = 0 ## i64
  while i+1 < nc
    start = i ## i64
    v = ls[cs[i]].abs ## i64
    return false if v <= last || v > n
    last = v
    while i+1 < nc && ls[cs[i]].abs == v
      return false if (i & 65535) == 0 && clock_ms() >= deadline
      p = cs[i] ## i64
      return false if cl[i] < 2 || cl[i] > 3 || cs[i+1] != p+cl[i]
      mode[v] |= ls[p] < 0 ? 1 : 2
      j = p+1 ## i64
      while j < cs[i+1]
        x = ls[j] ## i64
        return false if x == 0 || x.abs >= v
        return false if mode[x.abs] == (x > 0 ? 2 : 1)
        j += 1
      i += 1
    count = i-start ## i64
    p = cs[start]
    a = ls[p+1] ## i64
    b = 0 ## i64
    c = 0 ## i64
    if cl[start] == 2
      # v = a & b, possibly without the reverse implication.
      return false if count < 2 || count > 3 || cl[start+1] != 2
      return false if ls[p] != -v || ls[p+2] != -v
      b = ls[p+3]
      if count == 3
        return false if cl[start+2] != 3 || ls[p+4] != v || ls[p+5] != -a || ls[p+6] != -b
    elsif count == 1
      return false if ls[p] != v
      a = -a
      b = -ls[p+2]
    else
      return false if count != 2 && count != 4
      return false if cl[start+1] != 3 || ls[p+3] != ls[p] || ls[p+4] != -a
      c = ls[p+2]
      b = ls[p+5]
      if count == 2
        # The missing direction of an XOR is its complement.
        return false if b != -c
        if ls[p] > 0
          b = -b
          c = -c
      else
        return false if ls[p] != -v || cl[start+2] != 3 || cl[start+3] != 3
        return false if ls[p+6] != v || ls[p+9] != v
        q = ls[p+7] == a ? p+7 : p+10 ## i64
        r = q == p+7 ? p+10 : p+7 ## i64
        return false if ls[q] != a || ls[q+1] != -c || ls[r] != -a || ls[r+1] != -b
      parity += 1 if b == -c
    gate[3*v] = a
    gate[3*v+1] = b
    gate[3*v+2] = c
  last == n && mode[n] != 2 && parity > 0

# The reader checked every later use of a one-sided output. Complete
# the missing clauses in gate order, before adding equalities. On the
# output pivot the only opposite occurrences are its defining clauses,
# so every RAT resolvent is tautological.
-> wassat_mixed_complete(f, gate, proof, deadline)
  ls = f["flat_lits"]; cs = f["flat_offs"]; nc = f["flat_ncl"]
  i = 1
  while i+1 < nc
    return false if (i & 65535) == 0 && clock_ms() >= deadline
    first = ls[cs[i]]; v = first.abs; start = i
    while i+1 < nc && ls[cs[i]].abs == v
      i += 1
    a = gate[3*v]; b = gate[3*v+1]; c = gate[3*v+2]
    if c == 0
      if i-start == 1
        proof.clause(-v,a); proof.clause(-v,b)
      elsif i-start == 2
        proof.clause(v,-a,-b)
    elsif i-start == 2
      if first < 0
        proof.clause(v,a,-c); proof.clause(v,-a,-b)
      else
        proof.clause(-v,a,c); proof.clause(-v,-a,b)
  true

-> wassat_mixed_refute(f, deadline, work, proof = nil)
  n = f["nvars"]
  nc = f["flat_ncl"]
  return false if n < 3 || n > 8000000 || System.physical_memory_bytes < 2048*n || nc > 4*n || clock_ms() >= deadline
  return false if f["flat_lits_bits"] == 32 || f["flat_lens"].size < nc
  gate = i32[3*(n+1)]
  return false unless wassat_mixed_read(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc,n,gate,deadline)
  return false if proof != nil && !wassat_mixed_complete(f,gate,proof,deadline)
  units = i32[2]
  units[0] = 1
  units[1] = n
  g = WassatGuardedGates.new(n)
  return false unless g.single_trace(f,gate,units,deadline,work,proof)
  # A lifted CDCL query includes the empty clause. A propagation
  # conflict in the gate traversal still needs its own terminator.
  proof.clause if proof != nil && !proof.closed
  true
