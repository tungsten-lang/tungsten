# spec: compiled large -- JS VM, native ARM64 and GC regression checks
# Build with bin/tungsten -o /tmp/js-engine --release languages/js/t/test_engine_regressions.w
# Run /tmp/js-engine with defaults, then with BLADE_JS_TUNGSTEN=0 BLADE_JS_JIT=0
# and either BLADE_JS_VM=2 (eager VM) or BLADE_JS_VM=0 (walker).
# /tmp/js-engine --bench compares frame reuse with a cleared pool.
use ../js

PROBE_COUNTS = [0, 0]

-> check_result(name, got, want)
  PROBE_COUNTS[0] += 1
  if got != want
    PROBE_COUNTS[1] += 1
    << "FAIL [name]  got [got]  expected [want]"
  else
    << "PASS [name]"
  nil

-> check_script(name, src, want, deadline = false, ticks = 0)
  r = js_new_realm(nil)
  got = ""
  begin
    if deadline
      JS_DEADLINE_TICKS[0] = ticks
      JS_DEADLINE_SEC[0] = clock() - ~1.0
    v = js_run_script(src, name)
    r.run_jobs
    got = js_to_string(v)
  rescue ex
    got = ex.is_a?(JS:TimeoutError) ? "TimeoutError" : (ex.is_a?(JS:Throw) ? js_inspect(ex.value, 1, []) : ex.to_s)
  ensure
    JS_DEADLINE_SEC[0] = ~0.0
    js_gc_remove_realm(r)
  check_result(name, got, want)

# Create a wide frame once at the same depth as tiny(). Both arms run the
# same JS. In one arm, discard the idle pool just before starting the timer.
-> frame_bench
  JIT_ENABLED[0] = false
  JST_ENABLED[0] = false
  WK_VM_ON[0] = true
  r = js_new_realm(nil)
  names = []
  16384.times ->(i) names.push("v" + i.to_s)
  src = <<~JS
    function small(x) { return x + 1; }
    function run(n) {
      let x = 0;
      for (let i = 0; i < n; ++i) x = small(x);
      return x;
    }
    function prime() { wide(); }
  JS
  js_run_script(src + "function wide(){var " + names.join(",") + "; return 5;}", "definitions")
  js_run_script("run(5000); prime()", "warmup")
  slots = WK_POOL.map(->(a) a.locals.size)
  << "Pooled frame sizes [slots.join(", ")]"
  kept = []
  cleared = []
  7.times ->(i)
    2.times ->(j)
      drop = (i + j) % 2 == 1
      js_run_script("prime()", "prepare")
      WK_POOL.clear if drop
      start = clock()
      result = js_run_script("run(100000)", "measure")
      ms = (clock() - start) * ~1000.0
      raise "Incorrect benchmark checksum" if js_to_string(result) != "100000"
      if drop
        cleared.push(ms.round(2))
      else
        kept.push(ms.round(2))
  << "100,000 calls, JIT off, milliseconds"
  << "Pool retained   [kept.join(", ")]  median [kept.sort[3]]"
  << "Pool cleared    [cleared.join(", ")]  median [cleared.sort[3]]"
  js_gc_remove_realm(r)

if ARGV[0] == "--bench"
  frame_bench()
  exit(0)

# The mark table is scratch space. Growth keeps states during marking,
# and starting a subsequent collection must discard every old entry.
-> check_mark_storage
  js_gc_mt_init()
  cap = JS_GC_MT_META[2]
  js_gc_mt_set_checked(16, 1)
  js_gc_mt_set_checked(32, 4)
  js_gc_mt_grow()
  check_result("mark table grows", JS_GC_MT_META[2], cap * 2)
  check_result("growth keeps live state", js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], 16), 1)
  check_result("growth keeps weak state", js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], 32), 4)
  check_result("growth preserves count", JS_GC_MT_META[3], 2)
  js_gc_mt_init()
  check_result("new cycle clears keys", js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], 16), 0)
  js_gc_mt_init(cap * 4)
  check_result("larger empty table", JS_GC_MT_META[3], 0)
  js_gc_mt_release()
  js_gc_mt_release()
  check_result("release resets capacity", JS_GC_MT_META[2], 0)
  js_gc_mt_init()
  check_result("recreated table is empty", js_gc_mt_get(JS_GC_MT_META[0], JS_GC_MT_META[1], 32), 0)
  js_gc_mt_release()

check_mark_storage()

# Reject cold, ordinary closures before allocating kernel inference data.
# Both forms of straight-line BigInt operations must still be eligible.
-> check_kernel_candidates
  realm = js_new_realm(nil)
  begin
    plain = js_run_script("(function (x) { return x + 1 })", "plain")
    check_result("ordinary addition bypasses kernel inference", plain.code.jst_state, -1)
    loop_fn = js_run_script("(function (a) { var i=0; while(i<a.length) ++i; return i })", "loop")
    check_result("while loops retain kernel inference", loop_fn.code.jst_state, 0)
    literal = js_run_script("(function (a) { return a\[0] + 1n })", "literal")
    check_result("BigInt literals retain kernel inference", literal.code.jst_state, 0)
    cast = js_run_script("(function (a) { return BigInt.asUintN(64,a\[0]) })", "cast")
    check_result("BigInt casts retain kernel inference", cast.code.jst_state, 0)
  ensure
    js_gc_remove_realm(realm)

check_kernel_candidates()

check_script("sibling blocks and empty parameter lists keep separate bindings", "function top(){let a=1,f,g;{let a=3; f=()=>a}{let a=7; g=(x)=>()=>x+a}return \[a,f(),g(2)(),f.length,g.length].join(',')}top()", "1,3,9,0,1")
check_script("empty dynamic scope does not leak names", "function a(){return eval('var x=8; x')}function b(){return eval('typeof x')}a()+':'+b()", "8:undefined")

# Reference analysis handles reads and writes together. Exercise both
# sides of the temporal dead zone, including skipped declarations.
check_script("switch skips lexical read", "function f(n){switch(n){case 0:let x=7;case 1:return x}}try{f(1)}catch(e){e.name+':'+f(0)}", "ReferenceError:7")
check_script("switch skips lexical write", "function f(n){switch(n){case 0:let x;case 1:x=3;return x}}try{f(1)}catch(e){e.name+':'+f(0)}", "ReferenceError:3")
check_script("closure before lexical initialization", "function f(){function g(){return x}return g();let x}try{f()}catch(e){e.name}", "ReferenceError")
check_script("captured update after initialization", "function f(){let x=0;return ()=>++x}let g=f();g()+g()", "3")
check_script("direct eval before initialization", "function f(){eval('x = 3');let x}try{f()}catch(e){e.name}", "ReferenceError")
check_script("class inner name before initialization", "try{(class C extends C {})}catch(e){e.name}", "ReferenceError")

# Follow references across control flow, ordinary expression trees
# and private brand checks in the same closure.
check_script("private brand in conditional", "class C{#x=7;f(v){return #x in v && v.#x ? (v.#x++,v.#x) : 0}}let c=new C();c.f(c)+c.f({})", "8")
check_script("catch and loop closure", "function f(){let g;for(let i=0;i<3;i++){if(!i)continue;try{throw i+4}catch(e){g=()=>e+i}break}return g()}f()", "6")

# The pull and packed lexers share escaped literal cooking. Check the
# exact bytes and the next token after both long and mixed strings.
escapes = "\\u003d\\u0026\\u003C\\u007F\\u0000\\u0041"
check_script("escaped ASCII and NUL", "var s = '" + escapes + "'; s.length + ':' + s.charCodeAt(3) + ':' + s.charCodeAt(4) + ':' + s.slice(0,3) + s.at(-1)", "6:127:0:=&<A")
check_script("long escaped string and following token", "\"" + ("a\\u003D\\u0026" * 800) + "\".length + 1", "2401")
check_script("escaped quote and backslash", "'\\u0027\\u0022\\u005c\\u003d' + '!'", "'\"\\=!")
check_script("later surrogate escapes", "('" + escapes + "\\uD83D\\uDE03').codePointAt(6)", "128515")
check_script("mixed escape fallback", "('" + escapes + "\\x41\\n').charCodeAt(7)", "10")
check_script("escaped string before lazy body", "var prefix = '" + escapes + "'; function f(){return 'ok'} f()", "ok")
check_script("malformed escape still throws", "try {eval(\"'" + ("\\\\u003c" * 4) + "\\\\u006Z'\")} catch(e){e.name}", "SyntaxError")

