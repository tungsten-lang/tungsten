# Native Tungsten Cryptography, Checksum, AEAD, & UUID Runtime
# Replaces runtime/runtime_crypto.c (3,681 lines of C) with zero-overhead native Tungsten.

fn __cry_state_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_rt_crypto_state to i64
      ret i64 %r
  IR

# State layout at @__w_rt_crypto_state (4096 bytes):
#   +0..+63:      g_uuid_time_lock (pthread_mutex_t)
#   +64:          g_uuid_time_inited (i64)
#   +72:          g_uuid_node_inited (i64)
#   +80:          g_uuid_last_timestamp (u64)
#   +88:          g_uuid_clock_seq (u64)
#   +96..+103:    g_uuid_node[6]
#   +112:         sha256_hw_cached (i64, -1 = unprobed)
#   +128..+383:   K256[64] (u32, 256 bytes, 16-byte aligned)
#   +384..+1023:  K512[80] (u64, 640 bytes, 16-byte aligned)
#   +1024..+1215: KECCAK_RC[24] (u64, 192 bytes)
#   +1216..+1471: MD5_T[64] (u32, 256 bytes)
#   +1472..+1727: AES_SBOX[256] (u8, 256 bytes)
#   +1728..+2751: CRC32_IEEE[256] (u32, 1024 bytes)
#   +2752..+3775: CRC32_CAST[256] (u32, 1024 bytes)
#   +3776..+3791: HEX_CHARS "0123456789abcdef"

-> __cry_state_get(dummy) (i64) i64
  slot = __cry_state_slot_addr(dummy)
  st = raw_load_u64(slot, 0)
  if st != 0
    return st
  mem = raw_calloc(1, 4096)
  pthread_mutex_init(mem, 0)
  raw_store_u64(mem, 112, -1)

  # K256[64]
  __cry_decode_hex_u32_table(mem + 128, wvalue_bits("428a2f9871374491b5c0fbcfe9b5dba53956c25b59f111f1923f82a4ab1c5ed5d807aa9812835b01243185be550c7dc372be5d7480deb1fe9bdc06a7c19bf174e49b69c1efbe47860fc19dc6240ca1cc2de92c6f4a7484aa5cb0a9dc76f988da983e5152a831c66db00327c8bf597fc7c6e00bf3d5a7914706ca63511429296727b70a852e1b21384d2c6dfc53380d13650a7354766a0abb81c2c92e92722c85a2bfe8a1a81a664bc24b8b70c76c51a3d192e819d6990624f40e3585106aa07019a4c1161e376c082748774c34b0bcb5391c0cb34ed8aa4a5b9cca4f682e6ff3748f82ee78a5636f84c878148cc7020890befffaa4506cebbef9a3f7c67178f2"), 64)

  # K512[80]
  __cry_decode_hex_u64_table(mem + 384, wvalue_bits("428a2f98d728ae227137449123ef65cdb5c0fbcfec4d3b2fe9b5dba58189dbbc3956c25bf348b53859f111f1b605d019923f82a4af194f9bab1c5ed5da6d8118d807aa98a303024212835b0145706fbe243185be4ee4b28c550c7dc3d5ffb4e272be5d74f27b896f80deb1fe3b1696b19bdc06a725c71235c19bf174cf692694e49b69c19ef14ad2efbe4786384f25e30fc19dc68b8cd5b5240ca1cc77ac9c652de92c6f592b02754a7484aa6ea6e4835cb0a9dcbd41fbd476f988da831153b5983e5152ee66dfaba831c66d2db43210b00327c898fb213fbf597fc7beef0ee4c6e00bf33da88fc2d5a79147930aa72506ca6351e003826f142929670a0e6e7027b70a8546d22ffc2e1b21385c26c9264d2c6dfc5ac42aed53380d139d95b3df650a73548baf63de766a0abb3c77b2a881c2c92e47edaee692722c851482353ba2bfe8a14cf10364a81a664bbc423001c24b8b70d0f89791c76c51a30654be30d192e819d6ef5218d69906245565a910f40e35855771202a106aa07032bbd1b819a4c116b8d2d0c81e376c085141ab532748774cdf8eeb9934b0bcb5e19b48a8391c0cb3c5c95a634ed8aa4ae3418acb5b9cca4f7763e373682e6ff3d6b2b8a3748f82ee5defb2fc78a5636f43172f6084c87814a1f0ab728cc702081a6439ec90befffa23631e28a4506cebde82bde9bef9a3f7b2c67915c67178f2e372532bca273eceea26619cd186b8c721c0c207eada7dd6cde0eb1ef57d4f7fee6ed17806f067aa72176fba0a637dc5a2c898a6113f9804bef90dae1b710b35131c471b28db77f523047d8432caab7b40c724933c9ebe0a15c9bebc431d67c49c100d4c4cc5d4becb3e42b6597f299cfc657e2a5fcb6fab3ad6faec6c44198c4a475817"), 80)

  # KECCAK_RC[24]
  __cry_decode_hex_u64_table(mem + 1024, wvalue_bits("00000000000000010000000000008082800000000000808a8000000080008000000000000000808b000000008000000180000000800080818000000000008009000000000000008a00000000000000880000000080008009000000008000000a000000008000808b800000000000008b8000000000008089800000000000800380000000000080028000000000000080000000000000800a800000008000000a8000000080008081800000000000808000000000800000018000000080008008"), 24)

  # MD5_T[64]
  __cry_decode_hex_u32_table(mem + 1216, wvalue_bits("d76aa478e8c7b756242070dbc1bdceeef57c0faf4787c62aa8304613fd469501698098d88b44f7afffff5bb1895cd7be6b901122fd987193a679438e49b40821f61e2562c040b340265e5a51e9b6c7aad62f105d02441453d8a1e681e7d3fbc821e1cde6c33707d6f4d50d87455a14eda9e3e905fcefa3f8676f02d98d2a4c8afffa39428771f6816d9d6122fde5380ca4beea444bdecfa9f6bb4b60bebfbc70289b7ec6eaa127fad4ef308504881d05d9d4d039e6db99e51fa27cf8c4ac5665f4292244432aff97ab9423a7fc93a039655b59c38f0ccc92ffeff47d85845dd16fa87e4ffe2ce6e0a30143144e0811a1f7537e82bd3af2352ad7d2bbeb86d391"), 64)

  # AES_SBOX[256]
  __cry_decode_hex_u8_table(mem + 1472, wvalue_bits("637c777bf26b6fc53001672bfed7ab76ca82c97dfa5947f0add4a2af9ca472c0b7fd9326363ff7cc34a5e5f171d8311504c723c31896059a071280e2eb27b27509832c1a1b6e5aa0523bd6b329e32f8453d100ed20fcb15b6acbbe394a4c58cfd0efaafb434d338545f9027f503c9fa851a3408f929d38f5bcb6da2110fff3d2cd0c13ec5f974417c4a77e3d645d197360814fdc222a908846eeb814de5e0bdbe0323a0a4906245cc2d3ac629195e479e7c8376d8dd54ea96c56f4ea657aae08ba78252e1ca6b4c6e8dd741f4bbd8b8a703eb5664803f60e613557b986c11d9ee1f8981169d98e949b1e87e9ce5528df8ca1890dbfe6426841992d0fb054bb16"), 256)

  # CRC32 IEEE (0xEDB88320 = 3988292384) and Castagnoli (0x82F63B78 = 2197175160)
  i = 0
  while i < 256
    c_ieee = i
    c_cast = i
    b = 0
    while b < 8
      c_ieee = (c_ieee & 1) != 0 ? (((c_ieee >> 1) & 2147483647) ^ 3988292384) : ((c_ieee >> 1) & 2147483647)
      c_cast = (c_cast & 1) != 0 ? (((c_cast >> 1) & 2147483647) ^ 2197175160) : ((c_cast >> 1) & 2147483647)
      b += 1
    raw_store_u32(mem + 1728, i * 4, c_ieee)
    raw_store_u32(mem + 2752, i * 4, c_cast)
    i += 1

  raw_memcpy(mem + 3776, __alg_non_sso_data_ptr(wvalue_bits("0123456789abcdef")), 16)
  __cry_decode_hex_u8_table(mem + 3792, wvalue_bits("01020408102040801b366cd8ab4d9a00"), 16)

  if raw_atomic_cas_u64(slot, 0, mem) == 0
    pthread_mutex_destroy(mem)
    raw_free(mem)
    return raw_load_u64(slot, 0)
  mem

# ---- Platform CSPRNG, Hardware Probes, & MAC Address Reader ----

-> __cry_urandom_fill(buf, len) (i64 i64) i64
  fd = __rt_open3(__alg_non_sso_data_ptr(wvalue_bits("/dev/urandom")), 0, 0)
  if fd < 0
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("secure random failed")) ## i64)
  off = 0
  while off < len
    n = read(fd, buf + off, len - off)
    if n > 0
      off += n
    elsif n < 0 && __rt_errno_get(0) == 4
      off = off
    else
      close(fd)
      ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("secure random failed")) ## i64)
  close(fd)
  0

on macos
  -> __cry_random_fill_plat(buf, len) (i64 i64) i64
    __rt_arc4random_buf(buf, len)
    0
  -> __cry_sha256_hw_probe_plat(dummy) (i64) i64
    sc = raw_calloc(1, 16)
    raw_store_u64(sc, 8, 4)
    rc = __rt_sysctlbyname(__alg_non_sso_data_ptr(wvalue_bits("hw.optional.arm.FEAT_SHA256")), sc, sc + 8, 0, 0)
    val = raw_load_i32(sc, 0)
    raw_free(sc)
    if rc == 0
      return val != 0 ? 1 : 0
    0
  -> __cry_read_local_mac_plat(node_out) (i64) i64
    sc = raw_calloc(1, 8)
    if __rt_getifaddrs(sc) != 0
      raw_free(sc)
      return 0
    ifaddr = raw_load_u64(sc, 0)
    raw_free(sc)
    ifa = ifaddr
    found = 0
    while ifa != 0 && found == 0
      addr = raw_load_u64(ifa, 24)
      if addr != 0
        # macOS sockaddr: +1 sa_family (AF_LINK = 18); sockaddr_dl: +5 sdl_nlen, +6 sdl_alen, +8 sdl_data
        if raw_load_u8(addr, 1) == 18 && raw_load_u8(addr, 6) == 6
          mac_p = addr + 8 + raw_load_u8(addr, 5)
          nz = 0
          mi = 0
          while mi < 6
            if raw_load_u8(mac_p, mi) != 0
              nz = 1
            mi += 1
          if nz != 0 && (raw_load_u8(mac_p, 0) & 1) == 0
            raw_memcpy(node_out, mac_p, 6)
            found = 1
      ifa = raw_load_u64(ifa, 0)
    __rt_freeifaddrs(ifaddr)
    found

on linux
  -> __cry_random_fill_plat(buf, len) (i64 i64) i64
    __cry_urandom_fill(buf, len)
  -> __cry_sha256_hw_probe_plat(dummy) (i64) i64
    0
  -> __cry_read_local_mac_plat(node_out) (i64) i64
    0

-> __cry_secure_random_fill(buf, len) (i64 i64) i64
  Tungsten.export!("w_secure_random_fill", "void")
  if len <= 0
    return 0
  __cry_random_fill_plat(buf, len)
  0

