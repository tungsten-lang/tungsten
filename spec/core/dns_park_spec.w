# spec: compiled -- parked native resolver jobs on the loopback interface
+ Resolve
  -> .bind(done)
    server = UDPSocket.new().bind("localhost", 0)
    port = server.local_port
    server.close()
    done.send(port)

  -> .lookup(done)
    addresses = Dns.lookup("localhost", 2000)
    ok = addresses != nil && addresses[0].size() + addresses[1].size() > 0
    done.send(ok ? 1 : 0)

  -> .burst(count)
    done = Channel.new(count + 1)
    go -> Resolve.lookup(done)
    i = 0
    while i < count
      go -> Resolve.bind(done)
      i += 1
    i = 0
    while i <= count
      raise "loopback lookup" if done.receive <= 0
      i += 1

Resolve.burst(80)
ccall("w_scheduler_start", 2)
Resolve.burst(80)
ccall("w_scheduler_stop")
<< "PASS parked DNS"
