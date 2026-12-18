# Ruby encodings have identity. The first 103 entries of Tungsten's encoding
# table are the Ruby set. Share the immutable objects, keep defaults per VM.
+ RbEncoding
  ro :name, :id

  -> jis0212
    @jis0212 = ByteArray.__load_cjk_table("euc_jp_0212.bin") if @jis0212 == nil
    @jis0212

  -> new(@name, @id, dummy = false)
    @dummy = dummy || ["UTF-16", "UTF-32", "IBM037", "ISO-2022-JP", "ISO-2022-JP-2", "CP50220", "CP50221", "UTF-7", "ISO-2022-JP-KDDI"].include?(@name)
    @wide = @name.starts_with?("UTF-16") || @name.starts_with?("UTF-32")

  -> to_s
    @name

  -> dummy?
    @dummy

  -> ascii_compatible?
    !@dummy && !@wide

  -> inspect
    return "#<Encoding:BINARY (ASCII-8BIT)>" if @id == 0
    "#<Encoding:" + @name + (@dummy ? " (dummy)>" : ">")

-> rb_encoding_list
  names = ByteArray.__encoding_names()
  list = []
  i = 0
  while i < 103
    list.push(RbEncoding.new(names[i], i))
    i += 1
  list

RB_ENCODINGS = rb_encoding_list()
RB_ENC_BINARY = RB_ENCODINGS[0]
RB_ENC_UTF8 = RB_ENCODINGS[1]
RB_ENC_ASCII = RB_ENCODINGS[2]
RB_ENC_UTF16BE = RB_ENCODINGS[3]
RB_ENC_UTF16LE = RB_ENCODINGS[4]
RB_ENC_UTF32BE = RB_ENCODINGS[5]
RB_ENC_UTF32LE = RB_ENCODINGS[6]

# Public aliases in Ruby 4.0, grouped separately from the VM's dynamic names.
RB_ENCODING_ALIASES = {
  "BINARY" => "ASCII-8BIT", "CP437" => "IBM437", "CP720" => "IBM720",
  "CP737" => "IBM737", "CP775" => "IBM775", "IBM850" => "CP850",
  "CP857" => "IBM857", "CP860" => "IBM860", "CP861" => "IBM861",
  "CP862" => "IBM862", "CP863" => "IBM863", "CP864" => "IBM864",
  "CP865" => "IBM865", "CP866" => "IBM866", "CP869" => "IBM869",
  "CP1258" => "Windows-1258", "Big5-HKSCS:2008" => "Big5-HKSCS", "ebcdic-cp-us" => "IBM037",
  "eucJP" => "EUC-JP", "euc-jp-ms" => "eucJP-ms", "EUC-JISX0213" => "EUC-JIS-2004",
  "eucKR" => "EUC-KR", "eucTW" => "EUC-TW", "EUC-CN" => "GB2312",
  "eucCN" => "GB2312", "CP936" => "GBK", "ISO2022-JP" => "ISO-2022-JP",
  "ISO2022-JP2" => "ISO-2022-JP-2", "ISO8859-1" => "ISO-8859-1", "ISO8859-2" => "ISO-8859-2",
  "ISO8859-3" => "ISO-8859-3", "ISO8859-4" => "ISO-8859-4", "ISO8859-5" => "ISO-8859-5",
  "ISO8859-6" => "ISO-8859-6", "CP1256" => "Windows-1256", "ISO8859-7" => "ISO-8859-7",
  "ISO8859-8" => "ISO-8859-8", "CP1255" => "Windows-1255", "ISO8859-9" => "ISO-8859-9",
  "ISO8859-10" => "ISO-8859-10", "ISO8859-11" => "ISO-8859-11", "CP874" => "Windows-874",
  "ISO8859-13" => "ISO-8859-13", "ISO8859-14" => "ISO-8859-14", "ISO8859-15" => "ISO-8859-15",
  "ISO8859-16" => "ISO-8859-16", "CP878" => "KOI8-R", "MacJapan" => "MacJapanese",
  "ASCII" => "US-ASCII", "ANSI_X3.4-1968" => "US-ASCII", "646" => "US-ASCII",
  "CP65000" => "UTF-7", "CP65001" => "UTF-8", "UTF-8-MAC" => "UTF8-MAC",
  "UTF-8-HFS" => "UTF8-MAC", "UCS-2BE" => "UTF-16BE", "UCS-4BE" => "UTF-32BE",
  "UCS-4LE" => "UTF-32LE", "CP932" => "Windows-31J", "csWindows31J" => "Windows-31J",
  "SJIS" => "Windows-31J", "PCK" => "Windows-31J", "CP1250" => "Windows-1250",
  "CP1251" => "Windows-1251", "CP1252" => "Windows-1252", "CP1253" => "Windows-1253",
  "CP1254" => "Windows-1254", "CP1257" => "Windows-1257"
}

