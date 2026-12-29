# Filter possible unions of equally sized components of rational
# dependencies using unlabelled signed cycle lengths. See PHASE_SUPPORT.md.
+ PhaseSupport
  -> .initial(r)
    if !r.is_a?(Integer) || r < 1 || r > 4096 then raise "rank bound"
    choices = []
    sieve = i64[r+1]
    i = 2
    while i <= r
      if sieve[i] == 0
        j = i
        while j <= r
          choices.push([j,i])
          sieve[j] = 1
          j += i
      i += 1
    choices

  -> .add(arr,k,r) (i64[] i64 i64)
    j = r
    while j >= k
      if arr[j-k] != 0 then arr[j] = 1
      j -= 1

  # The flip set of the lcm power is computed on the candidate
  # union alone. Do not use the lcm for the entire permutation.
  -> .keep(r,choices,cycles)
    if !r.is_a?(Integer) || r < 1 || r > 4096 then raise "rank bound"
    size = 0
    parts = []
    top = 1
    cycles.each -> (x)
      if !x.is_a?(Integer) || x < 0-r || x > r || x == 0 then raise "cycle"
      k = x < 0 ? 0-x : x
      size += k
      power = 1
      while k%(2*power) == 0
        power *= 2
      if top < power then top = power
      parts.push(power)
    if size != r then raise "degree"
    pending = choices
    pass = []
    cut = 1
    while cut <= top && pending.size > 0
      plain = i64[r+1]
      flip = i64[r+1]
      # plain[j] includes smaller 2-parts and positive top cycles.
      # marked[j] requires at least one positive top cycle.
      marked = i64[r+1]
      plain[0] = 1
      flip[0] = 1
      j = 0
      while j < cycles.size
        x = cycles[j]
        k = x < 0 ? 0-x : x
        if parts[j] < cut
          PhaseSupport.add(plain,k,r)
        if parts[j] == cut && x < 0
          PhaseSupport.add(flip,k,r)
        j += 1
      j = 0
      while j < cycles.size
        x = cycles[j]
        if parts[j] == cut && x > 0
          t = r-x
          while t >= 0
            if plain[t] != 0 then marked[t+x] = 1
            t -= 1
          PhaseSupport.add(plain,x,r)
        j += 1
      more = []
      pending.each -> (pair)
        n = pair[0]
        d = pair[1]
        if n < 2 || n > r || d < 2 || n%d != 0 then raise "candidate"
        ok = marked[n] != 0
        f = d
        while !ok && f <= n
          if flip[f] != 0 && plain[n-f] != 0 then ok = true
          f += d
        if ok
          pass.push(pair)
        else
          more.push(pair)
      pending = more
      cut *= 2
    pass
