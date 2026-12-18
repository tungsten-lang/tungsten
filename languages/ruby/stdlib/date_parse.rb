# frozen_string_literal: true

class Date
  # Parse fields separately from resolving defaults. The set of supplied
  # fields determines which of the civil, ordinal and week calendars to use.
  module Parser
    def self.input(value)
      return value if value.is_a?(String)
      if value.respond_to?(:to_str)
        text = value.to_str
        return text if text.is_a?(String)
      end
      raise TypeError, "no implicit conversion of #{value.class} into String"
    end

    def self.year(text, complete)
      n = text.to_i
      return n unless complete && text.size == 2
      n + (n < 69 ? 2000 : 1900)
    end

    def self.fraction(text)
      Rational(text.to_i, 10**text.size)
    end

    def self.iso(text)
      match = /\A([+-]?\d{4})-?(\d\d)-?(\d\d)(?:[Tt ](\d\d):?(\d\d)(?::?(\d\d)(?:[.,](\d+))?)?(Z|[+-]\d\d(?::?\d\d)?)?)?\z/.match(text)
      return {} unless match
      parts = {year: match[1].to_i, mon: match[2].to_i, mday: match[3].to_i}
      if match[4]
        parts[:hour] = match[4].to_i
        parts[:min] = match[5].to_i
        parts[:sec] = match[6].to_i if match[6]
        parts[:sec_fraction] = fraction(match[7]) if match[7]
        if match[8]
          parts[:zone] = match[8]
          parts[:offset] = (DateTime.zone_offset(match[8]) * 86400).to_i
        end
      end
      parts
    end

    def self.compact(text, complete)
      case text.size
      when 2
        {mday: text.to_i}
      when 3
        {yday: text.to_i}
      when 4
        {mon: text[0, 2].to_i, mday: text[2, 2].to_i}
      when 5, 7
        {year: year(text[0, text.size - 3], complete), yday: text[-3, 3].to_i}
      when 6, 8
        {year: year(text[0, text.size - 4], complete), mon: text[-4, 2].to_i, mday: text[-2, 2].to_i}
      else
        {}
      end
    end

    def self.loose(text, complete)
      text = text.strip
      return compact(text, complete) if /\A\d+\z/.match(text)
      parts = iso(text)
      return parts unless parts.empty?
      numeric = /\A(\d+)[.\/-](\d+)[.\/-](\d+)\z/.match(text)
      if numeric
        first, middle, last = numeric.captures
        first, last = last, first if last.size >= 4
        return {year: year(first, complete), mon: middle.to_i, mday: last.to_i}
      end
      words = text.split(/[.\/, ]+/)
      words.each do |word|
        if /\A[+-]?\d+(?:st|nd|rd|th)?\z/i.match(word)
          if word.size >= 3 && /\d\z/.match(word)
            parts[:year] = word.to_i
          elsif parts[:mday]
            parts[:year] = year(word, complete)
          else
            parts[:mday] = word.to_i
          end
        else
          short = word[0, 3].capitalize
          month = ABBR_MONTHNAMES.index(short)
          weekday = ABBR_DAYNAMES.index(short)
          parts[:mon] = month if month
          parts[:wday] = weekday if weekday
        end
      end
      parts
    end

    def self.directive(code)
      case code
      when "a", "A", "b", "h", "B" then "[a-zA-Z]+"
      when "z", "Z" then "[a-zA-Z]+|[+-][0-9:]+"
      when "G", "Y" then "[+-]?[0-9]{1,4}"
      when "j" then "[0-9]{1,3}"
      when "s", "Q" then "-?[0-9]+"
      when "N", "L" then "[0-9]+"
      when "p", "P" then "[aApP][mM]"
      else " *[0-9]{1,2}"
      end
    end

    def self.strptime(text, format)
      codes = []
      pattern = +""
      i = 0
      while i < format.length
        ch = format[i]
        i += 1
        if ch != "%"
          pattern << (ch == " " ? " +" : Regexp.escape(ch))
          next
        end
        code = format[i]
        i += 1
        if code == "%"
          pattern << "%"
        elsif FORMATS.key?(code)
          format = FORMATS[code] + format[i..-1]
          i = 0
        else
          while code && "^_0-:EO".include?(code)
            code = format[i]
            i += 1
          end
          return nil unless code
          codes << code
          pattern << "(" + directive(code) + ")"
        end
      end
      match = Regexp.new("^" + pattern).match(text)
      return nil unless match
      values = {}
      codes.each_with_index { |code, n| values[code] = match[n + 1] }
      fields = {}
      values.each do |code, value|
        num = value.to_i
        case code
        when "Y" then fields[:year] = num
        when "y" then fields[:year] = values["C"] ? values["C"].to_i * 100 + num : year(value, true)
        when "m" then fields[:mon] = num
        when "d", "e" then fields[:mday] = num
        when "j" then fields[:yday] = num
        when "a", "A" then fields[:wday] = ABBR_DAYNAMES.index(value[0, 3].capitalize)
        when "B", "b", "h" then fields[:mon] = ABBR_MONTHNAMES.index(value[0, 3].capitalize)
        when "G", "g" then fields[:cwyear] = year(value, code == "g")
        when "U" then fields[:wnum0] = num
        when "W" then fields[:wnum1] = num
        when "w" then fields[:wday] = num
        when "u" then fields[:cwday] = num
        when "V" then fields[:cweek] = num
        when "H", "k", "I", "l" then fields[:hour] = num
        when "M" then fields[:min] = num
        when "S" then fields[:sec] = num
        when "L", "N" then fields[:sec_fraction] = fraction(value)
        when "s" then fields[:seconds] = num
        when "Q" then fields[:seconds] = Rational(num, 1000)
        when "z", "Z"
          fields[:zone] = value
          fields[:offset] = (DateTime.zone_offset(value) * 86400).to_i
        end
      end
      marker = values["p"] || values["P"]
      if marker && fields[:hour]
        fields[:hour] = fields[:hour] % 12 + (marker.upcase == "PM" ? 12 : 0)
      end
      fields
    end

    def self.build(klass, parts, start)
      raise Error, "invalid date" if !parts || parts.empty?
      if parts[:seconds]
        t = Time.at(parts[:seconds]).utc
        return klass == Date ? t.to_date : t.to_datetime
      end
      today = Date.today(start) unless parts[:year] || parts[:cwyear]
      year = parts[:year] || parts[:cwyear] || today.year
      if parts[:yday]
        jd = Calendar.ordinal(year, parts[:yday], start)
      elsif parts[:cwyear] || parts[:cweek] || parts[:cwday]
        jd = Calendar.commercial(parts[:cwyear] || today.cwyear, parts[:cweek] || 1, parts[:cwday] || 1, start)
      elsif parts[:wnum0] || parts[:wnum1] || (parts[:wday] && parts[:year] && !parts[:mon])
        first = Calendar.number(year, 1, 1, start)
        week = parts[:wnum0] || parts[:wnum1] || 0
        first_day = parts[:wnum1] ? 1 : 0
        jd = first + (first_day - first - 1) % 7 + 7 * (week - 1)
        jd += ((parts[:wday] || first_day) - first_day) % 7
      elsif parts[:wday] && !parts[:mon]
        jd = today.jd - today.wday + parts[:wday]
      else
        month = parts[:mon] || (parts[:year] ? 1 : today.month)
        day = parts[:mday] || (parts[:year] || parts[:mon] ? 1 : today.day)
        raise Error, "invalid date" if day < 1 || month < 1
        jd = Calendar.number(year, month, day, start)
      end
      if klass <= DateTime
        sec = (parts[:sec] || 0) + (parts[:sec_fraction] || 0)
        return klass.jd(jd, parts[:hour] || 0, parts[:min] || 0, sec, Rational(parts[:offset] || 0, 86400), start)
      end
      klass.jd(jd, start)
    end
  end

  def self._parse(value, complete = true)
    Parser.loose(Parser.input(value), complete)
  end

  def self.parse(value = "-4712-01-01", complete = true, start = ITALY)
    Parser.build(self, _parse(value, complete), start)
  end

  def self._strptime(value, format = "%F")
    Parser.strptime(Parser.input(value), Parser.input(format))
  end

  def self.strptime(value = "-4712-01-01", format = "%F", start = ITALY)
    Parser.build(self, _strptime(value, format), start)
  end

  def self._iso8601(value)
    return {} if value.nil?
    Parser.iso(Parser.input(value))
  end

  def self.iso8601(value = "-4712-01-01", start = ITALY)
    Parser.build(self, _iso8601(value), start)
  end

  def self._rfc3339(value)
    parts = _iso8601(value)
    parts[:zone] && parts[:sec] ? parts : {}
  end

  def self.rfc3339(value, start = ITALY)
    Parser.build(self, _rfc3339(value), start)
  end
end

class Date
  def self._rfc2822(value)
    return {} if value.nil?
    text = Parser.input(value).strip.gsub(/\s+/, " ").gsub(/ *: */, ":")
    text = text.sub(/^[A-Za-z]+, */, "").sub(/ +\([^()]*\)\z/, "")
    fields = text.split(" ")
    return {} unless fields.size == 5
    fmt = fields[2].size == 2 ? "%d %b %y " : "%d %b %Y "
    fmt += fields[3].count(":") == 1 ? "%R %Z" : "%T %Z"
    _strptime(text, fmt) || {}
  end

  def self.rfc2822(value, start = ITALY)
    Parser.build(self, _rfc2822(value), start)
  end

  def self.rfc822(value, start = ITALY)
    rfc2822(value, start)
  end

  def self.httpdate(value, start = ITALY)
    if value.include?(",")
      rfc2822(value.tr("-", " "), start)
    else
      strptime(value, "%c", start)
    end
  end
end