RB_LOCALE_CHARMAP = capture("locale charmap").strip

+ RbEncodings
  ro :internal, :external, :list

  -> new(@vm, constants)
    @internal = nil
    @charmap = RB_LOCALE_CHARMAP
    @charmap = "UTF-8" if @charmap.size == 0
    @external = RB_ENC_UTF8
    @lookup = {}
    @list = RB_ENCODINGS.dup()
    @aliases = RB_ENCODING_ALIASES.dup()
    RB_ENCODINGS.each ->(enc) register(constants, enc.name, enc)
    RB_ENCODING_ALIASES.each ->(k, name) register(constants, k, @lookup[name.upcase])
    @locale = @lookup[@charmap.upcase]
    @locale = RB_ENC_UTF8 if @locale == nil
    @external = @locale

  -> register(constants, name, enc)
    @lookup[name.upcase] = enc
    key = name.gsub("-", "_").gsub(".", "_").gsub(":", "_")
    b = key.byte_at(0)
    return if b >= 48 && b <= 57
    constants[key] = enc if b >= 65 && b <= 90
    constants[key.upcase] = enc

  -> add_alias(name, original)
    enc = lookup(original)
    @lookup[name.upcase] = enc
    @aliases[name] = enc.name
    enc.id

  -> add_dummy(name)
    @vm.raise_exc("ArgumentError", "encoding already registered") if @lookup.has_key?(name.upcase)
    @vm.raise_exc("EncodingError", "too many encoding (> 256)") if @list.size >= 256
    enc = RbEncoding.new(name, @list.size, true)
    @list.push(enc)
    @lookup[name.upcase] = enc
    enc.id

  -> try_lookup(name)
    s = name.upcase
    case s
    when "LOCALE" then return @locale
    when "EXTERNAL", "FILESYSTEM" then return @external
    when "INTERNAL" then return @internal
    @lookup[s]

  -> lookup(name)
    enc = try_lookup(name)
    @vm.raise_exc("ArgumentError", "unknown encoding name - " + name) if enc == nil && name.upcase != "INTERNAL"
    enc

  -> find(value, env)
    return value if value.is_a?(RbEncoding)
    if !value.is_a?(RbString) && @vm.lookup_method_on(value, "to_str") != nil
      value = @vm.call_method(value, "to_str", [], RB_EMPTY_KW, nil, env)
    @vm.raise_exc("TypeError", "no implicit conversion into String") if !value.is_a?(RbString)
    lookup(value.data)

  -> names(enc = nil)
    result = []
    @list.each ->(e)
      result.push(RbString.new(e.name, RB_ENC_ASCII)) if enc == nil || enc == e
    @aliases.each ->(k, v)
      result.push(RbString.new(k, RB_ENC_ASCII)) if enc == nil || enc.name == v
    ["locale", "external", "filesystem", "internal"].each ->(k)
      result.push(RbString.new(k, RB_ENC_ASCII)) if enc == nil || lookup(k) == enc
    result

  -> aliases
    result = RbHash.new(@vm)
    @aliases.each ->(k, v)
      result.set(RbString.new(k, RB_ENC_ASCII), RbString.new(v, RB_ENC_ASCII))
    ["locale", "external", "filesystem", "internal"].each ->(k)
      value = lookup(k)
      result.set(RbString.new(k, RB_ENC_ASCII), RbString.new(value.name, RB_ENC_ASCII)) if value != nil
    result

  -> dispatch(nm, args, env)
    case nm
    when "find" then return [true, find(args[0], env)]
    when "list" then return [true, @list.dup()]
    when "aliases" then return [true, aliases()]
    when "name_list" then return [true, names()]
    when "locale_charmap" then return [true, RbString.new(@charmap, RB_ENC_ASCII)]
    when "compatible?"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
      return [true, rb_encoding_compatible(args[0], args[1])]
    when "default_internal" then return [true, @internal]
    when "default_external" then return [true, @external]
    when "default_external="
      @vm.raise_exc("ArgumentError", "default external can not be nil") if args[0] == nil
      @external = find(args[0], env)
      return [true, args[0]]
    when "default_internal="
      @internal = args[0] == nil ? nil : find(args[0], env)
      return [true, args[0]]
    else
      return [false, nil]

