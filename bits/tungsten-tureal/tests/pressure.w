# Same completed intervals feed both controllers. Delay the next update
# with a sleeping thread and issue only a clear, leaving the GPU slack.
use ../lib/dynamic_resolution
GC.enable
raise "Device" if !ccall("w_tu_open","Frame intervals",1024,680,false)
begin
  timing = Tureal:DynamicResolution.new
  marked = Tureal:DynamicResolution.new
  late = 0
  free = 0
  measured = 0
  46.times ->(i)
    sleep(~0.025)
    ccall("w_tu_begin",0x0b2532ff)
    ccall("w_tu_end")
    ms = ccall("w_tu_interval_ms")
    pending = ccall("w_tu_backlog")
    raise "Initial interval" if i == 0 && ms != 0
    next if i == 0
    wait = ccall("w_tu_last_wait")
    raise "Invalid timing [i] [ms] [pending] [wait]" if ms <= 0 || pending < -1 || pending > 8 || wait >= 0
    cost = ccall("w_tu_flush_ms")+ccall("w_tu_throttle_ms")+ccall("w_tu_present_ms")
    raise "Phase accounting" if cost > ms+~0.001
    late += 1 if ms > ~18.5
    free += 1 if pending == 0
    measured += 1 if pending >= 0
    timing.observe(ms)
    marked.observe(ms,pending)
  raise "Timing control" if timing.percent != 83
  if measured > 0
    raise "No idle sample" if free < 43
    raise "Dropped scale with spare capacity" if marked.percent != 100
  else
    raise "Timing fallback" if marked.percent != timing.percent
  << "PASS [late] late intervals, [free] without prior work, timing [timing.percent]%, tracked [marked.percent]%"
ensure
  ccall("w_tu_close")
