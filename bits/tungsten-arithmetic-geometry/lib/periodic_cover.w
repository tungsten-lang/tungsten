# Closed radius-r windows covering one log period P. Inputs are exact
# rational coordinates, so ties at endpoints require no tolerance.
+ LogPeriodCover
  ro :period
  ro :radius
  ro :count
  ro :mesh

  -> .coordinate(value)
    if !value.is_a?(Integer) && value.class_name != "Rational"
      raise "expected an integer or rational log coordinate"
    Rational.coerce(value)

  -> new(period, radius)
    @period = LogPeriodCover.coordinate(period)
    @radius = LogPeriodCover.coordinate(radius)
    if @period <= 0 || @radius <= 0
      raise "expected a positive period and radius"
    @count = (@period / (Rational.new(2) * @radius)).ceil
    @mesh = @period / Rational.new(@count)

  # A center can be moved arbitrarily far back without changing its
  # residue. Callers choose shifts to suit any additional constraints.
  -> center(i, shift = 0)
    if !i.is_a?(Integer) || i < 0 || i >= @count || !shift.is_a?(Integer) || shift < 0
      raise "expected a cell index and a nonnegative integral shift"
    (Rational.new(i) + Rational.new(1,2)) * @mesh - Rational.new(shift) * @period

  # For x >= 0 return the cell index and forward period count.
  # center(i, shift) + j * period is within radius of x.
  -> locate(x, shift = 0)
    value = LogPeriodCover.coordinate(x)
    if value < 0 || !shift.is_a?(Integer) || shift < 0
      raise "expected a nonnegative argument and a nonnegative integral shift"
    k = (value / @mesh).floor
    [k % @count, k / @count + shift]

  # Each candidate window crosses the cut if necessary. The gaps in cyclic
  # order are exactly the mesh, so shrinking the number of cells must fail.
  -> minimal?
    diameter = Rational.new(2) * @radius
    Rational.new(@count - 1) * diameter < @period && @period <= Rational.new(@count) * diameter
