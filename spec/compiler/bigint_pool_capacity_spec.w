# spec: compiled -- direct native BigInt allocator and recycler boundaries
# A larger parked buffer must remain available for its own width.
# An exact allocation miss must not turn it into the next hot miss.
fn check_reuse(large, small) (i64 i64) i64
  wide = ccall_nobox("w_rt_bigint_alloc_raw", large) ## i64
  ccall_nobox("w_rt_bigint_release_if_live", wide)
  narrow = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", small) ## i64
  cap = raw_load_u32(narrow, 8)
  again = ccall_nobox("w_rt_bigint_alloc_raw", large) ## i64
  reused = again == wide && again != narrow
  ccall_nobox("w_rt_bigint_release", narrow)
  ccall_nobox("w_rt_bigint_release", again)
  if cap != small || !reused
    return 0
  1

# Unconditional release can return a partially initialized buffer.
# Every hot allocation must receive a live header with no aliases.
fn check_word_reuse() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  first = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
  raw_store_u16(first, 0, 0)
  ccall_nobox("w_rt_bigint_release", first)
  exact = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
  if exact != first || raw_load_u16(exact, 0) != 1
    return 0
  ccall_nobox("w_rt_bigint_release_if_live", exact)
  hot = ccall_nobox("w_rt_bigint_alloc_raw_hot", 1) ## i64
  if hot != first || raw_load_u16(hot, 0) != 1
    return 0
  raw_store_u64(hot, 16, 0)
  ccall_nobox("w_rt_bigint_release", hot)
  # Only the first unsigned value above the immediate range needs the slot.
  zero = ccall_nobox("w_rt_bigint_from_u64", 0) ## i64
  last = ccall_nobox("w_rt_bigint_from_u64", 0x7FFF_FFFF_FFFF) ## i64
  if zero != wvalue_bits(0) || last != wvalue_bits(0x7FFF_FFFF_FFFF)
    return 0
  word = ccall_nobox("w_rt_bigint_from_u64", 0x8000_0000_0000) ## i64
  if raw_load_u32(first, 4) != 1 || raw_load_u64(first, 16) != 0x8000_0000_0000
    return 0
  ccall_nobox("w_value_free", word)
  again = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
  if again != first
    return 0
  ccall_nobox("w_rt_bigint_release", again)
  # The LTO slow entry should park the same buffer. A second live
  # allocation must never hand it out twice.
  owner = ccall_nobox("w_rt_bigint_from_u64", -1) ## i64
  ccall_nobox("__w_value_free_slow", owner)
  recycled = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
  second = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
  if recycled != first || second == recycled || raw_load_u16(recycled, 0) != 1
    return 0
  ccall_nobox("w_rt_bigint_release", recycled)
  ccall_nobox("w_rt_bigint_release", second)
  1

# Alternating widths should leave both buffers hot. A displaced
# one-word result can still be recovered from the cold bucket.
fn check_alternating_reuse() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  wide = ccall_nobox("w_rt_bigint_alloc_raw", 4) ## i64
  first = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
  second = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
  ccall_nobox("w_rt_bigint_release_if_live", first)
  ccall_nobox("w_rt_bigint_release_if_live", wide)
  if raw_load_u16(first, 0) != 1 || raw_load_u16(wide, 0) != 1
    return 0
  ccall_nobox("w_rt_bigint_release_if_live", second)
  if raw_load_u16(first, 0) != 0 || raw_load_u16(wide, 0) != 1
    return 0
  word = ccall_nobox("w_rt_bigint_from_u64", -1) ## i64
  other = ccall_nobox("w_rt_bigint_alloc_raw_hot", 1) ## i64
  again = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 4) ## i64
  if again != wide || other != first || raw_load_u64(second, 16) != -1
    return 0
  ccall_nobox("w_value_free", word)
  ccall_nobox("w_rt_bigint_release", other)
  ccall_nobox("w_rt_bigint_release", again)
  ccall_nobox("w_rt_bigint_release_thread_tls")
  ccall_nobox("w_rt_bigint_release_thread_tls")
  1

