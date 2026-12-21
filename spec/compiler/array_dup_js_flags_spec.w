# spec: compiled -- raw WArray header flags shared with the JS runtime
use ../../languages/js/prims
in JS

a = Array.new(512, nil)
a.pop()
a[0] = [42]
b = a.dup()
p = wvalue_bits(b) ## i64
raise "native flags visible" if jsr_aflags(p) != 0
jsr_set_aflags(p, 3)
raise "JS writer still shared" if (raw_load_u8(p & 140737488355312, 0) & 68) == 68
raise "missing JS flags" if jsr_aflags(p) != 3
b[0] = 1
b.push(18)
raise "lost JS flags" if jsr_aflags(p) != 3
raise "aliased input" if a[0][0] != 42
copy = b.dup()
raise "copied JS flags" if jsr_aflags(wvalue_bits(copy) ## i64) != 0
<< "PASS JS array flags"
