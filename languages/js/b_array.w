# runtime/b_array — Array and Array.prototype (through ES2023), plus array-likes.
# (Ported from blade/js/b_array.w.)
#
# Every method works on any array-like `this`; JS arrays (flagged core Arrays, array.w)
# take fast paths, and plain ones (no side object: extensible, writable length, the
# realm's Array.prototype) take the core Array operations directly. Callbacks are called
# through js_call with the arguments in registers (no argument Array per element).
#
# Array.prototype itself is a JS:Special with cls "Array" (prototypes must be JS:Base
# objects), so Array.isArray and Object.prototype.toString check that class too.

in JS

# A JS array with no side object: extensible, length writable, not frozen or sealed, and
# the realm's Array.prototype as its prototype.
-> js_plain_array?(o)
  f = jsr_aflags(wvalue_bits(o) ## i64)
  (f & JS_AF_ARRAY) != 0 && (f & JS_AF_EXT) == 0

# Do Array.prototype and Object.prototype hold no index-like keys? Then a write past a
# plain array's end cannot meet a setter or a read-only property on its chain. Cached per
# prototype epoch (both are marked as prototypes, so any change to their keys bumps it).
-> js_array_protos_clean?
  e = JS_EPOCH[0]
  r = js_realm() ## Realm
  return r.array_protos_clean if r.array_index_epoch == e
  ok = r.array_proto.proto == r.object_proto && r.object_proto.proto == nil && !js_has_index_key?(r.array_proto) && !js_has_index_key?(r.object_proto)
  r.array_index_epoch = e
  r.array_protos_clean = ok
  ok

-> js_has_index_key?(o)
  ks = o.own_keys
  i = 0
  while i < ks.size
    return true if js_string?(ks[i]) && js_array_index?(ks[i])
    i += 1
  false

# A plain array that can grow without the generic algorithm.
-> js_growable_array?(o)
  js_plain_array?(o) && !JS_MULTI_REALM[0] && js_array_protos_clean?

-> js_len_of(o)
  return js_arr_len(o) if js_array?(o)
  js_to_length(jget(o, "length"))

# Element i of an array-like (holes read through the prototype chain, as [[Get]] does).
-> js_el(o, i)
  if js_array?(o) && i < o.size
    v = o[i]
    return v if v != JS_HOLE
  jget(o, i.to_s)

-> js_has_el?(o, i)
  return true if js_array?(o) && i < o.size && o[i] != JS_HOLE
  jhas_property?(o, i.to_s)

-> js_put_el(o, i, v)
  if js_plain_array?(o) && i < o.size
    o[i] = v
    return nil
  ok = jset(o, i.to_s, v)
  js_set_failed(o, i.to_s) if !ok
  nil

-> js_put_el_set(o, i, v)
  ok = jset(o, i.to_s, v)
  js_set_failed(o, i.to_s) if !ok
  nil

-> js_set_len(o, n)
  ok = jset(o, "length", n + ~0.0)
  js_set_failed(o, "length") if !ok
  nil

# what: the method, as JSC names it in "Array.prototype.map callback must be a function"
-> js_fn_arg(args, i, what)
  f = js_arg(args, i)
  js_throw_type(what + " callback must be a function") if !js_callable?(f)
  f

-> js_rel_index(v, len, dflt)
  return dflt if v == nil
  n = js_to_integer(v)
  if n < ~0.0
    n = n + len
    return 0 if n < ~0.0
    return n.to_i
  return len if n > len + ~0.0
  n.to_i

# A JS array that may hold holes (the flag lets reads skip the hole check when clear).
-> js_holey_array(elems)
  js_mark_holey(elems)

# ArraySpeciesCreate (§10.4.2.3)
-> js_species_create(o, n)
  js_species_construct(js_array_species_ctor(o), n)

-> js_species_construct(c, n)
  return js_construct(c, [n + ~0.0], nil) if c != nil
  js_species_new_array(n, false)

# Both Array and Array.prototype participate in prototype invalidation.
# Cache only the original constructor and species getter, never the
# result of running a user getter.
-> js_default_array_species?(r)
  epoch = JS_EPOCH[0]
  return true if r.array_species_epoch == epoch
  ac = r.intrinsic("Array")
  return false if r.array_proto.get_own("constructor") != ac
  getter = r.intrinsics["%ArraySpeciesGetter%"]
  return false if getter == nil || ac.getter_of(SYM_SPECIES) != getter
  r.array_species_epoch = epoch
  true

# The constructor ArraySpeciesCreate calls for o, or nil when it makes a plain Array.
-> js_array_species_ctor(o)
  r = js_realm() ## Realm
  return nil if js_plain_array?(o) && !JS_MULTI_REALM[0] && js_default_array_species?(r)
  if js_is_array(o)
    c = jget(o, "constructor")
    if js_is_constructor?(c)
      cr = js_get_function_realm(c)
      c = nil if cr != r && c == cr.intrinsic("Array")
    if js_object?(c)
      c = jget(c, SYM_SPECIES)
      c = nil if c == JS_NULL
    if c != nil && c != r.intrinsic("Array")
      js_throw_type("object.constructor\[Symbol.species] is not a constructor") if !js_is_constructor?(c)
      return c
  nil

# A new plain Array of length n (holes). dense: hold the holes in the element store even
# past SPARSE_GAP (the caller fills it and has n elements' worth of storage already).
-> js_species_new_array(n, dense)
  js_throw_range("Invalid array length") if n > 4294967295
  if dense && n > 0
    a = js_mark_array(Array.new(n, JS_HOLE))
    ab = wvalue_bits(a) ## i64
    jsr_set_aflags(ab, jsr_aflags(ab) | JS_AF_HOLES)
    return a
  a = js_mark_array([])
  js_array_set_length(a, n + ~0.0, false) if n > 0
  a

-> js_array_ctor(args, nt)
  r = js_realm()
  proto = nt == nil ? r.array_proto : r.proto_from(nt, "Array")
  a = nil
  if args.size == 1 && js_number?(args[0])
    n = args[0]
    len = js_to_uint32(n)
    js_throw_range("Array length must be a positive integer of safe magnitude.") if len + ~0.0 != n
    a = js_mark_array([])
    js_array_set_length(a, n, false)
  else
    a = js_mark_array(args.dup)
  js_array_set_proto(a, proto) if proto != r.array_proto
  a

# With an ordinary source, no inherited indexes and no user callbacks,
# visit only the present data properties. Missing indices become actual
# undefined elements. An accessor requires the ordered Get loop below.
-> js_from_data_properties(o, n)
  keys = o.own_keys
  values = Array.new(n, nil)
  i = 0
  while i < keys.size
    key = keys[i]
    if js_string?(key) && js_array_index?(key)
      k = key.to_i
      if k < n
        return nil if (o.attr(key) & ATTR_ACCESSOR) != 0
        values[k] = o.get_own(key)
    i += 1
  js_mark_array(values)

-> js_array_from(this, items, mapfn, this_arg)
  r = js_realm()
  js_throw_type("Array.from requires that the second argument, when provided, be a function") if mapfn != nil && !js_callable?(mapfn)
  js_throw_type("Array.from requires an array-like object - not null or undefined") if js_nullish?(items)
  ctor = this != r.intrinsic("Array") && js_is_constructor?(this)
  # A built-in iterator can use the same indexed record as for-of.
  # Check before GetMethod so an iterator getter cannot be read twice.
  builtin = !ctor && js_builtin_iterable?(items)
  if builtin && mapfn == nil
    if js_array?(items) && js_dense_prefix?(items, items.size)
      return js_dense_copy(items, 0, items.size)
    return js_mark_array(js_append_iterable([], items))
  usable = builtin ? nil : js_get_method(items, SYM_ITERATOR)
  if builtin || usable != nil
    a = ctor ? js_construct(this, [], nil) : js_mark_array([])
    k = 0
    rec = builtin ? JS:IterRecord.new(items, nil, 0) : js_get_iterator_with(items, usable)
    fp = mapfn != nil ? js_cb_fp(mapfn) : 0
    begin
      while true
        x = js_iter_step(rec)
        break if x == JS_ITER_DONE
        if fp != 0
          x = js_cb_call(fp, mapfn, this_arg, 2, x, k + ~0.0, nil, nil)
        elsif mapfn != nil
          x = js_call(mapfn, this_arg, 2, x, k + ~0.0, nil, nil, nil)
          fp = js_cb_fp(mapfn)
        if ctor
          js_create_data(a, k.to_s, x)
        else
          a.push(x)
        k += 1
    rescue e
      js_iter_close_quiet(rec) if !rec.done
      raise e
    js_set_len(a, k) if ctor
    return a
  o = js_to_obj(items)
  n = js_len_of(o)
  js_throw_range("Invalid array length") if !ctor && n > 4294967295
  a = ctor ? js_construct(this, [n + ~0.0], nil) : nil
  fp = mapfn != nil ? js_cb_fp(mapfn) : 0
  # Without index keys each read yields undefined. A mapper or custom
  # result can add properties between reads, so guard both the source
  # shape and the prototype epoch on every iteration.
  empty_shape = nil
  if n >= 8 && n <= 4294967295 && o.is_a?(JS:Object) && !o.exotic?
    sh = o.shape
    if !sh.dict && sh.count < n && sh.proto == r.object_proto && js_array_protos_clean?
      if !ctor && mapfn == nil && n <= SPARSE_GAP
        result = js_from_data_properties(o, n)
        return result if result != nil
      elsif !js_has_index_key?(o)
        empty_shape = sh
  a = js_mark_array([]) if !ctor
  epoch = JS_EPOCH[0]
  k = 0
  while k < n
    x = empty_shape != nil && o.shape == empty_shape && epoch == JS_EPOCH[0] ? nil : js_el(o, k)
    if fp != 0
      x = js_cb_call(fp, mapfn, this_arg, 2, x, k + ~0.0, nil, nil)
    elsif mapfn != nil
      x = js_call(mapfn, this_arg, 2, x, k + ~0.0, nil, nil, nil)
      fp = js_cb_fp(mapfn)
    if ctor
      js_create_data(a, k.to_s, x)
    else
      a.push(x)
    k += 1
  js_set_len(a, n) if ctor
  a

# Array.fromAsync (ES2026 §23.1.2.2)
-> js_array_from_async(this, items, mapfn, this_arg)
  r = js_realm()
  q = r.jobs
  prom = JS:Promise.new(r.promise_shape)
  begin
    mapping = mapfn != nil
    js_throw_type("Array.fromAsync requires that the second argument, when provided, be a function") if mapping && !js_callable?(mapfn)
    using_async = js_nullish?(items) ? nil : js_get_method(items, SYM_ASYNC_ITERATOR)
    using_sync = nil
    if using_async == nil
      using_sync = js_nullish?(items) ? nil : js_get_method(items, SYM_ITERATOR)
    ctor = js_is_constructor?(this)
    if using_async != nil || using_sync != nil
      a = ctor ? js_construct(this, [], nil) : js_mark_array([])
      rec = nil
      if using_async != nil
        it = js_call_arr(using_async, items, JS_NO_ARGS)
        js_throw_type("Result of Symbol.asyncIterator is not an object") if !js_object?(it)
        rec = JS:IterRecord.new(it, jget(it, "next"))
      else
        it = js_call_arr(using_sync, items, JS_NO_ARGS)
        js_throw_type("Result of Symbol.iterator is not an object") if !js_object?(it)
        rec = js_create_async_from_sync_iter(JS:IterRecord.new(it, jget(it, "next")))
      js_from_async_iter_step(rec, a, 0, mapping ? mapfn : nil, this_arg, prom)
    else
      o = js_to_obj(items)
      n = js_len_of(o)
      js_throw_range("Invalid array length") if !ctor && n > 4294967295
      a = ctor ? js_construct(this, [n + ~0.0], nil) : js_mark_array([])
      js_from_async_like_step(o, n, a, 0, mapping ? mapfn : nil, this_arg, prom)
  rescue ex
    js_promise_reject_fast(prom, js_error_value(ex), q)
  prom

-> js_from_async_close_and_reject(rec, err, prom)
  r = js_realm()
  q = r.jobs
  begin
    ret = js_get_method(rec.iterator, "return")
    if ret == nil
      js_promise_reject_fast(prom, err, q)
      return nil
    res = js_call_arr(ret, rec.iterator, JS_NO_ARGS)
    js_promise_then_native(res, ->(v) js_promise_reject_fast(prom, err, q), ->(e2) js_promise_reject_fast(prom, err, q), [prom, err])
  rescue ex2
    js_promise_reject_fast(prom, err, q)
  nil

-> js_from_async_iter_step(rec, a, k, mapfn, this_arg, prom)
  r = js_realm()
  q = r.jobs
  if k >= 9007199254740991
    js_from_async_close_and_reject(rec, js_make_error("TypeError", "Array.fromAsync length exceeded"), prom)
    return nil
  begin
    res_p = js_call_arr(rec.next_fn, rec.iterator, JS_NO_ARGS)
    js_promise_then_native(res_p, ->(res) js_from_async_iter_got(rec, a, k, mapfn, this_arg, prom, res), ->(err) js_promise_reject_fast(prom, err, q), [rec, a, mapfn, this_arg, prom])
  rescue ex
    js_promise_reject_fast(prom, js_error_value(ex), q)
  nil

-> js_from_async_iter_got(rec, a, k, mapfn, this_arg, prom, res)
  r = js_realm()
  q = r.jobs
  begin
    js_throw_type("Iterator result is not an object") if !js_object?(res)
    if js_truthy(jget(res, "done"))
      js_set_len(a, k)
      js_promise_fulfill_fast(prom, a, q)
      return nil
    nv = jget(res, "value")
    if mapfn != nil
      mv = nil
      begin
        mv = js_call(mapfn, this_arg, 2, nv, k + ~0.0, nil, nil, nil)
      rescue ex
        js_from_async_close_and_reject(rec, js_error_value(ex), prom)
        return nil
      js_promise_then_native(mv, ->(mapped) js_from_async_iter_store(rec, a, k, mapfn, this_arg, prom, mapped), ->(err) js_from_async_close_and_reject(rec, err, prom), [rec, a, mapfn, this_arg, prom])
    else
      js_from_async_iter_store(rec, a, k, mapfn, this_arg, prom, nv)
  rescue ex
    js_promise_reject_fast(prom, js_error_value(ex), q)
  nil

-> js_from_async_iter_store(rec, a, k, mapfn, this_arg, prom, val)
  begin
    js_create_data(a, k.to_s, val)
  rescue ex
    js_from_async_close_and_reject(rec, js_error_value(ex), prom)
    return nil
  js_from_async_iter_step(rec, a, k + 1, mapfn, this_arg, prom)
  nil

-> js_from_async_like_step(o, n, a, k, mapfn, this_arg, prom)
  r = js_realm()
  q = r.jobs
  begin
    if k >= n
      js_set_len(a, k)
      js_promise_fulfill_fast(prom, a, q)
      return nil
    v = js_el(o, k)
    js_promise_then_native(v, ->(av) js_from_async_like_got(o, n, a, k, mapfn, this_arg, prom, av), ->(err) js_promise_reject_fast(prom, err, q), [o, a, mapfn, this_arg, prom])
  rescue ex
    js_promise_reject_fast(prom, js_error_value(ex), q)
  nil

-> js_from_async_like_got(o, n, a, k, mapfn, this_arg, prom, av)
  r = js_realm()
  q = r.jobs
  begin
    if mapfn != nil
      mv = js_call(mapfn, this_arg, 2, av, k + ~0.0, nil, nil, nil)
      js_promise_then_native(mv, ->(mapped) js_from_async_like_store(o, n, a, k, mapfn, this_arg, prom, mapped), ->(err) js_promise_reject_fast(prom, err, q), [o, a, mapfn, this_arg, prom])
    else
      js_from_async_like_store(o, n, a, k, mapfn, this_arg, prom, av)
  rescue ex
    js_promise_reject_fast(prom, js_error_value(ex), q)
  nil

-> js_from_async_like_store(o, n, a, k, mapfn, this_arg, prom, val)
  r = js_realm()
  q = r.jobs
  begin
    js_create_data(a, k.to_s, val)
  rescue ex
    js_promise_reject_fast(prom, js_error_value(ex), q)
    return nil
  js_from_async_like_step(o, n, a, k + 1, mapfn, this_arg, prom)
  nil

-> js_array_of(this, args)
  r = js_realm()
  if this != r.intrinsic("Array") && js_is_constructor?(this)
    a = js_construct(this, [args.size + ~0.0], nil)
    j = 0
    while j < args.size
      js_create_data(a, j.to_s, args[j])
      j += 1
    js_set_len(a, args.size)
    return a
  js_mark_array(args.dup)

# IsArray (§7.2.2): arrays, Array.prototype, and proxies of either.
-> js_is_array(v)
  return true if js_array?(v)
  return false if !v.is_a?(JS:Base)
  return true if js_special?(v, "Array")
  if js_proxy?(v)
    js_throw_type("Cannot perform 'IsArray' on a proxy that has been revoked") if v.handler == nil
    return js_is_array(js_proxy_target(v))
  false

# ---- Fast Native LLVM Dense-Array map / filter (100% spec-exact for numeric arrays!) ----

fn jsr_map_f64_k(src, dst, n, op, kb, nan_b) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %ku = sub i64 %kb, 281474976710656
    %dk = bitcast i64 %ku to double
    %sp = inttoptr i64 %src to ptr
    %dp = inttoptr i64 %dst to ptr
    br label %init
  init:
    br label %loop
  loop:
    %i = phi i64 [ 0, %init ], [ %ni, %next ]
    %done = icmp sge i64 %i, %n
    br i1 %done, label %ok, label %body
  body:
    %pe = getelementptr i64, ptr %sp, i64 %i
    %v = load i64, ptr %pe, align 8
    %u = sub i64 %v, 281474976710656
    %ok1 = icmp ult i64 %u, -4503599627370495
    br i1 %ok1, label %chk_ord, label %fail
  chk_ord:
    %dx = bitcast i64 %u to double
    %ord = fcmp ord double %dx, %dx
    br i1 %ord, label %calc, label %fail
  calc:
    %is_mul = icmp eq i64 %op, 1
    br i1 %is_mul, label %do_mul, label %chk_add
  do_mul:
    %rm = fmul double %dx, %dk
    br label %store
  chk_add:
    %is_add = icmp eq i64 %op, 2
    br i1 %is_add, label %do_add, label %chk_sub
  do_add:
    %ra = fadd double %dx, %dk
    br label %store
  chk_sub:
    %is_sub = icmp eq i64 %op, 3
    br i1 %is_sub, label %do_sub, label %do_div
  do_sub:
    %rs = fsub double %dx, %dk
    br label %store
  do_div:
    %rd = fdiv double %dx, %dk
    br label %store
  store:
    %res = phi double [ %rm, %do_mul ], [ %ra, %do_add ], [ %rs, %do_sub ], [ %rd, %do_div ]
    %rord = fcmp ord double %res, %res
    %rb0 = bitcast double %res to i64
    %rb1 = add i64 %rb0, 281474976710656
    %rb = select i1 %rord, i64 %rb1, i64 %nan_b
    %pd = getelementptr i64, ptr %dp, i64 %i
    store i64 %rb, ptr %pd, align 8
    br label %next
  next:
    %ni = add i64 %i, 1
    br label %loop
  ok:
    ret i64 1
  fail:
    ret i64 0
  IR

fn jsr_filter_f64_mod(src, dst, n, eq_mode, k_i, c_i) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %dk = sitofp i64 %k_i to double
    %dc = sitofp i64 %c_i to double
    %sp = inttoptr i64 %src to ptr
    %dp = inttoptr i64 %dst to ptr
    br label %init
  init:
    br label %loop
  loop:
    %i = phi i64 [ 0, %init ], [ %ni, %next ]
    %to = phi i64 [ 0, %init ], [ %nto, %next ]
    %done = icmp sge i64 %i, %n
    br i1 %done, label %ok, label %body
  body:
    %pe = getelementptr i64, ptr %sp, i64 %i
    %v = load i64, ptr %pe, align 8
    %u = sub i64 %v, 281474976710656
    %ok1 = icmp ult i64 %u, -4503599627370495
    br i1 %ok1, label %chk_ord, label %fail
  chk_ord:
    %dx = bitcast i64 %u to double
    %ord = fcmp ord double %dx, %dx
    br i1 %ord, label %check_range, label %fail
  check_range:
    %abs = and i64 %u, 9223372036854775807
    %fits = icmp ult i64 %abs, u0x43E0000000000000
    br i1 %fits, label %chk_int, label %fp_mod
  chk_int:
    %xi = fptosi double %dx to i64
    %xf = sitofp i64 %xi to double
    %exact = fcmp oeq double %xf, %dx
    br i1 %exact, label %int_mod, label %fp_mod
  int_mod:
    %ir = srem i64 %xi, %k_i
    %ieq = icmp eq i64 %ir, %c_i
    br label %decide
  fp_mod:
    %fr = frem double %dx, %dk
    %feq = fcmp oeq double %fr, %dc
    br label %decide
  decide:
    %eqv = phi i1 [ %ieq, %int_mod ], [ %feq, %fp_mod ]
    %want_eq = icmp eq i64 %eq_mode, 1
    %inv = xor i1 %eqv, true
    %keep = select i1 %want_eq, i1 %eqv, i1 %inv
    br i1 %keep, label %emit, label %skip
  emit:
    %pd = getelementptr i64, ptr %dp, i64 %to
    store i64 %v, ptr %pd, align 8
    %to1 = add i64 %to, 1
    br label %next
  skip:
    br label %next
  next:
    %nto = phi i64 [ %to1, %emit ], [ %to, %skip ]
    %ni = add i64 %i, 1
    br label %loop
  ok:
    ret i64 %to
  fail:
    ret i64 -1
  IR

-> js_hof_single_ret(f, nparams)
  return nil if !f.is_a?(JS:Function) || f.code == nil || (f.code.flags & (CODE_CLASS | CODE_ASYNC | CODE_GEN)) != 0
  jf = f.code.node
  return nil if !jf.is_a?(JaFunc) || !jf.simple || jf.dynamic || jf.free.size > 0 || jf.params.size != nparams
  n = jf.node
  re = nil
  if jf.arrow && n.has?(F_EXPR_BODY)
    re = n.b
  elsif n.b.is_a?(Array) && n.b.size == 1 && n.b[0].kind == :return
    re = n.b[0].a
  re

-> js_arr_map_fast(o, f)
  ob = wvalue_bits(o) ## i64
  re = js_hof_single_ret(f, 1)
  return nil if re == nil
  jf = f.code.node
  return nil if re.kind != :binary
  op_s = re.str
  op = op_s == "*" ? 1 : (op_s == "+" ? 2 : (op_s == "-" ? 3 : (op_s == "/" ? 4 : 0)))
  return nil if op == 0
  p0 = jf.params[0]
  kv = nil
  if re.a.kind == :ident && re.a.x != nil && re.a.x.binding == p0 && re.b.kind == :num
    kv = re.b.a
  elsif (op == 1 || op == 2) && re.b.kind == :ident && re.b.x != nil && re.b.x.binding == p0 && re.a.kind == :num
    kv = re.a.a
  return nil if kv == nil || kv != kv
  n = o.size
  out = Array.new(n, nil)
  if n > 0
    ok = jsr_map_f64_k(jsr_dense_slots(ob), jsr_arr_slots_ptr(wvalue_bits(out) ## i64), n, op, wvalue_bits(kv) ## i64, wvalue_bits(js_nan()) ## i64)
    return nil if ok == 0
  js_mark_array(out)

-> js_arr_filter_fast(o, f)
  ob = wvalue_bits(o) ## i64
  re = js_hof_single_ret(f, 1)
  return nil if re == nil
  jf = f.code.node
  return nil if re.kind != :binary || (re.str != "===" && re.str != "!==" && re.str != "==" && re.str != "!=")
  eq_mode = (re.str == "===" || re.str == "==") ? 1 : 0
  p0 = jf.params[0]
  lhs = re.a
  rhs = re.b
  if rhs.kind == :binary && rhs.str == "%"
    t_sw = lhs; lhs = rhs; rhs = t_sw
  return nil if lhs.kind != :binary || lhs.str != "%" || rhs.kind != :num
  return nil if lhs.a.kind != :ident || lhs.a.x == nil || lhs.a.x.binding != p0 || lhs.b.kind != :num
  kf = lhs.b.a
  cf = rhs.a
  return nil if kf != kf || cf != cf || kf == ~0.0
  return nil if kf < ~-2147483648.0 || kf > ~2147483647.0 || cf < ~-2147483648.0 || cf > ~2147483647.0
  ki = kf.to_i
  ci = cf.to_i
  return nil if ki == 0 || ki.to_f != kf || ci.to_f != cf
  n = o.size
  return js_mark_array([]) if n == 0
  dst_p = js_filter_buffer(n)
  cnt = jsr_filter_f64_mod(jsr_dense_slots(ob), dst_p, n, eq_mode, ki, ci)
  return nil if cnt < 0
  js_filter_result(dst_p, cnt)

-> js_filter_buffer(n)
  buf = JS_SORT_SCRATCH[0]
  if buf.size < n
    buf = i64[n]
    JS_SORT_SCRATCH[0] = buf
  jsr_arr_slots_ptr(wvalue_bits(buf) ## i64)

-> js_filter_result(p, count)
  return js_arr0_fast() if count == 0
  js_mark_array(wvalue_from_bits(jsr_arr_from_buf_raw(p ## i64, 0, count ## i64)))

# A single comparison of the parameter and a numeric literal has no
# effects while its inputs are numbers. On the first other value, restart
# with normal callbacks so coercions, throws and mutations occur in order.
# -2 means fallback, -1 means no match. With a destination return a count.
fn jsr_predicate_scan(src, i, stop, step, op, key, wanted, dst) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  count = 0 ## i64
  while i != stop
    v = jsr_slot_u64(src, i)
    return -2 if jsr_num(v) == 0
    if op == 1
      b = jsr_flt(v, key)
    elsif op == 2
      b = jsr_fle(v, key)
    elsif op == 3
      b = jsr_flt(key, v)
    elsif op == 4
      b = jsr_fle(key, v)
    else
      b = jsr_feq(v, key)
    if b == wanted
      return i if dst == 0
      jsr_slot_set_u64(dst, count, v)
      count += 1
    i += step
  dst == 0 ? -1 : count

-> js_arr_predicate(o, f, n, mode, back)
  return nil if n < 16 || JS_DEADLINE_SEC[0] > ~0.0 || JS_UI_PUMP_HOOK[0] != nil || JS_PROF_ON[0] || !js_dense_prefix?(o, n)
  e = js_hof_single_ret(f, 1)
  return nil if e == nil
  return nil if e.kind != :binary || e.a.kind != :ident || e.a.x == nil || e.a.x.binding != f.code.node.params[0] || e.b.kind != :num
  s = e.str
  wanted = mode == :every ? 1 : 2
  if s == "<"
    op = 1
  elsif s == "<="
    op = 2
  elsif s == ">"
    op = 3
  elsif s == ">="
    op = 4
  elsif s == "==" || s == "===" || s == "!=" || s == "!=="
    op = 5
    wanted = 3 - wanted if s == "!=" || s == "!=="
  else
    return nil
  dst = mode == :filter ? js_filter_buffer(n) : 0
  p = jsr_dense_slots(wvalue_bits(o) ## i64)
  result = jsr_predicate_scan(p, back ? n - 1 : 0, back ? -1 : n, back ? -1 : 1, op, wvalue_bits(e.b.a) ## i64, wanted, dst)
  return nil if result == -2
  return js_filter_result(dst, result) if mode == :filter
  result

# ---- iteration-style methods: f.call(thisArg, value, index, obj) ----
#
# Once the callback is compiled (js_cb_fp, function.w), a run of elements in a JS array's
# dense store goes through jsr_cb_run / jsr_cb_reduce: typed loops that read each element
# when they reach it (the callback may change the array), enter the callback's compiled
# code and keep or store the result, with no tier 0 work per element. They stop at an
# element that needs the generic path (a hole, an index past the end of the store, or a
# callee that bailed out before running), which then goes through js_has_el? / js_el (the
# prototype chain, as HasProperty / Get) and js_call, and the loop resumes after it.

# Where jsr_cb_run / jsr_cb_reduce stopped: [0] the index, [1] why (0 reached the end,
# 1 the element needs the generic path, 2 some / every / find decided there), [2] the
# number of elements filter has kept. Read on entry and written on exit only, so nested
# calls from the callback do not disturb it.
JS_CB_ST = i64[4]

# Callback runs between checks of the script deadline and the UI pump.
JS_CB_CHUNK = 16384

# Stores x into slot i of a core Array the caller owns, in bounds (a value the callee or
# the source array holds, never one this compilation unit allocated: see prims.w).
fn jsr_aset_raw(v, i, x) (i64 i64 i64) i64
  ll <<~IR
    %p = and i64 %v, 140737488355312
    %q = inttoptr i64 %p to ptr
    %stp = getelementptr i8, ptr %q, i64 4
    %st32 = load i32, ptr %stp, align 4
    %st = sext i32 %st32 to i64
    %slp = getelementptr i8, ptr %q, i64 16
    %sl = load ptr, ptr %slp, align 8
    %ix = add i64 %st, %i
    %ep = getelementptr i64, ptr %sl, i64 %ix
    store i64 %x, ptr %ep, align 8
    ret i64 0
  IR

# ToBoolean of a number: 1 unless +-0 or NaN.
fn jsr_num_truthy(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %d = bitcast i64 %x to double
    %c = fcmp one double %d, 0.0
    %r = zext i1 %c to i64
    ret i64 %r
  IR

# ToBoolean decided by the bits alone (nb: JS_NULL's): 1 or 0, or -1 (strings, BigInts,
# symbols, document.all: js_truthy decides).
fn jsr_truthy_bits(r, nb) (i64 i64) i64
  if r == 2
    return 1
  if r == 0 || r == 1 || r == nb
    return 0
  if jsr_num(r) != 0
    return jsr_num_truthy(r)
  k = jsr_kind(r) & 15
  if k >= 1 && k <= 4
    return 1
  if (jsr_aflags(r) & 1) != 0
    return 1
  -1

# Calls the compiled callback (entry fp, function bits fb, this tb) on elements i, i+step,
# ... before stop of the JS array ob. mode: 0 forEach, 1 map (results into slot i of
# outb), 2 filter (kept elements into outb from JS_CB_ST[2]), 3 some, 4 every, 5 find.
# hb, nb: the bits of JS_HOLE and JS_NULL. Returns the element find / some / every
# stopped at (JS_CB_ST[1] == 2), else 0.
fn jsr_cb_run(mode, fp, fb, tb, ob, i, stop, step, outb, hb, nb, st) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64[]) i64
  to = st[2]
  while i != stop
    e = jsr_aget(ob, i)
    if e == 6 || e == hb
      st[0] = i
      st[1] = 1
      st[2] = to
      return 0
    r = jit_raw_call8(fp, fb, tb, 3, e, jsr_box_int(i), ob, 0, 0)
    if r == 6
      st[0] = i
      st[1] = 1
      st[2] = to
      return 0
    if mode == 1
      jsr_aset_raw(outb, i, r)
    elsif mode >= 2
      tv = jsr_truthy_bits(r, nb)
      if tv < 0
        tv = js_truthy(wvalue_from_bits(r)) ? 1 : 0
      if mode == 2
        if tv == 1
          jsr_aset_raw(outb, to, e)
          to += 1
      elsif (mode == 4 && tv == 0) || (mode != 4 && tv == 1)
        st[0] = i
        st[1] = 2
        st[2] = to
        return e
    i += step
  st[0] = i
  st[1] = 0
  st[2] = to
  0

# reduce / reduceRight over elements i, i+step, ... before stop of the JS array ob, from
# the accumulator acc; returns the accumulator (JS_CB_ST as for jsr_cb_run).
fn jsr_cb_reduce(fp, fb, ob, i, stop, step, acc, hb, st) (i64 i64 i64 i64 i64 i64 i64 i64 i64[]) i64
  while i != stop
    e = jsr_aget(ob, i)
    if e == 6 || e == hb
      st[0] = i
      st[1] = 1
      return acc
    r = jit_raw_call8(fp, fb, 0, 4, acc, e, jsr_box_int(i), ob, 0)
    if r == 6
      st[0] = i
      st[1] = 1
      return acc
    acc = r
    i += step
  st[0] = i
  st[1] = 0
  acc

# Where the next jsr_cb_run may go: up to JS_CB_CHUNK elements on from i toward stop.
-> js_cb_chunk_end(i, stop, step)
  return stop if (step > 0 ? stop - i : i - stop) <= JS_CB_CHUNK
  i + step * JS_CB_CHUNK

# Can a dense-store run go now (callback compiled, no script deadline)? Pumps the UI.
-> js_cb_run_ok?(fp)
  return false if fp == 0 || JS_DEADLINE_SEC[0] > ~0.0
  js_ui_pump_maybe() if JS_UI_PUMP_HOOK[0] != nil
  true

-> js_arr_each(this, f, t, mode)
  o = js_to_obj(this)
  n = js_len_of(o)
  js_throw_type("Array.prototype." + (mode == :each ? "forEach" : mode.to_s) + " callback must be a function") if !js_callable?(f)
  out = nil
  own = false
  if mode == :some || mode == :every
    idx = js_arr_predicate(o, f, n, mode, false)
    return mode == :every ? idx == -1 : idx >= 0 if idx != nil
  if mode == :map || mode == :filter
    sc = js_array_species_ctor(o)
    if sc == nil && mode == :filter
      filtered = js_arr_predicate(o, f, n, mode, false)
      return filtered if filtered != nil
    if sc == nil && (js_array_flags(o) & 15) == JS_AF_ARRAY && o.size == n
      fast = mode == :map ? js_arr_map_fast(o, f) : js_arr_filter_fast(o, f)
      return fast if fast != nil
    if sc != nil
      out = js_construct(sc, [(mode == :map ? n : 0) + ~0.0], nil)
    elsif mode == :map
      # a plain Array no one else can reach: stored into directly
      out = js_species_new_array(n, js_array?(o) && o.size >= n)
      own = (js_array_flags(out) & JS_AF_SPARSE) == 0
    else
      # the kept elements go into a private store, copied out at the end
      out = Array.new(n, nil)
      own = true
  mcode = mode == :map ? 1 : (mode == :filter ? 2 : (mode == :some ? 3 : (mode == :every ? 4 : 0)))
  ob = wvalue_bits(o) ## i64
  arr = js_array?(o)
  hb = wvalue_bits(JS_HOLE) ## i64
  nb = wvalue_bits(JS_NULL) ## i64
  fb = wvalue_bits(f) ## i64
  tb = wvalue_bits(t) ## i64
  outb = wvalue_bits(out) ## i64
  fp = js_cb_fp(f)
  st = JS_CB_ST
  to = 0
  i = 0
  while i < n
    if arr && (own || mcode == 0 || mcode >= 3) && js_cb_run_ok?(fp)
      st[2] = to
      e = jsr_cb_run(mcode, fp, fb, tb, ob, i, js_cb_chunk_end(i, n, 1), 1, outb, hb, nb, st)
      i = st[0]
      to = st[2]
      k = st[1]
      return mcode == 3 if k == 2
      next if k == 0
    eb = arr ? jsr_aget(ob, i) : 6
    v = nil
    here = true
    if eb != 6 && eb != hb
      v = wvalue_from_bits(eb)
    elsif js_has_el?(o, i)
      v = js_el(o, i)
    else
      here = false
    if here
      res = nil
      if fp != 0
        res = js_cb_call(fp, f, t, 3, v, i + ~0.0, o, nil)
      else
        res = js_call(f, t, 3, v, i + ~0.0, o, nil, nil)
        fp = js_cb_fp(f)
      if mode == :map
        if own
          out[i] = res
        else
          js_create_data(out, i.to_s, res)
      elsif mode == :filter
        if js_truthy(res)
          if own
            out[to] = v
          else
            js_create_data(out, to.to_s, v)
          to += 1
      elsif mode == :some
        return true if js_truthy(res)
      elsif mode == :every
        return false if !js_truthy(res)
    i += 1
  if mode == :map
    # every slot written (no holes in the source): reads need no hole check
    jsr_set_aflags(outb, JS_AF_ARRAY) if own && js_arr_no_holes?(out)
    return out
  if mode == :filter
    return own ? js_mark_array(out.copy(0, to)) : out
  return false if mode == :some
  return true if mode == :every
  nil

# No JS_HOLE in the dense store of a (fresh, private) array.
-> js_arr_no_holes?(a)
  ab = wvalue_bits(a) ## i64
  hb = wvalue_bits(JS_HOLE) ## i64
  n = a.size
  i = 0
  while i < n
    return false if jsr_aget(ab, i) == hb
    i += 1
  true

-> js_arr_find(this, f, t, from_end, want_index)
  o = js_to_obj(this)
  n = js_len_of(o)
  js_throw_type("Array.prototype.find" + (from_end ? "Last" : "") + (want_index ? "Index" : "") + " callback must be a function") if !js_callable?(f)
  idx = js_arr_predicate(o, f, n, :find, from_end)
  if idx != nil
    return idx + ~0.0 if want_index
    return idx < 0 ? nil : o[idx]
  ob = wvalue_bits(o) ## i64
  arr = js_array?(o)
  hb = wvalue_bits(JS_HOLE) ## i64
  nb = wvalue_bits(JS_NULL) ## i64
  fb = wvalue_bits(f) ## i64
  tb = wvalue_bits(t) ## i64
  fp = js_cb_fp(f)
  st = JS_CB_ST
  step = from_end ? -1 : 1
  stop = from_end ? -1 : n
  i = from_end ? n - 1 : 0
  while i != stop
    if arr && js_cb_run_ok?(fp)
      e = jsr_cb_run(5, fp, fb, tb, ob, i, js_cb_chunk_end(i, stop, step), step, 0, hb, nb, st)
      i = st[0]
      k = st[1]
      return (want_index ? i + ~0.0 : wvalue_from_bits(e)) if k == 2
      next if k == 0
    eb = arr ? jsr_aget(ob, i) : 6
    v = (eb != 6 && eb != hb) ? wvalue_from_bits(eb) : js_el(o, i)
    res = nil
    if fp != 0
      res = js_cb_call(fp, f, t, 3, v, i + ~0.0, o, nil)
    else
      res = js_call(f, t, 3, v, i + ~0.0, o, nil, nil)
      fp = js_cb_fp(f)
    if js_truthy(res)
      return want_index ? i + ~0.0 : v
    i += step
  want_index ? ~-1.0 : nil

-> js_arr_reduce(this, args, right)
  o = js_to_obj(this)
  n = js_len_of(o)
  f = js_fn_arg(args, 0, right ? "Array.prototype.reduceRight" : "Array.prototype.reduce")
  step = right ? -1 : 1
  stop = right ? -1 : n
  i = right ? n - 1 : 0
  acc = nil
  if args.size >= 2
    acc = args[1]
  else
    found = false
    while i != stop && !found
      if js_has_el?(o, i)
        acc = js_el(o, i)
        found = true
      i += step
    js_throw_type((right ? "reduceRight" : "reduce") + " of empty array with no initial value") if !found
  ob = wvalue_bits(o) ## i64
  arr = js_array?(o)
  hb = wvalue_bits(JS_HOLE) ## i64
  fb = wvalue_bits(f) ## i64
  fp = js_cb_fp(f)
  st = JS_CB_ST
  while i != stop
    if arr && js_cb_run_ok?(fp)
      acc = wvalue_from_bits(jsr_cb_reduce(fp, fb, ob, i, js_cb_chunk_end(i, stop, step), step, wvalue_bits(acc) ## i64, hb, st))
      i = st[0]
      next if st[1] == 0
    eb = arr ? jsr_aget(ob, i) : 6
    v = nil
    here = true
    if eb != 6 && eb != hb
      v = wvalue_from_bits(eb)
    elsif js_has_el?(o, i)
      v = js_el(o, i)
    else
      here = false
    if here
      if fp != 0
        acc = js_cb_call(fp, f, nil, 4, acc, v, i + ~0.0, o)
      else
        acc = js_call(f, nil, 4, acc, v, i + ~0.0, o, nil)
        fp = js_cb_fp(f)
    i += step
  acc

# A read of [0, n) needs no property lookup when every index has an own
# data slot. Recheck the captured length after argument coercions, which
# can shorten the array, install accessors or replace its prototype.
-> js_dense_prefix?(o, n)
  (js_array_flags(o) & (JS_AF_ARRAY | JS_AF_HOLES | JS_AF_SPARSE)) == JS_AF_ARRAY && n <= o.size

# WArray.shift can leave a nonzero start. Use the logical slot zero in
# these kernels, and never hold the pointer across a resize or JS call.
fn jsr_dense_slots(ab) (i64) i64
  jsr_arr_slots_ptr(ab) + (jsr_arr_start(ab) << 3)

# All ranges are bounded by the dense prefix checked by the caller.
-> js_dense_copy(a, start, n)
  return js_mark_array([]) if n == 0
  p = jsr_dense_slots(wvalue_bits(a) ## i64)
  js_mark_array(wvalue_from_bits(jsr_arr_from_buf_raw(p, start ## i64, n ## i64)))

fn jsr_dense_move(ab, to, from, count) (i64 i64 i64 i64) i64
  p = jsr_dense_slots(ab)
  raw_memmove(p + (to << 3), p + (from << 3), count << 3)
  0

fn jsr_dense_reverse(p, n) (i64 i64) i64
  i = 0
  j = n - 1
  while i + 2 < j
    a = jsr_slot_u64(p, i)
    b = jsr_slot_u64(p, j)
    c = jsr_slot_u64(p, i + 1)
    d = jsr_slot_u64(p, j - 1)
    jsr_slot_set_u64(p, i, b)
    jsr_slot_set_u64(p, j, a)
    jsr_slot_set_u64(p, i + 1, d)
    jsr_slot_set_u64(p, j - 1, c)
    i += 2
    j -= 2
  while i < j
    a = jsr_slot_u64(p, i)
    b = jsr_slot_u64(p, j)
    jsr_slot_set_u64(p, i, b)
    jsr_slot_set_u64(p, j, a)
    i += 1
    j -= 1
  0

fn jsr_dense_fill(p, v, i, stop) (i64 i64 i64 i64) i64
  # Seed a short run, then double it with non-overlapping bulk copies.
  start = i
  while i < stop && i - start < 32
    jsr_slot_set_u64(p, i, v)
    i += 1
  while i < stop
    count = i - start
    count = stop - i if count > stop - i
    raw_memcpy(p + (i << 3), p + (start << 3), count << 3)
    i += count
  0

# Except for signed zero, non-NaN numbers have a unique representation.
# A search for NaN only matches in includes (SameValueZero).
fn jsr_scan_slots(p, key, i, stop, step, zero) (i64 i64 i64 i64 i64 i64) i64
  if (key << 1) == (zero << 1)
    while i != stop
      v = jsr_slot_u64(p, i)
      return i if (v << 1) == (zero << 1)
      i += step
  else
    while i != stop
      return i if jsr_slot_u64(p, i) == key
      i += step
  -1

fn jsr_scan_nan(p, i, stop) (i64 i64 i64) i64
  while i < stop
    v = jsr_slot_u64(p, i)
    return i if jsr_num(v) != 0 && jsr_is_nonnan_num(v) == 0
    i += 1
  -1

# Strings and BigInts can be equal without sharing storage. String
# equality also handles ropes and slices with distinct backing stores.
fn jsr_scan_strings(p, key, i, stop, step, sb) (i64 i64 i64 i64 i64 i64) i64
  # Inline strings (up to five bytes) include length and content in the
  # word. A rope or slice of the same length still needs content equality.
  if (key & 14) <= 10 && jb_is_flat_str(key) != 0
    while i != stop
      v = jsr_slot_u64(p, i)
      return i if v == key
      if ((v & 14) > 10 || jb_is_flat_str(v) == 0) && jsr_str(v) != 0
        return i if (ccall_nobox("w_string_content_equal", v, key) ## i64) == 2
      i += step
    return -1
  key_len = jit_flat_str_len(key, sb)
  # For flat strings of at least eight bytes, reject a different prefix
  # in one load. Only borrow the bytes while no JS code can run.
  prefix = 0 ## i64
  prefix = jb_ld_i64_u(jit_flat_ascii_ptr(key, sb)) if key_len >= 8
  while i != stop
    v = jsr_slot_u64(p, i)
    return i if v == key
    len = jit_flat_str_len(v, sb)
    if len < 0 || key_len < 0
      return i if jsr_str(v) != 0 && (ccall_nobox("w_string_content_equal", v, key) ## i64) == 2
    elsif key_len == len
      if len < 8 || jb_ld_i64_u(jit_flat_ascii_ptr(v, sb)) == prefix
        return i if (ccall_nobox("w_string_content_equal", v, key) ## i64) == 2
    i += step
  -1

# A missing slot cannot match a JS value in indexOf. For includes it
# reads as undefined, so leave that particular search to Get.
-> js_searchable_prefix?(o, n, read_holes)
  return true if js_dense_prefix?(o, n)
  !read_holes && js_growable_array?(o) && n <= o.size

-> js_dense_search(o, x, k, stop, step, includes)
  if x.is_a?(JS:BigIntValue)
    a = o ## Array
    while k != stop
      return k if js_strict_eq(a[k], x)
      k += step
    return -1
  p = jsr_dense_slots(wvalue_bits(o) ## i64)
  key = wvalue_bits(x) ## i64
  return jsr_scan_strings(p, key, k, stop, step, JIT_RT_TBL[RT_K_SLAB_BASE]) if jsr_str(key) != 0
  if jsr_num(key) != 0 && jsr_is_nonnan_num(key) == 0
    return includes ? jsr_scan_nan(p, k, stop) : -1
  jsr_scan_slots(p, key, k, stop, step, wvalue_bits(~0.0) ## i64)

-> js_arr_index_of(this, args, last)
  o = js_to_obj(this)
  n = js_len_of(o)
  return ~-1.0 if n == 0
  x = js_arg(args, 0)
  if last
    i = args.size > 1 ? js_to_integer(args[1]) : n - ~1.0
    i = i < ~0.0 ? i + n : (i > n - ~1.0 ? n - ~1.0 : i)
    return ~-1.0 if i < ~0.0
    k = i.to_i
    return js_dense_search(o, x, k, -1, -1, false) + ~0.0 if js_searchable_prefix?(o, k + 1, false)
    if js_array?(o) && (js_array_flags(o) & JS_AF_SPARSE) != 0 && !JS_PROTO_INDEX[0]
      idxs = js_array_sparse_indices(o)
      j = idxs.size - 1
      while j >= 0
        idx = idxs[j]
        if idx <= k && js_has_el?(o, idx) && js_strict_eq(js_el(o, idx), x)
          return idx + ~0.0
        j -= 1
      return ~-1.0
    while k >= 0
      return k + ~0.0 if js_has_el?(o, k) && js_strict_eq(js_el(o, k), x)
      k -= 1
    return ~-1.0
  k = js_rel_index(js_arg(args, 1), n, 0)
  return ~-1.0 if k >= n
  if js_searchable_prefix?(o, n, false)
    return js_dense_search(o, x, k, n, 1, false) + ~0.0
  if js_array?(o)
    f = js_array_flags(o)
    if (f & JS_AF_SPARSE) != 0 && !JS_PROTO_INDEX[0]
      idxs = js_array_sparse_indices(o)
      j = 0
      while j < idxs.size
        idx = idxs[j]
        if idx >= k && idx < n && js_has_el?(o, idx) && js_strict_eq(js_el(o, idx), x)
          return idx + ~0.0
        j += 1
      return ~-1.0
  while k < n
    return k + ~0.0 if js_has_el?(o, k) && js_strict_eq(js_el(o, k), x)
    k += 1
  ~-1.0

-> js_arr_includes(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  return false if n == 0
  x = js_arg(args, 0)
  k = js_rel_index(js_arg(args, 1), n, 0)
  return false if k >= n
  return js_dense_search(o, x, k, n, 1, true) >= 0 if js_searchable_prefix?(o, n, x == nil)
  while k < n
    return true if js_same_value_zero(js_el(o, k), x)
    k += 1
  false

# Arrays being joined (a cycle joins as the empty string, as engines do).
JS_JOIN_GUARD = []

-> js_arr_join(this, sep_v)
  # Ultra-fast single-pass flat join for plain dense string arrays (zero StringBuffer overhead!)
  sep_done = false
  sep = ","
  if js_array?(this) && (js_array_flags(this) & 15) == JS_AF_ARRAY && JS_JOIN_GUARD.size == 0
    sep = sep_v == nil ? "," : (js_string?(sep_v) ? sep_v : js_to_string(sep_v))
    sep_done = true
    return "" if this.size == 0
    res = jit_arr_join_flat(this, sep)
    res = this.join(sep) if res == nil && jsr_all_flat_strs(wvalue_bits(this) ## i64) != 0
    return js_wtf8_rejoin(res) if res != nil
  o = js_to_obj(this)
  n = js_len_of(o)
  sep = (sep_v == nil ? "," : js_to_string(sep_v)) if !sep_done
  g = JS_JOIN_GUARD
  i = 0
  while i < g.size
    return "" if js_ident?(g[i], o)
    i += 1
  g.push(o)
  sb = StringBuffer()
  begin
    i = 0
    while i < n
      sb.append(sep) if i > 0
      v = js_el(o, i)
      sb.append(js_string?(v) ? v : js_to_string(v)) if !js_nullish?(v)
      i += 1
  rescue e
    g.pop
    ccall("w_value_free_w", sb)
    raise e
  g.pop
  r = js_wtf8_rejoin(sb.to_s)
  ccall("w_value_free_w", sb)
  r

# A high surrogate now followed by a low one (each 3 bytes of WTF-8: ED A0..AF xx, ED B0..BF xx)
# is one code point: "😀".split("").join("") must equal "😀", as string + does it.
-> js_wtf8_rejoin(s)
  return s if s.ascii?
  bp = js_strb_scratch()
  p = jsr_str_bytes(wvalue_bits(s) ## i64, bp)
  return s if jsr_has_split_pair(p, jb_ld_i64(bp + 16)) == 0
  js_from_units(js_units_raw(s))

-> js_arr_to_string(this)
  o = js_to_obj(this)
  j = jget(o, "join")
  return js_call_arr(j, o, JS_NO_ARGS) if js_callable?(j)
  js_object_to_string(o)

-> js_arr_to_locale_string(this)
  o = js_to_obj(this)
  n = js_len_of(o)
  parts = []
  i = 0
  while i < n
    v = js_el(o, i)
    parts.push(js_nullish?(v) ? "" : js_to_string(js_invoke(v, "toLocaleString", JS_NO_ARGS)))
    i += 1
  parts.join(",")

-> js_arr_push(this, args)
  if js_growable_array?(this)
    if JS_ARENA_STATE[0] != 0 && jsr_arr_is_arena(wvalue_bits(this) ## i64) != 0
      i = 0
      n_out = this.size ## i64
      while i < args.size
        n_out = js_arena_push_one(this, args[i])
        i += 1
      return n_out + ~0.0
    i = 0
    while i < args.size
      this.push(args[i])
      i += 1
    return this.size + ~0.0
  o = js_to_obj(this)
  n = js_len_of(o)
  js_throw_type("Pushing " + args.size.to_s + " elements on an array-like of length " + n.to_s + " is disallowed") if n + args.size > 9007199254740991
  i = 0
  while i < args.size
    js_put_el_set(o, n, args[i])
    n += 1
    i += 1
  js_set_len(o, n)
  n + ~0.0

-> js_arr_pop(this)
  if js_plain_array?(this) && (js_array_flags(this) & JS_AF_HOLES) == 0
    return nil if this.size == 0
    v = js_arr_elem(this, this.size - 1)
    this.pop
    return v
  o = js_to_obj(this)
  n = js_len_of(o)
  if n == 0
    js_set_len(o, 0)
    return nil
  v = js_el(o, n - 1)
  js_delete(o, (n - 1).to_s, true)
  js_set_len(o, n - 1)
  v

-> js_arr_shift(this)
  if js_plain_array?(this) && (js_array_flags(this) & JS_AF_HOLES) == 0
    return nil if this.size == 0
    v = js_arr_elem(this, 0)
    this.shift
    return v
  o = js_to_obj(this)
  n = js_len_of(o)
  if n == 0
    js_set_len(o, 0)
    return nil
  first = js_el(o, 0)
  k = 1
  while k < n
    if js_has_el?(o, k)
      js_put_el_set(o, k - 1, js_el(o, k))
    else
      js_delete(o, (k - 1).to_s, true)
    k += 1
  js_delete(o, (n - 1).to_s, true)
  js_set_len(o, n - 1)
  first

-> js_arr_unshift(this, args)
  if js_growable_array?(this)
    i = args.size - 1
    while i >= 0
      this.unshift(args[i])
      i -= 1
    return this.size + ~0.0
  o = js_to_obj(this)
  n = js_len_of(o)
  c = args.size
  if c > 0
    js_throw_type("Unshifting " + c.to_s + " elements on an array-like of length " + n.to_s + " is disallowed") if n + c > 9007199254740991
    k = n
    while k > 0
      if js_has_el?(o, k - 1)
        js_put_el_set(o, k + c - 1, js_el(o, k - 1))
      else
        js_delete(o, (k + c - 1).to_s, true)
      k -= 1
    j = 0
    while j < c
      js_put_el_set(o, j, args[j])
      j += 1
  js_set_len(o, n + c)
  (n + c) + ~0.0

-> js_arr_slice(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  a = js_rel_index(js_arg(args, 0), n, 0)
  b = js_rel_index(js_arg(args, 1), n, n)
  count = b > a ? b - a : 0
  ctor = js_array_species_ctor(o)
  return js_dense_copy(o, a, count) if ctor == nil && js_dense_prefix?(o, b)
  res = js_species_construct(ctor, count)
  k = a
  j = 0
  while k < b
    js_create_data(res, j.to_s, js_el(o, k)) if js_has_el?(o, k)
    k += 1
    j += 1
  js_set_len(res, j)
  res

-> js_arr_splice(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  start = js_rel_index(js_arg(args, 0), n, 0)
  dc = 0
  if args.size == 0
    dc = 0
  elsif args.size == 1
    dc = n - start
  else
    d = js_to_integer(args[1])
    d = ~0.0 if d < ~0.0
    dc = d > (n - start) + ~0.0 ? n - start : d.to_i
  items = args.size > 2 ? js_arr_copy(args, 2, args.size - 2) : JS_NO_ARGS
  js_throw_type("Splice result length exceeds 2^53-1") if n + items.size - dc > 9007199254740991
  # Resolve species just once. Its getter, and the index conversions above,
  # can change the receiver, so validate storage and length afterwards.
  ctor = js_array_species_ctor(o)
  ic = items.size
  if ctor == nil && (js_array_flags(o) & 15) == JS_AF_ARRAY && o.size == n && (ic <= dc || js_growable_array?(o))
    removed = js_dense_copy(o, start, dc)
    new_len = n + ic - dc
    if new_len > n
      arena = jsr_arr_is_arena(wvalue_bits(o) ## i64) != 0
      while o.size < new_len
        if arena
          js_arena_push_one(o, nil)
        else
          o.push(nil)
    tail = n - start - dc
    if ic != dc && tail > 0
      jsr_dense_move(wvalue_bits(o) ## i64, start + ic, start + dc, tail)
    while o.size > new_len
      o.pop
    i = 0
    while i < ic
      o[start + i] = items[i]
      i += 1
    return removed
  removed = js_species_construct(ctor, dc)
  k = 0
  while k < dc
    js_create_data(removed, k.to_s, js_el(o, start + k)) if js_has_el?(o, start + k)
    k += 1
  js_set_len(removed, dc)
  if ic < dc
    k = start
    while k < n - dc
      if js_has_el?(o, k + dc)
        js_put_el_set(o, k + ic, js_el(o, k + dc))
      else
        js_delete(o, (k + ic).to_s, true)
      k += 1
    k = n
    while k > n - dc + ic
      js_delete(o, (k - 1).to_s, true)
      k -= 1
  elsif ic > dc
    k = n - dc
    while k > start
      if js_has_el?(o, k + dc - 1)
        js_put_el_set(o, k + ic - 1, js_el(o, k + dc - 1))
      else
        js_delete(o, (k + ic - 1).to_s, true)
      k -= 1
  j = 0
  while j < ic
    js_put_el_set(o, start + j, items[j])
    j += 1
  js_set_len(o, n - dc + ic)
  removed

-> js_arr_concat(this, args)
  o = js_to_obj(this)
  ctor = js_array_species_ctor(o)
  # A custom species can publish its result to getters on the inputs.
  # Only the intrinsic result is private and can be appended to directly.
  plain = ctor == nil
  a = plain ? [] : js_construct(ctor, [~0.0], nil)
  n = 0
  holes = false
  j = -1
  while j < args.size
    x = j < 0 ? o : args[j]
    if js_spreadable?(x)
      len = js_len_of(x)
      js_throw_type("Concatenated length exceeds 2^53-1") if n + len > 9007199254740991
      if plain && js_dense_prefix?(x, len)
        js_append_dense(a, x)
      else
        k = 0
        while k < len
          if js_has_el?(x, k)
            if plain
              a.push(js_el(x, k))
            else
              js_create_data(a, (n + k).to_s, js_el(x, k))
          elsif plain
            holes = true
            a.push(JS_HOLE)
          k += 1
      n += len
    else
      js_throw_type("Concatenated length exceeds 2^53-1") if n >= 9007199254740991
      if plain
        a.push(x)
      else
        js_create_data(a, n.to_s, x)
      n += 1
    j += 1
  if plain
    return holes ? js_mark_holey(a) : js_mark_array(a)
  js_set_len(a, n)
  a

-> js_spreadable?(x)
  return false if !js_object?(x)
  s = jget(x, SYM_IS_CONCAT_SPREADABLE)
  return js_to_boolean(s) if s != nil
  js_is_array(x)

-> js_arr_reverse(this)
  o = js_to_obj(this)
  if (js_array_flags(o) & 15) == JS_AF_ARRAY
    p = jsr_dense_slots(wvalue_bits(o) ## i64)
    jsr_dense_reverse(p, o.size)
    return o
  n = js_len_of(o)
  lo = 0
  hi = n - 1
  while lo < hi
    # HasProperty then Get, lower before upper (§23.1.3.26): a getter may change the array
    le = js_has_el?(o, lo)
    lv = le ? js_el(o, lo) : nil
    he = js_has_el?(o, hi)
    hv = he ? js_el(o, hi) : nil
    if le && he
      js_put_el_set(o, lo, hv)
      js_put_el_set(o, hi, lv)
    elsif !le && he
      js_put_el_set(o, lo, hv)
      js_delete(o, hi.to_s, true)
    elsif le && !he
      js_delete(o, lo.to_s, true)
      js_put_el_set(o, hi, lv)
    lo += 1
    hi -= 1
  o

-> js_arr_fill(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  v = js_arg(args, 0)
  a = js_rel_index(js_arg(args, 1), n, 0)
  b = js_rel_index(js_arg(args, 2), n, n)
  return o if a >= b
  if js_plain_array?(o) && b <= o.size
    ab = wvalue_bits(o) ## i64
    holes = (jsr_aflags(ab) & JS_AF_HOLES) != 0
    if !holes || js_growable_array?(o)
      jsr_dense_fill(jsr_dense_slots(ab), wvalue_bits(v) ## i64, a, b)
      jsr_set_aflags(ab, jsr_aflags(ab) - JS_AF_HOLES) if holes && a == 0 && b == o.size
      return o
  k = a
  while k < b
    js_put_el_set(o, k, v)
    k += 1
  o

-> js_arr_copy_within(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  to = js_rel_index(js_arg(args, 0), n, 0)
  from = js_rel_index(js_arg(args, 1), n, 0)
  fin = js_rel_index(js_arg(args, 2), n, n)
  count = fin - from
  count = n - to if n - to < count
  return o if count <= 0
  if (js_array_flags(o) & 15) == JS_AF_ARRAY && n <= o.size
    jsr_dense_move(wvalue_bits(o) ## i64, to, from, count)
    return o
  if from < to && to < from + count
    # overlapping, moving right: copy from the end (§23.1.3.4 step 16)
    k = count - 1
    while k >= 0
      if js_has_el?(o, from + k)
        js_put_el_set(o, to + k, js_el(o, from + k))
      else
        js_delete(o, (to + k).to_s, true)
      k -= 1
    return o
  k = 0
  while k < count
    if js_has_el?(o, from + k)
      js_put_el_set(o, to + k, js_el(o, from + k))
    else
      js_delete(o, (to + k).to_s, true)
    k += 1
  o

# ---- Fast Native Stable Numeric Sort (LLVM-compiled, zero allocations, 100% spec-exact!) ----

# Check if a raw WValue is a non-NaN biased double (1) or not (0).
fn jsr_is_nonnan_num(v) (i64) i64
  ll <<~IR
    %u = sub i64 %v, 281474976710656
    %ok1 = icmp ult i64 %u, -4503599627370495
    %d = bitcast i64 %u to double
    %ord = fcmp ord double %d, %d
    %ok = and i1 %ok1, %ord
    %r = zext i1 %ok to i64
    ret i64 %r
  IR

fn jsr_all_nonnan_nums(slots, n) (i64 i64) i64
  i = 0
  while i < n
    return 0 if jsr_is_nonnan_num(jsr_slot_u64(slots, i)) == 0
    i += 1
  1

# Compare two non-NaN biased double WValues: returns 1 if f64(a) < f64(b), else 0 (handles -0.0 == +0.0).
fn jsr_wval_lt(a, b) (i64 i64) i64
  ll <<~IR
    %ua = sub i64 %a, 281474976710656
    %ub = sub i64 %b, 281474976710656
    %da = bitcast i64 %ua to double
    %db = bitcast i64 %ub to double
    %c = fcmp olt double %da, %db
    %r = zext i1 %c to i64
    ret i64 %r
  IR

fn jsr_slot_u64(slots, i) (i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %slots to ptr
    %p = getelementptr i64, ptr %base, i64 %i
    %v = load i64, ptr %p, align 8
    ret i64 %v
  IR

fn jsr_slot_set_u64(slots, i, v) (i64 i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %slots to ptr
    %p = getelementptr i64, ptr %base, i64 %i
    store i64 %v, ptr %p, align 8
    ret i64 0
  IR

# Bottom-up stable merge sort on raw WValue* slots of non-NaN doubles (dir=1 asc, dir=-1 desc).
# Uses insertion sort for runs of 32, then ping-pong merges between `slots` and `tmp`!
fn jsr_sort_f64_raw(slots, tmp, n, dir) (i64 i64 i64 i64) i64
  # Pass 1: insertion sort each run of size 32 directly in `slots`
  run = 32
  lo = 0
  while lo < n
    hi = lo + run
    hi = n if hi > n
    i = lo + 1
    while i < hi
      kv = jsr_slot_u64(slots, i)
      j = i - 1
      if dir > 0
        while j >= lo && jsr_wval_lt(kv, jsr_slot_u64(slots, j)) != 0
          jsr_slot_set_u64(slots, j + 1, jsr_slot_u64(slots, j))
          j -= 1
      else
        while j >= lo && jsr_wval_lt(jsr_slot_u64(slots, j), kv) != 0
          jsr_slot_set_u64(slots, j + 1, jsr_slot_u64(slots, j))
          j -= 1
      jsr_slot_set_u64(slots, j + 1, kv)
      i += 1
    lo += run
  return 0 if n <= run
  # Pass 2: bottom-up ping-pong merge (zero allocations!)
  src = slots
  dst = tmp
  width = run
  while width < n
    step = width + width
    lo = 0
    while lo < n
      mid = lo + width
      hi = lo + step
      hi = n if hi > n
      if mid >= hi
        k = lo
        while k < hi
          jsr_slot_set_u64(dst, k, jsr_slot_u64(src, k))
          k += 1
      else
        alast = jsr_slot_u64(src, mid - 1)
        bfirst = jsr_slot_u64(src, mid)
        ordered = dir > 0 ? (jsr_wval_lt(bfirst, alast) == 0) : (jsr_wval_lt(alast, bfirst) == 0)
        if ordered
          k = lo
          while k < hi
            jsr_slot_set_u64(dst, k, jsr_slot_u64(src, k))
            k += 1
        else
          i = lo
          j = mid
          k = lo
          if dir > 0
            while i < mid && j < hi
              vi = jsr_slot_u64(src, i)
              vj = jsr_slot_u64(src, j)
              if jsr_wval_lt(vj, vi) != 0
                jsr_slot_set_u64(dst, k, vj)
                j += 1
              else
                jsr_slot_set_u64(dst, k, vi)
                i += 1
              k += 1
          else
            while i < mid && j < hi
              vi = jsr_slot_u64(src, i)
              vj = jsr_slot_u64(src, j)
              if jsr_wval_lt(vi, vj) != 0
                jsr_slot_set_u64(dst, k, vj)
                j += 1
              else
                jsr_slot_set_u64(dst, k, vi)
                i += 1
              k += 1
          while i < mid
            jsr_slot_set_u64(dst, k, jsr_slot_u64(src, i))
            i += 1
            k += 1
          while j < hi
            jsr_slot_set_u64(dst, k, jsr_slot_u64(src, j))
            j += 1
            k += 1
      lo += step
    sw = src
    src = dst
    dst = sw
    width = step
  if src != slots
    k = 0
    while k < n
      jsr_slot_set_u64(slots, k, jsr_slot_u64(src, k))
      k += 1
  0

# Detect pure 2-arg numeric subtraction comparator: `(a, b) => a - b` (1) or `(a, b) => b - a` (-1), else 0.
-> js_sort_cmp_dir(cmp)
  re = js_hof_single_ret(cmp, 2)
  return 0 if re == nil
  jf = cmp.code.node
  return 0 if re.kind != :binary || re.str != "-"
  return 0 if re.a.kind != :ident || re.b.kind != :ident || re.a.x == nil || re.b.x == nil
  ba = re.a.x.binding
  bb = re.b.x.binding
  p0 = jf.params[0]
  p1 = jf.params[1]
  return 0 if p0 == p1
  return 1 if ba == p0 && bb == p1
  return -1 if ba == p1 && bb == p0
  0

# Reusable scratch buffer for native numeric sort (grown on demand).
JS_SORT_SCRATCH = [i64[4096]]

-> js_sort_dense_fast?(o, cmp)
  return false if cmp == nil || !js_plain_array?(o)
  ab = wvalue_bits(o) ## i64
  return false if (jsr_aflags(ab) & 15) != JS_AF_ARRAY
  n = o.size
  return true if n < 2
  dir = js_sort_cmp_dir(cmp)
  return false if dir == 0
  slots = jsr_dense_slots(ab)
  return false if jsr_all_nonnan_nums(slots, n) == 0
  buf = JS_SORT_SCRATCH[0]
  if buf.size < n
    buf = i64[n]
    JS_SORT_SCRATCH[0] = buf
  tmp = jsr_arr_slots_ptr(wvalue_bits(buf) ## i64)
  if !jit_sort_f64_arm64(slots, tmp, n, dir)
    jsr_sort_f64_raw(slots, tmp, n, dir)
  true

fn jsr_arr_slots_ptr(arr_bits) (i64) i64
  ll <<~IR
    %p = and i64 %arr_bits, 140737488355312
    %q = inttoptr i64 %p to ptr
    %a = getelementptr i8, ptr %q, i64 16
    %s = load i64, ptr %a, align 8
    ret i64 %s
  IR

fn jsr_arr_start(arr_bits) (i64) i64
  ll <<~IR
    %p = and i64 %arr_bits, 140737488355312
    %q = inttoptr i64 %p to ptr
    %a = getelementptr i8, ptr %q, i64 4
    %s = load i32, ptr %a, align 4
    %r = sext i32 %s to i64
    ret i64 %r
  IR

# ---- sort (SortIndexedProperties, CompareArrayElements: §23.1.3.30.1-2) ----
#
# The elements are collected into a private list, undefined ones set aside (they go last
# without a comparison), and the rest merge sorted, stable, by jsr_msort: a typed bottom-up
# merge sort of a permutation of their indices. A comparator is entered through its
# compiled code once it has some (js_cb_fp), else through js_call; its result goes through
# ToNumber (NaN is +0). With no comparator the elements compare as strings in UTF-16 code
# unit order: the strings of primitives are made once up front (ToString of a primitive
# runs no script), their bytes compared by jsr_bytes_cmp16; an object or symbol among them
# makes every comparison call ToString on both sides, as the spec's SortCompare does.

# Comparison kinds of jsr_msort.
JS_SORT_CMPFN = 0      # a comparator
JS_SORT_STR = 2        # string keys, prepared (kp / kl / ks)
JS_SORT_LAZY = 3       # default order with ToString per comparison
JS_SORT_NUM = 4        # numbers in numeric order, -0 before +0, NaN last (TypedArray)

-> js_sort_values(vals, cmp)
  defined = []
  undef = 0
  i = 0
  while i < vals.size
    if vals[i] == nil
      undef += 1
    else
      defined.push(vals[i])
    i += 1
  sorted = js_merge_sort(defined, cmp)
  while undef > 0
    sorted.push(nil)
    undef -= 1
  sorted

# The list a (no undefined) sorted, stable, by cmp (nil: the default order), as a new Array.
-> js_merge_sort(a, cmp)
  m = a.size
  return a.copy(0, m) if m < 2
  p = i64[m]
  tmp = i64[m]
  vb = wvalue_bits(a) ## i64
  cst = i64[4]
  out = Array.new(m, nil)
  if cmp != nil
    # the items are the values' bits (a holds the values)
    jsr_bits_of(p, vb, m)
    cst[0] = JS_DEADLINE_SEC[0] > ~0.0 ? 0 : js_cb_fp(cmp)
    jsr_msort(p, tmp, m, JS_SORT_CMPFN, cst, wvalue_bits(cmp) ## i64, 0, 0)
    js_keep_live(vb)
    js_keep_live(wvalue_bits(tmp) ## i64)
    jsr_bits_store(wvalue_bits(out) ## i64, p, m)
    return out
  keys = js_sort_keys(a)
  if keys == nil
    jsr_bits_of(p, vb, m)
    jsr_msort(p, tmp, m, JS_SORT_LAZY, cst, 0, 0, 0)
    js_keep_live(vb)
    js_keep_live(wvalue_bits(tmp) ## i64)
    jsr_bits_store(wvalue_bits(out) ## i64, p, m)
    return out
  # the items are indices into a and keys; kp / kl: each key's bytes (ks holds those of
  # keys of up to five bytes)
  i = 0
  while i < m
    p[i] = i
    i += 1
  kp = i64[m]
  kl = i64[m]
  ks = i64[m]
  jsr_sort_str_prep(wvalue_bits(keys) ## i64, m, jit_arr_slots_ptr(wvalue_bits(kp) ## i64), jit_arr_slots_ptr(wvalue_bits(kl) ## i64), jit_arr_slots_ptr(wvalue_bits(ks) ## i64))
  jsr_msort(p, tmp, m, JS_SORT_STR, cst, 0, jit_arr_slots_ptr(wvalue_bits(kp) ## i64), jit_arr_slots_ptr(wvalue_bits(kl) ## i64))
  jsr_perm_gather(wvalue_bits(out) ## i64, vb, p, m)
  # (keys and ks, which kp points into, live to here)
  return out if keys.size == m && ks.size == m
  out

# The numbers a (all numbers) in TypedArray order, as a new Array.
-> js_sort_numbers(a)
  m = a.size
  return a.copy(0, m) if m < 2
  p = i64[m]
  tmp = i64[m]
  jsr_bits_of(p, wvalue_bits(a) ## i64, m)
  jsr_msort(p, tmp, m, JS_SORT_NUM, i64[4], 0, 0, 0)
  out = Array.new(m, nil)
  jsr_bits_store(wvalue_bits(out) ## i64, p, m)
  out

# 1 when the first m elements of the Array ab are all numbers.
fn jsr_all_nums(ab, m) (i64 i64) i64
  i = 0
  while i < m
    if jsr_num(jsr_aget(ab, i)) == 0
      return 0
    i += 1
  1

# The ToString of each element when every one is a primitive (strings themselves), else
# nil (an object's or a symbol's ToString may run script or throw: per comparison).
-> js_sort_keys(a)
  m = a.size
  ab = wvalue_bits(a) ## i64
  return a if jsr_all_strs(ab, m) != 0
  keys = Array.new(m, nil)
  i = 0
  while i < m
    v = a[i]
    if js_string?(v)
      keys[i] = v
    elsif js_object?(v) || v.is_a?(JS:Symbol)
      return nil
    else
      keys[i] = js_to_string(v)
    i += 1
  keys

# 1 when the first m elements of the Array ab are all strings.
fn jsr_all_strs(ab, m) (i64 i64) i64
  i = 0
  while i < m
    if jsr_str(jsr_aget(ab, i)) == 0
      return 0
    i += 1
  1

# Byte pointer and length of each string key (kb: an Array of m strings) into kp / kl;
# strings of up to five bytes, which live in the value itself, are copied into ks.
fn jsr_sort_str_prep(kb, m, kp, kl, ks) (i64 i64 i64 i64 i64) i64
  i = 0
  while i < m
    ccall_nobox("w_str_data", jsr_aget(kb, i), ks + i * 8, kp + i * 8, kl + i * 8)
    i += 1
  0

# out[k] = vals[p[k]] for k < m (out: a fresh Array of m slots).
fn jsr_perm_gather(outb, vb, p, m) (i64 i64 i64[] i64) i64
  k = 0
  while k < m
    jsr_aset_raw(outb, k, jsr_aget(vb, p[k]))
    k += 1
  0

# p[k] = the bits of element k of the Array vb, for k < m.
fn jsr_bits_of(p, vb, m) (i64[] i64 i64) i64
  k = 0
  while k < m
    p[k] = jsr_aget(vb, k)
    k += 1
  0

# Slot k of out (a fresh Array of m slots) = the value whose bits are p[k], for k < m.
fn jsr_bits_store(outb, p, m) (i64 i64[] i64) i64
  k = 0
  while k < m
    jsr_aset_raw(outb, k, p[k])
    k += 1
  0

# Two numbers' bits in TypedArray order (numeric, -0 before +0, NaN last): -1, 0, 1.
fn jsr_num_order(a, b) (i64 i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %y = sub i64 %b, 281474976710656
    %dx = bitcast i64 %x to double
    %dy = bitcast i64 %y to double
    %lt = fcmp olt double %dx, %dy
    br i1 %lt, label %neg, label %c2
  c2:
    %gt = fcmp ogt double %dx, %dy
    br i1 %gt, label %pos, label %c3
  c3:
    %nx = fcmp uno double %dx, %dx
    %ny = fcmp uno double %dy, %dy
    br i1 %nx, label %xnan, label %c4
  xnan:
    %r1 = select i1 %ny, i64 0, i64 1
    ret i64 %r1
  c4:
    br i1 %ny, label %neg, label %c5
  c5:
    %sx = icmp slt i64 %x, 0
    %sy = icmp slt i64 %y, 0
    %d = icmp eq i1 %sx, %sy
    br i1 %d, label %zero, label %c6
  c6:
    %r2 = select i1 %sx, i64 -1, i64 1
    ret i64 %r2
  zero:
    ret i64 0
  neg:
    ret i64 -1
  pos:
    ret i64 1
  IR

# The sign of a number's bits: -1, 0 (zeros and NaN) or 1.
fn jsr_num_sign(a) (i64) i64
  ll <<~IR
    %x = sub i64 %a, 281474976710656
    %d = bitcast i64 %x to double
    %lt = fcmp olt double %d, 0.0
    %gt = fcmp ogt double %d, 0.0
    %g = zext i1 %gt to i64
    %r = select i1 %lt, i64 -1, i64 %g
    ret i64 %r
  IR

# UTF-8 (WTF-8) bytes pa[0, la) against pb[0, lb) in UTF-16 code unit order: -1, 0, 1.
# Byte order is code point order, which is code unit order except where a supplementary
# character (4 bytes, F0..F4) or a surrogate (ED A0..BF) meets a character from U+E000 up:
# only a differing lead byte of ED or above needs the code units.
fn jsr_bytes_cmp16(pa, la, pb, lb) (i64 i64 i64 i64) i64
  n = la < lb ? la : lb
  i = 0
  while i + 8 <= n && jb_ld_i64_u(pa + i) == jb_ld_i64_u(pb + i)
    i += 8
  while i < n && jb_ld_u8(pa + i) == jb_ld_u8(pb + i)
    i += 1
  if i == n
    return la < lb ? -1 : (la > lb ? 1 : 0)
  ca = jb_ld_u8(pa + i)
  cb = jb_ld_u8(pb + i)
  if ca < 237 && cb < 237
    return ca < cb ? -1 : 1
  ua = jsr_utf8_unit0(pa + i, la - i)
  ub = jsr_utf8_unit0(pb + i, lb - i)
  if ua != ub
    return ua < ub ? -1 : 1
  # one side is a lone high surrogate (ED, 3 bytes) and the other a supplementary character
  # with that high surrogate: the pair's low surrogate meets the unit after the lone one
  if ca == 237
    return 0 - jsr_lone_vs_pair(pb + i, lb - i, pa + i, la - i)
  jsr_lone_vs_pair(pa + i, la - i, pb + i, lb - i)

# p: a 4-byte character and what follows (r bytes), q: a lone high surrogate with the same
# high surrogate and what follows (s bytes): their order by code units from the low one on.
fn jsr_lone_vs_pair(p, r, q, s) (i64 i64 i64 i64) i64
  lo = 56320 + (((jb_ld_u8(p + 2) & 15) << 6) | (jb_ld_u8(p + 3) & 63))
  return 1 if s <= 3
  nq = jsr_utf8_unit0(q + 3, s - 3)
  if lo != nq
    return lo < nq ? -1 : 1
  # (a lone low surrogate after the lone high one: the same two units as the pair)
  jsr_bytes_cmp16(p + 4, r - 4, q + 6, s - 6)

# The first UTF-16 code unit of the code point whose UTF-8 starts at p (r bytes left).
fn jsr_utf8_unit0(p, r) (i64 i64) i64
  b0 = jb_ld_u8(p)
  if b0 >= 240 && r >= 4
    cp = ((b0 & 7) << 18) | ((jb_ld_u8(p + 1) & 63) << 12) | ((jb_ld_u8(p + 2) & 63) << 6) | (jb_ld_u8(p + 3) & 63)
    return 55296 + ((cp - 65536) >> 10)
  if b0 >= 224 && r >= 3
    return ((b0 & 15) << 12) | ((jb_ld_u8(p + 1) & 63) << 6) | (jb_ld_u8(p + 2) & 63)
  if b0 >= 192 && r >= 2
    return ((b0 & 31) << 6) | (jb_ld_u8(p + 1) & 63)
  b0

# Compares items x and y of jsr_msort: -1, 0 or 1 (x first, either, y first), or anything
# else for jsr_sort_cmp_slow to finish: 6 when the comparator was not called, else the bits
# of its result. Items are the values' bits (a comparator, or the default order with
# ToString per comparison: kind 3, always slow) or indices of string keys (kp / kl). fp:
# the comparator's compiled entry, 0 while it goes through js_call.
fn jsr_sort_cmp(kind, fp, fb, kp, kl, x, y) (i64 i64 i64 i64 i64 i64 i64) i64
  if kind == 2
    return jsr_bytes_cmp16(jb_ld_i64(kp + x * 8), jb_ld_i64(kl + x * 8), jb_ld_i64(kp + y * 8), jb_ld_i64(kl + y * 8))
  if kind == 4
    return jsr_num_order(x, y)
  if kind == 0 && fp != 0
    r = jit_raw_call8(fp, fb, 0, 2, x, y, 0, 0, 0)
    if jsr_num(r) != 0
      return jsr_num_sign(r)
    if r == 0 || r == 1
      return 0
    return r == 2 ? 1 : r
  6

# Finishes a comparison jsr_sort_cmp returned r for (see there); cst[0]: the comparator's
# compiled entry, looked up again after a call through js_call.
fn jsr_sort_cmp_slow(kind, cst, fb, x, y, r) (i64 i64[] i64 i64 i64 i64) i64
  if kind == 3
    return js_sort_default_cmp(wvalue_from_bits(x), wvalue_from_bits(y))
  if r != 6
    return js_sort_sign(wvalue_from_bits(r))
  js_sort_cmp_call(cst, wvalue_from_bits(fb), wvalue_from_bits(x), wvalue_from_bits(y))

# A comparator call through js_call (not compiled yet, bailed out, or a deadline is set);
# its compiled entry is looked up again after it.
-> js_sort_cmp_call(cst, f, a, b)
  c = js_sort_sign(js_call(f, nil, 2, a, b, nil, nil, nil))
  cst[0] = JS_DEADLINE_SEC[0] > ~0.0 ? 0 : js_cb_fp(f)
  c

# Between merges: a comparator goes through js_call (which enforces it) while a script
# deadline is set; the UI pump runs.
-> js_sort_tick(cst)
  cst[0] = 0 if !js_cb_run_ok?(cst[0])
  nil

# ToNumber of a comparator's result as -1, 0 (also NaN) or 1.
-> js_sort_sign(r)
  v = js_to_number(r)
  return 0 if v != v
  v < ~0.0 ? -1 : (v > ~0.0 ? 1 : 0)

# SortCompare with no comparator, for a list that has objects or symbols.
-> js_sort_default_cmp(a, b)
  sa = js_string?(a) ? a : js_to_string(a)
  sb = js_string?(b) ? b : js_to_string(b)
  js_str_cmp(sa, sb)

# Stable bottom-up merge sort of the items p[0, m) (tmp: scratch of m) by jsr_sort_cmp;
# runs of 8 are insertion sorted first.
fn jsr_msort(p, tmp, m, kind, cst, fb, kp, kl) (i64[] i64[] i64 i64 i64[] i64 i64 i64) i64
  fp = cst[0]
  lo = 0
  while lo < m
    hi = lo + 8 < m ? lo + 8 : m
    i = lo + 1
    while i < hi
      x = p[i]
      j = i - 1
      while j >= lo
        c = jsr_sort_cmp(kind, fp, fb, kp, kl, p[j], x)
        if c > 1 || c < -1
          c = jsr_sort_cmp_slow(kind, cst, fb, p[j], x, c)
          fp = cst[0]
        break if c <= 0
        p[j + 1] = p[j]
        j -= 1
      p[j + 1] = x
      i += 1
    lo = hi
  src = p
  dst = tmp
  in_p = 1
  width = 8
  ticks = 0
  while width < m
    lo = 0
    while lo < m
      if fp != 0
        ticks += 1
        if (ticks & 15) == 0
          js_sort_tick(cst)
          fp = cst[0]
      mid = lo + width < m ? lo + width : m
      hi = lo + width * 2 < m ? lo + width * 2 : m
      ordered = mid >= hi
      if !ordered
        c = jsr_sort_cmp(kind, fp, fb, kp, kl, src[mid], src[mid - 1])
        if c > 1 || c < -1
          c = jsr_sort_cmp_slow(kind, cst, fb, src[mid], src[mid - 1], c)
          fp = cst[0]
        ordered = c >= 0
      if ordered
        k = lo
        while k < hi
          dst[k] = src[k]
          k += 1
      else
        i = lo
        j = mid
        k = lo
        while i < mid && j < hi
          c = jsr_sort_cmp(kind, fp, fb, kp, kl, src[j], src[i])
          if c > 1 || c < -1
            c = jsr_sort_cmp_slow(kind, cst, fb, src[j], src[i], c)
            fp = cst[0]
          if c < 0
            dst[k] = src[j]
            j += 1
          else
            dst[k] = src[i]
            i += 1
          k += 1
        while i < mid
          dst[k] = src[i]
          i += 1
          k += 1
        while j < hi
          dst[k] = src[j]
          j += 1
          k += 1
      lo = hi
    t = src
    src = dst
    dst = t
    in_p = 1 - in_p
    width = width * 2
  if in_p == 0
    k = 0
    while k < m
      p[k] = src[k]
      k += 1
  0

-> js_int_like?(x)
  x == Math.floor(x) && x < ~1.0e15

-> js_check_cmp(cmp, what = "Array.prototype.sort")
  js_throw_type(what + " requires the comparator argument to be a function or undefined") if cmp != nil && !js_callable?(cmp)

-> js_arr_sort(this, cmp)
  js_check_cmp(cmp)
  return this if js_sort_dense_fast?(this, cmp)
  o = js_to_obj(this)
  n = js_len_of(o)
  vals = nil
  if js_array?(o) && (js_array_flags(o) & (JS_AF_HOLES | JS_AF_SPARSE)) == 0 && o.size == n
    vals = o.copy(0, n)
  else
    vals = []
    k = 0
    while k < n
      vals.push(js_el(o, k)) if js_has_el?(o, k)
      k += 1
  sorted = js_sort_values(vals, cmp)
  m = sorted.size
  k = 0
  if js_plain_array?(o) && o.size >= m
    k = jsr_sort_store(wvalue_bits(o) ## i64, wvalue_bits(sorted) ## i64, m, wvalue_bits(JS_HOLE) ## i64)
  while k < m
    js_put_el_set(o, k, sorted[k])
    k += 1
  while k < n
    js_delete(o, k.to_s, true)
    k += 1
  o

# Writes sorted[0, m) over the elements of the plain array ob (Set on an own writable data
# element) until one is a hole (whose Set may meet the prototype chain); returns how many.
fn jsr_sort_store(ob, sb, m, hb) (i64 i64 i64 i64) i64
  k = 0
  while k < m
    cur = jsr_aget(ob, k)
    if cur == 6 || cur == hb
      return k
    jsr_aset_raw(ob, k, jsr_aget(sb, k))
    k += 1
  m

# FlattenIntoArray (§23.1.3.13.1): appends o's elements (flattened depth levels) to out
# from index start; returns the next index.
-> js_arr_flat_into(out, o, depth, n, start, own)
  js_native_stack_check()
  n = js_len_of(o) if n < 0
  if own && depth == 0 && js_dense_prefix?(o, n) && n == o.size
    js_append_dense(out, o)
    return start + n
  t = start
  k = 0
  while k < n
    if js_has_el?(o, k)
      v = js_el(o, k)
      if depth > 0 && js_is_array(v)
        t = js_arr_flat_into(out, v, depth - 1, -1, t, own)
      else
        js_throw_type("Flattened array exceeds 2^53-1 elements") if t >= 9007199254740991
        if own
          out.push(v)
        else
          js_create_data(out, t.to_s, v)
        t += 1
    k += 1
  t

-> js_arr_flat(this, d)
  o = js_to_obj(this)
  n = js_len_of(o)
  depth = d == nil ? ~1.0 : js_to_integer(d)
  depth = ~0.0 if depth < ~0.0
  dd = depth > ~1000000.0 ? 1000000 : depth.to_i
  ctor = js_array_species_ctor(o)
  out = js_species_construct(ctor, 0)
  js_arr_flat_into(out, o, dd, n, 0, ctor == nil)
  out

-> js_arr_flat_map(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  f = js_fn_arg(args, 0, "Array.prototype.flatMap")
  t = js_arg(args, 1)
  ctor = js_array_species_ctor(o)
  out = js_species_construct(ctor, 0)
  fp = js_cb_fp(f)
  ti = 0
  k = 0
  while k < n
    if js_has_el?(o, k)
      v = nil
      if fp != 0
        v = js_cb_call(fp, f, t, 3, js_el(o, k), k + ~0.0, o, nil)
      else
        v = js_call(f, t, 3, js_el(o, k), k + ~0.0, o, nil, nil)
        fp = js_cb_fp(f)
      if js_is_array(v)
        ti = js_arr_flat_into(out, v, 0, -1, ti, ctor == nil)
      else
        if ctor == nil
          out.push(v)
        else
          js_create_data(out, ti.to_s, v)
        ti += 1
    k += 1
  out

-> js_arr_values_list(o)
  n = js_len_of(o)
  js_throw_range("Invalid array length") if n > 4294967295
  out = Array.new(n, nil)
  k = 0
  while k < n
    out[k] = js_el(o, k)
    k += 1
  out

-> js_arr_with(this, idx, v)
  o = js_to_obj(this)
  n = js_len_of(o)
  relative = js_to_integer(idx)
  i = relative < ~0.0 ? relative + n : relative
  js_throw_range("Invalid index : " + js_number_to_s(relative)) if i < ~0.0 || i >= n + ~0.0
  js_throw_range("Invalid array length") if n > 4294967295
  at = i.to_i
  if js_dense_prefix?(o, n)
    vals = js_dense_copy(o, 0, n)
    vals[at] = v
    return vals
  vals = Array.new(n, nil)
  k = 0
  while k < n
    vals[k] = k == at ? v : js_el(o, k)
    k += 1
  js_mark_array(vals)

-> js_arr_to_spliced(this, args)
  o = js_to_obj(this)
  n = js_len_of(o)
  start = js_rel_index(js_arg(args, 0), n, 0)
  skip = 0
  if args.size == 0
    skip = 0
  elsif args.size == 1
    skip = n - start
  else
    d = js_to_integer(args[1])
    d = ~0.0 if d < ~0.0
    skip = d > (n - start) + ~0.0 ? n - start : d.to_i
  ins = args.size > 2 ? args.size - 2 : 0
  nl = n + ins - skip
  js_throw_type("Invalid array length") if nl > 9007199254740991
  js_throw_range("Invalid array length") if nl > 4294967295
  if js_dense_prefix?(o, n)
    out = Array.new(nl, nil)
    src = jsr_dense_slots(wvalue_bits(o) ## i64)
    dst = jsr_dense_slots(wvalue_bits(out) ## i64)
    tail = n - start - skip
    raw_memcpy(dst, src, start << 3) if start > 0
    raw_memcpy(dst + ((start + ins) << 3), src + ((start + skip) << 3), tail << 3) if tail > 0
    j = 0
    while j < ins
      out[start + j] = args[j + 2]
      j += 1
    return js_mark_array(out)
  out = []
  k = 0
  while k < start
    out.push(js_el(o, k))
    k += 1
  j = 2
  while j < args.size
    out.push(args[j])
    j += 1
  k = start + skip
  while k < n
    out.push(js_el(o, k))
    k += 1
  js_mark_array(out)

-> js_arr_to_sorted(this, cmp)
  js_check_cmp(cmp, "Array.prototype.toSorted")
  o = js_to_obj(this)
  if js_array?(o) && js_dense_prefix?(o, o.size)
    vals = js_dense_copy(o, 0, o.size)
    return vals if js_sort_dense_fast?(vals, cmp)
  else
    vals = js_arr_values_list(o)
  js_mark_array(js_sort_values(vals, cmp))

-> js_arr_to_reversed(this)
  o = js_to_obj(this)
  n = js_len_of(o)
  js_throw_range("Invalid array length") if n > 4294967295
  if js_dense_prefix?(o, n)
    copy = js_dense_copy(o, 0, n)
    p = jsr_dense_slots(wvalue_bits(copy) ## i64)
    jsr_dense_reverse(p, n)
    return copy
  out = Array.new(n, nil)
  k = 0
  while k < n
    out[k] = js_el(o, n - 1 - k)
    k += 1
  js_mark_array(out)

-> js_arr_at(this, idx)
  o = js_to_obj(this)
  n = js_len_of(o)
  i = js_to_integer(idx)
  i = i + n if i < ~0.0
  return nil if i < ~0.0 || i >= n + ~0.0
  js_el(o, i.to_i)

+ ArrayProto < JS:Special
  -> new(@shape, @cls)
    @ext = nil
    @internal = nil
    @s0 = nil
    @s1 = nil
    @s2 = nil
    @s3 = nil
    jsr_set_kind(wvalue_bits(self) ## i64, KIND_EXOTIC)

  -> define_own_property(key, desc)
    if key.is_a?(String)
      if key == "length"
        cur_d = get_own_property("length")
        cur_len = cur_d != nil && js_number?(cur_d.value) ? cur_d.value.to_i : 0
        cur_w = cur_d != nil && cur_d.writable == true
        len = -1
        if desc.has_value
          len = js_to_uint32(desc.value)
          n = js_to_number(desc.value)
          js_throw_range("Invalid array length") if len.to_f != n
        return false if desc.accessor? || desc.configurable == true || desc.enumerable == true
        return false if desc.writable == true && !cur_w
        if len >= 0 && len != cur_len
          return false if !cur_w
          if len < cur_len
            ks = own_keys
            sidx = []
            ks.each ->(k)
              if k.is_a?(String) && js_array_index?(k)
                idx = k.to_i
                sidx.push(idx) if idx >= len
            js_sort_ints_desc(sidx)
            i = 0
            while i < sidx.size
              idx = sidx[i]
              if !delete_own(idx.to_s)
                nd = JS:PropDesc.new
                nd.value = (idx + 1).to_f
                nd.has_value = true
                nd.writable = false if desc.writable == false
                super("length", nd)
                return false
              i += 1
          nd = JS:PropDesc.new
          nd.value = len.to_f
          nd.has_value = true
          nd.writable = false if desc.writable == false
          return super("length", nd)
        return super("length", desc)
      if js_array_index?(key)
        idx = key.to_i
        cur_d = get_own_property("length")
        cur_len = cur_d != nil && js_number?(cur_d.value) ? cur_d.value.to_i : 0
        cur_w = cur_d != nil && cur_d.writable == true
        return false if idx >= cur_len && !cur_w
        ok = super(key, desc)
        return false if !ok
        if idx >= cur_len
          nd = JS:PropDesc.new
          nd.value = (idx + 1).to_f
          nd.has_value = true
          super("length", nd)
        return true
    super(key, desc)

  -> set(key, v, receiver = JS_HOLE)
    r = receiver == JS_HOLE ? self : receiver
    if r == self && key.is_a?(String) && (key == "length" || js_array_index?(key))
      d = get_own_property(key)
      if d != nil
        if d.accessor?
          return false if d.setter == nil
          js_call_arr(d.setter, self, [v])
          return true
        return false if d.writable != true
        nd = JS:PropDesc.new
        nd.value = v
        nd.has_value = true
        return define_own_property(key, nd)
      return define_own_property(key, JS:PropDesc.data(v, ATTR_DEFAULT))
    super(key, v, r)

js_install(->(r) js_install_array(r))

-> js_install_array(r)
  op = r.object_proto
  ap = JS:ArrayProto.new(js_root_shape(op, SP_INLINE, SP_IBASE), "Array")
  r.array_proto = ap
  js_mark_proto(ap)
  js_mark_proto(op)
  ap.define("length", ~0.0, ATTR_W)
  ac = r.constructor("Array", 1, ->(this, args, nt) js_array_ctor(args, nt), ap)
  r.method_fx(ac, "isArray", 1, ->(this, a0, a1) js_is_array(a0))
  r.method(ac, "of", 0, ->(this, args, nt) js_array_of(this, args))
  r.method(ac, "from", 1, ->(this, args, nt) js_array_from(this, js_arg(args, 0), js_arg(args, 1), js_arg(args, 2)))
  r.method(ac, "fromAsync", 1, ->(this, args, nt) js_array_from_async(this, js_arg(args, 0), js_arg(args, 1), js_arg(args, 2)))
  species = r.getter(ac, SYM_SPECIES, ->(this, args, nt) this)
  r.set_intrinsic("%ArraySpeciesGetter%", species)
  js_mark_proto(ac)
  r.method_fx(ap, "at", 1, ->(this, a0, a1) js_arr_at(this, a0))
  r.method(ap, "concat", 1, ->(this, args, nt) js_arr_concat(this, args))
  r.method(ap, "copyWithin", 2, ->(this, args, nt) js_arr_copy_within(this, args))
  r.method_fx(ap, "every", 1, ->(this, f, t) js_arr_each(this, f, t, :every))
  r.method_fx(ap, "some", 1, ->(this, f, t) js_arr_each(this, f, t, :some))
  r.method_fx(ap, "forEach", 1, ->(this, f, t) js_arr_each(this, f, t, :each))
  r.method_fx(ap, "map", 1, ->(this, f, t) js_arr_each(this, f, t, :map))
  r.method_fx(ap, "filter", 1, ->(this, f, t) js_arr_each(this, f, t, :filter))
  r.method(ap, "fill", 1, ->(this, args, nt) js_arr_fill(this, args))
  r.method_fx(ap, "find", 1, ->(this, f, t) js_arr_find(this, f, t, false, false))
  r.method_fx(ap, "findIndex", 1, ->(this, f, t) js_arr_find(this, f, t, false, true))
  r.method_fx(ap, "findLast", 1, ->(this, f, t) js_arr_find(this, f, t, true, false))
  r.method_fx(ap, "findLastIndex", 1, ->(this, f, t) js_arr_find(this, f, t, true, true))
  r.method_fx(ap, "flat", 0, ->(this, a0, a1) js_arr_flat(this, a0))
  r.method(ap, "flatMap", 1, ->(this, args, nt) js_arr_flat_map(this, args))
  r.set_intrinsic("%ArrayProto_includes%", r.method(ap, "includes", 1, ->(this, args, nt) js_arr_includes(this, args)))
  r.set_intrinsic("%ArrayProto_indexOf%", r.method(ap, "indexOf", 1, ->(this, args, nt) js_arr_index_of(this, args, false)))
  r.set_intrinsic("%ArrayProto_lastIndexOf%", r.method(ap, "lastIndexOf", 1, ->(this, args, nt) js_arr_index_of(this, args, true)))
  r.method_fx(ap, "join", 1, ->(this, a0, a1) js_arr_join(this, a0))
  r.method_fx(ap, "pop", 0, ->(this, a0, a1) js_arr_pop(this))
  push_fn = r.method(ap, "push", 1, ->(this, args, nt) js_arr_push(this, args))
  r.set_intrinsic("%ArrayProto_push%", push_fn)
  r.method(ap, "reduce", 1, ->(this, args, nt) js_arr_reduce(this, args, false))
  r.method(ap, "reduceRight", 1, ->(this, args, nt) js_arr_reduce(this, args, true))
  r.method_fx(ap, "reverse", 0, ->(this, a0, a1) js_arr_reverse(this))
  r.method_fx(ap, "shift", 0, ->(this, a0, a1) js_arr_shift(this))
  r.method(ap, "unshift", 1, ->(this, args, nt) js_arr_unshift(this, args))
  r.set_intrinsic("%ArrayProto_slice%", r.method(ap, "slice", 2, ->(this, args, nt) js_arr_slice(this, args)))
  r.method_fx(ap, "sort", 1, ->(this, a0, a1) js_arr_sort(this, a0))
  r.set_intrinsic("%ArrayProto_splice%", r.method(ap, "splice", 2, ->(this, args, nt) js_arr_splice(this, args)))
  r.method_fx(ap, "toLocaleString", 0, ->(this, a0, a1) js_arr_to_locale_string(this))
  ts = r.method_fx(ap, "toString", 0, ->(this, a0, a1) js_arr_to_string(this))
  r.set_intrinsic("%ArrayProto_toString%", ts)
  r.method_fx(ap, "toReversed", 0, ->(this, a0, a1) js_arr_to_reversed(this))
  r.method_fx(ap, "toSorted", 1, ->(this, a0, a1) js_arr_to_sorted(this, a0))
  r.method(ap, "toSpliced", 2, ->(this, args, nt) js_arr_to_spliced(this, args))
  r.method_fx(ap, "with", 2, ->(this, a0, a1) js_arr_with(this, a0, a1))
  r.method_fx(ap, "keys", 0, ->(this, a0, a1) js_array_iter(js_to_obj(this), :keys))
  r.method_fx(ap, "entries", 0, ->(this, a0, a1) js_array_iter(js_to_obj(this), :entries))
  vals = r.method_fx(ap, "values", 0, ->(this, a0, a1) js_array_iter(js_to_obj(this), :values))
  ap.define(SYM_ITERATOR, vals, BUILTIN_ATTRS)
  r.set_intrinsic("%ArrayProto_values%", vals)
  r.set_intrinsic("%Array.prototype.values%", vals)
  un = js_new_object(nil)
  ks = ["at", "copyWithin", "entries", "fill", "find", "findIndex", "findLast", "findLastIndex", "flat", "flatMap", "includes", "keys", "toReversed", "toSorted", "toSpliced", "values"]
  i = 0
  while i < ks.size
    un.define(ks[i], true)
    i += 1
  ap.define(SYM_UNSCOPABLES, un, ATTR_C)
  nil
