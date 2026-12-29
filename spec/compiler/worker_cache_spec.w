# spec: compiled -- dynamic calls before and after an indirect suspension
+ LeftWorker
  -> tag
    11
  -> pause
    ccall_nobox("w_goroutine_yield")
    3

+ RightWorker
  -> tag
    17
  -> pause
    ccall_nobox("w_goroutine_yield")
    5

+ Steal
  -> .scratch
    buf = StringBuffer(8) ## reuse
    buf << "x"
    raise "reuse slot not reset" if buf.to_s() != "x"

  -> .run(left, right, done)
    Tungsten.noinline!
    i = 0 ## i64
    changes = 0 ## i64
    while i < 1000
      obj = (i & 1) == 0 ? left : right
      before = ccall_nobox("w_rt_get_p_current")
      a = obj.tag()
      delta = obj.pause()
      b = obj.tag()
      after = ccall_nobox("w_rt_get_p_current")
      raise "stale worker cache" if a != b || a + delta != ((i & 1) == 0 ? 14 : 22)
      Steal.scratch()
      changes += 1 if after != before
      i += 1
    done.send(changes)

  -> .start(done)
    go -> Steal.run(LeftWorker.new(), RightWorker.new(), done)

ccall("w_scheduler_start", 4)
done = Channel.new(16)
i = 0
while i < 16
  Steal.start(done)
  i += 1
count = 0
i = 0
while i < 16
  count += done.receive
  i += 1
ccall("w_scheduler_stop")
# The worker assignment is nondeterministic. The IR test also verifies
# that each dispatch resolves its cache even when a run has no steals.
<< "PASS worker dispatch [count]"
