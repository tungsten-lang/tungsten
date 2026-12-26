use ../lib/satori

# Use independent sessions so the upper and lower certificates have to
# replay together without definitions left behind by earlier requests.
-> copy_session()
  session = Session.new(".")
  session.quiet = true
  session.no_cache = true
  session.k.audit = true
  session.run_import("core")
  session

dir = "bits/tungsten-satori/benchmarks/discovery/"
disc = File.read(dir+"tensor_cubic.sat")
upper = copy_session()
output = InvariantDiscovery.new(upper,false,:minimum).complete(disc)
if upper.failures != 0 || upper.theorems["discGrade.minimum"] == nil ||
    upper.theorems["discGrade.module14"] == nil || !output.include?("minimum copies 2")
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
grammar = ActionGrammar.new(4,RingCtx.new("rat"))
axes = []
while body.tag == :lam
  opened = dest_lam_fresh(body,axes)
  axes.push(opened[0])
  body = opened[1]
axes.each -> (v) grammar.ctx.atom(v)
frame = RepresentationBasis.new(grammar,ring_norm(body,"rat",grammar.ctx)).discover()
model = GradedLieAlgebra.new(frame.mod,frame.system,grammar.ctx)
if !model.projections()
  raise "missing pairing"
search = ConstructionSearch.new(model,4,model.omega)
if search.excluded?(2) || !search.excluded?(3) || !search.excluded?(4)
  raise "incorrect projected Jacobi pruning"
<< "Minimal G2 copy count, projected Jacobi and two-copy control passed"
