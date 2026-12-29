# A 128-bit variable at the top level of a program, read and set inside
# methods. Cinder did not lay out its storage, so the program did not link.
total = 170141183460469231731687303715884105 ## i128
wide = 1 ## u128
zero = 0 ## i128
below = -5 ## i128

-> above(n)
  total + n

-> double_wide
  wide = wide * 2
  wide

<< total
<< above(1)
<< zero
<< below - 1
<< zero + below
i = 0
while i < 100
  wide = wide * 2
  i += 1
<< wide
<< wide >> 90
