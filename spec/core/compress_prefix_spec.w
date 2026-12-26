# spec: compiled -- interpreter: Zstd.available? is false, so nine of the eleven checks never run
# The streaming preview may end between frames or within a frame. Full
# decoding must continue to reject truncation and trailing garbage.
use core/zstd

-> check(name, ok)
  if !ok
    << "FAIL " + name
    exit 1
  << "PASS " + name

check("unknown coding", csys_decode_prefix("some data", "other", 512) == "")
check("empty prefix", csys_decode_prefix("", "zstd", 128) == "")
if Zstd.available?()
  a = "<html><head><link rel='stylesheet' href='a.css'>"
  src = a * 9000
  raw = ccall("w_string_from_byte_array", Zstd.compress(src))
  part = raw.slice(0, raw.size - 1)
  check("zstd split frame", csys_decode_prefix(part, "zstd", 65536) == src.slice(0, 65536))
  check("zstd long head", csys_decode_prefix(raw, "zstd", 1048576) == src)
  check("zstd bounded allocation", csys_decode_prefix(raw, "zstd", 1048577) == "")
  check("zstd small output", csys_decode_prefix(raw, "zstd", 7) == "<html><")
  check("zstd incomplete header", csys_decode_prefix(raw.slice(0, 2), "zstd", 200) == "")
  check("zstd bad input", csys_decode_prefix("wrong", "zstd", 600) == "")
  check("zstd truncated body", Zstd.decompress(part) == nil)
  check("zstd trailing garbage", Zstd.decompress(raw + "junk") == nil)
  one = ccall("w_string_from_byte_array", Zstd.compress(a))
  check("zstd two frames", csys_decode_prefix(one + raw, "zstd", a.size * 2) == a + a)
