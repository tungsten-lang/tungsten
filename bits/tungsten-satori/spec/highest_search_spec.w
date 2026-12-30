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

if !lines.join("\n").include?("weyl.squareDimensions 6 36") || lines.join("\n").split("-- square dimension ").size != 4
  raise "missing E6 tensor-square dimensions"

# Dominant regular endpoints need a true cancellation, while an orbit
# lying on a shifted wall pairs with itself. A2 needs both mechanisms.
cartan = highest_cartan("A2",2)
mixed = HighestCertificate.new(cartan,[2,1],15)
proof = []
WeylCharacter.new(cartan,mixed.model.weights).emit(proof,"mixed")
if !proof.join("\n").include?("wc.paths 2 15 1") || !proof.join("\n").include?("wc.Formula 2 15")
  raise "missing three-step cancellation"
bad = ""
begin
  WeylCharacter.new([[2]],[[1],[-1],[-1]]).permutations()
rescue err
  bad = err.to_s
if !bad.include?("unequal multiplicities")
  raise "accepted an asymmetric character"
bad = ""
begin
  WeylCharacter.new([[2]],[[2],[0],[0],[-2]]).cancel()
rescue err
  bad = err.to_s
if !bad.include?("unmatched regular")
  raise "accepted the sum of a string and a trivial character"

matrix = highest_cartan("E7",7)
symplectic = HighestSearch.new(matrix).find(56,nil,2)
if symplectic.model.weights[0] != [0,0,0,0,0,1,0] || symplectic.form_sign() != 2 ||
    !symplectic.path_rows?() || symplectic.model.weights.size != 56
  raise "lost the E7 minuscule representation or alternating form"
lines = []
symplectic.emit(lines,"fund",true)
WeylCharacter.new(matrix,symplectic.model.weights).emit(lines,"fund",symplectic.model.minuscule)
src = lines.join("\n")
if !src.include?("hw.pairDense 7 56 2") || src.include?("wc.paths") || !src.include?("hw.expand 7 56")
  raise "did not reduce the sparse E7 checks"
if !src.include?("wc.Pieri 7 56") || !src.include?("wc.Square 7 56") || src.split("-- square row ").size != 5
  raise "wrong E7 tensor-square support"
if !proof.join("\n").include?("wc.Tensor 2 15") || proof.join("\n").include?("wc.Pieri")
  raise "applied the minuscule rule to repeated weights"
<< "Highest-weight synthesis, E7 tensor square, Weyl cancellations and dimension cutoffs passed"
