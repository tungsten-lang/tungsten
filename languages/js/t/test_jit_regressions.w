# spec: compiled large -- ARM64 JS JIT regressions
# test_jit_regressions.w — Verifies ARM64 JS JIT correctness across real-world
# browser regressions (Google login, CNN, YouTube Polymer/Kevlar):
#   1.  x = obj[k] = val expression result on RT_SET_KEY_PIC_MISS cold stub
#   2.  x = arr[i] = val expression result on RT_SETV cold stub
#   3.  Postfix x++ / x-- on global let and closure bindings
#   4.  Polymorphic method returning this.prop in emit_truthy_branch(R_X10)
#   5.  Class constructor JIT JSR_SLOW fallback preserves JS_NEW_TARGET
#   6.  Closure-captured parameter binding in JIT prologue (JS_GC_ON=0/1)
#   7.  Linked-list append shape comparison (emit_cmp_shape(R_X11))
#   8.  Arrow capturing only `this` (single == this_binding) + constructor shape invalidation across `new Promise(...)`
#   9.  Arrow capturing `this` + locals (`this_binding` written into JS:Env in JIT prologue)
#   10. Nested arrow-inside-arrow capturing `this` + outer local
#   11. Single-capture closure that also allocates its own JS:Env
#   12. Derived class constructor with arrow capturing `this` (TDZ before super)
#   13. String.prototype.indexOf(dynamicSub) after JS_EPOCH bump
#   14. Short subclass methods containing `super.m()` or `?.` not unsafely inlined
#   15. Nested function declaration inside JITted function (infer_types :closure)
#   16. Overridden String.prototype.indexOf after JS_EPOCH bump (l_ep_slow dispatch)
#   17. Sloppy-mode boxed `this` captured by arrow function
#   18. Object overflow @ext slots (>6 properties) in emit_slot_load / emit_slot_store
#   31. Defaulted parameter shadowed by block consts + a 40-operand string `+` chain (apple.com):
#       can_i32? asked twice per `+` node made compiling it exponential (the compile never ended)
#   32. Ten chained global TypedArray lookups by a string key: >8 re-analysis rounds must leave the
#       function in tier 0 (jit_compile_fn_parts returned false, which the caller indexed)
#   33. TypedArray keys that are non-integer Numbers (1.5, NaN, Infinity, 2**32; -0 is index 0)
#       read undefined and ignore writes (the F64 key was truncated to an int32 index)
#   34. Script-level const tables / functions read in hot functions (entry guards on @store)
#   Interrupts: every kind of compiled loop spinning forever stops on js_interrupt_request

use ../js

-> must(cond, msg)
  if !cond
    << "FAIL: [msg]"
    exit(1)

