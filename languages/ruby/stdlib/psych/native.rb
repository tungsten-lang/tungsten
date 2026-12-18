require "psych/syntax_error"

# The distribution's psych.rb supplies the visitors, load policy and AST.
module Psych
  def self.libyaml_version
    YamlNative::VERSION.dup
  end

  class ClassLoader
    private

    def path2class(path)
      klass = ::Object.const_get(path)
      raise TypeError, "#{path} does not refer to a class or module" unless klass.is_a?(Module)
      klass
    end
  end

  module Visitors
    class Visitor
    end

    class ToRuby < Visitor
      private

      def build_exception(klass, message)
        exception = klass.allocate
        ::Exception.instance_method(:initialize).bind_call(exception, message)
        exception
      end
    end
  end

  class Handler
  end

  class Parser
    ANY = 0
    UTF8 = 1
    UTF16LE = 2
    UTF16BE = 3
    EVENTS = %i[empty start_stream end_stream start_document end_document alias scalar
                start_sequence end_sequence start_mapping end_mapping].freeze

    def mark
      @mark || Mark.new(0, 0, 0)
    end

    private

    def _native_parse(handler, input, path)
      input = input.read if input.respond_to?(:read)
      input = input.encode(Encoding::UTF_8) unless [Encoding::UTF_8, Encoding::BINARY, Encoding::US_ASCII].include?(input.encoding)
      events, error = YamlNative.parse(input, @external_encoding)
      events.each do |kind, arguments, location, index|
        @mark = Mark.new(index, location[2], location[3])
        handler.event_location(*location)
        handler.public_send(EVENTS.fetch(kind), *arguments)
      end
      raise SyntaxError.new(path, *error) if error
      self
    end
  end

  class Emitter < Handler
    attr_accessor :canonical, :line_width, :indentation

    def initialize(io, options = Handler::OPTIONS)
      @io = io
      @indentation = options.indentation
      @line_width = options.line_width
      @canonical = options.canonical
      @events = []
    end

    Parser::EVENTS.each_with_index do |name, kind|
      next if kind.zero?
      define_method(name) do |*args|
        @events << [kind, args]
        if name == :end_stream
          @io.write(YamlNative.emit(@events, @indentation, @line_width, @canonical))
          @events.clear
        end
        self
      end
    end
  end
end
