# spec: compiled -- same backing array through two parameters and a local alias
-> borrowed_payload(a, b, n) (i64[] i64[] i64) i64
  borrowed = a
  scratch = i64[n]
  tmp = scratch
  i = 1 ## i64
  while i < n
    tmp[i] = borrowed[i - 1] + 1
    b[i] = scratch[i]
    i += 1
  b[n - 1]

+ BorrowTest
  -> update(a, b, n) (i64[] i64[] i64)
    other = b
    scratch = i64[n]
    scratch[0] = a[0]
    other[0] = scratch[0] + 7
    a[0] + scratch[0]

a = i64[257]
b = i64[257]
a[0] = 11
raise "disjoint" if borrowed_payload(a, b, 257) != 1
raise "overlap" if borrowed_payload(a, a, 257) != 267
raise "method overlap" if BorrowTest.new().update(a, a, 257) != 29
<< "borrowed array scopes OK"
