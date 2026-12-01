# core/crypto/backend — which implementation does the cryptography.
#
# Two providers sit behind every primitive in core/crypto:
#   openssl   libcrypto 3.x, loaded at run time (core/crypto/openssl.w says where it looks)
#   native    Tungsten's own code (core/crypto/*.w, core/runtime/crypto_algebra.w)
#
# TUNGSTEN_CRYPTO=openssl|native picks one (TUNGSTEN_CRYPTO_DEBUG=1 reports the choice on stderr). Unset, it is openssl when the library loads and
# native otherwise; a missing or unusable library is never an error. The call sites keep their
# names: each asks cb_ossl?() and falls through to the native code.
#
#   crypto_backend          "openssl" or "native"
#   crypto_backend_info     one line for a debug panel: provider, version, library path / reason
#   crypto_backend_set(n)   switch at run time (tests and benchmarks); false when n is unavailable

use core/crypto/openssl

CB_MODE = [0, ""]     # [0] 0 undecided / 1 native / 2 openssl, [1] why native
CB_LOCK = Mutex.new

# Decided once per process, under a lock (the first calls can come from several threads).
-> cb_decide
  CB_LOCK.lock
  begin
    if CB_MODE[0] == 0
      want = Env.get("TUNGSTEN_CRYPTO", "")
      want = "" if want == nil
      m = 1
      if want == "native"
        CB_MODE[1] = "TUNGSTEN_CRYPTO=native"
      elsif ossl_load()
        m = 2
      else
        CB_MODE[1] = "no usable libcrypto 3"
      CB_MODE[0] = m
      # TUNGSTEN_CRYPTO_DEBUG=1: say once on stderr which provider this process uses
      dbg = Env.get("TUNGSTEN_CRYPTO_DEBUG", "")
      ccall("w_eputs", "crypto: " + cb_info(m)) if dbg == "1"
  ensure
    CB_LOCK.unlock
  CB_MODE[0]

-> cb_ossl?
  m = CB_MODE[0]
  m = cb_decide() if m == 0
  m == 2

-> cb_info(m)
  if m == 2
    return "openssl: " + OSSL_STATE[2] + " (" + OSSL_STATE[1] + ")" + (ossl_has_mlkem?() ? "" : "; ML-KEM native")
  "native (" + CB_MODE[1] + ")"

-> crypto_backend
  cb_ossl?() ? "openssl" : "native"

-> crypto_backend_info
  cb_info(cb_ossl?() ? 2 : 1)

-> crypto_backend_set(name)
  if name == "native"
    CB_MODE[1] = "selected at run time"
    CB_MODE[0] = 1
    return true
  if name == "openssl" && ossl_load()
    CB_MODE[0] = 2
    return true
  false

# lower-case hex of a ByteArray
-> cb_hex(b)
  hx = "0123456789abcdef"
  n = b.size
  return "" if n == 0
  out = ByteArray.new(n * 2)
  i = 0
  while i < n
    v = b[i]
    out[i * 2] = hx.byte_at(v >> 4)
    out[i * 2 + 1] = hx.byte_at(v & 15)
    i += 1
  ccall("w_string_from_byte_array", out)
