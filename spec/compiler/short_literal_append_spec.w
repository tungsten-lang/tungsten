# Exercise every immediate byte width through both append syntaxes.
# Repeating the same sequence reaches the growth edge at different offsets.
-> literal_rounds(capacity)
  buf = StringBuffer(capacity)
  i = 0
  while i < 13
    buf << "" << "a"
    buf.append("b\0")
    buf << "cde"
    buf.append("fghi")
    buf << "jklmn"
    i += 1
  text = buf.to_s()
  raise "literal bytes or length" if text != "ab\0cdefghijklmn" * 13
  raise "ASCII flags" if !text.ascii?
  buf << "\u00e9" << "abc"
  buf.append("a\u00e9bc")
  buf << "ABCDEF"
  text = buf.to_s()
  raise "mixed bytes" if text != ("ab\0cdefghijklmn" * 13) + "\u00e9abca\u00e9bcABCDEF"
  raise "multibyte flag lost" if text.ascii?

[1, 2, 3, 4, 5, 6, 15, 16, 17, 195, 196, 197, 256].each ->(capacity)
  literal_rounds(capacity)
<< "PASS short literal append"

# The repeated fill shortcut must leave the induction variable unchanged
# on a zero trip, handle a negative initial index, and preserve prefixes.
-> fill_literal(start, n, capacity) (i64 i64 i64)
  buf = StringBuffer(capacity)
  buf << "prefix"
  i = start ## i64
  while i < n
    buf << "a\0\u00e9b"
    i += 1
  expected = "prefix"
  k = start ## i64
  while k < n
    expected = expected + "a\0\u00e9b"
    k += 1
  raise "fill loop index" if i != k
  raise "fill growth or prefix" if buf.to_s() != expected
  i = 0 ## i64
  while i < n
    buf.append("!")
    i += 1
  tail = n > 0 ? n : 0
  raise "single-byte fill" if buf.to_s() != expected + ("!" * tail)
  i = start ## i64
  while i < n
    buf << ""
    i += 1
  raise "empty fill" if buf.to_s() != expected + ("!" * tail) || i != k

fill_literal(4, 2, 64)
fill_literal(0, 0, 16)
fill_literal(-3, 7, 57)
fill_literal(-3, 7, 56)
fill_literal(0, 50, 512)
fill_literal(1, 100, 16)

# Neither a non-unit step nor an observation between writes can be
# replaced by a single contiguous fill.
-> observed_appends(n) (i64)
  buf = StringBuffer(128)
  i = 0 ## i64
  while i < n
    buf << "xy"
    i += 2
  raise "non-unit index" if i != 6 || buf.to_s() != "xyxyxy"
  i = 0 ## i64
  count = 0
  while i < n
    buf << "!"
    count += buf.to_s().size()
    i += 1
  raise "intervening read" if count != 45 || buf.to_s() != "xyxyxy!!!!!"

observed_appends(5)
<< "PASS counted literal appends"

# A whole pattern can be reserved only when every write uses the same
# local buffer. The handoff to scalar writes must preserve a prefix.
-> fill_pattern(start, n, capacity) (i64 i64 i64)
  buf = StringBuffer(capacity)
  buf << "P"
  i = start ## i64
  while i < n
    buf << "a"
    buf.append("b")
    i += 1
  repeats = n > start ? n - start : 0
  raise "pair count" if i != start + repeats
  raise "pair bytes" if buf.to_s() != "P" + ("ab" * repeats)
  i = start ## i64
  while i < n
    buf.append("a\0")
    buf << ""
    buf << "\u00e9bc"
    i += 1
  text = buf.to_s()
  raise "mixed pattern" if text != "P" + ("ab" * repeats) + ("a\0\u00e9bc" * repeats)
  raise "pattern encoding" if text.ascii? != (repeats == 0)
  i = start ## i64
  while i < n
    buf << "\0"
    buf.append("\0")
    i += 1
  buf << "!"
  raise "repeated byte pair" if buf.to_s() != text + ("\0" * (2 * repeats)) + "!"

