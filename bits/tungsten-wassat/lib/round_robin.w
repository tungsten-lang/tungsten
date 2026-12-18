# In a double round robin, every ordered pair of teams plays once.
# An interval of 2*(teams-1) consecutive variables gives the possible
# dates of one such fixture. The shape only suggests a SAT proposal.
use robin_calendar

# Rotate all but one team. In round r, r faces the fixed team, and
# the remaining teams pair off at equal distances either side of r.
# Alternating venues by distance limits repeated home or away games
# to two teams every other round. Reverse both dates and venues for
# the return leg, keeping the transition between halves break-free.
-> wassat_robin_fixtures(teams, values) (i64 i8[])
  ring = teams-1 ## i64
  r = 0 ## i64
  while r < ring
    d = 0 ## i64
    while d < teams / 2
      a = (r+d)%ring ## i64
      b = d == 0 ? ring : (r+ring-d)%ring ## i64
      if (d == 0 ? r : d)%2 != 0
        t = a ## i64
        a = b
        b = t
      values[wassat_robin_match(a,b,r,teams)] = 1
      values[wassat_robin_match(b,a,2*ring-1-r,teams)] = 1
      d += 1
    r += 1

# Require a positive date row for each directed fixture, in either
# order. The residual solver checks the actual constraints and costs.
-> wassat_robin_dates(lits, offs, lens, nc, teams) (i64[] i64[] i64[] i64 i64) bool
  count = teams*(teams-1) ## i64
  width = 2*(teams-1) ## i64
  seen = i8[count]
  found = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == width
      at = offs[ci] ## i64
      first = lits[at] ## i64
      if first > 0 && first <= count*width
        slot = (first-1) / width ## i64
        if seen[slot] == 0
          step = (first-1)%width == 0 ? 1 : -1 ## i64
          base = slot*width+(step == 1 ? 1 : width) ## i64
          j = 0 ## i64
          while j < width && lits[at+j] == base+j*step
            j += 1
          if j == width
            seen[slot] = 1
            found += 1
    ci += 1
  found == count

-> wassat_robin_model(f, deadline)
  nc = f["flat_ncl"]
  return nil if nc < 1 || nc > 2000000 || f["flat_lits_bits"] == 32 || clock_ms() >= deadline
  width = f["flat_lens"][0]
  teams = width / 2+1
  return nil if width%2 != 0 || teams < 4 || teams > 64 || teams%2 != 0
  size = teams*(teams-1)*width
  nv = f["nvars"]
  return nil if size > nv || nv > 2000000
  return nil unless wassat_robin_dates(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc,teams)
  values = i8[nv+1]
  i = 1
  while i <= size
    values[i] = -1
    i += 1
  wassat_robin_fixtures(teams,values)
  result = wassat_residual_model(f,values,deadline)
  return result if result != nil || teams < 8 || teams > 32 || clock_ms() >= deadline
  WassatCalendar.new(teams).search(f,deadline)
