# Pipe operations yield to the Ruby scheduler while waiting for the
# opposite endpoint. A read may return fewer bytes than the caller asked
# for. RbFiles implements the buffering rules of each Ruby read method.
+ RbPipeEnd
  rw :peer, :pending, :listener, :socket_info
  ro :path, :fd

  -> new(@vm, @fd)
    @path = "/dev/fd/" + @fd.to_s
    rb_set_cloexec(@fd, 1) if @fd >= 0
    @closed = false
    @listener = false
    @socket_info = nil
    @pending = ""
    @peer = nil

  -> closed?
    @closed

  -> close
    return nil if @closed
    @closed = true
    rb_close_fd(@fd) if @fd >= 0
    nil

  -> stat
    return nil if @closed || @fd < 0
    rb_descriptor_stat(@path, @fd)

  -> flush
    nil

  -> event?(flag)
    @vm.raise_exc("IOError", "closed stream") if @closed
    # Pipes have no out-of-band data.
    return false if flag == 2
    if @fd < 0
      return ready?(flag == 4)
    mask = flag | 24
    (rb_poll_fd(@fd, flag, 0) & mask) != 0

  -> ready?(writing)
    @vm.raise_exc("IOError", "stream closed in another thread") if @closed
    if @fd < 0
      return true if @peer != nil && @peer.closed?()
      return writing ? @peer.pending.size < 65536 : @pending.size > 0
    rb_poll_fd(@fd, writing ? 4 : 1, 0) != 0

  -> read_some(limit, nonblock)
    @vm.raise_exc("Errno::ENOTCONN", "Socket is not connected") if @listener
    while !ready?(false)
      return :wait_readable if nonblock
      @vm.tasks.pause(~0.001)
    if @fd < 0
      return nil if @pending.size == 0
      n = limit < @pending.size ? limit : @pending.size
      data = @pending.slice(0, n)
      @pending = @pending.slice(n, @pending.size - n)
      return data
    bits = rb_read_fd(@fd, limit)
    return nil if bits == 0
    wvalue_from_bits(bits)

  -> write(data, nonblock = false)
    pos = 0
    while pos < data.size
      while !ready?(true)
        return pos == 0 ? :wait_writable : pos if nonblock
        @vm.tasks.pause(~0.001)
      @vm.signals.broken_pipe() if (@fd < 0 && @peer.closed?()) || (@fd >= 0 && (rb_poll_fd(@fd, 4, 0) & 24) != 0)
      # Bound a write to the POSIX minimum PIPE_BUF after POLLOUT.
      n = data.size - pos
      n = 512 if n > 512
      if @fd < 0
        @peer.pending += data.slice(pos, n)
        pos += n
      else
        if @socket_info != nil
          portion = pos == 0 ? data : data.slice(pos, n)
          written = rb_net_send(@fd, wvalue_bits(portion), n, 0, 0, 0, 0, 0)
          @vm.signals.broken_pipe() if written == -32
        else
          written = rb_write_fd(@fd, wvalue_bits(data), pos, n)
        @vm.raise_exc("IOError", "pipe write failed") if written <= 0
        pos += written
    pos
