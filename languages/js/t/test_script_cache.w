# spec: compiled large -- images require native tracking from boot
GC.enable
use ../js
JS_GC_ON[0] = true

-> check_image(ok, label)
  raise "FAIL " + label if !ok
  nil

-> collect_images
  js_gc_force()
  GC.minor
  GC.wait_sweep
  GC.collect
  GC.wait_sweep
  nil

CACHE = JsScriptCache.new("profile/site/frame", 1)
SOURCE = <<~JS
  let amount = seed;
  var obj = seed === 2 ? {x:seed} : {pad:3,x:seed};
  var rx=/a/g, fresh = {}, seen = 0;
  function tag(s){return s}
  function template(){return tag`literal`}
  function field(o){return o.x}
  function read(){return amount}
  function inherited(){return fresh.custom}
  function make(n){return function(){return ++n}}
  function inc(){return ++amount}
  function loop(n){var sum=0;for(var i=0;i<n;i++)sum+=i;return sum+amount}
  function method(o){return o.get()}
  function big(){return 987654321987654321n}
  function choose(n){switch(n){case 1:case 2:case 3:case 4:return amount;default:return 0}}
  function build(){class C{#v=amount;get(){return this.#v}}return new C()}
  async function later(v){return await Promise.resolve(v+1)}
  var count=make(seed), value=build(), literal=template();
  for(var i=0;i<80;i++){
    if(field(obj)!==seed || method(value)!==seed || inherited()!==seed+4 ||
       read()!==seed || choose(3)!==seed || loop(100)!==4950+seed) throw Error('warm');
  }
  later(seed).then(function(v){seen=v});
JS

-> fresh_image_realm(seed, partition = "profile/site/frame")
  r = js_new_realm(nil)
  r.jit_cache_partition = partition
  decl = seed == 11 ? "let " : "var "
  js_run_script(decl + "seed=" + seed.to_s + ";Object.prototype.custom=seed+4")
  r.script_cache = CACHE
  r

-> run_image(r, plan = nil)
  js_run_script(SOURCE, "player", plan)
  r.run_jobs
  check_image(js_run_script("seen===seed+1 && amount===seed && count()===seed+1 && literal===template() && rx.lastIndex===0 && rx.test('a') && big()===987654321987654321n"), "new page state")
  check_image(js_run_script("field({get x(){return seed+7}})===seed+7"), "getter")
  check_image(js_run_script("field(Object.create({x:9}))===9"), "inherited field")
  check_image(js_run_script("loop(0)===amount"), "zero-trip")
  check_image(js_run_script("choose(5)===0"), "switch")
  check_image(js_run_script("read.toString()") == "function read(){return amount}", "source reflection")
  check_image(js_run_script("inc()===seed+1 && read()===seed+1 && method(value)===seed && build().get()===seed+1"), "private fields and lexical cells")
  check_image(js_run_script("Object.prototype.custom=seed+8;inherited()===seed+8"), "prototype changes")
  js_run_script("read")

check_image(JS_NATIVE_HEAP && wk_can_prepare_classic?(), "native boot")
a = fresh_image_realm(2)
fa = run_image(a)
check_image(CACHE.published == 1 && CACHE.hits == 0 && a.script_link != nil, "cold publish")
lit = js_run_script("literal")
obj = js_run_script("obj")
collect_images()
b = fresh_image_realm(11)
check_image(wk_cached_classic?(b, SOURCE, "player"), "skip worker on hit")
edited = SOURCE.replace("return amount", "return seed  ")
check_image(edited.size == SOURCE.size && edited != SOURCE && !wk_cached_classic?(b, edited, "player"), "same length edit")
check_image(!wk_cached_classic?(b, SOURCE + " ", "player") && !wk_cached_classic?(b, SOURCE, "other"), "source and location")
JS_SCRIPT_AT[0] = 1
check_image(!wk_cached_classic?(b, SOURCE, "player"), "line offset")
JS_SCRIPT_AT[0] = 0
JS_NON_SAFARI_FEATURES[0] = true
check_image(!wk_cached_classic?(b, SOURCE, "player"), "language mode")
JS_NON_SAFARI_FEATURES[0] = false
WK_LAZY_BODIES[0] = true
check_image(!wk_cached_classic?(b, SOURCE, "player"), "lazy mode")
WK_LAZY_BODIES[0] = false
JSU_ON[0] = true
check_image(!wk_cached_classic?(b, SOURCE, "player"), "compiled units")
JSU_ON[0] = false
fb = run_image(b)
check_image(CACHE.hits == 1 && CACHE.published == 1, "hit")
check_image(wk_same?(fa.code.node, fb.code.node) && wk_same?(a.script_link.analysis, b.script_link.analysis), "same syntax and analysis")
check_image(!wk_same?(fa.code, fb.code) && !wk_same?(a.script_link.sites, b.script_link.sites), "private code and ICs")
a.script_link.analysis.funcs[0].scope.order.each ->(binding)
  check_image(binding.cell == nil && binding.lex_m == nil, "no realm cells in shared graph")
check_image(!wk_same?(lit, js_run_script("literal")) && !wk_same?(obj, js_run_script("obj")), "new guest identities")
check_image(!wk_cached_classic?(b, SOURCE, "player"), "one instantiation per realm")
check_image(js_call(fa, nil, 0, nil, nil, nil, nil, nil) == ~3.0, "call across realms")
collect_images()
prev = js_enter_realm(a)
check_image(js_run_script("literal===template() && read()===3 && count()===4 && rx.lastIndex===1 && method(value)===2 && inherited()===10 && loop(100)===4953"), "first page still live")
js_leave_realm(prev)
js_gc_remove_realm(a)
collect_images()
check_image(js_run_script("literal===template() && read()===12 && count()===13 && method(value)===11 && inherited()===19 && loop(100)===4962"), "after first page teardown")

# Redeclaration checks must run even if no parsing or analysis occurs.
conflict = js_new_realm(nil)
js_run_script("let amount=80")
conflict.jit_cache_partition = CACHE.partition
conflict.script_cache = CACHE
failed = false
begin
  js_run_script(SOURCE, "player")
rescue ex
  failed = js_to_string(js_error_value(ex)).starts_with?("SyntaxError")
check_image(failed && CACHE.hits == 2 && js_run_script("amount===80 && typeof fresh==='undefined'"), "global declaration validation")
js_gc_remove_realm(conflict)

c = fresh_image_realm(5, "other")
check_image(!wk_cached_classic?(c, SOURCE, "player"), "partition")
js_run_script("var privateValue=10", "player")
check_image(c.script_link == nil && CACHE.published == 1, "private execution")
js_gc_remove_realm(c)

d = fresh_image_realm(4)
js_run_script("function f(){var x=seed;return eval('x+1')}if(f()!==5)throw Error('eval')", "player")
js_run_script("if(true){function shadow(){}}", "player")
check_image(d.script_link == nil && CACHE.published == 1, "dynamic and Annex B fallback")
caught = false
begin
  js_run_script("globalThis.executed=1;/\[z-a]/", "player")
rescue e
  caught = true
d.script_cache = nil
check_image(caught && js_run_script("typeof executed") == "undefined" && CACHE.published == 1, "early error")
js_gc_remove_realm(d)

e = fresh_image_realm(8)
changed = SOURCE + ";var changed=seed+17"
plans = Channel.new(1)
worker = Thread.new -> plans.try_send(wk_prepare_classic(changed, true))
worker.join
plan = plans.try_receive.value
check_image(plan != nil, "worker plan")
js_run_script(changed, "player", plan)
e.run_jobs
check_image(CACHE.published == 2 && CACHE.hits == 2 && js_run_script("changed") == ~25.0 && plan.take_analysis(changed) == nil, "changed script replaces image")
js_gc_remove_realm(e)
collect_images()
g = fresh_image_realm(14)
check_image(wk_cached_classic?(g, changed, "player"), "worker-prepared image")
js_run_script(changed, "player")
g.run_jobs
check_image(CACHE.hits == 3 && js_run_script("changed") == ~31.0, "worker image rebound")
CACHE.clear()
collect_images()
check_image(js_run_script("read()===14 && method(value)===14 && count()===15"), "clear preserves active closures")
js_gc_remove_realm(g)
js_enter_realm(b)
check_image(js_run_script("read()===12 && loop(100)===4962 && field(obj)===11"), "eviction preserves old page")
js_gc_remove_realm(b)
collect_images()
<< "PASS script cache"
