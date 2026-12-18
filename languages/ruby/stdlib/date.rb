# frozen_string_literal: true

# Julian day numbers advance continuously across a civil calendar reform.
# Keep the fraction of a local day separate from the offset from UTC.
class Date
  include Comparable

  class Error < ArgumentError
  end

  class Infinity < Numeric
    attr_reader :sign

    def initialize(sign = 1)
      @sign = sign <=> 0
    end

    def zero?
      false
    end

    def finite?
      false
    end

    def infinite?
      @sign == 0 ? nil : @sign
    end

    def nan?
      @sign == 0
    end

    def abs
      Infinity.new
    end

    def +@
      self
    end

    def -@
      Infinity.new(-@sign)
    end

    def <=>(other)
      return @sign <=> other.sign if other.is_a?(Infinity)
      return @sign <=> other.infinite? if other.is_a?(Float) && other.infinite?
      @sign
    end

    def coerce(other)
      [-@sign, @sign]
    end

    def to_f
      @sign * Float::INFINITY
    end
  end

  ITALY = 2299161
  ENGLAND = 2361222
  JULIAN = Float::INFINITY
  GREGORIAN = -Float::INFINITY

  MONTHNAMES = [nil, "January", "February", "March", "April", "May", "June", "July", "August",
                "September", "October", "November", "December"].freeze
  ABBR_MONTHNAMES = [nil, "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].freeze
  DAYNAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"].freeze
  ABBR_DAYNAMES = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].freeze

  # Start the arithmetic year in March so a leap day is its final day.
  module Calendar
    def self.march(year, gregorian)
      first = 365 * year + year.div(4) + 1721118
      return first unless gregorian
      first + 2 - year.div(100) + year.div(400)
    end

    def self.civil(jd, start)
      modern = jd >= start
      if modern
        year = ((jd - 1721120) * 400).div(146097)
      else
        year = ((jd - 1721118) * 4).div(1461)
      end
      year -= 1 if march(year, modern) > jd
      year += 1 if march(year + 1, modern) <= jd
      ordinal = jd - march(year, modern)
      m = (5 * ordinal + 2).div(153)
      day = ordinal - (153 * m + 2).div(5) + 1
      m < 10 ? [year, m + 3, day] : [year + 1, m - 9, day]
    end

    def self.number(year, month, day, start)
      month += 13 if month < 0
      raise Error, "invalid date" if month < 1 || month > 12
      if day < 0
        following = month == 12 ? number(year + 1, 1, 1, start) : number(year, month + 1, 1, start)
        jd = following + day
        raise Error, "invalid date" unless civil(jd, start)[1] == month && day >= -31
        return jd
      end
      raise Error, "invalid date" if day < 1 || day > 31
      y = month < 3 ? year - 1 : year
      m = (month + 9) % 12
      ordinal = (153 * m + 2).div(5) + day - 1
      jd = march(y, true) + ordinal
      jd = march(y, false) + ordinal if jd < start
      raise Error, "invalid date" unless civil(jd, start) == [year, month, day]
      jd
    end

    def self.first_week(year, start)
      fourth = number(year, 1, 4, start)
      fourth - fourth % 7
    end

    def self.commercial(year, week, weekday, start)
      weekday += 8 if weekday < 0
      first = first_week(year, start)
      following = first_week(year + 1, start)
      week += 1 + (following - first).div(7) if week < 0
      jd = first + 7 * (week - 1) + weekday - 1
      raise Error, "invalid date" if weekday < 1 || weekday > 7 || jd < first || jd >= following
      jd
    end

    def self.ordinal(year, day, start)
      first = number(year, 1, 1, start)
      following = number(year + 1, 1, 1, start)
      jd = day < 0 ? following + day : first + day - 1
      raise Error, "invalid date" if jd < first || jd >= following
      jd
    end
  end

  def self.julian_leap?(year)
    year % 4 == 0
  end

  def self.gregorian_leap?(year)
    year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
  end

  def self.leap?(year)
    gregorian_leap?(year)
  end

  def self.valid_jd?(jd, start = ITALY)
    jd.is_a?(Numeric)
  end

  def self.valid_civil?(year, month, day, start = ITALY)
    Calendar.number(year, month, day, start)
    true
  rescue Error, TypeError
    false
  end

  def self.valid_date?(*args)
    valid_civil?(*args)
  end

  def self.valid_ordinal?(year, day, start = ITALY)
    Calendar.ordinal(year, day, start)
    true
  rescue Error, TypeError
    false
  end

  def self.valid_commercial?(year, week, weekday, start = ITALY)
    Calendar.commercial(year, week, weekday, start)
    true
  rescue Error, TypeError
    false
  end

  def self.civil(*args)
    new(*args)
  end

  def self.jd(day = 0, start = ITALY)
    allocate.send(:set_day, day, 0, start)
  end

  def self.ordinal(year = -4712, day = 1, start = ITALY)
    jd(Calendar.ordinal(year, day, start), start)
  end

  def self.commercial(year = -4712, week = 1, weekday = 1, start = ITALY)
    jd(Calendar.commercial(year, week, weekday, start), start)
  end

  def self.today(start = ITALY)
    now = Time.now
    new(now.year, now.month, now.day, start)
  end

  def initialize(year = -4712, month = 1, day = 1, start = ITALY)
    jd = Calendar.number(year, month, day.floor, start)
    set_day(jd + (day - day.floor), 0, start)
  end

  def set_day(local, offset, start)
    @jd = local.floor
    @day_fraction = (local - @jd).to_r
    @offset = offset.to_r
    @start = start.to_f
    @year, @month, @day = Calendar.civil(@jd, @start)
    self
  end
  private :set_day

  attr_reader :jd, :year, :month, :day, :start, :day_fraction
  alias mon month
  alias mday day

  def ajd
    @jd + @day_fraction - @offset - Rational(1, 2)
  end

  def amjd
    ajd - Rational(4800001, 2)
  end

  def mjd
    @jd - 2400001
  end

  def ld
    @jd - 2299160
  end

  def julian?
    @jd < @start
  end

  def gregorian?
    !julian?
  end

  def leap?
    Date.valid_civil?(@year, 2, 29, @start)
  end

  def yday
    @jd - Calendar.number(@year, 1, 1, @start) + 1
  end

  def wday
    (@jd + 1) % 7
  end

  def cwday
    @jd % 7 + 1
  end

  def cwyear
    Calendar.civil(@jd + 4 - cwday, @start).first
  end

  def cweek
    (@jd - Calendar.first_week(cwyear, @start)).div(7) + 1
  end

  DAYNAMES.each_with_index do |name, index|
    define_method(name.downcase + "?") { wday == index }
  end

  def <=>(other)
    return ajd <=> other.ajd if other.is_a?(Date)
    return ajd <=> other if other.is_a?(Numeric)
    nil
  end

  def ===(other)
    @jd == (other.is_a?(Date) ? other.jd : other)
  end

  def eql?(other)
    other.is_a?(Date) && ajd == other.ajd
  end

  def hash
    ajd.hash
  end

  def with_day(local, offset = @offset, start = @start)
    self.class.allocate.send(:set_day, local, offset, start)
  end
  private :with_day

  def +(days)
    raise TypeError, "expected numeric" unless days.is_a?(Numeric)
    days = Rational((days * 86400000000000).round, 86400000000000) if days.is_a?(Float)
    with_day(@jd + @day_fraction + days)
  end

  def -(other)
    return ajd - other.ajd if other.is_a?(Date)
    raise TypeError, "expected numeric" unless other.is_a?(Numeric)
    self + (-other)
  end

  def >>(months)
    raise TypeError, "expected numeric" unless months.is_a?(Numeric)
    total = @month - 1 + months.to_i
    year = @year + total.div(12)
    month = total % 12 + 1
    day = @day
    day -= 1 until Date.valid_civil?(year, month, day, @start)
    with_day(Calendar.number(year, month, day, @start) + @day_fraction)
  end

  def <<(months)
    raise TypeError, "expected numeric" unless months.is_a?(Numeric)
    self >> (-months)
  end

  def next_day(n = 1)
    self + n
  end

  def prev_day(n = 1)
    self - n
  end

  def next_month(n = 1)
    self >> n
  end

  def prev_month(n = 1)
    self << n
  end

  def next_year(n = 1)
    self >> (12 * n)
  end

  def prev_year(n = 1)
    self << (12 * n)
  end

  def succ
    self + 1
  end
  alias next succ

  def new_start(start = ITALY)
    with_day(@jd + @day_fraction, @offset, start)
  end

  def italy
    new_start(ITALY)
  end

  def england
    new_start(ENGLAND)
  end

  def gregorian
    new_start(GREGORIAN)
  end

  def julian
    new_start(JULIAN)
  end

  def step(limit, step = 1)
    return enum_for(:step, limit, step) unless block_given?
    current = self
    while step < 0 ? current >= limit : current <= limit
      yield current
      current += step
    end
    self
  end

  def upto(limit, &block)
    step(limit, 1, &block)
  end

  def downto(limit, &block)
    step(limit, -1, &block)
  end

  def deconstruct_keys(keys)
    fields = { year: @year, month: @month, day: @day, yday: yday, wday: wday }
    if is_a?(DateTime)
      fields.merge!(hour: hour, min: min, sec: sec, sec_fraction: sec_fraction, zone: zone)
    end
    return fields if keys.nil?
    raise TypeError, "wrong argument type #{keys.class} (expected Array or nil)" unless keys.is_a?(Array)
    fields.slice(*keys)
  end

  def to_s
    sign = @year < 0 ? "-" : ""
    sign + sprintf("%04d-%02d-%02d", @year.abs, @month, @day)
  end

  def to_date
    self
  end

  def to_datetime
    DateTime.jd(@jd, 0, 0, 0, 0, @start)
  end

  def to_time
    Time.local(@year, @month, @day)
  end
