# core/crypto/openssl — the OpenSSL (libcrypto 4.x or 3.x) provider behind core/crypto/backend.
#
# The function table: F_X is the position of X in OSSL_NAMES. Keep the two in step when adding a
# function (ossl_setup spot-checks the first and last entries at load).

F_OPENSSL_INIT_CRYPTO = 0
F_OPENSSL_VERSION = 1
F_ERR_CLEAR_ERROR = 2
F_CRYPTO_MALLOC = 3
F_CRYPTO_FREE = 4
F_EVP_DIGEST = 5
F_EVP_MD_CTX_NEW = 6
F_EVP_MD_CTX_FREE = 7
F_EVP_DIGESTINIT_EX = 8
F_EVP_DIGESTUPDATE = 9
F_EVP_DIGESTFINALXOF = 10
F_EVP_MD5 = 11
F_EVP_SHA1 = 12
F_EVP_SHA224 = 13
F_EVP_SHA256 = 14
F_EVP_SHA384 = 15
F_EVP_SHA512 = 16
F_EVP_SHA512_224 = 17
F_EVP_SHA512_256 = 18
F_EVP_SHA3_224 = 19
F_EVP_SHA3_256 = 20
F_EVP_SHA3_384 = 21
F_EVP_SHA3_512 = 22
F_EVP_SHAKE128 = 23
F_EVP_SHAKE256 = 24
F_HMAC = 25
F_PKCS5_PBKDF2_HMAC = 26
F_EVP_CIPHER_CTX_NEW = 27
F_EVP_CIPHER_CTX_FREE = 28
F_EVP_CIPHER_CTX_CTRL = 29
F_EVP_CIPHER_CTX_SET_PADDING = 30
F_EVP_CIPHERINIT_EX = 31
F_EVP_CIPHERUPDATE = 32
F_EVP_CIPHERFINAL_EX = 33
F_EVP_AES_128_GCM = 34
F_EVP_AES_192_GCM = 35
F_EVP_AES_256_GCM = 36
F_EVP_CHACHA20_POLY1305 = 37
F_EVP_AES_128_CBC = 38
F_EVP_AES_192_CBC = 39
F_EVP_AES_256_CBC = 40
F_EVP_AES_128_CTR = 41
F_EVP_AES_192_CTR = 42
F_EVP_AES_256_CTR = 43
F_EVP_AES_128_WRAP = 44
F_EVP_AES_192_WRAP = 45
F_EVP_AES_256_WRAP = 46
F_EVP_AES_128_ECB = 47
F_EVP_AES_256_ECB = 48
F_EVP_PKEY_NEW_RAW_PRIVATE_KEY = 49
F_EVP_PKEY_NEW_RAW_PUBLIC_KEY = 50
F_EVP_PKEY_GET_RAW_PUBLIC_KEY = 51
F_EVP_PKEY_FREE = 52
F_EVP_PKEY_CTX_NEW = 53
F_EVP_PKEY_CTX_NEW_FROM_NAME = 54
F_EVP_PKEY_CTX_FREE = 55
F_EVP_PKEY_DERIVE_INIT = 56
F_EVP_PKEY_DERIVE_SET_PEER = 57
F_EVP_PKEY_DERIVE = 58
F_EVP_PKEY_FROMDATA_INIT = 59
F_EVP_PKEY_FROMDATA = 60
F_EVP_PKEY_KEYGEN_INIT = 61
F_EVP_PKEY_GENERATE = 62
F_EVP_PKEY_CTX_SET_GROUP_NAME = 63
F_EVP_PKEY_GET_OCTET_STRING_PARAM = 64
F_EVP_PKEY_GET_BN_PARAM = 65
F_EVP_PKEY_CTX_SET_RSA_PADDING = 66
F_EVP_PKEY_CTX_SET_RSA_PSS_SALTLEN = 67
F_EVP_PKEY_CTX_SET_RSA_MGF1_MD = 68
F_EVP_PKEY_CTX_SET_RSA_OAEP_MD = 69
F_EVP_PKEY_CTX_SET0_RSA_OAEP_LABEL = 70
F_EVP_PKEY_CTX_SET_RSA_KEYGEN_BITS = 71
F_EVP_PKEY_CTX_SET1_RSA_KEYGEN_PUBEXP = 72
F_EVP_DIGESTSIGNINIT = 73
F_EVP_DIGESTSIGN = 74
F_EVP_DIGESTVERIFYINIT = 75
F_EVP_DIGESTVERIFY = 76
F_EVP_PKEY_SIGN_INIT = 77
F_EVP_PKEY_SIGN = 78
F_EVP_PKEY_VERIFY_INIT = 79
F_EVP_PKEY_VERIFY = 80
F_EVP_PKEY_ENCRYPT_INIT = 81
F_EVP_PKEY_ENCRYPT = 82
F_EVP_PKEY_DECRYPT_INIT = 83
F_EVP_PKEY_DECRYPT = 84
F_EVP_PKEY_ENCAPSULATE_INIT = 85
F_EVP_PKEY_ENCAPSULATE = 86
F_EVP_PKEY_DECAPSULATE_INIT = 87
F_EVP_PKEY_DECAPSULATE = 88
F_EVP_PKEY_PUBLIC_CHECK = 89
F_EC_GROUP_NEW_BY_CURVE_NAME = 90
F_EC_GROUP_FREE = 91
F_EC_POINT_NEW = 92
F_EC_POINT_FREE = 93
F_EC_POINT_MUL = 94
F_EC_POINT_POINT2OCT = 95
F_BN_BIN2BN = 96
F_BN_BN2BINPAD = 97
F_BN_NUM_BITS = 98
F_BN_CLEAR_FREE = 99
F_BN_FREE = 100
OSSL_NAMES = ["OPENSSL_init_crypto", "OpenSSL_version", "ERR_clear_error", "CRYPTO_malloc", "CRYPTO_free", "EVP_Digest", "EVP_MD_CTX_new", "EVP_MD_CTX_free", "EVP_DigestInit_ex", "EVP_DigestUpdate", "EVP_DigestFinalXOF", "EVP_md5", "EVP_sha1", "EVP_sha224", "EVP_sha256", "EVP_sha384", "EVP_sha512", "EVP_sha512_224", "EVP_sha512_256", "EVP_sha3_224", "EVP_sha3_256", "EVP_sha3_384", "EVP_sha3_512", "EVP_shake128", "EVP_shake256", "HMAC", "PKCS5_PBKDF2_HMAC", "EVP_CIPHER_CTX_new", "EVP_CIPHER_CTX_free", "EVP_CIPHER_CTX_ctrl", "EVP_CIPHER_CTX_set_padding", "EVP_CipherInit_ex", "EVP_CipherUpdate", "EVP_CipherFinal_ex", "EVP_aes_128_gcm", "EVP_aes_192_gcm", "EVP_aes_256_gcm", "EVP_chacha20_poly1305", "EVP_aes_128_cbc", "EVP_aes_192_cbc", "EVP_aes_256_cbc", "EVP_aes_128_ctr", "EVP_aes_192_ctr", "EVP_aes_256_ctr", "EVP_aes_128_wrap", "EVP_aes_192_wrap", "EVP_aes_256_wrap", "EVP_aes_128_ecb", "EVP_aes_256_ecb", "EVP_PKEY_new_raw_private_key", "EVP_PKEY_new_raw_public_key", "EVP_PKEY_get_raw_public_key", "EVP_PKEY_free", "EVP_PKEY_CTX_new", "EVP_PKEY_CTX_new_from_name", "EVP_PKEY_CTX_free", "EVP_PKEY_derive_init", "EVP_PKEY_derive_set_peer", "EVP_PKEY_derive", "EVP_PKEY_fromdata_init", "EVP_PKEY_fromdata", "EVP_PKEY_keygen_init", "EVP_PKEY_generate", "EVP_PKEY_CTX_set_group_name", "EVP_PKEY_get_octet_string_param", "EVP_PKEY_get_bn_param", "EVP_PKEY_CTX_set_rsa_padding", "EVP_PKEY_CTX_set_rsa_pss_saltlen", "EVP_PKEY_CTX_set_rsa_mgf1_md", "EVP_PKEY_CTX_set_rsa_oaep_md", "EVP_PKEY_CTX_set0_rsa_oaep_label", "EVP_PKEY_CTX_set_rsa_keygen_bits", "EVP_PKEY_CTX_set1_rsa_keygen_pubexp", "EVP_DigestSignInit", "EVP_DigestSign", "EVP_DigestVerifyInit", "EVP_DigestVerify", "EVP_PKEY_sign_init", "EVP_PKEY_sign", "EVP_PKEY_verify_init", "EVP_PKEY_verify", "EVP_PKEY_encrypt_init", "EVP_PKEY_encrypt", "EVP_PKEY_decrypt_init", "EVP_PKEY_decrypt", "EVP_PKEY_encapsulate_init", "EVP_PKEY_encapsulate", "EVP_PKEY_decapsulate_init", "EVP_PKEY_decapsulate", "EVP_PKEY_public_check", "EC_GROUP_new_by_curve_name", "EC_GROUP_free", "EC_POINT_new", "EC_POINT_free", "EC_POINT_mul", "EC_POINT_point2oct", "BN_bin2bn", "BN_bn2binpad", "BN_num_bits", "BN_clear_free", "BN_free"]
OSSL_CSTR_NAMES = ["EC", "RSA", "ML-KEM-768", "group", "pub", "priv", "P-256", "P-384", "P-521", "n", "e", "d", "rsa-factor1", "rsa-factor2", "rsa-exponent1", "rsa-exponent2", "rsa-coefficient1", "ossl"]

