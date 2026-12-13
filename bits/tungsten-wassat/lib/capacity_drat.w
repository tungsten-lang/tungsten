# A capacity clique already supplies the mandatory rows. Derive the missing
# same-column exclusions before invoking the shared pigeonhole proof.
use capacity_clique
use pigeonhole_drat

# The tail has O(width^4) clauses and is built in memory.
WASSAT_CAPACITY_DRAT_MAX_WIDTH = 48

-> wassat_capacity_drat(formula)
  return nil if env("WASSAT_CAPACITY_CLIQUE") == "0"
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return nil if nv < 4 || nv > WASSAT_CAPACITY_MAX_VARS || nc < 1 || nc > WASSAT_CAPACITY_MAX_CLAUSES
  width = wassat_capacity_prefix(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], nc, 1)
  return nil if width == 0 || width > WASSAT_CAPACITY_DRAT_MAX_WIDTH
  wassat_capacity_certificate(formula, width)

-> wassat_capacity_certificate(formula, width)
  nv = formula["nvars"]
  witness = i32[width + 1]
  plan = { "meta": i64[24], "witness": witness, "width": width, "scratch": 0 }
  domains = i32[WASSAT_CAPACITY_MAX_BLOCKS * width]
  rooms = i32[2 * (nv + 1)]
  return nil unless wassat_capacity_find(formula, plan, i64[4], domains, rooms) == -1
  out = StringBuffer()
  rows = []
  i = 0
  while i <= width
    row = []
    col = 0
    while col < width
      x = domains[witness[i] * width + col]
      row.push(x)
      # Without a room link every exclusion for x is already an input
      # binary. Otherwise split on x's two rooms. Assuming x, y and r,
      # propagation rules out both rooms of y, directly or via their
      # unit-guarded resources. Resolving the two cases rules out x & y.
      if rooms[2 * x] != 0
        k = 0
        while k < i
          y = rows[k][col]
          side = 0
          while side < 2
            r = rooms[2 * x + side]
            out.append("[-x] [-y] [-r] 0\n") unless r == x || r == y
            side += 1
          out.append("[-x] [-y] 0\n")
          k += 1
      col += 1
    rows.push(row)
    i += 1
  wassat_drat_pigeonhole(out, rows, nv)
  out.to_s
