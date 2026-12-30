# tungsten/languages/js/js.w — Tungsten's canonical ECMAScript 2025 JavaScript engine.
#
# Complete pure-Tungsten JS runtime with:
#   - NEON SIMD Lexer (t/lexer_simd.w) & ECMAScript 2025 Parser / Analyzer
#   - Tier 0 AST evaluator + stackless coroutine state-machine (sm_coro.w)
#   - Tier 1 speculative ARM64 JIT + OSR + ARM64 RegExp JIT + WIRE-to-ARM64 NEON/Metal swizzler
#   - Precise mark-sweep garbage collector (gc.w)
#   - Full ES2025 standard library (Promises, Modules, TypedArrays, Intl, Temporal, ShadowRealm)
#
# High-level API:
#   JS.eval("1 + 2 * 3")            # => 7.0 (auto-creates a default realm)
#   JS.new_realm(host = nil)        # => JS:Realm
#   js_new_realm(host) / js_run_script(src, name) / realm.run_jobs

# Inline-cache words for compiled code; declared ahead of the runtime, whose fast paths
# read it (tier 0 keeps its caches on the syntax tree instead).
JS_IC = i64[8]

use main
use units
use unit_rt
use walk
use wkvm
use sm_coro
use module
use jit_mem
use arm64
use regexp_jit
use jit_rt
use jit_analyze
use jit_shared
use jit
use gc
use profile
use compat
use unitcache
use t/compiler

# A function a loaded unit, JS->Tungsten kernel (BLADE_JS_TUNGSTEN=1), or the in-process
# ARM64 JIT compiled runs natively; the rest run in tier 0.
-> js_dispatch_in_realm(c, f, this, argc, a0, a1, a2, a3, more)
  c = c ## JS:Code
  if (c.flags & CODE_CLASS) != 0 && JS_NEW_TARGET[0] == nil
    js_throw_type("Cannot call a class constructor " + c.name.to_s + " without |new|")
  # Materialize before a compiler examines the body or enters its VM.
  if (c.flags & CODE_LAZY) != 0
    wk_resume_leaf(c.node)
  tail_ok = !c.node.is_a?(JaFunc) || !c.node.has_tail || JS_CALL_DEPTH[0] < 64
  if JS_PROF_ON[0]
    is_j = JS_DEADLINE_SEC[0] <= ~0.0 && (c.entry != 0 || (c.jit_fp != 0 && tail_ok))
    pfr = js_prof_enter(c, is_j)
    r = nil
    begin
      if JS_DEADLINE_SEC[0] <= ~0.0
        if JST_ENABLED[0]
          jr = jst_try_dispatch(c, argc, a0, a1, a2, a3, more)
          if jr != JS_HOLE
            return jr
        if c.entry != 0
          return js_unit_enter(c, f, this, argc, a0, a1, a2, a3, more)
        if c.jit_fp != 0 && tail_ok
          return jit_enter_fn(c, f, this, argc, a0, a1, a2, a3, more)
      r = wk_call(f, this, argc, a0, a1, a2, a3, more)
    ensure
      js_prof_leave(pfr)
    return r
  if JS_DEADLINE_SEC[0] <= ~0.0
    if JST_ENABLED[0]
      jr = jst_try_dispatch(c, argc, a0, a1, a2, a3, more)
      return jr if jr != JS_HOLE
    return js_unit_enter(c, f, this, argc, a0, a1, a2, a3, more) if c.entry != 0
    if c.jit_fp != 0 && tail_ok
      return jit_enter_fn(c, f, this, argc, a0, a1, a2, a3, more)
  wk_call(f, this, argc, a0, a1, a2, a3, more)

-> js_dispatch(i, f, this, argc, a0, a1, a2, a3, more)
  c = f.code ## JS:Code
  fr = c.realm
  if fr != nil && fr != JS_REALM[0]
    prev = JS_REALM[0]
    JS_REALM[0] = fr
    res = nil
    begin
      res = js_dispatch_in_realm(c, f, this, argc, a0, a1, a2, a3, more)
    rescue ex
      JS_REALM[0] = prev
      raise ex
    JS_REALM[0] = prev
    return res
  js_dispatch_in_realm(c, f, this, argc, a0, a1, a2, a3, more)

WK_PRE_RUN[0] = ->(an) jsu_on_script(an)

# Convenience facade on the JS module namespace for standalone Tungsten scripts.
+ JS
  -> .new_realm(host = nil)
    js_new_realm(host)

  -> .eval(src, name = "<eval>", realm = nil)
    prev = JS_REALM[0]
    first = JS_FIRST_REALM[0]
    multi = JS_MULTI_REALM[0]
    r = realm
    out = nil
    begin
      r = js_new_realm(nil) if r == nil
      JS_REALM[0] = r
      out = js_run_script(src, name)
      # The JS collector cannot see a Tungsten local during the job drain.
      r.eval_result = out if realm == nil && js_object?(out)
      r.run_jobs
    rescue ex
      out = ex.is_a?(JS:Throw) ? ex.value : nil
      raise ex
    ensure
      # An implicit realm owns a single escaping result, including a throw.
      # Scalars can outlive it. Explicit realms belong to their callers.
      if realm == nil && r != nil
        if js_object?(out)
          r.eval_result = out
        else
          # Sibling realms of this evaluation share its private host.
          if JS_MULTI_REALM[0]
            i = JS_GC_REALMS.size - 1
            while i >= 0
              child = JS_GC_REALMS[i]
              break if child == r
              js_gc_remove_realm(child) if wk_same?(child.host, r.host)
              i -= 1
          js_gc_remove_realm(r)
          JS_FIRST_REALM[0] = first
          JS_MULTI_REALM[0] = multi
      JS_REALM[0] = prev
    out
