# Post-quantum key establishment

Tungsten provides [ML-KEM-768](https://csrc.nist.gov/pubs/fips/203/final) in
[core/crypto/mlkem.w](../core/crypto/mlkem.w). It establishes a shared secret.
A protocol still has to authenticate the peer and use the secret to protect
messages. For network connections, use TLS with certificate verification.

## TLS 1.3

The [TLS client](../core/net/tls13.w) offers
[X25519MLKEM768](https://www.iana.org/assignments/tls-parameters/tls-parameters.xhtml#tls-parameters-8)
(group 0x11ec) over TCP alongside classical groups. The server chooses a group.
After the handshake, `connection.tls.group == 0x11ec` on a `TlsConn` reports
whether the hybrid group was negotiated. The current QUIC ClientHello omits
the hybrid offer. Key establishment and certificate signatures are separate.
Negotiating this group does not imply a post-quantum certificate signature.

## Standalone API

This compiled example runs both peers in one process. All keys, ciphertexts
and shared secrets are byte arrays.

```tungsten
use core/crypto/mlkem

# The recipient keeps pair[1] private and supplies pair[0] to the sender.
pair = mlkem768_keygen()

# The sender keeps offer[0] and returns only offer[1] to the recipient.
offer = mlkem768_encaps(pair[0])
received = mlkem768_decaps(pair[1], offer[1])
```

| Function | Input sizes in bytes | Output sizes in bytes |
|---|---|---|
| `mlkem768_keygen()` | None | Encapsulation key 1184, decapsulation key 2400 |
| `mlkem768_encaps(ek)` | Encapsulation key 1184 | Shared secret 32, ciphertext 1088 |
| `mlkem768_decaps(dk, ct)` | Decapsulation key 2400, ciphertext 1088 | Shared secret 32 |

Decapsulation uses implicit rejection. A correctly sized but invalid ciphertext
can yield a different 32-byte secret. A returned byte array alone cannot
confirm agreement. Leave key confirmation to the authenticated protocol.

The [provider selector](../core/crypto/backend.w) tries OpenSSL when available
and supports a native fallback. Set `TUNGSTEN_CRYPTO=native` to use the native
implementation or `TUNGSTEN_CRYPTO_DEBUG=1` for provider diagnostics.
Selecting OpenSSL permits fallback if ML-KEM is unavailable.

The [standalone spec](../spec/core/crypto_mlkem_spec.w) exercises the native
implementation and, when available, calls OpenSSL directly to check agreement
in both directions. The [TLS spec](../spec/core/tls13_features_spec.w) checks
the client offer and server handshake traffic secret through ServerHello.
