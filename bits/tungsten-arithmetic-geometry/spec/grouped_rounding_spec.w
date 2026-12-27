use ../lib/grouped_rounding

-> test_groups()
  if GroupedRounding.count([4,6,12]) != 432 then raise "index"
  if GroupedRounding.count([6,6]) != 12 then raise "two equal"
  if GroupedRounding.count([6,3,9]) != 162 then raise "gcd"
  n = 2**48
  if GroupedRounding.count([n,n,n]) != 3*(2**96) then raise "wide index"
  if GroupedRounding.separator([1,-1],[6,6])[1] != 12 then raise "scalar"
  (0..5).each -> (k)
    (0..5).each -> (j)
      a = Rational.new(k-2,5)
      b = Rational.new(j-3,5)
      c = 0-a-b
      x = GroupedRounding.project([a,b,c],[4,6,12])
      y = GroupedRounding.project([a+12,b-24,c+12],[4,6,12])
      z = GroupedRounding.project([a+4,b,c-4],[4,6,12])
      if x[0] != y[0] || x[2] != y[2] then raise "period"
      if x[0] == z[0] then raise "last residue matters"
      if x[0] != GroupedRounding.separator([a,b,c],[2,3,6])[0] then raise "scale"
  if GroupedRounding.universal(2) != [2,2,Rational.new(1)] then raise "two coordinates"
  if GroupedRounding.universal(3) != [12,12,Rational.new(3,4)] then raise "three coordinates"
  if GroupedRounding.universal(4) != [96,108,Rational.new(2,3)] then raise "four coordinates"
  if GroupedRounding.universal(5) != [1044,1280,Rational.new(115,192)] then raise "five coordinates"
  if GroupedRounding.universal(20)[1] != (20*(19 ## int)**19) then raise "wide universal"
  rejected = 0
  begin
    GroupedRounding.universal(1)
  rescue error
    rejected += 1
  begin
    GroupedRounding.count([1,0])
  rescue error
    rejected += 1
  begin
    GroupedRounding.project([1,-1],[1,2,3])
  rescue error
    rejected += 1
  begin
    GroupedRounding.separator([1,0],[3,3])
  rescue error
    rejected += 1
  if rejected != 4 then raise "invalid input"
  << "grouped rounding OK"
test_groups()
