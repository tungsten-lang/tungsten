# grep -F -c -- PATTERN FILE for a nonempty, single-line literal on text.
# Use a bad-character skip table, then consume the rest of a matching line.
-> count_matches(s, pat, n, m) (u8[] u8[] i64 i64) i64
  skip = i64[256]
  i = 0 ## i64
  while i < 256
    skip[i] = m
    i += 1
  j = 0 ## i64
  while j < m - 1
    skip[pat[j]] = m - 1 - j
    j += 1
  i = m - 1
  hits = 0 ## i64
  while i < n
    c = s[i] ## i64
    if c == pat[m - 1]
      j = m - 2
      while j >= 0 && s[i - m + 1 + j] == pat[j]
        j -= 1
      if j < 0
        hits += 1
        i += 1
        while i < n && s[i] != 10
          i += 1
        i += m
      else
        i += skip[c]
    else
      i += skip[c]
  hits

exit(2) if ARGV.size != 2 || ARGV[0].size == 0 || ARGV[0].include?("\n")
pattern = ARGV[0]
bytes = u8[pattern.size]
k = 0
while k < pattern.size
  bytes[k] = pattern.byte_at(k)
  k += 1
file = File.mmap(ARGV[1])
hits = count_matches(file.as_u8, bytes, file.size, pattern.size)
file.close
<< hits
exit(hits == 0 ? 1 : 0)
