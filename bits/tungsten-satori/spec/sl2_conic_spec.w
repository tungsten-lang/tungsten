use ../lib/satori

# Check the descent independently across both signs, repeated prime
# factors, the even prime and shared factors. A small solution gives a
# positive control. Failure to find one by this scan says nothing.
solver = Sl2Conic.new()
solved = 0
25.times -> (i)
  a = i-12
  if a == 0
    next
  25.times -> (j)
    b = j-12
    if b == 0
      next
    point = solver.descend(a,b)
    if point == nil
      9.times -> (y)
        9.times -> (z)
          r = a*y*y+b*z*z
          if y+z > 0 && r >= 0 && r.isqrt*r.isqrt == r
            raise "missed a rational point for [a], [b]"
      next
    x = point[0]
    y = point[1]
    z = point[2]
    if x*x != a*y*y+b*z*z || int_gcd(x,int_gcd(y,z)) != 1
      raise "invalid primitive solution for [a], [b]"
    solved += 1

# A primitive solution of x² + y² = 3z² is impossible modulo 3.
if solver.descend(-1,3) != nil || solver.descend(-1,-1) != nil
  raise "accepted an anisotropic form"

# For x² + y² = p² z², p = 3 mod 4 prime, both x and y are
# multiples of p. Test a scale far outside the old pencil search.
p = 1000000007
big = solver.descend(-1,zmul(p,p))
if big == nil || big[2] == 0 || zadd(zmul(big[0],big[0]),zmul(big[1],big[1])) != zmul(zmul(p,p),zmul(big[2],big[2]))
  raise "lost the square factor"

# Complete a nilpotent in the five-dimensional representation without
# using the identity or spectral shortcuts. Check both end weights.
ctx = RingCtx.new("rat")
g = ActionGrammar.new(5,ctx)
quartic = {ctx.intern_mono([1,1,3,1,5,1]) => Q_ONE, ctx.intern_mono([2,1,3,1,4,1]) => [2,1],
           ctx.intern_mono([1,1,4,2]) => Q_NEG_ONE, ctx.intern_mono([2,2,5,1]) => Q_NEG_ONE,
           ctx.intern_mono([3,3]) => Q_NEG_ONE}
basis = RepresentationBasis.new(g,quartic,1,true)
if !basis.nilpotent() || basis.system.kind != "A1"
  raise "missing quartic ladder"
square = TensorSquare.new(basis.system,ctx)
diag = square.action(2)
if diag[0] != {0 => Q_NEG_ONE} || diag[4] != {4 => Q_ONE}
  raise "incorrect quartic weights"
<< "Checked 576 conics ([solved] soluble) and a length-five sl2 string"
