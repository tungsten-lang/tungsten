# frozen_string_literal: true

module Tungsten
  class StringBuffer
    def initialize(capacity = 0)
      @str = String.new(encoding: Encoding::UTF_8, capacity: capacity)
    end

    def append(value)
      str = value.is_a?(::Float) ? Runtime::Floats.text(value) : value.to_s
      str = str.encode(Encoding::UTF_8) unless str.encoding == Encoding::UTF_8
      @str << str
      self
    end
    alias << append

    def to_s
      @str.dup.freeze
    end

    # The native buffer header stores the number of UTF-8 bytes.
    def length
      @str.bytesize
    end
    alias size length
    alias byte_size length

    def [](index)
      @str[index]
    end

    def include?(value)
      @str.include?(value)
    end

    def start_with?(*values)
      @str.start_with?(*values)
    end

    def clear
      @str.clear
      self
    end

    def empty?
      @str.empty?
    end

    def ==(other)
      case other
      when StringBuffer then @str == other.to_s
      when String then @str == other
      else false
      end
    end

    def inspect
      "StringBuffer(#{@str.inspect})"
    end
  end
end
