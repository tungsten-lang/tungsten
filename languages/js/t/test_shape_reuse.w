# Inline caches hold the address of a shape, not the shape. A prototype's shapes are freed with
# it, and a later shape can get the same address: a cached slot must not outlive its shape.
use ../js

FAILED = [0]
-> run(mode)
  js_new_realm(nil)
  # Objects of new shapes under a new prototype, with k3 in a slot that depends on n.
  js_run_script("function mk(n) { var P = {}, o = Object.create(P); for (var i = 0; i < 8; i++) { var k = (i * 3 + n) % 8; o\['k' + k] = k } return o }\n" +
    "function read(o) { return o.k3 }\n" +
    "function write(o) { o.k3 = 30; return o.k3 }\n" +
    "function check(n) { var bad = 0; for (var j = 0; j < 12; j++) { var o = mk(n * 5 + j); if (read(o) !== 3) bad++; write(o); if (Object.values(o).sort((a, b) => a - b).join() !== '0,1,2,4,5,6,7,30') bad++ } return bad }", "shape_reuse")
  r = 0
  wrong = 0
  while r < 200
    bad = js_to_string(js_run_script("check(" + r.to_s + ")", "shape_reuse"))
    wrong += bad.to_i
    if r % 4 == 3
      js_gc_collect(nil, "test")
      GC.collect
    r += 1
  if wrong > 0
    FAILED[0] += 1
    << "FAIL " + mode + ": " + wrong.to_s + " of 4800 checks read or wrote the wrong slot"

GC.enable
JS_GC_ON[0] = true
JIT_ENABLED[0] = false
run("tier 0")
JIT_ENABLED[0] = true
run("jit")
<< (FAILED[0] == 0 ? "PASS shape reuse" : "FAILED")
exit(FAILED[0] == 0 ? 0 : 1)
