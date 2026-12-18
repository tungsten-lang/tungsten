class Socket
  class AncillaryData
    include Socket::Constants

    attr_reader :family, :level, :type, :data

    def initialize(family, level, type, data)
      @family = Socket.constant(family, "AF_")
      @level, @type = message_ids(level, type)
      @data = data.to_str.b
    end

    def cmsg_is?(level, type)
      message_ids(level, type) == [@level, @type]
    end

    def self.int(family, level, type, value)
      new(family, level, type, [value].pack("i"))
    end

    def int
      raise TypeError, "size differs" unless @data.bytesize == 4
      @data.unpack1("i")
    end

    def self.unix_rights(*ios)
      raise TypeError, "IO expected" unless ios.all? { |io| io.is_a?(IO) }
      control = new(AF_UNIX, SOL_SOCKET, SCM_RIGHTS, ios.map(&:fileno).pack("i*"))
      control.instance_variable_set(:@files, ios)
      control
    end

    def unix_rights
      raise TypeError, "SCM_RIGHTS expected" unless cmsg_is?(SOL_SOCKET, SCM_RIGHTS)
      @files
    end

    def self.ip_pktinfo(address, index, destination = address)
      raise ArgumentError, "IPv4 address expected" unless address.ipv4? && destination.ipv4?
      data = [index].pack("I") + destination.to_sockaddr.byteslice(4, 4) + address.to_sockaddr.byteslice(4, 4)
      new(AF_INET, IPPROTO_IP, IP_PKTINFO, data)
    end

    def ip_pktinfo
      unless cmsg_is?(IPPROTO_IP, IP_PKTINFO) && @data.bytesize == 12
        raise TypeError, "IP_PKTINFO expected"
      end
      source = Addrinfo.ip(@data.byteslice(8, 4).bytes.join("."))
      destination = Addrinfo.ip(@data.byteslice(4, 4).bytes.join("."))
      [source, @data.unpack1("I"), destination]
    end

    def self.ipv6_pktinfo(address, index)
      raise ArgumentError, "IPv6 address expected" unless address.ipv6?
      new(AF_INET6, IPPROTO_IPV6, IPV6_PKTINFO, address.to_sockaddr.byteslice(8, 16) + [index].pack("I"))
    end

    def ipv6_pktinfo
      unless cmsg_is?(IPPROTO_IPV6, IPV6_PKTINFO) && @data.bytesize == 20
        raise TypeError, "IPV6_PKTINFO expected"
      end
      address = @data.unpack("n8").map { |word| word.to_s(16) }.join(":")
      [Addrinfo.ip(address), @data.byteslice(16, 4).unpack1("I")]
    end

    def ipv6_pktinfo_addr
      ipv6_pktinfo.first
    end

    def ipv6_pktinfo_ifindex
      ipv6_pktinfo.last
    end

    def timestamp
      raise TypeError, "SCM_TIMESTAMP expected" unless cmsg_is?(SOL_SOCKET, SCM_TIMESTAMP)
      seconds, micros = @data.unpack(SocketNative::DARWIN ? "qi" : "qq")
      Time.at(seconds, micros)
    end

    private

    def message_ids(level, type)
      level = level.to_str unless level.is_a?(Integer) || level.is_a?(Symbol)
      level = SOL_SOCKET if [:SOCKET, :SOL_SOCKET, "SOCKET", "SOL_SOCKET"].include?(level)
      level = Socket.constant(level, "IPPROTO_")
      if @family == AF_UNIX && level != SOL_SOCKET
        raise SocketError, "unsupported socket level"
      end
      return [level, type] if type.is_a?(Integer)
      prefix = { SOL_SOCKET => "SCM_", IPPROTO_IP => "IP_", IPPROTO_IPV6 => "IPV6_",
                 IPPROTO_TCP => "TCP_", IPPROTO_UDP => "UDP_" }[level]
      raise TypeError, "integer message type expected" unless prefix
      [level, Socket.constant(type, prefix)]
    end
  end
end
