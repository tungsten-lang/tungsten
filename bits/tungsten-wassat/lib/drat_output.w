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

# The following clauses discharge a decision stack in postorder. The
# marker lets a streaming checker retain assignments on a shared prefix.
-> wassat_drat_begin_tree(file,buf,used,compressed) (String u8[] i64 bool) bool
  marker = "c wassat prefix\n"
  i = 0
  while i < marker.size
    buf[used] = marker.byte_at(i)
    used += 1; i += 1
  wassat_drat_chunk(file,buf,used,compressed)

# The last alternative follows by propagation. Emit the negated
# decision path for each other witness only after its subtree closes.
-> wassat_drat_pop(work,path,buf,file,compressed) (i64[] i64[] u8[] String bool) bool
  work[2] = wassat_drat_put(buf,work[2],buf.size,path,0,work[1],0)
  work[1] -= 1
  return false if work[2] < 0
  if work[2] >= 1048576
    return false unless wassat_drat_chunk(file,buf,work[2],compressed)
    work[2] = 0
  true

# Close the root only after all its children have been refuted.
-> wassat_drat_finish_tree(work,path,buf,file,compressed) (i64[] i64[] u8[] String bool) bool
  return false unless work[1] == 0
  used = wassat_drat_put(buf,work[2],buf.size,path,0,0,0)
  used > 0 && wassat_drat_chunk(file,buf,used,compressed)
