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
  rw :iterator, :next_fn, :done, :index, :array_realm
  -> new(@iterator, @next_fn, @index = -1)
    @done = false
    # GetIterator captures next once. Keep the true iterator state for
    # reentrant next() and IteratorClose, and dispatch foreign calls normally.
    @array_realm = nil
    if @next_fn != nil && js_special?(@iterator, "Array Iterator") && @iterator.internal.is_a?(JS:ArrayIterState)
      r = js_realm()
      @array_realm = r if @next_fn == r.intrinsics["%ArrayIteratorProto_next%"]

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

# A built-in array or string iterator cannot be observed until IteratorClose.
# Store just its input and position, then materialize it if an early exit needs
# to look up "return". Both that method and the elements can change mid-loop.
-> js_builtin_iterable?(v)
  (js_array?(v) && js_array_iter_pristine?(v)) || (js_string?(v) && js_string_iter_pristine?())

-> js_loop_iterator(v)
  if js_builtin_iterable?(v)
    return JS:IterRecord.new(v, nil, 0)
  js_get_iterator(v)

-> js_iter_receiver(rec)
  return rec.iterator if rec.index < 0
  o = rec.iterator
  it = js_array?(o) ? js_array_iter(o, :values) : js_string_iter(o)
  it.internal.index = rec.index
  it

# IteratorStepValue: an abrupt completion anywhere in the step leaves the record done (so
# callers do not close an iterator that just threw), which holding done = true until the
# value is in hand gives without a rescue.
-> js_iter_step(rec)
  rec.done = true
  i = rec.index
  if i >= 0
    o = rec.iterator
    if js_array?(o)
      return JS_ITER_DONE if i >= js_arr_len(o)
      rec.index = i + 1
      v = js_arr_elem(o, i)
    else
      return JS_ITER_DONE if i >= o.size
      w = js_string_iter_width(o, i)
      rec.index = i + w
      v = o.slice(i, w)
    rec.done = false
    return v
  # Use the captured method, never re-read a user-defined next getter.
  # The actual iterator remains authoritative for reentrancy and close.
  it = rec.iterator
  if rec.array_realm != nil && rec.array_realm == js_realm()
    v = js_array_iter_value(it.internal)
    rec.done = v == JS_ITER_DONE
    return v
  r = js_call_arr(rec.next_fn, it, JS_NO_ARGS)
  js_throw_type("Iterator result is not an object") if !js_object?(r)
  return JS_ITER_DONE if js_truthy(jget(r, "done"))
  v = jget(r, "value")
  rec.done = false
  v

-> js_iter_close(rec)
  return nil if rec.done
  rec.done = true
  it = js_iter_receiver(rec)
  ret = js_get_method(it, "return")
  if ret != nil
    r = js_call_arr(ret, it, JS_NO_ARGS)
    js_throw_type("Iterator result is not an object") if !js_object?(r)
  nil

# IteratorClose for an abrupt completion that is a throw: errors from return() are
# swallowed so the original exception wins.
-> js_iter_close_quiet(rec)
  return nil if rec.done
  begin
    js_iter_close(rec)
  rescue e
    nil
  nil

# Is iteration of this array still the built-in one (no user override)? Before the
# iterator builtins are installed every array counts as pristine.
-> js_array_iter_pristine?(a)
  js_array_iter_pristine_flags?(a, js_array_flags(a))

-> js_array_iter_pristine_flags?(a, flags)
  r = js_realm() ## Realm
  # Only the prototype methods are shared. Check the individual array
  # for a foreign or custom prototype and an own iterator on every call.
  ext = (flags & JS_AF_EXT) != 0
  return false if (ext || JS_MULTI_REALM[0]) && js_array_proto(a) != r.array_proto
  return false if ext && js_array_ext(a, false).has_own?(SYM_ITERATOR)
  return true if r.array_iter_epoch == JS_EPOCH[0]
  v = r.intrinsics["%ArrayProto_values%"]
  return true if v == nil
  return false if r.array_proto.get_own(SYM_ITERATOR) != v
  aip = r.intrinsics["%ArrayIteratorPrototype%"]
  return true if aip == nil
  return false if aip.get_own("next") != r.intrinsics["%ArrayIteratorProto_next%"]
  r.array_iter_epoch = JS_EPOCH[0]
  true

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
  rec = js_loop_iterator(v)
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

