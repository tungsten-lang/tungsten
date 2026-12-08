# TLS over OpenSSL for the pure-Tungsten runtime (a TLS=1 / TUNGSTEN_TLS=1 build).
#
# core/runtime/program_slice_tls.w compiles this module where program_slice.w
# compiles ./tls_stub: the two define the same exported surface, so a program is
# linked against exactly one of them. The compiler picks the slice, and links
# libssl and libcrypto, from the one OpenSSL lookup (`openssl_lookup` in
# compiler/lib/driver/ir.w; `bin/commands/toolchain.sh openssl` is the same rule
# in shell). Replaces runtime/tls.c.
#
# - Non-blocking handshakes and I/O: on WANT_READ / WANT_WRITE the goroutine
#   parks on the socket, bounded by the Socket#set_timeout read deadline.
# - Client: TLS 1.2+, the default CA paths (SSL_CERT_FILE / SSL_CERT_DIR are
#   honoured), peer verification always on, SNI and host-name check for a DNS
#   name, address check for an IP literal, ALPN http/1.1.
# - Server: TLS 1.3 only, AES-GCM first, ALPN http/1.1 (the pure-Tungsten
#   server speaks HTTP/1.1 only, so h2 is never selected), kTLS where OpenSSL
#   installs it.
# - RSA keys, JWK, RS256 signatures and CSRs for ACME.
#
# Only functions that OpenSSL 3 and OpenSSL 4 both export, none of them
# deprecated in 4.0 (so no SSL_set1_host, no X509_REQ_get_subject_name write
# access), and no variadic ones (arm64 Darwin passes variadic arguments on the
# stack). Header macros are written out as the calls they expand to:
#   SSL_CTX_set_min_proto_version  SSL_CTX_ctrl(ctx, 123, version, NULL)
#   SSL_set_tlsext_host_name       SSL_ctrl(ssl, 55, 0, name)
#   BIO_get_ktls_send / _recv      BIO_ctrl(bio, 73 / 76, 0, NULL)
#   BN_num_bytes                   (BN_num_bits(bn) + 7) / 8
#   EVP_DigestSignUpdate           EVP_DigestUpdate
# An `int` result is the low 32 bits of the register: `__net_sext32` it.

fn __tls_alpn_cb_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_tls_alpn_select_cb to i64
      ret i64 %p
  IR

