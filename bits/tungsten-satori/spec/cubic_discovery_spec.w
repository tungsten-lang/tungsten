use ../lib/satori

# Recover both the quadratic and cubic from a scaled split product.
# The 729-column Albert stabilizers run in the release benchmark.
table = FormProduct.new([Q_ONE, [2,1], [-4,1], [-8,1]])
if !table.solve()
  raise "missing quaternion product"
j = HermitianJordan.new(SplitBasis.new(table).build())
g = ActionGrammar.new(4, RingCtx.new("rat"))
c = CubicInvariants.new(j,g).discover()
x = g.vars(j.n)
if !poly_eq?(c.trace,poly_add(poly_add(x[0],x[1]),x[2])) || c.second.size != 9 || c.det.size != 15
  raise "wrong characteristic coefficients"
if c.det[g.ctx.intern_mono([1,1,2,1,3,1])] != Q_ONE || c.tensor.terms(0,1)[2] != Q_ONE
  raise "wrong determinant normalization"
space = DerivationSpace.new(c.tensor,g.ctx,true).solve()
system = DerivationRoots.new(j,g.ctx,space).discover()
if space.free.size != 35 || space.pivots.size != 190 || system.kind != "A5" || system.roots.size != 30
  raise "wrong quaternion stabilizer"

# Polarizing x³ + x²y counts three distinct positions even when
# variables repeat. A tensor with repeated indices must retain them.
polar = CubicPolar.new(2,g.ctx,{g.ctx.intern_mono([1,3]) => Q_ONE,g.ctx.intern_mono([1,2,2,1]) => Q_ONE})
if polar.terms(0,0)[0] != [6,1] || polar.terms(0,0)[1] != [2,1] || polar.terms(1,0)[0] != [2,1]
  raise "wrong tensor multiplicity"
if FreudenthalQuartic.new().discover() != [[-2,1],[4,1],[-2,1],[-8,1],[-8,1],[8,1]]
  raise "wrong symplectic normalization"

# Refuse both an underdetermined fit and an inconsistent one.
[[x[0],x[0],x[0]], [x[0],x[1]]].each -> (columns)
  rejected = false
  begin
    SparseConstraints.new().relation(columns)
  rescue err
    rejected = err.to_s == "form: no unique relation"
  if !rejected
    raise "nonunique relation"
<< "Characteristic elimination, polarized tensor, A5 and Freudenthal quartic passed"
