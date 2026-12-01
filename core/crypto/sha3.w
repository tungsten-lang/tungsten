use core/crypto/backend

in Crypto

# SHA-3 (Keccak) family — FIPS 202. Distinct construction from SHA-2 (a sponge,
# not a Merkle–Damgård chain), so it is a useful second, independent hash.
# `bits` selects the digest length: 224, 256 (default), 384, or 512.

+ SHA3
  -> .__omd(bits)
    return OMD_SHA3_224 if bits == 224
    return OMD_SHA3_256 if bits == 256
    return OMD_SHA3_384 if bits == 384
    return OMD_SHA3_512 if bits == 512
    -1

  -> .digest(data, bits = 256)
    if cb_ossl?()
      m = __omd(bits)
      return ossl_digest(m, data) if m >= 0
    ccall("w_crypto_sha3_bytes", data, bits)

  -> .hexdigest(data, bits = 256)
    if cb_ossl?()
      m = __omd(bits)
      return cb_hex(ossl_digest(m, data)) if m >= 0
    ccall("w_crypto_sha3_hex", data, bits)

  -> .hex(data, bits = 256)
    hexdigest(data, bits)