-> rb_object_encoding(v)
  return v if v.is_a?(RbEncoding)
  return v.encoding if v.is_a?(RbString)
  return v.encoding if v.is_a?(RbSym) || v.is_a?(RbRegexp)
  nil

-> rb_encoding_compatible(a, b)
  ea = rb_object_encoding(a)
  eb = rb_object_encoding(b)
  return nil if ea == nil || eb == nil
  return ea if ea == eb
  sa = a.is_a?(RbString)
  sb = b.is_a?(RbString)
  return ea if sb && b.data.size == 0
  if sa && a.data.size == 0 && sb
    return ea if ea.ascii_compatible?() && eb.ascii_compatible?() && b.data.ascii?()
    return eb
  return nil if !ea.ascii_compatible?() || !eb.ascii_compatible?()
  return ea if !sb && eb == RB_ENC_ASCII
  return eb if !sa && ea == RB_ENC_ASCII
  return ea if sb && b.data.ascii?()
  return eb if sa && a.data.ascii?()
  nil

# Integer#chr uses an encoded byte value for legacy encodings and a Unicode
# code point for UTF encodings. Transcoding a Unicode scalar into a legacy
# encoding instead looks up its encoded value in Tungsten's character tables.
-> rb_sjis_pair?(hi, lo)
  ((hi >= 129 && hi <= 159) || (hi >= 224 && hi <= 252)) && lo >= 64 && lo <= 252 && lo != 127

-> rb_euc_pair?(hi, lo)
  (hi >= 161 && hi <= 254 && lo >= 161 && lo <= 254) || (hi == 142 && lo >= 161 && lo <= 223)

-> rb_word_bytes(n, le)
  a = rb_byte_string((n >> 8) & 255)
  b = rb_byte_string(n & 255)
  le ? b + a : a + b

-> rb_utf8_triplet(n)
  rb_byte_string(224 | (n >> 12)) + rb_byte_string(128 | ((n >> 6) & 63)) + rb_byte_string(128 | (n & 63))

