# Nanoseconds for 1,048,576 stores on an array that has never been
# duplicated. Verify every element after the timed region.
-> sequential(a, pass)
  values = a ## array
  i = 0 ## i64
  while i < values.size
    values[i] = i + pass
    i += 1

-> permuted(a, pass)
  values = a ## array
  i = 0 ## i64
  while i < 4096
    k = (i * 17) & 4095
    values[k] = k + pass
    i += 1

-> dynamic_stores(a, pass)
  i = 0 ## i64
  while i < 4096
    a[i] = i + pass
    i += 1

-> increment(a, pass)
  values = a ## array
  i = 0 ## i64
  while i < values.size
    values[i] = values[i] + 1
    i += 1

-> assign_value(a, value)
  values = a ## array
  i = 0 ## i64
  while i < values.size
    values[i] = value
    i += 1

-> time_stores(mode)
  a = Array.new(4096, nil) ## array
  i = 0 ## i64
  while i < 4096
    a[i] = i - 1
    i += 1
  pass = 0 ## i64
  start = ccall_nobox("__w_clock_ns_raw") ## i64
  while pass < 256
    if mode == 0
      sequential(a, pass)
    elsif mode == 1
      permuted(a, pass)
    elsif mode == 2
      dynamic_stores(a, pass)
    elsif mode == 3
      increment(a, pass)
    else
      assign_value(a, pass)
    pass += 1
  elapsed = (ccall_nobox("__w_clock_ns_raw") ## i64) - start
  i = 0 ## i64
  while i < 4096
    expected = mode == 4 ? 255 : i + 255
    raise "lost assignment" if a[i] != expected
    i += 1
  elapsed

j = 0
while j < 50
  mode = j % 5
  ns = time_stores(mode)
  << "[mode] [ns]" if j >= 5
  j += 1
