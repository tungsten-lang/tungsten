# HPACK and QPACK use the same Huffman code (RFC 7541 Appendix B).
use core/crypto/bytes
use core/crypto/chacha
use core/crypto/curve25519
use core/net/hpack_tables
use core/net/h2

# RFC 7541 C.4.1 and C.4.2. The second block references the authority
# decoded from a nonzero offset in the first block.
decoder = HpackDecoder.new
first = decoder.decode(« 82 86 84 41 8c f1 e3 c2 e5 f2 3a 6b a0 ab 90 f4 ff »)
raise "authority" if first[3][1] != "www.example.com"
second = decoder.decode(« 82 86 84 be 58 86 a8 eb 10 64 9c bf »)
raise "dynamic entry" if second[3][1] != "www.example.com"
raise "cache-control" if second[4][1] != "no-cache"

# Eight five-bit codes fill the output buffer exactly.
zeros = huff_decode(« 00 00 00 00 00 », 0, 5)
raise "shortest codes" if str_of(zeros) != "00000000"

# Exercise every leaf, including NUL and the long codes that a typical
# request won't contain. Pad a single code to the next octet with ones.
symbol = 0
while symbol < 256
  pad = (8 - HUFF_LEN[symbol] % 8) % 8
  bits = (HUFF_CODE[symbol] << pad) | ((1 << pad) - 1)
  n = (HUFF_LEN[symbol] + pad) >> 3
  buf = ByteArray.new(n)
  i = 0
  while i < n
    buf[n - 1 - i] = (bits >> (8 * i)) & 255
    i += 1
  decoded = huff_decode(buf, 0, n)
  raise "Huffman symbol [symbol]" if decoded.size != 1 || decoded[0] != symbol
  symbol += 1

rejected = false
begin
  huff_decode(« ff ff ff ff », 0, 4)
rescue e
  rejected = e.to_s.include?("EOS in string")
raise "expected EOS rejection" if !rejected
<< "hpack_spec: all checks passed"