check_script("overlap both directions", "let a=new Uint16Array(256);for(let i=0;i<256;i++)a\[i]=i;a.set(a.subarray(3,223),12);let r=a.slice(12,232).every((v,i)=>v===i+3);a.subarray(2).set(a.subarray(12,232));r && a.subarray(2,222).every((v,i)=>v===i+3)", "true")
check_script("float bit copies", "let a=new Uint32Array(4);a\[1]=0x7f800005;let f=new Float32Array(a.buffer,4,1);let b=new Float32Array(f);new Float32Array(a.buffer,8).set(b,1);new Uint32Array(b.buffer).at(0)===a.at(1) && a.at(3)===a.at(1)", "true")
check_script("typed array checked copies", "let a=new Uint8Array(3);a.set(new Uint8Array(0),3);a.set(new Uint16Array(Array.of(257)),1);try{a.set(a,1)}catch(e){a.at(1)===1 && e instanceof RangeError}", "true")
check_script("slice alias", "let a=new Uint8Array(Array.of(1,2,3,4));a.constructor={ \[Symbol.species]: function(n){return new Uint8Array(a.buffer,1,n)} };a.slice(0,3).join()", "1,1,1")

# Analyse pristine syntax in two independent globals, including a loop,
# object shorthand, a closure, a regular expression and mutable globals.
if !WK_LAZY_BODIES[0]
  src_tpl = "let x=seed;function read(){return {x}.x}for(let i=0;i<96;i++){x+=i}read()+(/ok/.test('ok')?1:0)"
  tpl = wk_prepare_script(src_tpl)
  check_result("syntax template prepared", tpl != nil, true)
  [1, 5].each ->(seed)
    realm_tpl = js_new_realm(nil)
    js_run_script("var seed=" + seed.to_s)
    check_result("fresh template bindings", js_to_string(js_run_script(src_tpl, "external", tpl)), (seed + 4561).to_s)
    check_result("changed response", js_to_string(js_run_script("2+3", "external", tpl)), "5")
    js_gc_remove_realm(realm_tpl)
  check_result("template syntax failure", wk_prepare_script("if(") == nil, true)
  check_result("can prepare classic", wk_can_prepare_classic?(), true)
  # Hold a live scratch lease while another parser builds a program.
  fg = JsParser.new(src_tpl, false)
  lease = JS_SIMD_TOKS_LEASED[0]
  plans = Channel.new(1)
  worker = Thread.new -> plans.try_send(wk_prepare_classic(src_tpl))
  worker.join
  prepared = plans.try_receive.value
  check_result("worker returned analysis", prepared != nil, true)
  check_result("private lexer", JS_SIMD_TOKS_LEASED[0] == lease && fg.parse_program() != nil, true)
  fg.release_simd_lex()
  realm_tpl = js_new_realm(nil)
  js_run_script("var seed=12")
  check_result("single consumer", js_to_string(js_run_script(src_tpl, "external", prepared)), "4573")
  check_result("no second handoff", prepared.take_analysis(src_tpl) == nil, true)
  check_result("changed source rejected", wk_prepare_classic(src_tpl).take_analysis(src_tpl + " ") == nil, true)
  check_result("global lookups stay on owner", wk_prepare_classic("if(true){function shadow(){}}") == nil, true)
  check_result("early errors stay on owner", wk_prepare_classic("let conflict;var conflict;") == nil, true)
  invalid_rx = "globalThis.beforeRx=1; /\[z-a]/"
  invalid_plan = wk_prepare_classic(invalid_rx)
  check_result("regexp validation deferred", invalid_plan != nil, true)
  caught = false
  begin
    js_run_script(invalid_rx, "invalid", invalid_plan)
  rescue ex
    caught = js_to_string(js_error_value(ex)).starts_with?("SyntaxError")
  check_result("invalid regexp rejected before execution", caught && js_run_script("typeof beforeRx") == "undefined", true)
  check_result("worker syntax failure", wk_prepare_classic("if(") == nil, true)
  check_result("private lookahead", wk_prepare_classic(src_tpl + ";let π=0; async") != nil, true)
  js_gc_remove_realm(realm_tpl)

check_script("expired while", "function f(){let i=0; while(i<8192) i++; return i} f()", "TimeoutError", true)
check_script("expired for", "function f(){let i=0; for(;i<8192;i++){} return i} f()", "TimeoutError", true)
check_script("expired do", "function f(){let i=0; do {i++} while(i<8192); return i} f()", "TimeoutError", true)
check_script("expired for-of", "function f(a){let i=0; for(const v of a)i++; return i} f(Array(8192).fill(0))", "TimeoutError", true)
check_script("expired for-in", "function f(a){let i=0; for(const k in a)i++; return i} f(Array(8192).fill(0))", "TimeoutError", true)

check_script("unaligned VM ticks", "function f(){for(let i=0;i<1024;i++){}} f()", "TimeoutError", true, 53)
check_script("generator back edge", "function* g(){for(let i=0;i<8192;i++)if(i===8191)yield i} g().next()", "TimeoutError", true)
check_script("resumed async back edge", "async function f(){await 0; for(let i=0;i<8192;i++)if(i===8191)await 0} f()", "TimeoutError", true)

check_script("promise job queue", "let p=Promise.resolve(); p=p.then(()=>{for(let i=0;i<8192;i++){};})", "TimeoutError", true)

# Cross a pump boundary in one batch, starting between boundaries.
pumps = [0]
JS_UI_PUMP_TICKS[0] = 1900
JS_UI_PUMP_NEXT_MS[0] = 0
JS_UI_PUMP_HOOK[0] = ->() pumps[0] += 1
js_ui_pump_maybe(256)
JS_UI_PUMP_HOOK[0] = nil
check_result("batched UI pump", pumps[0].to_s, "1")

WARM_OVERFLOW = <<~JS
  function f(x) { let y=x|0; y++; return y; }
  for (let i=0; i<64; i++) f(i);
  f(2147483647)
JS
check_script("warm increment", WARM_OVERFLOW, "2147483648")

DECREMENT = <<~JS
  function neg(x){let y=x|0; return [y--,y,--y].join('/');}
  for(let i=0;i<64;i++) neg(i);
  neg(-2147483648)
JS
check_script("prefix and postfix underflow", DECREMENT, "-2147483648/-2147483649/-2147483650")

LOOP_OVERFLOW = <<~JS
  let obj = {count:0};
  function run(x) {
    let i=0;
    while (i<100) { obj.count++; x++; i++; }
    return x + ',' + obj.count;
  }
  run(2147483600)
JS
check_script("loop overflow and write count", LOOP_OVERFLOW, "2147483700,100")

NESTED_CLOSE = <<~JS
  let closes = 0;
  const iterable = {
    [Symbol.iterator]() {
      return {
        next() { return {done:false, value:1}; },
        return() { closes++; return {}; }
      };
    }
  };
  function f() {
    for (const v of iterable) {
      for (let i=0; i<100; i++) { if (i===50) return i; }
      break;
    }
  }
  [f(), f(), closes].join(',')
JS
check_script("close outer iterator on first and cached OSR", NESTED_CLOSE, "50,50,2")

SUSPENDED_CLOSE = <<~JS
  let q=[], count=0;
  const xs = { [Symbol.iterator]() { return {
    next(){return {done:false,value:7}},
    return(){count++;return {}}
  }}};
  function* g(){let t=3; for(const x of xs){yield x;return t}}
  async function f(){let t=11; for(const x of xs){await 0;return t}}
  async function h(){let t=12; for await(const x of xs)return t}
  let it=g();
  q.push(it.next().value,it.next().value,count);
  (async()=>{q.push(await f(),count);q.push(await h(),count)})();
  q
JS
check_script("returning a local closes suspended loops", SUSPENDED_CLOSE, "7,3,1,11,2,12,3")

SUSPENDED_POSITION = <<~JS
  let q=[];
  function* g(a){for(const x of a){yield x;return x}}
  function* d(a){let [v=yield 5]=a;return v}
  let a=[1,2], it=g(a), st=g('🌝abc'), dt=d([undefined,12]);
  q.push(it.next().value,st.next().value,dt.next().value);
  const ip=Object.getPrototypeOf([][Symbol.iterator]());
  const sp=Object.getPrototypeOf(''[Symbol.iterator]());
  Object.defineProperty(a,1,{get(){q.push('get');return 7}});
  ip.return=sp.return=function(){q.push(this.next().value);return {}};
  q.push(it.next().value);
  st.return(2);
  q.push(dt.next(8).value);
  q
JS
check_script("suspended iteration sees new getters and return", SUSPENDED_POSITION, "1,🌝,5,get,7,1,a,12,8")

SUSPENDED_LOCALS = <<~JS
  let q=[];
  function* g(){yield 1; return x; let x=7}
  function* h(){yield y; let y=2}
  function* f(){for(const i=0;i<1;i++)yield i}
  function* u(){const t=2; t=(t+(yield 1))|0; return t}
  function* s(){let t=2; t=(t+(yield (t=5)))|0; return t}
  for(const fun of [g,h,f,u,s]){
    const it=fun();
    try{it.next();q.push(it.next(3).value)}catch(e){q.push(e.name)}
  }
  async function early(){await Promise.resolve(x);let x=1}
  async function reassign(){let t=2;t=(t+await (t=5))|0;return t}
  (async()=>{try{await early()}catch(e){q.push(e.name)}q.push(await reassign())})();
  q
