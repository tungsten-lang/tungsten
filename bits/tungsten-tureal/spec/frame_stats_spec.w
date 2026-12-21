use ../lib/frame_stats
s = Tureal:FrameStats.new
s.record(0,0,0,0)
raise "zero interval" if s.size != 0
130.times ->(i) s.record(i+1,~2.5,~1.0,~0.5)
raise "history" if s.samples.size != 120 || s.samples.first != 11 || s.samples.last != 130
raise "order stats" if s.median != 70 || s.p95 != 124
raise "phases" if s.stream != ~2.5 || s.shadow != ~1.0 || s.color != ~0.5
s.clear
raise "clear" if s.samples.size != 0 || s.size != 0 || s.p95 != 0
<< "PASS bounded interval history, percentiles, phase timing and reset"

clock = Tureal:SwapClock.new
raise "Startup" if clock.step_ms(0,1,0) != 0
raise "Slow swap" if clock.step_ms(20,5,0) != 16
raise "Fast swap" if clock.step_ms(12,1,0) != 16
raise "Blocked swap" if clock.step_ms(56,41,0) != 16
raise "Lost stall" if clock.step_ms(5,1,0) != 45
raise "Timing fallback" if clock.step_ms(18,15,-1) != 18
raise "Reacquisition" if clock.step_ms(17,1,0) != 17
raise "New deadline" if clock.step_ms(18,3,0) != 16
# The split limiter includes slack after EndDrawing. That time is a
# part of the swap tail when recovering cadence from frame intervals.
clock = Tureal:SwapClock.new
clock.step_ms(~16.67,~1.12,0)
raise "Unused swap reserve" if (clock.step_ms(~16.67,~1.15,0)-~16.64).abs > ~0.0001
raise "Reserve overrun" if (clock.step_ms(~20.0,~4.5,0)-~16.65).abs > ~0.0001
<< "PASS swap request cadence, limiter slack, late work and fallback"

motion = Tureal:AnimationClock.new
target = ~1000.0 / 60
raise "Startup interval" if motion.advance(0,0) != 0
elapsed = ~0.0
advanced = ~0.0
300.times ->(i)
  actual = target+(i%2 == 0 ? ~0.8 : -~0.8)
  dt = motion.advance(actual,0)
  raise "Unfiltered jitter" if (dt-target).abs > ~0.21
  elapsed += actual
  advanced += dt
  raise "Drift" if (elapsed-advanced-motion.balance).abs > ~0.00001
60.times ->(i)
  actual = i < 30 ? ~19.0 : ~14.0
  elapsed += actual
  advanced += motion.advance(actual,0)
  raise "Unbounded lag" if (elapsed-advanced).abs > ~2.00001
advanced += motion.advance(60,0)
raise "Pause recovery" if (advanced-elapsed-60).abs > ~0.00001 || motion.balance != 0
raise "Backlog" if motion.advance(20,2) != 20 || motion.advance(18,-1) != 18
<< "PASS bounded animation lag, alternating jitter, elapsed time, overload and queue recovery"

scale = Tureal:TraceScale.new
scale.sample(78,48)
40.times -> scale.sample(10,0)
raise "Transient" if scale.percent != 100 || !scale.automatic
8.times -> scale.sample(18,1)
raise "Modest pressure" if scale.percent != 90
8.times -> scale.sample(17,1)
raise "Overload" if scale.percent != 80
8.times -> scale.sample(13,6)
raise "Wait" if scale.percent != 70
8.times -> scale.sample(13,6)
raise "Floor" if scale.percent != 60
90.times -> scale.sample(10,0)
raise "Insufficient headroom" if scale.percent != 60
89.times -> scale.sample(5,0)
raise "Recovery too soon" if scale.percent != 60
scale.sample(5,0)
raise "Recovery" if scale.percent != 70
90.times -> scale.sample(8,0)
raise "Recovery to 80" if scale.percent != 80
90.times -> scale.sample(8,0)
raise "Recovery to 90" if scale.percent != 90
90.times -> scale.sample(8,0)
raise "Native" if scale.percent != 100
[60,80,100].each ->(manual)
  scale.cycle
  100.times -> scale.sample(25,9)
  raise "Manual scale" if scale.automatic || scale.percent != manual
scale.cycle
raise "Auto scale" if !scale.automatic || scale.percent != 100
flight = Tureal:TraceScale.new(80)
raise "Flight budget" if flight.percent != 80
8.times -> flight.sample(22,1)
raise "Intermediate step" if flight.percent != 70
heavy = Tureal:TraceScale.new
8.times -> heavy.sample(22,1)
raise "Severe pressure" if heavy.percent != 80
native = Tureal:TraceScale.new(100,false)
120.times -> native.sample(25,10)
raise "Native lock" if native.automatic || native.percent != 100
native.cycle
raise "Resume adaptation" if !native.automatic
8.times -> native.sample(25,10)
raise "Pressure after native" if native.percent != 80
<< "PASS hardware resolution, transient misses, sustained pressure, measured recovery and manual override"