# ---------------------------------------------------------------------------
# Loaded with dlopen/dlsym and called through the C-ABI trampolines below (the way blade/sqlite
# calls libsqlite3). Nothing here is linked: when the library is missing, ossl_load() is false
# and core/crypto/backend keeps the native code.
#
# Library search order (first that loads and has every symbol wins):
#   0. the libcrypto already in the process: a TLS=1 build links libssl and libcrypto
#      (core/runtime/tls_openssl.w), and that one is used whatever else is installed, so a
#      process never holds two OpenSSL majors. If it lacks a function, there is no library.
#   1. $TUNGSTEN_CRYPTO_LIB                        explicit path
#   2. <exe>/../Resources/lib/libcrypto.N.dylib    an app bundle (Blade.app/Contents/Resources/lib)
#   3. <exe>/../res/lib, <exe>/../../../res/lib, ./res/lib    beside a development binary
#   4. Homebrew: /opt/homebrew/opt/openssl@N/lib, /usr/local/opt/openssl@N/lib (macOS);
#      libcrypto.so.N from the distribution's library directories (Linux)
# N is 4, then 3 (OSSL_MAJORS): in each place of 2 and 3, and across all of 4, OpenSSL 4 is
# preferred, the order of the compiler's own lookup for a TLS=1 link (compiler/lib/driver/ir.w).
# /usr/lib/libcrypto.dylib is never tried: macOS aborts a process that loads it.
#
# Only non-variadic functions are called (arm64 Darwin passes variadic arguments on the stack),
# and OSSL_PARAM arrays are laid out by hand (40 bytes each: key, type, data, size, return size).
# Every buffer handed to C is touched after the call (`x.size`) so the compiler's early free
# cannot release it while C still reads it.

OMD_MD5 = 0
OMD_SHA1 = 1
OMD_SHA224 = 2
OMD_SHA256 = 3
OMD_SHA384 = 4
OMD_SHA512 = 5
OMD_SHA512_224 = 6
OMD_SHA512_256 = 7
OMD_SHA3_224 = 8
OMD_SHA3_256 = 9
OMD_SHA3_384 = 10
OMD_SHA3_512 = 11
OMD_SHAKE128 = 12
OMD_SHAKE256 = 13
OSSL_MD_LEN = [16, 20, 28, 32, 48, 64, 28, 32, 28, 32, 48, 64, 0, 0]

OSSL_STATE = [0, "", "", false]      # [0] 0 untried / 1 loaded / -1 unavailable, [1] path, [2] version, [3] has ML-KEM-768
OSSL_LOCK = Mutex.new
OSSL_F = []                          # function pointers, indexed by F_*
OSSL_MD = []                         # EVP_MD pointers, indexed by OMD_*
OSSL_CSTR = {}                       # name => NUL-terminated ByteArray (filled once at load, then read-only)

# ---- C-ABI trampolines ----

fn ossl_ptr_bits(bits) (i64) i64
  ll <<~IR
    %p = and i64 %bits, 140737488355312
    %q = inttoptr i64 %p to ptr
    %a = getelementptr i8, ptr %q, i64 16
    %s = load i64, ptr %a, align 8
    %b = getelementptr i8, ptr %q, i64 4
    %o = load i32, ptr %b, align 4
    %oe = sext i32 %o to i64
    %r = add i64 %s, %oe
    ret i64 %r
  IR

fn ossl_sx32(v) (i64) i64
  ll <<~IR
    %t = trunc i64 %v to i32
    %r = sext i32 %t to i64
    ret i64 %r
  IR

fn ossl_ld64(addr, off) (i64 i64) i64
  ll <<~IR
    %p = add i64 %addr, %off
    %q = inttoptr i64 %p to ptr
    %v = load i64, ptr %q, align 1
    ret i64 %v
  IR

fn ossl_ld32(addr, off) (i64 i64) i64
  ll <<~IR
    %p = add i64 %addr, %off
    %q = inttoptr i64 %p to ptr
    %v = load i32, ptr %q, align 1
    %r = zext i32 %v to i64
    ret i64 %r
  IR

fn ossl_ld8(addr, off) (i64 i64) i64
  ll <<~IR
    %p = add i64 %addr, %off
    %q = inttoptr i64 %p to ptr
    %v = load i8, ptr %q, align 1
    %r = zext i8 %v to i64
    ret i64 %r
  IR

fn ossl_st64(addr, off, val) (i64 i64 i64) i64
  ll <<~IR
    %p = add i64 %addr, %off
    %q = inttoptr i64 %p to ptr
    store i64 %val, ptr %q, align 1
    ret i64 0
  IR

fn ossl_st32(addr, off, val) (i64 i64 i64) i64
  ll <<~IR
    %p = add i64 %addr, %off
    %q = inttoptr i64 %p to ptr
    %t = trunc i64 %val to i32
    store i32 %t, ptr %q, align 1
    ret i64 0
  IR

fn ossl_c0(fp) (i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f()
    ret i64 %r
  IR

fn ossl_c1(fp, a0) (i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0)
    ret i64 %r
  IR

fn ossl_c2(fp, a0, a1) (i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1)
    ret i64 %r
  IR

fn ossl_c3(fp, a0, a1, a2) (i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1, i64 %a2)
    ret i64 %r
  IR

fn ossl_c4(fp, a0, a1, a2, a3) (i64 i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1, i64 %a2, i64 %a3)
    ret i64 %r
  IR

fn ossl_c5(fp, a0, a1, a2, a3, a4) (i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4)
    ret i64 %r
  IR

fn ossl_c6(fp, a0, a1, a2, a3, a4, a5) (i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5)
    ret i64 %r
  IR

fn ossl_c7(fp, a0, a1, a2, a3, a4, a5, a6) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6)
    ret i64 %r
  IR

