# spec: compiled -- Cinder reads raw file bytes with native stdio.
use ../lib/cinder

# Keep the on-disk key identical to a single read, including partial words
# on both sides of a chunk boundary and rewrites of the same length.
-> check_digest(path, bytes, n)
  if !cinder_write_raw_file(path, bytes.raw_ptr(), n)
    raise "could not write digest fixture"
  expected = cinder_u64_hex(cinder_fnv64_raw(bytes.raw_ptr() ## i64, n ## i64))
  actual = cinder_hash_file_content(path)
  if actual != expected
    raise "wrong file fingerprint for [n] bytes, expected [expected], got [actual]"
  actual

dir = env("TMPDIR")
dir = "/tmp" if dir == nil || dir == ""
path = dir + "/cinder-digest-" + (ccall_nobox("__w_clock_ns_raw") ## i64).to_s()
bytes = ByteBuf.new(131088)
i = 0
while i < 131088
  raw_store_u8(bytes.raw_ptr(), i, (i * 17 + (i >> 16)) & 255)
  i += 1
[0, 1, 7, 8, 9, 65535, 65536, 65537, 131072].each ->(size)
  check_digest(path, bytes, size)
last = check_digest(path, bytes, 131079)
# The persisted little-endian cache key from the original one-shot reader.
if last != "3cdf9018bbc21be7"
  raise "file fingerprint format changed"
raw_store_u8(bytes.raw_ptr(), 65536, 233)
if check_digest(path, bytes, 131079) == last
  raise "same-size edit did not change the file fingerprint"
File.delete(path)
if cinder_hash_file_content(path) != "missing"
  raise "missing file still has a fingerprint"
<< "Cinder file fingerprints passed"
