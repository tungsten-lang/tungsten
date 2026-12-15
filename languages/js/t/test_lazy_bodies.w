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
js_run_script("globalThis.side=0")
forbidden = ["function no(x=1){'use strict';function inner(){return x}}", "function no(x){var enum=2;return x}", "function no(a){return a+;}", "function no(a){return a?a;}", "function no(x){var q=;return x}", "function no(a){let a;return a}", "function no(x){return x+bad(}", "'use strict';function no(x,x){return x;}", "function no(x){'use strict';var eval=1;return x}"]
forbidden.each ->(code) check_early_error(prefix + code)
check_early_error(prefix + "side=1;function oops(x){ return x + ; }")
check_leaf(js_to_string(js_run_script("side")) == "0", "early error before execution")
js_run_module(prefix + "export function exported(x){return x+5} globalThis.answer=exported(37)", "https://example.test/leaf.js")
check_leaf(js_to_string(js_run_script("answer")) == "42", "module")
js_gc_remove_realm(realm)
<< "Lazy function checks passed"
