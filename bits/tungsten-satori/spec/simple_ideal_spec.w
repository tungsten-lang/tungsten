use ../lib/satori

# [e,f] = h, [h,e] = 2e, [h,f] = -2f. The rank-one square
# detects f, while the two orbits must also recover h and e.
sl2 = [[nil,{2 => Q_ONE},{0 => [-2,1]}],
       [{2 => [-1,1]},nil,{1 => [2,1]}],
       [{0 => [2,1]},{1 => [-2,1]},nil]]
proof = SimpleOrbit.new(sl2).discover()
if proof == nil || proof.seed != 0 || proof.image != {1 => [-2,1]} ||
    proof.span.samples.size != 3 || proof.dual.samples.size != 3
  raise "missing sl2 simplicity certificate"
# A central summand leaves the same rank-one square and a proper orbit.
central = sl2.map(-> (row) row + [nil])
central.push(Array.new(4))
larger = SimpleOrbit.new(central)
if larger.square(0) != proof.image || larger.discover() != nil
  raise "accepted a direct sum with a central ideal"
# The seed can generate the full algebra while the dual orbit misses
# an abelian ideal. Use sl2 acting on its standard two-dimensional module.
extension = sl2.map(-> (row) row + [nil,nil])
extension.push(Array.new(5))
extension.push(Array.new(5))
[[0,4,3,1],[1,3,4,1],[2,3,3,1],[2,4,4,-1]].each -> (edge)
  extension[edge[0]][edge[1]] = {edge[2] => [edge[3],1]}
  extension[edge[1]][edge[0]] = {edge[2] => [-edge[3],1]}
semi = SimpleOrbit.new(extension)
if semi.discover() != nil || semi.span.samples.size != 5 || semi.dual.samples.size != 3
  raise "the dual test must reject a semidirect product"
<< "Checked sl2, a central summand and a noncentral abelian ideal"

session = Session.new(".")
session.quiet = true
session.no_cache = true
session.k.audit = true
session.run_import("core")
["predicate_inference", "projected_identities"].each -> (file)
  cases = File.read("bits/tungsten-satori/benchmarks/discovery/[file].sat").strip.split("\n\n")
  checked = 0
  cases.each -> (stmt)
    if !stmt.starts_with?("+ problem.")
      next
    session.run_source(stmt+"\n  auto")
    name = stmt.split(" ")[1]
    th = session.theorems[name]
    if th == nil || !th.hyps.empty?() || auto_registration_error(th.tags) != nil
      raise "failed to infer "+name
    checked += 1
  if session.failures != 0 || checked != 8
    raise "incomplete inference suite: "+file
  << "Checked eight statements in [file]"