# One 64-byte block at `__http_state_get() + 48` (the zstd table's neighbour):
#   +0 server SSL_CTX   +8 client SSL_CTX   +16 cert path   +24 key path
fn __tls_state() i64
  hst = __http_state_get()
  p = raw_atomic_load_u64(hst + 48) ## i64
  if p != 0
    return p
  nb = calloc(1, 64) ## i64
  if raw_atomic_cas_u64(hst + 48, 0 ## u64, nb ## u64) != 0
    return nb
  free(nb)
  raw_atomic_load_u64(hst + 48) ## i64

fn __tls_socket_ptr(v) (i64) i64
  if __wv_is_obj?(v)
    p = v & -16
    sub = v & 15
    if p != 0 && (sub == 10 || (sub == 0 && raw_load_u8(p, 0) == 3))
      return p
  0

# Park until the fd is ready for what OpenSSL is waiting on. 0 only when
# `deadline_ticks` (0 = none) expired first; without a deadline an unready
# return is a bounded poll slice and the caller retries.
fn __tls_park(fd, ssl_err, deadline_ticks) (i64, i64, i64) i64
  ready = 1 ## i64
  if ssl_err == 2
    ready = w_socket_park_until(fd, 1, deadline_ticks)
  elsif ssl_err == 3
    ready = w_socket_park_until(fd, 2, deadline_ticks)
  (ready != 0 || deadline_ticks <= 0) ? 1 : 0

# Run SSL_accept (server = 1) or SSL_connect to completion.
# 1 = done, 0 = the deadline expired, -1 = the handshake failed.
fn __tls_handshake(ssl, fd, server, deadline_ticks) (i64, i64, i64, i64) i64
  while true
    ccall_nobox("ERR_clear_error")
    ret = 0 ## i64
    if server != 0
      ret = __net_sext32(ccall_nobox("SSL_accept", ssl))
    else
      ret = __net_sext32(ccall_nobox("SSL_connect", ssl))
    if ret == 1
      return 1
    err = __net_sext32(ccall_nobox("SSL_get_error", ssl, ret))
    if err != 2 && err != 3
      return -1
    if __tls_park(fd, err, deadline_ticks) == 0
      return 0
  -1

# "RuntimeError: <what>: <detail>" with a C-string detail.
fn __tls_raise_detail(what, detail) (i64, i64) i64
  Tungsten.cold!
  wl = strlen(what) ## i64
  dl = detail != 0 ? (strlen(detail) ## i64) : 0
  buf = malloc(wl + dl + 3) ## i64
  memcpy(buf, what, wl)
  n = wl
  if dl > 0
    raw_store_u8(buf, n, 58)
    raw_store_u8(buf, n + 1, 32)
    memcpy(buf + n + 2, detail, dl)
    n = n + 2 + dl
  msg = w_rt_string_n(buf, n)
  free(buf)
  w_raise(msg)
  0

# ---- Server ----

# Prefers nothing over http/1.1: this runtime's server has no HTTP/2 framing,
# so selecting h2 would answer an HTTP/2 client with HTTP/1.1 bytes.
fn __w_tls_alpn_select_cb(ssl, out, outlen, inp, inlen_raw, arg) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_tls_alpn_select_cb", "i32(ptr,ptr,ptr,ptr,i32,ptr)")
  inlen = __net_zext32(inlen_raw)
  p = 0 ## i64
  while p < inlen
    n = raw_load_u8(inp, p) ## i64
    p += 1
    if p + n > inlen
      break
    if n == 8 && raw_load_u64(inp, p) == 0x312E_312F_7074_7468
      ptr_store_u64(out, (inp + p) ## u64)
      raw_store_u8(outlen, 0, 8)
      return 0
    p += n
  3

fn w_tls_init() i64
  Tungsten.export!("w_tls_init")
  st = __tls_state()
  if raw_atomic_load_u64(st) != 0
    return 2
  ccall_nobox("OPENSSL_init_ssl", 0x0020_0002, 0)
  ctx = ccall_nobox("SSL_CTX_new", ccall_nobox("TLS_server_method")) ## i64
  if ctx == 0
    w_raise_cstr_msg("RuntimeError: TLS: failed to create SSL context")
  # TLS 1.3 only. AES-GCM first: it is what kTLS offloads.
  ccall_nobox("SSL_CTX_ctrl", ctx, 123, 0x0304, 0)
  ccall_nobox("SSL_CTX_set_ciphersuites", ctx, w_rt_as_str(wvalue_bits("TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256")))
  # SSL_OP_CIPHER_SERVER_PREFERENCE (bit 22) | SSL_OP_ENABLE_KTLS (bit 3)
  ccall_nobox("SSL_CTX_set_options", ctx, 0x0040_0008)
  ccall_nobox("SSL_CTX_set_alpn_select_cb", ctx, __tls_alpn_cb_addr(0), 0)
  # Publish the configured context; a racing caller keeps the winner's.
  if raw_atomic_cas_u64(st, 0 ## u64, ctx ## u64) == 0
    ccall_nobox("SSL_CTX_free", ctx)
  2

fn w_tls_load_cert(cert_path, key_path) (i64, i64) i64
  Tungsten.export!("w_tls_load_cert", "i64(ptr,ptr)")
  st = __tls_state()
  if raw_atomic_load_u64(st) == 0
    w_tls_init()
  ctx = raw_atomic_load_u64(st) ## i64
  # Keep our own copies: the callers' strings are temporaries, and HTTP/3's
  # separate context asks for the paths later.
  cert = strdup(cert_path) ## i64
  key = strdup(key_path) ## i64
  ccall_nobox("ERR_clear_error")
  if __net_sext32(ccall_nobox("SSL_CTX_use_certificate_chain_file", ctx, cert)) != 1
    free(cert)
    free(key)
    w_raise_cstr_msg("RuntimeError: TLS: failed to load certificate")
  if __net_sext32(ccall_nobox("SSL_CTX_use_PrivateKey_file", ctx, key, 1)) != 1
    free(cert)
    free(key)
    w_raise_cstr_msg("RuntimeError: TLS: failed to load private key")
  if __net_sext32(ccall_nobox("SSL_CTX_check_private_key", ctx)) != 1
    free(cert)
    free(key)
    w_raise_cstr_msg("RuntimeError: TLS: certificate and private key do not match")
  # A reload leaves the previous copies allocated: a reader may still hold them.
  raw_atomic_store_u64(st + 16, cert ## u64)
  raw_atomic_store_u64(st + 24, key ## u64)
  2

fn w_tls_server_configured() i64
  Tungsten.export!("w_tls_server_configured", "i32")
  raw_atomic_load_u64(__tls_state()) != 0 ? 1 : 0

fn w_tls_get_cert_path() i64
  Tungsten.export!("w_tls_get_cert_path", "ptr")
  raw_atomic_load_u64(__tls_state() + 16) ## i64

fn w_tls_get_key_path() i64
  Tungsten.export!("w_tls_get_key_path", "ptr")
  raw_atomic_load_u64(__tls_state() + 24) ## i64

fn w_tls_wrap(sock) (i64) i64
  Tungsten.export!("w_tls_wrap")
  ctx = raw_atomic_load_u64(__tls_state()) ## i64
  if ctx == 0
    w_raise_cstr_msg("RuntimeError: TLS: context not initialized (call w_tls_init first)")
  s = __tls_socket_ptr(sock)
  if s == 0
    w_raise_cstr_msg("RuntimeError: TLS: expected a socket")
  ssl = ccall_nobox("SSL_new", ctx) ## i64
  if ssl == 0
    w_raise_cstr_msg("RuntimeError: TLS: failed to create SSL object")
  fd = raw_load_i32(s, 4) ## i64
  ccall_nobox("SSL_set_fd", ssl, fd)
  hs = __tls_handshake(ssl, fd, 1, w_socket_read_deadline_ticks(s))
  if hs != 1
    ccall_nobox("SSL_free", ssl)
    if hs == 0
      w_raise_cstr_msg("RuntimeError: TLS: handshake timed out")
    w_raise_cstr_msg("RuntimeError: TLS: handshake failed")
  raw_store_u64(s, 16, ssl ## u64)
  # With kTLS installed the kernel does the record layer and the socket code
  # uses plain read/write. BIO_ctrl answers 0 where OpenSSL has no kTLS.
  if (ccall_nobox("BIO_ctrl", ccall_nobox("SSL_get_wbio", ssl), 73, 0, 0) ## i64) > 0 && (ccall_nobox("BIO_ctrl", ccall_nobox("SSL_get_rbio", ssl), 76, 0, 0) ## i64) > 0
    raw_store_u32(s, 24, 1)
  sock

# ---- Transport (called by the socket code when the socket has an SSL) ----

fn w_tls_read(s, buf, len) (i64, i64, i64) i64
  Tungsten.export!("w_tls_read", "i64(ptr,ptr,i64)")
  ssl = raw_load_u64(s, 16) ## i64
  fd = raw_load_i32(s, 4) ## i64
  want = len > 0x4000_0000 ? 0x4000_0000 : len
  # The Socket#set_timeout read deadline, taken once per call as the plain
  # socket read does; expiry reads as EOF (0).
  deadline_ticks = w_socket_read_deadline_ticks(s)
  while true
    ccall_nobox("ERR_clear_error")
    n = __net_sext32(ccall_nobox("SSL_read", ssl, buf, want))
    if n > 0
      return n
    err = __net_sext32(ccall_nobox("SSL_get_error", ssl, n))
    if err == 6
      return 0
    if err != 2 && err != 3
      return -1
    if __tls_park(fd, err, deadline_ticks) == 0
      return 0
  -1

fn w_tls_write(s, buf, len) (i64, i64, i64) i64
  Tungsten.export!("w_tls_write", "i64(ptr,ptr,i64)")
  ssl = raw_load_u64(s, 16) ## i64
  fd = raw_load_i32(s, 4) ## i64
  want = len > 0x4000_0000 ? 0x4000_0000 : len
  while true
    ccall_nobox("ERR_clear_error")
    n = __net_sext32(ccall_nobox("SSL_write", ssl, buf, want))
    if n > 0
      return n
    err = __net_sext32(ccall_nobox("SSL_get_error", ssl, n))
    if err != 2 && err != 3
      return -1
    __tls_park(fd, err, 0)
  -1

fn w_tls_socket_cleanup(s) (i64) i64
  Tungsten.export!("w_tls_socket_cleanup", "void(ptr)")
  if s != 0
    ssl = raw_load_u64(s, 16) ## i64
    if ssl != 0
      ccall_nobox("SSL_free", ssl)
      raw_store_u64(s, 16, 0)
  0

fn w_socket_alpn_protocol(sock) (i64) i64
  Tungsten.export!("w_socket_alpn_protocol")
  s = __tls_socket_ptr(sock)
  if s == 0
    return 0
  ssl = raw_load_u64(s, 16) ## i64
  if ssl == 0
    return 0
  out = stack_alloc(16)
  ptr_store_u64(out, 0, 0)
  ptr_store_u64(out, 8, 0)
  ccall_nobox("SSL_get0_alpn_selected", ssl, out, out + 8)
  proto = ptr_load_u64(out, 0) ## i64
  plen = __net_zext32(ptr_load_u64(out, 8) ## i64)
  if proto == 0 || plen == 0
    return 0
  w_rt_string_n(proto, plen)

# ---- Client ----

fn __tls_client_ctx() i64
  st = __tls_state()
  ctx = raw_atomic_load_u64(st + 8) ## i64
  if ctx != 0
    return ctx
  ctx = ccall_nobox("SSL_CTX_new", ccall_nobox("TLS_client_method")) ## i64
  if ctx == 0
    w_raise_cstr_msg("RuntimeError: TLS: failed to create client SSL context")
  # TLS 1.2 or newer: some servers have no 1.3.
  ccall_nobox("SSL_CTX_ctrl", ctx, 123, 0x0303, 0)
  ccall_nobox("ERR_clear_error")
  if __net_sext32(ccall_nobox("SSL_CTX_set_default_verify_paths", ctx)) != 1
    ccall_nobox("SSL_CTX_free", ctx)
    w_raise_cstr_msg("RuntimeError: TLS: failed to load default CA certificates")
  # SSL_VERIFY_PEER: the handshake itself fails on an untrusted chain.
  ccall_nobox("SSL_CTX_set_verify", ctx, 1, 0)
  # The HTTP/1.1 client is the only consumer: offering h2 would negotiate
  # HTTP/2 and then send HTTP/1.1 bytes. Wire format: length byte, name.
  alpn = stack_alloc(16)
  raw_store_u8(alpn, 0, 8)
  raw_store_u64(alpn, 1, 0x312E_312F_7074_7468)
  if __net_sext32(ccall_nobox("SSL_CTX_set_alpn_protos", ctx, alpn, 9)) != 0
    ccall_nobox("SSL_CTX_free", ctx)
    w_raise_cstr_msg("RuntimeError: TLS: failed to configure client ALPN")
  if raw_atomic_cas_u64(st + 8, 0 ## u64, ctx ## u64) == 0
    ccall_nobox("SSL_CTX_free", ctx)
  raw_atomic_load_u64(st + 8) ## i64

fn w_tls_client_wrap(sock, hostname) (i64, i64) i64
  Tungsten.export!("w_tls_client_wrap", "i64(i64,ptr)")
  ctx = __tls_client_ctx()
  s = __tls_socket_ptr(sock)
  if s == 0
    w_raise_cstr_msg("RuntimeError: TLS: expected a socket")
  ssl = ccall_nobox("SSL_new", ctx) ## i64
  if ssl == 0
    w_raise_cstr_msg("RuntimeError: TLS: failed to create client SSL object")
  fd = raw_load_i32(s, 4) ## i64
  ccall_nobox("SSL_set_fd", ssl, fd)
  # An IP literal is checked against the certificate's address entries and
  # sends no SNI; anything else is a DNS name: SNI plus the host-name check.
  param = ccall_nobox("SSL_get0_param", ssl) ## i64
  verify_set = __net_sext32(ccall_nobox("X509_VERIFY_PARAM_set1_ip_asc", param, hostname))
  if verify_set != 1
    verify_set = 0
    if (ccall_nobox("SSL_ctrl", ssl, 55, 0, hostname) ## i64) == 1
      verify_set = __net_sext32(ccall_nobox("X509_VERIFY_PARAM_set1_host", param, hostname, 0))
  if verify_set != 1
    ccall_nobox("SSL_free", ssl)
    w_raise_cstr_msg("RuntimeError: TLS: failed to configure hostname verification")
  # HTTP.request sets the socket timeout before wrapping; it bounds the handshake.
  hs = __tls_handshake(ssl, fd, 0, w_socket_read_deadline_ticks(s))
  vr = ccall_nobox("SSL_get_verify_result", ssl) ## i64
  if hs == 0
    ccall_nobox("SSL_free", ssl)
    w_raise_cstr_msg("RuntimeError: TLS: client handshake timed out")
  if vr != 0
    reason = ccall_nobox("X509_verify_cert_error_string", vr) ## i64
    ccall_nobox("SSL_free", ssl)
    __tls_raise_detail(w_rt_as_str(wvalue_bits("RuntimeError: TLS: certificate verification failed")), reason)
  if hs != 1
    ccall_nobox("SSL_free", ssl)
    w_raise_cstr_msg("RuntimeError: TLS: client handshake failed")
  raw_store_u64(s, 16, ssl ## u64)
  sock

# ---- RSA for ACME (JWS signing, CSR) ----
#
# A key handle is an 8-byte ByteArray holding the EVP_PKEY pointer: a WValue has
# no pointer-with-finalizer type. The array's own free does not release the
# key, so callers must call w_crypto_free_key; that zeroes the slot, and any
# later use raises.

fn __tls_key_slot(key) (i64) i64
  if !__wv_is_array?(key)
    return 0
  m = WArrayMetaView.at(__wv_arr_ptr(key))
  if m$ebits != 8 || m$size != 8
    return 0
  (m$slots ## i64) + (m$start ## i64)

fn __tls_pkey(key) (i64) i64
  slot = __tls_key_slot(key)
  if slot == 0
    w_raise_cstr_msg("RuntimeError: Crypto: invalid key handle")
  pkey = ptr_load_u64(slot, 0) ## i64
  if pkey == 0
    w_raise_cstr_msg("RuntimeError: Crypto: use-after-free on key handle (already freed)")
  pkey

fn w_crypto_generate_rsa_key(bits_in) (i64) i64
  Tungsten.export!("w_crypto_generate_rsa_key")
  # runtime.h declares a raw int64_t; a Tungsten `ccall` passes a boxed Int.
  bits = __wv_is_int?(bits_in) ? __wv_as_int(bits_in) : bits_in
  # EVP_PKEY_RSA = 6
  pctx = ccall_nobox("EVP_PKEY_CTX_new_id", 6, 0) ## i64
  if pctx == 0
    w_raise_cstr_msg("RuntimeError: Crypto: failed to create RSA context")
  if __net_sext32(ccall_nobox("EVP_PKEY_keygen_init", pctx)) <= 0 || __net_sext32(ccall_nobox("EVP_PKEY_CTX_set_rsa_keygen_bits", pctx, bits)) <= 0
    ccall_nobox("EVP_PKEY_CTX_free", pctx)
    w_raise_cstr_msg("RuntimeError: Crypto: failed to init RSA keygen")
  out = stack_alloc(8)
  ptr_store_u64(out, 0, 0)
  if __net_sext32(ccall_nobox("EVP_PKEY_keygen", pctx, out)) <= 0
    ccall_nobox("EVP_PKEY_CTX_free", pctx)
    w_raise_cstr_msg("RuntimeError: Crypto: RSA key generation failed")
  ccall_nobox("EVP_PKEY_CTX_free", pctx)
  kb = w_bytes_new(8)
  ptr_store_u64(WArrayMetaView.at(__wv_arr_ptr(kb))$slots ## i64, 0, ptr_load_u64(out, 0))
  kb

fn w_crypto_free_key(key) (i64) i64
  Tungsten.export!("w_crypto_free_key")
  slot = __tls_key_slot(key)
  if slot != 0
    pkey = ptr_load_u64(slot, 0) ## i64
    if pkey != 0
      ccall_nobox("EVP_PKEY_free", pkey)
      ptr_store_u64(slot, 0, 0)
  2

# base64url (no padding) of `len` bytes into a malloc'd, NUL-terminated buffer.
fn __tls_b64url(data, len) (i64, i64) i64
  abc = w_rt_as_str(wvalue_bits("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"))
  out = malloc(((len + 2) / 3) * 4 + 1) ## i64
  j = 0 ## i64
  i = 0 ## i64
  while i < len
    t = (raw_load_u8(data, i) ## i64) << 16
    if i + 1 < len
      t = t | ((raw_load_u8(data, i + 1) ## i64) << 8)
    if i + 2 < len
      t = t | (raw_load_u8(data, i + 2) ## i64)
    raw_store_u8(out, j, raw_load_u8(abc, (t >> 18) & 63))
    raw_store_u8(out, j + 1, raw_load_u8(abc, (t >> 12) & 63))
    j += 2
    if i + 1 < len
      raw_store_u8(out, j, raw_load_u8(abc, (t >> 6) & 63))
      j += 1
    if i + 2 < len
      raw_store_u8(out, j, raw_load_u8(abc, t & 63))
      j += 1
    i += 3
  raw_store_u8(out, j, 0)
  out

# base64url of the RSA parameter `name` ("n" or "e"); 0 when the key has none.
fn __tls_rsa_param_b64url(pkey, name) (i64, i64) i64
  slot = stack_alloc(8)
  ptr_store_u64(slot, 0, 0)
  ccall_nobox("EVP_PKEY_get_bn_param", pkey, name, slot)
  bn = ptr_load_u64(slot, 0) ## i64
  if bn == 0
    return 0
  nbytes = (__net_sext32(ccall_nobox("BN_num_bits", bn)) + 7) / 8
  buf = malloc(nbytes > 0 ? nbytes : 1) ## i64
  ccall_nobox("BN_bn2bin", bn, buf)
  ccall_nobox("BN_free", bn)
  res = __tls_b64url(buf, nbytes)
  free(buf)
  res

fn __tls_put(dst, at, src) (i64, i64, i64) i64
  n = strlen(src) ## i64
  memcpy(dst + at, src, n)
  at + n

# {"kty":"RSA","n":"…","e":"…"}, or the RFC 7638 member order
# {"e":"…","kty":"RSA","n":"…"} for a thumbprint; malloc'd, NUL-terminated.
fn __tls_rsa_jwk_json(pkey, thumb_order) (i64, i64) i64
  n64 = __tls_rsa_param_b64url(pkey, w_rt_as_str(wvalue_bits("n")))
  e64 = __tls_rsa_param_b64url(pkey, w_rt_as_str(wvalue_bits("e")))
  if n64 == 0 || e64 == 0
    free(n64) if n64 != 0
    free(e64) if e64 != 0
    return 0
  json = malloc((strlen(n64) ## i64) + (strlen(e64) ## i64) + 64) ## i64
  at = 0 ## i64
  if thumb_order != 0
    at = __tls_put(json, at, w_rt_as_str(wvalue_bits("{\"e\":\"")))
    at = __tls_put(json, at, e64)
    at = __tls_put(json, at, w_rt_as_str(wvalue_bits("\",\"kty\":\"RSA\",\"n\":\"")))
    at = __tls_put(json, at, n64)
  else
    at = __tls_put(json, at, w_rt_as_str(wvalue_bits("{\"kty\":\"RSA\",\"n\":\"")))
    at = __tls_put(json, at, n64)
    at = __tls_put(json, at, w_rt_as_str(wvalue_bits("\",\"e\":\"")))
    at = __tls_put(json, at, e64)
  at = __tls_put(json, at, w_rt_as_str(wvalue_bits("\"}")))
  raw_store_u8(json, at, 0)
  free(n64)
  free(e64)
  json

fn w_crypto_rsa_public_jwk(key) (i64) i64
  Tungsten.export!("w_crypto_rsa_public_jwk")
  json = __tls_rsa_jwk_json(__tls_pkey(key), 0)
  if json == 0
    w_raise_cstr_msg("RuntimeError: Crypto: failed to extract RSA public key components")
  w_rt_string_take(json, strlen(json))

fn w_crypto_rsa_thumbprint(key) (i64) i64
  Tungsten.export!("w_crypto_rsa_thumbprint")
  json = __tls_rsa_jwk_json(__tls_pkey(key), 1)
  if json == 0
    w_raise_cstr_msg("RuntimeError: Crypto: failed to extract RSA params for thumbprint")
  hash = stack_alloc(72)
  raw_store_u32(hash, 64, 0)
  ok = __net_sext32(ccall_nobox("EVP_Digest", json, strlen(json), hash, hash + 64, ccall_nobox("EVP_sha256"), 0))
  free(json)
  if ok != 1
    w_raise_cstr_msg("RuntimeError: Crypto: SHA-256 failed")
  thumb = __tls_b64url(hash, 32)
  w_rt_string_take(thumb, strlen(thumb))

fn w_crypto_rsa_sign_sha256(key, data) (i64, i64) i64
  Tungsten.export!("w_crypto_rsa_sign_sha256")
  pkey = __tls_pkey(key)
  inp = 0 ## i64
  inlen = 0 ## i64
  sv = stack_alloc(32)
  if __wv_is_array?(data) && WArrayMetaView.at(__wv_arr_ptr(data))$ebits == 8
    dm = WArrayMetaView.at(__wv_arr_ptr(data))
    inp = (dm$slots ## i64) + (dm$start ## i64)
    inlen = dm$size ## i64
  else
    dv = __wv_is_rope?(data) ? w_rope_flatten(data) : data
    if !__wv_is_stringy?(dv)
      w_raise_cstr_msg("RuntimeError: Crypto: expected string or bytes")
    w_str_data(dv, sv, sv + 16, sv + 24)
    inp = ptr_load_u64(sv, 16) ## i64
    inlen = ptr_load_u64(sv, 24) ## i64
  md = ccall_nobox("EVP_MD_CTX_new") ## i64
  if md == 0
    w_raise_cstr_msg("RuntimeError: Crypto: failed to create digest context")
  if __net_sext32(ccall_nobox("EVP_DigestSignInit", md, 0, ccall_nobox("EVP_sha256"), 0, pkey)) <= 0
    ccall_nobox("EVP_MD_CTX_free", md)
    w_raise_cstr_msg("RuntimeError: Crypto: sign init failed")
  if __net_sext32(ccall_nobox("EVP_DigestUpdate", md, inp, inlen)) <= 0
    ccall_nobox("EVP_MD_CTX_free", md)
    w_raise_cstr_msg("RuntimeError: Crypto: sign update failed")
  slen = stack_alloc(8)
  ptr_store_u64(slen, 0, 0)
  ccall_nobox("EVP_DigestSignFinal", md, 0, slen)
  cap = ptr_load_u64(slen, 0) ## i64
  sig = malloc(cap > 0 ? cap : 1) ## i64
  if __net_sext32(ccall_nobox("EVP_DigestSignFinal", md, sig, slen)) <= 0
    ccall_nobox("EVP_MD_CTX_free", md)
    free(sig)
    w_raise_cstr_msg("RuntimeError: Crypto: signing failed")
  ccall_nobox("EVP_MD_CTX_free", md)
  res = w_bytes_from_data(sig, ptr_load_u64(slen, 0) ## i64)
  free(sig)
  res

# A DER PKCS#10 request for `domains`: CN = the first, SAN = all of them.
fn w_crypto_generate_csr(key, domains) (i64, i64) i64
  Tungsten.export!("w_crypto_generate_csr")
  pkey = __tls_pkey(key)
  if !__wv_is_array?(domains) || WArrayMetaView.at(__wv_arr_ptr(domains))$ebits == 8
    w_raise_cstr_msg("RuntimeError: Crypto: CSR domains must be an array")
  count = WArrayMetaView.at(__wv_arr_ptr(domains))$size ## i64
  if count < 1
    w_raise_cstr_msg("RuntimeError: Crypto: CSR requires at least one domain")
  # "DNS:a.com,DNS:b.com"; the first name starts at san + 4.
  sv = stack_alloc(32)
  total = 0 ## i64
  i = 0 ## i64
  while i < count
    w_str_data(w_array_get(domains, __wv_box_int(i)), sv, sv + 16, sv + 24)
    total += (ptr_load_u64(sv, 24) ## i64) + 5
    i += 1
  san = malloc(total + 1) ## i64
  at = 0 ## i64
  cn_len = 0 ## i64
  i = 0
  while i < count
    if i > 0
      raw_store_u8(san, at, 44)
      at += 1
    raw_store_u32(san, at, 0x3A53_4E44)
    at += 4
    w_str_data(w_array_get(domains, __wv_box_int(i)), sv, sv + 16, sv + 24)
    dl = ptr_load_u64(sv, 24) ## i64
    memcpy(san + at, ptr_load_u64(sv, 16) ## i64, dl)
    at += dl
    if i == 0
      cn_len = dl
    i += 1
  raw_store_u8(san, at, 0)

  req = ccall_nobox("X509_REQ_new") ## i64
  if req == 0
    free(san)
    w_raise_cstr_msg("RuntimeError: Crypto: failed to create CSR")
  ccall_nobox("X509_REQ_set_version", req, 0)
  # OpenSSL 4 returns the request's subject as const: build one and set it.
  # MBSTRING_ASC = 0x1001
  subj = ccall_nobox("X509_NAME_new") ## i64
  ccall_nobox("X509_NAME_add_entry_by_txt", subj, w_rt_as_str(wvalue_bits("CN")), 0x1001, san + 4, cn_len, -1, 0)
  ccall_nobox("X509_REQ_set_subject_name", req, subj)
  ccall_nobox("X509_NAME_free", subj)
  # NID_subject_alt_name = 85
  ext = ccall_nobox("X509V3_EXT_nconf_nid", 0, 0, 85, san) ## i64
  free(san)
  if ext != 0
    exts = ccall_nobox("OPENSSL_sk_new_null") ## i64
    ccall_nobox("OPENSSL_sk_push", exts, ext)
    ccall_nobox("X509_REQ_add_extensions", req, exts)
    ccall_nobox("OPENSSL_sk_free", exts)
    ccall_nobox("X509_EXTENSION_free", ext)
  ccall_nobox("X509_REQ_set_pubkey", req, pkey)
  if __net_sext32(ccall_nobox("X509_REQ_sign", req, pkey, ccall_nobox("EVP_sha256"))) <= 0
    ccall_nobox("X509_REQ_free", req)
    w_raise_cstr_msg("RuntimeError: Crypto: CSR signing failed")
  der_len = __net_sext32(ccall_nobox("i2d_X509_REQ", req, 0))
  if der_len <= 0
    ccall_nobox("X509_REQ_free", req)
    w_raise_cstr_msg("RuntimeError: Crypto: CSR DER encoding failed")
  der = malloc(der_len) ## i64
  cur = stack_alloc(8)
  ptr_store_u64(cur, 0, der ## u64)
  ccall_nobox("i2d_X509_REQ", req, cur)
  ccall_nobox("X509_REQ_free", req)
  res = w_bytes_from_data(der, der_len)
  free(der)
  res
