use ../lib/box_slice

-> check()
  if BoxSlice.six(1,1,1,1,2) != 4 then raise "balanced"
  if BoxSlice.six(2,2,2,2,1) != 1 then raise "simplex"
  if BoxSlice.six(2,2,2,2,7) != 1 then raise "reflection"
  if BoxSlice.six(2,3,4,100,14) != 144 then raise "plateau"
  if BoxSlice.six(0,3,4,5,4) != 0 then raise "empty"
  if BoxSlice.six(7,8,9,10,17) != 2338 then raise "unequal"
  if BoxSlice.six(1000000,1000000,1000000,1000000,1000000) != 1000000000000000000 then raise "large"
  [0,1,2].each -> (i)
    rejected = false
    begin
      if i == 0 then BoxSlice.six(-1,2,3,4,1)
      if i == 1 then BoxSlice.six(1000001,2,3,4,1)
      if i == 2 then BoxSlice.six(1000000,1000000,1000000,1000000,1000001)
    rescue err
      rejected = true
    if !rejected then raise "range"
  << "BoxSlice checks passed"
check()
