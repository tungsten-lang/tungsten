in Tureal

# Presentation is paced to 60 Hz. Count missed frames in windows rather
# than reacting to one hitch. Try higher quality only after sustained
# headroom. Failed upgrades lengthen the wait before the next attempt.
+ DynamicResolution
  ro :percent, :fast

  -> new(@fast = false)
    @steps = @fast ? [100,83,67,58,50] : [100,83,75,67]
    @level = 0
    @percent = 100
    @stable = 0
    @retry = 4
    @trial = false
    @observed = 0
    @late = 0
    @pressure = 0
    @warmup = 8

  # A late frame with no outstanding graphics work may have been
  # delayed by simulation or input. Keep its resolution. For devices
  # without markers (-1) retain the original timing-only policy.
  -> observe(ms,pending = -1)
    return if !(ms > 0 && ms < 250)
    if @warmup > 0
      @warmup -= 1
      return
    @observed += 1
    if ms > ~18.5
      @late += 1
      @pressure += 1 if pending != 0
      @pressure += 1 if pending > 0 && ms > ~33.333333
    elsif pending >= 2
      @pressure += 1
    # In Fast mode only, sustained overload can exhaust the window's
    # allowance early. Never accelerate upgrades or skip the warm-up.
    urgent = @fast && @observed >= 12 && @pressure >= 6 && @level+1 < @steps.size
    return if @observed < 30 && !urgent
    before = @level
    if @trial
      @retry = @pressure >= 6 ? [16,@retry*2].min : 4
      @trial = false
    if @pressure >= 6
      @level += 1 if @level+1 < @steps.size
      @stable = 0
    elsif @late <= 1 && @pressure <= 1
      @stable += 1
      if @stable >= @retry && @level > 0
        @level -= 1
        @stable = 0
        @trial = true
    else
      @stable = 0
    @observed = 0
    @late = 0
    @pressure = 0
    if @level != before
      @percent = @steps[@level]
      @warmup = 8
    @stable = 0 if @level == 0
