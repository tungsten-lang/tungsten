# Compare one top-level split with the existing in-band asm_mulbase.
# Use the same four live, equal-width, positive operands for both.
-> measure_product(split, width, rounds, rhs, xs) (i64 i64 i64 BigInt Array)
  out = stack_alloc(400)
  mask = 281474976710640 ## i64
  b = (wvalue_bits(rhs) & mask) + 16 ## i64
  total = 0 ## i64
  i = 0 ## i64
  start = clock()
  while i < rounds
    x = xs[i & 3]
    a = (wvalue_bits(x) & mask) + 16 ## i64
    if split == 1
      ccall_nobox("w_rt_bigint_mul_split_small", out, a, b, width)
    else
      asm_mulbase(out, 0, a, 0, b, 0, width, width)
    total += raw_load_u64(out, 0) & 16777215
    if rounds == 4
      j = 0 ## i64
      while j < width * 2
        word = raw_load_u64(out, j * 8) ## u64
        << word
        j += 1
    i += 1
  elapsed = ((clock() - start) * ~1000000000.0) ## i64
  << "[elapsed] [total]"

args = argv()
raise "expected split, width, rounds and five operands" if args.size() != 8
n = args[1].to_i()
raise "width outside 8..25" if n < 8 || n > 25
values = []
i = 3
while i < 8
  operand = args[i].to_i()
  raise "invalid operand" if operand <= 0 || operand.bit_length() != n * 64
  values.push(operand)
  i += 1
measure_product(args[0].to_i(), n, args[2].to_i(), values[4], values)
