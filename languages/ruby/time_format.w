# Time has a proleptic Gregorian calendar, fractional offsets and an absolute
# epoch. Format the stored components without a libc year or locale limit.
+ RbTimeFormat
  -> new(@vm, @obj, @env)
    @t = @obj.time_value
    @p = @t.parts

  -> pad(text, width, zero)
    count = width - text.size
    return text if count <= 0
    return " " * count + text if !zero
    if text.starts_with?("-") || text.starts_with?("+")
      return text.slice(0, 1) + "0" * count + text.slice(1, text.size - 1)
    "0" * count + text

  -> fraction(width)
    @vm.raise_exc("ArgumentError", "precision too large") if width > 1000000
    return "" if width == 0
    frac = @t.fraction
    remaining = frac.num
    out = StringBuffer()
    while width > 0 && remaining != 0
      remaining *= 10
      out << (remaining / frac.den).to_s
      remaining %= frac.den
      width -= 1
    out.to_s + "0" * width

  -> offset(colons, negative, space, width)
    n = rb_time_round(@t.offset)
    sign = n < 0 || (@t.utc && negative) ? "-" : "+"
    n = n.abs
    hours = n / 3600
    mins = n % 3600 / 60
    secs = n % 60
    tail = ""
    if colons < 3 || mins != 0 || secs != 0
      tail = (colons == 0 ? "" : ":") + rb_time_digits(mins, 2)
    if colons == 2 || (colons == 3 && secs != 0)
      tail += ":" + rb_time_digits(secs, 2)
    raw = sign + rb_time_digits(hours, space ? 1 : 2) + tail
    pad(raw, width == 0 ? 3 + tail.size : width, !space)

  -> zone
    z = @t.zone
    return "" if z == nil
    return z if z.is_a?(String)
    if @vm.lookup_method_on(z, "abbr") != nil
      return rb_to_s(@vm.call_method(z, "abbr", [@obj], RB_EMPTY_KW, nil, @env))
    rb_to_s(z)

  -> part(code, flags, width)
    plain = flags.include?("-")
    space = flags.index("_") != nil
    zero = flags.index("0") != nil
    if zero && space
      space = flags.rindex("_") > flags.rindex("0")
      zero = !space
    case code
    when "%" then return "%"
    when "t" then return "\t"
    when "n" then return "\n"
    when "a", "A"
      day = "Sunday Monday Tuesday Wednesday Thursday Friday Saturday".split(" ")[@t.wday]
      return code == "a" ? day.slice(0, 3) : day
    when "b", "B", "h"
      month = "January February March April May June July August September October November December".split(" ")[@p[1] - 1]
      return code == "B" ? month : month.slice(0, 3)
    when "p" then return @p[3] < 12 ? "AM" : "PM"
    when "P" then return @p[3] < 12 ? "am" : "pm"
    when "Z" then return zone()
    when "z"
      colons = flags.include?(":::") ? 3 : (flags.include?("::") ? 2 : (flags.include?(":") ? 1 : 0))
      return offset(colons, plain, space, width)
    when "L", "N" then return fraction(width > 0 ? width : (code == "N" ? 9 : 3))
    when "D", "x" then return render("%m/%d/%y")
    when "F" then return render("%Y-%m-%d")
    when "X", "T" then return render("%H:%M:%S")
    when "r" then return render("%I:%M:%S %p")
    when "R" then return render("%H:%M")
    when "c" then return render("%a %b %e %T %Y")
    when "v" then return render("%e-%^b-%Y")
    when "Y" then value = @p[0]
    when "y" then value = rb_int_mod(@p[0], 100)
    when "C" then value = rb_int_div(@p[0], 100)
    when "m" then value = @p[1]
    when "d", "e" then value = @p[2]
    when "H", "k" then value = @p[3]
    when "I", "l" then value = (@p[3] + 11) % 12 + 1
    when "M" then value = @p[4]
    when "S" then value = @p[5]
    when "s" then value = @t.whole
    when "j" then value = @t.yday
    when "w" then value = @t.wday
    when "u" then value = (@t.wday + 6) % 7 + 1
    when "U" then value = (@t.yday + 6 - @t.wday) / 7
    when "W" then value = (@t.yday + 6 - (@t.wday + 6) % 7) / 7
    when "G", "g", "V"
      thursday = @t.days + 3 - (@t.wday + 6) % 7
      year = Instant.__days_to_civil(thursday)[0]
      value = year
      value = rb_int_mod(year, 100) if code == "g"
      value = (thursday - Instant.__civil_to_days(year, 1, 1)) / 7 + 1 if code == "V"
    else
      return nil
    return value.to_s if plain
    if width == 0
      width = 2
      width = 1 if "wus".include?(code)
      width = 3 if code == "j"
      width = value < 0 ? 5 : 4 if code == "Y" || code == "G"
    pad(value.to_s, width, zero || (!space && !"ekl".include?(code)))

  -> render(data)
    out = StringBuffer()
    pos = 0
    while pos < data.size
      start = data.index("%", pos)
      if start == nil
        out << data.slice(pos, data.size - pos)
        break
      out << data.slice(pos, start - pos)
      pos = start + 1
      while pos < data.size && "_-0^#:".include?(data.slice(pos, 1))
        pos += 1
      flags = data.slice(start + 1, pos - start - 1)
      width = 0
      while pos < data.size && data.byte_at(pos) >= 48 && data.byte_at(pos) <= 57
        width = width * 10 + data.byte_at(pos) - 48
        @vm.raise_exc("ArgumentError", "width too large") if width > 1000000
        pos += 1
      while pos < data.size && data.byte_at(pos) == 58
        flags += ":"
        pos += 1
      pos += 1 if pos < data.size && (data.byte_at(pos) == 69 || data.byte_at(pos) == 79)
      if pos == data.size
        out << data.slice(start, pos - start)
        break
      code = data.slice(pos, 1)
      pos += 1
      text = part(code, flags, width)
      if text == nil
        out << data.slice(start, pos - start)
        next
      if width > text.size && !flags.include?("-")
        text = pad(text, width, flags.include?("0") && (!flags.include?("_") || flags.rindex("0") > flags.rindex("_")))
      text = text.upcase if flags.include?("^")
      text = text == text.upcase ? text.downcase : text.upcase if flags.include?("#")
      out << text
    out.to_s

  -> format(name, args)
    if name == "strftime"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      format = @vm.require_string(args[0], @env)
      @vm.raise_exc("ArgumentError", "format should have ASCII compatible encoding") if !format.encoding.ascii_compatible?()
      return RbString.new(render(format.data), format.encoding)
    if name == "asctime" || name == "ctime"
      return RbString.new(render("%c"), RB_ENC_ASCII)
    digits = args.size == 0 ? 0 : @vm.rb_to_int(args[0], @env)
    stamp = render("%FT%T")
    stamp += "." + fraction(digits) if digits > 0
    RbString.new(stamp + (@t.utc ? "Z" : offset(1, false, false, 0)), RB_ENC_ASCII)
