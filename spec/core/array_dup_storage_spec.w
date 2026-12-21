# spec: compiled -- inspects WArray storage without exposing a mutable pointer
-> storage_of(a)
  header = (wvalue_bits(a) & 0x0000_FFFF_FFFF_FFF0) ## i64
  ptr_load_u64(header, 16) ## i64

fn modify_words(ary, n) (w64[] i64) i64
  k = 0
  while k < n
    ary[k] = k
    k += 1
  k

fn alias_test(ary, n) (w64[] i64) i64
  i = 0 ## i64
  while i < n
    snap = ary.dup()
    ary[i] = i
    raise "escaped write" if snap[i] != nil
    i += 1
  i

+ ArrayDupSnapshotProbe
  ro :saved
  -> new(a)
    @a = a
  -> size
    @saved = @a.dup()
    7

-> check_observer()
  a = Array.new(512, nil) ## array
  p = ArrayDupSnapshotProbe.new(a)
  i = 0 ## i64
  n = 1 ## i64
  while i < n
    a[i] = p.size()
    i += 1
  raise "opaque call broke sharing" if p.saved[0] != nil || a[0] != 7

-> check_storage()
  words = Array.new(512, nil)
  words[0] = "old"
  snapshot = words.dup()
  modify_words(words ## w64[], 12)
  raise "w64 store" if snapshot[0] != "old" || words[0] != 0
  another = Array.new(512, nil)
  alias_test(another ## w64[], 3)
  small = Array.new(255, nil)
  small_copy = small.dup()
  raise "small shared" if storage_of(small) == storage_of(small_copy)
  a = Array.new(256, nil) ## array
  a[0] = [3]
  b = a.dup() ## array
  c = b.dup() ## array
  base = storage_of(a)
  raise "no sharing" if storage_of(b) != base || storage_of(c) != base
  raise "same object" if wvalue_bits(a) == wvalue_bits(b) || wvalue_bits(b) == wvalue_bits(c)
  i = 0 ## i64
  while i < 10
    b[i] = i
    i += 1
  raise "store leaked" if a[0][0] != 3 || c[0][0] != 3 || b[9] != 9 || storage_of(b) == base
  a.fill(17)
  raise "fill leaked" if c[0][0] != 3 || storage_of(a) == base
  c[1] = 18
  raise "last writer copied" if storage_of(c) != base
  d = c.dup()
  d[300] = 2
  raise "resize" if c.size != 256 || d[299] != nil || d[300] != 2
  e = c.dup()
  v = c.slice(0, 256)
  v[1] = 42
  raise "slice after dup" if c[1] != 42 || e[1] != 18
  f = c.dup()
  g = v.dup()
  c[1] = 12
  raise "slice before dup" if v[1] != 12 || f[1] != 42 || g[1] != 42
  t = i64[512]
  t[0] = -10
  u = t.dup()
  u[1] = "boxed"
  raise "typed dup" if u[0] != -10 || u[1] != "boxed" || t[1] != 0

-> check_escape()
  a = Array.new(512, nil)
  a[0] = [6]
  b = a.dup()
  p = b.raw_ptr() ## i64
  c = b.dup()
  ptr_store_u64(p, 0, wvalue_bits(17) ## u64)
  raise "raw_ptr" if a[0][0] != 6 || b[0] != 17 || c[0][0] != 6
  d = a.dup()
  q = a.data() ## i64
  e = a.dup()
  ptr_store_u64(q, 0, wvalue_bits(19) ## u64)
  raise "data" if a[0] != 19 || d[0][0] != 6 || e[0][0] != 6

-> check_other_writers()
  a = Array.new(512, nil)
  a[0] = 12
  ccall("w_freeze", a)
  b = a.dup()
  b[0] = 24
  raise "freeze" if a[0] != 12 || ccall("w_frozen_p", a) != true || ccall("w_frozen_p", b) || b[0] != 24
  x = Array.new(512, nil)
  x[1] = 12
  x.shift()
  y = x.dup()
  x[0] = 13
  raise "shifted" if y[0] != 12 || y.size != 511
  m = Array.new(512, nil)
  m[0] = 0
  n = m.dup()
  f = f64[1]
  f[0] = ~1.5
  count = 1
  ccall("w_array_memmove_f64", f, n, count)
  raise "float store" if n[0] != ~1.5 || m[0] != 0

check_storage()
check_observer()
check_escape()
check_other_writers()
<< "PASS array dup storage"

-> surviving_duplicates(seed)
  a = Array.new(512, nil)
  a[1] = [seed]
  b = a.dup()
  c = b.dup()
  raise "GC path copied" if storage_of(a) != storage_of(c)
  [b, c]

GC.enable
round = 0
while round < 4
  families = []
  i = 0
  while i < 320
    families.push(surviving_duplicates(i))
    i += 1
  GC.minor
  GC.wait_sweep
  GC.major
  GC.wait_sweep
  i = 0
  while i < families.size
    pair = families[i]
    left = pair[0]
    right = pair[1]
    left[1] = nil
    raise "lost backing" if right[1][0] != i || left[1] != nil
    right[2] = i
    raise "lost independent write" if right[2] != i || left[2] != nil
    i += 1
  round += 1
GC.major
GC.wait_sweep
<< "PASS array dup collections"

# Copy history is local to a backing. Repeated immediate writes should
# switch to eager copying, then allow sharing to resume.
-> check_copy_policy()
  a = Array.new(256, nil) ## array
  a[0] = [5]
  i = 0
  while i < 32
    b = a.dup() ## array
    shared = storage_of(a) == storage_of(b)
    raise "missed write sample" if i < 8 && !shared
    raise "did not switch to eager" if i >= 8 && shared
    b[0] = i
    raise "adaptive write leaked" if a[0][0] != 5
    if i == 12
      fresh = Array.new(256, nil)
      other = fresh.dup()
      raise "unrelated history" if storage_of(fresh) != storage_of(other)
    i += 1
  resumed = a.dup()
  raise "eager mode persisted" if storage_of(a) != storage_of(resumed)
  a[3] = 1
  raise "write after resampling" if resumed[3] != nil
  # A growing source can have more physical slots than a duplicate.
  src = Array.new(512, nil) ## array
  src.pop()
  src[510] = [42]
  dst = src.dup() ## array
  twin = dst.dup() ## array
  raise "spare capacity" if dst.cap != 511 || twin.cap != 511 || src.cap != 512
  raise "spare capacity copied" if storage_of(src) != storage_of(twin)
  src.push(8)
  dst.shift()
  dst[0] = 6
  raise "shared resize" if twin[0] != nil || twin[510][0] != 42 || src[511] != 8
  twin[1] = 4
  again = twin.dup()
  raise "last owner reuse" if storage_of(twin) != storage_of(again)
  twin[510] = nil
  raise "last slot lost" if again[510][0] != 42
  # Exercise growth from inline storage through multiple reallocations.
  grown = [] ## array
  i = 0
  while i < 300
    grown.push([i])
    i += 1
  duplicate = grown.dup()
  raise "grown array copied" if storage_of(grown) != storage_of(duplicate)
  duplicate.unshift(17)
  raise "grown array aliased" if grown[0][0] != 0 || duplicate[0] != 17
  # Views have no space for the extra pointer, even after growing.
  view = grown.slice(0, 256) ## array
  view.push(18)
  independent = view.dup()
  raise "short header shared" if storage_of(view) == storage_of(independent)
  view[1] = 2
  raise "detached view aliased" if independent[1][0] != 1 || grown[1][0] != 1
  # A minority of write detachments must not disable sharing.
  light = Array.new(512, nil) ## array
  i = 0
  while i < 24
    row = light.dup()
    raise "light writes copied" if storage_of(light) != storage_of(row)
    row[0] = i if (i & 3) == 0
    i += 1
  raise "light writes leaked" if light[0] != nil

check_copy_policy()
<< "PASS array dup policy"