JIT_REGR_JS = <<~JS
  // Sloppy-mode helper for case 17 (boxed primitive `this` captured by arrow)
  function sloppyBoxArrow() {
    return () => typeof this + ":" + this.valueOf();
  }

  // Case 32: global TypedArrays chained through a string key
  const TG0 = new Uint8Array([1, 1, 1, 1]), TG1 = new Uint8Array([1, 1, 1, 1]), TG2 = new Uint8Array([1, 1, 1, 1]), TG3 = new Uint8Array([1, 1, 1, 1]), TG4 = new Uint8Array([1, 1, 1, 1]);
  const TG5 = new Uint8Array([1, 1, 1, 1]), TG6 = new Uint8Array([1, 1, 1, 1]), TG7 = new Uint8Array([1, 1, 1, 1]), TG8 = new Uint8Array([1, 1, 1, 1]), TG9 = new Uint8Array([2, 2, 2, 2]);
  function taChain(k) { return TG9[TG8[TG7[TG6[TG5[TG4[TG3[TG2[TG1[TG0[k]]]]]]]]]]; }
  // Case 33: TypedArrays indexed with non-integer Numbers
  const TF33 = new Int32Array([10, 11, 12, 13]), TW33 = new Uint8Array(4);
  const TK33 = [NaN, Infinity, -0, 4294967296, -0.5, 1, 3, 2.5];
  function taGlobal33(x) { return TF33[x * 0.5]; }
  function taGlobalK33(i) { return TF33[TK33[i] * 1]; }
  function taGlobalW33(i) { TW33[TK33[i] * 1] = 5; }
  // Case 34: script-level const data and a const arrow function
  const CT34 = { base: 5, tab: [1, 2, 3, 4] };
  const addC34 = (a, b) => a + b + CT34.base;
  function useC34(i) { return addC34(CT34.tab[i & 3], i); }

  function runAll() {
    "use strict";
    const results = [];

    // 1. x = obj[k] = val hitting RT_SET_KEY_PIC_MISS cold stub
    function setKeyExpr(o, k, v) {
      let r = (o[k] = v);
      return r === v ? r : "CLOBBERED:" + typeof r;
    }
    const o1 = {};
    let ok1 = 0;
    for (let i = 0; i < 600; i++) {
      const k = "k_" + (i % 120);
      const v = { id: i };
      const got = setKeyExpr(o1, k, v);
      if (got === v && o1[k] === v) ok1++;
    }
    results.push("setKeyExpr:" + ok1);

    // 2. x = arr[i] = val hitting RT_SETV cold stub
    function setArrExpr(a, idx, v) {
      let r = (a[idx] = v);
      return r === v ? 1 : 0;
    }
    const sparse = [];
    sparse[1000] = 1;
    const objAsArr = {};
    let ok2 = 0;
    for (let i = 0; i < 200; i++) {
      const v = { n: i };
      ok2 += setArrExpr(sparse, 500 + i, v);
      ok2 += setArrExpr(objAsArr, i, v);
      ok2 += setArrExpr(sparse, -1, v);
    }
    results.push("setArrExpr:" + ok2);

    // 3. Postfix x++ / x-- on global let & closure variable
    let gLet = 10;
    function postGlobalLet() {
      let a = gLet++;
      let b = gLet--;
      return a * 100 + b;
    }
    let ok3a = 0;
    for (let i = 0; i < 50; i++) {
      if (postGlobalLet() === 1011) ok3a++;
    }
    function makeClosurePost(init) {
      let c = init;
      function step() {
        let a = c++;
        let b = c--;
        return a * 100 + b;
      }
      return step;
    }
    const cStep = makeClosurePost(20);
    let ok3b = 0;
    for (let i = 0; i < 50; i++) {
      if (cStep() === 2021) ok3b++;
    }
    results.push("postFix:" + ok3a + "," + ok3b);

    // 4. Polymorphic method returning this.prop in emit_truthy_branch(R_X10)
    function A(v) { this.v = v; this.a = 1; }
    A.prototype.getV = function() { return this.v; };
    function B(v) { this.b = 2; this.v = v; }
    B.prototype.getV = function() { return this.v; };
    function checkTruthy(o) {
      if (o.getV()) return 1;
      return 0;
    }
    const cases = [
      undefined, null, false, true,
      0, -0, NaN, 1, -1, 3.5, Infinity,
      "", "hi", [], {}, { x: 1 },
      Symbol("s"), 0n, 1n
    ];
    const objs = [];
    for (let i = 0; i < cases.length; i++) {
      objs.push(i % 2 === 0 ? new A(cases[i]) : new B(cases[i]));
    }
    let truthyBits = "";
    for (let round = 0; round < 30; round++) {
      let bits = "";
      for (let i = 0; i < objs.length; i++) {
        bits += checkTruthy(objs[i]);
      }
      truthyBits = bits;
    }
    results.push("polyTruthy:" + truthyBits);

    // 5. Class constructor JIT JSR_SLOW fallback preserves JS_NEW_TARGET
    class UE {
      constructor(v) { this.wrapped = v; }
      toString() { return String(this.wrapped); }
    }
    function wrapUE(v) { return new UE(v); }
    let ok5 = 0;
    for (let i = 0; i < 20; i++) {
      const val = i < 10 ? ("url_" + i) : (i < 15 ? { href: "obj_" + i } : i);
      const u = wrapUE(val);
      if (u instanceof UE && u.wrapped === val) ok5++;
    }
    let threwNoNew = 0;
    for (let i = 0; i < 10; i++) {
      try { UE("bad"); } catch (e) { if (e instanceof TypeError) threwNoNew++; }
    }
    results.push("classCtor:" + ok5 + "," + threwNoNew);

    // 6. Closure-captured parameter in JITted function
    function captureParam(a, b) {
      return function() { return a + ":" + b; };
    }
    let ok6 = 0;
    for (let i = 0; i < 30; i++) {
      const fn = captureParam("p" + i, i * 2);
      if (fn() === "p" + i + ":" + (i * 2)) ok6++;
    }
    results.push("captureParam:" + ok6);

    // 7. Linked-list append with mixed shapes (emit_cmp_shape(R_X11))
    function Node1(id) { this.link = null; this.id = id; }
    Node1.prototype.addTo = function(queue) {
      this.link = null;
      if (queue == null) return this;
      let p = queue;
      while (p.link != null) p = p.link;
      p.link = this;
      return queue;
    };
    function Node2(id) { this.extra = 99; this.link = null; this.id = id; }
    let q = null;
    for (let i = 0; i < 20; i++) { q = new Node1(i).addTo(q); }
    let tail2 = new Node2(999);
    q.link = tail2;
    let extra = new Node1(1000);
    extra.addTo(q);
    results.push("listAppend:" + q.id + "," + q.link.id + "," + q.link.link.id);

    // 8. Arrow capturing ONLY `this` + synchronous Promise executor mutating `this` shape
    class Deferred {
      constructor() {
        this.promise = new Promise((res, rej) => {
          this.resolve = res;
          this.reject = rej;
        });
      }
    }
    let ok8 = 0;
    for (let i = 0; i < 20; i++) {
      const d = new Deferred();
      if (typeof d.resolve === "function" && typeof d.reject === "function") ok8++;
    }
    results.push("arrowSingleThis:" + ok8);

    // 9. Arrow capturing `this` + locals (this_binding in JS:Env)
    class Box {
      constructor(s) { this.state = { status: s }; }
      makeReader(a, b) {
        let x = a ?? 1, y = b ?? 2;
        return () => this.state.status + ":" + x + ":" + y;
      }
    }
    const bx = new Box("OK");
    let ok9 = 0;
    for (let i = 0; i < 20; i++) {
      const r = bx.makeReader(i, i + 1);
      if (r() === "OK:" + i + ":" + (i + 1)) ok9++;
    }
    results.push("arrowEnvThis:" + ok9);

    // 10. Nested arrow inside arrow capturing `this` + outer local
    class Nested {
      constructor(tag) { this.tag = tag; }
      deep(k) {
        let m = k * 3;
        return () => () => this.tag + ":" + m;
      }
    }
    const ns = new Nested("DEEP");
    let ok10 = 0;
    for (let i = 0; i < 20; i++) {
      if (ns.deep(i)()() === "DEEP:" + (i * 3)) ok10++;
    }
    results.push("arrowNestedThis:" + ok10);

    // 11. Single-capture closure that also allocates its own env
    function outerSingle(x) {
      return function mid(y) {
        let z = y + 1;
        return function leaf() { return x + ":" + z; };
      };
    }
    let ok11 = 0;
    for (let i = 0; i < 20; i++) {
      const mid = outerSingle("X" + i);
      const leaf = mid(i * 10);
      if (leaf() === "X" + i + ":" + (i * 10 + 1)) ok11++;
    }
    results.push("singlePlusEnv:" + ok11);

    // 12. Derived class constructor with arrow capturing `this`
    class BaseC { constructor(v) { this.v = v; } }
    class SubC extends BaseC {
      constructor(v) {
        let getT = () => this;
        let tdzOk = false;
        try { getT(); } catch (e) { if (e instanceof ReferenceError) tdzOk = true; }
        super(v);
        this.tdzOk = tdzOk;
        this.selfOk = (getT() === this);
      }
    }
    let ok12 = 0;
    for (let i = 0; i < 15; i++) {
      const s = new SubC(i);
      if (s.v === i && s.tdzOk && s.selfOk) ok12++;
    }
    results.push("derivedArrowThis:" + ok12);

    // 13. String.indexOf(dynamicSub) after JS_EPOCH bump
    const startsWithDot = function(v, W) { return W.indexOf(v + ".") === 0; };
    for (let i = 0; i < 10; i++) startsWithDot("foo", "foo.bar");
    Object.prototype.__jit_epoch_probe = 1;
    delete Object.prototype.__jit_epoch_probe;
    let ok13 = (startsWithDot("foo", "foo.bar") === true && startsWithDot("foo", "baz.bar") === false) ? 1 : 0;
    results.push("indexOfEpoch:" + ok13);

    // 14. Short subclass methods containing `super.m()` or `?.` must not be unsafely inlined
    class SupBase {
      constructor(id) { this.id = id; this.done = 0; }
      run() { this.done += 1; }
      go() { this.run(); }
    }
    class SupSub1 extends SupBase {
      run() { this.sub = true; super.run(); }
    }
    class SupSub2 extends SupBase {
      run() { this.opt = this.missing?.x ?? 7; super.run(); }
    }
    const supList = [];
    for (let i = 0; i < 12; i++) {
      supList.push(i % 3 === 0 ? new SupBase(i) : (i % 3 === 1 ? new SupSub1(i) : new SupSub2(i)));
    }
    for (let round = 0; round < 5; round++) {
      for (let i = 0; i < supList.length; i++) {
        supList[i].go();
      }
    }
    let ok14 = 0;
    for (let i = 0; i < supList.length; i++) {
      if (supList[i].done === 5 && (i % 3 !== 2 || supList[i].opt === 7)) ok14++;
    }
    results.push("superInlineGuard:" + ok14);

    // 15. Nested function declaration inside JITted function (YouTube _.ac / inherit)
    function inherit(sub, sup) {
      function Tmp() {}
      Tmp.prototype = sup.prototype;
      sub.prototype = new Tmp();
      sub.prototype.constructor = sub;
    }
    function PBase() {}
    PBase.prototype.kind = "base";
    let ok15 = 0;
    for (let i = 0; i < 20; i++) {
      function PSub() { this.n = i; }
      inherit(PSub, PBase);
      const inst = new PSub();
      if (inst instanceof PBase && inst.kind === "base" && inst.n === i) ok15++;
    }
    results.push("nestedFuncDecl:" + ok15);

    // 16. Overridden String.prototype.indexOf after JS_EPOCH bump (l_ep_slow dispatch)
    const idxHelper = function(a, b) { return b.indexOf(a + "!"); };
    for (let i = 0; i < 12; i++) idxHelper("hi", "hi!there");
    const origIndexOf = String.prototype.indexOf;
    String.prototype.indexOf = function(needle) { return needle.length * 100 + this.length; };
    let ok16 = 0;
    try {
      if (idxHelper("hi", "hi!there") === 308 && idxHelper("abcd", "x") === 501) ok16 = 1;
    } finally {
      String.prototype.indexOf = origIndexOf;
    }
    if (idxHelper("hi", "hi!there") === 0) ok16++;
    results.push("indexOfOverride:" + ok16);

    // 17. Sloppy-mode boxed `this` captured by arrow
    let ok17 = 0;
    for (let i = 0; i < 20; i++) {
      const fn = sloppyBoxArrow.call(40 + i);
      if (fn() === "object:" + (40 + i)) ok17++;
    }
    results.push("sloppyArrowThis:" + ok17);

    // 18. Overflow @ext slots (>6 properties) in emit_slot_load / emit_slot_store
    function fillWide(o, base) {
      o.p0 = base + 0; o.p1 = base + 1; o.p2 = base + 2; o.p3 = base + 3;
      o.p4 = base + 4; o.p5 = base + 5; o.p6 = base + 6; o.p7 = base + 7;
      o.p8 = base + 8; o.p9 = base + 9;
      return o.p0 + o.p6 + o.p7 + o.p8 + o.p9;
    }
    let ok18 = 0;
    for (let i = 0; i < 30; i++) {
      const w = {};
      if (fillWide(w, i) === 5 * i + 30 && w.p9 === i + 9) ok18++;
    }
    results.push("overflowSlots:" + ok18);

    // 19. Direct eval capturing outer binding must not poison shared JA_EMPTY_HASH
    // for zero-capture functions creating zero-capture arrows (YouTube njS/UP8 bug).
    let outerCapture = 42;
    function hasDirectEval() {
      return eval("outerCapture + 1");
    }
    function zeroCapWithArrow(arr) {
      return arr.map(x => x * 2);
    }
    let ok19 = 0;
    if (hasDirectEval() === 43) {
      const mapped = zeroCapWithArrow([1, 2, 3]);
      if (mapped.join(",") === "2,4,6") ok19 = 1;
    }
    results.push("evalEmptyHash:" + ok19);

    // 20. Non-Array object with custom .push(x) inside JIT-compiled function
    // (Vue runtime template compiler `af(e, t) { t.push("["); ... t.push("]"); }` bug).
    function emitList(ctx, items) {
      ctx.push("[");
      for (let i = 0; i < items.length; i++) {
        if (i > 0) ctx.push(",");
        const ret = ctx.push(items[i]);
        if (typeof ret !== "number") return "bad:" + ret;
      }
      ctx.push("]");
      return ctx.code;
    }
    let ok20 = 0;
    for (let i = 0; i < 20; i++) {
      const ctx = {
        code: "",
        push(s) { this.code += s; return this.code.length; }
      };
      if (emitList(ctx, ["a", "b"]) === "[a,b]") ok20++;
    }
    // Also verify real dense Arrays still grow properly in the same style helper
    function pushArr(a, x) { a.push(x); return a.length; }
    const realArr = [];
    for (let i = 0; i < 20; i++) pushArr(realArr, i);
    if (realArr.length === 20 && realArr[19] === 19) ok20++;
    results.push("customPush:" + ok20);

    // 21. OSR entry unboxing of JT_U32 local variable (Vue scheduler findIdx binary search `r = t + n >>> 1; ... n = r`).
    let tW = [], tK = -1;
    function t4(e) { return e.id == null ? Infinity : e.id; }
    function findIdx(e) {
      let t = tK + 1, n = tW.length;
      for (; t < n; ) {
        let r = t + n >>> 1, i = tW[r], l = t4(i);
        l < e || l === e && 2 & i.flags ? t = r + 1 : n = r;
      }
      return t;
    }
    function tY(e) {
      let t = t4(e), n = tW[tW.length - 1];
      !n || !(2 & e.flags) && t >= t4(n) ? tW.push(e) : tW.splice(findIdx(t), 0, e);
    }
    let ok21 = 0;
    for (let round = 0; round < 30; round++) {
      tW.length = 0; tK = -1;
      tY({id: 10, flags: 0});
      tY({id: 5, flags: 2});
      tY({id: 1, flags: 2});
      tY({id: 7, flags: 0});
      tY({id: 3, flags: 2});
      tY({id: 2, flags: 0});
      tW.splice(1, 1);
      tY({id: 4, flags: 2});
      if (tW.map(x => x.id).join(",") === "1,3,4,5,7,10") ok21++;
    }
    results.push("osrU32:" + ok21);

    // 22. Inline array literals [a,b], [a,b,c], new Array(n), slice in JIT & OSR (w_array_new_inline size bug)
    function mk2(a, b) { return [a, b]; }
    function mk3(a, b, c) { return [a, b, c]; }
    let ok22 = 0;
    for (let i = 0; i < 50; i++) {
      const a2 = mk2(i, i + 1);
      const a3 = mk3(i, i + 1, i + 2);
      const lit2 = [i, i + 10];
      const sl = a3.slice(1);
      if (a2.length === 2 && a2[0] === i && a2[1] === i + 1 &&
          a3.length === 3 && a3[2] === i + 2 &&
          lit2.length === 2 && lit2[1] === i + 10 &&
          sl.length === 2 && sl[0] === i + 1 && sl[1] === i + 2) ok22++;
    }
    results.push("inlineArr:" + ok22);

    // 23. Exact >int32 integer multiply/add in JIT (secp256k1 bn.js k256.imulK 977*w & 64*w overflow)
    function imulKTest(t) {
      t.words[t.length] = 0;
      t.words[t.length + 1] = 0;
      t.length += 2;
      for (var e = 0, r = 0; r < t.length; r++) {
        var w = 0 | t.words[r];
        e += 977 * w;
        t.words[r] = 67108863 & e;
        e = 64 * w + (e / 67108864 | 0);
      }
      if (t.words[t.length - 1] === 0) { t.words.pop(); t.length--; }
      if (t.words[t.length - 1] === 0) { t.words.pop(); t.length--; }
      return t.words.join(",");
    }
    let ok23 = 0;
    for (let i = 0; i < 50; i++) {
      const obj = { words: [67108863, 67108863, 1], length: 3 };
      if (imulKTest(obj) === "67107887,67108799,1953,128") ok23++;
    }
    // Also check direct i32*K overflow deopt in JT_ANY / JT_I32 expression
    function mulOvf(x) { var y = x | 0; return y * 64; }
    let ok23b = 0;
    for (let i = 0; i < 50; i++) {
      if (mulOvf(i < 40 ? i : 67108863) === (i < 40 ? i * 64 : 4294967232)) ok23b++;
    }
    results.push("imulKOvf:" + ok23 + "," + ok23b);

    // 24. Strict-mode `has_tail` JIT + O(1)-stack PTC on deep self & mutual tail recursion
    function tailSum(n, acc) {
      "use strict";
      if (n <= 0) return acc;
      return tailSum(n - 1, acc + 1);
    }
    function tailEven(n) { "use strict"; return n === 0 ? true : tailOdd(n - 1); }
    function tailOdd(n) { "use strict"; return n === 0 ? false : tailEven(n - 1); }
    for (let i = 0; i < 40; i++) { tailSum(2, 0); tailEven(2); }
    const ok24 = (tailSum(20000, 0) === 20000 && tailEven(20000) === true && tailOdd(20001) === true) ? 1 : 0;
    results.push("tailPtc:" + ok24);

    // 25. Sibling eval mutation must stay visible to non-dynamic sibling closure (single_ok? guard)
    function evalSibTest() {
      let v = 10;
      function mut(code) { eval(code); }
      function rd() { return v; }
      let ok = 0;
      for (let i = 0; i < 45; i++) {
        if (i === 40) mut("v = 99");
        if (rd() === (i < 40 ? 10 : 99)) ok++;
      }
      return ok;
    }
    results.push("evalSib:" + evalSibTest());

    // 26. arguments.length-only JIT + edge cases (shadowing, mutation, nested arrow)
    function argLenOnly(a, b) {
      return arguments.length === 0 ? -1 : arguments.length === 1 ? a * 10 : arguments.length * 100 + a + b;
    }
    function argLenMut(a) {
      arguments.length = 77;
      return arguments.length + a;
    }
    function argLenArrow(a) {
      const f = () => arguments.length;
      return f() + a;
    }
    let ok26 = 0;
    for (let i = 0; i < 50; i++) {
      if (argLenOnly() === -1 && argLenOnly(3) === 30 && argLenOnly(1, 2) === 203 && argLenOnly(1, 2, 9, 9) === 403 &&
          argLenMut(5) === 82 && argLenArrow(4) === 5) ok26++;
    }
    results.push("argsLen:" + ok26);

    // 27. Own-slot rotating method call (inline + overflow) & obj["ident"] folding (eBay Akamai Y3D)
    function stA() { this["acc"] += 3; this.step = stB; return false; }
    function stB() { this["acc"] ^= 5; this.step = stC; return false; }
    function stC() { this["n"]--; this.step = this["n"] > 0 ? stA : stD; return false; }
    function stD() { return true; }
    function runOwnMachine(n) {
      const m = { acc: 0, n: n, step: stA };
      while (!m.step()) {}
      const o = { a:1, b:2, c:3, d:4, e:5, f:6, g:7, h:8, acc: 0, n: n, step: stA };
      while (!o.step()) {}
      return m["acc"] === o["acc"] ? m["acc"] : -1;
    }
    let ok27 = 0;
    for (let i = 0; i < 60; i++) {
      if (runOwnMachine(10) === 28) ok27++;
    }
    results.push("ownSlot:" + ok27);

    // 28. Inline constant array literal `.includes(x)` (+0/-0, null, bool, epoch override)
    function incCheck(x) { return [10, 13, 32, 0, null, true].includes(x); }
    let ok28 = 0;
    for (let i = 0; i < 60; i++) {
      if (incCheck(10) === true && incCheck(13) === true && incCheck(32) === true &&
          incCheck(0) === true && incCheck(-0) === true && incCheck(null) === true &&
          incCheck(true) === true && incCheck(false) === false && incCheck(11) === false &&
          incCheck("10") === false && incCheck(undefined) === false) ok28++;
    }
    const origInc = Array.prototype.includes;
    let incPatchOk = 0;
    try {
      const rPatch = incCheck((Array.prototype.includes = function(v) { return v === 999 ? "patched" : false; }, 999));
      if (rPatch === "patched") incPatchOk = 1;
    } finally {
      Array.prototype.includes = origInc;
    }
    results.push("constInc:" + ok28 + "," + incPatchOk);

    // 29. WRope string fast paths (charCodeAt, length, slice, non-ASCII fallback; styled-components ec)
    function ropeHash(seed, s) {
      let h = seed;
      for (let r = s.length; r;) h = (33 * h) ^ s.charCodeAt(--r);
      return h >>> 0;
    }
    function ropeOps(s) {
      return s.length + ":" + s.charCodeAt(0) + ":" + s.charCodeAt(s.length - 1) + ":" + s.slice(2, 5) + ":" + s.slice(1, 11) + ":" + s.indexOf("display") + ":" + (/justify/.test(s) ? 1 : 0);
    }
    let ok29 = 0;
    const basePart = "background-color:rgba(12,34,56,0.5);display:flex;justify-content:center;";
    const flatLong = basePart.repeat(2);
    for (let i = 0; i < 50; i++) {
      const ropeAscii = basePart + "padding:" + i + "px;" + basePart;
      const ropeUni = basePart + "café-" + i + "-" + basePart;
      const h1 = ropeHash(5381, ropeAscii);
      const h2 = ropeHash(5381, ropeAscii);
      const h3 = ropeHash(5381, ropeUni);
      const wantFlat = flatLong.length + ":98:59:ckg:ackground-:36:1";
      const wantRope = ropeAscii.length + ":98:59:ckg:ackground-:36:1";
      if (h1 === h2 && h1 > 0 && h3 > 0 && ropeOps(flatLong) === wantFlat && ropeOps(ropeAscii) === wantRope && ropeUni.charCodeAt(basePart.length + 3) === 233) ok29++;
    }
    results.push("ropeStr:" + ok29);

    // 30. A non-number term in `(a + b) | 0` / `>>> 0` (Map.get miss, hole, out-of-bounds read,
    //     string, fraction, polymorphic method result): ToInt32 of the real sum, never
    //     a + ToInt32(b) in int32 registers
    function mapMissSum(n) { const m = new Map(); let s = 0; for (let i = 0; i < n; i++) { m.set(i * 2, i); s = (s + m.get(i)) | 0; } return s; }
    function holeSub(a, n) { let s = 0; for (let i = 0; i < n; i++) s = (s - a[i]) | 0; return s; }
    function fracMul(n) { let s = 0; for (let i = 0; i < n; i++) s = (s * 3 + (i % 2 ? i : i + 0.5)) | 0; return s; }
    function strAdd(n) { let s = 0; for (let i = 0; i < n; i++) s = (s + (i % 4 ? i : "7")) >>> 0; return s; }
    class P30 { constructor(v) { this.v = v; } m() { return this.v; } }
    class Q30 { constructor(v) { this.w = v; } m() { return this.w; } }
    function polySum(os) { let t = 0; for (let j = 0; j < os.length; j++) t = (t + os[j].m()) | 0; return t; }
    const os30 = [];
    for (let i = 0; i < 40; i++) os30.push(i % 2 ? new P30(i % 9 === 3 ? "7" : i + (i % 5 === 0 ? 0.5 : 0)) : new Q30(i % 7 === 2 ? undefined : i));
    let r30 = [];
    for (let w = 0; w < 200; w++) r30 = [mapMissSum(40), holeSub([1, , 3, 4], 4), holeSub([1, 2, 3], 5), fracMul(30), strAdd(12), polySum(os30)];
    results.push("nonNumI32:" + r30.join(","));

    // 31. defaulted parameter + shadowing block consts + long string `+` chain
    class Mat31 {
      constructor(k) { this.style = { t: "" }; this.m = new Float32Array(6); this.k = k; }
      put(e = this.style) {
        const s = this.m;
        s[0] = 1, s[1] = 0, s[2] = 0, s[3] = 1, s[4] = this.k, s[5] = 3;
        if (s[4] > 1) { const e = s[4] * 2; s[4] = e; }
        e.t = "matrix(" + s[0] + ", " + s[1] + ", " + s[2] + ", " + s[3] + ", " + s[4] + ", " + s[5] + ") " + s[0] + "," + s[1] + "," + s[2] + "," + s[3] + "," + s[4] + "," + s[5] + "," + s[0] + "," + s[1] + "," + s[2] + "," + s[3] + "," + s[4] + "," + s[5] + "," + s[0] + "," + s[1];
        return e.t.length;
      }
    }
    let ok31 = 0, last31 = "";
    for (let i = 0; i < 60; i++) {
      const m = new Mat31(i % 4);
      const st = { t: "" };
      if (m.put(st) === st.t.length && m.put() === m.style.t.length && st.t === m.style.t) ok31++;
      last31 = st.t;
    }
    results.push("shadowDefaultChain:" + ok31 + "," + last31.slice(0, 26));

    // 32. > 8 TypedArray re-analysis rounds
    let sum32 = 0, und32 = 0;
    for (let i = 0; i < 80; i++) {
      const v = taChain(i % 3 === 0 ? "x" : "1");
      if (v === undefined) und32++; else sum32 += v;
    }
    results.push("taRounds:" + sum32 + "," + und32);

    // 33. non-integer Number keys on (hoisted local / global) TypedArrays
    function taLocalI32() { const t = new Int32Array([10, 11, 12, 13]); let s = 0; for (let i = 0; i < 10; i++) s = (s + (t[i * 0.5] | 0)) | 0; return s; }
    function taLocalW() { const t = new Uint8Array(4); for (let i = 0; i < 8; i++) t[i * 0.5] = i; return t.join(""); }
    function taLocalWK() { const t = new Uint8Array(4); for (let i = 0; i < 8; i++) t[TK33[i] * 1] = 9; return t.join(""); }
    const r33 = [];
    for (let n = 0; n < 50; n++) {
      r33[0] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9].map(taGlobal33).map(String).join(",");
      r33[1] = [0, 1, 2, 3, 4, 5, 6, 7].map(taGlobalK33).map(String).join(",");
      r33[2] = taLocalI32();
      r33[3] = taLocalW();
      r33[4] = taLocalWK();
      for (let i = 0; i < 8; i++) taGlobalW33(i);
      r33[5] = TW33.join("");
    }
    results.push("taF64:" + r33.join(";"));

    // 34. script-level consts in hot code
    let s34 = 0;
    for (let i = 0; i < 200; i++) s34 += useC34(i);
    results.push("constGlobals:" + s34);

    return results.join(" | ");
  }
  runAll();
