# "Did you mean" for misspelled names. Runs only when an error is raised.
#
# Two names are as far apart as the number of letters to insert, delete, replace
# or swap with their neighbour. A name of up to 2 letters has no near match, one
# of up to 4 allows 1 such edit, one of up to 8 allows 2, and a longer one 3.
# Among equally near names the alphabetically first wins, so the answer does not
# depend on the order of the candidates.
#
# The compiler and the interpreter call w_near_match through near_match in
# compiler/lib/near_match.w.

fn __near_distance(a, alen, b, blen, limit) (i64, i64, i64, i64, i64) i64
  if alen > 63 || blen > 63 || alen - blen > limit || blen - alen > limit
    return limit + 1
  # The row of the table being filled, and the two above it
  rows = stack_alloc(1536) ## i64
  above2 = rows ## i64
  above = rows + 512 ## i64
  row = rows + 1024 ## i64
  j = 0 ## i64
  while j <= blen
    raw_store_u64(above, j * 8, j)
    j += 1
  i = 1 ## i64
  while i <= alen
    ca = raw_load_u8(a, i - 1) ## i64
    raw_store_u64(row, 0, i)
    j = 1
    while j <= blen
      cb = raw_load_u8(b, j - 1) ## i64
      d = (raw_load_u64(above, (j - 1) * 8) ## i64) + (ca == cb ? 0 : 1) ## i64
      deleted = (raw_load_u64(above, j * 8) ## i64) + 1 ## i64
      if deleted < d
        d = deleted
      inserted = (raw_load_u64(row, (j - 1) * 8) ## i64) + 1 ## i64
      if inserted < d
        d = inserted
      if i > 1 && j > 1 && ca == (raw_load_u8(b, j - 2) ## i64) && cb == (raw_load_u8(a, i - 2) ## i64)
        swapped = (raw_load_u64(above2, (j - 2) * 8) ## i64) + 1 ## i64
        if swapped < d
          d = swapped
      raw_store_u64(row, j * 8, d)
      j += 1
    spare = above2 ## i64
    above2 = above
    above = row
    row = spare
    i += 1
  raw_load_u64(above, blen * 8) ## i64

# `best` is { u64 distance, u64 length, u8[64] name }: the nearest name so far, or
# the largest distance that counts and length 0.
fn __near_start(len, best) (i64, i64) i64
  raw_store_u64(best, 0, len <= 2 ? 0 : (len <= 4 ? 1 : (len <= 8 ? 2 : 3)))
  raw_store_u64(best, 8, 0)
  0

fn __near_try(name, len, cand, clen, best) (i64, i64, i64, i64, i64) i64
  limit = raw_load_u64(best, 0) ## i64
  if limit == 0 || clen < 1 || clen > 63
    return 0
  # helpers of the standard library
  if clen > 1 && raw_load_u8(cand, 0) == 95 && raw_load_u8(cand, 1) == 95
    return 0
  d = __near_distance(name, len, cand, clen, limit) ## i64
  if d == 0 || d > limit
    return 0
  old = raw_load_u64(best, 8) ## i64
  if d == limit && old > 0
    order = __rt_sext32(memcmp(cand, best + 16, clen < old ? clen : old) ## i64) ## i64
    if order > 0 || (order == 0 && clen >= old)
      return 0
  raw_store_u64(best, 0, d)
  raw_store_u64(best, 8, clen)
  memcpy(best + 16, cand, clen)
  0

fn __near_result(best) (i64) i64
  len = raw_load_u64(best, 8) ## i64
  len == 0 ? 0 : w_rt_string_n(best + 16, len)

# A string or symbol against `best`. `at` is { u8[8] inline characters, u64 pointer }.
fn __near_try_value(name, len, cand, best) (i64, i64, i64, i64) i64
  at = stack_alloc(16) ## i64
  raw_store_u64(at, 0, 0)
  raw_store_u64(at, 8, 0)
  clen = __str_ptr_len_fast(cand, ((cand ## u64) >> 1) & 7, at, at + 8) ## i64
  __near_try(name, len, raw_load_u64(at, 8) ## i64, clen, best)

# The name in the Array `names` nearest to `name`, or nil.
fn w_near_match(name, names) (i64, i64) i64
  Tungsten.export!("w_near_match")
  if __wv_is_rope?(name)
    name = w_rope_flatten(name)
  if !__wv_is_stringy?(name) || !__wv_is_array?(names)
    return 0
  at = stack_alloc(16) ## i64
  raw_store_u64(at, 0, 0)
  raw_store_u64(at, 8, 0)
  len = __str_ptr_len_fast(name, ((name ## u64) >> 1) & 7, at, at + 8) ## i64
  best = stack_alloc(80) ## i64
  __near_start(len, best)
  n = WArrayMetaView.at(__wv_arr_ptr(names))$size ## i64
  i = 0 ## i64
  while i < n
    cand = w_array_get(names, __wv_box_int(i)) ## i64
    if __wv_is_rope?(cand)
      cand = w_rope_flatten(cand)
    if __wv_is_stringy?(cand)
      __near_try_value(raw_load_u64(at, 8) ## i64, len, cand, best)
    i += 1
  __near_result(best)

# Methods of the built-in types. A program that uses none of the methods written
# in core does not contain their classes, so the names are kept here as well.
fn __near_builtin_methods(recv) (i64) i64
  Tungsten.export!("w_builtin_method_names")
  if __wv_is_stringy?(recv)
    return wvalue_bits("bytes capitalize center chars chomp count delete downcase each_line empty? ends_with? include? index length lines ljust match? partition repeat replace reverse rindex rjust size slice split squeeze starts_with? strip to_f to_i to_s to_sym upcase")
  if __wv_is_array?(recv)
    return wvalue_bits("all? any? clear compact count delete_at drop each each_with_index empty? find first flatten include? index insert join last length map max min none? pop push reduce reject reverse select shift size slice sort sort_by sum take uniq unshift zip")
  if __wv_is_hash?(recv)
    return wvalue_bits("delete each empty? get has_key? keys merge! set size values")
  if __wv_is_int?(recv) || __wv_is_double?(recv)
    return wvalue_bits("abs ceil floor round sqrt times to_f to_i to_s")
  0

# The method of `recv` nearest to the symbol `sym`, or nil.
fn __near_method(recv, sym) (i64, i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  at = stack_alloc(16) ## i64
  raw_store_u64(at, 0, 0)
  raw_store_u64(at, 8, 0)
  len = __str_ptr_len_fast(sym, ((sym ## u64) >> 1) & 7, at, at + 8) ## i64
  name = raw_load_u64(at, 8) ## i64
  best = stack_alloc(80) ## i64
  __near_start(len, best)

  words = __near_builtin_methods(recv) ## i64
  if words != 0
    p = __alg_non_sso_data_ptr(words) ## i64
    while raw_load_u8(p, 0) != 0
      n = 0 ## i64
      while raw_load_u8(p, n) != 0 && raw_load_u8(p, n) != 32
        n += 1
      __near_try(name, len, p, n, best)
      p += n
      if raw_load_u8(p, 0) == 32
        p += 1

  is_static = __wv_is_class?(recv)
  kp = 0 ## i64
  if is_static
    __near_try_value(name, len, __wv_sso_sym3(110, 101, 119), best) # :new
    kp = recv & -16
  else
    cls = w_class_of(recv) ## i64
    if __wv_is_class?(cls)
      kp = cls & -16
  while kp != 0
    kv = WClassView.at(kp)
    table = (is_static ? kv$static_methods : kv$methods) ## i64
    cap = (is_static ? kv$static_method_capacity : kv$method_capacity) ## i64
    i = 0 ## i64
    while table != 0 && i < cap
      m = WMethodView.at(table + i * 40)$name ## i64
      if m != 0
        __near_try_value(name, len, m, best)
      i += 1
    kp = kv$superclass ## i64
  __near_result(best)
