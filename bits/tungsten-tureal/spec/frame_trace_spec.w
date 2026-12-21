use ../lib/frame_trace

t = Tureal:FrameTrace.new
t.toggle
t.record(0,0,0,0,-1,100,-1)
raise "Empty trace" if t.held || t.frames.size != 0 || t.select(-1) != nil
t.record(100,4,8,12,2,83,-1)
t.record(70,1,8,3,1,75,-1)
118.times ->(i) t.record(16,0,1,0,0,67,-1)
f = t.select(0)
raise "Peak" if t.peak != f || f.work != 76 || f.pending != 2 || f.percent != 83 || f.offscreen
raise "Stats" if t.queued != 2 || t.misses != 2 || t.median != 16 || t.p95 != 16
t.toggle
t.record(200,0,0,0,0,67,-1)
raise "Held" if t.peak != f || t.frames.last.index != 120
t.toggle
t.record(19,0,0,0,-1,100,11)
raise "Retire" if t.peak.index != 2 || t.select(120) != t.peak || t.misses != 1 || t.queued != 1
g = t.select(119)
raise "Offscreen" if !g.offscreen || g.work != 8 || g.present != 11
120.times ->(i) t.record(i+1,0,0,0,0,100,-1)
raise "Range" if t.frames.size != 120 || t.median != 60 || t.p95 != 114 || t.misses != 87 || t.queued != 0
<< "PASS frame interval accounting, previous queue, rollover, inspection and hold"
