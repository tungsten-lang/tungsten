# diff -q FILE FILE for regular files. Only equality is observable in this mode.
-> same(a, b, n) (u8[] u8[] i64) i64
  if n == 0
    return 1
  if a[n - 1] != b[n - 1]
    return 0
  left = ccall_nobox("w_u8_live_data_ptr", a) ## i64
  right = ccall_nobox("w_u8_live_data_ptr", b) ## i64
  raw_memcmp(left, right, n) == 0 ? 1 : 0

exit(2) if ARGV.size != 2
a = File.mmap(ARGV[0])
b = File.mmap(ARGV[1])
equal = a.size == b.size && same(a.as_u8, b.as_u8, a.size) == 1
a.close
b.close
unless equal
  << "Files [ARGV[0]] and [ARGV[1]] differ"
  exit(1)
