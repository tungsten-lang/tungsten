# A finite competitor keeps the run queue busy after a loopback datagram
# is sent. Record how many explicit yields precede the receiver's return.
+ Ready
  -> .receive(server, progress)
    if server.recv() != "ready"
      exit(2)
    progress.push(progress[0])

  -> .send(client, progress)
    client.send("ready")
    i = 0 ## i64
    while i < 4096 && progress.size() == 1
      i += 1
      progress[0] = i
      ccall_nobox("w_goroutine_yield")

  -> .finish(quiet, progress)
    quiet.recv()
    if progress.size() != 2
      exit(3)
    << progress[1]

server = UDPSocket.new().bind("127.0.0.1", 0)
server.set_timeout(2000)
client = UDPSocket.new().connect("127.0.0.1", server.local_port)
quiet = UDPSocket.new().bind("127.0.0.1", 0)
quiet.set_timeout(100)
progress = [0]
go -> Ready.receive(server, progress)
go -> Ready.send(client, progress)
go -> Ready.finish(quiet, progress)
