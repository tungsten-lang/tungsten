# jsn/profile — Built-in CPU, allocation, script, and live-heap profiler for the jsn JS engine.
#
# Activated with BLADE_JS_PROF=1 (or JS_PROF_ON[0] = true). Zero overhead when disabled.

JS_PROF_SCRIPTS = []   # [[url, bytes, parse_ms, analyze_ms, exec_ms, n_funcs, d_parse_w, d_an_w, d_exec_w, d_exec_js], ...]
JS_PROF_FUNCS = {}     # JS:Code => [code, name, url, pos, calls_t0, calls_jit, self_sec, incl_sec, self_js, incl_js]
JS_PROF_STACK = []     # active frames: [rec, t0, child_sec, js0, child_js]
JS_PROF_JIT = [0, 0, ~0.0, []]   # [attempts, ok, total_ms, top_slow]
JS_PROF_GC = [0, ~0.0, ~0.0, 0, 0]  # [runs, total_ms, max_ms, total_freed, peak_live]
JS_PROF_ERRS = {}      # msg_prefix => count

-> js_prof_reset
  JS_PROF_SCRIPTS.clear
  JS_PROF_FUNCS.keys.each ->(key) JS_PROF_FUNCS.delete(key)
  JS_PROF_STACK.clear
  JS_PROF_JIT[0] = 0
  JS_PROF_JIT[1] = 0
  JS_PROF_JIT[2] = ~0.0
  JS_PROF_JIT[3] = []
  JS_PROF_GC[0] = 0
  JS_PROF_GC[1] = ~0.0
  JS_PROF_GC[2] = ~0.0
  JS_PROF_GC[3] = 0
  JS_PROF_GC[4] = 0
  JS_PROF_ERRS.keys.each ->(key) JS_PROF_ERRS.delete(key)
  nil

-> js_prof_w_live
  st = GC.stats
  return 0 if st == nil
  lo = st[:live_objects]
  lo == nil ? 0 : lo

-> js_prof_js_alloc
  JS_GC_HEAP.size + JS_GC_STATS[1]

-> js_prof_short_url(u)
  return "<anon>" if u == nil || u.size == 0
  s = u.to_s
  q = s.index("?")
  s = s.slice(0, q) if q != nil && q > 0
  sl = s.rindex("/")
  if sl != nil && sl + 1 < s.size
    tail = s.slice(sl + 1, s.size - sl - 1)
    return tail.size > 48 ? tail.slice(0, 48) : tail
  s.size > 48 ? s.slice(s.size - 48, 48) : s

-> js_prof_script(url, bytes, parse_ms, analyze_ms, exec_ms, n_funcs, d_parse_w, d_an_w, d_exec_w, d_exec_js)
  JS_PROF_SCRIPTS.push([url.to_s, bytes, parse_ms, analyze_ms, exec_ms, n_funcs, d_parse_w, d_an_w, d_exec_w, d_exec_js])
  nil

-> js_prof_enter(code, is_jit)
  rec = JS_PROF_FUNCS[code]
  if rec == nil
    jf = code.node
    nm = code.name != nil && code.name.size > 0 ? code.name : "<anon>"
    url = ""
    pos = 0
    if jf.is_a?(JaFunc)
      url = jf.analysis != nil && jf.analysis.url != nil ? js_prof_short_url(jf.analysis.url) : ""
      pos = jf.node != nil ? jf.node.pos : 0
    rec = [code, nm, url, pos, 0, 0, ~0.0, ~0.0, 0, 0]
    JS_PROF_FUNCS[code] = rec
  if is_jit
    rec[5] = rec[5] + 1
  else
    rec[4] = rec[4] + 1
  fr = [rec, clock(), ~0.0, js_prof_js_alloc(), 0]
  JS_PROF_STACK.push(fr)
  fr

-> js_prof_leave(fr)
  return nil if fr == nil || JS_PROF_STACK.size == 0
  JS_PROF_STACK.pop
  dt = clock() - fr[1]
  dt = ~0.0 if dt < ~0.0
  self_dt = dt - fr[2]
  self_dt = ~0.0 if self_dt < ~0.0
  dj = js_prof_js_alloc() - fr[3]
  dj = 0 if dj < 0
  self_dj = dj - fr[4]
  self_dj = 0 if self_dj < 0
  rec = fr[0]
  rec[6] = rec[6] + self_dt
  rec[7] = rec[7] + dt
  rec[8] = rec[8] + self_dj
  rec[9] = rec[9] + dj
  if JS_PROF_STACK.size > 0
    par = JS_PROF_STACK[JS_PROF_STACK.size - 1]
    par[2] = par[2] + dt
    par[4] = par[4] + dj
  nil

