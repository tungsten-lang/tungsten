# Elementwise operators (.+ .- .* ./ .| .& .^ .<< .>>) on one runtime kernel:
# an operand that is not an array applies to every element, and the result has
# the left array's element type, wrapped to its width. A lone operator is used
# in each case; two or more fuse into one loop (elementwise_fusion_spec.w).

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + " got " + got.to_s + " want " + want.to_s

-> items(array)
  out = []
  i = 0
  while i < array.size
    out.push(array[i])
    i += 1
  out

bytes = u8[4]
small = u8[4]
i = 0
while i < 4
  bytes[i] = 100 + i
  small[i] = i
  i += 1

check("u8 add scalar wraps", items(bytes .+ 200), [44, 45, 46, 47])
check("u8 multiply arrays wraps", items(bytes .* small), [0, 101, 204, 53])
check("u8 divide by zero is zero", items(bytes ./ small), [0, 101, 51, 34])
check("u8 shift left", items(bytes .<< 1), [200, 202, 204, 206])
check("u8 or arrays", items(small .| small), [0, 1, 2, 3])

words = u32[2]
words[0] = 4000000000
words[1] = 7
check("u32 stays unsigned", items(words .* 1), [4000000000, 7])
check("u32 xor scalar", items(words .^ 1), [4000000001, 6])

signed = i32[3]
signed[0] = 2147483647
signed[1] = -5
signed[2] = 9
check("i32 add scalar wraps", items(signed .+ 1), [-2147483648, -4, 10])
check("i32 shift right keeps the sign", items(signed .>> 1), [1073741823, -3, 4])

nibbles = i4[3]
nibbles[0] = 7
nibbles[1] = -8
nibbles[2] = 3
check("i4 add scalar wraps", items(nibbles .+ 1), [-8, -7, 4])

floats = f32[3]
doubles = f64[3]
i = 0
while i < 3
  floats[i] = i + ~1.0
  doubles[i] = i + ~1.0
  i += 1
check("f32 multiply scalar", items(floats .* ~2.5), [~2.5, ~5.0, ~7.5])
check("f32 add integer scalar", items(floats .+ 1), [~2.0, ~3.0, ~4.0])
check("f64 divide scalar", items(doubles ./ ~2.0), [~0.5, ~1.0, ~1.5])
check("f64 multiply f32", items(doubles .* floats), [~1.0, ~4.0, ~9.0])

# Boxed arrays use the ordinary operators, so results leave the machine width.
check("boxed add scalar", [1, 10 ** 20] .+ 1, [2, 10 ** 20 + 1])
check("boxed multiply arrays", [3, 10 ** 20] .* [4, 10 ** 20], [12, 10 ** 40])
check("boxed shift scalar", [1, 2] .<< 70, [2 ** 70, 2 ** 71])
check("bare + broadcasts a number", [1, 2, 3] + 10, [11, 12, 13])
check("bare * broadcasts a number", [1, 2, 3] * 10, [10, 20, 30])

mismatch = false
begin
  bytes .+ u8[3]
rescue error
  mismatch = true
check("sizes must match", mismatch, true)
