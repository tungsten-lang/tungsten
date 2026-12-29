# gcd with one or two large operands. On ARM64 its kernel for two 128-bit
# numbers is assembly, which the interpreter has to leave to the runtime.
a = 2 ** 100
b = 6 ** 40
<< a.gcd(b)
<< b.gcd(a)
<< a.gcd(8)
<< 12.gcd(a)
<< (2 ** 63 + 25).gcd(2 ** 63 + 29)
<< (3 ** 60 * 7).gcd(3 ** 60 * 5)
<< (3 ** 60 * 7).gcd(3 ** 60 * 5) == 3 ** 60
<< (0 - a).gcd(b)
<< a.gcd(a) == a
<< a.gcd(0) == a
<< (3 ** 300 * 11).gcd(3 ** 300 * 13) == 3 ** 300

# A large integer used to answer these from its address.
-> root(n)
  n.sqrt
<< root(10 ** 18) == ~1.0e9
<< root("1000000000000000000".to_i) == ~1.0e9
<< root(10 ** 30) == ~1.0e15
<< root(10 ** 12) == ~1.0e6
