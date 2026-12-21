# DRAT for ordered, polarity-sensitive circuits. Preserve all primary
# inputs, including the constant at 1. Assign fresh variables to the
# distinct folded gates in topological order.
use trace_cone
use circuit_cones

-> wassat_fold_literal(x,base,shift) (i64 i64 i64) i64
  return x if x.abs < base
  x < 0 ? x-shift : x+shift

# Introduce every definition before writing any implications. The
# links use only directions justified by the input clauses. In
# particular, no extension asserts a missing half of an original gate.
-> wassat_fold_links(gates,names,mode,base,count,deadline,path) (i32[] i32[] i8[] i64 i64 i64 String) bool
  buf = u8[1048832]
  row = i64[3]
  n = names.size-1 ## i64
  shift = n+1-base ## i64
  used = 0 ## i64
  i = base ## i64
  while i < base+count
    if used >= 1048576
      return false if clock_ms() >= deadline || !wassat_append_bytes_n(path,buf,used)
      used = 0
    z = i+shift ## i64
    x = wassat_fold_literal(gates[2*i],base,shift) ## i64
    y = wassat_fold_literal(gates[2*i+1],base,shift) ## i64
    row[0] = z; row[1] = 0-x; row[2] = 0-y
    used = wassat_drat_put(buf,used,buf.size,row,0,3,0)
    row[0] = 0-z; row[1] = x
    used = wassat_drat_put(buf,used,buf.size,row,0,2,0)
    row[1] = y
    used = wassat_drat_put(buf,used,buf.size,row,0,2,0)
    i += 1
  i = base
  while i <= n
    if used >= 1048576
      return false if clock_ms() >= deadline || !wassat_append_bytes_n(path,buf,used)
      used = 0
    x = wassat_fold_literal(names[i],base,shift)
    if (mode[i] & 2) != 0
      row[0] = 0-i; row[1] = x
      used = wassat_drat_put(buf,used,buf.size,row,0,2,0)
    if (mode[i] & 4) != 0
      row[0] = i; row[1] = 0-x
      used = wassat_drat_put(buf,used,buf.size,row,0,2,0)
    i += 1
  row[0] = wassat_fold_literal(names[n],base,shift)
  used = wassat_drat_put(buf,used,buf.size,row,0,1,0)
  wassat_append_bytes_n(path,buf,used)

+ WassatFoldDRAT
  -> new(@path)

  -> flush
    if @used > 0
      raise "cannot append folded DRAT" unless wassat_append_bytes_n(@path,@bytes,@used)
      @used = 0

  -> mapped_row(xs,n,prefix)
    raise "trailing folded proof step" if @closed
    @closed = true if n == 0
    need = 12*n+6
    flush if @used+need > @bytes.size
    @bytes = u8[need] if need > @bytes.size
    @used = wassat_drat_put(@bytes,@used,@bytes.size,xs,0,n,0)
    raise "folded clause overflow" if @used < 0

  -> finish(gates,names,mode,base,count,lines,deadline,owner)
    return false if lines.empty? || lines[lines.size-1] != "0"
    return false unless wassat_fold_links(gates,names,mode,base,count,deadline,@path)
    reverse = wassat_query_i32(owner,base-2+count)
    i = 2
    while i < base
      reverse[i-2] = i
      i += 1
    i = 0
    while i < count
      reverse[base-2+i] = names.size+i
      i += 1
    @bytes = u8[1048576]; @used = 0; @closed = false
    return false if wassat_cone_lift_drat_owned(lines,reverse,deadline,nil,owner,self) == nil
    flush
    @closed
