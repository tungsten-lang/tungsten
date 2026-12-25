# spec: compiled -- the provider uses dlopen and inline LLVM IR
# A standalone caller should need just this import.
use core/crypto/mlkem

-> kem_check(name, ok)
  raise "FAIL " + name if !ok
  << "PASS " + name

-> check_kem_round_trip
  pair = mlkem768_keygen()
  kem_check("ML-KEM-768 public key", pair[0].size == 1184 && mlkem768_ek_valid(pair[0]))
  kem_check("ML-KEM-768 private key", pair[1].size == 2400 && mlkem768_dk_valid(pair[1]))
  offer = mlkem768_encaps(pair[0])
  kem_check("ML-KEM-768 lengths", offer[0].size == 32 && offer[1].size == 1088)
  recovered = mlkem768_decaps(pair[1], offer[1])
  kem_check("ML-KEM-768 agreement", cb_hex(offer[0]) == cb_hex(recovered))

crypto_backend_set("native")
check_kem_round_trip()
if crypto_backend_set("openssl") && ossl_has_mlkem?()
  check_kem_round_trip()
  # Call the provider directly so native fallback cannot mask a failure.
  kp = ossl_mlkem768_keygen()
  kem_check("OpenSSL key generation", kp != nil)
  crypto_backend_set("native")
  offer = mlkem768_encaps(kp[0])
  received = ossl_mlkem768_decaps(kp[1], offer[1])
  kem_check("native to OpenSSL", received != nil && cb_hex(received) == cb_hex(offer[0]))
  native_pair = mlkem768_keygen()
  sent = ossl_mlkem768_encaps(native_pair[0])
  kem_check("OpenSSL encapsulation", sent != nil)
  agreed = mlkem768_decaps(native_pair[1], sent[1])
  kem_check("OpenSSL to native", cb_hex(agreed) == cb_hex(sent[0]))
