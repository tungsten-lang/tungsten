in Tureal

# The orthographic projection spans the same number of world units at any
# depth. Select by the projected length of one model unit at each scale.
+ Detail
  ro :slots, :thresholds, :choices, :active

  -> new(slot)
    @slots = [slot]
    @thresholds = []
    @scales = []
    clear()

  -> add(slot,below)
    raise "Duplicate detail slot" if @slots.include?(slot)
    raise "Up to eight detail levels" if @slots.size >= 8
    raise "Expected descending positive pixel thresholds" if !(below > 0) || (@thresholds.size > 0 && below >= @thresholds.last)
    @slots.push(slot)
    @thresholds.push(below.to_f)
    @density = nil

  -> clear
    @scales.clear
    @active = []
    @choices = nil
    @density = nil

  -> place(scale)
    @scales.push(scale.abs)
    @density = nil

  -> insert(index,scale)
    n = @scales.size
    raise "Invalid detail index" if index < 0 || index > n
    @scales.insert(index,scale.abs)
    @density = nil
    # Keep hysteresis attached to the existing objects when a new
    # placement becomes visible between them.
    if @choices != nil && @choices.size == n
      shifted = u8[n+1]
      i = 0
      while i < n
        shifted[i < index ? i : i+1] = @choices[i]
        i += 1
      @choices = shifted
    else
      @choices = nil

  -> replace(index,scale)
    raise "Invalid detail index" if index < 0 || index >= @scales.size
    return if @scales[index] == scale.abs
    @scales[index] = scale.abs
    @density = nil

  # When approaching a threshold from the small side, retain the cheaper
  # mesh until its projected scale grows 10% past that boundary.
  -> select(pixels,previous = 0)
    level = 0
    while level < @thresholds.size
      limit = @thresholds[level]
      limit *= ~1.1 if level < previous
      break if pixels >= limit
      level += 1
    level

  -> prepare(density,enabled = true)
    return if @density == density && @enabled == enabled
    n = @scales.size
    n = 1 if n == 0
    if @choices == nil || @choices.size != n
      @choices = u8[n]
    @active.clear
    bits = 0
    i = 0
    while i < n
      pixels = @scales.size == 0 ? density : density*@scales[i]
      level = enabled ? select(pixels,@choices[i]) : 0
      @choices[i] = level
      bits = bits | (1 << level)
      i += 1
    @slots.size.times ->(level)
      @active.push(level) if (bits & (1 << level)) != 0
    @density = density
    @enabled = enabled
