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

<< "Highest-weight synthesis, paired modules and dimension cutoffs passed"
