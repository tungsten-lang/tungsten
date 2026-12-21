in Tureal

# Times are consecutive wall intervals in ms. Include simulation and
# driver calls in "work". Markers indicate prior incomplete frames at
# swap time. They don't measure the execution time of individual passes.
+ FrameSample
  ro :index, :total, :work, :flush, :sleep_ms, :present, :pending, :percent, :offscreen

  -> new(@index,@total,@flush,@sleep_ms,@present,@pending,@percent,wait)
    @offscreen = wait >= 0
    @present = wait if @offscreen
    @work = [~0.0,@total-@flush-@sleep_ms-@present].max

+ FrameTrace
  ro :frames, :held, :median, :p95, :misses, :queued, :peak

  -> new
    @frames = []
    @held = false
    @count = 0
    @median = ~0.0
    @p95 = ~0.0
    @queued = 0
    @misses = 0
    @peak = nil

  -> toggle
    @held = !@held if @frames.size > 0

  -> record(total,flush,sleep_ms,present,pending,percent,wait)
    return if @held || !(total > 0)
    @count += 1
    row = FrameSample.new(@count,total,flush,sleep_ms,present,pending,percent,wait)
    if @frames.size == 120
      old = @frames.shift
      @misses -= 1 if old.total*30 > 1000
      @queued -= 1 if old.pending > 0
      @peak = nil if @peak == old
    @frames.push(row)
    @misses += 1 if total*30 > 1000
    @queued += 1 if pending > 0
    if @peak == nil
      @peak = row
      @frames.each ->(f) @peak = f if f.total > @peak.total
    @peak = row if total >= @peak.total
    sorted = @frames.map(->(f) f.total).sort
    @median = sorted[(sorted.size-1) / 2]
    @p95 = sorted[(sorted.size*95-1) / 100]

  -> select(column)
    return @peak if column < 0 || column >= @frames.size
    @frames[column]
