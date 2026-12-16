# core/compress_sys — the system compression libraries behind Gzip, Brotli and Zstd.
#
# Gzip (core/gzip.w), Brotli (core/brotli.w) and Zstd (core/zstd.w) each have one
# entry point per direction.  Behind it sits a provider:
#
#   system   zlib (inflate, deflate, crc32, adler32), Apple's libcompression (Brotli
#            decode) and libzstd, loaded with dlopen the first time one is needed
#   native   the Tungsten inflater, deflater and Brotli decoder in core/gzip.w and
#            core/brotli.w (there is no native zstd)
#
# The provider is "system" whenever the library loads and "native" otherwise; a
# missing library is never an error.  TUNGSTEN_COMPRESS=native in the environment
# (or compress_use("native")) selects the Tungsten code even when the libraries are
# there; TUNGSTEN_COMPRESS=system is the default.  Both providers give the same
# results and the same errors; Gzip.compress output differs in its DEFLATE bytes
# (every inflater reads either).
#
# Libraries, in search order:
#   zlib            /usr/lib/libz.1.dylib, libz.1.dylib, libz.so.1, libz.so
#   libcompression  /usr/lib/libcompression.dylib (macOS only)
#   libzstd         $TUNGSTEN_ZSTD_DYLIB when set (and then nothing else), else a
#                   copy shipped with the program (lib/, res/lib/ or
#                   ../Resources/lib/ beside the executable, then res/lib/ in the
#                   working directory), then Homebrew and the loader's own path
#
#   compress_provider()      "system" or "native" (what deflate and Brotli use)
#   compress_use(name)       switch at run time; returns the provider now in use
#   compress_zlib?()         zlib loaded and selected
#   compress_brotli?()       libcompression loaded and selected
#   compress_zstd?()         libzstd loaded
#   compress_zstd_path()     where libzstd was loaded from, or ""
#
# Everything here is plumbing for the three codec files; the function table is one
# i64[] of C function addresses (0 for a missing one), filled once under a lock.

CSYS_LOCK = Mutex.new
CSYS_STATE = [nil, ""]

# Table slots (C signatures):
#    1  1: use the libraries that loaded, 0: native code
#    2  inflateInit2_(strm, windowBits, version, stream_size)
#    3  inflate(strm, flush)            4  inflateEnd(strm)
#    5  crc32(crc, buf, len)            6  adler32(adler, buf, len)
#    7  deflateInit2_(strm, level, method, windowBits, memLevel, strategy, version, stream_size)
#    8  deflate(strm, flush)            9  deflateEnd(strm)
#   10  deflateBound(strm, len)        11  the char* zlibVersion() returns
#   12  compression_stream_init(stream, operation, algorithm)
#   13  compression_stream_process(stream, flags)
#   14  compression_stream_destroy(stream)
#   15  ZSTD_createDStream()           16  ZSTD_freeDStream(ds)
#   17  ZSTD_DCtx_setParameter(ds, param, value)
#   18  ZSTD_decompressStream(ds, out, in)
#   19  ZSTD_isError(code)             20  ZSTD_getFrameContentSize(src, size)
#   21  ZSTD_compress(dst, cap, src, size, level)
#   22  ZSTD_compressBound(size)       23  ZSTD_maxCLevel()
#   24  ZSTD_findFrameCompressedSize(src, size)
#   25  1 when dlopen works at all: C's memcpy can then be called too

# Calls through a C function address.
-> csys_c0(f) (i64) i64
  ccall_nobox("__rt_call_fn0", f)

-> csys_c1(f, a) (i64 i64) i64
  ccall_nobox("__rt_call_fn1", f, a)

-> csys_c2(f, a, b) (i64 i64 i64) i64
  ccall_nobox("__rt_call_fn2", f, a, b)

-> csys_c3(f, a, b, c) (i64 i64 i64 i64) i64
  ccall_nobox("__rt_call_fn3", f, a, b, c)

-> csys_c4(f, a, b, c, d) (i64 i64 i64 i64 i64) i64
  ccall_nobox("__rt_call_fn4", f, a, b, c, d)

-> csys_c5(f, a, b, c, d, e) (i64 i64 i64 i64 i64 i64) i64
  ccall_nobox("__rt_call_fn5", f, a, b, c, d, e)

-> csys_c8(f, a, b, c, d, e, g, h, i) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ccall_nobox("__rt_call_fn8", f, a, b, c, d, e, g, h, i)

