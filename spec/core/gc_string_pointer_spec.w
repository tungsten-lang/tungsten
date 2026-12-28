# spec: compiled -- tests the native collector's stack scan
# Runtime code often keeps only the address of a string's characters while it
# allocates more. That address must keep the string alive.
-> address_of(i)
  ccall_nobox("w_rt_as_str", "a string on the heap, too long for a slab slot, number " + i.to_s) ## i64

-> churn
  i = 0
  while i < 4000
    "other text that takes the place of whatever was freed, number " + i.to_s
    i += 1
  nil

-> first_bytes(a, b, c, d) (i64 i64 i64 i64) i64
  raw_load_u8(a, 0) + raw_load_u8(b, 0) + raw_load_u8(c, 0) + raw_load_u8(d, 0) + raw_load_u8(a, 2) + raw_load_u8(d, 2)

-> check(round)
  a = address_of(round) ## i64
  b = address_of(round + 1) ## i64
  c = address_of(round + 2) ## i64
  d = address_of(round + 3) ## i64
  GC.major
  GC.wait_sweep
  churn()
  first_bytes(a, b, c, d) == 4 * 97 + 2 * 115

GC.enable
round = 0
while round < 20
  raise "collected a string whose characters are in use" if !check(round)
  round += 1
<< "PASS character pointers keep strings alive"
