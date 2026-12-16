# spec: compiled -- JS VM, native ARM64 and GC regression checks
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
jobs_realm = js_new_realm(nil)
js_run_script(POLY_JOBS, "polymorphic calls in jobs")
jobs_realm.run_jobs
check_result("polymorphic calls in jobs", js_to_string(js_run_script("answer", "result")), "900/15/16")
js_gc_remove_realm(jobs_realm)

owner = js_new_realm(nil)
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

<< "[PROBE_COUNTS[1]] of [PROBE_COUNTS[0]] probes failed"
exit(1) if PROBE_COUNTS[1] != 0
