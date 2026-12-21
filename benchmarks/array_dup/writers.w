fn write_words(ary, n, offset) (w64[] i64 i64) i64
  i = 0 ## i64
  while i < n
    ary[i] = i + offset
    i += 1
  i

-> test_plain_writes()
  a = Array.new(4096, nil) ## array
  j = 0 ## i64
  while j < 10
    r = 0 ## i64
    start = ccall_nobox("__w_clock_ns_raw") ## i64
    while r < 256
      write_words(a ## w64[], 4096, r)
      r += 1
    elapsed = (ccall_nobox("__w_clock_ns_raw") ## i64) - start
    raise "guard benchmark" if a[0] != 255 || a[4095] != 4350
    << elapsed
    j += 1
test_plain_writes()
