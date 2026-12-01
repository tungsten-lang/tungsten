# Brotli (core/brotli.w): decoding, the output limit, and what is refused.
#
# Golden inputs live in spec/fixtures/brotli/ as Base64 text and were made by
# the reference brotli CLI or assembled bit by bit (make_fixtures.py there);
# sample.txt is the gzip fixtures' 64,000 bytes of text.  Every check runs with
# both providers (core/compress_sys.w): Apple's libcompression where it loads
# and the Tungsten decoder; where it does not load the checks run twice on the
# Tungsten decoder.
#
# spec: compiled -- core/brotli.w reads the bit stream through inline LLVM IR
#
# Run from the repository root:
#   bin/tungsten spec/core/brotli_spec.w

passed = Atomic.new(0)

-> check(name, condition)
  if !condition
    << "FAIL " + name
    exit 1
  passed.increment()
  << "PASS " + name

-> fixture(name)
  d = Base64.decode(read_file(__DIR__ + "/../fixtures/brotli/" + name + ".b64").replace("\n", ""))
  return ccall("w_string_bytes_view", d) if d.is_a?(String)
  d

-> same_bytes(a, b)
  return false if a.size != b.size
  i = 0
  while i < a.size
    return false if a[i] != b[i]
    i += 1
  true

-> head(bytes, n)
  out = u8[n]
  i = 0
  while i < n
    out[i] = bytes[i]
    i += 1
  out

# bytes with `mask` or-ed into byte i.
-> with_bits(bytes, i, mask)
  out = head(bytes, bytes.size)
  out[i] = out[i] | mask
  out

-> with_tail(bytes, extra)
  out = u8[bytes.size + 1]
  i = 0
  while i < bytes.size
    out[i] = bytes[i]
    i += 1
  out[bytes.size] = extra
  out

# The message of the BrotliError that decoding raises, "" when it succeeds.
-> outcome(bytes, cap)
  msg = ""
  begin
    Brotli.decompress(bytes, cap)
  rescue e: BrotliError
    msg = e.message
  msg

-> refused?(bytes)
  outcome(bytes, 1000000).starts_with?("brotli: ")

sample = read_file_bytes(__DIR__ + "/../fixtures/gzip/sample.txt")
q5 = fixture("sample.q5.br")
was = compress_provider()

["native", "system"].each -> (name)
  compress_use(name)
  check("[name]: quality 1", same_bytes(Brotli.decompress(fixture("sample.q1.br")), sample))
  check("[name]: quality 5", same_bytes(Brotli.decompress(q5), sample))
  check("[name]: quality 11", same_bytes(Brotli.decompress(fixture("sample.q11.br")), sample))
  check("[name]: a 1 KiB window", same_bytes(Brotli.decompress(fixture("sample.w10.br")), sample))
  check("[name]: a String holds the bytes", same_bytes(Brotli.decompress(ccall("w_string_from_byte_array", head(q5, q5.size))), sample))
  check("[name]: the empty stream", Brotli.decompress(fixture("empty.br")).size == 0)
  check("[name]: a metadata block is skipped", Brotli.decompress(fixture("metadata.br")).size == 0)
  check("[name]: an uncompressed meta-block", ccall("w_string_from_byte_array", Brotli.decompress(fixture("stored.br"))) == "hello")
  # -- what is refused
  check("[name]: no input", refused?(u8[0]))
  check("[name]: cut by one byte", refused?(head(q5, q5.size - 1)))
  check("[name]: cut by two bytes", refused?(head(q5, q5.size - 2)))
  check("[name]: cut by four bytes", refused?(head(q5, q5.size - 4)))
  check("[name]: cut in half", refused?(head(q5, q5.size / 2)))
  check("[name]: the header alone", refused?(head(q5, 1)))
  check("[name]: a byte after the stream", refused?(with_tail(q5, 0)))
  check("[name]: an uncompressed meta-block cut short", refused?(fixture("stored_short.br")))
  # (the bits that pad to a byte boundary must be zero: bit 7 of byte 2 of
  # stored.br, bit 7 of byte 1 of metadata.br, bits 2-7 of their last byte)
  check("[name]: padding before uncompressed bytes", refused?(with_bits(fixture("stored.br"), 2, 0x80)))
  check("[name]: padding before metadata bytes", refused?(with_bits(fixture("metadata.br"), 1, 0x80)))
  check("[name]: padding at the end of the stream", refused?(with_bits(fixture("stored.br"), 8, 0x40)))
  check("[name]: a large-window stream", outcome(fixture("sample.large.br"), 1000000) == "brotli: large window streams are not supported")
  check("[name]: zero bytes", refused?(u8[64]))
  # -- max_out
  check("[name]: a result of exactly max_out bytes", outcome(q5, 64000) == "")
  check("[name]: one byte above max_out", outcome(q5, 63999) == "brotli: output larger than the limit of 63999 bytes")
  check("[name]: max_out 0", outcome(q5, 0) == "brotli: output larger than the limit of 0 bytes")
  check("[name]: max_out 0 and the empty stream", outcome(fixture("empty.br"), 0) == "")
  # -- many calls: the same answer, at the same speed (static dictionary words
  # used to slow every later call down)
  t0 = ccall_nobox("__w_clock_ns_raw") ## i64
  k = 0
  while k < 50
    Brotli.decompress(q5)
    k += 1
  t1 = ccall_nobox("__w_clock_ns_raw") ## i64
  k = 0
  while k < 1000
    Brotli.decompress(q5)
    k += 1
  t2 = ccall_nobox("__w_clock_ns_raw") ## i64
  k = 0
  while k < 50
    Brotli.decompress(q5)
    k += 1
  t3 = ccall_nobox("__w_clock_ns_raw") ## i64
  check("[name]: call 1100 costs what call 50 did (within 3x)", (t3 - t2) < 3 * (t1 - t0) + 2000000)
  check("[name]: and still decodes", same_bytes(Brotli.decompress(q5), sample))

compress_use(was)

-> bad_argument?(a, b)
  raised = false
  begin
    Brotli.decompress(a, b)
  rescue e: ArgumentError
    raised = true
  raised

check("decompress rejects a number", bad_argument?(42, 100))
check("max_out must be an Integer", bad_argument?(q5, "big"))
check("max_out must not be negative", bad_argument?(q5, -1))

<< "brotli_spec: " + passed.load.to_s + " checks passed"
