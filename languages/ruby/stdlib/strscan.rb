# Scanning positions and lengths count bytes. Character-aware operations
# decode with the source string's encoding. A probe changes the last match
# without consuming it, so #unscan must save the previous cursor separately.
class StringScanner
  Version = "3.1.8".freeze
  class Error < StandardError
  end

  def self.must_C_version
    self
  end

  attr_reader :string, :pos
  alias pointer pos

  def initialize(source, duplicate = false, fixed_anchor: false)
    @fixed_anchor = !!fixed_anchor
    self.string = source
  end

  def string=(source)
    @string = coerce_string(source)
    reset
    source
  end

  def concat(value)
    @string << coerce_string(value)
    self
  end
  alias << concat

  def fixed_anchor?
    @fixed_anchor
  end

  def pos=(value)
    n = value.to_int
    n += @string.bytesize if n < 0
    raise RangeError, "index out of range" if n < 0 || n > @string.bytesize
    @pos = n
  end
  alias pointer= pos=

  def charpos
    @string.byteslice(0, @pos).length
  end

  def beginning_of_line?
    @pos == 0 || @string.getbyte(@pos - 1) == 10
  end
  alias bol? beginning_of_line?

  def reset
    @pos = 0
    clear_match
    self
  end

  def terminate
    @pos = @string.bytesize
    clear_match
    self
  end

  def eos?
    @pos >= @string.bytesize
  end

  def rest?
    !eos?
  end

  def rest_size
    [@string.bytesize - @pos, 0].max
  end

  def rest
    @string.byteslice(@pos, rest_size) || ""
  end

  def peek(length)
    n = length.to_int
    raise ArgumentError, "negative string size" if n < 0
    @string.byteslice(@pos, n) || ""
  end

  def peek_byte
    @string.getbyte(@pos)
  end

  def getch
    consume(rest[0])
  end

  def get_byte
    consume(eos? ? nil : peek(1))
  end

  def scan_byte
    byte = peek_byte
    get_byte
    byte
  end

  def scan_integer(base: 10)
    unless @string.encoding.ascii_compatible?
      raise Encoding::CompatibilityError, "ASCII incompatible encoding: #{@string.encoding.name}"
    end
    case base
    when 10
      digits = scan(/[+-]?[0-9]+/)
    when 16
      digits = scan(/[+-]?(?:0[xX])?[0-9a-fA-F]+/)
    else
      raise ArgumentError, "Unsupported integer base: #{base}, expected 10 or 16"
    end
    digits && digits.to_i(base)
  end

  def scan(pattern)
    scan_full(pattern, true, true)
  end

  def skip(pattern)
    scan_full(pattern, true, false)
  end

  def check(pattern)
    scan_full(pattern, false, true)
  end

  def match?(pattern)
    scan_full(pattern, false, false)
  end

  def scan_until(pattern)
    search_full(pattern, true, true)
  end

  def skip_until(pattern)
    search_full(pattern, true, false)
  end

  def check_until(pattern)
    search_full(pattern, false, true)
  end

  def exist?(pattern)
    search_full(pattern, false, false)
  end

  def scan_full(pattern, advance, return_string)
    search(pattern, advance, return_string, true)
  end

  def search_full(pattern, advance, return_string)
    search(pattern, advance, return_string, false)
  end

  def unscan
    raise Error, "unscan failed: previous match record not exist" unless matched?
    @pos = @saved
    clear_match
    self
  end

  def matched?
    !@saved.nil?
  end

  def matched
    @string.byteslice(@start, @length) if matched?
  end

  def matched_size
    @length if matched?
  end

  def pre_match
    @string.byteslice(0, @start) if matched?
  end

  def post_match
    @string.byteslice(@start + @length, @string.bytesize) if matched?
  end

  def [](index)
    return nil unless matched?
    unless index.is_a?(String) || index.is_a?(Symbol) || index.is_a?(Integer)
      raise TypeError, "no implicit conversion of #{index.class} into Integer" unless index.respond_to?(:to_int)
      index = index.to_int
    end
    return @match[index] if @match
    if index.is_a?(String) || index.is_a?(Symbol)
      raise IndexError, "undefined group name reference: #{index}"
    end
    [matched][index]
  end

  def values_at(*indices)
    indices.map { |i| self[i] } if matched?
  end

  def captures
    return nil unless matched?
    @match ? @match.captures : []
  end

  def named_captures
    @match ? @match.named_captures : {}
  end

  def size
    return nil unless matched?
    @match ? @match.size : 1
  end

  def inspect
    return "#<#{self.class} fin>" if eos?
    before = ""
    if @pos > 0
      head = @pos > 5 ? "..." + @string.byteslice(@pos - 5, 5) : @string.byteslice(0, @pos)
      before = head.inspect + " "
    end
    tail = peek(5)
    tail += "..." if rest_size > 5
    "#<#{self.class} #{@pos}/#{@string.bytesize} #{before}@ #{tail.inspect}>"
  end

  private

  def coerce_string(value)
    String.try_convert(value) || raise(TypeError, "no implicit conversion into String")
  end

  def clear_match
    @saved = nil
    @match = nil
  end

  def consume(text)
    clear_match
    return nil unless text
    @saved = @pos
    @start = @pos
    @length = text.bytesize
    @pos += @length
    text
  end

  def search(pattern, advance, return_string, anchored)
    clear_match
    if pattern.is_a?(Regexp)
      result = @fixed_anchor ? pattern.match(@string, charpos) : pattern.match(rest)
      return nil unless result
      start = result.bytebegin(0) + (@fixed_anchor ? 0 : @pos)
      return nil if anchored && start != @pos
      @match = result
      length = result[0].bytesize
    else
      text = coerce_string(pattern)
      start = @string.byteindex(text, @pos)
      return nil if start.nil? || (anchored && start != @pos)
      length = text.bytesize
    end
    @saved = @pos
    @start = start
    @length = length
    consumed = start + length - @pos
    @pos += consumed if advance
    return_string ? @string.byteslice(@saved, consumed) : consumed
  end
end

ScanError = StringScanner::Error
