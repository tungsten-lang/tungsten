# spec: compiled -- integer-context lookups use the native SIMD probe
-> lookup(h, key)
  value = 0 ## i64
  value += h[key]
  value

# Tagged SplitMix64 keys that all start at slot 63 in a 64-slot table.
# They wrap, cross two groups and force a search through tombstones.
keys = [113, 138, 230, 256, 260, 301, 312, 345, 402, 465, 726, 735, 809, 844, 910, 1007, 1121, 1151, 1224, 1287, 1427, 1489, 1493, 1554, 1628, 1647, 1677, 1718, 1786, 1938, 1987, 2009, 2014]
h = {}
keys.each ->(k)
  h[k] = k * 13
  raise "resize" if lookup(h, k) != k * 13
raise "missing" if lookup(h, 2151) != 0
h.delete(113)
h.delete(735)
h.delete(2009)
keys.each ->(k)
  expected = (k == 113 || k == 735 || k == 2009) ? 0 : k * 13
  raise "collision [k]" if lookup(h, k) != expected
h[113] = -1
h[113] = 77
raise "reinsertion" if lookup(h, 113) != 77 || h.keys()[-1] != 113
h[-7] = 42
raise "negative" if lookup(h, -7) != 42
h["foo"] = 88
h[:foo] = 99
raise "mixed" if h["foo"] != 88 || h[:foo] != 99 || lookup(h, 345) != 4485
<< "group probe OK"

# Exercise the native loop lowering with an exact ordinal hit followed by
# a tombstone, then an in-range key that moved after reinsertion.
-> sum_hits(table, indices)
  total = 0 ## i64
  i = 0 ## i64
  while i < indices.size()
    key = indices[i]
    total += table[key]
    i += 1
  total

dense = {}
i = 0
while i < 64
  dense[i] = i + 1
  i += 1
raise "dense" if sum_hits(dense, [0, 12, 63]) != 78
dense.delete(12)
raise "hole" if sum_hits(dense, [0, 12, 63]) != 65
dense[12] = 400
dense[-1] = 500
dense[0] = (1 << 128) + 7
raise "moved" if sum_hits(dense, [0, 12, -1, 63]) != 971

# A miss may issue an in-bounds load of entry zero. Its value must not
# become the returned value or trigger its conversion.
ints = {}
i = 0
while i < 700
  ints[8193 + 2 * i] = -1000 - i
  i += 1
i = 0
while i < 700
  raise "sparse [i]" if lookup(ints, 8193 + 2 * i) != -1000 - i
  raise "mixed [i]" if lookup(ints, 8194 + 2 * i) != 0
  i += 1

# Arithmetic integer domains can use a guarded ordinal in place of
# hashing. Exercise a miss before a non-immediate value forces a
# mid-loop return to generic conversion. No prefix may run twice.
# Use the exact tagged-integer IR so this tests the fast path even
# when generic integer boxing would introduce its own slow-call block.
fn strided_raw(table, start, length) (i64 i64 i64) i64
  ll <<~IR
    ; tungsten:noinline
    entry:
      br label %head
    head:
      %i = phi i64 [ 0, %entry ], [ %inc, %body ]
      %total = phi i64 [ 0, %entry ], [ %sum, %body ]
      %more = icmp slt i64 %i, %length
      br i1 %more, label %body, label %end
    body:
      %x = add i64 %start, %i
      %bits = and i64 %x, 281474976710655
      %key = or i64 %bits, -1688849860263936
      %v = call i64 @w_index_raw_i64(i64 %table, i64 %key)
      %sum = add i64 %total, %v
      %inc = add i64 %i, 1
      br label %head
    end:
      ret i64 %total
  IR

