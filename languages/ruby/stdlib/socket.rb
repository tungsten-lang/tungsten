require "socket.so"

class SocketError < StandardError
end

class BasicSocket < IO
  @@do_not_reverse_lookup = true

  def self.do_not_reverse_lookup
    @@do_not_reverse_lookup
  end

  def self.do_not_reverse_lookup=(value)
    @@do_not_reverse_lookup = !!value
  end

  attr_accessor :do_not_reverse_lookup
end

class Socket < BasicSocket
end

require_relative "socket/constants"

class Socket
  def self.constant(value, prefix)
    return 0 if value.nil?
    return value if value.is_a?(Integer)
    key = value.is_a?(Symbol) ? value.to_s : value.to_str
    raise TypeError, "expected a string" unless key.is_a?(String)
    key = prefix + key unless key.start_with?(prefix)
    raise SocketError, "unknown socket constant: #{value}" unless Constants.const_defined?(key)
    Constants.const_get(key)
  end

  def self.family_name(family)
    case family
    when AF_INET then "AF_INET"
    when AF_INET6 then "AF_INET6"
    when AF_UNIX then "AF_UNIX"
    when AF_UNSPEC then "AF_UNSPEC"
    end
  end

  def self.gethostbyname(host)
    records = Addrinfo.getaddrinfo(host, nil, nil, :STREAM, :TCP, AI_CANONNAME)
    first = records.first
    packed = records.select { |entry| entry.afamily == first.afamily }.map do |entry|
      entry.ipv4? ? entry.to_sockaddr.byteslice(4, 4) : entry.to_sockaddr.byteslice(8, 16)
    end
    [first.canonname || first.ip_address, [], first.afamily] + packed
  end

  def self.gethostbyaddr(address, family = nil)
    size = address.bytesize
    af = size == 4 ? AF_INET : AF_INET6
    if ![4, 16].include?(size) || (family && constant(family, "AF_") != af)
      raise SocketError, "address family mismatch"
    end
    ip = size == 4 ? address.bytes.join(".") : address.unpack("n8").map { |part| part.to_s(16) }.join(":")
    name = getnameinfo(sockaddr_in(0, ip), NI_NUMERICSERV | NI_NAMEREQD).first
    [name, [], af, address]
  end

  class Ifaddr
    attr_reader :name, :ifindex, :flags, :addr, :netmask, :broadaddr, :dstaddr

    def initialize(name, index, flags, address, mask, peer)
      @name = name
      @ifindex = index
      @flags = flags
      @addr = Addrinfo.new(address) if address
      @netmask = Addrinfo.new(mask) if mask
      @broadaddr = Addrinfo.new(peer) if peer && (flags & Socket::IFF_BROADCAST) != 0
      @dstaddr = Addrinfo.new(peer) if peer && (flags & Socket::IFF_POINTOPOINT) != 0
    end
  end

  def self.getifaddrs
    SocketNative.interfaces.map { |row| Ifaddr.new(*row) }
  end

  def self.ip_address_list
    getifaddrs.map(&:addr).compact.select(&:ip?)
  end

  def self.gethostname
    SocketNative.hostname
  end

  def self.getaddrinfo(host, port, family = nil, type = nil, protocol = nil, flags = nil, reverse_lookup = nil)
    Addrinfo.getaddrinfo(host, port, family, type, protocol, flags).map do |addr|
      addr.to_address(reverse_lookup) + [addr.afamily, addr.socktype, addr.protocol]
    end
  end

  def self.getnameinfo(address, flags = 0)
    if address.is_a?(Array)
      raise ArgumentError, "array size should be 3 or 4" unless [3,4].include?(address.size)
      host = address[3] || address[2]
      address = Addrinfo.getaddrinfo(host, address[1], address[0], :STREAM).first.to_sockaddr
    end
    address = address.to_sockaddr if address.is_a?(Addrinfo)
    SocketNative.lookup(address, flags)
  end

  def self.getservbyname(service, protocol = "tcp")
    type = protocol == "udp" ? SOCK_DGRAM : SOCK_STREAM
    Addrinfo.getaddrinfo("127.0.0.1", service, AF_INET, type).first.ip_port
  end

  def self.getservbyport(port, protocol = "tcp")
    SocketNative.service(port, protocol)
  end

  def self.pack_sockaddr_in(port, host)
    Addrinfo.tcp(host, port || 0).to_sockaddr
  end

  def self.sockaddr_in(port, host)
    pack_sockaddr_in(port, host)
  end

  def self.unpack_sockaddr_in(address)
    addr = address.is_a?(Addrinfo) ? address : Addrinfo.new(address)
    raise ArgumentError, "not an AF_INET/AF_INET6 sockaddr" unless addr.ip?
    [addr.ip_port, addr.ip_address]
  end

  def self.pack_sockaddr_un(path)
    path = path.to_str.b
    size = SocketNative::DARWIN ? 104 : 108
    raise ArgumentError, "too long unix socket path" if path.bytesize > size
    header = SocketNative::DARWIN ? [size + 2, AF_UNIX].pack("CC") : [AF_UNIX].pack("S")
    return header + path if !SocketNative::DARWIN && path.getbyte(0) == 0
    header + path.ljust(size, "\0")
  end

  def self.sockaddr_un(path)
    pack_sockaddr_un(path)
  end

  def self.unpack_sockaddr_un(address)
    addr = address.is_a?(Addrinfo) ? address : Addrinfo.new(address)
    raise ArgumentError, "not an AF_UNIX sockaddr" unless addr.unix?
    addr.unix_path
  end
end

require_relative "socket/addrinfo"
require_relative "socket/ancillary_data"
require_relative "socket/streams"
require_relative "socket/servers"
