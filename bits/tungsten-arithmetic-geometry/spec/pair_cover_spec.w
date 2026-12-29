use ../lib/pair_cover

-> tests()
  col = i64[6]
  start = i64[4096]
  link = i64[3]
  col[0] = 1
  col[1] = 2
  col[2] = 4
  if PairCover.find(3,3,col,start,link) != -1 then raise "need three"
  col[0] = 5
  if PairCover.find(3,3,col,start,link) != 1 then raise "one and two"
  col[0] = 1073741823
  col[1] = 1
  if PairCover.find(31,1,col,start,link) != 0 then raise "single"
  col[0] = 1073741819
  col[2] = 4
  col[3] = 2
  if PairCover.find(32,2,col,start,link) != 1 then raise "two words"
  if PairCover.find(33,2,col,start,link) != -1 then raise "missing bit"
  failed = false
  begin
    PairCover.find(64,3,col,start,link)
  rescue err
    failed = true
  if !failed then raise "size"
  << "pair cover tests passed"
tests()
