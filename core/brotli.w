# blade/brotli — a Brotli (RFC 7932) decoder.
#
#   Brotli.decompress(data, max_out = 2 GiB - 1)
#
# takes a String or u8[] and returns the decoded bytes as u8[].  It raises
# BrotliError for input that is not one complete Brotli stream: damaged or
# truncated data, bytes after the end of the stream, a large-window stream
# (not allowed on the web), or a stream whose output would be larger than
# max_out bytes.  Nothing is kept when it raises.  Pass the real bound as
# max_out for data from elsewhere: a few kilobytes can expand to gigabytes.
# Used for Content-Encoding: br, WOFF2 fonts and TLS certificate compression.
#
# Two providers (core/compress_sys.w): Apple's libcompression when it loads,
# otherwise the decoder written here in Tungsten; TUNGSTEN_COMPRESS=native
# selects the Tungsten one.  Both accept and reject the same streams.
#
# The native decoder.  The bit reader works on the u8[] with the bit position
# in st[0] (st[1] is set once a read goes past the end of the input, st[2] is
# the address of the data).  Prefix codes are canonical Huffman codes stored
# as counts per length (cnt, 16 per tree) and symbols sorted by (length,
# value) (sym, `alpha` per tree), with a 10-bit root lookup table per tree;
# longer codes are finished one bit at a time the way zlib's puff does.
#
# Memory.  The runtime never frees a typed array that has been stored or
# passed on, so every array a call makes lives in a slot of `pool` and is
# released when the call returns or raises.  A slot's array is kept from one
# meta-block to the next and replaced only by a larger one, so a call makes a
# few dozen arrays however many meta-blocks it decodes.  The output buffer
# lives in `ob[0]` (replaced when it grows) and is released when the call
# fails.
#
# pool slots: 0 st, 1 lens, 2 cll, 3 ccnt, 4 csym, 5 offs, 6 ssym (the scratch
# of br_read_code), 7 ds, 8 bs, 9-11 block-type codes, 12-14 their symbols,
# 15-17 block-count codes, 18-20 their symbols, 21 context modes, 22-23 the
# literal and distance context maps, 24-26 context-map code and
# move-to-front scratch, 27-29 literal codes (cnt, sym, tab), 30-32 command
# codes, 33-35 distance codes, 36 ms.

use core/brotli_dict
use core/compress_sys

BR_LOCK = Mutex.new
# dictionary bytes, its String, context lut, command constants, dictionary
# layout, transforms, affix bytes, affix offsets
BR_STATE = [nil, nil, nil, nil, nil, nil, nil, nil]

BR_NDBITS = [0, 0, 0, 0, 10, 10, 11, 11, 10, 10, 10, 10, 10, 9, 9, 8, 7, 7, 8, 7, 7, 6, 6, 5, 5]
BR_INS_BASE = [0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114, 6210, 22594]
BR_INS_EXTRA = [0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24]
BR_COPY_BASE = [2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094, 2118]
BR_COPY_EXTRA = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24]
BR_BLEN_BASE = [1, 5, 9, 13, 17, 25, 33, 41, 49, 65, 81, 97, 113, 145, 177, 209, 241, 305, 369, 497, 753, 1265, 2289, 4337, 8433, 16625]
BR_BLEN_EXTRA = [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 7, 8, 9, 10, 11, 12, 13, 24]
# cell (command >> 6) -> insert code offset, copy code offset
BR_CELL_INS = [0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16]
BR_CELL_COPY = [0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16]
BR_CL_ORDER = [1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15]
BR_CL_PLEN = [2, 2, 2, 3, 2, 2, 2, 4, 2, 2, 2, 3, 2, 2, 2, 4]
BR_CL_PVAL = [0, 4, 3, 2, 0, 4, 3, 1, 0, 4, 3, 2, 0, 4, 3, 5]

+ BrotliError < StandardError

-> br_fail(msg)
  raise BrotliError, "brotli: " + msg

-> br_too_large(limit)
  if limit >= 2147483647
    br_fail("output larger than 2 GiB")
  br_fail("output larger than the limit of " + limit.to_s + " bytes")

