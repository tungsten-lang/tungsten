# Each permutation is a word with a 4-bit digit per position. Reversing a
# prefix takes a byte swap, a nibble swap and a masked merge.
-> fannkuch(n, out) (i64 i64[]) i64
  count = i64[n]
  perm = 0 ## i64
  i = 0 ## i64
  while i < n
    perm |= i << (4 * i)
    count[i] = i + 1
    i += 1
  best = 0 ## i64
  sign = 1 ## i64
  checksum = 0 ## i64
  while true
    p = perm ## i64
    k = p & 15 ## i64
    flips = 0 ## i64
    while k != 0
      rev = bswap64(p) ## u64
      rev = ((rev >> 4) & 0x0f0f0f0f0f0f0f0f) | ((rev & 0x0f0f0f0f0f0f0f0f) << 4)
      width = (k + 1) << 2
      p = (p & (-1 << width)) | (rev >> (64 - width))
      k = p & 15
      flips += 1
    best = flips if flips > best
    checksum += sign * flips
    sign = 0 - sign
    r = 1 ## i64
    while r < n
      width = r << 2
      mask = (1 << width) - 1
      perm = (perm & (-16 << width)) | ((perm >> 4) & mask) | ((perm & 15) << width)
      count[r] -= 1
      break if count[r] > 0
      count[r] = r + 1
      r += 1
    if r == n
      out[0] = checksum
      return best
  0

n = (ARGV.size > 0 ? ARGV[0].to_i : 10) ## i64
exit(2) if n < 1 || n > 15
sum = i64[1]
flips = fannkuch(n, sum)
<< sum[0]
<< "Pfannkuchen([n]) = [flips]"
