use core/compress_sys

# Zstd — Zstandard (RFC 8878) through libzstd.
#
#   Zstd.decompress(data, max_out = 2 GiB - 1, window_log = 27)
#       String or ByteArray of compressed bytes -> u8[] (ByteArray), or nil
#   Zstd.compress(data, level = 3)
#       String or ByteArray -> u8[] (one frame, content size recorded), or nil
#   Zstd.available?        whether libzstd could be loaded
#   Zstd.library_path      where it was loaded from ("" when it was not)
#
# decompress takes a whole stream (one or more frames, skippable frames, with or
# without a content size) and answers the decoded bytes.  It answers nil when
# the input is not valid zstd (truncated, damaged, bytes after the last frame,
# a frame that needs a dictionary), when the result would be larger than
# max_out bytes, when a frame needs a window above 2^window_log bytes, or when
# libzstd is not available.  Nothing is kept when it answers nil.  Pass the
# real bound as max_out for data from elsewhere: a few hundred kilobytes can
# expand to many gigabytes.  window_log bounds the decoder's memory: 27
# (128 MiB) is libzstd's own default limit, 23 (8 MiB) is what RFC 9659 allows
# for Content-Encoding: zstd.
#
# compress levels run 1 (fastest) to 22 (smallest); nil without libzstd.
#
# libzstd is looked for beside the program first (lib/, res/lib/ or
# ../Resources/lib/ next to the executable, then res/lib/ in the working
# directory), then in Homebrew and on the loader's path; TUNGSTEN_ZSTD_DYLIB
# names one file to use instead (see core/compress_sys.w).  There is no
# Tungsten implementation of zstd.
+ Zstd
  -> .available?
    compress_zstd?()

  -> .library_path
    compress_zstd_path()

  -> .decompress(data, max_out = 2147483647, window_log = 27)
    limit = csys_limit(max_out, "Zstd.decompress") ## i64
    if !compress_zstd?()
      return Zstd.__runtime_decompress(data, limit)
    src = Zstd.__bytes(data) ## u8[]
    stat = i64[1]
    out = Zstd.__decode(src, limit, window_log, stat)
    ok = stat[0] == 0
    csys_release(stat)
    csys_release(src) if data.is_a?(String)
    return out if ok
    csys_release(out)
    nil

  -> .compress(data, level = 3)
    if !compress_zstd?()
      begin
        return ccall("w_zstd_compress", data, level)
      rescue e
        return nil
    src = Zstd.__bytes(data) ## u8[]
    stat = i64[1]
    out = Zstd.__encode(src, level, stat)
    ok = stat[0] == 0
    csys_release(stat)
    csys_release(src) if data.is_a?(String)
    return out if ok
    csys_release(out)
    nil

  -> .__bytes(data)
    if data.is_a?(String)
      return ccall("w_string_bytes_view", data) ## u8[]
    if data.is_a?(Array) && data.ebits == 8
      return data
    raise ArgumentError, "Zstd expects a String or a ByteArray"

  # An engine that cannot dlopen (the tree-walking interpreter) still has the
  # runtime's own binding; the limit is applied to its result.
  -> .__runtime_decompress(data, limit)
    out = nil
    begin
      out = ccall("w_zstd_decompress", data)
    rescue e
      out = nil
    return nil if out == nil
    if out.size > limit
      csys_release(out)
      return nil
    out

  # ZSTD_decompressStream over the whole input.  The first frame's content
  # size, when the header records one, sizes the buffer so that libzstd decodes
  # straight into it; otherwise the buffer doubles, never past `limit`.
  # stat[0] is left at 1 when there is no result (an empty array is returned).
  -> .__decode(src, limit, window_log, stat) (u8[] i64 i64 i64[]) u8[]
    tab = csys_tab() ## i64[]
    n = src.size ## i64
    stat[0] = 1
    if n == 0
      return u8[0]
    sp = ccall_nobox("w_u8_live_data_ptr", src) ## i64
    cap = (n << 2) + 65536 ## i64
    if tab[20] != 0
      known = csys_c2(tab[20], sp, n) ## i64
      # (-1: not recorded, -2: not a frame header; a skippable frame reports 0)
      if known > limit
        return u8[0]
      if known > 0
        cap = known
        # (the size is the frame's claim: beyond 16 MiB it is believed only as far
        # as the input could plausibly expand, and the buffer grows from there)
        if cap > 16777216 + n * 64
          cap = 16777216 + n * 64
    if cap > limit
      cap = limit
    if cap < 64
      cap = 64
    ds = csys_c0(tab[15]) ## i64
    if ds == 0
      return u8[0]
    if tab[17] != 0
      wl = window_log ## i64
      if wl < 10
        wl = 10
      if wl > 31
        wl = 31
      csys_c3(tab[17], ds, 100, wl)
    out = u8[cap]
    room_cap = cap ## i64
    if room_cap > limit
      room_cap = limit
    probe = u8[16]
    ib = i64[3]
    ob = i64[3]
    ibp = ccall_nobox("w_array_data_ptr", ib) ## i64
    obp = ccall_nobox("w_array_data_ptr", ob) ## i64
    ib[0] = sp
    ib[1] = n
    used = 0 ## i64
    ret = 1 ## i64
    # 0 running, 1 done, 2 bad or truncated input, 3 above the limit
    code = 0 ## i64
    while code == 0
      room = room_cap - used ## i64
      if room == 0 && room_cap < limit
        out = csys_grow(out, used, csys_more(used, ib[2], n), limit)
        room_cap = out.size
        room = room_cap - used
      at_limit = 0 ## i64
      if room == 0
        # at the limit: only the end of the stream may follow
        at_limit = 1
        ob[0] = ccall_nobox("w_u8_live_data_ptr", probe)
        ob[1] = 16
        room = 16
      else
        ob[0] = ccall_nobox("w_u8_live_data_ptr", out) + used
        ob[1] = room
      ob[2] = 0
      before = ib[2] ## i64
      ret = csys_c3(tab[18], ds, obp, ibp)
      if (csys_c1(tab[19], ret) & 0xFFFFFFFF) != 0
        code = 2
      else
        made = ob[2] ## i64
        if at_limit == 1
          if made > 0
            code = 3
        else
          used += made
        if code == 0
          if ib[2] >= n && ret == 0
            code = 1
          elsif ib[2] >= n && made < room
            # all input read, room to spare, and the frame is not finished
            code = 2
          elsif made == 0 && ib[2] == before && ret != 0
            code = 2
    csys_c1(tab[16], ds)
    csys_release(ib)
    csys_release(ob)
    csys_release(probe)
    if code != 1
      return out
    stat[0] = 0
    csys_exact(out, used)

  -> .__encode(src, level_in, stat) (u8[] i64 i64[]) u8[]
    tab = csys_tab() ## i64[]
    stat[0] = 1
    if tab[21] == 0 || tab[22] == 0
      return u8[0]
    n = src.size ## i64
    level = level_in ## i64
    if level < 1
      level = 1
    top = 22 ## i64
    if tab[23] != 0
      top = csys_i32(csys_c0(tab[23]))
    if level > top
      level = top
    bound = csys_c1(tab[22], n) ## i64
    if bound <= 0 || bound > 2147483647
      return u8[0]
    out = u8[bound]
    got = csys_c5(tab[21], ccall_nobox("w_u8_live_data_ptr", out), bound, ccall_nobox("w_u8_live_data_ptr", src), n, level) ## i64
    if (csys_c1(tab[19], got) & 0xFFFFFFFF) != 0
      return out
    stat[0] = 0
    csys_exact(out, got)
