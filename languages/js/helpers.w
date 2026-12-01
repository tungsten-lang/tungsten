# runtime/helpers — abstract operations the builtins share (ported from Blade's engine:
# blade/js/realm.w, value.w, ops.w, runtime.w): the well-known symbols, the iteration
# protocol (§7.4), calls and construction with argument Arrays, UTF-16 string helpers,
# and small conversions.

in JS

# ---- well-known symbols (SYM_ITERATOR and SYM_TO_PRIMITIVE are in realm.w) ----

SYM_ASYNC_ITERATOR = JS:Symbol.new("Symbol.asyncIterator")
SYM_TO_STRING_TAG = JS:Symbol.new("Symbol.toStringTag")
SYM_HAS_INSTANCE = JS:Symbol.new("Symbol.hasInstance")
SYM_SPECIES = JS:Symbol.new("Symbol.species")
SYM_UNSCOPABLES = JS:Symbol.new("Symbol.unscopables")
SYM_IS_CONCAT_SPREADABLE = JS:Symbol.new("Symbol.isConcatSpreadable")
SYM_MATCH = JS:Symbol.new("Symbol.match")
SYM_MATCH_ALL = JS:Symbol.new("Symbol.matchAll")
SYM_REPLACE = JS:Symbol.new("Symbol.replace")
SYM_SEARCH = JS:Symbol.new("Symbol.search")
SYM_SPLIT = JS:Symbol.new("Symbol.split")
SYM_DISPOSE = JS:Symbol.new("Symbol.dispose")
SYM_ASYNC_DISPOSE = JS:Symbol.new("Symbol.asyncDispose")

INF = ~1.0 / ~0.0
NEG_INF = ~-1.0 / ~0.0
TWO32 = ~4294967296.0

# ---- the iteration protocol (§7.4) ----

+ IterRecord
  rw :iterator, :next_fn, :done
  -> new(@iterator, @next_fn)
    @done = false

-> js_get_iterator_with(v, m)
  it = js_call_arr(m, v, JS_NO_ARGS)
  js_throw_type("Result of the Symbol.iterator method is not an object") if !js_object?(it)
  JS:IterRecord.new(it, jget(it, "next"))

-> js_get_iterator(v, async_kind = false)
  js_throw_type(js_to_display(v) + " is not an object") if js_nullish?(v)
  m = nil
  if async_kind
    m = js_get_method(v, SYM_ASYNC_ITERATOR)
  if m == nil
    m = js_get_value(v, SYM_ITERATOR)
    m = nil if js_nullish?(m)
  js_throw_type(js_jsc_iter_desc(v) + " is not iterable") if m == nil || !js_callable?(m)
  js_get_iterator_with(v, m)

# GetMethod: nil when undefined or null.
-> js_get_method(v, key)
  js_throw_type(js_not_object_msg(v)) if js_nullish?(v)
  f = js_get_value(v, key)
  return nil if js_nullish?(f)
  js_throw_type(js_to_display(js_key_display(key)) + " is not a function") if !js_callable?(f)
  f

# The next value, or JS_ITER_DONE.
+ IterDone
  -> new
    nil
JS_ITER_DONE = JS:IterDone.new

# IteratorStepValue: an abrupt completion anywhere in the step leaves the record done (so
# callers do not close an iterator that just threw), which holding done = true until the
# value is in hand gives without a rescue.
-> js_iter_step(rec)
  rec.done = true
  r = js_call_arr(rec.next_fn, rec.iterator, JS_NO_ARGS)
  js_throw_type("Iterator result is not an object") if !js_object?(r)
  return JS_ITER_DONE if js_truthy(jget(r, "done"))
  v = jget(r, "value")
  rec.done = false
  v

-> js_iter_close(rec)
  return nil if rec.done
  rec.done = true
  ret = js_get_method(rec.iterator, "return")
  if ret != nil
    r = js_call_arr(ret, rec.iterator, JS_NO_ARGS)
    js_throw_type("Iterator result is not an object") if !js_object?(r)
  nil