fn ossl_c8(fp, a0, a1, a2, a3, a4, a5, a6, a7) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %r = call i64 %f(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, i64 %a6, i64 %a7)
    ret i64 %r
  IR

fn ossl_memcpy(dst, src, n) (i64 i64 i64) i64
  ll <<~IR
    %d = inttoptr i64 %dst to ptr
    %s = inttoptr i64 %src to ptr
    br label %cond
  cond:
    %i = phi i64 [ 0, %0 ], [ %ni, %body ]
    %more = icmp slt i64 %i, %n
    br i1 %more, label %body, label %done
  body:
    %sp = getelementptr i8, ptr %s, i64 %i
    %b = load i8, ptr %sp, align 1
    %dp = getelementptr i8, ptr %d, i64 %i
    store i8 %b, ptr %dp, align 1
    %ni = add i64 %i, 1
    br label %cond
  done:
    ret i64 %n
  IR

-> ossl_ptr(ba)
  ossl_ptr_bits(wvalue_bits(ba) ## i64)

-> ossl_slice(b, off, n)
  out = ByteArray.new(n)
  ossl_memcpy(ossl_ptr(out), ossl_ptr(b) + off, n) if n > 0
  b.size
  out

# String or ByteArray -> ByteArray (the digests and MACs take either)
-> ossl_in(x)
  return ccall("w_string_bytes_view", x) if x.is_a?(String)
  x

-> ossl_cstr_new(s)
  n = s.size
  ba = ByteArray.new(n + 1)
  i = 0
  while i < n
    ba[i] = s.byte_at(i)
    i += 1
  ba[n] = 0
  ba

-> ossl_read_cstr(ptr)
  return "" if ptr == 0
  sb = StringBuffer()
  n = 0
  while n < 200
    c = ossl_ld8(ptr, n)
    break if c == 0
    sb.append(c.chr)
    n += 1
  sb.to_s

# ---- loading ----

# The OpenSSL majors this provider is written against, preferred first.
OSSL_MAJORS = ["4", "3"]

# dlsym's handle for "every image already in the process" (RTLD_DEFAULT).
on macos
  -> ossl_default_handle
    -2

on linux
  -> ossl_default_handle
    0

-> ossl_candidates
  cands = []
  e = Env.get("TUNGSTEN_CRYPTO_LIB", "")
  cands.push(e) if e != nil && e.size > 0
  dirs = []
  begin
    d = System.executable_dir
    if d != nil && d.size > 0
      dirs.push(d + "/../Resources/lib")
      dirs.push(d + "/../res/lib")
      dirs.push(d + "/../../../res/lib")
  rescue err
    nil
  dirs.push("res/lib")
  i = 0
  while i < dirs.size
    m = 0
    while m < OSSL_MAJORS.size
      cands.push(dirs[i] + "/libcrypto." + OSSL_MAJORS[m] + ".dylib")
      m += 1
    i += 1
  m = 0
  while m < OSSL_MAJORS.size
    v = OSSL_MAJORS[m]
    cands.push("/opt/homebrew/opt/openssl@" + v + "/lib/libcrypto." + v + ".dylib")
    cands.push("/usr/local/opt/openssl@" + v + "/lib/libcrypto." + v + ".dylib")
    cands.push("/usr/lib/aarch64-linux-gnu/libcrypto.so." + v)
    cands.push("/usr/lib/x86_64-linux-gnu/libcrypto.so." + v)
    cands.push("/usr/lib64/libcrypto.so." + v)
    m += 1
  cands

# Resolve every symbol of one library into a fresh table; nil when one is missing.
-> ossl_resolve(h)
  t = []
  i = 0
  while i < OSSL_NAMES.size
    p = ccall("w_dlsym", h, OSSL_NAMES[i])
    return nil if p == nil || p == 0
    t.push(p)
    i += 1
  t

-> ossl_try_load
  # A libcrypto already in the process (a TLS=1 build's) is the only one considered: loading
  # another beside it could put two OpenSSL majors in one process.
  dh = ossl_default_handle()
  linked = ccall("w_dlsym", dh, "OPENSSL_version_major")
  if linked != nil && linked != 0
    t = ossl_resolve(dh)
    return false if t == nil
    j = 0
    while j < t.size
      OSSL_F.push(t[j])
      j += 1
    OSSL_STATE[1] = "linked into the program"
    return true
  # an explicit path that is set but unusable means "no library", not "look elsewhere"
  explicit = Env.get("TUNGSTEN_CRYPTO_LIB", "")
  cands = ossl_candidates()
  i = 0
  while i < cands.size
    p = cands[i]
    if File.exist?(p)
      h = ccall("w_dlopen", p)
      if h != nil && h != 0
        t = ossl_resolve(h)
        if t != nil
          j = 0
          while j < t.size
            OSSL_F.push(t[j])
            j += 1
          OSSL_STATE[1] = p
          return true
    return false if explicit != nil && explicit.size > 0
    i += 1
  false

-> ossl_setup
  # the table and its indexes must agree
  return false if OSSL_NAMES[F_OPENSSL_INIT_CRYPTO] != "OPENSSL_init_crypto" || OSSL_NAMES[F_BN_FREE] != "BN_free" || OSSL_NAMES[F_EVP_PKEY_DECAPSULATE] != "EVP_PKEY_decapsulate"
  # OPENSSL_INIT_NO_LOAD_CONFIG (0x80): never read an openssl.cnf from wherever the library was built
  ossl_c2(OSSL_F[F_OPENSSL_INIT_CRYPTO], 0x80, 0)
  mds = [F_EVP_MD5, F_EVP_SHA1, F_EVP_SHA224, F_EVP_SHA256, F_EVP_SHA384, F_EVP_SHA512, F_EVP_SHA512_224, F_EVP_SHA512_256, F_EVP_SHA3_224, F_EVP_SHA3_256, F_EVP_SHA3_384, F_EVP_SHA3_512, F_EVP_SHAKE128, F_EVP_SHAKE256]
  i = 0
  while i < mds.size
    OSSL_MD.push(ossl_c0(OSSL_F[mds[i]]))
    i += 1
  i = 0
  while i < OSSL_CSTR_NAMES.size
    OSSL_CSTR[OSSL_CSTR_NAMES[i]] = ossl_cstr_new(OSSL_CSTR_NAMES[i])
    i += 1
  OSSL_STATE[2] = ossl_read_cstr(ossl_c1(OSSL_F[F_OPENSSL_VERSION], 0))
  # ML-KEM-768 arrived in OpenSSL 3.5
  kc = ossl_c3(OSSL_F[F_EVP_PKEY_CTX_NEW_FROM_NAME], 0, ossl_ptr(OSSL_CSTR["ML-KEM-768"]), 0)
  if kc != 0
    OSSL_STATE[3] = true
    ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], kc)
  else
    ossl_c0(OSSL_F[F_ERR_CLEAR_ERROR])
  # self-test before anything trusts the library: SHA-256("abc")
  d = ossl_digest(OMD_SHA256, "abc")
  d != nil && d.size == 32 && d[0] == 0xba && d[1] == 0x78 && d[31] == 0xad

-> ossl_load
  st = OSSL_STATE[0]
  return st == 1 if st != 0
  OSSL_LOCK.lock
  begin
    if OSSL_STATE[0] == 0
      ok = false
      begin
        ok = ossl_try_load() && ossl_setup()
      rescue err
        ok = false
      OSSL_STATE[0] = ok ? 1 : -1
  ensure
    OSSL_LOCK.unlock
  OSSL_STATE[0] == 1

-> ossl_fail
  ossl_c0(OSSL_F[F_ERR_CLEAR_ERROR])
  nil

# ---- digests, MACs, KDFs ----

