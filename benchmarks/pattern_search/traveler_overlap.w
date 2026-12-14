# Exact tail/head overlap across 64 synthetic traveler vertex sequences.
# Run in release mode with build/pattern_search_mode containing 0, 1 or 2.
# Mode 0 compares all lengths directly, 1 uses KMP per pair, and 2
# builds one Aho-Corasick trie for the 64 heads and scans every tail.
-> naive_overlap(a, b)
  best = a.size
  best = b.size if b.size < best
  while best > 0
    j = 0
    while j < best && a[a.size - best + j] == b[j]
      j += 1
    return best if j == best
    best -= 1
  0

base = i64[1024]
seed = 20261213
j = 0
while j < base.size
  seed = (seed * 48271) % 2147483647
  base[j] = seed % 32
  j += 1
travelers = []
i = 0
while i < 64
  path = i64[80]
  j = 0
  while j < 80
    path[j] = base[(i * 11 + j) % base.size]
    j += 1
  travelers.push(path)
  i += 1

mode = File.read("build/pattern_search_mode").to_i
raise "mode" if mode < 0 || mode > 2
reps = 12
digest = 0
sum = 0
rep = 0
while rep < reps
  matcher = AhoCorasick.new(travelers) if mode == 2
  i = 0
  while i < travelers.size
    row = i64[travelers.size]
    if mode == 2
      pairs = matcher.longest_overlaps(travelers[i])
      k = 0
      while k < pairs.size
        row[pairs[k][0]] = pairs[k][1]
        k += 1
    j = 0
    while j < travelers.size
      length = row[j]
      if mode == 0
        length = naive_overlap(travelers[i], travelers[j])
      elsif mode == 1
        found = PatternSearch.overlap_lengths(travelers[i], travelers[j])
        length = found[0] if found.size > 0
      sum += length
      digest = (digest * 48271 + length) % 2147483647
      j += 1
    i += 1
  rep += 1
<< "[mode],[digest],[sum]"
