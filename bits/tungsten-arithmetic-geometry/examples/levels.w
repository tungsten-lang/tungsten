use ../lib/adjacent_levels

-> run()
  table = AdjacentLevels.new(126,126)
  raise "upper bound replay" if !table.verified?()
  checks = 0
  d = 1
  while d <= 14
    k = 0
    x = 1
    while k < d
      y = x * (d-k) / (k+1)
      if x <= 126 && y <= 126
        raise "gap at [d],[k]" if !table.sharp?(d,k)
        checks += 1
        if x == y
          value = table.bound(x,y)
          << "[x] rows and [y] columns attain [value] edges"
      x = y
      k += 1
    d += 1
  raise "case count" if checks != 67
  << "[checks] sharp adjacent-level bounds verified"

run()
