# Repeats 3^A * 7^B; the caller times different repeat counts.
k = ARGV[0].to_i
reps = ARGV[1].to_i
x = 3 ** (k * 1000 / 1585)
y = 7 ** (k * 1000 / 2808)
bits = 0
reps.times ->
  z = x * y
  bits += z.bit_length
<< bits
