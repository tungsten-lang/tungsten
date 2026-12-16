# Required facts are pigeons, time steps are holes. Use the frame
# clauses in discovery order so that disabling all producers of a
# prerequisite rules out a previously proved necessary event.
use transition_capacity
use projected_drat

-> wassat_transition_drat(formula,writer,deadline)
  work = i64[522]
  return false unless wassat_transition_refute(formula,work,deadline)
  steps = work[3]; stride = work[2]
  return false if steps > 48
  lits = formula["flat_lits"]; offs = formula["flat_offs"]; lens = formula["flat_lens"]
  last = formula["nvars"]; matrix = []; i = 0
  while i <= steps
    return false if clock_ms() >= deadline
    ci = work[10+i]; row = []; t = 0
    while t < steps
      start = offs[ci]; j = 1; terms = []
      last += 1; z = last
      while j < lens[ci]-1
        x = lits[start+j]+t*stride
        writer.clause(z,-x); terms.push(x); j += 1
      writer.row(terms,-z)
      # The binary implication graph already checked that any one
      # producer excludes every producer of another fact at this step.
      matrix.each -> (prior)
        y = prior[t]
        terms.each -> (x) writer.clause(-x,-y)
        writer.clause(-z,-y)
      row.push(z); t += 1
    writer.row(row)
    matrix.push(row); i += 1
  writer.pigeonhole(matrix,[],last)
  true
