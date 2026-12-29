use ../lib/satori

# Same dimension, different symmetry. A search that tries only the
# first matching fundamental node cannot return both.
c = HighestSearch.new(highest_cartan("C3",3))
sym = c.find(14,14,1)
alt = c.find(14,14,2)
if sym.model.weights[0] != [0,1,0] || alt.model.weights[0] != [0,0,1] ||
    sym.form_sign() != 1 || alt.form_sign() != 2
  raise "lost one of the two fourteen-dimensional C3 modules"

# The first symmetric A2 module has a composite highest weight.
a = HighestSearch.new(highest_cartan("A2",2))
adj = a.find(8,nil,1)
if adj.model.weights[0] != [1,1] || a.dimension([1,1],7) != nil
  raise "missed the adjoint or ignored the inclusive dimension cap"
if a.find(10,10).model.weights[0] != [3,0]
  raise "incorrect repeated label or unstable dual choice"

g = HighestSearch.new(highest_cartan("G2",2))
reverse = HighestSearch.new([[2,-3],[-1,2]])
if g.find(7).model.weights[0] != [0,1] || reverse.find(7).model.weights[0] != [1,0]
  raise "transposed a multiple bond"

# Prune before constructing any large module.
e = HighestSearch.new(highest_cartan("E8",8))
msg = ""
begin
  e.find(247)
rescue err
  msg = err.to_s
if !msg.include?("no highest weight") || e.dimension([0,0,0,0,0,0,1,0],248) != 248
  raise "incorrect E8 dimension boundary"

# The 26-dimensional module and the exclusion below it must agree.
f = highest_cartan("F4",4)
tiny = HighestSearch.new(f).find(26,nil,1)
if tiny.model.weights[0] != [0,0,0,1] || tiny.model.weights.select(-> (w) w == [0,0,0,0]).size != 2
  raise "incorrect F4 spectrum"
gap = HighestGap.new(f,2,25).emit()
if !gap.include?("weyl.inventory 4 24") || !gap.include?("+ highest.excluded") || !gap.include?("weyl.split")
  raise "incomplete F4 exclusion"
msg = ""
begin
  HighestGap.new(f,2,26).emit()
rescue err
  msg = err.to_s
if !msg.include?("dimension 26 attained at 0,0,0,1")
  raise "excluded a realized highest weight"

e6 = highest_cartan("E6",6)
small = HighestSearch.new(e6).find(27,nil,0)
dual = HighestCertificate.new(e6,[0,0,0,0,1,0],27)
if small.model.weights.first != [1,0,0,0,0,0] || small.model.lowest(dual.model) == nil ||
    small.model.lowest(small.model) != nil || !small.sparse_rows?() || !dual.sparse_rows?()
  raise "lost the dual pair of 27s"
lines = []
small.weyl(lines)
if !lines.join("\n").include?("weyl.sample 6 36") || !HighestGap.new(e6,2,26).emit().include?("weyl.dimension 6 36")
  raise "missing principal character proof"

<< "Highest-weight synthesis, paired modules and dimension cutoffs passed"
