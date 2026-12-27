# Exact arithmetic for discretizing positive scales. Indices and block
# lengths are Integers. Scalar inputs are Integers or reduced Rationals.
use core/numeric/rational

+ ScaleRounding
  -> .exact(x)
    if !x.is_a?(Integer) && x.class_name != "Rational"
      raise "expected Integer or Rational"
    Rational.coerce(x)

  # Return the smallest n >= 0 with base^n >= target (> for strict).
  # Compare integer powers directly, including exact equality at a tick.
  -> .first_power(base, target, strict = false)
    b = ScaleRounding.exact(base)
    t = ScaleRounding.exact(target)
    if b <= 1 || t <= 0 then raise "base must exceed one and target must be positive"
    if strict != true && strict != false then raise "expected a Boolean boundary convention"
    if t < 1 || (t == 1 && !strict) then return 0
    lo = 0 ## int
    hi = 1 ## int
    while true
      left = Rational.new((b.numerator ## int) ** hi) * t.denominator
      right = Rational.new((b.denominator ## int) ** hi) * t.numerator
      if left > right || (left == right && !strict) then break
      lo = hi
      hi *= 2
    while lo + 1 < hi
      mid = (lo + hi) / 2
      left = Rational.new((b.numerator ## int) ** mid) * t.denominator
      right = Rational.new((b.denominator ## int) ** mid) * t.numerator
      if left > right || (left == right && !strict)
        hi = mid
      else
        lo = mid
    hi

  # All nearest indices in log distance. Supply t^2 so t can be
  # irrational. Ordered adjacent products are the switch points.
  -> .nearest(grid, target_squared)
    t2 = ScaleRounding.exact(target_squared)
    if grid.class_name != "Array" || grid.size == 0 || t2 <= 0
      raise "expected nonempty grid and positive squared target"
    prev = ScaleRounding.exact(grid[0])
    if prev <= 0 then raise "grid must be positive"
    winners = []
    i = 1
    while i < grid.size
      x = ScaleRounding.exact(grid[i])
      if x <= prev then raise "grid must be strictly increasing"
      if winners.size == 0
        boundary = prev * x
        if t2 <= boundary
          winners.push(i-1)
          winners.push(i) if t2 == boundary
      prev = x
      i += 1
    winners.push(grid.size-1) if winners.size == 0
    winners

  # For a circular grid specified by successive ratios > 1, give
  # the optimal worst retention and probabilities at the LEFT endpoints.
  -> .optimal_phases(ratios)
    if ratios.class_name != "Array" || ratios.size == 0 then raise "expected a nonempty cycle"
    base = Rational.new(1)
    cost = Rational.new(0)
    gaps = []
    ratios.each -> (x)
      g = ScaleRounding.exact(x)
      if g <= 1 then raise "each ratio must exceed one"
      base *= g
      cost += g - 1
      gaps.push(g - 1)
    weights = []
    gaps.each -> (gap)
      weights.push(gap / cost)
    [(1 - base.reciprocal) / cost, weights]

  # Dual of optimal_phases. Given probabilities, is there SOME choice
  # of phase locations guaranteeing a mean retention of at least level?
  # Compare at the target directly, without approximating an algebraic root.
  -> .can_retain(base, probabilities, level)
    b = ScaleRounding.exact(base)
    l = ScaleRounding.exact(level)
    if b <= 1 || l <= 0 then raise "expected base > 1 and level > 0"
    if probabilities.class_name != "Array" then raise "expected probabilities"
    mass = Rational.new(0)
    capacity = Rational.new(1)
    step = (1-b.reciprocal) / l
    probabilities.each -> (value)
      w = ScaleRounding.exact(value)
      if w <= 0 then raise "expected positive probabilities"
      mass += w
      capacity *= 1 + step*w
    if mass != 1 then raise "probabilities must sum to one"
    capacity >= b

  # All slopes of a floor trace with unknown common phase (also
  # the slopes of ceiling traces). Both endpoints are OPEN. A pair
  # tying the two bounds makes the trace impossible, so return nil.
  -> .slope_interval(ticks)
    if ticks.class_name != "Array" || ticks.size < 2 then raise "expected at least two ticks"
    ticks.each -> (value)
      if !value.is_a?(Integer) then raise "expected integer ticks"
    lo = nil
    hi = nil
    j = 1
    while j < ticks.size
      i = 0
      while i < j
        diff = (ticks[j] ## int) - ticks[i]
        lower = Rational.new(diff-1, j-i)
        upper = Rational.new(diff+1, j-i)
        if lo == nil || lo < lower then lo = lower
        if hi == nil || hi > upper then hi = upper
        if lo >= hi then return nil
        i += 1
      j += 1
    [lo, hi]

# Open slope interval (lo,hi). Block totals at a fixed slope s are
# floor(h*s) and ceil(h*s). Determine what holds across the interval.
+ RoundingInterval
  ro :lo, :hi

  -> new(left, right)
    @lo = ScaleRounding.exact(left)
    @hi = ScaleRounding.exact(right)
    if @lo >= @hi then raise "empty slope interval"

  -> crossings(h)
    if !h.is_a?(Integer) || h < 1 then raise "expected positive block length"
    (@hi*h).ceil - (@lo*h).floor - 1

  -> settled_pair(h)
    return nil if crossings(h) != 0
    p = (@lo*h).floor
    [p, p+1]

  # Sum floor(k*x), 1 <= k <= n. Remove signed whole parts once,
  # then transpose a nonnegative lattice-point count by Euclidean division.
  -> .floor_sum(n, x)
    if !n.is_a?(Integer) || n < 0 then raise "expected nonnegative integer limit"
    r = ScaleRounding.exact(x)
    q = r.floor
    count = n ## int
    # Accumulate in denominator-one rationals. Intermediate triangular
    # numbers may exceed the native word even when n and m both fit.
    total = Rational.new(q) * count * (count+1) / 2
    m = r.denominator ## int
    a = (r-q).numerator
    b = a
    # Remaining sum over 0 <= i < count of floor((a*i+b)/m).
    while count > 0
      if a >= m
        total += Rational.new(count)*(count-1) / 2 * (a / m)
        a = a % m
      if b >= m
        total += Rational.new(count) * (b / m)
        b = b % m
      height = (Rational.new(a)*count + b).numerator
      if height < m then break
      count = height / m
      b = height % m
      old = m
      m = a
      a = old
    total.numerator

  # At width <= 1 there is at most one interior integer. Beyond
  # that range no length is settled. No loop over the cutoff.
  -> settled_count
    width = @hi - @lo
    n = width.denominator / width.numerator
    left = RoundingInterval.floor_sum(n, @lo)
    right = RoundingInterval.floor_sum(n, 0 - @hi)
    (Rational.new(2)*n + left + right).numerator
