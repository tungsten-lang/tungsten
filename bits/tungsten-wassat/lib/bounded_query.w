# A private, proof-free refutation query. Use the plain clausal solver
# with its inprocessing disabled. The caller owns the entire arena.
use circuit_cones

-> wassat_bounded_refutation(owner, n, clauses, deadline, cap)
  return false if n == 0 || clauses.empty? || clock_ms() >= deadline
  solver = Wassat.new(n,clauses,WASSAT_PROOF_DRAT,0,false,owner)
  wassat_query_keep(owner,solver,0)
  solver.disable_walk
  solver.disable_inprocess
  conflicts = 0
  while conflicts < cap && clock_ms() < deadline
    result = solver.solve_budget((cap-conflicts).min(10000))
    if result["status"] != 0 || result["conflicts"] <= conflicts
      return result["status"] == -1
    conflicts = result["conflicts"]
  false
