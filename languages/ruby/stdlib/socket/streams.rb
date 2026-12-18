class BasicSocket
  def self.open(*args, **options)
    socket = new(*args, **options)
    return socket unless block_given?
    begin
      yield socket
    ensure
      socket.close
    end
  end

  def self.endpoint(family, type, protocol)
    socket = SocketNative.open(self, family, type, protocol)
    socket.setup(family, type, protocol)
    return socket unless block_given?
    begin
      yield socket
    rescue Exception
      socket.close
      raise
    end
    socket
  end

  def setup(family, type, protocol)
    @family = family
    @type = type
    @protocol = protocol
    @do_not_reverse_lookup = BasicSocket.do_not_reverse_lookup
    self
  end

  def getsockname
    SocketNative.sockname(self, false)
  end

  def getpeername
    SocketNative.sockname(self, true)
  end

  def local_address
    Addrinfo.new(getsockname, @family, @type)
  end

  def remote_address
    Addrinfo.new(getpeername, @family, @type)
  end

  def connect_address
    addr = local_address
    if addr.ip?
      raise SocketError, "unbound socket" if addr.ip_port == 0
      if addr.ip_address == "0.0.0.0" || addr.ip_address == "::"
        return addr.family_addrinfo(addr.ipv4? ? "127.0.0.1" : "::1", addr.ip_port)
      end
    elsif addr.unix? && addr.unix_path.empty?
      raise SocketError, "unbound socket"
    end
    addr
  end

  def shutdown(how = Socket::SHUT_RDWR)
    raise TypeError, "expected a shutdown mode" unless how.is_a?(Integer) || how.is_a?(Symbol) || how.respond_to?(:to_str)
    value = Socket.constant(how, "SHUT_")
    raise ArgumentError, "invalid shutdown argument" unless (0..2).include?(value)
    SocketNative.shutdown(self, value)
  end

  def close_read
    raise IOError, "closed stream" if closed?
    return if @read_closed
    return close if @write_closed
    begin
      shutdown(:RD)
    rescue Errno::ENOTCONN
      # Listening sockets have no peer but still allow closing one half.
    end
    @read_closed = true
    nil
  end

  def close_write
    raise IOError, "closed stream" if closed?
    return if @write_closed
    return close if @read_closed
    begin
      shutdown(:WR)
    rescue Errno::ENOTCONN
      # Listening sockets have no peer but still allow closing one half.
    end
    @write_closed = true
    nil
  end

  def self.option_ids(level, name)
    unless level.is_a?(Integer) || level.is_a?(Symbol) || level.is_a?(String)
      raise TypeError, "expected a socket level" unless level.respond_to?(:to_str)
      level = level.to_str
    end
    level = Socket::SOL_SOCKET if [:SOCKET, :SOL_SOCKET, "SOCKET", "SOL_SOCKET"].include?(level)
    level = Socket.constant(level, "IPPROTO_")
    prefix = {Socket::SOL_SOCKET => "SO_", Socket::IPPROTO_TCP => "TCP_", Socket::IPPROTO_IP => "IP_", Socket::IPPROTO_IPV6 => "IPV6_"}[level]
    raise SocketError, "unknown option level" if !prefix && !name.is_a?(Integer)
    [level, Socket.constant(name, prefix)]
  end

  def setsockopt(*args)
    if args.size == 1
      option = args.first
      level, name, value = option.level, option.optname, option.data
    else
      raise ArgumentError, "wrong number of arguments" unless args.size == 3
      level, name, value = args
    end
    level, name = BasicSocket.option_ids(level, name)
    value = 1 if value == true
    value = 0 if value == false
    value = [value].pack("i") if value.is_a?(Integer)
    SocketNative.setopt(self, level, name, value)
  end

  def getsockopt(level, name)
    level, name = BasicSocket.option_ids(level, name)
    Socket::Option.new(@family, level, name, SocketNative.getopt(self, level, name))
  end

  def bind(address)
    packed = address.is_a?(Addrinfo) ? address.to_sockaddr : address
    SocketNative.bind(self, packed)
  end

  attr_accessor :timeout

  def connect(address, timeout: nil)
    timeout = @timeout if timeout.nil?
    raise IO::TimeoutError, "connect timeout" if timeout == 0
    packed = address.is_a?(Addrinfo) ? address.to_sockaddr : address
    result = SocketNative.connect(self, packed)
    if result == :wait_writable
      raise IO::TimeoutError, "connect timeout" unless wait_writable(timeout)
      level = Socket::SOL_SOCKET
      error = SocketNative.getopt(self, level, Socket::SO_ERROR).unpack1("i")
      SocketNative.check(self, error)
    end
    0
  end

  def connect_nonblock(address, exception: true)
    packed = address.is_a?(Addrinfo) ? address.to_sockaddr : address
    result = SocketNative.connect(self, packed)
    raise IO::EINPROGRESSWaitWritable if exception && result == :wait_writable
    result
  rescue Errno::EISCONN
    raise if exception
    0
  end

  module Listener
    def listen(backlog)
      SocketNative.listen(self, backlog)
    end

    def sysaccept
      result = accept
      socket = result.is_a?(Array) ? result.first : result
      socket.autoclose = false
      result.is_a?(Array) ? [socket.fileno, result.last] : socket.fileno
    end

    private

    def accept_client(klass, blocking, exception)
      loop do
        result = SocketNative.accept(self, klass)
        unless result == :wait_readable
          result.setup(@family, @type, @protocol)
          return klass == Socket ? [result, result.remote_address] : result
        end
        unless blocking
          raise IO::EAGAINWaitReadable if exception
          return :wait_readable
        end
        wait_readable
      end
    end
  end
