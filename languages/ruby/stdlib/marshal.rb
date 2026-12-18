# Ruby's Marshal 4.8 binary format. Load only trusted data. Constants,
# class-specific loaders and the optional callback run in the guest VM.
require "marshal.so"

module Marshal
  MAJOR_VERSION = 4
  MINOR_VERSION = 8

  def self.dump(object, port = nil, limit = -1)
    if port.is_a?(Integer)
      limit = port
      port = nil
    end
    raise TypeError, "instance of IO needed" if port && !port.respond_to?(:write)
    writer = Writer.new
    writer.write(object, limit)
    return writer.output if port.nil?
    port.binmode if port.respond_to?(:binmode)
    port.write(writer.output)
    port
  end

  def self.load(source, callback = nil, freeze: false)
    Reader.new(source, callback, freeze).load
  end

  class << self
    alias restore load
  end

  class Writer
    attr_reader :output

    def initialize
      @output = [MAJOR_VERSION, MINOR_VERSION].pack("CC")
      @symbols = {}
      @objects = {}.compare_by_identity
      @count = 0
    end

    # Small values use a biased byte. Otherwise the signed leading byte
    # gives the number of little-endian bytes and the sign extension.
    def long(value)
      if value == 0
        @output << 0
      elsif value.between?(-123, 122)
        @output << ((value + (value < 0 ? -5 : 5)) & 255)
      else
        bytes = []
        sign = value.negative? ? -1 : 0
        until value == sign
          bytes << (value & 255)
          value >>= 8
        end
        @output << (sign == 0 ? bytes.size : 256 - bytes.size)
        @output << bytes.pack("C*")
      end
    end

    def data(string)
      long(string.bytesize)
      @output << string.b
    end

    def encoding(string)
      case string.encoding
      when Encoding::BINARY then {}
      when Encoding::UTF_8 then { E: true }
      when Encoding::US_ASCII then { E: false }
      else { encoding: string.encoding.name.b }
      end
    end

    def symbol(key)
      if @symbols.key?(key)
        @output << ";"
        return long(@symbols[key])
      end
      @symbols[key] = @symbols.size
      string = key.to_s
      attrs = string.ascii_only? ? {} : encoding(string)
      @output << "I" unless attrs.empty?
      @output << ":"
      data(string)
      properties(attrs, -1) unless attrs.empty?
    end

    def class_name(klass, kind = "class")
      name = Module.instance_method(:name).bind(klass).call
      raise TypeError, "can't dump anonymous #{kind}" if name.nil? || name.empty?
      name
    end

    def properties(attrs, depth)
      long(attrs.size)
      attrs.each do |key, value|
        symbol(key)
        write(value, depth)
      end
    end

    def ivars(obj)
      attrs = {}
      obj.instance_variables.each { |name| attrs[name] = obj.instance_variable_get(name) }
      attrs
    end

    def float_string(value)
      return "nan" if value.nan?
      return value.negative? ? "-inf" : "inf" if value.infinite?
      number, exp = value.to_s.downcase.split("e")
      number = number.delete_suffix(".0")
      return number + "e" + exp.to_i.to_s if exp
      if !value.zero? && !number.include?(".") && number.end_with?("0")
        sign = value.negative? ? "-" : ""
        number = number.delete_prefix("-")
        digits = number.sub(/0+$/, "")
        mantissa = digits.size == 1 ? digits : digits[0] + "." + digits[1..-1]
        return sign + mantissa + "e" + (number.size - 1).to_s
      end
      number
    end

    def write(obj, depth)
      raise ArgumentError, "exceed depth limit" if depth == 0
      depth -= 1
      case obj
      when nil then return @output << "0"
      when true then return @output << "T"
      when false then return @output << "F"
      when Symbol then return symbol(obj)
      when Integer
        if obj.between?(-1073741824, 1073741823)
          @output << "i"
          return long(obj)
        end
      end
      if @objects.key?(obj)
        @output << "@"
        return long(@objects[obj])
      end
      @objects[obj] = @count unless obj.is_a?(Integer) && obj.bit_length < 63
      @count += 1
      case obj
      when Integer
        @output << (obj.negative? ? "l-" : "l+")
        n = obj.abs
        long((n.bit_length + 15) / 16)
        until n.zero?
          @output << [n & 65535].pack("v")
          n >>= 16
        end
      when Float
        @output << "f"
        data(float_string(obj))
      when Class, Module
        raise TypeError, "singleton class can't be dumped" if obj.is_a?(Class) && obj.singleton_class?
        name = class_name(obj, obj.is_a?(Class) ? "class" : "module")
        @output << "I" unless name.ascii_only?
        @output << (obj.is_a?(Class) ? "c" : "m")
        data(name)
        properties(encoding(name), depth) unless name.ascii_only?
      when IO, Method, UnboundMethod, Proc, MatchData, Mutex, Thread, Binding
        raise TypeError, "no _dump_data is defined for class #{obj.class}"
      else
        write_object(obj, depth)
      end
    end

    def write_object(obj, depth)
      klass = obj.class
      if obj.respond_to?(:marshal_dump, true) || obj.is_a?(Rational) || obj.is_a?(Complex)
        @output << "U"
        symbol(class_name(klass).to_sym)
        payload = case obj
        when Rational then [obj.numerator, obj.denominator]
        when Complex then [obj.real, obj.imaginary]
        else obj.__send__(:marshal_dump)
        end
        raise RuntimeError, "marshal_dump returned same class instance" if payload.class == klass
        return write(payload, depth)
      end
      if obj.respond_to?(:_dump, true)
        # A user-defined byte stream enters the link table after the
        # attributes of the returned String, unlike ordinary objects.
        @objects.delete(obj)
        @count -= 1
        raw = obj.__send__(:_dump, depth)
        raise TypeError, "_dump() must return string" unless raw.is_a?(String)
        attrs = encoding(raw).merge(ivars(raw))
        if obj.is_a?(Time)
          attrs = ivars(obj)
          fraction = obj.subsec * 1000000000
          extra = fraction - obj.usec * 1000
          unless extra.zero?
            attrs[:nano_num] = extra.numerator
            attrs[:nano_den] = extra.denominator
            digits = extra.to_i.to_s.rjust(3, "0").sub(/0+$/, "")
            attrs[:submicro] = [digits].pack("H*") unless digits.empty?
          end
          attrs[:offset] = obj.utc_offset unless obj.utc?
          zone = obj.zone
          zone = zone.name if zone && !zone.is_a?(String)
          attrs[:zone] = zone && zone.dup.force_encoding(Encoding::US_ASCII)
        end
        @output << "I" unless attrs.empty?
        @output << "u"
        symbol(class_name(klass).to_sym)
        data(raw)
        properties(attrs, depth) unless attrs.empty?
        @objects[obj] = @count
        @count += 1
        return
      end
      if defined?(StringIO) && obj.is_a?(StringIO)
        raise TypeError, "no _dump_data is defined for class StringIO"
      end
      attrs = ivars(obj)
      base = case obj
      when String then String
      when Regexp then Regexp
      when Array then Array
      when Hash then Hash
      when Struct, Data then Struct
      end
      if base
        attrs = encoding(obj).merge(attrs) if base == String
        attrs = encoding(obj.source).merge(attrs) if base == Regexp
        @output << "I" unless attrs.empty?
      end
      if obj.respond_to?(:singleton_methods) && !obj.singleton_methods(false).empty?
        raise TypeError, "singleton can't be dumped"
      end
      if !obj.frozen? && obj.respond_to?(:singleton_class)
        meta = obj.singleton_class
        unless meta.instance_methods(false).empty? && meta.instance_variables.empty?
          raise TypeError, "singleton can't be dumped"
        end
        meta.ancestors.each do |mod|
          break if mod == klass
          next if mod.is_a?(Class)
          @output << "e"
          symbol(class_name(mod).to_sym)
        end
      end
      if base && base != Struct && base != klass
        @output << "C"
        symbol(class_name(klass).to_sym)
      end
      if base == Hash && obj.compare_by_identity?
        @output << "C"
        symbol(:Hash)
      end
      case obj
      when String
        @output << 34
        data(obj)
      when Regexp
        @output << "/"
        data(obj.source)
        @output << (obj.options & 255)
      when Array
        @output << "["
        long(obj.size)
        obj.each { |value| write(value, depth) }
      when Hash
        raise TypeError, "can't dump hash with default proc" if obj.default_proc
        @output << (obj.default.nil? ? "{" : "}")
        long(obj.size)
        obj.each do |key, value|
          write(key, depth)
          write(value, depth)
        end
        write(obj.default, depth) unless obj.default.nil?
      when Struct, Data
        @output << "S"
        symbol(class_name(klass).to_sym)
        members = obj.to_h
        properties(members, depth)
      else
        @output << "o"
        symbol(class_name(klass).to_sym)
        if obj.is_a?(Range)
          attrs = { excl: obj.exclude_end?, begin: obj.begin, end: obj.end }.merge(attrs)
        elsif obj.is_a?(Exception)
          attrs = { mesg: MarshalNative.exception_message(obj), bt: obj.backtrace }.merge(attrs)
          attrs[:cause] = obj.cause if obj.cause
        end
        return properties(attrs, depth)
      end
      properties(attrs, depth) unless attrs.empty?
    end
  end
