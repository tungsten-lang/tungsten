# Reusable assignment lower bounds under changing edge restrictions.
# Bit j of allowed[i] permits column j for row i (zero based).
# The snapshot is independent of the matching that produced the prices.
# See combinatorics.assignment in the Satori prelude for the arithmetic.
+ AssignmentCertificate
  ro :bound, :dual_objective

  # Set allowed to nil for the complete matrix. A conservative saved bound
  # keeps the same discount from the dual objective after repricing.
  -> new(matrix, allowed, rows, columns, bound = nil)
    Assignment.validate(matrix)
    @n = matrix.size
    @m = matrix[0].size
    if rows.size != @n || columns.size != @m
      raise "assignment price count does not match the matrix"
    @rows = rows.dup
    @columns = columns.dup
    @dual_objective = 0
    @rows.each ->(x)
      raise "integer assignment row price required" if !Assignment.integer?(x)
      @dual_objective += x
    @columns.each ->(y)
      raise "integer assignment column price required" if !Assignment.integer?(y)
      if @n < @m && y > 0
        raise "rectangular assignment needs nonpositive column prices"
      @dual_objective += y
    @bound = bound == nil ? @dual_objective : bound
    if !Assignment.integer?(@bound) || @bound > @dual_objective
      raise "invalid saved assignment bound"
    @costs = []
    matrix.each ->(row) { @costs.push(row.dup) }
    @allowed = allowed == nil ? Array.new(@n, (1 << @m) - 1) : allowed.dup
    validate_masks(@allowed)
    i = 0
    while i < @n
      raise "infeasible assignment prices" if violates?(i, @allowed[i])
      i += 1

  -> row_potential
    @rows.dup

  -> column_potential
    @columns.dup

  -> validate_masks(allowed)
    raise "assignment needs one mask per row" if allowed.size != @n
    allowed.each ->(mask)
      if !Assignment.integer?(mask) || mask < 0 || mask.bit_length > @m
        raise "invalid assignment mask"

  -> violates?(i, mask, prior = 0)
    extra = mask ^ (mask & prior)
    while extra > 0
      bit = extra & -extra
      j = bit.bit_length - 1
      return true if @rows[i] + @columns[j] > @costs[i][j]
      extra ^= bit
    false

  # Deletions can improve a row minimum but cannot invalidate a price.
  # A reopened edge matters even when its row kept the same matched column.
  -> invalidated_rows(allowed)
    validate_masks(allowed)
    result = []
    i = 0
    while i < @n
      result.push(i) if violates?(i, allowed[i], @allowed[i])
      i += 1
    result

  # Return a copy of the saved row prices if they still certify limit.
  -> transfer(allowed, limit)
    validate_masks(allowed)
    raise "integer assignment limit required" if !Assignment.integer?(limit)
    return nil if @bound < limit
    i = 0
    while i < @n
      return nil if violates?(i, allowed[i], @allowed[i])
      i += 1
    @rows.dup

  # An injective reference matching need not be optimal. Only departure
  # may lose its reference edge in the new domain.
  -> matching_cost(allowed, assigned, departure)
    validate_masks(allowed)
    if assigned.size != @n || !Assignment.integer?(departure) || departure < 0 || departure >= @n
      raise "invalid assignment matching or departure"
    seen = 0
    cost = 0
    i = 0
    while i < @n
      j = assigned[i]
      if !Assignment.integer?(j) || j < 0 || j >= @m
        raise "assignment column out of range"
      bit = 1 << j
      raise "duplicate assignment column" if (seen & bit) != 0
      if i != departure && (allowed[i] & bit) == 0
        raise "missing reference edge outside departure"
      seen |= bit
      cost += @costs[i][j]
      i += 1
    cost

  -> row_minimum(i, mask, floor)
    best = nil
    while mask > 0
      bit = mask & -mask
      j = bit.bit_length - 1
      price = @costs[i][j] - @columns[j]
      return nil if price < floor
      best = price if best == nil || price < best
      mask ^= bit
    best

  # Keep columns fixed. Recompute changed rows, including rows that
  # only lost edges. A nil result declines this repair and says nothing
  # about the existence or cost of a solution to the new assignment.
  -> reprice(allowed, assigned, departure, limit)
    raise "integer assignment limit required" if !Assignment.integer?(limit)
    ceiling = matching_cost(allowed, assigned, departure)
    value = @bound
    result = @rows.dup
    k = 0
    while k < @n
      # Process departure first, then each remaining row exactly once.
      i = k == 0 ? departure : (k == departure ? 0 : k)
      j = assigned[i]
      cap = @costs[i][j] - @columns[j]
      floor = limit - ceiling + cap
      best = @rows[i]
      if allowed[i] != @allowed[i]
        best = row_minimum(i, allowed[i], floor)
        return nil if best == nil
      elsif best < floor
        return nil
      # Replace the matched cost by best + its paired column price.
      # After departure, every unprocessed matched edge is still live.
      ceiling += best - cap
      value += best - @rows[i]
      result[i] = best
      k += 1
    return nil if value < limit
    result
