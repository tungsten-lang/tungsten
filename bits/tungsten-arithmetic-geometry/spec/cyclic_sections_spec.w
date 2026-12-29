use ../lib/cyclic_sections

-> test_grid()
  two = CyclicSections.new(2,1,0,0)
  if two.missed() != 8 then raise "empty"
  if two.add([1,1,1,1],1,0) != 2 || two.missed() != 6 then raise "singleton"
  if two.add([1,1,1,1],1,0) != 0 || two.colors != 4 then raise "duplicate"
  grid = CyclicSections.new(16,8,1,2)
  if grid.multiplier(8) != 1 || grid.multiplier(3) != 8 || grid.multiplier(32) != -1 then raise "multiplier"
  [0,59,102,127,213,170].each -> (v)
    grid.add([4,4,5,5],v / 16,v%16)
  if grid.missed() != 0 || grid.colors != 96 then raise "cover"
  rejected = 0
  [[5,5,5,5],[1,0,1,1],[2,3,4],[1,1,1,"1"]].each -> (lens)
    begin
      grid.add(lens,0,0)
    rescue err
      rejected += 1
  if rejected != 4 || grid.colors != 96 then raise "validation"
  << "cyclic section checks passed"
test_grid()