-> ossl_digest(mdi, data)
  d = ossl_in(data)
  n = OSSL_MD_LEN[mdi]
  out = ByteArray.new(n)
  r = ossl_c6(OSSL_F[F_EVP_DIGEST], ossl_ptr(d), d.size, ossl_ptr(out), 0, OSSL_MD[mdi], 0)
  d.size
  out.size
  raise "crypto: digest failed" if ossl_sx32(r) != 1
  out

-> ossl_xof(mdi, data, outlen)
  d = ossl_in(data)
  out = ByteArray.new(outlen)
  return out if outlen == 0
  ctx = ossl_c0(OSSL_F[F_EVP_MD_CTX_NEW])
  ok = ossl_sx32(ossl_c3(OSSL_F[F_EVP_DIGESTINIT_EX], ctx, OSSL_MD[mdi], 0)) == 1
  ok = ok && ossl_sx32(ossl_c3(OSSL_F[F_EVP_DIGESTUPDATE], ctx, ossl_ptr(d), d.size)) == 1
  ok = ok && ossl_sx32(ossl_c3(OSSL_F[F_EVP_DIGESTFINALXOF], ctx, ossl_ptr(out), outlen)) == 1
  ossl_c1(OSSL_F[F_EVP_MD_CTX_FREE], ctx)
  d.size
  out.size
  raise "crypto: XOF failed" if !ok
  out

-> ossl_hmac(mdi, key, data)
  k = ossl_in(key)
  d = ossl_in(data)
  out = ByteArray.new(OSSL_MD_LEN[mdi])
  r = ossl_c7(OSSL_F[F_HMAC], OSSL_MD[mdi], ossl_ptr(k), k.size, ossl_ptr(d), d.size, ossl_ptr(out), 0)
  k.size
  d.size
  out.size
  raise "crypto: HMAC failed" if r == 0
  out

-> ossl_pbkdf2(mdi, password, salt, iterations, dklen)
  pw = ossl_in(password)
  s = ossl_in(salt)
  out = ByteArray.new(dklen)
  return out if dklen == 0
  r = ossl_c8(OSSL_F[F_PKCS5_PBKDF2_HMAC], ossl_ptr(pw), pw.size, ossl_ptr(s), s.size, iterations, OSSL_MD[mdi], dklen, ossl_ptr(out))
  pw.size
  s.size
  out.size
  raise "crypto: PBKDF2 failed" if ossl_sx32(r) != 1
  out

# ---- ciphers ----

-> ossl_aead_cipher(name, keylen)
  if name == "chacha"
    return OSSL_F[F_EVP_CHACHA20_POLY1305] if keylen == 32
    return 0
  return OSSL_F[F_EVP_AES_128_GCM] if keylen == 16
  return OSSL_F[F_EVP_AES_192_GCM] if keylen == 24
  return OSSL_F[F_EVP_AES_256_GCM] if keylen == 32
  0

# ciphertext || tag (taglen bytes). name: "gcm" or "chacha". Raises on bad parameters.
-> ossl_aead_seal(name, key, nonce, pt, aad, taglen)
  cf = ossl_aead_cipher(name, key.size)
  raise "crypto: bad AEAD key length" if cf == 0
  raise "crypto: bad AEAD nonce or tag length" if nonce.size == 0 || taglen < 4 || taglen > 16
  n = pt.size
  out = ByteArray.new(n + taglen)
  ol = ByteArray.new(8)
  tag = ByteArray.new(16)
  ctx = ossl_c0(OSSL_F[F_EVP_CIPHER_CTX_NEW])
  ok = ossl_sx32(ossl_c6(OSSL_F[F_EVP_CIPHERINIT_EX], ctx, ossl_c0(cf), 0, 0, 0, 1)) == 1
  ok = ok && ossl_sx32(ossl_c4(OSSL_F[F_EVP_CIPHER_CTX_CTRL], ctx, 0x9, nonce.size, 0)) == 1
  ok = ok && ossl_sx32(ossl_c6(OSSL_F[F_EVP_CIPHERINIT_EX], ctx, 0, 0, ossl_ptr(key), ossl_ptr(nonce), 1)) == 1
  if ok && aad.size > 0
    ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_CIPHERUPDATE], ctx, 0, ossl_ptr(ol), ossl_ptr(aad), aad.size)) == 1
  if ok && n > 0
    ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_CIPHERUPDATE], ctx, ossl_ptr(out), ossl_ptr(ol), ossl_ptr(pt), n)) == 1
  ok = ok && ossl_sx32(ossl_c3(OSSL_F[F_EVP_CIPHERFINAL_EX], ctx, ossl_ptr(tag), ossl_ptr(ol))) == 1
  ok = ok && ossl_sx32(ossl_c4(OSSL_F[F_EVP_CIPHER_CTX_CTRL], ctx, 0x10, 16, ossl_ptr(tag))) == 1
  ossl_c1(OSSL_F[F_EVP_CIPHER_CTX_FREE], ctx)
  key.size
  nonce.size
  pt.size
  aad.size
  ol.size
  if !ok
    ossl_fail()
    raise "crypto: AEAD seal failed"
  i = 0
  while i < taglen
    out[n + i] = tag[i]
    i += 1
  out

# plaintext, or nil when authentication fails. Raises on bad parameters.
-> ossl_aead_open(name, key, nonce, sealed, aad, taglen)
  cf = ossl_aead_cipher(name, key.size)
  raise "crypto: bad AEAD key length" if cf == 0
  raise "crypto: bad AEAD nonce or tag length" if nonce.size == 0 || taglen < 4 || taglen > 16
  return nil if sealed.size < taglen
  n = sealed.size - taglen
  out = ByteArray.new(n)
  ol = ByteArray.new(8)
  fin = ByteArray.new(32)
  sp = ossl_ptr(sealed)
  ctx = ossl_c0(OSSL_F[F_EVP_CIPHER_CTX_NEW])
  ok = ossl_sx32(ossl_c6(OSSL_F[F_EVP_CIPHERINIT_EX], ctx, ossl_c0(cf), 0, 0, 0, 0)) == 1
  ok = ok && ossl_sx32(ossl_c4(OSSL_F[F_EVP_CIPHER_CTX_CTRL], ctx, 0x9, nonce.size, 0)) == 1
  ok = ok && ossl_sx32(ossl_c6(OSSL_F[F_EVP_CIPHERINIT_EX], ctx, 0, 0, ossl_ptr(key), ossl_ptr(nonce), 0)) == 1
  ok = ok && ossl_sx32(ossl_c4(OSSL_F[F_EVP_CIPHER_CTX_CTRL], ctx, 0x11, taglen, sp + n)) == 1
  if ok && aad.size > 0
    ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_CIPHERUPDATE], ctx, 0, ossl_ptr(ol), ossl_ptr(aad), aad.size)) == 1
  if ok && n > 0
    ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_CIPHERUPDATE], ctx, ossl_ptr(out), ossl_ptr(ol), sp, n)) == 1
  good = ok && ossl_sx32(ossl_c3(OSSL_F[F_EVP_CIPHERFINAL_EX], ctx, ossl_ptr(fin), ossl_ptr(ol))) == 1
  ossl_c1(OSSL_F[F_EVP_CIPHER_CTX_FREE], ctx)
  key.size
  nonce.size
  sealed.size
  aad.size
  ol.size
  fin.size
  if !good
    ossl_fail()
    return nil
  out

