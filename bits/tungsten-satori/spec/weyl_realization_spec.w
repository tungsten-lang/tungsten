use ../lib/satori

# A short and a long simple root force the two coordinate systems to
# differ. Independently check the sign by the 2x2 determinant.
a = highest_cartan("G2",2)
model = HighestCertificate.new(a,[0,1],7).model
trace = CasimirTrace.new(a,model.weights)
group = WeylRealization.new(a,trace,12)
if group.matrices.size != 12 || trace.scale != [Q_ONE,[1,3]]
  raise "wrong G2 chamber count or simple root lengths"
seen = {}
group.matrices.each_with_index -> (matrix,w)
  det = matrix[0][0]*matrix[1][1] - matrix[1][0]*matrix[0][1]
  if det != group.signs[w]
    raise "wrong Weyl sign"
  image = matrix.map(-> (row) row.sum()).join(",")
  if seen[image] != nil
    raise "repeated image of rho"
  seen[image] = w

# Before cancellation the six factors would generate 64 signed terms.
# Zero rows must survive the step that verifies their cancellation.
if group.width >= 64 || group.coefficients.size != 7 || group.coefficients.first != [1]
  raise "missing intermediate denominator layers"
group.coefficients.last.each_with_index -> (c,w)
  if c != (w < 12 ? group.signs[w] : 0)
    raise "incorrect surviving denominator coefficient"
bad = ""
begin
  WeylRealization.new(a,trace,11)
rescue error
  bad = error.to_s
if !bad.include?("exceeds 11 chambers")
  raise "truncated enumeration was accepted"

lines = []
trace.emit(lines,true)
text = lines.join("\n")
if !text.include?("+ ch.rootProduct : wd.RootProduct 2 12 6") ||
   !text.include?("+ ch.quotients : wd.OnQuotients 2 12 7") ||
   !text.include?("+ ch.character (z : ℕ → ℝ) :") || text.include?("+ cas.formula ")
  raise "missing fully realized character"
<< "weyl realization ok"
