# wc -l for a regular file. Count LF lanes exactly, including adjacent LFs.
-> newlines(bytes, n) (u8[] i64) i64
  p = ccall_nobox("w_u8_live_data_ptr", bytes) ## i64
  i = 0 ## i64
  total = 0 ## i64
  while i + 8 <= n
    v = raw_load_u64(p, i) ^ 0x0a0a0a0a0a0a0a0a
    mask = 0x7f7f7f7f7f7f7f7f ## u64
    nonzero = ((v & mask) + mask) | v | mask
    total += 64 - popcount(nonzero)
    i += 8
  while i < n
    total += 1 if bytes[i] == 10
    i += 1
  total

exit(2) if ARGV.size != 1
m = File.mmap(ARGV[0])
n = newlines(m.as_u8, m.size)
m.close
s = n.to_s
while s.size < 8
  s = " " + s
<< "[s] [ARGV[0]]"