end

class DateTime < Date
  ZONES = {"Z" => 0, "UTC" => 0, "UT" => 0, "GMT" => 0, "EST" => -5, "EDT" => -4,
           "CST" => -6, "CDT" => -5, "MST" => -7, "MDT" => -6, "PST" => -8, "PDT" => -7}.freeze

  def self.zone_offset(value)
    if value.is_a?(String)
      return Rational(ZONES[value.upcase], 24) if ZONES.key?(value.upcase)
      sign = value.start_with?("-") ? -1 : 1
      digits = value.delete("+:-")
      seconds = digits[0, 2].to_i * 3600 + digits[2, 2].to_i * 60 + digits[4, 2].to_i
      return Rational(seconds * sign, 86400)
    end
    return Rational((value * 86400).round, 86400) if value.is_a?(Float)
    value.to_r
  end

  def self.clock(hour, minute, second)
    hour += 24 if hour < 0
    minute += 60 if minute < 0
    second += 60 if second < 0
    raise Error, "invalid date" if hour < 0 || hour > 24 || minute < 0 || minute >= 60 || second < 0 || second >= 60
    raise Error, "invalid date" if hour == 24 && (minute != 0 || second != 0)
    raise Error, "invalid fraction" if hour != hour.to_i || minute != minute.to_i
    second = Rational((second * 1000000000).round, 1000000000) if second.is_a?(Float)
    (hour * 3600 + minute * 60 + second).to_r / 86400
  end

  def self.jd(day = 0, hour = 0, minute = 0, second = 0, offset = 0, start = ITALY)
    allocate.send(:set_day, day + clock(hour, minute, second), zone_offset(offset), start)
  end

  def self.ordinal(year = -4712, day = 1, hour = 0, minute = 0, second = 0, offset = 0, start = ITALY)
    jd(Calendar.ordinal(year, day, start), hour, minute, second, offset, start)
  end

  def self.commercial(year = -4712, week = 1, weekday = 1, hour = 0, minute = 0, second = 0, offset = 0, start = ITALY)
    jd(Calendar.commercial(year, week, weekday, start), hour, minute, second, offset, start)
  end

  def self.now(start = ITALY)
    Time.now.to_datetime.new_start(start)
  end

  def initialize(year = -4712, month = 1, day = 1, hour = nil, minute = nil, second = nil, offset = 0, start = ITALY)
    raise Error, "invalid fraction" if hour && day.floor != day
    raise Error, "invalid fraction" if minute && hour.floor != hour
    raise Error, "invalid fraction" if second && minute.floor != minute
    if hour && minute.nil?
      day += (hour - hour.floor).to_r / 24
      hour = hour.floor
    end
    if minute && second.nil?
      second = (minute - minute.floor) * 60
      minute = minute.floor
    end
    days = Calendar.number(year, month, day.floor, start)
    fraction = (day - day.floor) + DateTime.clock(hour || 0, minute || 0, second || 0)
    set_day(days + fraction, DateTime.zone_offset(offset), start)
  end

  attr_reader :offset

  def hour
    (@day_fraction * 24).floor
  end

  def min
    (@day_fraction * 1440).floor % 60
  end
  alias minute min

  def sec
    (@day_fraction * 86400).floor % 60
  end
  alias second sec

  def sec_fraction
    seconds = @day_fraction * 86400
    seconds - seconds.floor
  end
  alias second_fraction sec_fraction

  def new_offset(value = 0)
    offset = DateTime.zone_offset(value)
    with_day(@jd + @day_fraction - @offset + offset, offset)
  end

  def zone
    minutes = (@offset * 1440).to_i
    sign = minutes < 0 ? "-" : "+"
    sign + sprintf("%02d:%02d", minutes.abs.div(60), minutes.abs % 60)
  end

  def to_s
    super + sprintf("T%02d:%02d:%02d", hour, min, sec) + zone
  end

  def to_datetime
    self
  end

  def to_date
    Date.jd(@jd, @start)
  end

  def to_time
    Time.at((@jd - 2440588 + @day_fraction - @offset) * 86400, in: (@offset * 86400).to_i)
  end
end

class Time
  def to_date
    Date.new(year, month, day, Date::GREGORIAN).italy
  end

  def to_datetime
    DateTime.new(year, month, day, hour, min, sec + subsec, Rational(utc_offset, 86400), Date::GREGORIAN).italy
  end
end

require_relative "date_format"
require_relative "date_parse"
