in Tureal

# Mac window frames wait for a deadline just before swap. Use the
# time between those requests to advance animation. The previous swap
# and event poll, plus remaining limiter slack, belong at the beginning
# of the interval. The current tail belongs to the next step. A real
# stall is still counted once.
+ SwapClock
  -> new
    @previous = nil

  -> step_ms(interval,present,backlog)
    # With no queue markers the device may pace inside EndDrawing.
    if backlog < 0 || present < 0 || (interval > 0 && interval < present)
      @previous = nil
      return interval
    prior = @previous
    @previous = present
    return interval if prior == nil || interval <= 0
    interval-present+prior

# Smooth small deadline errors without discarding elapsed time. Carry
# at most 2 ms across frames and repay a quarter of the balance per step.
# Sustained overload, queue buildup and long pauses pass through directly.
+ AnimationClock
  ro :balance

  -> new
    @balance = ~0.0

  -> advance(elapsed,backlog)
    period = ~1000.0 / 60
    if elapsed <= 0
      @balance = ~0.0
      return elapsed
    prior = @balance
    @balance = ~0.0
    if backlog == 0 && (elapsed-period).abs <= ~4.0
      error = elapsed-period+prior
      @balance = [[error*~0.75,-~2.0].max,~2.0].min
    step = elapsed+prior-@balance
    if step <= 0
      @balance = prior
      return elapsed
    step

# Rolling intervals include time spent waiting for presentation. The three
# phase measurements time CPU work and driver calls, without a GPU fence.
+ FrameStats
  ro :samples, :median, :p95, :shadow, :color, :stream, :size

  -> new
    clear()

  -> clear
    @samples = []
    @size = 0
    @median = ~0.0
    @p95 = ~0.0
    @shadow = ~0.0
    @color = ~0.0
    @stream = ~0.0

  -> record(interval,stream,shadow,color)
    return if interval <= 0
    @size += 1
    @samples.shift if @samples.size >= 120
    @samples.push(interval)
    if @size <= 4 || @size%10 == 0
      sorted = @samples.sort
      @median = sorted[(sorted.size-1) / 2]
      @p95 = sorted[(sorted.size*95+99) / 100-1]
    k = @size == 1 ? ~1.0 : ~0.15
    @stream += k*(stream-@stream)
    @shadow += k*(shadow-@shadow)
    @color += k*(color-@color)

# Feedback for the one-frame Metal pipeline. The CPU can finish the
# current submission before the previous trace has completed. Use its
# actual GPU duration and wait, excluding the window's intentional sleep.
+ TraceScale
  ro :percent, :automatic

  -> new(start = 100,automatic = true)
    @automatic = automatic
    raise "Invalid render scale" if ![60,70,80,90,100].include?(start)
    @percent = start
    reset()

  -> reset
    @pressure = 0
    @spare = 0

  -> cycle
    if @automatic
      @automatic = false
      @percent = 60
    elsif @percent < 100
      @percent += 20
    else
      @automatic = true
    reset()

  -> sample(gpu,wait)
    return if !@automatic || gpu <= 0
    if gpu > ~16.1 || wait > ~4.0
      @pressure += 1
      @spare = [0,@spare-6].max
      if @pressure >= 8 && @percent > 60
        # A small overrun often only needs one intermediate step.
        # A long wait at 80% may still describe queued work from a
        # heavier camera pose. Try 70% before going to the floor.
        drop = @percent >= 90 && (gpu >= ~19.5 || wait > ~4.0) ? 20 : 10
        @percent = [60,@percent-drop].max
        reset()
      return
    @pressure -= 1 if @pressure > 0
    return if @percent == 100
    # Estimate the cost of the larger pixel count. Require sustained
    # headroom before reallocation so a camera cut cannot oscillate.
    next_scale = @percent+10
    if gpu*next_scale*next_scale < ~13.25*@percent*@percent && wait < ~1.0
      @spare += 1
    else
      @spare = [0,@spare-2].max
    if @spare >= 90
      @percent = next_scale
      reset()
