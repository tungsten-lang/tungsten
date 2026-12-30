# spec: compiled -- core/crypto AEAD and curve kernels use inline LLVM IR
# TLS 1.3 cipher suites (AES-256-GCM, ChaCha20-Poly1305), GREASE, OCSP, SCT,
# and RFC 8879 CompressedCertificate (Brotli alg=2 + zlib alg=1) spec.

use core/crypto/bytes
use core/crypto/chacha
use core/crypto/curve25519
use core/crypto/mlkem
use core/net/psl
use core/crypto/x509
use core/brotli_dict
use core/brotli
use core/net/tls13

-> tls_check(name, cond)
  raise "FAIL " + name if !cond
  << "PASS " + name

# 1. AEAD round-trip for TLS_AES_256_GCM_SHA384 (0x1302) and TLS_CHACHA20_POLY1305_SHA256 (0x1303).
k256 = brand(32)
iv12 = brand(12)
aad  = bytes_of("\x17\x03\x03\x00\x25")
pt   = bytes_of("hello-tls13-ciphers-ok")

ct_aes256 = aead_seal(0x1302, k256, iv12, pt, aad)
dec_aes256 = aead_open(0x1302, k256, iv12, ct_aes256, aad)
tls_check("aead.aes256_gcm", beq(dec_aes256, pt))

ct_chacha = aead_seal(0x1303, k256, iv12, pt, aad)
dec_chacha = aead_open(0x1303, k256, iv12, ct_chacha, aad)
tls_check("aead.chacha20_poly1305", beq(dec_chacha, pt))

# A pooled owner may close while the reader is parked. Keep the peer open
# and silent so only local shutdown can wake it before its deadline.
+ TlsPollFixture < TlsConn
  -> new(@fd)
    @sock = nil
    @closed = false
    @read_lock = Mutex.new
    @write_lock = Mutex.new
    @rpos = 0
    @rend = 0
    @wkey = nil