-> stride_total(table, start, length)
  strided_raw(wvalue_bits(table) ## i64, start ## i64, length ## i64)

by_four = {}
i = 0
while i < 128
  by_four[1000 + i * 4] = i - 70
  i += 1
raise "empty iteration" if stride_total(by_four, 998, 0) != 0
raise "strided range" if stride_total(by_four, 998, 520) != -832
by_four[1008] = (1 << 128) + 9
raise "slow value" if stride_total(by_four, 998, 19) != -263
by_four[1008] = -68
by_four.delete(1004)
raise "strided delete" if stride_total(by_four, 998, 520) != -763
by_four[1004] = -69
raise "strided reinsertion" if stride_total(by_four, 998, 520) != -832
by_four[1013] = 11
raise "off stride" if stride_total(by_four, 998, 520) != -821
by_four[:symbol] = 29
raise "mixed key" if stride_total(by_four, 998, 520) != -821
negative = {}
i = 0
while i < 40
  negative[-1000 + i * 8] = i
  i += 1
raise "negative range" if stride_total(negative, -1010, 400) != 780

# Permuting the inserts invalidates the stride but leaves the low bits
# unique. Misses must still compare the full key. A boxed first row
# must be ignored on misses and resume exactly once on a real hit.
permuted = {}
i = 0
while i < 128
  j = i ^ (i >> 1)
  permuted[2048 + 2 * j] = j + 1
  i += 1
raise "permuted mixed range" if stride_total(permuted, 2047, 258) != 8256
raise "low-bit aliases" if stride_total(permuted, 2304, 256) != 0
permuted[2048] = (1 << 128) + 19
raise "boxed miss" if stride_total(permuted, 2304, 2) != 0
raise "boxed hit" if stride_total(permuted, 2047, 6) != 24
permuted[2048] = 1
permuted[2304] = -9
raise "revoked directory" if stride_total(permuted, 2048, 257) != 8247
permuted.delete(2050)
raise "deleted row" if stride_total(permuted, 2048, 257) != 8245
permuted[2050] = 50
raise "new ordinal" if stride_total(permuted, 2048, 257) != 8295

# Every key aliases the first low-bit slot, even after growth. The
# next byte distinguishes the rows in spite of Gray-code insertion,
# sign changes and off-stride queries. Check the actual proof as well
# as results so falling back for every lookup cannot pass this test.
-> directory_shift(table)
  p = wvalue_bits(table) ## i64
  raw_load_u8(p & -16, 11)

shifted = {}
i = 0
while i < 128
  j = i ^ (i >> 1)
  shifted[-10001 + 256 * j] = j + 1
  i += 1
on arm64
  raise "missing shifted directory" if directory_shift(shifted) != 8
raise "shifted mixed" if stride_total(shifted, -10001, 32768) != 8256
raise "shifted alias" if stride_total(shifted, -10000, 255) != 0
shifted[-10001] = (1 << 128) + 7
raise "shifted boxed miss" if stride_total(shifted, -10000, 255) != 0
raise "shifted boxed hit" if stride_total(shifted, -10001, 257) != 9
shifted[-10001] = 1
shifted[-10001 + 65536] = 97
on arm64
  raise "lost shifted buckets" if directory_shift(shifted) != 128 + 8
raise "ambiguous hit" if stride_total(shifted, -10001, 65537) != 8353
raise "ambiguous miss" if stride_total(shifted, -10000, 255) != 0
shifted[-10001 + 65536] = (1 << 128) + 19
raise "ambiguous boxed hit" if stride_total(shifted, -10001, 65537) != 8275
shifted.delete(-10001)
raise "deleted partial" if directory_shift(shifted) != 0
raise "surviving row" if stride_total(shifted, -10001, 65537) != 8274

# Odd differences leave no common low bits. Keep the rest of the
# directory usable and count a third occupant in the same bucket once.
partial = {}
128.times ->(j)
  partial[j] = j + 1
partial[256] = 10
partial[512] = 20
on arm64
  raise "partial unshifted" if directory_shift(partial) != 128
raise "unshifted aliases" if stride_total(partial, 0, 513) != 8286
partial[256] = 40
raise "overwrite" if stride_total(partial, 0, 513) != 8316
7.times ->(j)
  partial[257 + j] = 1
on arm64
  raise "crowded buckets" if directory_shift(partial) != 64
raise "paired hits and misses" if stride_total(partial, 0, 513) != 8323

# Both projections of these tagged keys are identical at capacity 256
# (171 and 86). Force a second-choice hit and then a displacement cycle.
partial[633] = 53
partial[1076] = -91
on arm64
  raise "lost paired proof" if directory_shift(partial) != 64
raise "second slot" if stride_total(partial, 632, 446) != -38
raise "both candidates wrong" if stride_total(partial, 76544, 1) != 0
partial[633] = (1 << 128) + 7
raise "paired boxed miss" if stride_total(partial, 76544, 1) != 0
raise "paired boxed hit" if stride_total(partial, 512, 565) != -64
partial[76544] = 33
raise "cycle proof" if directory_shift(partial) != 0
raise "cycle fallback" if stride_total(partial, 0, 76545) != 8272

# Quadratic keys keep colliding after a suffix shift. Exercise signed
# keys, growth, the last live row next to the directories, and deletion
# followed by same-capacity compaction and then a mixed-key insertion.
squares = {}
i = 0
while i < 383
  squares[i * i - 20000] = i + 1
  i += 1
on arm64
  raise "squared keys" if directory_shift(squares) != 64
raise "squared range" if stride_total(squares, -20001, 382 * 382 + 3) != 73536
squares.delete(-19999)
raise "paired deletion" if directory_shift(squares) != 0
raise "tombstone" if stride_total(squares, -20000, 5) != 4
squares[-19999] = -2
on arm64
  raise "paired compaction" if directory_shift(squares) != 64
raise "paired reinsertion" if stride_total(squares, -20000, 5) != 2
squares[:other] = 42
raise "paired mixed keys" if directory_shift(squares) != 0
raise "paired survivors" if stride_total(squares, -20001, 382 * 382 + 3) != 73532

# Collision after several successful inserts must reindex every row.
# Deleting, reusing and mixing keys invalidate the shifted directory.
late = {}
[0, 1, 3, 2, 5, 4, 8].each ->(j)
  late[2 * j] = j + 10
on arm64
  raise "late collision" if directory_shift(late) != 1
raise "late rows" if stride_total(late, 0, 17) != 93
late.delete(6)
raise "deleted proof" if directory_shift(late) != 0
raise "late hole" if stride_total(late, 0, 17) != 80
late[6] = 13
raise "late reinsertion" if stride_total(late, 0, 17) != 93
mixed_shift = {}
[0, 1, 3, 2, 5, 4, 8].each ->(j)
  mixed_shift[2 * j] = j + 10
mixed_shift[:symbol] = 99
raise "mixed proof" if directory_shift(mixed_shift) != 0
raise "mixed shift" if stride_total(mixed_shift, 0, 17) != 93

# 735 and 809 have the same seven-bit tag (126) and start at slot
# 63. Repeating the probe must find the real key beyond a false match,
# across a wrapped group and after the first matching tag is deleted.
wrapped = {}
expected = 0
keys.each ->(k)
  wrapped[k] = k
  expected += k
raise "group wrap" if stride_total(wrapped, 0, 2200) != expected
raise "false tag" if stride_total(wrapped, 809, 1) != 809
wrapped.delete(735)
raise "group tombstone" if stride_total(wrapped, 0, 2200) != expected - 735
wrapped[809] = (1 << 128) + 3
raise "group resume" if stride_total(wrapped, 0, 2200) != expected - 735 - 806
wrapped[:symbol] = 12
raise "generic restart" if stride_total(wrapped, 0, 2200) != expected - 735 - 806

# At the resize to 64 these keys all start at 63. Scan past two full
# groups of eight, wrapping into the mirrored suffix. With a symbol
# in the middle the rebuild must switch to index-only probing in place.
[false, true].each ->(mixed)
  cluster = {}
  j = 0
  while j < keys.size()
    if mixed && j == 17
      cluster[:mid] = 400
    cluster[keys[j]] = j + 1
    j += 1
  j = 0
  while j < keys.size()
    raise "wrapped rebuild [j]" if lookup(cluster, keys[j]) != j + 1
    j += 1
  raise "wrapped miss" if lookup(cluster, 2151) != 0
  raise "mixed rebuild" if mixed && cluster[:mid] != 400
  cluster[keys[20]] = -10
  raise "wrapped overwrite" if lookup(cluster, keys[20]) != -10
  raise "wrapped count" if cluster.size() != keys.size() + (mixed ? 1 : 0)

# Exercise the last eligible capacity and the resize past it. Both
# the last live value and the adjacent index storage must survive.
large = {}
i = 0
while i < 24575
  large[i ^ 1] = (i ^ 1) + 1
  i += 1
raise "directory boundary" if stride_total(large, 24572, 4) != 24573 + 24574 + 24576
large[24574] = 24575
raise "directory growth" if stride_total(large, 24572, 4) != 24573 + 24574 + 24575 + 24576

# Fill both unused tails at the largest supported capacity. The final
# query is the largest positive immediate, beside a real hit at max - 1.
edge = (1 << 47) - 40960
crowded = {}
i = 0
while i < 24575
  k = i < 16384 ? i : i + 16384
  crowded[edge + k] = i + 1
  i += 1
on arm64
  raise "largest paired table" if directory_shift(crowded) != 64
expected = 24575 * 24576 / 2
raise "paired boundary" if stride_total(crowded, edge, 40960) != expected
crowded[edge + 16384] = 42
raise "paired growth" if directory_shift(crowded) != 0
raise "paired data after growth" if stride_total(crowded, edge, 40960) != expected + 42
