# frozen_string_literal: true

require "strscan"

module Tungsten
  # A pattern of a Tungsten program, on Ruby's own regular expressions. It is a
  # class of its own so that ::Regexp stays as it is, and because the languages
  # read some signs differently:
  #
  # - `\w`, `\d`, `\s` and `\b` know the letters, digits and spaces of every
  #   script. Ruby's know those of ASCII.
  # - `^` matches after every line break, also one that ends the text.
  class Regex < ::Regexp
    WORD = '\p{L}\p{Nd}_'
    CLASSES = {
      '\d' => '\p{Nd}', '\D' => '\P{Nd}', '\s' => '\p{Space}', '\S' => '\P{Space}',
      '\w' => "[#{WORD}]", '\W' => "[^#{WORD}]"
    }.freeze
    ANCHORS = {
      '\b' => "(?:(?<=[#{WORD}])(?![#{WORD}])|(?<![#{WORD}])(?=[#{WORD}]))",
      '\B' => "(?:(?<=[#{WORD}])(?=[#{WORD}])|(?<![#{WORD}])(?![#{WORD}]))",
      "^" => '(?<![^\n])'
    }.freeze
    # A look-behind cannot hold another one. There `\b` and `^` stay Ruby's.
    PLAIN_ANCHORS = { '\b' => '(?u:\b)', '\B' => '(?u:\B)' }.freeze

    FLAGS = { "i" => IGNORECASE, "m" => MULTILINE, "x" => EXTENDED }.freeze

    attr_reader :source, :options
    alias to_s source

    def initialize(source, options = nil)
      @source = source.to_s
      @options = options.to_s
      flags = FLAGS.sum { |letter, flag| @options.include?(letter) ? flag : 0 }
      super(self.class.translation(@source, flags), flags)
    end

    # The pattern in Ruby's terms. A faulty one stays as it is written, so that
    # the error shows it.
    def self.translation(source, flags)
      [ ANCHORS, PLAIN_ANCHORS ].each do |anchors|
        pattern = translate(source, anchors, extended: flags.anybits?(EXTENDED))
        return pattern if compiles?(pattern, flags)
      end
      source
    end

    def self.compiles?(pattern, flags)
      ::Regexp.new(pattern, flags)
      true
    rescue ::RegexpError
      false
    end

    def self.translate(source, anchors, extended:)
      scanner = StringScanner.new(source)
      out = +""
      # Whether `#` starts a comment, for every group that is open.
      comments = [ extended ]
      sets = 0
      until scanner.eos?
        if (text = scanner.scan(/\\(?:c.|.)/m))
          out << (CLASSES[text] || (anchors[text] if sets.zero?) || text)
        elsif sets.positive? && (text = scanner.scan(/\[:\^?\w+:\]/))
          out << text
        elsif (text = scanner.scan(/\[\^?\]?/))
          sets += 1
          out << text.sub(/\]\z/, '\]')
        elsif sets.positive?
          text = scanner.getch
          sets -= 1 if text == "]"
          out << text
        elsif (text = scanner.scan(/\(\?#[^)]*/) || (scanner.scan(/#.*/) if comments.last))
          out << text
        elsif (text = scanner.scan(/\(\?[a-z]*(?:-[a-z]*)?[:)]|\(/))
          on, off = text.delete("(?:)").split("-", 2)
          mode = (comments.last || on.to_s.include?("x")) && !off.to_s.include?("x")
          text.end_with?(")") ? comments[-1] = mode : comments.push(mode)
          out << text
        else
          text = scanner.getch
          comments.pop if text == ")" && comments.size > 1
          out << (anchors[text] || text)
        end
      end
      out
    end
    private_class_method :compiles?, :translate

    # The text to search in, or nil: only a text can match.
    def self.text(subject)
      subject = subject.to_s if subject.is_a?(CharValue) || subject.is_a?(::Symbol)
      return unless subject.is_a?(::String)

      subject.encoding == Encoding::UTF_8 ? subject : subject.dup.force_encoding(Encoding::UTF_8)
    end

    # Ruby's MatchData of the first match that starts at or after a byte.
    def find(subject, from = 0)
      text = self.class.text(subject) or return
      from += 1 until from >= text.bytesize || self.class.character_start?(text, from)
      ::Regexp.last_match if from <= text.bytesize && text.byteindex(self, from)
    end

    def self.character_start?(text, byte)
      byte == text.bytesize || text.getbyte(byte) & 0xC0 != 0x80
    end

    def match(subject)
      find(subject)&.to_a
    end

    def match?(subject)
      !find(subject).nil?
    end
    alias match_exact? match?
    alias =~ match?
    alias === match?

    def match_data(subject)
      match_data_from(subject, 0)
    end

    # From a position in characters, like the offsets of a RegexMatch.
    def match_data_from(subject, from)
      text = self.class.text(subject) or return
      match = find(text, text[0, from].bytesize) if from <= text.length
      RegexMatchValue.new(match) if match
    end

    def scan_all(subject)
      self.class.text(subject)&.scan(self) || []
    end

    def sub(subject, replacement)
      self.class.text(subject)&.sub(self) { replacement.to_s } || subject
    end

    def gsub(subject, replacement)
      self.class.text(subject)&.gsub(self) { replacement.to_s } || subject
    end

    # Unlike Ruby's String#split it keeps empty pieces at the end and leaves
    # the text of groups out.
    def split(subject)
      text = self.class.text(subject) or return []
      pieces = []
      piece = from = 0
      while (match = find(text, from))
        start, finish = match.byteoffset(0)
        from = start == finish ? finish + 1 : finish
        next if finish == piece && start == finish

        pieces << text.byteslice(piece...start)
        piece = finish
      end
      pieces << text.byteslice(piece..)
    end

    def ascii_only?
      source.ascii_only?
    end
  end
end