JS
check_script("suspended local reads and writes", SUSPENDED_LOCALS, "ReferenceError,ReferenceError,TypeError,TypeError,5,ReferenceError,7")

ASYNC_SUM = <<~JS
  let q=[];
  async function same(i,n){for(;i<n;i++)i=(i+await Promise.resolve(i))|0;return i}
  async function limit(i,n){for(;i<n;i++)n=(n+await Promise.resolve(i))|0;return n}
  async function sum(i,n,s){await 0;for(;i<n;i++)s=(s+await Promise.resolve(i))|0;return s}
  (async()=>{
    q.push(await same(1,10),await limit(-3,4),1/await sum(1,0,-0));
    q.push(await sum(1,3,2**40),await sum(-4,2,0),await sum(1,4,2147483647));
  })();
  q
JS
check_script("async accumulator aliases and bounds", ASYNC_SUM, "15,-1,-Infinity,3,-9,-2147483643")

SUSPENDED_ASSIGN = <<~JS
  let q=[],x=2;
  const o={get p(){q.push('get');return x},set p(v){q.push('set',v);x=v}};
  function* named(){return o.p+=yield 2}
  function* computed(){return o[(q.push('key'),'p')]*=yield 3}
  function* skip(){return o.p||=yield 7}
  function* take(){return o.p&&=yield 8}
  function* defined(){return o.p??=yield 9}
  for(const f of [named,computed,skip,take,defined]){
    x=2;
    let it=f(), step=it.next();
    q.push(step.done,step.value);
    x=10;
    if(!step.done)q.push(it.next(3).value);
  }
  q
JS
check_script("member read before yield and logical short circuit", SUSPENDED_ASSIGN, "get,false,2,set,5,5,key,get,false,3,set,6,6,get,true,2,get,false,8,set,3,3,get,true,2")

