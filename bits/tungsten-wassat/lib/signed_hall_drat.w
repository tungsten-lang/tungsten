# Lift a checked capacity witness to the original signed literals. Each
# cell of a deficient submatrix may contain zero or more choices. The
# resource proof introduces their disjunction and proves the exclusions.
use signed_hall
use capacity_certificate
use compact_domains
use resource_drat
use hall_drat

+ WassatResourceDRAT
  -> signed_deficit(witness)
    caps = witness["caps"]; rows = witness["rows"]
    @width = caps.size
    return false if @width < 1 || @width > 124 || rows.size <= @width
    index = {}; j = 0
    caps.each -> (cap)
      cap.each -> (code) index[code] = j
      j += 1
    groups = []; i = 0
    while i <= @width
      cells = []; j = 0
      while j < @width
        cells.push([]); j += 1
      row = []
      rows[i].each -> (code)
        x = wassat_hall_literal(code)
        row.push(x)
        cells[index[code]].push(x)
      @out.row(row)
      groups.push(cells); i += 1
    finish(groups)

-> wassat_hall_drat(formula, writer, deadline)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return false if nv < 2 || nc < 1 || nc > 1000000 || clock_ms() >= deadline
  witness = {"rows": [], "choices": []}
  if wassat_coloring_clique_unsat(formula, witness) < 2
    signed = nil
    if nv <= 128*WASSAT_BLOCK_MAX_SIZE && nc <= WASSAT_BLOCK_MAX_CLAUSES
      shape = wassat_shape_counts_new(formula["flat_lens"],nc)
      signed = wassat_signed_domain_solve(formula,shape[1],true)
    if signed == nil
      return false if wassat_signed_hall(formula,false,deadline,witness) == nil
      return WassatResourceDRAT.new(formula,writer,deadline).signed_deficit(witness)
    witness = signed["witness"]
  return false if wassat_clique_capacity_pairs(formula,witness) == nil
  width = witness["rows"].size-1; xs = witness["choices"]
  matrix = []; i = 0
  while i <= width
    row = []; j = 0
    while j < width
      row.push(xs[i*width+j]); j += 1
    matrix.push(row); i += 1
  writer.clause(nv+1)
  WassatHallDRAT.new(writer,nv+1,nv+1,deadline).prove(matrix)