-> __cry_crypto_random_bytes(length_v) (i64) i64
  Tungsten.export!("w_crypto_random_bytes")
  length = ccall_nobox("w_to_i64", length_v ## i64) ## i64
  if length < 0 || length > 2147483647
    __rt_raise(wvalue_bits("Crypto.random_bytes: length out of range"))
  out = (ccall_nobox("w_bytes_new", length ## i64) ## i64) + 0
  if length > 0
    a = __rt_as_array(out)
    __cry_secure_random_fill(raw_load_u64(a, 16), length)
  out

# ---- Shared Bit & Endian Helpers ----

-> __cry_rotl32(x, n) (i64 i64) i64
  u = x & 4294967295
  (((u << n) | (u >> (32 - n))) & 4294967295)

-> __cry_rotr32(x, n) (i64 i64) i64
  u = x & 4294967295
  (((u >> n) | (u << (32 - n))) & 4294967295)

-> __cry_rotl64(x, n) (i64 i64) i64
  (x << n) | __rt_lshr64(x, 64 - n)

-> __cry_rotr64(x, n) (i64 i64) i64
  __rt_lshr64(x, n) | (x << (64 - n))

-> __cry_load_le32(p, off) (i64 i64) i64
  raw_load_u32(p, off)

-> __cry_load_be32(p, off) (i64 i64) i64
  (raw_load_u8(p, off) << 24) | (raw_load_u8(p, off + 1) << 16) | (raw_load_u8(p, off + 2) << 8) | raw_load_u8(p, off + 3)

-> __cry_load_be64(p, off) (i64 i64) i64
  hi = __cry_load_be32(p, off)
  lo = __cry_load_be32(p, off + 4)
  (hi << 32) | lo

-> __cry_store_be32(p, off, v) (i64 i64 i64) i64
  raw_store_u8(p, off, (v >> 24) & 255)
  raw_store_u8(p, off + 1, (v >> 16) & 255)
  raw_store_u8(p, off + 2, (v >> 8) & 255)
  raw_store_u8(p, off + 3, v & 255)
  0

-> __cry_store_be64(p, off, v) (i64 i64 i64) i64
  __cry_store_be32(p, off, __rt_lshr64(v, 32))
  __cry_store_be32(p, off + 4, v & 4294967295)
  0

-> __cry_input_data(data_wv, sso_buf, out_ptr_slot, out_len_slot) (i64 i64 i64 i64) i64
  if __rt_is_bytes?(data_wv) != 0
    a = __rt_as_array(data_wv)
    raw_store_u64(out_ptr_slot, 0, raw_load_u64(a, 16) + raw_load_i32(a, 4))
    raw_store_u64(out_len_slot, 0, raw_load_i32(a, 8))
    return 0
  if __rt_is_rope?(data_wv) != 0 || __rt_is_stringy?(data_wv) != 0
    __rt_str_data_into(data_wv, sso_buf, out_ptr_slot, out_len_slot)
    return 0
  __rt_raise(wvalue_bits("Crypto digest: expected String or ByteArray"))

-> __cry_hex_from_bytes(bytes, len) (i64 i64) i64
  st = __cry_state_get(0)
  hex_tab = st + 3776
  hlen = len * 2
  if hlen <= 61
    sc = raw_malloc(64)
    i = 0
    while i < len
      b = raw_load_u8(bytes, i)
      raw_store_u8(sc, i * 2, raw_load_u8(hex_tab, (b >> 4) & 15))
      raw_store_u8(sc, i * 2 + 1, raw_load_u8(hex_tab, b & 15))
      i += 1
    raw_store_u8(sc, hlen, 0)
    res = ccall_nobox("w_rt_string_n_known_ascii", sc ## i64, hlen ## i64, 1 ## i64) ## i64
    raw_free(sc)
    return res
  if __rt_slab_base(0) == 0
    ccall_nobox("w_slab_init")
  ws_bytes = 16 + hlen + 1
  ws = raw_malloc(ws_bytes)
  raw_store_u64(ws, 0, 0)
  # len_flags: bit 31 (0x80000000 = 2147483648) = ASCII
  raw_store_u32(ws, 8, hlen | 2147483648)
  raw_store_u32(ws, 12, 0)
  out = ws + 16
  i = 0
  while i < len
    b = raw_load_u8(bytes, i)
    raw_store_u8(out, i * 2, raw_load_u8(hex_tab, (b >> 4) & 15))
    raw_store_u8(out, i * 2 + 1, raw_load_u8(hex_tab, b & 15))
    i += 1
  raw_store_u8(out, hlen, 0)
  ccall_nobox("w_gc_register_slow", ws ## i64, 6 ## i64, ws_bytes ## i64)
  __rt_box_heap_str(ws)

# ---- SHA-256 Software + Hardware Compress & Bitcoin Miner ----

-> __cry_ssig0(x) (i64) i64
  __cry_rotr32(x, 7) ^ __cry_rotr32(x, 18) ^ ((x & 4294967295) >> 3)

-> __cry_ssig1(x) (i64) i64
  __cry_rotr32(x, 17) ^ __cry_rotr32(x, 19) ^ ((x & 4294967295) >> 10)

-> __cry_bsig0(x) (i64) i64
  __cry_rotr32(x, 2) ^ __cry_rotr32(x, 13) ^ __cry_rotr32(x, 22)

-> __cry_bsig1(x) (i64) i64
  __cry_rotr32(x, 6) ^ __cry_rotr32(x, 11) ^ __cry_rotr32(x, 25)

-> __cry_sw_expand(w, from_idx) (i64 i64) i64
  i = from_idx
  while i < 64
    s0 = __cry_ssig0(raw_load_u32(w, (i - 15) * 4))
    s1 = __cry_ssig1(raw_load_u32(w, (i - 2) * 4))
    val = (raw_load_u32(w, (i - 16) * 4) + s0 + raw_load_u32(w, (i - 7) * 4) + s1) & 4294967295
    raw_store_u32(w, i * 4, val)
    i += 1
  0

-> __cry_sw_rounds(v, w, k256, from_idx, to_idx) (i64 i64 i64 i64 i64) i64
  a = raw_load_u32(v, 0)
  b = raw_load_u32(v, 4)
  c = raw_load_u32(v, 8)
  d = raw_load_u32(v, 12)
  e = raw_load_u32(v, 16)
  f = raw_load_u32(v, 20)
  g = raw_load_u32(v, 24)
  h = raw_load_u32(v, 28)
  i = from_idx
  while i < to_idx
    ch = ((e & f) ^ ((e ^ -1) & g)) & 4294967295
    t1 = (h + __cry_bsig1(e) + ch + raw_load_u32(k256, i * 4) + raw_load_u32(w, i * 4)) & 4294967295
    maj = ((a & b) ^ (a & c) ^ (b & c)) & 4294967295
    t2 = (__cry_bsig0(a) + maj) & 4294967295
    h = g
    g = f
    f = e
    e = (d + t1) & 4294967295
    d = c
    c = b
    b = a
    a = (t1 + t2) & 4294967295
    i += 1
  raw_store_u32(v, 0, a)
  raw_store_u32(v, 4, b)
  raw_store_u32(v, 8, c)
  raw_store_u32(v, 12, d)
  raw_store_u32(v, 16, e)
  raw_store_u32(v, 20, f)
  raw_store_u32(v, 24, g)
  raw_store_u32(v, 28, h)
  0

-> __cry_sha256_sw_compress(state, data, nblocks) (i64 i64 i64) i64
  Tungsten.export!("w_sha256_sw_compress", "void")
  if nblocks <= 0
    return 0
  k256 = __cry_state_get(0) + 128
  sc = raw_malloc(288)
  w = sc
  v = sc + 256
  blk = 0
  while blk < nblocks
    base = data + blk * 64
    j = 0
    while j < 16
      raw_store_u32(w, j * 4, __cry_load_be32(base, j * 4))
      j += 1
    __cry_sw_expand(w, 16)
    raw_memcpy(v, state, 32)
    __cry_sw_rounds(v, w, k256, 0, 64)
    j = 0
    while j < 8
      raw_store_u32(state, j * 4, (raw_load_u32(state, j * 4) + raw_load_u32(v, j * 4)) & 4294967295)
      j += 1
    blk += 1
  raw_free(sc)
  0

-> __cry_meets_target?(digest, target_be) (i64 i64) i64
  i = 0
  while i < 8
    v = __rt_bswap32(raw_load_u32(digest, (7 - i) * 4))
    t = raw_load_u32(target_be, i * 4)
    if v < t
      return 1
    if v > t
      return 0
    i += 1
  1

-> __cry_store_iv256(dst) (i64) i64
  raw_store_u32(dst, 0, 1779033703)
  raw_store_u32(dst, 4, 3144134277)
  raw_store_u32(dst, 8, 1013904242)
  raw_store_u32(dst, 12, 2773480762)
  raw_store_u32(dst, 16, 1359893119)
  raw_store_u32(dst, 20, 2600822924)
  raw_store_u32(dst, 24, 528734635)
  raw_store_u32(dst, 28, 1541459225)
  0

-> __cry_sha256_sw_mine(midstate, tail, target_be, start_raw, count, out_hash, out_best, out_best_hash) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_sha256_sw_mine")
  k256 = __cry_state_get(0) + 128
  start = start_raw & 4294967295
  sc = raw_calloc(1, 704)
  w1 = sc
  w2 = sc + 256
  resume = sc + 512
  v = sc + 544
  st1 = sc + 576
  st2 = sc + 608
  iv = sc + 640
  full = sc + 672
  __cry_store_iv256(iv)

  raw_store_u32(w1, 0, __cry_load_be32(tail, 0))
  raw_store_u32(w1, 4, __cry_load_be32(tail, 4))
  raw_store_u32(w1, 8, __cry_load_be32(tail, 8))
  raw_store_u32(w1, 12, 0)
  raw_store_u32(w1, 16, 2147483648)
  raw_store_u32(w1, 60, 640)
  raw_store_u32(w1, 64, (raw_load_u32(w1, 0) + __cry_ssig0(raw_load_u32(w1, 4)) + raw_load_u32(w1, 36) + __cry_ssig1(raw_load_u32(w1, 56))) & 4294967295)
  raw_store_u32(w1, 68, (raw_load_u32(w1, 4) + __cry_ssig0(raw_load_u32(w1, 8)) + raw_load_u32(w1, 40) + __cry_ssig1(raw_load_u32(w1, 60))) & 4294967295)

  raw_memcpy(resume, midstate, 32)
  __cry_sw_rounds(resume, w1, k256, 0, 3)

  raw_store_u32(w2, 32, 2147483648)
  raw_store_u32(w2, 60, 256)

  best = 4294967295
  top_target = raw_load_u32(target_be, 0)
  iv7 = raw_load_u32(iv, 28)

  i = 0
  while i < count
    nonce = (start + i) & 4294967295
    raw_store_u32(w1, 12, __rt_bswap32(nonce))
    __cry_sw_expand(w1, 18)
    raw_memcpy(v, resume, 32)
    __cry_sw_rounds(v, w1, k256, 3, 64)
    j = 0
    while j < 8
      s1j = (raw_load_u32(midstate, j * 4) + raw_load_u32(v, j * 4)) & 4294967295
      raw_store_u32(st1, j * 4, s1j)
      raw_store_u32(w2, j * 4, s1j)
      j += 1
    __cry_sw_expand(w2, 16)
    raw_memcpy(v, iv, 32)
    __cry_sw_rounds(v, w2, k256, 0, 61)
    h7 = (iv7 + raw_load_u32(v, 16)) & 4294967295
    bv = __rt_bswap32(h7)
    if bv < best
      best = bv
      if out_best_hash != 0
        raw_memcpy(full, v, 32)
        __cry_sw_rounds(full, w2, k256, 61, 64)
        j = 0
        while j < 8
          raw_store_u32(out_best_hash, j * 4, (raw_load_u32(full, j * 4) + raw_load_u32(iv, j * 4)) & 4294967295)
          j += 1
    if bv <= top_target
      raw_memcpy(v, iv, 32)
      __cry_sw_rounds(v, w2, k256, 0, 64)
      j = 0
      while j < 8
        raw_store_u32(st2, j * 4, (raw_load_u32(iv, j * 4) + raw_load_u32(v, j * 4)) & 4294967295)
        j += 1
      if __cry_meets_target?(st2, target_be) != 0
        if out_hash != 0
          raw_memcpy(out_hash, st2, 32)
        raw_free(sc)
        return nonce
    i += 1
  if out_best != 0
    raw_store_u32(out_best, 0, best)
  raw_free(sc)
  -1

-> __cry_sha256_hw_available_impl(dummy) (i64) i64
  st = __cry_state_get(dummy)
  v = raw_load_u64(st, 112)
  if v < 0
    v = __cry_sha256_hw_probe_plat(0)
    raw_store_u64(st, 112, v)
  v

-> __cry_sha256_hw_available
  Tungsten.export!("w_sha256_hw_available")
  wvalue_from_bits(__cry_sha256_hw_available_impl(0))

-> __cry_sha256_hw_compress(state, data, nblocks) (i64 i64 i64) i64
  Tungsten.export!("w_sha256_hw_compress", "void")
  __cry_sha256_sw_compress(state, data, nblocks)

-> __cry_sha256_hw_mine(midstate, tail, target_be, start, count, out_hash, out_best, out_best_hash) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_sha256_hw_mine")
  __cry_sha256_sw_mine(midstate, tail, target_be, start, count, out_hash, out_best, out_best_hash)

# ---- MD5 ----

-> __cry_md5_compress(st, data, blocks) (i64 i64 i64) i64
  md5_t = __cry_state_get(0) + 1216
  # Shift amounts per round group (packed 4 shifts per i64 or indexed)
  h0 = raw_load_u32(st, 0)
  h1 = raw_load_u32(st, 4)
  h2 = raw_load_u32(st, 8)
  h3 = raw_load_u32(st, 12)
  blk = 0
  while blk < blocks
    bp = data + blk * 64
    a = h0
    b = h1
    c = h2
    d = h3
    i = 0
    while i < 64
      f = 0
      g = 0
      sh = 0
      rem4 = i & 3
      if i < 16
        f = (d ^ (b & (c ^ d))) & 4294967295
        g = i
        sh = rem4 == 0 ? 7 : (rem4 == 1 ? 12 : (rem4 == 2 ? 17 : 22))
      elsif i < 32
        f = (c ^ (d & (b ^ c))) & 4294967295
        g = (5 * i + 1) & 15
        sh = rem4 == 0 ? 5 : (rem4 == 1 ? 9 : (rem4 == 2 ? 14 : 20))
      elsif i < 48
        f = (b ^ c ^ d) & 4294967295
        g = (3 * i + 5) & 15
        sh = rem4 == 0 ? 4 : (rem4 == 1 ? 11 : (rem4 == 2 ? 16 : 23))
      else
        f = (c ^ (b | (d ^ -1))) & 4294967295
        g = (7 * i) & 15
        sh = rem4 == 0 ? 6 : (rem4 == 1 ? 10 : (rem4 == 2 ? 15 : 21))
      sum = (a + f + raw_load_u32(md5_t, i * 4) + __cry_load_le32(bp, g * 4)) & 4294967295
      next_b = (b + __cry_rotl32(sum, sh)) & 4294967295
      a = d
      d = c
      c = b
      b = next_b
      i += 1
    h0 = (h0 + a) & 4294967295
    h1 = (h1 + b) & 4294967295
    h2 = (h2 + c) & 4294967295
    h3 = (h3 + d) & 4294967295
    blk += 1
  raw_store_u32(st, 0, h0)
  raw_store_u32(st, 4, h1)
  raw_store_u32(st, 8, h2)
  raw_store_u32(st, 12, h3)
  0

-> __cry_md5_digest(data, len, out16) (i64 i64 i64) i64
  sc = raw_calloc(1, 160)
  st = sc
  tail = sc + 32
  raw_store_u32(st, 0, 1732584193)
  raw_store_u32(st, 4, 4023233417)
  raw_store_u32(st, 8, 2562383102)
  raw_store_u32(st, 12, 271733878)
  full_blocks = len >> 6
  if full_blocks > 0
    __cry_md5_compress(st, data, full_blocks)
  rem = len - full_blocks * 64
  tail_len = rem < 56 ? 64 : 128
  if rem > 0
    raw_memcpy(tail, data + full_blocks * 64, rem)
  raw_store_u8(tail, rem, 128)
  raw_store_u64(tail, tail_len - 8, len * 8)
  __cry_md5_compress(st, tail, tail_len >> 6)
  raw_memcpy(out16, st, 16)
  raw_free(sc)
  0

# ---- SHA-1 ----

-> __cry_sha1_digest(data, len, out20) (i64 i64 i64) i64
  h0 = 1732584193
  h1 = 4023233417
  h2 = 2562383102
  h3 = 271733878
  h4 = 3285377520
  sc = raw_calloc(1, 480)
  w = sc
  tail = sc + 336

  full_blocks = len >> 6
  rem = len - full_blocks * 64
  tail_len = rem < 56 ? 64 : 128
  if rem > 0
    raw_memcpy(tail, data + full_blocks * 64, rem)
  raw_store_u8(tail, rem, 128)
  __cry_store_be64(tail, tail_len - 8, len * 8)

  total_blocks = full_blocks + (tail_len >> 6)
  blk = 0
  while blk < total_blocks
    bp = blk < full_blocks ? (data + blk * 64) : (tail + (blk - full_blocks) * 64)
    i = 0
    while i < 16
      raw_store_u32(w, i * 4, __cry_load_be32(bp, i * 4))
      i += 1
    while i < 80
      xor_v = raw_load_u32(w, (i - 3) * 4) ^ raw_load_u32(w, (i - 8) * 4) ^ raw_load_u32(w, (i - 14) * 4) ^ raw_load_u32(w, (i - 16) * 4)
      raw_store_u32(w, i * 4, __cry_rotl32(xor_v, 1))
      i += 1
    a = h0
    b = h1
    c = h2
    d = h3
    e = h4
    i = 0
    while i < 80
      f = 0
      k = 0
      if i < 20
        f = ((b & c) | ((b ^ -1) & d)) & 4294967295
        k = 1518500249
      elsif i < 40
        f = (b ^ c ^ d) & 4294967295
        k = 1859775393
      elsif i < 60
        f = ((b & c) | (b & d) | (c & d)) & 4294967295
        k = 2400959708
      else
        f = (b ^ c ^ d) & 4294967295
        k = 3395469782
      temp = (__cry_rotl32(a, 5) + f + e + k + raw_load_u32(w, i * 4)) & 4294967295
      e = d
      d = c
      c = __cry_rotl32(b, 30)
      b = a
      a = temp
      i += 1
    h0 = (h0 + a) & 4294967295
    h1 = (h1 + b) & 4294967295
    h2 = (h2 + c) & 4294967295
    h3 = (h3 + d) & 4294967295
    h4 = (h4 + e) & 4294967295
    blk += 1

  __cry_store_be32(out20, 0, h0)
  __cry_store_be32(out20, 4, h1)
  __cry_store_be32(out20, 8, h2)
  __cry_store_be32(out20, 12, h3)
  __cry_store_be32(out20, 16, h4)
  raw_free(sc)
  0

# ---- SHA-224 / SHA-256 & SHA-384 / SHA-512 / SHA-512-224 / SHA-512-256 ----

-> __cry_sha256_family(data, len, h_init, out, out_len) (i64 i64 i64 i64 i64) i64
  sc = raw_calloc(1, 208)
  h = sc
  tail = sc + 32
  full = sc + 160
  raw_memcpy(h, h_init, 32)
  full_blocks = len >> 6
  if full_blocks > 0
    __cry_sha256_sw_compress(h, data, full_blocks)
  rem = len - full_blocks * 64
  tail_len = rem < 56 ? 64 : 128
  if rem > 0
    raw_memcpy(tail, data + full_blocks * 64, rem)
  raw_store_u8(tail, rem, 128)
  __cry_store_be64(tail, tail_len - 8, len * 8)
  __cry_sha256_sw_compress(h, tail, tail_len >> 6)
  i = 0
  while i < 8
    __cry_store_be32(full, i * 4, raw_load_u32(h, i * 4))
    i += 1
  raw_memcpy(out, full, out_len)
  raw_free(sc)
  0

-> __cry_sha224_digest(data, len, out28) (i64 i64 i64) i64
  iv = raw_malloc(32)
  raw_store_u32(iv, 0, 3238371032)
  raw_store_u32(iv, 4, 914150663)
  raw_store_u32(iv, 8, 812702999)
  raw_store_u32(iv, 12, 4144912697)
  raw_store_u32(iv, 16, 4290775857)
  raw_store_u32(iv, 20, 1750603025)
  raw_store_u32(iv, 24, 1694076839)
  raw_store_u32(iv, 28, 3204075428)
  __cry_sha256_family(data, len, iv, out28, 28)
  raw_free(iv)
  0

-> __cry_sha256_digest(data, len, out32) (i64 i64 i64) i64
  iv = raw_malloc(32)
  __cry_store_iv256(iv)
  __cry_sha256_family(data, len, iv, out32, 32)
  raw_free(iv)
  0

-> __cry_sha512_family(data, len, iv_hex_wv, out, out_len) (i64 i64 i64 i64 i64) i64
  k512 = __cry_state_get(0) + 384
  sc = raw_calloc(1, 1088)
  h = sc
  w = sc + 64
  tail = sc + 704
  full = sc + 960
  __cry_decode_hex_u64_table(h, iv_hex_wv, 8)

  full_blocks = len >> 7
  rem = len - full_blocks * 128
  tail_len = rem < 112 ? 128 : 256
  if rem > 0
    raw_memcpy(tail, data + full_blocks * 128, rem)
  raw_store_u8(tail, rem, 128)
  __cry_store_be64(tail, tail_len - 8, len * 8)

  total_blocks = full_blocks + (tail_len >> 7)
  blk = 0
  while blk < total_blocks
    bp = blk < full_blocks ? (data + blk * 128) : (tail + (blk - full_blocks) * 128)
    i = 0
    while i < 16
      raw_store_u64(w, i * 8, __cry_load_be64(bp, i * 8))
      i += 1
    while i < 80
      w15 = raw_load_u64(w, (i - 15) * 8)
      w2 = raw_load_u64(w, (i - 2) * 8)
      s0 = __cry_rotr64(w15, 1) ^ __cry_rotr64(w15, 8) ^ __rt_lshr64(w15, 7)
      s1 = __cry_rotr64(w2, 19) ^ __cry_rotr64(w2, 61) ^ __rt_lshr64(w2, 6)
      raw_store_u64(w, i * 8, raw_load_u64(w, (i - 16) * 8) + s0 + raw_load_u64(w, (i - 7) * 8) + s1)
      i += 1
    a = raw_load_u64(h, 0)
    b = raw_load_u64(h, 8)
    c = raw_load_u64(h, 16)
    d = raw_load_u64(h, 24)
    e = raw_load_u64(h, 32)
    f = raw_load_u64(h, 40)
    g = raw_load_u64(h, 48)
    hh = raw_load_u64(h, 56)
    i = 0
    while i < 80
      s1 = __cry_rotr64(e, 14) ^ __cry_rotr64(e, 18) ^ __cry_rotr64(e, 41)
      ch = (e & f) ^ ((e ^ -1) & g)
      temp1 = hh + s1 + ch + raw_load_u64(k512, i * 8) + raw_load_u64(w, i * 8)
      s0 = __cry_rotr64(a, 28) ^ __cry_rotr64(a, 34) ^ __cry_rotr64(a, 39)
      maj = (a & b) ^ (a & c) ^ (b & c)
      temp2 = s0 + maj
      hh = g
      g = f
      f = e
      e = d + temp1
      d = c
      c = b
      b = a
      a = temp1 + temp2
      i += 1
    raw_store_u64(h, 0, raw_load_u64(h, 0) + a)
    raw_store_u64(h, 8, raw_load_u64(h, 8) + b)
    raw_store_u64(h, 16, raw_load_u64(h, 16) + c)
    raw_store_u64(h, 24, raw_load_u64(h, 24) + d)
    raw_store_u64(h, 32, raw_load_u64(h, 32) + e)
    raw_store_u64(h, 40, raw_load_u64(h, 40) + f)
    raw_store_u64(h, 48, raw_load_u64(h, 48) + g)
    raw_store_u64(h, 56, raw_load_u64(h, 56) + hh)
    blk += 1

  i = 0
  while i < 8
    __cry_store_be64(full, i * 8, raw_load_u64(h, i * 8))
    i += 1
  raw_memcpy(out, full, out_len)
  raw_free(sc)
  0

-> __cry_sha384_digest(data, len, out48) (i64 i64 i64) i64
  __cry_sha512_family(data, len, wvalue_bits("cbbb9d5dc1059ed8629a292a367cd5079159015a3070dd17152fecd8f70e593967332667ffc00b318eb44a8768581511db0c2e0d64f98fa747b5481dbefa4fa4"), out48, 48)

-> __cry_sha512_digest(data, len, out64) (i64 i64 i64) i64
  __cry_sha512_family(data, len, wvalue_bits("6a09e667f3bcc908bb67ae8584caa73b3c6ef372fe94f82ba54ff53a5f1d36f1510e527fade682d19b05688c2b3e6c1f1f83d9abfb41bd6b5be0cd19137e2179"), out64, 64)

-> __cry_sha512_224_digest(data, len, out28) (i64 i64 i64) i64
  __cry_sha512_family(data, len, wvalue_bits("8c3d37c819544da273e1996689dcd4d61dfab7ae32ff9c82679dd514582f9fcf0f6d2b697bd44da877e36f7304c489423f9d85a86a1d36c81112e6ad91d692a1"), out28, 28)

-> __cry_sha512_256_digest(data, len, out32) (i64 i64 i64) i64
  __cry_sha512_family(data, len, wvalue_bits("22312194fc2bf72c9f555fa3c84c64c22393b86b6f53b151963877195940eabd96283ee2a88effe3be5e1e25538639922b0199fc2c85b8aa0eb72ddc81c52ca2"), out32, 32)

# ---- SHA-3 & SHAKE (Keccak-f[1600]) ----

-> __cry_keccakf1600(st) (i64) i64
  rc_tab = __cry_state_get(0) + 1024
  s00 = raw_load_u64(st, 0)
  s01 = raw_load_u64(st, 8)
  s02 = raw_load_u64(st, 16)
  s03 = raw_load_u64(st, 24)
  s04 = raw_load_u64(st, 32)
  s05 = raw_load_u64(st, 40)
  s06 = raw_load_u64(st, 48)
  s07 = raw_load_u64(st, 56)
  s08 = raw_load_u64(st, 64)
  s09 = raw_load_u64(st, 72)
  s10 = raw_load_u64(st, 80)
  s11 = raw_load_u64(st, 88)
  s12 = raw_load_u64(st, 96)
  s13 = raw_load_u64(st, 104)
  s14 = raw_load_u64(st, 112)
  s15 = raw_load_u64(st, 120)
  s16 = raw_load_u64(st, 128)
  s17 = raw_load_u64(st, 136)
  s18 = raw_load_u64(st, 144)
  s19 = raw_load_u64(st, 152)
  s20 = raw_load_u64(st, 160)
  s21 = raw_load_u64(st, 168)
  s22 = raw_load_u64(st, 176)
  s23 = raw_load_u64(st, 184)
  s24 = raw_load_u64(st, 192)

  rnd = 0
  while rnd < 24
    c0 = s00 ^ s05 ^ s10 ^ s15 ^ s20
    c1 = s01 ^ s06 ^ s11 ^ s16 ^ s21
    c2 = s02 ^ s07 ^ s12 ^ s17 ^ s22
    c3 = s03 ^ s08 ^ s13 ^ s18 ^ s23
    c4 = s04 ^ s09 ^ s14 ^ s19 ^ s24

    d0 = c4 ^ __cry_rotl64(c1, 1)
    d1 = c0 ^ __cry_rotl64(c2, 1)
    d2 = c1 ^ __cry_rotl64(c3, 1)
    d3 = c2 ^ __cry_rotl64(c4, 1)
    d4 = c3 ^ __cry_rotl64(c0, 1)

    s00 = s00 ^ d0
    s05 = s05 ^ d0
    s10 = s10 ^ d0
    s15 = s15 ^ d0
    s20 = s20 ^ d0
    s01 = s01 ^ d1
    s06 = s06 ^ d1
    s11 = s11 ^ d1
    s16 = s16 ^ d1
    s21 = s21 ^ d1
    s02 = s02 ^ d2
    s07 = s07 ^ d2
    s12 = s12 ^ d2
    s17 = s17 ^ d2
    s22 = s22 ^ d2
    s03 = s03 ^ d3
    s08 = s08 ^ d3
    s13 = s13 ^ d3
    s18 = s18 ^ d3
    s23 = s23 ^ d3
    s04 = s04 ^ d4
    s09 = s09 ^ d4
    s14 = s14 ^ d4
    s19 = s19 ^ d4
    s24 = s24 ^ d4

    t = s01
    s01 = __cry_rotl64(s06, 44)
    s06 = __cry_rotl64(s09, 20)
    s09 = __cry_rotl64(s22, 61)
    s22 = __cry_rotl64(s14, 39)
    s14 = __cry_rotl64(s20, 18)
    s20 = __cry_rotl64(s02, 62)
    s02 = __cry_rotl64(s12, 43)
    s12 = __cry_rotl64(s13, 25)
    s13 = __cry_rotl64(s19, 8)
    s19 = __cry_rotl64(s23, 56)
    s23 = __cry_rotl64(s15, 41)
    s15 = __cry_rotl64(s04, 27)
    s04 = __cry_rotl64(s24, 14)
    s24 = __cry_rotl64(s21, 2)
    s21 = __cry_rotl64(s08, 55)
    s08 = __cry_rotl64(s16, 45)
    s16 = __cry_rotl64(s05, 36)
    s05 = __cry_rotl64(s03, 28)
    s03 = __cry_rotl64(s18, 21)
    s18 = __cry_rotl64(s17, 15)
    s17 = __cry_rotl64(s11, 10)
    s11 = __cry_rotl64(s07, 6)
    s07 = __cry_rotl64(s10, 3)
    s10 = __cry_rotl64(t, 1)

    c0 = s00 ^ ((s01 ^ -1) & s02)
    c1 = s01 ^ ((s02 ^ -1) & s03)
    s02 = s02 ^ ((s03 ^ -1) & s04)
    s03 = s03 ^ ((s04 ^ -1) & s00)
    s04 = s04 ^ ((s00 ^ -1) & s01)
    s00 = c0 ^ raw_load_u64(rc_tab, rnd * 8)
    s01 = c1

    c0 = s05 ^ ((s06 ^ -1) & s07)
    c1 = s06 ^ ((s07 ^ -1) & s08)
    s07 = s07 ^ ((s08 ^ -1) & s09)
    s08 = s08 ^ ((s09 ^ -1) & s05)
    s09 = s09 ^ ((s05 ^ -1) & s06)
    s05 = c0
    s06 = c1

    c0 = s10 ^ ((s11 ^ -1) & s12)
    c1 = s11 ^ ((s12 ^ -1) & s13)
    s12 = s12 ^ ((s13 ^ -1) & s14)
    s13 = s13 ^ ((s14 ^ -1) & s10)
    s14 = s14 ^ ((s10 ^ -1) & s11)
    s10 = c0
    s11 = c1

    c0 = s15 ^ ((s16 ^ -1) & s17)
    c1 = s16 ^ ((s17 ^ -1) & s18)
    s17 = s17 ^ ((s18 ^ -1) & s19)
    s18 = s18 ^ ((s19 ^ -1) & s15)
    s19 = s19 ^ ((s15 ^ -1) & s16)
    s15 = c0
    s16 = c1

    c0 = s20 ^ ((s21 ^ -1) & s22)
    c1 = s21 ^ ((s22 ^ -1) & s23)
    s22 = s22 ^ ((s23 ^ -1) & s24)
    s23 = s23 ^ ((s24 ^ -1) & s20)
    s24 = s24 ^ ((s20 ^ -1) & s21)
    s20 = c0
    s21 = c1
    rnd += 1

  raw_store_u64(st, 0, s00)
  raw_store_u64(st, 8, s01)
  raw_store_u64(st, 16, s02)
  raw_store_u64(st, 24, s03)
  raw_store_u64(st, 32, s04)
  raw_store_u64(st, 40, s05)
  raw_store_u64(st, 48, s06)
  raw_store_u64(st, 56, s07)
  raw_store_u64(st, 64, s08)
  raw_store_u64(st, 72, s09)
  raw_store_u64(st, 80, s10)
  raw_store_u64(st, 88, s11)
  raw_store_u64(st, 96, s12)
  raw_store_u64(st, 104, s13)
  raw_store_u64(st, 112, s14)
  raw_store_u64(st, 120, s15)
  raw_store_u64(st, 128, s16)
  raw_store_u64(st, 136, s17)
  raw_store_u64(st, 144, s18)
  raw_store_u64(st, 152, s19)
  raw_store_u64(st, 160, s20)
  raw_store_u64(st, 168, s21)
  raw_store_u64(st, 176, s22)
  raw_store_u64(st, 184, s23)
  raw_store_u64(st, 192, s24)
  0

-> __cry_keccak_sponge(data, len, rate, pad, out, outlen) (i64 i64 i64 i64 i64 i64) i64
  st = raw_calloc(1, 200)
  rate_words = rate >> 3
  dp = data
  rem_len = len
  while rem_len >= rate
    i = 0
    while i < rate_words
      raw_store_u64(st, i * 8, raw_load_u64(st, i * 8) ^ raw_load_u64(dp, i * 8))
      i += 1
    __cry_keccakf1600(st)
    dp += rate
    rem_len -= rate
  rem_words = rem_len >> 3
  i = 0
  while i < rem_words
    raw_store_u64(st, i * 8, raw_load_u64(st, i * 8) ^ raw_load_u64(dp, i * 8))
    i += 1
  bi = rem_words * 8
  while bi < rem_len
    raw_store_u8(st, bi, raw_load_u8(st, bi) ^ raw_load_u8(dp, bi))
    bi += 1
  raw_store_u8(st, rem_len, raw_load_u8(st, rem_len) ^ pad)
  raw_store_u8(st, rate - 1, raw_load_u8(st, rate - 1) ^ 128)
  __cry_keccakf1600(st)
  op = out
  ol = outlen
  while ol > rate
    raw_memcpy(op, st, rate)
    op += rate
    ol -= rate
    __cry_keccakf1600(st)
  if ol > 0
    raw_memcpy(op, st, ol)
  raw_free(st)
  0

# ---- Digest Public Entry Points ----

-> __cry_digest_run(data_wv, kind, out_buf) (i64 i64 i64) i64
  sc = raw_calloc(1, 32)
  __cry_input_data(data_wv, sc, sc + 8, sc + 16)
  ptr = raw_load_u64(sc, 8)
  len = raw_load_u64(sc, 16)
  dlen = 0
  if kind == 1
    __cry_md5_digest(ptr, len, out_buf)
    dlen = 16
  elsif kind == 2
    __cry_sha1_digest(ptr, len, out_buf)
    dlen = 20
  elsif kind == 3
    __cry_sha224_digest(ptr, len, out_buf)
    dlen = 28
  elsif kind == 4
    __cry_sha256_digest(ptr, len, out_buf)
    dlen = 32
  elsif kind == 5
    __cry_sha384_digest(ptr, len, out_buf)
    dlen = 48
  elsif kind == 6
    __cry_sha512_digest(ptr, len, out_buf)
    dlen = 64
  elsif kind == 7
    __cry_sha512_224_digest(ptr, len, out_buf)
    dlen = 28
  elsif kind == 8
    __cry_sha512_256_digest(ptr, len, out_buf)
    dlen = 32
  raw_free(sc)
  dlen

-> __cry_digest_bytes_entry(data_wv, kind) (i64 i64) i64
  buf = raw_malloc(64)
  dlen = __cry_digest_run(data_wv, kind, buf)
  res = ccall_nobox("w_bytes_from_data", buf ## i64, dlen ## i64) ## i64
  raw_free(buf)
  res

-> __cry_digest_hex_entry(data_wv, kind) (i64 i64) i64
  buf = raw_malloc(64)
  dlen = __cry_digest_run(data_wv, kind, buf)
  res = __cry_hex_from_bytes(buf, dlen)
  raw_free(buf)
  res

-> __cry_md5_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_md5_bytes")
  __cry_digest_bytes_entry(data, 1)

-> __cry_md5_hex(data) (i64) i64
  Tungsten.export!("w_crypto_md5_hex")
  __cry_digest_hex_entry(data, 1)

-> __cry_sha1_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha1_bytes")
  __cry_digest_bytes_entry(data, 2)

-> __cry_sha1_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha1_hex")
  __cry_digest_hex_entry(data, 2)

-> __cry_sha224_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha224_bytes")
  __cry_digest_bytes_entry(data, 3)

-> __cry_sha224_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha224_hex")
  __cry_digest_hex_entry(data, 3)

-> __cry_sha256_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha256_bytes")
  __cry_digest_bytes_entry(data, 4)

-> __cry_sha256_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha256_hex")
  __cry_digest_hex_entry(data, 4)

-> __cry_sha384_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha384_bytes")
  __cry_digest_bytes_entry(data, 5)

-> __cry_sha384_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha384_hex")
  __cry_digest_hex_entry(data, 5)

-> __cry_sha512_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha512_bytes")
  __cry_digest_bytes_entry(data, 6)

-> __cry_sha512_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha512_hex")
  __cry_digest_hex_entry(data, 6)

-> __cry_sha512_224_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha512_224_bytes")
  __cry_digest_bytes_entry(data, 7)

-> __cry_sha512_224_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha512_224_hex")
  __cry_digest_hex_entry(data, 7)

-> __cry_sha512_256_bytes(data) (i64) i64
  Tungsten.export!("w_crypto_sha512_256_bytes")
  __cry_digest_bytes_entry(data, 8)

-> __cry_sha512_256_hex(data) (i64) i64
  Tungsten.export!("w_crypto_sha512_256_hex")
  __cry_digest_hex_entry(data, 8)

-> __cry_sha3_mdlen(bits_v) (i64) i64
  bits = ccall_nobox("w_to_i64", bits_v ## i64) ## i64
  if bits == 224
    return 28
  if bits == 256
    return 32
  if bits == 384
    return 48
  if bits == 512
    return 64
  __rt_raise(wvalue_bits("Crypto:SHA3: bits must be 224, 256, 384, or 512"))

-> __cry_sha3_bytes(data, bits_v) (i64 i64) i64
  Tungsten.export!("w_crypto_sha3_bytes")
  mdlen = __cry_sha3_mdlen(bits_v)
  sc = raw_calloc(1, 96)
  __cry_input_data(data, sc, sc + 8, sc + 16)
  __cry_keccak_sponge(raw_load_u64(sc, 8), raw_load_u64(sc, 16), 200 - 2 * mdlen, 6, sc + 32, mdlen)
  res = ccall_nobox("w_bytes_from_data", (sc + 32) ## i64, mdlen ## i64) ## i64
  raw_free(sc)
  res

-> __cry_sha3_hex(data, bits_v) (i64 i64) i64
  Tungsten.export!("w_crypto_sha3_hex")
  mdlen = __cry_sha3_mdlen(bits_v)
  sc = raw_calloc(1, 96)
  __cry_input_data(data, sc, sc + 8, sc + 16)
  __cry_keccak_sponge(raw_load_u64(sc, 8), raw_load_u64(sc, 16), 200 - 2 * mdlen, 6, sc + 32, mdlen)
  res = __cry_hex_from_bytes(sc + 32, mdlen)
  raw_free(sc)
  res

-> __cry_shake_bytes(data, bits_v, outlen_v) (i64 i64 i64) i64
  Tungsten.export!("w_crypto_shake_bytes")
  bits = ccall_nobox("w_to_i64", bits_v ## i64) ## i64
  outlen = ccall_nobox("w_to_i64", outlen_v ## i64) ## i64
  if bits != 128 && bits != 256
    __rt_raise(wvalue_bits("Crypto:SHAKE: bits must be 128 or 256"))
  if outlen < 0 || outlen > 2147483647
    __rt_raise(wvalue_bits("Crypto:SHAKE: outlen out of range"))
  sc = raw_calloc(1, 32)
  __cry_input_data(data, sc, sc + 8, sc + 16)
  out = ccall_nobox("w_bytes_new", outlen ## i64) ## i64
  if outlen > 0
    a = __rt_as_array(out)
    rate = bits == 256 ? 136 : 168
    __cry_keccak_sponge(raw_load_u64(sc, 8), raw_load_u64(sc, 16), rate, 31, raw_load_u64(a, 16), outlen)
  raw_free(sc)
  out

-> __cry_shake_hex(data, bits_v, outlen_v) (i64 i64 i64) i64
  Tungsten.export!("w_crypto_shake_hex")
  bits = ccall_nobox("w_to_i64", bits_v ## i64) ## i64
  outlen = ccall_nobox("w_to_i64", outlen_v ## i64) ## i64
  if bits != 128 && bits != 256
    __rt_raise(wvalue_bits("Crypto:SHAKE: bits must be 128 or 256"))
  if outlen < 0 || outlen > 1073741823
    __rt_raise(wvalue_bits("Crypto:SHAKE: outlen out of range"))
  sc = raw_calloc(1, 32)
  __cry_input_data(data, sc, sc + 8, sc + 16)
  buf = raw_malloc(outlen > 0 ? outlen : 1)
  rate = bits == 256 ? 136 : 168
  __cry_keccak_sponge(raw_load_u64(sc, 8), raw_load_u64(sc, 16), rate, 31, buf, outlen)
  raw_free(sc)
  res = __cry_hex_from_bytes(buf, outlen)
  raw_free(buf)
  res

# ---- CRC-32 & CRC-32C ----

-> __cry_crc32_run(data_wv, castagnoli) (i64 i64) i64
  st = __cry_state_get(0)
  tab = castagnoli != 0 ? (st + 2752) : (st + 1728)
  sc = raw_calloc(1, 32)
  __cry_input_data(data_wv, sc, sc + 8, sc + 16)
  p = raw_load_u64(sc, 8)
  n = raw_load_u64(sc, 16)
  crc = 4294967295
  i = 0
  while i < n
    idx = (crc ^ raw_load_u8(p, i)) & 255
    crc = raw_load_u32(tab, idx * 4) ^ ((crc >> 8) & 16777215)
    i += 1
  raw_free(sc)
  __rt_box_int((crc ^ 4294967295) & 4294967295)

-> __cry_crc32(data) (i64) i64
  Tungsten.export!("w_crypto_crc32")
  __cry_crc32_run(data, 0)

-> __cry_crc32c(data) (i64) i64
  Tungsten.export!("w_crypto_crc32c")
  __cry_crc32_run(data, 1)

# ---- AES-GCM (128 & 256-bit key, 12-byte nonce, 16-byte tag) ----
# WAesKey layout (256 bytes):
#   +0..+239: rk[15][16]
#   +240:     nrounds (i64)

-> __cry_aes_xtime(x) (i64) i64
  (((x << 1) ^ (((x >> 7) & 1) * 27)) & 255)

-> __cry_aes_key_expand(key, keylen, ks) (i64 i64 i64) i64
  st = __cry_state_get(0)
  sbox = st + 1472
  nk = keylen >> 2
  nr = nk + 6
  raw_memcpy(ks, key, keylen)
  # rcon[0..14]: 01 02 04 08 10 20 40 80 1b 36 6c d8 ab 4d 9a
  rcon_p = st + 3792
  total_words = 4 * (nr + 1)
  i = nk
  while i < total_words
    prev = ks + (i - 1) * 4
    t0 = raw_load_u8(prev, 0)
    t1 = raw_load_u8(prev, 1)
    t2 = raw_load_u8(prev, 2)
    t3 = raw_load_u8(prev, 3)
    if (i % nk) == 0
      rc = raw_load_u8(rcon_p, (i / nk) - 1)
      u0 = raw_load_u8(sbox, t1) ^ rc
      u1 = raw_load_u8(sbox, t2)
      u2 = raw_load_u8(sbox, t3)
      u3 = raw_load_u8(sbox, t0)
      t0 = u0
      t1 = u1
      t2 = u2
      t3 = u3
    elsif nk > 6 && (i % nk) == 4
      t0 = raw_load_u8(sbox, t0)
      t1 = raw_load_u8(sbox, t1)
      t2 = raw_load_u8(sbox, t2)
      t3 = raw_load_u8(sbox, t3)
    src = ks + (i - nk) * 4
    dst = ks + i * 4
    raw_store_u8(dst, 0, raw_load_u8(src, 0) ^ t0)
    raw_store_u8(dst, 1, raw_load_u8(src, 1) ^ t1)
    raw_store_u8(dst, 2, raw_load_u8(src, 2) ^ t2)
    raw_store_u8(dst, 3, raw_load_u8(src, 3) ^ t3)
    i += 1
  raw_store_u64(ks, 240, nr)
  0

-> __cry_aes_encrypt_block(ks, in_blk, out_blk, scratch32) (i64 i64 i64 i64) i64
  sbox = __cry_state_get(0) + 1472
  s = scratch32
  t = scratch32 + 16
  nr = raw_load_u64(ks, 240)
  raw_store_u64(s, 0, raw_load_u64(in_blk, 0) ^ raw_load_u64(ks, 0))
  raw_store_u64(s, 8, raw_load_u64(in_blk, 8) ^ raw_load_u64(ks, 8))
  rnd = 1
  while rnd <= nr
    c = 0
    while c < 4
      r = 0
      while r < 4
        raw_store_u8(t, 4 * c + r, raw_load_u8(sbox, raw_load_u8(s, 4 * ((c + r) & 3) + r)))
        r += 1
      c += 1
    if rnd < nr
      c = 0
      while c < 4
        a0 = raw_load_u8(t, 4 * c)
        a1 = raw_load_u8(t, 4 * c + 1)
        a2 = raw_load_u8(t, 4 * c + 2)
        a3 = raw_load_u8(t, 4 * c + 3)
        x0 = __cry_aes_xtime(a0)
        x1 = __cry_aes_xtime(a1)
        x2 = __cry_aes_xtime(a2)
        x3 = __cry_aes_xtime(a3)
        raw_store_u8(s, 4 * c + 0, x0 ^ x1 ^ a1 ^ a2 ^ a3)
        raw_store_u8(s, 4 * c + 1, a0 ^ x1 ^ x2 ^ a2 ^ a3)
        raw_store_u8(s, 4 * c + 2, a0 ^ a1 ^ x2 ^ x3 ^ a3)
        raw_store_u8(s, 4 * c + 3, x0 ^ a0 ^ a1 ^ a2 ^ x3)
        c += 1
    else
      raw_memcpy(s, t, 16)
    rk = ks + rnd * 16
    raw_store_u64(s, 0, raw_load_u64(s, 0) ^ raw_load_u64(rk, 0))
    raw_store_u64(s, 8, raw_load_u64(s, 8) ^ raw_load_u64(rk, 8))
    rnd += 1
  raw_memcpy(out_blk, s, 16)
  0

-> __cry_ghash_mul(x16, h16) (i64 i64) i64
  # 64-bit big-endian polynomial multiply in GF(2^128) (NIST SP 800-38D)
  xh = __cry_load_be64(x16, 0)
  xl = __cry_load_be64(x16, 8)
  vh = __cry_load_be64(h16, 0)
  vl = __cry_load_be64(h16, 8)
  zh = 0
  zl = 0
  # GF(2^128) reduction poly R = 0xE100000000000000 signed i64 = -2233785415175766016
  r_poly = -2233785415175766016
  i = 0
  while i < 64
    if (__rt_lshr64(xh, 63 - i) & 1) != 0
      zh = zh ^ vh
      zl = zl ^ vl
    lsb = vl & 1
    vl = __rt_lshr64(vl, 1) | ((vh & 1) << 63)
    vh = __rt_lshr64(vh, 1)
    if lsb != 0
      vh = vh ^ r_poly
    i += 1
  i = 0
  while i < 64
    if (__rt_lshr64(xl, 63 - i) & 1) != 0
      zh = zh ^ vh
      zl = zl ^ vl
    lsb = vl & 1
    vl = __rt_lshr64(vl, 1) | ((vh & 1) << 63)
    vh = __rt_lshr64(vh, 1)
    if lsb != 0
      vh = vh ^ r_poly
    i += 1
  __cry_store_be64(x16, 0, zh)
  __cry_store_be64(x16, 8, zl)
  0

-> __cry_ghash_absorb(y16, h16, data, len) (i64 i64 i64 i64) i64
  dp = data
  rem = len
  while rem >= 16
    raw_store_u64(y16, 0, raw_load_u64(y16, 0) ^ raw_load_u64(dp, 0))
    raw_store_u64(y16, 8, raw_load_u64(y16, 8) ^ raw_load_u64(dp, 8))
    __cry_ghash_mul(y16, h16)
    dp += 16
    rem -= 16
  if rem > 0
    i = 0
    while i < rem
      raw_store_u8(y16, i, raw_load_u8(y16, i) ^ raw_load_u8(dp, i))
      i += 1
    __cry_ghash_mul(y16, h16)
  0

-> __cry_aes_gcm_ctr(ks, nonce12, in_p, len, out_p, sc64) (i64 i64 i64 i64 i64 i64) i64
  ctr = sc64
  ks_blk = sc64 + 16
  aes_sc = sc64 + 32
  raw_memcpy(ctr, nonce12, 12)
  c = 2
  off = 0
  while off < len
    __cry_store_be32(ctr, 12, c)
    c = (c + 1) & 4294967295
    __cry_aes_encrypt_block(ks, ctr, ks_blk, aes_sc)
    chunk = (len - off) < 16 ? (len - off) : 16
    if chunk == 16
      raw_store_u64(out_p, off, raw_load_u64(in_p, off) ^ raw_load_u64(ks_blk, 0))
      raw_store_u64(out_p, off + 8, raw_load_u64(in_p, off + 8) ^ raw_load_u64(ks_blk, 8))
    else
      i = 0
      while i < chunk
        raw_store_u8(out_p, off + i, raw_load_u8(in_p, off + i) ^ raw_load_u8(ks_blk, i))
        i += 1
    off += 16
  0

-> __cry_aes_gcm_tag(ks, h16, nonce12, aad, alen, ct, clen, tag16, sc128) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  y = sc128
  j0 = sc128 + 16
  ej0 = sc128 + 32
  lenblk = sc128 + 48
  aes_sc = sc128 + 64
  raw_memset(y, 0, 16)
  __cry_ghash_absorb(y, h16, aad, alen)
  __cry_ghash_absorb(y, h16, ct, clen)
  __cry_store_be64(lenblk, 0, alen * 8)
  __cry_store_be64(lenblk, 8, clen * 8)
  raw_store_u64(y, 0, raw_load_u64(y, 0) ^ raw_load_u64(lenblk, 0))
  raw_store_u64(y, 8, raw_load_u64(y, 8) ^ raw_load_u64(lenblk, 8))
  __cry_ghash_mul(y, h16)
  raw_memcpy(j0, nonce12, 12)
  raw_store_u32(j0, 12, 0)
  raw_store_u8(j0, 15, 1)
  __cry_aes_encrypt_block(ks, j0, ej0, aes_sc)
  raw_store_u64(tag16, 0, raw_load_u64(y, 0) ^ raw_load_u64(ej0, 0))
  raw_store_u64(tag16, 8, raw_load_u64(y, 8) ^ raw_load_u64(ej0, 8))
  0

-> __cry_aes_gcm_seal(key_v, nonce_v, pt_v, aad_v) (i64 i64 i64 i64) i64
  Tungsten.export!("w_crypto_aes_gcm_seal")
  ws = raw_calloc(1, 640)
  # 4 * 24-byte input descriptors at ws+0..+95
  __cry_input_data(key_v, ws + 0, ws + 8, ws + 16)
  __cry_input_data(nonce_v, ws + 24, ws + 32, ws + 40)
  __cry_input_data(pt_v, ws + 48, ws + 56, ws + 64)
  __cry_input_data(aad_v, ws + 72, ws + 80, ws + 88)
  key = raw_load_u64(ws, 8)
  keylen = raw_load_u64(ws, 16)
  nonce = raw_load_u64(ws, 32)
  noncelen = raw_load_u64(ws, 40)
  pt = raw_load_u64(ws, 56)
  ptlen = raw_load_u64(ws, 64)
  aad = raw_load_u64(ws, 80)
  aadlen = raw_load_u64(ws, 88)
  if keylen != 16 && keylen != 32
    raw_free(ws)
    __rt_raise(wvalue_bits("Crypto:AES.gcm: key must be 16 or 32 bytes"))
  if noncelen != 12
    raw_free(ws)
    __rt_raise(wvalue_bits("Crypto:AES.gcm: nonce must be 12 bytes"))

  out_wv = ccall_nobox("w_array_new_uninit_sized", 8 ## i64, (ptlen + 16) ## i64) ## i64
  out_p = raw_load_u64(__rt_as_array(out_wv), 16)
  ks = ws + 128
  zero16 = ws + 384
  h16 = ws + 400
  sc128 = ws + 432
  __cry_aes_key_expand(key, keylen, ks)
  __cry_aes_encrypt_block(ks, zero16, h16, sc128)
  __cry_aes_gcm_ctr(ks, nonce, pt, ptlen, out_p, sc128)
  __cry_aes_gcm_tag(ks, h16, nonce, aad, aadlen, out_p, ptlen, out_p + ptlen, sc128)
  raw_free(ws)
  out_wv

-> __cry_aes_gcm_open(key_v, nonce_v, sealed_v, aad_v) (i64 i64 i64 i64) i64
  Tungsten.export!("w_crypto_aes_gcm_open")
  ws = raw_calloc(1, 640)
  __cry_input_data(key_v, ws + 0, ws + 8, ws + 16)
  __cry_input_data(nonce_v, ws + 24, ws + 32, ws + 40)
  __cry_input_data(sealed_v, ws + 48, ws + 56, ws + 64)
  __cry_input_data(aad_v, ws + 72, ws + 80, ws + 88)
  key = raw_load_u64(ws, 8)
  keylen = raw_load_u64(ws, 16)
  nonce = raw_load_u64(ws, 32)
  noncelen = raw_load_u64(ws, 40)
  sealed = raw_load_u64(ws, 56)
  slen = raw_load_u64(ws, 64)
  aad = raw_load_u64(ws, 80)
  aadlen = raw_load_u64(ws, 88)
  if keylen != 16 && keylen != 32
    raw_free(ws)
    __rt_raise(wvalue_bits("Crypto:AES.gcm: key must be 16 or 32 bytes"))
  if noncelen != 12
    raw_free(ws)
    __rt_raise(wvalue_bits("Crypto:AES.gcm: nonce must be 12 bytes"))
  if slen < 16
    raw_free(ws)
    __rt_raise(wvalue_bits("Crypto:AES.gcm: ciphertext too short for tag"))

  clen = slen - 16
  ks = ws + 128
  zero16 = ws + 384
  h16 = ws + 400
  expect16 = ws + 416
  sc128 = ws + 432
  __cry_aes_key_expand(key, keylen, ks)
  __cry_aes_encrypt_block(ks, zero16, h16, sc128)
  __cry_aes_gcm_tag(ks, h16, nonce, aad, aadlen, sealed, clen, expect16, sc128)
  diff = 0
  i = 0
  while i < 16
    diff = diff | (raw_load_u8(expect16, i) ^ raw_load_u8(sealed, clen + i))
    i += 1
  if diff != 0
    raw_free(ws)
    __rt_raise(wvalue_bits("Crypto:AES.gcm: authentication failed"))

  out_wv = ccall_nobox("w_array_new_uninit_sized", 8 ## i64, (clen > 0 ? clen : 1) ## i64) ## i64
  a = __rt_as_array(out_wv)
  raw_store_u32(a, 8, clen)
  __cry_aes_gcm_ctr(ks, nonce, sealed, clen, raw_load_u64(a, 16), sc128)
  raw_free(ws)
  out_wv

# ---- UUID v1..v8 & Parsing / Formatting ----

-> __cry_uuid_parse_bytes(text, len, out16) (i64 i64 i64) i64
  p = text
  rem = len
  if rem >= 9 && __rt_strncasecmp_lit(p, wvalue_bits("urn:uuid:"), 9) == 0
    p += 9
    rem -= 9
  if rem == 36
    if raw_load_u8(p, 8) != 45 || raw_load_u8(p, 13) != 45 || raw_load_u8(p, 18) != 45 || raw_load_u8(p, 23) != 45
      return 0
    bi = 0
    i = 0
    while i < 36
      if raw_load_u8(p, i) == 45
        i += 1
      else
        if i + 1 >= 36
          return 0
        hi = __cry_hex_nib(raw_load_u8(p, i))
        lo = __cry_hex_nib(raw_load_u8(p, i + 1))
        if hi < 0 || lo < 0 || bi >= 16
          return 0
        raw_store_u8(out16, bi, (hi << 4) | lo)
        bi += 1
        i += 2
    return bi == 16 ? 1 : 0
  if rem == 32
    bi = 0
    while bi < 16
      hi = __cry_hex_nib(raw_load_u8(p, bi * 2))
      lo = __cry_hex_nib(raw_load_u8(p, bi * 2 + 1))
      if hi < 0 || lo < 0
        return 0
      raw_store_u8(out16, bi, (hi << 4) | lo)
      bi += 1
    return 1
  0

-> __cry_uuid_from_bytes(bytes16) (i64) i64
  copy = raw_malloc(16)
  raw_memcpy(copy, bytes16, 16)
  __rt_box_ptr(copy, 13)

-> __cry_uuid_ptr(uuid) (i64) i64
  if __rt_is_uuid?(uuid) == 0
    __rt_raise(wvalue_bits("expected UUID"))
  __rt_unbox_ptr(uuid)

-> __cry_uuid_arg_bytes(uuid, out16) (i64 i64) i64
  if __rt_is_uuid?(uuid) != 0
    raw_memcpy(out16, __rt_unbox_ptr(uuid), 16)
    return 0
  if __rt_is_rope?(uuid) != 0 || __rt_is_stringy?(uuid) != 0
    sc = raw_calloc(1, 32)
    __rt_str_data_into(uuid, sc, sc + 8, sc + 16)
    ok = __cry_uuid_parse_bytes(raw_load_u64(sc, 8), raw_load_u64(sc, 16), out16)
    raw_free(sc)
    if ok != 0
      return 0
  __rt_raise(wvalue_bits("UUID namespace must be a UUID or UUID string"))

-> __cry_uuid_from_hex(hex_ptr) (i64) i64
  Tungsten.export!("w_uuid_from_hex", "i64(ptr)")
  sc = raw_malloc(16)
  if __cry_uuid_parse_bytes(hex_ptr, __rt_cstr_len(hex_ptr), sc) == 0
    raw_free(sc)
    __rt_raise(wvalue_bits("invalid UUID"))
  res = __cry_uuid_from_bytes(sc)
  raw_free(sc)
  res

-> __cry_uuid_parse(text) (i64) i64
  Tungsten.export!("w_uuid_parse")
  if __rt_is_uuid?(text) != 0
    return text
  sc = raw_calloc(1, 48)
  __rt_str_data_into(text, sc, sc + 8, sc + 16)
  ok = __cry_uuid_parse_bytes(raw_load_u64(sc, 8), raw_load_u64(sc, 16), sc + 32)
  if ok == 0
    raw_free(sc)
    __rt_raise(wvalue_bits("invalid UUID"))
  res = __cry_uuid_from_bytes(sc + 32)
  raw_free(sc)
  res

-> __cry_uuid_byte(uuid, index) (i64 i64) i64
  Tungsten.export!("w_uuid_byte")
  p = __cry_uuid_ptr(uuid)
  i = ccall_nobox("w_to_i64", index ## i64) ## i64
  if i < 0 || i >= 16
    return 0
  __rt_box_int(raw_load_u8(p, i))

-> __cry_uuid_to_s(uuid) (i64) i64
  Tungsten.export!("w_uuid_to_s")
  bytes = __cry_uuid_ptr(uuid)
  hex_tab = __cry_state_get(0) + 3776
  buf = raw_malloc(40)
  bi = 0
  i = 0
  while i < 16
    if i == 4 || i == 6 || i == 8 || i == 10
      raw_store_u8(buf, bi, 45)
      bi += 1
    b = raw_load_u8(bytes, i)
    raw_store_u8(buf, bi, raw_load_u8(hex_tab, (b >> 4) & 15))
    raw_store_u8(buf, bi + 1, raw_load_u8(hex_tab, b & 15))
    bi += 2
    i += 1
  raw_store_u8(buf, 36, 0)
  res = ccall_nobox("w_rt_string_n_known_ascii", buf ## i64, 36 ## i64, 1 ## i64) ## i64
  raw_free(buf)
  res

-> __cry_uuid_ns_make(b3) (i64) i64
  ns = raw_malloc(16)
  if b3 < 0
    raw_memset(ns, 0, 16)
  else
    raw_store_u8(ns, 0, 107)
    raw_store_u8(ns, 1, 167)
    raw_store_u8(ns, 2, 184)
    raw_store_u8(ns, 3, b3)
    raw_store_u8(ns, 4, 157)
    raw_store_u8(ns, 5, 173)
    raw_store_u8(ns, 6, 17)
    raw_store_u8(ns, 7, 209)
    raw_store_u8(ns, 8, 128)
    raw_store_u8(ns, 9, 180)
    raw_store_u8(ns, 10, 0)
    raw_store_u8(ns, 11, 192)
    raw_store_u8(ns, 12, 79)
    raw_store_u8(ns, 13, 212)
    raw_store_u8(ns, 14, 48)
    raw_store_u8(ns, 15, 200)
  __rt_box_ptr(ns, 13)

-> __cry_uuid_ns_nil
  Tungsten.export!("w_uuid_namespace_nil")
  wvalue_from_bits(__cry_uuid_ns_make(-1))

-> __cry_uuid_ns_dns
  Tungsten.export!("w_uuid_namespace_dns")
  wvalue_from_bits(__cry_uuid_ns_make(16))

-> __cry_uuid_ns_url
  Tungsten.export!("w_uuid_namespace_url")
  wvalue_from_bits(__cry_uuid_ns_make(17))

-> __cry_uuid_ns_oid
  Tungsten.export!("w_uuid_namespace_oid")
  wvalue_from_bits(__cry_uuid_ns_make(18))

-> __cry_uuid_ns_x500
  Tungsten.export!("w_uuid_namespace_x500")
  wvalue_from_bits(__cry_uuid_ns_make(20))

-> __cry_uuid_set_ver_var(bytes16, version) (i64 i64) i64
  raw_store_u8(bytes16, 6, (raw_load_u8(bytes16, 6) & 15) | (version << 4))
  raw_store_u8(bytes16, 8, (raw_load_u8(bytes16, 8) & 63) | 128)
  0

fn __cry_clock_gettime(clk, ts) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %c = trunc i64 %clk to i32
      %p = inttoptr i64 %ts to ptr
      %r = call i32 @clock_gettime(i32 %c, ptr %p)
      %rx = sext i32 %r to i64
      ret i64 %rx
  IR

# UUID epoch offset (0x01B21DD213814000 = 122192928000000000)
-> __cry_uuid_100ns_now(dummy) (i64) i64
  ts = stack_alloc(16)
  __cry_clock_gettime(0, ts)
  sec = raw_load_u64(ts, 0)
  nsec = raw_load_u64(ts, 8)
  122192928000000000 + sec * 10000000 + nsec / 100

-> __cry_unix_ms_now(dummy) (i64) i64
  ts = stack_alloc(16)
  __cry_clock_gettime(0, ts)
  sec = raw_load_u64(ts, 0)
  nsec = raw_load_u64(ts, 8)
  sec * 1000 + nsec / 1000000

-> __cry_uuid_ts_from_unix_ms(ms) (i64) i64
  off = 122192928000000000
  if ms >= 0
    return off + ms * 10000
  delta = (0 - ms) * 10000
  off > delta ? (off - delta) : 0

-> __cry_uuid_ts_from_unix_sec(sec) (f64) i64
  off = 122192928000000000
  if sec >= ~0.0
    return off + ((sec * ~10000000.0) ## i64)
  delta = ((~0.0 - sec) * ~10000000.0) ## i64
  off > delta ? (off - delta) : 0

-> __cry_uuid_ts_from_int(val) (i64) i64
  if val >= 122192928000000000
    return val
  if val >= 1000000000000 || val <= -1000000000000
    return __cry_uuid_ts_from_unix_ms(val)
  __cry_uuid_ts_from_unix_sec(val ## f64)

-> __cry_uuid_ts_from_val(val, out_ts_slot) (i64 i64) i64
  if val == 0
    return 0
  if __rt_is_instant?(val) != 0
    raw_store_u64(out_ts_slot, 0, __cry_uuid_ts_from_unix_ms(__rt_unbox_instant(val)))
    return 1
  if __rt_is_int?(val) != 0 || __rt_is_bigint?(val) != 0
    raw_store_u64(out_ts_slot, 0, __cry_uuid_ts_from_int(ccall_nobox("w_to_i64", val ## i64) ## i64))
    return 1
  if __rt_is_double?(val) != 0
    raw_store_u64(out_ts_slot, 0, __cry_uuid_ts_from_unix_sec(__rt_unbox_f64(val)))
    return 1
  0

-> __cry_uuid_parse_mac_text(s, len, node6) (i64 i64 i64) i64
  hex12 = raw_malloc(16)
  n = 0
  i = 0
  while i < len
    c = raw_load_u8(s, i)
    if c != 58 && c != 45 && c != 46
      if __cry_hex_nib(c) < 0 || n >= 12
        raw_free(hex12)
        return 0
      raw_store_u8(hex12, n, c)
      n += 1
    i += 1
  if n != 12
    raw_free(hex12)
    return 0
  i = 0
  while i < 6
    hi = __cry_hex_nib(raw_load_u8(hex12, i * 2))
    lo = __cry_hex_nib(raw_load_u8(hex12, i * 2 + 1))
    raw_store_u8(node6, i, (hi << 4) | lo)
    i += 1
  raw_free(hex12)
  1

-> __cry_uuid_node_from_val(val, node6) (i64 i64) i64
  if val == 0
    return 0
  if __rt_is_mac?(val) != 0
    # WNetAddr: bytes at +4
    raw_memcpy(node6, __rt_unbox_ptr(val) + 4, 6)
    return 1
  if __rt_is_bytes?(val) != 0
    a = __rt_as_array(val)
    if raw_load_i32(a, 8) != 6
      __rt_raise(wvalue_bits("UUID.v1/v2: MAC byte array must be exactly 6 bytes"))
    raw_memcpy(node6, raw_load_u64(a, 16) + raw_load_i32(a, 4), 6)
    return 1
  if __rt_is_array?(val) != 0
    a = __rt_as_array(val)
    if raw_load_i32(a, 8) != 6
      __rt_raise(wvalue_bits("UUID.v1/v2: MAC array must be exactly 6 bytes"))
    eb = (raw_load_u8(a, 1) << 56) >> 56
    st_idx = raw_load_i32(a, 4)
    sl = raw_load_u64(a, 16)
    i = 0
    while i < 6
      bv = 0
      if eb == 65
        bv = ccall_nobox("w_to_i64", raw_load_u64(sl, (st_idx + i) * 8) ## i64) ## i64
      elsif eb == 64 || eb == 66
        bv = raw_load_u64(sl, (st_idx + i) * 8)
      elsif eb == 8 || eb == 108
        bv = raw_load_u8(sl, st_idx + i)
      else
        __rt_raise(wvalue_bits("UUID.v1/v2: unsupported MAC array element width"))
      if bv < 0 || bv > 255
        __rt_raise(wvalue_bits("UUID.v1/v2: MAC byte out of range"))
      raw_store_u8(node6, i, bv)
      i += 1
    return 1
  if __rt_is_rope?(val) != 0 || __rt_is_stringy?(val) != 0
    sc = raw_calloc(1, 32)
    __rt_str_data_into(val, sc, sc + 8, sc + 16)
    ok = __cry_uuid_parse_mac_text(raw_load_u64(sc, 8), raw_load_u64(sc, 16), node6)
    raw_free(sc)
    return ok
  0

-> __cry_uuid_opt_get(options, sym_wv) (i64 i64) i64
  if __rt_is_hash?(options) == 0
    return 0
  ccall_nobox("w_hash_get", options ## i64, sym_wv ## i64) ## i64

-> __cry_uuid_opt_any3(options, s1, s2, s3) (i64 i64 i64 i64) i64
  v = __cry_uuid_opt_get(options, s1)
  if v != 0
    return v
  if s2 != 0
    v = __cry_uuid_opt_get(options, s2)
    if v != 0
      return v
  if s3 != 0
    v = __cry_uuid_opt_get(options, s3)
    if v != 0
      return v
  0

-> __cry_uuid_time_fields(options, out_ts_slot, out_seq_slot, node6) (i64 i64 i64 i64) i64
  time_v = 0
  node_v = 0
  sc = raw_calloc(1, 32)
  if __rt_is_hash?(options) != 0
    time_v = __cry_uuid_opt_any3(options, wvalue_bits("time") | 1, wvalue_bits("at") | 1, wvalue_bits("timestamp") | 1)
    node_v = __cry_uuid_opt_any3(options, wvalue_bits("mac") | 1, wvalue_bits("node") | 1, 0)
  elsif options != 0
    if __cry_uuid_node_from_val(options, sc + 8) != 0
      node_v = options
    elsif __cry_uuid_ts_from_val(options, sc) != 0
      time_v = options
    else
      raw_free(sc)
      __rt_raise(wvalue_bits("UUID.v1/v2: expected nil, time, MAC, or options hash"))

  has_ts = 0
  parsed_ts = 0
  if time_v != 0
    if __cry_uuid_ts_from_val(time_v, sc) == 0
      raw_free(sc)
      __rt_raise(wvalue_bits("UUID.v1/v2: invalid time option"))
    parsed_ts = raw_load_u64(sc, 0)
    has_ts = 1

  has_node = 0
  if node_v != 0
    if __cry_uuid_node_from_val(node_v, sc + 8) == 0
      raw_free(sc)
      __rt_raise(wvalue_bits("UUID.v1/v2: invalid MAC option"))
    has_node = 1

  st = __cry_state_get(0)
  pthread_mutex_lock(st)
  ts = has_ts != 0 ? parsed_ts : __cry_uuid_100ns_now(0)
  raw_store_u64(out_ts_slot, 0, ts)
  if has_node != 0
    raw_memcpy(node6, sc + 8, 6)
  else
    if raw_load_u64(st, 72) == 0
      if __cry_read_local_mac_plat(st + 96) == 0
        __cry_secure_random_fill(st + 96, 6)
        raw_store_u8(st, 96, raw_load_u8(st, 96) | 1)
      raw_store_u64(st, 72, 1)
    raw_memcpy(node6, st + 96, 6)

  if raw_load_u64(st, 64) == 0
    __cry_secure_random_fill(sc + 16, 2)
    seq0 = ((raw_load_u8(sc, 16) << 8) | raw_load_u8(sc, 17)) & 16383
    raw_store_u64(st, 88, seq0)
    raw_store_u64(st, 64, 1)

  seq = raw_load_u64(st, 88)
  last_ts = raw_load_u64(st, 80)
  if (ts ## u64) <= (last_ts ## u64)
    seq = (seq + 1) & 16383
    raw_store_u64(st, 88, seq)
  raw_store_u64(st, 80, ts)
  raw_store_u64(out_seq_slot, 0, seq)
  pthread_mutex_unlock(st)
  raw_free(sc)
  0

-> __cry_uuid_v1(options) (i64) i64
  Tungsten.export!("w_uuid_v1")
  sc = raw_calloc(1, 48)
  node6 = sc + 16
  bytes = sc + 24
  __cry_uuid_time_fields(options, sc, sc + 8, node6)
  ts = raw_load_u64(sc, 0)
  seq = raw_load_u64(sc, 8)
  __cry_store_be32(bytes, 0, ts & 4294967295)
  raw_store_u8(bytes, 4, (ts >> 40) & 255)
  raw_store_u8(bytes, 5, (ts >> 32) & 255)
  raw_store_u8(bytes, 6, (ts >> 56) & 15)
  raw_store_u8(bytes, 7, (ts >> 48) & 255)
  raw_store_u8(bytes, 8, (seq >> 8) & 255)
  raw_store_u8(bytes, 9, seq & 255)
  raw_memcpy(bytes + 10, node6, 6)
  __cry_uuid_set_ver_var(bytes, 1)
  res = __cry_uuid_from_bytes(bytes)
  raw_free(sc)
  res

-> __cry_uuid_v2(options) (i64) i64
  Tungsten.export!("w_uuid_v2")
  local_id = 0
  domain = 0
  if __rt_is_hash?(options) != 0
    lid_v = __cry_uuid_opt_any3(options, wvalue_bits("local_identifier") | 1, wvalue_bits("local_id") | 1, wvalue_bits("id") | 1)
    dom_v = __cry_uuid_opt_get(options, wvalue_bits("domain") | 1)
    if lid_v != 0
      local_id = ccall_nobox("w_to_i64", lid_v ## i64) ## i64
    if dom_v != 0
      domain = ccall_nobox("w_to_i64", dom_v ## i64) ## i64
  if local_id < 0 || local_id > 4294967295 || domain < 0 || domain > 255
    __rt_raise(wvalue_bits("UUID.v2: local identifier or domain out of range"))
  base = __cry_uuid_v1(options)
  bytes = raw_malloc(16)
  raw_memcpy(bytes, __rt_unbox_ptr(base), 16)
  raw_free(__rt_unbox_ptr(base))
  __cry_store_be32(bytes, 0, local_id)
  raw_store_u8(bytes, 9, domain)
  __cry_uuid_set_ver_var(bytes, 2)
  __rt_box_ptr(bytes, 13)

-> __cry_uuid_v3(ns_uuid, name) (i64 i64) i64
  Tungsten.export!("w_uuid_v3")
  sc = raw_calloc(1, 64)
  __cry_uuid_arg_bytes(ns_uuid, sc + 32)
  __cry_input_data(name, sc, sc + 8, sc + 16)
  name_p = raw_load_u64(sc, 8)
  name_len = raw_load_u64(sc, 16)
  buf = raw_malloc(16 + name_len)
  raw_memcpy(buf, sc + 32, 16)
  if name_len > 0
    raw_memcpy(buf + 16, name_p, name_len)
  digest = sc + 48
  __cry_md5_digest(buf, 16 + name_len, digest)
  raw_free(buf)
  __cry_uuid_set_ver_var(digest, 3)
  res = __cry_uuid_from_bytes(digest)
  raw_free(sc)
  res

-> __cry_uuid_v4_impl(dummy) (i64) i64
  bytes = raw_malloc(16)
  __cry_secure_random_fill(bytes, 16)
  __cry_uuid_set_ver_var(bytes, 4)
  __rt_box_ptr(bytes, 13)

-> __cry_uuid_v4
  Tungsten.export!("w_uuid_v4")
  wvalue_from_bits(__cry_uuid_v4_impl(0))

-> __cry_uuid_v5(ns_uuid, name) (i64 i64) i64
  Tungsten.export!("w_uuid_v5")
  sc = raw_calloc(1, 80)
  __cry_uuid_arg_bytes(ns_uuid, sc + 32)
  __cry_input_data(name, sc, sc + 8, sc + 16)
  name_p = raw_load_u64(sc, 8)
  name_len = raw_load_u64(sc, 16)
  buf = raw_malloc(16 + name_len)
  raw_memcpy(buf, sc + 32, 16)
  if name_len > 0
    raw_memcpy(buf + 16, name_p, name_len)
  digest = sc + 48
  __cry_sha1_digest(buf, 16 + name_len, digest)
  raw_free(buf)
  __cry_uuid_set_ver_var(digest, 5)
  res = __cry_uuid_from_bytes(digest)
  raw_free(sc)
  res

-> __cry_uuid_v6_impl(dummy) (i64) i64
  sc = raw_calloc(1, 48)
  node6 = sc + 16
  bytes = sc + 24
  __cry_uuid_time_fields(dummy, sc, sc + 8, node6)
  ts = raw_load_u64(sc, 0)
  seq = raw_load_u64(sc, 8)
  raw_store_u8(bytes, 0, (ts >> 52) & 255)
  raw_store_u8(bytes, 1, (ts >> 44) & 255)
  raw_store_u8(bytes, 2, (ts >> 36) & 255)
  raw_store_u8(bytes, 3, (ts >> 28) & 255)
  raw_store_u8(bytes, 4, (ts >> 20) & 255)
  raw_store_u8(bytes, 5, (ts >> 12) & 255)
  raw_store_u8(bytes, 6, (ts >> 8) & 15)
  raw_store_u8(bytes, 7, ts & 255)
  raw_store_u8(bytes, 8, (seq >> 8) & 255)
  raw_store_u8(bytes, 9, seq & 255)
  raw_memcpy(bytes + 10, node6, 6)
  __cry_uuid_set_ver_var(bytes, 6)
  res = __cry_uuid_from_bytes(bytes)
  raw_free(sc)
  res

-> __cry_uuid_v6
  Tungsten.export!("w_uuid_v6")
  wvalue_from_bits(__cry_uuid_v6_impl(0))

-> __cry_uuid_v7_impl(dummy) (i64) i64
  bytes = raw_malloc(16)
  ms = __cry_unix_ms_now(dummy)
  raw_store_u8(bytes, 0, (ms >> 40) & 255)
  raw_store_u8(bytes, 1, (ms >> 32) & 255)
  raw_store_u8(bytes, 2, (ms >> 24) & 255)
  raw_store_u8(bytes, 3, (ms >> 16) & 255)
  raw_store_u8(bytes, 4, (ms >> 8) & 255)
  raw_store_u8(bytes, 5, ms & 255)
  __cry_secure_random_fill(bytes + 6, 10)
  __cry_uuid_set_ver_var(bytes, 7)
  __rt_box_ptr(bytes, 13)

-> __cry_uuid_v7
  Tungsten.export!("w_uuid_v7")
  wvalue_from_bits(__cry_uuid_v7_impl(0))

-> __cry_uuid_v8(custom) (i64) i64
  Tungsten.export!("w_uuid_v8")
  bytes = raw_malloc(16)
  if custom == 0
    __cry_secure_random_fill(bytes, 16)
  elsif __rt_is_bytes?(custom) != 0
    a = __rt_as_array(custom)
    if raw_load_i32(a, 8) != 16
      raw_free(bytes)
      __rt_raise(wvalue_bits("UUID.v8: custom bytes must be exactly 16 bytes"))
    raw_memcpy(bytes, raw_load_u64(a, 16) + raw_load_i32(a, 4), 16)
  else
    __cry_uuid_arg_bytes(custom, bytes)
  __cry_uuid_set_ver_var(bytes, 8)
  __rt_box_ptr(bytes, 13)

# ==============================================================================
# Native Tungsten Algebra Source Notation Rewriter
# ==============================================================================

# Native Tungsten Algebra Source Notation Rewriter
# Replaces runtime/runtime_algebra.c (w_algebra_rewrite_source).
#
# Buffer layout (24 bytes at ptr `b`):
#   +0  : data (i64 raw heap ptr)
#   +8  : len  (i64)
#   +16 : cap  (i64)

-> __alg_buf_need(b, extra) (i64 i64) i64
  len = raw_load_u64(b, 8)
  cap = raw_load_u64(b, 16)
  need = len + extra + 1
  if need <= cap
    return raw_load_u64(b, 0)
  ncap = cap > 0 ? cap : 256
  while ncap < need
    ncap = ncap * 2
  ndata = raw_realloc(raw_load_u64(b, 0), ncap)
  raw_store_u64(b, 0, ndata)
  raw_store_u64(b, 16, ncap)
  ndata

-> __alg_buf_bytes(b, s, n) (i64 i64 i64) i64
  if n <= 0
    return 0
  data = __alg_buf_need(b, n)
  len = raw_load_u64(b, 8)
  raw_memcpy(data + len, s, n)
  raw_store_u64(b, 8, len + n)
  0

-> __alg_buf_c(b, ch) (i64 i64) i64
  data = __alg_buf_need(b, 1)
  len = raw_load_u64(b, 8)
  raw_store_u8(data, len, ch)
  raw_store_u64(b, 8, len + 1)
  0

-> __alg_buf_uint(b, val_in) (i64 i64) i64
  val = val_in ## u64
  if val == 0
    return __alg_buf_c(b, 48)
  data = __alg_buf_need(b, 24)
  len = raw_load_u64(b, 8)
  tmp = val ## u64
  cnt = 0
  while tmp > 0
    cnt += 1
    tmp = (tmp / 10) ## u64
  pos = len + cnt - 1
  tmp = val ## u64
  while tmp > 0
    rem = (tmp % 10) ## i64
    raw_store_u8(data, pos, 48 + rem)
    pos -= 1
    tmp = (tmp / 10) ## u64
  raw_store_u64(b, 8, len + cnt)
  0

# Emit common fixed ASCII fragments without allocating String objects.
-> __alg_buf_lit_rational_new(b) (i64) i64
  # "Rational.new("
  data = __alg_buf_need(b, 13)
  len = raw_load_u64(b, 8)
  raw_store_u8(data, len + 0, 82)
  raw_store_u8(data, len + 1, 97)
  raw_store_u8(data, len + 2, 116)
  raw_store_u8(data, len + 3, 105)
  raw_store_u8(data, len + 4, 111)
  raw_store_u8(data, len + 5, 110)
  raw_store_u8(data, len + 6, 97)
  raw_store_u8(data, len + 7, 108)
  raw_store_u8(data, len + 8, 46)
  raw_store_u8(data, len + 9, 110)
  raw_store_u8(data, len + 10, 101)
  raw_store_u8(data, len + 11, 119)
  raw_store_u8(data, len + 12, 40)
  raw_store_u64(b, 8, len + 13)
  0

-> __alg_buf_str_lit(b, lit) (i64 i64) i64
  n = ccall_nobox("w_string_byte_length", lit) ## i64
  if n <= 0
    return 0
  if n <= 5
    i = 0
    while i < n
      __alg_buf_c(b, (lit >> (4 + 8 * i)) & 255)
      i += 1
    return 0
  p = __alg_non_sso_data_ptr(lit)
  __alg_buf_bytes(b, p, n)

-> __alg_is_alnum(c) (i64) i64
  if (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
    return 1
  0

-> __alg_is_digit(c) (i64) i64
  (c >= 48 && c <= 57) ? 1 : 0

-> __alg_utf8_minus(s, n, i) (i64 i64 i64) i64
  if i + 3 > n
    return 0
  if raw_load_u8(s, i) == 0xE2 && raw_load_u8(s, i + 1) == 0x88 && raw_load_u8(s, i + 2) == 0x92
    return 1
  0

# Packed return: (width << 8) | digit, or 0 if not a superscript digit.
-> __alg_superscript_digit(s, n, i) (i64 i64 i64) i64
  if i + 2 <= n && raw_load_u8(s, i) == 0xC2
    c = raw_load_u8(s, i + 1)
    if c == 0xB9
      return (2 << 8) | 1
    if c == 0xB2
      return (2 << 8) | 2
    if c == 0xB3
      return (2 << 8) | 3
  if i + 3 <= n && raw_load_u8(s, i) == 0xE2 && raw_load_u8(s, i + 1) == 0x81
    c2 = raw_load_u8(s, i + 2)
    if c2 == 0xB0
      return (3 << 8) | 0
    if c2 >= 0xB4 && c2 <= 0xB9
      return (3 << 8) | (c2 - 0xB0)
  0

# Writes dimension to `out_pair` (+0) and end offset to `out_pair` (+8).
-> __alg_projective_q_at(s, n, start, out_pair) (i64 i64 i64 i64) i64
  # ℙ = E2 84 99, ℚ = E2 84 9A
  if start + 3 > n
    return 0
  if raw_load_u8(s, start) != 0xE2 || raw_load_u8(s, start + 1) != 0x84 || raw_load_u8(s, start + 2) != 0x99
    return 0
  p = start + 3
  val = 0 ## u64
  have_dim = 0
  if p < n && raw_load_u8(s, p) == 94
    p += 1
    while p < n && __alg_is_digit(raw_load_u8(s, p)) != 0
      have_dim = 1
      val = (val * 10 + ((raw_load_u8(s, p) - 48) ## u64)) ## u64
      p += 1
  else
    while true
      sd = __alg_superscript_digit(s, n, p)
      if sd == 0
        break
      have_dim = 1
      val = (val * 10 + ((sd & 255) ## u64)) ## u64
      p += (sd >> 8)
  if have_dim == 0 || p >= n || raw_load_u8(s, p) != 95
    return 0
  p += 1
  if p + 3 > n
    return 0
  if raw_load_u8(s, p) != 0xE2 || raw_load_u8(s, p + 1) != 0x84 || raw_load_u8(s, p + 2) != 0x9A
    return 0
  raw_store_u64(out_pair, 0, val ## i64)
  raw_store_u64(out_pair, 8, p + 3)
  1

-> __alg_trim_left(s, a, b) (i64 i64 i64) i64
  p = a
  while p < b
    c = raw_load_u8(s, p)
    if c != 32 && c != 9
      break
    p += 1
  p

-> __alg_trim_right(s, a, b) (i64 i64 i64) i64
  p = b
  while p > a
    c = raw_load_u8(s, p - 1)
    if c != 32 && c != 9
      break
    p -= 1
  p

# `names` is an array of `(ptr, len)` pairs (16 bytes per entry).
-> __alg_name_at(s, n, pos, names, count) (i64 i64 i64 i64 i64) i64
  best = -1
  best_len = 0
  i = 0
  while i < count
    nptr = raw_load_u64(names, i * 16)
    nlen = raw_load_u64(names, i * 16 + 8)
    if pos + nlen <= n && raw_memcmp(s + pos, nptr, nlen) == 0
      if best < 0 || nlen > best_len
        best = i
        best_len = nlen
    i += 1
  best

-> __alg_emit_coords_temp(out, decl_id) (i64 i64) i64
  __alg_buf_str_lit(out, wvalue_bits("__algebra_coords_"))
  __alg_buf_uint(out, decl_id)

-> __alg_emit_space_temp(out, decl_id) (i64 i64) i64
  __alg_buf_str_lit(out, wvalue_bits("__algebra_space_"))
  __alg_buf_uint(out, decl_id)

-> __alg_rewrite_polynomial(out, s, n, names, count, decl_id) (i64 i64 i64 i64 i64 i64) i64
  p = 0
  first = 1
  while p < n
    p = __alg_trim_left(s, p, n)
    negative = 0
    if p < n && raw_load_u8(s, p) == 43
      p += 1
    elsif p < n && raw_load_u8(s, p) == 45
      negative = 1
      p += 1
    elsif __alg_utf8_minus(s, n, p) != 0
      negative = 1
      p += 3
    p = __alg_trim_left(s, p, n)

    term_end = p
    while term_end < n
      tc = raw_load_u8(s, term_end)
      if tc == 43 || tc == 45 || __alg_utf8_minus(s, n, term_end) != 0
        break
      term_end += 1
    term_end = __alg_trim_right(s, p, term_end)

    if first == 0
      __alg_buf_c(out, 32)
      __alg_buf_c(out, negative != 0 ? 45 : 43)
      __alg_buf_c(out, 32)
    elsif negative != 0
      __alg_buf_c(out, 45)
    first = 0
    term_out_start = raw_load_u64(out, 8)

    q = p
    coeff_paren = 0
    if q < term_end && raw_load_u8(s, q) == 40
      coeff_paren = 1
      q += 1
    coeff_num = 0 ## u64
    coeff_den = 1 ## u64
    have_coeff = 0
    while q < term_end && __alg_is_digit(raw_load_u8(s, q)) != 0
      have_coeff = 1
      coeff_num = (coeff_num * 10 + ((raw_load_u8(s, q) - 48) ## u64)) ## u64
      q += 1
      if q < term_end && raw_load_u8(s, q) == 95
        q += 1
    bail_raw_term = 0
    if have_coeff != 0 && q < term_end && raw_load_u8(s, q) == 47
      q += 1
      coeff_den = 0 ## u64
      have_den = 0
      while q < term_end && __alg_is_digit(raw_load_u8(s, q)) != 0
        have_den = 1
        coeff_den = (coeff_den * 10 + ((raw_load_u8(s, q) - 48) ## u64)) ## u64
        q += 1
        if q < term_end && raw_load_u8(s, q) == 95
          q += 1
      if have_den == 0 || coeff_den == 0
        bail_raw_term = 1
    if bail_raw_term == 0 && coeff_paren != 0
      if q >= term_end || raw_load_u8(s, q) != 41
        bail_raw_term = 1
      else
        q += 1
    if bail_raw_term != 0
      __alg_buf_bytes(out, s + p, term_end - p)
      p = term_end
      next

    q = __alg_trim_left(s, q, term_end)
    factors = 0
    while q < term_end
      ni = __alg_name_at(s, term_end, q, names, count)
      if ni < 0
        break
      if factors > 0
        __alg_buf_c(out, 42)
      factors += 1
      __alg_emit_coords_temp(out, decl_id)
      __alg_buf_c(out, 91)
      __alg_buf_uint(out, ni)
      __alg_buf_c(out, 93)
      q += raw_load_u64(names, ni * 16 + 8)

      exp_val = 0 ## u64
      have_exp = 0
      if q < term_end && raw_load_u8(s, q) == 94
        q += 1
        if q < term_end && raw_load_u8(s, q) == 42
          q += 1
        while q < term_end && __alg_is_digit(raw_load_u8(s, q)) != 0
          have_exp = 1
          exp_val = (exp_val * 10 + ((raw_load_u8(s, q) - 48) ## u64)) ## u64
          q += 1
      else
        while true
          sd2 = __alg_superscript_digit(s, term_end, q)
          if sd2 == 0
            break
          have_exp = 1
          exp_val = (exp_val * 10 + ((sd2 & 255) ## u64)) ## u64
          q += (sd2 >> 8)
      if have_exp != 0 && exp_val != 1
        __alg_buf_c(out, 42)
        __alg_buf_c(out, 42)
        __alg_buf_uint(out, exp_val ## i64)
      q = __alg_trim_left(s, q, term_end)

    if q != term_end
      raw_store_u64(out, 8, term_out_start)
      __alg_buf_bytes(out, s + p, term_end - p)
    elsif factors > 0
      if have_coeff != 0 && (coeff_num != 1 || coeff_den != 1)
        __alg_buf_c(out, 42)
        if coeff_den == 1
          __alg_buf_uint(out, coeff_num ## i64)
        else
          __alg_buf_lit_rational_new(out)
          __alg_buf_uint(out, coeff_num ## i64)
          __alg_buf_c(out, 44)
          __alg_buf_uint(out, coeff_den ## i64)
          __alg_buf_c(out, 41)
    elsif have_coeff != 0
      if coeff_den == 1
        __alg_buf_uint(out, coeff_num ## i64)
      else
        __alg_buf_lit_rational_new(out)
        __alg_buf_uint(out, coeff_num ## i64)
        __alg_buf_c(out, 44)
        __alg_buf_uint(out, coeff_den ## i64)
        __alg_buf_c(out, 41)
    else
      __alg_buf_bytes(out, s + p, term_end - p)
    p = term_end
  0

-> __alg_rewrite_curve_line(out, line, n, decl_id, scratch) (i64 i64 i64 i64 i64) i64
  # subset ⊂ = E2 8A 82
  lead = __alg_trim_left(line, 0, n)
  if lead >= n || raw_load_u8(line, lead) == 35
    return 0
  sub = lead
  found_sub = 0
  while sub + 3 <= n
    if raw_load_u8(line, sub) == 0xE2 && raw_load_u8(line, sub + 1) == 0x8A && raw_load_u8(line, sub + 2) == 0x82
      found_sub = 1
      break
    sub += 1
  if found_sub == 0
    return 0
  curve_a = lead
  curve_b = __alg_trim_right(line, curve_a, sub)
  if curve_b <= curve_a
    return 0
  i = curve_a
  while i < curve_b
    c = raw_load_u8(line, i)
    if __alg_is_alnum(c) == 0 && c != 95
      return 0
    i += 1

  p = __alg_trim_left(line, sub + 3, n)
  if __alg_projective_q_at(line, n, p, scratch) == 0
    return 0
  dimension = raw_load_u64(scratch, 0) ## u64
  projective_end = raw_load_u64(scratch, 8)
  p = __alg_trim_left(line, projective_end, n)
  if p >= n || raw_load_u8(line, p) != 40
    return 0
  p += 1
  coords_a = p
  while p < n && raw_load_u8(line, p) != 41
    p += 1
  if p >= n
    return 0
  coords_b = p
  p += 1
  p = __alg_trim_left(line, p, n)
  if p >= n || raw_load_u8(line, p) != 58
    return 0
  poly_a = __alg_trim_left(line, p + 1, n)
  eq = poly_a
  while eq < n && raw_load_u8(line, eq) != 61
    eq += 1
  if eq >= n
    return 0
  poly_b = __alg_trim_right(line, poly_a, eq)
  rhs_a = __alg_trim_left(line, eq + 1, n)
  rhs_b = __alg_trim_right(line, rhs_a, n)

  # `names` at scratch + 32 (32 entries * 16 bytes = 512 bytes)
  names = scratch + 32
  name_count = 0
  ca = coords_a
  while ca < coords_b && name_count < 32
    ca = __alg_trim_left(line, ca, coords_b)
    cb = ca
    while cb < coords_b && raw_load_u8(line, cb) != 44
      cb += 1
    cend = __alg_trim_right(line, ca, cb)
    if cend <= ca || cend - ca >= 32
      return 0
    raw_store_u64(names, name_count * 16, line + ca)
    raw_store_u64(names, name_count * 16 + 8, cend - ca)
    name_count += 1
    ca = cb < coords_b ? cb + 1 : cb
  if ca < coords_b || name_count < 1
    return 0
  dim_i = dimension ## i64
  affine = name_count == dim_i ? 1 : 0
  if affine == 0 && name_count != dim_i + 1
    return 0

  __alg_buf_bytes(out, line, lead)
  __alg_emit_space_temp(out, decl_id)
  __alg_buf_str_lit(out, wvalue_bits("=ProjectiveSpace<ℚ,"))
  __alg_buf_uint(out, dimension ## i64)
  __alg_buf_str_lit(out, wvalue_bits(">.new(Algebra.rational_field(),"))
  __alg_buf_uint(out, dimension ## i64)
  __alg_buf_c(out, 44)
  __alg_buf_c(out, 91)
  ni = 0
  while ni < name_count
    if ni > 0
      __alg_buf_c(out, 44)
    __alg_buf_c(out, 58)
    __alg_buf_bytes(out, raw_load_u64(names, ni * 16), raw_load_u64(names, ni * 16 + 8))
    ni += 1
  if affine != 0
    if name_count > 0
      __alg_buf_c(out, 44)
    __alg_buf_c(out, 58)
    __alg_buf_c(out, dimension == 2 ? 90 : 72)
  __alg_buf_c(out, 93)
  __alg_buf_c(out, 41)
  __alg_buf_c(out, 59)
  __alg_emit_coords_temp(out, decl_id)
  __alg_buf_c(out, 61)
  __alg_emit_space_temp(out, decl_id)
  __alg_buf_str_lit(out, wvalue_bits(".coords;"))
  __alg_buf_bytes(out, line + curve_a, curve_b - curve_a)
  if affine != 0
    __alg_buf_str_lit(out, wvalue_bits("=Curve.affine("))
  else
    __alg_buf_str_lit(out, wvalue_bits("=Curve.new("))
  __alg_emit_space_temp(out, decl_id)
  __alg_buf_c(out, 44)
  __alg_buf_c(out, 40)
  __alg_rewrite_polynomial(out, line + poly_a, poly_b - poly_a, names, name_count, decl_id)
  __alg_buf_c(out, 41)
  __alg_buf_c(out, 45)
  __alg_buf_c(out, 40)
  __alg_rewrite_polynomial(out, line + rhs_a, rhs_b - rhs_a, names, name_count, decl_id)
  __alg_buf_c(out, 41)
  __alg_buf_c(out, 41)
  1

-> __alg_point_content(s, a, b) (i64 i64 i64) i64
  colons = 0
  i = a
  while i < b
    c = raw_load_u8(s, i)
    if c == 58
      colons += 1
    elsif __alg_is_digit(c) != 0 || c == 32 || c == 9 || c == 43 || c == 45 || c == 47 || c == 95
      colons = colons
    else
      return 0
    i += 1
  colons >= 1 ? 1 : 0

# Writes [field_a, field_b, dimension, after_open] into `scratch` (+0, +8, +16, +24).
-> __alg_generic_new_at(s, n, start, kind, scratch) (i64 i64 i64 i64 i64) i64
  # kind 1 = "ProjectiveSpace" (len 15, needs_dim = 1), kind 2 = "Poly" (len 4, needs_dim = 0)
  clen = kind == 1 ? 15 : 4
  if start + clen >= n
    return 0
  if kind == 1
    lit_p = __alg_non_sso_data_ptr(wvalue_bits("ProjectiveSpace"))
    if raw_memcmp(s + start, lit_p, 15) != 0
      return 0
  else
    if raw_load_u8(s, start) != 80 || raw_load_u8(s, start + 1) != 111 || raw_load_u8(s, start + 2) != 108 || raw_load_u8(s, start + 3) != 121
      return 0
  p = start + clen
  if p >= n || raw_load_u8(s, p) != 60
    return 0
  p = __alg_trim_left(s, p + 1, n)
  field_a = p
  while p < n
    c = raw_load_u8(s, p)
    if c == 44 || c == 62
      break
    p += 1
  field_b = __alg_trim_right(s, field_a, p)
  if field_b <= field_a
    return 0
  dim = 0 ## u64
  if kind == 1
    if p >= n || raw_load_u8(s, p) != 44
      return 0
    p = __alg_trim_left(s, p + 1, n)
    have_dim = 0
    while p < n && __alg_is_digit(raw_load_u8(s, p)) != 0
      have_dim = 1
      dim = (dim * 10 + ((raw_load_u8(s, p) - 48) ## u64)) ## u64
      p += 1
    p = __alg_trim_left(s, p, n)
    if have_dim == 0
      return 0
  if p >= n || raw_load_u8(s, p) != 62
    return 0
  p += 1
  if p + 5 > n
    return 0
  # ".new(" = 46, 110, 101, 119, 40
  if raw_load_u8(s, p) != 46 || raw_load_u8(s, p + 1) != 110 || raw_load_u8(s, p + 2) != 101 || raw_load_u8(s, p + 3) != 119 || raw_load_u8(s, p + 4) != 40
    return 0
  raw_store_u64(scratch, 0, field_a)
  raw_store_u64(scratch, 8, field_b)
  raw_store_u64(scratch, 16, dim ## i64)
  raw_store_u64(scratch, 24, p + 5)
  1

-> __alg_matching_paren(s, n, after_open) (i64 i64 i64) i64
  depth = 1
  quote = 0
  i = after_open
  while i < n
    c = raw_load_u8(s, i)
    if quote != 0
      if c == quote && (i == 0 || raw_load_u8(s, i - 1) != 92)
        quote = 0
      i += 1
      next
    if c == 34 || c == 39
      quote = c
      i += 1
      next
    if c == 40
      depth += 1
    elsif c == 41
      depth -= 1
      if depth == 0
        return i
    i += 1
  -1

-> __alg_ctor_args_lowered(s, a, b) (i64 i64 i64) i64
  p = __alg_trim_left(s, a, b)
  f1 = __alg_non_sso_data_ptr(wvalue_bits("Algebra.field("))
  if p + 14 <= b && raw_memcmp(s + p, f1, 14) == 0
    return 1
  f2 = __alg_non_sso_data_ptr(wvalue_bits("Algebra.rational_field("))
  if p + 23 <= b && raw_memcmp(s + p, f2, 23) == 0
    return 1
  0

# Returns 1 if changed, 0 otherwise.
-> __alg_rewrite_ordinary_line(out, line, n, scratch) (i64 i64 i64 i64) i64
  changed = 0
  quote = 0
  i = 0
  while i < n
    c = raw_load_u8(line, i)
    if quote == 0 && c == 35
      __alg_buf_bytes(out, line + i, n - i)
      return changed
    if c == 34 || c == 39
      if quote == 0
        quote = c
      elsif quote == c && (i == 0 || raw_load_u8(line, i - 1) != 92)
        quote = 0
      __alg_buf_c(out, c)
      i += 1
      next
    if quote == 0 && __alg_projective_q_at(line, n, i, scratch) != 0
      pdim = raw_load_u64(scratch, 0)
      pend = raw_load_u64(scratch, 8)
      __alg_buf_str_lit(out, wvalue_bits("ProjectiveSpace<ℚ,"))
      __alg_buf_uint(out, pdim)
      __alg_buf_str_lit(out, wvalue_bits(">.new(Algebra.rational_field(),"))
      __alg_buf_uint(out, pdim)
      __alg_buf_c(out, 44)
      __alg_buf_c(out, 91)
      __alg_buf_c(out, 93)
      __alg_buf_c(out, 41)
      i = pend
      changed = 1
      next
    if quote == 0 && __alg_generic_new_at(line, n, i, 1, scratch) != 0
      field_a = raw_load_u64(scratch, 0)
      field_b = raw_load_u64(scratch, 8)
      dim = raw_load_u64(scratch, 16)
      after_open = raw_load_u64(scratch, 24)
      close = __alg_matching_paren(line, n, after_open)
      if close < 0
        __alg_buf_c(out, c)
        i += 1
        next
      if __alg_ctor_args_lowered(line, after_open, close) != 0
        __alg_buf_bytes(out, line + i, close + 1 - i)
        i = close + 1
        next
      __alg_buf_bytes(out, line + i, field_a - i)
      __alg_buf_bytes(out, line + field_a, field_b - field_a)
      __alg_buf_c(out, 44)
      __alg_buf_uint(out, dim)
      __alg_buf_str_lit(out, wvalue_bits(">.new(Algebra.field(\""))
      __alg_buf_bytes(out, line + field_a, field_b - field_a)
      __alg_buf_str_lit(out, wvalue_bits("\"),"))
      __alg_buf_uint(out, dim)
      __alg_buf_c(out, 44)
      __alg_buf_c(out, 91)
      __alg_buf_bytes(out, line + after_open, close - after_open)
      __alg_buf_c(out, 93)
      __alg_buf_c(out, 41)
      i = close + 1
      changed = 1
      next
    if quote == 0 && __alg_generic_new_at(line, n, i, 2, scratch) != 0
      field_a2 = raw_load_u64(scratch, 0)
      field_b2 = raw_load_u64(scratch, 8)
      after_open2 = raw_load_u64(scratch, 24)
      close2 = __alg_matching_paren(line, n, after_open2)
      if close2 < 0
        __alg_buf_c(out, c)
        i += 1
        next
      if __alg_ctor_args_lowered(line, after_open2, close2) != 0
        __alg_buf_bytes(out, line + i, close2 + 1 - i)
        i = close2 + 1
        next
      __alg_buf_bytes(out, line + i, field_a2 - i)
      __alg_buf_bytes(out, line + field_a2, field_b2 - field_a2)
      __alg_buf_str_lit(out, wvalue_bits(">.new(Algebra.field(\""))
      __alg_buf_bytes(out, line + field_a2, field_b2 - field_a2)
      __alg_buf_str_lit(out, wvalue_bits("\"),"))
      __alg_buf_c(out, 91)
      __alg_buf_bytes(out, line + after_open2, close2 - after_open2)
      __alg_buf_c(out, 93)
      __alg_buf_c(out, 41)
      i = close2 + 1
      changed = 1
      next
    if quote == 0 && c == 91 && i > 0
      prev_c = raw_load_u8(line, i - 1)
      if __alg_is_alnum(prev_c) != 0 || prev_c == 95 || prev_c == 41
        close_b = i + 1
        while close_b < n && raw_load_u8(line, close_b) != 93
          close_b += 1
        if close_b < n && __alg_point_content(line, i + 1, close_b) != 0
          __alg_buf_str_lit(out, wvalue_bits(".point("))
          __alg_buf_c(out, 91)
          j = i + 1
          while j < close_b
            jc = raw_load_u8(line, j)
            __alg_buf_c(out, jc == 58 ? 44 : jc)
            j += 1
          __alg_buf_c(out, 93)
          __alg_buf_c(out, 41)
          i = close_b + 1
          changed = 1
          next
    __alg_buf_c(out, c)
    i += 1
  changed

-> __alg_after_use_delim?(c) (i64) i64
  (c == 47 || c == 32 || c == 9 || c == 13 || c == 35 || c == 59) ? 1 : 0

-> __alg_source_uses_algebra(s, n) (i64 i64) i64
  u1 = __alg_non_sso_data_ptr(wvalue_bits("use algebra"))
  u2 = __alg_non_sso_data_ptr(wvalue_bits("use core/algebra"))
  line_a = 0
  while line_a < n
    line_b = line_a
    while line_b < n && raw_load_u8(s, line_b) != 10
      line_b += 1
    p = __alg_trim_left(s, line_a, line_b)
    if p + 11 <= line_b && raw_memcmp(s + p, u1, 11) == 0
      after = p + 11
      if after == line_b || __alg_after_use_delim?(raw_load_u8(s, after)) != 0
        return 1
    if p + 16 <= line_b && raw_memcmp(s + p, u2, 16) == 0
      after2 = p + 16
      if after2 == line_b || __alg_after_use_delim?(raw_load_u8(s, after2)) != 0
        return 1
    line_a = line_b + (line_b < n ? 1 : 0)
  0

-> __alg_has_trigger_token(s, n) (i64 i64) i64
  ps_lit = __alg_non_sso_data_ptr(wvalue_bits("ProjectiveSpace<"))
  i = 0
  while i < n
    b = raw_load_u8(s, i)
    if b == 58
      return 1
    if b == 0xE2 && i + 3 <= n
      b1 = raw_load_u8(s, i + 1)
      b2 = raw_load_u8(s, i + 2)
      if (b1 == 0x8A && b2 == 0x82) || (b1 == 0x84 && b2 == 0x99)
        return 1
    if b == 80
      if i + 5 <= n && raw_load_u8(s, i + 1) == 111 && raw_load_u8(s, i + 2) == 108 && raw_load_u8(s, i + 3) == 121 && raw_load_u8(s, i + 4) == 60
        return 1
      if i + 16 <= n && raw_memcmp(s + i, ps_lit, 16) == 0
        return 1
    i += 1
  0

-> __rt_algebra_rewrite_source(source_wv) (i64) i64
  Tungsten.export!("w_algebra_rewrite_source")
  n = ccall_nobox("w_string_byte_length", source_wv) ## i64
  if n < 11
    return source_wv
  s = __alg_non_sso_data_ptr(source_wv)
  if __alg_source_uses_algebra(s, n) == 0
    return source_wv
  if __alg_has_trigger_token(s, n) == 0
    return source_wv

  # Allocate 600-byte scratch ([0..23] out WAlgebraBuf, [32..575] curve/generic scratch)
  work = raw_calloc(1, 608)
  if work == 0
    return source_wv
  out = work
  scratch = work + 32

  changed = 0
  decl_id = 0
  line_a = 0
  while line_a < n
    line_b = line_a
    while line_b < n && raw_load_u8(s, line_b) != 10
      line_b += 1
    if __alg_rewrite_curve_line(out, s + line_a, line_b - line_a, decl_id, scratch) != 0
      changed = 1
      decl_id += 1
    else
      if __alg_rewrite_ordinary_line(out, s + line_a, line_b - line_a, scratch) != 0
        changed = 1
    if line_b < n
      __alg_buf_c(out, 10)
    line_a = line_b + (line_b < n ? 1 : 0)

  data = raw_load_u64(out, 0)
  out_len = raw_load_u64(out, 8)
  raw_free(work)
  if changed == 0
    raw_free(data)
    return source_wv
  raw_store_u8(data, out_len, 0)
  ccall_nobox("w_rt_string_take", data, out_len) ## i64
