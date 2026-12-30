# tier0/walk — tier 0: a tree-walking interpreter over the analysed JsNode AST.
#
# It shares everything with tier 1 but the control flow: the analysis (analyze.w) owns the
# binding layout — locals live in the activation's array at their binding's lidx, captured
# bindings in JS:Env slots, globals in cells — and every operation calls the same runtime
# functions compiled code calls. So a function object made here can be called by compiled
# code and the reverse, over the same environments. Nothing is allocated per node.
#
#   wk_run(src, url)             # parse, analyse and run a classic script
#
# Completion: a statement leaves act.sig set to WK_BREAK / WK_CONTINUE / WK_RETURN (with
# act.label, act.rv); throw is a Tungsten raise of JS:Throw.

use parser
use analyze

WK_NONE = 0
WK_BREAK = 1
WK_CONTINUE = 2
WK_RETURN = 3

+ WkAct
  rw :strict
  rw :f, :fobj, :fe, :this, :locals, :env, :argc, :args, :nt, :sig, :label, :rv, :env_at_entry, :coro, :pos, :caller, :a0, :a1, :a2, :a3, :disp

  -> new(@f, @fobj, @fe, @this, n)
    @pos = 0
    @caller = nil
    @locals = Array.new(n, nil)
    @strict = @f != nil && @f.strict
    @env = @fe
    @argc = 0
    @args = nil
    @a0 = nil
    @a1 = nil
    @a2 = nil
    @a3 = nil
    @nt = nil
    @sig = 0
    @label = nil
    @rv = nil
    @env_at_entry = nil
    @coro = nil
    @disp = nil

  -> reset(f, fobj, fe, this, n)
    @f = f
    @strict = f != nil && f.strict
    @fobj = fobj
    @fe = fe
    @this = this
    @env = fe
    @argc = 0
    @args = nil
    @a0 = nil
    @a1 = nil
    @a2 = nil
    @a3 = nil
    @nt = nil
    @sig = 0
    @label = nil
    @rv = nil
    @env_at_entry = nil
    @coro = nil
    @disp = nil
    @pos = 0
    @caller = nil
    l = @locals
    # A released activation's locals are already clear.
    while l.size < n
      l.push(nil)
    self

  # A call's arguments and caller (wk_vm_invoke), with the environment it enters on.
  -> args_in(argc, a0, a1, a2, a3, caller)
    @argc = argc
    @a0 = a0
    @a1 = a1
    @a2 = a2
    @a3 = a3
    @caller = caller
    self

# Activations are reused: a call takes one from the pool and returns it when it returns
# normally (an exception leaves it to be dropped). Nothing else ever holds an activation.
# TODO(js-aot): per thread once workers run tier 0.
WK_POOL = []

-> wk_act(f, fobj, fe, this, n)
  f = f ## JaFunc
  if WK_POOL.size > 0
    a = WK_POOL.pop ## WkAct
    return a.reset(f, fobj, fe, this, n)
  WkAct.new(f, fobj, fe, this, n)

-> wk_release(act)
  act = act ## WkAct
  if WK_POOL.size < 256
    # Read the final register count: the VM can compile on this call.
    # A walker frame may also have received an OSR result at nlocals.
    f = act.f ## JaFunc
    l = act.locals
    # A throwing proper tail call can already have restored its caller's
    # realm. Use the activation's own capacity for a linked frame.
    used = l.size
    if !f.analysis.image
      vc = f.vm
      used = vc != nil && vc != false ? vc.nregs : f.nlocals + 1
    wk_clear_locals(l, used < l.size ? used : l.size)
    act.reset(nil, nil, nil, nil, 0)
    WK_POOL.push(act)
  nil

# The JS:Code of an analysed function (one per function per script; index -1: tier 0).
-> wk_code(jf)
  c = jf.code
  if c == nil
    gen = jf.node.has?(F_GENERATOR)
    asy = jf.node.has?(F_ASYNC)
    ctor = !jf.arrow && !jf.script && (jf.method_kind == nil || jf.class_ctor) && !jf.field_init && !gen && !asy
    flags = (jf.strict ? CODE_STRICT : 0) + (jf.arrow ? CODE_ARROW : 0) + (jf.method_kind != nil || jf.node.has?(F_METHOD) ? CODE_METHOD : 0) + (ctor ? CODE_CTOR : 0) + (jf.class_ctor ? CODE_CLASS : 0) + (jf.class_ctor && jf.derived ? CODE_DERIVED : 0) + (gen ? CODE_GEN : 0) + (asy ? CODE_ASYNC : 0)
    flags = flags | CODE_LAZY if jf.node.b == nil && jf.node.c.is_a?(JsLazyBody)
    c = JS:Code.new(jf.name, jf.nparams, -1, flags)
    c.node = jf
    c.realm = js_realm()
    # Kernel dispatch accepts only loops or straight-line BigInt
    # operations with indexed reads. Skip building the eligibility
    # tables on first call when neither can be present. A lazy body
    # has not yet had its statement and expression walks.
    c.jst_state = -1 if jf.spec || ((flags & CODE_LAZY) == 0 && !jf.body_loop && !jf.body_bigint)
    jf.code = c
  c

# ---- running scripts ----

# ->(analysis) called before a script (not eval code) runs, with its analysis.
WK_PRE_RUN = [nil]

# Optional host hook for pre-parsed JS AST + JaAnalysis caching (used by blade/frameworks):
#   WK_PARSE_CACHE_HOOK[0] = ->(src, url) returns [prog, an] or nil
#   WK_PARSE_CACHE_HOOK[1] = ->(src, url, pair, parse_ms) stores [prog, an]
WK_PARSE_CACHE_HOOK = [nil, nil]

# Only the runtime parser may leave validated leaf bodies pending.
# AOT units and host parse caches require a fully materialized tree.
# Opt in for experiments. Pre-parsing and first-call materialization
# can cost more than eager analysis on frequently invoked functions.
WK_LAZY_BODIES = [Env.get("BLADE_JS_LAZY", "0") == "1" && Env.get("BLADE_JS_UNITS", "0") != "1"]

-> wk_resume_leaf(jf)
  lz = jf.node.c
  a = jf.analysis
  # Keep absolute positions, but do not tokenize the entire source again.
  p = JsParser.new("", lz.module)
  p.src = a.src
  body = p.parse_lazy_body(lz)
  a.resume_leaf(jf, body)
  jf.code.flags = jf.code.flags - CODE_LAZY
  r = JS_REALM[0]
  r.lazy_body_hook.call(0) if r != nil && r.lazy_body_hook != nil
  nil

# Templates contain only parser output. Analysis mutates nodes, fills
# binding caches and attaches native code. Never analyse a template in
# place, even for its first execution. Preserve shorthand key aliases.
+ JsScriptTemplate
  ro :nodes

  -> new(@src, @program, @features, @nodes)
    nil

  -> instantiate(text)
    return nil if @features != JS_NON_SAFARI_FEATURES[0] || text != @src || WK_LAZY_BODIES[0]
    copy_syntax(@program, 0)

  -> copy_syntax(v, depth)
    return v if v == nil
    if v.is_a?(JsNode)
      raise "Deep syntax template" if depth > 192
      a = copy_syntax(v.a, depth + 1)
      b = wk_same?(v.b, v.a) ? a : copy_syntax(v.b, depth + 1)
      n = JsNode.new(v.kind, v.pos, v.fin, v.str, a, b, copy_syntax(v.c, depth + 1), copy_syntax(v.list, depth + 1), v.flags)
      n.d = copy_syntax(v.d, depth + 1) if v.d != nil
      return n
    if v.is_a?(Array)
      out = []
      i = 0
      while i < v.size
        out.push(copy_syntax(v[i], depth + 1))
        i += 1
      return out
    v

# Speculation never reports a syntax error or invokes a page callback.
# The real parser will report any failure at the script's normal turn.
-> wk_prepare_script(src)
  return nil if WK_LAZY_BODIES[0] || JS_UI_PUMP_HOOK[0] != nil || WK_PARSE_CACHE_HOOK[0] != nil
  p = JsParser.new(src, false)
  begin
    program = p.parse_program()
    JsScriptTemplate.new(src, program, JS_NON_SAFARI_FEATURES[0], p.count)
  rescue e
    nil
  ensure
    p.release_simd_lex

# The worker hands an analysis to a single renderer invocation. The owner
# validates literals before it can publish a candidate or install bindings.
+ JsPreparedScript
  -> new(@src, @analysis, @features)
    nil

  -> take_analysis(text)
    an = @analysis
    @analysis = nil
    return nil if an == nil || @features != JS_NON_SAFARI_FEATURES[0] || WK_LAZY_BODIES[0] || text != @src
    return nil if WK_PARSE_CACHE_HOOK[0] != nil || WK_PARSE_CACHE_HOOK[1] != nil
    an.validate_classic()

# Initialise the lexer's two lazy Unicode tables on the owning thread.
-> wk_can_prepare_classic?
  return false if WK_LAZY_BODIES[0] || WK_PARSE_CACHE_HOOK[0] != nil || WK_PARSE_CACHE_HOOK[1] != nil
  rx_rtab_get(JS_RX_ID_START_IDX)
  rx_rtab_get(JS_RX_ID_CONT_IDX)
  true

-> wk_prepare_classic(src, for_image = nil)
  for_image = for_image == nil ? wk_auto_image?(src) : (for_image && WK_SCRIPT_CACHE_ON && JS_NATIVE_HEAP && src.size <= WK_SCRIPT_MAX)
  features = JS_NON_SAFARI_FEATURES[0]
  p = JsParser.new(src, false, true)
  p.image_entry = JsScriptSeal.new if for_image
  begin
    an = JaAnalysis.new(p.parse_program(), false)
    an.image_refs = [] if for_image && p.count <= WK_SCRIPT_MAX_NODES
    return nil if !an.prepare_classic()
    JsPreparedScript.new(src, an, features)
  rescue e
    nil
  ensure
    p.release_simd_lex

use script_cache

# Run a script (mode nil), indirect eval code (:eval) or the source new Function builds.
# Returns the completion value of the last expression statement.
-> wk_run(src, url, mode = nil, template = nil)
  prog = nil
  an = nil
  prof = JS_PROF_ON[0]
  p_parse_ms = ~0.0
  p_an_ms = ~0.0
  p_dw_parse = 0
  p_dw_an = 0
  if mode == nil && WK_PARSE_CACHE_HOOK[0] != nil
    hit = WK_PARSE_CACHE_HOOK[0].call(src, url)
    if hit != nil && hit[1] != nil && hit[1].funcs != nil && hit[1].funcs.size > 0 && hit[1].funcs[0] != nil
      prog = hit[0]
      an = hit[1]
  if an == nil
    owner = JS_REALM[0]
    timing = owner == nil ? nil : owner.script_timing_hook
    cache = mode == nil ? wk_script_cache(owner, src, true) : nil
    t_parse0 = (prof || timing != nil || (WK_PARSE_CACHE_HOOK[1] != nil && mode == nil)) ? clock() : ~0.0
    w_p0 = prof ? js_prof_w_live() : 0
    # Large script AST + semantic analysis allocates almost 100% live nodes until done;
    # pause Tungsten GC during parse+analyze to avoid stop-the-world cycles walking live ASTs.
    pause_gc = src.size >= 65536 && GC.enabled?
    GC.disable if pause_gc
    begin
      p = nil
      if cache != nil
        an = cache.link(owner, src, url)
        prog = an.program if an != nil
      if prog == nil && template != nil && mode == nil
        begin
          if template.is_a?(JsPreparedScript)
            an = template.take_analysis(src)
            prog = an.program if an != nil
          else
            prog = template.instantiate(src)
        rescue e
          # Reproduce the first error in normal parser/analysis order.
          prog = nil
          an = nil
      if prog == nil
        p = JsParser.new(src, false)
        p.image_entry = JsScriptSeal.new if cache != nil
        p.lazy = WK_LAZY_BODIES[0] && mode == nil && src.size >= 4096 && WK_PARSE_CACHE_HOOK[0] == nil && WK_PARSE_CACHE_HOOK[1] == nil
        begin
          prog = p.parse_program()
        rescue e
          p.release_simd_lex
          js_throw(wk_syntax_error(p, e))
        p.release_simd_lex
      t_an0 = (prof || timing != nil) ? clock() : ~0.0
      w_a0 = prof ? js_prof_w_live() : 0
      fresh = an == nil
      an = JaAnalysis.new(prog, false) if fresh
      if !an.image
        an.src = src
        an.url = url
        an.eval_mode = mode != nil
        an.image_refs = [] if fresh && cache != nil && p != nil && p.count <= WK_SCRIPT_MAX_NODES
        an.run if fresh
        refs = an.image_refs
        an.image_refs = nil
        if cache != nil && refs != nil
          an.classic_script = true
          an.line0 = JS_SCRIPT_AT[0]
          an.col0 = JS_SCRIPT_AT[1]
          cache.publish(owner, an, refs)
          refs = nil
      timing.call(t_an0 - t_parse0, clock() - t_an0) if timing != nil
      if p != nil && p.lazy_count > 0
        r = JS_REALM[0]
        r.lazy_body_hook.call(p.lazy_count) if r != nil && r.lazy_body_hook != nil
      if prof
        t_an1 = clock()
        w_a1 = js_prof_w_live()
        p_parse_ms = (t_an0 - t_parse0) * ~1000.0
        p_an_ms = (t_an1 - t_an0) * ~1000.0
        p_dw_parse = w_a0 - w_p0
        p_dw_an = w_a1 - w_a0
    ensure
      GC.enable if pause_gc
    if mode == nil && WK_PARSE_CACHE_HOOK[1] != nil
      WK_PARSE_CACHE_HOOK[1].call(src, url, [prog, an], (clock() - t_parse0) * ~1000.0)
  if mode == nil && !an.image
    an.classic_script = an.src == src
    an.line0 = JS_SCRIPT_AT[0]
    an.col0 = JS_SCRIPT_AT[1]
  r0 = JS_REALM[0]
  r0.analyses.push(an) if !JS_GC_ON[0] && r0 != nil && r0.analyses != nil
  # (the host may load the script's compiled unit here: runtime/units.w)
  WK_PRE_RUN[0].call(an) if WK_PRE_RUN[0] != nil && mode == nil
  p_nfns = an.funcs != nil ? an.funcs.size : 0
  f = an.funcs[0]
  if !an.image
    an.funcs.each ->(g)
      next if g.unsupported0 == nil
      u0 = g.unsupported0.to_s
      u0 = u0.slice(13, u0.size - 13) if u0.starts_with?("SyntaxError: ")
      js_throw(js_make_error("SyntaxError", u0))
  c = f.code
  if c != nil && c.entry != 0
    # a loaded unit compiled the script itself
    return ccall("w_closure_call_8", c.entry, nil, js_realm().global, 0, nil, nil, nil, nil, nil)
  act = wk_act(f, nil, nil, js_realm().global, f.nlocals)
  act.caller = JS_CUR_ACT[0]
  JS_CUR_ACT[0] = act
  t_ex0 = prof ? clock() : ~0.0
  w_e0 = prof ? js_prof_w_live() : 0
  js_e0 = prof ? js_prof_js_alloc() : 0
  rv = nil
  begin
    js_sp_sync(JS_CALL_DEPTH[0] == 0 ? 1 : JS_CALL_DEPTH[0])
    wk_hoist_script(f, act)
    wk_scope_enter(f.scope, act)
    wk_hoist_functions(prog.list, act)
    wk_stmts(prog.list, act)
    rv = act.rv
  ensure
    JS_CUR_ACT[0] = act.caller
    if JS_GC_ON[0] && !an.image
      has_inner = an.funcs != nil && an.funcs.size > 1
      an.program = nil
      f.node = nil
      an.funcs = nil
      an.src = nil if !has_inner
    wk_release(act)
    if prof
      js_prof_script(url, src.size, p_parse_ms, p_an_ms, (clock() - t_ex0) * ~1000.0, p_nfns, p_dw_parse, p_dw_an, js_prof_w_live() - w_e0, js_prof_js_alloc() - js_e0)
  rv

# A parse failure as JSC reports it: the message alone (no "(line, column)"), the place in
# the error's line / column.
-> wk_syntax_error(p, e)
  err = js_make_error("SyntaxError", p.error == nil ? e.to_s : p.error.msg)
  if p.error != nil
    err.define("line", p.error.line.to_f, ATTR_W + ATTR_C)
    err.define("column", p.error.col.to_f, ATTR_W + ATTR_C)
  err

# The JS stack as JavaScriptCore prints it (Blade presents as Safari): one
# "name@url:line:col" per frame, innermost first, scripts as "global code@...".
# Code from eval and new Function has no location ("eval code@", "anonymous@"), and an
# eval's frame sits on "eval@[native code]", as in JSC.
-> wk_stack_lines
  out = []
  a = JS_CUR_ACT[0]
  while a != nil && a.f != nil && out.size < 100
    jf = a.f
    an = jf.analysis
    ev = an.eval_mode
    top = jf.script || (ev && an.funcs != nil && an.funcs.size > 0 && jf == an.funcs[0])
    loc = ev ? "" : js_src_location(an.src, an.url, wk_act_offset(a), an.line0, an.col0)
    if top
      out.push((ev ? "eval code@" : "global code@") + loc)
      out.push("eval@\[native code]") if ev && an.url != "Function"
    else
      nm = jf.name.to_s
      nm = nm.slice(4, nm.size - 4) if nm.starts_with?("get ") || nm.starts_with?("set ")
      nm = "anonymous" if ev && nm == "" && an.url == "Function" && jf.parent != nil && jf.parent.script
      out.push(nm + "@" + loc)
    a = a.caller
  out.join("\n")

# The byte offset a frame is at: the point JSC's stack names for the node in act.pos
# (a call's '(', a member's '.', or the start of anything else).
-> wk_act_offset(a)
  p = a.pos
  if !p.is_a?(JsNode)
    # a compiled (JIT) frame keeps no position: name its function's start, not 1:1
    return a.f.node.pos if p == 0 && a.f.node.is_a?(JsNode)
    return p
  k = p.kind
  if k == :call || k == :new
    s = a.f.analysis.src
    lp = s == nil ? -1 : wk_args_lparen(s, p)
    return lp >= 0 ? lp : p.a.fin
  return p.a.fin if k == :member
  return p.fin if k == :ident
  p.pos

# The source of the call or `new` the innermost tier-0 frame is making, if it is in one.
-> wk_call_text
  a = JS_CUR_ACT[0]
  return nil if a == nil || a.f == nil
  p = a.pos
  return nil if !p.is_a?(JsNode) || (p.kind != :call && p.kind != :new)
  wk_src_text(a, p)

# The private member access (o.#x, o.#x = v) or call the innermost tier-0 frame is at.
-> wk_priv_text
  a = JS_CUR_ACT[0]
  return nil if a == nil || a.f == nil
  p = a.pos
  return nil if !p.is_a?(JsNode)
  k = p.kind
  return nil if !(k == :call || k == :new || (k == :member && p.b.kind == :private_name) || (k == :assign && p.a.kind == :member && p.a.b.kind == :private_name))
  wk_src_text(a, p)

# [url, line, column] of the innermost frame.
-> wk_top_location
  a = JS_CUR_ACT[0]
  return ["", 1, 1] if a == nil || a.f == nil
  an = a.f.analysis
  lc = js_src_linecol(an.src, wk_act_offset(a))
  [an.url == nil ? "" : an.url, lc[0] + an.line0, lc[0] == 1 ? lc[1] + an.col0 : lc[1]]

