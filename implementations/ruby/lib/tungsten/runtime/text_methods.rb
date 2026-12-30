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

      # The last place where the text or a match can start. There is none before
      # something that is no position.
      def text_rindex(text, wanted, from = nil)
        text = text.to_s
        return unless from.nil? || from.is_a?(::Integer) || from.is_a?(::Float) || from.is_a?(::BigDecimal)

        from = from.to_i if from.is_a?(::BigDecimal)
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
        replacement = replacement_text(replacement)
        return wanted.gsub(text.to_s, replacement) if wanted.is_a?(Regex)

        wanted = text_argument(wanted)
        wanted.empty? ? text.to_s : text.to_s.gsub(wanted) { replacement }
      end

      def text_replace_first(text, wanted, replacement)
        replacement = replacement_text(replacement)
        return wanted.sub(text.to_s, replacement) if wanted.is_a?(Regex)

        text.to_s.sub(text_argument(wanted)) { replacement }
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

      # The text before the first place, the separator and the text after it.
      def text_partition(text, separator)
        text.to_s.partition(separator.is_a?(Regex) ? separator : text_argument(separator))
      end

      # The same for the last place.
      def text_rpartition(text, separator)
        text.to_s.rpartition(separator.is_a?(Regex) ? separator : text_argument(separator))
      end

      def text_split_once(text, separator)
        before, _, after = text_partition(text, separator)
        [ before, after ] if text_include?(text, separator)
      end

      def text_rsplit_once(text, separator)
        before, _, after = text_rpartition(text, separator)
        [ before, after ] if text_include?(text, separator)
      end

      # `set` and `from` are lists of characters: "a-c" is an a, a dash and a c.
      def text_delete(text, set)
        set = text_argument(set)
        text.to_s.each_char.with_object(+"") { |char, rest| rest << char unless set.include?(char) }
      end

      def text_squeeze(text, set = text.to_s)
        set = text_argument(set)
        last = nil
        text.to_s.each_char.with_object(+"") do |char, rest|
          rest << char unless char == last && set.include?(char)
          last = char
        end
      end

      # A shorter `to` goes on with its last character, an empty one deletes.
      def text_tr(text, from, to)
        from = text_argument(from).each_char
        to = text_argument(to).chars
        places = {}
        from.with_index { |char, i| places[char] ||= to[i] || to.last || "" }
        text.to_s.each_char.with_object(+"") { |char, result| result << places.fetch(char, char) }
      end

      def text_delete_prefix(text, prefix)
        text.to_s.delete_prefix(text_argument(prefix))
      end

      def text_delete_suffix(text, suffix)
        text.to_s.delete_suffix(text_argument(suffix))
      end

      # Without an ending it takes one line break away, with "" all of them.
      def text_chomp(text, ending = nil)
        return text.to_s.chomp if ending.nil?

        ending = text_argument(ending)
        ending.empty? ? text.to_s.chomp("") : text.to_s.delete_suffix(ending)
      end

      def text_prepend(text, start)
        text.to_s.prepend(text_argument(start))
      end

      # `text << 5` appends what `<< 5` prints.
      def text_append(text, value)
        text.to_s << container_elem_s(value)
      end

      def text_match?(text, pattern)
        pattern_argument(pattern).match?(text.to_s)
      end

      def pattern_argument(value)
        return value if value.is_a?(Regex)

        raise ::TypeError, "no implicit conversion of #{type_label(value)} into Regex"
      end

      def text_argument(value)
        case value
        when ::String then value
        when ::Symbol, CharValue then value.to_s
        else raise ::TypeError, "no implicit conversion of #{type_label(value)} into String"
        end
      end

      private

      def replacement_text(value)
        block_value?(value) ? text_argument(value) : container_elem_s(value)
      end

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

      # Whether a lambda among the arguments is an error, and no block.
      def text_method?(recv, name)
        (recv.is_a?(::String) || recv.is_a?(::Symbol)) && Builtins::TEXT_METHODS.key?(name)
      end

      # What `type(value)` answers.
      def type_label(value)
        @builtins["type"].call(nil, [ value ], nil)
      end
    end
  end
end