# The first of `paths` that dlopen accepts, as [handle, path], or [0, ""].
-> csys_open(paths)
  i = 0
  while i < paths.size
    h = nil
    begin
      h = ccall("w_dlopen", paths[i])
    rescue e
      h = nil
    return [h, paths[i]] if h != nil && h != 0
    i += 1
  [0, ""]

-> csys_sym(h, name)
  return 0 if h == nil || h == 0
  p = nil
  begin
    p = ccall("w_dlsym", h, name)
  rescue e
    p = nil
  p == nil ? 0 : p

# Where a libzstd shipped with the program would be.
-> csys_zstd_paths
  only = Env.get("TUNGSTEN_ZSTD_DYLIB", "")
  return [only] if only.size > 0
  out = []
  names = ["libzstd.1.dylib", "libzstd.so.1"]
  begin
    d = System.executable_dir
    if d != nil && d.size > 0
      k = 0
      while k < names.size
        ["/../Resources/lib/", "/../res/lib/", "/../../../res/lib/", "/../lib/", "/lib/", "/"].each -> (rel)
          p = d + rel + names[k]
          out.push(p) if File.exist?(p)
        k += 1
  rescue e
    nil
  k = 0
  while k < names.size
    p = "res/lib/" + names[k]
    out.push(p) if File.exist?(p)
    k += 1
  out.push("/opt/homebrew/lib/libzstd.1.dylib")
  out.push("/usr/local/lib/libzstd.1.dylib")
  out.push("libzstd.1.dylib")
  out.push("libzstd.dylib")
  out.push("libzstd.so.1")
  out.push("libzstd.so")
  out

-> csys_load
  t = i64[32]
  t[1] = Env.get("TUNGSTEN_COMPRESS", "") == "native" ? 0 : 1
  begin
    z = csys_open(["/usr/lib/libz.1.dylib", "libz.1.dylib", "libz.so.1", "libz.so"])[0]
    if z != 0
      t[2] = csys_sym(z, "inflateInit2_")
      t[3] = csys_sym(z, "inflate")
      t[4] = csys_sym(z, "inflateEnd")
      t[5] = csys_sym(z, "crc32")
      t[6] = csys_sym(z, "adler32")
      t[7] = csys_sym(z, "deflateInit2_")
      t[8] = csys_sym(z, "deflate")
      t[9] = csys_sym(z, "deflateEnd")
      t[10] = csys_sym(z, "deflateBound")
      t[11] = csys_sym(z, "zlibVersion")
      t[11] = csys_c0(t[11]) if t[11] != 0
      # all or nothing: a zlib without one of these is not used at all
      k = 2
      whole = true
      while k <= 11
        whole = false if t[k] == 0
        k += 1
      if !whole
        k = 2
        while k <= 11
          t[k] = 0
          k += 1
    c = csys_open(["/usr/lib/libcompression.dylib"])[0]
    if c != 0
      t[12] = csys_sym(c, "compression_stream_init")
      t[13] = csys_sym(c, "compression_stream_process")
      t[14] = csys_sym(c, "compression_stream_destroy")
      if t[12] == 0 || t[13] == 0 || t[14] == 0
        t[12] = 0
        t[13] = 0
        t[14] = 0
    zr = csys_open(csys_zstd_paths())
    zh = zr[0]
    t[25] = 1 if z != 0 || c != 0 || zh != 0
    if zh != 0
      t[15] = csys_sym(zh, "ZSTD_createDStream")
      t[16] = csys_sym(zh, "ZSTD_freeDStream")
      t[17] = csys_sym(zh, "ZSTD_DCtx_setParameter")
      t[18] = csys_sym(zh, "ZSTD_decompressStream")
      t[19] = csys_sym(zh, "ZSTD_isError")
      t[20] = csys_sym(zh, "ZSTD_getFrameContentSize")
      t[21] = csys_sym(zh, "ZSTD_compress")
      t[22] = csys_sym(zh, "ZSTD_compressBound")
      t[23] = csys_sym(zh, "ZSTD_maxCLevel")
      t[24] = csys_sym(zh, "ZSTD_findFrameCompressedSize")
      if t[15] == 0 || t[16] == 0 || t[18] == 0 || t[19] == 0
        t[15] = 0
      else
        CSYS_STATE[1] = zr[1]
  rescue e
    # an engine without dlopen (the tree-walking interpreter): native code only
    nil
  t

# The function table (loaded on first use).
-> csys_tab
  t = CSYS_STATE[0]
  return t if t != nil
  CSYS_LOCK.lock
  begin
    t = CSYS_STATE[0]
    if t == nil
      CSYS_STATE[0] = csys_load()
  ensure
    CSYS_LOCK.unlock
  CSYS_STATE[0]

