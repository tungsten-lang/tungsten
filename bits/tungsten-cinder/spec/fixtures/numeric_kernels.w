# Compare every element, including copy semantics and the scalar tails.
# Exercise zero through four changing bytes and a nonzero view offset.
-> print_words(xs)
  i = 0 ## i64
  while i < xs.size()
    << xs[i]
    i += 1

n = 255
while n <= 260
  signed = i32[n]
  unsigned = u32[n]
  i = 0 ## i64
  while i < n
    key = ((i * 1103515245) + 12345) & 4294967295
    signed[i] = key - 2147483648
    unsigned[i] = key
    i += 1
  signed[0] = -2147483648
  signed[1] = 2147483647
  unsigned[0] = 4294967295
  unsigned[1] = 0
  print_words(signed.sort)
  print_words(unsigned.sort)
  print_words(signed)
  print_words(unsigned)
  n += 1

words = i32[263]
[0, 255, 65280, 16711935, 16777215, 2147483647].each ->(mask)
  i = 0 ## i64
  while i < 263
    words[i] = ((262 - i) * 16843009) & mask
    i += 1
  sorted = words.sort
  print_words(sorted)
  print_words(sorted.sort)
  print_words(words.slice(3, 257).sort)

# Numeric conversion and dynamic packed stores. Keep zero,
# ordinary object dispatch and signed division in the same call sites.
+ NumericWrapper
  -> to_f
    ~-9.5

-> put_values(out, values)
  i = 0
  while i < values.size()
    out[i] = values[i].to_f / ~-3.0
    i += 1
  print_words(out)

samples = [-140737488355328, 0, 11, ~0.25, NumericWrapper.new(), 140737488355327]
put_values(f32[6], samples)
put_values(f64[8].slice(1, 6), samples)
put_values([0, 0, 0, 0, 0, 0], samples)

# Exercise every limb remainder and carries across the high word.
# Decimal powers and their neighbors must use the exact fallback
# whenever a bit-length interval straddles a power of ten.
-> show_digits(v)
  << v.to_s().size()

x = 1 ## int
y = 1 ## int
i = 0
while i < 4200
  z = y + x
  x = y
  y = z
  if i % 97 == 0
    << z
    show_digits(z)
  i += 1
<< x
<< y
[15, 19, 38, 77, 155, 309, 1000].each ->(exponent)
  power = 10 ** exponent
  show_digits(power - 1)
  show_digits(power)
  show_digits(power + 1)
  show_digits(0 - power)
show_digits(0)
show_digits("abc")

# A shared operand and carry chains crossing the 16-limb loop.
power2 = 1 ## int
ones = 0 ## int
j = 0
while j < 1153
  power2 = power2 + power2
  ones = (ones + ones) + 1
  if j % 64 == 0
    raise "carry mismatch" if ones + 1 != power2
    << ones
  j += 1
