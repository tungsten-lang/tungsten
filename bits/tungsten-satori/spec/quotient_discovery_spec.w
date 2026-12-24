use ../lib/satori

# Exercise the same problem statements as the CLI without needing the
# analytic prelude. Replay in a separate audited kernel.
-> quotient_session()
  s = Session.new(".")
  s.quiet = true
  s.no_cache = true
  s.k.audit = true
  s.run_import("core")
  s

search = ProofDiscovery.new(quotient_session())
replay = quotient_session()
root = "bits/tungsten-satori/benchmarks/discovery/"
problems = {}
["systems", "quotients", "generators", "controls"].each -> (file)
  File.read(root + file + ".sat").split("\n\n").each -> (paragraph)
    if paragraph.starts_with?("+ ")
      problems[paragraph.split(" ")[1]] = paragraph.strip

expected = {
  "coupled_five" => "use fun x => x^3 + (-1)",
  "tower_thirty_two" => "use fun x => x^32 + (-2)",
  "sum_twelve" => "(x + y)^9",
  "primitive_product" => "use fun x y => x*y^3",
  "nonlinear_axis" => "use fun x y => y + x*y",
  "six_inverses" => "use fun x y z w v u => u,"
}
expected.each -> (name, fragment)
  key = "problem." + name
  proof = search.complete(problems[key])
  if !proof.include?(fragment) || proof.include?("  auto")
    raise "missing quotient certificate for " + key
  replay.run_source(proof)
  th = replay.theorems[key]
  if th == nil || !th.hyps.empty?() || auto_registration_error(th.tags) != nil
    raise "quotient proof did not replay: " + key
  if name == "six_inverses" && (proof.split("fun ").size != 44 || th.tags != ["oracle:ring"])
    raise "expected a generator, six inverses and 36 multipliers checked by ring"

["two_tangents", "contradictory_samples", "lost_sign"].each -> (name)
  key = "reject." + name
  failure = ""
  begin
    search.complete(problems[key])
  rescue err
    failure = err.to_s
  if failure != "open goals: " + key
    raise "unexpected result for " + key + " " + failure
<< "Quotient discovery and replay passed"