JS

EXPECTED = "setKeyExpr:600 | setArrExpr:600 | postFix:50,50 | polyTruthy:0001000111101111101 | classCtor:20,10 | captureParam:30 | listAppend:0,999,1000 | arrowSingleThis:20 | arrowEnvThis:20 | arrowNestedThis:20 | singlePlusEnv:20 | derivedArrowThis:15 | indexOfEpoch:1 | superInlineGuard:12 | nestedFuncDecl:20 | indexOfOverride:2 | sloppyArrowThis:20 | overflowSlots:30 | evalEmptyHash:1 | customPush:21 | osrU32:30 | inlineArr:50 | imulKOvf:50,50 | tailPtc:1 | evalSib:45 | argsLen:50 | ownSlot:60 | constInc:60,1 | ropeStr:50 | nonNumI32:0,-7,0,1894950600,1587,2767 | shadowDefaultChain:60,matrix(1, 0, 0, 1, 6, 3) 1 | taRounds:106,27 | taF64:10,undefined,11,undefined,12,undefined,13,undefined,undefined,undefined;undefined,undefined,10,undefined,undefined,11,13,undefined;46;0246;9909;5505 | constGlobals:21400"

# 1. Tier 0 baseline
JIT_ENABLED[0] = false
JS_GC_ON[0] = false
js_new_realm(nil)
r_t0 = js_run_script(JIT_REGR_JS, "jit_regr_t0.js")
must(r_t0 == EXPECTED, "Tier 0 mismatch:\n  got =" + r_t0.to_s + "\n  want=" + EXPECTED)