-> compress_provider
  t = csys_tab() ## i64[]
  t[1] == 1 ? "system" : "native"

-> compress_use(name)
  raise ArgumentError, "compress_use expects \"system\" or \"native\"" if name != "system" && name != "native"
  t = csys_tab() ## i64[]
  t[1] = name == "system" ? 1 : 0
  compress_provider()

-> compress_zlib?
  t = csys_tab() ## i64[]
  t[1] == 1 && t[2] != 0

-> compress_brotli?
  t = csys_tab() ## i64[]
  t[1] == 1 && t[12] != 0

-> compress_zstd?
  t = csys_tab() ## i64[]
  t[15] != 0

-> compress_zstd_path
  csys_tab()
  CSYS_STATE[1]

# A C int returned in a 64-bit register (the upper half is not defined).
-> csys_i32(v) (i64) i64
  ((v & 0xFFFFFFFF) ^ 0x80000000) - 0x80000000

# The C string at `p` (at most 80 bytes), or "" for a null pointer.
-> csys_cstr(p)
  return "" if p == 0
  n = 0 ## i64
  while n < 80 && raw_load_u8(p, n) != 0
    n += 1
  b = u8[n]
  i = 0 ## i64
  while i < n
    b[i] = raw_load_u8(p, i)
    i += 1
  ccall("w_string_from_byte_array", b)

# ---- byte buffers shared by the codecs ----

