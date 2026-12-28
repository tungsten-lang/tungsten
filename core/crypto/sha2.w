use core/crypto/backend
use core/crypto/sha256

in Crypto

# SHA-2 family facade.
#
# The old lib/core/cryptic SHA-2 stub listed SHA-224, SHA-256, SHA-384,
# SHA-512, and the SHA-512/256 and SHA-512/224 truncation variants. The
# runtime-backed implementation exposes each of those variants.

+ SHA2
  -> .__omd(bits)
    return OMD_SHA224 if bits == 224
    return OMD_SHA256 if bits == 256
    return OMD_SHA384 if bits == 384
    return OMD_SHA512 if bits == 512
    return OMD_SHA512_224 if bits == "512/224" || bits == "512-224" || bits == :sha512_224
    return OMD_SHA512_256 if bits == "512/256" || bits == "512-256" || bits == :sha512_256
    -1

  -> .digest(data, bits = 256)
    if cb_ossl?()
      m = __omd(bits)
      return ossl_digest(m, data) if m >= 0
    if bits == 224
      return ccall("w_crypto_sha224_bytes", data)
    if bits == 256
      return Crypto:SHA256.digest(data)
    if bits == 384
      return ccall("w_crypto_sha384_bytes", data)
    if bits == 512
      return ccall("w_crypto_sha512_bytes", data)
    if bits == "512/224" || bits == "512-224" || bits == :sha512_224
      return ccall("w_crypto_sha512_224_bytes", data)
    if bits == "512/256" || bits == "512-256" || bits == :sha512_256
      return ccall("w_crypto_sha512_256_bytes", data)
    raise "unsupported SHA-2 variant: " + bits.to_s

  -> .hexdigest(data, bits = 256)
    if cb_ossl?()
      m = __omd(bits)
      return cb_hex(ossl_digest(m, data)) if m >= 0
    if bits == 224
      return ccall("w_crypto_sha224_hex", data)
    if bits == 256
      return Crypto:SHA256.hexdigest(data)
    if bits == 384
      return ccall("w_crypto_sha384_hex", data)
    if bits == 512
      return ccall("w_crypto_sha512_hex", data)
    if bits == "512/224" || bits == "512-224" || bits == :sha512_224
      return ccall("w_crypto_sha512_224_hex", data)
    if bits == "512/256" || bits == "512-256" || bits == :sha512_256
      return ccall("w_crypto_sha512_256_hex", data)
    raise "unsupported SHA-2 variant: " + bits.to_s

  -> .hex(data, bits = 256)
    hexdigest(data, bits)
