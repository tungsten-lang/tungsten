# spec: compiled -- tests the native collector and scheduler
# A collection that starts on a goroutine must scan the goroutine's stack and
# the stack of the thread that runs it, which ends where the scheduler left it.
-> tag(i)
  "a string on the heap, not in the slab, for the number " + i.to_s

-> churn
  i = 0
  while i < 2000
    [i, tag(i)]
    i += 1
  nil

-> collect
  GC.major
  GC.wait_sweep
  churn()

# `kept` and `text` are reachable from this frame alone while the goroutine
# collects.
-> check_from_goroutine(seed)
  kept = [seed, tag(seed)]
  text = tag(seed + 1)
  out = Channel.new(1)
  go ->
    own = [seed + 2, tag(seed + 2)]
    collect()
    out.send(own)
  got = out.recv()
  raise "goroutine lost its own value" if got[0] != seed + 2 || got[1] != tag(seed + 2)
  raise "goroutine collection lost the thread's values" if kept[1] != tag(seed) || text != tag(seed + 1)

# The other way round: the goroutine is suspended while the thread collects.
-> check_from_thread(seed)
  ready = Channel.new(1)
  resume = Channel.new(1)
  done = Channel.new(1)
  go ->
    own = [seed, tag(seed)]
    ready.send(1)
    resume.recv()
    done.send(own[1])
  ready.recv()
  collect()
  resume.send(1)
  raise "collection lost a suspended goroutine's value" if done.recv() != tag(seed)

enabled_in_goroutine = Channel.new(1)
go ->
  GC.enable
  enabled_in_goroutine.send(1)
enabled_in_goroutine.recv()

[10, 20, 30].each ->(seed)
  check_from_goroutine(seed)
  check_from_thread(seed)
<< "PASS collection with goroutines"
