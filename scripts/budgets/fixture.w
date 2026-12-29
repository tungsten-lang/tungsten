## allocations: none
## copies: none
-> pure_word(x) (i64) i64
  x * 3

## allocations: 1
## copies: 1
-> with_buffer(x) (i64) i64
  buf = raw_malloc(16)
  raw_store_u64(buf, 0, x)
  raw_memcpy(buf + 8, buf, 8)
  value = raw_load_u64(buf, 8)
  raw_free(buf)
  value

## allocations: none
## copies: none
-> nested(x) (i64) i64
  if x > 0
    return with_buffer(x)
  pure_word(x)

raise "wrong value" if pure_word(5) != 15 || with_buffer(12) != 12
n = argv().size() ## i64
raise "wrong branch" if nested(n) != n
