# spec: compiled -- asks the runtime which classes the program holds
# Expressions and geometry work with an algebraic root when a program has one,
# but do not load the algebra library, which more than doubles the memory a
# compile needs.
use geometry

loaded = ccall("w_class_by_name", "Expression")
algebra = ccall("w_class_by_name", "PolynomialFactorization")
if loaded == nil || algebra != nil
  << "FAIL expression loaded: [loaded != nil], algebra loaded: [algebra != nil]"
  exit(1)
<< "PASS expressions without the algebra library"