# Taking a wide buffer leaves its capacity behind. A matching capacity
# must never return a null pointer or hand out the same live buffer twice.
fn check_live_wide_pair() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  first = ccall_nobox("w_rt_bigint_alloc_raw", 8) ## i64
  ccall_nobox("w_rt_bigint_release", first)
  exact = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 8) ## i64
  if exact != first
    return 0
  raw_store_u64(exact, 16, 37)
  other = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 8) ## i64
  if other == 0 || other == exact
    return 0
  ccall_nobox("w_rt_bigint_release_if_live", other)
  # A request for five limbs accepts an eight-limb buffer.
  hot = ccall_nobox("w_rt_bigint_alloc_raw_hot", 5) ## i64
  if hot != other
    return 0
  third = ccall_nobox("w_rt_bigint_alloc_raw_hot", 5) ## i64
  if third == 0 || third == exact || third == hot || raw_load_u64(exact, 16) != 37
    return 0
  ccall_nobox("w_rt_bigint_release", exact)
  ccall_nobox("w_rt_bigint_release", hot)
  ccall_nobox("w_rt_bigint_release", third)
  ccall_nobox("w_rt_bigint_release_thread_tls")
  1

# A shared word stays live until the final release. Alternate general
# and typed drops, then take both the hot slot and its displaced spare.
fn check_word_pair() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  a = ccall_nobox("w_rt_bigint_from_u64", -1) ## i64
  b = ccall_nobox("w_rt_bigint_from_u64", -2) ## i64
  ccall_nobox("w_bigint_mark_shared_extern", a)
  ccall_nobox("w_value_free", a)
  ccall_nobox("w_bigint_release_extern", b)
  c = ccall_nobox("w_rt_bigint_from_u64", -3) ## i64
  if c != b || a == c
    return 0
  ccall_nobox("w_bigint_release_extern", a)
  ccall_nobox("w_value_free", c)
  hot = ccall_nobox("w_rt_bigint_from_u64", -4) ## i64
  spare = ccall_nobox("w_rt_bigint_from_u64", -5) ## i64
  if hot != c || spare != a
    return 0
  ccall_nobox("w_value_free", hot)
  ccall_nobox("w_value_free", spare)
  ccall_nobox("w_rt_bigint_release_thread_tls")
  1

# Fill the hot slot and all eight spare entries. Leave the first
# result live while draining the spares, then check the next miss.
fn check_word_batch() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  saved = stack_alloc(72)
  i = 0
  while i < 9
    b = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
    raw_store_u64(saved, 8 * i, b)
    i += 1
  i = 0
  while i < 9
    ccall_nobox("w_rt_bigint_release_if_live", raw_load_u64(saved, 8 * i))
    i += 1
  i = 8
  while i >= 0
    b = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
    if b != raw_load_u64(saved, i * 8) || raw_load_u16(b, 0) != 1 || raw_load_u32(b, 8) != 1
      return 0
    raw_store_u64(b, 16, i + 1)
    i -= 1
  extra = ccall_nobox("w_rt_bigint_from_u64", -1) ## i64
  i = 0
  while i < 9
    b = raw_load_u64(saved, i * 8)
    if raw_load_u64(b, 16) != i + 1
      return 0
    ccall_nobox("w_rt_bigint_release", b)
    i += 1
  ccall_nobox("w_value_free", extra)
  # Pop only part of the stack and overwrite each live limb. Pushing
  # them back must preserve the untouched tail through teardown.
  i = 0
  while i < 3
    b = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
    raw_store_u64(saved, i * 8, b)
    raw_store_u64(b, 16, -1)
    i += 1
  while i > 0
    i -= 1
    ccall_nobox("w_rt_bigint_release_if_live", raw_load_u64(saved, i * 8))
  ccall_nobox("w_rt_bigint_release_thread_tls")
  ccall_nobox("w_rt_bigint_release_thread_tls")
  word = ccall_nobox("w_rt_bigint_from_u64", -1) ## i64
  fresh = word & 0x0000_FFFF_FFFF_FFFE
  if raw_load_u16(fresh, 0) != 1 || raw_load_u32(fresh, 4) != 1 || raw_load_u64(fresh, 16) != -1
    return 0
  ccall_nobox("w_value_free", word)
  1