# 2. JIT + JS_GC_ON=false
JIT_ENABLED[0] = true
JS_GC_ON[0] = false
js_new_realm(nil)
r_jit = js_run_script(JIT_REGR_JS, "jit_regr_jit.js")
must(r_jit == EXPECTED, "JIT (GC off) mismatch:\n  got =" + r_jit.to_s + "\n  want=" + EXPECTED)

# 3. JIT + JS_GC_ON=true + Tungsten GC enabled
GC.enable
JS_GC_ON[0] = true
js_new_realm(nil)
r_gc = js_run_script(JIT_REGR_JS, "jit_regr_gc.js")
must(r_gc == EXPECTED, "JIT (GC on) mismatch:\n  got =" + r_gc.to_s + "\n  want=" + EXPECTED)

# A zero-trip edge never initialized the promoted i53 accumulator. The
# regular body, the unrolled remainder and that edge have different exits.
SUM_JS = <<~JS
  let offset = 2;
  function sumTo(n) {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += i;
    return sum + offset;
  }
  for (var j = 0; j < 80; j++) sumTo(100);
  sumTo(0) === 2 && sumTo(-1) === 2 && sumTo(1) === 2 && sumTo(3) === 5 && sumTo(100) === 4952;
JS
must(js_run_script(SUM_JS, "sum.js"), "counted loop skipped accumulator initialization")

