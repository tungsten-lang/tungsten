# Encoding::Converter and String#encode share a stateful scalar converter.
# An incomplete character belongs to the next chunk. A byte read past a
# malformed character can instead be retrieved by the caller with putback.
RB_CONVERTER_FLAGS = {
  "INVALID_MASK" => 15, "INVALID_REPLACE" => 2, "UNDEF_MASK" => 240,
  "UNDEF_REPLACE" => 32, "UNDEF_HEX_CHARREF" => 48, "PARTIAL_INPUT" => 131072,
  "AFTER_OUTPUT" => 262144, "UNIVERSAL_NEWLINE_DECORATOR" => 256,
  "LF_NEWLINE_DECORATOR" => 16384, "CRLF_NEWLINE_DECORATOR" => 4096,
  "CR_NEWLINE_DECORATOR" => 8192, "XML_TEXT_DECORATOR" => 32768,
  "XML_ATTR_CONTENT_DECORATOR" => 65536, "XML_ATTR_QUOTE_DECORATOR" => 1048576
}
RB_CONVERTER_OPS = "source_encoding destination_encoding convpath convert finish primitive_convert primitive_errinfo last_error putback insert_output replacement replacement= inspect".split(" ")
RB_CONVERTER_FIELDS = "error_char error_bytes readagain_bytes incomplete_input? source_encoding destination_encoding source_encoding_name destination_encoding_name".split(" ")

# Return the length of the maximal invalid prefix, the amount of lookahead
# and whether a further input byte could complete this character.
-> rb_invalid_prefix(s, pos, enc)
  n = s.size - pos
  b = s.byte_at(pos)
  if enc == RB_ENC_UTF8 || enc.name.starts_with?("UTF8-")
    return [1, 0, false] if b < 194 || b > 244
    width = b < 224 ? 2 : (b < 240 ? 3 : 4)
    i = 1
    while i < width
      return [i, 0, true] if i >= n
      x = s.byte_at(pos + i)
      low = i == 1 && b == 224 ? 160 : (i == 1 && b == 240 ? 144 : 128)
      high = i == 1 && b == 237 ? 159 : (i == 1 && b == 244 ? 143 : 191)
      return [i, 1, false] if x < low || x > high
      i += 1
  if enc.name.starts_with?("UTF-16")
    return [1, 0, true] if n < 2
    word = rb_unit(s, pos, enc == RB_ENC_UTF16LE)
    return [2, 0, false] if word >= 0xDC00 && word <= 0xDFFF
    return n < 4 ? [n, 0, true] : [2, 2, false]
  if enc.name.starts_with?("UTF-32")
    return n < 4 ? [n, 0, true] : [4, 0, false]
  if enc.name == "EUC-JP" && (b == 142 || b == 143 || (b >= 161 && b <= 254))
    return [1, 0, true] if n == 1
    if b == 143 && s.byte_at(pos + 1) >= 161 && s.byte_at(pos + 1) <= 254
      return n == 2 ? [2, 0, true] : [2, 1, false]
    return [1, 1, false]
  if (enc.name == "Windows-31J" || enc.name == "Shift_JIS") && rb_sjis_pair?(b, 64)
    return n == 1 ? [1, 0, true] : [1, 1, false]
  return [1, 0, false]

-> rb_encoding_for_conversion(vm, value, env)
  begin
    return vm.encodings.find(value, env)
  rescue sig
    raise sig if !sig.is_a?(RbSignal) || sig.kind != :raise || sig.exc.exc_class != "ArgumentError"
    vm.raise_exc("Encoding::ConverterNotFoundError", "code converter not found for " + rb_to_s(value))

-> rb_converter_create(vm, args, kw, env)
  vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2 || args.size > 3
  src = rb_encoding_for_conversion(vm, args[0], env)
  dst = rb_encoding_for_conversion(vm, args[1], env)
  if src == dst || src == nil || dst == nil || src.name == "Emacs-Mule" || dst.name == "Emacs-Mule"
    vm.raise_exc("Encoding::ConverterNotFoundError", "code converter not found (" + rb_to_s(args[0]) + " to " + rb_to_s(args[1]) + ")")
  flags = 0
  if args.size == 3
    if args[2].is_a?(RbHash)
      kw = {}
      args[2].entries.each ->(entry) kw[rb_to_s(entry[0])] = entry[1]
    else
      flags = vm.rb_to_int(args[2], env)
  RbConverter.new(vm, src, dst, kw, env, flags)