fill_pattern(4, 2, 32)
fill_pattern(4, 4, 32)
[1, 17, 18, 65, 66, 256].each ->(capacity)
  fill_pattern(-2, 6, capacity)

-> separate_buffers(n) (i64)
  a = StringBuffer(16)
  b = StringBuffer(16)
  i = 0 ## i64
  while i < n
    a << "a"
    b.append("b")
    i += 1
  raise "mixed receivers" if a.to_s() != "a" * n || b.to_s() != "b" * n
  i = 0 ## i64
  while i < n
    if (i & 1) == 0
      a << "x"
    else
      b << "y"
    i += 1
  raise "even receiver" if a.to_s() != "a" * n + "x" * (n >> 1)
  raise "odd receiver" if b.to_s() != "b" * n + "y" * (n >> 1)

separate_buffers(8)
separate_buffers(64)
<< "PASS literal patterns and scalar writes"

# Check both phases, odd tails and zero trips. A one-trip ASCII result
# must not inherit the non-ASCII flag from an unexecuted arm.
-> alternating_literals(start, limit) (i64 i64)
  buf = StringBuffer(8)
  buf << "P"
  i = start ## i64
  while i < limit
    if (i & 1) == 0
      buf << "x"
    else
      buf << "y"
    i += 1
  expected = "P"
  k = start ## i64
  while k < limit
    expected = expected + ((k & 1) == 0 ? "x" : "y")
    k += 1
  raise "alternating bytes" if i != k || buf.to_s() != expected
  i = start ## i64
  while i < limit
    if (i & 1) != 0
      buf.append("\u00e9\0")
    else
      buf << "abc"
    i += 1
  k = start ## i64
  while k < limit
    expected = expected + ((k & 1) == 0 ? "abc" : "\u00e9\0")
    k += 1
  buf << "!"
  text = buf.to_s()
  raise "mixed parity bytes" if i != k || text != expected + "!"
  raise "unused parity arm" if text.ascii?() != expected.ascii?()
  i = start ## i64
  while i < limit
    if (i & 1) == 1
      buf << ""
    else
      buf << "Z"
    i += 1
  k = start ## i64
  expected += "!"
  while k < limit
    expected += "Z" if (k & 1) == 0
    k += 1
  raise "empty arm" if i != k || buf.to_s() != expected

-> wide_literals(start, limit) (i64 i64)
  buf = StringBuffer(8)
  i = start ## i64
  while i < limit
    buf << "0123456789012345678901234567890123456789"
    buf.append("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\0\u00e9!")
    i += 1
  n = limit > start ? limit - start : 0
  pattern = "0123456789" * 4 + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\0\u00e9!"
  raise "wide pair" if i != start + n || buf.to_s() != pattern * n

[-3, -2, 0, 1, 4].each ->(start)
  [-1, 0, 1, 2, 3, 6, 31, 128].each ->(length)
    alternating_literals(start, start + length)
    wide_literals(start, start + length)
<< "PASS alternating and wide literal fills"

# The reference pattern can itself be a concatenation. Exercise the
# dynamic multiply entry as well as the typed String repeat.
-> repeat_erased(value, count)
  value * count

chunk = "abcdef0123456789" * 4
rope = chunk + chunk
raise "repeat empty rope" if repeat_erased(rope, 0) != ""
raise "repeat concatenation" if repeat_erased(rope, 2) != chunk * 4

# Grow from a nonempty prefix using a slab literal, then append again
# across the trailing NUL. Check the interior bytes and the ASCII flag.
-> grow_pattern(n) (i64)
  buf = StringBuffer(8)
  buf << "prefix"
  i = 0 ## i64
  while i < n
    buf << "1234\0\u00e9xyz"
    i += 1
  buf << "!"
  text = buf.to_s()
  raise "growth lost data" if text != "prefix" + ("1234\0\u00e9xyz" * n) + "!"
  raise "growth flags" if text.ascii?()