# One-pass EVP cipher (CBC with PKCS#7, CTR, key wrap, ECB without padding). nil on failure
# (bad padding, failed unwrap integrity check, bad lengths).
-> ossl_cipher(cf, key, iv, data, enc, pad)
  return nil if cf == 0
  out = ByteArray.new(data.size + 32)
  ol = ByteArray.new(8)
  ctx = ossl_c0(OSSL_F[F_EVP_CIPHER_CTX_NEW])
  ivp = iv == nil ? 0 : ossl_ptr(iv)
  ok = ossl_sx32(ossl_c6(OSSL_F[F_EVP_CIPHERINIT_EX], ctx, ossl_c0(cf), 0, ossl_ptr(key), ivp, enc ? 1 : 0)) == 1
  ossl_c2(OSSL_F[F_EVP_CIPHER_CTX_SET_PADDING], ctx, pad ? 1 : 0) if ok
  total = 0
  if ok
    ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_CIPHERUPDATE], ctx, ossl_ptr(out), ossl_ptr(ol), ossl_ptr(data), data.size)) == 1
    total = ossl_ld32(ossl_ptr(ol), 0) if ok
  if ok
    ok = ossl_sx32(ossl_c3(OSSL_F[F_EVP_CIPHERFINAL_EX], ctx, ossl_ptr(out) + total, ossl_ptr(ol))) == 1
    total += ossl_ld32(ossl_ptr(ol), 0) if ok
  ossl_c1(OSSL_F[F_EVP_CIPHER_CTX_FREE], ctx)
  key.size
  data.size
  ol.size
  iv.size if iv != nil
  if !ok
    ossl_fail()
    return nil
  res = ByteArray.new(total)
  ossl_memcpy(ossl_ptr(res), ossl_ptr(out), total) if total > 0
  out.size
  res

-> ossl_aes_fn(mode, keylen)
  if mode == "cbc"
    return OSSL_F[F_EVP_AES_128_CBC] if keylen == 16
    return OSSL_F[F_EVP_AES_192_CBC] if keylen == 24
    return OSSL_F[F_EVP_AES_256_CBC] if keylen == 32
  elsif mode == "ctr"
    return OSSL_F[F_EVP_AES_128_CTR] if keylen == 16
    return OSSL_F[F_EVP_AES_192_CTR] if keylen == 24
    return OSSL_F[F_EVP_AES_256_CTR] if keylen == 32
  elsif mode == "kw"
    return OSSL_F[F_EVP_AES_128_WRAP] if keylen == 16
    return OSSL_F[F_EVP_AES_192_WRAP] if keylen == 24
    return OSSL_F[F_EVP_AES_256_WRAP] if keylen == 32
  elsif mode == "ecb"
    return OSSL_F[F_EVP_AES_128_ECB] if keylen == 16
    return OSSL_F[F_EVP_AES_256_ECB] if keylen == 32
  0

# ---- key objects ----

-> ossl_pkey_free(pk)
  ossl_c1(OSSL_F[F_EVP_PKEY_FREE], pk) if pk != 0
  nil

# OSSL_PARAM array builder: items are [name, type, ByteArray]; type 2 = unsigned integer
# (native-endian bytes), 4 = UTF-8 string, 5 = octet string. Returns [params buffer, kept buffers].
-> ossl_params(items)
  buf = ByteArray.new(40 * (items.size + 1))
  bp = ossl_ptr(buf)
  keep = [buf]
  i = 0
  while i < items.size
    it = items[i]
    data = it[2]
    keep.push(data)
    o = i * 40
    ossl_st64(bp, o, ossl_ptr(OSSL_CSTR[it[0]]))
    ossl_st32(bp, o + 8, it[1])
    ossl_st64(bp, o + 16, ossl_ptr(data))
    ossl_st64(bp, o + 24, it[1] == 4 ? data.size - 1 : data.size)
    ossl_st64(bp, o + 32, 0)
    i += 1
  [buf, keep]

# big-endian bytes -> native (little-endian) unsigned integer bytes for an OSSL_PARAM
-> ossl_le(be)
  n = be.size
  out = ByteArray.new(n > 0 ? n : 1)
  i = 0
  while i < n
    out[i] = be[n - 1 - i]
    i += 1
  out

# EVP_PKEY from an OSSL_PARAM list; 0 when the key is rejected.
-> ossl_pkey_from(alg, selection, items)
  pr = ossl_params(items)
  ctx = ossl_c3(OSSL_F[F_EVP_PKEY_CTX_NEW_FROM_NAME], 0, ossl_ptr(OSSL_CSTR[alg]), 0)
  return 0 if ctx == 0
  slot = ByteArray.new(8)
  pk = 0
  if ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_FROMDATA_INIT], ctx)) == 1
    if ossl_sx32(ossl_c4(OSSL_F[F_EVP_PKEY_FROMDATA], ctx, ossl_ptr(slot), selection, ossl_ptr(pr[0]))) == 1
      pk = ossl_ld64(ossl_ptr(slot), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx)
  slot.size
  k = pr[1]
  i = 0
  while i < k.size
    k[i].size
    i += 1
  ossl_fail() if pk == 0
  pk

-> ossl_curve_name(bits)
  return "P-256" if bits == 256
  return "P-384" if bits == 384
  return "P-521" if bits == 521
  nil

-> ossl_curve_len(bits)
  (bits + 7) / 8

# EC key. priv: big-endian scalar or nil; pub: 04 || X || Y or nil.
-> ossl_ec_key(bits, priv, pub)
  cn = ossl_curve_name(bits)
  return 0 if cn == nil
  items = [["group", 4, OSSL_CSTR[cn]]]
  items.push(["pub", 5, pub]) if pub != nil
  items.push(["priv", 2, ossl_le(priv)]) if priv != nil
  ossl_pkey_from("EC", priv != nil ? 0x87 : 0x86, items)

-> ossl_ec_point(x, y)
  l = x.size
  p = ByteArray.new(1 + 2 * l)
  p[0] = 4
  i = 0
  while i < l
    p[1 + i] = x[i]
    p[1 + l + i] = y[i]
    i += 1
  p

# 04 || X || Y of priv * G (constant-time in OpenSSL), or nil for an out-of-range scalar.
-> ossl_ec_pub(bits, priv)
  nid = bits == 256 ? 415 : (bits == 384 ? 715 : (bits == 521 ? 716 : 0))
  return nil if nid == 0
  l = ossl_curve_len(bits)
  g = ossl_c1(OSSL_F[F_EC_GROUP_NEW_BY_CURVE_NAME], nid)
  return nil if g == 0
  bn = ossl_c3(OSSL_F[F_BN_BIN2BN], ossl_ptr(priv), priv.size, 0)
  pt = ossl_c1(OSSL_F[F_EC_POINT_NEW], g)
  out = ByteArray.new(1 + 2 * l)
  n = 0
  if ossl_sx32(ossl_c6(OSSL_F[F_EC_POINT_MUL], g, pt, bn, 0, 0, 0)) == 1
    n = ossl_c6(OSSL_F[F_EC_POINT_POINT2OCT], g, pt, 4, ossl_ptr(out), out.size, 0)
  ossl_c1(OSSL_F[F_EC_POINT_FREE], pt)
  ossl_c1(OSSL_F[F_BN_CLEAR_FREE], bn)
  ossl_c1(OSSL_F[F_EC_GROUP_FREE], g)
  priv.size
  out.size
  if n != out.size
    ossl_fail()
    return nil
  out

