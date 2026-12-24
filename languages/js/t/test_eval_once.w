# Functions made by a direct eval, as in function (s) { return eval(s) }, resolve their names
# once and reach the JIT, though a later eval can still add a variable to the caller's scope.
# When one does, they go back to looking names up.
use ../js

FAILED = [0]
-> check(ok, label)
  if !ok
    FAILED[0] += 1
    << "FAIL " + label

-> eq(mode, src, want)
  got = nil
  begin
    got = js_to_string(js_run_script(src, "eval_once"))
  rescue ex
    got = ex.is_a?(JS:Throw) ? "throw " + js_inspect(ex.value, 1, []) : "raise " + ex.to_s
  check(got == want, mode + ": " + src.slice(0, 150) + " => " + got + ", expected " + want)

# Is the function that global name nm holds resolved once, and compiled?
-> compiled?(mode, nm)
  f = js_run_script(nm, "eval_once")
  check(!f.code.node.dynamic, mode + ": " + nm + " resolves its names once")
  check(f.code.jit_fp != 0, mode + ": " + nm + " is compiled")

-> all(mode)
  js_new_realm(nil)
  eq(mode, "var run = function (s) { return eval(s) }; var g0 = 5; var hot = run('(function () { var k = 3; function inner(a, b) { return a * k + b + g0 } return inner })()'); var t = 0; for (var i = 0; i < 5000; i++) t += hot(i, 1); t", "37522500")
  eq(mode, "var pair = (function (s) { var n = 10, z = 1; return \[eval(s), function () { return n + ':' + z }] })('(function (d) { n += d; return n + z })'); var bump = pair\[0], peek = pair\[1]; var u = 0; for (var i = 0; i < 2000; i++) u = bump(2); u + ' ' + peek()", "4011 4010:1")
  eq(mode, "var many = (function (s) { var a=1,b=2,c=3,d=4,e=5,f=6,g=7,h=8,i=9,j=10; return eval(s) })('(function (x) { j += x; return a+b+c+d+e+f+g+h+i+j })'); var u = 0; for (var i = 0; i < 2000; i++) u = many(1); u", "2055")
  eq(mode, "var made = (function (src) { var one, two, out = \[]; for (var i = 0; i < src.length; i++) out.push(eval(src\[i])); return out })(\['0,one=function(a){return a+1}', '0,two=function(a){return one(a)*2}', '0,function(a){return two(a)+one(a)}']); var sum3 = made\[2]; var t = 0; for (var i = 0; i < 5000; i++) t += sum3(i); t", "37507500")
  eq(mode, "(function (s) { return eval(s) }).call({ v: 7 }, '(() => this.v)')()", "7")
  eq(mode, "(function (s) { return eval(s) })('(() => arguments.length)', 1, 2)()", "3")
  eq(mode, "var mk = function (s, q) { return eval(s) }; var f1 = mk('(function () { return q })', 1), f2 = mk('(function () { return q })', 2); var w = 0; for (var i = 0; i < 1000; i++) w += f1() * 10 + f2(); w", "12000")
  eq(mode, "(function (s) { var f = eval(s); var r; try { f(); r = 'no error' } catch (e) { r = e.name } let late = 4; return r + f() })('(function () { return late })')", "ReferenceError4")
  eq(mode, "(function (s) { let c = 1; const d = 2; var f = eval(s); var t = 0; for (var i = 0; i < 1000; i++) t = f(); return t })('(function () { c += d; return c })')", "2001")
  eq(mode, "(function (s) { const d = 2; var f = eval(s); try { f() } catch (e) { return e.name } return 'no error' })('(function () { d = 3 })')", "TypeError")
  eq(mode, "var shadow = 'global'; (function () { var f = eval('(function () { return shadow })'); var a = f(); eval('var shadow = \"local\"'); return a + ' ' + f() })()", "global local")
  eq(mode, "(function () { var fs = \[], r = \[]; for (var i = 0; i < 2; i++) { fs.push(eval(i ? 'var shadow = \"local\"; 0' : '(function () { return shadow })')); r.push(fs\[0]()) } return r.join() })()", "global,local")
  eq(mode, "(function (s) { return eval(s) })('var shadow = \"mine\"; (function () { return shadow })')()", "mine")
  eq(mode, "(function (s) { return eval(s) })('function shadow() { return 1 } (function () { return typeof shadow })')()", "function")
  eq(mode, "(function (s) { return eval(s) })('var f = function () { return shadow }; eval(\"var shadow = 8\"); f()')", "8")
  eq(mode, "(function (s) { return eval(s) })('var a = (function () { return shadow }); \[a(), eval(\"var shadow = 8\"), a()].join()')", "global,,8")
  eq(mode, "(function () { function g(s) { return eval(s) } var f = g('(function () { return shadow })'); var a = f(); eval('var shadow = \"outer\"'); return a + ' ' + f() })()", "global outer")
  eq(mode, "(function (s) { with ({ shadow: 'with' }) { return eval(s) } })('(function () { return shadow })')()", "with")
  eq(mode, "(function (s, p = eval('var shadow = \"param\"')) { return eval(s) })('(function () { return shadow })')()", "param")
  eq(mode, "(function (s) { var f = (() => eval(s))(); eval('var shadow = \"later\"'); return f() })('(function () { return shadow })')", "later")
  eq(mode, "(function () { var f, r = \[]; function* g() { f = eval(yield 1); yield f(); eval('var shadow = \"gen\"'); yield f() } var it = g(); it.next(); r.push(it.next('(function () { return shadow })').value, it.next().value); return r.join() })()", "global,gen")
  eq(mode, "var num = 1; (function () { var f = eval('(function () { return num })'); var t = 0; for (var i = 0; i < 3000; i++) t += f(); eval('var num = 2'); for (var i = 0; i < 3000; i++) t += f(); return t })()", "9000")
  eq(mode, "var hf = null; function viaGlobal(n) { var t = 0; for (var i = 0; i < n; i++) t += hf(i); return t } (function () { hf = eval('(function (x) { return x * 0 + num })'); for (var k = 0; k < 60; k++) viaGlobal(100); var a = viaGlobal(100); eval('var num = 5'); return a + ' ' + viaGlobal(100) })()", "100 500")
  eq(mode, "(function () { var o = { m: eval('(function (x) { return x * 0 + num })') }; function call(q) { return q.m(1) } var t = 0; for (var i = 0; i < 3000; i++) t += call(o); eval('var num = 3'); for (var i = 0; i < 1000; i++) t += call(o); return t })()", "6000")
  eq(mode, "(function () { var f = eval('(function (n) { var t = 0; for (var i = 0; i < n; i++) t += num; return t })'); var a = f(20000); eval('var num = 4'); return a + ' ' + f(20000) })()", "20000 80000")
  eq(mode, "(function () { var f = eval('(function (x) { return x + num })'), l = \[1, 2, 3, 4], a; for (var i = 0; i < 1000; i++) a = l.map(f).join(); eval('var num = 10'); return a + ' ' + l.map(f).join() })()", "2,3,4,5 11,12,13,14")
  eq(mode, "(function () { var mk = eval('(function (k) { return function (x) { return x * k + num } })'), g = mk(2), t = 0; for (var i = 0; i < 3000; i++) { t += g(1); mk(i) } eval('var num = 100'); return t + ' ' + g(1) + ' ' + mk(3)(1) })()", "9000 102 103")
  eq(mode, "(function () { var P = eval('(function (x) { this.v = x + num })'), t = 0; for (var i = 0; i < 3000; i++) t += new P(1).v; eval('var num = 9'); return t + ' ' + new P(1).v })()", "6000 10")
  eq(mode, "(function () { var P = eval('(class { constructor(x) { this.v = x } get w() { return this.v + num } static s() { return num } })'), p = new P(1), t = 0; for (var i = 0; i < 3000; i++) t += p.w + P.s(); eval('var num = 9'); return t + ' ' + p.w + ' ' + P.s() })()", "9000 10 9")
  eq(mode, "(function () { var f = eval('(function () { return typeof later })'), a; for (var i = 0; i < 3000; i++) a = f(); eval('function later() {}'); return a + ' ' + f() })()", "undefined function")
  eq(mode, "(function () { var f = eval('(function (v) { setme = v; return setme })'); for (var i = 0; i < 3000; i++) f(1); eval('var setme = 0'); f(7); return setme + ' ' + globalThis.setme })()", "7 1")
  eq(mode, "(function () { var f = eval('(function () { return helper() })'); globalThis.helper = function () { return 'g' }; var a; for (var i = 0; i < 3000; i++) a = f(); eval('var helper = function () { return \"l\" }'); return a + f() })()", "gl")
  eq(mode, "(function () { var f = eval('(function () { const c = 7; return \[1, 2].map(x => x * c + num).join() })'), a; for (var i = 0; i < 2000; i++) a = f(); eval('var num = 50'); return a + ' ' + f() })()", "8,15 57,64")
  eq(mode, "function act(s, extra) { var f = eval(s); for (var i = 0; i < 500; i++) f(); if (extra) eval(extra); return f } var p1 = act('(function () { return num })'), p2 = act('(function () { return num })', 'var num = 6'); p1() + ' ' + p2() + ' ' + p1()", "1 6 1")
  eq(mode, "(function () { eval('var q1 = 1'); return eval('\"use strict\"; q1') + eval('\"use strict\"; (function () { return q1 })()') })()", "2")
  eq(mode, "(function () { var f = eval('\"use strict\"; (function () { return num })'), a; for (var i = 0; i < 2000; i++) a = f(); eval('var num = 21'); return a + ' ' + f() })()", "1 21")
  ["hot", "bump", "many", "sum3", "f1"].each ->(nm) compiled?(mode, nm)

GC.disable
JS_GC_ON[0] = false
JIT_ENABLED[0] = true
all("jit")
JS_GC_ON[0] = true
all("jit+gc")

raise FAILED[0].to_s + " eval cases failed" if FAILED[0] > 0
<< "PASS eval once"
