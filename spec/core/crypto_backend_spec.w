# spec: compiled -- the OpenSSL provider is reached through dlopen and inline LLVM IR trampolines
# core/crypto/backend: the two providers (openssl, native) must agree on every routed primitive.
#
# Each case is computed once per provider in the same process (crypto_backend_set) and the
# results compared; randomized operations are checked across providers instead (a key or
# signature made by one is used by the other). Without a usable libcrypto 3 the spec still
# runs and reports that only the native provider was exercised.
#
# Run: bin/tungsten compile spec/core/crypto_backend_spec.w --release -o /tmp/cbs && /tmp/cbs

use core/crypto
use core/crypto/bytes
use core/crypto/chacha
use core/crypto/curve25519
use core/crypto/mlkem
use core/net/psl
use core/crypto/x509
use core/brotli_dict
use core/brotli
use core/net/tls13

FAILS = [0]
-> cbs_check(name, cond)
  if cond
    << "PASS " + name
  else
    << "FAIL " + name
    FAILS[0] = FAILS[0] + 1
  nil

-> cbs_raises?(f)
  begin
    f.call()
  rescue e
    return true
  false

-> cbs_all(tag)
  out = []
  msg = bytes_of("The quick brown fox jumps over the lazy dog")
  key = unhex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
  n12 = unhex("070000004041424344454647")
  out.push(Crypto.md5(msg))
  out.push(Crypto.sha1(msg))
  out.push(Crypto.sha224(msg))
  out.push(Crypto.sha256(msg))
  out.push(Crypto.sha384(msg))
  out.push(Crypto.sha512(msg))
  out.push(Crypto.sha512_224(msg))
  out.push(Crypto.sha512_256(msg))
  out.push(Crypto.sha3(msg, 224) + Crypto.sha3(msg, 256) + Crypto.sha3(msg, 384) + Crypto.sha3(msg, 512))
  out.push(Crypto:SHAKE.hexdigest(msg, 128, 200) + Crypto:SHAKE.hexdigest(msg, 256, 137))
  out.push(Crypto.hmac_sha256(key, msg) + bhex(Crypto:HMAC.sha384(key, msg)) + bhex(Crypto:HMAC.sha512(key, msg)) + bhex(Crypto:HMAC.sha1(key, msg)))
  out.push(bhex(Crypto.pbkdf2_sha256("password", "salt", 4096, 40)))
  out.push(bhex(hkdf_label_h(0x1302, bslice(bcat(key, key), 0, 48), "c hs traffic", msg, 48)))
  out.push(bhex(aes_gcm_seal(bslice(key, 0, 16), n12, msg, bytes_of("aad"))))
  out.push(bhex(aes_gcm_seal(key, n12, msg, ByteArray.new(0))))
  out.push(bhex(aes_gcm_open(key, n12, aes_gcm_seal(key, n12, msg, msg), msg)))
  out.push(bhex(chacha20_poly1305_seal(key, n12, msg, bytes_of("aad"))))
  out.push(bhex(chacha20_poly1305_open(key, n12, chacha20_poly1305_seal(key, n12, msg, msg), msg)))
  out.push(bhex(aes128_block(aes128_expand(bslice(key, 0, 16)), bslice(msg, 0, 16))) + bhex(aes256_block(aes256_expand(key), bslice(msg, 0, 16))))
  out.push(bhex(x25519_fast(key, x25519_base_fast(bslice(msg, 0, 32)))))
  bad = aes_gcm_seal(key, n12, msg, msg)
  bad[3] = bad[3] ^ 1
  out.push((aes_gcm_open(key, n12, bad, msg) == nil).to_s + (chacha20_poly1305_open(key, n12, bad, msg) == nil).to_s)
  out

have = crypto_backend_set("openssl")
<< "openssl provider: " + (have ? crypto_backend_info() : "not available, native only")
crypto_backend_set("native")
nat = cbs_all("native")
cbs_check("native sha256 known answer", nat[3] == "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592")
cbs_check("native chacha20-poly1305 tamper rejected", nat[nat.size - 1] == "truetrue")
if have
  crypto_backend_set("openssl")
  oss = cbs_all("openssl")
  i = 0
  while i < nat.size
    cbs_check("providers agree on case " + i.to_s, nat[i] == oss[i])
    i += 1
  # cross-provider: a key pair or ciphertext made by one provider, used by the other
  kp = mlkem768_keygen()
  crypto_backend_set("native")
  en = mlkem768_encaps(kp[0])
  crypto_backend_set("openssl")
  cbs_check("ML-KEM-768 openssl keygen, native encaps, openssl decaps", bhex(mlkem768_decaps(kp[1], en[1])) == bhex(en[0]))
  en2 = mlkem768_encaps(kp[0])
  crypto_backend_set("native")
  cbs_check("ML-KEM-768 openssl encaps, native decaps", bhex(mlkem768_decaps(kp[1], en2[1])) == bhex(en2[0]))
  crypto_backend_set("openssl")
  a = tls_ec_keygen(0x0017)
  crypto_backend_set("native")
  b = tls_ec_keygen(0x0017)
  s1 = tls_ec_shared(0x0017, b[0], a[1])
  crypto_backend_set("openssl")
  s2 = tls_ec_shared(0x0017, a[0], b[1])
  cbs_check("ECDH P-256 across providers", bhex(s1) == bhex(s2) && s1.size == 32)
  a = tls_ec_keygen(0x0018)
  crypto_backend_set("native")
  b = tls_ec_keygen(0x0018)
  s1 = tls_ec_shared(0x0018, b[0], a[1])
  crypto_backend_set("openssl")
  s2 = tls_ec_shared(0x0018, a[0], b[1])
  cbs_check("ECDH P-384 across providers", bhex(s1) == bhex(s2) && s1.size == 48)
crypto_backend_set("native")
cbs_check("x25519 rejects short input", cbs_raises?(->() x25519_fast(ByteArray.new(8), ByteArray.new(32))))
<< "trust evaluator: " + trust_evaluator_name()
if FAILS[0] > 0
  << "FAILED: " + FAILS[0].to_s
  exit 1
<< "OK"
