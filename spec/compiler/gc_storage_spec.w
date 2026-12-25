# spec: compiled -- native GC index, allocation domains and sweep counters
# Exercise both policies. Run the binary again with TUNGSTEN_GC_MAPPED=1.
# Compare logical index size separately from mapped allocator reservations.
-> check_storage(s,mapped)
  raise "wrong allocator" if s[:mapped_allocator]!=mapped
  entries = s[:radix_entries]
  dirs = s[:radix_directories]
  leaves = s[:radix_leaves]
  raise "radix occupancy" if dirs>leaves || leaves>entries
  raise "orphan table" if (entries==0)!=(leaves==0) || (leaves==0)!=(dirs==0)
  root = entries==0 ? 0 : 131072
  raise "radix bytes" if s[:radix_bytes]!=root+dirs*131080+leaves*73736
  if !mapped
    raise "unexpected mappings" if s[:mapped_bytes]!=0 || s[:mapped_allocations]!=0
    return true
  blocks = s[:mapped_blocks]
  reserved = s[:mapped_bytes]
  payload = s[:mapped_payload_bytes]
  mappings = s[:mapped_allocations]-s[:mapped_releases]
  raise "unowned slab" if mappings<0 || mappings>blocks
  raise "slab count" if reserved<65536*mappings || reserved % 65536!=0
  raise "peak" if s[:mapped_peak_bytes]<reserved
  raise "reservation" if reserved<payload || reserved>payload+65615*blocks
  true

-> make_graph(n)
  a = []
  i = 0
  while i<n
    a.push([i,i+1,i+2])
    i += 1
  a

-> check_graph(a,n)
  raise "wrong graph" if a.size!=n
  i = 0
  while i<n
    raise "lost child" if a[i][2]!=i+2
    i += 1
  true

-> churn(n)
  a = make_graph(n)
  check_graph(a,n)
  GC.minor
  GC.wait_sweep
  check_graph(a,n)
  # Young children of promoted arrays must survive the next minor.
  a[0].push([77,88])
  GC.minor
  GC.wait_sweep
  raise "remembered" if a[0][3][1]!=88
  snapshot = GC.stat
  # Drop child references even if a stale stack word conservatively
  # retains the now-empty parent until the next call.
  a.clear()
  snapshot

# The first block-return frame predates tracking. Its release must still
# use the original allocator, even after allocating a managed capture.
-> inside_block(xs,mode)
  xs.each -> (value)
    GC.enable if mode==1
    raise "unwind" if mode==2
    if mode!=0
      read = -> () value[1]
      return read
  nil

# Exercise late adoption, inline-to-external growth, resizing and
# duplication on both sides of the allocator transition.
pre = make_graph(400)
late = inside_block(pre,1)
mapped = env("TUNGSTEN_GC_MAPPED")=="1"
a = make_graph(1024)
captured = inside_block(a,3)
raise "normal return" if inside_block(a,0)!=nil
unwound = false
begin
  inside_block(a,2)
rescue
  unwound = true
raise "missing exception" if !unwound
b = a.dup()
b[0] = [42]
pre.push([400,401,402])
view = a.slice(2,10)
i = 0
while i<9000
  a.push([i+1024,i+1025,i+1026])
  i += 1
GC.major
GC.wait_sweep
check_graph(pre,401)
check_graph(a,10024)
raise "view lost" if view[0][0]!=2
raise "dup aliased" if b.size!=1024 || b[0][0]!=42 || b[1000][2]!=1002
before = GC.stat
check_storage(before,mapped)
full = churn(40000)
check_storage(full,mapped)
GC.major
GC.wait_sweep
after = GC.stat
check_storage(after,mapped)
raise "no index releases" if after[:radix_entries]>=full[:radix_entries]
if mapped
  raise "no mapped data" if full[:mapped_blocks]<40000
  raise "no slab release" if after[:mapped_releases]<=full[:mapped_releases]
check_graph(a,10024)
check_graph(pre,401)
raise "lost captures" if late.call!=1 || captured.call!=1
<< "PASS GC storage"
