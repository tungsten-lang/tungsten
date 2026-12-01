# runtime/trace — what a document's scripts observe about the browser (BLADE_JS_TRACE_ACCESS=1).
#
# A developer tool. While on, the engine counts, deduplicated, every
#   get / set / in     property read, write and `in` test on a host or builtin object, with
#                      where the property was found (own, on which prototype, absent) and
#                      the values seen
#   call / new         native function calls and constructions, with receiver, arguments
#                      and result (arguments are summarised for core builtins that see only
#                      the script's own values)
#   global-get, global-miss, global-typeof
#                      global names read that are not plain cells, names that do not exist,
#                      and `typeof name` on globals
#   instanceof         when either side is a host or builtin object
#   throw              every throw, with its error type and message
# and writes the table when the host calls js_trace_flush (Blade: when a document's runtime
# closes, and at exit) to $BLADE_JS_TRACE_OUT (a directory, default /tmp) as
# blade-trace-N.tsv.
#
# Objects are named after where they hang off the global object when js_trace_page starts
# a document (before its scripts run): "navigator", "Navigator.prototype",
# "get Navigator.prototype.userAgent", "Intl.DateTimeFormat.prototype.resolvedOptions",
# and an unnamed object after its nearest named prototype ("HTMLCanvasElement" is an
# instance of HTMLCanvasElement.prototype). The script's own objects (plain objects, arrays,
# its functions, instances of ECMAScript classes other than errors) are not recorded.
#
# Off (the default) nothing changes: the hooks sit on paths that are already slow
# (inline-cache misses, generic computed access, native calls, global misses, throws).
# On, inline caches never fill and the JIT is off, so every access takes those paths.

in JS

JS_TRACE_ON = [Env.get("BLADE_JS_TRACE_ACCESS", "") == "1"]
JS_TRACE_REC = [false]       # recording: between js_trace_page and js_trace_flush
JS_TRACE_BUSY = [0]          # > 0 while the tracer runs script-visible code itself
JS_TRACE_TAB = [{}]          # record key → JS:TraceRec
JS_TRACE_LIST = [[]]         # the records in first-seen order
JS_TRACE_URL = [""]
JS_TRACE_SEQ = [0]
JS_TRACE_MAX_VALS = 8

# The global names ECMA-262 and ECMA-402 define (everything else on a browser's global is
# the host's). Hosts use it too (blade/jsdom_install: the interfaces they finish).
JS_ES_GLOBALS = ["globalThis", "Infinity", "NaN", "undefined", "eval", "isFinite", "isNaN", "parseFloat", "parseInt", "decodeURI", "decodeURIComponent", "encodeURI", "encodeURIComponent", "escape", "unescape", "AggregateError", "Array", "ArrayBuffer", "AsyncDisposableStack", "Atomics", "BigInt", "BigInt64Array", "BigUint64Array", "Boolean", "DataView", "Date", "DisposableStack", "Error", "EvalError", "FinalizationRegistry", "Float16Array", "Float32Array", "Float64Array", "Function", "Int8Array", "Int16Array", "Int32Array", "Intl", "Iterator", "JSON", "Map", "Math", "Number", "Object", "Promise", "Proxy", "RangeError", "ReferenceError", "Reflect", "RegExp", "Set", "ShadowRealm", "SharedArrayBuffer", "String", "SuppressedError", "Symbol", "SyntaxError", "Temporal", "TypeError", "Uint8Array", "Uint8ClampedArray", "Uint16Array", "Uint32Array", "URIError", "WeakMap", "WeakRef", "WeakSet"]