end

class Socket
  include BasicSocket::Listener

  def accept
    accept_client(Socket, true, true)
  end

  def accept_nonblock(exception: true)
    accept_client(Socket, false, exception)
  end

  class ResolutionError < SocketError
    attr_reader :error_code

    def initialize(message, code)
      super(message)
      @error_code = code
    end
  end

  class Option
    attr_reader :family, :level, :optname, :data
    alias to_s data

    def initialize(family, level, optname, data)
      @family = Socket.constant(family, "AF_")
      @level, @optname = BasicSocket.option_ids(level, optname)
      @data = data.to_str
    end

    def self.int(family, level, option, number)
      new(family, level, option, [number].pack("i"))
    end

    def self.bool(family, level, option, value)
      int(family, level, option, value ? 1 : 0)
    end

    def self.linger(onoff, seconds)
      onoff = (onoff ? 1 : 0) unless onoff.is_a?(Integer)
      new(:UNSPEC, :SOCKET, :LINGER, [onoff, seconds].pack("i*"))
    end

    def linger
      unless @level == Socket::SOL_SOCKET && @optname == Socket::SO_LINGER && @data.bytesize == 8
        raise TypeError, "not a linger option"
      end
      onoff, seconds = @data.unpack("ii")
      [onoff != 0, seconds]
    end

    def inspect
      family = Socket.family_name(@family).sub("AF_", "")
      if @level == Socket::SOL_SOCKET && @optname == Socket::SO_LINGER
        on, seconds = linger
        return "#<Socket::Option: #{family} SOCKET LINGER #{on ? 'on' : 'off'} #{seconds}sec>"
      end
      "#<Socket::Option: #{family} #{@level} #{@optname} #{@data.inspect}>"
    end

    def int
      raise TypeError, "size differs from int" unless @data.bytesize == 4
      @data.unpack1("i")
    end

    def bool
      @data.bytesize == 1 ? @data.getbyte(0) != 0 : int != 0
    end

    def unpack(*args)
      @data.unpack(*args)
    end
  end

  def self.new(family, type, protocol = 0)
    raise TypeError, "expected integer protocol" unless protocol.is_a?(Integer)
    endpoint(constant(family, "AF_"), constant(type, "SOCK_"), protocol)
  end

  def self.pair(family, type, protocol = 0)
    family = constant(family, "AF_")
    type = constant(type, "SOCK_")
    sockets = SocketNative.pair(self, family, type, protocol)
    sockets.each { |s| s.setup(family, type, protocol) }
    return sockets unless block_given?
    begin
      yield sockets
    ensure
      sockets.each(&:close)
    end
  end

  def self.socketpair(*args, &block)
    pair(*args, &block)
  end

  def ipv6only!
    setsockopt(:IPV6, :V6ONLY, 1)
  end
end

class IPSocket < BasicSocket
  def self.getaddress(host)
    Addrinfo.ip(host).ip_address
  end

  def addr(reverse = nil)
    local_address.to_address(reverse.nil? ? !@do_not_reverse_lookup : reverse)
  end

  def peeraddr(reverse = nil)
    remote_address.to_address(reverse.nil? ? !@do_not_reverse_lookup : reverse)
  end
end