# A fresh EC key pair: [priv (big-endian, field length), pub (04 || X || Y)].
-> ossl_ec_keygen(bits)
  cn = ossl_curve_name(bits)
  raise "crypto: unsupported curve" if cn == nil
  l = ossl_curve_len(bits)
  ctx = ossl_c3(OSSL_F[F_EVP_PKEY_CTX_NEW_FROM_NAME], 0, ossl_ptr(OSSL_CSTR["EC"]), 0)
  slot = ByteArray.new(8)
  pk = 0
  if ctx != 0 && ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_KEYGEN_INIT], ctx)) == 1
    if ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_GROUP_NAME], ctx, ossl_ptr(OSSL_CSTR[cn]))) == 1
      if ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_GENERATE], ctx, ossl_ptr(slot))) == 1
        pk = ossl_ld64(ossl_ptr(slot), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  slot.size
  if pk == 0
    ossl_fail()
    raise "crypto: EC key generation failed"
  priv = ossl_pkey_bn(pk, "priv", l)
  pub = ossl_pkey_octets(pk, "pub", 1 + 2 * l)
  ossl_pkey_free(pk)
  raise "crypto: EC key generation failed" if priv == nil || pub == nil
  [priv, pub]

# A BIGNUM parameter of a key as len big-endian bytes (len 0: minimal length); nil when absent.
-> ossl_pkey_bn(pk, name, len)
  slot = ByteArray.new(8)
  r = ossl_sx32(ossl_c3(OSSL_F[F_EVP_PKEY_GET_BN_PARAM], pk, ossl_ptr(OSSL_CSTR[name]), ossl_ptr(slot)))
  bn = r == 1 ? ossl_ld64(ossl_ptr(slot), 0) : 0
  slot.size
  if bn == 0
    ossl_fail()
    return nil
  n = len
  n = (ossl_sx32(ossl_c1(OSSL_F[F_BN_NUM_BITS], bn)) + 7) / 8 if n == 0
  n = 1 if n == 0
  out = ByteArray.new(n)
  w = ossl_sx32(ossl_c3(OSSL_F[F_BN_BN2BINPAD], bn, ossl_ptr(out), n))
  ossl_c1(OSSL_F[F_BN_CLEAR_FREE], bn)
  out.size
  return nil if w != n
  out

-> ossl_pkey_octets(pk, name, len)
  out = ByteArray.new(len)
  ol = ByteArray.new(8)
  r = ossl_sx32(ossl_c5(OSSL_F[F_EVP_PKEY_GET_OCTET_STRING_PARAM], pk, ossl_ptr(OSSL_CSTR[name]), ossl_ptr(out), len, ossl_ptr(ol)))
  got = ossl_ld64(ossl_ptr(ol), 0)
  out.size
  ol.size
  if r != 1 || got != len
    ossl_fail()
    return nil
  out

# Diffie-Hellman between two EVP_PKEYs; nil on failure (an all-zero X25519 secret is a failure).
-> ossl_derive(mine, peer, outlen)
  ctx = ossl_c2(OSSL_F[F_EVP_PKEY_CTX_NEW], mine, 0)
  return nil if ctx == 0
  out = ByteArray.new(outlen)
  ol = ByteArray.new(8)
  ossl_st64(ossl_ptr(ol), 0, outlen)
  ok = ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_DERIVE_INIT], ctx)) == 1
  ok = ok && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_DERIVE_SET_PEER], ctx, peer)) == 1
  ok = ok && ossl_sx32(ossl_c3(OSSL_F[F_EVP_PKEY_DERIVE], ctx, ossl_ptr(out), ossl_ptr(ol))) == 1
  got = ossl_ld64(ossl_ptr(ol), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx)
  out.size
  ol.size
  if !ok || got != outlen
    ossl_fail()
    return nil
  out

# ---- X25519 ----

# RFC 7748 X25519(k, u). OpenSSL refuses a low-order point (all-zero output); callers that
# check x25519_is_zero get the all-zero string for it, as the native ladder returns.
-> ossl_x25519(k, u)
  mine = ossl_c4(OSSL_F[F_EVP_PKEY_NEW_RAW_PRIVATE_KEY], 1034, 0, ossl_ptr(k), 32)
  peer = ossl_c4(OSSL_F[F_EVP_PKEY_NEW_RAW_PUBLIC_KEY], 1034, 0, ossl_ptr(u), 32)
  k.size
  u.size
  out = nil
  out = ossl_derive(mine, peer, 32) if mine != 0 && peer != 0
  ossl_pkey_free(mine)
  ossl_pkey_free(peer)
  ossl_fail() if out == nil
  out = ByteArray.new(32) if out == nil
  out

-> ossl_raw_pub(id, priv)
  pk = ossl_c4(OSSL_F[F_EVP_PKEY_NEW_RAW_PRIVATE_KEY], id, 0, ossl_ptr(priv), 32)
  priv.size
  if pk == 0
    ossl_fail()
    return nil
  out = ByteArray.new(32)
  ol = ByteArray.new(8)
  ossl_st64(ossl_ptr(ol), 0, 32)
  r = ossl_sx32(ossl_c3(OSSL_F[F_EVP_PKEY_GET_RAW_PUBLIC_KEY], pk, ossl_ptr(out), ossl_ptr(ol)))
  ossl_pkey_free(pk)
  out.size
  ol.size
  return nil if r != 1
  out

-> ossl_x25519_base(k)
  ossl_raw_pub(1034, k)

# ---- ECDH / ECDSA ----

# x-coordinate of priv * (px, py) on P-256/384/521; nil for a point off the curve or at infinity.
-> ossl_ecdh(bits, priv, px, py)
  l = ossl_curve_len(bits)
  return nil if px.size != l || py.size != l || priv.size > l
  mine = ossl_ec_key(bits, priv, nil)
  peer = ossl_ec_key(bits, nil, ossl_ec_point(px, py))
  out = nil
  out = ossl_derive(mine, peer, l) if mine != 0 && peer != 0
  ossl_pkey_free(mine)
  ossl_pkey_free(peer)
  out

# Is (x, y) a valid public key on the curve (on the curve, not infinity, coordinates in range)?
-> ossl_ec_point_ok?(bits, x, y)
  l = ossl_curve_len(bits)
  return false if x.size != l || y.size != l
  pk = ossl_ec_key(bits, nil, ossl_ec_point(x, y))
  return false if pk == 0
  ossl_pkey_free(pk)
  true

# minimal DER INTEGER body for an unsigned big-endian number
-> ossl_der_uint(b)
  i = 0
  while i < b.size - 1 && b[i] == 0
    i += 1
  n = b.size - i
  pad = (b[i] & 0x80) != 0 ? 1 : 0
  out = ByteArray.new(2 + pad + n)
  out[0] = 0x02
  out[1] = pad + n
  j = 0
  while j < n
    out[2 + pad + j] = b[i + j]
    j += 1
  out

# raw r || s (each l bytes) -> DER ECDSA-Sig-Value
-> ossl_ecdsa_raw_to_der(raw, l)
  r = ossl_der_uint(ossl_slice(raw, 0, l))
  s = ossl_der_uint(ossl_slice(raw, l, l))
  body = r.size + s.size
  hdr = body < 128 ? 2 : 3
  out = ByteArray.new(hdr + body)
  out[0] = 0x30
  if body < 128
    out[1] = body
  else
    out[1] = 0x81
    out[2] = body
  ossl_memcpy(ossl_ptr(out) + hdr, ossl_ptr(r), r.size)
  ossl_memcpy(ossl_ptr(out) + hdr + r.size, ossl_ptr(s), s.size)
  r.size
  s.size
  out

# strict DER ECDSA-Sig-Value -> raw r || s (each l bytes); nil when malformed
-> ossl_ecdsa_der_to_raw(der, l)
  n = der.size
  return nil if n < 8 || der[0] != 0x30
  o = 2
  body = der[1]
  if body == 0x81
    return nil if n < 3
    body = der[2]
    return nil if body < 128
    o = 3
  elsif body >= 128
    return nil
  return nil if o + body != n
  out = ByteArray.new(2 * l)
  k = 0
  while k < 2
    return nil if o + 2 > n || der[o] != 0x02
    il = der[o + 1]
    return nil if il == 0 || il >= 128 || o + 2 + il > n
    s = o + 2
    return nil if (der[s] & 0x80) != 0
    return nil if il > 1 && der[s] == 0 && (der[s + 1] & 0x80) == 0
    if der[s] == 0
      s += 1
      il -= 1
    return nil if il > l
    j = 0
    while j < il
      out[k * l + l - il + j] = der[s + j]
      j += 1
    o = s + il
    k += 1
  return nil if o != n
  out

