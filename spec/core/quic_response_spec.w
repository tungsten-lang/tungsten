# spec: compiled -- QUIC imports native TLS and UDP primitives
use core/crypto/bytes
use core/crypto/chacha
use core/crypto/curve25519
use core/crypto/mlkem
use core/net/psl
use core/crypto/x509
use core/brotli_dict
use core/brotli
use core/net/tls13
use core/net/hpack_tables
use core/net/h2
use core/net/udp
use core/net/quic

# parse_h3 only needs the reassembled stream. Keep the test off the network.
+ H3ParserOnly < QuicConn
  -> new
    nil

-> bad_frame?(parser, wire)
  begin
    parser.parse_h3(wire)
  rescue error
    return true
  false

GC.enable
parser = H3ParserOnly.new
# Static QPACK :status 200, then empty DATA.
head = unhex("01030000d90000")
raise "empty" if parser.parse_h3(head).body.size != 0
single = bcat(head, unhex("0003410042"))
one = parser.parse_h3(single)
single[9] = 90
raise "single ownership" if one.status != 200 || one.body.size != 3 || one.body[0] != 65 || one.body[1] != 0
# Multiple DATA frames, an ignored extension, a two-byte length, and trailers.
prefix = bcat(head, unhex("0001412102fffe004040"))
wire = bjoin([prefix, bytes_of("x" * 64), unhex("00014201020000")])
many = parser.parse_h3(wire)
wire[prefix.size] = 89
wire = nil
GC.major
GC.wait_sweep
raise "multi ownership" if str_of(many.body) != "A" + "x" * 64 + "B"
raise "truncated DATA" if !bad_frame?(parser, bcat(head, unhex("000241")))
raise "missing HEADERS" if !bad_frame?(parser, unhex("000141"))
<< "PASS owned HTTP/3 response"