# Start with the small pool alone. Exercise both the first and the
# repeated normalized division, then release the workspace twice.
# (2^1024 - 1) / (2^64 - 1) has sixteen limbs, all equal to one.
fn check_workspace_reuse() i64
  num = stack_alloc(128)
  out = stack_alloc(128)
  rem = stack_alloc(8)
  raw_memset(num, 255, 128)
  ccall_nobox("w_rt_bigint_release_thread_tls")
  round = 0
  while round < 3
    word = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
    ccall_nobox("w_rt_bigint_release_if_live", word)
    cache = ccall_nobox("w_rt_bn_div_preinv_thread_cache") ## i64
    if raw_load_u64(cache, 0) != 0 || raw_load_u64(cache, 8) != 0
      return 0
    pass = 0
    while pass < 2
      raw_memset(out, 0, 128)
      size = ccall_nobox("w_rt_mag_div_single_to", out, num, 16, -1, rem, cache) ## i64
      if size != 16 || raw_load_u64(rem, 0) != 0
        return 0
      i = 0
      while i < 16
        if raw_load_u64(out, i * 8) != 1
          return 0
        i += 1
      pass += 1
    ccall_nobox("w_rt_bigint_release_thread_tls")
    ccall_nobox("w_rt_bigint_release_thread_tls")
    round += 1
  1

# Displace both hot slots, then allocate arithmetic scratch. The spare
# word stays in TLS while the widest bucket shares the heap pool with
# the workspace. Teardown must work both with and without that pool.
fn check_cache_transition() i64
  ccall_nobox("w_rt_bigint_release_thread_tls")
  a = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
  b = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
  wide = ccall_nobox("w_rt_bigint_alloc_raw", 32768) ## i64
  pair = ccall_nobox("w_rt_bigint_alloc_raw", 2) ## i64
  ccall_nobox("w_rt_bigint_release_if_live", a)
  ccall_nobox("w_rt_bigint_release_if_live", b)
  ccall_nobox("w_rt_bigint_release_if_live", wide)
  ccall_nobox("w_rt_bigint_release_if_live", pair)
  ccall_nobox("w_rt_bn_div_preinv_thread_cache")
  word = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 1) ## i64
  large = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 32768) ## i64
  spare = ccall_nobox("w_rt_bigint_alloc_raw", 1) ## i64
  small = ccall_nobox("w_rt_bigint_alloc_raw", 2) ## i64
  if word != b || spare != a || large != wide || small != pair
    return 0
  ccall_nobox("w_rt_bigint_release", word)
  ccall_nobox("w_rt_bigint_release", spare)
  ccall_nobox("w_rt_bigint_release", small)
  ccall_nobox("w_rt_bigint_release", large)
  ccall_nobox("w_rt_bigint_release_thread_tls")
  ccall_nobox("w_rt_bigint_release_thread_tls")
  1

# Cold exact allocations need a live, empty header with the same
# capacity and bucket as an allocation through the general pool.
fn check_cold_exact() i64
  bucket = 1
  while bucket <= 15
    ccall_nobox("w_rt_bigint_release_thread_tls")
    cap = (1 << bucket) ## i64
    first = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", cap) ## i64
    if raw_load_u16(first, 0) != 1 || raw_load_u8(first, 3) != bucket
      return 0
    if raw_load_u32(first, 4) != 0 || raw_load_u32(first, 8) != cap
      return 0
    ccall_nobox("w_rt_bigint_release", first)
    if cap == 4
      # The general allocator rounds three limbs up to four. An
      # exact miss must still find the parked rounded capacity.
      rounded = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 3) ## i64
      if rounded != first
        return 0
      ccall_nobox("w_rt_bigint_release", rounded)
      # Displace the rounded block into the pool. The same exact miss
      # must still round up without consuming the other hot capacity.
      pair = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 2) ## i64
      ccall_nobox("w_rt_bigint_release", pair)
      pooled = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 3) ## i64
      hot = ccall_nobox("w_rt_bigint_alloc_raw_hot_exact", 2) ## i64
      if pooled != first || hot != pair
        return 0
      ccall_nobox("w_rt_bigint_release", pooled)
      ccall_nobox("w_rt_bigint_release", hot)
    bucket += 1
  ccall_nobox("w_rt_bigint_release_thread_tls")
  1

if check_cold_exact() != 1
  << "FAIL BigInt cold exact allocation"
  exit 1

# A three-limb odd divisor and a shifted one can share the same
# normalized low word. Change only a high bit of that word on a miss.
top3 = 1 << 191
d3 = top3 + 37
shifted3 = top3 + (37 << 63)
different3 = shifted3 + (1 << 125)
q3 = top3 + (1 << 128) - 1
other3 = top3 + (1 << 64) + 1
a3 = d3 * q3
b3 = shifted3 * other3
c3 = different3 * q3
ccall_nobox("w_rt_bigint_release_thread_tls")
if a3.divexact(d3) != q3 || b3.divexact(shifted3) != other3 || c3.divexact(different3) != q3
  << "FAIL BigInt normalized three-limb division"
  exit 1