# Verify a DER signature over a message digest with the public key (qx, qy).
-> ossl_ecdsa_verify_der(bits, hash, der, qx, qy)
  l = ossl_curve_len(bits)
  return false if qx.size != l || qy.size != l
  pk = ossl_ec_key(bits, nil, ossl_ec_point(qx, qy))
  return false if pk == 0
  ctx = ossl_c2(OSSL_F[F_EVP_PKEY_CTX_NEW], pk, 0)
  r = 0
  if ctx != 0 && ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_VERIFY_INIT], ctx)) == 1
    r = ossl_sx32(ossl_c5(OSSL_F[F_EVP_PKEY_VERIFY], ctx, ossl_ptr(der), der.size, ossl_ptr(hash), hash.size))
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  ossl_pkey_free(pk)
  der.size
  hash.size
  ossl_fail() if r != 1
  r == 1

# r, s: big-endian, a leading zero byte allowed (as the X.509 path hands them over)
-> ossl_ecdsa_verify_rs(bits, hash, r, s, qx, qy)
  ossl_ecdsa_verify_der(bits, hash, ossl_ecdsa_rs_der(r, s), qx, qy)

-> ossl_ecdsa_rs_der(r, s)
  a = ossl_der_uint(r)
  b = ossl_der_uint(s)
  body = a.size + b.size
  hdr = body < 128 ? 2 : 3
  out = ByteArray.new(hdr + body)
  out[0] = 0x30
  if body < 128
    out[1] = body
  else
    out[1] = 0x81
    out[2] = body
  ossl_memcpy(ossl_ptr(out) + hdr, ossl_ptr(a), a.size)
  ossl_memcpy(ossl_ptr(out) + hdr + a.size, ossl_ptr(b), b.size)
  a.size
  b.size
  out

# Sign a message digest; raw r || s (each field-length bytes), or nil. The nonce is OpenSSL's
# (constant-time scalar multiplication, no nonce-length leak).
-> ossl_ecdsa_sign(bits, priv, hash)
  l = ossl_curve_len(bits)
  pk = ossl_ec_key(bits, priv, nil)
  return nil if pk == 0
  ctx = ossl_c2(OSSL_F[F_EVP_PKEY_CTX_NEW], pk, 0)
  sig = ByteArray.new(2 * l + 16)
  sl = ByteArray.new(8)
  ossl_st64(ossl_ptr(sl), 0, sig.size)
  ok = ctx != 0 && ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_SIGN_INIT], ctx)) == 1
  ok = ok && ossl_sx32(ossl_c5(OSSL_F[F_EVP_PKEY_SIGN], ctx, ossl_ptr(sig), ossl_ptr(sl), ossl_ptr(hash), hash.size)) == 1
  n = ossl_ld64(ossl_ptr(sl), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  ossl_pkey_free(pk)
  hash.size
  sig.size
  sl.size
  if !ok
    ossl_fail()
    return nil
  ossl_ecdsa_der_to_raw(ossl_slice(sig, 0, n), l)

# ---- EdDSA ----

-> ossl_ed25519_pub(seed)
  ossl_raw_pub(1087, seed)

-> ossl_ed25519_sign(seed, msg)
  pk = ossl_c4(OSSL_F[F_EVP_PKEY_NEW_RAW_PRIVATE_KEY], 1087, 0, ossl_ptr(seed), 32)
  seed.size
  if pk == 0
    ossl_fail()
    return nil
  r = ossl_digest_sign(pk, 0, 0, 0, msg, 64)
  ossl_pkey_free(pk)
  r

-> ossl_ed25519_verify(pub, msg, sig)
  return false if pub.size != 32 || sig.size != 64
  pk = ossl_c4(OSSL_F[F_EVP_PKEY_NEW_RAW_PUBLIC_KEY], 1087, 0, ossl_ptr(pub), 32)
  pub.size
  if pk == 0
    ossl_fail()
    return false
  r = ossl_digest_verify(pk, 0, 0, 0, msg, sig)
  ossl_pkey_free(pk)
  r

# ---- signatures over a message (hash + sign in OpenSSL) ----

# md: EVP_MD pointer or 0 (Ed25519). pad: 0 none, 1 PKCS#1 v1.5, 6 PSS. saltlen: bytes, or -1 for
# "the digest length". Returns the signature (at most maxlen bytes) or nil.
-> ossl_digest_sign(pk, md, pad, saltlen, msg, maxlen)
  mctx = ossl_c0(OSSL_F[F_EVP_MD_CTX_NEW])
  pslot = ByteArray.new(8)
  sig = ByteArray.new(maxlen)
  sl = ByteArray.new(8)
  ossl_st64(ossl_ptr(sl), 0, maxlen)
  ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_DIGESTSIGNINIT], mctx, ossl_ptr(pslot), md, 0, pk)) == 1
  pctx = ossl_ld64(ossl_ptr(pslot), 0)
  if ok && pad != 0
    ok = ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_PADDING], pctx, pad)) == 1
    ok = ok && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_PSS_SALTLEN], pctx, saltlen)) == 1 if pad == 6
  ok = ok && ossl_sx32(ossl_c5(OSSL_F[F_EVP_DIGESTSIGN], mctx, ossl_ptr(sig), ossl_ptr(sl), ossl_ptr(msg), msg.size)) == 1
  n = ossl_ld64(ossl_ptr(sl), 0)
  ossl_c1(OSSL_F[F_EVP_MD_CTX_FREE], mctx)
  pslot.size
  msg.size
  sig.size
  sl.size
  if !ok
    ossl_fail()
    return nil
  return sig if n == maxlen
  ossl_slice(sig, 0, n)

-> ossl_digest_verify(pk, md, pad, saltlen, msg, sig)
  mctx = ossl_c0(OSSL_F[F_EVP_MD_CTX_NEW])
  pslot = ByteArray.new(8)
  ok = ossl_sx32(ossl_c5(OSSL_F[F_EVP_DIGESTVERIFYINIT], mctx, ossl_ptr(pslot), md, 0, pk)) == 1
  pctx = ossl_ld64(ossl_ptr(pslot), 0)
  if ok && pad != 0
    ok = ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_PADDING], pctx, pad)) == 1
    ok = ok && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_PSS_SALTLEN], pctx, saltlen)) == 1 if pad == 6
  r = 0
  r = ossl_sx32(ossl_c5(OSSL_F[F_EVP_DIGESTVERIFY], mctx, ossl_ptr(sig), sig.size, ossl_ptr(msg), msg.size)) if ok
  ossl_c1(OSSL_F[F_EVP_MD_CTX_FREE], mctx)
  pslot.size
  msg.size
  sig.size
  ossl_fail() if r != 1
  r == 1

# ---- RSA ----

# n, e (and d, p, q, dp, dq, qi when private): big-endian bytes. p..qi may be nil (no CRT).
-> ossl_rsa_key(n, e, d, p, q, dp, dq, qi)
  items = [["n", 2, ossl_le(n)], ["e", 2, ossl_le(e)]]
  if d != nil
    items.push(["d", 2, ossl_le(d)])
    if p != nil && q != nil && dp != nil && dq != nil && qi != nil
      items.push(["rsa-factor1", 2, ossl_le(p)])
      items.push(["rsa-factor2", 2, ossl_le(q)])
      items.push(["rsa-exponent1", 2, ossl_le(dp)])
      items.push(["rsa-exponent2", 2, ossl_le(dq)])
      items.push(["rsa-coefficient1", 2, ossl_le(qi)])
  ossl_pkey_from("RSA", d != nil ? 0x87 : 0x86, items)

