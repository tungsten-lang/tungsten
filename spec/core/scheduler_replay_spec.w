# spec: compiled -- native, single-executor scheduling and descriptor waits
+ Schedule
  -> .task(label, log, done)
    i = 0
    while i < 5
      log.push(label)
      ccall_nobox("w_goroutine_yield")
      i += 1
    done.send(1)

  -> .sequence(seed)
    log = []
    done = Channel.new(3)
    if ccall_nobox("__w_sched_test_mode", seed ## i64, 100 ## i64) != 0
      raise "test scheduling unavailable"
    go -> Schedule.task(1, log, done)
    go -> Schedule.task(2, log, done)
    go -> Schedule.task(3, log, done)
    done.receive
    done.receive
    done.receive
    log

  -> .wait(handle, done)
    fd = handle ## i64
    answer = ccall_nobox("w_socket_park_until", fd, 1 ## i64, 200 ## i64)
    done.send(answer)

  -> .wait_and_signal(fd, started, done)
    started.send(1)
    Schedule.wait(fd, done)

  -> .close_peer(fd, started)
    started.receive
    # A parked descriptor owns a deadline on this timeline.
    if ccall_nobox("__w_sched_test_mode", 0 ## i64, 0 ## i64) != -1
      raise "reset with pending deadline"
    ccall_nobox("close", fd ## i64)

  -> .peer_close
    fds = stack_alloc(16)
    raise "pipe" if ccall_nobox("pipe", fds) != 0
    fd = raw_load_i32(fds, 0) ## i64
    writer = raw_load_i32(fds, 4) ## i64
    started = Channel.new(1)
    done = Channel.new(1)
    ccall_nobox("__w_sched_test_mode", 19 ## i64, 100 ## i64)
    go -> Schedule.wait_and_signal(fd, started, done)
    go -> Schedule.close_peer(writer, started)
    raise "close lost" if done.receive != 1
    raise "close descriptor" if ccall_nobox("__w_sched_test_event", 0 ## i64) != fd + 1
    # The ready event must have cancelled the deadline before dispatch.
    raise "late timeout" if ccall_nobox("__w_sched_test_event", 1 ## i64) != 0
    ccall_nobox("close", fd)

  -> .probe(ready)
    fds = stack_alloc(16)
    raise "pipe" if ccall_nobox("pipe", fds) != 0
    fd = raw_load_i32(fds, 0) ## i64
    writer = raw_load_i32(fds, 4) ## i64
    done = Channel.new(1)
    # EOF makes the read end synchronously ready. A UDP packet may
    # still be in flight when the synthetic clock reaches the deadline.
    if ready
      ccall_nobox("close", writer)
    ccall_nobox("__w_sched_test_mode", 8 ## i64, 100 ## i64)
    go -> Schedule.wait(fd, done)
    answer = done.receive
    latest = ccall_nobox("__w_sched_test_event", 0 ## i64)
    earlier = ccall_nobox("__w_sched_test_event", 1 ## i64)
    raise "duplicate wake" if earlier != 0
    raise "wake cause" if answer != (ready ? 1 : 0)
    raise "descriptor" if latest != (ready ? fd + 1 : 0 - fd - 1)
    ccall_nobox("close", fd)
    if !ready
      ccall_nobox("close", writer)

a = Schedule.sequence(37)
b = Schedule.sequence(37)
c = Schedule.sequence(41)
raise "seed" if a != b || a == c || a.size() != 15
i = 0
while i < 8
  Schedule.probe(false)
  Schedule.probe(true)
  Schedule.peer_close()
  i += 1
fifo = Schedule.sequence(0)
raise "FIFO" if fifo != [1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3]
<< "PASS scheduler replay"
