# The TLS surface of a build without TLS: every entry point that would need
# OpenSSL raises "TLS: not compiled in". Replaces runtime/tls_stub.c.
#
# core/runtime/program_slice.w compiles this module; program_slice_tls.w, the
# slice of a TLS=1 build, compiles ./tls_openssl in its place. The two export
# the same entry points (scripts/test-runtime-sources.sh), so add one to both.

# ---- TLS / OpenSSL Surface (Stub-Compatible by Default) ----

fn __tls_not_compiled() i64
  w_raise_cstr_msg("RuntimeError: TLS: not compiled in (build with TLS=1 and OpenSSL installed)")

fn w_tls_init() i64
  Tungsten.export!("w_tls_init")
  __tls_not_compiled()

fn w_tls_load_cert(cert_path, key_path) (i64, i64) i64
  Tungsten.export!("w_tls_load_cert", "i64(ptr,ptr)")
  __tls_not_compiled()

fn w_tls_wrap(sock) (i64) i64
  Tungsten.export!("w_tls_wrap")
  __tls_not_compiled()

fn w_tls_client_wrap(sock, hostname) (i64, i64) i64
  Tungsten.export!("w_tls_client_wrap", "i64(i64,ptr)")
  __tls_not_compiled()

fn w_tls_socket_cleanup(sock) (i64) i64
  Tungsten.export!("w_tls_socket_cleanup", "void(ptr)")
  0

fn w_tls_server_configured() i64
  Tungsten.export!("w_tls_server_configured", "i32")
  0

fn w_tls_get_cert_path() i64
  Tungsten.export!("w_tls_get_cert_path", "ptr")
  0

fn w_tls_get_key_path() i64
  Tungsten.export!("w_tls_get_key_path", "ptr")
  0

fn w_tls_read(s, buf, len) (i64, i64, i64) i64
  Tungsten.export!("w_tls_read", "i64(ptr,ptr,i64)")
  __net_errno_set(78)
  -1

fn w_tls_write(s, buf, len) (i64, i64, i64) i64
  Tungsten.export!("w_tls_write", "i64(ptr,ptr,i64)")
  __net_errno_set(78)
  -1

fn w_socket_alpn_protocol(sock) (i64) i64
  Tungsten.export!("w_socket_alpn_protocol")
  0

fn w_crypto_generate_rsa_key(bits) (i64) i64
  Tungsten.export!("w_crypto_generate_rsa_key")
  __tls_not_compiled()

fn w_crypto_rsa_public_jwk(key) (i64) i64
  Tungsten.export!("w_crypto_rsa_public_jwk")
  __tls_not_compiled()

fn w_crypto_rsa_sign_sha256(key, data) (i64, i64) i64
  Tungsten.export!("w_crypto_rsa_sign_sha256")
  __tls_not_compiled()

fn w_crypto_rsa_thumbprint(key) (i64) i64
  Tungsten.export!("w_crypto_rsa_thumbprint")
  __tls_not_compiled()

fn w_crypto_generate_csr(key, domains) (i64, i64) i64
  Tungsten.export!("w_crypto_generate_csr")
  __tls_not_compiled()

fn w_crypto_free_key(key) (i64) i64
  Tungsten.export!("w_crypto_free_key")
  2
