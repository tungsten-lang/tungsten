# Repeated copies of one source. Unlike retained.w, write each copy
# immediately, so subsequent copies can use the source's history.
-> interleaved(n, every)
  source = Array.new(n, nil) ## array
  source[0] = [7]
  source[n - 1] = 31
  copies = Array.new(128, nil) ## array
  i = 0 ## i64
  start = ccall_nobox("__w_clock_ns_raw") ## i64
  while i < 128
    row = source.dup() ## array
    row[0] = i if every == 1 || (every == 4 && (i & 3) == 0)
    copies[i] = row
    i += 1
  elapsed = (ccall_nobox("__w_clock_ns_raw") ## i64) - start
  i = 0 ## i64
  while i < 128
    row = copies[i] ## array
    raise "wrong copy" if row.size != n || row[n - 1] != 31 || wvalue_bits(row) == wvalue_bits(source)
    if every == 1 || (every == 4 && (i & 3) == 0)
      raise "lost write" if row[0] != i
    else
      raise "lost reference" if wvalue_bits(row[0]) != wvalue_bits(source[0])
    i += 1
  raise "source was written" if source[0][0] != 7
  elapsed

[8, 64, 256, 512, 1024].each ->(n)
  [0, 4, 1].each ->(every)
    k = 0
    while k < 12
      ns = interleaved(n, every)
      << "[n] [every] [ns]" if k >= 3
      k += 1
