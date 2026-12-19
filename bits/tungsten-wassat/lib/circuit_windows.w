# Prove a candidate signal equality on a bounded part of a pair of
# AND-inverter cones. Only include definitions reached in breadth-first
# order. Unexpanded wires are independent inputs, so proving equality
# here also proves it when their definitions are restored.
use circuit_cones

WASSAT_WINDOW_OUTPUT_CAP = 20000

# Queue entries are original variable numbers. Their one-based positions
# are the local SAT variables. Each visited AND can enqueue two inputs.
-> wassat_window_collect(node, args, ids, queue, a, b, cap) (i64[] i64[] i64[] i64[] i64 i64 i64) i64
  queue[0] = a
  queue[1] = b
  ids[a] = 1
  ids[b] = 2
  size = 2 ## i64
  i = 0 ## i64
  while i < size && i < cap
    x = queue[i] ## i64
    i += 1
    if node[3*x] == 1 && node[3*x+2] == 2
      p = node[3*x+1] ## i64
      j = 0 ## i64
      while j < 2
        v = wassat_cone_abs(args[p+j]) ## i64
        if ids[v] == 0
          queue[size] = v
          size += 1
          ids[v] = size
        j += 1
  size

# A counterexample in the window need not extend to the original
# circuit. Only two completed UNSAT queries authorize a substitution.
-> wassat_window_query(node, args, ids, queue, v, rhs, cap, budget, proof = nil, deadline = 0)
  return v == rhs if v == rhs.abs
  n = wassat_window_collect(node,args,ids,queue,v,rhs.abs,cap)
  owner = wassat_query_storage()
  closed = false
  begin
    clauses = wassat_query_box(owner)
    i = 0
    while i < n && i < cap
      x = queue[i]
      i += 1
      if node[3*x] == 1 && node[3*x+2] == 2
        p = node[3*x+1]
        u = args[p]
        w = args[p+1]
        a = u > 0 ? ids[u] : -ids[-u]
        b = w > 0 ? ids[w] : -ids[-w]
        wassat_cone_owned_clause(clauses,[-i,a],owner)
        wassat_cone_owned_clause(clauses,[-i,b],owner)
        wassat_cone_owned_clause(clauses,[i,-a,-b],owner)
    solver = Wassat.new(n,clauses,WASSAT_PROOF_DRAT,0,false,owner)
    wassat_query_keep(owner,solver,0)
    solver.disable_walk
    solver.disable_inprocess
    other = rhs > 0 ? 2 : -2
    result = solver.solve_assuming_budget([1,-other],budget)
    if result["status"] == -1
      reverse = solver.solve_assuming_budget([-1,other],budget)
      closed = reverse["status"] == -1
      if closed && proof != nil
        # The second result contains the complete proof, including the
        # learned clauses used across the two opposite assumptions.
        lines = wassat_cone_lift_drat_owned(reverse["drat"],queue,deadline,nil,owner,proof,n)
        return false if lines == nil
        proof.clause(0-v,rhs)
        proof.clause(v,0-rhs)
  ensure
    i = 0
    while i < n
      ids[queue[i]] = 0
      i += 1
    z = wassat_query_destroy(owner)
  closed
