# spec: compiled -- native cooperative and one-worker event loops
# Keep the queue runnable after sending a loopback datagram. Without a
# nonblocking poll between dispatches the reader sees all 4096 yields.
# Only one executor touches the progress array in each mode.
+ Ready
  -> .receive(server, progress, results)
    packet = server.recv()
    turns = packet == "ready" ? progress[0] : 4096
    progress.push(1)
    if results != nil
      results.send(turns)
    else
      Ready.check(turns)

  -> .transmit(client, progress, results)
    client.send("ready")
    i = 0 ## i64
    while i < 4096 && progress.size() == 1
      i += 1
      progress[0] = i
      ccall_nobox("w_goroutine_yield")
    results.send(0) if results != nil

  -> .check(turns)
    raise "starved UDP receiver" if turns >= 4096
    << "PASS ready socket"

  -> .probe(results)
    server = UDPSocket.new().bind("127.0.0.1", 0)
    server.set_timeout(2000)
    client = UDPSocket.new().connect("127.0.0.1", server.local_port)
    progress = [0]
    go -> Ready.receive(server, progress, results)
    go -> Ready.transmit(client, progress, results)
    if results != nil
      Ready.check(results.receive + results.receive)

# Channel-driven dispatch, worker dispatch, then the end-of-main drain.
Ready.probe(Channel.new(2))
ccall("w_scheduler_start", 1)
Ready.probe(Channel.new(2))
ccall("w_scheduler_stop")
Ready.probe(nil)