pair = ByteArray.new(8)
pair_ptr = ccall_nobox("w_array_data_ptr", pair) ## i64
rc = ccall_nobox("socketpair", 1 ## i64, 1 ## i64, 0 ## i64, pair_ptr) ## i64
tls_check("close.socketpair", rc == 0)
local_fd = raw_load_i32(pair_ptr, 0) ## i64
peer_fd = raw_load_i32(pair_ptr, 4) ## i64
pending = TlsPollFixture.new(local_fd)
waiter = Thread.new -> pending.wait_readable(5000)
sleep(~0.01)
pending.close
tls_check("close.wakes_reader", waiter.join(1000) && waiter.join)
ccall_nobox("close", peer_fd)

# Feed complete records through the normal receive path without a socket.
+ TlsRecordFixture < TlsConn
  -> new(@rkey, @riv, @rbuf)
    @tls = Tls13.new("example.com", ["h2"])
    @rhdr = ByteArray.new(5)
    @rpos = 0
    @rend = @rbuf.size
    @rseq = 0

-> fixture_record(key, iv, inner)
  hdr = « 17 03 03 00 00 »
  hdr[4] = inner.size + 16
  bcat(hdr, aead_seal(0x1301, key, iv, inner, hdr))

record_key = brand(16)
record_iv = ByteArray.new(12)
first_record = fixture_record(record_key, record_iv, « 41 00 17 »)
next_iv = ByteArray.new(12)
next_iv[11] = 1
second_record = fixture_record(record_key, next_iv, « 42 16 00 00 »)
wire = bcat(first_record, second_record)
reader = TlsRecordFixture.new(record_key, record_iv, wire)
one = reader.read_record()
two = reader.read_record()
# The receive buffer can be overwritten immediately after the read.
wire[5] = wire[5] ^ 1
wire[first_record.size + 5] = wire[first_record.size + 5] ^ 1
tls_check("record.trailing_zero", one[0] == 23 && beq(one[1], « 41 00 »))
tls_check("record.padded_at_offset", two[0] == 22 && beq(two[1], « 42 »))
rejected = false
begin
  TlsRecordFixture.new(record_key, record_iv, wire).read_record()
rescue e
  rejected = e.to_s.include?("authentication failed")
tls_check("record.authentication", rejected)

# 2. Build a synthetic TLS 1.3 Certificate payload with leaf OCSP (ext 5) + SCT (ext 18).
raw_cert = ByteArray.new(0)
raw_cert.push(0)           # certificate_request_context len = 0
bpush24(raw_cert, 24)      # certificate_list len = 24
bpush24(raw_cert, 4)       # cert_data len = 4
raw_cert.push(0x30); raw_cert.push(0x02); raw_cert.push(0x05); raw_cert.push(0x00)
bpush16(raw_cert, 15)      # extensions len = 15
# ext 5 (status_request / OCSP): status_type=1, len=2, [0xde, 0xad]
bpush16(raw_cert, 5)
bpush16(raw_cert, 6)
raw_cert.push(1)
bpush24(raw_cert, 2)
raw_cert.push(0xde); raw_cert.push(0xad)
# ext 18 (signed_certificate_timestamp): [0xbe]
bpush16(raw_cert, 18)
bpush16(raw_cert, 1)
raw_cert.push(0xbe)

# 3. RFC 8879 CompressedCertificate with Brotli (alg = 2, RFC 7932 uncompressed meta-block).
br_stream = ByteArray.new(0)
br_stream.push(0xb0)       # WBITS=16 (0), ISLAST=0 (0), MNIBBLES=4 (00), low nibble of (28-1=27) = 0xb
br_stream.push(0x01)       # next two nibbles of 27 = 0x01
br_stream.push(0x10)       # top nibble = 0, ISUNCOMPRESSED=1, pad=000
bappend(br_stream, raw_cert)
br_stream.push(0x03)       # ISLAST=1, ISLASTEMPTY=1

cc_br = ByteArray.new(0)
bpush16(cc_br, 2)          # brotli = 2
bpush24(cc_br, raw_cert.size)
bpush24(cc_br, br_stream.size)
bappend(cc_br, br_stream)

t_br = Tls13.new("example.com", ["h2"])
t_br.compressed_certificate(cc_br)
tls_check("cert_comp.brotli.alg", t_br.cert_compressed == 2)
tls_check("cert_comp.brotli.certs", t_br.certs.size == 1 && t_br.certs[0].size == 4)
tls_check("cert_comp.brotli.ocsp", t_br.ocsp_response != nil && t_br.ocsp_response.size == 2 && t_br.ocsp_response[0] == 0xde && t_br.ocsp_response[1] == 0xad)
tls_check("cert_comp.brotli.sct", t_br.sct_list != nil && t_br.sct_list.size == 1 && t_br.sct_list[0] == 0xbe)

# 4. RFC 8879 CompressedCertificate with zlib (alg = 1, RFC 1950 stored deflate + Adler-32).
zl_stream = ByteArray.new(0)
zl_stream.push(0x78); zl_stream.push(0x01) # CMF/FLG zlib header
zl_stream.push(0x01)                       # BFINAL=1, BTYPE=00 (stored)
nlen = raw_cert.size
zl_stream.push(nlen & 0xff); zl_stream.push((nlen >> 8) & 0xff)
inv = nlen ^ 0xffff
zl_stream.push(inv & 0xff); zl_stream.push((inv >> 8) & 0xff)
bappend(zl_stream, raw_cert)
s1 = 1
s2 = 0
i = 0
while i < raw_cert.size
  s1 = (s1 + raw_cert[i]) % 65521
  s2 = (s2 + s1) % 65521
  i += 1
bpush32(zl_stream, (s2 << 16) | s1)

cc_zl = ByteArray.new(0)
bpush16(cc_zl, 1)          # zlib = 1
bpush24(cc_zl, raw_cert.size)
bpush24(cc_zl, zl_stream.size)
bappend(cc_zl, zl_stream)

t_zl = Tls13.new("example.com", ["h2"])
t_zl.compressed_certificate(cc_zl)
tls_check("cert_comp.zlib.alg", t_zl.cert_compressed == 1)
tls_check("cert_comp.zlib.certs", t_zl.certs.size == 1 && t_zl.certs[0].size == 4)
tls_check("cert_comp.zlib.ocsp", t_zl.ocsp_response != nil && t_zl.ocsp_response[0] == 0xde)
tls_check("cert_comp.zlib.sct", t_zl.sct_list != nil && t_zl.sct_list[0] == 0xbe)

# 5. Inspect the ClientHello suites, signature algorithms and hybrid key share.
-> hello_offer(m)
  o = 4 + 2 + 32
  o = o + 1 + m[o]
  n = bget16(m, o)
  suites = []
  i = 0
  while i < n
    c = bget16(m, o + 2 + i)
    suites.push(c) if (c & 0x0f0f) != 0x0a0a
    i += 2
  o = o + 2 + n
  o = o + 1 + m[o]
  e = o + 2 + bget16(m, o)
  o += 2
  algs = []
  hybrid = nil
  groups = []
  while o + 4 <= e
    et = bget16(m, o)
    el = bget16(m, o + 2)
    if et == 13
      k = 2
      while k < el
        algs.push(bget16(m, o + 4 + k))
        k += 2
    elsif et == 10
      k = 2
      while k < el
        groups.push(bget16(m, o + 4 + k))
        k += 2
    elsif et == 51
      k = 2
      while k + 4 <= el
        group = bget16(m, o + 4 + k)
        len = bget16(m, o + 6 + k)
        hybrid = bslice(m, o + 8 + k, len) if group == 0x11ec
        k += 4 + len
    o = o + 4 + el
  [suites, algs, groups, hybrid]

-> same_list(a, b)
  return false if a.size != b.size
  i = 0
  while i < a.size
    return false if a[i] != b[i]
    i += 1
  true

TLS_HELLO_PROFILE[0] = ""
hybrid_client = Tls13.new("example.com", ["h2"])
ch = hybrid_client.client_hello()
dflt = hello_offer(ch)
tls_check("hello.hybrid.group", dflt[2].include?(0x11ec))
tls_check("hello.hybrid.share", dflt[3] != nil && dflt[3].size == 1216)

# Act as the peer through ServerHello. Compare the server handshake
# traffic secret to check the wire order of both keys and both secrets.
-> check_hybrid_hello(client, hello, share)
  kem = mlkem768_encaps(bslice(share, 0, 1184))
  priv = brand(32)
  classical = x25519_fast(priv, bslice(share, 1184, 32))
  key_share = ByteArray.new(0)
  bpush16(key_share, 0x11ec)
  push_vec16(key_share, bcat(kem[1], x25519_base_fast(priv)))
  version = ByteArray.new(0)
  bpush16(version, 0x0304)
  extensions = ByteArray.new(0)
  push_ext(extensions, 43, version)
  push_ext(extensions, 51, key_share)
  cs = 0x1301
  body = ByteArray.new(0)
  bpush16(body, 0x0303)
  bappend(body, brand(32))
  push_vec8(body, bslice(hello, 39, hello[38]))
  bpush16(body, cs)
  body.push(0)
  push_vec16(body, extensions)
  reply = hs_msg(2, body)
  client.feed(reply)
  tls_check("hello.hybrid.negotiated", client.group == 0x11ec && client.state == :wait_ee)
  early = hkdf_extract_h(cs, ByteArray.new(0), ByteArray.new(32))
  derived = derive_secret_h(cs, early, "derived", empty_hash_for(cs))
  secret = hkdf_extract_h(cs, derived, bcat(kem[0], classical))
  expected = derive_secret_h(cs, secret, "s hs traffic", tls_hash(cs, bcat(hello, reply)))
  tls_check("hello.hybrid.agreement", beq(client.s_hs, expected))

check_hybrid_hello(hybrid_client, ch, dflt[3])

# Finish the synthetic handshake with the fixture certificate. A real
# TLS 1.3 server can send tickets before the first application record.
hybrid_client.verify = false
alpn_protocol = ByteArray.new(0)
push_vec8(alpn_protocol, bytes_of("h2"))
alpn_list = ByteArray.new(0)
push_vec16(alpn_list, alpn_protocol)
ee_extensions = ByteArray.new(0)
push_ext(ee_extensions, 16, alpn_list)
ee = ByteArray.new(0)
push_vec16(ee, ee_extensions)
hybrid_client.feed(hs_msg(8, ee))
hybrid_client.feed(hs_msg(11, raw_cert))
fixture_cv = ByteArray.new(0)
bpush16(fixture_cv, 0x0403)
push_vec16(fixture_cv, ByteArray.new(1))
hybrid_client.feed(hs_msg(15, fixture_cv))
finished_key = hkdf_label_h(0x1301, hybrid_client.s_hs, "finished", ByteArray.new(0), 32)
hybrid_client.feed(hs_msg(20, tls_hmac(0x1301, finished_key, hybrid_client.th())))
nst = ByteArray.new(0)
bpush32(nst, 60)
bpush32(nst, 0xffff_ffff)
push_vec8(nst, bytes_of("nonce"))
push_vec16(nst, bytes_of("ticket"))
bpush16(nst, 0)
hybrid_client.feed(hs_msg(4, nst))
tickets = hybrid_client.take_tickets()
tls_check("hybrid.ticket.delivered", tickets.size == 1 && hybrid_client.take_tickets().empty?)
tk = tickets[0]
tls_check("hybrid.ticket.parameters", str_of(tk.ticket) == "ticket" && tk.psk.size == 32 && tk.lifetime == 60)
tls_check("hybrid.ticket.age", tk.obfuscated_age(tk.issued_ms + 2) == 1)
tls_check("hybrid.ticket.valid", tk.usable?("example.com", ["h2"], false, tk.issued_ms))
tls_check("hybrid.ticket.expiry", !tk.usable?("example.com", ["h2"], false, tk.issued_ms + 60000))
tls_check("hybrid.ticket.protocol", !tk.usable?("example.com", ["http/1.1"], false, tk.issued_ms))
tls_check("hybrid.ticket.peer", !tk.usable?("other.example", ["h2"], false, tk.issued_ms))
tls_check("hybrid.ticket.verification", !tk.usable?("example.com", ["h2"], true, tk.issued_ms))

tls_check("hello.default.suites", same_list(dflt[0], [0x1301, 0x1302, 0x1303, 0xc02b, 0xc02f, 0xc02c, 0xc030, 0xcca9, 0xcca8]) || same_list(dflt[0], [0x1303, 0x1301, 0x1302, 0xc02b, 0xc02f, 0xc02c, 0xc030, 0xcca9, 0xcca8]))
tls_check("hello.default.sigalgs", same_list(dflt[1], [0x0403, 0x0804, 0x0401, 0x0503, 0x0805, 0x0501, 0x0806, 0x0601]))
TLS_HELLO_PROFILE[0] = "safari"
saf = hello_offer(Tls13.new("example.com", ["h2"]).client_hello())
TLS_HELLO_PROFILE[0] = ""
tls_check("hello.safari.suites", same_list(saf[0], [0x1302, 0x1303, 0x1301, 0xc02c, 0xc02b, 0xcca9, 0xc030, 0xc02f, 0xcca8]))
tls_check("hello.safari.no_sha1_sigalg", !saf[1].include?(0x0201) && !saf[1].include?(0x0203))
tls_check("tls12.suites_implemented", tls12_suite?(0xcca9) && tls12_suite?(0xcca8) && tls12_chacha?(0xcca9) && tls12_chacha?(0xcca8) && !tls12_suite?(0xc013) && !tls12_suite?(0x009c) && !tls12_suite?(0x000a))

# 6. NIST SP 800-131A: RSA keys under 2048 bits and MD5/SHA-1 certificate signatures are refused.
-> odd_modulus(bytes)
  n = brand(bytes)
  n[0] = n[0] | 0x80
  n[bytes - 1] = n[bytes - 1] | 1
  n
e65537 = ByteArray.new(3)
e65537[0] = 1
e65537[2] = 1
tls_check("rsa.1024_refused", !rsa_pub_sane?(odd_modulus(128), e65537))
tls_check("rsa.2048_accepted", rsa_pub_sane?(odd_modulus(256), e65537))
tls_check("x509.sha1_md5_named", WEAK_SIG_ALGS["2a864886f70d010105"] == "SHA-1" && WEAK_SIG_ALGS["2a864886f70d010104"] == "MD5" && WEAK_SIG_ALGS[OID_RSA_SHA256] == nil)

# 7. Refused by the handshake: suites we do not offer, TLS < 1.2, and ServerKeyExchange signature
# schemes that we did not offer (SHA-1) or that do not fit the suite.
-> fake_server_hello(ver, cs)
  sh = ByteArray.new(0)
  bpush16(sh, ver)
  bappend(sh, brand(32))
  sh.push(0)
  bpush16(sh, cs)
  sh.push(0)
  bpush16(sh, 0)
  hs_msg(2, sh)

# The error a TLS 1.2 handshake to suite cs raises at its ServerKeyExchange signed under alg.
-> ske_error(ver, cs, alg)
  err = [""]
  begin
    t = Tls13.new("example.com", ["http/1.1"])
    t.verify = false
    t.client_hello()
    t.feed(fake_server_hello(ver, cs))
    cert = ByteArray.new(0)
    bpush24(cert, 7)
    bpush24(cert, 4)
    bappend(cert, ByteArray.new(4))
    t.feed(hs_msg(11, cert))
    ske = ByteArray.new(0)
    ske.push(3)
    bpush16(ske, 0x001d)
    ske.push(32)
    bappend(ske, brand(32))
    bpush16(ske, alg)
    bpush16(ske, 4)
    bappend(ske, ByteArray.new(4))
    t.feed(hs_msg(12, ske))
  rescue e
    err[0] = e.to_s
  err[0]

tls_check("refuse.sha1_ske_sigalg", ske_error(0x0303, 0xcca8, 0x0201).index("did not offer") != nil)
tls_check("refuse.ecdsa_sha1_ske_sigalg", ske_error(0x0303, 0xcca9, 0x0203).index("did not offer") != nil)
tls_check("refuse.ske_scheme_vs_suite", ske_error(0x0303, 0xcca9, 0x0804).index("does not match the cipher suite") != nil)
tls_check("accept.chacha_ske_unverified", ske_error(0x0303, 0xcca8, 0x0804) == "" && ske_error(0x0303, 0xcca9, 0x0403) == "")
tls_check("refuse.cbc_sha1_suite", ske_error(0x0303, 0xc013, 0x0804).index("server chose cipher 0xc013") != nil)
tls_check("refuse.3des_suite", ske_error(0x0303, 0x000a, 0x0804).index("server chose cipher 0xa") != nil)
tls_check("refuse.rsa_kx_suite", ske_error(0x0303, 0x009c, 0x0804).index("server chose cipher 0x9c") != nil)
tls_check("refuse.tls11", ske_error(0x0302, 0xc02f, 0x0804).index("below TLS 1.2") != nil)
tls_check("refuse.tls10", ske_error(0x0301, 0xc02f, 0x0804).index("below TLS 1.2") != nil)