# The static tables, built once: BR_STATE is filled under BR_LOCK and only
# read afterwards.
-> br_init
  return nil if BR_STATE[7] != nil
  BR_LOCK.lock
  begin
    if BR_STATE[7] == nil
      d = Base64.decode(BROTLI_DICT_B64)
      BR_STATE[1] = d
      if d.is_a?(String)
        BR_STATE[0] = ccall("w_string_bytes_view", d) ## u8[]
      else
        BR_STATE[0] = d
      raise BrotliError, "brotli: the static dictionary is damaged" if BR_STATE[0].size != 122784
      lut = i64[2048]
      k = 0
      while k < 2048
        lut[k] = BROTLI_CONTEXT_LUT[k]
        k += 1
      BR_STATE[2] = lut
      # BR_CELL_INS (0), BR_CELL_COPY (11), BR_INS_BASE (22), BR_INS_EXTRA (46), BR_COPY_BASE (70),
      # BR_COPY_EXTRA (94) and the short distance deltas (118) as one i64[] for typed code.
      a = i64[134]
      k = 0
      while k < 24
        if k < 11
          a[k] = BR_CELL_INS[k]
          a[11 + k] = BR_CELL_COPY[k]
        a[22 + k] = BR_INS_BASE[k]
        a[46 + k] = BR_INS_EXTRA[k]
        a[70 + k] = BR_COPY_BASE[k]
        a[94 + k] = BR_COPY_EXTRA[k]
        k += 1
      dl = [0, 0, 0, 0, -1, 1, -2, 2, -3, 3, -1, 1, -2, 2, -3, 3]
      k = 0
      while k < 16
        a[118 + k] = dl[k]
        k += 1
      BR_STATE[3] = a
      # dictionary layout: kd[len] is where the words of that length start,
      # kd[32 + len] how many index bits they take (lengths 4..24)
      kd = i64[64]
      off = 0
      l = 4
      while l <= 24
        kd[l] = off
        kd[32 + l] = BR_NDBITS[l]
        off += l * (1 << BR_NDBITS[l])
        l += 1
      BR_STATE[4] = kd
      xf = i64[363]
      k = 0
      while k < 363
        xf[k] = BROTLI_TRANSFORMS[k]
        k += 1
      BR_STATE[5] = xf
      # affixes flattened: bytes of affix i are afx[aof[i] ... aof[i + 1])
      total = 0
      k = 0
      while k < BROTLI_AFFIXES.size
        total += BROTLI_AFFIXES[k].size
        k += 1
      afx = u8[total + 1]
      aof = i64[BROTLI_AFFIXES.size + 1]
      o = 0
      k = 0
      while k < BROTLI_AFFIXES.size
        aof[k] = o
        w = BROTLI_AFFIXES[k]
        j = 0
        while j < w.size
          afx[o] = w[j]
          o += 1
          j += 1
        k += 1
      aof[BROTLI_AFFIXES.size] = o
      BR_STATE[6] = afx
      BR_STATE[7] = aof
  ensure
    BR_LOCK.unlock
  nil

# The array in `slot` of the pool with room for n words.  It is new and zeroed
# the first time and whenever it has to grow; otherwise it holds what the last
# meta-block left, and the caller sets what it reads.
-> br_slot(pool, slot, n)
  a = pool[slot]
  return a if a != nil && a.size >= n
  csys_release(a) if a != nil
  a = i64[n + (n >> 2) + 8]
  pool[slot] = a
  a

