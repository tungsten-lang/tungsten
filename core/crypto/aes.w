use core/crypto/backend

in Crypto

# AES-GCM authenticated encryption (AEAD). Key length selects the cipher:
# 16 bytes → AES-128, 32 bytes → AES-256. The nonce MUST be 12 bytes and MUST
# be unique per key — reusing a (key, nonce) pair breaks confidentiality AND
# authenticity for GCM. `aad` is additional authenticated data: covered by the
# tag but not encrypted (pass "" if unused).
#
# gcm_encrypt returns ciphertext with the 16-byte authentication tag appended.
# gcm_decrypt verifies the tag in constant time and raises on any mismatch;
# it never returns unauthenticated plaintext.

+ AES
  -> .gcm_encrypt(key, nonce, plaintext, aad = "")
    if cb_ossl?()
      k = ossl_in(key)
      n = ossl_in(nonce)
      raise "Crypto:AES.gcm: key must be 16 or 32 bytes" if k.size != 16 && k.size != 32
      raise "Crypto:AES.gcm: nonce must be 12 bytes" if n.size != 12
      return ossl_aead_seal("gcm", k, n, ossl_in(plaintext), ossl_in(aad), 16)
    ccall("w_crypto_aes_gcm_seal", key, nonce, plaintext, aad)

  -> .gcm_decrypt(key, nonce, sealed, aad = "")
    if cb_ossl?()
      k = ossl_in(key)
      n = ossl_in(nonce)
      s = ossl_in(sealed)
      raise "Crypto:AES.gcm: key must be 16 or 32 bytes" if k.size != 16 && k.size != 32
      raise "Crypto:AES.gcm: nonce must be 12 bytes" if n.size != 12
      raise "Crypto:AES.gcm: ciphertext too short for tag" if s.size < 16
      pt = ossl_aead_open("gcm", k, n, s, ossl_in(aad), 16)
      raise "Crypto:AES.gcm: authentication failed" if pt == nil
      return pt
    ccall("w_crypto_aes_gcm_open", key, nonce, sealed, aad)
