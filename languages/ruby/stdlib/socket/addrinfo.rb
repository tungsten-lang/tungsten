class Addrinfo
  include Socket::Constants

  attr_reader :afamily, :pfamily, :socktype, :protocol, :canonname

  def initialize(address, family = nil, socktype = nil, protocol = nil)
    @socktype = Socket.constant(socktype, "SOCK_")
    @protocol = Socket.constant(protocol, "IPPROTO_")
    if address.is_a?(Array)
      af = Socket.constant(address[0], "AF_")
      if af == AF_UNIX
        address = Socket.sockaddr_un(address[1])
      else
        raise TypeError, "no implicit conversion into String" unless address[3].is_a?(String)
        @name = address[2] unless address[2] == address[3]
        host = address[3].empty? ? "0.0.0.0" : address[3]
        kind = @socktype == 0 ? SOCK_DGRAM : @socktype
        # A sockaddr contains the host and port, independent of the socket
        # protocol. glibc rejects a service with SOCK_RAW, so build that
        # address as a datagram and retain the requested metadata above.
        proto = kind == SOCK_RAW ? 0 : @protocol
        kind = SOCK_DGRAM if kind == SOCK_RAW
        address = SocketNative.resolve(host, address[1].to_s, af, kind, proto, AI_NUMERICHOST).first[0]
      end
      family ||= af
    end
    @address = address.to_str.b
    raise TypeError, "sockaddr string too big" if @address.bytesize > 128
    @afamily = family_number
    @pfamily = Socket.constant(family, "PF_")
    @bytes = @address.byteslice(8, 16).bytes if ipv6?
    @bytes = @address.byteslice(4, 4).bytes if ipv4?
  end

  def family_number
    return AF_UNSPEC if @address.bytesize < 2
    SocketNative::DARWIN ? @address.getbyte(1) : @address.unpack1("S")
  end

  def self.getaddrinfo(host, port, family = nil, type = nil, protocol = nil, flags = nil, timeout: nil)
    af = Socket.constant(family, "AF_")
    kind = Socket.constant(type, "SOCK_")
    proto = Socket.constant(protocol, "IPPROTO_")
    flags ||= 0
    host = host.to_str unless host.nil? || host.is_a?(String) || host.is_a?(Integer)
    if host == "" || host == "<any>"
      host = "0.0.0.0"
    elsif host == "<broadcast>"
      host = "255.255.255.255"
    elsif host.is_a?(Integer)
      host = [host].pack("N").bytes.join(".")
    end
    unless [AF_UNSPEC, AF_INET, AF_INET6].include?(af)
      raise Socket::ResolutionError.new("unsupported address family", EAI_FAMILY)
    end
    unless port.nil? || port.is_a?(Integer) || port.is_a?(String)
      raise TypeError, "port must be a string or integer" unless port.respond_to?(:to_str)
      port = port.to_str
      raise TypeError, "expected a string" unless port.is_a?(String)
    end
    service = port.nil? ? nil : port.to_s
    records = SocketNative.resolve(host, service, af, kind, proto, flags)
    records.map do |packed, fam, socket_type, transport, canonical|
      addr = new(packed, fam, socket_type, transport)
      addr.instance_variable_set(:@canonname, canonical)
      addr.set_name(host, service)
      addr
    end
  end

  def self.foreach(*args, **kw)
    return enum_for(:foreach, *args, **kw) unless block_given?
    getaddrinfo(*args, **kw).each { |entry| yield entry }
    nil
  end

  def set_name(host, service)
    info = host && host != ip_address ? host : ""
    info += ":#{service}" if service && service != ip_port.to_s
    @name = info unless info.empty?
  end

  def self.ip(host)
    addr = getaddrinfo(host, nil, nil, :STREAM).first
    addr.instance_variable_set(:@socktype, 0)
    addr.instance_variable_set(:@protocol, 0)
    addr
  end

  def self.tcp(host, port)
    getaddrinfo(host, port, nil, :STREAM, IPPROTO_TCP).first
  end

  def self.udp(host, port)
    getaddrinfo(host, port, nil, :DGRAM, IPPROTO_UDP).first
  end

  def self.unix(path, type = :STREAM)
    new(Socket.sockaddr_un(path), PF_UNIX, type)
  end

  def family_addrinfo(*args)
    if args.first.is_a?(Addrinfo)
      addr = args.first
      raise ArgumentError, "incorrect address family" unless args.size == 1 && addr.pfamily == @pfamily && addr.socktype == @socktype
      return addr
    end
    if unix?
      raise ArgumentError, "expected a path" unless args.size == 1
      return Addrinfo.unix(args.first, @socktype)
    end
    raise ArgumentError, "expected host and port" unless args.size == 2
    addr = Addrinfo.getaddrinfo(args[0], args[1], @afamily, @socktype, @protocol).first
    Addrinfo.new(addr.to_sockaddr, @pfamily, @socktype, @protocol)
  end

  def to_sockaddr
    @address.dup
  end
  alias to_s to_sockaddr

  def unix?
    @afamily == AF_UNIX
  end

  def unix_path
    raise SocketError, "not a UNIX address" unless unix?
    path = @address.byteslice(2, @address.bytesize - 2)
    return path if !SocketNative::DARWIN && path.getbyte(0) == 0
    path.partition("\0").first
  end

  def getnameinfo(flags = 0)
    flags |= NI_DGRAM if @socktype == SOCK_DGRAM
    SocketNative.lookup(@address, flags)
  end

  def ip_unpack
    raise SocketError, "need IPv4 or IPv6 address" unless ip?
    @numeric ||= getnameinfo(NI_NUMERICHOST | NI_NUMERICSERV)
    [@numeric[0].dup, @numeric[1].to_i]
  end

  def ip_address
    ip_unpack.first
  end

  def ip_port
    ip_unpack.last
  end

  def to_address(reverse = nil)
    reverse = !BasicSocket.do_not_reverse_lookup if reverse.nil?
    reverse = false if reverse == :numeric
    reverse = true if reverse == :hostname
    raise ArgumentError, "invalid reverse_lookup flag" unless reverse == true || reverse == false
    host = reverse ? getnameinfo(NI_NUMERICSERV).first : ip_address
    [Socket.family_name(@afamily), ip_port, host, ip_address]
  end

  def ip?
    ipv4? || ipv6?
  end

  def ipv4?
    @afamily == AF_INET
  end

  def ipv6?
    @afamily == AF_INET6
  end

  def ipv4_loopback?
    ipv4? && @bytes[0] == 127
  end

  def ipv4_multicast?
    ipv4? && (@bytes[0] & 240) == 224
  end

  def ipv4_private?
    ipv4? && (@bytes[0] == 10 || (@bytes[0] == 172 && (@bytes[1] & 240) == 16) || (@bytes[0] == 192 && @bytes[1] == 168))
  end

  def ipv6_unspecified?
    ipv6? && @bytes.all?(&:zero?)
  end

  def ipv6_loopback?
    ipv6? && @bytes.last == 1 && @bytes.first(15).all?(&:zero?)
  end

  def ipv6_multicast?
    ipv6? && @bytes[0] == 255
  end

  def ipv6_linklocal?
    ipv6? && @bytes[0] == 254 && (@bytes[1] & 192) == 128
  end

  def ipv6_sitelocal?
    ipv6? && @bytes[0] == 254 && (@bytes[1] & 192) == 192
  end

  def ipv6_unique_local?
    ipv6? && (@bytes[0] & 254) == 252
  end

  def ipv6_v4compat?
    ipv6? && @bytes.first(12).all?(&:zero?) && !ipv6_loopback? && !ipv6_unspecified?
  end

  def ipv6_v4mapped?
    ipv6? && @bytes.first(10).all?(&:zero?) && @bytes[10, 2] == [255, 255]
  end

  def ipv6_to_ipv4
    return nil unless ipv6_v4mapped? || ipv6_v4compat?
    addr = Socket.pack_sockaddr_in(ip_port, @bytes.last(4).join("."))
    Addrinfo.new(addr, PF_INET, @socktype, @protocol)
  end

  {nodelocal: 1, linklocal: 2, sitelocal: 5, orglocal: 8, global: 14}.each do |scope, id|
    define_method("ipv6_mc_#{scope}?") { ipv6_multicast? && (@bytes[1] & 15) == id }
  end
