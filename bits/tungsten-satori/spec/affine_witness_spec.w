use ../lib/satori

dir = "bits/tungsten-satori/benchmarks/discovery/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.run_import("core")
src = File.read(dir+"affine_witnesses.sat")
proof = ProofDiscovery.new(s).complete(src)
if proof.split("  use ").size != 11 || !proof.include?("use -2, -1") ||
    !proof.include?("use 1/4, 3/4, 3/4, 1/4")
  raise "expected explicit joint witnesses: " + proof
s.run_source(proof)
parse_program(src).each -> (cmd)
  th = s.theorems[cmd.name]
  if th == nil || !th.hyps.empty?() || !th.tags.empty?() || !th.concl.cl
    raise "unexpected witness dependencies: " + cmd.name
parse_program(File.read(dir+"affine_failures.sat")).each -> (cmd)
  s.elab.reset_counter
  s.elab.begin_decl_shapes
  prop = s.elab.elab_prop(cmd.ty, cmd.binders, true)[0]
  prover = Prover.new(s)
  if AffineWitness.new(prover).prove(prop,prop.b) != nil
    raise "accepted an invalid witness: " + cmd.name
<< "Simultaneous affine witnesses passed"
