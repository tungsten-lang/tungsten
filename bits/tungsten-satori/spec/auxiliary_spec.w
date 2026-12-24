use ../lib/satori

# The observable is supplied only in this spec. A second invariant
# separates the signed models with the same first invariant.
-> auxiliary_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s.run_source("structure Twin :=\n  (a : ℤ)\n  (b : ℤ)\n" +
    "-> energy (P : Twin) : ℤ := P.a^2+P.b^2\n" +
    "@\[simp] + twin_energy (a b : ℤ) : energy (Twin.mk a b) = a^2+b^2\n" +
    "  unfold energy\n  simp\n")
  if s.failures != 0
    raise "auxiliary library failed"
  s

s = auxiliary_session()
replay = auxiliary_session()
search = ProofDiscovery.new(s)
root = "bits/tungsten-satori/benchmarks/discovery/"
problem = {}
["physics", "transport"].each -> (file)
  File.read(root + file + ".sat").split("\n\n").each -> (p)
    if p.starts_with?("+ ")
      problem[p.split(" ")[1]] = p.strip
problem["twin"] = "+ twin (x y : ℤ) : ∃ p : Twin, energy p = 2*x^2+2*y^2 ∧ p.a=x+y ∧ p.b=x-y"

expected = {
  "twin" => "use Twin.mk (x + y) (x - y)",
  "problem.soft_4" => "use fun a b c => a + b",
  "problem.exchange_factors" => "use fun a b x r => x",
  "problem.exchange_coefficient" => "use fun x y z w =>",
  "problem.action_coordinates" => "encode (act u (decode u1))"
}
expected.each -> (name, text)
  proof = search.complete(problem[name])
  if !proof.include?(text) || proof.include?("  auto")
    raise "unexpected invention: " + proof
  replay.run_source(proof)
  th = replay.theorems[name]
  if th == nil || !th.hyps.empty?() || auto_registration_error(th.tags) != nil
    raise "unverified object: " + name

# All four monomials are present, but the fourth coefficient cannot
# be reconstructed from the first three. A trial must still be checked.
File.read(root + "controls.sat").split("\n\n").each -> (p)
  if ["reject.coupled_weights", "reject.missing_inverse", "reject.tail_dependent"].include?(p.split(" ")[1])
    failure = ""
    begin
      search.complete(p)
    rescue err
      failure = err.to_s
    if failure != "open goals: " + p.split(" ")[1]
      raise "bad control: " + p
<< "Auxiliary invention, transport and factorization passed"
