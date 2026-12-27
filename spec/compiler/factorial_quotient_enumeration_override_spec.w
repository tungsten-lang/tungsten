# spec: compiled -- interpreter: factorial quotient ignores a Range#reduce override
# Factorial's source dependencies matter as well as factorial itself.
+ Range
  -> reduce(init, &block)
    7

# The cancelled form of n! / m! is a Range#reduce, so it must not be used here.
# The factorials themselves do not go through Range.
if 10! / 5! != 30240
  << "FAIL factorial quotient ignored Range#reduce override"
  exit(1)
<< "PASS factorial quotient enumeration override"
