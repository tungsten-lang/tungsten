# Use an ordinary method for recursion so the compiler doesn't memoize it.
-> tree(k) (i64) i64
  if k < 2
    return k
  tree(k - 1) + tree(k - 2)

-> other(op, n, seed, text) (String i64 i64 String)
  i = 0 ## i64
  j = 0 ## i64
  total = 0 ## i64
  state = seed ## i64
  start = clock()
  if op == "lcg"
    while i < n
      state = (state * 1664525 + 1013904223) & 2147483647
      i += 1
    total = state
  elsif op == "bits"
    while i < n
      state = ((state << 13) ^ (state >> 7) ^ i) & 2147483647
      i += 1
    total = state
  elsif op == "idiv"
    while i < n
      state = (state * 131071 + i) % 1000000007
      i += 1
    total = state
  elsif op == "float"
    f = seed ## f64
    while i < n
      f = f * ~0.999755859375 + ((i & 1023) ## f64)
      i += 1
    total = (f * ~100.0) ## i64
  elsif op == "float_method"
    f = seed.to_f() ## f64
    while i < n
      f = f * ~0.999755859375 + (i & 1023).to_f()
      i += 1
    total = (f * ~100.0) ## i64
  elsif op == "recursion"
    total = tree(n)
  elsif op == "collatz"
    i = 1
    while i <= n
      state = i
      while state > 1
        if (state & 1) == 0
          state = state >> 1
        else
          state = state * 3 + 1
        total += 1
      i += 1
  elsif op == "sieve"
    mark = u8[n]
    i = 2
    while i < n
      if mark[i] == 0
        total += 1
        j = i * i
        while j < n
          mark[j] = 1
          j += i
      i += 1
  elsif op == "dot"
    x = f64[4096]
    y = f64[4096]
    j = 0
    while j < 4096
      x[j] = ((j + seed) & 255) ## f64
      y[j] = ((j * seed) & 255) ## f64
      j += 1
    sum = ~0.0
    start = clock()
    while i < n
      x[i & 4095] += ~1.0
      j = 0
      while j < 4096
        sum += x[j] * y[j]
        j += 1
      i += 1
    total = sum ## i64
  elsif op == "scan" || op == "gather" || op == "update"
    tab = i64[65536]
    j = 0
    while j < 65536
      tab[j] = (j * seed) & 65535
      j += 1
    start = clock()
    if op == "scan"
      while i < n
        j = 0
        while j < 65536
          total += tab[j] ^ i
          j += 1
        i += 1
    elsif op == "gather"
      while i < n
        state = (state * 1664525 + 1013904223) & 2147483647
        total += tab[state >> 15]
        i += 1
    else
      while i < n
        state = (state * 1664525 + 1013904223) & 2147483647
        j = state >> 15
        tab[j] += i & 255
        total += tab[j]
        i += 1
  elsif op == "map"
    h = {}
    j = 0
    while j < 4096
      h[j] = j * seed
      j += 1
    start = clock()
    while i < n
      state = (state * 1664525 + 1013904223) & 2147483647
      total += h[state >> 19]
      i += 1
  elsif op == "bytes"
    size = text.size() ## i64
    start = clock()
    while i < n
      j = 0
      while j < size
        total += text.byte_at(j)
        j += 1
      i += 1
  elsif op == "buffer"
    data = ccall("w_string_bytes_view", text) ## u8[]
    size = text.size() ## i64
    start = clock()
    while i < n
      j = 0
      while j < size
        total += data[j]
        j += 1
      i += 1
  elsif op == "render"
    while i < n
      decimal = (i + seed).to_s()
      total += decimal.size() + decimal.byte_at(0)
      i += 1
  elsif op == "append"
    sb = StringBuffer(64)
    while i < n
      sb << "abcdefghij"
      i += 1
    total = sb.size()
  elsif op == "fib"
    a = 0 ## big
    b = 1 ## big
    while i < n
      t = a + b
      a = b
      b = t
      i += 1
    elapsed = clock() - start
    << "[((elapsed * ~1000000000.0) ## i64)] [a]"
    return
  elsif op == "factorial"
    product = 1 ## big
    i = 2
    while i <= n
      product *= i
      i += 1
    elapsed = clock() - start
    << "[((elapsed * ~1000000000.0) ## i64)] [product]"
    return
  elsif op == "increment"
    acc = 1 << 4096 ## big
    while i < n
      acc += 1
      i += 1
    elapsed = clock() - start
    << "[((elapsed * ~1000000000.0) ## i64)] [acc]"
    return
  else
    exit(2)
  elapsed = clock() - start
  << "[((elapsed * ~1000000000.0) ## i64)] [total]"

-> big_ops(op, n, args) (String i64 Array)
  b = args[2].to_i() ## big
  xs = []
  texts = []
  k = 3 ## i64
  while k < 7
    texts.push(args[k])
    xs.push(args[k].to_i())
    k += 1
# BIGINT
  exit(2)

args = argv()
op = args[0]
n = args[1].to_i() ## i64
if args.size == 7
  big_ops(op, n, args)
else
  other(op, n, args[2].to_i(), args[3])
