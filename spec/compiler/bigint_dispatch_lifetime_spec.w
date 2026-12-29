# spec: compiled -- integer lifetime across guarded BigInt dispatch
-> check_bigint_lifetime(xs, y, n) (Array BigInt i64)
  b = y ## big
  i = 0 ## i64
  sum = 0 ## i64
  while i < n
    a = xs[i & 1] ## big
    v = a + b
    sum += (v ## i64) & 255
    i += 1
  sum

-> retained_results(x, y) (BigInt BigInt)
  a = x ## big
  b = y ## big
  v = a + b
  w = a ^ b
  same = a + (0 ## big)
  [v, w, same]

one = (1 ## big) << 2048
x = one + 7
y = one + 13
kept = retained_results(x, y)
raise "wrong low words" if check_bigint_lifetime([x, y], y, 180000) != 4140000
raise "escaped addition" if kept[0] != one * 2 + 20
raise "escaped XOR" if kept[1] != 10
raise "operand alias" if kept[2] != one + 7 || x != one + 7
rss = OS.capture("ps -o rss= -p $PPID").strip().to_i()
raise "unbounded BigInt temporaries ([rss] KiB)" if rss <= 0 || rss >= 32768
<< "guarded BigInt lifetime OK"
