# Exact sequence matching for String bytes and indexed Arrays.
# Offsets for strings are byte offsets, matching String#index.
+ PatternSearch
  -> .items(sequence)
    return sequence.bytes if sequence.is_a?(String)
    sequence

  -> .prefix_table(pattern)
    pat = PatternSearch.items(pattern)
    n = pat.size
    table = i64[n]
    k = 0
    i = 1
    while i < n
      while k > 0 && pat[i] != pat[k]
        k = table[k - 1]
      k += 1 if pat[i] == pat[k]
      table[i] = k
      i += 1
    table

  -> .kmp_index(text, pattern)
    hay = PatternSearch.items(text)
    pat = PatternSearch.items(pattern)
    m = pat.size
    return 0 if m == 0
    table = PatternSearch.prefix_table(pat)
    k = 0
    i = 0
    while i < hay.size
      while k > 0 && hay[i] != pat[k]
        k = table[k - 1]
      k += 1 if hay[i] == pat[k]
      return i - m + 1 if k == m
      i += 1
    nil

  # All nonempty prefix lengths of pattern equal to a suffix of text.
  -> .overlap_lengths(text, pattern)
    hay = PatternSearch.items(text)
    pat = PatternSearch.items(pattern)
    m = pat.size
    return [] if m == 0
    table = PatternSearch.prefix_table(pat)
    k = 0
    i = 0
    while i < hay.size
      k = table[m - 1] if k == m
      while k > 0 && hay[i] != pat[k]
        k = table[k - 1]
      k += 1 if hay[i] == pat[k]
      i += 1
    result = []
    while k > 0
      result.push(k)
      k = table[k - 1]
    result

  # Full Boyer-Moore, with bad-character and good-suffix shifts.
  -> .boyer_moore_index(text, pattern)
    hay = PatternSearch.items(text)
    pat = PatternSearch.items(pattern)
    m = pat.size
    return 0 if m == 0
    n = hay.size
    return nil if n < m
    last = {}
    i = 0
    while i < m
      last[pat[i]] = i
      i += 1
    # Strong good-suffix preprocessing. border stores the next proper
    # border of each suffix. Both passes are linear in pattern length.
    good = i64[m + 1]
    border = i64[m + 1]
    i = m
    j = m + 1
    border[i] = j
    while i > 0
      while j <= m && pat[i - 1] != pat[j - 1]
        good[j] = j - i if good[j] == 0
        j = border[j]
      i -= 1
      j -= 1
      border[i] = j
    j = border[0]
    i = 0
    while i <= m
      good[i] = j if good[i] == 0
      j = border[j] if i == j
      i += 1
    start = 0
    while start <= n - m
      j = m - 1
      while j >= 0 && hay[start + j] == pat[j]
        j -= 1
      return start if j < 0
      bad = -1
      bad = last[hay[start + j]] if last.has_key?(hay[start + j])
      shift = j - bad
      shift = good[j + 1] if good[j + 1] > shift
      shift = 1 if shift < 1
      start += shift
    nil

+ AhoCorasick
  -> new(patterns)
    @next = [{}]
    @fail = [0]
    @depth = [0]
    @ends = [[]]
    @prefix_ids = [[]]
    @lengths = []
    id = 0
    while id < patterns.size
      pat = PatternSearch.items(patterns[id])
      @lengths.push(pat.size)
      state = 0
      i = 0
      while i < pat.size
        token = pat[i]
        if !@next[state].has_key?(token)
          child = @next.size
          @next[state][token] = child
          @next.push({})
          @fail.push(0)
          @depth.push(i + 1)
          @ends.push([])
          @prefix_ids.push([])
        state = @next[state][token]
        @prefix_ids[state].push(id)
        i += 1
      @ends[state].push(id)
      id += 1
    queue = []
    keys = @next[0].keys
    j = 0
    while j < keys.size
      child = @next[0][keys[j]]
      prior = @ends[0]
      k = 0
      while k < prior.size
        @ends[child].push(prior[k])
        k += 1
      queue.push(child)
      j += 1
    front = 0
    while front < queue.size
      state = queue[front]
      front += 1
      keys = @next[state].keys
      j = 0
      while j < keys.size
        token = keys[j]
        child = @next[state][token]
        ancestor = @fail[state]
        while ancestor > 0 && !@next[ancestor].has_key?(token)
          ancestor = @fail[ancestor]
        if @next[ancestor].has_key?(token)
          @fail[child] = @next[ancestor][token]
        prior = @ends[@fail[child]]
        k = 0
        while k < prior.size
          @ends[child].push(prior[k])
          k += 1
        queue.push(child)
        j += 1

  -> state_after(text)
    hay = PatternSearch.items(text)
    state = 0
    i = 0
    while i < hay.size
      token = hay[i]
      while state > 0 && !@next[state].has_key?(token)
        state = @fail[state]
      if @next[state].has_key?(token)
        state = @next[state][token]
      i += 1
    state

  # Pairs [start_offset, pattern_id], ordered by ending position.
  -> matches(text)
    hay = PatternSearch.items(text)
    result = []
    start_ends = @ends[0]
    j = 0
    while j < start_ends.size
      result.push([0, start_ends[j]])
      j += 1
    state = 0
    i = 0
    while i < hay.size
      token = hay[i]
      while state > 0 && !@next[state].has_key?(token)
        state = @fail[state]
      if @next[state].has_key?(token)
        state = @next[state][token]
      ends = @ends[state]
      j = 0
      while j < ends.size
        id = ends[j]
        result.push([i + 1-@lengths[id], id])
        j += 1
      i += 1
    result

  # For each pattern, longest head equal to a nonempty tail of text.
  # Pairs [pattern_id, overlap_length]. Distinct IDs retain insertion order.
  -> longest_overlaps(text)
    result = []
    seen = {}
    state = state_after(text)
    while state > 0
      ids = @prefix_ids[state]
      i = 0
      while i < ids.size
        id = ids[i]
        if !seen.has_key?(id)
          seen[id] = true
          result.push([id, @depth[state]])
        i += 1
      state = @fail[state]
    result