# 4. JS_GC_KEEP pruning of dead Promises/NativeFunctions across GC cycles
js_new_realm(nil)
js_gc_force()
k0 = JS_GC_KEEP.size
js_run_script("for (let i = 0; i < 400; i++) { new Promise(r => r(i)); }", "gc_keep_prune.js")
js_gc_force()
k1 = JS_GC_KEEP.size
must(k1 <= k0 + 20, "JS_GC_KEEP leaked dead native functions: before=" + k0.to_s + " after=" + k1.to_s)

# 5. BigInt multi-limb squaring carry==2 regression (P-256 TLS 1.2)
bi_x = (1 << 255) - 19
must(bi_x * bi_x == bi_x * (bi_x + 0), "BigInt squaring carry==2 mismatch")
bi_y = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF
must(bi_y * bi_y == ((1 << 512) - (1 << 257) + 1), "BigInt 4-limb all-ones squaring mismatch")

# 6. AsyncFunction top-level with/switch/for..of return regression (Alpine.js x-data)
r_async_realm = js_new_realm(nil)
ASYNC_WITH_JS = <<~JS
  const AsyncFunction = Object.getPrototypeOf(async function(){}).constructor;
  globalThis.__ar = [];
  const fnWith = new AsyncFunction("scope", "with(scope) { return { open: val, sum: a + b }; }");
  const proxyScope = new Proxy({ val: true, a: 20, b: 22 }, { has: () => true });
  fnWith(proxyScope).then(r => globalThis.__ar.push(r && r.open === true && r.sum === 42 ? "with:ok" : "with:bad:" + String(r)));

  const fnSwitch = new AsyncFunction("x", "switch (x) { case 1: return 101; default: return 202; }");
  fnSwitch(1).then(r => globalThis.__ar.push("sw:" + r));

  const fnForOf = new AsyncFunction("xs", "for (const v of xs) { if (v > 5) return v * 10; }");
  fnForOf([1, 3, 7, 9]).then(r => globalThis.__ar.push("forof:" + r));
