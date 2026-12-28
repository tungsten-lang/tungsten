# Shift counts held in variables: a negative count shifts the other way, and a
# right shift by 64 or more leaves only the sign. Compiled, a function whose
# untyped parameters only ever received small integers used the CPU's shift,
# which takes the count modulo 64.
#
# Cross-engine parity spec (scripts/parity.sh).

-> right(a, n)
  a >> n

-> left(a, n)
  a << n

<< "right by -2: [right(8, -2)]"
<< "right by 0: [right(8, 0)]"
<< "right by 64: [right(1000000, 64)] [right(-1000000, 64)]"
<< "right by 100: [right(1099511627776, 100)] [right(-5, 100)]"
<< "left by -2: [left(8, -2)]"
<< "left by 3: [left(8, 3)]"