JS_STACK_HOOK[0] = ->() wk_stack_lines()
JS_CALL_TEXT_HOOK[0] = ->() wk_call_text()
JS_PRIV_TEXT_HOOK[0] = ->() wk_priv_text()
JS_LOCATION_HOOK[0] = ->() wk_top_location()

-> wk_can_declare_global_fn?(g, nm)
  ep = g.get_own_property(nm)
  return g.is_extensible? if ep == nil
  return true if ep.configurable
  !ep.accessor? && ep.writable && ep.enumerable

-> wk_can_declare_global_var?(g, nm)
  ep = g.get_own_property(nm)
  return true if ep != nil
  g.is_extensible?

-> wk_hoist_script(f, act)
  ev = f.analysis.eval_mode
  return nil if ev && f.strict
  return nil if !f.script
  g = js_realm().global
  lm = js_lexical_map()
  gv = js_global_vars()
  stmts = f.node.list
  ta = JaAnalysis.new(nil, false)
  lex = ta.lexical_names(stmts)
  vn = ta.var_names(stmts, [], f.strict, true)
  fn_names = []
  stmts.each ->(st)
    fs2 = wk_unwrap_labeled_fn(st)
    fn_names.push(fs2.str) if fs2 != nil && !fn_names.include?(fs2.str)
  # §16.1.7 GlobalDeclarationInstantiation validation (before creating any bindings!)
  if !ev
    lex.each ->(nm)
      js_throw(js_make_error("SyntaxError", "Can't create duplicate variable: '" + nm + "'")) if lm.has_key?(nm)
      js_throw(js_make_error("SyntaxError", "Can't create duplicate variable that shadows a global property: '" + nm + "'")) if gv.has_key?(nm)
      ep = g.get_own_property(nm)
      js_throw(js_make_error("SyntaxError", "Can't create duplicate variable that shadows a global property: '" + nm + "'")) if ep != nil && !ep.configurable
  vn.each ->(nm)
    js_throw(js_make_error("SyntaxError", "Can't create duplicate variable: '" + nm + "'")) if lm.has_key?(nm)
  fn_names.each ->(nm)
    js_throw(js_make_error("SyntaxError", "Can't create duplicate variable: '" + nm + "'")) if lm.has_key?(nm)
  # Check CanDeclareGlobalFunction for top-level function declarations
  fn_names.each ->(nm)
    js_throw_type("Cannot declare global function '" + nm + "'") if !wk_can_declare_global_fn?(g, nm)
  # Check CanDeclareGlobalVar for var declarations not shadowed by a top-level function declaration
  vn.each ->(nm)
    if !fn_names.include?(nm)
      js_throw_type("Cannot declare global var '" + nm + "'") if !wk_can_declare_global_var?(g, nm)
  # Pre-create global lexical cells in TDZ (for non-eval scripts)
  if !ev
    lex.each ->(nm) js_lcell(nm)
  # Annex B.3.3.2 / B.3.3.3: block-scoped function declarations in sloppy mode
  ab_add = []
  if !f.strict
    ab = ta.annexb_names(stmts, lex, [], true)
    ab.each ->(nm)
      if !vn.include?(nm) && !fn_names.include?(nm) && !lm.has_key?(nm)
        if wk_can_declare_global_var?(g, nm)
          ab_add.push(nm)
  attrs = ev ? ATTR_W + ATTR_E + ATTR_C : ATTR_W + ATTR_E
  i = 0
  while i < vn.size
    nm = vn[i]
    if !fn_names.include?(nm)
      js_gdeclare(js_gcell(nm), nil, false, attrs)
      gv[nm] = true if !ev
    i += 1
  i = 0
  while i < ab_add.size
    nm = ab_add[i]
    js_gdeclare(js_gcell(nm), nil, false, attrs)
    gv[nm] = true if !ev
    i += 1
  if !ev
    fn_names.each ->(nm) gv[nm] = true
  nil

# Source text of a function tier 0 runs (Function.prototype.toString).
-> wk_fn_source(f)
  return f.code.src_text if f.code != nil && f.code.src_text != nil
  jf = f.code.node
  return nil if !jf.is_a?(JaFunc)
  s = jf.analysis.src
  return nil if s == nil
  n = jf.class_ctor && jf.class_node != nil ? jf.class_node : jf.node
  s.slice(n.pos, n.fin - n.pos)

-> wk_check_fn_parts(prefix, pstr, body)
  p1 = JsParser.new(prefix + " f(" + pstr + "\n) {}", false)
  begin
    prog1 = p1.parse_program()
  rescue e
    p1.release_simd_lex
    js_throw(js_make_error("SyntaxError", p1.error == nil ? e.to_s : p1.error.msg))
  p1.release_simd_lex
  js_throw(js_make_error("SyntaxError", "Invalid parameter list")) if prog1 == nil || prog1.list == nil || prog1.list.size != 1 || prog1.list[0].kind != :function_decl
  p2 = JsParser.new(prefix + " f() {\n" + body + "\n}", false)
  begin
    prog2 = p2.parse_program()
  rescue e
    p2.release_simd_lex
    js_throw(js_make_error("SyntaxError", p2.error == nil ? e.to_s : p2.error.msg))
  p2.release_simd_lex
  js_throw(js_make_error("SyntaxError", "Invalid function body")) if prog2 == nil || prog2.list == nil || prog2.list.size != 1 || prog2.list[0].kind != :function_decl
  nil

JS_EVAL_HOOK[0] = ->(src) wk_run(src, "eval", :eval)
JS_FUNCTION_HOOK[0] = ->(src) wk_run(src, "Function", :function)
JS_FUNCTION_CHECK_HOOK[0] = ->(prefix, pstr, body) wk_check_fn_parts(prefix, pstr, body)
JS_FN_SOURCE_HOOK[0] = ->(f) wk_fn_source(f)

# ---- calls into tier 0 ----

# The entry js_dispatch uses for a function with no native code.
WK_JIT_FN_THRESH = 32
WK_JIT_OSR_THRESH = 16

-> wk_call(f, this, argc, a0, a1, a2, a3, more)
  c = f.code ## JS:Code
  if (c.flags & CODE_CLASS) != 0 && JS_NEW_TARGET[0] == nil
    js_throw_type("Cannot call a class constructor " + c.name.to_s + " without |new|")
  if JS_DEADLINE_SEC[0] > ~0.0
    js_check_deadline()
    return wk_call_tier0(f, this, argc, a0, a1, a2, a3, more)
  if c.jit_fp != 0 && (!c.node.has_tail || JS_CALL_DEPTH[0] < 64)
    return jit_enter_fn(c, f, this, argc, a0, a1, a2, a3, more)
  # (warm-up profiling for the JIT; with the JIT off it would only allocate)
  if c.jit_state == 0 && JIT_ENABLED[0]
    if JS_ARENA_STATE[2] == 0
      if this.is_a?(JS:Object) && !this.shape.dict && this.shape.count == 0 && this.shape.inline == OBJ_INLINE && this.shape.ibase == OBJ_IBASE
        prev_rsh = c.ctor_rsh
        if prev_rsh == nil
          c.ctor_rsh = this.shape
        elsif prev_rsh != this.shape
          c.ctor_rsh = false
      else
        c.ctor_rsh = false
    c.warm_args = [a0, a1, a2, a3] if c.warm_args == nil && argc > 0 && JS_ARENA_STATE[2] == 0
    h = c.jit_hits + 1
    c.jit_hits = h
    if h >= WK_JIT_FN_THRESH
      wargs = argc > 0 && JS_ARENA_STATE[2] == 0 ? [a0, a1, a2, a3] : c.warm_args
      ok_jit = jit_compile_and_install(c, wargs)
      c.warm_args = nil
      c.ctor_rsh = nil
      if ok_jit && (!c.node.has_tail || JS_CALL_DEPTH[0] < 64)
        return jit_enter_fn(c, f, this, argc, a0, a1, a2, a3, more)
  if more == nil
    vc = wk_vm_lean(c)
    return wk_vm_invoke(vc, c.node, f, this, argc, a0, a1, a2, a3) if vc != nil
  wk_call_tier0(f, this, argc, a0, a1, a2, a3, more)

JS_CALL_DEPTH = i64[1]

# Current native frame/stack pointer for Tier-0 + JIT stack-overflow guard.
fn jit_cur_sp() () i64
  ll <<~IR
    %fp = call ptr @llvm.frameaddress.p0(i32 0)
    %r = ptrtoint ptr %fp to i64
    ret i64 %r
  IR

# The stack guard of JS calls, for native recursion that follows script-controlled depth
# (JSON nesting, regexp repeats, Array#flat): a RangeError instead of running off the stack.
-> js_native_stack_check
  lim = JIT_RT_TBL[156]
  if lim > 0
    sp = jit_cur_sp()
    js_throw_range("Maximum call stack size exceeded.") if sp < lim && (JIT_RT_TBL[155] - sp) <= JIT_RT_TBL[157]
  nil

# Keep native stack guard synchronized with the actual OS pthread stack bounds (Thread 0: 8 MB,
# Thread 1: 32 MB, workers: 8-32 MB) so deep Wiz/React/Angular trees never hit a false RangeError
# while true infinite recursion ALWAYS throws RangeError well before the OS guard page.
fn js_os_stack_top() () i64
  t = ccall_nobox("pthread_self")
  ccall_nobox("pthread_get_stackaddr_np", t)

fn js_os_stack_size() () i64
  t = ccall_nobox("pthread_self")
  ccall_nobox("pthread_get_stacksize_np", t)

-> js_sp_sync(d)
  sp = jit_cur_sp()
  base = JIT_RT_TBL[155]
  sz_cur = JIT_RT_TBL[157]
  if d <= 1 || base == 0 || sz_cur <= 0 || sp > base || (base - sp) > sz_cur
    top = js_os_stack_top()
    sz = js_os_stack_size()
    if top > 0 && sz >= 2097152 && sp <= top && (top - sp) < sz
      bot = top - sz
      JIT_RT_TBL[155] = top
      JIT_RT_TBL[156] = bot + 786432
      JIT_RT_TBL[157] = sz
      JIT_RT_TBL[RT_K_SP_LIMIT] = bot + 1048576
    else
      JIT_RT_TBL[155] = sp
      JIT_RT_TBL[156] = sp - 4194304
      JIT_RT_TBL[157] = 6291456
      JIT_RT_TBL[RT_K_SP_LIMIT] = sp - 3145728
  nil

# Sentinel + scratch slot for O(1)-stack Proper Tail Calls (§15.10).
+ WkTail
  -> new
    nil
WK_TAIL = WkTail.new
WK_TC = [nil, nil, 0, nil, nil, nil, nil, nil]

-> wk_tail_set(f, this, argc, a0, a1, a2, a3, more)
  WK_TC[0] = f
  WK_TC[1] = this
  WK_TC[2] = argc
  WK_TC[3] = a0
  WK_TC[4] = a1
  WK_TC[5] = a2
  WK_TC[6] = a3
  WK_TC[7] = more
  WK_TAIL

-> wk_tail_arr(f, this, args)
  n = args.size
  if n > 4
    return wk_tail_set(f, this, n, args[0], args[1], args[2], args[3], args)
  a0 = n > 0 ? args[0] : nil
  a1 = n > 1 ? args[1] : nil
  a2 = n > 2 ? args[2] : nil
  a3 = n > 3 ? args[3] : nil
  wk_tail_set(f, this, n, a0, a1, a2, a3, nil)

-> wk_exec_pending_tail
  f = WK_TC[0]
  this = WK_TC[1]
  argc = WK_TC[2]
  a0 = WK_TC[3]
  a1 = WK_TC[4]
  a2 = WK_TC[5]
  a3 = WK_TC[6]
  more = WK_TC[7]
  WK_TC[0] = nil
  WK_TC[1] = nil
  WK_TC[3] = nil
  WK_TC[4] = nil
  WK_TC[5] = nil
  WK_TC[6] = nil
  WK_TC[7] = nil
  js_call(f, this, argc, a0, a1, a2, a3, more)