class TCPSocket < IPSocket
  def self.new(host, port, local_host = nil, local_port = nil, connect_timeout: nil, **options)
    warn "warning: TCPSocket::new() does not take block; use TCPSocket::open() instead" if block_given?
    addresses = Addrinfo.getaddrinfo(host, port, nil, :STREAM, :TCP)
    failure = nil
    addresses.each do |address|
      begin
        return endpoint(address.afamily, Socket::SOCK_STREAM, Socket::IPPROTO_TCP) do |socket|
          socket.bind(address.family_addrinfo(local_host, local_port || 0)) if local_host || local_port
          socket.connect(address, timeout: connect_timeout)
        end
      rescue SystemCallError => error
        failure = error
      end
    end
    raise failure
  end

  def self.gethostbyname(host)
    addresses = Addrinfo.getaddrinfo(host, nil, nil, :STREAM, :TCP, Socket::AI_CANONNAME)
    first = addresses.first
    names = addresses.select { |addr| addr.afamily == first.afamily }.map(&:ip_address)
    [first.canonname || host, [], first.afamily] + names
  end
end

class TCPServer < TCPSocket
  include BasicSocket::Listener

  def accept
    accept_client(TCPSocket, true, true)
  end

  def accept_nonblock(exception: true)
    accept_client(TCPSocket, false, exception)
  end

  def self.new(*args)
    raise ArgumentError, "wrong number of arguments" unless (1..2).include?(args.size)
    warn "warning: TCPServer::new() does not take block; use TCPServer::open() instead" if block_given?
    host = args.size == 1 ? nil : args[0]
    port = args.last
    port = 0 if port.nil? || port == ""
    addr = Addrinfo.getaddrinfo(host, port, nil, :STREAM, :TCP, Socket::AI_PASSIVE).first
    endpoint(addr.afamily, addr.socktype, addr.protocol) do |socket|
      socket.setsockopt(:SOCKET, :REUSEADDR, true)
      socket.bind(addr)
      socket.listen(Socket::SOMAXCONN)
    end
  end
end

class UNIXSocket < BasicSocket
  def getpeereid
    SocketNative.peer_ids(self).unpack("II")
  end

  def send_io(io)
    SocketNative.send_io(self, io)
  end

  def recv_io(klass = IO, mode = nil)
    SocketNative.recv_io(self, klass, mode)
  end

  def self.path_address(path)
    path = path.to_str
    unless !SocketNative::DARWIN && path.getbyte(0) == 0
      raise ArgumentError, "path name contains null byte" if path.include?("\0")
    end
    Socket.sockaddr_un(path)
  end
  private_class_method :path_address

  def self.new(path)
    warn "warning: UNIXSocket::new() does not take block; use UNIXSocket::open() instead" if block_given?
    address = path_address(path)
    endpoint(Socket::AF_UNIX, Socket::SOCK_STREAM, 0) { |socket| socket.connect(address) }
  end

  def self.pair(type = Socket::SOCK_STREAM, protocol = 0)
    type = Socket.constant(type, "SOCK_")
    sockets = SocketNative.pair(self, Socket::AF_UNIX, type, protocol)
    sockets.each { |s| s.setup(Socket::AF_UNIX, type, protocol) }
    return sockets unless block_given?
    begin
      yield sockets
    ensure
      sockets.each(&:close)
    end
  end

  def self.socketpair(*args, &block)
    pair(*args, &block)
  end

  def path
    local_address.unix_path
  end

  def addr
    ["AF_UNIX", path]
  end

  def peeraddr
    ["AF_UNIX", remote_address.unix_path]
  end
end

class UNIXServer < UNIXSocket
  include BasicSocket::Listener

  def accept
    accept_client(UNIXSocket, true, true)
  end

  def accept_nonblock(exception: true)
    accept_client(UNIXSocket, false, exception)
  end

  def self.new(path)
    warn "warning: UNIXServer::new() does not take block; use UNIXServer::open() instead" if block_given?
    address = path_address(path)
    endpoint(Socket::AF_UNIX, Socket::SOCK_STREAM, 0) do |socket|
      socket.bind(address)
      socket.listen(Socket::SOMAXCONN)
    end
  end
end

