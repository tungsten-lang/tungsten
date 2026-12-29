# Quantities and amounts of money hold 64 bits of digits. Sums, products and long
# literals wrapped around past that: 1e18 kg + 1 mg was 2003764205206.896641 kg,
# and $92233720368547758.07 + $0.01 was negative. Quantities are rounded, money
# is exact to the cent or an error.
-> near?(q, low, high)
  q > low && q < high

huge = 9223372036854775807 kg
<< near?(huge + huge, 1.84e19 kg, 1.85e19 kg)
<< near?(huge - (0 kg - huge), 1.84e19 kg, 1.85e19 kg)
<< near?(5000000000000000 kg + 1.0005 g, 4999999999999999 kg, 5000000000000001 kg)
<< near?(1e18 kg + 1 mg, 9.99e17 kg, 1.01e18 kg)
<< near?(1.989e30 kg + 70 kg, 1.98e30 kg, 1.99e30 kg)
<< near?(12345678901234567890.5 kg, 1.23e19 kg, 1.24e19 kg)
<< near?(3.14159265358979323846 rad, 3.14 rad, 3.15 rad)
<< 1.989e30 kg - 1.989e30 kg
<< 0 kg + 5 kg
<< 1e30 m < 2e30 m

# Numbers past 64 bits as factors.
big = 10**20
<< 5 kg * big == 5e20 kg
<< big * 5 kg == 5e20 kg
<< 5e20 kg / big == 5 kg
<< near?(2 m * 3.14159265358979323846264338, 6.28 m, 6.29 m)
begin
  << 1 kg * nil
rescue e
  << e.class

<< $92233720368547758.07 - $0.01
<< $92233720368547758.07 * 10
<< $1234567890123456700 * 10
<< $922337203685477580.0
<< $2 * big
<< $100 * big / big
<< $33.33 * 0.333333333333333333
