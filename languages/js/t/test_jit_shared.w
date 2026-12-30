# spec: compiled large -- in-process ARM64 JIT, like Blade tracks before loading JS
GC.enable
use ../js

JS_GC_ON[0] = true
raise "test needs native tracking from boot" if !JS_NATIVE_HEAP

-> require_result(ok, label)
  raise "FAIL " + label if !ok
  nil

-> collect_both
  js_gc_force()
  GC.minor
  GC.wait_sweep
  GC.collect
  GC.wait_sweep
  nil

-> close_page(r)
  js_gc_remove_realm(r)
  collect_both()
  require_result(!JS_GC_REALM_SET.has_key?(r), "closed realm")
  nil

PAGE_SOURCE = <<~JS
  var amount = seed, obj = {x:seed}, stored;
  function read(){return amount}
  function add(v){return v + amount}
  function field(o){return o.x}
  function make(base){return function(v){return base+v}}
  var plus = make(seed);
  class Entry { constructor(x){this.x=x;this.label="a long string"} }
  var C = Entry;
  for(var i=0;i<70;i++){
    stored = new Entry(obj);
    if(read()!==seed || add(3)!==seed+3 || field(obj)!==seed || plus(2)!==seed+2)
      throw new Error("wrong binding");
  }
JS

-> page(seed, partition, src)
  r = js_new_realm(nil)
  r.jit_cache_partition = partition
  js_run_script("var seed=" + seed.to_s)
  js_run_script(src, "same-url.js")
  r

-> entry(name)
  js_gget(js_gcell(name)).code

-> bindings(code)
  code.jit_feedback == nil ? nil : code.jit_feedback.bindings

-> verify_page(seed)
  collect_both()
  require_result(js_run_script("stored.x===obj && stored.label==='a long string' && stored!==new Entry(obj) && stored instanceof Entry"), "fresh constructor")
  require_result(js_run_script("read()===seed && add(3)===seed+3 && field(obj)===seed && plus(2)===seed+2 && make(9)(1)===10"), "fresh globals and closures")
  require_result(wk_same?(js_run_script("make(9)").code, entry("plus")), "new closure keeps its original Code")
  require_result(js_run_script("amount++; read()===seed+1 && add(1)===seed+2"), "updated global cell")
  require_result(js_run_script("add('a')==='a'+amount && Number.isNaN(add()) && Number.isNaN(add(NaN))"), "number guard")
  require_result(js_run_script("field({y:4,x:9})===9 && field({get x(){return 8}})===8 && field(Object.create({x:7}))===7"), "shape guard")
  require_result(js_run_script("field(new Proxy(obj,{get(){return 41}}))===41 && field(3)===undefined && field('text')===undefined"), "non-plain receiver")
  require_result(js_run_script("var fresh={x:seed}; delete fresh.x; field(fresh)===undefined"), "deleted property")
  require_result(js_run_script("plus(0)") == seed.to_f, "captured value")
  nil

if !jit_mem_ready?() || !JIT_ENABLED[0]
  << "SKIP shared native code unavailable"
  exit(0)

