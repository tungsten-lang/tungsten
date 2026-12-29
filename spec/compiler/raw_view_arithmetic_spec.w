# spec: compiled -- exercise the native raw field representation
+ ArithmeticView
  - data (raw)
    i64 length
    i64 limit
    u64 flags
    i32 delta
    u8 byte
    f64 weight

## allocations: none
## copies: none
fn advance_view(ptr, inc) (i64 i64) i64
  view = ArithmeticView.at(ptr)
  used = view$length
  if used + 8 < view$limit
    updated = used + inc
    view$length = updated
    return updated - used
  0

fn view_high_bit(ptr) (i64) i64
  a = ArithmeticView.at(ptr)
  x = a$flags
  x >> 63

-> read_mixed(ptr, choose) (i64 i64)
  a = ArithmeticView.at(ptr)
  x = a$length
  if choose == 1
    x = "other"
  x

p = raw_calloc(1, 64)
v = ArithmeticView.at(p)
v$limit = 500000000000020
v$length = 500000000000000
v$flags = 0x8000_0000_0000_0001 ## u64
v$weight = ~1.25
v$delta = -42
v$byte = 253
raise "full width" if advance_view(p, 12) != 12
raise "compare" if advance_view(p, 1) != 0
raise "unsigned" if view_high_bit(p) != 1
raise "signed" if v$delta + v$byte != 211
raise "float" if v$weight + ~1.0 != ~2.25
raise "mixed slot" if read_mixed(p, 1) != "other"
raise "boxed return" if read_mixed(p, 0) != 500000000000012
v$length = -42
v$limit = 0
raise "signed comparison" if advance_view(p, 2) != 2 || v$length != -40
raw_free(p)
<< "PASS raw view arithmetic"
