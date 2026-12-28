# Lift a checked capacity witness to the original signed literals. Each
# cell of a deficient submatrix may contain zero or more choices. The
# resource proof introduces their disjunction and proves the exclusions.
use signed_hall
use binary_pigeonhole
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

# Introduce an indicator for each code in the union of the selected
# domains. Splitting on the original bits proves each row is covered.
# Fixing two indicators in one column violates an original exclusion
# or a forbidden code, even when the two domains differ.
-> wassat_binary_hall_drat(witness, writer, nv, deadline)
  codes = witness["codes"]; matrix = []; last = nv
  witness["blocks"].each -> (bits)
    return false if clock_ms() >= deadline
    row = []
    codes.each -> (code)
      last += 1
      clause = [last]; j = 0
      while j < bits.size
        lit = (code & (1 << j)) == 0 ? 0-bits[j] : bits[j]
        writer.clause(0-last,lit)
        clause.push(0-lit)
        j += 1
      writer.row(clause)
      matrix.each -> (prior) writer.clause(0-last,0-prior[row.size])
      row.push(last)
    writer.exclude_all(bits,0,row)
    matrix.push(row)
  # A block with every code forbidden already gave the empty clause.
  return true if codes.size == 0
  writer.clause(last+1)
  WassatHallDRAT.new(writer,last+1,last+1,deadline).prove(matrix)

-> wassat_hall_drat(formula, writer, deadline)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return false if nv < 2 || nc < 1 || nc > 1000000 || clock_ms() >= deadline
  groups = wassat_triple_groups(formula)
  if groups != nil
    writer.clause(nv+1)
    return WassatHallDRAT.new(writer,nv+1,nv+1,deadline).triple_deficit(groups)
  direct = wassat_direct_hall(formula,deadline)
  return WassatResourceDRAT.new(formula,writer,deadline).signed_deficit(direct) if direct != nil
  binary = {"blocks": [], "codes": []}
  if wassat_bphp_unsat?(formula,binary)
    return wassat_binary_hall_drat(binary,writer,nv,deadline)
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

+ WassatHallDRAT
  # Split each true literal into first or second use of its component.
  # If two second uses were simultaneously true, their excluded triples
  # force all earlier literals false, contradicting the first prefix.
  -> triple_deficit(groups)
    width = 2*groups.size
    hits = []
    (width+1).times -> (i)
      row = []
      width.times -> (j) row.push(@zero)
      hits.push(row)
    col = 0
    groups.each -> (group)
      prior = @zero
      firsts = []
      seconds = []
      group.each -> (x)
        if x.abs <= width+1
          first = 0-either(0-x,prior)
          second = 0-either(0-x,0-prior)
          # The counter merges disjunctions. Give it explicit pair
          # exclusions so propagation can eliminate every disjunct.
          firsts.each -> (y) @out.clause(0-y,0-first)
          seconds.each -> (y) @out.clause(0-y,0-second)
          firsts.push(first)
          seconds.push(second)
          row = hits[x.abs-1]
          row[col] = either(row[col],first)
          row[col+1] = either(row[col+1],second)
          @out.clause(0-x,first,second)
        prior = either(prior,x)
      i = 0
      while i <= width
        j = 0
        while j < i
          k = col
          while k <= col+1
            x = hits[i][k]
            y = hits[j][k]
            @out.clause(0-x,0-y) if x != @zero && y != @zero
            k += 1
          j += 1
        i += 1
      col += 2
    hits.each -> (row)
      active = []
      row.each -> (x) active.push(x) unless x == @zero
      @out.row(active)
    prove(hits)