# IteratorClose for an abrupt completion that is a throw: errors from return() are
# swallowed so the original exception wins.
-> js_iter_close_quiet(rec)
  return nil if rec.done
  rec.done = true
  begin
    ret = js_get_method(rec.iterator, "return")
    js_call_arr(ret, rec.iterator, JS_NO_ARGS) if ret != nil
  rescue e
    nil
  nil

# Is iteration of this array still the built-in one (no user override)? Before the
# iterator builtins are installed every array counts as pristine.
-> js_array_iter_pristine?(a)
  r = js_realm()
  return false if js_array_proto(a) != r.array_proto
  if (js_array_flags(a) & JS_AF_EXT) != 0
    return false if js_array_ext(a, false).has_own?(SYM_ITERATOR)
  v = r.intrinsics["%ArrayProto_values%"]
  return true if v == nil
  return false if r.array_proto.get_own(SYM_ITERATOR) != v
  aip = r.intrinsics["%ArrayIteratorPrototype%"]
  aip == nil || aip.get_own("next") == r.intrinsics["%ArrayIteratorProto_next%"]

-> js_string_iter_pristine?
  r = js_realm()
  f = r.intrinsics["%StringProto_iterator%"]
  return true if f == nil
  return false if r.string_proto.get_own(SYM_ITERATOR) != f
  sip = r.intrinsics["%StringIteratorPrototype%"]
  sip == nil || sip.get_own("next") == r.intrinsics["%StringIteratorProto_next%"]

# Element i of an array as its iterator reads it: the dense slot, else [[Get]] (holes
# read through the prototype chain).
-> js_arr_elem(v, i)
  if i < v.size
    x = v[i]
    return x if x != JS_HOLE
  js_array_get(v, i.to_s)

# Iterate a JS iterable with a Tungsten block; the iterator is closed if the block raises.
# (A block costs a closure: hot callers inline the loop instead.)
-> js_for_of(v, f)
  # fast path: plain arrays whose iterator is the intrinsic one
  if js_array?(v) && js_array_iter_pristine?(v)
    i = 0
    while i < js_arr_len(v)
      f.call(js_arr_elem(v, i))
      i += 1
    return nil
  rec = js_get_iterator(v)
  begin
    while true
      x = js_iter_step(rec)
      break if x == JS_ITER_DONE
      f.call(x)
  rescue e
    js_iter_close_quiet(rec) if !rec.done
    raise e
  nil

-> js_iter_result(value, done)
  o = js_new_object(js_realm().object_proto)
  o.put_own("value", value)
  o.put_own("done", done)
  o

# A JS array → Tungsten Array of values (holes as undefined); other iterables via the
# protocol.
-> js_to_list(v)
  out = []
  js_append_iterable(out, v)
  out

# ...v appended to the Tungsten Array out (spread, rest, Array.from): arrays and ASCII
# strings with the built-in iterators take a loop, anything else the protocol.
-> js_append_iterable(out, v)
  if js_array?(v) && js_array_iter_pristine?(v)
    i = 0
    while i < js_arr_len(v)
      out.push(js_arr_elem(v, i))
      i += 1
    return out
  if js_string?(v) && v.ascii? && js_string_iter_pristine?()
    i = 0
    while i < v.size
      out.push(v.slice(i, 1))
      i += 1
    return out
  # spread (`...v` in calls and array literals), in JSC's words
  js_throw_type("Spread syntax requires ...iterable not be null or undefined") if js_nullish?(v)
  m = js_get_value(v, SYM_ITERATOR)
  js_throw_type("Spread syntax requires ...iterable\[Symbol.iterator] to be a function") if !js_callable?(m)
  rec = js_get_iterator_with(v, m)
  begin
    while true
      x = js_iter_step(rec)
      break if x == JS_ITER_DONE
      out.push(x)
  rescue e
    js_iter_close_quiet(rec) if !rec.done
    raise e
  out

# ---- bound functions (Function.prototype.bind) ----