JS
r_async_ret = js_run_script(ASYNC_WITH_JS, "async_with_return.js")
r_async_realm.run_jobs
r_async_res = js_run_script("globalThis.__ar.join('|')", "async_with_check.js")
must(r_async_res == "with:ok|sw:101|forof:70", "AsyncFunction with/switch/for..of return mismatch: " + r_async_res.to_s)

# 7. Interrupts: a compiled loop of every kind, spinning forever, stops with TimeoutError soon after
#    js_interrupt_request (the snapshot budget, with_engine_lock_sync): each polls JS_INTERRUPT.
INTR_JS = <<~JS
  function kCounted(n) { let s = 0; const lim = n < 0 ? 2147483647 : n; do { for (let i = 0; i < lim; i++) s = Math.imul(s ^ i, 16777619); } while (n < 0); return s; }
  function kSum(n) { let s = 0; const lim = n < 0 ? 2147483647 : n; do { for (let i = 0; i < lim; i++) s = Math.imul(s + i, 31); } while (n < 0); return s; }
  function kTa(n) { const t = new Int32Array(8).fill(1); let s = 0; const lim = n < 0 ? 2147483647 : n; do { for (let i = 0; i < lim; i++) s = (s + t[i & 7]) | 0; } while (n < 0); return s; }
  function kStep(n) { let s = 0; const lim = n < 0 ? 2147483000 : n, st = 1; do { for (let j = 0; j <= lim; j += st) s = Math.imul(s + j, 31); } while (n < 0); return s; }
  function kWhile(n) { let s = 0; while (n < 0 || s < 10) s++; return s; }
  function kDo(n) { let s = 0; do { s++; } while (n < 0 || s < 10); return s; }
  function kForOfIter(n) { let c = 0; const it = { [Symbol.iterator]() { return { next() { c++; return { done: n >= 0 && c > 10, value: c }; } }; } }; let s = 0; for (const v of it) s = (s + v) | 0; return s; }
  function kForOfArr(n) { const a = [1]; let s = 0; for (const v of a) { s++; if (n < 0 || a.length < 10) a.push(v); } return s; }
  function kSwitch(n) { let s = 0; for (let i = 0; n < 0 || i < 10; i++) { switch (i & 3) { case 0: s++; continue; case 1: s += 2; break; default: s += 3; } } return s; }
  function kTry(n) { let s = 0; for (let i = 0; n < 0 || i < 10; i++) { try { s++; } finally { s ^= 1; } } return s; }
  function kSetForEach(n) { const st = new Set([0]); let c = 0; st.forEach(v => { c++; if (n < 0 || v < 10) { st.delete(v); st.add(v + 1); } }); return c; }
  function kList(n) { const p = { next: null }; p.next = p; let q = p, c = 0; while (q !== null && (n < 0 || c < 10)) { q = q.next; c++; } return c; }
  for (let w = 0; w < 40; w++) { kCounted(10); kSum(10); kTa(10); kStep(10); kWhile(10); kDo(10); kForOfIter(10); kForOfArr(10); kSwitch(10); kTry(10); kSetForEach(10); kList(10); }
  // never warmed: their loops are entered from tier 0 (OSR)
  function osrWhile(n) { let s = 0; while (n < 0 || s < 10) s = (s + 1) | 0; return s; }
  function osrFor(n) { let s = 0; for (let i = 0; n < 0 || i < 10; i++) s = (s + i) | 0; return s; }
