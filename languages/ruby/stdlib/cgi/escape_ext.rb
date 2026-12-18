# The distribution's fallback routines assume String inputs. The extension
# entry points coerce once before applying those same byte transformations.
class CGI
  module EscapeExt
    def escapeURIComponent(value)
      super(escape_input(value))
    end
    alias escape_uri_component escapeURIComponent

    def escape(value)
      super(escape_input(value))
    end

    def unescapeURIComponent(value, *args)
      super(escape_input(value), *args)
    end
    alias unescape_uri_component unescapeURIComponent

    def unescape(value, *args)
      super(escape_input(value), *args)
    end

    private

    def escape_input(value)
      string = String.try_convert(value)
      return string if string
      label = value.nil? ? "nil" : value.class.to_s
      raise TypeError, "no implicit conversion of #{label} into String"
    end
  end

  Escape.prepend(EscapeExt)
end
