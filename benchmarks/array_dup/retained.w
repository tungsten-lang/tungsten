# Release builds only. Each batch keeps 32 shallow copies of a fresh
# boxed array alive through the writes. The range primitive is an eager
# bulk copy control. Report total nanoseconds, excluding verification.
-> retained_copies(n, changes, bulk)
  source = Array.new(n, nil) ## array
  source[0] = [42]
  source[n - 1] = 73
  copies = []
  i = 0
  start = ccall_nobox("__w_clock_ns_raw") ## i64
  if bulk
    while i < 32
      copies.push(ccall("w_array_copy_range", source, 0, n, true))
      i += 1
  else
    while i < 32
      copies.push(source.dup())
      i += 1
  i = 0
  while i < changes
    row = copies[i] ## array
    row[0] = i
    i += 1
  ns = (ccall_nobox("__w_clock_ns_raw") ## i64) - start
  raise "source mutated" if source[0][0] != 42
  raise "wrong identity" if copies.size != 32 || wvalue_bits(copies[0]) == wvalue_bits(copies[1])
  i = 0
  while i < 32
    row = copies[i] ## array
    raise "missing element" if row.size != n || row[n - 1] != 73
    if i < changes
      raise "failed write" if row[0] != i
    else
      raise "shared payload lost" if wvalue_bits(row[0]) != wvalue_bits(source[0])
    i += 1
  ns

[64, 256, 4096].each ->(n)
  [0, 8, 32].each ->(changes)
    j = 0
    while j < 12
      k = 0
      while k < 2
        mode = (j + k) % 2
        ns = retained_copies(n, changes, mode == 1)
        if j >= 3
          << "[n] [changes] [mode] [ns]"
        k += 1
      j += 1