end

module Marshal
  class Reader
    def initialize(source, callback, freeze)
      if source.respond_to?(:to_str)
        @source = source.to_str
        @pos = 0
      elsif source.respond_to?(:read) && source.respond_to?(:getbyte)
        @io = source
        @io.binmode if @io.respond_to?(:binmode)
      else
        raise TypeError, "instance of IO needed"
      end
      @callback = callback
      @freeze = freeze
      @strings = {}
      @complete = {}
      @symbols = []
      @objects = []
    end

    def load
      major = byte
      minor = byte
      if major != MAJOR_VERSION || minor > MINOR_VERSION
        raise TypeError, "incompatible marshal file format"
      end
      read
    end

    def byte
      if @io
        value = @io.getbyte
        raise EOFError, "end of file reached" if value.nil?
      else
        value = @source.getbyte(@pos)
        raise ArgumentError, "marshal data too short" if value.nil?
        @pos += 1
      end
      value
    end

    def bytes(length)
      raise ArgumentError, "negative string size" if length < 0
      if @io
        str = "".b
        while str.bytesize < length
          part = @io.read([length - str.bytesize, 16384].min)
          raise ArgumentError, "marshal data too short" if !part || part.empty?
          str << part.b
        end
        return str
      end
      raise ArgumentError, "marshal data too short" if length > @source.bytesize - @pos
      data = @source.byteslice(@pos, length).b
      @pos += length
      data
    end

    def long
      count = byte
      count -= 256 if count >= 128
      return 0 if count == 0
      return count - 5 if count > 4
      return count + 5 if count < -4
      value = count < 0 ? -1 : 0
      bytes(count.abs).bytes.reverse_each { |part| value = (value << 8) | part }
      value
    end

    def count
      length = long
      raise ArgumentError, "negative size" if length < 0
      length
    end

    def link(table)
      index = long
      raise ArgumentError, "dump format error (unlinked)" unless index.between?(0, table.size - 1)
      table[index]
    end

    def symbol(tag = nil, ivars = false)
      tag ||= byte.chr
      return link(@symbols) if tag == ";"
      encoded = tag == "I"
      tag = byte.chr if encoded
      raise ArgumentError, "dump format error for symbol" unless tag == ":"
      string = bytes(count)
      index = @symbols.size
      @symbols << nil
      apply(string, properties) if encoded || ivars
      @symbols[index] = string.to_sym
    end

    def constant(name)
      klass = Object.const_get(name.to_s)
      raise ArgumentError, "#{name} does not refer to class/module" unless klass.is_a?(Module)
      klass
    rescue NameError
      raise ArgumentError, "undefined class/module #{name}"
    end

    def properties
      attrs = {}
      count.times do
        key = symbol
        attrs[key] = read
      end
      attrs
    end

    def apply(obj, attrs)
      attrs.each do |key, value|
        if key == :E && obj.is_a?(String)
          obj.force_encoding(value ? Encoding::UTF_8 : Encoding::US_ASCII)
        elsif key == :encoding && obj.is_a?(String)
          obj.force_encoding(value)
        elsif key.to_s.start_with?("@")
          obj.instance_variable_set(key, value)
        end
      end
      obj
    end

    def float
      text = bytes(count)
      case text
      when "nan" then Float::NAN
      when "inf" then Float::INFINITY
      when "-inf" then -Float::INFINITY
      else text.to_f
      end
    end

    def read
      tag = byte.chr
      if tag == "@"
        linked = link(@objects)
        return @callback.call(linked) if @callback && @complete.key?(linked.object_id)
        return linked
      end
      return link(@symbols) if tag == ";"
      ivars = tag == "I"
      tag = byte.chr if ivars
      extensions = []
      while tag == "e"
        extensions << constant(symbol)
        tag = byte.chr
      end
      identity = false
      while tag == "C"
        base = constant(symbol)
        identity = true if base == Hash
        subclass ||= base
        tag = byte.chr
      end
      case tag
      when "0" then obj = nil
      when "T" then obj = true
      when "F" then obj = false
      when "i" then obj = long
      when ":", ";"
        obj = symbol(tag, ivars)
        ivars = false
      else
        # Register containers before their children so backreferences
        # resolve to the actual object, even in a cycle.
        index = @objects.size
        @objects << nil
        case tag
        when "l"
          sign = byte.chr
          raw = bytes(count * 2)
          obj = raw.reverse.unpack1("H*").to_i(16)
          obj = -obj if sign == "-"
        when "f" then obj = float
        when "c", "m", "M"
          name = bytes(count)
          apply(name, properties) if ivars
          ivars = false
          obj = constant(name)
          if (tag == "c" && !obj.is_a?(Class)) || (tag == "m" && obj.is_a?(Class))
            raise ArgumentError, "dump format error"
          end
        when '"'
          obj = (subclass || String).allocate
          raise ArgumentError, "dump format error" unless obj.is_a?(String)
          obj.replace(bytes(count))
        when "/"
          source = bytes(count)
          options = byte
          if ivars
            attrs = properties
            apply(source, attrs)
            ivars = false
          end
          obj = (subclass || Regexp).new(source, options)
          apply(obj, attrs) if attrs
        when "["
          obj = (subclass || Array).allocate
          raise ArgumentError, "dump format error" unless obj.is_a?(Array)
          @objects[index] = obj
          count.times { obj << read }
        when "{", "}"
          obj = (subclass || Hash).allocate
          raise ArgumentError, "dump format error" unless obj.is_a?(Hash)
          obj.compare_by_identity if identity
          @objects[index] = obj
          count.times do
            key = read
            obj[key] = read
          end
          obj.default = read if tag == "}"
        when "S"
          klass = constant(symbol)
          obj = klass.allocate
          @objects[index] = obj
          fields = properties
          raise TypeError, "struct not compatible" unless fields.keys == klass.members
          if obj.is_a?(Data)
            Data.instance_method(:initialize).bind(obj).call(**fields)
          else
            fields.each { |key, value| obj[key] = value }
          end
        when "o"
          klass = constant(symbol)
          raise ArgumentError, "dump format error" if [String, Array, Hash, Regexp, Class, Module].include?(klass) || klass <= IO
          obj = klass.allocate
          @objects[index] = obj
          fields = properties
          if obj.is_a?(Range)
            obj.__send__(:initialize, fields[:begin], fields[:end], fields[:excl])
          elsif obj.is_a?(Exception)
            obj.__send__(:initialize, fields[:mesg])
            obj.set_backtrace(fields[:bt])
            MarshalNative.restore_cause(obj, fields[:cause]) if fields[:cause]
          end
          apply(obj, fields)
        when "U"
          klass = constant(symbol)
          obj = klass.allocate unless klass == Rational || klass == Complex
          @objects[index] = obj
          payload = read
          if klass == Rational
            obj = Rational(*payload)
          elsif klass == Complex
            obj = Complex(*payload)
          else
            raise TypeError, "instance of #{klass} needs to have method marshal_load" unless obj.respond_to?(:marshal_load, true)
            obj.__send__(:marshal_load, payload)
          end
        when "u"
          @objects.pop
          klass = constant(symbol)
          raw = bytes(count)
          fields = ivars ? properties : {}
          ivars = false
          if klass <= Time
            obj = MarshalNative.restore_time(klass, raw, fields)
            apply(obj, fields)
          else
            apply(raw, fields)
            raise TypeError, "class #{klass} needs to have method _load" unless klass.respond_to?(:_load, true)
            obj = klass.__send__(:_load, raw)
          end
          index = @objects.size
        when "d"
          klass = constant(symbol)
          raise ArgumentError, "dump format error" unless klass <= Dir
          obj = klass.allocate
          @objects[index] = obj
          raise TypeError, "instance needs _load_data" unless obj.respond_to?(:_load_data, true)
          obj.__send__(:_load_data, read)
        else
          raise ArgumentError, "dump format error (#{tag.inspect})"
        end
        @objects[index] = obj
      end
      apply(obj, properties) if ivars
      extensions.reverse_each { |mod| obj.extend(mod) }
      if @freeze && !obj.is_a?(Module)
        Object.instance_method(:freeze).bind(obj).call
        if obj.instance_of?(String) && obj.instance_variables.empty?
          @strings[obj] ||= obj
          obj = @strings[obj]
          @objects[index] = obj
        end
      end
      @complete[obj.object_id] = true if @callback && tag != "u" && tag != "U"
      @callback ? @callback.call(obj) : obj
    end
  end
end
