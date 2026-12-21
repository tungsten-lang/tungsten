use ../lib/detail
policy = Tureal:Detail.new(12)
policy.add(45,40)
policy.add(46,20)
raise "switch" if policy.select(40) != 0 || policy.select(39) != 1 || policy.select(19) != 2
raise "hysteresis" if policy.select(43,1) != 1 || policy.select(45,1) != 0 || policy.select(21,2) != 2
raise "skip levels" if policy.select(19,0) != 2 || policy.select(45,2) != 0
[~1.0,~0.5,~2.0,~0.25].each ->(scale) policy.place(scale)
policy.prepare(32)
raise "mixed" if policy.active != [0,1,2] || policy.choices[0] != 1 || policy.choices[1] != 2 || policy.choices[2] != 0 || policy.choices[3] != 2
policy.prepare(42)
raise "unstable" if policy.choices[0] != 1 || policy.choices[1] != 2
policy.replace(2,-~0.25)
policy.prepare(42)
raise "in-place resize" if policy.active != [1,2] || policy.choices[0] != 1 || policy.choices[2] != 2
policy.replace(2,~2.0)
[-1,4].each ->(index)
  failed = false
  begin
    policy.replace(index,1)
  rescue error
    failed = true
  raise "invalid placement" if !failed
policy.prepare(42,false)
raise "reference" if policy.active != [0]
policy.prepare(42)
raise "re-enabled" if policy.choices[0] != 0 || policy.choices[1] != 1
policy.prepare(32)
policy.insert(1,~1.0)
policy.prepare(42)
raise "Inserted detail shifts history" if policy.choices.size != 5 || policy.choices[0] != 1 || policy.choices[1] != 0 || policy.choices[2] != 2
policy.clear
policy.prepare(9)
raise "single" if policy.choices.size != 1 || policy.active != [2]
[[45,5],[44,20],[44,21],[44,0]].each ->(bad)
  failed = false
  begin
    policy.add(bad[0],bad[1])
  rescue error
    failed = true
  raise "bad threshold" if !failed
<< "PASS detail thresholds, hysteresis, placement order, resets and reference mode"