-> wk_call_tier0(f, this, argc, a0, a1, a2, a3, more)
  nt = JS_NEW_TARGET[0]
  JS_NEW_TARGET[0] = nil
  saved_realm = JS_REALM[0]
  d = JS_CALL_DEPTH[0] + 1
  js_sp_sync(d)
  lim = JIT_RT_TBL[156]
  sz_lim = JIT_RT_TBL[157]
  js_throw_range("Maximum call stack size exceeded.") if d > 4096 || (lim > 0 && jit_cur_sp() < lim && (JIT_RT_TBL[155] - jit_cur_sp()) <= sz_lim)
  JS_CALL_DEPTH[0] = d
  while true
    jf = f.code.node ## JaFunc
    if jf.unsupported0 != nil
      JS_CALL_DEPTH[0] = d - 1
      JS_REALM[0] = saved_realm
      js_throw(js_make_error("SyntaxError", "tier 0 cannot run this yet: " + jf.unsupported0.to_s))
    if jf.class_ctor && nt == nil
      JS_CALL_DEPTH[0] = d - 1
      JS_REALM[0] = saved_realm
      js_throw_type("Cannot call a class constructor " + jf.name + " without |new|")
    n = jf.node ## JsNode
    # Tier 0 can be entered directly by a callback or a tail call.
    if (f.code.flags & CODE_LAZY) != 0
      begin
        wk_resume_leaf(jf)
      rescue ex
        JS_CALL_DEPTH[0] = d - 1
        JS_REALM[0] = saved_realm
        raise ex
    if n.has?(F_GENERATOR) || n.has?(F_ASYNC)
      JS_CALL_DEPTH[0] = d - 1
      r = nil
      begin
        r = wk_call_suspendable(jf, f, this, argc, a0, a1, a2, a3, more)
      rescue ex
        JS_REALM[0] = saved_realm
        raise ex
      JS_REALM[0] = saved_realm
      return r
    vc = jf.vm
    act = wk_act(jf, f, js_fenv(f), this, vc != nil && vc != false ? vc.nregs : jf.nlocals) ## WkAct
    act.argc = argc
    act.args = more
    act.a0 = a0
    act.a1 = a1
    act.a2 = a2
    act.a3 = a3
    act.nt = nt
    act.caller = JS_CUR_ACT[0]
    JS_CUR_ACT[0] = act
    r = nil
    begin
      if jf.class_ctor
        r = wk_construct_body(jf, act, argc, a0, a1, a2, a3, more)
      else
        r = wk_enter(jf, act, argc, a0, a1, a2, a3, more)
    rescue ex
      JS_CALL_DEPTH[0] = d - 1
      JS_CUR_ACT[0] = act.caller
      JS_REALM[0] = saved_realm
      wk_release(act)
      raise ex
    JS_CUR_ACT[0] = act.caller
    wk_release(act)
    if !wk_same?(r, WK_TAIL)
      if JS_GC_ON[0] && jf.one_shot && !jf.analysis.image
        jf.one_shot = false
        jf.node = nil
        if jf.scopes != nil
          si = 0
          while si < jf.scopes.size
            sc = jf.scopes[si]
            if sc != nil
              sc.order = nil
              sc.names = nil
              sc.tdz_bindings = nil
            si += 1
          jf.scopes = nil
        jf.param_nodes = nil
        jf.param_copies = nil
        jf.params = nil
        jf.free = nil
        if f.code != nil
          f.code.warm_args = nil
          f.code.ctor_rsh = nil
      JS_CALL_DEPTH[0] = d - 1
      JS_REALM[0] = saved_realm
      return r
    # Proper Tail Call trampoline: previous frame is destroyed; execute next call in O(1) stack.
    f = WK_TC[0]
    this = WK_TC[1]
    argc = WK_TC[2]
    a0 = WK_TC[3]
    a1 = WK_TC[4]
    a2 = WK_TC[5]
    a3 = WK_TC[6]
    more = WK_TC[7]
    WK_TC[0] = nil
    WK_TC[1] = nil
    WK_TC[3] = nil
    WK_TC[4] = nil
    WK_TC[5] = nil
    WK_TC[6] = nil
    WK_TC[7] = nil
    nt = nil
    while (jsr_kind(wvalue_bits(f) ## i64) & 15) == KIND_BOUND
      ba = f.args + js_args_array(argc, a0, a1, a2, a3, more)
      this = f.bthis
      f = f.target
      argc = ba.size
      if argc > 4
        a0 = ba[0]
        a1 = ba[1]
        a2 = ba[2]
        a3 = ba[3]
        more = ba
      else
        a0 = argc > 0 ? ba[0] : nil
        a1 = argc > 1 ? ba[1] : nil
        a2 = argc > 2 ? ba[2] : nil
        a3 = argc > 3 ? ba[3] : nil
        more = nil
    k = jsr_kind(wvalue_bits(f) ## i64) & 15
    if k == KIND_FUNCTION
      c = f.code
      if (c.flags & CODE_CLASS) != 0
        JS_CALL_DEPTH[0] = d - 1
        begin
          js_throw_type("Cannot call a class constructor " + c.name.to_s + " without |new|")
        rescue ex
          JS_REALM[0] = saved_realm
          raise ex
      if JS_DEADLINE_SEC[0] > ~0.0
        begin
          js_check_deadline()
        rescue ex
          JS_CALL_DEPTH[0] = d - 1
          JS_REALM[0] = saved_realm
          raise ex
      if c.node.is_a?(JaFunc) && c.entry == 0 && (c.flags & (CODE_GEN | CODE_ASYNC)) == 0
        JS_REALM[0] = c.realm if c.realm != nil
        next
    JS_CALL_DEPTH[0] = d - 1
    begin
      r = js_call(f, this, argc, a0, a1, a2, a3, more)
    rescue ex
      JS_REALM[0] = saved_realm
      raise ex
    JS_REALM[0] = saved_realm
    return r
  nil

# A class constructor's body under [[Construct]] (§10.2.2): a base class initializes its
# fields on the new object first; a derived one gets `this` from super(). The result is
# the returned object, else this.
-> wk_construct_body(jf, act, argc, a0, a1, a2, a3, more)
  if jf.default_ctor
    if jf.derived
      parent = act.fobj.get_prototype_of
      js_throw_type("Super constructor " + js_to_display_short(parent) + " of anonymous class is not a constructor") if !js_is_constructor?(parent)
      obj = js_construct(parent, js_args_array(argc, a0, a1, a2, a3, more).dup, act.nt)
      js_init_fields(obj, act.fobj)
      return obj
    js_init_fields(act.this, act.fobj)
    return act.this
  if jf.derived
    act.this = JS_TDZ
  else
    js_init_fields(act.this, act.fobj)
  r = wk_enter(jf, act, argc, a0, a1, a2, a3, more)
  r = wk_exec_pending_tail() if r == WK_TAIL
  return r if js_object?(r)
  if jf.derived && r != nil
    JS_REALM[0] = JS_CONSTRUCT_REALM[0] if JS_CONSTRUCT_REALM[0] != nil
    js_throw_type("Derived constructors may only return object or undefined")
  t = wk_this_value(jf, act)
  if t == JS_TDZ || t == nil
    JS_REALM[0] = JS_CONSTRUCT_REALM[0] if jf.derived && JS_CONSTRUCT_REALM[0] != nil
    js_throw_reference("'super()' must be called in derived constructor before accessing |this| or returning non-object.")
  t

# The current this of a function's activation (its environment slot when arrows use it).
-> wk_this_value(jf, act)
  b = jf.this_binding
  return js_env_get(act.env_at_entry, b.slot) if b != nil && b.slot >= 0
  act.this

# A generator, async function or async generator: executed by the stackless state machine (sm_coro.w).
-> wk_call_suspendable(jf, f, this, argc, a0, a1, a2, a3, more)
  js_sm_call_suspendable(jf, f, this, argc, a0, a1, a2, a3, more)

# Suspend at yield or await (handled directly by sm_coro.w; unreachable from sync walk.w).
-> wk_suspend(act, k, v)
  js_throw(js_make_error("SyntaxError", "unexpected suspend outside coroutine"))

-> wk_whole(jf, act, argc, a0, a1, a2, a3, more)
  wk_prologue(jf, act, argc, a0, a1, a2, a3, more)
  wk_body(jf, act)

-> wk_enter(jf, act, argc, a0, a1, a2, a3, more)
  jf = jf ## JaFunc
  c = jf.vm
  return wk_vm_enter(c, jf, act, argc, a0, a1, a2, a3) if c != nil && c != false && c.pl != nil
  wk_prologue(jf, act, argc, a0, a1, a2, a3, more)
  wk_body(jf, act)

-> wk_body(jf, act)
  jf = jf ## JaFunc
  act = act ## WkAct
  n = jf.node
  c = wk_vm_ready(jf)
  if jf.arrow && n.has?(F_EXPR_BODY)
    return c != false ? wk_vm_run(c, act) : wk_ev(n.b, act)
  if jf.body_scope != nil && jf.body_scope.has_dispose
    prev_disp = act.disp
    my_cap = JS:DisposeCap.new
    act.disp = my_cap
    begin
      wk_hoist_functions(n.b, act)
      wk_stmts(n.b, act)
    rescue ex
      act.disp = prev_disp
      js_dispose_resources_sync(my_cap, true, js_error_value(ex))
    act.disp = prev_disp
    js_dispose_resources_sync(my_cap, false, nil)
    return act.sig == WK_RETURN ? act.rv : nil
  # (n.d false: the body declares no functions, as wk_block notes for blocks)
  if n.d != false
    n.d = false if !wk_hoist_functions(n.b, act)
  return wk_vm_run(c, act) if c != false
  wk_stmts(n.b, act)
  act.sig == WK_RETURN ? act.rv : nil

-> wk_prologue(jf, act, argc, a0, a1, a2, a3, more)
  jf = jf ## JaFunc
  act = act ## WkAct
  if (jf.uses_this || jf.dynamic) && !jf.strict && !jf.arrow
    act.this = js_sloppy_this(act.this)
  # a named function expression sees itself under its name in its own outer scope
  if jf.self_scope != nil
    wk_scope_enter(jf.self_scope, act)
    wk_write(jf.self_binding, act.fobj, act)
  elsif jf.self_binding != nil
    wk_write(jf.self_binding, act.fobj, act)
  sc = jf.scope
  wk_scope_enter(sc, act)
  act.env_at_entry = act.env
  if jf.this_binding != nil && jf.this_binding.in_env?
    wk_write(jf.this_binding, act.this, act)
  wk_write(jf.nt_binding, act.nt, act) if jf.nt_binding != nil
  wk_write(jf.fo_binding, act.fobj, act) if jf.fo_binding != nil
  if jf.args_binding != nil
    args = js_args_array(argc, a0, a1, a2, a3, more)
    slots = []
    jf.params.each ->(b) slots.push(b.slot)
    wk_write(jf.args_binding, js_arguments(args.dup, act.fobj, jf.mapped_args, act.env, slots), act)
  if jf.simple
    i = 0
    while i < jf.params.size
      v = i == 0 ? a0 : (i == 1 ? a1 : (i == 2 ? a2 : (i == 3 ? a3 : (argc > i ? more[i] : nil))))
      v = nil if i >= argc
      wk_write(jf.params[i], v, act)
      i += 1
  else
    wk_bind_params(jf, act, argc, a0, a1, a2, a3, more)
  n = jf.node
  return nil if jf.arrow && n.has?(F_EXPR_BODY)
  bs = jf.body_scope
  if bs != sc
    wk_scope_enter(bs, act)
    jf.param_copies.each ->(pc) wk_write(pc[1], wk_read_binding_from(pc[0], bs, act), act)
  nil

# A non-simple parameter list: defaults, patterns and a rest element, in order.
-> wk_bind_params(jf, act, argc, a0, a1, a2, a3, more)
  # All parameters start in TDZ until initialized left-to-right (§10.2.11)
  jf.scope.order.each ->(b)
    if b.kind == :param
      if b.slot >= 0
        js_env_set(act.env, b.slot, JS_TDZ)
      elsif b.lidx >= 0
        act.locals[b.lidx] = JS_TDZ
  ps = jf.param_nodes
  i = 0
  while i < ps.size
    p = ps[i]
    if p.kind == :rest
      rest = []
      j = i
      while j < argc
        rest.push(j == 0 ? a0 : (j == 1 ? a1 : (j == 2 ? a2 : (j == 3 ? a3 : more[j]))))
        j += 1
      wk_bind(p.a, js_mark_array(rest), act, true)
    else
      v = i >= argc ? nil : (i == 0 ? a0 : (i == 1 ? a1 : (i == 2 ? a2 : (i == 3 ? a3 : more[i]))))
      wk_bind(p, v, act, true)
    i += 1
  nil

# ---- patterns ----

# Bind or assign value v to pattern p. decl: p's identifiers are declarations being
# initialized (else assignment targets, which may also be members).
-> wk_bind(p, v, act, decl)
  k = p.kind
  if k == :ident
    wk_write_ref(p.x, v, act, decl)
  elsif k == :assign_pattern
    v = wk_ev(p.b, act) if v == nil
    wk_bind(p.a, v, act, decl)
  elsif k == :member
    if p.a.kind == :super
      this = wk_this_for(p.a, act)
      raw_key = p.has?(F_COMPUTED) ? wk_ev(p.b, act) : p.b.str
      fo = wk_special(p.a, act, :fo)
      bv = jget_prototype_of(fo.home)
      js_throw_type("null is not an object") if bv == JS_NULL
      key = p.has?(F_COMPUTED) ? js_to_property_key(raw_key) : raw_key
      ok = jset(bv, key, v, js_enc_recv(this))
      js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
    else
      o = wk_ev(p.a, act)
      if p.b.kind == :private_name
        js_priv_set(o, wk_read_ref(p.b.x, act), v)
      else
        key = p.has?(F_COMPUTED) ? wk_ev(p.b, act) : p.b.str
        js_setv(o, key, v, act.strict)
  elsif k == :array_pattern
    wk_bind_array(p, v, act, decl)
  elsif k == :object_pattern
    wk_bind_object(p, v, act, decl)
  elsif k == :call
    wk_ev(p, act)
    js_throw_reference("Invalid left-hand side in assignment")
  else
    js_throw(js_make_error("SyntaxError", "tier 0: pattern " + k.to_s))
  nil

-> wk_bind_array(p, v, act, decl)
  wk_throw_nullish(v, act, p) if js_nullish?(v)
  rec = js_loop_iterator(v)
  begin
    i = 0
    while i < p.list.size
      e = p.list[i]
      # a member target's object and key are evaluated before the value (§13.15.5.5)
      t = e == nil ? nil : (e.kind == :rest || e.kind == :assign_pattern ? e.a : e)
      mem = !decl && t != nil && t.kind == :member
      sup_mem = mem && t.a.kind == :super
      mo = nil
      mk = nil
      sthis = nil
      if sup_mem
        sthis = wk_this_for(t.a, act)
        mk = t.has?(F_COMPUTED) ? js_to_property_key(wk_ev(t.b, act)) : t.b.str
        fo = wk_special(t.a, act, :fo)
        mo = jget_prototype_of(fo.home)
      elsif mem
        mo = wk_ev(t.a, act)
        mk = t.b.kind == :private_name ? wk_read_ref(t.b.x, act) : (t.has?(F_COMPUTED) ? wk_ev(t.b, act) : t.b.str)
      x = nil
      if e != nil && e.kind == :rest
        rest = []
        while !rec.done
          y = js_iter_step(rec)
          rest.push(y) if y != JS_ITER_DONE
        x = js_mark_array(rest)
      else
        x = rec.done ? JS_ITER_DONE : js_iter_step(rec)
        x = nil if x == JS_ITER_DONE
      if sup_mem
        x = wk_ev(e.b, act) if e.kind == :assign_pattern && x == nil
        js_throw_type("null is not an object") if mo == JS_NULL
        ok = jset(mo, mk, x, js_enc_recv(sthis))
        js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
      elsif mem
        x = wk_ev(e.b, act) if e.kind == :assign_pattern && x == nil
        if t.b.kind == :private_name
          js_priv_set(mo, mk, x)
        else
          js_setv(mo, mk, x, act.strict)
      elsif e != nil
        wk_bind(e.kind == :rest ? e.a : e, x, act, decl)
      i += 1
  rescue ex
    js_iter_close_quiet(rec)
    raise ex
  js_iter_close(rec) if !rec.done
  nil

-> wk_bind_object(p, v, act, decl)
  if js_nullish?(v)
    e0 = p.list.size > 0 ? p.list[0] : nil
    js_throw_type("Cannot destructure null or undefined value") if e0 == nil || e0.kind == :rest || e0.has?(F_COMPUTED)
    js_throw_type("Cannot destructure property '" + wk_prop_key(e0.a) + "' from null or undefined value")
  used = []
  i = 0
  while i < p.list.size
    e = p.list[i]
    if e.kind == :rest
      o = js_new_object(js_realm().object_proto)
      src = js_object?(v) ? v : js_realm().wrap_primitive(v)
      ks = jown_keys(src)
      j = 0
      while j < ks.size
        kk = ks[j]
        if !used.include?(kk) && jenumerable?(src, kk)
          o.define(kk, jget(src, kk, v), ATTR_DEFAULT)
        j += 1
      wk_bind(e.a, o, act, decl)
    else
      key = e.has?(F_COMPUTED) ? js_to_property_key(wk_ev(e.a, act)) : wk_prop_key(e.a)
      used.push(key)
      t = e.b.kind == :assign_pattern ? e.b.a : e.b
      if !decl && t.kind == :member && t.a.kind == :super
        sthis = wk_this_for(t.a, act)
        mk = t.has?(F_COMPUTED) ? js_to_property_key(wk_ev(t.b, act)) : t.b.str
        fo = wk_special(t.a, act, :fo)
        mo = jget_prototype_of(fo.home)
        x = js_get_value(v, key)
        x = wk_ev(e.b.b, act) if e.b.kind == :assign_pattern && x == nil
        js_throw_type("null is not an object") if mo == JS_NULL
        ok = jset(mo, mk, x, js_enc_recv(sthis))
        js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
      elsif !decl && t.kind == :member
        # the target's object and key first, then the value (§13.15.5.6)
        mo = wk_ev(t.a, act)
        mk = t.b.kind == :private_name ? wk_read_ref(t.b.x, act) : (t.has?(F_COMPUTED) ? wk_ev(t.b, act) : t.b.str)
        x = js_get_value(v, key)
        x = wk_ev(e.b.b, act) if e.b.kind == :assign_pattern && x == nil
        if t.b.kind == :private_name
          js_priv_set(mo, mk, x)
        else
          js_setv(mo, mk, x, act.strict)
      elsif !decl && t.kind == :ident && (act.f.dynamic || t.x.binding.kind == :dyn_eval)
        # ResolveBinding BEFORE GetV(v, key) (§13.15.5.6)
        dyn = wk_dyn_find(t.str, t.x, act)
        x = js_get_value(v, key)
        x = wk_ev(e.b.b, act) if e.b.kind == :assign_pattern && x == nil
        if dyn != nil
          if dyn[0] == :with
            wk_with_set(dyn[1], t.str, x, act.strict)
          else
            dyn[1][t.str] = x
        else
          wk_write_ref_static(t.x, x, act, false)
      else
        wk_bind(e.b, js_get_value(v, key), act, decl)
    i += 1
  nil

# A property key written in the source (identifier, string or number).
-> wk_prop_key(a)
  return js_number_to_s(a.a) if a.kind == :num
  return a.str if a.kind == :ident || a.kind == :string
  return js_bigint_literal(a.str).v.to_s if a.kind == :bigint
  js_throw(js_make_error("SyntaxError", "tier 0: key " + a.kind.to_s))

# Entering a scope with an environment record (or TDZ lexical bindings).
-> wk_scope_enter(sc, act)
  sc = sc ## JaScope
  act = act ## WkAct
  if sc.has_env?
    if sc.env_count > 7 || sc.has_dyn
      e = JS:EnvN.new(act.env, sc.env_count)
      e.dyn = {} if sc.has_dyn
    else
      e = JS:Env.new(act.env)
    js_gc_reg(e) if JS_GC_ON[0]
    act.env = e
  tb = sc.tdz_bindings
  if tb != nil
    i = 0
    while i < tb.size
      b = tb[i]
      if b.slot >= 0
        js_env_set(act.env, b.slot, JS_TDZ)
      elsif b.lidx >= 0
        act.locals[b.lidx] = JS_TDZ
      i += 1
  nil

# HasBinding on a `with` object (§9.1.1.2.1): checks `in` plus `@@unscopables`.
-> wk_with_has?(o, name)
  return false if !jhas_property?(o, name)
  u = jget(o, SYM_UNSCOPABLES)
  return true if !js_object?(u)
  !js_truthy(jget(u, name))

-> wk_with_get(o, name, strict)
  if !jhas_property?(o, name)
    js_throw_reference("Can't find variable: " + name) if strict
    return nil
  jget(o, name)

-> wk_with_set(o, name, v, strict)
  still = jhas_property?(o, name)
  js_throw_reference("Can't find variable: " + name) if !still && strict
  js_setv(o, name, v, strict)

# Walk dynamic (`with` / sloppy direct `eval`) environments between `ref.scope` and `ref.binding.scope`.
# Returns `[:with, obj]` or `[:dyn, hash]` if a dynamic binding shadows the static binding, else `nil`.
-> wk_dyn_find(name, ref, act)
  b = ref.binding
  is_dyn_b = b.kind == :dyn_eval
  stop_sc = (b.global? || is_dyn_b) ? nil : b.scope
  s = ref.scope
  e = act.env
  while s != nil && e != nil
    break if s == stop_sc
    if s.has_env?
      if s.is_with && e.is_a?(JS:WithEnv)
        return [:with, e.obj] if wk_with_has?(e.obj, name)
      elsif s.has_dyn && e.is_a?(JS:EnvN) && e.dyn != nil
        return [:dyn, e.dyn] if e.dyn.has_key?(name)
      e = js_env_up(e)
    if s.parent != nil && s.parent.func == s.func
      s = s.parent
    else
      s = s.func.def_scope
  nil

# ---- bindings ----

-> wk_env_at(act, hops)
  act = act ## WkAct
  e = act.env
  while hops > 0
    js_throw_type("tier 0: no environment " + hops.to_s + " above, in " + act.f.name.to_s + " (" + (act.f.analysis.url == nil ? "" : act.f.analysis.url) + ":" + act.f.node.pos.to_s + ")") if e == nil
    e = js_env_up(e)
    hops -= 1
  js_throw_type("tier 0: missing environment in " + act.f.name.to_s + " (" + (act.f.analysis.url == nil ? "" : act.f.analysis.url) + ":" + act.f.node.pos.to_s + ")") if e == nil
  e

-> wk_hops(ref)
  ref = ref ## JaRef
  h = ref.hops
  if h == nil
    h = ref.scope.func.analysis.env_hops(ref.scope, ref.binding.scope)
    ref.hops = h if !ref.scope.func.analysis.image
  h

-> wk_const?(b)
  b.decl_const == true

-> wk_cell(b)
  b = b ## JaBinding
  if b.scope.func.analysis.image
    return js_lcell(b.name) if b.kind == :lexical
    lc = js_lexical_map()[b.name]
    return lc != nil ? lc : js_gcell(b.name)
  if b.kind != :lexical
    lm = js_lexical_map()
    n = lm.size
    # script-level lexical names are only ever added: a name the map lacked at size n is
    # still missing while the size is n
    if n > 0 && !(b.lex_n == n && wk_same?(b.lex_m, lm))
      lc = lm[b.name]
      return lc if lc != nil
      b.lex_m = lm
      b.lex_n = n
  c = b.cell
  if c == nil
    c = b.kind == :lexical ? js_lcell(b.name) : js_gcell(b.name)
    b.cell = c
  c

-> wk_check_tdz(b, v)
  if (wvalue_bits(v) ## i64) == (wvalue_bits(JS_TDZ) ## i64)
    if b.kind == :this
      js_throw_reference("'super()' must be called in derived constructor before accessing |this| or returning non-object.")
    js_throw_reference("Cannot access '" + b.name + "' before initialization.")
  v

-> wk_enclosing_mod(act)
  f = act.f
  while f != nil
    return f.mod_rec if f.mod_rec != nil
    f = f.parent
  nil

# ---- cached access paths ----
# A JaRef run in its function's own code (act.f is ref.fast_f) keeps where its binding's value
# lives once resolved, so a read or write skips the binding's kind tests: rfast (reads) and
# wfast (writes) are lidx >= 0 for act.locals[lidx], -1 - (hops << 24 | slot) for an
# environment slot hops above act.env, WK_REF_FE for the function's single captured value
# (act.fe), or WK_NOFAST when only the general path is right (globals, imports, `with` and
# sloppy-eval scopes, this, constants, a named function expression's own name). wtdz: a write
# that is not an initialization checks the dead zone first. Every read still checks it.
WK_NOFAST = 1 << 46
WK_REF_FE = 0 - (1 << 45)

-> wk_same?(a, b)
  (wvalue_bits(a) ## i64) == (wvalue_bits(b) ## i64)

-> wk_tdz?(v)
  (wvalue_bits(v) ## i64) == (wvalue_bits(JS_TDZ) ## i64)

-> wk_ref_fill(ref, f)
  ref = ref ## JaRef
  f = f ## JaFunc
  r = WK_NOFAST
  w = WK_NOFAST
  wt = false
  b = ref.binding ## JaBinding
  if b != nil
    k = b.kind
    wt = k == :let || k == :const || k == :class || k == :class_inner || k == :param
    if k != :import && k != :dyn_eval && !f.dynamic && !b.global?
      env_at = WK_NOFAST
      if b.slot >= 0 && b.slot < 16777216
        h = wk_hops(ref)
        env_at = -1 - ((h << 24) | b.slot) if h >= 0
      if !wk_same?(b.scope.func, f)
        r = wk_same?(f.single, b) ? WK_REF_FE : env_at
      elsif b.slot >= 0
        r = env_at
      elsif k != :this && b.lidx >= 0
        r = b.lidx
      if k != :self && k != :const && k != :class_inner && k != :this
        w = b.slot >= 0 ? env_at : (b.lidx >= 0 ? b.lidx : WK_NOFAST)
  ref.rfast = r
  ref.wfast = w
  ref.wtdz = wt
  ref.fast_f = f
  nil

-> wk_ref_load(m, act)
  act = act ## WkAct
  return act.locals[m] if m >= 0
  return act.fe if m == WK_REF_FE
  h = -1 - m
  js_env_get(wk_env_at(act, h >> 24), h & 16777215)

-> wk_ref_store(m, act, v)
  act = act ## WkAct
  if m >= 0
    act.locals[m] = v
    return v
  h = -1 - m
  js_env_set(wk_env_at(act, h >> 24), h & 16777215, v)
  v

# The value of ref through its cached path, or JS_TDZ when it has none here (or the binding
# is in its dead zone): the caller then takes the general path, which also throws.
-> wk_ref_fast_get(ref, act)
  ref = ref ## JaRef
  act = act ## WkAct
  if !wk_same?(ref.fast_f, act.f)
    return JS_TDZ if ref.scope.func.analysis.image
    wk_ref_fill(ref, act.f)
  m = ref.rfast
  return JS_TDZ if m == WK_NOFAST
  wk_ref_load(m, act)

# Writes v through ref's cached path; false when it has none (the caller takes the general path).
-> wk_ref_fast_set(ref, v, act, init)
  ref = ref ## JaRef
  act = act ## WkAct
  if !wk_same?(ref.fast_f, act.f)
    return false if ref.scope.func.analysis.image
    wk_ref_fill(ref, act.f)
  m = ref.wfast
  return false if m == WK_NOFAST
  return false if !init && ref.wtdz && wk_tdz?(wk_ref_load(m, act))
  wk_ref_store(m, act, v)
  true

-> wk_read_ref_static(ref, act)
  ref = ref ## JaRef
  act = act ## WkAct
  v = wk_ref_fast_get(ref, act)
  return v if !wk_tdz?(v)
  b = ref.binding ## JaBinding
  return js_mod_read_import(b.scope.func.mod_rec, b.name) if b.kind == :import
  return js_gget(js_gcell(b.name)) if b.kind == :dyn_eval
  if b.global?
    c = wk_cell(b) ## JS:GlobalCell
    v = c.value
    if wk_same?(v, JS_HOLE) && (b.kind == :lexical || js_lexical_map().has_key?(b.name))
      js_throw_reference("Cannot access '" + b.name + "' before initialization.")
    # a script-level let/const/class: its cell is the lexical map's own entry, the one
    # js_gget's slow path (every const) would look up by name, so its value is the answer
    return v if b.kind == :lexical
    return js_gget(c)
  if b.scope.func != act.f
    v = act.f.single == b ? act.fe : js_env_get(wk_env_at(act, wk_hops(ref)), b.slot)
    return wk_check_tdz(b, v)
  return wk_check_tdz(b, js_env_get(wk_env_at(act, wk_hops(ref)), b.slot)) if b.slot >= 0
  return wk_check_tdz(b, act.this) if b.kind == :this
  wk_check_tdz(b, act.locals[b.lidx])

-> wk_write_ref_static(ref, v, act, init = false)
  ref = ref ## JaRef
  act = act ## WkAct
  return v if wk_ref_fast_set(ref, v, act, init)
  b = ref.binding ## JaBinding
  js_throw_type("Attempted to assign to readonly property.") if b.kind == :import
  return js_gset(js_gcell(b.name), v, act.strict) if b.kind == :dyn_eval
  if b.global?
    if b.kind == :lexical
      return init ? js_linit(wk_cell(b), v, wk_const?(b)) : js_lset(wk_cell(b), v)
    lm = js_lexical_map()
    if lm.size > 0
      lc = lm[b.name]
      return js_lset(lc, v) if lc != nil
    return js_gset(wk_cell(b), v, act.strict)
  if b.kind == :self
    js_throw_type("Attempted to assign to readonly property.") if act.strict
    return v
  if !init && (b.kind == :let || b.kind == :const || b.kind == :class || b.kind == :class_inner || b.kind == :param)
    cur = b.slot >= 0 ? js_env_get(wk_env_at(act, wk_hops(ref)), b.slot) : act.locals[b.lidx]
    js_throw_reference("Cannot access '" + b.name + "' before initialization.") if cur == JS_TDZ
  js_throw_type("Attempted to assign to readonly property.") if !init && (b.kind == :const || b.kind == :class_inner)
  if b.slot >= 0
    js_env_set(wk_env_at(act, wk_hops(ref)), b.slot, v)
    return v
  act.locals[b.lidx] = v
  v

-> wk_read_ref(ref, act)
  ref = ref ## JaRef
  act = act ## WkAct
  v = wk_ref_fast_get(ref, act)
  return v if !wk_tdz?(v)
  b = ref.binding ## JaBinding
  return js_mod_read_import(b.scope.func.mod_rec, b.name) if b.kind == :import
  if act.f.dynamic || b.kind == :dyn_eval
    dyn = wk_dyn_find(b.name, ref, act)
    if dyn != nil
      return dyn[0] == :with ? wk_with_get(dyn[1], b.name, act.strict) : dyn[1][b.name]
  return js_gget(js_gcell(b.name)) if b.kind == :dyn_eval
  if b.global?
    c = wk_cell(b) ## JS:GlobalCell
    v = c.value
    if wk_same?(v, JS_HOLE) && (b.kind == :lexical || js_lexical_map().has_key?(b.name))
      js_throw_reference("Cannot access '" + b.name + "' before initialization.")
    # a script-level let/const/class: its cell is the lexical map's own entry, the one
    # js_gget's slow path (every const) would look up by name, so its value is the answer
    return v if b.kind == :lexical
    return js_gget(c)
  if b.scope.func != act.f
    v = act.f.single == b ? act.fe : js_env_get(wk_env_at(act, wk_hops(ref)), b.slot)
    return wk_check_tdz(b, v)
  return wk_check_tdz(b, js_env_get(wk_env_at(act, wk_hops(ref)), b.slot)) if b.slot >= 0
  return wk_check_tdz(b, act.this) if b.kind == :this
  wk_check_tdz(b, act.locals[b.lidx])

-> wk_write_ref(ref, v, act, init = false)
  ref = ref ## JaRef
  act = act ## WkAct
  return v if wk_ref_fast_set(ref, v, act, init)
  b = ref.binding ## JaBinding
  if !init && (act.f.dynamic || b.kind == :dyn_eval)
    dyn = wk_dyn_find(b.name, ref, act)
    if dyn != nil
      if dyn[0] == :with
        wk_with_set(dyn[1], b.name, v, act.strict)
      else
        dyn[1][b.name] = v
      return v
  return js_gset(js_gcell(b.name), v, act.strict) if b.kind == :dyn_eval
  if b.global?
    if b.kind == :lexical
      return init ? js_linit(wk_cell(b), v, wk_const?(b)) : js_lset(wk_cell(b), v)
    lm = js_lexical_map()
    if lm.size > 0
      lc = lm[b.name]
      return js_lset(lc, v) if lc != nil
    return js_gset(wk_cell(b), v, act.strict)
  if b.kind == :self
    # a named function expression's own name is immutable: ignored in sloppy code
    js_throw_type("Attempted to assign to readonly property.") if act.strict
    return v
  if !init && (b.kind == :let || b.kind == :const || b.kind == :class || b.kind == :class_inner || b.kind == :param)
    cur = b.slot >= 0 ? js_env_get(wk_env_at(act, wk_hops(ref)), b.slot) : act.locals[b.lidx]
    js_throw_reference("Cannot access '" + b.name + "' before initialization.") if cur == JS_TDZ
  js_throw_type("Attempted to assign to readonly property.") if !init && (b.kind == :const || b.kind == :class_inner)
  if b.slot >= 0
    js_env_set(wk_env_at(act, wk_hops(ref)), b.slot, v)
    return v
  act.locals[b.lidx] = v
  v

# A write to a binding declared in the current function at the current point (params,
# hoisted functions): its scope's environment is the innermost one.
-> wk_write(b, v, act)
  b = b ## JaBinding
  act = act ## WkAct
  return js_gset(wk_cell(b), v, act.strict) if b.global?
  if b.slot >= 0
    js_env_set(act.env, b.slot, v)
    return v
  act.locals[b.lidx] = v
  v

# ---- hoisting ----

-> wk_unwrap_labeled_fn(s)
  cur = s
  while cur != nil && cur.kind == :labeled
    cur = cur.a
  (cur != nil && cur.kind == :function_decl && cur.str != nil) ? cur : nil

-> wk_dyn_var_find(name, ref, act)
  b = ref.binding
  is_dyn_b = b.kind == :dyn_eval
  stop_sc = (b.global? || is_dyn_b) ? nil : b.scope
  s = ref.scope
  e = act.env
  while s != nil && e != nil
    break if s == stop_sc
    if s.has_env?
      if s.has_dyn && e.is_a?(JS:EnvN) && e.dyn != nil
        return [:dyn, e.dyn] if e.dyn.has_key?(name)
      e = js_env_up(e)
    if s.parent != nil && s.parent.func == s.func
      s = s.parent
    else
      s = s.func.def_scope
  nil

-> wk_hoist_functions(stmts, act)
  act = act ## WkAct
  any = false
  i = 0
  while i < stmts.size
    s = wk_unwrap_labeled_fn(stmts[i])
    if s != nil
      any = true
      jf = s.x
      b = jf.binding
      fo = js_closure(wk_code(jf), wk_env_for(jf, act))
      if b.global?
        js_gdeclare(wk_cell(b), fo, true, act.f.analysis.eval_mode ? ATTR_W + ATTR_E + ATTR_C : ATTR_W + ATTR_E)
      else
        wk_write_decl(jf, fo, act)
    i += 1
  any

# A function declaration's binding gets its object (seen from where it is declared).
-> wk_write_decl(jf, v, act)
  b = jf.binding
  if b.kind == :dyn_eval
    dyn = wk_dyn_find(b.name, JaRef.new(b, jf.def_scope), act)
    if dyn != nil && dyn[0] == :dyn
      dyn[1][b.name] = v
      return v
  return js_gset(wk_cell(b), v, act.strict) if b.global?
  if b.slot >= 0
    js_env_set(wk_env_at(act, act.f.analysis.env_hops(jf.def_scope, b.scope)), b.slot, v)
    return v
  act.locals[b.lidx] = v
  v

# What jf's fe is when created now (tier 0 makes every function an object).
-> wk_env_for(jf, act)
  if jf.single != nil
    return wk_read_single(jf, act)
  return nil if jf.free.size == 0 && !jf.dynamic
  t = jf.def_scope
  while t != nil && !t.has_env?
    t = t.parent
  return nil if t == nil
  wk_env_at(act, act.f.analysis.env_hops(jf.def_scope, t))

-> wk_read_binding_from(b, sc, act)
  wk_read_ref(JaRef.new(b, sc), act)

# The value of jf's single captured binding, read where jf is created (its JaRef is made
# once and kept on the function).
-> wk_read_single(jf, act)
  r = jf.single_ref
  if r == nil
    r = JaRef.new(jf.single, jf.def_scope)
    jf.single_ref = r
  wk_read_ref(r, act)

# ---- statements ----

-> wk_stmts(list, act)
  act = act ## WkAct
  i = 0
  n = list.size
  while i < n
    wk_ex(list[i], act)
    return nil if act.sig != 0
    i += 1
  nil

-> wk_ex(s, act)
  s = s ## JsNode
  act = act ## WkAct
  k = s.kind
  if k == :expr_stmt
    # the completion value (eval); a function's return value replaces it on return
    act.rv = wk_ev(s.a, act)
  elsif k == :var_decl
    wk_var_decl(s, act)
  elsif k == :if
    # if, loops, try and switch complete with undefined when nothing inside produced a
    # value (UpdateEmpty: the completion value eval and scripts report)
    act.rv = nil
    if js_truthy(wk_ev(s.a, act))
      wk_ex(s.b, act)
    elsif s.c != nil
      wk_ex(s.c, act)
  elsif k == :block
    wk_block(s, s.list, act)
  elsif k == :return
    act.rv = s.a == nil ? nil : wk_ev(s.a, act)
    act.sig = WK_RETURN
  elsif k == :for
    act.rv = nil
    wk_for(s, act, nil)
  elsif k == :while
    act.rv = nil
    wk_while(s, act, nil)
  else
    wk_ex_more(s, act, k)
  nil

-> wk_var_decl(s, act)
  s = s ## JsNode
  act = act ## WkAct
  is_using = s.str == "using"
  i = 0
  while i < s.list.size
    d = s.list[i] ## JsNode
    if is_using
      v = wk_ev(d.b, act)
      js_add_disposable_resource(act.disp, v, :sync, false, nil)
      wk_write_ref(d.a.x, v, act, true)
    elsif d.a.kind != :ident
      wk_bind(d.a, wk_ev(d.b, act), act, s.str != "var")
    elsif d.b != nil
      if s.str == "var" && (act.f.dynamic || d.a.x.binding.kind == :dyn_eval)
        # ResolveBinding BEFORE evaluating Initializer (§14.3.2.1)
        dyn = wk_dyn_find(d.a.str, d.a.x, act)
        v = wk_ev(d.b, act)
        if dyn != nil
          if dyn[0] == :with
            wk_with_set(dyn[1], d.a.str, v, act.strict)
          else
            dyn[1][d.a.str] = v
        else
          wk_write_ref_static(d.a.x, v, act, false)
      else
        wk_write_ref(d.a.x, wk_ev(d.b, act), act, s.str != "var")
    elsif s.str != "var"
      wk_write_ref(d.a.x, nil, act, true)
    i += 1
  nil

# The statements wk_ex does not handle itself (kept apart so the common ones run in a small frame).
-> wk_ex_more(s, act, k)
  s = s ## JsNode
  act = act ## WkAct
  if k == :do_while
    act.rv = nil
    wk_do_while(s, act, nil)
  elsif k == :break
    act.sig = WK_BREAK
    act.label = s.str
  elsif k == :continue
    act.sig = WK_CONTINUE
    act.label = s.str
  elsif k == :throw
    v = wk_ev(s.a, act)
    act.pos = s.pos
    js_throw(v)
  elsif k == :try
    act.rv = nil
    wk_try(s, act)
  elsif k == :function_decl
    jf = s.x
    if jf.in_if && jf.binding != nil
      wk_write_decl(jf, js_closure(wk_code(jf), wk_env_for(jf, act)), act)
    elsif jf.annexb != nil
      # Annex B: evaluating the declaration copies the block's binding into the nearest VariableEnvironment (skipping with objects!)
      v = wk_read_binding_from(jf.binding, jf.def_scope, act)
      aref = JaRef.new(jf.annexb, jf.def_scope)
      if jf.annexb.kind == :dyn_eval
        dyn = wk_dyn_var_find(jf.annexb.name, aref, act)
        if dyn != nil
          dyn[1][jf.annexb.name] = v
        else
          js_gset(js_gcell(jf.annexb.name), v, act.strict)
      else
        wk_write_ref_static(aref, v, act)
  elsif k == :switch
    act.rv = nil
    wk_switch(s, act, nil)
  elsif k == :class_decl
    wk_write_ref(s.c, wk_class(s, act), act, true)
  elsif k == :for_in
    act.rv = nil
    wk_for_in(s, act, nil)
  elsif k == :for_of
    act.rv = nil
    wk_for_of(s, act, nil)
  elsif k == :labeled
    wk_labeled(s, act, [s.str])
  elsif k == :with
    o = wk_ev(s.a, act)
    act.pos = s.a
    o = js_to_object(o)
    saved = act.env
    act.env = JS:WithEnv.new(saved, o)
    act.rv = nil
    begin
      wk_ex(s.b, act)
    rescue ex
      act.env = saved
      raise ex
    act.env = saved
  elsif k == :empty || k == :debugger || k == :import_decl || k == :export_all
    nil
  elsif k == :export_named
    wk_ex(s.a, act) if s.a != nil
  elsif k == :export_default
    d = s.a
    if d.kind == :function_decl
      nil
    elsif d.kind == :class_decl
      wk_ex(d, act)
    else
      v = wk_ev(d, act)
      js_set_fn_name(v, "default", nil) if wk_anonymous_fn?(d) && !(d.kind == :class && wk_class_has_static_name?(d))
      wk_write_ref(s.c, v, act, true)
  else
    js_throw(js_make_error("SyntaxError", "tier 0: statement " + k.to_s))
  nil

-> wk_block(node, list, act)
  return nil if node == JS_EMPTY_BLOCK
  node = node ## JsNode
  act = act ## WkAct
  sc = node.x
  saved = act.env
  if sc != nil && sc.is_a?(JaScope) && sc.has_dispose
    prev_disp = act.disp
    my_cap = JS:DisposeCap.new
    act.disp = my_cap
    begin
      wk_scope_enter(sc, act)
      wk_hoist_functions(list, act)
      wk_stmts(list, act)
    rescue ex
      act.disp = prev_disp
      act.env = saved
      js_dispose_resources_sync(my_cap, true, js_error_value(ex))
    act.disp = prev_disp
    act.env = saved
    js_dispose_resources_sync(my_cap, false, nil)
    return nil
  if sc != nil && sc.is_a?(JaScope)
    wk_scope_enter(sc, act)
  if node.d != false
    node.d = false if !wk_hoist_functions(list, act)
  wk_stmts(list, act)
  act.env = saved
  nil

# Did a break/continue (act.sig) end at this loop? Clears it when so.
-> wk_loop_signal(act, labels)
  act = act ## WkAct
  sg = act.sig
  return 0 if sg == 0
  if sg == WK_BREAK || sg == WK_CONTINUE
    if act.label == nil || (labels != nil && labels.include?(act.label))
      act.sig = 0
      act.label = nil
      return sg
  WK_RETURN

# Does loop statement `s` contain an inner loop or call (so 2 iterations warm all ICs and
# OSR should kick in immediately instead of spending 16 outer iterations in tier 0)?
-> wk_loop_heavy?(n)
  return false if !n.is_a?(JsNode)
  k = n.kind
  return true if k == :for || k == :while || k == :do_while || k == :call
  return true if wk_loop_heavy?(n.a) || wk_loop_heavy?(n.b) || wk_loop_heavy?(n.c) || wk_loop_heavy?(n.d)
  if n.list.is_a?(Array)
    i = 0
    while i < n.list.size
      return true if wk_loop_heavy?(n.list[i])
      i += 1
  false

-> wk_while(s, act, labels)
  s = s ## JsNode
  act = act ## WkAct
  ofp = s.osr_fp
  if ofp > 0 && labels == nil && !js_host_polling?() && !(act.f.has_tail && JS_CALL_DEPTH[0] >= 64) && !(JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0])
    rc = jit_run_osr_fp(ofp, act)
    return nil if rc == 0 || rc == 2
  it = 0
  thr = ofp > 0 ? 0 : (wk_loop_heavy?(s.b) ? 2 : WK_JIT_OSR_THRESH)
  while true
    js_check_deadline()
    js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
    js_gc_backedge(act) if JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0]
    if ofp >= 0 && it == thr && labels == nil && !js_host_polling?() && !(act.f.has_tail && JS_CALL_DEPTH[0] >= 64)
      rc = jit_try_osr(s, act)
      ofp = s.osr_fp
      break if rc == 0
      return nil if rc == 2
    break if !js_truthy(wk_ev(s.a, act))
    it += 1
    wk_ex(s.b, act)
    r = wk_loop_signal(act, labels)
    return nil if r == WK_RETURN
    break if r == WK_BREAK
  nil

-> wk_do_while(s, act, labels)
  s = s ## JsNode
  act = act ## WkAct
  while true
    js_check_deadline()
    js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
    js_gc_backedge(act) if JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0]
    wk_ex(s.a, act)
    r = wk_loop_signal(act, labels)
    return nil if r == WK_RETURN
    break if r == WK_BREAK
    break if !js_truthy(wk_ev(s.b, act))
  nil

-> wk_for(s, act, labels)
  s = s ## JsNode
  act = act ## WkAct
  fs = s.x
  saved = act.env
  has_disp = fs.is_a?(JaScope) && fs.has_dispose
  per = fs.is_a?(JaScope) && fs.has_env?
  prev_disp = act.disp
  my_cap = has_disp ? JS:DisposeCap.new : nil
  act.disp = my_cap if has_disp
  begin
    wk_scope_enter(fs, act) if fs.is_a?(JaScope)
    if s.a != nil
      if s.a.kind == :var_decl
        wk_ex(s.a, act)
      else
        wk_ev(s.a, act)
    act.env = js_env_copy(act.env) if per
    ofp = s.osr_fp
    if ofp > 0 && !has_disp && !per && labels == nil && !js_host_polling?() && !(act.f.has_tail && JS_CALL_DEPTH[0] >= 64) && !(JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0])
      rc = jit_run_osr_fp(ofp, act)
      if rc == 0 || rc == 2
        act.env = saved
        return nil
    it = 0
    thr = ofp > 0 ? 0 : (wk_loop_heavy?(s.d) ? 2 : WK_JIT_OSR_THRESH)
    while true
      js_check_deadline()
      js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
      js_gc_backedge(act) if JS_GC_ON[0] && JS_GC_HEAP.size >= JS_GC_NEXT[0]
      if ofp >= 0 && !has_disp && it == thr && !per && labels == nil && !js_host_polling?() && !(act.f.has_tail && JS_CALL_DEPTH[0] >= 64)
        rc = jit_try_osr(s, act)
        ofp = s.osr_fp
        break if rc == 0
        if rc == 2
          act.env = saved
          return nil
      break if s.b != nil && !js_truthy(wk_ev(s.b, act))
      it += 1
      wk_ex(s.d, act)
      r = wk_loop_signal(act, labels)
      if r == WK_RETURN
        break
      break if r == WK_BREAK
      act.env = js_env_copy(act.env) if per
      wk_ev(s.c, act) if s.c != nil
  rescue ex
    if has_disp
      act.disp = prev_disp
      act.env = saved
      js_dispose_resources_sync(my_cap, true, js_error_value(ex))
    act.env = saved
    raise ex
  act.env = saved
  if has_disp
    act.disp = prev_disp
    js_dispose_resources_sync(my_cap, false, nil)
  nil

# The head of a for-in/of: declare-and-bind, or assign, each value.
-> wk_for_head(s, v, act)
  a = s.a
  if a.kind == :var_decl
    wk_bind(a.list[0].a, v, act, true)
  else
    wk_bind(a, v, act, false)
  nil

-> wk_for_in(s, act, labels)
  s = s ## JsNode
  act = act ## WkAct
  fs = s.x
  saved = act.env
  per = fs.is_a?(JaScope) && fs.has_env?
  if s.a.kind == :var_decl && s.a.list[0].b != nil
    # for (var x = init in o): the initializer runs first (Annex B.3.5)
    d0 = s.a.list[0]
    iv = wk_ev(d0.b, act)
    if d0.a.kind == :ident && wk_anonymous_fn?(d0.b) && !(d0.b.kind == :class && wk_class_has_static_name?(d0.b))
      js_set_fn_name(iv, d0.a.str, nil)
    wk_bind(d0.a, iv, act, false)
  wk_scope_enter(fs, act) if fs.is_a?(JaScope)
  obj = wk_ev(s.b, act)
  ks = js_for_in_keys(obj)
  sh0 = obj.is_a?(JS:Object) && !obj.shape.dict ? obj.shape : nil
  i = 0
  while i < ks.size
    js_check_deadline()
    js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
    k = ks[i]
    i += 1
    # a key deleted before it is reached is not visited (skip lookup if shape is unchanged!)
    if !(sh0 != nil && obj.shape == sh0) && js_object?(obj) && !jhas_property?(obj, k)
      next
    if fs.is_a?(JaScope)
      act.env = saved
      wk_scope_enter(fs, act)
    wk_for_head(s, k, act)
    wk_ex(s.d, act)
    r = wk_loop_signal(act, labels)
    if r == WK_RETURN
      act.env = saved
      return nil
    break if r == WK_BREAK
  act.env = saved
  nil

# for await (x of o) is compiled & executed by sm_coro.w (never reached in sync walk.w).
-> wk_for_await(s, act, labels)
  js_throw(js_make_error("SyntaxError", "for await outside async function"))

-> wk_for_of(s, act, labels)
  s = s ## JsNode
  act = act ## WkAct
  return wk_for_await(s, act, labels) if s.has?(F_AWAIT)
  fs = s.x
  saved = act.env
  per = fs.is_a?(JaScope) && fs.has_env?
  is_using = s.a.kind == :var_decl && s.a.str == "using"
  # the right side is evaluated in the head's scope (its let bindings' dead zone), as the
  # analysis resolved it
  wk_scope_enter(fs, act) if fs.is_a?(JaScope)
  wk_for_of_from(s, act, labels, saved, wk_ev(s.b, act))

# The rest of a for-of once its iterable is evaluated (also tier 0's register code's way to
# run one over anything but a plain array or string, wkvm.w).
-> wk_for_of_from(s, act, labels, saved, iter_obj)
  s = s ## JsNode
  act = act ## WkAct
  fs = s.x
  is_using = s.a.kind == :var_decl && s.a.str == "using"
  if js_nullish?(iter_obj)
    # JSC quotes the head from the binding (or the declaration, for a pattern) to the iterable
    d = s.a.kind == :var_decl && s.a.list.size == 1 ? s.a.list[0].a : nil
    p0 = d != nil && d.kind == :ident ? d.pos : s.a.pos
    t = wk_src_text(act, s.b)
    t = act.f.analysis.src.slice(p0, s.b.fin - p0) if t != nil && p0 < s.b.pos
    m = (iter_obj == nil ? "undefined" : "null") + " is not an object"
    js_throw_type(t == nil ? m : m + " (evaluating '" + t + "')")
  rec = js_loop_iterator(iter_obj)
  begin
    while true
      js_check_deadline()
      js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
      v = js_iter_step(rec)
      break if v == JS_ITER_DONE
      if fs.is_a?(JaScope)
        act.env = saved
        wk_scope_enter(fs, act)
      if is_using
        prev_disp = act.disp
        iter_cap = JS:DisposeCap.new
        act.disp = iter_cap
        begin
          js_add_disposable_resource(iter_cap, v, :sync, false, nil)
          wk_for_head(s, v, act)
          wk_ex(s.d, act)
        rescue ex2
          act.disp = prev_disp
          js_dispose_resources_sync(iter_cap, true, js_error_value(ex2))
        act.disp = prev_disp
        js_dispose_resources_sync(iter_cap, false, nil)
      else
        wk_for_head(s, v, act)
        wk_ex(s.d, act)
      r = wk_loop_signal(act, labels)
      if r != 0 && r != WK_CONTINUE
        js_iter_close(rec)
        break
  rescue ex
    js_iter_close_quiet(rec)
    act.env = saved
    raise ex
  act.env = saved
  nil

-> wk_labeled(s, act, labels)
  a = s.a
  k = a.kind
  return wk_labeled(a, act, labels + [a.str]) if k == :labeled
  return wk_for(a, act, labels) if k == :for
  return wk_while(a, act, labels) if k == :while
  return wk_do_while(a, act, labels) if k == :do_while
  return wk_switch(a, act, labels) if k == :switch
  return wk_for_in(a, act, labels) if k == :for_in
  return wk_for_of(a, act, labels) if k == :for_of
  wk_ex(a, act)
  if act.sig == WK_BREAK && act.label != nil && labels.include?(act.label)
    act.sig = 0
    act.label = nil
  nil

-> wk_try(s, act)
  s = s ## JsNode
  act = act ## WkAct
  return wk_try_catch(s, act) if s.d == nil
  # try/finally: the finally block runs after the try (and catch) completes however it
  # completes; its own abrupt completion replaces the pending one
  saved = act.env
  pending = nil
  begin
    if s.c != nil
      wk_try_catch(s, act)
    else
      wk_ex(s.a, act)
  rescue ex
    raise ex if ex.is_a?(JS:TimeoutError)
    JS_CUR_ACT[0] = act
    pending = ex
  act.env = saved
  sg = act.sig
  lb = act.label
  rv = act.rv
  act.sig = 0
  act.label = nil
  act.rv = nil
  wk_block(s.d, s.d.list, act)
  if act.sig == 0
    raise pending if pending != nil
    act.sig = sg
    act.label = lb
    act.rv = rv
  nil

-> wk_try_catch(s, act)
  s = s ## JsNode
  act = act ## WkAct
  saved = act.env
  begin
    wk_ex(s.a, act)
  rescue ex
    raise ex if ex.is_a?(JS:TimeoutError)
    JS_CUR_ACT[0] = act
    act.env = saved
    # A throw during IteratorClose or disposal supersedes the previous
    # completion. The catch block starts with ordinary control flow.
    act.sig = 0
    act.label = nil
    act.rv = nil
    cs = s.x
    cs = nil if !cs.is_a?(JaScope)
    wk_scope_enter(cs, act) if cs != nil
    if s.b != nil
      v = js_error_value(ex)
      if s.b.kind == :ident
        wk_write(cs.names[s.b.str], v, act)
      else
        wk_bind(s.b, v, act, true)
    wk_block(s.c, s.c.list, act)
    act.env = saved
  nil

# Build/fetch cached switch dispatch metadata on s.d:
#   [has_fn_decls (bool), lit_map (Hash or nil), dflt_idx (int)]
# Eliminates per-execution function-declaration rescans and gives O(1) dispatch for dense switches.
-> wk_switch_meta(s)
  m = s.d
  return m if m != nil
  n = s.list.size
  has_fn = false
  all_lit = n >= 4
  dflt = n
  lmap = nil
  i = 0
  while i < n
    c = s.list[i]
    if c.a == nil
      dflt = i
    elsif all_lit
      ck = c.a.kind
      if ck != :num && ck != :string
        all_lit = false
    if !has_fn
      j = 0
      while j < c.list.size
        if wk_unwrap_labeled_fn(c.list[j]) != nil
          has_fn = true
          break
        j += 1
    i += 1
  if all_lit
    lmap = {}
    i = 0
    while i < n
      c = s.list[i]
      if c.a != nil
        kv = c.a.kind == :num ? c.a.a : c.a.str
        # Preserve first matching clause (JS evaluates case expressions in order)
        lmap[kv] = i if !lmap.has_key?(kv)
      i += 1
  m = [has_fn, lmap, dflt]
  s.d = m
  m

-> wk_switch(s, act, labels)
  s = s ## JsNode
  act = act ## WkAct
  saved = act.env
  bs = s.x
  d = wk_ev(s.a, act)
  wk_scope_enter(bs, act) if bs.is_a?(JaScope)
  n = s.list.size
  meta = wk_switch_meta(s)
  if meta[0]
    hi = 0
    while hi < n
      wk_hoist_functions(s.list[hi].list, act)
      hi += 1
  lmap = meta[1]
  ix = -1
  if lmap != nil && (js_number?(d) || js_string?(d))
    # O(1) dense literal switch lookup (NaN never matches any case via ===)
    if js_string?(d) || d == d
      k = js_number?(d) && d == ~0.0 ? ~0.0 : d
      hit = lmap[k]
      ix = hit != nil ? hit : meta[2]
    else
      ix = meta[2]
  else
    dflt = n
    i = 0
    while i < n && ix < 0
      c = s.list[i]
      if c.a == nil
        dflt = i
      elsif js_seq(d, wk_ev(c.a, act))
        ix = i
      i += 1
    if ix < 0
      while i < n
        dflt = i if s.list[i].a == nil
        i += 1
      ix = dflt
  i = ix
  while i < n
    wk_stmts(s.list[i].list, act)
    break if act.sig != 0
    i += 1
  if act.sig == WK_BREAK && (act.label == nil || (labels != nil && labels.include?(act.label)))
    act.sig = 0
    act.label = nil
  act.env = saved
  nil

# ---- expressions ----

-> wk_ev(e, act)
  e = e ## JsNode
  act = act ## WkAct
  lim = JIT_RT_TBL[156]
  if lim > 0
    sp = jit_cur_sp()
    js_throw_range("Maximum call stack size exceeded.") if sp < lim && (JIT_RT_TBL[155] - sp) <= JIT_RT_TBL[157]
  k = e.kind
  if k == :ident
    return wk_read_ident(e, act)
  if k == :num
    return e.a
  if k == :string
    return e.str
  if k == :member
    return wk_member(e, act)
  if k == :call || k == :tagged_template
    act.pos = e
    return wk_call_expr(e, act)
  if k == :binary
    return wk_binary(e, act)
  if k == :assign
    return wk_assign(e, act)
  wk_ev_more(e, act, k)

# o.p / o[k] (not a call's callee).
-> wk_member(e, act)
  e = e ## JsNode
  act = act ## WkAct
  return act.argc.to_f if e.has?(F_ARGS_LEN)
  ea = e.a ## JsNode
  return wk_super_get(e, act) if ea.kind == :super
  o = wk_ev(ea, act)
  if e.has?(F_COMPUTED)
    idx = wk_ev(e.b, act)
    if js_array?(o) && (js_array_flags(o) & 15) == JS_AF_ARRAY && js_number?(idx)
      ii = jsr_i32(wvalue_bits(idx) ## i64)
      if ii >= 0 && ii < o.size && ii.to_f == idx
        return o[ii]
    wk_throw_nullish(o, act, e) if js_nullish?(o)
    return js_getv(o, idx)
  wk_throw_nullish(o, act, e) if js_nullish?(o)
  eb = e.b ## JsNode
  if eb.kind == :private_name
    act.pos = e
    return js_priv_get(o, wk_read_ref(eb.x, act))
  js_getp_ic(o, eb.str, wk_ic(e))

# The kinds wk_ev does not handle itself (kept apart so the common kinds run in a small frame).
-> wk_ev_more(e, act, k)
  e = e ## JsNode
  act = act ## WkAct
  if k == :logical
    if e.a.kind == :logical
      stack = []
      cur = e
      while cur.kind == :logical
        stack.push(cur)
        cur = cur.a
      v = wk_ev(cur, act)
      si = stack.size - 1
      while si >= 0
        nd = stack[si]
        op = nd.str
        if op == "&&"
          v = wk_ev(nd.b, act) if js_truthy(v)
        elsif op == "||"
          v = wk_ev(nd.b, act) if !js_truthy(v)
        else
          v = wk_ev(nd.b, act) if js_nullish?(v)
        si -= 1
      return v
    a = wk_ev(e.a, act)
    if e.str == "&&"
      return js_truthy(a) ? wk_ev(e.b, act) : a
    if e.str == "||"
      return js_truthy(a) ? a : wk_ev(e.b, act)
    return js_nullish?(a) ? wk_ev(e.b, act) : a
  if k == :this
    return wk_this(e, act)
  if k == :true
    return true
  if k == :false
    return false
  if k == :null
    return JS_NULL
  if k == :unary
    return wk_unary(e, act)
  if k == :update
    return wk_update(e, act)
  if k == :cond
    cur = e
    while cur.kind == :cond
      cur = js_truthy(wk_ev(cur.a, act)) ? cur.b : cur.c
    return wk_ev(cur, act)
  if k == :function || k == :arrow
    jf = e.x
    return js_closure(wk_code(jf), wk_env_for(jf, act))
  if k == :new
    act.pos = e
    return wk_new(e, act)
  if k == :array
    return wk_array(e, act)
  if k == :object
    return wk_object(e, act)
  if k == :seq
    v = nil
    i = 0
    while i < e.list.size
      v = wk_ev(e.list[i], act)
      i += 1
    return v
  if k == :yield
    v = e.a == nil ? nil : wk_ev(e.a, act)
    act.pos = e.pos
    return wk_suspend(act, 1, v) if e.has?(F_DELEGATE)
    return wk_suspend(act, 2, v) if act.f.node.has?(F_ASYNC)
    return wk_suspend(act, 0, v)
  if k == :await
    v = wk_ev(e.a, act)
    act.pos = e.pos
    return wk_suspend(act, 3, v)
  if k == :class
    return wk_class(e, act)
  if k == :meta_property
    return js_mod_get_meta(wk_enclosing_mod(act)) if e.str == "import.meta"
    return wk_special(e, act, :nt)
  if k == :import_call
    spec_v = wk_ev(e.a, act)
    opts_v = e.b == nil ? nil : wk_ev(e.b, act)
    em = wk_enclosing_mod(act)
    ref_url = em != nil ? em.url : JS_CURRENT_URL[0]
    phase = e.str == "defer" ? :defer : (e.str == "source" ? :source : :evaluation)
    return js_mod_dynamic_import(ref_url, spec_v, opts_v, phase)
  if k == :template
    sb = StringBuffer()
    i = 0
    while i < e.list.size
      sb.append(e.list[i].str)
      sb.append(js_template_string(wk_ev(e.a[i], act))) if i < e.a.size
      i += 1
    r = sb.to_s
    ccall("w_value_free_w", sb)
    return js_wtf8_rejoin(r)
  if k == :chain
    v = wk_chain(e.a, act)
    return v == WK_SHORT ? nil : v
  if k == :regex
    return js_regexp_create(e.str, e.a)
  if k == :bigint
    bv = e.x
    if bv == nil
      bv = js_bigint_literal(e.str)
      e.x = bv
      jit_keep(bv)
    return bv
  js_throw(js_make_error("SyntaxError", "tier 0: expression " + k.to_s))


-> wk_template_object(t)
  tc = js_realm().template_cache
  tobj = tc[t]
  if tobj == nil
    cooked = []
    raw = []
    t.list.each ->(q)
      cooked.push(q.str)
      raw.push(q.a)
    tobj = js_template_object(cooked, raw)
    tc[t] = tobj
  tobj

# Optional chains: WK_SHORT travels out of the chain when a ?. link meets null/undefined.
+ WkShort
  -> new
    nil
WK_SHORT = WkShort.new

-> wk_chain(e, act)
  e = e ## JsNode
  act = act ## WkAct
  k = e.kind
  if k == :member
    return act.argc.to_f if e.has?(F_ARGS_LEN)
    return wk_super_get(e, act) if e.a.kind == :super
    o = wk_chain(e.a, act)
    return WK_SHORT if o == WK_SHORT
    return WK_SHORT if e.has?(F_OPTIONAL) && js_nullish?(o)
    if js_nullish?(o)
      wk_ev(e.b, act) if e.has?(F_COMPUTED)
      wk_throw_nullish(o, act, e)
    return js_getv(o, wk_ev(e.b, act)) if e.has?(F_COMPUTED)
    return js_priv_get(o, wk_read_ref(e.b.x, act)) if e.b.kind == :private_name
    return js_getp_ic(o, e.b.str, wk_ic(e))
  if k == :call
    c = e.a
    return wk_super_call(e, act) if c.kind == :super
    # In (o?.m)(arg)?.x the inner chain ends before the call. Likewise
    # eval(src)?.x still performs a direct eval before the optional read.
    return wk_call_expr(e, act) if !e.has?(F_OPTIONAL) && (c.kind == :chain || e.d.is_a?(JaScope))
    c = c.a if c.kind == :chain
    this = nil
    f = nil
    if c.kind == :member
      if c.a.kind == :super
        f = wk_super_get(c, act)
        this = wk_this_for(c.a, act)
      else
        this = wk_chain(c.a, act)
        return WK_SHORT if this == WK_SHORT
        return WK_SHORT if c.has?(F_OPTIONAL) && js_nullish?(this)
        if js_nullish?(this)
          wk_ev(c.b, act) if c.has?(F_COMPUTED)
          wk_throw_nullish(this, act, c)
        if c.b.kind == :private_name
          act.pos = c
          f = js_priv_get(this, wk_read_ref(c.b.x, act))
        else
          f = c.has?(F_COMPUTED) ? js_getv(this, wk_ev(c.b, act)) : js_getp_ic(this, c.b.str, wk_ic(c))
    elsif c.kind == :ident && (act.f.dynamic || c.x.binding.kind == :dyn_eval)
      ref = wk_dynamic_callee(c, act)
      this = ref[0]
      f = ref[1]
    else
      f = wk_chain(c, act)
      return WK_SHORT if f == WK_SHORT
    return WK_SHORT if e.has?(F_OPTIONAL) && js_nullish?(f)
    return wk_call_args(f, this, e, act, e.has?(F_TAIL))
  wk_ev(e, act)

-> wk_read_ident(e, act)
  e = e ## JsNode
  act = act ## WkAct
  ref = e.x ## JaRef
  v = wk_ref_fast_get(ref, act)
  return v if !wk_tdz?(v)
  b = ref.binding ## JaBinding
  if b.kind == :global && b.writes == 0 && !act.f.dynamic
    nm = e.str
    return nil if nm == "undefined"
  if b.global? && b.kind != :import && b.kind != :dyn_eval && !act.f.dynamic
    # (wk_read_ref's global case, knowing the node: a missing global's ReferenceError
    # points past the name, as JSC's stack does)
    c = wk_cell(b) ## JS:GlobalCell
    v = c.value
    if wk_same?(v, JS_HOLE)
      js_throw_reference("Cannot access '" + b.name + "' before initialization.") if b.kind == :lexical || js_lexical_map().has_key?(b.name)
      act.pos = e
    # (a script-level let/const/class: its cell is the lexical map's own entry, the one
    # js_gget's slow path, taken for every const, would look up by name)
    return v if b.kind == :lexical
    return js_gget(c)
  wk_read_ref(ref, act)

-> wk_this(e, act)
  e = e ## JsNode
  act = act ## WkAct
  f = act.f
  if !f.arrow || f.script || f.mod_rec != nil
    v = (!f.script && f.mod_rec == nil && f.this_binding != nil && f.this_binding.slot >= 0) ? js_env_get(act.env_at_entry, f.this_binding.slot) : act.this
    js_throw_reference("'super()' must be called in derived constructor before accessing |this| or returning non-object.") if v == JS_TDZ
    return v
  g = f
  while g.arrow
    g = g.parent
  return js_realm().global if g.script
  return nil if g.mod_rec != nil
  wk_read_binding_from(g.this_binding, e.x.scope, act)

WK_OPS = {"+" => 1, "-" => 2, "*" => 3, "/" => 4, "%" => 5, "<" => 6, ">" => 7, "<=" => 8, ">=" => 9, "===" => 10, "!==" => 11, "==" => 12, "!=" => 13, "|" => 14, "&" => 15, "^" => 16, "<<" => 17, ">>" => 18, ">>>" => 19, "**" => 20, "instanceof" => 21, "in" => 22}
WK_AOPS = {"+=" => 1, "-=" => 2, "*=" => 3, "/=" => 4, "%=" => 5, "|=" => 14, "&=" => 15, "^=" => 16, "<<=" => 17, ">>=" => 18, ">>>=" => 19, "**=" => 20}

-> wk_binop_code(c, a, b, op = "")
  return js_add(a, b) if c == 1
  return js_sub(a, b) if c == 2
  return js_mul(a, b) if c == 3
  return js_div(a, b) if c == 4
  return js_mod(a, b) if c == 5
  return js_lt(a, b) if c == 6
  return js_gt(a, b) if c == 7
  return js_le(a, b) if c == 8
  return js_ge(a, b) if c == 9
  return js_seq(a, b) if c == 10
  return !js_seq(a, b) if c == 11
  return js_eq(a, b) if c == 12
  return !js_eq(a, b) if c == 13
  return js_bitor(a, b) if c == 14
  return js_bitand(a, b) if c == 15
  return js_bitxor(a, b) if c == 16
  return js_shl(a, b) if c == 17
  return js_sar(a, b) if c == 18
  return js_shr(a, b) if c == 19
  return js_pow(a, b) if c == 20
  return js_instanceof(a, b) if c == 21
  return js_in(a, b) if c == 22
  js_throw(js_make_error("SyntaxError", "tier 0: operator " + op))

-> wk_binop(op, a, b)
  wk_binop_code(WK_OPS[op], a, b, op)

-> wk_assign_op(e, cur, rhs)
  e = e ## JsNode
  c = e.d
  if c == nil
    c = WK_AOPS[e.str]
    e.d = c
  wk_binop_code(c, cur, rhs, e.str)

-> wk_binary(e, act)
  e = e ## JsNode
  act = act ## WkAct
  ea = e.a ## JsNode
  if ea.kind == :private_name
    o = wk_ev(e.b, act)
    js_throw_type(js_jsc_desc(o) + " is not an Object.") if !js_object?(o)
    return o.is_a?(JS:Base) && o.priv_has?(wk_read_ref(e.a.x, act))
  if ea.kind == :binary
    stack = []
    cur = e
    while cur.kind == :binary && cur.a.kind != :private_name
      stack.push(cur)
      cur = cur.a
    a = wk_ev(cur, act)
    si = stack.size - 1
    while si >= 0
      nd = stack[si]
      b = wk_ev(nd.b, act)
      c = nd.d
      if c == nil
        c = WK_OPS[nd.str]
        nd.d = c
      if js_number?(a) && js_number?(b)
        if c == 1
          a = a + b
        elsif c == 2
          a = a - b
        elsif c == 3
          a = a * b
        elsif c == 6
          a = a < b
        elsif c == 7
          a = a > b
        elsif c == 8
          a = a <= b
        elsif c == 9
          a = a >= b
        elsif c == 10
          a = a == b
        elsif c == 11
          a = a != b
        else
          wk_check_relational(nd, c, b, act) if c >= 21
          a = wk_binop_code(c, a, b, nd.str)
      else
        wk_check_relational(nd, c, b, act) if c >= 21
        a = wk_binop_code(c, a, b, nd.str)
      si -= 1
    return a
  a = wk_ev(e.a, act)
  b = wk_ev(e.b, act)
  c = e.d
  if c == nil
    c = WK_OPS[e.str]
    e.d = c
  if js_number?(a) && js_number?(b)
    return a + b if c == 1
    return a - b if c == 2
    return a * b if c == 3
    return a < b if c == 6
    return a > b if c == 7
    return a <= b if c == 8
    return a >= b if c == 9
    return a == b if c == 10
    return a != b if c == 11
  wk_check_relational(e, c, b, act) if c >= 21
  wk_binop_code(c, a, b, e.str)

-> wk_unary(e, act)
  e = e ## JsNode
  act = act ## WkAct
  op = e.str
  if op == "typeof"
    a = e.a
    if a.kind == :ident
      return js_typeof(js_mod_read_import(a.x.binding.scope.func.mod_rec, a.x.binding.name)) if a.x.binding.kind == :import
      if act.f.dynamic || a.x.binding.kind == :dyn_eval
        dyn = wk_dyn_find(a.str, a.x, act)
        if dyn != nil
          return js_typeof(dyn[0] == :with ? wk_with_get(dyn[1], a.str, act.strict) : dyn[1][a.str])
      if a.x.binding.global?
        c = wk_cell(a.x.binding)
        if c.value == JS_HOLE && (a.x.binding.kind == :lexical || js_lexical_map().has_key?(a.str))
          js_throw_reference("Cannot access '" + a.str + "' before initialization.")
        return js_gtypeof(c)
    return js_typeof(wk_ev(a, act))
  if op == "delete"
    a = e.a
    if a.kind == :chain
      ce = a.a
      if ce.kind == :member
        o = wk_chain(ce.a, act)
        return true if o == WK_SHORT
        return true if ce.has?(F_OPTIONAL) && js_nullish?(o)
        key = ce.has?(F_COMPUTED) ? wk_ev(ce.b, act) : ce.b.str
        wk_throw_nullish(o, act, e) if js_nullish?(o)
        return js_delete(o, key, act.strict)
      wk_chain(ce, act)
      return true
    if a.kind == :member
      if a.a.kind == :super
        wk_this_for(a.a, act)
        wk_ev(a.b, act) if a.has?(F_COMPUTED)
        js_throw_reference("Unsupported reference to 'super'")
      o = wk_ev(a.a, act)
      key = a.has?(F_COMPUTED) ? wk_ev(a.b, act) : a.b.str
      wk_throw_nullish(o, act, e) if js_nullish?(o)
      return js_delete(o, key, act.strict)
    if a.kind == :ident
      if act.f.dynamic || a.x.binding.kind == :dyn_eval
        dyn = wk_dyn_find(a.str, a.x, act)
        if dyn != nil
          return js_delete(dyn[1], a.str, false) if dyn[0] == :with
          dyn[1].delete(a.str)
          return true
      b = a.x.binding
      return js_delete(js_realm().global, a.str, false) if b.kind == :dyn_eval
      if b.global?
        return false if b.kind == :lexical
        return js_delete(js_realm().global, a.str, false)
      return false
    wk_ev(a, act)
    return true
  v = wk_ev(e.a, act)
  return !js_truthy(v) if op == "!"
  return js_neg(v) if op == "-"
  return js_plus(v) if op == "+"
  return js_bitnot(v) if op == "~"
  return nil if op == "void"
  js_throw(js_make_error("SyntaxError", "tier 0: unary " + op))

-> wk_update(e, act)
  e = e ## JsNode
  act = act ## WkAct
  t = e.a ## JsNode
  inc = e.str == "++"
  if t.kind == :call
    wk_ev(t, act)
    js_throw_reference("Invalid left-hand side expression in update")
  if t.kind == :ident
    if act.f.dynamic || t.x.binding.kind == :dyn_eval
      dyn = wk_dyn_find(t.str, t.x, act)
      if dyn != nil
        old = js_tonumeric(dyn[0] == :with ? wk_with_get(dyn[1], t.str, act.strict) : dyn[1][t.str])
        nv = js_inc(old, inc)
        if dyn[0] == :with
          wk_with_set(dyn[1], t.str, nv, act.strict)
        else
          dyn[1][t.str] = nv
        return e.has?(F_PREFIX) ? nv : old
    old = js_tonumeric(wk_read_ref_static(t.x, act))
    nv = js_inc(old, inc)
    wk_write_ref_static(t.x, nv, act)
    return e.has?(F_PREFIX) ? nv : old
  if t.a.kind == :super
    this = wk_this_for(t.a, act)
    raw_key = t.has?(F_COMPUTED) ? wk_ev(t.b, act) : t.b.str
    fo = wk_special(t.a, act, :fo)
    bv = jget_prototype_of(fo.home)
    js_throw_type("null is not an object") if bv == JS_NULL
    key = t.has?(F_COMPUTED) ? js_to_property_key(raw_key) : raw_key
    old = js_tonumeric(jget(bv, key, js_enc_recv(this)))
    nv = js_inc(old, inc)
    ok = jset(bv, key, nv, js_enc_recv(this))
    js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
    return e.has?(F_PREFIX) ? nv : old
  o = wk_ev(t.a, act)
  if t.b.kind == :private_name
    pn = wk_read_ref(t.b.x, act)
    wk_throw_nullish(o, act, t) if js_nullish?(o)
    act.pos = t
    old = js_tonumeric(js_priv_get(o, pn))
    nv = js_inc(old, inc)
    js_priv_set(o, pn, nv)
    return e.has?(F_PREFIX) ? nv : old
  if !t.has?(F_COMPUTED)
    key = t.b.str
    wk_throw_nullish(o, act, t) if js_nullish?(o)
    old = js_tonumeric(js_getp_ic(o, key, wk_ic(e)))
    nv = js_inc(old, inc)
    js_setp_ic(o, key, nv, wk_ic(t), act.strict)
    return e.has?(F_PREFIX) ? nv : old
  raw_key = wk_ev(t.b, act)
  wk_throw_nullish(o, act, t) if js_nullish?(o)
  key = js_to_property_key(raw_key)
  old = js_tonumeric(js_getv(o, key))
  nv = js_inc(old, inc)
  js_setv(o, key, nv, act.strict)
  e.has?(F_PREFIX) ? nv : old

-> wk_assign(e, act)
  e = e ## JsNode
  act = act ## WkAct
  op = e.str
  t = e.a ## JsNode
  if t.kind == :call
    wk_ev(t, act)
    js_throw_reference("Invalid left-hand side in assignment")
  if t.kind == :ident
    ref = t.x ## JaRef
    if act.f.dynamic || ref.binding.kind == :dyn_eval
      dyn = wk_dyn_find(t.str, ref, act)
      if dyn != nil
        if op == "="
          v = wk_ev(e.b, act)
        elsif op == "&&=" || op == "||=" || op == "??="
          cur = dyn[0] == :with ? wk_with_get(dyn[1], t.str, act.strict) : dyn[1][t.str]
          return cur if op == "&&=" && !js_truthy(cur)
          return cur if op == "||=" && js_truthy(cur)
          return cur if op == "??=" && !js_nullish?(cur)
          v = wk_ev(e.b, act)
        else
          cur = dyn[0] == :with ? wk_with_get(dyn[1], t.str, act.strict) : dyn[1][t.str]
          v = wk_assign_op(e, cur, wk_ev(e.b, act))
        if dyn[0] == :with
          wk_with_set(dyn[1], t.str, v, act.strict)
        else
          dyn[1][t.str] = v
        return v
    strict_unres = act.strict && op == "=" && ref.binding.kind == :global && wk_same?(wk_cell(ref.binding).value, JS_HOLE) && !js_lexical_map().has_key?(ref.binding.name)
    if op == "="
      v = wk_ev(e.b, act)
      js_throw_reference("Can't find variable: " + ref.binding.name) if strict_unres
    elsif op == "&&=" || op == "||=" || op == "??="
      cur = wk_read_ref_static(ref, act)
      return cur if op == "&&=" && !js_truthy(cur)
      return cur if op == "||=" && js_truthy(cur)
      return cur if op == "??=" && !js_nullish?(cur)
      v = wk_ev(e.b, act)
    else
      v = wk_assign_op(e, wk_read_ref_static(ref, act), wk_ev(e.b, act))
    wk_write_ref_static(ref, v, act)
    return v
  if t.kind == :object_pattern || t.kind == :array_pattern
    v = wk_ev(e.b, act)
    wk_bind(t, v, act, false)
    return v
  if t.a.kind == :super
    this = wk_this_for(t.a, act)
    raw_key = t.has?(F_COMPUTED) ? wk_ev(t.b, act) : t.b.str
    fo = wk_special(t.a, act, :fo)
    bv = jget_prototype_of(fo.home)
    if op == "="
      v = wk_ev(e.b, act)
      js_throw_type("null is not an object") if bv == JS_NULL
      key = t.has?(F_COMPUTED) ? js_to_property_key(raw_key) : raw_key
      ok = jset(bv, key, v, js_enc_recv(this))
      js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
      return v
    js_throw_type("null is not an object") if bv == JS_NULL
    key = t.has?(F_COMPUTED) ? js_to_property_key(raw_key) : raw_key
    cur = jget(bv, key, js_enc_recv(this))
    if op == "&&=" || op == "||=" || op == "??="
      return cur if (op == "&&=" && !js_truthy(cur)) || (op == "||=" && js_truthy(cur)) || (op == "??=" && !js_nullish?(cur))
      v = wk_ev(e.b, act)
    else
      v = wk_binop(op.slice(0, op.size - 1), cur, wk_ev(e.b, act))
    ok = jset(bv, key, v, js_enc_recv(this))
    js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
    return v
  o = wk_ev(t.a, act)
  if t.b.kind == :private_name
    pn = wk_read_ref(t.b.x, act)
    if op == "&&=" || op == "||=" || op == "??="
      wk_throw_nullish(o, act, t) if js_nullish?(o)
      cur = js_priv_get(o, pn)
      return cur if (op == "&&=" && !js_truthy(cur)) || (op == "||=" && js_truthy(cur)) || (op == "??=" && !js_nullish?(cur))
      v = wk_ev(e.b, act)
    else
      wk_throw_nullish(o, act, t) if op != "=" && js_nullish?(o)
      act.pos = t
      v = op == "=" ? wk_ev(e.b, act) : wk_binop(op.slice(0, op.size - 1), js_priv_get(o, pn), wk_ev(e.b, act))
    wk_throw_nullish(o, act, e) if js_nullish?(o)
    act.pos = e
    js_priv_set(o, pn, v)
    return v
  if op == "&&=" || op == "||=" || op == "??="
    raw_key = t.has?(F_COMPUTED) ? wk_ev(t.b, act) : t.b.str
    wk_throw_nullish(o, act, t) if js_nullish?(o)
    key = t.has?(F_COMPUTED) ? js_to_property_key(raw_key) : raw_key
    cur = js_getv(o, key)
    return cur if (op == "&&=" && !js_truthy(cur)) || (op == "||=" && js_truthy(cur)) || (op == "??=" && !js_nullish?(cur))
    v = wk_ev(e.b, act)
    js_setv(o, key, v, act.strict)
    return v
  if !t.has?(F_COMPUTED)
    key = t.b.str
    wk_throw_nullish(o, act, t) if op != "=" && js_nullish?(o)
    v = op == "=" ? wk_ev(e.b, act) : wk_assign_op(e, js_getp_ic(o, key, wk_ic(e)), wk_ev(e.b, act))
    wk_throw_nullish(o, act, e) if js_nullish?(o)
    js_setp_ic(o, key, v, wk_ic(t), act.strict)
    return v
  raw_key = wk_ev(t.b, act)
  if op == "="
    v = wk_ev(e.b, act)
    if js_array?(o) && (js_array_flags(o) & 15) == JS_AF_ARRAY && js_number?(raw_key)
      ii = jsr_i32(wvalue_bits(raw_key) ## i64)
      if ii >= 0 && ii < o.size && ii.to_f == raw_key
        o[ii] = v
        return v
    wk_throw_nullish(o, act, e) if js_nullish?(o)
    js_setv(o, raw_key, v, act.strict)
    return v
  wk_throw_nullish(o, act, t) if js_nullish?(o)
  key = js_to_property_key(raw_key)
  v = wk_assign_op(e, js_getv(o, key), wk_ev(e.b, act))
  js_setv(o, key, v, act.strict)
  v

# ---- JavaScriptCore's wording for errors the evaluator raises ----
# JSC quotes the failing expression's source: "undefined is not an object (evaluating
# 'a.b')", "o.f is not a function. (In 'o.f()', 'o.f' is undefined)", "1 is not a
# constructor (evaluating 'new C()')". Code without source (compiled units) gets the
# message alone, as JSC's own native code does.

# The source text of node n in the running function, nil when unknown.
-> wk_src_text(act, n)
  f = act.f
  return nil if f == nil || n == nil || !f.is_a?(JaFunc)
  an = f.analysis
  return nil if an == nil
  s = an.src
  return nil if s == nil || n.pos < 0 || n.fin <= n.pos || n.fin > s.size
  s.slice(n.pos, n.fin - n.pos)

-> wk_evaluating(msg, act, n)
  t = wk_src_text(act, n)
  t == nil ? msg : msg + " (evaluating '" + t + "')"

# A property read or write on undefined / null; n is the expression JSC quotes (the
# stack points at the member's dot, as JSC's does).
-> wk_throw_nullish(v, act, n)
  act.pos = (n.kind == :assign || n.kind == :unary) && n.a.kind == :member ? n.a : n
  js_throw_type(wk_evaluating((v == nil ? "undefined" : "null") + " is not an object", act, n))

# The '(' that opens call e's arguments: the first one after the callee (past its closing
# parentheses, `?.`, blanks and comments).
-> wk_args_lparen(s, e)
  i = e.a.fin
  lim = e.fin
  while i < lim
    c = s.byte_at(i)
    return i if c == 40
    if c == 47 && i + 1 < lim && s.byte_at(i + 1) == 42
      j = s.index("*/", i + 2)
      return -1 if j == nil
      i = j + 2
    elsif c == 47 && i + 1 < lim && s.byte_at(i + 1) == 47
      j = s.index("\n", i + 2)
      return -1 if j == nil
      i = j + 1
    else
      i += 1
  -1

# Calling f, which is not callable, at call node e.
-> wk_throw_not_callable(e, f, act)
  act.pos = e
  plain = js_jsc_desc(f) + " is not a function"
  t = wk_src_text(act, e)
  lp = t == nil ? -1 : wk_args_lparen(act.f.analysis.src, e)
  js_throw_type(plain) if lp < e.pos
  base = t.slice(0, lp - e.pos)
  what = f.is_a?(JS:Symbol) ? "a Symbol" : (js_object?(f) ? "an instance of " + js_jsc_class_name(f) : js_jsc_desc(f))
  js_throw_type(base + " is not a function. (In '" + t + "', '" + base + "' is " + what + ")")

# `new f(...)` at node e: JSC also refuses Symbol and BigInt here ("function is not a constructor").
-> wk_check_ctor(e, f, act)
  act.pos = e
  ok = js_is_constructor?(f)
  if ok && (jsr_kind(wvalue_bits(f) ## i64) & 15) == KIND_NATIVE
    nm = f.name
    ok = !((nm == "Symbol" || nm == "BigInt") && f == js_realm().intrinsic(nm))
  js_throw_type(wk_evaluating(js_jsc_desc(f) + " is not a constructor", act, e)) if !ok
  nil

# `a in b` / `a instanceof b` with an unusable right-hand side (binary node e).
-> wk_check_relational(e, c, b, act)
  act.pos = e.b
  if c == 22
    return nil if js_object?(b)
    plain = js_jsc_desc(b) + " is not an Object."
    t = wk_src_text(act, e)
    js_throw_type(plain) if t == nil
    j = wk_last_index(t, "in")
    js_throw_type(plain) if j < 0
    js_throw_type(plain + " (evaluating '" + t + "')") if t.index("in") != j
    js_throw_type(t.slice(j + 2, t.size - j - 2).strip + " is not an Object. (evaluating '" + t + "')")
  if c == 21 && js_object?(b) && !js_callable?(b) && js_get_method(b, SYM_HAS_INSTANCE) == nil
    t = wk_src_text(act, e)
    plain = js_jsc_desc(b) + " is not a function"
    js_throw_type(plain) if t == nil
    j = wk_last_index(t, "instanceof")
    js_throw_type(js_jsc_desc(b) + "  is not a function (evaluating '" + t + "')") if j < 0 || t.index("instanceof") != j
    js_throw_type(t.slice(j + 10, t.size - j - 10).strip + " is not a function. (evaluating '" + t + "')")
  nil

-> wk_last_index(t, w)
  j = -1
  i = t.index(w)
  while i != nil
    j = i
    i = t.index(w, i + 1)
  j

# The inline cache of a property node (made on first use; kept in the node's x).
-> wk_ic(e)
  e = e ## JsNode
  ic = e.x
  if ic == nil
    ic = i64[4]
    e.x = ic
  ic

-> wk_args(list, act)
  act = act ## WkAct
  out = []
  i = 0
  while i < list.size
    x = list[i]
    if x.kind == :spread
      js_append_iterable(out, wk_ev(x.a, act))
    else
      out.push(wk_ev(x, act))
    i += 1
  out

-> wk_has_spread?(list)
  i = 0
  while i < list.size
    return true if list[i] != nil && list[i].kind == :spread
    i += 1
  false



# Record up to 4 (shape, fn) pairs on a method call node for JIT polymorphic inlining.

-> wk_record_poly_site(e, sh, fn)
  p = e.x
  if p == nil
    e.x = [sh, fn]
    r = js_realm()
    r.poly_counts[e] = [1] if r != nil
    jit_keep(fn)
    return nil
  return nil if !p.is_a?(Array)
  r = js_realm()
  cnts = r == nil ? nil : r.poly_counts[e]
  i = 0
  while i < p.size
    if p[i] == sh
      if cnts != nil
        idx = i / 2
        cnts[idx] = cnts[idx] + 1 if idx < cnts.size
      return nil
    i += 2
  return nil if p.size >= 8
  p.push(sh)
  p.push(fn)
  if cnts != nil
    cnts.push(1)
  jit_keep(fn)
  nil

-> wk_sort_poly_prof(e, prof)
  return prof if prof == nil || prof.size < 4
  r = js_realm()
  cnts = r == nil ? nil : r.poly_counts[e]
  jrec = r == nil ? nil : r.poly_jit_counts[e]
  return prof if cnts == nil && jrec == nil
  np = prof.size / 2
  eff = []
  i = 0
  while i < np
    c = (cnts != nil && i < cnts.size) ? cnts[i] : 0
    if jrec != nil
      shb = wvalue_bits(prof[i * 2]) ## i64
      jshs = jrec[0]
      jarr = jrec[1]
      ji = 0
      while ji < jshs.size
        if jshs[ji] == shb
          c = c + jarr[ji]
          break
        ji += 1
    eff.push(c)
    i += 1
  order = []
  i = 0
  while i < np
    order.push(i)
    i += 1
  # Insertion sort descending by combined Tier-0 + Tier-1 PGO hit count (np <= 4)
  i = 1
  while i < np
    k = order[i]
    kc = eff[k]
    j = i - 1
    while j >= 0 && eff[order[j]] < kc
      order[j + 1] = order[j]
      j -= 1
    order[j + 1] = k
    i += 1
  out = []
  i = 0
  while i < np
    oi = order[i]
    out.push(prof[oi * 2])
    out.push(prof[oi * 2 + 1])
    i += 1
  out

# A name found through with carries its binding object as the receiver.
# Resolve the reference once, before any argument can change the scope.
-> wk_dynamic_callee(c, act)
  dyn = wk_dyn_find(c.str, c.x, act)
  return [nil, wk_read_ref_static(c.x, act)] if dyn == nil
  return [dyn[1], wk_with_get(dyn[1], c.str, act.strict)] if dyn[0] == :with
  [nil, dyn[1][c.str]]

-> wk_call_expr(e, act)
  e = e ## JsNode
  act = act ## WkAct
  c = e.a ## JsNode
  tail = e.has?(F_TAIL)
  return wk_super_call(e, act) if c.kind == :super
  if c.kind == :chain && c.a.kind == :member
    m = c.a
    if m.a.kind == :super
      f = wk_super_get(m, act)
      return wk_call_args(f, wk_this_for(m.a, act), e, act, tail)
    o = wk_chain(m.a, act)
    if o == WK_SHORT || (m.has?(F_OPTIONAL) && js_nullish?(o))
      return wk_call_args(nil, nil, e, act, tail)
    if js_nullish?(o)
      wk_ev(m.b, act) if m.has?(F_COMPUTED)
      wk_throw_nullish(o, act, m)
    if m.b.kind == :private_name
      act.pos = m
      f = js_priv_get(o, wk_read_ref(m.b.x, act))
    else
      f = m.has?(F_COMPUTED) ? js_getv(o, wk_ev(m.b, act)) : js_getp_ic(o, m.b.str, wk_ic(m))
    return wk_call_args(f, o, e, act, tail)
  if c.kind == :member
    if c.a.kind == :super
      return wk_call_args(wk_super_get(c, act), wk_this_for(c.a, act), e, act, tail)
    o = wk_ev(c.a, act)
    if js_nullish?(o)
      wk_ev(c.b, act) if c.has?(F_COMPUTED)
      wk_throw_nullish(o, act, c)
    if c.b.kind == :private_name
      act.pos = c
      f = js_priv_get(o, wk_read_ref(c.b.x, act))
    else
      f = c.has?(F_COMPUTED) ? js_getv(o, wk_ev(c.b, act)) : js_getp_ic(o, c.b.str, wk_ic(c))
      if !c.has?(F_COMPUTED) && o.is_a?(JS:Base) && f.is_a?(JS:Function)
        wk_record_poly_site(e, o.shape, f)
    return wk_call_args(f, o, e, act, tail)
  this = nil
  if c.kind == :ident && (act.f.dynamic || c.x.binding.kind == :dyn_eval)
    ref = wk_dynamic_callee(c, act)
    this = ref[0]
    f = ref[1]
  else
    f = wk_ev(c, act)
  if e.d.is_a?(JaScope) && f == js_realm().intrinsics["eval"]
    # a direct eval (§19.2.1.1 PerformEval with direct = true)
    args = wk_args(e.list, act)
    return args.size == 0 ? nil : wk_direct_eval(args[0], act, e.d)
  wk_call_args(f, this, e, act, tail)

# The caller's environments a direct eval's names resolve past that a later eval could add a
# name to, or nil when its code must look names up as it runs: one of them has an added name
# already, is a with object, or belongs to a function that can be suspended.
WK_SPEC_MAX = 4096
-> wk_spec_envs(sc, act)
  out = []
  s = sc
  e = act.env
  while s != nil && e != nil
    return nil if s.is_with
    if s.has_env?
      if s.has_dyn
        return nil if !e.is_a?(JS:EnvN) || e.dyn == nil || e.dyn.size > 0
        return nil if e.evals != nil && e.evals.size >= WK_SPEC_MAX
        n = s.func.node
        return nil if n != nil && (n.has?(F_GENERATOR) || n.has?(F_ASYNC))
        out.push(e)
      e = js_env_up(e)
    if s.parent != nil && s.parent.func == s.func
      s = s.parent
    else
      s = s.func.def_scope
  out.size == 0 ? nil : out

# An eval is about to add a name to env: functions that resolved names past it go back to
# looking them up as they run, in tier 0. None is running: code called from one cannot return
# to env's function while it is active.
-> wk_undo_static(env)
  list = env.evals
  return nil if list == nil
  env.evals = nil
  i = 0
  while i < list.size
    fs = list[i].funcs
    j = 0
    while fs != nil && j < fs.size
      f = fs[j]
      if f.spec
        f.spec = false
        f.dynamic = true
        f.vm = false
        c = f.code
        if c != nil
          c.jit_fp = 0
          c.jit_fast_fp = 0
          c.jit_repeat_fp = 0
          c.jit_vs_fp = 0
          c.region_info = nil
          c.jit_state = -1
        wk_forget_static(f.node.b)
        wk_forget_static(f.node.list)
      j += 1
    i += 1
  nil

# Drop the native loops and the resolved places of names in n.
-> wk_forget_static(n)
  if n.is_a?(Array)
    i = 0
    while i < n.size
      wk_forget_static(n[i])
      i += 1
    return nil
  return nil if !n.is_a?(JsNode)
  n.osr_fp = -1
  n.x.fast_f = nil if n.x.is_a?(JaRef)
  wk_forget_static(n.a)
  wk_forget_static(n.b)
  wk_forget_static(n.c)
  wk_forget_static(n.d) if n.d.is_a?(JsNode) || n.d.is_a?(Array)
  wk_forget_static(n.list)

# Direct eval: the code is analysed below the call's scope and runs as an arrow there,
# on the caller's environment and this; its completion value is the result.
-> wk_direct_eval(src, act, sc)
  src = js_eval_code(src) if !js_string?(src)
  return src if !js_string?(src)
  p = JsParser.new(src, false)
  p.ctx = p.ctx | C_STRICT if act.strict
  prog = nil
  begin
    prog = p.parse_program()
  rescue e
    p.release_simd_lex
    js_throw(wk_syntax_error(p, e))
  p.release_simd_lex
  an = JaAnalysis.new(prog, act.strict)
  an.src = src
  an.url = act.f.analysis.url
  an.eval_mode = true
  envs = wk_spec_envs(sc, act)
  an.spec = envs != nil
  f = an.run_direct(sc)
  r0 = JS_REALM[0]
  r0.analyses.push(an) if !JS_GC_ON[0] && r0 != nil && r0.analyses != nil
  bad = nil
  an.funcs.each ->(g) bad = g.unsupported0 if bad == nil && g.unsupported0 != nil
  if bad != nil
    js_throw(js_make_error("SyntaxError", bad.slice(13, bad.size - 13))) if bad.starts_with?("SyntaxError: ")
    js_throw(js_make_error("SyntaxError", "tier 0 cannot run this yet: " + bad.to_s))
  # (a script's vars/annexB fns a sloppy eval declares become global properties;
  #  a function's sloppy eval vars/functions attach to the caller's variable scope EnvN.dyn!)
  if f.strict == false
    vs = sc
    while vs.parent != nil && vs.kind != :function && vs.kind != :body && vs.kind != :script
      vs = vs.parent
    tmp_an = JaAnalysis.new(nil, false)
    vn = tmp_an.var_names(prog.list, [], false, true)
    fn_names = []
    prog.list.each ->(st)
      fs2 = wk_unwrap_labeled_fn(st)
      fn_names.push(fs2.str) if fs2 != nil && !fn_names.include?(fs2.str)
    ab = tmp_an.annexb_names(prog.list, tmp_an.lexical_names(prog.list), [], true)
    if vs.kind == :script
      g = js_realm().global
      lm = js_lexical_map()
      # §19.2.1.3 EvalDeclarationInstantiation validation BEFORE defining any global bindings!
      fn_names.each ->(nm)
        js_throw_type("Cannot declare global function '" + nm + "'") if !wk_can_declare_global_fn?(g, nm)
      vn.each ->(nm)
        if !fn_names.include?(nm)
          js_throw_type("Cannot declare global var '" + nm + "'") if !wk_can_declare_global_var?(g, nm)
      vn.each ->(nm)
        js_gdeclare(js_gcell(nm), nil, false, ATTR_W + ATTR_E + ATTR_C) if !fn_names.include?(nm)
      ab.each ->(nm)
        if !vn.include?(nm) && !fn_names.include?(nm) && !lm.has_key?(nm) && wk_can_declare_global_var?(g, nm)
          js_gdeclare(js_gcell(nm), nil, false, ATTR_W + ATTR_E + ATTR_C)
    else
      has_de = f.eval_dyn_vars != nil && f.eval_dyn_vars.size > 0
      f.scope.order.each ->(b) has_de = true if b.kind == :dyn_eval
      if has_de
        h = act.f.analysis.env_hops(sc, vs)
        if h >= 0
          ve = wk_env_at(act, h)
          if ve.is_a?(JS:EnvN)
            wk_undo_static(ve)
            ve.dyn = {} if ve.dyn == nil
            f.scope.order.each ->(b)
              if b.kind == :dyn_eval && !ve.dyn.has_key?(b.name)
                ve.dyn[b.name] = nil
            if f.eval_dyn_vars != nil
              f.eval_dyn_vars.each ->(nm)
                ve.dyn[nm] = nil if !ve.dyn.has_key?(nm)
  if an.spec && an.funcs.size > 1
    i = 0
    while i < envs.size
      envs[i].evals = [] if envs[i].evals == nil
      envs[i].evals.push(an)
      i += 1
  ea = WkAct.new(f, nil, act.env, act.this, f.nlocals)
  ea.caller = JS_CUR_ACT[0]
  JS_CUR_ACT[0] = ea
  begin
    js_sp_sync(JS_CALL_DEPTH[0] == 0 ? 1 : JS_CALL_DEPTH[0])
    wk_prologue(f, ea, 0, nil, nil, nil, nil, nil)
    wk_hoist_functions(prog.list, ea)
    wk_stmts(prog.list, ea)
  rescue ex
    JS_CUR_ACT[0] = ea.caller
    raise ex
  JS_CUR_ACT[0] = ea.caller
  ea.rv

# Call node e's arguments, then the call (a non-callable f throws once they are evaluated).
-> wk_call_args(f, this, e, act, tail = false)
  act = act ## WkAct
  e = e ## JsNode
  if e.kind == :tagged_template
    args = [wk_template_object(e.b)]
    i = 0
    while i < e.b.a.size
      args.push(wk_ev(e.b.a[i], act))
      i += 1
    return tail ? wk_tail_arr(f, this, args) : js_call_arr(f, this, args)
  list = e.list
  n = list.size
  if wk_has_spread?(list)
    args = wk_args(list, act)
    wk_throw_not_callable(e, f, act) if !js_callable?(f)
    act.pos = e
    return tail ? wk_tail_arr(f, this, args) : js_call_arr(f, this, args)
  if n <= 4
    a0 = n > 0 ? wk_ev(list[0], act) : nil
    a1 = n > 1 ? wk_ev(list[1], act) : nil
    a2 = n > 2 ? wk_ev(list[2], act) : nil
    a3 = n > 3 ? wk_ev(list[3], act) : nil
    wk_throw_not_callable(e, f, act) if !js_callable?(f)
    act.pos = e
    return tail ? wk_tail_set(f, this, n, a0, a1, a2, a3, nil) : js_call(f, this, n, a0, a1, a2, a3, nil)
  args = wk_args(list, act)
  wk_throw_not_callable(e, f, act) if !js_callable?(f)
  act.pos = e
  tail ? wk_tail_set(f, this, n, args[0], args[1], args[2], args[3], args) : js_call(f, this, n, args[0], args[1], args[2], args[3], args)

-> wk_new(e, act)
  e = e ## JsNode
  act = act ## WkAct
  f = wk_ev(e.a, act)
  list = e.list
  n = list.size
  if wk_has_spread?(list)
    args = wk_args(list, act)
    wk_check_ctor(e, f, act)
    return js_new_arr(f, args)
  if n <= 4
    a0 = n > 0 ? wk_ev(list[0], act) : nil
    a1 = n > 1 ? wk_ev(list[1], act) : nil
    a2 = n > 2 ? wk_ev(list[2], act) : nil
    a3 = n > 3 ? wk_ev(list[3], act) : nil
    wk_check_ctor(e, f, act)
    return js_new(f, JS_IC_SCRATCH, n, a0, a1, a2, a3, nil)
  args = wk_args(list, act)
  wk_check_ctor(e, f, act)
  js_new(f, JS_IC_SCRATCH, n, args[0], args[1], args[2], args[3], args)

-> wk_array(e, act)
  e = e ## JsNode
  act = act ## WkAct
  out = []
  holes = false
  i = 0
  while i < e.list.size
    x = e.list[i]
    if x == nil
      out.push(JS_HOLE)
      holes = true
    elsif x.kind == :spread
      js_append_iterable(out, wk_ev(x.a, act))
    else
      out.push(wk_ev(x, act))
    i += 1
  holes ? js_mark_holey(out) : js_mark_array(out)

-> wk_object(e, act)
  e = e ## JsNode
  act = act ## WkAct
  o = js_new_object(js_realm().object_proto)
  i = 0
  while i < e.list.size
    p = e.list[i]
    if p.kind == :spread
      js_copy_data_properties(o, wk_ev(p.a, act), [])
    else
      key = p.has?(F_COMPUTED) ? js_to_property_key(wk_ev(p.a, act)) : wk_prop_key(p.a)
      if wk_object_method?(p)
        wk_define_object_method(o, p, key, act)
      else
        wk_define_object_data(o, p, key, wk_ev(p.b, act))
    i += 1
  o

# The walker and suspended literals create methods with the literal as
# their home object, including accessors that form a getter/setter pair.
-> wk_object_method?(p)
  p.str == "get" || p.str == "set" || (p.has?(F_METHOD) && p.b.kind == :function && p.b.x.is_a?(JaFunc))

-> wk_define_object_method(o, p, key, act)
  jf = p.b.x
  f = js_method_closure(wk_code(jf), wk_env_for(jf, act), o)
  js_gc_reg(f) if JS_GC_ON[0]
  kind = p.str
  if kind == "get" || kind == "set"
    js_set_fn_name(f, key, kind)
    cur = o.get_own_property(key)
    g = kind == "get" ? f : (cur != nil && cur.accessor? ? cur.getter : nil)
    st = kind == "set" ? f : (cur != nil && cur.accessor? ? cur.setter : nil)
    o.define_accessor(key, g, st, ATTR_E + ATTR_C)
  else
    js_set_fn_name(f, key, nil)
    o.define(key, f, ATTR_DEFAULT)
  nil

-> wk_define_object_data(o, p, key, v)
  if key == "__proto__" && !p.has?(F_COMPUTED) && !p.has?(F_SHORTHAND) && !p.has?(F_METHOD)
    o.set_prototype_of(v) if js_object?(v) || v == JS_NULL
  else
    js_set_fn_name(v, key, nil) if wk_anonymous_fn?(p.b) && !(p.b.kind == :class && wk_class_has_static_name?(p.b))
    o.define(key, v, ATTR_DEFAULT)
  nil

-> wk_class_has_static_name?(n)
  i = 0
  while i < n.list.size
    m = n.list[i]
    if m.has?(F_STATIC) && !m.has?(F_COMPUTED) && (m.kind == :method_def || m.kind == :field_def) && m.a != nil && m.a.kind != :private_name && (m.a.kind == :ident || m.a.kind == :string) && m.a.str == "name"
      return true
    i += 1
  false

-> wk_anonymous_fn?(n)
  (n.kind == :function || n.kind == :arrow || n.kind == :class) && n.str == nil



# Parse and analyse a script without running it (test262 parse-phase negatives): raises
# the SyntaxError a run would.
-> wk_check(src)
  p = JsParser.new(src, false)
  begin
    prog = p.parse_program()
  rescue e
    p.release_simd_lex
    js_throw(wk_syntax_error(p, e))
  p.release_simd_lex
  an = JaAnalysis.new(prog, false).run
  an.funcs.each ->(g)
    next if g.unsupported0 == nil
    u0 = g.unsupported0.to_s
    u0 = u0.slice(13, u0.size - 13) if u0.starts_with?("SyntaxError: ")
    js_throw(js_make_error("SyntaxError", u0))
  nil


# ---- classes & Stage 3 decorators (§15.7.14 ClassDefinitionEvaluation) ----

-> wk_eval_decorators(list, act)
  return nil if !list.is_a?(Array) || list.size == 0
  out = []
  i = 0
  while i < list.size
    d = wk_ev(list[i], act)
    js_throw_type("Decorator is not a function") if !js_callable?(d)
    out.push(d)
    i += 1
  out

-> wk_make_dec_ctx(kind, name, is_static, is_priv, access, extra_inits, metadata, active)
  ctx = js_new_object(js_realm().object_proto)
  ctx.define("kind", kind, ATTR_DEFAULT)
  ctx.define("name", name, ATTR_DEFAULT)
  if kind != "class"
    ctx.define("static", is_static, ATTR_DEFAULT)
    ctx.define("private", is_priv, ATTR_DEFAULT)
    ctx.define("access", access, ATTR_DEFAULT) if access != nil
  add_fn = ->(this, args, nt)
    js_throw_type("addInitializer cannot be called after decorator execution") if !active[0]
    fn = args.size > 0 ? args[0] : nil
    js_throw_type("Initializer must be a function") if !js_callable?(fn)
    extra_inits.push(fn)
    nil
  ctx.define("addInitializer", js_native("addInitializer", 1, add_fn), ATTR_DEFAULT)
  ctx.define("metadata", metadata, ATTR_DEFAULT)
  ctx

-> wk_make_dec_access(kind, key, is_priv, get_fn, set_fn)
  acc = js_new_object(js_realm().object_proto)
  if is_priv
    pn = key
    has_fn = ->(this, args, nt)
      o = args.size > 0 ? args[0] : nil
      js_throw_type("Cannot check private field on non-object") if !js_object?(o)
      o.is_a?(JS:Base) && o.priv_has?(pn)
    acc.define("has", js_native("has", 1, has_fn), ATTR_DEFAULT)
    if kind == "method" || kind == "getter" || kind == "field" || kind == "accessor"
      g_fn = ->(this, args, nt)
        o = args.size > 0 ? args[0] : nil
        js_priv_get(o, pn)
      acc.define("get", js_native("get", 1, g_fn), ATTR_DEFAULT)
    if kind == "setter" || kind == "field" || kind == "accessor"
      s_fn = ->(this, args, nt)
        o = args.size > 0 ? args[0] : nil
        v = args.size > 1 ? args[1] : nil
        js_priv_set(o, pn, v)
        nil
      acc.define("set", js_native("set", 2, s_fn), ATTR_DEFAULT)
  else
    pk = key
    has_fn = ->(this, args, nt)
      o = args.size > 0 ? args[0] : nil
      js_throw_type("Cannot use 'in' operator on non-object") if !js_object?(o)
      jhas_property?(o, pk)
    acc.define("has", js_native("has", 1, has_fn), ATTR_DEFAULT)
    if kind != "setter"
      g_fn = ->(this, args, nt)
        o = args.size > 0 ? args[0] : nil
        js_getv(o, pk)
      acc.define("get", js_native("get", 1, g_fn), ATTR_DEFAULT)
    if kind == "setter" || kind == "field" || kind == "accessor"
      s_fn = ->(this, args, nt)
        o = args.size > 0 ? args[0] : nil
        v = args.size > 1 ? args[1] : nil
        js_setv(o, pk, v, true)
        nil
      acc.define("set", js_native("set", 2, s_fn), ATTR_DEFAULT)
  acc

-> wk_class(n, act)
  cs = n.x
  saved = act.env
  saved_strict = act.strict
  # Class decorators are evaluated BEFORE entering strict class scope (§15.7.14)
  class_decs = wk_eval_decorators(n.b, act)
  act.strict = true
  begin
    wk_scope_enter(cs, act)
    # a fresh private name per #x
    cs.order.each ->(b) wk_write(b, JS:PrivateName.new(b.name.slice(1, b.name.size - 1)), act) if b.kind == :private
    r = js_realm()
    proto_parent = r.object_proto
    ctor_parent = r.function_proto
    if n.a != nil
      sup = wk_ev(n.a, act)
      if sup == JS_NULL
        proto_parent = nil
      else
        js_throw_type("The superclass is not a constructor.") if !js_is_constructor?(sup)
        pp = jget(sup, "prototype")
        js_throw_type("Class extends value does not have valid prototype property " + js_to_display_short(pp)) if !js_object?(pp) && pp != JS_NULL
        proto_parent = pp == JS_NULL ? nil : pp
        ctor_parent = sup
    proto = js_new_object(proto_parent)
    cjf = n.d.x
    f = js_method_closure(wk_code(cjf), wk_env_for(cjf, act), proto)
    f.set_prototype_of(ctor_parent) if ctor_parent != r.function_proto
    f.define("length", cjf.nparams.to_f, ATTR_C)
    f.define("name", cjf.name.to_s, ATTR_C)
    f.define("prototype", proto, 0)
    proto.define("constructor", f, ATTR_W + ATTR_C)
    metadata = js_new_object(nil)
    fields = []
    privs = []
    statics = []
    inst_extra_inits = []
    stat_extra_inits = []
    class_extra_inits = []
    i = 0
    while i < n.list.size
      m = n.list[i]
      st = m.has?(F_STATIC)
      if m.kind == :method_def && m.str != "constructor"
        edecs = wk_eval_decorators(m.c, act)
        target = st ? f : proto
        jf = m.b.x
        fo = js_method_closure(wk_code(jf), wk_env_for(jf, act), target)
        is_priv = m.a.kind == :private_name
        key = is_priv ? wk_read_ref(m.a.x, act) : (m.has?(F_COMPUTED) ? js_to_property_key(wk_ev(m.a, act)) : wk_prop_key(m.a))
        if edecs != nil
          dkind = m.str == "get" ? "getter" : (m.str == "set" ? "setter" : "method")
          dname = is_priv ? key.to_s : key
          js_set_fn_name(fo, dname, m.str == "method" ? nil : m.str) if !is_priv
          acc = wk_make_dec_access(dkind, key, is_priv, fo, fo)
          einits = st ? stat_extra_inits : inst_extra_inits
          di = edecs.size - 1
          while di >= 0
            active = [true]
            ctx = wk_make_dec_ctx(dkind, dname, st, is_priv, acc, einits, metadata, active)
            nv = js_call(edecs[di], nil, 2, fo, ctx, nil, nil, nil)
            active[0] = false
            if nv != nil
              js_throw_type("Decorator must return a function or undefined") if !js_callable?(nv)
              fo = nv
            di -= 1
        if is_priv
          if st
            if m.str == "method"
              f.priv_add_method(key, fo)
            else
              f.priv_add_accessor(key, m.str == "get" ? fo : nil, m.str == "set" ? fo : nil)
          else
            privs.push([key, fo, m.str])
        else
          js_class_method(target, key, fo, m.str, m.has?(F_COMPUTED))
      elsif m.kind == :field_def && m.str == "accessor"
        edecs = wk_eval_decorators(m.c, act)
        target = st ? f : proto
        is_priv = m.a.kind == :private_name
        key = is_priv ? wk_read_ref(m.a.x, act) : (m.has?(F_COMPUTED) ? js_to_property_key(wk_ev(m.a, act)) : wk_prop_key(m.a))
        dname = is_priv ? key.to_s : key
        storage_pn = JS:PrivateName.new(js_key_display(dname) + " (accessor storage)")
        get_fn = js_auto_accessor_get(storage_pn)
        set_fn = js_auto_accessor_set(storage_pn)
        js_set_fn_name(get_fn, dname, "get")
        js_set_fn_name(set_fn, dname, "set")
        init = m.x == nil ? nil : js_method_closure(wk_code(m.x), wk_env_for(m.x, act), target)
        nf = m.b != nil && wk_anonymous_fn?(m.b) && !(m.b.kind == :class && wk_class_has_static_name?(m.b))
        finits = nil
        if edecs != nil
          acc = wk_make_dec_access("accessor", key, is_priv, get_fn, set_fn)
          einits = st ? stat_extra_inits : inst_extra_inits
          di = edecs.size - 1
          while di >= 0
            val_obj = js_new_object(r.object_proto)
            val_obj.define("get", get_fn, ATTR_DEFAULT)
            val_obj.define("set", set_fn, ATTR_DEFAULT)
            active = [true]
            ctx = wk_make_dec_ctx("accessor", dname, st, is_priv, acc, einits, metadata, active)
            nv = js_call(edecs[di], nil, 2, val_obj, ctx, nil, nil, nil)
            active[0] = false
            if nv != nil
              js_throw_type("Accessor decorator must return an object or undefined") if !js_object?(nv)
              ng = jget(nv, "get")
              if ng != nil
                js_throw_type("Accessor decorator get must be a function") if !js_callable?(ng)
                get_fn = ng
              ns = jget(nv, "set")
              if ns != nil
                js_throw_type("Accessor decorator set must be a function") if !js_callable?(ns)
                set_fn = ns
              ni = jget(nv, "init")
              if ni != nil
                js_throw_type("Accessor decorator init must be a function") if !js_callable?(ni)
                finits = [] if finits == nil
                finits.push(ni)
            di -= 1
        if is_priv
          if st
            f.priv_add_accessor(key, get_fn, set_fn)
          else
            privs.push([key, get_fn, "get"])
            privs.push([key, set_fn, "set"])
        else
          js_class_method(target, key, get_fn, "get", m.has?(F_COMPUTED))
          js_class_method(target, key, set_fn, "set", m.has?(F_COMPUTED))
        if st
          statics.push([storage_pn, init, false, nf, dname, finits])
        else
          fields.push([storage_pn, init, nf, dname, finits])
      elsif m.kind == :field_def
        edecs = wk_eval_decorators(m.c, act)
        is_priv = m.a.kind == :private_name
        key = is_priv ? wk_read_ref(m.a.x, act) : (m.has?(F_COMPUTED) ? js_to_property_key(wk_ev(m.a, act)) : wk_prop_key(m.a))
        init = m.x == nil ? nil : js_method_closure(wk_code(m.x), wk_env_for(m.x, act), st ? f : proto)
        nf = m.b != nil && wk_anonymous_fn?(m.b) && !(m.b.kind == :class && wk_class_has_static_name?(m.b))
        finits = nil
        if edecs != nil
          dname = is_priv ? key.to_s : key
          acc = wk_make_dec_access("field", key, is_priv, nil, nil)
          einits = st ? stat_extra_inits : inst_extra_inits
          di = edecs.size - 1
          while di >= 0
            active = [true]
            ctx = wk_make_dec_ctx("field", dname, st, is_priv, acc, einits, metadata, active)
            nv = js_call(edecs[di], nil, 2, nil, ctx, nil, nil, nil)
            active[0] = false
            if nv != nil
              js_throw_type("Field decorator must return a function or undefined") if !js_callable?(nv)
              finits = [] if finits == nil
              finits.push(nv)
            di -= 1
        if st
          statics.push([key, init, false, nf, nil, finits])
        else
          fields.push([key, init, nf, nil, finits])
      elsif m.kind == :static_block
        statics.push([nil, js_method_closure(wk_code(m.x), wk_env_for(m.x, act), f), true, false, nil, nil])
      i += 1
    f.fields = fields if fields.size > 0
    f.privs = privs if privs.size > 0
    f.inits = inst_extra_inits if inst_extra_inits.size > 0
    if class_decs != nil
      di = class_decs.size - 1
      while di >= 0
        active = [true]
        ctx = wk_make_dec_ctx("class", n.str, false, false, nil, class_extra_inits, metadata, active)
        nv = js_call(class_decs[di], nil, 2, f, ctx, nil, nil, nil)
        active[0] = false
        if nv != nil
          js_throw_type("Class decorator must return a constructor or undefined") if !js_is_constructor?(nv)
          f = nv
        di -= 1
    if n.str != nil
      wk_write(cs.names[n.str], f, act)
    # static extra initializers from element decorators
    i = 0
    while i < stat_extra_inits.size
      js_call(stat_extra_inits[i], f, 0, nil, nil, nil, nil, nil)
      i += 1
    # static fields and blocks, in order, with this = the constructor
    i = 0
    while i < statics.size
      se = statics[i]
      if se[2]
        js_call(se[1], f, 0, nil, nil, nil, nil, nil)
      else
        v = se[1] == nil ? nil : js_call(se[1], f, 0, nil, nil, nil, nil, nil)
        if se[3]
          dk = se[4] != nil ? se[4] : se[0]
          js_set_fn_name(v, dk.is_a?(JS:PrivateName) ? dk.to_s : dk, nil)
        if se[5] != nil
          cbs = se[5]
          ci = 0
          while ci < cbs.size
            v = js_call(cbs[ci], f, 1, v, nil, nil, nil, nil)
            ci += 1
        if se[0].is_a?(JS:PrivateName)
          f.priv_add(se[0], v)
        else
          jdefine_own_or_throw(f, se[0], v)
      i += 1
    # class decorator extra initializers
    i = 0
    while i < class_extra_inits.size
      js_call(class_extra_inits[i], f, 0, nil, nil, nil, nil, nil)
      i += 1
  rescue ex
    act.strict = saved_strict
    act.env = saved
    raise ex
  act.strict = saved_strict
  act.env = saved
  f

# new.target (:nt) or the running method's object (:fo) where node e is: the activation's
# own in a non-arrow function, else the enclosing function's binding.
-> wk_special(e, act, which)
  f = act.f
  if !f.arrow
    return which == :nt ? act.nt : act.fobj
  g = f
  while g.arrow
    g = g.parent
  return nil if g.script
  b = which == :nt ? g.nt_binding : g.fo_binding
  wk_read_binding_from(b, e.x.scope, act)

-> wk_this_for(e, act)
  f = act.f
  if !f.arrow
    v = (!f.script && f.this_binding != nil && f.this_binding.slot >= 0) ? js_env_get(act.env_at_entry, f.this_binding.slot) : act.this
    js_throw_reference("'super()' must be called in derived constructor before accessing |this| or returning non-object.") if v == JS_TDZ
    return v
  g = f
  while g.arrow
    g = g.parent
  wk_read_binding_from(g.this_binding, e.x.scope, act)

# super.x and super[x]: from the home object's prototype, with this as the receiver.
-> wk_super_get_key(m, key, act)
  fo = wk_special(m.a, act, :fo)
  this = wk_this_for(m.a, act)
  home = fo.home
  p = jget_prototype_of(home)
  js_throw_type("null is not an object") if p == JS_NULL
  jget(p, key, js_enc_recv(this))

-> wk_super_get(m, act)
  this = wk_this_for(m.a, act)
  raw_key = m.has?(F_COMPUTED) ? wk_ev(m.b, act) : m.b.str
  fo = wk_special(m.a, act, :fo)
  home = fo.home
  p = jget_prototype_of(home)
  js_throw_type("null is not an object") if p == JS_NULL
  key = m.has?(F_COMPUTED) ? js_to_property_key(raw_key) : raw_key
  jget(p, key, js_enc_recv(this))

-> wk_super_set(m, key, v, act)
  fo = wk_special(m.a, act, :fo)
  this = wk_this_for(m.a, act)
  p = jget_prototype_of(fo.home)
  js_throw_type("null is not an object") if p == JS_NULL
  ok = jset(p, key, v, js_enc_recv(this))
  js_throw_type("Attempted to assign to readonly property.") if !ok && act.strict
  v

# super(...args) in a derived constructor (or an arrow inside one).
-> wk_super_call(e, act)
  fo = wk_special(e.a, act, :fo)
  nt = wk_special(e.a, act, :nt)
  parent = fo.get_prototype_of
  args = wk_args(e.list, act)
  js_throw_type("Super constructor " + js_to_display_short(parent) + " of anonymous class is not a constructor") if !js_is_constructor?(parent)
  obj = js_construct(parent, args, nt)
  wk_bind_this(e, obj, act)
  js_init_fields(obj, fo)
  obj

# Initialize the constructor's this once (a second super() is a ReferenceError).
-> wk_bind_this(e, obj, act)
  f = act.f
  g = f
  while g.arrow
    g = g.parent
  b = g.this_binding
  if !f.arrow && (b == nil || b.slot < 0)
    js_throw_reference("Super constructor may only be called once") if act.this != JS_TDZ
    act.this = obj
    return nil
  hops = act.f.analysis.env_hops(e.a.x.scope, b.scope)
  env = wk_env_at(act, hops)
  cur = js_env_get(env, b.slot)
  js_throw_reference("Super constructor may only be called once") if cur != JS_TDZ
  js_env_set(env, b.slot, obj)
  act.this = obj if !f.arrow
  nil



