# Benchmarks Game fannkuch-redux, one thread. The same algorithm as
# Blood's clbg-kernels/fannkuch-redux and its C twin.
-> fannkuch(n, out) (i64 i64[]) i64
  perm = i64[n]
  perm1 = i64[n]
  count = i64[n]
  i = 0 ## i64
  while i < n
    perm1[i] = i
    i += 1
  max_flips = 0 ## i64
  perms = 0 ## i64
  checksum = 0 ## i64
  r = n ## i64
  while true
    while r != 1
      count[r - 1] = r
      r -= 1
    i = 0
    while i < n
      perm[i] = perm1[i]
      i += 1
    flips = 0 ## i64
    k = perm[0] ## i64
    while k != 0
      k2 = (k + 1) >> 1 ## i64
      i = 0
      while i < k2
        t = perm[i] ## i64
        perm[i] = perm[k - i]
        perm[k - i] = t
        i += 1
      flips += 1
      k = perm[0]
    max_flips = flips if flips > max_flips
    if perms & 1 == 0
      checksum += flips
    else
      checksum -= flips
    turning = true
    while turning
      if r == n
        out[0] = checksum
        return max_flips
      first = perm1[0] ## i64
      i = 0
      while i < r
        perm1[i] = perm1[i + 1]
        i += 1
      perm1[r] = first
      count[r] = count[r] - 1
      if count[r] > 0
        turning = false
      else
        r += 1
    perms += 1
  0

n = (ARGV.size > 0 ? ARGV[0].to_i : 10) ## i64
sum = i64[1]
flips = fannkuch(n, sum)
<< sum[0]
<< "Pfannkuchen([n]) = [flips]"
