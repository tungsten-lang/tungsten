# The optimized receiver is still a mutable object. A clear returns
# that object, preserves snapshots and resets the ASCII flag.
-> exercise_clear(n) (i64)
  buf = StringBuffer(n)
  buf << "é"
  first = buf.to_s()
  raise "size counts bytes" if buf.size() != 2
  other = buf.clear()
  raise "not empty" if buf.size() != 0 || buf.to_s() != ""
  other << "ok"
  raise "lost alias" if buf.to_s() != "ok" || buf.size() != 2
  raise "changed snapshot" if first != "é"
  i = 0 ## i64
  while i < 4
    buf.clear()
    k = 0 ## i64
    while k < n
      buf << "a"
      k += 1
    raise "stale header" if buf.size() != n || buf.to_s() != "a" * n
    i += 1

[0, 1, 64, 4096].each ->(n)
  exercise_clear(n)
<< "PASS StringBuffer clear and size"
