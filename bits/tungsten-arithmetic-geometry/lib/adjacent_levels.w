# Rows and columns are two consecutive Boolean levels, possibly with
# deletions. Cut on one used bit. Crossings match low rows to high columns.
# This is also a bound for the more general recursive matching-cut model.
+ AdjacentLevels
  ro :rows
  ro :cols

  -> new(@rows, @cols)
    if !@rows.is_a?(Integer) || !@cols.is_a?(Integer) || @rows < 0 || @cols < 0
      raise "expected two nonnegative grid dimensions"
    @stride = @cols + 1
    @bounds = i64[(@rows + 1) * @stride]
    r = 1
    while r <= @rows
      s = 1
      while s <= @cols
        if s < r && r <= @cols
          @bounds[r * @stride + s] = @bounds[s * @stride + r]
        else
          best = 0
          a = 1
          while a <= r
            b = 1
            while b <= s
              cost = a < b ? a : b
              value = @bounds[a * @stride + s - b] + @bounds[(r - a) * @stride + b] + cost
              best = value if value > best
              b += 1
            a += 1
          @bounds[r * @stride + s] = best
        s += 1
      r += 1

  -> bound(r, s)
    if !r.is_a?(Integer) || !s.is_a?(Integer) || r < 0 || s < 0 || r > @rows || s > @cols
      raise "grid dimensions outside table"
    @bounds[r * @stride + s]

  # Inductive replay, independent of fill order and the symmetry shortcut.
  # A subsolution alone would give the inequality in the wrong direction.
  -> verified?()
    r = 0
    while r <= @rows
      s = 0
      while s <= @cols
        goal = @bounds[r * @stride + s]
        attained = (r == 0 || s == 0) && goal == 0
        a = 1
        while a <= r
          j = 0
          while j < s
            children = @bounds[a * @stride + j] + @bounds[(r - a) * @stride + s - j]
            if children + a > goal && children + s - j > goal
              return false
            if (children + a == goal && a <= s - j) || (children + s - j == goal && s - j <= a)
              attained = true
            j += 1
          a += 1
        return false if !attained
        s += 1
      r += 1
    true

  # Equality with the full incidence construction proves optimality for
  # these two cardinalities in every ambient dimension.
  -> sharp?(d, k)
    if !d.is_a?(Integer) || !k.is_a?(Integer) || k < 0 || d <= k
      raise "expected a dimension and two consecutive levels"
    x = 1 ## int
    i = 1
    while i <= k
      x = ((x ## int) * (d + 1 - i)) / i
      i += 1
    edges = (x ## int) * (d - k)
    y = edges / (k + 1)
    bound(x,y) == edges
