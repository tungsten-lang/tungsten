# Each operator on two integers past i64, in a program that has no other use
# for BigInt: no compiled source for it is around then, so the operators have
# to reach the runtime's kernels.
#
# Cross-engine parity spec (scripts/parity.sh).
a = 1234567890123456789012345
b = 98765432109876543210987
<< "plus [a + b]"
<< "minus [a - b] [b - a]"
<< "times [a * b]"
<< "divide [a / b]"
<< "modulo [a % b]"
<< "and [a & b]"
<< "or [a | b]"
<< "xor [a ^ b]"
<< "shift_left [a << 70]"
<< "shift_right [a >> 40]"
<< "square [a * a]"
<< "small [a + 1] [a - 1] [a * 3] [a / 7] [a % 7]"
<< "compare [a > b] [a == b] [a < b]"