# @shape @ext @target @bthis @args + three inline slots (name and length are real
# properties, defined when bound).
+ BoundFunction < JS:Base
  rw :target, :bthis, :args, :s0, :s1, :s2

  -> new(@shape, @target, @bthis, @args)
    @ext = nil
    @s0 = nil
    @s1 = nil
    @s2 = nil
    jsr_set_kind(wvalue_bits(self) ## i64, KIND_BOUND)

  -> callable?
    true

  -> constructor?
    js_is_constructor?(@target)

  -> construct(args, nt)
    js_construct(@target, @args + args, nt == self ? @target : nt)

BF_IBASE = 5
BF_INLINE = 3

-> js_bound_function(target, bthis, args)
  p = jproto(target)
  JS:BoundFunction.new(js_root_shape(p, BF_INLINE, BF_IBASE), target, bthis, args)

# ---- calls and construction with argument Arrays ----

-> js_call_named(f, this, args, what)
  js_throw_type(what + " is not a function") if !js_callable?(f)
  js_call_arr(f, this, args)

-> js_construct_named(f, args, what)
  js_throw_type(what + " is not a constructor") if !js_is_constructor?(f)
  js_construct(f, args, nil)

# A compiled function's entry with an argument Array (no kind checks).
-> js_call_arr_entry(f, this, args)
  n = args.size
  js_dispatch(f.code.index, f, this, n, n > 0 ? args[0] : nil, n > 1 ? args[1] : nil, n > 2 ? args[2] : nil, n > 3 ? args[3] : nil, n > 4 ? args : nil)

# ---- errors ----

-> js_type_error(msg)
  js_make_error("TypeError", msg)

-> js_range_error(msg)
  js_make_error("RangeError", msg)

-> js_reference_error(msg)
  js_make_error("ReferenceError", msg)

-> js_syntax_error(msg)
  js_make_error("SyntaxError", msg)

-> js_throw_syntax(msg)
  js_throw(js_syntax_error(msg))

-> js_throw_value(v)
  js_throw(v)

-> js_set_failed(o, k)
  js_throw_type("Attempted to assign to readonly property.")

# JSC's message for a failed strict-mode [[Set]]: adding to a non-extensible object, or
# writing a read-only / getter-only property.
-> js_readonly_msg(o, k)
  return "Proxy object's 'set' trap returned falsy value for property '" + js_to_display(js_key_display(k)) + "'" if js_proxy?(o)
  # (only ordinary objects are asked: an exotic one's [[HasProperty]] can be observable)
  if o.is_a?(JS:Object) && !o.exotic? && !o.is_extensible? && !jhas_property?(o, k)
    return "Attempting to define property on object that is not extensible."
  "Attempted to assign to readonly property."

# ---- JavaScriptCore's wording (Blade presents as Safari 27.2) ----

# How JSC names a value in "X is not a constructor" (its errorDescriptionForValue):
# strings in double quotes, symbols as Symbol(description), callables as "function",
# other objects by class name. Runs no script.
-> js_jsc_desc(v)
  return "\"" + v + "\"" if js_string?(v)
  return v.to_s if v.is_a?(JS:Symbol)
  if js_object?(v)
    return "function" if js_callable?(v)
    return js_jsc_class_name(v)
  js_to_string(v)

# JSObject::calculatedClassName: the name of the object's own, else its prototype's own,
# `constructor` function; for "Object" or none, the class ("Math", "JSON") or "Object".
-> js_jsc_class_name(o)
  return "ProxyObject" if js_proxy?(o)
  nm = js_jsc_ctor_name(o)
  if nm == nil
    p = jget_prototype_of(o)
    nm = js_jsc_ctor_name(p) if js_object?(p) && !js_proxy?(p)
  if nm == nil || nm == "Object"
    tag = o.is_a?(JS:Base) ? o.get_own_property(SYM_TO_STRING_TAG) : nil
    return tag.value if tag != nil && tag.has_value && js_string?(tag.value)
    return "Object"
  nm

-> js_jsc_ctor_name(o)
  d = jget_own_property(o, "constructor")
  return nil if d == nil || !d.has_value || !js_callable?(d.value) || !d.value.is_a?(JS:Base)
  nd = d.value.get_own_property("name")
  return nil if nd == nil || !nd.has_value || !js_string?(nd.value)
  nd.value

# The value in JSC's "X is not iterable" (iterator_open): objects as {}, numbers as "number".
-> js_jsc_iter_desc(v)
  return "{}" if js_object?(v)
  return "number" if js_number?(v)
  return js_to_string(v) if v == true || v == false
  "value"

# ---- conversions ----

# A value for an error message, without running script or reading properties (an
# object's keys and getters are observable through proxies).
-> js_err_display(v)
  return js_to_display(v) if !js_object?(v)
  return "\[object Array]" if js_array?(v)
  return "function" if js_callable?(v)
  "#<Object>"

-> js_to_boolean(v)
  js_truthy(v)

-> js_f(i)
  i + ~0.0

-> js_i32(v)
  js_to_int32(v)

-> js_u32(v)
  js_to_uint32(v)

-> js_wrap32(i)
  m = i & 4294967295
  m >= 2147483648 ? m - 4294967296 : m

-> js_is_nan?(x)
  js_number?(x) && x != x

# Keeps a value's static type dynamic (see blade/js/value.w: a Float tail on a path that
# also returns objects once made compiled code expect a Float).
-> js_dyn(x)
  x

-> js_numeric_value(v)
  p = js_to_primitive(v, "number")
  return p if p.is_a?(JS:BigIntValue) || js_number?(p)
  js_dyn(js_to_number(p))

# ToIntegerOrInfinity
-> js_to_integer(v)
  n = js_to_number(v)
  return ~0.0 if n != n || n == ~0.0
  return n if n == INF || n == NEG_INF
  n < ~0.0 ? ~0.0 - Math.floor(~0.0 - n) : Math.floor(n)

# ToObject (§7.1.18): primitives become their wrapper objects.
-> js_to_obj(v)
  js_throw_type(js_not_object_msg(v)) if js_nullish?(v)
  return v if js_object?(v)
  js_realm().wrap_primitive(v)

-> js_same_value_zero(a, b)
  return true if js_number?(a) && js_number?(b) && a != a && b != b
  js_strict_eq(a, b)

# CreateDataPropertyOrThrow
-> js_create_data(o, k, v)
  ok = jdefine_own_property(o, k, JS:PropDesc.data(v, ATTR_ALL))
  if !ok
    js_throw_type("Cannot add property " + js_to_display(js_key_display(k)) + ", object is not extensible") if !jhas_own?(o, k)
    js_throw_type("Cannot redefine property: " + js_to_display(js_key_display(k)))
  v

# ---- strings (UTF-16 view over UTF-8) ----

# One code point as UTF-8 (WTF-8 for lone surrogates).
-> js_cp_str(cp)
  cp == 0 ? "\0" : cp.chr

-> js_hexv(b)
  return b - 48 if b >= 48 && b <= 57
  return b - 87 if b >= 97 && b <= 102
  return b - 55 if b >= 65 && b <= 70
  -1

-> js_ascii?(s)
  s.ascii?

# UTF-16 code units of s, as an Array of Ints. The last eight conversions are cached by
# WValue bits (O(1) identity check; strong ref kept in JS_UNITS_STRS), so loops over
# length / [i] / charCodeAt(i) of non-ASCII strings convert each string once.
# TODO(js-aot): per thread once workers run JS.
JS_UNITS_BITS = i64[8]
JS_UNITS_STRS = Array.new(8, nil)
JS_UNITS_VALS = Array.new(8, nil)
JS_UNITS_NEXT = [0]

fn js_units_hit(bits, b) (i64[] i64) i64
  i = 0 ## i64
  while i < 8
    return i if bits[i] == b
    i += 1
  -1

fn js_units_put(bits, slot, b) (i64[] i64 i64) i64
  bits[slot] = b
  0

-> js_units(s)
  idx = js_units_hit(JS_UNITS_BITS, wvalue_bits(s) ## i64)
  return JS_UNITS_VALS[idx] if idx >= 0 && JS_UNITS_STRS[idx] != nil
  u = js_units_raw(s)
  slot = JS_UNITS_NEXT[0]
  JS_UNITS_NEXT[0] = (slot + 1) & 7
  js_units_put(JS_UNITS_BITS, slot ## i64, wvalue_bits(s) ## i64)
  JS_UNITS_STRS[slot] = s
  JS_UNITS_VALS[slot] = u
  u

-> js_units_raw(s)
  out = []
  n = s.size
  i = 0
  while i < n
    b = s.byte_at(i)
    if b < 128
      out.push(b)
      i += 1
    elsif b < 224 && i + 1 < n
      out.push(((b & 31) << 6) | (s.byte_at(i + 1) & 63))
      i += 2
    elsif b < 240 && i + 2 < n
      out.push(((b & 15) << 12) | ((s.byte_at(i + 1) & 63) << 6) | (s.byte_at(i + 2) & 63))
      i += 3
    elsif i + 3 < n
      cp = ((b & 7) << 18) | ((s.byte_at(i + 1) & 63) << 12) | ((s.byte_at(i + 2) & 63) << 6) | (s.byte_at(i + 3) & 63)
      c = cp - 65536
      out.push(55296 + (c >> 10))
      out.push(56320 + (c & 1023))
      i += 4
    else
      out.push(65533)
      i += 1
  out

-> js_len(s)
  return s.size if s.ascii?
  js_units(s).size

# The code unit at i as a number, or nil out of range.
-> js_unit_at(s, i)
  if s.ascii?
    return nil if i < 0 || i >= s.size
    return s.byte_at(i) + ~0.0
  u = js_units(s)
  return nil if i < 0 || i >= u.size
  u[i] + ~0.0

# Code units → String (a lone surrogate stays as its WTF-8 bytes).
-> js_from_units(u)
  sb = StringBuffer()
  i = 0
  while i < u.size
    c = u[i]
    if c >= 55296 && c <= 56319 && i + 1 < u.size && u[i + 1] >= 56320 && u[i + 1] <= 57343
      cp = 65536 + ((c - 55296) << 10) + (u[i + 1] - 56320)
      sb.append(js_cp_str(cp))
      i += 2
    else
      sb.append(js_cp_str(c))
      i += 1
  r = sb.to_s
  ccall("w_value_free_w", sb)
  r

# Copy a[start, len] into a fresh Array without Array#slice (which registers a persistent view).
-> js_arr_copy(a, start, len)
  return [] if len <= 0
  out = Array.new(len, nil)
  i = 0
  while i < len
    out[i] = a[start + i]
    i += 1
  out

# s.substring(a, b) in UTF-16 units.
-> js_substring(s, a, b)
  return "" if b <= a
  return s.slice(a, b - a) if s.ascii?
  u = js_units(s)
  sb = StringBuffer()
  i = a
  n = b < u.size ? b : u.size
  while i < n
    c = u[i]
    if c >= 55296 && c <= 56319 && i + 1 < n && u[i + 1] >= 56320 && u[i + 1] <= 57343
      cp = 65536 + ((c - 55296) << 10) + (u[i + 1] - 56320)
      sb.append(js_cp_str(cp))
      i += 2
    else
      sb.append(js_cp_str(c))
      i += 1
  r = sb.to_s
  ccall("w_value_free_w", sb)
  r

-> js_char_at(s, i)
  return s.slice(i, 1) if s.ascii?
  u = js_units(s)
  return "" if i < 0 || i >= u.size
  js_from_units([u[i]])

# String concatenation on WTF-8: a lone high surrogate at the end of a and a lone low
# surrogate at the start of b join into one code point (4-byte UTF-8), so the result is
# the same string as the one literals and fromCharCode produce.
-> js_str_cat(a, b)
  # b is tested first: it is usually the short side, and a may be a rope
  return a + b if b.size < 3 || b.byte_at(0) != 237 || b.byte_at(1) < 176 || b.byte_at(1) > 191
  na = a.size
  if na >= 3 && a.byte_at(na - 3) == 237
    h2 = a.byte_at(na - 2)
    l2 = b.byte_at(1)
    if h2 >= 160 && h2 <= 175
      hi = 55296 + ((h2 & 15) << 6) + (a.byte_at(na - 1) & 63)
      lo = 56320 + ((l2 & 15) << 6) + (b.byte_at(2) & 63)
      cp = 65536 + ((hi - 55296) << 10) + (lo - 56320)
      return a.slice(0, na - 3) + js_cp_str(cp) + b.slice(3, b.size - 3)
  a + b

# Compare strings by UTF-16 code units (-1, 0, 1). UTF-8 byte order is code point order,
# which differs only where a supplementary character meets a BMP one at or above U+E000.
-> js_str_cmp(a, b)
  na = a.size
  nb = b.size
  n = na < nb ? na : nb
  i = 0
  while i < n && a.byte_at(i) == b.byte_at(i)
    i += 1
  if i == n
    return na < nb ? -1 : (na > nb ? 1 : 0)
  # back up to the start of the differing code point (the prefix is shared)
  while i > 0 && (a.byte_at(i) & 192) == 128
    i -= 1
  ua = js_first_unit_at(a, i)
  ub = js_first_unit_at(b, i)
  if ua[0] != ub[0]
    return ua[0] < ub[0] ? -1 : 1
  ua[1] < ub[1] ? -1 : (ua[1] > ub[1] ? 1 : 0)

# [first UTF-16 unit, second unit or -1] of the code point starting at byte i.
-> js_first_unit_at(s, i)
  b0 = s.byte_at(i)
  cp = b0
  if b0 >= 240 && i + 3 <= s.size - 1
    cp = ((b0 & 7) << 18) | ((s.byte_at(i + 1) & 63) << 12) | ((s.byte_at(i + 2) & 63) << 6) | (s.byte_at(i + 3) & 63)
  elsif b0 >= 224 && i + 2 <= s.size - 1
    cp = ((b0 & 15) << 12) | ((s.byte_at(i + 1) & 63) << 6) | (s.byte_at(i + 2) & 63)
  elsif b0 >= 192 && i + 1 <= s.size - 1
    cp = ((b0 & 31) << 6) | (s.byte_at(i + 1) & 63)
  return [cp, -1] if cp < 65536
  [55296 + ((cp - 65536) >> 10), 56320 + ((cp - 65536) & 1023)]

# ---- objects ----

# [[Set]] continuing at a JS array on an object's prototype chain (OrdinarySet from the
# array, with the original receiver r).
-> js_array_proto_set(a, key, v, r)
  d = js_array_get_own_property(a, key)
  if d == nil
    p = js_array_proto(a)
    return js_set_on_receiver(r, key, v) if p == nil
    return p.set(key, v, r)
  if d.accessor?
    return false if d.setter == nil
    js_call_arr(d.setter, r, [v])
    return true
  return false if d.writable == false
  js_set_on_receiver(r, key, v)

# Identity (for JS arrays too, which core == compares by contents).
-> js_ident?(a, b)
  (wvalue_bits(a) ## i64) == (wvalue_bits(b) ## i64)

# cls / internal of a JS:Special; nil for any other value.
-> js_cls(o)
  return o.cls if o.is_a?(JS:Special)
  return "Promise" if o.is_a?(JS:Promise)
  nil

-> js_internal(o)
  o.is_a?(JS:Special) ? o.internal : nil

-> js_special?(o, cls)
  o.is_a?(JS:Special) && o.cls == cls

# The target of a Proxy (b_reflect.w).
-> js_proxy_target(p)
  p.proxy_target

# ---- regular expressions ----

# IsRegExp (§7.2.8)
-> js_is_regexp?(v)
  return false if !js_object?(v)
  m = jget(v, SYM_MATCH)
  return js_truthy(m) if m != nil
  js_special?(v, "RegExp")
