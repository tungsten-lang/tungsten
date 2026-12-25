use ../lib/satori

# Reject each point as a downstream bracket check could. This forces
# backtracking through every free parameter and every factor.
+ RationalSectionScan < RationalQuadratics
  ro :points

  -> new(@rows)
    init_quadratics(2,3)
    @points = {}

  -> accept_point(values)
    @points[values.to_s] = true
    nil

# Compare the streamed projective directions with a direct cube scan.
stream = RationalDirections.new(3)
seen = {}
5.times -> (i)
  h = i+1
  check = -> (v)
    coords = Array.new(3,0)
    v.each -> (k,q) coords[k] = q[0]
    key = coords.join(",")
    if seen[key] || coords[0].abs+coords[1].abs+coords[2].abs != h
      raise "duplicate or misplaced direction"
    seen[key] = true
    false
  stream.visit(h,check)
count = 0
11.times -> (i)
  a = i-5
  11.times -> (j)
    b = j-5
    11.times -> (k)
      c = k-5
      if a.abs+b.abs+c.abs > 5 || int_gcd(int_gcd(a,b),c) != 1
        next
      if (a != 0 ? a : (b != 0 ? b : c)) > 0
        if !seen[[a,b,c].join(",")]
          raise "missed a primitive direction"
        count += 1
if seen.size != count
  raise "included a nonprimitive direction"

# Height three admits seven reduced fractions. Check both the whole
# product and the two axes cut out by the factored equation xy = 0.
plane = RationalSectionScan.new([])
axes = RationalSectionScan.new([{1 => Q_ONE}])
plane.solve()
axes.solve()
fractions = [Q_ZERO,Q_ONE,Q_NEG_ONE,[1,2],[-1,2],[2,1],[-2,1]]
fractions.each -> (x)
  fractions.each -> (y)
    key = [x,y].to_s
    if !plane.points[key] || (axes.points[key] || false) != (q_zero?(x) || q_zero?(y))
      raise "incomplete rational parameter search"
if plane.points.size != 49 || axes.points.size != 13
  raise "wrong rational parameter bounds"

# x² + y² = 13/961 has a rational circle of solutions. The first
# admissible x has height 33 (±2/31). Solving for y is exact even
# though ±3/31 lies outside that height.
circle = [{0 => Q_ONE,3 => Q_ONE,6 => [-13,961]}]
if RationalQuadratics.new(2,circle,32).solve() != nil
  raise "accepted a section below the minimum height"
search = RationalQuadratics.new(2,circle,33)
point = search.solve()
if point == nil || point[0] != [2,31] || point[1] != [3,31] || search.attempts <= 512
  raise "lost a rational section beyond the old probe cap"

# (x+2y-3)(2x-y+5) = 0. Split into two affine branches before
# probing free variables. Neither factor is a coordinate variable.
row = {0 => [2,1],1 => [3,1],3 => [-2,1],4 => Q_NEG_ONE,5 => [13,1],6 => [-15,1]}
system = RationalQuadratics.new(2,[row],1)
if system.factors(row).size != 2
  raise "failed to split rational factors"
p = system.solve()
if p == nil || p[1] != Q_ZERO || (p[0] != [3,1] && p[0] != [-5,2])
  raise "bad linear section"
if RationalQuadratics.new(1,[{0 => Q_ONE,2 => [-2,1]}],5).solve() != nil
  raise "irrational quadratic accepted"

# A rational point on a square-discriminant conic gives further
# rational parameters without guessing the denominators.
pencil = ProjectionPencil.new([],[])
params = pencil.secants([3,1],[-1,1],[-2,1])
if params.empty?()
  raise "missed a rational conic"
params.each -> (t)
  d = q_sub(q_sub(q_mul([3,1],q_mul(t,t)),t),[2,1])
  if form_square_root(d) == nil
    raise "secant did not split the eigenvalues"
<< "Primitive directions, rational sections, affine factors and secants passed"
