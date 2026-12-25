use ../lib/satori

# Read the same raw polynomials as the benchmark but inspect internal
# witnesses and failure paths that are absent from the printed script.
-> split_representation(name)
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  src = File.read("bits/tungsten-satori/benchmarks/discovery/tensor_"+name+".sat")
  cmd = parse_program(src)[0]
  s.exec(cmd)
  body = s.k.defs[cmd.name].concl.b
  ty = body.ty
  axes = []
  while body.tag == :lam
    pair = dest_lam_fresh(body,axes)
    axes.push(pair[0])
    body = pair[1]
  g = ActionGrammar.new(axes.size,RingCtx.new(ty.name))
  axes.each -> (x) g.ctx.atom(x)
  poly = ring_norm(body,ty.name,g.ctx)
  search = RepresentationBasis.new(g,poly).discover()
  if search == nil
    raise "no split representation for "+name
  if search.chart != nil
    inverse = RationalBasis.new(search.chart.columns).solve()
    axes.size.times -> (i)
      if poly_key(inverse.coordinates(search.chart.columns[i])) != poly_key({i => Q_ONE})
        raise "failed coordinate round trip"
  [search,g.ctx]

if RationalBasis.new([{0 => Q_ONE},{0 => [2,1]}]).solve() != nil
  raise "a singular change of basis was accepted"
[["dense","spectrum"],["diagonal","isotropic"],["hidden","upper1"],["swap","rational"]].each -> (entry)
  frame = split_representation(entry[0])[0]
  if frame.chart == nil || frame.route != entry[1]
    raise "wrong change of basis"

data = split_representation("adjoint")
frame = data[0]
lie = GradedLieAlgebra.new(frame.mod,frame.system,data[1]).build()
if lie == nil || lie.fit.mode != :vector || lie.n != 8 || lie.checks != 56
  raise "missing intrinsic Lie bracket"
square = lie.square
if square.rank != 64 || square.parts.map(-> (p) p.size).sort != [1,8,8,10,10,27]
  raise "incomplete tensor square"
[:vector,:adjoint].each -> (target)
  channels = square.channels[target]
  if channels.size != 2 || channels[0].part.weight != channels[1].part.weight ||
      channels[0].part.sign != -1 || channels[1].part.sign != 1
    raise "lost a repeated highest weight"
  channels.each_with_index -> (channel,i)
    channels.each_with_index -> (other,j)
      image = square.apply(channel.values,other.part.seed)
      if i == j ? image.size != 1 : !image.empty?()
        raise "projections are not independent"

# Two independent symmetric vectors plus an alternating one, supplied
# in a mixed basis. Splitting by exchange must preserve full rank.
rays = square.split_seeds([{1 => Q_ONE},{8 => Q_ONE},{0 => Q_ONE}])
if rays.map(-> (p) square.exchange_sign(p)).sort != [-1,1,1]
  raise "lost a same-parity copy"
# Corrupt only the second projection, preserving exchange parity.
square.channels[:vector][1].values[0][0] = [123,1]
rejected = false
begin
  square.verify()
rescue err
  rejected = err.to_s.starts_with?("form: nonequivariant")
if !rejected
  raise "unchecked repeated projection"

data = split_representation("sextic")
frame = data[0]
lie = GradedLieAlgebra.new(frame.mod,frame.system,data[1]).build()
if lie == nil || lie.fit.mode != :mixed || lie.fit.factor != [7,30] || lie.chart == nil ||
    lie.checks != 120 || GradedRoots.new(lie).discover().kind != "B2" ||
    !lie.search.tried.include?("1/vector") || !lie.search.tried.include?("1/none")
  raise "mixed Jacobi fit failed"
# Cross-check the simultaneous quadratic solver against the linear
# multiplicity-one specialization, including the adjoint component.
pencil = ProjectionPencil.new(lie.square.channels[:vector],lie.square.channels[:adjoint])
job = pencil.discover(lie.search,7)
if job == nil || job.adjoints[0][1] != [7,30] || job.vectors[0][1] != Q_ONE || lie.checks != 120
  raise "mixed quadratic system disagrees with linear fast path"

data = split_representation("twisted")
frame = data[0]
lie = GradedLieAlgebra.new(frame.mod,frame.system,data[1]).build()
if lie == nil || lie.n != 8 || lie.checks != 56 || lie.chart == nil ||
    GradedRoots.new(lie).discover().kind != "A2" || lie.square.rank != 64 ||
    lie.square.channels[:vector].size != 8 || lie.square.channels[:adjoint].size != 4 ||
    lie.fit.vectors.map(-> (p) p[1]) != [Q_ONE,[82,27],[-17,54],[3,1]]
  raise "failed to combine the four alternating maps of 3 + 5"
# None of the recovered maps alone gives the split algebra.
lie.fit.vectors.each -> (pair)
  job = VectorConstruction.new(pair[0],nil)
  if job.fit(lie.search,8) != nil && lie.realize(job)
    raise "a single channel passed as the entire bracket"

# Two commuting actions on a three-dimensional block. Each has a
# repeated eigenvalue, and so does their sum. A + 2B separates them.
table = []
8.times -> (_) table.push(Array.new(8,nil))
table[0][1] = {1 => Q_ONE}
table[0][2] = {2 => Q_ONE}
table[3][1] = {1 => Q_ONE}
table[3][2] = {1 => Q_NEG_ONE}
table[3][4] = {4 => Q_ONE}
basis = BracketFrame.new(table,frame.system,0).split([1,2,4])
if basis == nil || basis.size != 3 || basis[2][0] != Q_ONE || basis[2][1] != Q_ONE
  raise "failed to split a joint weight of multiplicity three"

# Clear denominators before isolating rational roots. Repeated roots
# must have enough independent eigenvectors. Reject nonsplit spectra.
m = [{0 => [-7,5],1 => [2,1]},{1 => [11,3]},{2 => [11,3]}]
if RationalSpectrum.new(m).values() != [[-7,5],[11,3]] || RationalSpectrum.new(m).basis().size != 3
  raise "wrong rational spectrum"
m[1][2] = Q_ONE
if RationalSpectrum.new(m).basis() != nil || RationalSpectrum.new([{1 => [2,1]},{0 => Q_ONE}]).basis() != nil
  raise "non-diagonalizable or irrational block accepted"
# The pure-adjoint specialization recovers the orthogonal extension
# without using the scalar projection as a normalization.
data = split_representation("quad")
frame = data[0]
lie = GradedLieAlgebra.new(frame.mod,frame.system,data[1])
if !lie.projections()
  raise "missing orthogonal projections"
job = ProjectionPencil.new([],lie.square.channels[:adjoint]).discover(ConstructionSearch.new(lie,6,nil),6)
if job == nil || job.mode != :adjoint || lie.checks != 1330 || GradedRoots.new(lie).discover().kind != "B3"
  raise "pure adjoint fit failed"
<< "Repeated summands, rational bases, combined and mixed brackets passed"