# Core builtins whose receiver and arguments are always worth keeping: the reflective ones
# (function source, descriptors, key lists, prototypes, brand checks) and the clocks.
JS_TRACE_DETAIL = {"Function.prototype.toString" => true, "Object.getOwnPropertyDescriptor" => true, "Object.getOwnPropertyDescriptors" => true, "Object.getOwnPropertyNames" => true, "Object.getOwnPropertySymbols" => true, "Object.keys" => true, "Object.entries" => true, "Object.getPrototypeOf" => true, "Object.setPrototypeOf" => true, "Object.hasOwn" => true, "Object.isFrozen" => true, "Object.isSealed" => true, "Object.isExtensible" => true, "Object.prototype.hasOwnProperty" => true, "Object.prototype.isPrototypeOf" => true, "Object.prototype.propertyIsEnumerable" => true, "Object.prototype.toString" => true, "Reflect.ownKeys" => true, "Reflect.getOwnPropertyDescriptor" => true, "Reflect.getPrototypeOf" => true, "Reflect.has" => true, "Reflect.get" => true, "Reflect.apply" => true, "Reflect.construct" => true, "Date.now" => true, "Date" => true, "Date.prototype.getTimezoneOffset" => true, "Date.prototype.toString" => true, "Date.prototype.toTimeString" => true, "Date.prototype.toLocaleString" => true, "Intl.DateTimeFormat" => true, "Intl.DateTimeFormat.prototype.resolvedOptions" => true, "Intl.NumberFormat.prototype.resolvedOptions" => true, "Error" => true, "Function" => true, "eval" => true, "JSON.parse" => true, "RegExp" => true, "decodeURIComponent" => true, "Array" => true, "Number.prototype.toString" => true}

+ TraceRec
  rw :kind, :target, :key, :detail, :count, :vals, :more

  -> new(@kind, @target, @key, @detail)
    @count = 0
    @vals = []
    @more = 0

  -> note(v)
    @count += 1
    return nil if v == nil
    i = 0
    while i < @vals.size
      return nil if @vals[i] == v
      i += 1
    if @vals.size < JS_TRACE_MAX_VALS
      @vals.push(v)
    else
      @more += 1
    nil

# ---- the host's calls ----

# A document starts: write out the previous one's records and name the objects of the
# current realm (call it once the host objects are installed, before the scripts run).
-> js_trace_page(url, realm = nil)
  return nil if !JS_TRACE_ON[0]
  js_trace_flush()
  JIT_ENABLED[0] = false
  JS_TRACE_URL[0] = url
  JS_TRACE_RN[0] = []
  r = realm == nil ? JS_REALM[0] : realm
  js_trace_name_realm(r, true) if r != nil
  JS_TRACE_REC[0] = true
  nil

# Write the records so far (if any) to the next file, and start afresh.
-> js_trace_flush
  return nil if !JS_TRACE_ON[0]
  list = JS_TRACE_LIST[0]
  if list.size > 0
    JS_TRACE_SEQ[0] = JS_TRACE_SEQ[0] + 1
    dir = Env.get("BLADE_JS_TRACE_OUT", "/tmp")
    path = dir + "/blade-trace-" + JS_TRACE_SEQ[0].to_s + ".tsv"
    File.write(path, js_trace_text())
    ccall("w_eputs", "\[js trace] " + list.size.to_s + " records for " + JS_TRACE_URL[0] + " → " + path)
  JS_TRACE_TAB[0] = {}
  JS_TRACE_LIST[0] = []
  JS_TRACE_REC[0] = false
  nil

# One line per record, in the order first seen.
-> js_trace_text
  out = ["# blade js trace\t" + JS_TRACE_URL[0], "# kind\tcount\ttarget\tkey\tdetail\tvalues"]
  JS_TRACE_LIST[0].each ->(r)
    vs = r.vals.join(" | ")
    vs = vs + " | (+" + r.more.to_s + " more)" if r.more > 0
    out.push(r.kind + "\t" + r.count.to_s + "\t" + r.target + "\t" + r.key + "\t" + r.detail + "\t" + vs)
  out.join("\n") + "\n"

# ---- naming ----

