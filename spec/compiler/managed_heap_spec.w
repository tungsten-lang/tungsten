# spec: compiled -- exercise the native collector and program startup
# Also run with bin/tungsten compile spec/compiler/managed_heap_spec.w
# -DTUNGSTEN_MANAGED_HEAP --out /tmp/managed and /tmp/managed managed.
-> make_records(i)
  row = [i, i + 1, i + 2, i + 3, i + 4]
  pair = [row, row]
  pair.push(pair)
  pair

-> read_later(pair)
  reader = -> () pair[1][1]
  reader

if argv()[0] == "managed"
  raise "managed startup missing" if !GC.enabled? || !GC.tracking?
  raise "young threshold" if GC.young_threshold != 524288
  raise "old threshold" if GC.old_threshold != 1048576
else
  # The normal spec lane still exercises the same collector policy.
  GC.enable
  GC.young_threshold = 524288
  GC.old_threshold = 1048576

saved = make_records(31)
reader = read_later(make_records(41))
# AST nodes store only an intern ID. Force a heap string, drop the source,
# then look up the table's copy after both generations have been collected.
-> intern_probe(i)
  ccall_nobox("w_ast_intern_node", 22 ## i64, "managed_intern_probe_identifier_" + i.to_s)
identifier = intern_probe(73)
GC.minor
GC.wait_sweep
before = GC.count
i = 0
while i < 50000
  batch = make_records(i)
  raise "stale temporary" if batch[1][2] != i + 2
  i += 1
raise "no automatic collection" if GC.count == before
GC.major
GC.wait_sweep
raise "lost interned name" if ccall_nobox("w_ast_intern_str_of", identifier) != "managed_intern_probe_identifier_73"
raise "unstable intern ID" if intern_probe(73) != identifier
raise "lost compact floor" if GC.old_threshold != 1048576
raise "no sweep" if GC.stat[:swept_bytes] == 0
saved[0][1] = 73
raise "lost alias or cycle" if saved[2][1][1] != 73
raise "lost closure root" if reader.call != 42
<< "PASS managed heap"
