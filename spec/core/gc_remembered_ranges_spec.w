# spec: compiled
# Each promoted object is the sole owner of its next young payload.
# Exercise several full ranges, a partial tail and repeated reuse of
# mark buffers for both ordinary and remembered work.
+ RangeOwner
  rw :value
  -> new(@value)
    nil

-> fill_range(owners, generation)
  i = 0
  while i < owners.size
    owners[i].value = RangeOwner.new([i + generation, "young-" + i.to_s])
    i += 1
  nil

-> check_range(owners, generation)
  i = 0
  while i < owners.size
    pair = owners[i].value.value
    raise "lost edge at [i]" if pair[0] != i + generation || pair[1] != "young-" + i.to_s
    i += 1
  nil

GC.enable
owners = []
while owners.size < 16897
  owners.push(RangeOwner.new(nil))
GC.major
round = 0
while round < 5
  fill_range(owners, round)
  GC.minor
  GC.wait_sweep
  check_range(owners, round)
  GC.major
  GC.wait_sweep
  check_range(owners, round)
  round += 1
<< "PASS remembered ranges"
