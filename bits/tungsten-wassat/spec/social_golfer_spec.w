use spec
use ../lib/social_golfer

# In a 3 by 3 grid the first two weeks use rows and columns, so each
# pair of groups has exactly one player in common.
-> golf_grid(deadline)
  shape = i64[5]
  shape[0] = 9
  shape[1] = 3
  shape[2] = 3
  shape[3] = 6
  dst = i64[9]
  i = 0
  while i < 9
    dst[i] = 9-i
    i += 1
  seats = i64[9]
  names = i64[9]
  ok = wassat_golf_partition(shape,0,63,seats,i8[12],dst,names,deadline)
  return false unless ok
  pairs = i8[81]
  w = 0
  while w < 3
    seen = 0
    i = 0
    while i < 9
      x = names[wassat_golf_shift(seats[i],3,6,w)]
      return false if w == 0 && (8-x) / 3 != (8-names[seats[i-i%3]]) / 3
      if w == 1
        y = names[wassat_golf_shift(seats[i-i%3],3,6,w)]
        return false if (8-x)%3 != (8-y)%3
      seen |= 1<<x
      j = i-i%3
      while j < i
        y = names[wassat_golf_shift(seats[j],3,6,w)]
        return false if pairs[x*9+y] != 0
        pairs[x*9+y] = 1
        pairs[y*9+x] = 1
        j += 1
      i += 1
    return false if seen != 511
    w += 1
  true

describe "Rotating social golfer partitions" ->
  it "matches the fixed rounds and never repeats a player pair" ->
    expect(golf_grid(clock_ms()+10000)).to eq(true)

  it "stops before searching on an expired deadline" ->
    expect(golf_grid(clock_ms()-1)).to eq(false)

spec_summary
