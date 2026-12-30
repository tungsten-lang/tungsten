# Exact sparse rational linear constraint elimination shared by the
# checker's equational closure prover and the discovery search passes.

# Keep each pivot's exact expression in the input equations so the
# converse (span) proof can use them as a linear combination.
+ SparseConstraints
  ro :pivots, :samples

  -> new()
    init_constraints()

  -> init_constraints()
    @pivots = {}
    @samples = []

  -> eliminate(row, sample)
    proof = {}
    # Reduced pivot rows contain only their own pivot and free entries.
    # A sparse equation need only visit the pivots it already mentions.
    row.keys.each -> (id)
      pair = @pivots[id]
      if pair != nil
        scalar = q_neg(row[id])
        poly_add_scaled!(row, pair[0], scalar)
        poly_add_scaled!(proof, pair[1], scalar)
    if row.empty?()
      return
    proof[@samples.size] = Q_ONE
    @samples.push(sample)
    id = row.keys.sort[0]
    scale = q_div(Q_ONE, row[id])
    row = poly_scale(row, scale)
    proof = poly_scale(proof, scale)
    @pivots.each -> (_, pair)
      if pair[0][id] != nil
        scalar = q_neg(pair[0][id])
        poly_add_scaled!(pair[0], row, scalar)
        poly_add_scaled!(pair[1], proof, scalar)
    @pivots[id] = [row, proof]

  # Recover a unique linear relation, normalizing the last column to -1.
  -> relation(columns)
    rows = {}
    columns.each_with_index -> (column, k)
      column.each -> (id, q)
        if rows[id] == nil
          rows[id] = {}
        rows[id][k] = q
    rows.each -> (id, row) eliminate(row, id)
    last = columns.size-1
    if @pivots[last] != nil || @pivots.size != last
      raise "form: no unique relation"
    out = []
    last.times -> (k) out.push(@pivots[k][0][last] || Q_ZERO)
    out

# Exact homogeneous constraints shared by equational closure, symmetry,
# bracket and grading search. Each free column gives one sparse basis
# vector of the kernel.
+ LinearConstraints < SparseConstraints
  -> new()
    init_constraints()

  -> kernel(width)
    basis = []
    width.times -> (j)
      if @pivots[j] == nil
        v = {j => Q_ONE}
        @pivots.each -> (i,pair)
          q = pair[0][j]
          if q != nil
            v[i] = q_neg(q)
        basis.push(v)
    basis

  # A one-dimensional kernel has a canonical integral generator up to sign.
  -> primitive(width)
    if @pivots.size+1 != width
      return nil
    ray = kernel(width)[0]
    den = 1
    ray.each -> (_,q) den = zmul(den / int_gcd(den,q[1]),q[1])
    out = Array.new(width,0)
    ray.each -> (i,q) out[i] = zmul(q[0],den / q[1])
    out
