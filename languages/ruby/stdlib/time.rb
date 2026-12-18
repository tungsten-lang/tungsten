# frozen_string_literal: true

require "date"

class Time
  def to_time
    self
  end

  def iso8601(fraction_digits = 0)
    stamp = to_datetime.gregorian.strftime("%Y-%m-%dT%H:%M:%S")
    stamp += "." + to_datetime.gregorian.strftime("%#{fraction_digits}N") if fraction_digits > 0
    stamp + (utc? ? "Z" : to_datetime.zone)
  end
  alias xmlschema iso8601

  def httpdate
    getutc.to_datetime.gregorian.strftime("%a, %d %b %Y %T GMT")
  end

  def rfc2822
    to_datetime.gregorian.strftime("%a, %d %b %Y %T ") + (utc? ? "-0000" : to_datetime.gregorian.strftime("%z"))
  end
  alias rfc822 rfc2822
end

class Time
  def self.xmlschema(text)
    parts = Date._iso8601(text)
    raise ArgumentError, "invalid xmlschema format" unless parts[:sec]
    seconds = parts[:sec] + (parts[:sec_fraction] || 0)
    fields = [parts[:year], parts[:mon], parts[:mday], parts[:hour], parts[:min], seconds]
    return utc(*fields) if parts[:zone] == "Z"
    return local(*fields) unless parts[:zone]
    new(*fields, parts[:offset])
  end

  def self.iso8601(text)
    xmlschema(text)
  end

  def self.rfc2822(text)
    DateTime.rfc2822(text).to_time
  end

  def self.rfc822(text)
    rfc2822(text)
  end

  def self.httpdate(text)
    DateTime.httpdate(text).to_time.utc
  end

  def self.strptime(text, format)
    DateTime.strptime(text, format).to_time
  end

  def self.parse(text)
    DateTime.parse(text).to_time
  end
end
