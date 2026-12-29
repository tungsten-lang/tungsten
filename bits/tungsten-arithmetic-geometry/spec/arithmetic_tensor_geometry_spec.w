use tungsten-arithmetic-geometry/arithmetic_tensor_geometry

-> check(name, ok)
  raise "failed [name]" if !ok

-> rejects(name, test)
  begin
    test.call()
  rescue error
    return true
  raise "accepted [name]"

# Independent 2x2 check via the gcd of entries and the determinant.
-> check_small()
  code = 1
  while code < 81
    a = 2 * (code % 3)
    b = -3 * (code / 3 % 3)
    c = 6 * (code / 9 % 3)
    d = 4 * (code / 27)
    t = AdelicSpectrum.matrix([[a,b],[c,d]])
    g = a.gcd(b.abs).gcd(c).gcd(d)
    det = (a * d - b * c).abs
    check("content", t.label(0) == g)
    if det == 0
      check("singular", t.rank == 1)
    else
      check("determinant", t.rank == 2 && t.label(1) * g == det)
    [2,3,5].each -> (p)
      r = g % p == 0 ? 0 : (det % p == 0 ? 1 : 2)
      check("rank mod p", t.rank_mod(p) == r)
      check("finite scale", t.mass(p, 2) >= r && t.mass(p, 2) <= t.mass(p, 1))
    s = 1 + code % 3
    u = t.ratio(s)
    check("energy", u * u <= t.bound_squared(s))
    code += 1

-> run_checks()
  sites = [[0,0],[3,0],[0,4]]
  t = AdelicSpectrum.diagonal([2,-6,0,12], sites)
  check("zero removed", t.rank == 3 && t.energy == 184)
  check("width", t.width == ~6.0 && t.cost_bits() == SharedIndex.new(3, sites).cost_bits)
  check("rank drop", t.rank_mod(2) == 0 && t.rank_mod(3) == 1)
  check("depth", t.mass(2, 1) == Rational.new(5,4) && t.mass(2, 2) == Rational.new(9,16))
  check("good prime", t.mass(5, 4) == 3)
  check("support", t.primes().size == 2 && t.primes()[0] == 2 && t.primes()[1] == 3)
  check("joint", t.ratio(1) == Rational.new(108,25))
  check("subset", t.partial_ratio([3], 1) == Rational.new(9,5))
  check("empty", t.partial_ratio([], 1) == 1)
  check("bits", (t.loss_bits(1) - ~12.66618787433246).abs < ~1e-10)
  check("units", AdelicSpectrum.diagonal([1,-1], sites).ratio(4) == 1)
  # Doubling all weights scales the product by 2^s.
  check("scaling", AdelicSpectrum.diagonal([4,-12,24], sites).ratio(3) == t.ratio(3) * 8)
  # Cartesian products multiply masses. The lists need not be divisibility chains.
  product = AdelicSpectrum.diagonal([6,4,18,12,36,24], sites)
  check("product", product.ratio(2) == t.ratio(2) * AdelicSpectrum.diagonal([3,2], sites).ratio(2))
  # Scalar equality, with energy and prime powers beyond a machine word.
  scalar = AdelicSpectrum.diagonal([2 ** 70], sites)
  check("large", scalar.energy == 2 ** 140 && scalar.ratio(2) == Rational.new(2 ** 140))
  check("sharp", scalar.ratio(2) * scalar.ratio(2) == scalar.bound_squared(2))

  check("large logarithm", AdelicSpectrum.diagonal([2], sites).loss_bits(1500) == ~9000.0)
  check("large ratio", (AdelicSpectrum.diagonal([1,2], sites).loss_bits(1500) - ~6.0).abs < ~1e-10)

  # Same example as atg_test.ratio in Satori.
  m = AdelicSpectrum.matrix([[2,4,0],[6,18,0]])
  check("Smith", m.rank == 2 && m.label(0) == 2 && m.label(1) == 6 && m.energy == 380)
  check("two", m.mass(2, 2) == Rational.new(1,2))
  check("three", m.mass(3, 2) == Rational.new(10,9))
  check("ratio", m.ratio(2) == Rational.new(36,5) && m.bound_squared(2) == 36100)

  values = [2,0,0,0,0,0,0,-6]
  ghz = ArithmeticTensor.new([2,2,2], sites, values)
  values[0] = 0
  sites.each -> (p)
    cut = ghz.cut([p])
    check("shared", cut.rank == SharedIndex.cut_rank([SharedIndex.new(2, sites)], [p]))
    check("diagonal cut", cut.energy == 40 && cut.ratio(2) == m.ratio(2))
  check("trivial", ghz.cut([]).rank == 1 && ghz.cut(sites).ratio(1) == 2)
  x = ArithmeticTensor.new([2,2,2], [[0,0],[1,0],[0,0]], [1,2,3,4,5,6,7,8])
  f = x.flatten([[0,0],[0,0]])
  check("grouped", f.size == 4 && f[0].size == 2 && f[0][1] == 3 && f[2][0] == 5)
  check("transpose", x.cut([[1,0]]).ratio(1) == x.cut([[0,0]]).ratio(1))
  check_small()

  rejects("shape", ->() ArithmeticTensor.new([2,3], [[0,0],[1,0]], [1,2]))
  rejects("zero", ->() AdelicSpectrum.matrix([[0,0]]))
  rejects("zero width", ->() AdelicSpectrum.diagonal([1], [[0,0],[0,0]]))
  rejects("weight", ->() AdelicSpectrum.diagonal([~2.5], sites))
  rejects("volume", ->() AdelicSpectrum.new([2,6], 23, sites))
  rejects("composite", ->() t.mass(4, 1))
  rejects("duplicate", ->() t.partial_ratio([2,3,2], 2))
  rejects("scale", ->() t.ratio(0))
  rejects("unknown site", ->() x.cut([[1,1]]))
  << "Arithmetic tensor geometry passed (80 matrices, tensor cuts and weighted labels)"

run_checks()
