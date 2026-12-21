# Native-only storage test. Unlike guest GC.start, these collections
# exercise the host view registry after the source goes out of scope.
use core/ruby
use wire

-> storage_family(jit, offset)
  src = Array.new(513, nil)
  src.shift()
  src[0] = [offset]
  src[511] = offset + 1
  slots = src.raw_ptr()
  a = jit.duplicate_array(src) ## array
  b = jit.duplicate_array(a) ## array
  raise "copied slots" if src.raw_ptr() != slots || a.raw_ptr() != slots || b.raw_ptr() != slots
  jit.detach_array(src)
  raise "shared write" if src.raw_ptr() == slots
  src[0] = nil
  jit.clear_copy_storage()
  [a, b]

GC.enable
jit = RbWireJit.new(3)
round = 0
while round < 8
  families = []
  i = 0
  while i < 48
    families.push(storage_family(jit, round * 48 + i))
    i += 1
  GC.minor
  GC.wait_sweep
  GC.major
  GC.wait_sweep
  i = 0
  while i < 48
    pair = families[i]
    a = pair[0]
    b = pair[1]
    # Two shares per write keeps this test on the sharing path.
    # The eager policy has its own regression test in test_wire.rb.
    c = jit.duplicate_array(a) ## array
    d = jit.duplicate_array(c) ## array
    raise "copied after GC" if (b ## array).raw_ptr() != d.raw_ptr()
    jit.detach_array(a)
    a[0] = nil
    raise "lost storage" if b[0][0] != round * 48 + i || c[511] != round * 48 + i + 1
    raise "lost identity" if wvalue_bits(d[0]) != wvalue_bits(b[0])
    i += 1
  round += 1
GC.major
GC.wait_sweep
<< "PASS 384 shared families across host collections"

# Drop the source and every sibling but one. Cross the nursery boundary
# during allocation and exercise the reverse lookup after cache eviction.
-> surviving_views(jit, n)
  a = Array.new(514, nil)
  b = Array.new(513, nil)
  a.shift()
  b.shift()
  a[0] = [41]
  a[512] = 42
  b[0] = [73]
  b[511] = 74
  out = [nil, nil]
  out.shift()
  jit.append_copies(out, [a, b], n, nil)
  raise "wrong view count" if out.size != 2 * n + 1 || out[0] != nil
  raise "identity" if wvalue_bits(out[1]) == wvalue_bits(out[3])
  raise "start" if (out[1] ## array).raw_ptr() != a.raw_ptr() || (out[2] ## array).raw_ptr() != b.raw_ptr()
  jit.clear_copy_storage()
  other = []
  jit.append_copies(other, [out[1]], 32, nil)
  raise "lost root" if (other[31] ## array).raw_ptr() != a.raw_ptr()
  [other[31], out[out.size - 1]]

live = surviving_views(jit, 2051)
GC.minor
GC.wait_sweep
GC.major
GC.wait_sweep
raise "lost left" if live[0][0][0] != 41 || live[0][512] != 42
raise "lost right" if live[1][0][0] != 73 || live[1][511] != 74
jit.detach_array(live[0])
live[0][0] = 93
raise "detachment" if live[0][0] != 93 || live[1][0][0] != 73
<< "PASS 4134 strided and nested array views across collections"