-> rb_character_bytes(n, enc)
  if enc != nil && enc.name == "EUC-JP" && (n >> 16) == 143
    row = (n >> 8) & 255
    return rb_byte_string(143) + rb_word_bytes(n, false) if row >= 161 && rb_euc_pair?(row, n & 255)
    return nil
  return nil if enc == nil || n < 0 || n > 0x10FFFF
  return rb_byte_string(n) if n < 128 && enc.ascii_compatible?()
  case enc.name
  when "US-ASCII" then return nil
  when "UTF-8", "CESU-8", "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE"
    return nil if n >= 0xD800 && n <= 0xDFFF
    if enc == RB_ENC_UTF8 || (enc.name == "CESU-8" && n < 65536)
      return n == 0 ? rb_byte_string(0) : Codepoint.new(n).to_s
    le = enc.name.ends_with?("LE")
    if enc.name.starts_with?("UTF-32")
      high = rb_word_bytes(n >> 16, le)
      low = rb_word_bytes(n & 65535, le)
      return le ? low + high : high + low
    return rb_word_bytes(n, le) if n < 65536
    top = 0xD800 + ((n - 65536) >> 10)
    bottom = 0xDC00 + (n & 1023)
    return rb_utf8_triplet(top) + rb_utf8_triplet(bottom) if enc.name == "CESU-8"
    return rb_word_bytes(top, le) + rb_word_bytes(bottom, le)
  when "Shift_JIS", "Windows-31J"
    return rb_byte_string(n) if n >= 161 && n <= 223
    return rb_sjis_pair?(n >> 8, n & 255) ? rb_word_bytes(n, false) : nil
  when "EUC-JP"
    return rb_euc_pair?(n >> 8, n & 255) ? rb_word_bytes(n, false) : nil
  else
    return n <= 255 && !enc.dummy?() ? rb_byte_string(n) : nil

-> rb_cjk_pair_table?(enc)
  case enc.name
  when "Big5", "Big5-HKSCS", "Big5-UAO", "CP950", "CP951", "GBK", "GB18030", "GB2312", "GB12345", "CP949", "EUC-KR"
    return true
  false

-> rb_encoded_scalar(cp, enc)
  return rb_byte_string(cp) if cp < 128 && enc.ascii_compatible?()
  if rb_cjk_pair_table?(enc)
    table = ByteArray.__cjk_table(enc.id)
    if cp < 65536
      offset = 131072 + cp * 2
      value = table[offset] + 256 * table[offset + 1]
      if value != 0
        pair = rb_word_bytes(value, false)
        return pair if rb_multibyte_width(pair, 0, enc.name) == 2
      return nil if enc.name != "GB18030"
      offset = 340984 + cp * 2
      pointer = table[offset] + 256 * table[offset + 1] - 1
      return nil if pointer < 0
    else
      return nil if enc.name != "GB18030" || cp > 0x10FFFF
      pointer = 189000 + cp - 65536
    return rb_byte_string(129 + pointer / 12600) + rb_byte_string(48 + (pointer / 1260) % 10) + rb_byte_string(129 + (pointer / 10) % 126) + rb_byte_string(48 + pointer % 10)
  if enc.name == "EUC-JP" || enc.name == "Shift_JIS" || enc.name == "Windows-31J"
    return nil if cp >= 65536
    table = ByteArray.__cjk_table(enc.id)
    k = 131072 + cp * 2
    code = table[k] + 256 * table[k + 1]
    if code == 0 && enc.name == "EUC-JP"
      extra = enc.jis0212
      code = extra[k] + 256 * extra[k + 1]
      code += 0x8F0000 if code != 0
    return code == 0 ? nil : rb_character_bytes(code, enc)
  if ByteArray.__single_byte_encoding?(enc.id) && enc.name != "ISO-8859-1"
    table = ByteArray.__single_byte_table(enc.id)
    if table != nil
      i = 0
      while i < table.size
        return rb_byte_string(i + 128) if table[i] == cp
        i += 1
      return nil
  rb_character_bytes(cp, enc)

-> rb_unit(s, i, le)
  return nil if i + 2 > s.size
  a = s.byte_at(i)
  b = s.byte_at(i + 1)
  le ? a + (b << 8) : (a << 8) + b

