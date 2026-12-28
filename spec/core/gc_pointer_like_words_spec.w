# spec: compiled -- tests the native collector's roots
# The operand of a compiler instruction can be any 64 bits, and the collector
# reads them when it is switched on. These look like pointers to an object, a
# hash and an array in parts of malloc's nano zone that nothing has mapped. On
# macOS 15 malloc_size faulted on them, so every program that keeps such
# instructions crashed in GC.enable. scripts/test-gc-stress.sh runs this spec
# with a malloc_size like that one, because later versions of macOS answer 0.
[4, 5, 6, 0].each ->(tag)
  (1..10).each ->(region)
    word = 105553116266496 + region * 536870912 + 7585792 + tag ## i64
    ccall_nobox("w_wire_packed_1", 4, word)
GC.enable
GC.major
GC.wait_sweep
kept = (1..100).map ->(i) "a string that is long enough to live on the heap " + i.to_s
GC.major
GC.wait_sweep
raise "FAIL lost a string" if kept[99] != "a string that is long enough to live on the heap 100"
<< "PASS pointer-like words"
