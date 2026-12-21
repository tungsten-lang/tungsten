use solver
use core/gzip

# Each chunk is either plain ASCII or one complete gzip member. The
# concatenated members decompress to the same DRAT byte stream.
-> wassat_drat_chunk(file,buf,n,compressed) (String u8[] i64 bool) bool
  return wassat_append_bytes_n(file,buf,n) unless compressed
  view = buf[0...n]
  packed = Gzip.compress(view,1)
  ok = wassat_append_bytes_n(file,packed,packed.size)
  z = ccall("w_value_free_w",view)
  z = ccall("w_value_free_w",packed)
  ok