-> js_trace_key(v)
  js_gc_key(wvalue_bits(v) ## i64)

# Every realm made while tracing (an iframe's window is one), so objects reached through
# another realm's global can be named too.
JS_TRACE_SEEN = []
# The named realms: [realm, names, core]; the document's first, then the others on first
# meeting, whose names get a "frame:" prefix.
JS_TRACE_RN = [[]]

-> js_trace_realm_made(r)
  JS_TRACE_SEEN.push(r)
  nil

# Name the objects of realm r, after where they hang off its global object; first is the
# document's own realm.
-> js_trace_name_realm(r, first)
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  names = {}
  core = {}
  keep = []
  es = {}
  JS_ES_GLOBALS.each ->(n) es[n] = true
  g = r.global
  pre = first ? "" : "frame:"
  names[js_trace_key(g)] = pre + "window"
  keep.push(g)
  # breadth first, so an object reachable several ways gets its shortest name
  q = [g]
  qp = [pre + "window"]
  qd = [0]
  qc = [0]
  qi = 0
  while qi < q.size && names.size < 400000
    o = q[qi]
    path = qp[qi]
    d = qd[qi]
    ck = qc[qi]
    qi += 1
    ks = js_trace_own_keys(o)
    i = 0
    while i < ks.size
      k = ks[i]
      i += 1
      next if !js_string?(k)
      # another realm's global leads back to the document's objects: not through those
      next if !first && o == g && (k == "top" || k == "parent" || k == "opener" || k == "frameElement")
      desc = js_trace_own_desc(o, k)
      next if desc == nil
      cp = o == g ? pre + k : path + "." + k
      kk = o == g ? (es.has_key?(k) ? 1 : 0) : ck
      if desc.accessor?
        js_trace_name_in(names, core, keep, desc.getter, "get " + cp, kk) if desc.getter != nil
        js_trace_name_in(names, core, keep, desc.setter, "set " + cp, kk) if desc.setter != nil
        next
      v = desc.value
      next if !v.is_a?(JS:Base) || js_proxy?(v)
      next if names.has_key?(js_trace_key(v))
      next if !first && js_trace_lookup(js_trace_key(v)) != nil
      js_trace_name_in(names, core, keep, v, cp, kk)
      core[js_trace_key(v)] = 2 if kk == 1 && k == "prototype" && path.ends_with?("Error")
      if d < 3
        q.push(v)
        qp.push(cp)
        qd.push(d + 1)
        qc.push(kk)
  JS_TRACE_RN[0].push([r, names, core, keep])
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  nil

-> js_trace_name_in(names, core, keep, v, name, c)
  return nil if !v.is_a?(JS:Base)
  key = js_trace_key(v)
  return nil if names.has_key?(key)
  names[key] = name
  core[key] = 1 if c == 1
  keep.push(v)
  nil

-> js_trace_own_keys(o)
  begin
    return o.own_keys
  rescue e
    return []

-> js_trace_own_desc(o, k)
  begin
    return o.get_own_property(k)
  rescue e
    return nil

# The name of object key in any named realm, or nil.
-> js_trace_lookup(key)
  rn = JS_TRACE_RN[0]
  i = 0
  while i < rn.size
    n = rn[i][1][key]
    return n if n != nil
    i += 1
  nil

# 1 when the object with this key is ECMAScript's (2: an error prototype), else nil.
-> js_trace_core_of(key)
  rn = JS_TRACE_RN[0]
  i = 0
  while i < rn.size
    c = rn[i][2][key]
    return c if c != nil
    i += 1
  nil

# A realm not yet named, met through its global object or one of its natives.
-> js_trace_meet(v)
  k = jsr_kind(wvalue_bits(v) ## i64) & 15
  r = nil
  if k == KIND_NATIVE
    r = v.realm
  elsif v.is_a?(JS:GlobalObject)
    i = 0
    while i < JS_TRACE_SEEN.size
      r = JS_TRACE_SEEN[i] if JS_TRACE_SEEN[i].global == v
      i += 1
  return false if r == nil
  rn = JS_TRACE_RN[0]
  i = 0
  while i < rn.size
    return false if rn[i][0] == r
    i += 1
  js_trace_name_realm(r, rn.size == 0)
  true

# The name of a value for the records, or nil when it is the script's own: a named object,
# a native function (by its name), or an instance of a host interface or of an error
# class (after its nearest named prototype).
-> js_trace_label(v)
  return nil if !v.is_a?(JS:Base)
  key = js_trace_key(v)
  n = js_trace_lookup(key)
  return n if n != nil
  k = jsr_kind(wvalue_bits(v) ## i64) & 15
  if (k == KIND_NATIVE || v.is_a?(JS:GlobalObject)) && js_trace_meet(v)
    n = js_trace_lookup(key)
    return n if n != nil
  return "native " + js_trace_fn_name(v) if k == KIND_NATIVE
  return nil if k == KIND_FUNCTION || k == KIND_BOUND || js_proxy?(v)
  p = v.proto
  hops = 0
  while p != nil && hops < 64
    pk = js_trace_key(p)
    pn = js_trace_lookup(pk)
    if pn == nil && hops == 0 && p.is_a?(JS:Base) && (jsr_kind(wvalue_bits(p) ## i64) & 15) == KIND_NATIVE && js_trace_meet(p)
      pn = js_trace_lookup(pk)
    if pn != nil
      return nil if js_trace_core_of(pk) == 1
      return pn.ends_with?(".prototype") ? pn.slice(0, pn.size - 10) : pn + " instance"
    return nil if js_proxy?(p)
    p = p.proto
    hops += 1
  nil

# Does label l name a host object (not one of ECMAScript's)?
-> js_trace_host?(v)
  l = js_trace_label(v)
  return false if l == nil
  js_trace_core_of(js_trace_key(v)) != 1

-> js_trace_fn_name(f)
  nm = f.get_own("name")
  js_string?(nm) ? nm : (nm == JS_HOLE ? "?" : "")

# A short display of a value (no getter runs).
-> js_trace_val(v)
  return "undefined" if v == nil
  return "null" if v == JS_NULL
  return (v ? "true" : "false") if v == true || v == false
  if js_number?(v)
    return "-0" if v == ~0.0 && ~1.0 / v < ~0.0
    return js_number_to_s(v)
  return js_trace_str(v, 100) if js_string?(v)
  return js_trace_str_raw(v.to_s, 40) if v.is_a?(JS:Symbol)
  return v.v.to_s + "n" if v.is_a?(JS:BigIntValue)
  return "array(" + js_arr_len(v).to_s + ")" if js_array?(v)
  return "dom-handle" if js_dom_handle?(v)
  return "?" if !v.is_a?(JS:Base)
  lb = js_trace_label(v)
  return "<" + lb + ">" if lb != nil
  k = jsr_kind(wvalue_bits(v) ## i64) & 15
  if k == KIND_FUNCTION || k == KIND_BOUND
    nm = js_trace_fn_name(v)
    return (k == KIND_BOUND ? "bound " : "script fn ") + (nm.size == 0 ? "(anonymous)" : js_trace_str_raw(nm, 40))
  return "proxy" if js_proxy?(v)
  "object"

-> js_trace_str(s, n)
  "\"" + js_trace_str_raw(s, n) + "\""

-> js_trace_str_raw(s, n)
  t = s
  if t.size > n
    c = n
    while c > 0 && (t.byte_at(c) & 192) == 128
      c -= 1
    t = t.slice(0, c) + "…(" + s.size.to_s + ")"
  t.gsub("\\", "\\\\").gsub("\n", "\\n").gsub("\t", "\\t").gsub("\r", "\\r")

# A property key for the records.
-> js_trace_keystr(k)
  return js_trace_str_raw(k, 80) if js_string?(k)
  return "\[" + js_trace_str_raw(k.to_s, 40) + "]" if k.is_a?(JS:Symbol)
  js_trace_val(k)

# ---- recording ----

-> js_trace_rec(kind, target, key, detail, val)
  rk = kind + "\t" + target + "\t" + key + "\t" + detail
  tab = JS_TRACE_TAB[0]
  r = tab[rk]
  if r == nil
    r = JS:TraceRec.new(kind, target, key, detail)
    tab[rk] = r
    JS_TRACE_LIST[0].push(r)
  r.note(val)
  nil

# Recording, and the running code is not the host's own builtins written in JavaScript
# (scripts named "blade:…").
-> js_trace_active?
  return false if !JS_TRACE_REC[0] || JS_TRACE_BUSY[0] != 0
  a = JS_CUR_ACT[0]
  return true if a == nil
  f = a.f
  return true if f == nil || f.analysis == nil
  u = f.analysis.url
  !(js_string?(u) && u.starts_with?("blade:"))

# Where o's property key is: "own", "proto <name>" or "absent" (no getter or trap runs).
-> js_trace_where(o, key)
  h = o
  hops = 0
  while h != nil && hops < 64
    return "proxy" if js_proxy?(h)
    return (hops == 0 ? "own" : "proto " + js_trace_where_name(h)) if js_trace_has_own(h, key)
    h = h.proto
    hops += 1
  "absent"

-> js_trace_where_name(h)
  n = js_trace_label(h)
  n == nil ? "object" : n

-> js_trace_has_own(h, key)
  begin
    return h.has_own?(key)
  rescue e
    return false

# A property read o[key] that returned v.
-> js_trace_get(o, key, v)
  return v if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  lb = js_trace_label(o)
  js_trace_rec("get", lb, js_trace_keystr(key), js_trace_where(o, key), js_trace_val(v)) if lb != nil
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  v

-> js_trace_set(o, key, v)
  return nil if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  lb = js_trace_label(o)
  js_trace_rec("set", lb, js_trace_keystr(key), js_trace_where(o, key), js_trace_val(v)) if lb != nil
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  nil

-> js_trace_in(o, key, res)
  return res if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  lb = js_trace_label(o)
  js_trace_rec("in", lb, js_trace_keystr(key), js_trace_where(o, key), res ? "true" : "false") if lb != nil
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  res

-> js_trace_instanceof(v, f, res)
  return res if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  a = js_trace_label(v)
  b = js_trace_label(f)
  js_trace_rec("instanceof", b == nil ? "script value" : b, "", js_trace_val(v), res ? "true" : "false") if a != nil || b != nil
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  res

# A global name: kind is "global-get" (not a plain cell: an accessor or the global's
# prototype chain), "global-miss" (absent) or "global-typeof".
-> js_trace_global(kind, name, v)
  return nil if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  js_trace_rec(kind, "window", js_trace_str_raw(name, 80), "", js_trace_val(v))
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  nil

-> js_trace_throw(v)
  return nil if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  t = "value"
  m = js_trace_val(v)
  if v.is_a?(JS:Base) && !js_callable?(v) && !js_proxy?(v)
    nm = js_trace_safe_get(v, "name")
    ms = js_trace_safe_get(v, "message")
    if js_string?(nm)
      t = nm
      m = js_string?(ms) ? js_trace_str_raw(ms, 160) : js_trace_val(ms)
  # where: the innermost frame of the throwing script
  st = js_stack_lines()
  nl = st.index("\n")
  js_trace_rec("throw", t, m, js_trace_str_raw(nl == nil ? st : st.slice(0, nl), 120), nil)
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  nil

# o[key] from data properties only (no getter runs): the error's own or its prototype's.
-> js_trace_safe_get(o, key)
  h = o
  hops = 0
  while h != nil && hops < 16
    return nil if js_proxy?(h)
    v = h.get_own(key)
    return (v.is_a?(JS:Accessor) ? nil : v) if v != JS_HOLE
    h = h.proto
    hops += 1
  nil

# A native call f.call(this, ...args) (nt: new.target for a construction) that returned res
# (JS_HOLE: it threw).
-> js_trace_call(f, this, args, nt, res)
  return nil if !js_trace_active?
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] + 1
  fl = js_trace_label(f)
  fl = "native ?" if fl == nil
  core = js_trace_core_of(js_trace_key(f)) == 1
  # a core builtin that sees only the script's own values is counted, not detailed
  brief = core && !JS_TRACE_DETAIL.has_key?(fl) && !js_trace_host?(this)
  i = 0
  while brief && i < args.size && i < 8
    brief = false if js_trace_host?(args[i])
    i += 1
  kind = nt != nil ? "new" : ((fl.starts_with?("get ") || fl.starts_with?("set ")) ? "accessor" : "call")
  if brief
    js_trace_rec(kind, fl, "", "…", nil)
  else
    parts = []
    i = 0
    while i < args.size && i < 8
      parts.push(js_trace_val(args[i]))
      i += 1
    parts.push("…" + args.size.to_s) if args.size > 8
    tv = nt != nil || this == nil ? "" : js_trace_val(this)
    js_trace_rec(kind, fl, tv, "(" + parts.join(", ") + ")", res == JS_HOLE ? "threw" : js_trace_val(res))
  JS_TRACE_BUSY[0] = JS_TRACE_BUSY[0] - 1
  nil

# js_call_native while tracing: the call, then its record.
-> js_trace_native(f, this, args, nt)
  fr = f.realm
  prev = JS_REALM[0]
  JS_REALM[0] = fr if fr != nil
  res = nil
  begin
    res = f.fn.call(this, args, nt)
  rescue ex
    JS_REALM[0] = prev
    js_trace_call(f, this, args, nt, JS_HOLE)
    raise ex
  JS_REALM[0] = prev
  js_trace_call(f, this, args, nt, res)
  res