class BasicSocket
  def send(message, flags, address = nil)
    transmit(message, flags, address, [], true, true)
  end

  def recv(length, flags = 0, buffer = nil)
    result = receive_message(length, flags, buffer, true, true)
    result && result.first
  end

  def recv_nonblock(length, flags = 0, buffer = nil, exception: true)
    result = receive_message(length, flags, buffer, false, exception)
    result == :wait_readable || result.nil? ? result : result.first
  end

  def recvfrom(length, flags = 0, buffer = nil)
    receive_message(length, flags, buffer, true, true)
  end

  def recvfrom_nonblock(length, flags = 0, buffer = nil, exception: true)
    receive_message(length, flags, buffer, false, exception)
  end

  def sendmsg(message, flags = 0, address = nil, *controls)
    transmit(message, flags, address, controls, true, true)
  end

  def sendmsg_nonblock(message, flags = 0, address = nil, *controls, exception: true)
    transmit(message, flags, address, controls, false, exception)
  end

  def recvmsg(length = nil, flags = 0, max_control = nil, scm_rights: false)
    receive_message(length || 65536, flags, nil, true, true, true, max_control || 4096, scm_rights)
  end

  def recvmsg_nonblock(length = nil, flags = 0, max_control = nil, scm_rights: false, exception: true)
    receive_message(length || 65536, flags, nil, false, exception, true, max_control || 4096, scm_rights)
  end

  private

  def transmit(message, flags, address, controls, blocking, exception)
    raise IOError, "not opened for writing" if @write_closed
    address = address.to_sockaddr if address.is_a?(Addrinfo)
    records = controls.map do |control|
      control = Socket::AncillaryData.new(@family, *control) if control.is_a?(Array)
      data = control.cmsg_is?(:SOCKET, :RIGHTS) ? control.unix_rights : control.data
      [control.level, control.type, data]
    end
    loop do
      result = SocketNative.send_data(self, message, flags, address, records)
      return result unless result == :wait_writable
      unless blocking
        raise IO::EAGAINWaitWritable if exception
        return result
      end
      wait_writable
    end
  end

  def receive_message(length, flags, buffer, blocking, exception, message = false, capacity = 0, rights = false)
    raise IOError, "not opened for reading" if @read_closed
    loop do
      result = SocketNative.receive(self, length, flags, capacity, rights)
      unless result == :wait_readable
        data, address, received_flags, records = result
        return nil if data.empty? && @type == Socket::SOCK_STREAM && length > 0
        if message
          peer = Addrinfo.new(address, address.empty? ? 0 : @family, @type)
          controls = records.map do |level, type, raw|
            if raw.is_a?(Array)
              Socket::AncillaryData.unix_rights(*raw)
            else
              Socket::AncillaryData.new(@family, level, type, raw)
            end
          end
          return [data, peer, received_flags] + controls
        end
        if buffer
          enc = buffer.encoding
          data = buffer.replace(data).force_encoding(enc)
        end
        peer = is_a?(UNIXSocket) ? ["AF_UNIX", ""] : nil
        unless address.empty?
          peer = Addrinfo.new(address, @family, @type, @protocol)
          peer = peer.to_address(!@do_not_reverse_lookup) if is_a?(IPSocket)
          peer = ["AF_UNIX", peer.unix_path] if is_a?(UNIXSocket)
        end
        return [data, peer]
      end
      unless blocking
        raise IO::EAGAINWaitReadable if exception
        return :wait_readable
      end
      raise IO::TimeoutError, "receive timeout" unless wait_readable(@timeout)
    end
  end
end

class UDPSocket < IPSocket
  def inspect
    return super if closed?
    family, port, name, ip = addr
    "#<UDPSocket:fd #{fileno}, #{family}, #{ip}, #{port}>"
  end

  def self.new(family = Socket::AF_INET)
    warn "warning: UDPSocket::new() does not take block; use UDPSocket::open() instead" if block_given?
    endpoint(Socket.constant(family, "AF_"), Socket::SOCK_DGRAM, Socket::IPPROTO_UDP)
  end

  def bind(host, port)
    super(Addrinfo.getaddrinfo(host, port, @family, :DGRAM, :UDP, Socket::AI_PASSIVE).first)
  end

  def connect(host, port)
    super(Addrinfo.getaddrinfo(host, port, @family, :DGRAM, :UDP).first)
  end

  def send(message, flags, *dest)
    raise ArgumentError, "wrong number of arguments" if dest.size > 2
    address = dest.first
    if dest.size == 2
      address = Addrinfo.getaddrinfo(dest[0], dest[1], @family, :DGRAM, :UDP).first
    end
    super(message, flags, address)
  end

  def write(data)
    send(data, 0)
  end
end
