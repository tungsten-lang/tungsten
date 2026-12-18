# frozen_string_literal: true

class Date
  FORMATS = {
    "c" => "%a %b %e %T %Y", "+" => "%a %b %e %T %Z %Y",
    "D" => "%m/%d/%y", "x" => "%m/%d/%y", "F" => "%Y-%m-%d",
    "R" => "%H:%M", "r" => "%I:%M:%S %p", "T" => "%H:%M:%S",
    "X" => "%H:%M:%S", "v" => "%e-%^b-%Y"
  }.freeze

  def strftime(format = nil)
    return to_s if format.nil?
    format.gsub(/%([-_0^#:]*)([0-9]*)([EO]?)(.)/) do |token|
      flags = $1
      width = $2.to_i
      code = $4
      text = format_part(code, flags, width)
      text = token if text.nil?
      if width > text.size && !flags.include?("-")
        pad = flags.delete("#:^")[-1] == "0" ? "0" : " "
        text = text.rjust(width, pad)
      end
      text = text.upcase if flags.include?("^")
      text = text.swapcase if flags.include?("#")
      text
    end
  end

  def format_part(code, flags, width)
    return strftime(FORMATS[code]) if FORMATS.key?(code)
    hours = (@day_fraction * 24).floor
    seconds = @day_fraction * 86400
    case code
    when "%" then return "%"
    when "t" then return "\t"
    when "n" then return "\n"
    when "a" then return ABBR_DAYNAMES[wday]
    when "A" then return DAYNAMES[wday]
    when "b", "h" then return ABBR_MONTHNAMES[@month]
    when "B" then return MONTHNAMES[@month]
    when "p" then return hours < 12 ? "AM" : "PM"
    when "P" then return hours < 12 ? "am" : "pm"
    when "N", "L"
      width = (code == "L" ? 3 : 9) if width == 0
      raise Errno::ERANGE if width > 1000000
      fraction = seconds - seconds.floor
      return (fraction * 10**width).floor.to_s.rjust(width, "0")
    when "z", "Z"
      offset = (@offset * 86400).to_i
      sign = offset < 0 ? "-" : "+"
      absolute = offset.abs
      digits = absolute.div(3600)
      minutes = absolute.div(60) % 60
      if flags.include?("::")
        return sign + sprintf("%02d:%02d:%02d", digits, minutes, absolute % 60)
      end
      pattern = code == "Z" || flags.include?(":") ? "%02d:%02d" : "%02d%02d"
      return sign + sprintf(pattern, digits, minutes)
    when "Q", "s"
      scale = code == "s" ? 86400 : 86400000
      return ((@jd - 2440588 + @day_fraction - @offset) * scale).floor.to_s
    end

    value = case code
            when "Y" then @year
            when "y" then @year % 100
            when "C" then @year.div(100)
            when "m" then @month
            when "d", "e" then @day
            when "j" then yday
            when "G" then cwyear
            when "g" then cwyear % 100
            when "V" then cweek
            when "w" then wday
            when "u" then cwday
            when "U" then (yday + 6 - wday).div(7)
            when "W" then (yday + 6 - (wday + 6) % 7).div(7)
            when "H", "k" then hours
            when "I", "l" then (hours + 11) % 12 + 1
            when "M" then seconds.floor.div(60) % 60
            when "S" then seconds.floor % 60
            end
    return nil if value.nil?
    if width == 0
      width = 2
      width = 1 if "wu".include?(code)
      width = 3 if code == "j"
      width = 4 if "YG".include?(code)
    end
    return value.to_s if flags.include?("-")
    pad = flags.include?("_") || ("ekl".include?(code) && !flags.include?("0")) ? " " : "0"
    sign = value < 0 ? "-" : ""
    sign + value.abs.to_s.rjust(width, pad)
  end
  private :format_part

  def asctime
    strftime("%c")
  end
  alias ctime asctime

  def iso8601(digits = 0)
    return to_s unless is_a?(DateTime)
    stamp = strftime("%FT%T")
    stamp += "." + strftime("%#{digits}N") if digits > 0
    stamp + zone
  end
  alias xmlschema iso8601

  def rfc3339(digits = 0)
    to_datetime.iso8601(digits)
  end

  def rfc2822
    strftime("%a, %d %b %Y %T %z")
  end
  alias rfc822 rfc2822

  def httpdate
    to_datetime.new_offset(0).strftime("%a, %d %b %Y %T GMT")
  end
end
