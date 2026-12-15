# Run with BLADE_JS_LAZY=1 on the default engine, the eager VM and the
# interpreter. Run again with the flag unset to check the eager fallback.
use ../js

-> check_leaf(ok, label)
  raise "Failed: " + label if !ok

-> check_early_error(src)
  rejected = false
  begin
    js_run_script(src, "early")
  rescue ex
    rejected = ex.is_a?(JS:Throw) && js_inspect(ex.value, 1, []).index("SyntaxError") != nil
  check_leaf(rejected, src.slice(0, 60))

realm = js_new_realm(nil)
prefix = "/*" + Array.new(4096, " ").join("") + "*/"
src = prefix + "function leaf(x){var a=x+1;return a>2?a:0;}function cold(x){return x.value;} leaf"
f = js_run_script(src, "lazy")
lazy = WK_LAZY_BODIES[0] && JS_SIMD_LEX[0]
check_leaf(!lazy || f.code.node.node.c.is_a?(JsLazyBody), "pending body")
check_leaf(js_to_string(js_run_script("leaf.length + ':' + leaf.name")) == "1:leaf", "name and length")
check_leaf(wk_fn_source(f) == "function leaf(x){var a=x+1;return a>2?a:0;}", "source")
check_leaf(js_to_string(js_run_script("leaf(3)+leaf(5)+leaf(1)")) == "10", "local var")
check_leaf(f.code.node.node.c == nil && f.code.node.node.b != nil, "materialized")
check_leaf(js_to_string(js_run_script("cold({value: 17})")) == "17", "member")
check_leaf(js_to_string(js_run_script(prefix + "function make(v){return function add(x){return x+v}}make(3)(5)")) == "8", "capture")
check_leaf(js_to_string(js_run_script(prefix + "function plus(x){return arguments.length+x}plus(8,2)")) == "10", "arguments")
check_leaf(js_to_string(js_run_script(prefix + "function p(a=5){return a*2}p()")) == "10", "default")
check_leaf(js_to_string(js_run_script(prefix + "function p2(a){return\na+1}p2(7)")) == "undefined", "automatic semicolon")
check_leaf(js_to_string(js_run_script(prefix + "function outer(){let q=9;return x=>{return x+q}}outer()(4)")) == "13", "arrow capture")
check_leaf(js_to_string(js_run_script(prefix + "function f3(a){return a*3}let v3=0;for(let i=0;i<500;i++) v3+=f3(i);v3")) == "374250", "repeated calls")
check_leaf(js_to_string(js_run_script(prefix + "function strictTail(){'use strict';return tail(9)}function tail(x){return x-2}strictTail()")) == "7", "tail")
check_leaf(js_to_string(js_run_script(prefix + "function f4(a){return a+1}new f4(1) instanceof f4")) == "true", "constructor")
check_leaf(js_to_string(js_run_script(prefix + "function f5(a){return a+1}function test(){return f5(4)}test()")) == "5", "nested dispatch")
check_leaf(js_to_string(js_run_script(prefix + "function f6(a){return a+1}function f7(a){return a+3}f6(1)+f7(5)")) == "10", "adjacent")
check_leaf(js_to_string(js_run_script(prefix + "function dyn(){eval('var y=2');return function(x){var a=x+3;return a}}dyn()(4)")) == "7", "dynamic parent")
check_leaf(js_to_string(js_run_script(prefix + "var ar=x=>{var a=x+1;return a};ar(6)")) == "7", "block arrow")
check_leaf(js_to_string(js_run_script(prefix + "function duplicate(a,a){var a=a+1;return a}duplicate(3,7)")) == "8", "duplicate parameters")
check_leaf(js_to_string(js_run_script(prefix + "function withChild(x=1){function c(){'use strict';return 3}return x+c()}withChild()")) == "4", "nested strict directive")
unary = js_run_script(prefix + "function select(x){return !x?'none':typeof x}select")
check_leaf(!lazy || unary.code.node.node.c.is_a?(JsLazyBody), "pending unary")
check_leaf(js_to_string(js_run_script("select(0)+select(4)")) == "nonenumber", "unary and literal")
check_leaf(js_to_string(js_run_script(prefix + "function neg(v){return ~-v}neg(3)")) == "2", "unary chain")
check_early_error(prefix + "function no(x){return !;}")
check_early_error(prefix + "function no(x){return -x**2;}")
check_early_error(prefix + "function no(x){return 2abc;}")
check_leaf(js_to_string(js_run_script(prefix + "function a($){let _=1;return function(b){return function(){return $+b+_+$}}}a(2)(3)()")) == "8", "transitive captures")
js_run_script("globalThis.side=0")
forbidden = ["function no(x=1){'use strict';function inner(){return x}}", "function no(x){var enum=2;return x}", "function no(a){return a+;}", "function no(a){return a?a;}", "function no(x){var q=;return x}", "function no(a){let a;return a}", "function no(x){return x+bad(}", "'use strict';function no(x,x){return x;}", "function no(x){'use strict';var eval=1;return x}"]
forbidden.each ->(code) check_early_error(prefix + code)
check_early_error(prefix + "side=1;function oops(x){ return x + ; }")
check_leaf(js_to_string(js_run_script("side")) == "0", "early error before execution")
js_run_module(prefix + "export function exported(x){return x+5} globalThis.answer=exported(37)", "https://example.test/leaf.js")
check_leaf(js_to_string(js_run_script("answer")) == "42", "module")
# Native iterator and descriptor checks
check_leaf(js_to_string(js_run_script("Array.from('abc'.split('').entries()).join(':')")) == "0,a:1,b:2,c", "entries")
check_leaf(js_to_string(js_run_script("(()=>{let a=Array.of(1,2),i=a.values();return Array.from(i,x=>{if(x===1)a.push(3);return x}).join('')+i.next().done})()")) == "123true", "live array iterator")
check_leaf(js_to_string(js_run_script("(()=>{let i=Array.of(1,2).values(),n=i.next,reads=0;i.next=function(){reads++;return n.call(this)};return Array.from(i).join('')+reads})()")) == "123", "overridden next")
check_leaf(js_to_string(js_run_script("(()=>{let i=Array.of(1,2).keys(),closed=0;i.return=()=>{closed++;return {}};try{Array.from(i,()=>{throw 1})}catch{}return closed})()")) == "1", "iterator close")
check_leaf(js_to_string(js_run_script("(()=>{let p={get x(){return this.z},a:2},o=Object.create(p);o.z=5;let n=o.x;for(let i=0;i<100;i++)o\['k'+i]=i;Object.defineProperty(o,'x',{get(){return this.z+1}});return n+o.x+o.a})()")) == "13", "shape and dictionary accessors")
check_leaf(js_to_string(js_run_script("(()=>{let p={x:4,get y(){return this.x+1},set z(v){this.x=v}};let o=Object.create(p);let a=o.y;o.z=7;let b=o.y;Object.defineProperty(p,'y',{value:12});return a+':'+b+':'+o.y+':'+p.x})()")) == "5:8:12:4", "prototype descriptor and receiver")
check_leaf(js_to_string(js_run_script("(()=>{let p={};Object.defineProperty(p,'x',{value:7});let o=Object.create(p);o.x=11;let q={x:2};Reflect.set(q,'x',3,o);return o.x+':'+q.x+':'+Object.hasOwn(o,'x')})()")) == "3:2:true", "inherited and explicit receiver writes")
check_leaf(js_to_string(js_run_script("(()=>{let o={x:2,y:3};function read(a){return a.x}let n=read(o);Object.defineProperty(o,'x',{get(){return ++this.y}});n+=read(o)+read(o);delete o.x;return n+':'+typeof read(o)})()")) == "11:undefined", "data slot becomes accessor and disappears")
check_leaf(js_to_string(js_run_script("(()=>{let i=Array.of(1,2,3).values(),n=0;return Array.from(i,v=>{if(v===1){n=i.next().value;i.next=()=>{throw 1}}return v}).join('')+':'+n})()")) == "13:2", "next captured across reentrant steps")
js_gc_remove_realm(realm)
<< "Lazy function checks passed"
