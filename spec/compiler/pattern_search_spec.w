# spec: compiled
# KMP, full Boyer-Moore and Aho-Corasick on bytes and indexed arrays.
-> naive_index(text, pattern)
  hay = PatternSearch.items(text)
  pat = PatternSearch.items(pattern)
  return 0 if pat.size == 0
  start = 0
  while start + pat.size <= hay.size
    j = 0
    while j < pat.size && hay[start + j] == pat[j]
      j += 1
    return start if j == pat.size
    start += 1
  nil

-> naive_overlaps(text, pattern)
  hay = PatternSearch.items(text)
  pat = PatternSearch.items(pattern)
  result = []
  k = pat.size
  k = hay.size if k > hay.size
  while k > 0
    j = 0
    while j < k && hay[hay.size - k + j] == pat[j]
      j += 1
    result.push(k) if j == k
    k -= 1
  result

-> verify_pair(text, pattern)
  want = naive_index(text, pattern)
  raise "KMP index" if PatternSearch.kmp_index(text, pattern) != want
  raise "Boyer-Moore index" if PatternSearch.boyer_moore_index(text, pattern) != want
  raise "overlap lengths" if PatternSearch.overlap_lengths(text, pattern) != naive_overlaps(text, pattern)
  true

-> verify_aho(text, patterns)
  hay = PatternSearch.items(text)
  matcher = AhoCorasick.new(patterns)
  matches = matcher.matches(text)
  expected = 0
  id = 0
  while id < patterns.size
    pat = PatternSearch.items(patterns[id])
    start = 0
    while start + pat.size <= hay.size
      j = 0
      while j < pat.size && hay[start + j] == pat[j]
        j += 1
      if j == pat.size
        found = 0
        k = 0
        while k < matches.size
          found += 1 if matches[k][0] == start && matches[k][1] == id
          k += 1
        raise "Aho missing or duplicate" if found != 1
        expected += 1
      start += 1
    id += 1
  raise "Aho spurious match" if matches.size != expected
  overlaps = matcher.longest_overlaps(text)
  id = 0
  while id < patterns.size
    lens = naive_overlaps(text, patterns[id])
    want = lens.size == 0 ? 0 : lens[0]
    found = 0
    k = 0
    while k < overlaps.size
      if overlaps[k][0] == id
        raise "Aho overlap length" if overlaps[k][1] != want
        found += 1
      k += 1
    raise "Aho overlap count" if found != (want > 0 ? 1 : 0)
    id += 1
  true

verify_pair("", "")
verify_pair("", "x")
verify_pair("ababababac", "ababac")
verify_pair("aaaaaaaab", "aaaab")
verify_pair("α\u0000αβ", "\u0000α")
verify_pair([1, 2, 1, 2, 1, 3], [1, 2, 1, 3])
verify_pair(i64[0], i64[0])
verify_aho("ababa", ["aba", "ba", "", "aba", "x"])
verify_aho([1, 2, 1, 2, 3], [[1, 2], [2, 3], [], [1, 2], [7]])
# Exhaustive binary words exercise repeated borders and suffix shifts.
hlen = 0
while hlen <= 7
  hcode = 0
  while hcode < (1 << hlen)
    hay = i64[hlen]
    k = 0
    while k < hlen
      hay[k] = (hcode >> k) & 1
      k += 1
    plen = 0
    while plen <= 6
      pcode = 0
      while pcode < (1 << plen)
        pat = i64[plen]
        k = 0
        while k < plen
          pat[k] = (pcode >> k) & 1
          k += 1
        verify_pair(hay, pat)
        pcode += 1
      plen += 1
    hcode += 1
  hlen += 1
seed = 20261213
trial = 0
while trial < 500
  seed = (seed*48271)%2147483647
  n = seed%28
  seed = (seed*48271)%2147483647
  m = seed%14
  hay = i64[n]
  pat = i64[m]
  i = 0
  while i < n
    seed = (seed*48271)%2147483647
    hay[i] = seed%4
    i += 1
  i = 0
  while i < m
    seed = (seed*48271)%2147483647
    pat[i] = seed%4
    i += 1
  verify_pair(hay, pat)
  patterns = [pat, [0, 1], [1], [], pat]
  verify_aho(hay, patterns)
  trial += 1
<< "PASS pattern_search 32,385 exhaustive pairs and 500 randomized cases"