a = page(10, "profile/a", PAGE_SOURCE)
verify_page(10)
fps = []
names = ["read", "add", "field", "plus", "C"]
names.each ->(nm)
  c = entry(nm)
  require_result(c.jit_fp != 0 && bindings(c) != nil && c.jit_fast_fp == 0, "native leaf " + nm)
  require_result(wk_same?(wvalue_from_bits(jsr_ivar(jsr_ivar(wvalue_bits(c) ## i64, JIT_FEEDBACK_IVAR), 0)), bindings(c)), "binding ABI")
  fps.push(c.jit_fp)
# The old realm is gone before the second script is even parsed.
close_page(a)
a = nil
hits = JIT_SHARED_STATS[1]
b = page(37, "profile/a", PAGE_SOURCE)
verify_page(37)
require_result(js_run_script("Object.defineProperty(this,'amount',{writable:false});read()===38 && add(1)===39"), "global lost its fast cell")
require_result(js_run_script("for(let k=0;k<20;k++){Object.prototype.unrelated=k;delete Object.prototype.unrelated;if(new Entry(k).x!==k)throw 1}true"), "unrelated prototype changes")
require_result(JIT_SHARED_STATS[1] == hits + names.size, "cross-navigation hits")
i = 0
while i < names.size
  require_result(entry(names[i]).jit_fp == fps[i], "same instructions " + names[i])
  i += 1
require_result(js_run_script("var calls=0;Object.defineProperty(Entry.prototype,'x',{set(v){calls++;this.saved=v}});var e=new Entry(obj);e.saved===obj && calls===1 && !e.hasOwnProperty('x')"), "prototype changed before stores")
require_result(js_run_script("Object.defineProperty(Entry.prototype,'label',{value:1});try{new Entry(obj);false}catch(e){e instanceof TypeError && calls===2}"), "throw without replaying a setter")
# Miss enough times to trigger private recompilation. Never patch the shared entry.
js_run_script("for(var j=0;j<40;j++)add('b')")
require_result(entry("add").jit_fp != fps[1], "recompiled privately")
c = page(52, "profile/a", PAGE_SOURCE)
verify_page(52)
require_result(entry("add").jit_fp == fps[1], "old entry unpatched")
close_page(b)
close_page(c)

hits = JIT_SHARED_STATS[1]
changed = PAGE_SOURCE.replace("v + amount", "amount + v")
d = page(13, "profile/a", changed)
require_result(JIT_SHARED_STATS[1] == hits && entry("add").jit_fp != fps[1], "changed source at same URL")
close_page(d)
e = page(14, "profile/b", PAGE_SOURCE)
require_result(JIT_SHARED_STATS[1] == hits && entry("add").jit_fp != fps[1], "partition")
close_page(e)
f = page(15, nil, PAGE_SOURCE)
require_result(JIT_SHARED_STATS[1] == hits && bindings(entry("add")) == nil, "unpartitioned")
close_page(f)
JS_NON_SAFARI_FEATURES[0] = true
g = page(16, "profile/a", PAGE_SOURCE)
require_result(JIT_SHARED_STATS[1] == hits && entry("add").jit_fp != fps[1], "language features")
close_page(g)
JS_NON_SAFARI_FEATURES[0] = false

# Re-parsing the same text in one realm creates new Code. A second
# closure from the original function instead uses the original Code.
r = js_new_realm(nil)
r.jit_cache_partition = "profile/a"
src = "function get(v){return v.x}for(var i=0;i<50;i++)get(input)"
js_run_script("var input={x:1}")
js_run_script(src)
first = entry("get")
require_result(bindings(first) != nil, "first link")
js_run_script(src)
require_result(!wk_same?(first, entry("get")) && first.jit_fp == entry("get").jit_fp, "same realm new Code")
js_run_script("input={y:2,x:9}")
js_run_script(src)
require_result(first.jit_fp != entry("get").jit_fp && js_run_script("get(input)") == ~9.0, "different inline offset")
require_result(js_run_script("eval('function ev(x){return x+1}');for(var i=0;i<80;i++)ev(i);ev(1)===2"), "eval")
require_result(bindings(entry("ev")) == nil, "no eval sharing")
js_run_script("var answer;async function af(x){return await Promise.resolve(x+1)}for(var j=0;j<70;j++)af(j);af(31).then(v=>answer=v)")
r.run_jobs
require_result(js_run_script("answer===32"), "synthetic async helper")
require_result(js_run_script("let count=0; class F{constructor(a){this.x=a}}Object.defineProperty(F.prototype,'x',{set(v){count+=v}});for(var j=0;j<60;j++)new F(1);count===60"), "pre-existing setter")
# Eviction must leave previously linked functions executable.
old_get = entry("get").jit_fp
i = 0
while i < 5
  js_run_script("function leaf[i](x){return x+[i]}for(var k=0;k<64;k++)leaf[i](k)")
  require_result(bindings(entry("leaf" + i.to_s)) != nil, "linked extra script")
  i += 1
collect_both()
require_result(JIT_SHARED_SCRIPTS.size == 4, "bounded scripts")
require_result(js_run_script("get(input)") == ~9.0, "call after eviction")
js_run_script(src)
require_result(entry("get").jit_fp != old_get, "evicted entry emitted again")
close_page(r)
# A local is a constant here only if its one assignment dominates the
# return and the initializer has no effects. Reusing code must not reuse
# a previous caller's argument, DOM-like accessor or closure value.
FOLD_SOURCE = <<~JS
  function folded(a,b){let n=0.1;return n+0.2}
  function literal(){return 1+1}
  function chosen(){return false ? fail() : 17}
  function future(a){let x=seed;return a ? x : fail()}
  function observed(o){let x=o.value;return 4}
  function captured(){let x=seed;function update(){x++}update();return x}
  function zero(n,o){let total=0;for(let i=0;i<n;i++)total+=o.value;return total}
  function fail(){throw new Error("still reachable")}
  var touches=0, accessor={get value(){touches++;return 3}};
  for(var k=0;k<70;k++){
    folded();literal();chosen();future(true);observed(accessor);captured();zero(0,accessor);
  }
JS

-> fold_page(n)
  r = page(n, "profile/fold", FOLD_SOURCE)
  require_result(js_run_script("folded()===0.1+0.2 && folded.length===2 && folded.toString().includes('let n=0.1') && chosen()===17 && literal()===2"), "folded numbers and source")
  require_result(js_run_script("touches===70 && zero(0,accessor)===0 && touches===70 && zero(2,accessor)===6 && touches===72"), "getter effects and zero-trip loop")
  require_result(js_run_script("future(true)===seed && captured()===seed+1 && (++seed,future(true)===seed)"), "mutable cell and captured write")
  require_result(js_run_script("try{future(false);false}catch(e){e.message==='still reachable'}"), "uncalled branch")
  require_result(js_run_script("try{folded(++touches,fail());false}catch(e){touches===73 && e.message==='still reachable'}"), "unused arguments still run")
  require_result(js_run_script("try{observed({get value(){throw 1}});false}catch(e){e===1}"), "throwing initializer")
  require_result(js_run_script("try{(function(){'use strict';let n=n;return n})()}catch(e){e instanceof ReferenceError}"), "lexical TDZ")
  require_result(js_run_script("(function(){var x=2;eval('x=9');return x})()===9"), "direct eval writes")
  result = [entry("folded").jit_fp, entry("literal").jit_fp, entry("chosen").jit_fp]
  require_result(result[0] != 0 && result[1] != 0 && result[2] != 0 && entry("folded").jit_feedback == nil, "no bindings needed")
  close_page(r)
  result

fold1 = fold_page(5)
fold2 = fold_page(55)
require_result(fold1[0] == fold2[0] && fold1[1] == fold2[1] && fold1[2] == fold2[2], "shared folded code")
require_result(JS_GC_HEAP.size == 0, "empty JS heap after teardown")
require_result(JS_GC_REALMS.size == 0, "no retained realms")
<< "PASS shared JIT"
