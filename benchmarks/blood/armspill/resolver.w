# See resolver.rb for the delayed getaddrinfo implementation.
# The first batch measures service progress, the second cancels queued
# and running lookups, and the last verifies recovery.
+ QueueProbe
  -> .resolve(done, budget)
    deadline = budget > 0 ? ccall_nobox("w_rt_deadline_ticks_after_ms", budget ## i64) : 0
    fd = ccall_nobox("w_socket_connect_fd_until", "localhost", 80 ## i64, deadline ## i64)
    raise "unexpected connect" if fd != -1
    done.send(1)

  -> .start(done, budget)
    go -> QueueProbe.resolve(done, budget)

  -> .sentinel(done)
    done.send(0)

  -> .run(count, budget)
    done = Channel.new(count + 1)
    i = 0
    while i < count
      QueueProbe.start(done, budget)
      i += 1
    go -> QueueProbe.sentinel(done)
    start = clock()
    i = 0
    while i <= count
      item = done.receive
      elapsed = ((clock() - start) * ~1000000.0) ## i64
      << "[count] [budget] [item] [elapsed]"
      i += 1

QueueProbe.run(16, 0)
QueueProbe.run(16, 3)
# Keep the process alive until late completions have been reclaimed.
QueueProbe.run(4, 0)
