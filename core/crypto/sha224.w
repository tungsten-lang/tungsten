use core/crypto/backend

in Crypto

# SHA-2, 224-bit variant.
# This is the SHA-256 compression function with SHA-224 initial values and a
# 224-bit output.

+ SHA224
  -> .digest(data)
    return ossl_digest(OMD_SHA224, data) if cb_ossl?()
    ccall("w_crypto_sha224_bytes", data)

  -> .hexdigest(data)
    return cb_hex(ossl_digest(OMD_SHA224, data)) if cb_ossl?()
    ccall("w_crypto_sha224_hex", data)

  -> .hex(data)
    hexdigest(data)