SUSPENDED_RECEIVER = <<~JS
  let q=[];
  class Base {get p(){return this.x} set p(v){this.x=v}}
  class C extends Base {
    #x=2;
    *privateAdd(){return this.#x+=yield 1}
    update(){this.#x=10}
    *baseAdd(){return super[yield 'key']+=yield 2}
  }
  const c=new C();
  let it=c.privateAdd();
  it.next();c.update();q.push(it.next(3).value);
  c.x=5;it=c.baseAdd();
  it.next();it.next('p');c.x=20;q.push(it.next(4).value,c.x);
  (async()=>{q.push(c.x+=await (c.x=3),c.x)})();
  q
JS
check_script("saved receiver across yield and await", SUSPENDED_RECEIVER, "5,9,9,12,12")

SUSPENDED_SPREAD = <<~JS
  let q=[], a=[1,2];
  function* g(){return [0,...a,,yield 3,...a]}
  function C(...args){this.x=args.join('/')}
  function* make(){return new C(...a,yield 1,...a)}
  let it=g(), ctor=make();
  it.next(); ctor.next(); a[0]=7;
  let b=it.next(4).value;
  q.push(b.join('/'),3 in b,ctor.next(5).value.x);
  Array.prototype[3]=11;
  q.push(b[3],[...b].join('/'));
  delete Array.prototype[3];
  q
JS
check_script("array holes and constructor spreads across yield", SUSPENDED_SPREAD, "0/1/2//4/7/2,false,1/2/5/7/2,11,0/1/2/11/4/7/2")

SUSPENDED_CALL = <<~JS
  let q=[], a=[1];
  class A { m(...xs){return this.label+xs.join('/')} }
  class B extends A {
    *go(){return super.m(...a,yield 1,...a)}
    *opt(){return super[yield 'key']?.(...a,yield 2)}
  }
  const b=new B(); b.label='x';
  let it=b.go(), opt=b.opt();
  it.next(); opt.next(); opt.next('m'); a.push(2);
  q.push(it.next(3).value,opt.next(4).value);
  const xs={*[Symbol.iterator](){q.push('read');yield 5}};
  function* call(o){return o?.m?.(...xs,yield 6,...xs)}
  q.push(call(null).next().done,call({}).next().done);
  it=call(b); q.push(it.next().value); it.return();
  function* fail(){try{return b.m(...null,yield 9)}catch(e){return e.name}}
  let r=fail().next(); q.push(r.done,r.value);
  q
JS
check_script("spread order and receivers in suspended calls", SUSPENDED_CALL, "x1/3/1/2,x1/4,true,true,read,6,true,TypeError")

GROUPED_CALLS = <<~JS
  const q=[],o={n:3,m(x){return this.n+x},tag(t,x){return this.n+t[0]+x}};
  function* g(o){return (o?.m)(yield 1)}
  function* h(o){return (o?.m)?.(yield 2)}
  function* tag(o){return (o?.tag)`v${yield 3}`}
  for(const f of [g,h,tag]){
    let it=f(o); it.next(); q.push(it.next(4).value);
    it=f(null); let r=it.next(); q.push(r.done);
    if(!r.done){try{it.next(4)}catch(e){q.push(e.name)}}
  }
  q.push((o?.tag)`k${5}`);
  const none=null;
  try{(none?.m)(q.push('arg'))?.k}catch(e){q.push(e.name)}
  q
JS
check_script("grouped optional methods preserve this and end the chain", GROUPED_CALLS, "7,false,TypeError,7,true,3v4,false,TypeError,3k5,arg,TypeError")

SUSPENDED_SCOPE = <<~JS
  let q=[],o={n:4,m(x){return this.n+x}};
  function* call(v){with(v){return m(yield 1)}}
  let it=call(o); it.next(); o.m=()=>0; q.push(it.next(3).value);
  function* direct(){let local=42;return eval(yield 2)}
  function* indirect(){let local=42;return eval?.(yield 2)}
  function* fake(eval){let local=42;return eval(yield 2)}
  for(const g of [direct(),indirect(),fake(x=>x)]){
    g.next(); q.push(g.next('typeof local').value);
  }
  async function a(){let local=42;return eval(await 'local+2')}
  a().then(v=>q.push(v)); q
JS
check_script("dynamic receivers and direct eval across suspension", SUSPENDED_SCOPE, "7,number,undefined,typeof local,44")

SUSPENDED_OBJECT = <<~JS
  let q=[], x=2;
  const obj={get a(){q.push('read'+x);return x}};
  const key={toString(){q.push('key'+x);return 'b'}};
  const proto={p:4};
  function* g(){
    return {__proto__:proto,...obj,[key]:yield 3,c:x,
            get v(){return this.b},set v(k){this.b=k},
            [yield 4](){return super.p+this.b},fn:()=>0}
  }
  let it=g(); q.push(it.next().value); x=6;
  q.push(it.next(5).value);
  let o=it.next('read').value;
  q.push(o.a,o.v,o.c,o.read.name,o.fn.name,Object.hasOwn(o,'__proto__'));
  o.v=7; q.push(o.read()); q
JS
check_script("suspended object keys, spread and methods", SUSPENDED_OBJECT, "read2,key2,3,4,2,5,6,read,fn,false,11")

SUSPENDED_STACKS = <<~JS
  let log=[];
  function* hold(key) {
    try {
      for (let x of [key]) {
        const obj = {[yield x]: x};
        yield obj[key];
      }
    } finally {log.push(key)}
  }
  let a=hold('a'), b=hold('b');
  log.push(a.next().value,b.next().value,b.next('b').value,a.next('a').value);
  a.return(); b.return(); log
JS
check_script("interleaved suspension keeps separate stacks", SUSPENDED_STACKS, "a,b,b,a,a,b")

HOT_METHOD_REPLACEMENT = <<~JS
  class Item { value() { return 1; } }
  const obj=new Item();
  function call(o){return o.value()}
  let total=0;
  for(let i=0;i<600;i++){
    if(i===300)Item.prototype.value=function(){return 2};
    if(i%10===0){Item.prototype.extra=i;delete Item.prototype.extra}
    total+=call(obj);
  }
  total
JS
check_script("replaced method after call cache invalidation", HOT_METHOD_REPLACEMENT, "900")

AWAIT_SPREAD = <<~JS
  let q=[], a=[1,2];
  const o={get x(){q.push('get');return a[0]}};
  function f(...args){return args.join('/')}
  async function g(){
    const arr=[...a,await (a[0]=5),...a]; q.push(arr.join('/'));
    const p={...o,z:await (a[0]=9)}; q.push(p.x,p.z);
    q.push(f(...a,await (a[0]=7),...a));
  }
  g(); q
JS
check_script("arrays, objects and arguments spread before await", AWAIT_SPREAD, "1/2/5/5/2,get,5,9,9/2/7/7/2")

SUSPENDED_TEMPLATE = <<~JS
  let q=[], first;
  const v={toString(){q.push('convert');return 'ok'}};
  function* g(){return `${v}:${yield 2}:${v}`}
  let it=g(); q.push(it.next().value); q.push(it.next(3).value);
  function* fail(){try{return `${Symbol()}:${yield 4}`}catch(e){return e.name}}
  let r=fail().next(); q.push(r.done,r.value);
  const o={tag(t,x,y){if(!first)first=t; q.push(this===o,t===first,t.raw.join('/'),x===v,y)}};
  function* tag(){return o.tag`a${v}b${yield 7}c`}
  for(let i=0;i<2;i++){it=tag();it.next();it.next(i)}
  q
JS
check_script("template coercion and tagged site identity", SUSPENDED_TEMPLATE, "convert,2,convert,ok:3:ok,true,TypeError,true,true,a/b/c,true,0,true,true,a/b/c,true,1")

TEMPLATE_PAIRS = <<~JS
  const h=String.fromCharCode(0xd83d), l=String.fromCharCode(0xde00);
  function f(x,y){return `${x}${y}`}
  function* g(a){return `${a}${yield 0}`}
  function stat(s){return [s==='😀',s.length,[...s].length].join('/')}
  const it=g(h); it.next();
  const q=[stat(f(h,l)),stat(it.next(l).value)];
  for(let i=0;i<65;i++)f('a','b');
  q.push(stat(f(h,l))); q
JS
check_script("surrogate pairs spanning template substitutions", TEMPLATE_PAIRS, "true/2/1,true/2/1,true/2/1")

SPREAD_GUARDS = <<~JS
  function copy(a){return [...a].join('/')}
  const q=[], a=[1,2], p=Object.getPrototypeOf(a[Symbol.iterator]()), next=p.next;
  for(let i=0;i<75;i++)copy(a);
  p.next=function(){return {done:true}}; q.push(copy(a));
  p.next=next; q.push(copy(a));
  Object.defineProperty(a,0,{get(){a.push(7);return 3}});
  q.push(copy(a));
  const b=[0,1]; b[Symbol.iterator]=function*(){yield 8}; q.push(copy(b));
  const c=[3,4]; Object.setPrototypeOf(c,{*[Symbol.iterator](){yield 6}});
  q.push(copy(c),copy('x😀Ω'));
  String.prototype[Symbol.iterator]=function*(){yield 5}; q.push(copy('😀'));
  Array.prototype[Symbol.iterator]=function*(){yield 9}; q.push(copy([1]));
  q
JS
check_script("spread guards after warmup and length-changing reads", SPREAD_GUARDS, ",1/2,3/2/7,8,6,x/😀/Ω,5,9")

SHIFTED_SEARCH = <<~JS
  let a=[9,-0,NaN,0,'ok',false,null,1n,undefined,{},'long string'];a.shift();
  function search(v){return [a.indexOf(v),a.lastIndexOf(v),a.includes(v)].join('/')}
  let q=[search(NaN),search(0),search(undefined)];
  for(let i=0;i<64;i++)search(i);
  q.push(search(NaN),search(-0),search(a[8]),search(['long','string'].join(' ')),search(1n));
  q.push(a.lastIndexOf(-0,-Infinity),a.indexOf(0,1),a.includes(0,3));
  q.join(',')
JS
check_script("dense searches use JS equality and respect shifted storage", SHIFTED_SEARCH, "-1/-1/true,0/2/true,7/7/true,-1/-1/true,0/2/true,8/8/true,9/9/true,6/6/true,-1,2,false")

SHIFTED_COPY = <<~JS
  let q=[],a=[99,1,2,3,4,5];a.shift();
  const b=a.slice(1,-1),c=a.with(-1,7),d=a.toReversed(),e=a.toSpliced(2,1,0,6);
  a.copyWithin(1,0,4);q.push(a.join('/'));
  a.copyWithin(0,2);q.push(a.join('/'));
  q.push(a.splice(1,2,9).join('/'),a.join('/'));
  a.splice(1,1,8,7,6);q.push(a.join('/'));
  q.push(b.join('/'),c.join('/'),d.join('/'),e.join('/'));q.join(',')
JS
check_script("overlapping moves and independent array copies", SHIFTED_COPY, "1/1/2/3/4,2/3/4/3/4,3/4,2/9/3/4,2/8/7/6/3/4,2/3/4,1/2/3/4/7,5/4/3/2/1,1/2/0/6/4/5")

ARRAY_COERCION = <<~JS
  let a=[1,2,3],q=[],n=0;
  Array.prototype[2]=7;
  q.push(a.indexOf(7,{valueOf(){a.length=1;return 1}}));
  delete Array.prototype[2];
  try{a.with({valueOf(){n++;return 3}},4)}catch(e){q.push(n,e.name)}
  let b=Array(3),log='';
  Object.defineProperty(Array.prototype,1,{configurable:true,set(v){log+=v}});
  b.fill(2);delete Array.prototype[1];
  q.push(log,1 in b,b.join('/'));
  q.join(',')
JS
check_script("index coercion and inherited setters", ARRAY_COERCION, "2,1,RangeError,2,false,2//2")

ARRAY_SPECIES = <<~JS
  let q=[];
  for(let op of ['slice','splice','map','filter']){
   let a=[1,2,3,4],reads=0;
   let saved=Object.getOwnPropertyDescriptor(Array,Symbol.species);
   Object.defineProperty(Array,Symbol.species,{configurable:true,get(){reads++;a.length=2;return null}});
   let b=op==='slice'||op==='splice'?a[op](1,3):a[op](x=>x+1);
   Object.defineProperty(Array,Symbol.species,saved);
   q.push(reads,b.length,b.join('/'));
  }
  q.join(',')
JS
check_script("species is read once and may change the array", ARRAY_SPECIES, "1,2,2/,1,3,2//,1,4,2/3//,1,2,1/2")

ARRAY_FROM = <<~JS
  let q=[],a=[1,2],b=[7,8];
  Object.defineProperty(b,Symbol.iterator,{configurable:true,get(){q.push('read');delete this[Symbol.iterator];return function*(){yield 44}}});
  q.push(Array.from(b).join('/'));
  q.push(Array.from(a,(x,i)=>{if(!i)a.push(3);return x+i}).join('/'));
  const ip=Object.getPrototypeOf([][Symbol.iterator]());
  try{Array.from([3,4],x=>{ip.return=function(){q.push(this.next().value);return {}};throw 7})}catch(e){q.push(e)}
  delete ip.return;
  q.push(Array.from('x😀y').join('/'));q.join(',')
JS
check_script("Array.from honors iterator selection, growth and close", ARRAY_FROM, "read,44,1/3/5,4,7,x/😀/y")

ARRAY_FLATTEN = <<~JS
  let q=[],a=[1,2,3];
  Object.defineProperty(a,1,{get(){a.length=2;return 9}});
  let b=a.concat([4,5]);q.push(b.join('/'),2 in b);
  let x=[0,1,2,3,4,5,6,7,8];x.shift();q.push([x,[,9]].flat().join('/'),[0,1].flatMap(i=>i?x:[,9]).join('/'));
  let c=[3,1,2];c.constructor={[Symbol.species]:function(n){this.size=n}};
  let m=c.flatMap(x=>[x,x+1]);q.push(m.size,m[0],m[5],m.length);
  q.join(',')
JS
check_script("concat and flat respect lengths, holes and species", ARRAY_FLATTEN, "1/9//4/5,false,1/2/3/4/5/6/7/8/9,9/1/2/3/4/5/6/7/8,0,3,3,")

ARRAY_CALLBACKS = <<~JS
  const cmp=async (x,y)=>x-y;
  const a=[3,2,1],q=[a.toSorted(cmp).join('/'),a.sort(cmp).join('/')];
  q.push(a.map(async x=>x+1)[0] instanceof Promise,typeof a.map(function*(x){return x+1})[0].next);
  q.push(a.filter(async x=>x%2===0).length);
  const b=a.toSorted((x,y)=>x-y);q.push(a.join('/'),b.join('/'));q.join(',')
JS
check_script("async and generator callbacks have observable return values", ARRAY_CALLBACKS, "3/2/1,3/2/1,true,function,3,3/2/1,1/2/3")

UNARY_JIT = <<~JS
  function pred(n){return n>=0}
  function below(n){return n<0}
  function id(n){return n}
  function add(n){return n<4?n+2147483647:n+1}
  const a=[0,2,3];let q=[];
  for(let i=0;i<70;i++){a.every(pred);a.some(below);id(i);add(i)}
  q.push(a.every(pred),a.some(below),a.some(pred),[-1,0].every(pred),typeof pred(1),Object.is(id(-0),-0),add(1));q.join(',')
JS
check_script("unary functions preserve booleans, negative zero and overflow", UNARY_JIT, "true,false,true,false,boolean,true,2147483648")

RECURSIVE_JIT = <<~JS
  function fib(n){return n<2?n:fib(n-1)+fib(n-2)}
  function sum(n){return n<=0?0:n+sum(n-1)}
  function right(n){return n<=0?0:n+(right(n-1)+3)}
  function bool(n){return n<2?n>0:bool(n-1)}
  function over(n){return n<2?2147483647+n:over(n-1)}
  function mix(n){return n<2?n:mix(n-1)+(mix(n-2)+1)}
  for(let i=0;i<80;i++){fib(6);sum(6);right(6);bool(2);over(2);mix(5)}
  [fib(12),Object.is(fib(-0),-0),sum(10),right(6),bool(2),typeof bool(2),over(3),mix(7)].join('/')
JS
check_script("recursive arithmetic, boolean returns and checked base cases", RECURSIVE_JIT, "144/true/55/39/true/boolean/2147483648/33")

SEARCH_STRINGS = <<~JS
  function f(s){return [a.indexOf(s),a.lastIndexOf(s),a.includes(s)].join('/')}
  const a=['ab','匹','😀','abcde','abcdefghx','abcdefghy','abcdefghx'];let q=[];
  for(let i=0;i<90;i++)f('ab');
  for(let s of a)q.push(f(('>'+s+'!').slice(1,-1)));
  q.push(f("abcdefghz"));q.join()
JS
check_script("search compares full strings across lengths and backing stores", SEARCH_STRINGS, "0/0/true,1/1/true,2/2/true,3/3/true,4/6/true,5/5/true,4/6/true,-1/-1/false")

SEARCH_JIT = <<~JS
  function s(a,x){return [a.indexOf(x),a.lastIndexOf(x),a.includes(x)].join('/')}
  const a=[1,0,NaN,2n,undefined,-0,1];a.shift();let q=[];
  for(let i=0;i<90;i++)s(a,i);
  q.push(s(a,-0),s(a,NaN),s(a,BigInt('2')),s([,],undefined),s([],1));
  a.includes=()=>5;Array.prototype.lastIndexOf=()=>8;q.push(s(a,1));q.join()
JS
check_script("warm search respects NaN, zero, holes, BigInts and overrides", SEARCH_JIT, "0/4/true,-1/-1/true,2/2/true,-1/-1/true,-1/-1/false,5/8/5")

EMPTY_INDICES = <<~JS
  function fill(o,mutate){
    return Array.from(o,(x,i)=>{if(i===1)mutate(o);return x})[3]
  }
  let o={length:10}, q=[];
  q.push(fill(o,a=>a[3]=4),fill({length:10},a=>Object.setPrototypeOf(a,{3:5})));
  q.push(fill({length:10},a=>Object.prototype[3]=6));delete Object.prototype[3];
  q.push(fill({length:10},a=>Object.defineProperty(a,3,{get(){return 7}})));q.join()
JS
check_script("Array.from observes changes to missing own and inherited indices", EMPTY_INDICES, "4,5,6,7")

DENSE_PREDICATES = <<~JS
  let a=Array.from({length:32},(x,i)=>i);
  a.shift();a[2]=NaN;let q=[],calls=0;
  q.push(a.some(x=>x>30),a.every(x=>x>=0),a.findLastIndex(x=>x<5),a.filter(x=>x>=30).join('/'));
  a[4]={valueOf(){calls++;a[6]=101;return 1}};
  q.push(a.findIndex(x=>x>100),calls);
  a[6]=6;q.push(a.filter(x=>x>100).join('/'),calls);
  q.push(a.filter(async x=>x<0).length);q.join()
JS
check_script("numeric predicates preserve order, coercion and early return", DENSE_PREDICATES, "true,false,3,30/31,6,1,101,2,31")

FILTER_LIMITS = <<~JS
  let a=[Infinity,-Infinity,0,-0,1.5,2.5,2**64,-(2**63),1e30,-1e307,1e308,7,4,2,-9,Number.MAX_SAFE_INTEGER],b=[3,1,2,4];
  let q=[a.filter(x=>x%2===0).length,a.filter(x=>x%1e400===1).length];
  b.sort(function(a,a){return a-a});q.push(b.join());q.join('/')
JS
check_script("large numbers in filter and duplicate comparator parameters", FILTER_LIMITS, "9/0/3,1,2,4")

SPLICE_JIT = <<~JS
  function cut(a,i){a.splice(i,1);return a.join()}
  function take(a,i){return a.splice(i,1).join()}
  function copy(a){return a.slice().join()}
  let log=[];
  for(let i=0;i<90;i++){cut([0,2],0);take([0,2],0);copy([0,2])}
  let a=[1,2,3],i={valueOf(){a.length=1;return 0}};
  log.push(take(a,i),a.length,cut([1,2],4294967296));
  Object.defineProperty(Array,Symbol.species,{get(){log.push("s");return Array}});
  log.push(copy([1,2]),cut([1,2],0),take([1,2],0));log.join("/")
JS
check_script("warm slice and splice honor species and index coercion", SPLICE_JIT, "1/2/1,2/s/s/s/1,2/2/1")

METHOD_LOOKUP = <<~JS
  let log=[];function get(a){return a.includes((a.includes=()=>9,2))}
  for(let i=0;i<100;i++)get([1,2]);
  log.push(get([1,2]));function lookup(a,k){return a[k]}
  const key={toString(){log.push("k");return "named"}};
  let a=[];Array.prototype.named=42;
  log.push(lookup(a,key));Object.defineProperty(Array.prototype,"named",{get(){return this===a?4:3}});
  log.push(lookup(a,key),lookup([],key));log.join()
JS
check_script("resolve methods before evaluating arguments and preserve this", METHOD_LOOKUP, "true,k,42,k,k,4,3")

PRIMITIVE_OPS = <<~JS
  let o={valueOf(){log+="x";return 4}},log="";
  function mix(x,y){return [x+y,x-y,x*y,x/y,x%y,x<y,x>=y].join('/')}
  for(let i=0;i<90;i++)mix(i,2);
  let a=[mix(true,null),mix(undefined,1),mix("2",true),mix(o,false),Object.is(false*-1,-0),log];
  try{a.push(1n+true)}catch(e){a.push(e.name)}a.join()
JS
check_script("numeric primitives preserve string addition and object conversion", PRIMITIVE_OPS, "1/1/0/Infinity/NaN/false/true,NaN/NaN/NaN/NaN/NaN/false/false,2true/1/2/2/0/false/true,4/4/0/Infinity/NaN/false/true,true,xxxxxxx,TypeError")

ARRAY_LIKE_DATA = <<~JS
  let o={length:17,13:'z','01':5,7:7},q=[];
  Object.defineProperty(o,2,{value:9});
  let a=Array.from(o);
  q.push(Object.keys(a).length,4 in a,a[1],a[2],a[7],a[13]);
  Object.defineProperty(o,4,{get(){o[7]=3;return 4}});
  q.push(Array.from(o)[7]);
  Object.prototype[3]=6;
  q.push(Array.from({length:16})[3]);delete Object.prototype[3];q.join('/')
JS
check_script("Array.from materializes missing elements and observes accessors", ARRAY_LIKE_DATA, "17/true//9/7/z/3/6")

ARRAY_BULK = <<~JS
  let q=[];
  for(let n of [32,128,131,1025]){
    let a=Array.from({length:n},(_,i)=>i),o={};a.shift();
    a.fill(o,2,-1);let b=a.toReversed();a.reverse();
    q.push(a[0],b[0],a.indexOf(o),b.lastIndexOf(o),a[a.length-1]);
  }
  q.join('/')
JS
check_script("bulk fill and reverse preserve object identity and endpoints", ARRAY_BULK, "31/31/1/28/1/127/127/1/124/1/130/130/1/127/1/1024/1024/1/1021/1")

CALLBACK_THIS = <<~JS
  let receiver={max:2},a=[1,3,4];
  function test(x,i,o){return this===receiver && arguments.length===3 && o===a && x>this.max}
  function run(a,f,t){
    return [a.some(f,t),a.every(f,t),a.find(f,t),a.findIndex(f,t),
            a.findLast(f,t,8),a.findLastIndex(f,t),a.filter(f,t).join('/'),a.map(f,t).join('/')].join()
  }
  for(let i=0;i<70;i++)run(a,test,receiver);
  run(a,test,receiver)
JS
check_script("array callbacks keep their receiver, arguments and index", CALLBACK_THIS, "true,false,3,1,4,2,3/4,false/true/true")

COLD_PROPERTY_READS = <<~JS
  let count=0, traps=0;
  let root={get value(){count++;return this.own}}, mid=Object.create(root);
  let a=Object.create(mid);a.own=7;
  let b=Object.create(new Proxy({}, {get(o,k,r){traps++;return r.own+1}}));b.own=9;
  function read(o){return o.value}
  function dynamic(o,k){return o[k]}
  let total=0;
  for(let i=0;i<400;i++){
    total+=read(a)+dynamic(a,"value")+read(b);
    if(i===199)Object.defineProperty(mid,"value",{value:2});
  }
  let arr=Object.create([7,11]);
  function F(){}
  [total,count,traps,arr.length,arr[1],F.name,F.prototype.constructor===F]
JS
check_script("cold reads retain the receiver without repeating getters", COLD_PROPERTY_READS, "7600,400,400,2,11,F,true")

AWAIT_FIFO = <<~JS
  let log=[];
  async function f(){
    log.push("start");await 0;log.push("one");
    Promise.resolve().then(()=>log.push("peer"));
    await 1;log.push("two");
    try {
      let n=await 2;log.push(await (n+3));
      await {then(ok,fail){log.push("then");fail("caught")}};
    } catch(e){log.push(e)} finally {log.push("done")}
  }
  f();log.push("sync");log
JS
check_script("primitive awaits yield to peers and preserve thenables", AWAIT_FIFO, "start,sync,one,peer,two,5,then,caught,done")

TEMPLATE_WRITES = <<~JS
  function f() { let x=1; return x + `${x=2}`; }
  function g() { let x=1; x += `${x=2}`; return x; }
  function pick(a,b) { return a; }
  function h() { let x=1; return pick(x, `${x=2}`); }
  const cold = [f(),f(),g(),g(),h(),h()];
  for (let i=0; i<64; i++) { f(); g(); h(); }
  [...cold,f(),g(),h()].join(',')
JS
check_script("template write during evaluation", TEMPLATE_WRITES, "12,12,12,12,1,1,12,12,1")

COMPOUND_WRITES = <<~JS
  function add(x) { let y=x|0; y += y++; return y; }
  function sub(x) { let y=x|0; y -= --y; return y; }
  function div(x) { let y=x|0; return y /= ++y; }
  function run() { return [add(2),sub(2),div(3)].join(','); }
  let cold = run();
  for(let i=0; i<70; i++) run();
  cold + '/' + run()
JS
check_script("arithmetic writes its own left operand", COMPOUND_WRITES, "4,1,0.75/4,1,0.75")

SWITCH_VALUE = <<~JS
  function f() {
    let x=0;
    switch (x=1) {
      case x=2: return 'changed';
      case 1: return 'original';
    }
  }
  const cold = [f(),f()];
  for (let i=0; i<64; i++) f();
  [...cold,f()].join(',')
JS
check_script("switch value before case expression", SWITCH_VALUE, "original,original,original")

ARRAY_MUTATION = <<~JS
  function f(a) {
    let s='';
    for (const n of a) {
      s+=n;
      if(n===1) Object.defineProperty(a,1,{get(){return 42;}});
    }
    return s;
  }
  f([1,2])
JS
check_script("array getter installed during for-of", ARRAY_MUTATION, "142")

DENSE_TO_CUSTOM = <<~JS
  function sum(a, change) {
    let total = 0;
    for (const v of a) {
      total += v;
      if (change && v===1) {
        a.push(5);
        delete a[1];
        Object.defineProperty(a, 2, {get(){return 4}});
      }
    }
    return total;
  }
  for (let i=0; i<65; i++) sum([1,2,3], false);
  Array.prototype[1] = 7;
  let changed = sum([1,2,3], true);
  Array.prototype[Symbol.iterator] = function*() { yield 9; };
  changed + ',' + sum([2,5], false)
JS
check_script("warm array changes length, layout and iterator", DENSE_TO_CUSTOM, "17,9")

DENSE_PREFIX = <<~JS
  function scan(a) {
    let n=0, s=0;
    for (const v of a) { n++; s=(s+v)|0; }
    return n+':'+s;
  }
  function count(a) { let n=0; for (let v of a) n++; return n; }
  for (let i=0; i<70; i++) { scan([1,2]); count([1,2]); }
  let a=[0,1,2,{valueOf(){
    a.push(8);
    Object.defineProperty(a,4,{get(){return 7}});
    return 3;
  }},4];
  a.shift();
  let r=[scan(a),count(a),scan([4,-1.5,7]),scan([2147483647,2])];
  let b=[1,2,3];
  Object.defineProperty(b,0,{get(){b.length=1;return 0}});
  r.push(count(b));
  Array.prototype[Symbol.iterator]=function*(){yield 9};
  r.push(count([1,2,3]),scan([2,3,1]));
  r.join('/')
JS
check_script("dense prefix resumes before coercion", DENSE_PREFIX, "5:17/5/3:9/2:-2147483647/1/1/1:9")

DENSE_SUM = <<~JS
  function plus(a){let s=0; for(const v of a)s+=v; return s}
  function add(a){let s=0; for(const v of a)s=s+v; return s}
  function seed(a,s){for(const v of a)s+=v; return s}
  for(let i=0;i<70;i++){plus([1,2]);add([2,3]);seed([1,2],3)}
  let hits=0;
  let a=[1,2,{valueOf(){hits++; a[3]=7; return 'x'}},0];
  [plus(a),add(a),hits,seed([1,2],'s'),1/seed([-0,-0],-0),
    plus([1,2,0.5,'3',4]),add([Infinity,-Infinity])].join('/')
JS
check_script("dense sum changes to concatenation", DENSE_SUM, "3x7/3x7/2/s12/-Infinity/3.534/NaN")

PREFIX_CLOSE = <<~JS
  const ip=Object.getPrototypeOf([][Symbol.iterator]());
  function sum(a) { let s=0; for(const v of a) s=(s+v)|0; return s; }
  for (let i=0;i<70;i++) sum([1,2,3]);
  let r=[];
  let a=[1,2,{valueOf(){
    ip.return=function(){ r.push(this.next().value); return {}; };
    throw 11;
  }},12];
  try { sum(a); } catch(e) { r.push(e); }
  r.join('/')
JS
check_script("iterator position after a dense prefix throws", PREFIX_CLOSE, "12/11")

ITERATOR_PROXY = <<~JS
  const ip = Object.getPrototypeOf([][Symbol.iterator]());
  let hits = 0;
  Object.setPrototypeOf(ip, new Proxy(Object.getPrototypeOf(ip), {
    has(t,k){ hits++; return Reflect.has(t,k); }
  }));
  function count(a){let n=0; for(const v of a)n++; return n}
  let r=0;
  for(let i=0;i<70;i++)r+=count([1,2,3]);
  r+'/'+hits
JS
check_script("compiling a loop never calls a proxy has trap", ITERATOR_PROXY, "210/0")

COUNT_ROUNDING = <<~JS
  function up(a,x){let n=+x; for(const v of a)n++; return n}
  function down(a,x){let n=+x; for(const v of a)n-=1; return n}
  let a=[1,2,3];
  for(let i=0;i<70;i++){up(a,i);down(a,i)}
  [up(a,2147483647),up(a,2**53),down(a,-(2**53)),1/up([],-0),
    up(a,1.2),down(a,NaN)].join('/')
JS
check_script("dense count preserves rounding", COUNT_ROUNDING, "2147483650/9007199254740992/-9007199254740992/-Infinity/4.2/NaN")

NESTED_ADDITION = <<~JS
  function scale(x){return (x+1)*2}
  function nested(a){let s=1; for(const v of a)s=(s+(v+1)*2)|0; return s}
  for(let i=0;i<70;i++){scale(i);nested([1,2])}
  let hint='';
  const obj = {[Symbol.toPrimitive](h){hint=h;return '4'}};
  [scale('4'),scale(obj),hint,nested([2,3,'4',5])].join('/')
JS
check_script("addition before numeric coercion", NESTED_ADDITION, "82/82/default/109")

ARRAY_CLOSE = <<~JS
  let closes=0;
  Object.getPrototypeOf([][Symbol.iterator]()).return = function(){ closes++; return {}; };
  function first(arr) { for (const x of arr) return x; }
  first([1,2,3]);
  closes
JS
check_script("custom array iterator return", ARRAY_CLOSE, "1")

LATE_CLOSE = <<~JS
  const ip = Object.getPrototypeOf([][Symbol.iterator]());
  let trace = '';
  function stop() { trace += this.next().value; return {}; }
  function f(a, mode) {
    for (const x of a) {
      if (mode) {
        ip.return = stop;
        if (mode === 2) throw 4;
        if (mode === 3) return;
        break;
      }
    }
  }
  function g(a) { let [x = (ip.return = stop, 1)] = a; return x; }
  for (let i=0; i<70; i++) { f([1,2], 0); g([1,2]); }
  for (let m=1; m<=3; m++) {
    try { f([1,m+1], m); } catch(e) { trace += '!'; }
    delete ip.return;
  }
  g([undefined,5]);
  delete ip.return;
  const sp = Object.getPrototypeOf(''[Symbol.iterator]());
  for (const c of '🌝A') { sp.return = stop; break; }
  trace
JS
check_script("return installed after opening an iterator", LATE_CLOSE, "23!45A")

CLOSE_ERRORS = <<~JS
  let trace = '';
  const ip = Object.getPrototypeOf([][Symbol.iterator]());
  ip.return = function() { trace += 'r'; throw 7; };
  function f(a, mode) {
    for (const x of a) {
      if (mode === 1) throw 3;
      if (mode === 2) break;
      if (mode === 3) { for(let i=0; i<100; i++) if(i===50) return i; }
    }
  }
  let a = [1];
  Object.defineProperty(a, 0, {get(){ throw 9; }});
  for (let i=0; i<60; i++) f([0], 0);
  for (let m=1; m<=4; m++) {
    try { f(m===4 ? a : [3], m); } catch(e) { trace += e; }
  }
  trace
JS
check_script("iterator close and error precedence", CLOSE_ERRORS, "r3r7r79")

CATCH_CLOSE = <<~JS
  let count=0;
  const it = {
    [Symbol.iterator]() {
      return {next(){return {value:1,done:false}}, return(){count++; throw 7}};
    }
  };
  function f() {
    try { for (const x of it) return 1; } catch(e) { count+=e; }
    return 'ok';
  }
  const first=f(), second=f();
  for(let i=0; i<50; i++) f();
  [first,second,f(),count].join(',')
JS
check_script("catch cancels pending return after IteratorClose throws", CATCH_CLOSE, "ok,ok,ok,424")

REGEXP_SUBJECT = <<~JS
  function matchlen(str) {
    const re = /([a-z]+)([0-9]+)/g;
    let m, n = 0;
    while ((m = re.exec(str)) !== null) n += m[2].length;
    return n;
  }
  for (let i=0; i<65; i++) matchlen("a12 b34");
  [matchlen("a12 b34"), matchlen("🌍a12"), matchlen("é f1234")].join(",")
JS
check_script("non-ASCII subject after warm regexp exec", REGEXP_SUBJECT, "4,2,4")

DESTRUCTURE = <<~JS
  function init(a){let x, y; [x=(Object.defineProperty(a,1,{get(){return 7}}),4), y]=a;return x+':'+y}
  function holes(a){let x, y; [x=(delete a[1],4),y]=a;return x+':'+y}
  Array.prototype[1]=9;
  [init([undefined,1]),holes([undefined,1])].join(',')
JS
check_script("getters and inherited holes during destructuring", DESTRUCTURE, "4:7,4:9")

# Fill and release a wide frame at the same call depth as a narrow frame.
names = []
512.times ->(i) names.push("v" + i.to_s + "={}")
wide = "function wide(){var " + names.join(",") + "; return v511;} function small(x){return x+1;}"
check_script("pool reuse", wide + "wide();wide();small(5);small(7)", "8")
dirty = [0]
WK_POOL.each ->(act)
  act.locals.each ->(x) dirty[0] += 1 if x != nil
check_result("no stale references in pooled registers", dirty[0].to_s, "0")

JS_GC_ON[0] = true
check_script("counted script view", "let a=new Uint8Array(4096),s=0;for(let i=0;i<a.length;i++){a\[i]=i;s+=a\[i]}s", "522240")
check_script("top level loop completion", "let s=0;for(let i=0;i<5000;i++){s+=i}", "12497500")
check_script("script accessor limit", "let a=new Uint8Array(1000),n=0;Object.defineProperty(a,'length',{get(){n++;return 83}});for(let i=0;i<a.length;i++)a\[i]=i;n", "84")
check_script("script view subarray length", "let x=new Uint8Array(1000).subarray(35,435),n=0;for(let i=0;i<x.length;i++){x\[i]=i;n+=x\[i]}n", "42936")
check_script("script changed length prototype", "let a=new Uint8Array(100),n=0;Object.defineProperty(Object.getPrototypeOf(Uint8Array.prototype),'length',{get(){n++;return 73}});for(let i=0;i<a.length;i++)a\[i]=i;n", "74")
check_script("script writes counter", "let s=0;for(let i=0;i<500;i++){s+=i;i+=1}s", "62250")
check_script("script deadline", "let s=0;for(let i=0;i<200000;i++)s+=i;s", "TimeoutError", true)
DEEP_GET = <<~JS
  function read(x){return x.value}
  let root={a:1,b:1,c:1,d:1,e:1,f:1,g:1,h:1,value:12};
  let mid=Object.create(root), a=Object.create(mid), b=Object.create({value:3});
  let values=[a,b,{value:2},Object.create(null)], log=[], sum=0;
  for(let i=0;i<4000;i++)sum+=read(values[i%4])||0;
  log.push(sum);root.value=13;log.push(read(a));mid.value=7;log.push(read(a));
  delete mid.value;log.push(read(a));delete root.value;log.push(read(a)===undefined);
  let count=0;Object.defineProperty(root,'value',{get(){count++;return this===a?22:1},configurable:true});
  log.push(read(a),read(a),count);
  Object.setPrototypeOf(a,new Proxy({},{get(o,k,r){return r===a?41:0}}));
  log.push(read(a));Object.setPrototypeOf(a,{value:42});log.push(read(a));
  values[3].value=4;log.push(read(values[3]));log.join('/')
JS
check_script("polymorphic inherited reads and invalidation", DEEP_GET, "17000/13/7/13/true/22/22/2/41/42/4")
check_script("inherited virtual function property", "function f(o){return o.length}let a=function(){},b=function(x,y){};let n=0;for(let i=0;i<2000;i++)n+=f(i%2?a:b);n", "2000")
check_script("missing then inherited", "function f(x){return x.later}let p={},o=Object.create(Object.create(p)),ok=true;for(let i=0;i<2000;i++)ok=ok&&f(o)===undefined;p.later=31;ok&&f(o)===31", "true")

check_script("nested member resolution", "let a={x:{y:{z:17}}}; function f(){return ()=>a.x.y.z}f()()", "17")
check_script("member arguments and super", "class A{get item(){return {x:7}}}class B extends A{v(){return super.item.x+arguments.length}}new B().v(1,2)", "9")
check_script("delimiter primaries", "const x=4;let p=(a,b)=>a?b:null; p(true,x)+p(1,2)", "6")
check_script("strict duplicate parameters", "let ok=false;try{eval('function f(a,b,c,a){\"use strict\";return 1}')}catch(e){ok=e instanceof SyntaxError}ok", "true")
check_script("default and destructuring", "function pick({v},x=v){return x}pick({v:9})", "9")

JS_PROF_ERRS["reset probe"] = 1
JS_PROF_FUNCS["reset probe"] = []
js_prof_reset()
check_result("reset both profiler tables", (JS_PROF_FUNCS.size + JS_PROF_ERRS.size).to_s, "0")

SPREAD_COPY = <<~JS
  let log=[], key=Symbol(), src={get x(){log.push(1);return 20},[key]:4};
  Object.defineProperty(src,'hidden',{value:3});
  Object.defineProperty(src,'__proto__',{value:5,enumerable:true});
  let mark=n=>(log.push(n),n);
  function merge(v,t){return {a:mark(0),...v,x:mark(2),...t,b:mark(3)}}
  for(let i=0;i<500;i++)merge({x:14},{z:i});
  log=[]; let a=merge(src,null), result=[log.join(''),a.x,a[key],a.hidden===undefined,a.__proto__,Object.getPrototypeOf(a)===Object.prototype];
  log=[];try{merge({get x(){throw 7}},null)}catch(e){result.push(log.join(''),e)}
  result.push(merge('xy',{x:9})[1],merge(undefined,{x:9}).x);
  result.join('/')
JS
check_script("object spread evaluation and definitions", SPREAD_COPY, "0123/2/4/true/5/true/0/7/y/9")
check_script("large spread with optional fields", "function model(v){return {a:1,b:2,c:3,d:4,e:5,f:6,g:7,h:8,i:9,...v,y:v?.x??12}}let n=0;for(let i=0;i<500;i++){let v=model(i%2?{x:3,h:2}:null);n+=v.h+v.y}n", "6250")
check_script("spread captured source", "function make(v){return ()=>({...v,y:v.x+1})}let f=make({x:1}),n=0;for(let i=0;i<500;i++)n+=f().y;n", "1000")

POLY_JOBS = <<~JS
  let p={read(){return this.v}}, q={read(){return this.v+1}};
  function send(o){return o.read()}
  let a=Object.create(p);a.v=1;
  for(let i=0;i<150;i++)send(a);
  let total=0, chain=Promise.resolve();
  for(let i=0;i<6;i++){
    let o=Object.create(i%2?p:q);o.v=i;o["key"+i]=i;
    chain=chain.then(()=>{for(let j=0;j<50;j++)total+=send(o)});
  }
  chain.then(()=>{
    p.read=function(){return 15};
    let old=send(a); a.read=function(){return 16};
    globalThis.answer=[total,old,send(a)].join("/");
  })
JS
# A fresh native array can carry the same header flag as an arena
# allocation. Splice and dense append must keep its slots out of
# an arena's list of overflow storage, even when an arena is active.
arena_before = JS_ARENA_EXT_ARRS.size
plain = js_arr2_fast(1, 2)
check_result("heap array outside arena", js_arena_array?(plain), false)
js_append_dense(plain, js_arr2_fast(3, 4))
js_arena_enter(true)
check_result("heap array inside arena", js_arena_array?(plain), false)
local_arr = js_arena_alloc_arr0_slow()
check_result("slab array", js_arena_array?(local_arr), true)
js_append_dense(local_arr, plain)
js_arena_push_one(local_arr, 5)
check_result("slab array growth", local_arr[4], 5)
check_result("no heap buffers retained", JS_ARENA_EXT_ARRS.size, arena_before)
js_arena_leave()
check_result("heap array after arena exit", plain[3], 4)

cold = JS:Code.new("cold", 0, -1, 0)
cold.node = JaFunc.new(nil, nil, 0)
cold.node.code = cold
hot = JS:Code.new("hot", 0, -1, 0)
hot.node = JaFunc.new(nil, nil, 0)
hot.node.code = hot
15.times -> jit_note_bail(hot)
check_result("speculation before threshold", jit_no_param_spec?(hot.node), false)
jit_note_bail(hot)
check_result("speculation after threshold", jit_no_param_spec?(hot.node), true)
check_result("unrelated function still specializes", jit_no_param_spec?(cold.node), false)
check_result("no feedback allocation on cold code", cold.jit_feedback == nil, true)

jobs_realm = js_new_realm(nil)
js_run_script(POLY_JOBS, "polymorphic calls in jobs")
jobs_realm.run_jobs
check_result("polymorphic calls in jobs", js_to_string(js_run_script("answer", "result")), "900/15/16")
js_run_script("globalThis.rejected = Promise.reject(42)", "parent rejection")
frame_realm = js_new_realm(nil)
check_result("separate agent has no pending rejection", js_unhandled().size, 0)
js_run_script("Promise.reject(19)", "frame rejection")
frame_realm.share_jobs(jobs_realm)
check_result("shared checkpoint includes both rejections", jobs_realm.unhandled.size, 2)
js_gc_remove_realm(frame_realm)
JS_REALM[0] = jobs_realm
js_run_script("rejected.catch(()=>{})", "handle one rejection")
jobs_realm.run_jobs
check_result("other rejection still pending", js_unhandled().size, 1)
js_unhandled().clear
js_gc_remove_realm(jobs_realm)

# Non-registered Special objects have no dead token in the allocation
# table. A live registry survives, then disappears with its realm.
wrealm = js_new_realm(nil)
js_gc_collect()
nreg = JS_GC_FIN_REGS.size
nwr = JS_GC_WEAK_REFS.size
js_run_script("globalThis.target={};globalThis.ref=new WeakRef(target);globalThis.registry=new FinalizationRegistry(()=>{});registry.register(target,42)", "registry")
js_gc_collect()
check_result("live registry", JS_GC_FIN_REGS.size, nreg + 1)
check_result("live weak reference", JS_GC_WEAK_REFS.size, nwr + 1)
js_gc_remove_realm(wrealm)
js_gc_collect()
check_result("closed registry", JS_GC_FIN_REGS.size, nreg)
check_result("closed weak reference", JS_GC_WEAK_REFS.size, nwr)

# A live registry slot can follow several dead slots and duplicates.
# Native collection may reclaim unreachable objects between JS cycles.
js_gc_collect()
compact_n = JS_GC_HEAP.size
compact_root = []
js_gc_add_root(compact_root)
js_gc_reg([])
compact_live = js_gc_reg([42])
js_gc_reg(compact_live)
compact_root.push(compact_live)
js_gc_collect()
check_result("registry compacts duplicates", JS_GC_HEAP.size, compact_n + 1)
GC.collect if JS_NATIVE_HEAP
check_result("moved slot remains reachable", JS_GC_HEAP.last[0], 42)
js_gc_remove_root(compact_root)
js_gc_collect()
check_result("removed root drops slot", JS_GC_HEAP.size, compact_n)

owner = js_new_realm(nil)
json_text = "{\"x\": 7}"
value = js_json_parse(json_text, nil)
check_result("JSON in first realm", js_json_stringify(value, nil, nil), "{\"x\":7}")
other = js_new_realm(nil)
v2 = js_json_parse(json_text, nil)
check_result("JSON in second realm", js_json_stringify(v2, nil, nil), "{\"x\":7}")
check_result("realm-local JSON prototype", v2.shape.proto == other.object_proto, true)
check_result("realm-local JSON plans", !wk_same?(owner.json_parse_plans, other.json_parse_plans), true)
check_result("realm-local JSON parser", !wk_same?(owner.json_parser, other.json_parser), true)
check_result("realm-local JSON writer", !wk_same?(owner.json_writer, other.json_writer), true)
other.poly_counts[hot.node] = [1]
other.poly_jit_counts[hot.node] = [[], i64[4]]
js_gc_remove_realm(other)
check_result("closed method profiles", other.poly_counts.size + other.poly_jit_counts.size, 0)
check_result("closed JSON profiles", other.json_parse_plans == nil && other.json_parser == nil && other.json_writer == nil, true)
JS_REALM[0] = owner
JS_FIRST_REALM[0] = owner
js_gc_collect()
roots = JS_GC_REALMS.size
shapes = JS_ROOTS.size
protos = JS_ROOT_KEEP.size
10.times -> JS.eval("globalThis.data = {x:1}; data.x")
JS.eval("new Map(); new Date(); new Set(); 42")
JS_UNSHIPPED_PROPOSALS[0] = true
JS.eval("new ShadowRealm().evaluate('42')")
JS_UNSHIPPED_PROPOSALS[0] = false
begin
  JS.eval("throw 42")
rescue ex
  check_result("scalar throw", js_to_string(ex.value), "42")
js_gc_collect()
check_result("temporary realms released", (JS_GC_REALMS.size - roots).to_s, "0")
check_result("prototype caches released", (JS_ROOTS.size - shapes).to_s, "0")
check_result("prototype keep list released", (JS_ROOT_KEEP.size - protos).to_s, "0")
check_result("caller restored", JS_REALM[0] == owner && JS_FIRST_REALM[0] == owner, true)
JS.eval("globalThis.answer = 42", "setup", owner)
check_result("caller-owned globals", js_to_string(JS.eval("answer", "read", owner)), "42")
check_result("caller-owned realm retained", JS_GC_REALM_SET.has_key?(owner), true)

escaped = JS.eval("globalThis.answer=42; () => answer")
js_gc_collect()
check_result("returned closure retained", js_to_string(js_call_arr(escaped, nil, JS_NO_ARGS)), "42")
js_gc_remove_realm(escaped.code.realm)
begin
  JS.eval("throw {answer: 42}")
rescue ex
  js_gc_collect()
  check_result("thrown object retained", js_to_string(jget(ex.value, "answer")), "42")
  js_gc_remove_realm(JS_GC_REALMS.last) if JS_GC_REALMS.size > roots
js_gc_remove_realm(owner)

# js_module_evaluate throws what a module's evaluation throws.
+ ProbeModuleHost
  -> resolve(spec, base)
    spec
  -> load(url)
    url == "bad" ? "throw new Error('broken module')" : "export const a = 1"

module_realm = js_new_realm(nil)
JS_REALM[0] = module_realm
JS_MODULE_HOST[0] = ProbeModuleHost.new
["good", "bad"].each ->(url)
  got = "evaluated"
  begin
    js_module_evaluate(js_module_get(url))
  rescue ex
    got = js_to_string(jget(ex.value, "message"))
  check_result("module [url]", got, url == "bad" ? "broken module" : "evaluated")
JS_MODULE_HOST[0] = nil
js_gc_remove_realm(module_realm)

<< "[PROBE_COUNTS[1]] of [PROBE_COUNTS[0]] probes failed"
exit(1) if PROBE_COUNTS[1] != 0
