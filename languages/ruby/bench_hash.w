# Direct integer-key insertion, excluding the Ruby parser and VM. Build with --release.
use core/ruby

-> build_hash(n)
  h = RbHash.new
  i = 0
  while i < n
    h.set(i, i)
    i += 1
  h.size

<< build_hash(32)
[500, 1000, 2000, 4000].each ->(n)
  i = 0
  while i < 5
    t0 = clock()
    size = build_hash(n)
    dt = (clock() - t0) * ~1000.0
    << size.to_s + " " + dt.to_s
    i += 1
