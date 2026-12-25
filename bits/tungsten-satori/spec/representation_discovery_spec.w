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
[["dense","spectrum"],["diagonal","isotropic"],["hidden","upper1"]].each -> (entry)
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
<< "Repeated summands, adapted frames, intrinsic and mixed brackets passed"
