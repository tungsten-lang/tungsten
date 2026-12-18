# Supported operations use the same libcrypto provider as core/crypto.
require "openssl.so"
require "digest"

module OpenSSL
  # Ruby OpenSSL API version. The provider reports its own version below.
  VERSION = "4.0.2"
  OPENSSL_VERSION = OpenSSLNative::VERSION
  OPENSSL_LIBRARY_VERSION = OPENSSL_VERSION
  OPENSSL_VERSION_NUMBER = OpenSSLNative::VERSION_NUMBER

  class OpenSSLError < StandardError
  end

  module Random
    def self.random_bytes(size)
      OpenSSLNative.random_bytes(size)
    end

    def self.pseudo_bytes(size)
      random_bytes(size)
    end
  end

  def self.fixed_length_secure_compare(a, b)
    OpenSSLNative.compare(a, b)
  end

  def self.secure_compare(a, b)
    left = OpenSSLNative.digest("SHA256", a)
    right = OpenSSLNative.digest("SHA256", b)
    fixed_length_secure_compare(left, right) && a == b
  end

  class Digest < ::Digest::Base
    class DigestError < OpenSSLError
    end

    LENGTHS = {"MD5" => 16, "SHA1" => 20, "SHA224" => 28, "SHA256" => 32,
               "SHA384" => 48, "SHA512" => 64}.freeze

    def self.algorithm(value)
      return value.name if value.is_a?(OpenSSL::Digest)
      text = String.try_convert(value) || raise(TypeError, "expected digest name")
      name = text.upcase.delete("-")
      raise DigestError, "Unsupported digest algorithm (#{text})" unless LENGTHS.key?(name)
      name
    end

    def initialize(algorithm, data = nil)
      name = OpenSSL::Digest.algorithm(algorithm)
      configure(name, LENGTHS[name])
      update(data) unless data.nil?
    end

    def name
      @algorithm
    end

    def self.digest(*args)
      new(*args).digest
    end

    def self.hexdigest(*args)
      new(*args).hexdigest
    end

    def self.base64digest(*args)
      new(*args).base64digest
    end

    def digest(*args)
      return OpenSSLNative.digest(@algorithm, @data) if args.empty?
      raise ArgumentError, "wrong number of arguments" if args.size != 1
      begin
        reset
        update(args.first)
        OpenSSLNative.digest(@algorithm, @data)
      ensure
        reset
      end
    end

    def hexdigest(*args)
      digest(*args).unpack1("H*")
    end

    LENGTHS.each_key do |algorithm|
      klass = Class.new(self) do
        define_method(:initialize) do |data = nil|
          super(algorithm, data)
        end
      end
      const_set(algorithm, klass)
    end
  end

  module HMAC
    def self.digest(algorithm, key, data)
      OpenSSLNative.hmac(Digest.algorithm(algorithm), key, data)
    end

    def self.hexdigest(algorithm, key, data)
      digest(algorithm, key, data).unpack1("H*")
    end
  end

  module KDF
    class KDFError < OpenSSLError
    end

    def self.pbkdf2_hmac(password, salt:, iterations:, length:, hash:)
      result = OpenSSLNative.pbkdf2(Digest.algorithm(hash), password, salt, iterations, length)
      result || raise(KDFError, "PKCS5_PBKDF2_HMAC: invalid iteration count")
    end

    # The uppercase cost parameter cannot be declared as a Ruby local.
    def self.scrypt(password, **options)
      required = [:salt, :N, :r, :p, :length]
      missing = required - options.keys
      unknown = options.keys - required
      unless missing.empty?
        message = missing.size == 1 ? "missing keyword: " : "missing keywords: "
        raise ArgumentError, message + missing.map(&:inspect).join(", ")
      end
      unless unknown.empty?
        message = unknown.size == 1 ? "unknown keyword: " : "unknown keywords: "
        raise ArgumentError, message + unknown.map(&:inspect).join(", ")
      end
      result = OpenSSLNative.scrypt(password, *options.values_at(*required))
      result || raise(KDFError, "EVP_PBE_scrypt: invalid parameters")
    end
  end

  class Cipher
    class CipherError < OpenSSLError
    end
  end

  module ASN1
    UTF8STRING = 12
    PRINTABLESTRING = 19
    IA5STRING = 22
  end

  module X509
    class NameError < OpenSSLError
    end

    class Name
      def self.parse(text)
        parts = text.start_with?("/") ? text[1..].split("/") : text.split(/,\s*/)
        new(parts.map { |entry| entry.split("=", 2) })
      end

      def initialize(entries = [])
        @entries = entries.map do |key, value, type|
          raise TypeError, "expected a name and value" unless value
          case key
          when "DC", "emailAddress"
            type ||= ASN1::IA5STRING
          when "C", "serialNumber", "dnQualifier"
            type ||= ASN1::PRINTABLESTRING
          when "CN", "O", "OU", "L", "ST", "UID", "SN", "GN", "street", "title"
            type ||= ASN1::UTF8STRING
          else
            raise NameError, "invalid field name: #{key}"
          end
          [key, value, type]
        end
      end

      def to_a
        @entries.map(&:dup)
      end

      def to_s
        @entries.map { |name, value, type| "/#{name}=#{value}" }.join
      end
    end
  end

  module PKey
    class RSA
      def initialize(bits)
        @private_der, @public_der = OpenSSLNative.rsa_key(bits)
      end

      def public_key
        key = self.class.allocate
        key.instance_variable_set(:@public_der, @public_der.dup)
        key
      end

      def private?
        !@private_der.nil?
      end

      def public?
        !@public_der.nil?
      end

      def to_der
        (@private_der || @public_der).dup
      end

      def public_to_der
        @public_der.dup
      end

      def inspect
        "#<#{self.class}>"
      end
    end
  end

  module X509
    class CertificateError < OpenSSLError
    end

    class Extension
      attr_reader :oid, :value, :issuer

      def initialize(oid, value, critical = false, issuer = nil)
        @oid = oid
        @value = value
        @critical = critical
        @issuer = issuer
      end

      def critical?
        @critical
      end

      def to_a
        [@oid, @value, @critical]
      end
    end

    class ExtensionFactory
      attr_accessor :subject_certificate, :issuer_certificate

      def create_extension(name, value, critical = false)
        Extension.new(name, value, critical, @issuer_certificate)
      end
      alias create_ext create_extension
    end

    class Certificate
      attr_reader :version, :serial, :subject, :issuer, :not_before, :not_after, :public_key

      def initialize
        @version = 0
        @serial = 0
        @extensions = []
      end

      # Never verify old signed bytes after callers change a field.
      [:version, :serial, :subject, :issuer, :not_before, :not_after, :public_key].each do |field|
        define_method("#{field}=") do |value|
          @der = nil
          instance_variable_set("@#{field}", value)
        end
      end

      def extensions
        @extensions.dup
      end

      def add_extension(ext)
        @der = nil
        @extensions << ext
        ext
      end

      def sign(key, digest)
        raise CertificateError, "private key needed" unless key.private?
        parent = @extensions.map(&:issuer).compact.first
        parent_der = parent.to_der if parent && !parent.equal?(self)
        @der = OpenSSLNative.sign_certificate(
          @version, @serial, @subject.to_a, @issuer.to_a,
          @not_before.to_i, @not_after.to_i, @public_key.public_to_der,
          @extensions.map(&:to_a), parent_der, key.to_der, Digest.algorithm(digest))
        self
      end

      def to_der
        raise CertificateError, "certificate is not signed" unless @der
        @der.dup
      end
    end

    class Store
      attr_reader :error, :error_string

      def initialize
        @trusted = []
      end

      def add_cert(cert)
        @trusted << cert.to_der
        self
      end

      def verify(cert)
        valid, @error, @error_string = OpenSSLNative.verify_certificate(cert.to_der, @trusted)
        valid
      end
    end
  end

  # Configuration only. Until an SSL transport is available there is no
  # SSLSocket class and attempts to wrap sockets cannot proceed.
  module SSL
    VERIFY_NONE = 0
    VERIFY_PEER = 1
    VERIFY_FAIL_IF_NO_PEER_CERT = 2

    class SSLError < OpenSSLError
    end

    class SSLContext
      SESSION_CACHE_CLIENT = 1
      SESSION_CACHE_SERVER = 2
      SESSION_CACHE_NO_INTERNAL_STORE = 512
      attr_accessor :session_cache_mode, :session_new_cb, :verify_callback, :verify_mode, :verify_hostname
      attr_accessor :cert, :key, :cert_store, :ca_file, :ca_path, :ciphers, :min_version, :max_version

      def initialize
        @verify_mode = VERIFY_NONE
      end

      def set_params(params = {})
        settings = {verify_mode: VERIFY_PEER, verify_hostname: true}.merge(params)
        settings.each { |key, value| public_send("#{key}=", value) }
        settings
      end
    end
  end
end
