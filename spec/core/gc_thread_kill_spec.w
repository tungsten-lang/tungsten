# spec: compiled -- tests the native collector with cancelled threads
# A killed thread never reaches the end of its entry function. It must leave
# the collector all the same, or the next collection scans its unmapped stack,
# and it must not die owning a lock.
-> check(name, condition)
  if condition
    << "PASS " + name
  else
    << "FAIL " + name
    exit 1

-> kill_and_join(thread)
  sleep(~0.02)
  thread.kill()
  thread.join()

GC.enable

-> check_collections
  i = 0
  while i < 8
    sleeper = Thread.new -> sleep(30)
    kill_and_join(sleeper)
    GC.major
    GC.wait_sweep
    i += 1
  true
check("thread.kill.collect", check_collections())

buffered = Channel.new(1)
receiver = Thread.new -> buffered.receive()
kill_and_join(receiver)
check("thread.kill.buffered_receive", buffered.try_send(5) && buffered.receive() == 5)

held = Mutex.new()
owner = Thread.new ->
  held.lock()
  sleep(30)
kill_and_join(owner)
check("thread.kill.mutex", held.try_lock())

unbuffered = Channel.new(0)
waiter = Thread.new -> unbuffered.receive()
kill_and_join(waiter)
check("thread.kill.unbuffered_receive", !unbuffered.try_send(5))

future = Future.async ->
  sleep(30)
sleep(~0.02)
future.cancel("stop")
GC.major
check("future.cancel.collect", future.cancelled?())
