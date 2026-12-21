# spec: compiled -- exercises the side exit in versioned boxed write loops
+ SnapshotOnAdd
  ro :saved, :calls
  -> new(items)
    @items = items
    @calls = 0
  -> +(n)
    @calls += 1
    @saved = @items.dup()
    40 + n

-> add_to_elements(items)
  a = items ## array
  i = 0 ## i64
  while i < a.size
    a[i] = a[i] + 1
    i += 1

-> write_offsets(items, offset)
  a = items ## array
  i = 0 ## i64
  while i < a.size
    a[i] = i + offset
    i += 1

a = Array.new(512, 7) ## array
observer = SnapshotOnAdd.new(a)
a[315] = observer
add_to_elements(a)
raise "repeated callback" if observer.calls != 1
raise "replayed prefix" if observer.saved[314] != 8 || a[314] != 8
raise "missed side exit" if wvalue_bits(observer.saved[315]) != wvalue_bits(observer) || a[315] != 41
raise "lost suffix" if observer.saved[316] != 7 || a[316] != 8
snapshot = a.dup()
write_offsets(a, 11)
raise "shared destination" if snapshot[315] != 41 || a[315] != 326
write_offsets(a, 5)
raise "wrong integer" if a[0] != 5 || a[511] != 516
write_offsets(a, ~1.5)
raise "float fallback" if a[0] != ~1.5 || a[511] != ~512.5
<< "PASS boxed write guards"
