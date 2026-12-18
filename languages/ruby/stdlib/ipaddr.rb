require "socket"

class IPAddr
  include Comparable

  class Error < ArgumentError
  end
  class InvalidAddressError < Error
  end
  class AddressFamilyError < Error
  end
  class InvalidPrefixError < Error
  end

  attr_reader :family, :prefix, :zone_id

  def initialize(address = "::", family = Socket::AF_UNSPEC)
    @family = family
    if address.is_a?(Integer)
      unless [Socket::AF_INET, Socket::AF_INET6].include?(family)
        raise AddressFamilyError, "address family must be specified"
      end
      raise InvalidAddressError, "invalid address" unless address.between?(0, maximum)
      @addr = address
      @prefix = width
      return
    end
    text, slash, bits = address.to_str.partition("/")
    if text.start_with?("[") && text.end_with?("]") && text.include?(":")
      text = text[1...-1]
    end
    text, percent, zone = text.partition("%")
    @zone_id = percent + zone unless percent.empty?
    @family = text.include?(":") ? Socket::AF_INET6 : Socket::AF_INET
    if family != Socket::AF_UNSPEC && @family != family
      raise AddressFamilyError, "address family mismatch"
    end
    if ipv4?
      parts = text.split(".", -1)
      unless !@zone_id && parts.size == 4 && parts.all? { |s| s.to_i.to_s == s && s.to_i.between?(0, 255) }
        raise InvalidAddressError, "invalid address"
      end
      @addr = parts.map(&:to_i).pack("C*").unpack1("N")
    else
      addr = Addrinfo.getaddrinfo(text, nil, @family, :STREAM, 0, Socket::AI_NUMERICHOST).first
      @addr = addr.to_sockaddr.byteslice(8, 16).unpack1("H*").to_i(16)
    end
    @prefix = width
    mask!(bits) unless slash.empty?
  rescue SocketError
    raise InvalidAddressError, "invalid address"
  end

  def self.new_ntoh(data)
    case data.bytesize
    when 4 then new(data.unpack1("N"), Socket::AF_INET)
    when 16 then new(data.unpack1("H*").to_i(16), Socket::AF_INET6)
    else raise AddressFamilyError, "unsupported address size"
    end
  end

  def self.ntop(data)
    new_ntoh(data).to_s
  end

  def ipv4?
    @family == Socket::AF_INET
  end

  def ipv6?
    @family == Socket::AF_INET6
  end

  def hton
    ipv4? ? [@addr].pack("N") : [@addr.to_s(16).rjust(32, "0")].pack("H*")
  end

  def to_i
    @addr
  end

  def to_string
    return hton.bytes.join(".") if ipv4?
    hton.unpack("H*").first.scan(/..../).join(":") + @zone_id.to_s
  end

  def to_s
    return to_string if ipv4?
    return "::ffff:" + native.to_s if ipv4_mapped?
    return "::" + native.to_s if ipv4_compat?
    fields = hton.unpack("n8").map { |n| n.to_s(16) }
    # Compress the first longest run of at least two zero words.
    start = 0
    longest = 1
    run = 0
    fields.each_with_index do |word, index|
      run = word == "0" ? run + 1 : 0
      if run > longest
        start = index + 1 - run
        longest = run
      end
    end
    if longest > 1
      fields.take(start).join(":") + "::" + fields.drop(start + longest).join(":") + @zone_id.to_s
    else
      fields.join(":") + @zone_id.to_s
    end
  end

  def inspect
    kind = ipv4? ? "IPv4" : "IPv6"
    "#<IPAddr: #{kind}:#{to_string}/#{self.class.new(mask_value, @family).to_string}>"
  end

  def ipv4_mapped?
    ipv6? && @addr >> 32 == 65535
  end

  def ipv4_compat?
    ipv6? && @addr.between?(2, 0xffffffff)
  end

  def ipv4_mapped
    raise InvalidAddressError unless ipv4?
    self.class.new((65535 << 32) | @addr, Socket::AF_INET6)
  end

  def ipv4_compat
    raise InvalidAddressError unless ipv4?
    self.class.new(@addr, Socket::AF_INET6)
  end

  def native
    return self unless ipv4_mapped? || ipv4_compat?
    self.class.new(@addr & 0xffffffff, Socket::AF_INET)
  end

  def reverse
    ipv4? ? hton.bytes.reverse.join(".") + ".in-addr.arpa" : ip6_arpa
  end

  def ip6_arpa
    raise InvalidAddressError unless ipv6?
    hton.unpack1("H*").reverse.chars.join(".") + ".ip6.arpa"
  end

  def ip6_int
    ip6_arpa.delete_suffix("arpa") + "int"
  end

  def <=>(other)
    ip = coerce_address(other)
    @addr <=> ip.to_i if @family == ip.family
  rescue ArgumentError, TypeError, NoMethodError
    nil
  end

  def ==(other)
    (self <=> other) == 0
  end

  def eql?(other)
    other.is_a?(IPAddr) && self == other && @prefix == other.prefix && @zone_id == other.zone_id
  end

  def hash
    [@family, @addr, @prefix, @zone_id].hash
  end

  def |(other)
    self.class.new(@addr | coerce_address(other).to_i, @family)
  end

  def &(other)
    self.class.new(@addr & coerce_address(other).to_i, @family)
  end

  def <<(bits)
    self.class.new((@addr << bits) & maximum, @family)
  end

  def >>(bits)
    self.class.new(@addr >> bits, @family)
  end

  def ~
    self.class.new(maximum ^ @addr, @family)
  end

  def mask(bits)
    dup.mask!(bits)
  end

  def netmask
    self.class.new(mask_value, @family).to_s
  end

  def include?(other)
    ip = coerce_address(other)
    ip.family == @family && ip.prefix >= @prefix && (@addr & mask_value) == (ip.to_i & mask_value)
  end
  alias === include?

  def to_range
    lower = @addr & mask_value
    self.class.new(lower, @family)..self.class.new(lower | (maximum ^ mask_value), @family)
  end

  def succ
    self.class.new(@addr + 1, @family)
  end

  def loopback?
    ipv4? ? @addr >> 24 == 127 : @addr == 1
  end

  def link_local?
    ipv4? ? @addr >> 16 == 0xa9fe : @addr >> 118 == 0x3fa
  end

  def private?
    if ipv4?
      @addr >> 24 == 10 || @addr >> 20 == 0xac1 || @addr >> 16 == 0xc0a8
    else
      @addr >> 121 == 126
    end
  end

  protected

  def mask!(bits)
    if bits.is_a?(String)
      if bits.include?(".") || bits.include?(":")
        raise InvalidPrefixError if bits.include?("/")
        inverse = maximum ^ self.class.new(bits, @family).to_i
        raise InvalidPrefixError unless (inverse & (inverse + 1)) == 0
        bits = width - inverse.bit_length
      else
        raise InvalidPrefixError unless bits.to_i.to_s == bits
        bits = bits.to_i
      end
    end
    raise InvalidPrefixError unless bits.is_a?(Integer) && bits.between?(0, width)
    @prefix = bits
    @addr &= mask_value
    self
  end

  private

  def width
    ipv4? ? 32 : 128
  end

  def maximum
    (1 << width) - 1
  end

  def mask_value
    maximum ^ ((1 << (width - @prefix)) - 1)
  end

  def coerce_address(other)
    return other if other.is_a?(IPAddr)
    self.class.new(other, other.is_a?(Integer) ? @family : Socket::AF_UNSPEC)
  end
end