# ...v appended to the Tungsten Array out (spread, rest, Array.from): arrays and
# strings with the built-in iterators take a loop, anything else the protocol.
-> js_append_iterable(out, v)
  flags = js_array_flags(v)
  if (flags & JS_AF_ARRAY) != 0 && js_array_iter_pristine_flags?(v, flags)
    # Only a dense array can be copied without observable property reads.
    # Accessors and inherited values can even change the length mid-spread.
    if (flags & 15) == JS_AF_ARRAY
      return js_append_dense(out, v)
    i = 0
    while i < js_arr_len(v)
      out.push(js_arr_elem(v, i))
      i += 1
    return out
  if js_string?(v) && js_string_iter_pristine?()
    ascii = v.ascii?
    n = v.size
    i = 0
    while i < n
      w = ascii ? 1 : js_string_iter_width(v, i)
      out.push(v.slice(i, w))
      i += w
    return out
  js_append_iterator(out, v)

# Append a dense source to a private list. One indexed write grows the
# polymorphic Array before we take slot addresses. Arena arrays handle
# growth separately because their original backing store belongs to a slab.
-> js_append_dense(out, v)
  src = v ## Array
  dest = out ## Array
  n = src.size
  if jsr_arr_is_arena(wvalue_bits(dest) ## i64) != 0
    i = 0
    while i < n
      js_arena_push_one(dest, src[i])
      i += 1
  elsif n < 8
    i = 0
    while i < n
      dest.push(src[i])
      i += 1
  else
    start = dest.size
    dest[start + n - 1] = nil
    dst = jsr_dense_slots(wvalue_bits(dest) ## i64)
    p = jsr_dense_slots(wvalue_bits(src) ## i64)
    raw_memcpy(dst + (start << 3), p, n << 3)
  out

# Keep the exception handler off the built-in array and string paths.
-> js_append_iterator(out, v)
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
  # (the runtime's flag test: a method call on a primitive string goes through name dispatch)
  ccall_nobox("w_string_is_ascii", s) == 1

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
  s = s ## String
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
  return s.size if js_ascii?(s)
  idx = js_units_hit(JS_UNITS_BITS, wvalue_bits(s) ## i64)
  return JS_UNITS_VALS[idx].size if idx >= 0 && JS_UNITS_STRS[idx] != nil
  sb = wvalue_bits(s) ## i64
  idx = js_units_hit(JS_UIX_BITS, sb)
  return JS_UIX_VALS[idx][0] if idx >= 0 && JS_UIX_STRS[idx] != nil
  idx = js_units_hit(JS_ULEN_BITS, sb)
  return JS_ULEN_VALS[idx] if idx >= 0 && JS_ULEN_STRS[idx] != nil
  bp = js_strb_scratch()
  k = jsr_utf16_len(jsr_str_bytes(sb, bp), jb_ld_i64(bp + 16))
  # (the length alone, in its own cache: a stream of new strings whose length is read
  # does not push out the index of a long string being sliced)
  slot = JS_ULEN_NEXT[0]
  JS_ULEN_NEXT[0] = (slot + 1) & 7
  js_units_put(JS_ULEN_BITS, slot ## i64, sb)
  JS_ULEN_STRS[slot] = s
  JS_ULEN_VALS[slot] = k
  k

JS_ULEN_BITS = i64[8]
JS_ULEN_STRS = Array.new(8, nil)
JS_ULEN_VALS = i64[8]
JS_ULEN_NEXT = [0]

# A UTF-16 index over a long non-ASCII string's UTF-8: [0] its UTF-16 length, [1] the number
# of checkpoints, then for every 64th unit u = 64j the character boundary at or before it,
# [2 + 2j] its byte offset and [3 + 2j] its unit. The last eight are kept by WValue bits (a
# strong reference in JS_UIX_STRS keeps the bits from being reused), like js_units' arrays,
# so slice, substring and index conversions on such a string (and its length) cost O(64)
# after its first use instead of a walk from its start.
JS_UIX_MIN = 256
JS_UIX_BITS = i64[8]
JS_UIX_STRS = Array.new(8, nil)
JS_UIX_VALS = Array.new(8, nil)
JS_UIX_NEXT = [0]

# The index of s, whose bytes are p[0, n).
-> js_uix(s, p, n)
  sb = wvalue_bits(s) ## i64
  idx = js_units_hit(JS_UIX_BITS, sb)
  return JS_UIX_VALS[idx] if idx >= 0 && JS_UIX_STRS[idx] != nil
  ix = i64[2 * (n / 64) + 8]
  jsr_uix_build(p, n, ix)
  slot = JS_UIX_NEXT[0]
  JS_UIX_NEXT[0] = (slot + 1) & 7
  js_units_put(JS_UIX_BITS, slot ## i64, sb)
  JS_UIX_STRS[slot] = s
  JS_UIX_VALS[slot] = ix
  ix

fn jsr_uix_build(p, n, ix) (i64 i64 i64[]) i64
  i = 0
  k = 0
  j = 0
  while i < n
    b = jb_ld_u8(p + i)
    w = b < 128 ? 1 : (b < 224 ? 2 : (b < 240 ? 3 : 4))
    w = n - i if i + w > n
    u = w == 4 ? 2 : 1
    while j * 64 < k + u
      ix[2 + 2 * j] = i
      ix[3 + 2 * j] = k
      j += 1
    i += w
    k += u
  ix[0] = k
  ix[1] = j
  0

# The checkpoint of ix at or before unit u (its index j into ix: byte ix[2 + 2j], unit
# ix[3 + 2j]).
fn jsr_uix_at_unit(ix, u) (i64[] i64) i64
  j = u / 64
  last = ix[1] - 1
  j = last if j > last
  j = 0 if j < 0
  j

# The checkpoint of ix at or before byte offset bi.
fn jsr_uix_at_byte(ix, bi) (i64[] i64) i64
  lo = 0
  hi = ix[1] - 1
  while lo < hi
    mid = (lo + hi + 1) / 2
    if ix[2 + 2 * mid] <= bi
      lo = mid
    else
      hi = mid - 1
  lo

# UTF-16 length of the UTF-8 (WTF-8) bytes p[0, n): a unit per character, two for a 4-byte
# one (counted without decoding: every byte but a continuation byte starts a character).
fn jsr_utf16_len(p, n) (i64 i64) i64
  k = 0
  i = 0
  while i < n
    b = jb_ld_u8(p + i)
    if (b & 192) != 128
      k += 1
      k += 1 if b >= 240
    i += 1
  k

# The code unit at i as a number, or nil out of range.
-> js_unit_at(s, i)
  if js_ascii?(s)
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
  s = s ## String
  return "" if b <= a
  return s.slice(a, b - a) if js_ascii?(s)
  bp = js_strb_scratch()
  p = jsr_str_bytes(wvalue_bits(s) ## i64, bp)
  n = jb_ld_i64(bp + 16)
  # (a unit of the result takes at most three bytes, and there are at most n of them)
  out = ByteArray.new((b - a < n ? b - a : n) * 3 + 8)
  bi = 0
  ku = 0
  if n >= JS_UIX_MIN && a > 0
    ix = js_uix(s, p, n)
    j = jsr_uix_at_unit(ix, a)
    bi = ix[2 + 2 * j]
    ku = ix[3 + 2 * j]
  len = jsr_substring_into(p + bi, n - bi, a - ku, b - ku, jit_bytearray_ptr(wvalue_bits(out) ## i64))
  return "" if len == 0
  ccall("w_string_take_byte_array", out, len)

# Writes the UTF-16 units [a, b) of the UTF-8 (WTF-8) bytes p[0, n) to out as WTF-8 (half of
# a surrogate pair cut by a or b becomes a lone surrogate); returns the length written.
fn jsr_substring_into(p, n, a, b, out) (i64 i64 i64 i64 i64) i64
  i = 0
  k = 0
  o = 0
  while i < n && k < b
    c = jb_ld_u8(p + i)
    w = c < 128 ? 1 : (c < 224 ? 2 : (c < 240 ? 3 : 4))
    w = n - i if i + w > n
    u = w == 4 ? 2 : 1
    if k + u > a
      if u == 2 && (k < a || k + 2 > b)
        cp = ((c & 7) << 18) | ((jb_ld_u8(p + i + 1) & 63) << 12) | ((jb_ld_u8(p + i + 2) & 63) << 6) | (jb_ld_u8(p + i + 3) & 63)
        h = k < a ? 56320 + ((cp - 65536) & 1023) : 55296 + ((cp - 65536) >> 10)
        jb_st_u8(out + o, 224 | (h >> 12))
        jb_st_u8(out + o + 1, 128 | ((h >> 6) & 63))
        jb_st_u8(out + o + 2, 128 | (h & 63))
        o += 3
      else
        j = 0
        while j < w
          jb_st_u8(out + o + j, jb_ld_u8(p + i + j))
          j += 1
        o += w
    i += w
    k += u
  o

-> js_char_at(s, i)
  return s.slice(i, 1) if js_ascii?(s)
  u = js_units(s)
  return "" if i < 0 || i >= u.size
  js_cp_str(u[i])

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

# A string's UTF-8 (WTF-8) bytes, as w_str_data gives them: returns the data pointer and
# leaves the length at bp + 16. bp: three i64 slots the caller owns (a string of up to five
# bytes, which lives in the value itself, is copied into the first). The pointer is good
# while the string lives (and, for a short one, until bp is reused).
fn jsr_str_bytes(sb, bp) (i64 i64) i64
  ccall_nobox("w_str_data", sb, bp, bp + 8, bp + 16)
  jb_ld_i64(bp + 8)

JS_STRB = i64[4]

# The string of the UTF-8 (WTF-8) bytes p[0, n).
fn jsr_str_of_bytes(p, n) (i64 i64) i64
  ccall_nobox("w_rt_string_n", p, n)

# The UTF-16 offset of byte offset bi in the UTF-8 bytes p (a 4-byte sequence is two units).
fn jsr_byte_to_unit(p, bi) (i64 i64) i64
  i = 0
  k = 0
  while i < bi
    b = jb_ld_u8(p + i)
    if b < 128
      i += 1
      k += 1
    elsif b < 224
      i += 2
      k += 1
    elsif b < 240
      i += 3
      k += 1
    else
      i += 4
      k += 2
  k

# The byte offset of UTF-16 offset u in the UTF-8 bytes p[0, n) (n when past the end).
fn jsr_unit_to_byte(p, n, u) (i64 i64 i64) i64
  i = 0
  k = 0
  while i < n && k < u
    b = jb_ld_u8(p + i)
    if b < 128
      i += 1
      k += 1
    elsif b < 224
      i += 2
      k += 1
    elsif b < 240
      i += 3
      k += 1
    else
      i += 4
      k += 2
  i > n ? n : i

# Three scratch slots for jsr_str_bytes (one caller at a time, no script in between).
-> js_strb_scratch
  jit_arr_slots_ptr(wvalue_bits(JS_STRB) ## i64)

# 1 when the bytes p[0, n) hold a high surrogate followed by a low one (WTF-8: ED A0..AF xx,
# ED B0..BF xx), which as one string must be the 4-byte form of their code point.
fn jsr_has_split_pair(p, n) (i64 i64) i64
  i = 0
  while i + 5 < n
    if jb_ld_u8(p + i) == 237
      b1 = jb_ld_u8(p + i + 1)
      if b1 >= 160 && b1 <= 175 && jb_ld_u8(p + i + 3) == 237
        b4 = jb_ld_u8(p + i + 4)
        return 1 if b4 >= 176 && b4 <= 191
    i += 1
  0

# Compare strings by UTF-16 code units (-1, 0, 1), on their UTF-8 bytes (jsr_bytes_cmp16).
-> js_str_cmp(a, b)
  bpa = js_strb_scratch()
  bpb = jit_arr_slots_ptr(wvalue_bits(JS_STRB2) ## i64)
  pa = jsr_str_bytes(wvalue_bits(a) ## i64, bpa)
  pb = jsr_str_bytes(wvalue_bits(b) ## i64, bpb)
  jsr_bytes_cmp16(pa, jb_ld_i64(bpa + 16), pb, jb_ld_i64(bpb + 16))

JS_STRB2 = i64[4]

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
