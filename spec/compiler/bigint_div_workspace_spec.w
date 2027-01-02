# spec: compiled -- exercise the native BigInt transform and quotient caches
# Large powers fill transform scratch. An ensuing six-by-three-limb division
# must not interpret that scratch as the reciprocal cache.
-> check_after_transform(n, d, q)
  wide = n ** 65536
  if wide % n != 0
    raise "big power was not exact"
  i = 0
  while i < 12
    divisor = d + i
    dividend = divisor * q + 17
    if dividend / divisor != q || dividend % divisor != 17
      raise "bad quotient after transform"
    i += 1

check_after_transform(13106817, 95780971304118053647396689196894323976171195136475137, 6277101735386680763835789423207666416102355444464034513)
<< "bigint_div_workspace_spec: passed"
