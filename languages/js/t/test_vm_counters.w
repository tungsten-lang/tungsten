# The register VM reads a body's loop counters through their address. A collection during the
# loop must not free them: the next array of that size would then share their memory.
use ../js

GC.enable
JS_GC_ON[0] = true
JIT_ENABLED[0] = false
js_new_realm(nil)
-> collect_now
  GC.collect
  nil
r = js_realm()
r.global.put_own("collect", r.native("collect", 0, ->(this, args, nt) collect_now()))

FAILED = [0]
-> eq(src, want)
  got = nil
  begin
    got = js_to_string(js_run_script(src, "vm_counters"))
  rescue ex
    got = ex.is_a?(JS:Throw) ? "throw " + js_inspect(ex.value, 1, []) : "raise " + ex.to_s
  if got != want
    FAILED[0] += 1
    << "FAIL " + src.slice(0, 120) + " => " + got.slice(0, 200) + ", expected " + want

# fresh(n): n functions compiled now, each needing arrays the size of three loops' counters
js_run_script("var made = \[]; function fresh(n) { var s = 0; for (var i = 0; i < n; i++) { var f = new Function('a', 'b', 'return a + b + ' + i); f(1, 2); s += f(1, 2) - 3 - i; made.push(f) } return s }", "vm_counters")
js_run_script("function again() { var s = 0; for (var i = 0; i < made.length; i++) s += made\[i](1, 2) - 3 - i % 40; return s }", "vm_counters")
eq("function forof() { var t = 0; for (var a of \[1, 2, 3]) for (var b of \[1, 2, 3]) for (var c of \[1, 2, 3]) { collect(); t += fresh(40) + a * b * c } return t } forof() + ' ' + forof() + ' ' + again()", "216 216 0")
eq("made = \[]; function counted() { var t = 0; for (var a = 0; a < 3; a++) for (var b = 0; b < 3; b++) for (var c = 0; c < 3; c++) { collect(); t += fresh(40) + 1 } return t } counted() + ' ' + counted() + ' ' + again()", "27 27 0")
eq("made = \[]; function thrown() { var t = 0; for (var a of \[1, 2, 3]) { try { for (var b of \[1, 2]) for (var c of \[1, 2]) { collect(); t += fresh(40) + 1; if (c == 2) throw 1 } } catch (e) { collect(); t += fresh(40) } } return t } thrown() + ' ' + thrown() + ' ' + again()", "6 6 0")
# the elements live on only in the sort's own list
eq("function sorted(n) { var a = \[]; for (var i = 0; i < n; i++) a.push('item ' + (i * 37 % n + 1000)); a.sort(function (x, y) { if (a.length) a.length = 0; collect(); fresh(3); return x < y ? -1 : x > y ? 1 : 0 }); return a.length } made = \[]; sorted(90) + ' ' + sorted(90)", "90 90")
raise FAILED[0].to_s + " cases failed" if FAILED[0] > 0
<< "PASS vm counters"