-> js_prof_jit_done(code, ok, ms)
  JS_PROF_JIT[0] = JS_PROF_JIT[0] + 1
  JS_PROF_JIT[1] = JS_PROF_JIT[1] + 1 if ok
  JS_PROF_JIT[2] = JS_PROF_JIT[2] + ms
  if ms >= ~2.0 && JS_PROF_JIT[3].size < 200
    nm = code.name != nil && code.name.size > 0 ? code.name : "<anon>"
    JS_PROF_JIT[3].push([nm, ms])
  nil

-> js_prof_gc_done(why, ms, freed, live)
  JS_PROF_GC[0] = JS_PROF_GC[0] + 1
  JS_PROF_GC[1] = JS_PROF_GC[1] + ms
  JS_PROF_GC[2] = ms if ms > JS_PROF_GC[2]
  JS_PROF_GC[3] = JS_PROF_GC[3] + freed
  JS_PROF_GC[4] = live if live > JS_PROF_GC[4]
  nil

-> js_prof_count_ast(node, seen, counts)
  return nil if node == nil || !node.is_a?(JsNode) || node == JS_EMPTY_BLOCK
  stack = [node]
  while stack.size > 0
    n = stack.pop
    next if n == nil || !n.is_a?(JsNode) || n == JS_EMPTY_BLOCK
    nk = js_gc_key(wvalue_bits(n) ## i64)
    next if nk == 0 || seen.has_key?(nk)
    seen[nk] = true
    counts[0] = counts[0] + 1
    if n.x.is_a?(JaRef)
      counts[1] = counts[1] + 1
    stack.push(n.a) if n.a.is_a?(JsNode)
    stack.push(n.b) if n.b.is_a?(JsNode)
    if n.b.is_a?(Array)
      bi = 0
      while bi < n.b.size
        stack.push(n.b[bi]) if n.b[bi].is_a?(JsNode)
        bi += 1
    stack.push(n.c) if n.c.is_a?(JsNode)
    stack.push(n.d) if n.d.is_a?(JsNode)
    if n.list.is_a?(Array)
      li = 0
      while li < n.list.size
        stack.push(n.list[li]) if n.list[li].is_a?(JsNode)
        li += 1
  nil

# Inspect live JS_GC_HEAP to break down object classes, shapes, closure retention,
# AST retention (called vs uncalled JaFuncs), array sizes, and EnvN slot counts.
-> js_prof_heap_snapshot
  by_cls = {}
  by_code = {}       # code => closure_count
  by_shape = {}      # shape => object_count
  arr_elems = 0
  big_arrs = 0
  env_slots = 0
  max_env_slots = 0
  map_entries = 0
  ext_objs = 0
  hi = 0
  hn = JS_GC_HEAP.size
  while hi < hn
    v = JS_GC_HEAP[hi]
    hi += 1
    cn = ccall("w_class_name", v).to_s
    if cn == "JS:Object"
      by_cls["JS:Object"] = (by_cls["JS:Object"] || 0) + 1
      sh = v.shape
      by_shape[sh] = (by_shape[sh] || 0) + 1 if sh != nil
      ext_objs += 1 if v.ext != nil
    elsif cn == "JS:Special"
      oc = v.cls != nil && v.cls.size > 0 ? ("JS:" + v.cls) : "JS:Special"
      by_cls[oc] = (by_cls[oc] || 0) + 1
      sh = v.shape
      by_shape[sh] = (by_shape[sh] || 0) + 1 if sh != nil
      ext_objs += 1 if v.ext != nil
      if v.internal.is_a?(JS:MapData)
        map_entries += v.internal.keys.size
    elsif cn == "JS:Function"
      by_cls["JS:Function"] = (by_cls["JS:Function"] || 0) + 1
      c = v.code
      by_code[c] = (by_code[c] || 0) + 1 if c != nil
    elsif cn == "JS:EnvN"
      by_cls["JS:EnvN"] = (by_cls["JS:EnvN"] || 0) + 1
      sz = v.vars != nil ? (7 + v.vars.size) : 7
      env_slots += sz
      max_env_slots = sz if sz > max_env_slots
    elsif cn == "Array"
      by_cls["JS:Array"] = (by_cls["JS:Array"] || 0) + 1
      sz = v.size
      arr_elems += sz
      big_arrs += 1 if sz >= 1000
    else
      by_cls[cn] = (by_cls[cn] || 0) + 1
  # Analyze live JS:Code -> JaFunc -> AST retention (including nested uncalled functions!)
  live_jfs = 0
  called_jfs = 0
  ast_jfs = 0
  seen_ast = {}
  ast_counts = [0, 0, 0, 0]   # [JsNode, JaRef, JaScope, JaBinding]
  seen_jf = {}
  by_code.each ->(c, cnt)
    jf = c.node
    if jf.is_a?(JaFunc)
      jk = js_gc_key(wvalue_bits(jf) ## i64)
      if !seen_jf.has_key?(jk)
        seen_jf[jk] = true
        live_jfs += 1
        called_jfs += 1 if c.jit_hits > 0 || JS_PROF_FUNCS.has_key?(c)
        if jf.node != nil
          ast_jfs += 1
          js_prof_count_ast(jf.node, seen_ast, ast_counts)
        if jf.scopes != nil
          ast_counts[2] = ast_counts[2] + jf.scopes.size
          si = 0
          while si < jf.scopes.size
            sc = jf.scopes[si]
            ast_counts[3] = ast_counts[3] + sc.order.size if sc != nil && sc.order != nil
            si += 1
  # Top shapes
  shape_rows = []
  by_shape.each ->(sh, cnt)
    if cnt >= 20
      ks = sh.keys
      if ks == nil
        ks = []
        sp = sh
        while sp != nil && sp.key != nil && ks.size < 10
          ks.push(sp.key.to_s)
          sp = sp.parent
        ks = ks.reverse
      sig = ks.slice(0, ks.size > 8 ? 8 : ks.size).join(",")
      sig = sig + ",..." if sh.count > 8
      shape_rows.push([cnt, sig])
  shape_rows = shape_rows.sort_by(->(r) 0 - r[0])
  # Top closure codes
  code_rows = []
  by_code.each ->(c, cnt)
    if cnt >= 10
      jf = c.node
      nm = c.name != nil && c.name.size > 0 ? c.name : "<anon>"
      url = jf.is_a?(JaFunc) && jf.analysis != nil && jf.analysis.url != nil ? js_prof_short_url(jf.analysis.url) : ""
      pos = jf.is_a?(JaFunc) && jf.node != nil ? jf.node.pos : 0
      code_rows.push([cnt, nm + "@" + url + ":" + pos.to_s])
  code_rows = code_rows.sort_by(->(r) 0 - r[0])
  {
    heap_size: hn,
    by_cls: by_cls,
    arr_elems: arr_elems,
    big_arrs: big_arrs,
    env_slots: env_slots,
    max_env_slots: max_env_slots,
    map_entries: map_entries,
    ext_objs: ext_objs,
    live_codes: by_code.size,
    live_jfs: live_jfs,
    called_jfs: called_jfs,
    ast_jfs: ast_jfs,
    ast_nodes: ast_counts[0],
    ast_refs: ast_counts[1],
    ast_scopes: ast_counts[2],
    ast_bindings: ast_counts[3],
    top_shapes: shape_rows.slice(0, shape_rows.size > 12 ? 12 : shape_rows.size),
    top_closures: code_rows.slice(0, code_rows.size > 12 ? 12 : code_rows.size)
  }

-> js_prof_fmt1(v)
  t = (v * ~10.0).round
  neg = t < 0 ? "-" : ""
  t = 0 - t if t < 0
  neg + (t / 10).to_s + "." + (t % 10).to_s

-> js_prof_json_str(s)
  s.to_s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ").replace("\r", " ")

# The reason a hot function was never compiled.
-> js_prof_reject(r)
  return nil if r[5] > 0 || !r[0].node.is_a?(JaFunc)
  why = jit_reject_reason(r[0].node)
  why != nil ? why : (r[4] <= 32 ? "cold" : "compile failed")

-> js_prof_tier_note(r)
  why = js_prof_reject(r)
  why == nil ? "" : "  (" + why + ")"

# Self time spent in tier 0, by the reason for it.
-> js_prof_reject_lines(fn_list)
  by = {}
  fn_list.each ->(r)
    why = js_prof_reject(r)
    if why != nil
      e = by[why]
      if e == nil
        e = [why, 0, 0, ~0.0]
        by[why] = e
      e[1] = e[1] + 1
      e[2] = e[2] + r[4]
      e[3] = e[3] + r[6]
  rows = by.values.sort_by(->(e) 0 - (e[3] * ~1000000.0).to_i)
  out = ["-- Tier 0 Self Time by Reason --"]
  i = 0
  while i < rows.size && i < 25
    out.push("  self=" + js_prof_fmt1(rows[i][3] * ~1000.0) + "ms  fns=" + rows[i][1].to_s + "  calls=" + rows[i][2].to_s + "  " + rows[i][0])
    i += 1
  out

-> js_prof_report(top_n = 15)
  lines = []
  st = GC.stats
  fp = Process.memory_footprint
  w_live = st != nil && st[:live_objects] != nil ? st[:live_objects] : 0
  w_bytes = st != nil && st[:live_bytes] != nil ? st[:live_bytes] : 0
  w_swept = st != nil && st[:swept_objects] != nil ? st[:swept_objects] : 0
  w_gc = st != nil && st[:count] != nil ? st[:count] : 0
  snap = js_prof_heap_snapshot()

  lines.push("=== JS ENGINE PROFILE ===")
  lines.push("Memory: footprint=" + js_prof_fmt1(fp.to_f / ~1048576.0) + "MB  w_live=" + w_live.to_s + " (" + js_prof_fmt1(w_bytes.to_f / ~1048576.0) + "MB)  w_swept=" + w_swept.to_s + "  w_gc=" + w_gc.to_s)
  lines.push("JS GC:  live_heap=" + snap[:heap_size].to_s + "  runs=" + JS_PROF_GC[0].to_s + "  gc_ms=" + js_prof_fmt1(JS_PROF_GC[1]) + "  max_gc_ms=" + js_prof_fmt1(JS_PROF_GC[2]) + "  freed=" + JS_PROF_GC[3].to_s + "  peak=" + JS_PROF_GC[4].to_s)
  lines.push("JS JIT: attempts=" + JS_PROF_JIT[0].to_s + "  ok=" + JS_PROF_JIT[1].to_s + "  compile_ms=" + js_prof_fmt1(JS_PROF_JIT[2]))
  lines.push("AST Retention: live_codes=" + snap[:live_codes].to_s + "  live_jfs=" + snap[:live_jfs].to_s + "  called=" + snap[:called_jfs].to_s + "  with_ast=" + snap[:ast_jfs].to_s + "  JsNodes=" + snap[:ast_nodes].to_s + "  JaRefs=" + snap[:ast_refs].to_s + "  JaScopes=" + snap[:ast_scopes].to_s + "  JaBindings=" + snap[:ast_bindings].to_s)
  lines.push("Heap Details: arr_elems=" + snap[:arr_elems].to_s + " (big_arrs=" + snap[:big_arrs].to_s + ")  env_slots=" + snap[:env_slots].to_s + " (max=" + snap[:max_env_slots].to_s + ")  map_entries=" + snap[:map_entries].to_s + "  ext_objs=" + snap[:ext_objs].to_s)

  # Heap classes
  cls_rows = []
  snap[:by_cls].each ->(k, v) cls_rows.push([v, k])
  cls_rows = cls_rows.sort_by(->(r) 0 - r[0])
  lines.push("-- Live JS Heap by Class --")
  i = 0
  while i < cls_rows.size && i < 12
    lines.push("  " + cls_rows[i][0].to_s + "\t" + cls_rows[i][1])
    i += 1

  # Top scripts
  tot_bytes = 0
  tot_p = ~0.0
  tot_a = ~0.0
  tot_e = ~0.0
  tot_pw = 0
  tot_aw = 0
  tot_ew = 0
  JS_PROF_SCRIPTS.each ->(s)
    tot_bytes += s[1]
    tot_p = tot_p + s[2]
    tot_a = tot_a + s[3]
    tot_e = tot_e + s[4]
    tot_pw += s[6]
    tot_aw += s[7]
    tot_ew += s[8]
  lines.push("-- Scripts (" + JS_PROF_SCRIPTS.size.to_s + " total, " + (tot_bytes / 1024).to_s + "KB, parse=" + js_prof_fmt1(tot_p) + "ms analyze=" + js_prof_fmt1(tot_a) + "ms exec=" + js_prof_fmt1(tot_e) + "ms, d_objs: parse=" + tot_pw.to_s + " analyze=" + tot_aw.to_s + " exec=" + tot_ew.to_s + ") --")
  sc_sorted = JS_PROF_SCRIPTS.sort_by(->(s) 0 - ((s[2] + s[3] + s[4]) * ~1000.0).to_i)
  i = 0
  while i < sc_sorted.size && i < top_n
    s = sc_sorted[i]
    lines.push("  " + js_prof_fmt1(s[2] + s[3] + s[4]) + "ms (p=" + js_prof_fmt1(s[2]) + " a=" + js_prof_fmt1(s[3]) + " e=" + js_prof_fmt1(s[4]) + ") " + (s[1] / 1024).to_s + "KB fns=" + s[5].to_s + " dW=(p:" + s[6].to_s + " a:" + s[7].to_s + " e:" + s[8].to_s + ") dJS=" + s[9].to_s + "  " + js_prof_short_url(s[0]))
    i += 1

  # Top functions by self time
  fn_list = JS_PROF_FUNCS.values
  fn_by_self = fn_list.sort_by(->(r) 0 - (r[6] * ~1000000.0).to_i)
  lines.push("-- Top JS Functions by Self Time (" + fn_list.size.to_s + " distinct called) --")
  i = 0
  while i < fn_by_self.size && i < top_n
    r = fn_by_self[i]
    lines.push("  self=" + js_prof_fmt1(r[6] * ~1000.0) + "ms  incl=" + js_prof_fmt1(r[7] * ~1000.0) + "ms  calls=" + (r[4] + r[5]).to_s + " (t0=" + r[4].to_s + ",jit=" + r[5].to_s + ")  js_alloc=" + r[8].to_s + "/" + r[9].to_s + "  " + r[1] + "@" + r[2] + ":" + r[3].to_s + js_prof_tier_note(r))
    i += 1
  js_prof_reject_lines(fn_list).each ->(l) lines.push(l)

  # Top functions by JS allocations
  fn_by_alloc = fn_list.sort_by(->(r) 0 - r[8])
  lines.push("-- Top JS Functions by Self JS Allocations --")
  i = 0
  while i < fn_by_alloc.size && i < 10
    r = fn_by_alloc[i]
    break if r[8] <= 0
    lines.push("  self_js=" + r[8].to_s + "  incl_js=" + r[9].to_s + "  calls=" + (r[4] + r[5]).to_s + "  self=" + js_prof_fmt1(r[6] * ~1000.0) + "ms  " + r[1] + "@" + r[2] + ":" + r[3].to_s)
    i += 1

  # Top object shapes
  if snap[:top_shapes].size > 0
    lines.push("-- Top Live JS Object Shapes --")
    snap[:top_shapes].each ->(sh)
      lines.push("  " + sh[0].to_s + "\t{" + sh[1] + "}")

  # Top closure creators
  if snap[:top_closures].size > 0
    lines.push("-- Top Live JS Closures --")
    snap[:top_closures].each ->(cl)
      lines.push("  " + cl[0].to_s + "\t" + cl[1])

  # Compact JSON summary line for automated benchmark runners
  j = "{\"fp_mb\":" + js_prof_fmt1(fp.to_f / ~1048576.0) +
    ",\"w_live\":" + w_live.to_s +
    ",\"w_mb\":" + js_prof_fmt1(w_bytes.to_f / ~1048576.0) +
    ",\"js_heap\":" + snap[:heap_size].to_s +
    ",\"js_gc_runs\":" + JS_PROF_GC[0].to_s +
    ",\"js_gc_ms\":" + js_prof_fmt1(JS_PROF_GC[1]) +
    ",\"jit_ok\":" + JS_PROF_JIT[1].to_s +
    ",\"jit_ms\":" + js_prof_fmt1(JS_PROF_JIT[2]) +
    ",\"scripts\":" + JS_PROF_SCRIPTS.size.to_s +
    ",\"script_kb\":" + (tot_bytes / 1024).to_s +
    ",\"parse_ms\":" + js_prof_fmt1(tot_p) +
    ",\"analyze_ms\":" + js_prof_fmt1(tot_a) +
    ",\"exec_ms\":" + js_prof_fmt1(tot_e) +
    ",\"live_codes\":" + snap[:live_codes].to_s +
    ",\"called_jfs\":" + snap[:called_jfs].to_s +
    ",\"ast_jfs\":" + snap[:ast_jfs].to_s +
    ",\"ast_nodes\":" + snap[:ast_nodes].to_s +
    ",\"ast_refs\":" + snap[:ast_refs].to_s +
    ",\"arr_elems\":" + snap[:arr_elems].to_s +
    ",\"env_slots\":" + snap[:env_slots].to_s + "}"
  lines.push("JS_PROF_JSON: " + j)
  lines.join("\n")
