# The zstd-compressed static string slab and the zstd codec, through a libzstd
# loaded at run time. Replaces runtime/slab_zstd.c and runtime/slab_zstd_stub.c.
# Its table lives in the HTTP state block of ./net_tls_zstd (`__http_state_get`).

# ---- Dynamic libzstd Compressed String Slab & Zstd Runtime ----
# Stored at `@__w_rt_http_state + 40`? Let's allocate a dedicated 96B block at `__http_state_get() + 40` slot!

fn __zstd_table() i64
  hst = __http_state_get()
  p = raw_atomic_load_u64(hst + 40) ## i64
  if p != 0
    return p
  tb = calloc(1, 96) ## i64
  h = __zstd_dlopen_plat()
  if h != 0
    f_dec = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_decompress"))) ## i64
    f_comp = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_compress"))) ## i64
    f_bnd = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_compressBound"))) ## i64
    f_err = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_isError"))) ## i64
    f_max = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_maxCLevel"))) ## i64
    f_cds = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_createDStream"))) ## i64
    f_fds = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_freeDStream"))) ## i64
    f_setp = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_DCtx_setParameter"))) ## i64
    f_dstr = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_decompressStream"))) ## i64
    if f_dec != 0 && f_comp != 0 && f_bnd != 0 && f_err != 0
      ptr_store_u64(tb, 0, 1 ## u64)
      ptr_store_u64(tb, 8, f_dec ## u64)
      ptr_store_u64(tb, 16, f_comp ## u64)
      ptr_store_u64(tb, 24, f_bnd ## u64)
      ptr_store_u64(tb, 32, f_err ## u64)
      ptr_store_u64(tb, 40, f_max ## u64)
      ptr_store_u64(tb, 48, f_cds ## u64)
      ptr_store_u64(tb, 56, f_fds ## u64)
      ptr_store_u64(tb, 64, f_setp ## u64)
      ptr_store_u64(tb, 72, f_dstr ## u64)
  if raw_atomic_cas_u64(hst + 40, 0 ## u64, tb ## u64) != 0
    return tb
  free(tb)
  raw_atomic_load_u64(hst + 40) ## i64

fn w_slab_init_static_zstd(data, compressed_bytes_raw, total_slots_raw) (i64, i64, i64) i64
  Tungsten.export!("w_slab_init_static_zstd", "void(ptr,i32,i32)")
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  if slab$base != 0
    return 0
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0
    w_raise_cstr_msg("RuntimeError: string slab: zstd runtime unavailable")
  compressed_bytes = __net_zext32(compressed_bytes_raw)
  total_slots = __net_zext32(total_slots_raw)
  data_size = total_slots << 5
  base = __slab_mmap_anon_none(536_870_912)
  pg = sysconf(__sched_sc_pagesize(0) ## i32)
  if pg <= 0
    pg = 4096
  needed = (data_size + pg - 1) & (0 - pg)
  mprotect(base, needed, 3)
  out_sz = ccall_nobox("__rt_call_fn4", ptr_load_u64(zt, 8) ## i64, base, data_size, data, compressed_bytes)
  if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, out_sz) & 0xFFFF_FFFF) != 0 || out_sz != data_size
    w_raise_cstr_msg("RuntimeError: string slab: zstd decompress failed")
  __slab_ensure_hashes(__rt_state())
  slab$base = base ## u64
  slab$next_slot = total_slots ## u32
  slab$page_hwm = needed ## u32
  slab$frozen = 0
  slab$static_slots = total_slots ## u32
  slab$is_static_ro = 0
  slab$intern_built = 0
  pthread_mutex_init(slab_addr + 16, 0)
  w_slab_rebuild_intern()
  0

fn __zstd_hex_nibble(ch) (i64) i64
  if ch >= 48 && ch <= 57
    return ch - 48
  if ch >= 97 && ch <= 102
    return 10 + (ch - 97)
  if ch >= 65 && ch <= 70
    return 10 + (ch - 65)
  -1

fn w_zstd_compress_llvm_escaped(escaped_val) (i64) i64
  Tungsten.export!("w_zstd_compress_llvm_escaped")
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0
    return 0
  sc = stack_alloc(32)
  s = __wv_is_rope?(escaped_val) ? w_rope_flatten(escaped_val) : escaped_val
  w_str_data(s, sc, sc + 8, sc + 16)
  escaped = ptr_load_u64(sc, 8) ## i64
  escaped_len = ptr_load_u64(sc, 16) ## i64
  raw = malloc(escaped_len == 0 ? 1 : escaped_len) ## i64
  raw_len = 0 ## i64
  i = 0 ## i64
  while i < escaped_len
    c = raw_load_u8(escaped, i) ## i64
    if c == 92 && i + 2 < escaped_len
      hi = __zstd_hex_nibble(raw_load_u8(escaped, i + 1) ## i64)
      lo = __zstd_hex_nibble(raw_load_u8(escaped, i + 2) ## i64)
      raw_store_u8(raw, raw_len, ((hi << 4) | lo) ## u8)
      raw_len += 1
      i += 3
    else
      raw_store_u8(raw, raw_len, c ## u8)
      raw_len += 1
      i += 1
  cap = ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 24) ## i64, raw_len)
  comp = malloc(cap == 0 ? 1 : cap) ## i64
  clen = ccall_nobox("__rt_call_fn5", ptr_load_u64(zt, 16) ## i64, comp, cap, raw, raw_len, 3 ## i64)
  free(raw)
  if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, clen) & 0xFFFF_FFFF) != 0
    free(comp)
    return 0
  esc_out_len = clen * 3
  esc_out = malloc(esc_out_len + 1) ## i64
  k = 0 ## i64
  out_i = 0 ## i64
  while k < clen
    b = raw_load_u8(comp, k) ## i64
    nhi = (b >> 4) & 15
    nlo = b & 15
    raw_store_u8(esc_out, out_i, 92)
    raw_store_u8(esc_out, out_i + 1, (nhi < 10 ? (48 + nhi) : (87 + nhi)) ## u8)
    raw_store_u8(esc_out, out_i + 2, (nlo < 10 ? (48 + nlo) : (87 + nlo)) ## u8)
    out_i += 3
    k += 1
  raw_store_u8(esc_out, out_i, 0)
  free(comp)
  res = w_array_new_empty()
  w_array_push(res, w_rt_string_take(esc_out, out_i))
  w_array_push(res, w_int(clen))
  res

fn w_zstd_compress(data_val, level_val) (i64, i64) i64
  Tungsten.export!("w_zstd_compress")
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0
    return 0
  sc = stack_alloc(32)
  src = 0 ## i64
  src_len = 0 ## i64
  if __wv_is_array?(data_val) && WArrayMetaView.at(__wv_arr_ptr(data_val))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data_val))
    src = (am$slots ## i64) + (am$start ## i64)
    src_len = am$size ## i64
  else
    s = __wv_is_rope?(data_val) ? w_rope_flatten(data_val) : data_val
    w_str_data(s, sc, sc + 8, sc + 16)
    src = ptr_load_u64(sc, 8) ## i64
    src_len = ptr_load_u64(sc, 16) ## i64
  level = __wv_as_int(level_val)
  if level < 1
    level = 1
  max_lvl = ptr_load_u64(zt, 40) != 0 ? __net_sext32(ccall_nobox("__rt_call_fn0", ptr_load_u64(zt, 40) ## i64)) : 22
  if level > max_lvl
    level = max_lvl
  cap = ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 24) ## i64, src_len)
  out = malloc(cap == 0 ? 1 : cap) ## i64
  if out == 0
    return 0
  n = ccall_nobox("__rt_call_fn5", ptr_load_u64(zt, 16) ## i64, out, cap, src, src_len, level)
  if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, n) & 0xFFFF_FFFF) != 0
    free(out)
    return 0
  res = w_bytes_from_data(out, n)
  free(out)
  res

fn w_zstd_decompress(data_val) (i64) i64
  Tungsten.export!("w_zstd_decompress")
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0 || ptr_load_u64(zt, 48) == 0 || ptr_load_u64(zt, 72) == 0
    return 0
  sc = stack_alloc(32)
  src = 0 ## i64
  src_len = 0 ## i64
  if __wv_is_array?(data_val) && WArrayMetaView.at(__wv_arr_ptr(data_val))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data_val))
    src = (am$slots ## i64) + (am$start ## i64)
    src_len = am$size ## i64
  else
    s = __wv_is_rope?(data_val) ? w_rope_flatten(data_val) : data_val
    w_str_data(s, sc, sc + 8, sc + 16)
    src = ptr_load_u64(sc, 8) ## i64
    src_len = ptr_load_u64(sc, 16) ## i64
  ds = ccall_nobox("__rt_call_fn0", ptr_load_u64(zt, 48) ## i64)
  if ds == 0
    return 0
  if ptr_load_u64(zt, 64) != 0
    ccall_nobox("__rt_call_fn3", ptr_load_u64(zt, 64) ## i64, ds, 100 ## i64, 27 ## i64)
  cap = (src_len << 2) + 65536
  out = malloc(cap) ## i64
  if out == 0
    ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
    return 0
  used = 0 ## i64
  in_buf = stack_alloc(24)
  ob_buf = stack_alloc(24)
  ptr_store_u64(in_buf, 0, src ## u64)
  ptr_store_u64(in_buf, 8, src_len ## u64)
  ptr_store_u64(in_buf, 16, 0 ## u64)
  ret = 1 ## i64
  while (ptr_load_u64(in_buf, 16) ## i64) < src_len || ret != 0
    if cap - used < 65536
      ncap = cap << 1
      nout = realloc(out, ncap) ## i64
      if nout == 0
        free(out)
        ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
        return 0
      out = nout
      cap = ncap
    ptr_store_u64(ob_buf, 0, (out + used) ## u64)
    ptr_store_u64(ob_buf, 8, (cap - used) ## u64)
    ptr_store_u64(ob_buf, 16, 0 ## u64)
    before = ptr_load_u64(in_buf, 16) ## i64
    ret = ccall_nobox("__rt_call_fn3", ptr_load_u64(zt, 72) ## i64, ds, ob_buf, in_buf)
    if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, ret) & 0xFFFF_FFFF) != 0
      free(out)
      ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
      return 0
    ob_pos = ptr_load_u64(ob_buf, 16) ## i64
    in_pos = ptr_load_u64(in_buf, 16) ## i64
    used += ob_pos
    if ob_pos == 0 && in_pos == before && ret != 0 && in_pos >= src_len
      free(out)
      ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
      return 0
    if in_pos >= src_len && ret == 0
      break
  ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
  # (a ByteArray holds at most 2 GiB - 1: w_bytes_from_data raises above that and `out` would leak.
  # Zstd.decompress in core/zstd.w is the bounded entry point; this one has no output limit.)
  if used > 2147483647
    free(out)
    return 0
  res = w_bytes_from_data(out, used)
  free(out)
  res
