require "digest.so"

module Digest
  def self.hexencode(value)
    text = String.try_convert(value) || raise(TypeError, "expected String")
    text.unpack1("H*")
  end

  module Instance
    def update(value)
      raise RuntimeError, "Digest::Instance does not implement update()"
    end

    def <<(value)
      update(value)
    end

    def new
      dup.reset
    end

    def file(path)
      File.open(path, "rb") do |io|
        while (chunk = io.read(16384))
          update(chunk)
        end
      end
      self
    end

    def hexdigest(*args)
      if @native_digest
        raise ArgumentError, "wrong number of arguments" if args.length > 1
        return dup.send(:finish).unpack1("H*") if args.empty?
        begin
          reset
          update(args.first)
          return finish.unpack1("H*")
        ensure
          reset
        end
      end
      raise ArgumentError, "wrong number of arguments" if args.length > 1
      if args.empty?
        DigestNative.hexdigest(@algorithm, @data)
      else
        begin
          reset
          update(args.first)
          DigestNative.hexdigest(@algorithm, @data)
        ensure
          reset
        end
      end
    end

    def digest(*args)
      [hexdigest(*args)].pack("H*")
    end

    def base64digest(*args)
      [digest(*args)].pack("m0")
    end

    def digest!
      digest
    ensure
      reset
    end

    def hexdigest!
      hexdigest
    ensure
      reset
    end

    def base64digest!
      base64digest
    ensure
      reset
    end

    def to_s
      hexdigest
    end

    def inspect
      "#<#{self.class}: #{hexdigest}>"
    end

    def ==(other)
      if other.is_a?(Digest::Instance)
        digest == other.digest
      else
        hexdigest == String.try_convert(other)
      end
    end

    def length
      digest_length
    end
    alias size length
  end

  class Class
    include Instance

    def self.file(path, *args)
      new(*args).file(path)
    end

    def self.hexdigest(data, *args)
      new(*args).hexdigest(data)
    end

    def self.digest(data, *args)
      new(*args).digest(data)
    end

    def self.base64digest(data, *args)
      new(*args).base64digest(data)
    end
  end

  # The host provides one-shot hashes. Keep the input in a binary string
  # so a query can take a snapshot without consuming the accumulated bytes.
  class Base < Class
    attr_reader :digest_length, :block_length

    def initialize
      if respond_to?(:__digest_setup__, true) && __digest_setup__
        @native_digest = true
      else
        configure(self.class::ALGORITHM, self.class::LENGTH)
      end
    end

    def initialize_copy(other)
      super
      return __digest_copy__(other) if @native_digest
      @data = @data.dup
    end

    def reset
      return __digest_reset__ if @native_digest
      @data = "".b
      self
    end

    def update(value)
      text = String.try_convert(value) || raise(TypeError, "no implicit conversion of #{value.class} into String")
      return __digest_update__(text) if @native_digest
      @data << text.b
      self
    end

    private

    def configure(algorithm, length)
      @algorithm = algorithm
      @digest_length = length
      @block_length = length > 32 ? 128 : 64
      reset
    end
  end

  class MD5 < Base
    ALGORITHM = "MD5"
    LENGTH = 16
  end

  class SHA1 < Base
    ALGORITHM = "SHA1"
    LENGTH = 20
  end

  class SHA256 < Base
    ALGORITHM = "SHA256"
    LENGTH = 32
  end

  class SHA384 < Base
    ALGORITHM = "SHA384"
    LENGTH = 48
  end

  class SHA512 < Base
    ALGORITHM = "SHA512"
    LENGTH = 64
  end

  class SHA2 < Base
    def initialize(bits = 256)
      raise ArgumentError, "unsupported bit length" unless [256, 384, 512].include?(bits)
      configure("SHA#{bits}", bits / 8)
    end
  end
end

module Kernel
  def Digest(name)
    ::Digest.const_get(name)
  end
  private :Digest
end
