use ../lib/linear_pencil

-> run()
  x = [[1,0],[0,-1],[-1,1]]
  y = [[0,1],[1,-1],[-1,0]]
  cyclic = LinearPencil.new([x,y])
  result = cyclic.generic_rank()
  if result[0] != 2 || result[2] != 1 || !cyclic.verifies?(result[1])
    raise "cyclic unit pencil"
  # The determinant XY vanishes at both coordinate tests. Need (1,1).
  mixed = LinearPencil.new([[[0,0],[1,0]],[[0,Rational.new(1,3)],[0,0]]])
  proof = mixed.generic_rank()
  w = proof[1]
  if proof[0] != 2 || proof[2] != 2 || w[3] != Rational.new(1,3) || !mixed.verifies?(w)
    raise "missed mixed minor"
  w[3] = Rational.new(-1,3)
  raise "wrong sign" if mixed.verifies?(w)
  w[3] = Rational.new(1,3)
  w[1][1] = w[1][0]
  raise "duplicate pivot" if mixed.verifies?(w)
  singular = LinearPencil.new([[[1,2,3],[2,4,6]],[[0,1,0],[0,2,0]],[[0,0,1],[0,0,2]]])
  low = singular.generic_rank()
  if low[0] != 1 || low[2] != 6 || !singular.verifies?(low[1])
    raise "singular family"
  zero = LinearPencil.new([[[0,0],[0,0]]]).generic_rank()
  raise "zero" if zero[0] != 0 || zero[2] != 1
  # The last specialization is the only full-rank one.
  late = LinearPencil.new([[[0]],[[0]],[[1]]]).generic_rank()
  raise "last" if late[2] != 3 || late[0] != 1
  cert = CubicRegulator.certificate(13)
  if cert[2] != 6 || cert[0][0] != 163 || cert[1][0] != 11
    raise "cubic regulator at 13"
  if cert[0][1] != 34 || cert[0][2] != 140 || cert[1][1] != 12 || cert[1][2] != 3
    raise "lifted conjugates at 13"
  # A genuine vanishing first digit for these same units. Cross-check the
  # second digit against Q - p Q^2 / 2 using independently tabulated Q.
  p = 5419
  first = CubicRegulator.certificate(p)
  second = CubicRegulator.certificate(p,2)
  if first[2] != 0 || second[2] != 99*p
    raise "inconclusive determinant at one digit"
  q = [19874095,16132725,22724302]
  i = 0
  while i < 3
    u = q[i]
    correction = ((((u ## int) * u) % p) * ((p+1)/2)) % p
    if (second[1][i] + p*correction) % (p*p) != u || second[1][i] % p != first[1][i]
      raise "logarithm series at 5419"
    if second[0][i] % (p*p) != first[0][i]
      raise "inconsistent lifts"
    i += 1
  precise = CubicRegulator.certificate(13,12)
  raise "lost precision" if precise[2] != 7367052948690
  edge = CubicRegulator.certificate(13,17)
  raise "machine integer boundary" if edge[2] != 8054714547937569934
  many = CubicRegulator.certificate(13,24)
  upper = (349997159666519146 ## int) * 1000000000
  raise "large determinant" if many[2] != (upper ## int) + 51453683
  raise "inconsistent precision" if many[2] % (13 ** 12) != precise[2]
  cases = 0
  primes = [13,29,41,43,71,83,97]
  primes.each -> (p)
    data = CubicRegulator.certificate(p)
    vals = data[1]
    mat = cyclic.evaluate([vals[0], vals[1]])
    det = mat[0][0] * mat[1][1] - mat[0][1] * mat[1][0]
    if ((det.numerator % p) + p) % p != data[2] || data[2] == 0
      raise "cyclic determinant [p]"
    cases += 1
  rejected = 0
  begin
    LinearPencil.new([[[1],[1,2]]])
  rescue error
    rejected += 1
  begin
    CubicRegulator.certificate(7)
  rescue error
    rejected += 1
  begin
    LinearPencil.new([[[~1.5]]])
  rescue error
    rejected += 1
  begin
    CubicRegulator.certificate(13,0)
  rescue error
    rejected += 1
  raise "bad inputs" if rejected != 4
  << "Exact pencil rank, six simplex nodes, [cases] one-digit primes, and second digit at 5419 passed"

run()