# A broken sequence reports a nil scalar and the number of bytes to skip.
-> rb_read_scalar(s, i, enc)
  b = s.byte_at(i)
  return [b, 1] if b < 128 && enc.ascii_compatible?()
  if rb_cjk_pair_table?(enc)
    width = rb_multibyte_width(s, i, enc.name)
    return [nil, 1] if width == 0
    table = ByteArray.__cjk_table(enc.id)
    if width == 4
      pointer = ((b - 129) * 10 + s.byte_at(i + 1) - 48) * 1260 + (s.byte_at(i + 2) - 129) * 10 + s.byte_at(i + 3) - 48
      return [65536 + pointer - 189000, 4] if pointer >= 189000 && pointer < 1237576
      return [nil, 4] if pointer >= 39420
      offset = 262144 + 2 * pointer
    else
      offset = rb_unit(s, i, false) * 2
    decoded = table[offset] + 256 * table[offset + 1]
    return [decoded == 0 ? nil : decoded, width]
  case enc.name
  when "US-ASCII" then return [nil, 1]
  when "UTF-8", "UTF8-MAC", "UTF8-DoCoMo", "UTF8-KDDI", "UTF8-SoftBank"
    n = rb_utf8_width(s, i)
    return [nil, 1] if n == 0
    cp = b & (127 >> n)
    j = 1
    while j < n
      cp = (cp << 6) | (s.byte_at(i + j) & 63)
      j += 1
    return [cp, n]
  when "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE"
    le = enc.name.ends_with?("LE")
    a = rb_unit(s, i, le)
    return [nil, 1] if a == nil
    if enc.name.starts_with?("UTF-32")
      z = rb_unit(s, i + 2, le)
      return [nil, 2] if z == nil
      cp = le ? a + (z << 16) : (a << 16) + z
      return [nil, 4] if cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)
      return [cp, 4]
    if a >= 0xD800 && a <= 0xDBFF
      z = rb_unit(s, i + 2, le)
      return [nil, 2] if z == nil || z < 0xDC00 || z > 0xDFFF
      return [65536 + ((a - 0xD800) << 10) + z - 0xDC00, 4]
    return [nil, 2] if a >= 0xDC00 && a <= 0xDFFF
    return [a, 2]
  when "EUC-JP", "Shift_JIS", "Windows-31J"
    sjis = enc.name != "EUC-JP"
    if !sjis && b == 143
      return [nil, 1] if rb_multibyte_width(s, i, enc.name) != 3
      k = rb_unit(s, i + 1, false) * 2
      extra = enc.jis0212
      cp = extra[k] + extra[k + 1] * 256
      return [cp == 0 ? nil : cp, 3]
    if sjis && b >= 161 && b <= 223
      return [0xFF61 + b - 161, 1]
    return [nil, 1] if i + 1 == s.size
    lo = s.byte_at(i + 1)
    valid = sjis ? rb_sjis_pair?(b, lo) : rb_euc_pair?(b, lo)
    return [nil, 1] if !valid
    k = ((b << 8) | lo) * 2
    table = ByteArray.__cjk_table(enc.id)
    cp = table[k] + table[k + 1] * 256
    return [cp == 0 ? nil : cp, 2]
  if ByteArray.__single_byte_encoding?(enc.id) && enc.name != "ISO-8859-1"
    table = ByteArray.__single_byte_table(enc.id)
    if table != nil
      cp = table[b - 128]
      return [cp < 0 ? nil : cp, 1]
  return [b, 1]

