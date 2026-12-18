class Socket
  def self.tcp(host, port, local_host = nil, local_port = nil, connect_timeout: nil, resolv_timeout: nil)
    addresses = Addrinfo.getaddrinfo(host, port, nil, :STREAM, :TCP, timeout: resolv_timeout)
    socket = nil
    failure = nil
    addresses.each do |address|
      begin
        if local_host || local_port
          socket = address.connect_from(local_host, local_port || 0, timeout: connect_timeout)
        else
          socket = address.connect(timeout: connect_timeout)
        end
        break
      rescue SystemCallError => error
        failure = error
      end
    end
    raise failure unless socket
    return socket unless block_given?
    begin
      yield socket
    ensure
      socket.close
    end
  end

  def self.unix(path, &block)
    Addrinfo.unix(path).connect(&block)
  end

  def self.unix_server_socket(path)
    socket = Addrinfo.unix(path).listen
    return socket unless block_given?
    begin
      yield socket
    ensure
      socket.close
      File.unlink(path) if File.socket?(path)
    end
  end

  def self.unix_server_loop(path, &block)
    unix_server_socket(path) { |socket| accept_loop(socket, &block) }
  end

  def self.accept_loop(*sockets)
    sockets = sockets.flatten
    loop do
      IO.select(sockets).first.each do |server|
        connection = server.accept_nonblock(exception: false)
        next if connection == :wait_readable
        yield(*connection)
      end
    end
  end

  # Get an ephemeral port once, then use the same port on both IP families.
  def self.server_sockets(type, host, port)
    addresses = Addrinfo.getaddrinfo(host, port, nil, type, 0, AI_PASSIVE)
    listeners = []
    begin
      addresses.each do |address|
        if !listeners.empty? && address.ip_port == 0
          address = address.family_addrinfo(address.ip_address, listeners.first.local_address.ip_port)
        end
        socket = Socket.new(address.afamily, type, address.protocol)
        listeners << socket
        socket.ipv6only! if address.ipv6?
        socket.setsockopt(:SOCKET, :REUSEADDR, true)
        socket.bind(address)
        socket.listen(SOMAXCONN) if type == SOCK_STREAM
      end
    rescue Exception
      listeners.each(&:close)
      raise
    end
    return listeners unless block_given?
    begin
      yield listeners
    ensure
      listeners.each(&:close)
    end
  end

  def self.tcp_server_sockets(host = nil, port, &block)
    server_sockets(SOCK_STREAM, host, port, &block)
  end

  def self.udp_server_sockets(host = nil, port, &block)
    server_sockets(SOCK_DGRAM, host, port, &block)
  end

  def self.tcp_server_loop(*args, &block)
    tcp_server_sockets(*args) { |sockets| accept_loop(sockets, &block) }
  end

  class UDPSource
    attr_reader :remote_address, :local_address

    def initialize(socket, peer)
      @socket = socket
      @remote_address = peer
      @local_address = socket.local_address
    end

    def reply(message)
      @socket.send(message, 0, @remote_address)
    end
  end

  def self.udp_server_recv(sockets)
    sockets.each do |socket|
      result = socket.recvfrom_nonblock(65536, exception: false)
      next if result == :wait_readable
      yield result[0], UDPSource.new(socket, result[1])
    end
  end

  def self.udp_server_loop_on(sockets, &block)
    loop do
      udp_server_recv(IO.select(sockets).first, &block)
    end
  end

  def self.udp_server_loop(*args, &block)
    udp_server_sockets(*args) { |sockets| udp_server_loop_on(sockets, &block) }
  end
end
