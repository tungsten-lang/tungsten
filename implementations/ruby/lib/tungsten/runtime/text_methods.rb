# frozen_string_literal: true

module Tungsten
  module Runtime
    # The methods of a text (a String or a Symbol) that look for another text or
    # for a pattern in it. Positions count bytes, as `size` and `slice(from, n)`
    # do. Anything that is neither text nor pattern is a TypeError.
    module TextMethods
      MAX_POSITION = 2**48

      def text_index(text, wanted, from = nil)
        text = text.to_s
        from = byte_position(text, from || 0)
        return if from.negative? || from > text.bytesize

        if wanted.is_a?(Regex)
          wanted.find(text, from)&.byteoffset(0)&.first
        else
          text.b.index(text_argument(wanted).b, from)
        end
      end

      # The last place where the text or a match can start.
      def text_rindex(text, wanted, from = nil)
        text = text.to_s
        from = [ byte_position(text, from || text.bytesize), text.bytesize ].min
        return if from.negative?
        return text.b.rindex(text_argument(wanted).b, from) unless wanted.is_a?(Regex)

        from -= 1 until Regex.character_start?(text, from)
        text.byterindex(wanted, from)
      end

      def text_include?(text, wanted)
        wanted.is_a?(Regex) ? wanted.match?(text.to_s) : text.to_s.include?(text_argument(wanted))
      end

      def text_starts_with?(text, beginnings)
        beginnings = beginnings.map { |part| part.is_a?(Regex) ? part : text_argument(part) }
        text.to_s.start_with?(*beginnings)
      end

      def text_ends_with?(text, endings)
        text.to_s.end_with?(*endings.map { |part| text_argument(part) })
      end

      # How many times it occurs, not counting overlaps.
      def text_count(text, wanted)
        text_scan(text, wanted).size
      end

      def text_scan(text, wanted)
        return wanted.scan_all(text.to_s) if wanted.is_a?(Regex)

        wanted = text_argument(wanted)
        wanted.empty? ? [] : text.to_s.scan(wanted)
      end

      # The replacement is literal on every engine: Ruby's gsub with two
      # arguments would read \', \1, ... in it as references.
      def text_replace_all(text, wanted, replacement)
        return wanted.gsub(text.to_s, replacement) if wanted.is_a?(Regex)

        wanted = text_argument(wanted)
        wanted.empty? ? text.to_s : text.to_s.gsub(wanted) { replacement.to_s }
      end

      def text_replace_first(text, wanted, replacement)
        return wanted.sub(text.to_s, replacement) if wanted.is_a?(Regex)

        text.to_s.sub(text_argument(wanted)) { replacement.to_s }
      end

      # `text[x]` and `text.slice(x)`: a character, a range of characters, the
      # first match of a pattern, or a piece of text if it is in there.
      def text_slice(text, wanted)
        text = text.to_s
        case wanted
        when Regex then text[wanted]
        when ::String, ::Symbol, CharValue then text[wanted.to_s]
        when ::Range then text_range(text, wanted)
        else text[integer_argument(wanted)]
        end
      end

      # `text.slice(from, size)`, both in bytes. A place before the text is its
      # beginning, one after it has nothing.
      def text_part(text, from, size)
        text = text.to_s
        text.byteslice([ byte_position(text, from), 0 ].max, integer_argument(size)) || ""
      end

      # Every separator separates two pieces, also at the ends of the text.
      def text_split(text, separator = nil)
        return separator.split(text.to_s) if separator.is_a?(Regex)

        separator = text_argument(separator || " ")
        # To Ruby one space means any run of white space.
        text.to_s.split(separator == " " ? / / : separator, separator.empty? ? 0 : -1)
      end

      def text_argument(value)
        case value
        when ::String then value
        when ::Symbol, CharValue then value.to_s
        else raise ::TypeError, "no implicit conversion of #{type_label(value)} into String"
        end
      end

      private

      def text_range(text, range)
        from = range.begin || 0
        from = [ from + text.length, 0 ].max if from.negative?
        text[::Range.new(from, range.end, range.exclude_end?)] || ""
      end

      def byte_position(text, from)
        from = integer_argument(from)
        from.negative? ? from + text.bytesize : from
      end

      # A place far outside of every text is as good as any other.
      def integer_argument(value)
        return value.to_i.clamp(-MAX_POSITION, MAX_POSITION) if value.is_a?(::Integer) || value.is_a?(::Float)

        raise ::TypeError, "no implicit conversion of #{type_label(value)} into Int"
      end

      # What `type(value)` answers.
      def type_label(value)
        @builtins["type"].call(nil, [ value ], nil)
      end
    end
  end
end