# PKCS#1 v1.5 (pss false) or PSS verification of sig over data, hashing with mdi.
-> ossl_rsa_verify(n, e, mdi, data, sig, pss, saltlen)
  pk = ossl_rsa_key(n, e, nil, nil, nil, nil, nil, nil)
  return false if pk == 0
  r = ossl_digest_verify(pk, OSSL_MD[mdi], pss ? 6 : 1, saltlen, data, sig)
  ossl_pkey_free(pk)
  r

# RSA-OAEP with MGF1 over the same hash. Returns bytes or nil.
-> ossl_rsa_oaep(pk, mdi, label, data, enc)
  ctx = ossl_c2(OSSL_F[F_EVP_PKEY_CTX_NEW], pk, 0)
  return nil if ctx == 0
  out = ByteArray.new(1024 + 16)
  ol = ByteArray.new(8)
  ossl_st64(ossl_ptr(ol), 0, out.size)
  ok = ossl_sx32(ossl_c1(OSSL_F[enc ? F_EVP_PKEY_ENCRYPT_INIT : F_EVP_PKEY_DECRYPT_INIT], ctx)) == 1
  ok = ok && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_PADDING], ctx, 4)) == 1
  ok = ok && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_OAEP_MD], ctx, OSSL_MD[mdi])) == 1
  ok = ok && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_MGF1_MD], ctx, OSSL_MD[mdi])) == 1
  if ok && label.size > 0
    # the context takes ownership of an OPENSSL_malloc'ed copy
    lp = ossl_c3(OSSL_F[F_CRYPTO_MALLOC], label.size, 0, 0)
    ossl_memcpy(lp, ossl_ptr(label), label.size)
    ok = ossl_sx32(ossl_c3(OSSL_F[F_EVP_PKEY_CTX_SET0_RSA_OAEP_LABEL], ctx, lp, label.size)) == 1
    ossl_c3(OSSL_F[F_CRYPTO_FREE], lp, 0, 0) if !ok
  ok = ok && ossl_sx32(ossl_c5(OSSL_F[enc ? F_EVP_PKEY_ENCRYPT : F_EVP_PKEY_DECRYPT], ctx, ossl_ptr(out), ossl_ptr(ol), ossl_ptr(data), data.size)) == 1
  n = ossl_ld64(ossl_ptr(ol), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx)
  label.size
  data.size
  out.size
  ol.size
  if !ok
    ossl_fail()
    return nil
  ossl_slice(out, 0, n)

# A fresh RSA key: {"n","e","d","p","q","dp","dq","qi"} as big-endian bytes; e is the public exponent bytes.
-> ossl_rsa_keygen(bits, e)
  ctx = ossl_c3(OSSL_F[F_EVP_PKEY_CTX_NEW_FROM_NAME], 0, ossl_ptr(OSSL_CSTR["RSA"]), 0)
  slot = ByteArray.new(8)
  pk = 0
  ebn = ossl_c3(OSSL_F[F_BN_BIN2BN], ossl_ptr(e), e.size, 0)
  if ctx != 0 && ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_KEYGEN_INIT], ctx)) == 1
    if ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET_RSA_KEYGEN_BITS], ctx, bits)) == 1
      if ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_CTX_SET1_RSA_KEYGEN_PUBEXP], ctx, ebn)) == 1
        if ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_GENERATE], ctx, ossl_ptr(slot))) == 1
          pk = ossl_ld64(ossl_ptr(slot), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  ossl_c1(OSSL_F[F_BN_FREE], ebn) if ebn != 0
  e.size
  slot.size
  if pk == 0
    ossl_fail()
    return nil
  out = {"n" => ossl_pkey_bn(pk, "n", 0), "e" => ossl_pkey_bn(pk, "e", 0), "d" => ossl_pkey_bn(pk, "d", 0), "p" => ossl_pkey_bn(pk, "rsa-factor1", 0), "q" => ossl_pkey_bn(pk, "rsa-factor2", 0), "dp" => ossl_pkey_bn(pk, "rsa-exponent1", 0), "dq" => ossl_pkey_bn(pk, "rsa-exponent2", 0), "qi" => ossl_pkey_bn(pk, "rsa-coefficient1", 0)}
  ossl_pkey_free(pk)
  out

# ---- ML-KEM-768 (OpenSSL 3.5+) ----

-> ossl_has_mlkem?
  OSSL_STATE[3] == true

# [ek (1184), dk (2400)]
-> ossl_mlkem768_keygen
  ctx = ossl_c3(OSSL_F[F_EVP_PKEY_CTX_NEW_FROM_NAME], 0, ossl_ptr(OSSL_CSTR["ML-KEM-768"]), 0)
  slot = ByteArray.new(8)
  pk = 0
  if ctx != 0 && ossl_sx32(ossl_c1(OSSL_F[F_EVP_PKEY_KEYGEN_INIT], ctx)) == 1
    if ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_GENERATE], ctx, ossl_ptr(slot))) == 1
      pk = ossl_ld64(ossl_ptr(slot), 0)
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  slot.size
  if pk == 0
    ossl_fail()
    return nil
  ek = ossl_pkey_octets(pk, "pub", 1184)
  dk = ossl_pkey_octets(pk, "priv", 2400)
  ossl_pkey_free(pk)
  return nil if ek == nil || dk == nil
  [ek, dk]

# [shared secret (32), ciphertext (1088)], or nil for a bad encapsulation key
-> ossl_mlkem768_encaps(ek)
  pk = ossl_pkey_from("ML-KEM-768", 0x86, [["pub", 5, ek]])
  return nil if pk == 0
  ctx = ossl_c2(OSSL_F[F_EVP_PKEY_CTX_NEW], pk, 0)
  ct = ByteArray.new(1088)
  ss = ByteArray.new(32)
  cl = ByteArray.new(8)
  sl = ByteArray.new(8)
  ossl_st64(ossl_ptr(cl), 0, 1088)
  ossl_st64(ossl_ptr(sl), 0, 32)
  ok = ctx != 0 && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_ENCAPSULATE_INIT], ctx, 0)) == 1
  ok = ok && ossl_sx32(ossl_c5(OSSL_F[F_EVP_PKEY_ENCAPSULATE], ctx, ossl_ptr(ct), ossl_ptr(cl), ossl_ptr(ss), ossl_ptr(sl))) == 1
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  ossl_pkey_free(pk)
  ct.size
  ss.size
  cl.size
  sl.size
  if !ok
    ossl_fail()
    return nil
  [ss, ct]

# shared secret (32) with implicit rejection, or nil for a malformed decapsulation key
-> ossl_mlkem768_decaps(dk, ct)
  pk = ossl_pkey_from("ML-KEM-768", 0x87, [["priv", 5, dk]])
  return nil if pk == 0
  ctx = ossl_c2(OSSL_F[F_EVP_PKEY_CTX_NEW], pk, 0)
  ss = ByteArray.new(32)
  sl = ByteArray.new(8)
  ossl_st64(ossl_ptr(sl), 0, 32)
  ok = ctx != 0 && ossl_sx32(ossl_c2(OSSL_F[F_EVP_PKEY_DECAPSULATE_INIT], ctx, 0)) == 1
  ok = ok && ossl_sx32(ossl_c5(OSSL_F[F_EVP_PKEY_DECAPSULATE], ctx, ossl_ptr(ss), ossl_ptr(sl), ossl_ptr(ct), ct.size)) == 1
  ossl_c1(OSSL_F[F_EVP_PKEY_CTX_FREE], ctx) if ctx != 0
  ossl_pkey_free(pk)
  ct.size
  ss.size
  sl.size
  if !ok
    ossl_fail()
    return nil
  ss
