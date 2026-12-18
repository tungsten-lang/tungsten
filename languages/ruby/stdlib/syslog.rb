require "syslog.so"

module Syslog
  module Constants
    LOG_PID = 1
    LOG_CONS = 2
    LOG_ODELAY = 4
    LOG_NDELAY = 8
    LOG_NOWAIT = 16
    LOG_PERROR = 32

    %w[EMERG ALERT CRIT ERR WARNING NOTICE INFO DEBUG].each_with_index do |name, priority|
      const_set("LOG_" + name, priority)
    end
    %w[KERN USER MAIL DAEMON AUTH SYSLOG LPR NEWS UUCP CRON AUTHPRIV FTP].each_with_index do |name, facility|
      const_set("LOG_" + name, facility << 3)
    end
    8.times { |i| const_set("LOG_LOCAL#{i}", (i + 16) << 3) }

    def LOG_MASK(priority)
      1 << priority
    end

    def LOG_UPTO(priority)
      (1 << (priority + 1)) - 1
    end

    extend self
  end

  include Constants
  extend Constants

  @priority_mask = 255

  class << self
    attr_reader :ident, :options, :facility

    def instance
      self
    end

    def opened?
      !@ident.nil?
    end

    def open(ident = $0, options = LOG_PID | LOG_CONS, facility = LOG_USER)
      raise "syslog already open" if opened?
      name = String.try_convert(ident)
      raise TypeError, "expected String" unless name
      raise ArgumentError, "string contains null byte" if name.include?("\0")
      opts = number(options)
      @facility = number(facility)
      @options = opts
      @ident = name.dup.freeze
      return self unless block_given?
      begin
        yield self
      ensure
        close
      end
    end

    def close
      raise "syslog not opened" unless opened?
      @ident = @options = @facility = nil
      @priority_mask = 255 if RUBY_PLATFORM.include?("darwin")
      nil
    end

    def reopen(*args, &block)
      close
      open(*args, &block)
    end
    alias open! reopen

    def mask
      @priority_mask if opened?
    end

    def mask=(value)
      raise "syslog not opened" unless opened?
      @priority_mask = number(value)
    end

    def log(priority, format, *args)
      raise "must open syslog before write" unless opened?
      level = number(priority)
      text = sprintf(format, *args)
      if (@priority_mask & LOG_MASK(level & 7)) != 0
        SyslogNative.write(@ident, @options, @facility, level, text)
      end
      self
    end

    def inspect
      return "#<Syslog: opened=false>" unless opened?
      "#<Syslog: opened=true, ident=#{@ident.inspect}, options=#{@options}, facility=#{@facility}, mask=#{mask}>"
    end

    private

    def number(value)
      raise TypeError, "no implicit conversion into Integer" unless value.respond_to?(:to_int)
      value.to_int
    end
  end

  %w[emerg alert crit err warning notice info debug].each_with_index do |name, level|
    define_singleton_method(name) { |*args| log(level, *args) }
  end
end
