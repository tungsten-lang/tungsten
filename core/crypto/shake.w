use core/crypto/backend

in Crypto

# SHAKE128 / SHAKE256 — FIPS 202 extendable-output functions (XOFs). Unlike a
# fixed digest, the caller chooses how many output bytes to produce. `bits` is
# the security level (128 or 256), not the output length.

+ SHAKE
  -> .digest(data, bits, outlen)
    if (bits == 128 || bits == 256) && outlen.is_a?(Integer) && outlen >= 0 && outlen <= 2147483647 && cb_ossl?()
      return ossl_xof(bits == 128 ? OMD_SHAKE128 : OMD_SHAKE256, data, outlen)
    ccall("w_crypto_shake_bytes", data, bits, outlen)

  -> .hexdigest(data, bits, outlen)
    if (bits == 128 || bits == 256) && outlen.is_a?(Integer) && outlen >= 0 && outlen <= 1073741823 && cb_ossl?()
      return cb_hex(ossl_xof(bits == 128 ? OMD_SHAKE128 : OMD_SHAKE256, data, outlen))
    ccall("w_crypto_shake_hex", data, bits, outlen)

  -> .shake128(data, outlen)
    digest(data, 128, outlen)

  -> .shake256(data, outlen)
    digest(data, 256, outlen)
