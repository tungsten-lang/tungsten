use tungsten-arithmetic-geometry/dyadic_approximation

-> check(name, ok)
  raise "failed [name]" if !ok

-> rejects(name, test)
  begin
    test.call()
  rescue error
    return true
  raise "accepted [name]"

-> run_checks()
  sites = [[0,0],[3,0],[0,4],[0,0]]
  label = SharedIndex.new(2 ** 20, sites)
  support = label.support()
  support[0][0] = 99
  check("distinct sites copied", label.support().size == 3 && label.support()[0][0] == 0)
  # An array of 2^60 entries. The specified discrepancy has a huge
  # divisible component and one half-unit remaining after its removal.
  x = DyadicApproximation.new([label], 1, 31, [[12, 2 ** 32 + 1]])
  check("format", x.entries == 2 ** 60 && x.energy == 2 ** 20)
  check("exact target", x.target_bits.lo == 120 && x.target_bits.hi == 120)
  check("residual", x.squared_error == Rational.new(1, 2 ** 22))
  check("charge", x.charge_upper > Rational.new(33,1000) && x.charge_upper < Rational.new(34,1000))
  check("lower bound", x.lower_bits > Rational.new(998,10) && x.lower_bits < 100)
  check("cut", x.rank_floor([[0,0]]) == 2 ** 20 - 1)
  check("sign", DyadicApproximation.new([label], 1, 31, [[12,-1]]).lower_bits == x.lower_bits)
  y = DyadicApproximation.new([label,label], 0, 2, [[2 ** 119, -8]])
  check("product", y.entries == 2 ** 120 && y.energy == 2 ** 40)
  check("modular", y.squared_error == 0 && y.charge_upper == 0 && y.target_bits.lo == 240)
  check("all legs", y.rank_floor([[0,0],[0,4],[3,0]]) == 1)
  wire = SharedIndex.new(3, [[0,0],[1,1]])
  z = DyadicApproximation.new([wire], 0, 1, [[0,1]])
  check("radical", z.target_bits.lo > Rational.new(2241,1000) && z.target_bits.hi < Rational.new(2242,1000))
  check("no positive denominator", z.lower_bits == nil && z.rank_floor([[0,0]]) == 2)
  large = DyadicApproximation.new([wire], 0, 3, [[0,4],[1,-1]])
  check("large error", large.squared_error == Rational.new(17,3) && large.rank_floor([]) == 0)
  delta = -60
  while delta <= 60
    r = DyadicApproximation.centered(delta, 16)
    check("centered", -8 < r && r <= 8 && (r - delta) % 16 == 0)
    k = -5
    while k <= 5
      check("least energy", r*r <= (delta + 16*k) ** 2)
      k += 1
    delta += 1
  rejects("duplicate", ->() DyadicApproximation.new([wire], 1, 2, [[0,1],[0,1]]))
  rejects("overflow", ->() DyadicApproximation.new([wire], 1, 2, [[9,1]]))
  rejects("depth", ->() DyadicApproximation.new([wire], 1, 0, []))
  << "Dyadic approximation passed (121 residues and sparse products through 2^120 entries)"

run_checks()
