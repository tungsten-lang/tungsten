# spec: compiled
# The cancelled form of n! / m! is a Range#reduce, so it must not be used once a
# program replaces that method. The factorials themselves do not go through it.
+ Range
  -> reduce(init, &block)
    7

if 10! / 5! != 30240
  << "FAIL factorial quotient ignored Range#reduce override"
  exit(1)
<< "PASS factorial quotient enumeration override"
