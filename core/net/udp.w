# blade/udp — UDP for QUIC and DNS, on core's UDPSocket (nonblocking, on Tungsten's event loop).

# [SOL_SOCKET, SO_RCVBUF] for setsockopt(2).
on macos
  -> udp_rcvbuf_opt
    [0xffff, 0x1002]
on linux
  -> udp_rcvbuf_opt
    [1, 8]

+ Udp
  # Receive calls that failed although the socket had signalled it was readable: a pending
  # socket error, in practice an ICMP "port unreachable" for what we sent.
  ro :errs

  # ip: [a, b, c, d]
  -> new(ip, port)
    @sock = UDPSocket.new.connect(ip_string(ip), port)
    @buf = ByteArray.new(65536)
    @errs = 0
    # A QUIC download arrives in bursts faster than packets are decrypted: with the default
    # receive buffer (~786 KB on macOS) the kernel drops the excess, which the server sees
    # as congestion. Ask for 4 MiB.
    begin
      v = ByteArray.new(4)
      v[2] = 0x40
      fd = @sock.handle() ## i64
      ptr = ccall_nobox("w_array_data_ptr", v) ## i64
      lo = udp_rcvbuf_opt()
      ccall_nobox("setsockopt", fd, lo[0] ## i64, lo[1] ## i64, ptr, 4 ## i64)
    rescue e
      nil

  -> send(b)
    @sock.send(b)

  # One datagram as a ByteArray, or nil when none arrives within ms milliseconds (ms <= 0:
  # only what is already queued). A non-blocking recv(2) into a reusable buffer; when the
  # queue is empty the thread parks on the socket until it is readable or the time is up.
  -> recv(ms)
    begin
      fd = @sock.handle() ## i64
      ptr = ccall_nobox("w_array_data_ptr", @buf) ## i64
      n = ccall_nobox("recv", fd, ptr, 65536 ## i64, 0 ## i64) ## i64
      if n < 0 && ms > 0
        dl = ccall_nobox("__w_deadline_ticks_after_ms", ms ## i64) ## i64
        ready = ccall_nobox("w_socket_park_until", fd, 1 ## i64, dl) ## i64
        n = ccall_nobox("recv", fd, ptr, 65536 ## i64, 0 ## i64) ## i64
        # readable, yet nothing to read: the socket had an error to report
        @errs += 1 if n < 0 && ready != 0
      return nil if n < 0
      return bslice(@buf, 0, n)
    rescue e
      return nil

  # The same through core's UDPSocket#recv_bytes, which tells "the peer's port is
  # unreachable" (an ICMP error for what we sent) from "nothing arrived": errs counts those.
  # It allocates per call, so it is for the first exchange of a connection only.
  -> recv_checked(ms)
    return recv(0) if ms <= 0
    @sock.set_timeout(ms)
    begin
      return @sock.recv_bytes(65536)
    rescue e
      @errs += 1 if e.to_s.index("refused") != nil
      return nil

  -> close
    @sock.close


# DNS lives in blade/dns (DnsCache over a long-lived DnsResolver).
