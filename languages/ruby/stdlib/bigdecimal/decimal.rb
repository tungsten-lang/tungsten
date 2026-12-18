# Arithmetic backend for the Ruby bigdecimal gem. A finite value is
# polarity * coefficient * 10**shift. Keeping the exponent separate
# makes very small nonzero numbers and very large powers of ten cheap.
class BigDecimal < Numeric
  VERSION = "4.0.1"
  BASE = 1_000_000_000
  SIGN_NaN = 0
  SIGN_POSITIVE_ZERO = 1
  SIGN_NEGATIVE_ZERO = -1
  SIGN_POSITIVE_FINITE = 2
  SIGN_NEGATIVE_FINITE = -2
  SIGN_POSITIVE_INFINITE = 3
  SIGN_NEGATIVE_INFINITE = -3

  EXCEPTION_ALL = 255
  EXCEPTION_INFINITY = EXCEPTION_OVERFLOW = 1
  EXCEPTION_NaN = 2
  EXCEPTION_UNDERFLOW = 4
  EXCEPTION_ZERODIVIDE = 16
  ROUND_MODE = 256
  ROUND_UP = 1
  ROUND_DOWN = 2
  ROUND_HALF_UP = 3
  ROUND_HALF_DOWN = 4
  ROUND_CEILING = 5
  ROUND_FLOOR = 6
  ROUND_HALF_EVEN = 7
  ROUNDING = {
    up: ROUND_UP, down: ROUND_DOWN, truncate: ROUND_DOWN,
    half_up: ROUND_HALF_UP, default: ROUND_HALF_UP, half_down: ROUND_HALF_DOWN,
    ceiling: ROUND_CEILING, ceil: ROUND_CEILING, floor: ROUND_FLOOR,
    half_even: ROUND_HALF_EVEN, banker: ROUND_HALF_EVEN
  }.freeze

  def self.double_fig
    Float::DIG + 1
  end

  def self.limit(value = nil)
    prior = Thread.current[:__decimal_limit] || 0
    if value
      raise ArgumentError, "argument must be positive" if value < 0
      Thread.current[:__decimal_limit] = value
    end
    prior
  end

  def self.save_limit
    saved = limit
    begin
      yield
    ensure
      limit(saved)
    end
  end

  def self.rounding(mode)
    number = ROUNDING[mode] || mode
    return number if number.is_a?(Integer) && number.between?(1, 7)
    raise ArgumentError, "invalid rounding mode (#{mode})"
  end

  def self.mode(flag, value = nil)
    if flag == ROUND_MODE
      Thread.current[:__decimal_round] = rounding(value) unless value.nil?
      return Thread.current[:__decimal_round] || ROUND_HALF_UP
    end
    mask = Thread.current[:__decimal_exceptions] || 0
    unless value.nil?
      raise ArgumentError, "second argument must be true or false" unless value == true || value == false
      mask = value ? (mask | flag) : (mask & ~flag)
      Thread.current[:__decimal_exceptions] = mask
    end
    mask
  end

  def self.signal(flag, reason)
    raise FloatDomainError, reason unless (mode(EXCEPTION_ALL) & flag).zero?
  end

  def self.special(direction)
    if direction.zero?
      signal(EXCEPTION_NaN, "Computation results in 'NaN'")
    else
      signal(EXCEPTION_INFINITY, "Computation results in 'Infinity'")
    end
    new(direction, nil, 0)
  end

  def self.convert(value, precision = nil)
    raise ArgumentError, "negative precision" if precision && precision < 0
    case value
    when BigDecimal
      value
    when Integer
      new(value < 0 ? -1 : 1, value.abs, 0)
    when Rational
      raise ArgumentError, "can't omit precision for a Rational" unless precision
      convert(value.numerator).div(value.denominator, precision)
    when Float
      return special(0) if value.nan?
      return special(value.infinite?) if value.infinite?
      raise ArgumentError, "precision too large" if precision && precision > double_fig
      result = convert(value.to_s)
      precision && precision > 0 ? result.significant(precision) : result
    else
      text = String.try_convert(value)
      raise TypeError, "can't convert #{value.class} into BigDecimal" unless text
      parse(text.strip)
    end
  end

  def self.parse(text)
    return special(0) if text == "NaN"
    return special(1) if text == "Infinity" || text == "+Infinity"
    return special(-1) if text == "-Infinity"
    if text.include?("_")
      raise ArgumentError, "invalid underscore" if text.match?(/(?<!\d)_|_(?!\d)/)
      text = text.delete("_")
    end
    parts = /\A([+-]?)(\d*)(?:\.(\d*))?(?:[dDeE]([+-]?\d+))?\z/.match(text)
    if !parts || (parts[2].empty? && parts[3].to_s.empty?)
      raise ArgumentError, "invalid value for BigDecimal(): #{text.inspect}"
    end
    fraction = parts[3].to_s
    digits = parts[2] + fraction
    new(parts[1] == "-" ? -1 : 1, digits.to_i, parts[4].to_i - fraction.size)
  end

  def self.interpret_loosely(text)
    number = text.lstrip[/\A[+-]?(?:Infinity|NaN|(?:\d+(?:\.\d*)?|\.\d+)(?:[eEdD][+-]?\d+)?)/]
    parse(number || "0")
  end

  attr_reader :polarity, :coefficient, :shift, :exponent

  def initialize(direction, magnitude, shift)
    @polarity = direction
    @coefficient = magnitude
    @shift = @exponent = 0
    if magnitude && !magnitude.zero?
      text = magnitude.to_s
      @exponent = shift + text.length
      if @exponent > 0x7fffffffffffffff
        BigDecimal.signal(EXCEPTION_OVERFLOW, "exponent overflow")
        @coefficient = nil
        @exponent = 0
      elsif @exponent < -0x7fffffffffffffff
        BigDecimal.signal(EXCEPTION_UNDERFLOW, "exponent underflow")
        @coefficient = @exponent = 0
      else
        if text.end_with?("0")
          text = text.sub(/0+\z/, "")
          @coefficient = text.to_i
        end
        @shift = @exponent - text.length
      end
    end
    freeze
  end

  NAN = new(0, nil, 0)
  INFINITY = new(1, nil, 0)
  private_class_method :new

  def self.build(direction, magnitude, shift)
    new(direction, magnitude, shift)
  end

  def dup
    self
  end

  def clone(freeze: nil)
    self
  end

  def finite?
    !@coefficient.nil?
  end

  def nan?
    @polarity.zero?
  end

  def infinite?
    @polarity unless finite? || nan?
  end

  def zero?
    @coefficient == 0
  end

  def nonzero?
    self unless zero?
  end

  def sign
    return @polarity * 3 unless finite?
    zero? ? @polarity : @polarity * 2
  end

  def split
    digits = finite? ? @coefficient.to_s : (nan? ? "NaN" : "Infinity")
    [@polarity, digits, 10, @exponent]
  end

  def scale
    @shift.negative? ? -@shift : 0
  end

  def precision
    [0, @exponent].max + scale
  end

  def n_significant_digits
    @exponent - @shift
  end

  def _decimal_shift(amount)
    BigDecimal.build(@polarity, @coefficient, @shift + amount)
  end

  def hash
    [zero? ? 0 : @polarity, @coefficient, @shift].hash
  end

  def to_s(format = "")
    format = format.to_s
    prefix = @polarity < 0 ? "-" : (format[/\A[+ ]/] || "")
    width = format[/\d+/].to_i
    digits = split[1]
    if !finite?
      value = digits
    elsif zero?
      value = "0.0"
    elsif format.end_with?("F", "f")
      if @exponent <= 0
        whole = "0"
        fraction = "0" * -@exponent + digits
      elsif @shift >= 0
        whole = digits + "0" * @shift
        fraction = "0"
      else
        whole = digits[0, @exponent]
        fraction = digits[@exponent..-1]
      end
      whole = group_digits(whole.reverse, width).reverse
      value = whole + "." + group_digits(fraction, width)
    else
      value = "0." + group_digits(digits, width) + "e" + @exponent.to_s
    end
    (prefix + value).force_encoding(Encoding::US_ASCII)
  end
  alias inspect to_s

  def group_digits(digits, width)
    return digits if width <= 0 || width >= digits.length
    digits.scan(/.{1,#{width}}/).join(" ")
  end

  def to_f
    return Float::NAN if nan?
    return @polarity * Float::INFINITY if infinite?
    to_s.to_f
  end

  def to_i
    raise FloatDomainError, to_s unless finite?
    return 0 if @exponent <= 0
    n = @shift < 0 ? @coefficient / (10 ** -@shift) : @coefficient * 10**@shift
    @polarity * n
  end
  alias to_int to_i

  def to_r
    raise FloatDomainError, to_s unless finite?
    Rational(@polarity * @coefficient) * 10**@shift
  end

  def +@
    self
  end

  def -@
    BigDecimal.build(-@polarity, @coefficient, @shift)
  end

  def abs
    @polarity < 0 ? -self : self
  end

  def coerce(other)
    [decimal_operand(other), self]
  end

  def decimal_operand(other)
    case other
    when BigDecimal then other
    when Float, Integer then BigDecimal.convert(other)
    when Rational then BigDecimal.convert(other, [n_significant_digits, BigDecimal.double_fig * 2].max)
    else
      raise TypeError, "#{other.class} can't be coerced into BigDecimal"
    end
  end

  def <=>(other)
    return coerced_operation(other, :<=>) unless known_operand?(other)
    other = decimal_operand(other)
    return nil if nan? || other.nan?
    return 0 if zero? && other.zero?
    return sign <=> other.sign if sign != other.sign
    return 0 unless finite?
    cmp = @exponent <=> other.exponent
    cmp = @coefficient.to_s <=> other.coefficient.to_s if cmp.zero?
    cmp * @polarity
  rescue TypeError
    nil
  end

  def ==(other)
    (self <=> other) == 0
  end
  alias eql? ==
  alias === ==

  def comparison(other)
    result = self <=> other
    if result.nil? && !nan? && !(other.respond_to?(:nan?) && other.nan?)
      raise ArgumentError, "comparison of BigDecimal with #{other.class} failed"
    end
    result
  end

  def <(other)
    comparison(other) == -1
  end

  def >(other)
    comparison(other) == 1
  end

  def <=(other)
    cmp = comparison(other)
    !cmp.nil? && cmp <= 0
  end

  def >=(other)
    cmp = comparison(other)
    !cmp.nil? && cmp >= 0
  end
end

module Kernel
  def BigDecimal(value, precision = nil, exception: true)
    BigDecimal.convert(value, precision)
  rescue ArgumentError, TypeError
    raise if exception
    nil
  end
  module_function :BigDecimal
end

class BigDecimal
  # Compute rounding from the exact remainder. This also handles a tie
  # in division without first rounding to a temporary decimal precision.
  def self.rounded(numerator, denominator, direction, mode)
    q, r = numerator.divmod(denominator)
    return q if r.zero?
    increase = case mode
    when ROUND_UP then true
    when ROUND_DOWN then false
    when ROUND_CEILING then direction > 0
    when ROUND_FLOOR then direction < 0
    when ROUND_HALF_UP then 2 * r >= denominator
    when ROUND_HALF_DOWN then 2 * r > denominator
    when ROUND_HALF_EVEN then 2 * r > denominator || (2 * r == denominator && q.odd?)
    end
    increase ? q + 1 : q
  end

  def quantize(places, mode)
    return self unless finite? && !zero?
    count = -@shift - places
    return self if count <= 0
    if count > n_significant_digits
      # All digits lie below the first discarded place.
      rounded = BigDecimal.rounded(1, 10, @polarity, mode)
    else
      rounded = BigDecimal.rounded(@coefficient, 10**count, @polarity, mode)
    end
    BigDecimal.build(@polarity, rounded, -places)
  end

  def significant(precision)
    raise TypeError, "precision must be an Integer" unless precision.is_a?(Integer)
    precision = BigDecimal.limit if precision.zero?
    return self if precision.zero? || precision >= n_significant_digits
    raise ArgumentError, "negative precision" if precision < 0
    quantize(precision - @exponent, BigDecimal.mode(ROUND_MODE))
  end

  def round(places = nil, mode = nil, half: nil)
    mode = :"half_#{half}" if half
    rounding = mode ? BigDecimal.rounding(mode) : BigDecimal.mode(ROUND_MODE)
    result = quantize(places || 0, rounding)
    places.nil? ? result.to_i : result
  end

  def truncate(places = nil)
    result = quantize(places || 0, ROUND_DOWN)
    places.nil? ? result.to_i : result
  end

  def floor(places = nil)
    result = quantize(places || 0, ROUND_FLOOR)
    places.nil? ? result.to_i : result
  end

  def ceil(places = nil)
    result = quantize(places || 0, ROUND_CEILING)
    places.nil? ? result.to_i : result
  end

  def fix
    quantize(0, ROUND_DOWN)
  end

  def frac
    return self unless finite? && @exponent > 0
    magnitude = @shift < 0 ? @coefficient % (10**-@shift) : 0
    BigDecimal.build(@polarity, magnitude, @shift)
  end

  def +(other)
    add(other, 0)
  end

  def -(other)
    sub(other, 0)
  end

  def *(other)
    mult(other, 0)
  end

  def /(other)
    quo(other)
  end

  def known_operand?(value)
    value.is_a?(BigDecimal) || value.is_a?(Integer) || value.is_a?(Rational) || value.is_a?(Float)
  end

  def coerced_operation(other, operation)
    raise TypeError, "#{other.class} can't be coerced into BigDecimal" unless other.respond_to?(:coerce)
    pair = other.coerce(self)
    raise TypeError, "coerce must return [x, y]" unless pair.is_a?(Array) && pair.size == 2
    pair[0].public_send(operation, pair[1])
  end

  def add(other, precision)
    return coerced_operation(other, :+) unless known_operand?(other)
    other = decimal_operand(other)
    return BigDecimal.special(0) if nan? || other.nan?
    if infinite? || other.infinite?
      return BigDecimal.special(0) if infinite? && other.infinite? && @polarity != other.polarity
      return BigDecimal.special(infinite? || other.infinite?)
    end
    if zero? && other.zero?
      return BigDecimal.build([@polarity, other.polarity].max, 0, 0)
    end
    return other.significant(precision) if zero?
    return significant(precision) if other.zero?
    common = [@shift, other.shift].min
    a = @polarity * @coefficient * 10**(@shift - common)
    b = other.polarity * other.coefficient * 10**(other.shift - common)
    sum = a + b
    BigDecimal.build(sum < 0 ? -1 : 1, sum.abs, common).significant(precision)
  end

  def sub(other, precision)
    return coerced_operation(other, :-) unless known_operand?(other)
    add(-decimal_operand(other), precision)
  end

  def mult(other, precision)
    return coerced_operation(other, :*) unless known_operand?(other)
    other = decimal_operand(other)
    direction = @polarity * other.polarity
    unless finite? && other.finite?
      return BigDecimal.special(zero? || other.zero? ? 0 : direction)
    end
    BigDecimal.build(direction, @coefficient * other.coefficient, @shift + other.shift).significant(precision)
  end

  def quo(other, precision = 0)
    return coerced_operation(other, :/) unless known_operand?(other)
    other = decimal_operand(other)
    direction = @polarity * other.polarity
    return BigDecimal.special(0) if nan? || other.nan? || (infinite? && other.infinite?)
    if other.zero?
      BigDecimal.signal(EXCEPTION_ZERODIVIDE, "Divide by zero")
      return BigDecimal.special(zero? ? 0 : direction)
    end
    return BigDecimal.special(direction) if infinite?
    return BigDecimal.build(direction, 0, 0) if zero? || other.infinite?
    precision = BigDecimal.limit if precision.zero?
    if precision.zero?
      precision = [self.precision, other.precision, BigDecimal.double_fig].max + BigDecimal.double_fig
      # An exact quotient needs no zero padding even for extreme shifts.
      if precision > 128
        gcd = @coefficient.gcd(other.coefficient)
        rest = other.coefficient / gcd
        twos = fives = 0
        while rest.even?
          rest /= 2
          twos += 1
        end
        while rest % 5 == 0
          rest /= 5
          fives += 1
        end
        if rest == 1
          k = [twos, fives].max
          digits = (@coefficient / gcd) * 2**(k - twos) * 5**(k - fives)
          return BigDecimal.build(direction, digits, @shift - other.shift - k).significant(precision)
        end
      end
    end
    raise ArgumentError, "negative precision" if precision < 0
    # Align leading digits before computing the requested number of
    # significant places. Only the final exponent depends on the shifts.
    places = precision - n_significant_digits + other.n_significant_digits
    places -= 1 if @coefficient.to_s >= other.coefficient.to_s
    numerator = @coefficient
    denominator = other.coefficient
    if places >= 0
      numerator *= 10**places
    else
      denominator *= 10**-places
    end
    n = BigDecimal.rounded(numerator, denominator, direction, BigDecimal.mode(ROUND_MODE))
    BigDecimal.build(direction, n, @shift - other.shift - places)
  end

  def div(other, precision = nil)
    return quo(other, precision) unless precision.nil?
    return coerced_operation(other, :div) unless known_operand?(other)
    divmod(other).first
  end

  def divmod(other)
    return coerced_operation(other, :divmod) unless known_operand?(other)
    other = decimal_operand(other)
    raise FloatDomainError, "NaN" if nan? || other.nan?
    raise ZeroDivisionError, "divided by 0" if other.zero?
    raise FloatDomainError, to_s if infinite?
    if other.infinite?
      return [-1, other] if !zero? && @polarity != other.polarity
      return [0, self]
    end
    common = [@shift, other.shift].min
    a = @polarity * @coefficient * 10**(@shift - common)
    b = other.polarity * other.coefficient * 10**(other.shift - common)
    q, r = a.divmod(b)
    [q, BigDecimal.build(r < 0 ? -1 : 1, r.abs, common)]
  end

  def %(other)
    return coerced_operation(other, :%) unless known_operand?(other)
    return BigDecimal.special(0) if !finite? || decimal_operand(other).nan?
    divmod(other).last
  end
  alias modulo %

  def remainder(other)
    return coerced_operation(other, :remainder) unless known_operand?(other)
    other = decimal_operand(other)
    return BigDecimal.special(0) if !finite? || other.nan?
    return self if other.infinite?
    r = self % other
    r.zero? || r.polarity == @polarity ? r : r - other
  end
end