# Structural validation is independent of whether a particular character
# has a Unicode mapping. Return zero for an incomplete or illegal sequence.
-> rb_multibyte_width(s, i, name)
  b = s.byte_at(i)
  return 1 if b < 128
  rem = s.size - i
  c = rem > 1 ? s.byte_at(i + 1) : -1
  case name
  when "Big5", "Big5-HKSCS", "Big5-UAO", "CP950", "CP951"
    return b >= 129 && b <= 254 && ((c >= 64 && c <= 126) || (c >= 161 && c <= 254)) ? 2 : 0
  when "GB18030", "GBK", "CP949"
    return 0 if b < 129 || b > 254
    if name == "GB18030" && rem >= 4 && c >= 48 && c <= 57
      d = s.byte_at(i + 2)
      e = s.byte_at(i + 3)
      return d >= 129 && d <= 254 && e >= 48 && e <= 57 ? 4 : 0
    return c >= 64 && c != 127 && c <= 254 ? 2 : 0
  when "Shift_JIS", "Windows-31J", "MacJapanese", "SJIS-DoCoMo", "SJIS-KDDI", "SJIS-SoftBank"
    return 1 if b >= 161 && b <= 223
    return rb_sjis_pair?(b, c) ? 2 : 0
  when "EUC-JP", "eucJP-ms", "CP51932", "EUC-JIS-2004", "stateless-ISO-2022-JP", "stateless-ISO-2022-JP-KDDI"
    if b == 143 && rem >= 3
      d = s.byte_at(i + 2)
      return c >= 161 && c <= 254 && d >= 161 && d <= 254 ? 3 : 0
    return rb_euc_pair?(b, c) ? 2 : 0
  when "EUC-KR", "EUC-TW", "GB2312", "GB12345"
    return b >= 161 && b <= 254 && c >= 161 && c <= 254 ? 2 : 0
  when "Emacs-Mule"
    return 0 if b < 129 || b > 159
    n = b < 144 ? 2 : (b < 158 ? 3 : 4)
    return 0 if rem < n
    j = 1
    while j < n
      return 0 if s.byte_at(i + j) < 160
      j += 1
    return n
  else
    return 1

-> rb_char_width(s, i, enc)
  return 1 if enc == RB_ENC_BINARY || (s.byte_at(i) < 128 && enc.ascii_compatible?())
  if enc == RB_ENC_UTF8
    width = rb_utf8_width(s, i)
  elsif !enc.ascii_compatible?()
    width = rb_read_scalar(s, i, enc)[1]
  else
    width = rb_multibyte_width(s, i, enc.name)
  width == 0 ? 1 : width

-> rb_bom_encoding(s, enc)
  if enc.name == "UTF-16"
    mark = rb_unit(s, 0, false)
    return RB_ENC_UTF16BE if mark == 0xFEFF
    return RB_ENC_UTF16LE if mark == 0xFFFE
  elsif enc.name == "UTF-32"
    first = rb_unit(s, 0, false)
    second = rb_unit(s, 2, false)
    return RB_ENC_UTF32BE if first == 0 && second == 0xFEFF
    return RB_ENC_UTF32LE if first == 0xFFFE && second == 0
  RB_ENC_BINARY

-> rb_valid_bytes?(s, enc)
  enc = rb_bom_encoding(s, enc) if enc.name == "UTF-16" || enc.name == "UTF-32"
  return true if enc == RB_ENC_BINARY || s.size == 0
  return s.ascii?() if enc == RB_ENC_ASCII
  i = 0
  while i < s.size
    if enc == RB_ENC_UTF8 || enc.name.starts_with?("UTF8-")
      width = rb_utf8_width(s, i)
    elsif enc.name.starts_with?("UTF-16") || enc.name.starts_with?("UTF-32")
      pair = rb_read_scalar(s, i, enc)
      return false if pair[0] == nil
      width = pair[1]
    else
      width = rb_multibyte_width(s, i, enc.name)
    return false if width == 0
    i += width
  true

-> rb_transcode(vm, s, src, dst, kw, env = nil)
  decorated = kw.has_key?("xml") || kw.has_key?("newline") || kw.has_key?("crlf_newline") || kw.has_key?("universal_newline") || kw.has_key?("cr_newline")
  if !decorated
    if src == dst
      return rb_scrub(vm, s, src, kw["replace"], nil, env) if rb_to_s(kw["invalid"]) == "replace"
      return s
    return s if src.ascii_compatible?() && dst.ascii_compatible?() && s.ascii?()
  if src.name == "Emacs-Mule" || dst.name == "Emacs-Mule"
    vm.raise_exc("Encoding::ConverterNotFoundError", "code converter not found (" + src.name + " to " + dst.name + ")")
  converter = RbConverter.new(vm, src, dst, kw, env)
  converter.convert(s, false)
