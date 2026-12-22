# Reusable assignment lower bounds under changing edge restrictions.
# Bit j of allowed[i] permits column j for row i. A dense matrix is
# copied. An AssignmentEdges view borrows its fixed graph and numbering.
# The snapshot is independent of the matching that produced the prices.
# See combinatorics.assignment in the Satori prelude for the arithmetic.
+ AssignmentCertificate
  ro :bound, :dual_objective, :pages, :growth

  # Persistent sparse snapshots share already frozen vectors and insulate
  # callers that supply mutable ones. No change can reach an older version.
  -> .persistent(edges, allowed, rows, columns, bound = nil, previous = nil)
    AssignmentCertificate.new(edges, allowed, rows, columns, bound, previous, true)

  # Save only changed blocks of four rows. The substituted row belongs
  # to the snapshot, never to the caller's mutable working vector.
  -> .persistent_rows(edges, allowed, rows, columns, bound = nil, previous = nil, departure = nil, forced = nil)
    AssignmentCertificate.new(edges, allowed, rows, columns, bound, previous, true, [departure, forced])

  -> .immutable_vector(values)
    return values if ccall("w_frozen_p", values)
    copy = values.dup
    ccall("w_freeze", copy)

  # Set allowed to nil for the complete matrix. A conservative saved bound
  # keeps the same discount from the dual objective after repricing.
  # A preceding certificate on this same sparse view can discharge
  # individual inequalities, never the objective or the domain checks.
  -> new(matrix, allowed, rows, columns, bound = nil, previous = nil, persistent = false, override = nil)
    paged = override != nil
    departure = paged ? override[0] : nil
    forced = paged ? override[1] : nil
    @pages = nil
    @growth = nil
    if matrix.class_name == "AssignmentCertificate"
      # A branch can only be built through a checked parent. There is
      # no public constructor flag that trusts a caller-supplied union.
      state = matrix.checked_growth(allowed, bound, departure, forced)
      @edges = state[0]
      @allowed = state[1]
      @growth = state[2]
      @pages = @allowed if matrix.pages != nil
      @proven = @allowed
      @persistent = true
      @first = @edges.first
      @n = @edges.height
      @m = @edges.width
      @rows = matrix.row_potential
      @columns = matrix.column_potential
      @bound = matrix.bound
      @dual_objective = matrix.dual_objective
      return nil
    raise "row blocks require a persistent certificate" if paged && !persistent
    @first = 0
    @edges = nil
    if matrix.class_name == "AssignmentEdges"
      @edges = matrix
      @n = matrix.height
      @m = matrix.width
      @first = matrix.first
    else
      Assignment.validate(matrix)
      @n = matrix.size
      @m = matrix[0].size
      @costs = []
      matrix.each ->(row) { @costs.push(row.dup) }
    if rows.size != @n || columns.size != @m + @first
      raise "assignment price count does not match the matrix"
    @persistent = persistent
    if persistent
      raise "persistent certificates require a fixed sparse view" if @edges == nil
      @rows = AssignmentCertificate.immutable_vector(rows)
      @columns = AssignmentCertificate.immutable_vector(columns)
    else
      @rows = rows.dup
      @columns = columns.dup
    @dual_objective = 0
    @rows.each ->(x)
      raise "integer assignment row price required" if !Assignment.integer?(x)
      @dual_objective += x
    j = @first
    while j < @columns.size
      y = @columns[j]
      j += 1
      raise "integer assignment column price required" if !Assignment.integer?(y)
      if @n < @m && y > 0
        raise "rectangular assignment needs nonpositive column prices"
      @dual_objective += y
    @bound = bound == nil ? @dual_objective : bound
    if !Assignment.integer?(@bound) || @bound > @dual_objective
      raise "invalid saved assignment bound"
    rising = nil
    if paged
      allowed = @edges.domains if allowed == nil
      validate_masks(allowed, departure, forced)
      if previous != nil && previous.class_name != "AssignmentCertificate"
        raise "expected a preceding sparse assignment certificate"
      rising = previous == nil ? nil : previous.rising_columns(@edges, @columns)
      @pages = row_blocks(allowed, previous, departure, forced)
      @allowed = @pages
    elsif allowed == nil
      @allowed = @edges == nil ? Array.new(@n, (1 << @m) - 1) : @edges.domains
      ccall("w_freeze", @allowed) if persistent
    elsif persistent
      @allowed = AssignmentCertificate.immutable_vector(allowed)
    else
      @allowed = allowed.dup
    validate_masks(@allowed) if !paged
    pending = @allowed
    if previous != nil && !paged
      if @edges == nil || previous.class_name != "AssignmentCertificate"
        raise "expected a preceding sparse assignment certificate"
      if persistent
        rising = previous.rising_columns(@edges, @columns)
      else
        pending = previous.pending_masks(@edges, @allowed, @rows, @columns)
    i = 0
    while i < @n
      mask = paged ? @pages[i >> 2][i & 3] : pending[i]
      mask = previous.pending_row(i, mask, @rows[i], rising) if rising != nil
      if mask != 0
        if @edges == nil || (previous != nil && (mask & (mask - 1)) == 0)
          raise "infeasible assignment prices" if violates?(i, mask)
        elsif @edges.row_minimum(i, mask, @columns, @rows[i]) == nil
          raise "infeasible assignment prices"
      i += 1
    @proven = @allowed
    @extended = false

  # The directory and every block are frozen before publication.
  # Copy a block at most once, even when several of its rows change.
  -> row_blocks(allowed, previous, departure, forced)
    old = previous == nil ? nil : previous.pages
    if old == nil
      blocks = []
      i = 0
      while i < @n
        block = []
        while i < @n && block.size < 4
          block.push(i == departure ? forced : allowed[i])
          i += 1
        blocks.push(ccall("w_freeze", block))
      return ccall("w_freeze", blocks)
    updated_masks(old, allowed, departure, forced, true, false)[1]

  # Replacing masks starts from a validated snapshot on this graph.
  # Unioning at fixed prices additionally checks each newly added cell.
  -> updated_masks(old, allowed, departure, forced, paged, growing)
    blocks = nil
    last = -1
    i = 0
    while i < @n
      mask = i == departure ? forced : allowed[i]
      prior = paged ? old[i >> 2][i & 3] : old[i]
      if growing
        mask |= prior
        if mask != prior && violates?(i, mask ^ prior)
          return [@edges, old, nil]
      if mask != prior
        blocks = old.dup if blocks == nil
        if paged
          b = i >> 2
          if b != last
            ccall("w_freeze", blocks[last]) if last >= 0
            blocks[b] = old[b].dup
            last = b
          blocks[b][i & 3] = mask
        else
          blocks[i] = mask
      i += 1
    return [@edges, old, false] if blocks == nil
    ccall("w_freeze", blocks[last]) if last >= 0
    [@edges, ccall("w_freeze", blocks), true]

  # assignment.inherit. Only a previously certified cell with both
  # prices unchanged or decreased is reusable. Never retain the parent.
  -> rising_columns(edges, columns)
    if @edges == nil || edges != @edges
      raise "assignment evidence belongs to a different graph"
    rising = 0
    j = @first
    while j < @columns.size
      rising |= 1 << j if columns[j] > @columns[j]
      j += 1
    rising

  -> pending_row(i, mask, price, rising)
    return mask if price > @rows[i]
    known = mask & (@pages == nil ? @proven[i] : @pages[i >> 2][i & 3])
    (mask ^ known) | (known & rising)

  -> pending_masks(edges, allowed, rows, columns)
    rising = rising_columns(edges, columns)
    pending = allowed.dup
    i = 0
    while i < @n
      pending[i] = pending_row(i, allowed[i], rows[i], rising)
      i += 1
    pending

  -> row_potential
    @persistent ? @rows : @rows.dup

  -> column_potential
    @persistent ? @columns : @columns.dup

  # Compare the current restriction with a single substituted row.
  # Never retain the caller's live array.
  -> same_domain?(allowed, departure, mask)
    return false if allowed.size != @n || departure < 0 || departure >= @n
    i = 0
    while i < @n
      saved = @pages == nil ? @allowed[i] : @pages[i >> 2][i & 3]
      return false if saved != (i == departure ? mask : allowed[i])
      i += 1
    true

  -> validate_masks(allowed, departure = nil, forced = nil)
    raise "assignment needs one mask per row" if allowed.size != @n
    if departure != nil || forced != nil
      if !Assignment.integer?(departure) || departure < 0 || departure >= @n || forced == nil
        raise "invalid assignment mask override"
    i = 0
    while i < @n
      mask = i == departure ? forced : allowed[i]
      if !Assignment.integer?(mask) || mask < 0 || mask.bit_length > @m + @first
        raise "invalid assignment mask"
      if @edges != nil && !@edges.contains?(i, mask)
        raise "assignment mask contains a missing edge"
      i += 1

  -> cell_cost(i, j)
    @edges == nil ? @costs[i][j] : @edges.cost(i, j)

  -> violates?(i, mask, prior = 0)
    extra = mask ^ (mask & prior)
    while extra > 0
      bit = extra & -extra
      j = bit.bit_length - 1
      return true if @rows[i] + @columns[j] > cell_cost(i, j)
      extra ^= bit
    false

  # Deletions can improve a row minimum but cannot invalidate a price.
  # A reopened edge matters even when its row kept the same matched column.
  -> invalidated_rows(allowed)
    validate_masks(allowed)
    result = []
    i = 0
    while i < @n
      prior = @pages == nil ? @proven[i] : @pages[i >> 2][i & 3]
      result.push(i) if violates?(i, allowed[i], prior)
      i += 1
    result

  # Persistent transfers return the frozen prices. Ordinary snapshots
  # retain the original copy-on-output behavior.
  # Optional accumulation is local to this snapshot. It never changes
  # the original masks used to determine which rows must be repriced.
  -> transfer(allowed, limit, remember = false, departure = nil, forced = nil)
    raise "use extend on persistent certificates" if @persistent && remember
    validate_masks(allowed, departure, forced)
    raise "integer assignment limit required" if !Assignment.integer?(limit)
    return nil if @bound < limit
    i = 0
    changed = false
    while i < @n
      mask = i == departure ? forced : allowed[i]
      prior = @pages == nil ? @proven[i] : @pages[i >> 2][i & 3]
      extra = mask ^ (mask & prior)
      if extra != 0
        return nil if violates?(i, extra)
        changed = true
      i += 1
    if remember && changed
      # assignment.extend. Publish only after every row succeeds.
      if !@extended
        @proven = @allowed.dup
        @extended = true
      i = 0
      while i < @n
        @proven[i] |= (i == departure ? forced : allowed[i])
        i += 1
    row_potential

  # Branch the coverage without modifying this certificate. Keep the
  # original snapshot for repricing, which depends on its original masks.
  -> extend(allowed, limit, departure = nil, forced = nil)
    raise "expected a persistent certificate" if !@persistent
    return nil if transfer(allowed, limit, false, departure, forced) == nil
    return extend_once(allowed, limit, departure, forced) if @pages != nil
    union = nil
    i = 0
    while i < @n
      mask = i == departure ? forced : allowed[i]
      next_mask = @allowed[i] | mask
      if next_mask != @allowed[i]
        union = @allowed.dup if union == nil
        union[i] = next_mask
      i += 1
    return self if union == nil
    # Inherit checked cells through the ordinary constructor. New cells
    # are independently rechecked when materializing a wider domain.
    AssignmentCertificate.persistent(@edges, ccall("w_freeze", union), @rows, @columns, @bound, self)

  # assignment.extend. Validate the new cells exactly once. A failed
  # candidate contains only the parent's certified masks and is discarded.
  -> extend_once(allowed, limit, departure = nil, forced = nil)
    branch = AssignmentCertificate.new(self, allowed, nil, nil, limit, nil, true, [departure, forced])
    return nil if branch.growth == nil
    branch.growth ? branch : self

  -> checked_growth(allowed, limit, departure, forced)
    raise "expected a persistent certificate" if !@persistent
    validate_masks(allowed, departure, forced)
    raise "integer assignment limit required" if !Assignment.integer?(limit)
    return [@edges, @allowed, nil] if @bound < limit
    updated_masks(@allowed, allowed, departure, forced, @pages != nil, true)

  # An injective reference matching need not be optimal. Only departure
  # may lose its reference edge in the new domain.
  -> matching_cost(allowed, assigned, departure, forced = nil)
    validate_masks(allowed, forced == nil ? nil : departure, forced)
    if assigned.size != @n || !Assignment.integer?(departure) || departure < 0 || departure >= @n
      raise "invalid assignment matching or departure"
    seen = 0
    cost = 0
    i = 0
    while i < @n
      j = assigned[i]
      if !Assignment.integer?(j) || j < @first || j >= @m + @first
        raise "assignment column out of range"
      bit = 1 << j
      raise "duplicate assignment column" if (seen & bit) != 0
      if i != departure && (allowed[i] & bit) == 0
        raise "missing reference edge outside departure"
      seen |= bit
      cost += cell_cost(i, j)
      i += 1
    cost

  -> row_minimum(i, mask, floor)
    return @edges.row_minimum(i, mask, @columns, floor) if @edges != nil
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
  -> reprice(allowed, assigned, departure, limit, forced = nil)
    raise "integer assignment limit required" if !Assignment.integer?(limit)
    ceiling = matching_cost(allowed, assigned, departure, forced)
    value = @bound
    result = @persistent ? nil : @rows.dup
    k = 0
    while k < @n
      # Process departure first, then each remaining row exactly once.
      i = k == 0 ? departure : (k == departure ? 0 : k)
      j = assigned[i]
      cap = cell_cost(i, j) - @columns[j]
      floor = limit - ceiling + cap
      best = @rows[i]
      mask = i == departure && forced != nil ? forced : allowed[i]
      saved = @pages == nil ? @allowed[i] : @pages[i >> 2][i & 3]
      if mask != saved
        best = row_minimum(i, mask, floor)
        return nil if best == nil
      elsif best < floor
        return nil
      # Replace the matched cost by best + its paired column price.
      # After departure, every unprocessed matched edge is still live.
      ceiling += best - cap
      value += best - @rows[i]
      if best != @rows[i]
        result = @rows.dup if result == nil
        result[i] = best
      k += 1
    return nil if value < limit
    return @rows if result == nil
    @persistent ? ccall("w_freeze", result) : result