JS

-> intr_case(nm)
  Thread.new ->
    sleep(~0.25)
    js_interrupt_request()
  t0 = clock()
  got = ["returned"]
  begin
    js_run_script(nm + "(-1)", "intr_" + nm + ".js")
  rescue e
    got[0] = e.is_a?(JS:TimeoutError) ? "timeout" : ("error " + e.to_s)
  dt = clock() - t0
  js_interrupt_clear()
  must(got[0] == "timeout" && dt < ~1.25, "interrupt: " + nm + " " + got[0] + " after " + dt.to_s + " s")

GC.disable
JIT_ENABLED[0] = true
JS_GC_ON[0] = false
js_new_realm(nil)
js_run_script(INTR_JS, "intr_defs.js")
["kCounted", "kSum", "kTa", "kStep", "kWhile", "kDo", "kForOfIter", "kForOfArr", "kSwitch", "kTry", "kSetForEach", "kList", "osrWhile", "osrFor"].each ->(nm) intr_case(nm)

<< "PASS ALL 34 ARM64 JS JIT, GC, ASYNC, BIGINT & INTERRUPT REGRESSION CASES (Tier-0, JIT, JIT+GC, GC-KEEP, BIGINT, ASYNC, 14 INTERRUPTIBLE LOOP KINDS)!"