grow_pattern(137)
<< "PASS growing literal pattern"

# An exact fit includes the terminator. Both sides of the capacity
# boundary must preserve a non-ASCII prefix and the next append.
-> byte_fill_edges(capacity, first, limit) (i64 i64 i64)
  buf = StringBuffer(capacity)
  buf << "\u00e9"
  i = first
  while i < limit
    buf << "z"
    i += 1
  j = first
  while j < limit
    buf << "q"
    buf << "q"
    j += 1
  buf << "!"
  n = first < limit ? limit - first : 0
  text = buf.to_s()
  raise "inline fill with prefix" if text != "\u00e9" + ("z" * n) + ("qq" * n) + "!"
  raise "prefix flags" if text.ascii?

[17, 18, 47, 48, 49, 128].each ->(capacity)
  byte_fill_edges(capacity, -4, 11)
  byte_fill_edges(capacity, 5, 4)
<< "PASS repeated byte fill edges"

# Exercise the two overlapping 32-byte fills with an unaligned start.
# A repeated pair encodes twice the loop count. Include growth, exact
# capacity, an embedded zero and a final append after the terminator.
-> sized_fill(n, capacity) (i64 i64)
  buf = StringBuffer(capacity)
  buf << "abc"
  i = 0 ## i64
  while i < n
    buf << "\0"
    i += 1
  buf << "x"
  raise "one-byte bounds" if buf.to_s() != "abc" + ("\0" * n) + "x"
  buf.clear()
  buf << "y"
  i = 0 ## i64
  while i < n
    buf << "zz"
    i += 1
  buf << "!"
  raise "two-byte bounds" if buf.to_s() != "y" + ("zz" * n) + "!"

[0, 1, 15, 16, 17, 31, 32, 33, 47, 48, 63, 64, 65].each ->(n)
  sized_fill(n, 2)
  sized_fill(n, n + 4)
  sized_fill(n, 256)
<< "PASS repeated byte boundaries"

# Keep an unaligned prefix and a non-ASCII flag. Exercise the guarded
# stores, overlapping tail, exact fit, and fallback to the growing buffer.
-> fill_byte_tail(n, capacity) (i64 i64)
  b = StringBuffer(capacity)
  b << "\u00e9!"
  i = -3 ## i64
  while i < n - 3
    b << "x"
    i += 1
  raise "byte fill exit" if i != n - 3
  raise "byte fill flags" if b.to_s().ascii?
  raise "byte fill tail" if b.to_s() != "\u00e9!" + "x" * n
  b << "?"
  raise "append after byte fill" if b.to_s() != "\u00e9!" + "x" * n + "?"
  b.clear()
  i = 0 ## i64
  while i < n
    b << "\0"
    i += 1
  raise "embedded NUL fill" if b.to_s() != "\0" * n

[0, 1, 63, 64, 65, 95, 127, 128, 129, 191, 192, 193, 255, 256, 257, 4096].each ->(n)
  fill_byte_tail(n, n + 4)
  fill_byte_tail(n, 16)

# A single ASCII byte can be filled in place. The prefix is already
# non-ASCII. Exercise the last usable byte, growth and skipped ranges.
-> fill_nul(start, limit, capacity) (i64 i64 i64)
  buf = StringBuffer(capacity)
  buf << "\u00e9!"
  i = start ## i64
  while i < limit
    buf << "\0"
    i += 1
  n = start < limit ? limit - start : 0
  raise "NUL count" if i != start + n
  raise "ASCII bit overwritten" if buf.to_s().ascii?
  buf << "end"
  raise "damaged NUL prefix or tail" if buf.to_s() != "\u00e9!" + ("\0" * n) + "end"

fill_nul(0, 0, 16)
fill_nul(2, -3, 16)
[63, 64, 65, 4096, 65536, 65537].each ->(n)
  fill_nul(-2, n - 2, n + 4)
  fill_nul(-2, n - 2, n + 3)
<< "PASS byte fill capacity edges"
