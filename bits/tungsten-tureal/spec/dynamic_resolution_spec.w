use ../lib/dynamic_resolution

policy = Tureal:DynamicResolution.new
8.times ->(i) policy.observe(80)
policy.observe(500)
policy.observe(-1)
policy.observe(0)
30.times ->(i) policy.observe(i < 5 ? 80 : ~16.67)
raise "Single stall lowered resolution" if policy.percent != 100
[83,75,67].each_with_index ->(target,k)
  8.times ->(i) policy.observe(20) if k > 0
  30.times ->(i) policy.observe(i < 6 ? 20 : ~16.67)
  raise "Sustained load [target]" if policy.percent != target
68.times ->(i) policy.observe(25)
raise "Lower bound" if policy.percent != 67
119.times ->(i) policy.observe(16)
raise "Early upgrade" if policy.percent != 67
policy.observe(16)
raise "No recovery" if policy.percent != 75
38.times ->(i) policy.observe(21)
raise "Rollback" if policy.percent != 67
247.times ->(i) policy.observe(16)
raise "Did not back off" if policy.percent != 67
policy.observe(16)
raise "No retry" if policy.percent != 75
400.times ->(i) policy.observe(16)
raise "No return to native" if policy.percent != 100
<< "PASS bounded dynamic resolution, hitch tolerance, recovery and failed upgrade backoff"
policy = Tureal:DynamicResolution.new
68.times ->(i) policy.observe(51,0)
raise "Idle GPU reduced quality" if policy.percent != 100
30.times ->(i) policy.observe(i < 2 ? 45 : 16,1)
raise "Two isolated misses" if policy.percent != 100
30.times ->(i) policy.observe(i < 3 ? 45 : 16,1)
raise "Severe backlog" if policy.percent != 83
38.times ->(i) policy.observe(16,2)
raise "Growing queue" if policy.percent != 75
128.times ->(i) policy.observe(16,0)
raise "No recovery after backlog" if policy.percent != 83
<< "PASS queue pressure, idle GPU, missed refreshes and recovery"
fast = Tureal:DynamicResolution.new(true)
38.times ->(i) fast.observe(60,0)
raise "False pressure" if fast.percent != 100
[83,67,58,50].each_with_index ->(pct,i)
  8.times ->(j) fast.observe(45,1) if i > 0
  before = fast.percent
  11.times ->(j) fast.observe(45,1)
  raise "Early descent" if fast.percent != before
  fast.observe(45,1)
  raise "Fast step" if fast.percent != pct
38.times ->(j) fast.observe(45,1)
raise "Fast floor" if fast.percent != 50
120.times ->(j) fast.observe(16,0)
raise "Fast recovery" if fast.percent != 58
<< "PASS Fast overload response, bounded scale and full recovery window"
