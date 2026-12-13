use spec
use ../lib/course_blocks

describe "Course blocks" ->
  it "recovers daily paths and avoids unavailable slots when fitting a course" ->
    # Three days with three periods each. The middle period has the
    # highest slot number on each day. A teacher cannot teach on day 1.
    times = i32[14]; days = i32[14]; slots = i32[14]
    selector = i32[14]; selector[13] = -1
    forbidden = i64[14]
    shape = i64[6]
    shape[2] = 9; shape[3] = 3
    lits = i64[27]; offs = i64[9]; lens = i64[9]
    d = 0
    while d < 3
      x = 3*d+1
      day = 10+d
      days[day] = 1
      times[x] = 1; times[x+1] = 1; times[x+2] = 1
      slots[x] = d; slots[x+1] = d+6; slots[x+2] = d+3
      off = 7*d
      offs[2*d] = off; lens[2*d] = 4
      lits[off] = x+2; lits[off+1] = -day; lits[off+2] = x; lits[off+3] = x+1
      offs[2*d+1] = off+4; lens[2*d+1] = 3
      lits[off+4] = -x; lits[off+5] = x+1; lits[off+6] = -x-2
      offs[6+d] = 21+2*d; lens[6+d] = 2
      lits[21+2*d] = -13; lits[22+2*d] = -d-1
      d += 1
    order = i32[9]; bounds = i32[4]
    expect(wassat_course_paths(lits,offs,lens,9,times,days,slots,shape,order,bounds,forbidden,selector)).to eq(true)
    expect(forbidden[13]).to eq(73)
    expect(order[1]).to eq(6)
    expect(bounds[3]).to eq(9)
    rng = i64[1]; rng[0] = 1
    mask = wassat_course_fit(shape,order,bounds,4,2,forbidden[13],rng)
    expect(popcount(mask)).to eq(4)
    expect(mask & forbidden[13]).to eq(0)
    expect(mask & 384).to eq(384)
    expect(wassat_course_fit(shape,order,bounds,4,2,forbidden[13] | 128,rng)).to eq(0)
    expect(wassat_course_paths(lits,offs,lens,5,times,days,slots,shape,order,bounds,forbidden,selector)).to eq(false)

  it "distinguishes hour, daily and weekly counters and requires distinct slots" ->
    shape = i64[6]; shape[0] = 1; shape[3] = 3
    times = i32[10]; key = i32[10]; slots = i32[10]
    lower = i32[2]; daily = i32[2]; weekly = i32[2]
    i = 1
    while i < 10
      times[i] = 1
      key[i] = 10-i
      i += 1
    lower[1] = 4*8; daily[1] = 3; weekly[1] = 2*3+1
    expect(wassat_course_limits(shape,times,key,slots,lower,daily,weekly)).to eq(true)
    expect(lower[1]).to eq(4)
    expect(daily[1]).to eq(2)
    expect(weekly[1]).to eq(2)
    key[7] = key[8]
    expect(wassat_course_limits(shape,times,key,slots,lower,daily,weekly)).to eq(false)

spec_summary
