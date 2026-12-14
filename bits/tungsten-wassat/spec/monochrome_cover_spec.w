# spec: compiled -- exercises worker threads and the atomic ticket counter
use spec
use ../lib/wassat

-> cover_progressions(n, cap, deadline, incomplete = false)
  offs = i64[256]
  elems = i64[1024]
  forbid = i8[256]
  count = 0
  used = 0
  [3, 4].each -> (width)
    step = 1
    while step * (width - 1) < n
      start = 0
      while start + step * (width - 1) < n
        unless incomplete && start == 0 && step == 1 && width == 3
          offs[count] = used
          forbid[count] = width == 3 ? 1 : 0
          i = 0
          while i < width
            elems[used] = start + step * i
            used += 1
            i += 1
          count += 1
        start += 1
      step += 1
  offs[count] = used
  work = i64[18]
  work[2] = cap
  work[10] = deadline
  work[16] = 4
  assign = i8[n]
  result = wassat_mcover_run(assign, offs, elems, forbid, n, count, work)
  if result == 1
    i = 0
    while i < count
      hit = false
      j = offs[i]
      while j < offs[i + 1]
        hit = true if assign[elems[j]] == 1 - forbid[i]
        j += 1
      expect(hit).to eq(true)
      i += 1
  { "status": result, "work": work }

describe "Parallel search over constrained hitting sets" ->
  it "joins all refuted subtrees and checks reflection" ->
    r = cover_progressions(18, 100000, clock_ms() + 10000)
    expect(r["status"]).to eq(-1)
    expect(r["work"][15] > 0).to eq(true)
    expect(r["work"][17]).to eq(1)

  it "returns a complete coloring even if workers cancel one another" ->
    r = cover_progressions(17, 100000, clock_ms() + 10000)
    expect(r["status"]).to eq(1)

  it "does not cut reflected branches when a progression is absent" ->
    r = cover_progressions(17, 100000, clock_ms() + 10000, true)
    expect(r["status"]).to eq(1)
    expect(r["work"][17]).to eq(0)

  it "cannot turn an expired or incomplete partition into a refutation" ->
    r = cover_progressions(18, 1, clock_ms() + 10000)
    expect(r["status"]).to eq(0)
    expect(r["work"][3]).to eq(1)
    r = cover_progressions(18, 100000, clock_ms() - 1)
    expect(r["status"]).to eq(0)
    expect(r["work"][3]).to eq(2)

spec_summary
