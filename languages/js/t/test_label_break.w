# break to a label in compiled code: out of a block, a switch, a try, and out of loops, whose
# registers must reach the locals first. Each function runs compiled and in tier 0.
use ../js

FAILED = [0]
-> run(src)
  begin
    return js_to_string(js_run_script(src, "labels"))
  rescue ex
    return ex.is_a?(JS:Throw) ? "throw " + js_inspect(ex.value, 1, []) : "raise " + ex.to_s

SRC = [
  "a:{ if (n > 3) { r = 'big'; break a } r = 'small' } return r + n",
  "a:{ for (var i = 0; i < l.length; i++) if (l\[i] == n) { r = i; break a } r = -1 } return r",
  "a:{ for (var i = 0, e = l.length; i < e; i++) { var v = l\[i]; if (v === n) { var q = v * 10; break a } } q = void 0 } return q + ':' + i",
  "var c = 0; a:for (var i = 0; i < 9; i++) for (var j = 0; j < 9; j++) { c += j; if (i * j > n * 4) break a } return c + ' ' + i + ' ' + j",
  "var t = 0; for (var k = 0; k < 5; k++) { a:{ for (var i = 0; i < l.length; i++) { t += l\[i]; if (l\[i] > n) break a } t += 1000 } t += k } return t",
  "var t = 0, i = 0; a:{ while (true) { do { i++; if (i > n + 3) break a; t += i } while (i % 3); t += 100 } } return t + ' ' + i",
  "a:{ switch (n) { case 1: r = 'one'; break a; case 2: r = 'two'; break; default: r = 'other' } r += '!' } return r",
  "var s = ''; a:{ for (var i = 0; i < 4; i++) { switch (i) { case 2: s += 'x'; break a; default: s += i } s += ',' } s += 'end' } return s",
  "var s = ''; a:{ try { for (var i = 0; i < 4; i++) { try { if (i == n) break a; s += i } finally { s += 'f' } } } finally { s += 'g' } s += 'end' } return s",
  "var s = ''; a:{ for (;;) { try { break a } finally { break } } s += 'after' } return s + 'end'",
  "var s = ''; a:{ for (var i = 0; i < 2; i++) { try { for (;;) { break a } } finally { s += i; continue } } s += 'after' } return s",
  "var s = 0; a:{ b:{ if (n == 1) break a; if (n == 2) break b; s += 1 } s += 10 } return s",
  "var s = 0; a:{ for (var i = 0; i < 3; i++) { b:{ for (var j = 0; j < 3; j++) { if (j == n) break b; if (i + j == 3) break a; s += 1 } s += 10 } s += 100 } s += 1000 } return s",
  "var s = 0; a:{ for (var x of l) { for (var y in { p: 1, q: 2 }) { s += x; if (x == n) break a } } s += 1000 } return s",
  "var s = 0; for (var i = 0; i < 5; i++) { a:{ if (i == n) break a; if (i == 3) continue; s += i } s += 10 } return s",
  "a:{ if (n > 2) break a; var y = 7 } return String(y)",
  "a:{ if (n > 2) break a; let z = n * 2; var w = z + 0.5 } return String(w)",
  "var o = { k: 1 }; for (var i = 0; i < 6; i++) { do { o = { z: i, k: i } } while (0); a:{ if (i < n) break a; o = { k: i * 2 } } r = o.k } return r",
  "var o = { k: 1 }, t = 0; for (var i = 0; i < 6; i++) { t += o.k; for (var q in { a: 1 }) o = { z: i, w: q, k: i } } return t",
  "a:b:c:{ if (n == 1) break a; if (n == 2) break b; if (n == 3) break c; return 'none' } return 'left ' + n",
  "do { if (n > 2) break; var y = 5 } while (0); return String(y)"
]

-> outputs(body, id)
  run("function f" + id + "(n, l) { var r; " + body + " } var out = \[]; for (var k = 0; k < 300; k++) out.push(f" + id + "(k % 6, \[1, 2, 3, 4, 5])); out.slice(0, 6).join('|') + '#' + out.every(function (v, i) { return v === out\[i % 6] })")

GC.disable
JS_GC_ON[0] = false
i = 0
while i < SRC.size
  JIT_ENABLED[0] = false
  js_new_realm(nil)
  want = outputs(SRC[i], "a" + i.to_s)
  JIT_ENABLED[0] = true
  js_new_realm(nil)
  got = outputs(SRC[i], "b" + i.to_s)
  if got != want || want.index("#true") == nil
    FAILED[0] += 1
    << "FAIL " + SRC[i] + "\n  compiled " + got + "\n  tier 0   " + want
  if js_run_script("fb" + i.to_s, "labels").code.jit_fp == 0
    FAILED[0] += 1
    << "FAIL not compiled: " + SRC[i] + "  (" + jit_reject_reason(js_run_script("fb" + i.to_s, "labels").code.node).to_s + ")"
  i += 1

raise FAILED[0].to_s + " label cases failed" if FAILED[0] > 0
<< "PASS labels"
