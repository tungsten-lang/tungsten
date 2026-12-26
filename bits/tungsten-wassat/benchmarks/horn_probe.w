# Optional activation probes for the Horn benchmark. Use the original
# circuit and original rules for every SAT query.
use ../lib/solver
use ../lib/preprocess
use ../lib/xorshift

-> horn_word(rng) (i64[]) i64
  (wassat_xorshift32(rng) << 32) | wassat_xorshift32(rng)

# Simulate 64 input assignments per word. Random sparse edges followed
# by Horn closure keep the simulated inputs consistent with the rules.
-> horn_candidates(f,cone,h,batches,cut = 0)
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  shared = h["shared"] ## i8[]
  src = h["src"] ## i32[]
  dst = h["dst"] ## i32[]
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  n = f["nvars"] ## i64
  rng = i64[1]
  rng[0] = 171
  word = i64[n+1]
  seen = i8[n+1]
  # An output can also appear in the rules on a different encoding.
  # Skip simulation in that case. This affects only candidate selection.
  v = 1 ## i64
  while v <= n
    return [] if b[v] != 0 && shared[v] != 0
    v += 1
  k = 0 ## i64
  while k < batches
    v = 1
    while v <= n
      if b[v] == 0
        x = horn_word(rng) ## i64
        if shared[v] > 0
          p = 1 ## i64
          while p < 4+(k % 5)
            x &= horn_word(rng)
            p += 1
          x = 0 if k % 7 == 0
        elsif shared[v] < 0
          x = 0
        elsif (k & 3) == 1
          x &= horn_word(rng)
        elsif (k & 3) == 2
          x |= horn_word(rng)
        elsif (k & 3) == 3
          x &= horn_word(rng) & horn_word(rng)
        word[v] = x
      v += 1
    changed = true
    while changed
      changed = false
      i = 0 ## i64
      while i < dst.size
        z = dst[i] ## i64
        x = word[src[i*2]] & word[src[i*2+1]] ## i64
        if (x | word[z]) != word[z]
          word[z] |= x
          changed = true
        i += 1
    # In an ordered gate block, a positive head is forced when all
    # other literals in its clause are false. Incomplete blocks can
    # suggest a useless probe but cannot justify a learned unit.
    v = 1
    while v <= n
      if b[v] != 0
        i = a[v]
        # For a later AND we only want to know if its early inputs
        # were ever true together. No earlier gate needs this value.
        if cut > 0 && v > cut
          i = seen[v] != 0 ? b[v] : b[v]-1
        z = 0 ## i64
        while i < b[v]
          j = cs[i] ## i64
          last = j+cl[i]-1 ## i64
          if ls[last] > 0
            x = -1 ## i64
            while j < last && x != 0
              y = ls[j] ## i64
              if cut == 0 || v <= cut || y.abs <= cut
                x &= y > 0 ? word[y] ^ -1 : word[0-y]
              j += 1
            z |= x
          i += 1
        word[v] = z
        seen[v] = 1 if z != 0
      v += 1
    k += 1
  pending = []
  v = 1
  while v <= n
    pending.push(v) if b[v] != 0 && seen[v] == 0
    v += 1
  pending

# The proposal pass can miss useful tests. It cannot fix a variable.
# Only an unconditioned root assignment or a failed assumption on the
# original CNF permits a unit in the reduced search.
-> horn_probe(f,cone,h,batches,cap,limit,path = nil)
  probes = horn_candidates(f,cone,h,batches)
  n = f["nvars"]
  mode = path == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT
  s = Wassat.from_flat(n,wassat_raw_artifact(f,n),0,mode)
  s.stream_proofs(nil,path) unless path == nil
  s.disable_walk
  s.disable_inprocess
  s.enable_focused_only
  conflicts = 0
  count = 0
  closed = false
  model = nil
  while count < probes.size && conflicts < limit
    v = probes[count]
    count += 1
    s.reset_query
    next if s.value(v) != 0
    left = limit-conflicts
    r = s.solve_assuming_budget([v],left < cap ? left : cap)
    conflicts = r["conflicts"]
    if r["status"] == -1
      if r["core"].empty?
        closed = true
        break
      s.reset_query
      s.add_input_clause([0-v])
    elsif r["status"] == 1
      model = r["model"]
      break
    wassat_prof_note("probed=[count] conflicts=[conflicts]") if (count & 4095) == 0
  # A query that reached the conflict cutoff may have learned a root
  # unit on its final conflict. Drop every assumption before inspecting
  # those assignments. A guess surviving above level zero is never used.
  s.reset_query
  blocked = []
  probes.each -> (v)
    blocked.push(v) if s.value(v) < 0
  unless path == nil
    # This is a proof prefix. Only the independent checker appends
    # an empty clause, after conditioning the CNF on a blocked gate.
    s.flush_proof_sinks
    s.close_proof_sinks
  s.release_arenas
  wassat_prof_note("candidates=[probes.size] probed=[count] blocked=[blocked.size] conflicts=[conflicts]")
  { "blocked": blocked, "conflicts": conflicts, "closed": closed, "model": model }