# The runtime never frees a typed array that has been stored or passed on: the
# codecs release every one they make.  (An engine without an explicit free
# leaves them to the process.)
#
# With the collector on (GC.enable) a fresh array carries a flag in its header
# and belongs to the collector; releasing one does a single thing, in
# w_gc_try_pop_nursery_array: it parks the newest array's block for the next
# boxed array of that many 8-byte slots.  The block of a u8[] or i32[] is
# smaller than that (a released u8[16] followed by a 16-element array literal
# overruns the heap), so a fresh array with narrower elements is left to the
# collector.  Everything else is freed as before.
-> csys_release(arr)
  begin
    return nil if arr.is_a?(Array) && arr.ebits < 64 && csys_fresh?(wvalue_bits(arr) ## i64) == 1
    ccall("w_value_free_w", arr)
  rescue e
    nil
  nil

# 1 when the value with these bits is an array the collector holds as fresh:
# the test w_value_free itself makes (array tag, bit 0 of header byte 3).
-> csys_fresh?(bits) (i64) i64
  if ((bits >> 48) & 0xFFFF) != 0xFFF4
    return 0
  raw_load_u8(bits & 0x0000FFFFFFFFFFF0, 3) & 1

# Copy n bytes src[soff ...] to dst[doff ...] (ranges must not overlap).
-> csys_copy(dst, doff, src, soff, n) (u8[] i64 u8[] i64 i64) i64
  if n >= 256
    t = csys_tab() ## i64[]
    if t[25] == 1
      ccall_nobox("memcpy", ccall_nobox("w_u8_live_data_ptr", dst) + doff, ccall_nobox("w_u8_live_data_ptr", src) + soff, n)
      return n
  i = 0 ## i64
  while i + 8 <= n
    array_store_u64(dst, doff + i, array_load_u64(src, soff + i))
    i += 8
  while i < n
    dst[doff + i] = src[soff + i]
    i += 1
  n

# A fresh array holding buf[0, used); `buf` is released (returned as is when
# it is already exact).
-> csys_exact(buf, used) (u8[] i64) u8[]
  if used == buf.size
    return buf
  part = u8[used]
  csys_copy(part, 0, buf, 0, used)
  csys_release(buf)
  part

# A copy of `buf` with room for used + want bytes, or `limit` bytes when that
# is less (the old array is released; returned as is when it cannot grow).
-> csys_grow(buf, used, want, limit) (u8[] i64 i64 i64) u8[]
  cap = buf.size * 2 ## i64
  if cap < used + want
    cap = used + want
  if cap > limit
    cap = limit
  if cap <= buf.size
    return buf
  bigger = u8[cap]
  csys_copy(bigger, 0, buf, 0, used)
  csys_release(buf)
  bigger

# How much more room to ask for when `used` output bytes came from `consumed`
# of `total` input bytes: what the rest would take at the ratio so far (and a
# sixteenth more), at least 64 KiB and at most three times what there is plus
# 1 MiB.  A growth or two then reaches the end instead of a chain of
# doublings, each a copy into fresh pages; the upper bound keeps the ratio of
# an early stretch of the stream from reserving far more than it will fill (a
# large block that the allocator hands back is zeroed again, page by page).
-> csys_more(used, consumed, total) (i64 i64 i64) i64
  want = 65536 ## i64
  if consumed > 0 && consumed < total
    est = (used / consumed + 1) * (total - consumed) ## i64
    est += (est >> 4) + 4096
    top = 3 * used + 1048576 ## i64
    if est > top
      est = top
    if est > want
      want = est
  want

# max_out as an i64 limit (at most the u8[] size, 2 GiB - 1).
-> csys_limit(max_out, who)
  if !max_out.is_a?(Integer) || max_out < 0
    raise ArgumentError, "[who] max_out must be a non-negative Integer"
  max_out > 2147483647 ? 2147483647 : max_out

# Decode a bounded prefix of a still-arriving entity using the same providers
# as Gzip, Brotli and Zstd. A prefix is for inspection only. The complete decoder
# still owns framing, checksum verification and error reporting.
-> csys_decode_prefix(data, encoding, limit)
  return "" if data.size == 0 || limit <= 0 || limit > 1048576
  br = encoding == "br"
  gz = encoding == "gzip" || encoding == "x-gzip"
  zstd = encoding == "zstd"
  return "" if !(br || gz || zstd || encoding == "deflate")
  if zstd
    return "" if !compress_zstd?()
  else
    return "" if br ? !compress_brotli?() : !compress_zlib?()
  src = ccall("w_string_bytes_view", data) ## u8[]
  out = u8[limit]
  used = zstd ? csys_zstd_prefix(src, out) : csys_read_prefix(src, out, br ? 0 : (gz ? 31 : 15))
  csys_release(src)
  if used <= 0
    csys_release(out)
    return ""
  out = csys_exact(out, used)
  text = ccall("w_string_from_byte_array", out)
  csys_release(out)
  text

-> csys_read_prefix(src, out, bits) (u8[] u8[] i64) i64
  tab = csys_tab() ## i64[]
  st = i64[14]
  p = ccall_nobox("w_array_data_ptr", st) ## i64
  n = 0 ## i64
  if bits == 0
    if csys_i32(csys_c3(tab[12], p, 1, 0xB02)) == 0
      st[0] = ccall_nobox("w_u8_live_data_ptr", out)
      st[1] = out.size
      st[2] = ccall_nobox("w_u8_live_data_ptr", src)
      st[3] = src.size
      status = csys_i32(csys_c2(tab[13], p, 0)) ## i64
      if status == 0 || status == 1
        n = out.size - st[1]
      csys_c1(tab[14], p)
  else
    if csys_i32(csys_c4(tab[2], p, bits, tab[11], 112)) == 0
      st[0] = ccall_nobox("w_u8_live_data_ptr", src)
      st[1] = src.size
      st[3] = ccall_nobox("w_u8_live_data_ptr", out)
      st[4] = out.size
      z = csys_i32(csys_c2(tab[3], p, 0)) ## i64
      if z == 0 || z == 1
        n = out.size - (st[4] & 0xFFFFFFFF)
      csys_c1(tab[4], p)
  csys_release(st)
  n

# ZSTD_decompressStream can emit complete blocks while the response is
# still arriving. Cap the window at 8 MiB as in the HTTP body decoder,
# even if the frame advertises a much larger size. Never wait for input.
-> csys_zstd_prefix(src, out) (u8[] u8[]) i64
  tab = csys_tab() ## i64[]
  if tab[17] == 0
    return 0
  ds = csys_c0(tab[15]) ## i64
  if ds == 0
    return 0
  ib = i64[3]
  ob = i64[3]
  ibp = ccall_nobox("w_array_data_ptr", ib) ## i64
  obp = ccall_nobox("w_array_data_ptr", ob) ## i64
  ib[0] = ccall_nobox("w_u8_live_data_ptr", src)
  ib[1] = src.size
  ib[2] = 0
  ret = csys_c3(tab[17], ds, 100, 23) ## i64
  used = 0 ## i64
  if (csys_c1(tab[19], ret) & 0xFFFFFFFF) == 0
    while used < out.size
      ob[0] = ccall_nobox("w_u8_live_data_ptr", out) + used
      ob[1] = out.size - used
      ob[2] = 0
      before = ib[2] ## i64
      ret = csys_c3(tab[18], ds, obp, ibp)
      if (csys_c1(tab[19], ret) & 0xFFFFFFFF) != 0
        used = 0
        break
      made = ob[2] ## i64
      used += made
      if ib[2] >= src.size || (before == ib[2] && made == 0)
        break
  csys_c1(tab[16], ds)
  csys_release(ib)
  csys_release(ob)
  used
