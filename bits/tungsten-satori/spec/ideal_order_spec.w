use ../lib/satori

order = PolynomialReduction.new(TY_RAT_SINGLETON)
ctx = order.ctx
x = {ctx.intern_mono([1, 1]) => Q_ONE}
y = {ctx.intern_mono([2, 1]) => Q_ONE}
x2 = poly_mul(x, x, ctx)
y2 = poly_mul(y, y, ctx)

# Eliminate y before attempting a degree-five completion.
high = {ctx.intern_mono([1, 5]) => Q_ONE, ctx.intern_mono([2, 1]) => Q_NEG_ONE}
xy = {ctx.intern_mono([1, 1, 2, 1]) => Q_ONE, 0 => Q_NEG_ONE}
pivot = PolynomialIdeal.new(order, 2, [high, xy])
if pivot.elimination_order != [2, 1] || !pivot.block_sizes.empty?()
  raise "expected two triangular pivots"

# Two independent systems with the cheaper axis second in each.
inputs = []
[1, 3].each -> (i)
  inputs.push({ctx.intern_mono([i, 3]) => Q_ONE, 0 => [-2, 1]})
  inputs.push({ctx.intern_mono([i, 1, i+1, 2]) => Q_ONE, 0 => [-3, 1]})
ideal = PolynomialIdeal.new(order, 4, inputs)
if ideal.block_sizes != [2, 2] || ideal.elimination_order != [2, 1, 4, 3]
  raise "expected two independent permuted bases"
target = {ctx.intern_mono([2, 6]) => Q_ONE, ctx.intern_mono([4, 6]) => Q_ONE, 0 => [-27, 1]}
result = ideal.divide(target)
sum = {}
result[1].each_with_index -> (factor, i)
  poly_add_scaled!(sum, poly_mul(factor, inputs[i], ctx), Q_ONE)
if !result[0].empty?() || !poly_eq?(sum, target)
  raise "basis labels no longer express the original identity"
if ideal.divide(poly_add(target, x))[0].empty?()
  raise "lost a nonzero remainder"

# A free variable, incompatible samples and a non-monogenic algebra
# are three different reasons why generator search can fail.
free = ExtensionWitness.new(order, TY_RAT_SINGLETON, 2, [x2])
if !free.primitive([x, y], []).empty?() || free.primitive_status != :dimension_limit
  raise "unbounded quotient should stop at the dimension limit"
tangent = ExtensionWitness.new(order, TY_RAT_SINGLETON, 2, [x2, y2])
if !tangent.primitive([x, y], []).empty?() || tangent.primitive_status != :rank_exhausted
  raise "two independent tangent directions cannot have a power basis"
origin = [Q_ZERO, Q_ZERO]
samples = [[origin, Q_ONE], [origin, Q_ZERO]]
if !tangent.primitive([x, y], samples).empty?() || tangent.primitive_status != :incompatible_samples
  raise "contradictory samples passed restriction"

# H(0,0) = H(1,0) = H(0,1) = 0 leaves only multiples of xy among
# the standard representatives. A correction in the ideal restores
# all residue classes since the points lie outside the variety.
roots = [poly_add(x2, {0 => [-2, 1]}), poly_add(y2, {0 => [-3, 1]})]
field = ExtensionWitness.new(order, TY_RAT_SINGLETON, 2, roots)
samples = [[origin, Q_ZERO], [[Q_ONE, Q_ZERO], Q_ZERO], [[Q_ZERO, Q_ONE], Q_ZERO]]
if field.primitive([x, y], samples).empty?() || field.primitive_status != :found
  raise "sample interpolation missed a primitive residue class"
<< "Ideal ordering and primitive search passed"
