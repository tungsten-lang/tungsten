use ../lib/satori

# Interpreted, these searches need the collector to stay under 2 GB.
GC.enable()

# Use independent sessions so the upper and lower certificates have to
# replay together without definitions left behind by earlier requests.
-> copy_session()
  session = Session.new(".")
  session.quiet = true
  session.no_cache = true
  session.k.audit = true
  session.run_import("core")
  session

-> copy_model(body)
  field = body.ty.name
  axes = []
  while body.tag == :lam
    opened = dest_lam_fresh(body,axes)
    axes.push(opened[0])
    body = opened[1]
  grammar = ActionGrammar.new(axes.size,RingCtx.new(field))
  axes.each -> (v) grammar.ctx.atom(v)
  frame = RepresentationBasis.new(grammar,ring_norm(body,field,grammar.ctx)).discover()
  GradedLieAlgebra.new(frame.mod,frame.system,grammar.ctx)

dir = "bits/tungsten-satori/benchmarks/discovery/"
disc = File.read(dir+"tensor_cubic.sat")
upper = copy_session()
output = InvariantDiscovery.new(upper,false,:minimum).complete(disc)
if upper.failures != 0 || upper.theorems["discGrade.minimum"] == nil ||
    upper.theorems["discGrade.module14"] == nil || upper.theorems["discStab.noAuxiliary"] == nil ||
    !output.include?("minimum copies 2")
  raise "missing lower bound or two-copy construction"

more = copy_session()
InvariantDiscovery.new(more,false,:parity,nil,3).complete(disc)
if more.failures != 0 || more.theorems["discStab.noParity3"] == nil
  raise "missing three-copy obstruction"

# The copy indices of the first and third inputs can coincide in
# dimension two. Dropping the resulting second moment would falsely
# exclude the very G2 bracket certified above.
control = copy_session()
cmd = parse_program(disc)[0]
control.exec(cmd)
body = control.k.defs[cmd.name].concl.b
if InvariantDiscovery.new(control,false,:parity,nil,2).infer(cmd.name,body) != nil
  raise "incorrectly excluded two copies"

# Check the pruning decision independently of proof emission. The
# extra free t column is essential in the two-copy system only.
model = copy_model(body)
if !model.projections()
  raise "missing pairing"
search = ConstructionSearch.new(model,4,model.omega)
if search.excluded?(2) || !search.excluded?(3) || !search.excluded?(4)
  raise "incorrect projected Jacobi pruning"
ordered = BilinearMapKernel.new(model.square,3,false,true)
if !ordered.full?() || ordered.pivots.size != 64
  raise "incomplete ordered equivariance system"

# The sextic has an actual vector output. The isolation proof needs
# the nested products even when the second moment can survive.
sextic = parse_program(File.read(dir+"tensor_sextic.sat"))[0]
control.exec(sextic)
mixed = InvariantDiscovery.new(control,false,:mixed,nil,2).infer(sextic.name,control.k.defs[sextic.name].concl.b)
if mixed == nil || !mixed.include?("catalecticantStab.noMixed2") || !mixed.include?("f 1 1*catalecticantStab.vector1")
  raise "missing vector composition terms"

# The three-copy ceiling is 15 + 3*6 + 3^2, even with a completely
# unrestricted auxiliary matrix algebra. The first strict gap is 43.
quad = parse_program(File.read(dir+"tensor_quad.sat"))[0]
control.exec(quad)
form = control.k.defs[quad.name].concl.b
capacity = InvariantDiscovery.new(control,false,:obstruction,nil,3,42)
if capacity.infer(quad.name,form) != nil
  raise "dimension equality cannot prove impossibility"
bound = InvariantDiscovery.new(control,false,:obstruction,nil,3,43).infer(quad.name,form)
if bound == nil || !bound.include?("4 ≤ r")
  raise "missed strict dimension gap"
[[36,3,"B4"],[45,4,"D5"]].each -> (example)
  lie = copy_model(form)
  if lie.build(4,nil,nil,example[0]) == nil || lie.fit.copies != example[1] || lie.roots.kind != example[2] ||
      lie.n != example[0] || lie.fit.basis.size != example[1]*(example[1]-1)/2
    raise "missing higher-copy bracket"
# An adjoint module admits a one-copy bracket on its own. Requiring
# simultaneous auxiliary and module outputs changes the minimum.
adj = parse_program(File.read(dir+"tensor_adjoint.sat"))[0]
control.exec(adj)
form = control.k.defs[adj.name].concl.b
ordinary = copy_model(form).build()
if ordinary == nil || ordinary.fit.copies != 1
  raise "lost the ordinary one-copy bracket"
cross = copy_model(form).build(3,[:cross])
if cross == nil || cross.fit.copies != 3 || cross.roots.kind != "A5" || cross.n != 35 ||
    cross.checks != 6545 || cross.fit.cross.channel.part.sign != 1 || cross.fit.basis.size != 3
  raise "missing three-copy mixed bracket"
if copy_model(form).build(2,[:cross]) != nil
  raise "ignored the copy limit"
plane = copy_model(form).build(2,[:plane])
if plane == nil || plane.n != 25 || plane.checks != 2300 || plane.roots != nil ||
    !plane.fit.mix[0].empty?() || plane.fit.mix[1].size != 1 || plane.fit.basis != [{1 => Q_ONE}]
  raise "missing singular mixed bracket"
if !BilinearMapKernel.new(plane.square,plane.m,:scalar).full?() ||
    BilinearMapKernel.new(model.square,model.m,:scalar).full?()
  raise "incorrect alternating scalar rank"
if copy_model(form).build(1,[:plane]) != nil || copy_model(form).build(2,[:plane],nil,35) != nil
  raise "unrestricted fit dropped a bound"
lines = []
MixedMinimum.new("Mixed","ℚ",lines).emit()
control.run_source(lines.join("\n"))
if control.failures != 0 || control.theorems["Mixed.noOne"] == nil || control.theorems["Mixed.noTwo"] == nil
  raise "missing mixed lower bounds"
<< "Minimal G2 and mixed A5, projection obstructions and higher-copy brackets passed"