if b3.divexact(shifted3) != other3 || a3.divexact(d3) != q3
  << "FAIL BigInt three-limb inverse refill"
  exit 1

# Use two different quotients per divisor. The first solve changes
# the normalized key and the second reuses it, for odd and even inputs.
i = 0
while i < 16
  shift = i % 2 == 0 ? 0 : i * 4 + 3
  divisor = top3 + ((2 * i + 3) << shift)
  dividend1 = divisor * q3
  dividend2 = divisor * other3
  if dividend1.divexact(divisor) != q3 || dividend2.divexact(divisor) != other3
    << "FAIL BigInt paired three-limb divisors"
    exit 1
  i += 1

# Build the operands before clearing the thread cache. The two
# normalized low words differ above bit 32. Both select the last
# of the 2048 sets, including after a 63-bit right shift.
# On ARM64 the second key fills the inline pair. The next division
# promotes the cache. Revisit both keys with a different quotient.
top = 1 << 511
last_key = (1 << 15) - 1
odd = top + last_key
even = top + (((1 << 62) + last_key) << 63)
third = top + (1 << 61) + last_key
q = top + 17
other = top + (1 << 255) + 19
odd_first = odd * q
even_first = even * q
odd_next = odd * other
even_next = even * other
third_first = third * q
ccall_nobox("w_rt_bigint_release_thread_tls")
if odd_first.divexact(odd) != q || odd_next.divexact(odd) != other || even_first.divexact(even) != q
  << "FAIL BigInt inline inverse reuse"
  exit 1
if odd_next.divexact(odd) != other || even_next.divexact(even) != other || odd_first.divexact(odd) != q
  << "FAIL BigInt promoted inverse reuse"
  exit 1
# The third key evicts odd. Reinserting odd moves the third
# key to the second entry, where the next division must find it.
if third_first.divexact(third) != q || odd_next.divexact(odd) != other || third_first.divexact(third) != q
  << "FAIL BigInt promoted inverse eviction"
  exit 1
ccall_nobox("w_rt_bigint_release_thread_tls")
if even_first.divexact(even) != q
  << "FAIL BigInt inverse reuse after cleanup"
  exit 1

# Mersenne scratch can be dropped separately or together with the pool.
# Reuse it after each kind of release, including an already empty cache.
ccall_nobox("w_rt_bigint_release_thread_tls")
ccall_nobox("w_rt_mersenne_ws_release_thread")
m89 = (1 << 89) - 1
if !m89.prime?
  << "FAIL BigInt Mersenne workspace setup"
  exit 1
ccall_nobox("w_rt_mersenne_ws_release_thread")
ccall_nobox("w_rt_mersenne_ws_release_thread")
if !((1 << 107) - 1).prime?
  << "FAIL BigInt Mersenne workspace after separate release"
  exit 1
ccall_nobox("w_rt_bigint_release_thread_tls")
ccall_nobox("w_rt_bigint_release_thread_tls")
if !m89.prime?
  << "FAIL BigInt Mersenne workspace after pool release"
  exit 1

if check_cache_transition() != 1
  << "FAIL BigInt cache transition"
  exit 1

if check_workspace_reuse() != 1
  << "FAIL BigInt workspace reuse"
  exit 1

if check_live_wide_pair() != 1
  << "FAIL BigInt wide capacity reuse"
  exit 1

if check_word_pair() != 1
  << "FAIL BigInt two live words"
  exit 1

if check_word_batch() != 1
  << "FAIL BigInt one-word spare reuse"
  exit 1

if check_alternating_reuse() != 1
  << "FAIL alternating BigInt hot slots"
  exit 1

if check_word_reuse() != 1
  << "FAIL BigInt one-word reuse"
  exit 1

# Cross buckets, share a bucket, then return to a previously used size.
if check_reuse(4096, 128) != 1 || check_reuse(96, 64) != 1 || check_reuse(128, 2) != 1
  << "FAIL BigInt allocation class reuse"
  exit 1
# An oversized capacity must not alias a parked
# four-limb block even when its low 16 bits are identical.
if check_reuse(4, 65540) != 1
  << "FAIL oversized BigInt exact capacity"
  exit 1
<< "PASS BigInt allocation class reuse"