-> rb_converter_ascii(vm, arg, env)
  value = arg.is_a?(RbEncoding) ? arg : vm.require_string(arg, env)
  begin
    enc = vm.encodings.find(value, env)
  rescue sig
    raise sig if !sig.is_a?(RbSignal) || sig.kind != :raise || sig.exc.exc_class != "ArgumentError"
    return nil
  return nil if enc == nil || enc.ascii_compatible?()
  return vm.encodings.lookup("stateless-ISO-2022-JP") if enc.name == "ISO-2022-JP"
  return RB_ENC_UTF8 if enc.name.starts_with?("UTF-16") || enc.name.starts_with?("UTF-32")
  nil

+ RbConverter
  -> new(@vm, @source, @target, kw, @env, flags = 0)
    @src = @source
    @dst = @target
    @finished = false
    @started = false
    @shifted = false
    @quoted = false
    @pending_cr = false
    @pending = ""
    @carry = ""
    @again = ""
    @status = "source_buffer_empty"
    @error = nil
    @info = nil
    @fallback = kw["fallback"]
    @replace_invalid = rb_to_s(kw["invalid"]) == "replace" || (flags & 15) == 2
    @replace_undef = rb_to_s(kw["undef"]) == "replace" || (flags & 240) == 32
    @xml = rb_to_s(kw["xml"])
    @xml = "text" if (flags & 32768) != 0
    @xml = "attr" if (flags & 65536) != 0
    if @xml != "" && @xml != "text" && @xml != "attr"
      @vm.raise_exc("ArgumentError", "unexpected value for xml option")
    @hex = @xml != "" || (flags & 240) == 48
    @newline = rb_to_s(kw["newline"])
    @newline = "crlf" if rb_truthy?(kw["crlf_newline"]) || (flags & 4096) != 0
    @newline = "cr" if rb_truthy?(kw["cr_newline"]) || (flags & 8192) != 0
    @newline = "universal" if rb_truthy?(kw["universal_newline"]) || (flags & 256) != 0
    @replacement = RbString.new("?", RB_ENC_ASCII)
    if @dst.name.starts_with?("UTF-")
      @replacement = RbString.new("�", RB_ENC_UTF8)
    @replacement_bytes = nil
    set_replacement(kw["replace"], @env) if kw["replace"] != nil

  -> convpath
    path = []
    middle = @target.name == "ISO-2022-JP" ? @vm.encodings.lookup("stateless-ISO-2022-JP") : @target
    path.push([@source, RB_ENC_UTF8]) if @source != RB_ENC_UTF8
    path.push([RB_ENC_UTF8, middle]) if middle != RB_ENC_UTF8
    path.push(RbString.new(@newline + "_newline")) if @newline != ""
    path.push(RbString.new("xml_" + @xml + "_escape")) if @xml != ""
    path.push([middle, @target]) if middle != @target
    path

  -> set_replacement(value, env)
    text = @vm.require_string(value, env)
    data = rb_transcode(@vm, text.data, text.encoding, @dst, RB_EMPTY_KW)
    @replacement = RbString.new(text.data, text.encoding)
    @replacement_bytes = data
    text

  -> replacement_bytes
    if @replacement_bytes == nil
      @replacement_bytes = rb_encoded_scalar(@replacement.encoding == RB_ENC_UTF8 ? 0xFFFD : 63, @dst)
    @replacement_bytes

  -> error(status, bytes, again, cp = nil)
    src = @source
    dst = @target
    undefined = status == "undefined_conversion"
    if src != RB_ENC_UTF8 && dst != RB_ENC_UTF8
      if undefined && cp != nil && src != RB_ENC_BINARY
        src = RB_ENC_UTF8
        bytes = rb_encoded_scalar(cp, src)
      else
        dst = RB_ENC_UTF8
    @info = [RbSym.new(status), RbString.new(src.name), RbString.new(dst.name), RbString.new(bytes, RB_ENC_BINARY), RbString.new(again, RB_ENC_BINARY)]
    @again = again
    if undefined
      cls = "Encoding::UndefinedConversionError"
      code = cp == nil || src == RB_ENC_BINARY ? rb_inspect(@info[3]) : "U+" + cp.to_s(16).upcase.rjust(4, "0")
      via = src == @source && dst == @target ? "" : " to UTF-8"
      msg = code + " from " + @source.name + via + " to " + @target.name
    else
      cls = "Encoding::InvalidByteSequenceError"
      msg = status == "incomplete_input" ? "incomplete " : ""
      msg += rb_inspect(@info[3]) + " on " + src.name
    exc = RbException.new(cls, msg, @vm.exception_class(cls))
    exc.ivars["source_encoding"] = src
    exc.ivars["destination_encoding"] = dst
    exc.ivars["source_encoding_name"] = @info[1]
    exc.ivars["destination_encoding_name"] = @info[2]
    if undefined
      exc.ivars["error_char"] = RbString.new(bytes, src)
    else
      exc.ivars["error_bytes"] = @info[3]
      exc.ivars["readagain_bytes"] = again.size > 0 ? @info[4] : nil
      exc.ivars["incomplete_input?"] = status == "incomplete_input"
    @error = exc
    status

  -> raise_error
    if @error != nil
      @vm.errors.attach(@error, @vm.last_exc)
      @vm.errors.capture_trace(@error)
      raise RbSignal.new(:raise, nil, 0, @error)

  -> jis(cp)
    if cp < 128
      lead = @shifted ? rb_byte_string(27) + "(B" : ""
      @shifted = false
      return lead + rb_byte_string(cp)
    euc = rb_encoded_scalar(cp, @vm.encodings.lookup("EUC-JP"))
    return nil if euc == nil || euc.size != 2 || euc.byte_at(0) < 161
    lead = @shifted ? "" : rb_byte_string(27) + "$B"
    @shifted = true
    lead + rb_byte_string(euc.byte_at(0) - 128) + rb_byte_string(euc.byte_at(1) - 128)

  -> encoded(cp)
    return jis(cp) if @dst.name == "ISO-2022-JP"
    return rb_encoded_scalar(cp, RB_ENC_UTF8).nfd() if @dst.name == "UTF8-MAC"
    return nil if cp >= 128 && (@src == RB_ENC_BINARY || @dst == RB_ENC_BINARY)
    rb_encoded_scalar(cp, @dst)

  -> ascii(value)
    return value if @dst.ascii_compatible?()
    out = StringBuffer()
    i = 0
    while i < value.size
      out << encoded(value.byte_at(i))
      i += 1
    out.to_s

  -> translate(cp)
    if @newline == "universal"
      previous = @pending_cr
      @pending_cr = cp == 13
      return "" if cp == 10 && previous
      cp = 10 if cp == 13
    if cp == 10
      return ascii("\r\n") if @newline == "crlf"
      return ascii("\r") if @newline == "cr"
    if @xml != ""
      return ascii("&amp;") if cp == 38
      return ascii("&lt;") if cp == 60
      return ascii("&gt;") if cp == 62
      return ascii("&quot;") if cp == 34 && @xml == "attr"
    encoded(cp)

  -> fallback(cp, bytes)
    return ascii("&#x" + cp.to_s(16).upcase + ";") if @hex && cp != nil
    return replacement_bytes() if @replace_undef
    return nil if @fallback == nil
    ch = RbString.new(bytes, @src)
    method = @fallback.is_a?(RbProc) || (@fallback.is_a?(RbObject) && @fallback.klass == @vm.c_method) ? "call" : "[]"
    if method == "[]" && !@fallback.is_a?(RbHash) && @vm.lookup_method_on(@fallback, method) == nil && !@vm.has_builtin_method?(@fallback, method)
      return nil
    text = @vm.call_method(@fallback, method, [ch], RB_EMPTY_KW, nil, @env)
    return nil if text == nil
    value = @vm.require_string(text, @env)
    begin
      return rb_transcode(@vm, value.data, value.encoding, @dst, RB_EMPTY_KW)
    rescue sig
      raise sig if !sig.is_a?(RbSignal) || sig.kind != :raise || sig.exc.exc_class != "Encoding::UndefinedConversionError"
      @vm.raise_exc("ArgumentError", "too big fallback string")

  -> convert_chunk(s, max_bytes, partial, after)
    out = StringBuffer()
    pos = 0
    used = 0
    ending = false
    if !@started && s.size > 0
      if @src.name == "UTF-16" || @src.name == "UTF-32"
        size = @src.name == "UTF-16" ? 2 : 4
        if s.size < size && partial
          @carry = s
          return ["source_buffer_empty", "", s.size]
        concrete = rb_bom_encoding(s, @src)
        if concrete == RB_ENC_BINARY
          count = s.size < size ? s.size : size
          return [error("invalid_byte_sequence", s.slice(0, count), ""), "", count]
        pos = size
        @src = concrete
      if @dst.name == "UTF-16" || @dst.name == "UTF-32"
        @dst = @dst.name == "UTF-16" ? RB_ENC_UTF16BE : RB_ENC_UTF32BE
        @pending += rb_encoded_scalar(0xFEFF, @dst)
      @started = true
    if @xml == "attr" && !@quoted
      @pending += ascii("\"")
      @quoted = true
    while true
      if @pending.size > 0
        if max_bytes != nil && used + @pending.size > max_bytes
          fit = max_bytes - used
          out << @pending.slice(0, fit)
          @pending = @pending.slice(fit, @pending.size - fit)
          return ["destination_buffer_full", out.to_s, pos]
        out << @pending
        used += @pending.size
        @pending = ""
        return ["after_output", out.to_s, pos] if after
      if pos == s.size
        return ["source_buffer_empty", out.to_s, pos] if partial
        if !ending
          ending = true
          if @quoted
            @pending += ascii("\"")
            @quoted = false
          if @shifted
            @pending += rb_byte_string(27) + "(B"
            @shifted = false
          next if @pending.size > 0
        @finished = true
        return ["finished", out.to_s, pos]
      pair = rb_read_scalar(s, pos, @src)
      cp = pair[0]
      if cp == nil && (pair[1] == 1 || !@src.ascii_compatible?())
        broken = rb_invalid_prefix(s, pos, @src)
        count = broken[0]
        if broken[2] && partial
          @carry = s.slice(pos, count)
          return ["source_buffer_empty", out.to_s, s.size]
        if @replace_invalid
          @pending = replacement_bytes()
          pos += count
          next
        extra = broken[1]
        code = broken[2] ? "incomplete_input" : "invalid_byte_sequence"
        status = error(code, s.slice(pos, count), s.slice(pos + count, extra))
        return [status, out.to_s, pos + count + extra]
      bytes = s.slice(pos, pair[1])
      pos += pair[1]
      piece = cp == nil ? nil : translate(cp)
      piece = fallback(cp, bytes) if piece == nil
      if piece == nil
        return [error("undefined_conversion", bytes, "", cp), out.to_s, pos]
      @pending = piece

  -> process(input, size, partial, after)
    @info = nil
    @error = nil
    if @finished
      @status = "finished"
      return ""
    prefix = @carry + @again
    text = input == nil ? prefix : prefix + input.data
    @carry = ""
    @again = ""
    result = convert_chunk(text, size, partial, after)
    @status = result[0]
    consumed = result[2]
    if consumed < prefix.size
      @carry = prefix.slice(consumed, prefix.size - consumed)
    elsif input != nil
      input.data = text.slice(consumed, text.size - consumed)
    result[1]

  -> convert(data, partial)
    @vm.raise_exc("ArgumentError", "converter already finished") if @finished && partial
    text = process(RbString.new(data, @source), nil, partial, false)
    raise_error()
    text

  -> primitive(args, kw, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2 || args.size > 5
    input = args[0] == nil ? nil : @vm.require_string(args[0], env)
    output = @vm.require_string(args[1], env)
    input.check_mut! if input != nil
    output.check_mut!
    offset = args.size < 3 || args[2] == nil ? output.data.size : @vm.rb_to_int(args[2], env)
    @vm.raise_exc("ArgumentError", "output offset too big") if offset < 0 || offset > output.data.size
    size = args.size < 4 || args[3] == nil ? nil : @vm.rb_to_int(args[3], env)
    @vm.raise_exc("ArgumentError", "negative output size") if size != nil && size < 0
    flags = args.size == 5 ? @vm.rb_to_int(args[4], env) : 0
    partial = rb_truthy?(kw["partial_input"]) || (flags & 131072) != 0
    after = rb_truthy?(kw["after_output"]) || (flags & 262144) != 0
    prefix = output.data.slice(0, offset)
    output.data = prefix + process(input, size, partial, after)
    output.encoding = @target
    RbSym.new(@status)

  -> dispatch(name, args, kw, env)
    return primitive(args, kw, env) if name == "primitive_convert"
    if name == "putback"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      n = args.size == 0 ? @again.size : @vm.rb_to_int(args[0], env)
      @vm.raise_exc("ArgumentError", "negative length") if n < 0
      n = @again.size if n > @again.size
      put = @again.slice(@again.size - n, n)
      @again = @again.slice(0, @again.size - n)
      return RbString.new(put, @source)
    arity = name == "convert" || name == "replacement=" || name == "insert_output" ? 1 : 0
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
    case name
    when "convert" then return RbString.new(convert(@vm.require_string(args[0], env).data, true), @target)
    when "finish" then return RbString.new(convert("", false), @target)
    when "inspect" then return RbString.new("#<Encoding::Converter: " + @source.name + " to " + @target.name + ">")
    when "convpath" then return convpath()
    when "source_encoding" then return @source
    when "destination_encoding" then return @target
    when "replacement" then return RbString.new(@replacement.data, @replacement.encoding)
    when "replacement=" then return set_replacement(args[0], env)
    when "last_error" then return @error
    when "primitive_errinfo"
      return @info == nil ? [RbSym.new(@status), nil, nil, nil, nil] : @info.dup()
    when "insert_output"
      text = @vm.require_string(args[0], env)
      @pending += rb_transcode(@vm, text.data, text.encoding, @dst, RB_EMPTY_KW)
      return nil

-> rb_scrub_replacement(vm, value, enc, env)
  text = vm.require_string(value, env)
  vm.raise_exc("ArgumentError", "replacement must be valid byte sequence") if !rb_valid_bytes?(text.data, text.encoding)
  if text.encoding != enc && !(text.encoding.ascii_compatible?() && enc.ascii_compatible?() && text.data.ascii?())
    vm.raise_exc("Encoding::CompatibilityError", "incompatible character encodings")
  text.data

-> rb_scrub(vm, s, enc, replacement, blk, env)
  if replacement != nil
    vm.raise_exc("ArgumentError", "both of block and replacement given") if blk != nil
    default_bytes = rb_scrub_replacement(vm, replacement, enc, env)
  else
    default_bytes = enc.name.starts_with?("UTF-") ? rb_encoded_scalar(0xFFFD, enc) : "?"
  return s if enc.dummy?() || enc == RB_ENC_BINARY
  out = StringBuffer()
  pos = 0
  start = 0
  while pos < s.size
    if enc == RB_ENC_UTF8 || enc.name.starts_with?("UTF8-")
      width = rb_utf8_width(s, pos)
    elsif !enc.ascii_compatible?()
      scalar = rb_read_scalar(s, pos, enc)
      width = scalar[0] == nil ? 0 : scalar[1]
    elsif enc == RB_ENC_ASCII
      width = s.byte_at(pos) < 128 ? 1 : 0
    else
      width = rb_multibyte_width(s, pos, enc.name)
    if width == 0
      out << s.slice(start, pos - start)
      width = rb_invalid_prefix(s, pos, enc)[0]
      if blk == nil
        out << default_bytes
      else
        value = vm.call_proc(blk, [RbString.new(s.slice(pos, width), enc)])
        out << rb_scrub_replacement(vm, value, enc, env)
      start = pos + width
    pos += width
  return s if start == 0
  out << s.slice(start, pos - start)
  out.to_s