end

class Addrinfo
  def inspect_sockaddr
    if unix?
      path = unix_path
      return path.start_with?("/") ? path : "UNIX #{path}"
    end
    ip, port = ip_unpack
    return ip if port == 0
    ipv6? ? "[#{ip}]:#{port}" : "#{ip}:#{port}"
  end

  def inspect
    text = inspect_sockaddr
    if @protocol == IPPROTO_TCP
      text += " TCP"
    elsif @protocol == IPPROTO_UDP
      text += " UDP"
    elsif @socktype != 0
      text += " #{type_name}"
    end
    text += " (#{@name})" if @name
    "#<Addrinfo: #{text}>"
  end

  def marshal_dump
    family = Socket.family_name(@afamily)
    address = unix? ? unix_path : [ip_address, ip_port.to_s]
    pf = Socket.family_name(@pfamily).sub("AF_", "PF_")
    protocol = {IPPROTO_TCP => "IPPROTO_TCP", IPPROTO_UDP => "IPPROTO_UDP"}[@protocol] || @protocol
    [family, address, pf, type_name, protocol, @canonname, @name]
  end

  def marshal_load(data)
    family, raw, pf, kind, proto, canonical, info = data
    address = family == "AF_UNIX" ? Socket.sockaddr_un(raw) : Socket.sockaddr_in(raw[1], raw[0])
    initialize(address, pf, kind, proto)
    @canonname = canonical
    @name = info
  end

  private

  def type_name
    @socktype == 0 ? 0 : %w[SOCK_STREAM SOCK_DGRAM SOCK_RAW SOCK_RDM SOCK_SEQPACKET][@socktype - 1]
  end
end

class Addrinfo
  def bind(&block)
    create_socket(nil, nil, false, nil, &block)
  end

  def listen(backlog = Socket::SOMAXCONN, &block)
    create_socket(nil, backlog, false, nil, &block)
  end

  def connect(timeout: nil, &block)
    create_socket(nil, nil, true, timeout, &block)
  end

  def connect_to(*args, timeout: nil, &block)
    family_addrinfo(*args).connect_from(self, timeout: timeout, &block)
  end

  def connect_from(*args, timeout: nil, &block)
    create_socket(family_addrinfo(*args), nil, true, timeout, &block)
  end

  private

  def create_socket(local, backlog, connecting, timeout)
    socket = Socket.new(@pfamily, @socktype, @protocol)
    begin
      socket.setsockopt(:SOCKET, :REUSEADDR, true) if ip? && !connecting
      socket.bind(local) if local
      if connecting
        socket.connect(self, timeout: timeout)
      else
        socket.bind(self)
        socket.listen(backlog) if backlog
      end
    rescue Exception
      socket.close
      raise
    end
    return socket unless block_given?
    begin
      yield socket
    ensure
      socket.close
    end
  end
end