-> br_zero(a, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n
    a[i] = 0
    i += 1
  0

# Fast unaligned 64-bit load/store for the bit reader and bulk match copy (1 ARM64 ldr/str).
fn br_load64(ptr, off) (i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %ptr to ptr
    %p = getelementptr i8, ptr %base, i64 %off
    %v = load i64, ptr %p, align 1
    ret i64 %v
  IR

fn br_store64(ptr, off, val) (i64 i64 i64) i64
  ll <<~IR
    %base = inttoptr i64 %ptr to ptr
    %p = getelementptr i8, ptr %base, i64 %off
    store i64 %val, ptr %p, align 1
    ret i64 0
  IR

# n bits, least significant first (single 64-bit load on the 99.9% interior path).
# Past the end of the input the bits read as zero and st[1] is set.
-> br_bits(src, st, n) (u8[] i64[] i64) i64
  return 0 if n == 0
  pos = st[0] ## i64
  size = src.size ## i64
  by = pos >> 3 ## i64
  v = 0 ## i64
  if by + 8 <= size
    v = (br_load64(st[2], by) >> (pos & 7)) & ((1 << n) - 1)
    pos += n
  else
    i = 0 ## i64
    while i < n
      b2 = pos >> 3 ## i64
      bit = 0 ## i64
      if b2 < size
        bit = (src[b2] >> (pos & 7)) & 1
      v = v | (bit << i)
      pos += 1
      i += 1
  st[0] = pos
  if pos > size * 8
    st[1] = 1
  v

# Build the canonical code for lens[0...alpha] into tree t of (cnt, sym).
# `offs` is 16 scratch words.
-> br_build(lens, alpha, cnt, sym, t, offs) (i64[] i64 i64[] i64[] i64 i64[]) i64
  cb = t * 16 ## i64
  sb = t * alpha ## i64
  k = 0 ## i64
  while k < 16
    cnt[cb + k] = 0
    k += 1
  used = 0 ## i64
  last = 0 ## i64
  k = 0
  while k < alpha
    l = lens[k] ## i64
    if l > 0
      cnt[cb + l] = cnt[cb + l] + 1
      used += 1
      last = k
    k += 1
  if used == 1
    cnt[cb] = 1
    sym[sb] = last
    return 1
  # symbols ordered by length, then value
  acc = 0 ## i64
  l = 1 ## i64
  offs[0] = 0
  while l < 16
    offs[l] = acc
    acc += cnt[cb + l]
    l += 1
  k = 0
  while k < alpha
    l = lens[k]
    if l > 0
      sym[sb + offs[l]] = k
      offs[l] = offs[l] + 1
    k += 1
  used

-> br_decode(src, st, cnt, sym, t, alpha) (u8[] i64[] i64[] i64[] i64 i64) i64
  cb = t * 16 ## i64
  sb = t * alpha ## i64
  if cnt[cb] == 1
    return sym[sb]
  code = 0 ## i64
  first = 0 ## i64
  index = 0 ## i64
  len = 1 ## i64
  while len < 16
    code = code | br_bits(src, st, 1)
    count = cnt[cb + len] ## i64
    if code - first < count
      return sym[sb + index + code - first]
    index += count
    first += count
    first = first << 1
    code = code << 1
    len += 1
  -1

# perf: a 10-bit root lookup table per tree (1024 entries): tab[t * 1024 + next 10 input bits]
# is sym << 4 | code length for codes of up to 10 bits (~98% of Brotli symbols), -1 for longer ones.
-> br_table(cnt, sym, t, alpha, tab) (i64[] i64[] i64 i64 i64[]) i64
  cb = t * 16 ## i64
  sb = t * alpha ## i64
  tb = t * 1024 ## i64
  k = 0 ## i64
  if cnt[cb] == 1
    e1 = sym[sb] << 4 ## i64
    while k < 1024
      tab[tb + k] = e1
      k += 1
    return 0
  while k < 1024
    tab[tb + k] = -1
    k += 1
  first = 0 ## i64
  index = 0 ## i64
  len = 1 ## i64
  while len <= 10
    c = cnt[cb + len] ## i64
    j = 0 ## i64
    while j < c
      code = first + j ## i64
      r = 0 ## i64
      b = 0 ## i64
      while b < len
        r = (r << 1) | ((code >> b) & 1)
        b += 1
      e = (sym[sb + index + j] << 4) | len ## i64
      f = r ## i64
      step = 1 << len ## i64
      while f < 1024
        tab[tb + f] = e
        f += step
      j += 1
    index += c
    first = (first + c) << 1
    len += 1
  0

# br_decode through tree t's 10-bit root table (1 unaligned 64-bit load on interior path).
-> br_fdec(src, st, cnt, sym, t, alpha, tab) (u8[] i64[] i64[] i64[] i64 i64 i64[]) i64
  pos = st[0] ## i64
  by = pos >> 3 ## i64
  size = src.size ## i64
  v = 0 ## i64
  if by + 8 <= size
    v = br_load64(st[2], by) >> (pos & 7)
  elsif by + 2 < size
    b0 = src[by] ## i64
    b1 = src[by + 1] ## i64
    b2 = src[by + 2] ## i64
    v = (b0 | (b1 << 8) | (b2 << 16)) >> (pos & 7)
  elsif by + 1 < size
    b0 = src[by] ## i64
    b1 = src[by + 1] ## i64
    v = (b0 | (b1 << 8)) >> (pos & 7)
  elsif by < size
    b0 = src[by] ## i64
    v = b0 >> (pos & 7)
  e = tab[t * 1024 + (v & 1023)] ## i64
  if e >= 0
    np = pos + (e & 15) ## i64
    st[0] = np
    if np > size * 8
      st[1] = 1
    return e >> 4
  br_decode(src, st, cnt, sym, t, alpha)

# Move to the next byte boundary.  The bits passed over must be zero (RFC 7932
# section 9: before uncompressed and metadata bytes and at the end of the
# stream), as the reference decoder requires.
-> br_align(src, st)
  n = (8 - (st[0] & 7)) & 7
  br_fail("non-zero padding bits") if n > 0 && br_bits(src, st, n) != 0
  nil

# The next 4 bits, not consumed.
-> br_peek4(src, st) (u8[] i64[]) i64
  save = st[0] ## i64
  flag = st[1] ## i64
  v = br_bits(src, st, 4) ## i64
  st[0] = save
  st[1] = flag
  v

# Read one prefix code (RFC 7932 section 3.4/3.5) for an alphabet of up to 704
# symbols into tree t.  The scratch arrays are pool slots 1-6: lens (704), the
# code-length code (cll 18, ccnt 16, csym 18), offs (16) and ssym (4).
-> br_read_code(src, st, alpha, cnt, sym, t, sc)
  lens = sc[1]
  offs = sc[5]
  k = 0
  while k < alpha
    lens[k] = 0
    k += 1
  hskip = br_bits(src, st, 2)
  if hskip == 1
    nsym = br_bits(src, st, 2) + 1
    abits = 0
    while (1 << abits) < alpha
      abits += 1
    s = sc[6]
    i = 0
    while i < nsym
      v = br_bits(src, st, abits)
      br_fail("bad simple code symbol") if v >= alpha
      s[i] = v
      i += 1
    if nsym == 1
      lens[s[0]] = 1
    elsif nsym == 2
      lens[s[0]] = 1
      lens[s[1]] = 1
    elsif nsym == 3
      lens[s[0]] = 1
      lens[s[1]] = 2
      lens[s[2]] = 2
    else
      if br_bits(src, st, 1) == 0
        i = 0
        while i < 4
          lens[s[i]] = 2
          i += 1
      else
        lens[s[0]] = 1
        lens[s[1]] = 2
        lens[s[2]] = 3
        lens[s[3]] = 3
    br_build(lens, alpha, cnt, sym, t, offs)
    return nil
  # complex: first the code length code lengths
  cll = sc[2]
  ccnt = sc[3]
  csym = sc[4]
  i = 0
  while i < 18
    cll[i] = 0
    i += 1
  space = 32
  num = 0
  i = hskip
  while i < 18 && space > 0
    peek = br_peek4(src, st)
    v = BR_CL_PVAL[peek]
    st[0] = st[0] + BR_CL_PLEN[peek]
    st[1] = 1 if st[0] > src.size * 8
    cll[BR_CL_ORDER[i]] = v
    if v != 0
      space -= 32 >> v
      num += 1
    i += 1
  br_fail("bad code length code") if num != 1 && space != 0
  br_build(cll, 18, ccnt, csym, 0, offs)
  symbol = 0
  prev = 8
  rep = 0
  rep_len = 0
  space = 32768
  while symbol < alpha && space > 0
    p = br_decode(src, st, ccnt, csym, 0, 18)
    br_fail("bad code length") if p < 0
    if p < 16
      rep = 0
      lens[symbol] = p
      symbol += 1
      if p != 0
        prev = p
        space -= 32768 >> p
    else
      eb = p == 16 ? 2 : 3
      nl = p == 16 ? prev : 0
      if rep_len != nl
        rep = 0
        rep_len = nl
      old = rep
      if rep > 0
        rep = (rep - 2) << eb
      rep = rep + br_bits(src, st, eb) + 3
      delta = rep - old
      br_fail("code length repeat overflow") if symbol + delta > alpha
      k = 0
      while k < delta
        lens[symbol] = rep_len
        symbol += 1
        k += 1
      space -= delta << (15 - rep_len) if rep_len != 0
  br_fail("bad prefix code") if space != 0 && space != 32768
  br_build(lens, alpha, cnt, sym, t, offs)
  nil

# 1..256 (NBLTYPES / NTREES encoding).
-> br_var256(src, st)
  return 1 if br_bits(src, st, 1) == 0
  n = br_bits(src, st, 3)
  return 2 if n == 0
  (1 << n) + br_bits(src, st, n) + 1

-> br_block_len(src, st, cnt, sym, t)
  c = br_decode(src, st, cnt, sym, t, 26)
  br_fail("bad block length") if c < 0
  BR_BLEN_BASE[c] + br_bits(src, st, BR_BLEN_EXTRA[c])

# Context map (section 7.3) of size n over ntrees, in pool slot `slot`.
-> br_context_map(src, st, n, ntrees, pool, slot)
  m = br_slot(pool, slot, n)
  br_zero(m, n)
  return m if ntrees < 2
  rlemax = 0
  rlemax = br_bits(src, st, 4) + 1 if br_bits(src, st, 1) == 1
  alpha = ntrees + rlemax
  cnt = br_slot(pool, 24, 16)
  sym = br_slot(pool, 25, alpha)
  br_read_code(src, st, alpha, cnt, sym, 0, pool)
  i = 0
  while i < n
    c = br_decode(src, st, cnt, sym, 0, alpha)
    br_fail("bad context map") if c < 0
    if c == 0
      m[i] = 0
      i += 1
    elsif c <= rlemax
      run = (1 << c) + br_bits(src, st, c)
      br_fail("context map run overflow") if i + run > n
      i += run
    else
      m[i] = c - rlemax
      i += 1
    br_fail("truncated input") if st[1] == 1
  if br_bits(src, st, 1) == 1
    # inverse move-to-front
    mtf = br_slot(pool, 26, 256)
    k = 0
    while k < 256
      mtf[k] = k
      k += 1
    br_imtf(m, n, mtf)
  m

-> br_imtf(m, n, mtf) (i64[] i64 i64[]) i64
  k = 0 ## i64
  while k < n
    idx = m[k] ## i64
    v = mtf[idx] ## i64
    m[k] = v
    j = idx ## i64
    while j > 0
      mtf[j] = mtf[j - 1]
      j -= 1
    mtf[0] = v
    k += 1
  0

+ Brotli
  -> .decompress(data, max_out = 2147483647)
    limit = csys_limit(max_out, "Brotli.decompress")
    src = data
    view = false
    if data.is_a?(String)
      src = ccall("w_string_bytes_view", data) ## u8[]
      view = true
    elsif !(data.is_a?(Array) && data.ebits == 8)
      raise ArgumentError, "Brotli.decompress expects a String or a ByteArray"
    failed = nil
    # (a local assigned inside `begin` reads its old value after `rescue`)
    hold = [nil]
    begin
      # WBITS pattern 0010001: a large-window stream (brotli --large_window),
      # which Content-Encoding: br and WOFF2 do not allow
      br_fail("large window streams are not supported") if src.size > 0 && (src[0] & 0x7F) == 0x11
      hold[0] = br_sys_decompress(src, limit) if compress_brotli?()
      hold[0] = Brotli.__native(src, limit) if hold[0] == nil
    rescue e
      failed = e
    out = hold[0]
    csys_release(hold)
    csys_release(src) if view
    raise failed if failed != nil
    out

  # The Tungsten decoder.
  -> .__native(src, limit)
    br_init()
    pool = []
    k = 0
    while k < 37
      pool.push(nil)
      k += 1
    ob = [nil]
    failed = nil
    res = i64[1]
    begin
      res[0] = Brotli.__decode(src, limit, pool, ob)
    rescue e
      failed = e
    used = res[0]
    csys_release(res)
    i = 0
    while i < pool.size
      csys_release(pool[i]) if pool[i] != nil
      i += 1
    csys_release(pool)
    out = ob[0]
    csys_release(ob)
    if failed != nil
      csys_release(out) if out != nil
      raise failed
    csys_exact(out, used)

  # Decode the stream into ob[0]; returns the number of bytes produced.
  -> .__decode(src, limit, pool, ob)
    st = br_slot(pool, 0, 4)
    st[2] = ccall_nobox("w_u8_live_data_ptr", src)
    cap = src.size * 4 + 1024
    cap = limit if cap > limit
    cap = 16 if cap < 16
    ob[0] = u8[cap]
    # scratch for br_read_code: lens, cll, ccnt, csym, offs, ssym
    br_slot(pool, 1, 704)
    br_slot(pool, 2, 18)
    br_slot(pool, 3, 16)
    br_slot(pool, 4, 18)
    br_slot(pool, 5, 16)
    br_slot(pool, 6, 4)
    # decoder state across meta-blocks: 0 output position, 1 distance ring
    # index, 2-3 the last two bytes, 4-7 the distance ring
    ds = br_slot(pool, 7, 8)
    ds[1] = 3
    ds[4] = 16
    ds[5] = 15
    ds[6] = 11
    ds[7] = 4
    # window
    wbits = 16
    if br_bits(src, st, 1) == 1
      n = br_bits(src, st, 3)
      if n != 0
        wbits = 17 + n
      else
        m = br_bits(src, st, 3)
        br_fail("large window streams are not supported") if m == 1
        wbits = m == 0 ? 17 : 8 + m
    max_back = (1 << wbits) - 16
    last = false
    while !last
      br_fail("truncated input") if st[1] == 1
      last = br_bits(src, st, 1) == 1
      if last && br_bits(src, st, 1) == 1
        break
      mn = br_bits(src, st, 2)
      if mn == 3
        # metadata block: skip it
        br_fail("reserved bit set") if br_bits(src, st, 1) != 0
        nb = br_bits(src, st, 2)
        skip = 0
        if nb > 0
          skip = br_bits(src, st, nb * 8) + 1
        br_align(src, st)
        st[0] = st[0] + skip * 8
        br_fail("truncated metadata block") if st[0] > src.size * 8
        next
      mlen = br_bits(src, st, (mn + 4) * 4) + 1
      op = ds[0]
      br_too_large(limit) if op + mlen > limit
      if !last && br_bits(src, st, 1) == 1
        # uncompressed
        br_align(src, st)
        bp = st[0] >> 3
        br_fail("truncated stored block") if bp + mlen > src.size
        out = br_reserve(ob, op, mlen, limit, st[0] >> 3, src.size)
        csys_copy(out, op, src, bp, mlen)
        op += mlen
        st[0] = (bp + mlen) * 8
        ds[0] = op
        ds[2] = op > 0 ? out[op - 1] : 0
        ds[3] = op > 1 ? out[op - 2] : 0
        next
      Brotli.__meta_block(src, st, ob, ds, mlen, max_back, pool, limit)
      br_fail("truncated input") if st[1] == 1
    br_fail("truncated input") if st[1] == 1
    br_align(src, st)
    br_fail("trailing data after the stream") if (st[0] >> 3) < src.size
    ds[0]

  # One compressed meta-block of mlen bytes.
  -> .__meta_block(src, st, ob, ds, mlen, max_back, pool, limit)
    # block types and counts for literals (0), commands (1), distances (2):
    # bs[c] number of types, bs[3 + c] current, bs[6 + c] previous, bs[9 + c] left
    bs = br_slot(pool, 8, 12)
    c = 0
    while c < 3
      n = br_var256(src, st)
      bs[c] = n
      bs[3 + c] = 0
      bs[6 + c] = 1
      bs[9 + c] = 1 << 28
      if n >= 2
        tc = br_slot(pool, 9 + c, 16)
        ts = br_slot(pool, 12 + c, n + 2)
        br_read_code(src, st, n + 2, tc, ts, 0, pool)
        lc = br_slot(pool, 15 + c, 16)
        ls = br_slot(pool, 18 + c, 26)
        br_read_code(src, st, 26, lc, ls, 0, pool)
        bs[9 + c] = br_block_len(src, st, lc, ls, 0)
      c += 1
    npostfix = br_bits(src, st, 2)
    ndirect = br_bits(src, st, 4) << npostfix
    nl = bs[0]
    cmodes = br_slot(pool, 21, nl)
    k = 0
    while k < nl
      cmodes[k] = br_bits(src, st, 2)
      k += 1
    ntl = br_var256(src, st)
    cmap_l = br_context_map(src, st, 64 * nl, ntl, pool, 22)
    ntd = br_var256(src, st)
    cmap_d = br_context_map(src, st, 4 * bs[2], ntd, pool, 23)
    br_fail("truncated input") if st[1] == 1
    # prefix code groups (10-bit root tables -> 1024 entries/tree)
    lit_cnt = br_slot(pool, 27, ntl * 16)
    lit_sym = br_slot(pool, 28, ntl * 256)
    lit_tab = br_slot(pool, 29, ntl * 1024)
    t = 0
    while t < ntl
      br_read_code(src, st, 256, lit_cnt, lit_sym, t, pool)
      br_table(lit_cnt, lit_sym, t, 256, lit_tab)
      t += 1
    nci = bs[1]
    cmd_cnt = br_slot(pool, 30, nci * 16)
    cmd_sym = br_slot(pool, 31, nci * 704)
    cmd_tab = br_slot(pool, 32, nci * 1024)
    t = 0
    while t < nci
      br_read_code(src, st, 704, cmd_cnt, cmd_sym, t, pool)
      br_table(cmd_cnt, cmd_sym, t, 704, cmd_tab)
      t += 1
    dalpha = 16 + ndirect + (48 << npostfix)
    dst_cnt = br_slot(pool, 33, ntd * 16)
    dst_sym = br_slot(pool, 34, ntd * dalpha)
    dst_tab = br_slot(pool, 35, ntd * 1024)
    t = 0
    while t < ntd
      br_read_code(src, st, dalpha, dst_cnt, dst_sym, t, pool)
      br_table(dst_cnt, dst_sym, t, dalpha, dst_tab)
      t += 1
    br_fail("truncated input") if st[1] == 1
    lut = BR_STATE[2]
    kt = BR_STATE[3]
    op = ds[0]
    end_pos = op + mlen
    out = br_reserve(ob, op, mlen, limit, st[0] >> 3, src.size)
    # perf: the command loop runs in typed code (br_run) on this machine state; it comes back
    # here for block switches and static-dictionary words
    ms = br_slot(pool, 36, 28)
    br_zero(ms, 28)
    ms[0] = op
    ms[1] = ds[2]
    ms[2] = ds[3]
    ms[3] = ds[1]
    k = 0
    while k < 4
      ms[4 + k] = ds[4 + k]
      if k < 3
        ms[8 + k] = bs[9 + k]
        ms[11 + k] = bs[3 + k]
      k += 1
    ms[14] = cmodes[bs[3]] * 512
    ms[19] = end_pos
    ms[20] = max_back
    ms[21] = npostfix
    ms[22] = ndirect
    ms[23] = dalpha
    done = false
    while !done
      r = br_run(src, st, out, ms, kt, lut, cmap_l, cmap_d, lit_cnt, lit_sym, lit_tab, cmd_cnt, cmd_sym, cmd_tab, dst_cnt, dst_sym, dst_tab)
      if r == 0
        done = true
      elsif r >= 1 && r <= 3
        c = r - 1
        bs[9] = ms[8]
        bs[10] = ms[9]
        bs[11] = ms[10]
        br_fail("bad block type") if bs[c] < 2
        Brotli.__switch_block(src, st, c, bs, pool[9 + c], pool[12 + c], pool[15 + c], pool[18 + c])
        ms[8 + c] = bs[9 + c]
        ms[11 + c] = bs[3 + c]
        ms[14] = cmodes[bs[3]] * 512
      elsif r == 4
        # static dictionary reference
        w = br_dict_word(out, ms, BR_STATE[0], BR_STATE[4], BR_STATE[5], BR_STATE[6], BR_STATE[7])
        if w < 0
          br_fail(["", "bad dictionary reference", "bad transform", "meta-block overrun", "empty dictionary word"][0 - w])
      else
        br_fail(["", "bad command code", "meta-block overrun", "bad literal", "bad distance code", "bad distance", "truncated input"][0 - r])
    ds[0] = ms[0]
    ds[1] = ms[3]
    ds[2] = ms[1]
    ds[3] = ms[2]
    k = 0
    while k < 4
      ds[4 + k] = ms[4 + k]
      k += 1
    nil

  # Block switch for category c (bs as in __meta_block).
  -> .__switch_block(src, st, c, bs, tc, ts, lc, ls)
    n = bs[c]
    code = br_decode(src, st, tc, ts, 0, n + 2)
    br_fail("bad block type") if code < 0
    t = 0
    if code == 0
      t = bs[6 + c]
    elsif code == 1
      t = (bs[3 + c] + 1) % n
    else
      t = code - 2
    t = t - n if t >= n
    bs[6 + c] = bs[3 + c]
    bs[3 + c] = t
    bs[9 + c] = br_block_len(src, st, lc, ls, 0)
    nil

# The static dictionary word a command refers to (ms[24] distance, ms[25]
# length, ms[26] max distance), transformed and appended at ms[0].  Returns 0,
# or -1 bad reference, -2 bad transform, -3 past the end of the meta-block,
# -4 a word transformed to nothing (no encoder writes one, and a run of them
# would produce no output).
-> br_dict_word(out, ms, dict, kd, xf, afx, aof) (u8[] i64[] u8[] i64[] i64[] u8[] i64[]) i64
  op = ms[0] ## i64
  len = ms[25] ## i64
  if len < 4 || len > 24
    return -1
  word_id = ms[24] - ms[26] - 1 ## i64
  nd = kd[32 + len] ## i64
  idx = word_id & ((1 << nd) - 1) ## i64
  tid = word_id >> nd ## i64
  if tid >= 121
    return -2
  off = kd[len] + idx * len ## i64
  pid = xf[tid * 3] ## i64
  ty = xf[tid * 3 + 1] ## i64
  sid = xf[tid * 3 + 2] ## i64
  skip = 0 ## i64
  wl = len ## i64
  if ty >= 1 && ty <= 9
    wl = len - ty
    if wl < 0
      wl = 0
  elsif ty >= 12 && ty <= 20
    skip = ty - 11
    if skip > len
      skip = len
    wl = len - skip
  p0 = aof[pid] ## i64
  pl = aof[pid + 1] - p0 ## i64
  s0 = aof[sid] ## i64
  sl = aof[sid + 1] - s0 ## i64
  if pl + wl + sl == 0
    return -4
  if op + pl + wl + sl > ms[19]
    return -3
  k = 0 ## i64
  while k < pl
    out[op] = afx[p0 + k]
    op += 1
    k += 1
  ws = op ## i64
  k = 0
  while k < wl
    out[op] = dict[off + skip + k]
    op += 1
    k += 1
  if ty == 10
    if wl > 0
      br_upper(out, ws, wl)
  elsif ty == 11
    i = 0 ## i64
    while i < wl
      i += br_upper(out, ws + i, wl - i)
  k = 0
  while k < sl
    out[op] = afx[s0 + k]
    op += 1
    k += 1
  ms[0] = op
  ms[1] = out[op - 1]
  ms[2] = 0
  if op > 1
    ms[2] = out[op - 2]
  0

# Uppercase the UTF-8 character at out[p] (rem bytes of the word are left) the
# way RFC 7932 does; returns its byte length.
-> br_upper(out, p, rem) (u8[] i64 i64) i64
  b = out[p] ## i64
  if b < 0xc0
    if b >= 97 && b <= 122
      out[p] = b ^ 32
    return 1
  if b < 0xe0
    if rem > 1
      out[p + 1] = out[p + 1] ^ 32
    return 2
  if rem > 2
    out[p + 2] = out[p + 2] ^ 5
  3

# The meta-block command loop (insert literals, then copy) on machine state ms:
#   0 op, 1-2 last two bytes, 3 distance ring index, 4-7 distance ring, 8-10 block lengths
#   left (literal, command, distance), 11-13 block types, 14 literal context mode * 512,
#   15 phase (0 next command, 1 literals, 2 distance), 16 literals left, 17 copy length,
#   18 command cell, 19 end, 20 max backward distance, 21 NPOSTFIX, 22 NDIRECT,
#   23 distance alphabet, 24-26 dictionary reference (distance, length, max distance).
# Returns 0 when the meta-block is complete, 1-3 when block category r-1 must switch,
# 4 for a static dictionary word, < 0 for an error (-6: the input ended).
-> br_run(src, st, out, ms, kt, lut, cmap_l, cmap_d, lc, ls, lt, cc, cs, ct, dc, ds, dt) (u8[] i64[] u8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[]) i64
  op = ms[0] ## i64
  p1 = ms[1] ## i64
  p2 = ms[2] ## i64
  phase = ms[15] ## i64
  left = ms[16] ## i64
  clen = ms[17] ## i64
  cell = ms[18] ## i64
  end_pos = ms[19] ## i64
  rc = 0 ## i64
  go_on = 1 ## i64
  while go_on == 1
    if phase == 0
      if op >= end_pos
        go_on = 0
      elsif st[1] == 1
        rc = -6
        go_on = 0
      elsif ms[9] == 0
        rc = 2
        go_on = 0
      else
        ms[9] = ms[9] - 1
        cmd = br_fdec(src, st, cc, cs, ms[12], 704, ct) ## i64
        if cmd < 0
          rc = -1
          go_on = 0
        else
          cell = cmd >> 6
          ic = kt[cell] + ((cmd >> 3) & 7) ## i64
          ci = kt[11 + cell] + (cmd & 7) ## i64
          left = kt[22 + ic] + br_bits(src, st, kt[46 + ic])
          clen = kt[70 + ci] + br_bits(src, st, kt[94 + ci])
          phase = 1
    if go_on == 1 && phase == 1
      while left > 0 && go_on == 1
        if ms[8] == 0
          rc = 1
          go_on = 0
        else
          m = left ## i64
          if ms[8] < m
            m = ms[8]
          if op + m > end_pos
            rc = -2
            go_on = 0
          else
            lmode = ms[14] ## i64
            cbase = ms[11] * 64 ## i64
            src_ptr = st[2] ## i64
            src_lim = src.size - 8 ## i64
            pos = st[0] ## i64
            i = 0 ## i64
            while i < m && go_on == 1
              ctx = lut[lmode + p1] | lut[lmode + 256 + p2] ## i64
              ltree = cmap_l[cbase + ctx] ## i64
              by = pos >> 3 ## i64
              lit = -1 ## i64
              if by <= src_lim
                e = lt[ltree * 1024 + ((br_load64(src_ptr, by) >> (pos & 7)) & 1023)] ## i64
                if e >= 0
                  pos += e & 15
                  lit = e >> 4
                else
                  st[0] = pos
                  lit = br_decode(src, st, lc, ls, ltree, 256)
                  pos = st[0]
              else
                st[0] = pos
                lit = br_fdec(src, st, lc, ls, ltree, 256, lt)
                pos = st[0]
              if lit < 0
                rc = -3
                go_on = 0
              else
                out[op] = lit
                op += 1
                p2 = p1
                p1 = lit
                i += 1
            st[0] = pos
            ms[8] = ms[8] - m
            left -= m
      if go_on == 1
        if op >= end_pos
          go_on = 0
        else
          phase = 2
    if go_on == 1 && phase == 2
      di = ms[3] ## i64
      dist = 0 ## i64
      push = 1 ## i64
      ok = 1 ## i64
      if cell < 2
        dist = ms[4 + di]
        push = 0
      elsif ms[10] == 0
        rc = 3
        go_on = 0
        ok = 0
      else
        ms[10] = ms[10] - 1
        dctx = clen - 2 ## i64
        if clen > 4
          dctx = 3
        d = br_fdec(src, st, dc, ds, cmap_d[ms[13] * 4 + dctx], ms[23], dt) ## i64
        ndirect = ms[22] ## i64
        npostfix = ms[21] ## i64
        if d < 0
          rc = -4
          go_on = 0
          ok = 0
        elsif d < 16
          push = 0
          if d != 0
            push = 1
          last = ms[4 + di] ## i64
          second = ms[4 + ((di + 3) & 3)] ## i64
          if d == 0
            dist = last
          elsif d == 1
            dist = second
          elsif d == 2
            dist = ms[4 + ((di + 2) & 3)]
          elsif d == 3
            dist = ms[4 + ((di + 1) & 3)]
          elsif d < 10
            dist = last + kt[118 + d]
          else
            dist = second + kt[118 + d]
        elsif d < 16 + ndirect
          dist = d - 15
        else
          dcode = d - ndirect - 16 ## i64
          hcode = dcode >> npostfix ## i64
          lcode = dcode & ((1 << npostfix) - 1) ## i64
          nb = 1 + (hcode >> 1) ## i64
          offset = ((2 + (hcode & 1)) << nb) - 4 ## i64
          dist = ((offset + br_bits(src, st, nb)) << npostfix) + lcode + ndirect + 1
        if ok == 1 && dist <= 0
          rc = -5
          go_on = 0
          ok = 0
      if ok == 1
        maxb = ms[20] ## i64
        maxd = op ## i64
        if op >= maxb
          maxd = maxb
        if dist > maxd
          ms[24] = dist
          ms[25] = clen
          ms[26] = maxd
          phase = 0
          rc = 4
          go_on = 0
        elsif op + clen > end_pos
          rc = -2
          go_on = 0
        else
          if push == 1
            di = (di + 1) & 3
            ms[3] = di
            ms[4 + di] = dist
          op = br_copy(out, op, dist, clen)
          p1 = out[op - 1]
          p2 = out[op - 2]
          phase = 0
  ms[0] = op
  ms[1] = p1
  ms[2] = p2
  ms[15] = phase
  ms[16] = left
  ms[17] = clen
  ms[18] = cell
  rc

# Copy n bytes from `dist` back, byte order preserved for overlapping ranges.
-> br_copy(out, op, dist, n) (u8[] i64 i64 i64) i64
  if dist >= 8 && n >= 8
    optr = ccall_nobox("w_array_data_ptr", out) ## i64
    k = 0 ## i64
    while k + 8 <= n
      br_store64(optr, op, br_load64(optr, op - dist))
      op += 8
      k += 8
    while k < n
      out[op] = out[op - dist]
      op += 1
      k += 1
    return op
  k = 0 ## i64
  while k < n
    out[op] = out[op - dist]
    op += 1
    k += 1
  op

# The output buffer with room for op + need bytes (never more than `limit`).
# When it has to grow it grows to what the rest of the input is likely to
# need (`consumed` of `total` input bytes gave the op bytes so far).
-> br_reserve(ob, op, need, limit, consumed, total)
  out = ob[0]
  br_too_large(limit) if op + need > limit
  return out if op + need <= out.size
  want = need + csys_more(op, consumed, total)
  nw = csys_grow(out, op, want, limit)
  ob[0] = nw
  nw

# Brotli through Apple's libcompression (compression_stream, COMPRESSION_BROTLI).
# Returns nil when the stream cannot be set up (the native decoder then runs).
# The stream struct is five words: dst_ptr, dst_size, src_ptr, src_size, state.
-> br_sys_decompress(src, limit)
  stat = i64[2]
  out = br_sys_run(src, limit, stat)
  code = stat[0]
  csys_release(stat)
  return out if code == 1
  csys_release(out)
  return nil if code == 0
  br_fail("truncated input") if code == 2
  br_too_large(limit) if code == 3
  br_fail("trailing data after the stream") if code == 5
  br_fail("corrupt input")

# stat[0]: 0 not set up, 1 done, 2 truncated, 3 above the limit, 4 corrupt,
# 5 bytes after the stream.
-> br_sys_run(src, limit, stat) (u8[] i64 i64[]) u8[]
  tab = csys_tab() ## i64[]
  n = src.size ## i64
  cs = i64[5]
  cp = ccall_nobox("w_array_data_ptr", cs) ## i64
  stat[0] = 0
  if csys_i32(csys_c3(tab[12], cp, 1, 0xB02)) != 0
    csys_release(cs)
    return u8[0]
  cap = n * 6 + 1024 ## i64
  if cap > limit
    cap = limit
  if cap < 64
    cap = 64
  out = u8[cap]
  room_cap = cap ## i64
  if room_cap > limit
    room_cap = limit
  probe = u8[16]
  cs[2] = ccall_nobox("w_u8_live_data_ptr", src)
  cs[3] = n
  used = 0 ## i64
  code = 0 ## i64
  while code == 0
    room = room_cap - used ## i64
    if room == 0 && room_cap < limit
      out = csys_grow(out, used, csys_more(used, n - cs[3], n), limit)
      room_cap = out.size
      room = room_cap - used
    at_limit = 0 ## i64
    if room == 0
      # at the limit: only the end of the stream may follow
      at_limit = 1
      cs[0] = ccall_nobox("w_u8_live_data_ptr", probe)
      cs[1] = 16
      room = 16
    else
      cs[0] = ccall_nobox("w_u8_live_data_ptr", out) + used
      cs[1] = room
    r = csys_i32(csys_c2(tab[13], cp, 1)) ## i64
    made = room - cs[1] ## i64
    if at_limit == 1
      if made > 0
        code = 3
    else
      used += made
    if code == 0
      if r == 1
        code = 1
        if cs[3] != 0
          code = 5
      elsif r == 0
        # more to do only when the output filled up; otherwise the input ran out
        if made < room
          code = 2
      else
        code = 4
  csys_c1(tab[14], cp)
  csys_release(cs)
  csys_release(probe)
  stat[0] = code
  if code != 1
    return out
  csys_exact(out, used)
