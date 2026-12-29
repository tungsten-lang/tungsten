use ../lib/satori

# Perturb adjacent ladder scales by reciprocal large factors. Even
# when the source is in weight order, an embedding must use these
# values, not the coefficients in the textbook binomial basis.
+ TestString
  -> new(@k)
    @raise = []
    @k.times -> (i)
      c = i%2 == 0 ? [101,1] : [1,101]
      @raise.push({i+1 => q_mul(c,q_div([i+1,1],[@k,1]))})
    @raise.push({})

  -> action(index)
    if index != 1
      raise "unexpected generator"
    @raise

-> check_natural(k,size,dim)
  input = TestString.new(k)
  fit = PrincipalPlan.new(k+1).construct().build(input)
  if fit.size != size || fit.matrices.size != dim || fit.dual.size != k+4
    raise "wrong natural dimension"
  fit.matrices.each_with_index -> (x,j)
    if fit.coordinates(x) != {j => Q_ONE}
      raise "bad pivot [j]"
  cols = []
  (k+4).times -> (j)
    col = {}
    fit.rows.each_with_index -> (row,i)
      if row[j] != nil
        poly_add_scaled!(col,fit.matrices[i],row[j])
    cols.push(col)
  fit.dual.each_with_index -> (row,j)
    read = {}
    row.each -> (i,q) poly_add_scaled!(read,fit.rows[i],q)
    if read != {j => Q_ONE}
      raise "dependent marked inputs"
  if fit.commute(cols[1],cols[0]) != cols[2] || !fit.commute(cols[0],cols[3]).empty?()
    raise "incorrect lowering operator"
  (k+1).times -> (i)
    weight = q_div([2*i-k,1],[k,1])
    if fit.commute(cols[2],cols[3+i]) != poly_scale(cols[3+i],weight)
      raise "wrong weight [i]"
    up = i == k ? {} : poly_scale(cols[4+i],input.action(1)[i][i+1])
    if fit.commute(cols[1],cols[3+i]) != up
      raise "broken raising coefficient [i]"

check_natural(5,8,36)
check_natural(8,5,24)
check_natural(7,10,55)
check_natural(12,7,48)
check_natural(16,27,78)
check_natural(22,26,52)
# E6 has a string of degree 22 too. The smaller F4 must win.
a = PrincipalPlan.new(23)
b = PrincipalPlan.new(17)
c = PrincipalPlan.new(15)
if a.family != "F4" || a.cost != 52 || a.matches["E6"] != 78 ||
    b.family != "E6" || b.cost != 78 || b.matches["F4"] != nil ||
    c.family != "sp" || c.cost != 36 || c.matches["F4"] != 52
  raise "wrong principal character or construction cost"
<< "Verified six rescaled classical and exceptional embeddings"
