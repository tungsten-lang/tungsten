# The pointers in a POSIX addrinfo list are borrowed until freeaddrinfo.
# Copy both sockaddr and canonname before exposing the results to Ruby.
-> rb_net_resolve(host, service, family, kind, protocol, flags) (i64 i64 i64 i64 i64 i64) i64
  node = 0 ## i64
  port = 0 ## i64
  if host != 0
    # Short strings share one TLS scratch slot. Keep a separate copy
    # of the host while obtaining the service pointer.
    node = ccall_nobox("w_string_byte_ptr", host) ## i64
    ccall_nobox("w_sandbox_gate", 0 ## i64, node)
    node = ccall_nobox("strdup", node) ## i64
    return 0 if node == 0
  else
    ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  if service != 0
    port = ccall_nobox("w_string_byte_ptr", service) ## i64
  hints = stack_alloc(56)
  ccall_nobox("memset", hints, 0 ## i64, 56 ## i64)
  ptr_store_u32(hints, flags)
  ptr_store_u32(hints + 4, family)
  ptr_store_u32(hints + 8, kind)
  ptr_store_u32(hints + 12, protocol)
  rc = ccall_nobox("getaddrinfo", node, port, hints, hints + 48) & 0xffffffff
  ccall_nobox("free", node)
  return 0 if rc != 0
  ptr_load_u64(hints + 48) ## i64

-> rb_net_field(info, offset) (i64 i64) i64
  ptr_load_u32(info + offset) ## i64

-> rb_net_next(info) (i64) i64
  ptr_load_u64(info + 40) ## i64

-> rb_net_name(info) (i64) i64
  offset = 32 ## i64
  on macos
    offset = 24
  addr = ptr_load_u64(info + offset) ## i64
  return 0 if addr == 0
  rb_pages_read(addr, 0, ccall_nobox("strlen", addr) ## i64)

-> rb_net_address(info) (i64) i64
  offset = 24 ## i64
  on macos
    offset = 32
  addr = ptr_load_u64(info + offset) ## i64
  length = ptr_load_u32(info + 16) ## i64
  rb_pages_read(addr, 0, length)

-> rb_net_release(info) (i64) i64
  ccall_nobox("freeaddrinfo", info)
  0

# getifaddrs owns all pointers in the list. Copy names and addresses while
# the list is live, including BSD netmasks with a truncated sockaddr.
-> rb_net_interfaces(dummy) (i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  list = stack_alloc(8)
  rc = ccall_nobox("getifaddrs", list) & 0xffffffff
  return 0 if rc != 0
  ptr_load_u64(list) ## i64

-> rb_net_free_interfaces(list) (i64) i64
  ccall_nobox("freeifaddrs", list)
  0

-> rb_net_interface_name(info) (i64) i64
  name = ptr_load_u64(info + 8) ## i64
  rb_pages_read(name, 0, ccall_nobox("strlen", name) ## i64)

-> rb_net_interface_index(info) (i64) i64
  name = ptr_load_u64(info + 8) ## i64
  ccall_nobox("if_nametoindex", name) & 0xffffffff

-> rb_net_interface_next(info) (i64) i64
  ptr_load_u64(info) ## i64

-> rb_net_interface_addr(info, offset) (i64 i64) i64
  addr = ptr_load_u64(info + offset) ## i64
  return 0 if addr == 0
  on macos
    size = raw_load_u8(addr, 0) ## i64
    primary = ptr_load_u64(info + 24) ## i64
    if offset == 32 && primary != 0
      family = raw_load_u8(primary, 1) ## i64
      if family == 2 || family == 30
        full = family == 2 ? 16 : 28
        mask = stack_alloc(32)
        raw_memset(mask, 0, 32)
        raw_memcpy(mask, addr, size < full ? size : full)
        raw_store_u8(mask, 0, full)
        raw_store_u8(mask, 1, family)
        return rb_pages_read(mask, 0, full)
    return 0 if size < 2 || size > 128
    return rb_pages_read(addr, 0, size)
  family = ptr_load_u16(addr) ## i64
  return rb_pages_read(addr, 0, 16) if family == 2
  return rb_pages_read(addr, 0, 28) if family == 10
  return rb_pages_read(addr, 0, 20) if family == 17
  0

-> rb_net_lookup(address, length, flags) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  ptr = ccall_nobox("w_string_byte_ptr", address) ## i64
  buf = stack_alloc(1152)
  ccall_nobox("memset", buf, 0 ## i64, 1152 ## i64)
  rc = ccall_nobox("getnameinfo", ptr, length, buf, 1025 ## i64, buf + 1025, 127 ## i64, flags) & 0xffffffff
  return 0 if rc != 0
  rb_pages_read(buf, 0, 1152)

-> rb_net_hostname(dummy) (i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  buf = stack_alloc(256)
  ccall_nobox("memset", buf, 0 ## i64, 256 ## i64)
  rc = ccall_nobox("gethostname", buf, 255 ## i64) & 0xffffffff
  return 0 if rc != 0
  rb_pages_read(buf, 0, ccall_nobox("strlen", buf) ## i64)

-> rb_net_is_darwin(unused) (i64) i64
  on macos
    return 1
  0

# Network syscalls receive live engine-owned endpoints. Keep sockets
# nonblocking internally so waits can yield to another guest thread.
-> rb_net_prepare(fd) (i64) i64
  nonblock = 2048 ## i64
  on macos
    nonblock = 4
  flags = rb_get_fd_flags(fd, 3)
  if flags < 0 || rb_fcntl3(fd, 4, flags | nonblock) < 0 || rb_set_cloexec(fd, 1) != 0
    error = rb_posix_errno(0)
    rb_close_fd(fd)
    return -error
  fd

-> rb_net_open(family, kind, protocol) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  fd = ccall_nobox("socket", family, kind, protocol) & 0xffffffff
  return -rb_posix_errno(0) if fd == 0xffffffff
  rb_net_prepare(fd)

-> rb_net_pair(family, kind, protocol) (i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  pair = stack_alloc(8)
  rc = ccall_nobox("socketpair", family, kind, protocol, pair) & 0xffffffff
  return -rb_posix_errno(0) if rc != 0
  first = rb_net_prepare(ptr_load_u32(pair) ## i64)
  second = rb_net_prepare(ptr_load_u32(pair + 4) ## i64)
  if first < 0 || second < 0
    rb_close_fd(first) if first >= 0
    rb_close_fd(second) if second >= 0
    return first < 0 ? first : second
  (first << 24) | second

-> rb_net_endpoint(fd, address, size, connect) (i64 i64 i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  data = ccall_nobox("w_string_byte_ptr", address) ## i64
  if connect != 0
    rc = ccall_nobox("connect", fd, data, size) & 0xffffffff
  else
    rc = ccall_nobox("bind", fd, data, size) & 0xffffffff
  return -rb_posix_errno(0) if rc != 0
  0

-> rb_net_control(fd, arg, shutdown) (i64 i64 i64) i64
  if shutdown != 0
    rc = ccall_nobox("shutdown", fd, arg) & 0xffffffff
  else
    rc = ccall_nobox("listen", fd, arg) & 0xffffffff
  return -rb_posix_errno(0) if rc != 0
  0

-> rb_net_accept(fd) (i64) i64
  child = ccall_nobox("accept", fd, 0 ## i64, 0 ## i64) & 0xffffffff
  return -rb_posix_errno(0) if child == 0xffffffff
  rb_net_prepare(child)

-> rb_net_sockname(fd, peer) (i64 i64) i64
  buf = stack_alloc(136)
  ptr_store_u32(buf + 128, 128 ## u32)
  if peer == 1
    rc = ccall_nobox("getpeername", fd, buf, buf + 128) & 0xffffffff
  else
    rc = ccall_nobox("getsockname", fd, buf, buf + 128) & 0xffffffff
  return 0 if rc != 0
  length = ptr_load_u32(buf + 128) ## i64
  return 0 if length > 128
  rb_pages_read(buf, 0, length)

-> rb_net_getopt(fd, level, option) (i64 i64 i64) i64
  buf = stack_alloc(264)
  ptr_store_u32(buf + 256, 256 ## u32)
  rc = ccall_nobox("getsockopt", fd, level, option, buf, buf + 256) & 0xffffffff
  return 0 if rc != 0
  length = ptr_load_u32(buf + 256) ## i64
  return 0 if length > 256
  rb_pages_read(buf, 0, length)

-> rb_net_setopt(fd, level, option, data, size) (i64 i64 i64 i64 i64) i64
  ptr = ccall_nobox("w_string_byte_ptr", data) ## i64
  rc = ccall_nobox("setsockopt", fd, level, option, ptr, size) & 0xffffffff
  return -rb_posix_errno(0) if rc != 0
  0

-> rb_net_service(port, protocol) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  swapped = ((port & 255) << 8) | ((port >> 8) & 255)
  proto = ccall_nobox("w_string_byte_ptr", protocol) ## i64
  result = ccall_nobox("getservbyport", swapped, proto) ## i64
  return 0 if result == 0
  name = ptr_load_u64(result) ## i64
  rb_pages_read(name, 0, ccall_nobox("strlen", name) ## i64)

-> rb_net_send(fd, data, length, flags, address, size, controls, nctrl) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  # Let the VM translate EPIPE and deliver the Ruby signal handler.
  on linux
    flags |= 0x4000  # MSG_NOSIGNAL
  buf = stack_alloc(128)
  if size != 0
    ptr = ccall_nobox("w_string_byte_ptr", address) ## i64
    ccall_nobox("memcpy", buf, ptr, size)
  payload = ccall_nobox("w_string_byte_ptr", data) ## i64
  if nctrl > 0
    msg = stack_alloc(56)
    iov = stack_alloc(16)
    rb_net_message(payload, length, msg, iov)
    if size > 0
      ptr_store_u64(msg, buf)
      ptr_store_u32(msg + 8, size)
    # Every control contains a header longer than an inline string.
    control = ccall_nobox("w_string_byte_ptr", controls) ## i64
    ptr_store_u64(msg + 32, control)
    ptr_store_u32(msg + 40, nctrl)
    sent = ccall_nobox("sendmsg", fd, msg, flags) ## i64
  elsif size == 0
    sent = ccall_nobox("send", fd, payload, length, flags) ## i64
  else
    sent = ccall_nobox("sendto", fd, payload, length, flags, buf, size) ## i64
  return -rb_posix_errno(0) if sent < 0
  sent

# A single iovec and an optional SCM_RIGHTS message. No descriptor
# numbers from a Ruby string are ever sent or adopted as handles.
-> rb_net_message(data, size, msg, iov) (i64 i64 i64 i64) i64
  ccall_nobox("memset", msg, 0 ## i64, 56 ## i64)
  ptr_store_u64(iov, data)
  ptr_store_u64(iov + 8, size)
  ptr_store_u64(msg + 16, iov)
  ptr_store_u32(msg + 24, 1 ## u32)
  0

-> rb_net_rights(fd, source) (i64 i64) i64
  ccall_nobox("w_sandbox_gate", 0 ## i64, 0 ## i64)
  msg = stack_alloc(56)
  iov = stack_alloc(16)
  byte = stack_alloc(8)
  ptr_store_u64(byte, 0 ## u64)
  control = stack_alloc(24)
  ccall_nobox("memset", control, 0 ## i64, 24 ## i64)
  rb_net_message(byte, 1, msg, iov)
  off = 8 ## i64
  level = 1 ## i64
  on macos
    off = 4
    level = 65535
  ptr_store_u64(msg + 32, control)
  ptr_store_u32(msg + 40, (off * 2 + 8) ## u32)
  if source >= 0
    ptr_store_u32(control, (off + 12) ## u32)
    ptr_store_u32(control + off, level ## u32)
    ptr_store_u32(control + off + 4, 1 ## u32)
    ptr_store_u32(control + off + 8, source ## u32)
    rc = ccall_nobox("sendmsg", fd, msg, 0 ## i64) ## i64
    return -rb_posix_errno(0) if rc < 0
    return 0
  rc = ccall_nobox("recvmsg", fd, msg, 0 ## i64) ## i64
  return -rb_posix_errno(0) if rc < 0
  length = ptr_load_u32(control) ## i64
  return -22 if rc == 0 || length < off + 12 || length > 24
  return -22 if ptr_load_u32(control + off) != level || ptr_load_u32(control + off + 4) != 1
  received = ptr_load_u32(control + off + 8) ## i64
  if length >= off + 16
    rb_close_fd(ptr_load_u32(control + off + 12) ## i64)
  if rb_set_cloexec(received, 1) != 0
    rb_close_fd(received)
    return -9
  received

-> rb_net_peer_ids(fd) (i64) i64
  data = stack_alloc(16)
  on macos
    rc = ccall_nobox("getpeereid", fd, data + 4, data + 8) & 0xffffffff
  on linux
    ptr_store_u32(data + 12, 12 ## u32)
    rc = ccall_nobox("getsockopt", fd, 1 ## i64, 17 ## i64, data, data + 12) & 0xffffffff
  return 0 if rc != 0
  rb_pages_read(data, 4, 8)

# Keep the actual sender address and payload together. The prefix stores
# errno and socklen, followed by sockaddr_storage and the returned bytes.
-> rb_net_receive(fd, size, flags, capacity) (i64 i64 i64 i64) i64
  prefix = capacity + 144
  buf = ccall_nobox("malloc", size + prefix + 1) ## i64
  return 0 if buf == 0
  raw_memset(buf, 0, prefix)
  msg = stack_alloc(56)
  iov = stack_alloc(16)
  rb_net_message(buf + prefix, size, msg, iov)
  if capacity > 0
    ptr_store_u64(msg + 32, buf + 144)
    ptr_store_u32(msg + 40, capacity)
  ptr_store_u64(msg, buf + 8)
  ptr_store_u32(msg + 8, 128 ## u32)
  got = ccall_nobox("recvmsg", fd, msg, flags) ## i64
  if got < 0
    ptr_store_u32(buf, rb_posix_errno(0) ## u32)
    got = 0
  else
    ptr_store_u32(buf + 4, ptr_load_u32(msg + 8))
    offset = 48 ## i64
    on macos
      offset = 44
    ptr_store_u32(buf + 136, ptr_load_u32(msg + 40))
    ptr_store_u32(buf + 140, ptr_load_u32(msg + offset))
  got = size if got > size
  ccall_nobox("w_rt_string_take", buf, got + prefix)

+ RbSocketNative
  -> new(@vm, @files)
    @darwin = rb_net_is_darwin(0) == 1

  -> register(mod, key, arity)
    fn = ->(receiver, args, kw, block)
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
      dispatch(key, args)
    @vm.singleton_class_of(mod).methods[key] = RbMethod.new(key, [[:splat, nil]], nil, nil, mod, fn)

  -> install
    mod = RbModule.new("SocketNative")
    register(mod, "resolve", 6)
    register(mod, "lookup", 2)
    register(mod, "hostname", 0)
    register(mod, "interfaces", 0)
    register(mod, "open", 4)
    register(mod, "pair", 4)
    register(mod, "bind", 2)
    register(mod, "connect", 2)
    register(mod, "accept", 2)
    register(mod, "listen", 2)
    register(mod, "shutdown", 2)
    register(mod, "sockname", 2)
    register(mod, "getopt", 3)
    register(mod, "setopt", 4)
    register(mod, "check", 2)
    register(mod, "service", 2)
    register(mod, "send_data", 5)
    register(mod, "receive", 5)
    register(mod, "send_io", 2)
    register(mod, "recv_io", 3)
    register(mod, "peer_ids", 1)
    mod.constants["DARWIN"] = @darwin
    mod

  -> number(value)
    @vm.rb_to_int(value, @vm.top_env)

  -> string(value)
    @vm.require_string(value, @vm.top_env).data

  -> c_string(value)
    return nil if value == nil
    data = string(value)
    @vm.raise_exc("ArgumentError", "string contains null byte") if data.include?(rb_byte_string(0))
    data + rb_byte_string(0)

  -> interfaces
    first = rb_net_interfaces(0)
    @vm.raise_exc("SocketError", "getifaddrs failed") if first == 0
    result = []
    begin
      item = first
      while item != 0
        name = RbString.new(wvalue_from_bits(rb_net_interface_name(item)))
        row = [name, rb_net_interface_index(item), rb_net_field(item, 16)]
        offset = 24
        while offset <= 40
          data = rb_net_interface_addr(item, offset)
          row.push(data == 0 ? nil : RbString.new(wvalue_from_bits(data), RB_ENC_BINARY))
          offset += 8
        result.push(row)
        item = rb_net_interface_next(item)
    ensure
      rb_net_free_interfaces(first)
    result

  -> resolve(args)
    host = c_string(args[0])
    service = c_string(args[1])
    family = number(args[2])
    kind = number(args[3])
    protocol = number(args[4])
    flags = number(args[5])
    first = rb_net_resolve(host == nil ? 0 : wvalue_bits(host), service == nil ? 0 : wvalue_bits(service), family, kind, protocol, flags)
    @vm.raise_exc("SocketError", "getaddrinfo: name or service not known") if first == 0
    result = []
    begin
      info = first
      while info != 0
        name = rb_net_name(info)
        canonical = name == 0 ? nil : RbString.new(wvalue_from_bits(name))
        address = RbString.new(wvalue_from_bits(rb_net_address(info)), RB_ENC_BINARY)
        result.push([address, rb_net_field(info, 4), rb_net_field(info, 8), rb_net_field(info, 12), canonical])
        info = rb_net_next(info)
    ensure
      rb_net_release(first)
    result

  -> endpoint(klass, fd, info)
    @vm.raise_exc("TypeError", "expected IO subclass") if !klass.is_a?(RbClass) || !klass.subclass_of?(@vm.c_io)
    handle = RbPipeEnd.new(@vm, fd)
    io = @files.attach_child(klass, nil, handle, nil, "r+", [RB_ENC_BINARY, nil, true], @vm.top_env)
    handle.socket_info = info
    io.ivars["__socket__"] = true
    io

  -> check(rc)
    return rc if rc >= 0
    err = -rc
    shared = {1 => "EPERM", 2 => "ENOENT", 4 => "EINTR", 9 => "EBADF", 13 => "EACCES", 22 => "EINVAL", 24 => "EMFILE", 32 => "EPIPE"}
    darwin = {35 => "EAGAIN", 36 => "EINPROGRESS", 37 => "EALREADY", 38 => "ENOTSOCK", 39 => "EDESTADDRREQ", 40 => "EMSGSIZE", 42 => "ENOPROTOOPT", 43 => "EPROTONOSUPPORT", 45 => "EOPNOTSUPP", 47 => "EAFNOSUPPORT", 48 => "EADDRINUSE", 49 => "EADDRNOTAVAIL", 51 => "ENETUNREACH", 53 => "ECONNABORTED", 54 => "ECONNRESET", 56 => "EISCONN", 57 => "ENOTCONN", 60 => "ETIMEDOUT", 61 => "ECONNREFUSED", 65 => "EHOSTUNREACH", 102 => "EOPNOTSUPP"}
    linux = {11 => "EAGAIN", 88 => "ENOTSOCK", 89 => "EDESTADDRREQ", 90 => "EMSGSIZE", 92 => "ENOPROTOOPT", 93 => "EPROTONOSUPPORT", 95 => "EOPNOTSUPP", 97 => "EAFNOSUPPORT", 98 => "EADDRINUSE", 99 => "EADDRNOTAVAIL", 101 => "ENETUNREACH", 103 => "ECONNABORTED", 104 => "ECONNRESET", 106 => "EISCONN", 107 => "ENOTCONN", 110 => "ETIMEDOUT", 111 => "ECONNREFUSED", 113 => "EHOSTUNREACH", 114 => "EALREADY", 115 => "EINPROGRESS"}
    code = shared[err] || (@darwin ? darwin[err] : linux[err])
    @vm.raise_exc(code == nil ? "SystemCallError" : "Errno::" + code, "socket operation failed (errno " + err.to_s + ")")

  # cmsghdr uses 4-byte alignment on Darwin and sizeof(size_t) on Linux.
  # Only the VM constructs the header, including its length and padding.
  -> word32(value)
    rb_byte_string(value & 255) + rb_byte_string((value >> 8) & 255) + rb_byte_string((value >> 16) & 255) + rb_byte_string((value >> 24) & 255)

  -> read32(bytes, pos)
    bytes.byte_at(pos) | (bytes.byte_at(pos + 1) << 8) | (bytes.byte_at(pos + 2) << 16) | (bytes.byte_at(pos + 3) << 24)

  -> controls(entries)
    @vm.raise_exc("TypeError", "expected control messages") if !entries.is_a?(Array)
    return "" if entries.size == 0
    alignment = @darwin ? 4 : 8
    out = StringBuffer()
    size = 0
    entries.each ->(entry)
      if !entry.is_a?(Array) || entry.size != 3
        @vm.raise_exc("ArgumentError", "invalid control message")
      level = number(entry[0]) & 0xffffffff
      kind = number(entry[1]) & 0xffffffff
      data = ""
      if level == (@darwin ? 65535 : 1) && kind == 1
        files = entry[2]
        @vm.raise_exc("TypeError", "expected IO objects for SCM_RIGHTS") if !files.is_a?(Array)
        files.each ->(io)
          if !io.is_a?(RbObject) || !io.klass.subclass_of?(@vm.c_io)
            @vm.raise_exc("TypeError", "expected IO")
          data += word32(@files.live_descriptor(io, @vm.top_env))
      else
        data = string(entry[2])
      length = alignment + 8 + data.size
      pad = (alignment - length % alignment) % alignment
      size += length + pad
      @vm.raise_exc("ArgumentError", "control messages too large") if size > 1048576
      out << word32(length)
      out << word32(0) if !@darwin
      out << word32(level)
      out << word32(kind)
      out << data
      pad.times -> out << rb_byte_string(0)
    out.to_s

  -> decode_controls(bytes, length, keep_rights)
    alignment = @darwin ? 4 : 8
    header = alignment + 8
    result = []
    # Only parse the kernel-written control region. Close discarded rights
    # immediately, including when the caller did not request descriptor IO.
    pos = 144
    limit = pos + length
    descriptors = []
    while pos + header <= limit
      total = read32(bytes, pos)
      break if total < header || pos + total > limit
      level = read32(bytes, pos + alignment)
      kind = read32(bytes, pos + alignment + 4)
      data = bytes.slice(pos + header, total - header)
      if level == (@darwin ? 65535 : 1) && kind == 1
        files = []
        i = 0
        while i + 4 <= data.size
          fd = read32(data, i)
          if keep_rights && rb_set_cloexec(fd, 1) == 0
            descriptors.push([fd, files])
          else
            rb_close_fd(fd)
          i += 4
        result.push([level, kind, files]) if keep_rights
      else
        result.push([level, kind, RbString.new(data, RB_ENC_BINARY)])
      pos += ((total + alignment - 1) / alignment) * alignment
    i = 0
    begin
      while i < descriptors.size
        entry = descriptors[i]
        i += 1
        entry[1].push(@files.received_file(entry[0], @vm.c_io, nil, @vm.top_env))
    ensure
      while i < descriptors.size
        rb_close_fd(descriptors[i][0])
        i += 1
    result

  -> socket_op(key, args)
    if key == "open" || key == "pair"
      family = number(args[1])
      kind = number(args[2])
      protocol = number(args[3])
      @vm.raise_exc("Errno::EAFNOSUPPORT", "unsupported socket family") if family != 1 && family != 2 && family != (@darwin ? 30 : 10)
      @vm.raise_exc("Errno::EPROTONOSUPPORT", "unsupported socket type") if kind != 1 && kind != 2 && kind != 5
      info = [family, kind, protocol]
      if key == "open"
        return endpoint(args[0], check(rb_net_open(family, kind, protocol)), info)
      pair = check(rb_net_pair(family, kind, protocol))
      return [endpoint(args[0], pair >> 24, info), endpoint(args[0], pair & 0xffffff, info)]
    io = args[0]
    @vm.raise_exc("Errno::ENOTSOCK", "not a socket") if !io.is_a?(RbObject) || !io.ivars["__socket__"]
    handle = io.ivars["__file__"]
    @vm.raise_exc("IOError", "closed stream") if io.ivars["__fd__"] == nil || handle.closed?()
    fd = handle.fd
    case key
    when "bind", "connect"
      address = string(args[1])
      @vm.raise_exc("ArgumentError", "invalid sockaddr") if address.size < 2 || address.size > 128
      rc = rb_net_endpoint(fd, wvalue_bits(address), address.size, key == "connect" ? 1 : 0)
      if key == "connect" && rc == (@darwin ? -36 : -115)
        return RbSym.new("wait_writable")
      return check(rc)
    when "listen", "shutdown"
      check(rb_net_control(fd, number(args[1]), key == "shutdown" ? 1 : 0))
      handle.listener = true if key == "listen"
      return 0
    when "send_data"
      data = string(args[1])
      flags = number(args[2])
      address = args[3] == nil ? "" : string(args[3])
      @vm.raise_exc("ArgumentError", "invalid sockaddr") if address.size > 128
      control = controls(args[4])
      sent = rb_net_send(fd, wvalue_bits(data), data.size, flags, wvalue_bits(address), address.size, wvalue_bits(control), control.size)
      return RbSym.new("wait_writable") if sent == (@darwin ? -35 : -11)
      return check(sent)
    when "receive"
      length = number(args[1])
      @vm.raise_exc("ArgumentError", "invalid length") if length < 0 || length > 0x7fffffff
      capacity = number(args[3])
      @vm.raise_exc("ArgumentError", "invalid control length") if capacity < 0 || capacity > 1048576
      result = rb_net_receive(fd, length, number(args[2]), capacity)
      @vm.raise_exc("NoMemoryError", "socket receive buffer") if result == 0
      bytes = wvalue_from_bits(result)
      error = bytes.byte_at(0)
      return RbSym.new("wait_readable") if error == (@darwin ? 35 : 11)
      check(-error) if error != 0
      len = bytes.byte_at(4)
      @vm.raise_exc("SocketError", "invalid address length") if len > 128
      clen = read32(bytes, 136)
      @vm.raise_exc("SocketError", "invalid control length") if clen > capacity
      messages = decode_controls(bytes, clen, rb_truthy?(args[4]))
      start = 144 + capacity
      payload = RbString.new(bytes.slice(start, bytes.size - start), RB_ENC_BINARY)
      return [payload, RbString.new(bytes.slice(8, len), RB_ENC_BINARY), read32(bytes, 140), messages]
    when "send_io"
      source = @files.live_descriptor(args[1], @vm.top_env)
      check(rb_net_rights(fd, source))
      return nil
    when "recv_io"
      while !handle.ready?(false)
        @vm.tasks.pause(~0.001)
      received = check(rb_net_rights(fd, -1))
      return @files.received_file(received, args[1], args[2], @vm.top_env)
    when "peer_ids"
      ids = rb_net_peer_ids(fd)
      @vm.raise_exc("Errno::ENOTCONN", "Not connected") if ids == 0
      return RbString.new(wvalue_from_bits(ids), RB_ENC_BINARY)
    when "accept"
      child = rb_net_accept(fd)
      return RbSym.new("wait_readable") if child == (@darwin ? -35 : -11)
      return endpoint(args[1], check(child), handle.socket_info)
    when "sockname"
      result = rb_net_sockname(fd, rb_truthy?(args[1]) ? 1 : 0)
      @vm.raise_exc("Errno::ENOTCONN", "Socket is not connected") if result == 0
      return RbString.new(wvalue_from_bits(result), RB_ENC_BINARY)
    when "setopt"
      data = string(args[3])
      return check(rb_net_setopt(fd, number(args[1]), number(args[2]), wvalue_bits(data), data.size))
    when "getopt"
      result = rb_net_getopt(fd, number(args[1]), number(args[2]))
      @vm.raise_exc("Errno::ENOPROTOOPT", "Protocol not available") if result == 0
      return RbString.new(wvalue_from_bits(result), RB_ENC_BINARY)
    when "check"
      return check(-number(args[1]))

  -> dispatch(key, args)
    case key
    when "resolve" then return resolve(args)
    when "interfaces" then return interfaces()
    when "service"
      proto = c_string(args[1])
      @vm.raise_exc("TypeError", "expected protocol") if proto == nil
      name = rb_net_service(number(args[0]), wvalue_bits(proto))
      @vm.raise_exc("SocketError", "no such service") if name == 0
      return RbString.new(wvalue_from_bits(name))
    when "hostname"
      hostname = rb_net_hostname(0)
      @vm.raise_exc("SocketError", "gethostname failed") if hostname == 0
      return RbString.new(wvalue_from_bits(hostname))
    when "lookup"
      address = string(args[0])
      @vm.raise_exc("ArgumentError", "invalid sockaddr") if address.size < 2 || address.size > 128
      result = rb_net_lookup(wvalue_bits(address), address.size, number(args[1]))
      @vm.raise_exc("SocketError", "getnameinfo failed") if result == 0
      data = wvalue_from_bits(result)
      host = data.slice(0, data.index(rb_byte_string(0)))
      service = data.slice(1025, 127)
      service = service.slice(0, service.index(rb_byte_string(0)))
      return [RbString.new(host), RbString.new(service)]
    else
      return socket_op(key, args)
