# tungsten/languages/ruby/runtime.w — Ruby 3.4 / 4.0 runtime and standard library
# with direct zero-copy Tungsten interoperability.
#
# Core design:
#   - Primitives stay unboxed Tungsten values whenever semantics match 100%:
#     Integer (automatic BigInt promotion), Float, Bool, nil, Symbol.
#   - Mutable Ruby Strings (`RbString`) carry per-string `Encoding` (`UTF-8`,
#     `ASCII-8BIT`, `US-ASCII`, etc.) and `frozen?` state (`# frozen_string_literal: true`),
#     converting seamlessly to/from Tungsten String at the `Tungsten` call boundary.
#   - Exact `RbRational` (`1/3r`) and `RbComplex` (`2+3i`) plus Ruby floor division `/` and `%`
#     and `Numeric#coerce`.
#   - `RbRegexp` + `RbMatchData` backed by Tungsten's `core/regex`, with Ruby named captures
#     `(?<name>...)` (including binding local variables on `/.../ =~ str`) and `$~`/`$1..$9`/`$&`.
#   - Full Ruby object model: `RbModule`, `RbClass`, `RbObject`, eigenclasses (`class << obj`),
#     MRO (`prepend` -> class -> `include` -> superclass), `method_missing`, `Struct`, `Data.define`.
#   - Blocks, `Proc`, `lambda`, Ruby 3.4 `it` implicit block param, `_1.._9`, non-local `return`,
#     `break`, `next`, `redo`, `retry`, `begin..rescue..else..ensure`, pattern matching (`case..in`,
#     `in`, `=>`), `Enumerator`.
#   - `Tungsten` bridge: call registered Tungsten closures/objects/stdlib directly from Ruby!

use core/regex
use ast
use parser_full
use vm
use pack
use encoding
use converter
use text
use constants
use refinements
use zlib
use zstream
use core/digest
use openssl_native
use backtrace
use warnings
use capi
use loader
use errors
use sequence
use range_value
use array_value
use bsearch
use math_value
use float_value
use numeric
use complex_value
use integer_value
use random_value
use posix
use time_value
use time_format
use number_conversion
use glob
use pipes
use io_input
use io_descriptor
use io_wait
use io_buffer
use files
use string_io
use spawn
use processes
use process_stats
use signals
use socket_native
use etc_native
use fiddle
use yaml_native
use ripper
use tasks
use synchronization
use environment
use format
use lazy
use enumerable
use composition
use set
use records
use directories
use finalizers
use object_space
use coverage
use callables
use tracepoint
use marshal_native
use match_data
use regexp

# ---- Control-flow signals (thrown via Tungsten exceptions for clean stack unwinding) ----

+ RbSignal
  ro :kind, :val, :target_id
  rw :trace_site, :traced, :exc

  -> new(@kind, @val = nil, @target_id = 0, @exc = nil, @trace_site = nil)
    @traced = false

  -> to_s
    @exc != nil ? ("Ruby " + @exc.inspect) : ("RbSignal(" + @kind.to_s + ")")

# The fault PC is private to one invocation, even across host throws.
# Only uninterrupted direct calls borrow the cursor. A frame needs at
# most one private signal, allocated on the first transfer through it.
+ RbRescueCursor
  rw :pc
  ro :fp, :signal

  -> new(@code, @env, @fp)
    @pc = 0
    @signal = nil

  # A nil payload means redirect? already chose the handler. A real
  # exception has its own identity and can escape independently. If a
  # signal escapes, its frame has finished and will never reuse it.
  -> carry(exc)
    if @signal == nil
      @signal = RbSignal.new(:raise, nil, 0, exc)
    else
      @signal.exc = exc
    @signal

  # In the VM, admit a single non-calling assignment followed by the
  # handler exit. Check the operand in the catching frame before dropping
  # the trace. More general handlers need WIRE's full control-flow proof.
  -> redirect?(vm, klass, stack, basic)
    region = @code.rescue_table[@pc]
    return false if region == nil || !klass.is_a?(RbClass) || !vm.wire_enabled?(@env) || vm.space.tracing
    return false if region.handlers.size == 1 && region.handlers[0].slot >= 0
    handler = region.unbound_handler(vm, klass, @env)
    return false if handler == nil || handler.stop - handler.first > 2
    words = @code.instructions ## i64[]
    offset = handler.first * 4
    op = words[offset]
    if op == RB_OP_ADD_IMM || op == RB_OP_SUB_IMM
      return false if !basic || !stack[@fp + words[offset + 2]].is_a?(Integer)
    elsif op != RB_OP_INT && op != RB_OP_MOV && op != RB_OP_NIL && op != RB_OP_BOOL && op != RB_OP_JMP
      return false
    @pc = handler.first
    true

# Return the width of a well-formed UTF-8 scalar, or 0 at a broken byte.
-> rb_utf8_width(s, i)
  a = s.byte_at(i)
  return 1 if a < 128
  return 0 if a < 194 || a > 244
  n = a < 224 ? 2 : (a < 240 ? 3 : 4)
  return 0 if i + n > s.size
  b = s.byte_at(i + 1)
  return 0 if (a == 224 && b < 160) || (a == 237 && b >= 160)
  return 0 if (a == 240 && b < 144) || (a == 244 && b >= 144)
  j = 1
  while j < n
    return 0 if (s.byte_at(i + j) & 192) != 128
    j += 1
  n

-> rb_hex_byte(b)
  digits = "0123456789ABCDEF"
  digits.slice(b >> 4, 1) + digits.slice(b & 15, 1)

-> rb_inspect_string(s, enc, dump = false)
  enc = RB_ENC_BINARY if dump && enc != RB_ENC_UTF8
  enc = rb_bom_encoding(s, enc) if enc.name == "UTF-16" || enc.name == "UTF-32"
  out = StringBuffer()
  out << '"'
  i = 0
  start = 0
  while i < s.size
    b = s.byte_at(i)
    if enc.name.starts_with?("UTF-16") || enc.name.starts_with?("UTF-32")
      pair = rb_read_scalar(s, i, enc)
      cp = pair[0]
      if cp != nil
        if cp < 128
          quoted = rb_inspect_string(rb_byte_string(cp), RB_ENC_UTF8)
          out << quoted.slice(1, quoted.size - 2)
        elsif cp <= 65535
          out << "\\u" + rb_hex_byte(cp >> 8) + rb_hex_byte(cp & 255)
        else
          out << "\\u{" + cp.to_s(16).upcase + "}"
        i += pair[1]
        start = i
        next
    if b >= 128 && (enc.name == "EUC-JP" || enc.name == "Shift_JIS" || enc.name == "Windows-31J")
      if i + 1 < s.size
        low = s.byte_at(i + 1)
        valid = enc.name == "EUC-JP" ? rb_euc_pair?(b, low) : rb_sjis_pair?(b, low)
        if valid
          out << s.slice(start, i - start) if start < i
          out << "\\x{" + rb_hex_byte(b) + rb_hex_byte(low) + "}"
          i += 2
          start = i
          next
    if b >= 32 && b < 127 && b != 34 && b != 92
      if b != 35 || i + 1 == s.size || !"$@{".include?(rb_byte_string(s.byte_at(i + 1)))
        i += 1
        next
    width = 1
    if b >= 128 && enc == RB_ENC_UTF8
      n = rb_utf8_width(s, i)
      if dump && n > 0
        cp = rb_read_scalar(s, i, enc)[0]
        out << s.slice(start, i - start) if i > start
        if cp <= 65535
          out << "\\u" + rb_hex_byte(cp >> 8) + rb_hex_byte(cp & 255)
        else
          out << "\\u{" + cp.to_s(16).upcase + "}"
        i += n
        start = i
        next
      if n == 2 && b == 194 && s.byte_at(i + 1) < 160
        b = s.byte_at(i + 1)
        width = 2
      elsif n > 0
        i += n
        next
    out << s.slice(start, i - start) if start < i
    out << "\\"
    case b
    when 7 then out << "a"
    when 8 then out << "b"
    when 9 then out << "t"
    when 10 then out << "n"
    when 11 then out << "v"
    when 12 then out << "f"
    when 13 then out << "r"
    when 27 then out << "e"
    when 34, 35, 92 then out << b.chr
    else
      out << (!dump && enc == RB_ENC_UTF8 && (width == 2 || b < 128) ? "u00" : "x")
      out << rb_hex_byte(b)
    i += width
    start = i
  out << s.slice(start, i - start) if start < i
  out << '"'
  out.to_s

# ---- Mutable Ruby String with Encoding & Frozen State ----

-> rb_has_ivars?(value)
  value.is_a?(RbObject) || value.is_a?(RbModule) || value.is_a?(RbHash) || value.is_a?(RbString)

+ RbString
  ro :klass
  rw :encoding, :frozen, :packed_refs, :chilled, :warning_source, :created_at, :native_storage

  -> new(s, enc = RB_ENC_UTF8, frozen = false, @klass = nil)
    @native_storage = nil
    @chilled = nil
    @warning_source = nil
    @created_at = nil
    @data = s.to_s
    @pending = nil
    @encoding = enc
    @frozen = frozen

  -> ivars
    @ivars = {} if @ivars == nil
    @ivars

  # Repeated appends share a growable buffer until a consumer asks for
  # bytes. Detach it on read so snapshots (including dup and hash keys)
  # cannot change when the receiver is appended to again.
  -> data
    if @pending != nil
      @data = @pending.to_s
      @pending = nil
    @data

  -> data=(bytes)
    @pending = nil
    @data = bytes

  # A byte count doesn't expose a snapshot. Keep the append buffer
  # attached so querying it between writes cannot force quadratic copies.
  -> byte_size
    if @pending != nil
      buffer = @pending ## string_buffer
      return buffer.byte_size
    bytes = @data ## string
    bytes.size

  -> append_bytes(bytes)
    @pending_utf8_length = nil
    if @pending == nil
      @pending = StringBuffer()
      @pending << @data
      @data = nil
    @pending << bytes
    self

  # WIRE has already counted the complete UTF-8 characters. The count
  # belongs only to this pending buffer. Reading or replacing the bytes
  # detaches it, and a subsequent append invalidates the count.
  -> append_measured(bytes, length)
    append_bytes(bytes)
    @pending_utf8_length = length if @encoding == RB_ENC_UTF8
    self

  -> single_byte?
    @encoding == RB_ENC_BINARY || (@encoding.ascii_compatible?() && data().ascii?())

  # Broken input still occupies a character position for indexing.
  -> char_length
    if @pending != nil && @pending_utf8_length != nil && @encoding == RB_ENC_UTF8
      return @pending_utf8_length
    bytes = data() ## string
    return bytes.size if single_byte?()
    pos = 0
    count = 0
    while pos < bytes.size
      pos += rb_char_width(bytes, pos, @encoding)
      count += 1
    count

  -> byte_offset(count, pos = 0)
    return pos + count if single_byte?()
    bytes = data()
    while count > 0 && pos < bytes.size
      pos += rb_char_width(bytes, pos, @encoding)
      count -= 1
    pos

  -> unchill
    if @chilled != nil
      vm = @chilled
      @chilled = nil
      vm.string_warning(@warning_source, @created_at)

  -> check_mut!
    if @native_storage != nil && @native_storage.locked
      raise RbSignal.new(:raise, nil, 0, RbException.new("RuntimeError", "can't modify string; temporarily locked"))
    unchill() if @chilled != nil
    if @frozen
      msg = "can't modify frozen String: " + inspect()
      msg += ", created at " + @created_at if @created_at != nil
      raise RbSignal.new(:raise, nil, 0, RbException.new("FrozenError", msg))

  -> to_s
    data()

  -> inspect
    rb_inspect_string(data(), @encoding)

  -> dup
    copy = RbString.new(data(), @encoding, false, @klass)
    if @ivars != nil
      @ivars.each ->(k, v) copy.ivars[k] = v
    copy.packed_refs = @packed_refs
    copy

  -> unary_plus
    @frozen || @chilled != nil ? dup() : self

  -> freeze
    @chilled = nil
    @frozen = true
    self

  -> ==(other)
    return data() == other.data if other.is_a?(RbString)
    return data() == other if other.is_a?(String)
    false

# ---- Ruby Symbol ----

+ RbSym
  ro :name, :encoding

  -> new(@name, enc = RB_ENC_UTF8)
    @encoding = enc.ascii_compatible?() && @name.ascii?() ? RB_ENC_ASCII : enc

  -> to_s
    @name

  -> inspect
    ":" + (rb_symbol_literal?(@name) ? @name : rb_inspect_string(@name, @encoding))

  -> ==(other)
    return @name == other.name if other.is_a?(RbSym)
    false

# ---- Exact Ruby Rational & Complex ----

RB_EMPTY_KW = {}
RB_PRIVATE_DEFINITIONS = "initialize initialize_copy initialize_dup initialize_clone respond_to_missing?".split(" ")
RB_MODULE_UNARY = "instance_method public_instance_method include? const_missing".split(" ")
# Keep reflection and respond_to? on the same set of implemented entries.
-> rb_signature_table(groups)
  table = {}
  groups.each ->(group)
    group[1].split(" ").each ->(name) table[name] = group[0]
  table

RB_STRING_SIGNATURES = rb_signature_table([
  [-2, "unpack unpack1"],
  [-1, "\[] \[]= append_as_bytes byteindex byterindex byteslice bytesplice capitalize capitalize! center chomp chomp! " +
       "concat count delete delete! downcase downcase! each_line encode encode! end_with? gsub gsub! index lines " +
       "ljust lstrip lstrip! match match? prepend rindex rjust rstrip rstrip! scrub scrub! slice slice! split squeeze " +
       "squeeze! start_with? strip strip! sub sub! sum swapcase swapcase! to_i unicode_normalize unicode_normalize! " +
       "unicode_normalized? upcase upcase! upto"],
  [0, "+@ -@ ascii_only? b bytes bytesize chars chop chop! chr clear codepoints dedup dump dup each_byte each_char " +
      "each_codepoint each_grapheme_cluster empty? encoding freeze grapheme_clusters hash hex inspect intern length " +
      "next next! oct ord reverse reverse! size succ succ! to_c to_f to_r to_s to_str to_sym undump valid_encoding?"],
  [1, "% * + << <=> == === =~ casecmp casecmp? crypt delete_prefix delete_prefix! delete_suffix delete_suffix! " +
      "eql? force_encoding getbyte include? partition replace rpartition scan"],
  [2, "insert setbyte tr tr! tr_s tr_s!"]
])
RB_BASIC_PUBLIC = "__send__ __id__ == equal? ! != instance_eval instance_exec".split(" ")
RB_READ_ONLY_GLOBALS = ["$!", "$?", "$$", "$:", "$LOAD_PATH", "$\"", "$LOADED_FEATURES", "$<", "$FILENAME", "$*", "$-a", "$-l", "$-p"]
RB_KERNEL_PRIVATE = ("raise fail abort exit exit! at_exit require require_relative load autoload autoload? sleep " +
                     "caller caller_locations Integer Float Complex Rational Array Hash String sprintf format printf " +
                     "open rand srand system exec spawn fork trap ` gets readline readlines p print putc puts warn " +
                     "binding block_given? __callee__ __dir__ __method__ catch throw eval lambda proc loop local_variables " +
                     "global_variables select test syscall set_trace_func trace_var untrace_var initialize_copy initialize_clone initialize_dup respond_to_missing?").split(" ")
RB_KERNEL_PUBLIC = ("class clone define_singleton_method dup enum_for eql? extend freeze frozen? hash inspect " +
                    "instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables " +
                    "is_a? itself kind_of? method methods nil? object_id private_methods protected_methods public_method " +
                    "public_methods public_send remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods " +
                    "tap then to_enum to_s yield_self !~ <=> ===").split(" ")
RB_PROCESS_CONTROL = "uid= euid= gid= egid= groups= maxgroups maxgroups= initgroups getpriority setpriority getsid setsid setpgid setpgrp setrlimit".split(" ")
RB_PROCESS_METHODS = RB_PROCESS_CONTROL + "pid ppid warmup daemon setproctitle argv0 getpgid getpgrp spawn clock_gettime clock_getres getrlimit times detach kill fork _fork exit exit! wait wait2 waitpid waitpid2 waitall last_status uid euid gid egid groups".split(" ")
RB_MODULE_VARIADIC = "attr attr_reader attr_writer attr_accessor remove_method undef_method include prepend".split(" ")
# WValue stores a signed 48-bit integer inline (core/runtime/wvalue.w, w_int).
RB_FIXNUM_MAX = (1 << 47) - 1
RB_FIXNUM_MIN = -(1 << 47)
# The most iterations a loop compiled by wire.w runs before it returns to the
# VM. It lives here because the runtime also reads it, with or without wire.w.
RB_WIRE_BUDGET = 16777216

# Array-only tables need the address, not the array tag. Boxing the full
# tagged WValue as an integer allocates a BigInt on every lookup.
-> rb_array_key(arr)
  bits = wvalue_bits(arr) ## i64
  bits & 0x0000_FFFF_FFFF_FFFF

-> rb_gcd(a, b)
  if !a.is_a?(Integer) || !b.is_a?(Integer)
    raise RbSignal.new(:raise, nil, 0, RbException.new("TypeError", "not an integer"))
  a = -a if a < 0
  b = -b if b < 0
  while b != 0
    t = a % b
    a = b
    b = t
  a

# Decode the exact binary fraction before using integer division or gcd.
-> rb_float_ratio(f)
  bits = raw_f64_to_bits(f)
  exp = (bits >> 52) & 2047
  if exp == 2047
    raise RbSignal.new(:raise, nil, 0, RbException.new("FloatDomainError", f.to_s))
  mant = bits & 0xfffffffffffff
  mant += 1 << 52 if exp != 0
  mant = -mant if f < ~0.0
  shift = (exp == 0 ? 1 : exp) - 1075
  shift < 0 ? [mant, 1 << -shift] : [mant << shift, 1]

+ RbRational
  ro :num, :den

  -> new(n, d = 1)
    if n.is_a?(Float) || d.is_a?(Float) || n.is_a?(RbRational) || d.is_a?(RbRational)
      left = n.is_a?(Float) ? rb_float_ratio(n) : (n.is_a?(RbRational) ? [n.num, n.den] : [n, 1])
      right = d.is_a?(Float) ? rb_float_ratio(d) : (d.is_a?(RbRational) ? [d.num, d.den] : [d, 1])
      n = left[0] * right[1]
      d = left[1] * right[0]
    raise RbSignal.new(:raise, nil, 0, RbException.new("ZeroDivisionError", "divided by 0")) if d == 0
    if d < 0
      n = -n
      d = -d
    g = rb_gcd(n, d)
    @num = n / g
    @den = d / g

  -> to_f
    rb_ratio_to_float(@num, @den)

  -> to_i
    @num / @den

  -> to_s
    @num.to_s + "/" + @den.to_s

  -> inspect
    "(" + @num.to_s + "/" + @den.to_s + ")"

  -> ==(o)
    return @num == o.num && @den == o.den if o.is_a?(RbRational)
    return @den == 1 && @num == o if o.is_a?(Integer)
    return to_f() == o if o.is_a?(Float)
    false

+ RbComplex
  ro :real, :imag

  -> new(@real, @imag = 0)

  -> negative_imag?
    if @imag.is_a?(Float)
      return @imag == @imag && (raw_f64_to_bits(@imag) >> 63) != 0
    return @imag.num < 0 if @imag.is_a?(RbRational)
    @imag.is_a?(Integer) && @imag < 0

  -> format(inspect)
    negative = negative_imag?()
    im = negative ? rb_num_sub(0, @imag) : @imag
    real_text = inspect ? rb_inspect(@real) : rb_to_s(@real)
    imag_text = inspect ? rb_inspect(im) : rb_to_s(im)
    rb_complex_text(real_text, imag_text, negative, inspect)

  -> to_s
    format(false)

  -> inspect
    format(true)

  -> ==(o)
    return @real == o.real && @imag == o.imag if o.is_a?(RbComplex)
    return @imag == 0 && @real == o if o.is_a?(Integer) || o.is_a?(Float) || o.is_a?(RbRational)
    false

# ---- Ruby Regexp & MatchData (backed directly by Tungsten core/regex — native (?<name>...), /x, lookbehind, atomic, possessive!) ----

# Ruby shorthand classes are ASCII even in a UTF-8 regexp. Tungsten's
# regex engine uses Unicode flags. Expand only the compiled pattern, leaving
# Regexp#source and escaped backslashes intact.
RB_POSIX_CLASSES = "alnum alpha ascii blank cntrl digit graph lower print punct space upper word xdigit".split(" ")

-> rb_regex_classes(pattern)
  return pattern if pattern.index("\\") == nil && pattern.index('[:') == nil
  out = StringBuffer()
  i = 0
  inside = false
  while i < pattern.size
    b = pattern.byte_at(i)
    if b == 92 && i + 1 < pattern.size
      code = pattern.byte_at(i + 1)
      if inside && code == 98
        # \b in a class is a backspace, never a word boundary.
        out << "\\x08"
        i += 2
        next
      if inside && code >= 48 && code <= 55
        octal = code - 48
        stop = i + 2
        while stop < pattern.size && stop < i + 4
          digit = pattern.byte_at(stop)
          break if digit < 48 || digit > 55
          octal = octal * 8 + digit - 48
          stop += 1
        raise "invalid escape code" if octal > 255
        out << "\\x" + (octal < 16 ? "0" : "") + octal.to_s(16)
        i = stop
        next
      chars = nil
      case code
      when 115 then chars = "\\x09-\\x0D\\x20"
      when 83 then chars = "\\x00-\\x08\\x0E-\\x1F\\x21-\\u{10FFFF}"
      when 104 then chars = "0-9A-Fa-f"
      when 100 then chars = "0-9"
      when 68 then chars = "\\x00-\\x2F\\x3A-\\u{10FFFF}"
      when 119 then chars = "0-9A-Z_a-z"
      when 87 then chars = "\\x00-\\x2F\\x3A-\\x40\\x5B-\\x5E\\x60\\x7B-\\u{10FFFF}"
      if chars == nil
        out << pattern.slice(i, 2)
      elsif inside
        out << chars
      else
        out << '[' + chars + ']'
      i += 2
      next
    # Translate only nested POSIX atoms. A bare [:name:] is a set of
    # literal characters, and an escaped bracket was handled above.
    if inside && b == 91 && i + 2 < pattern.size && pattern.byte_at(i + 1) == 58
      last = pattern.index(':]', i + 2)
      if last != nil
        start = i + 2
        negated = pattern.byte_at(start) == 94
        start += 1 if negated
        name = pattern.slice(start, last - start)
        if RB_POSIX_CLASSES.include?(name)
          if last + 3 < pattern.size && pattern.byte_at(last + 2) == 45 && pattern.byte_at(last + 3) != 93
            raise "unmatched range specifier in char-class"
          if negated && i > 0 && pattern.byte_at(i - 1) == 91 && last + 2 < pattern.size && pattern.byte_at(last + 2) == 93
            out << "^"
            negated = false
          if name == "graph" && !negated
            out << "\\p{graph}\\p{Cf}\\p{Co}"
          elsif name == "word" && !negated
            out << "\\p{L}\\p{M}\\p{Nd}\\p{Nl}\\p{Pc}\\u{200C}-\\u{200D}"
          else
            out << (negated ? "\\P{" : "\\p{")
            out << name
            out << "}"
          i = last + 2
          next
    inside = true if b == 91
    inside = false if b == 93
    out << pattern.slice(i, 1)
    i += 1
  out.to_s

+ RbRegexp
  rw :klass, :fixed, :encoding, :timeout, :frozen
  ro :source, :flags, :compiled, :repeat_warning, :named_groups, :compile_err, :labels, :group_indices, :backrefs

  -> new(source, flags = "", enc = RB_ENC_UTF8, @frozen = false)
    @klass = nil
    @timeout = nil
    @source = nil
    @encoding = RB_ENC_BINARY
    @flags = ""
    @fixed = false
    @compile_err = nil
    @compiled = nil
    @repeat_warning = false
    compile(source, flags, enc) if source != nil

  # Ruby permits names such as IP-literal in capture groups. Use the
  # same identifier for their definitions, subexpression calls and
  # backreferences, and retain the Ruby names for MatchData.
  -> host_group_name(name)
    return name if name.size == 0
    # The host imposes a byte limit on capture identifiers. Intern Ruby
    # names per pattern, including references preceding a definition.
    @host_names[name] = "ruby" + @host_names.size.to_s if !@host_names.has_key?(name)
    @host_names[name]

  # Numeric references and names use the same delimiters. Only calls
  # allow + and - in an identifier. For a backreference they introduce
  # the recursion level of the referenced capture.
  -> edit_reference(edits, start, call)
    opener = @source.byte_at(start)
    return start if opener != 60 && opener != 39
    finish = @source.index(opener == 60 ? ">" : "'", start + 1)
    return start if finish == nil || finish <= start + 1
    first = @source.byte_at(start + 1)
    if (first >= 48 && first <= 57) || first == 45 || first == 43
      @numbered_ref = true
    else
      name = @source.slice(start + 1, finish - start - 1)
      if !call && (name.include?("+") || name.include?("-"))
        if name.ends_with?("-0") || name.ends_with?("+0")
          name = name.slice(0, name.size - 2)
          edits.push([start + 1, finish, host_group_name(name) + "-0"])
        else
          @compile_err = "invalid group name reference: " + name
      else
        edits.push([start + 1, finish, host_group_name(name)])
    finish + 1

  -> compile(@source, @flags, enc)
    @numbered_ref = false
    info = RbRegexpSource.new(@source, @flags, enc)
    @encoding = info.encoding
    @backrefs = info.backrefs
    @fixed = !enc.ascii_compatible?()
    @named_groups = {}
    @group_indices = {}
    @host_names = {}
    @labels = {}
    compiled_source = @source
    edits = []
    if info.error != nil
      @compile_err = info.error + ": " + inspect()
      return nil
    # Extract named group names in order for Ruby's `/lit/ =~ str` local variable binding
    i = 0
    n = @source.size
    grp = 0
    in_cc = false
    while i < n
      if info.comments.has_key?(i)
        i = info.comments[i]
        next
      b = @source.byte_at(i)
      if b == 92 && i + 1 < n
        ref = @source.byte_at(i + 1)
        if !in_cc && (ref == 103 || ref == 107) && i + 3 < n
          finish = edit_reference(edits, i + 2, ref == 103)
          if finish > i + 2
            i = finish
            next
        if !in_cc && ref >= 49 && ref <= 57
          @numbered_ref = true
        i += 2
      elsif b == 91 && !in_cc
        in_cc = true
        i += 1
      elsif b == 93 && in_cc
        in_cc = false
        i += 1
      elsif !in_cc && b == 40
        if i + 3 < n && @source.slice(i, 3) == "(?("
          i += 3
          finish = edit_reference(edits, i, false)
          @numbered_ref = true if finish == i
          i = finish
          next
        if i + 2 < n && @source.byte_at(i + 1) == 63 && @source.byte_at(i + 2) == 60
          b3 = i + 3 < n ? @source.byte_at(i + 3) : 0
          if b3 != 61 && b3 != 33
            gt = @source.index(">", i + 3)
            if gt != nil
              grp += 1
              name = @source.slice(i + 3, gt - i - 3)
              @labels[grp] = name
              if @named_groups.has_key?(name)
                edits.push([i, gt + 1, "("])
              else
                edits.push([i + 3, gt, host_group_name(name)])
              @group_indices[name] = [] if !@group_indices.has_key?(name)
              @group_indices[name].push(grp)
              @named_groups[name] = grp
              i = gt + 1
              next
        if !(i + 1 < n && @source.byte_at(i + 1) == 63)
          edits.push([i, i + 1, "(?:"])
        i += 1
      else
        i += 1
    if grp > 0 && @numbered_ref
      @compile_err = "numbered backref/call is not allowed. (use name)"
    return nil if @compile_err != nil
    opts = ""
    opts = opts + "i" if @flags.index("i") != nil
    opts = opts + "m" if @flags.index("m") != nil
    opts = opts + "x" if @flags.index("x") != nil
    if grp > 0 && edits.size > 0
      # With named groups Ruby treats bare parentheses as non-capturing.
      compiled_source = ""
      copied = 0
      edits.each ->(edit)
        compiled_source += @source.slice(copied, edit[0] - copied) + edit[2]
        copied = edit[1]
      compiled_source += @source.slice(copied, n - copied)
    begin
      compiled_source = binary_codepoints(compiled_source) if @encoding == RB_ENC_BINARY
      compiled_source = RbCharacterSets.new(compiled_source).translate() if info.extended_classes
      @compiled = Regex.new(rb_regex_classes(compiled_source), opts, :ruby)
      @repeat_warning = @compiled.nested_repeat
    rescue e
      @compiled = nil
      @compile_err = e.to_s

  -> capture_index(name, md)
    indices = @group_indices[name]
    return nil if indices == nil
    j = indices.size - 1
    while j > 0
      return indices[j] if md.begin_offset(indices[j]) != nil
      j -= 1
    indices[0]

  -> binary_codepoints(s)
    return s if s.ascii?()
    bytes = StringBuffer()
    i = 0
    while i < s.size
      bytes << rb_encoded_scalar(s.byte_at(i), RB_ENC_UTF8)
      i += 1
    bytes.to_s

  -> match_str(s, pos = 0, encoding = RB_ENC_UTF8, default_timeout = nil, anchor = nil)
    return nil if @compiled == nil
    if !s.ascii?() && !rb_valid_bytes?(s, encoding)
      raise RbSignal.new(:raise, nil, 0, RbException.new("ArgumentError", "invalid byte sequence in " + encoding.name))
    if encoding != @encoding && (!encoding.ascii_compatible?() || !@encoding.ascii_compatible?() || ((option_bits() & 16) != 0 && !s.ascii?()))
      message = "incompatible encoding regexp match (" + @encoding.name + " regexp with " + encoding.name + " string)"
      raise RbSignal.new(:raise, nil, 0, RbException.new("Encoding::CompatibilityError", message))
    if pos < 0
      pos += RbString.new(s, encoding).char_length()
      return nil if pos < 0
    return nil if pos > s.size
    # The regex VM indexes Unicode codepoints. Map a binary subject one
    # byte per codepoint and recover the exact bytes using its offsets.
    subject = s
    if encoding == RB_ENC_BINARY
      subject = binary_codepoints(s)
    elsif encoding != RB_ENC_UTF8 && !s.ascii?()
      # The matcher returns character offsets. Convert other encodings
      # to one scalar per character, then slice the original guest bytes.
      out = StringBuffer()
      i = 0
      while i < s.size
        pair = rb_read_scalar(s, i, encoding)
        return nil if pair[0] == nil || pair[1] <= 0
        out << rb_encoded_scalar(pair[0], RB_ENC_UTF8)
        i += pair[1]
      subject = out.to_s
    m = nil
    duration = @timeout == nil ? default_timeout : @timeout
    begin
      if duration == nil
        m = pos == 0 && anchor == nil ? @compiled.match_data(subject) : @compiled.match_data_from(subject, pos, anchor)
      else
        m = @compiled.match_data_until(subject, pos, clock() + duration, anchor)
    rescue e
      if e.to_s.include?("regexp match timeout")
        raise RbSignal.new(:raise, nil, 0, RbException.new("Regexp::TimeoutError", "regexp match timeout"))
      return nil
    return nil if m == nil
    if @source.starts_with?("^") && s.ends_with?("\n") && m.begin_offset(0) == RbString.new(s, encoding).char_length()
      return nil
    RbMatchData.new(self, s, m, encoding)

  -> option_bits
    options = 0
    options |= 1 if @flags.include?("i")
    options |= 2 if @flags.include?("x")
    options |= 4 if @flags.include?("m")
    options |= 16 if @fixed || @encoding != RB_ENC_ASCII
    options |= 32 if @flags.include?("n")
    options

  -> inspect
    return "#<Regexp:uninitialized>" if @source == nil
    "/" + rb_regexp_slashes(@source) + "/" + rb_regexp_flags(@flags, true) + (@flags.include?("n") ? "n" : "")

  -> to_s
    rb_regexp_string(@source, @flags)

+ RbMatchData
  ro :regexp, :string, :md

  -> new(@regexp, @string, @md, @encoding = RB_ENC_UTF8)
    @snapshot = nil

  -> copy
    RbMatchData.new(@regexp, @string, @md, @encoding)

  -> snapshot
    @snapshot = RbString.new(@string, @encoding, true) if @snapshot == nil
    @snapshot

  -> get_group(idx)
    if idx.is_a?(RbSym)
      gi = @regexp.capture_index(idx.name, @md)
      return nil if gi == nil
      idx = gi
    elsif idx.is_a?(RbString)
      gi = @regexp.capture_index(idx.data, @md)
      return nil if gi == nil
      idx = gi
    elsif idx.is_a?(String)
      gi = @regexp.capture_index(idx, @md)
      return nil if gi == nil
      idx = gi
    v = nil
    begin
      if @encoding != RB_ENC_UTF8
        first = @md.begin_offset(idx)
        return nil if first == nil
        start = byte_pos(first)
        v = @string.slice(start, byte_pos(@md.end_offset(idx)) - start)
      else
        v = @md[idx]
    rescue e
      return nil
    v == nil ? nil : RbString.new(v, @encoding)

  -> last_capture
    i = @md.size - 1
    while i > 0
      return get_group(i) if begin_pos(i) != nil
      i -= 1
    nil

  -> captures
    out = []
    i = 1
    while i < @md.size
      out.push(get_group(i))
      i += 1
    out

  -> begin_pos(i = 0)
    b = nil
    begin
      b = @md.begin_offset(i)
    rescue e
      return nil
    b

  -> end_pos(i = 0)
    e = nil
    begin
      e = @md.end_offset(i)
    rescue err
      return nil
    e

  -> byte_pos(index)
    return nil if index == nil
    RbString.new(@string, @encoding).byte_offset(index)

  -> pre_match
    b = byte_pos(begin_pos(0))
    RbString.new(b == nil ? "" : @string.slice(0, b), @encoding)

  -> post_match
    e = byte_pos(end_pos(0))
    RbString.new(e == nil || e >= @string.size ? "" : @string.slice(e, @string.size - e), @encoding)

  -> to_a
    out = [get_group(0)]
    captures().each ->(c) out.push(c)
    out

  -> to_s
    v = get_group(0)
    v == nil ? "" : v.data

  -> inspect
    text = "#<MatchData " + rb_inspect(get_group(0))
    i = 1
    while i < @md.size
      label = @regexp.labels[i]
      text += " " + (label == nil ? i.to_s : label) + ":" + rb_inspect(get_group(i))
      i += 1
    text + ">"

# ---- Ruby Hash (order-preserving, supporting arbitrary Ruby keys + default value/proc) ----

+ RbHash
  ro :entries, :identity, :klass, :ivars
  # WIRE indexes stable integer keys by position in @entries. Value
  # replacements preserve positions. Every structural edit drops the index.
  rw :wire_index
  rw :default_val, :default_proc, :keyword_args, :ruby2_kw, :frozen, :iterations

  -> new(@vm = nil, @klass = nil)
    @ivars = {}
    @frozen = false
    @iterations = 0
    @identity = false
    @entries = []
    @codes = []
    @buckets = {}
    @default_val = nil
    @default_proc = nil
    @keyword_args = false
    @ruby2_kw = false

  -> size
    @entries.size

  -> compare_by_identity
    return self if @identity
    @identity = true
    rehash()

  -> key_code(k)
    # Bucket IDs must be immediate Tungsten integers, including for BigInt hashes.
    key_hash(k) & 0x7FFFFFFF

  -> key_hash(k)
    if @identity && !k.is_a?(RbSym)
      return wvalue_bits(k) ## int
    return rb_integer_hash(k) if k.is_a?(Integer)
    rb_hash_code(k, nil, @vm)

  -> same_key?(k, stored)
    return wvalue_bits(k) == wvalue_bits(stored) if @identity && !k.is_a?(RbSym)
    return k == stored if k.is_a?(Integer) && stored.is_a?(Integer)
    if @vm != nil && (k.is_a?(RbObject) || k.is_a?(Array) || k.is_a?(RbHash))
      return true if wvalue_bits(k) == wvalue_bits(stored)
      m = @vm.lookup_method_on(k, "eql?")
      return rb_truthy?(@vm.invoke_rb_method(m, k, [stored], RB_EMPTY_KW, nil)) if m != nil
    rb_eql?(k, stored)

  # Keep entries in insertion order. Cache the hash of each key so a resize,
  # delete or dup cannot re-enter user code or silently rehash a mutated key.
  -> find_in(k, code)
    bucket = @buckets[code] ## array
    return -1 if bucket == nil
    i = 0 ## i64
    while i < bucket.size
      idx = bucket[i]
      pair = @entries[idx] ## array
      return idx if same_key?(k, pair[0])
      i += 1
    -1

  -> find_idx(k)
    find_in(k, key_code(k))

  -> get(k)
    idx = find_idx(k)
    idx >= 0 ? @entries[idx][1] : @default_val

  -> has_key?(k)
    find_idx(k) >= 0

  -> index_slot(code, idx)
    bucket = @buckets[code]
    if bucket == nil
      @buckets[code] = [idx]
    else
      bucket.push(idx)

  -> append_entry(k, v, code)
    @wire_index = nil
    index_slot(code, @entries.size)
    @entries.push([k, v])
    @codes.push(code)
    v

  -> insert_pairs(values, start, count)
    i = 0
    while i < count
      set(values[start + i], values[start + i + 1])
      i += 2

  -> set(k, v, copy_key = true)
    code = key_code(k)
    idx = find_in(k, code)
    if idx >= 0
      pair = @entries[idx] ## array
      pair[1] = v
    else
      if @iterations > 0
        @vm.raise_exc("RuntimeError", "can't add a new key into hash during iteration")
      k = k.dup().freeze() if copy_key && !@identity && k.is_a?(RbString) && !k.frozen
      append_entry(k, v, code)
    v

  -> clear
    @wire_index = nil
    @entries = []
    @codes = []
    @buckets = {}
    self

  -> rehash
    @vm.raise_exc("RuntimeError", "rehash during iteration") if @iterations > 0
    old = @entries
    clear()
    old.each ->(pair) set(pair[0], pair[1])
    self

  -> delete_idx(idx)
    @wire_index = nil
    v = @entries[idx][1]
    @entries.delete_at(idx)
    @codes.delete_at(idx)
    @buckets = {}
    i = 0
    while i < @codes.size
      index_slot(@codes[i], i)
      i += 1
    v

  -> delete(k)
    idx = find_idx(k)
    idx < 0 ? nil : delete_idx(idx)

  -> keys
    out = []
    @entries.each ->(p) out.push(p[0])
    out

  -> values
    out = []
    @entries.each ->(p) out.push(p[1])
    out

  -> replace(other)
    return self if wvalue_bits(self) == wvalue_bits(other)
    clear()
    @identity = other.identity
    @default_val = other.default_val
    @default_proc = other.default_proc
    other.copy_entries(self)
    self

  # A sweep must not dispatch arbitrary guest hash/eql? implementations.
  -> retain_live(seen, weak_values)
    old_entries = @entries
    old_codes = @codes
    clear()
    i = 0
    while i < old_entries.size
      pair = old_entries[i]
      if rb_immediate?(pair[0]) || seen.has_key?(wvalue_bits(pair[0]) ## int)
        if !weak_values || rb_immediate?(pair[1]) || seen.has_key?(wvalue_bits(pair[1]) ## int)
          append_entry(pair[0], pair[1], old_codes[i])
      i += 1

  -> copy_entries(target)
    i = 0
    while i < @entries.size
      target.append_entry(@entries[i][0], @entries[i][1], @codes[i])
      i += 1

  -> dup
    h = RbHash.new(@vm, @klass)
    @ivars.each ->(name, value) h.ivars[name] = value
    h.ruby2_kw = @ruby2_kw
    h.replace(self)

  -> subset?(other, proper)
    return false if size() > other.size || (proper && size() == other.size)
    i = 0
    while i < @entries.size
      pair = @entries[i]
      idx = other.find_idx(pair[0])
      return false if idx < 0 || !rb_value_equal?(pair[1], other.entries[idx][1], false, nil, @vm)
      i += 1
    true

  -> ==(o)
    o.is_a?(RbHash) && rb_eq?(self, o)

  -> pairs_equal?(o, strict, seen)
    return false if @entries.size != o.entries.size
    return false if @identity != o.identity && @entries.size > 0
    i = 0
    while i < @entries.size
      idx = o.find_idx(@entries[i][0])
      return false if idx < 0
      l = @entries[i][1]
      r = o.entries[idx][1]
      return false if !rb_value_equal?(l, r, strict, seen, @vm)
      i += 1
    true

# ---- Ruby Objects, Classes, Modules, Methods, Procs, Exceptions ----

+ RbMethod
  rw :attr_ivar
  rw :iterator_hits, :iterator_code
  ro :name, :params, :body, :def_env, :owner, :native_fn
  rw :yield_code, :checked_block, :callee, :activated, :origin, :bytecode, :bc_tried, :is_closure, :definition, :builtin_name, :undefined, :visibility, :source_node

  -> new(@name, @params, @body, @def_env, @owner = nil, @native_fn = nil, @is_closure = false)
    @callee = @name
    @iterator_hits = 0
    @checked_block = false
    @bytecode = nil
    @bc_tried = false
    @activated = @def_env == nil ? nil : @def_env.activated
    @origin = nil
    @definition = RbProcDefinition.new()
    @visibility = @name == "initialize" ? "private" : "public"
    @undefined = false
    @builtin_name = nil
    @attr_ivar = nil
    @source_node = nil

  # Changing visibility on an inherited method or alias does not modify
  # the original entry.
  -> visible_as(kind, owner = @owner)
    copy = RbMethod.new(@name, @params, @body, @def_env, owner, @native_fn, @is_closure)
    copy.callee = @callee
    copy.visibility = kind
    copy.activated = @activated
    copy.origin = @origin == nil ? self : @origin
    copy.definition = @definition
    copy.builtin_name = @builtin_name
    copy.attr_ivar = @attr_ivar
    copy.source_node = @source_node
    copy.undefined = @undefined
    copy

+ RbProc
  ro :params, :body, :env, :self_obj, :is_lambda, :native_fn, :def_frame_id
  rw :block_hits, :batch_missed, :break_id, :activated, :bytecode, :bc_tried, :symbol_name, :bound_method, :site
  rw :klass, :definition, :adapter, :frozen

  -> new(@params, @body, @env, @self_obj, @is_lambda = false, @native_fn = nil, @def_frame_id = 0)
    @bytecode = nil
    @bc_tried = false
    @block_hits = 0
    @activated = @env == nil ? nil : @env.activated
    @symbol_name = nil
    @bound_method = nil
    @break_id = 0
    @site = nil
    @adapter = nil
    @frozen = false
    @klass = nil
    @definition = RbProcDefinition.new()

+ RbModule
  rw :frozen, :name_string, :attached, :module_class, :refined_type, :refiner
  ro :refinements, :deprecated_constants
  rw :temporary, :display_name, :naming_parent, :naming_key
  ro :autoloads, :locations, :private_constants, :constant_encodings
  rw :name, :methods, :constants, :cvars, :ivars, :prepends, :includes, :singleton_cls

  -> new(@name)
    @methods = {}
    @frozen = false
    @attached = nil
    @module_class = nil
    @temporary = false
    @naming_parent = nil
    @naming_key = nil
    @display_name = nil
    @deprecated_constants = {}
    @refinements = []
    @refined_type = nil
    @refiner = nil
    @name_string = nil
    @autoloads = {}
    @locations = {}
    @constant_encodings = {}
    @private_constants = {}
    @constants = {}
    @cvars = {}
    @ivars = {}
    @prepends = []
    @includes = []
    @singleton_cls = nil

  # Membership needs neither an ordered ancestor list nor deduplication.
  # add_feature rejects cycles when changing the module graph.
  -> subclass_of?(other)
    return true if wvalue_bits(self) == wvalue_bits(other)
    i = 0
    while i < @prepends.size
      return true if @prepends[i].subclass_of?(other)
      i += 1
    i = 0
    while i < @includes.size
      return true if @includes[i].subclass_of?(other)
      i += 1
    false

  -> ancestors
    out = []
    @prepends.each ->(m) m.ancestors().each ->(a) out.push(a) if !out.include?(a)
    out.push(self)
    if @includes.size > 0
      # The same module can occur on both sides of a prepend boundary.
      seen = []
      @includes.each ->(m)
        m.ancestors().each ->(a)
          if !seen.include?(a)
            seen.push(a)
            out.push(a)
    out

  -> read_field(name)
    @ivars[name]

  -> refinement_for(target)
    i = 0
    while i < @refinements.size
      return @refinements[i] if @refinements[i].refined_type == target
      i += 1
    nil

  -> copy_into(other)
    other.module_class = @module_class
    other.prepends = @prepends.dup()
    other.includes = @includes.dup()
    @methods.each ->(key, m)
      other.methods[key] = m.owner == self ? m.visible_as(m.visibility, other) : m
    @constants.each ->(key, value) other.constants[key] = value
    @locations.each ->(key, value) other.locations[key] = value
    @constant_encodings.each ->(key, value) other.constant_encodings[key] = value
    @private_constants.each ->(key, value) other.private_constants[key] = value
    @deprecated_constants.each ->(key, value) other.deprecated_constants[key] = value
    @autoloads.each ->(key, value) other.autoloads[key] = value
    @ivars.each ->(key, value) other.ivars[key] = value
    @cvars.each ->(key, value) other.cvars[key] = value

  -> cvar_owner(name)
    chain = ancestors()
    i = 0
    while i < chain.size
      return chain[i] if chain[i].cvars.has_key?(name)
      i += 1
    nil

  # Zero-allocation method lookup across prepends -> self -> includes.
  -> lookup_method(nm)
    if @prepends.size > 0
      pi = 0
      while pi < @prepends.size
        m = @prepends[pi].lookup_method(nm)
        return m if m != nil
        pi += 1
    if @methods.size > 0
      m = @methods[nm]
      return m if m != nil
    if @includes.size > 0
      ii = 0
      while ii < @includes.size
        m = @includes[ii].lookup_method(nm)
        return m if m != nil
        ii += 1
    nil

  -> to_s
    @display_name == nil ? @name : @display_name

  -> inspect
    to_s()

+ RbClass < RbModule
  rw :superclass, :struct_members, :is_data_class, :keyword_init, :initialized
  rw :ordinary_allocator
  ro :subclasses

  -> new(name, parent = nil, singleton = false)
    super(name)
    @subclasses = []
    init_parent(parent, singleton)

  -> init_parent(@superclass, singleton = false)
    @initialized = true
    @ordinary_allocator = false
    @superclass.subclasses.push(self) if @superclass != nil && !singleton
    @struct_members = @superclass == nil ? nil : @superclass.struct_members
    @is_data_class = @superclass != nil && @superclass.is_data_class
    @keyword_init = @superclass == nil ? nil : @superclass.keyword_init

  -> subclass_of?(other)
    super(other) || (@superclass != nil && @superclass.subclass_of?(other))

  -> ancestors
    out = super()
    if @superclass != nil
      @superclass.ancestors().each ->(a) out.push(a)
    out

  # Zero-allocation MRO lookup across prepends -> self -> includes -> superclass chain.
  -> lookup_method(nm)
    cur = self
    while cur != nil
      if cur.prepends.size > 0
        pi = 0
        while pi < cur.prepends.size
          m = cur.prepends[pi].lookup_method(nm)
          return m if m != nil
          pi += 1
      if cur.methods.size > 0
        m = cur.methods[nm]
        return m if m != nil
      if cur.includes.size > 0
        ii = 0
        while ii < cur.includes.size
          m = cur.includes[ii].lookup_method(nm)
          return m if m != nil
          ii += 1
      cur = cur.is_a?(RbClass) ? cur.superclass : nil
    nil

+ RbObject
  rw :time_value, :members, :method_key, :random_state, :heap_epoch
  rw :klass, :singleton_cls, :frozen
  ro :inline_keys, :first_value, :second_value

  -> new(@klass)
    @singleton_cls = nil
    @frozen = false

  # A small assignment constructor can share its immutable field names
  # across instances. Keep values on the object until Ruby needs the
  # mutable table. Missing fields and fields containing nil are distinct.
  -> init_fields(keys, first, second)
    @inline_keys = keys
    @first_value = first
    @second_value = second
    self

  -> read_field(name)
    keys = @inline_keys ## array
    if keys != nil
      return @first_value if keys[0] == name
      return @second_value if keys.size == 2 && keys[1] == name
      return nil
    return nil if @ivars == nil
    fields = @ivars ## hash
    fields[name]

  -> ivars
    return @ivars if @ivars != nil
    fields = {}
    keys = @inline_keys ## array
    if keys != nil
      fields[keys[0]] = @first_value
      fields[keys[1]] = @second_value if keys.size == 2
    self.ivars = fields
    fields

  -> ivars=(fields)
    @inline_keys = nil
    @first_value = nil
    @second_value = nil
    @ivars = fields

  -> to_s
    "#<" + @klass.name + ":0x" + (wvalue_bits(self) & 0xffffffffffff).to_s(16) + ">"

  -> inspect
    inspect_d(0)

  -> inspect_d(depth, selection = nil)
    return "#<" + @klass.name + ":...>" if depth > 5
    return to_s() if ivars().size == 0
    ks = selection == nil ? @ivars.keys : selection
    parts = []
    i = 0
    while i < ks.size
      k = selection == nil ? ks[i] : rb_to_s(ks[i])
      if !k.starts_with?("__") && @ivars.has_key?(k)
        v = @ivars[k]
        vs = v == self ? "#<" + @klass.name + ":...>" : rb_inspect(v, depth + 1)
        parts.push(k + "=" + vs)
      i += 1
    return to_s() if parts.size == 0
    prefix = to_s()
    prefix.slice(0, prefix.size - 1) + " " + parts.join(", ") + ">"

+ RbBinding
  rw :env, :frozen
  ro :site

  -> new(frame, @site = nil)
    @env = frame.eval_scope()
    @frozen = false

  -> to_s
    "#<Binding>"

  -> inspect
    "#<Binding>"

# Backtrace metadata is fixed at capture and independent of any
# guest instance variables added to the location later.
+ RbTraceLocation < RbObject
  ro :metadata

  -> new(klass, @metadata)
    super(klass)

  -> copy_location
    RbTraceLocation.new(@klass, @metadata)

+ RbException < RbObject
  rw :exc_class, :message, :trace_data, :cause

  -> new(@exc_class, @message = "", klass = nil)
    super(klass)
    @trace_data = nil
    @cause = nil

  -> has_trace?
    @trace_data != nil && (!@trace_data.is_a?(RbTraceViews) || @trace_data.lines != nil)

  -> trace_views
    if @trace_data.is_a?(RbTraceSnapshot)
      @trace_data = RbTraceViews.new(@trace_data, @trace_data)
    @trace_data

  -> replace_lines(lines)
    if @trace_data.is_a?(RbTraceViews)
      @trace_data = @trace_data.with_lines(lines)
    elsif @trace_data != nil || lines != nil
      @trace_data = RbTraceViews.new(lines, @trace_data)
    lines

  -> backtrace
    @trace_data == nil ? nil : trace_views().strings()

  -> locations
    @trace_data == nil ? nil : trace_views().objects()

  -> to_s
    @message.size > 0 ? @message : @exc_class

  -> inspect
    "#<" + @exc_class + ": " + @message + ">"

+ RbEnumerator
  rw :cursor, :feed_set, :feed_value, :composition

  -> external?
    @composition == nil || @composition.kind == "produce"
  rw :sequence
  rw :lazy_op, :lazy_args, :lazy_fn
  rw :items, :idx, :recv_obj, :meth_name, :enum_args, :enum_kw, :gen_proc, :size_arg, :explicit, :frozen

  -> new(@items = nil, @recv_obj = nil, @meth_name = "each", @enum_args = nil, @gen_proc = nil)
    @idx = 0
    @enum_kw = nil
    @feed_set = false
    @frozen = false
    @explicit = false

# ---- Lexical Scope Environment ----

+ RbEnv
  rw :cvar_cref, :trace_body, :trace_proc, :trace_label, :eval_source, :real_path
  ro :slots, :registers, :register_base
  rw :break_id, :activated, :vars, :parent, :self_obj, :block, :frame_id, :cref, :def_target, :match_cell, :call_site, :visibility

  -> new(@parent = nil, @self_obj = nil, @block = nil, @frame_id = 0, @cref = nil, @def_target = nil, inherit = false)
    @break_id = 0
    @vars = {}
    @activated = @parent == nil ? nil : @parent.activated
    @cvar_cref = @parent != nil && @parent.cref == @cref ? @parent.cvar_cref : @cref
    @slots = nil
    @registers = nil
    @trace_body = nil
    @trace_proc = nil
    @trace_label = nil
    @eval_source = @parent != nil && @parent.eval_source
    @real_path = @parent == nil ? nil : @parent.real_path
    @call_site = nil
    @visibility = inherit ? @parent.visibility : ["public"]
    @match_cell = inherit ? @parent.match_cell : [nil]

  # eval shares existing slots but declares new variables in its own scope.
  -> eval_scope
    scope = RbEnv.new(self, @self_obj, @block, @frame_id, @cref, @def_target)
    scope.break_id = @break_id
    scope.match_cell = @match_cell
    # An eval scope contributes locals but no lexical block level.
    scope.trace_label = :eval
    scope.visibility = @visibility.dup()
    scope

  -> locals(for_parse = false)
    names = {}
    frame = self
    while frame != nil
      frame.vars.each ->(name, value)
        if !name.starts_with?("__") && (for_parse || (!rb_numbered_param?(name) && name != "*" && name != "**" && name != "&"))
          names[name] = true
      frame = frame.parent
    names

  -> has?(nm)
    return true if @vars.has_key?(nm)
    @parent != nil && @parent.has?(nm)

  # While main runs as bytecode, TOPLEVEL_BINDING still refers to its
  # live locals, even when it is inspected from a required file.
  # The name-to-offset map is immutable. Only the register base and
  # values belong to this invocation, including during recursive yields.
  -> bind_registers(code, registers, base)
    bc = code ## RbBytecode
    names = bc.local_names ## array
    if bc.local_slots == nil
      slots = {}
      i = 0
      while i < names.size
        slots[names[i]] = i
        i += 1
      bc.local_slots = slots
    @slots = bc.local_slots
    @registers = registers
    @register_base = base
    i = 0
    while i < names.size
      @vars[names[i]] = nil if !@vars.has_key?(names[i])
      i += 1

  -> release_registers(names)
    i = 0
    while i < names.size
      @vars[names[i]] = @registers[@register_base + i]
      i += 1
    @slots = nil
    @registers = nil

  -> get(nm)
    return @registers[@register_base + @slots[nm]] if @slots != nil && @slots.has_key?(nm)
    return @vars[nm] if @vars.has_key?(nm)
    return @parent.get(nm) if @parent != nil
    nil

  -> set(nm, val)
    # Assign to enclosing block variable if it already exists there
    e = self
    while e != nil
      if e.vars.has_key?(nm)
        e.registers[e.register_base + e.slots[nm]] = val if e.slots != nil && e.slots.has_key?(nm)
        e.vars[nm] = val
        return val
      e = e.parent
    @vars[nm] = val
    val

# ---- Comparison, Equality & Formatting Helpers ----

-> rb_identical?(left, right)
  if left.is_a?(Float)
    return right.is_a?(Float) && raw_f64_to_bits(left) == raw_f64_to_bits(right)
  return rb_eql?(left, right) if left.is_a?(RbSym) || left.is_a?(Integer)
  wvalue_bits(left) == wvalue_bits(right)

-> rb_truthy?(v)
  v != nil && v != false

# One key per host process. Keep it independent of the guest RNG and
# unchanged across fork so inherited hash tables remain searchable.
RB_HASH_KEY = Random.bytes(8)
RB_HASH_K0 = RB_HASH_KEY[0] | (RB_HASH_KEY[1] << 8) | (RB_HASH_KEY[2] << 16) | (RB_HASH_KEY[3] << 24)
RB_HASH_K1 = RB_HASH_KEY[4] | (RB_HASH_KEY[5] << 8) | (RB_HASH_KEY[6] << 16) | (RB_HASH_KEY[7] << 24)

# HalfSipHash-2-4 uses 32-bit lanes, including on the interpreted hosts.
# Process full little-endian words followed by a length-tagged final word.
-> rb_keyed_hash(s, k0, k1)
  v0 = k0
  v1 = k1
  v2 = k0 ^ 0x6c796765
  v3 = k1 ^ 0x74656462
  pos = 0
  size = s.size
  finalizing = false
  while true
    word = 0
    rounds = 2
    if finalizing
      v2 ^= 255
      rounds = 4
    else
      shift = 0
      while shift < 32 && pos < size
        word |= s.byte_at(pos) << shift
        pos += 1
        shift += 8
      if shift < 32
        word |= (size & 255) << 24
        finalizing = true
      v3 ^= word
    i = 0
    while i < rounds
      v0 = (v0 + v1) & 0xffffffff
      v1 = (((v1 << 5) & 0xffffffff) | (v1 >> 27)) ^ v0
      v0 = ((v0 << 16) & 0xffffffff) | (v0 >> 16)
      v2 = (v2 + v3) & 0xffffffff
      v3 = (((v3 << 8) & 0xffffffff) | (v3 >> 24)) ^ v2
      v0 = (v0 + v3) & 0xffffffff
      v3 = (((v3 << 7) & 0xffffffff) | (v3 >> 25)) ^ v0
      v2 = (v2 + v1) & 0xffffffff
      v1 = (((v1 << 13) & 0xffffffff) | (v1 >> 19)) ^ v2
      v2 = ((v2 << 16) & 0xffffffff) | (v2 >> 16)
      i += 1
    break if rounds == 4
    v0 ^= word
  v1 ^ v3

-> rb_str_hash(s)
  rb_keyed_hash(s, RB_HASH_K0, RB_HASH_K1)

# A 32-bit hash multiplied by this constant fits in a machine word.
# Truncate before boxing the result to avoid transient BigInts.
-> rb_mix_hash_word(h) (i64) i64
  ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff

# Mix all limbs, so keys differing only above the host's bucket mask
# do not collapse into one collision chain. Keep products below 2**60.
-> rb_integer_hash(value)
  n = value < 0 ? -value : value
  h = value < 0 ? (RB_HASH_K0 ^ 0xffffffff) : RB_HASH_K0
  while true
    h ^= n & 0xffffffff
    h = rb_mix_hash_word(h)
    break if n <= 0xffffffff
    n = n >> 32
  h = rb_mix_hash_word(h)
  h ^ (h >> 16) ^ RB_HASH_K1

# A recursive member contributes one fixed code to the outermost
# collection. This keeps a = [a], [a] and [[a]] in the same hash bucket.
# Only ancestors are active, so shared siblings still call #hash separately.
-> rb_hash_component(value, path, vm)
  code = rb_hash_code(value, path, vm)
  if path[0] && path.size == 2
    path[0] = false
    return 42
  code

-> rb_collection_hash(v, path, vm)
  path = [false] if path == nil
  i = 1
  while i < path.size
    if wvalue_bits(path[i]) == wvalue_bits(v)
      path[0] = true
      return 42
    i += 1
  path.push(v)
  i = 0
  if v.is_a?(Array)
    h = RB_HASH_K0 ^ 17
    while i < v.size && !path[0]
      h = ((h * 1000003) + rb_hash_component(v[i], path, vm)) & 0x7FFFFFFFFFFFFFFF
      i += 1
  else
    h = RB_HASH_K1 ^ 23
    while i < v.entries.size && !path[0]
      p = v.entries[i]
      key = rb_hash_component(p[0], path, vm)
      break if path[0]
      h = (h + ((key * 31) ^ rb_hash_component(p[1], path, vm))) & 0x7FFFFFFFFFFFFFFF
      i += 1
  path.pop()
  h

-> rb_hash_code(v, path = nil, vm = nil, dispatch = true)
  # An explicit call already resolved the receiver's method. Only dispatch
  # custom hash methods on keys or nested members from here.
  if dispatch && vm != nil && (v.is_a?(RbObject) || v.is_a?(Array) || v.is_a?(RbHash))
    m = vm.lookup_method_on(v, "hash")
    if m != nil
      code = vm.invoke_rb_method(m, v, [], RB_EMPTY_KW, nil)
      return vm.rb_to_int(code, vm.top_env)
    if v.is_a?(RbObject) && !v.klass.subclass_of?(vm.c_object)
      return vm.rb_to_int(vm.call_method(v, "hash", [], RB_EMPTY_KW, nil, vm.top_env), vm.top_env)
  if v.is_a?(RbProc)
    return rb_str_hash(v.symbol_name) if v.symbol_name != nil
    return rb_hash_code(v.bound_method, path, vm) if v.bound_method != nil
    return rb_integer_hash(wvalue_bits(v.definition) ## int)
  return rb_hash_code(v.time_value.seconds) if v.is_a?(RbObject) && v.time_value != nil
  return rb_hash_code(v.sequence.fields, path, vm) if v.is_a?(RbEnumerator) && v.sequence != nil
  return RB_HASH_K0 if v == nil
  return RB_HASH_K0 ^ 1 if v == true
  return RB_HASH_K0 ^ 2 if v == false
  return rb_integer_hash(v) if v.is_a?(Integer)
  return (v != v ? (RB_HASH_K1 ^ 9999991) : rb_str_hash(rb_float_text(v == ~0.0 ? ~0.0 : v))) if v.is_a?(Float)
  return rb_str_hash(v.data) if v.is_a?(RbString)
  return rb_str_hash(v.name) ^ 0x55555555 if v.is_a?(RbSym)
  if v.is_a?(RbRational)
    return rb_integer_hash(v.num) if v.den == 1
    return (rb_hash_code(v.num) * 31) ^ rb_hash_code(v.den)
  if v.is_a?(RbComplex)
    return rb_hash_code(v.real) if v.imag == 0
    return (rb_hash_code(v.real) * 37) ^ rb_hash_code(v.imag)
  return rb_hash_code(v.method_key, path) if v.is_a?(RbObject) && v.method_key != nil
  return rb_hash_code(v.members, path, vm) if v.is_a?(RbObject) && v.members != nil
  return rb_collection_hash(v, path, vm) if v.is_a?(Array) || v.is_a?(RbHash)
  if v.is_a?(RbRange)
    return ((rb_hash_code(v.lo, path, vm) * 31) ^ rb_hash_code(v.hi, path, vm) ^ (v.excl ? 1 : 0)) & 0x7FFFFFFFFFFFFFFF
  if v.is_a?(RbMatchData)
    return rb_hash_code(v.regexp) ^ rb_str_hash(v.string) ^ v.begin_pos(0)
  if v.is_a?(RbRegexp)
    return rb_str_hash(v.source) ^ (v.option_bits() & 31) ^ v.encoding.id
  wvalue_bits(v) ## int

-> rb_eql?(a, b)
  rb_value_equal?(a, b, true)

-> rb_eq?(a, b)
  rb_value_equal?(a, b, false)

# Track the active *pairs* of containers. A recursive edge may be equal even
# when it connects different objects. A depth cutoff would also equate unequal
# values nested inside sufficiently deep, acyclic containers.
-> rb_value_equal?(a, b, strict, seen = nil, vm = nil)
  if a.is_a?(RbProc)
    return false if !b.is_a?(RbProc)
    return a.symbol_name == b.symbol_name if a.symbol_name != nil
    return rb_eql?(a.bound_method, b.bound_method) if a.bound_method != nil
    return a.definition == b.definition
  if a.is_a?(RbEnumerator) && a.sequence != nil
    return b.is_a?(RbEnumerator) && b.sequence != nil && rb_value_equal?(a.sequence.fields, b.sequence.fields, strict)
  if a.is_a?(RbHash) || a.is_a?(Array)
    is_hash = a.is_a?(RbHash)
    if !is_hash && !strict && !b.is_a?(Array) && vm != nil
      if rb_truthy?(vm.call_method(b, "respond_to?", [RbSym.new("to_ary")], RB_EMPTY_KW, nil, vm.top_env))
        return rb_truthy?(vm.eval_binop("==", b, a, vm.top_env))
    return false if is_hash ? !b.is_a?(RbHash) : !b.is_a?(Array)
    return true if wvalue_bits(a) == wvalue_bits(b)
    return false if a.size != b.size
    seen = [] if seen == nil
    i = 0
    while i < seen.size
      return true if wvalue_bits(seen[i][0]) == wvalue_bits(a) && wvalue_bits(seen[i][1]) == wvalue_bits(b)
      i += 1
    seen.push([a, b])
    if is_hash
      same = a.pairs_equal?(b, strict, seen)
    else
      same = true
      i = 0
      while i < a.size
        if wvalue_bits(a[i]) != wvalue_bits(b[i]) && !rb_value_equal?(a[i], b[i], strict, seen, vm)
          same = false
          break
        i += 1
    seen.pop
    return same
  if a.is_a?(RbObject) && a.method_key != nil
    return b.is_a?(RbObject) && b.method_key != nil && rb_eql?(a.method_key, b.method_key)
  if a.is_a?(RbObject) && a.members != nil
    return false if !b.is_a?(RbObject) || b.members == nil
    return true if wvalue_bits(a) == wvalue_bits(b)
    return rb_value_equal?(a.members, b.members, strict, seen, vm)
  if a.is_a?(RbObject) && a.time_value != nil
    return b.is_a?(RbObject) && b.time_value != nil && a.time_value.compare(b.time_value) == 0
  if vm != nil && a.is_a?(RbObject)
    return true if wvalue_bits(a) == wvalue_bits(b)
    # Use scalar dispatch for Comparable#== and other built-in equality
    # implementations as well as methods defined in the guest.
    return rb_truthy?(vm.eval_binop("==", a, b, vm.top_env)) if !strict
    m = vm.lookup_method_on(a, "eql?")
    return rb_truthy?(vm.invoke_rb_method(m, a, [b], RB_EMPTY_KW, nil)) if m != nil
  if a.is_a?(Integer) || a.is_a?(Float) || a.is_a?(RbRational)
    if strict
      return false if a.is_a?(Integer) != b.is_a?(Integer) || a.is_a?(Float) != b.is_a?(Float)
      return false if a.is_a?(RbRational) != b.is_a?(RbRational)
    if b.is_a?(Integer) || b.is_a?(Float) || b.is_a?(RbRational)
      return rb_num_eq?(a, b)
    # Container comparisons must honor numeric equality supplied by
    # guest objects, just like the corresponding scalar comparison.
    if !strict && vm != nil && b.is_a?(RbObject)
      return rb_truthy?(vm.eval_binop("==", a, b, vm.top_env))
  if a.is_a?(RbComplex) || b.is_a?(RbComplex)
    return false if strict && a.is_a?(RbComplex) != b.is_a?(RbComplex)
    ca = a.is_a?(RbComplex) ? a : RbComplex.new(a, 0)
    cb = b.is_a?(RbComplex) ? b : RbComplex.new(b, 0)
    return rb_value_equal?(ca.real, cb.real, strict) && rb_value_equal?(ca.imag, cb.imag, strict)
  return a.data == b.data && rb_encoding_compatible(a, b) != nil if a.is_a?(RbString) && b.is_a?(RbString)
  return a.name == b.name && a.encoding == b.encoding if a.is_a?(RbSym) && b.is_a?(RbSym)
  if a.is_a?(RbMatchData)
    return b.is_a?(RbMatchData) && a.string == b.string && rb_eql?(a.regexp, b.regexp) && a.begin_pos(0) == b.begin_pos(0) && a.end_pos(0) == b.end_pos(0)
  return a.source == b.source && a.encoding == b.encoding && (a.option_bits() & 31) == (b.option_bits() & 31) if a.is_a?(RbRegexp) && b.is_a?(RbRegexp)
  a == b

-> rb_num_eq?(a, b)
  return a == b if a.is_a?(Integer) && b.is_a?(Integer)
  if a.is_a?(RbRational) && b.is_a?(RbRational)
    return a.num == b.num && a.den == b.den
  if a.is_a?(RbRational) && b.is_a?(Integer)
    return a.den == 1 && a.num == b
  if a.is_a?(Integer) && b.is_a?(RbRational)
    return b.den == 1 && b.num == a
  return rb_float_integer_cmp(a, b) == 0 if a.is_a?(Float) && b.is_a?(Integer)
  return rb_float_integer_cmp(b, a) == 0 if b.is_a?(Float) && a.is_a?(Integer)
  rb_to_f(a) == rb_to_f(b)

-> rb_to_f(v)
  return v if v.is_a?(Float)
  return v.to_f if v.is_a?(Integer) || v.is_a?(RbRational)
  ~0.0

-> rb_cmp(a, b, depth = 0)
  return 0 if depth > 16
  if a.is_a?(Integer) && b.is_a?(Integer)
    return a < b ? -1 : (a > b ? 1 : 0)
  if (a.is_a?(Integer) || a.is_a?(Float) || a.is_a?(RbRational)) &&
     (b.is_a?(Integer) || b.is_a?(Float) || b.is_a?(RbRational))
    return rb_float_integer_cmp(a, b) if a.is_a?(Float) && b.is_a?(Integer)
    if b.is_a?(Float) && a.is_a?(Integer)
      cmp = rb_float_integer_cmp(b, a)
      return cmp == nil ? nil : -cmp
    if !a.is_a?(Float) && !b.is_a?(Float)
      left = a.is_a?(RbRational) ? a : RbRational.new(a)
      right = b.is_a?(RbRational) ? b : RbRational.new(b)
      return rb_cmp(left.num * right.den, right.num * left.den)
    fa = rb_to_f(a)
    fb = rb_to_f(b)
    return nil if fa != fa || fb != fb
    return fa < fb ? -1 : (fa > fb ? 1 : 0)
  if a.is_a?(RbString) && b.is_a?(RbString)
    if a.data == b.data && rb_encoding_compatible(a, b) == nil
      return a.encoding.id < b.encoding.id ? -1 : 1
    return a.data < b.data ? -1 : (a.data > b.data ? 1 : 0)
  if a.is_a?(RbSym) && b.is_a?(RbSym)
    return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0)
  if a.is_a?(Array) && b.is_a?(Array)
    n = a.size < b.size ? a.size : b.size
    i = 0
    while i < n
      c = rb_cmp(a[i], b[i], depth + 1)
      return nil if c == nil
      return c if c != 0
      i += 1
    return a.size < b.size ? -1 : (a.size > b.size ? 1 : 0)
  nil

# Ruby floor division (rounds toward -infinity, NOT toward zero!)
-> rb_int_div(a, b)
  raise RbSignal.new(:raise, nil, 0, RbException.new("ZeroDivisionError", "divided by 0")) if b == 0
  q = a / b
  r = a % b
  if r != 0 && ((r < 0) != (b < 0))
    q = q - 1
  q

# Ruby modulo (result has same sign as divisor b!)
-> rb_int_mod(a, b)
  raise RbSignal.new(:raise, nil, 0, RbException.new("ZeroDivisionError", "divided by 0")) if b == 0
  r = a % b
  if r != 0 && ((r < 0) != (b < 0))
    r = r + b
  r

# Ruby integers promote even when both inputs fit a machine word.
# Make this explicit for the tree walker as well as compiled bytecode.
-> rb_int_add(a, b)
  (a ## int) + b

-> rb_int_sub(a, b)
  (a ## int) - b

-> rb_int_mul(a, b)
  (a ## int) * b

-> rb_num_add(a, b)
  return rb_int_add(a, b) if a.is_a?(Integer) && b.is_a?(Integer)
  if a.is_a?(RbComplex) || b.is_a?(RbComplex)
    ca = a.is_a?(RbComplex) ? a : RbComplex.new(a, 0)
    cb = b.is_a?(RbComplex) ? b : RbComplex.new(b, 0)
    return RbComplex.new(rb_num_add(ca.real, cb.real), rb_num_add(ca.imag, cb.imag))
  if a.is_a?(RbRational) || b.is_a?(RbRational)
    return rb_to_f(a) + rb_to_f(b) if a.is_a?(Float) || b.is_a?(Float)
    ra = a.is_a?(RbRational) ? a : RbRational.new(a, 1)
    rb = b.is_a?(RbRational) ? b : RbRational.new(b, 1)
    return RbRational.new(ra.num * rb.den + rb.num * ra.den, ra.den * rb.den)
  rb_to_f(a) + rb_to_f(b)

-> rb_num_sub(a, b)
  return rb_int_sub(a, b) if a.is_a?(Integer) && b.is_a?(Integer)
  if a.is_a?(RbComplex) || b.is_a?(RbComplex)
    ca = a.is_a?(RbComplex) ? a : RbComplex.new(a, 0)
    cb = b.is_a?(RbComplex) ? b : RbComplex.new(b, 0)
    return RbComplex.new(rb_num_sub(ca.real, cb.real), rb_num_sub(ca.imag, cb.imag))
  if a.is_a?(RbRational) || b.is_a?(RbRational)
    return rb_to_f(a) - rb_to_f(b) if a.is_a?(Float) || b.is_a?(Float)
    ra = a.is_a?(RbRational) ? a : RbRational.new(a, 1)
    rb = b.is_a?(RbRational) ? b : RbRational.new(b, 1)
    return RbRational.new(ra.num * rb.den - rb.num * ra.den, ra.den * rb.den)
  rb_to_f(a) - rb_to_f(b)

-> rb_num_mul(a, b)
  return rb_int_mul(a, b) if a.is_a?(Integer) && b.is_a?(Integer)
  if a.is_a?(RbComplex) || b.is_a?(RbComplex)
    ca = a.is_a?(RbComplex) ? a : RbComplex.new(a, 0)
    cb = b.is_a?(RbComplex) ? b : RbComplex.new(b, 0)
    # (a+bi)(c+di) = (ac - bd) + (ad + bc)i
    return RbComplex.new(rb_num_sub(rb_num_mul(ca.real, cb.real), rb_num_mul(ca.imag, cb.imag)),
                         rb_num_add(rb_num_mul(ca.real, cb.imag), rb_num_mul(ca.imag, cb.real)))
  if a.is_a?(RbRational) || b.is_a?(RbRational)
    return rb_to_f(a) * rb_to_f(b) if a.is_a?(Float) || b.is_a?(Float)
    ra = a.is_a?(RbRational) ? a : RbRational.new(a, 1)
    rb = b.is_a?(RbRational) ? b : RbRational.new(b, 1)
    return RbRational.new(ra.num * rb.num, ra.den * rb.den)
  rb_to_f(a) * rb_to_f(b)

-> rb_num_div(a, b)
  return rb_int_div(a, b) if a.is_a?(Integer) && b.is_a?(Integer)
  if a.is_a?(RbComplex) || b.is_a?(RbComplex)
    return rb_complex_div(a, b)
  if a.is_a?(RbRational) || b.is_a?(RbRational)
    return rb_to_f(a) / rb_to_f(b) if a.is_a?(Float) || b.is_a?(Float)
    ra = a.is_a?(RbRational) ? a : RbRational.new(a, 1)
    rb = b.is_a?(RbRational) ? b : RbRational.new(b, 1)
    return RbRational.new(ra.num * rb.den, ra.den * rb.num)
  rb_to_f(a) / rb_to_f(b)

-> rb_integer_power(a, b)
  return 1 if b == 0 || a == 1
  return (b & 1) == 0 ? 1 : -1 if a == -1
  return 0 if a == 0
  if b * ((a < 0 ? -a : a).bit_length - 1) > 0x7FFFFFFF
    raise RbSignal.new(:raise, nil, 0, RbException.new("ArgumentError", "exponent is too large"))
  a ** b

-> rb_num_pow(a, b)
  return rb_complex_power(a, b) if a.is_a?(RbComplex) || b.is_a?(RbComplex)
  if a.is_a?(Integer) && b.is_a?(Integer)
    return RbRational.new(1, rb_integer_power(a, -b)) if b < 0
    return rb_integer_power(a, b)
  if a.is_a?(RbRational) && a.num == 0 && b.is_a?(RbRational) && b.num < 0
    raise RbSignal.new(:raise, nil, 0, RbException.new("ZeroDivisionError", "divided by 0"))
  if b.is_a?(RbRational) && b.den == 1
    b = b.num
    a = RbRational.new(a, 1) if a.is_a?(Integer)
  if a.is_a?(RbRational) && b.is_a?(Integer)
    return RbRational.new(rb_integer_power(a.den, -b), rb_integer_power(a.num, -b)) if b < 0
    return RbRational.new(rb_integer_power(a.num, b), rb_integer_power(a.den, b))
  base = rb_to_f(a)
  exponent = rb_to_f(b)
  if base < ~0.0 && exponent != exponent.floor.to_f
    mag = Math.pow(-base, exponent)
    # Half-integer powers lie exactly on the imaginary axis.
    if (exponent * 2).floor.to_f == exponent * 2
      return RbComplex.new(~0.0, (exponent.floor & 1) == 0 ? mag : -mag)
    angle = exponent * ~3.141592653589793
    return RbComplex.new(mag * Math.cos(angle), mag * Math.sin(angle))
  Math.pow(base, exponent)

-> rb_negate(v)
  # Arithmetic subtraction from zero loses the sign of a zero operand.
  if v.is_a?(Float) && v == ~0.0
    return raw_bits_to_f64(raw_f64_to_bits(v) ^ (1 << 63))
  return -v

-> rb_to_s(v)
  return "" if v == nil
  return "true" if v == true
  return "false" if v == false
  return rb_float_text(v) if v.is_a?(Float)
  return v.data if v.is_a?(RbString)
  return v.name if v.is_a?(RbSym)
  return "main" if v.is_a?(RbObject) && v.ivars["__is_main__"] == true
  return rb_inspect(v) if v.is_a?(Array) || v.is_a?(RbHash)
  v.to_s

-> rb_inspect(v, depth = 0)
  if v.is_a?(RbObject) && v.members != nil
    return v.klass.name + '[...]' if depth > 6
    return v.klass.name + rb_inspect(v.members.keys(), depth + 1)
  return v.time_value.format(true) if v.is_a?(RbObject) && v.time_value != nil
  return v.sequence.description if v.is_a?(RbEnumerator) && v.sequence != nil
  return "nil" if v == nil
  return "true" if v == true
  return "false" if v == false
  return rb_float_text(v) if v.is_a?(Float)
  return "main" if v.is_a?(RbObject) && v.ivars["__is_main__"] == true
  return v.inspect_d(depth) if v.is_a?(RbObject) && !v.is_a?(RbException)
  return v.inspect if v.is_a?(RbString) || v.is_a?(RbSym) || v.is_a?(RbRational) || v.is_a?(RbComplex) || v.is_a?(RbRange) || v.is_a?(RbRegexp) || v.is_a?(RbMatchData) || v.is_a?(RbEncoding) || v.is_a?(RbModule) || v.is_a?(RbException) || v.is_a?(RbBinding)
  if v.is_a?(Array)
    return '[...]' if depth > 6
    parts = []
    i = 0
    while i < v.size
      parts.push(rb_inspect(v[i], depth + 1))
      i += 1
    return '[' + parts.join(", ") + ']'
  if v.is_a?(RbHash)
    return "{...}" if depth > 6
    parts = []
    i = 0
    while i < v.entries.size
      p = v.entries[i]
      if p[0].is_a?(RbSym)
        parts.push(p[0].name + ": " + rb_inspect(p[1], depth + 1))
      else
        parts.push(rb_inspect(p[0], depth + 1) + " => " + rb_inspect(p[1], depth + 1))
      i += 1
    return "{" + parts.join(", ") + "}"
  v.to_s

# Zero-copy conversion between Ruby runtime values and native Tungsten values
-> rb_to_tungsten(v)
  return nil if v == nil
  return v.data if v.is_a?(RbString)
  return v.name if v.is_a?(RbSym)
  if v.is_a?(Array)
    out = []
    v.each ->(x) out.push(rb_to_tungsten(x))
    return out
  if v.is_a?(RbHash)
    h = {}
    v.entries.each ->(p) h[rb_to_tungsten(p[0])] = rb_to_tungsten(p[1])
    return h
  v

-> rb_from_tungsten(v)
  return nil if v == nil
  return RbString.new(v) if v.is_a?(String)
  if v.is_a?(Array)
    out = []
    v.each ->(x) out.push(rb_from_tungsten(x))
    return out
  if v.is_a?(Hash)
    h = RbHash.new
    v.each ->(k, val) h.set(rb_from_tungsten(k), rb_from_tungsten(val))
    return h
  v

# ---- Ruby 3.4 / 4.0 Virtual Machine ----

RB_HOST_PLATFORM = [nil]

-> rb_host_platform
  if RB_HOST_PLATFORM[0] == nil
    host = Env.get("TUNGSTEN_RUBY_PLATFORM", "")
    if host == ""
      arch = capture("uname -m").strip
      os = capture("uname -s").strip.downcase
      host = arch + "-" + os
    RB_HOST_PLATFORM[0] = host
  RB_HOST_PLATFORM[0]


+ RbVM
  ro :processes, :loader, :signals, :tracepoints, :symbols, :records, :arrays, :space, :names
  rw :tracing
  rw :stream_output, :input_loop, :source_encoding, :freeze_literals
  ro :warnings
  rw :globals, :constants, :stdout, :out_buf, :next_frame_id, :tungsten_fns, :max_steps, :steps, :method_epoch, :reg_stack, :call_depth, :load_path, :loaded_features, :file_stack
  ro :c_basic_object, :c_object, :c_module, :c_class, :c_kernel, :c_comparable, :c_enumerable
  ro :c_true_class, :c_false_class, :c_nil_class
  ro :complex_methods
  ro :c_numeric, :c_integer, :c_float, :c_rational, :c_complex, :c_string, :c_symbol
  ro :regexps
  ro :c_array, :c_hash, :c_range, :c_regexp, :c_match_data, :c_proc, :c_exception
  ro :c_standard_error, :c_struct, :c_data, :c_encoding, :c_enumerator, :c_math, :c_json, :c_tungsten
  ro :directories
  ro :tasks, :files, :trace, :sync_objects, :clock, :c_file_stat, :encodings, :errors
  rw :last_exc
  ro :errno_classes
  ro :c_io, :c_file, :c_dir, :c_file_test, :c_time, :c_method, :c_unbound_method, :c_binding, :c_errno, :c_env_obj
  rw :scheduling
  ro :main_obj, :top_env, :stack_top, :at_exit_blocks, :finalizers
  rw :wire
  ro :wire_batch

  -> new
    @globals = {}
    @variable_traces = {}
    @tracing_globals = {}
    @constants = {}
    @stdout = []
    @stream_output = false
    @out_buf = StringBuffer()
    @next_frame_id = 1
    @tungsten_fns = {}
    @stack_top = 0
    @last_exc = nil
    @steps = 0
    @max_steps = 0
    @call_depth = 0
    @method_epoch = 1
    @array_dup_epoch = 0
    @integer_epoch = 0
    @wire = nil
    @wire_batch = nil
    @basic_integer_ops = false
    @reg_stack = Array.new(16384, nil)
    root = Env.get("TUNGSTEN_ROOT", "")
    stdlib = root == "" ? File.expand_path("stdlib", __DIR__) : File.expand_path("languages/ruby/stdlib", root)
    @load_path = [RbString.new(stdlib)]
    Env.get("TUNGSTEN_RUBY_STDLIB", "").split(":").each ->(dir)
      @load_path.push(RbString.new(dir)) if dir.size > 0
    @loaded_features = []
    ["enumerator.so", "thread.rb", "fiber.so", "rational.so", "complex.so", "pathname.so", "ruby2_keywords.rb", "set.rb"].each ->(feature)
      @loaded_features.push(RbString.new(feature))
    @file_stack = ["(eval)"]
    @main_filename = nil
    @main_path = nil
    @catch_tags = []
    @active_frames = {}
    @global_aliases = {"$-I" => "$:", "$PROGRAM_NAME" => "$0", "$>" => "$stdout", "$-d" => "$DEBUG", "$-v" => "$VERBOSE", "$-w" => "$VERBOSE", "$-0" => "$/", "$-F" => "$;"}
    @input_loop = false
    @kernel_private = RB_KERNEL_PRIVATE + ["pp"]
    @source_encoding = nil
    @freeze_literals = :chilled
    @globals["$-a"] = false
    @globals["$-l"] = false
    @globals["$-p"] = false
    @at_exit_blocks = []
    @zstreams = nil
    @end_hooks = {}
    @flipflops = {}
    @singleton_map = {}
    @frozen_arrays = {}
    @extra_ivars = {}
    @array_classes = {}
    @inspecting = {}
    @true_s = RbString.new("true", RB_ENC_ASCII, true)
    @false_s = RbString.new("false", RB_ENC_ASCII, true)
    @nil_s = RbString.new("", RB_ENC_ASCII, true)
    @is_main_eval = false
    init_core_classes()
    @processes = RbProcesses.new(self, @files, @c_process_status)
    @signals = RbSignals.new(self)
    @names = RbConstants.new(self, @c_object)
    @records = RbRecords.new(self, @names)
    @directories = RbDirectories.new(self, @files, @c_dir)
    @finalizers = RbFinalizers.new(self)
    @space = RbObjectSpace.new(self, @c_gc, @c_object_space)
    @coverage = RbCoverage.new(self)
    @callables = RbCallables.new(self)
    @tracing = false
    @tracepoints = RbTracePoints.new(self, @symbols)
    @marshal = RbMarshalNative.new(self)
    @clock.install(@marshal)
    @trace = RbBacktrace.new(self, @c_thread)
    @errors = RbErrors.new(self, @trace)
    @scheduling = false
    @tasks = RbTasks.new(self, @c_thread, @c_fiber)
    @sync_objects = RbSync.new(self, @tasks, @c_thread, @c_mutex)
    @c_process.constants["WNOHANG"] = 1
    @c_process.constants["WUNTRACED"] = 2
    @c_process.constants["PRIO_PROCESS"] = 0
    @c_process.constants["PRIO_PGRP"] = 1
    @c_process.constants["PRIO_USER"] = 2
    @process_stats = RbProcessStats.new(self, @c_process)
    @process_stats.install_identity(@files)
    fields = [RbSym.new("utime"), RbSym.new("stime"), RbSym.new("cutime"), RbSym.new("cstime")]
    tms = @records.define_class(@c_struct, fields, RB_EMPTY_KW, nil, nil)
    tms.name = "Process::Tms"
    @c_process.constants["Tms"] = tms
    @main_obj = RbObject.new(@c_object)
    @main_obj.ivars["__is_main__"] = true
    @top_env = RbEnv.new(nil, @main_obj, nil, 0, [@c_object])
    @top_env.visibility[0] = "private"
    @top_env.trace_label = "<main>"
    @toplevel_binding = RbBinding.new(@top_env)
    @c_object.constants["TOPLEVEL_BINDING"] = @toplevel_binding
    @constants["TOPLEVEL_BINDING"] = @toplevel_binding
    path_sc = singleton_class_of(@load_path)
    resolve = ->(obj, args, kw, blk) @loader.resolve_feature_path(args, @top_env)
    path_sc.methods["resolve_feature_path"] = RbMethod.new("resolve_feature_path", [[:req, "feature"]], nil, nil, path_sc, resolve)
    @globals["$:"] = @load_path
    @globals["$LOAD_PATH"] = @load_path
    @globals["$\""] = @loaded_features
    @globals["$LOADED_FEATURES"] = @loaded_features
    @globals["$0"] = RbString.new("tungsten-ruby")
    @globals["$PROGRAM_NAME"] = @globals["$0"]
    @globals["$VERBOSE"] = false
    @globals["$DEBUG"] = false
    @globals["$/"] = RbString.new("\n")
    @globals["$\\"] = nil
    @globals["$,"] = nil
    @globals["$;"] = nil
    @globals["$$"] = nil
    @globals["$stdout"] = RbObject.new(@c_io)
    @globals["$stderr"] = RbObject.new(@c_io)
    @globals["$stdin"] = RbObject.new(@c_io)
    # IO owns write. Let its builtin participate in method lookup before
    # Object, where a top-level Ruby definition of write would otherwise win.
    @c_io.methods["write"] = alias_target(@c_io, "write", @top_env)
    @globals["$stderr"].ivars["@sync"] = true
    @globals["$stdin"].ivars["__fileno__"] = 0
    @globals["$stdout"].ivars["__fileno__"] = 1
    @globals["$stderr"].ivars["__fileno__"] = 2
    @c_object.constants["STDOUT"] = @globals["$stdout"]
    @c_object.constants["STDERR"] = @globals["$stderr"]
    @c_object.constants["STDIN"] = @globals["$stdin"]
    @constants["STDOUT"] = @globals["$stdout"]
    @constants["STDERR"] = @globals["$stderr"]
    @constants["STDIN"] = @globals["$stdin"]
    @c_object.constants["ARGV"] = []
    @constants["ARGV"] = @c_object.constants["ARGV"]
    @globals["$*"] = @constants["ARGV"]
    @warning_handler = RbWarnings.new(self, @c_warning, @trace, @files)
    sc = singleton_class_of(@main_obj)
    main_name = ->(recv, args, kw, blk) RbString.new("main")
    sc.methods["to_s"] = RbMethod.new("to_s", [], nil, nil, sc, main_name)
    @c_object.autoloads["Pathname"] = File.expand_path("pathname.rb", stdlib)
    @c_object.autoloads["ARGF"] = File.expand_path("argf.rb", stdlib)
    @c_object.autoloads["Marshal"] = File.expand_path("marshal.rb", stdlib)
    @globals["$."] = 0
    @c_env_obj = RbObject.new(@c_object)
    @c_env_obj.ivars["__is_env__"] = true
    @c_object.constants["ENV"] = @c_env_obj
    @constants["ENV"] = @c_env_obj
    @environment = RbEnvironment.new(self, @c_env_obj, @encodings)
    # Install after bootstrap, which populates method tables directly.
    @lookup_cache = Array.new(256 * 4, nil)

  # Callbacks are methods so overrides, super and unbound calls all pass
  # through the same feature installation path.
  -> feature_method(name)
    fn = ->(mod, args, kw, blk)
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      add_feature(mod, name, args[0])
    method = RbMethod.new(name, [[:req, nil]], nil, nil, @c_module, fn)
    method.visibility = "private"
    @c_module.methods[name] = method
    mask_fn = ->(recv, args, kw, blk)
      invoke_missing(recv, name, args, kw, blk)
    mask = RbMethod.new(name, [], nil, nil, @c_class, mask_fn)
    mask.undefined = true
    @c_class.methods[name] = mask
    @c_refinement.methods[name] = mask

  -> register_mixins
    inc = ->(r, args, kw, blk) mixin(r, "include", args, nil)
    pre = ->(r, args, kw, blk) mixin(r, "prepend", args, nil)
    @c_module.methods["include"] = RbMethod.new("include", [[:splat, nil]], nil, nil, @c_module, inc)
    @c_module.methods["prepend"] = RbMethod.new("prepend", [[:splat, nil]], nil, nil, @c_module, pre)
    feature_method("append_features")
    feature_method("prepend_features")
    feature_method("extend_object")
    "included extended prepended".split(" ").each ->(key)
      empty = ->(r, args, kw, blk) nil
      entry = RbMethod.new(key, [[:req, nil]], nil, nil, @c_module, empty)
      entry.visibility = "private"
      @c_module.methods[key] = entry

  -> add_feature(mod, name, target)
    raise_exc("TypeError", "wrong argument type Class (expected Module)") if mod.is_a?(RbClass)
    extending = name == "extend_object"
    if extending
      if dispatch_builtin(target, "frozen?", [], RB_EMPTY_KW, nil, nil)[1]
        raise_exc("FrozenError", "can't modify frozen " + class_of(target).name)
      owner = singleton_class_of(target)
    else
      raise_exc("TypeError", "expected Class/Module") if !target.is_a?(RbModule)
      owner = target
    raise_exc("FrozenError", "can't modify frozen module") if owner.frozen
    pre = name == "prepend_features"
    if mod.subclass_of?(owner)
      raise_exc("ArgumentError", pre ? "cyclic prepend detected" : "cyclic include detected")
    chain = owner.ancestors()
    if pre
      i = 0
      while i < chain.size && chain[i] != owner
        return mod if chain[i] == mod
        i += 1
      owner.prepends.unshift(mod)
    elsif !chain.include?(mod)
      owner.includes.unshift(mod)
    @method_epoch += 1
    extending ? target : mod

  -> mixin(recv, kind, args, env)
    if kind != "extend" && recv.is_a?(RbModule) && recv.refined_type != nil
      raise_exc("TypeError", "Refinement#" + kind + " has been removed")
    raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    args.each ->(mod)
      if mod.is_a?(RbModule) && mod.refined_type != nil
        raise_exc("TypeError", "Cannot " + kind + " refinement")
      if !mod.is_a?(RbModule) || mod.is_a?(RbClass)
        raise_exc("TypeError", "wrong argument type " + class_of(mod).name + " (expected Module)")
    feature = kind == "extend" ? "extend_object" : (kind == "include" ? "append_features" : "prepend_features")
    callback = kind == "extend" ? "extended" : (kind == "include" ? "included" : "prepended")
    i = args.size
    while i > 0
      i -= 1
      call_method(args[i], feature, [recv], RB_EMPTY_KW, nil, env)
      call_method(args[i], callback, [recv], RB_EMPTY_KW, nil, env)
    recv

  # A singleton class body does not establish a lexical class variable
  # scope. Explicit Module#class_variable_* calls still target the receiver.
  -> cvar_scope(env, checking = false)
    i = env.cvar_cref == nil ? 0 : env.cvar_cref.size
    while i > 0
      i -= 1
      candidate = env.cvar_cref[i]
      break if i == 0 && candidate == @c_object
      return candidate if candidate.attached == nil
    return nil if checking
    raise_exc("RuntimeError", "class variable access from toplevel")

  -> class_var(mod, op, name, value = nil)
    if !name.starts_with?("@@") || !rb_symbol_literal?(name)
      @names.name_error(mod, name, "wrong class variable name " + name)
    if op == "remove_class_variable"
      raise_exc("FrozenError", "can't modify frozen module") if mod.frozen
      if !mod.cvars.has_key?(name)
        @names.name_error(mod, name, "class variable " + name + " not defined for " + mod.name)
      previous = mod.cvars[name]
      mod.cvars.delete(name)
      return previous
    owner = mod.cvar_owner(name)
    return owner != nil if op == "class_variable_defined?"
    if owner != nil
      mod.ancestors().each ->(other)
        if other != owner && other.cvars.has_key?(name)
          raise_exc("RuntimeError", "class variable " + name + " of " + owner.name + " is overtaken by " + other.name)
    if op == "class_variable_set"
      owner = mod if owner == nil
      raise_exc("FrozenError", "can't modify frozen module") if owner.frozen
      owner.cvars[name] = value
      return value
    if owner == nil
      @names.name_error(mod, name, "uninitialized class variable " + name + " in " + mod.name)
    owner.cvars[name]

  -> init_core_classes
    @c_basic_object = RbClass.new("BasicObject", nil)
    @c_basic_object.constants["BasicObject"] = @c_basic_object
    @basic_private = "method_missing singleton_method_added singleton_method_removed singleton_method_undefined".split(" ")
    @c_object = RbClass.new("Object", @c_basic_object)
    @c_kernel = RbModule.new("Kernel")
    @c_object.includes.push(@c_kernel)
    @c_module = RbClass.new("Module", @c_object)
    @c_class = RbClass.new("Class", @c_module)
    @c_refinement = RbClass.new("Refinement", @c_module)
    @refinements = RbRefinements.new(self, @c_refinement)
    register_mixins()
    @c_true_class = RbClass.new("TrueClass", @c_object)
    @c_false_class = RbClass.new("FalseClass", @c_object)
    @c_nil_class = RbClass.new("NilClass", @c_object)
    @c_comparable = RbModule.new("Comparable")
    @c_enumerable = RbModule.new("Enumerable")
    @c_numeric = RbClass.new("Numeric", @c_object)
    @c_numeric.includes.push(@c_comparable)
    @c_integer = RbClass.new("Integer", @c_numeric)
    @c_float = RbClass.new("Float", @c_numeric)
    @c_rational = RbClass.new("Rational", @c_numeric)
    @c_complex = RbClass.new("Complex", @c_numeric)
    @c_string = RbClass.new("String", @c_object)
    @c_string.includes.push(@c_comparable)
    @c_symbol = RbClass.new("Symbol", @c_object)
    @c_symbol.includes.push(@c_comparable)
    @symbols = RbSymbols.new()
    @frozen_strings = {}
    @string_comparisons = {}
    @text = RbText.new(self)
    @c_array = RbClass.new("Array", @c_object)
    @c_array.includes.push(@c_enumerable)
    @c_hash = RbClass.new("Hash", @c_object)
    @c_hash.includes.push(@c_enumerable)
    @c_range = RbClass.new("Range", @c_object)
    @c_range.includes.push(@c_enumerable)
    @ranges = RbRangeMethods.new(self)
    @arrays = RbArrayMethods.new(self)
    @matches = RbMatchMethods.new(self, @arrays, @symbols)
    @c_regexp = RbClass.new("Regexp", @c_object)
    @regexps = RbRegexpMethods.new(self, @text, @c_regexp)
    @c_regexp.constants["IGNORECASE"] = 1
    @c_regexp.constants["EXTENDED"] = 2
    @c_regexp.constants["MULTILINE"] = 4
    @c_regexp.constants["FIXEDENCODING"] = 16
    @c_regexp.constants["NOENCODING"] = 32
    @c_match_data = RbClass.new("MatchData", @c_object)
    @c_proc = RbClass.new("Proc", @c_object)
    @c_struct = RbClass.new("Struct", @c_object)
    @c_data = RbClass.new("Data", @c_object)
    @c_encoding = RbClass.new("Encoding", @c_object)
    @c_stringio = RbClass.new("StringIO", @c_object)
    @c_stringio.includes.push(@c_enumerable)
    @c_stringio.constants["VERSION"] = RbString.new("3.2.0", RB_ENC_ASCII, true)
    @encodings = RbEncodings.new(self, @c_encoding.constants)
    @c_converter = RbClass.new("Encoding::Converter", @c_object)
    @c_encoding.constants["Converter"] = @c_converter
    RB_CONVERTER_FLAGS.each ->(key, val) @c_converter.constants[key] = val
    @c_enumerator = RbClass.new("Enumerator", @c_object)
    @c_enumerator.includes.push(@c_enumerable)
    @c_chain = RbClass.new("Enumerator::Chain", @c_enumerator)
    @c_product = RbClass.new("Enumerator::Product", @c_enumerator)
    @c_generator = RbClass.new("Enumerator::Generator", @c_object)
    @c_generator.includes.push(@c_enumerable)
    @c_enumerator.constants["Chain"] = @c_chain
    @c_enumerator.constants["Product"] = @c_product
    @c_enumerator.constants["Generator"] = @c_generator
    @c_sequence = RbClass.new("Enumerator::ArithmeticSequence", @c_enumerator)
    @c_enumerator.constants["ArithmeticSequence"] = @c_sequence
    @c_yielder = RbClass.new("Enumerator::Yielder", @c_object)
    @c_enumerator.constants["Yielder"] = @c_yielder
    @c_lazy = RbClass.new("Enumerator::Lazy", @c_enumerator)
    @c_enumerator.constants["Lazy"] = @c_lazy
    @lazy = RbLazy.new(self, @c_yielder)
    @c_math = RbModule.new("Math")
    @math = RbMath.new(self, @c_math)
    @c_math.constants["PI"] = ~3.141592653589793
    @c_math.constants["E"] = ~2.718281828459045
    @c_json = RbModule.new("JSON")
    @c_tungsten = RbModule.new("Tungsten")
    @c_io = RbClass.new("IO", @c_object)
    @c_io.includes.push(@c_enumerable)
    @c_file = RbClass.new("File", @c_io)
    @files = RbFiles.new(self)
    @string_streams = RbStringStreams.new(self, @files)
    @c_file_stat = RbClass.new("File::Stat", @c_object)
    @c_file_stat.includes.push(@c_comparable)
    @c_file.constants["Stat"] = @c_file_stat
    @c_file_test = RbModule.new("FileTest")
    @c_file.includes.push(@c_file_test)
    @c_file.constants["SEPARATOR"] = RbString.new("/", RB_ENC_UTF8, true)
    @c_file.constants["Separator"] = @c_file.constants["SEPARATOR"]
    @c_file.constants["ALT_SEPARATOR"] = nil
    @c_file.constants["PATH_SEPARATOR"] = RbString.new(":", RB_ENC_UTF8, true)
    @c_io.constants["NULL"] = RbString.new("/dev/null", RB_ENC_UTF8, true)
    @c_file.constants["NULL"] = @c_io.constants["NULL"]
    @c_dir = RbClass.new("Dir", @c_object)
    @c_dir.includes.push(@c_enumerable)
    @c_time = RbClass.new("Time", @c_object)
    @c_time.includes.push(@c_comparable)
    @clock = RbClock.new(self)
    @numbers = RbNumberConversion.new(self)
    @rounding = RbRounding.new(self)
    @numeric_methods = RbNumericMethods.new(self)
    @complex_methods = RbComplexMethods.new(self)
    @c_method = RbClass.new("Method", @c_object)
    @c_unbound_method = RbClass.new("UnboundMethod", @c_object)
    @c_binding = RbClass.new("Binding", @c_object)
    @c_errno = RbModule.new("Errno")
    @c_thread = RbClass.new("Thread", @c_object)
    @c_thread.ivars["@report_on_exception"] = true
    @c_fiber = RbClass.new("Fiber", @c_object)
    @c_mutex = RbClass.new("Mutex", @c_object)
    @c_gc = RbModule.new("GC")
    @c_object_space = RbModule.new("ObjectSpace")
    @c_process = RbModule.new("Process")
    @c_process_status = RbClass.new("Process::Status", @c_object)
    @c_process.constants["Status"] = @c_process_status
    @c_rbconfig = RbModule.new("RbConfig")
    rbcfg = RbHash.new(self)
    exe = File.expand_path(Env.get("RUBY_EXE", "tungsten-ruby"))
    host = rb_host_platform()
    darwin = host.include?("darwin")
    @loader = RbLoader.new(self, @files, darwin ? ".bundle" : ".so")
    rbcfg.set(RbString.new("RUBY_INSTALL_NAME"), RbString.new(File.basename(exe)))
    rbcfg.set(RbString.new("bindir"), RbString.new(File.dirname(exe)))
    platform = host.split("-")
    rbcfg.set(RbString.new("host_cpu"), RbString.new(platform[0]))
    rbcfg.set(RbString.new("host_os"), RbString.new(host.slice(platform[0].size + 1, host.size - platform[0].size - 1)))
    prefix = File.dirname(File.dirname(exe))
    rbcfg.set(RbString.new("prefix"), RbString.new(prefix))
    rbcfg.set(RbString.new("rubylibdir"), RbString.new(@load_path[0].data))
    extdir = Env.get("TUNGSTEN_RUBY_EXTDIR", "")
    archdir = extdir == "" ? File.dirname(exe) : File.expand_path(extdir)
    @etc_library = extdir == "" ? nil : File.expand_path(darwin ? "etc.bundle" : "etc.so", archdir)
    rbcfg.set(RbString.new("archdir"), RbString.new(archdir))
    # The native CLI links its runtime directly. No shared libruby is built.
    rbcfg.set(RbString.new("ENABLE_SHARED"), RbString.new("no"))
    rbcfg.set(RbString.new("LIBRUBY"), RbString.new(File.basename(exe)))
    rbcfg.set(RbString.new("LIBRUBY_SO"), RbString.new(darwin ? "libtungsten-ruby.dylib" : "libtungsten-ruby.so"))
    rbcfg.set(RbString.new("libdirname"), RbString.new("libdir"))
    rbcfg.set(RbString.new("libdir"), RbString.new(File.dirname(exe)))
    rbcfg.set(RbString.new("AR"), RbString.new("ar"))
    rbcfg.set(RbString.new("STRIP"), RbString.new("strip"))
    unicode = Unicode.version()
    rbcfg.set(RbString.new("UNICODE_VERSION"), RbString.new(unicode))
    rbcfg.set(RbString.new("UNICODE_EMOJI_VERSION"), RbString.new(unicode.slice(0, unicode.rindex("."))))
    rbcfg.set(RbString.new("arch"), RbString.new(host))
    rbcfg.set(RbString.new("EXEEXT"), RbString.new(""))
    # The guest extensions are built into the VM. It has no dynamic
    # CRuby extension loader. Record the default search roots separately
    # from any entries the program later prepends.
    rbcfg.set(RbString.new("EXTSTATIC"), RbString.new("static"))
    rbcfg.set(RbString.new("sitelibdir"), RbString.new(@load_path[0].data))
    index = 0
    while index < @load_path.size
      @load_path[index].ivars["@gem_prelude_index"] = index
      index += 1
    rbcfg.set(RbString.new("DLEXT"), RbString.new(darwin ? "bundle" : "so"))
    rbcfg.set(RbString.new("SOEXT"), RbString.new(darwin ? "dylib" : "so"))
    @c_rbconfig.constants["CONFIG"] = rbcfg
    @c_rbconfig.constants["TOPDIR"] = RbString.new(prefix)
    @c_signal = RbModule.new("Signal")
    @c_warning = RbModule.new("Warning")
    @warnings = {"deprecated": false, "experimental": true, "performance": false, "strict_unused_block": false}
    @c_set = RbClass.new("Set", @c_object)
    @c_set.includes.push(@c_enumerable)
    @sets = RbSetMethods.new(self, @c_set)
    @c_random = RbClass.new("Random", @c_object)
    @randoms = RbRandomMethods.new(self, @c_random)

    @c_exception = RbClass.new("Exception", @c_object)
    @c_standard_error = RbClass.new("StandardError", @c_exception)

    [
      @c_basic_object, @c_object, @c_kernel, @c_module, @c_class, @c_refinement, @c_comparable, @c_enumerable,
      @c_true_class, @c_false_class, @c_nil_class,
      @c_numeric, @c_integer, @c_float, @c_rational, @c_complex, @c_string, @c_symbol,
      @c_array, @c_hash, @c_range, @c_regexp, @c_match_data, @c_proc, @c_struct, @c_data,
      @c_encoding, @c_enumerator, @c_math, @c_json, @c_tungsten,
      @c_io, @c_file, @c_file_test, @c_dir, @c_time, @c_method, @c_unbound_method, @c_binding, @c_errno,
      @c_thread, @c_fiber, @c_mutex, @c_gc, @c_object_space, @c_process, @c_signal, @c_warning, @c_set, @c_random,
      @c_exception, @c_standard_error
    ].each ->(c)
      @c_object.constants[c.name] = c
      @constants[c.name] = c

    # Full Ruby 4.0 Exception hierarchy!
    c_script_err = RbClass.new("ScriptError", @c_exception)
    c_load_err = RbClass.new("LoadError", c_script_err)
    c_syntax_err = RbClass.new("SyntaxError", c_script_err)
    c_not_impl = RbClass.new("NotImplementedError", c_script_err)
    c_sys_exit = RbClass.new("SystemExit", @c_exception)
    c_sys_stack = RbClass.new("SystemStackError", @c_exception)
    c_no_mem = RbClass.new("NoMemoryError", @c_exception)
    c_sig_exc = RbClass.new("SignalException", @c_exception)
    c_intr = RbClass.new("Interrupt", c_sig_exc)
    c_sec_err = RbClass.new("SecurityError", @c_exception)

    c_runtime_err = RbClass.new("RuntimeError", @c_standard_error)
    c_frozen_err = RbClass.new("FrozenError", c_runtime_err)
    c_type_err = RbClass.new("TypeError", @c_standard_error)
    c_arg_err = RbClass.new("ArgumentError", @c_standard_error)
    c_uncaught_throw = RbClass.new("UncaughtThrowError", c_arg_err)
    c_name_err = RbClass.new("NameError", @c_standard_error)
    c_no_meth = RbClass.new("NoMethodError", c_name_err)
    c_zero_div = RbClass.new("ZeroDivisionError", @c_standard_error)
    c_idx_err = RbClass.new("IndexError", @c_standard_error)
    c_key_err = RbClass.new("KeyError", c_idx_err)
    c_stop_iter = RbClass.new("StopIteration", c_idx_err)
    c_range_err = RbClass.new("RangeError", @c_standard_error)
    c_flt_dom = RbClass.new("FloatDomainError", c_range_err)
    c_io_err = RbClass.new("IOError", @c_standard_error)
    @buffers = RbIOBuffers.new(self, @c_io, c_runtime_err)
    @buffers.klass.constants["MaskError"] = RbClass.new("IO::Buffer::MaskError", c_arg_err)
    c_eof_err = RbClass.new("EOFError", c_io_err)
    @c_io.constants["TimeoutError"] = RbClass.new("IO::TimeoutError", c_io_err)
    c_syscall_err = RbClass.new("SystemCallError", @c_standard_error)
    c_rx_err = RbClass.new("RegexpError", @c_standard_error)
    @c_regexp.constants["TimeoutError"] = RbClass.new("Regexp::TimeoutError", c_rx_err)
    c_lj_err = RbClass.new("LocalJumpError", @c_standard_error)
    c_nomatch_err = RbClass.new("NoMatchingPatternError", @c_standard_error)
    c_nomatch_key_err = RbClass.new("NoMatchingPatternKeyError", c_nomatch_err)
    c_enc_err = RbClass.new("EncodingError", @c_standard_error)
    c_thr_err = RbClass.new("ThreadError", @c_standard_error)
    c_fib_err = RbClass.new("FiberError", @c_standard_error)
    c_math_dom = RbClass.new("Math::DomainError", @c_standard_error)
    @c_math.constants["DomainError"] = c_math_dom

    [
      c_script_err, c_load_err, c_syntax_err, c_not_impl, c_sys_exit, c_sys_stack,
      c_no_mem, c_sig_exc, c_intr, c_sec_err,
      c_runtime_err, c_frozen_err, c_type_err, c_arg_err, c_uncaught_throw,
      c_name_err, c_no_meth, c_zero_div, c_idx_err, c_key_err, c_stop_iter,
      c_range_err, c_flt_dom, c_io_err, c_eof_err, c_syscall_err,
      c_rx_err, c_lj_err, c_nomatch_err, c_nomatch_key_err, c_enc_err, c_thr_err, c_fib_err
    ].each ->(ec)
      @c_object.constants[ec.name] = ec
      @constants[ec.name] = ec

    @errno_classes = {}
    darwin = rb_native_posix?() ? rb_net_is_darwin(0) == 1 : rb_host_platform().include?("darwin")
    names = rb_errno_names(darwin)
    number = 0
    while number < names.size
      en = names[number]
      if en != "-"
        ec = RbClass.new("Errno::" + en, c_syscall_err)
        ec.constants["Errno"] = number
        @c_errno.constants[en] = ec
        @errno_classes[number] = ec
      number += 1
    @c_errno.constants["ENOTSUP"] = @c_errno.constants["EOPNOTSUPP"] if !darwin
    @c_errno.constants["EDEADLOCK"] = @c_errno.constants["EDEADLK"] if !darwin
    @c_errno.constants["EWOULDBLOCK"] = @c_errno.constants["EAGAIN"]
    ["WaitReadable", "WaitWritable"].each ->(role)
      mod = RbModule.new("IO::" + role)
      @c_io.constants[role] = mod
      ec = RbClass.new("IO::EAGAIN" + role, @c_errno.constants["EAGAIN"])
      ec.includes.push(mod)
      @c_io.constants["EAGAIN" + role] = ec
      @c_io.constants["EWOULDBLOCK" + role] = ec
      pending = RbClass.new("IO::EINPROGRESS" + role, @c_errno.constants["EINPROGRESS"])
      pending.includes.push(mod)
      @c_io.constants["EINPROGRESS" + role] = pending
    ["CompatibilityError", "UndefinedConversionError", "InvalidByteSequenceError", "ConverterNotFoundError"].each ->(en)
      @c_encoding.constants[en] = RbClass.new("Encoding::" + en, c_enc_err)

    @c_float.constants["INFINITY"] = ~1.0 / ~0.0
    @c_float.constants["NAN"] = ~0.0 / ~0.0
    @c_float.constants["EPSILON"] = ~2.220446049250313e-16
    @c_float.constants["MAX"] = ~1.7976931348623157e+308
    @c_float.constants["MIN"] = ~2.2250738585072014e-308
    @c_float.constants["DIG"] = 15
    @c_float.constants["RADIX"] = 2
    @c_float.constants["MAX_EXP"] = 1024
    @c_float.constants["MIN_EXP"] = -1021
    @c_float.constants["MAX_10_EXP"] = 308
    @c_float.constants["MIN_10_EXP"] = -307
    @c_float.constants["MANT_DIG"] = 53

    @c_object.constants["RUBY_VERSION"] = RbString.new("4.0.9", RB_ENC_UTF8, true)
    @c_object.constants["RUBY_ENGINE"] = RbString.new("tungsten-ruby", RB_ENC_UTF8, true)
    @c_object.constants["RUBY_ENGINE_VERSION"] = RbString.new("4.0.9", RB_ENC_UTF8, true)
    @c_object.constants["RUBY_PLATFORM"] = RbString.new(host, RB_ENC_UTF8, true)
    @c_object.constants["RUBY_DESCRIPTION"] = RbString.new('tungsten-ruby 4.0.9 [' + host + ']', RB_ENC_UTF8, true)
    @c_object.constants["RUBY_COPYRIGHT"] = RbString.new("Tungsten Ruby - Copyright (c) Tungsten contributors", RB_ENC_UTF8, true)
    @c_object.constants["RUBY_RELEASE_DATE"] = RbString.new("2026-01-01", RB_ENC_UTF8, true)
    @c_object.constants["RUBY_PATCHLEVEL"] = 0
    @c_object.constants["RUBY_REVISION"] = RbString.new("tungsten", RB_ENC_UTF8, true)
    parts = @c_object.constants["RUBY_VERSION"].data.split(".")
    rbcfg.set(RbString.new("MAJOR"), RbString.new(parts[0]))
    rbcfg.set(RbString.new("MINOR"), RbString.new(parts[1]))
    rbcfg.set(RbString.new("TEENY"), RbString.new(parts[2]))
    rbcfg.set(RbString.new("PATCHLEVEL"), RbString.new(@c_object.constants["RUBY_PATCHLEVEL"].to_s))
    ["RUBY_VERSION", "RUBY_ENGINE", "RUBY_ENGINE_VERSION", "RUBY_PLATFORM", "RUBY_DESCRIPTION", "RUBY_COPYRIGHT", "RUBY_RELEASE_DATE", "RUBY_PATCHLEVEL", "RUBY_REVISION"].each ->(cn)
      @constants[cn] = @c_object.constants[cn]

  -> class_of(v)
    return @c_nil_class if v == nil
    return @c_true_class if v == true
    return @c_false_class if v == false
    return @c_integer if v.is_a?(Integer)
    return @c_float if v.is_a?(Float)
    return @c_rational if v.is_a?(RbRational)
    return @c_complex if v.is_a?(RbComplex)
    return (v.klass == nil ? @c_string : v.klass) if v.is_a?(RbString)
    return @c_symbol if v.is_a?(RbSym)
    if v.is_a?(Array)
      if @array_classes.size > 0
        pair = @array_classes[rb_array_key(v)]
        return pair[1] if pair != nil
      return @c_array
    return (v.klass == nil ? @c_hash : v.klass) if v.is_a?(RbHash)
    return v.klass == nil ? @c_range : v.klass if v.is_a?(RbRange)
    return v.klass == nil ? @c_regexp : v.klass if v.is_a?(RbRegexp)
    return @c_match_data if v.is_a?(RbMatchData)
    return v.klass == nil ? @c_proc : v.klass if v.is_a?(RbProc)
    return @c_encoding if v.is_a?(RbEncoding)
    if v.is_a?(RbEnumerator)
      return v.composition.klass if v.composition != nil
      return @c_lazy if v.lazy_op != nil
      return v.sequence == nil ? @c_enumerator : @c_sequence
    return @c_binding if v.is_a?(RbBinding)
    return @c_class if v.is_a?(RbClass)
    return v.module_class == nil ? @c_module : v.module_class if v.is_a?(RbModule)
    return exception_class(v.exc_class) if v.is_a?(RbException) && v.klass == nil
    return v.klass if v.is_a?(RbObject)
    @c_object

  -> singleton_class_of(obj)
    if obj.is_a?(RbString)
      obj.unchill()
      table = @frozen_strings[obj.encoding.id]
      if obj.frozen && table != nil && wvalue_bits(table[obj.data]) == wvalue_bits(obj)
        raise_exc("TypeError", "can't define singleton")
    return @c_true_class if obj == true
    return @c_false_class if obj == false
    return @c_nil_class if obj == nil
    if obj.is_a?(RbModule) || obj.is_a?(RbObject)
      if obj.singleton_cls == nil
        sup = obj.is_a?(RbClass) ? (obj.superclass != nil ? singleton_class_of(obj.superclass) : @c_class) : class_of(obj)
        label = obj.to_s
        obj.singleton_cls = RbClass.new("#<Class:" + label + ">", sup, true)
        obj.singleton_cls.attached = obj
        obj.singleton_cls.frozen = obj.frozen
      return obj.singleton_cls
    if obj.is_a?(Array) || obj.is_a?(RbString) || obj.is_a?(RbHash) || obj.is_a?(RbRange) || obj.is_a?(RbRegexp) || obj.is_a?(RbProc) || obj.is_a?(RbMatchData) || obj.is_a?(RbEnumerator) || obj.is_a?(RbBinding)
      oid = wvalue_bits(obj) ## int
      if !@singleton_map.has_key?(oid)
        @singleton_map[oid] = RbClass.new("#<Class:" + class_of(obj).name + ">", class_of(obj), true)
        @singleton_map[oid].attached = obj
        if obj.is_a?(Array)
          # Index all arrays with nonstandard dispatch, including those
          # whose ordinary class is still Array.
          key = rb_array_key(obj)
          @array_classes[key] = [obj, class_of(obj)]
          @singleton_map[oid].frozen = @frozen_arrays.has_key?(key)
        elsif rb_has_ivars?(obj) || obj.is_a?(RbBinding) || obj.is_a?(RbRange) || obj.is_a?(RbRegexp)
          @singleton_map[oid].frozen = obj.frozen
      return @singleton_map[oid]
    raise_exc("TypeError", "can't define singleton")

  -> rb_parse_safe(src, filename = "(eval)", first_line = 1, locals = nil, encoding = nil, method_scope = false)
    begin
      return rb_parse(src, filename, locals, @symbols, first_line, encoding == nil ? @source_encoding : encoding, @freeze_literals, method_scope)
    rescue e
      raise e if e.is_a?(RbSignal)
      msg = e.to_s
      prefix = "Ruby SyntaxError line "
      if msg.starts_with?(prefix)
        msg = filename + ":" + msg.slice(prefix.size, msg.size - prefix.size)
      raise_exc("SyntaxError", msg, nil, {"@path" => RbString.new(filename)})

  -> rb_make_regexp(src, flags = "", enc = RB_ENC_UTF8, frozen = false)
    rx = RbRegexp.new(src, flags, enc, frozen)
    raise_exc(frozen ? "SyntaxError" : "RegexpError", rx.compile_err) if rx.compile_err != nil
    builtin_warning("nested repeat operator in " + rx.inspect(), @top_env) if rx.repeat_warning
    rx

  -> exception_class(cls_name)
    cls = @constants[cls_name]
    cls = @c_regexp.constants["TimeoutError"] if cls_name == "Regexp::TimeoutError"
    cls = @c_io.constants[cls_name.slice(4, cls_name.size - 4)] if cls_name.starts_with?("IO::")
    cls = @buffers.klass.constants[cls_name.slice(12, cls_name.size - 12)] if cls_name.starts_with?("IO::Buffer::")
    cls = @c_math.constants["DomainError"] if cls_name == "Math::DomainError"
    cls = @c_errno.constants[cls_name.slice(7, cls_name.size - 7)] if cls_name.starts_with?("Errno::")
    cls = @c_encoding.constants[cls_name.slice(10, cls_name.size - 10)] if cls_name.starts_with?("Encoding::")
    cls == nil ? @c_standard_error : cls

  -> raise_exc(cls_name, msg, encoding = nil, fields = nil)
    exc = RbException.new(cls_name, msg, exception_class(cls_name))
    exc.ivars = fields if fields != nil
    exc.ivars["__message__"] = RbString.new(msg, encoding) if encoding != nil
    if @errors != nil
      @errors.attach(exc, @last_exc)
      @errors.capture_trace(exc)
    raise RbSignal.new(:raise, nil, 0, exc)

  # Register a Tungsten closure to be callable from Ruby via `Tungsten.call(:name, *args)` or `Tungsten.<name>(*args)`!
  -> register(name, fn)
    @tungsten_fns[name.to_s] = fn
    self

  -> string_warning(origin, created_at = nil)
    if @warnings["deprecated"] && @globals["$VERBOSE"] != nil
      text = origin == nil ? "literal string" : "string returned by " + origin.inspect + ".to_s"
      builtin_warning(text + " will be frozen in the future", @top_env)
      builtin_warning("the string was created here: " + created_at, @top_env) if created_at != nil

  -> intern_string(str)
    if str.klass != nil || str.ivars.size > 0 || @singleton_map.has_key?(wvalue_bits(str) ## int)
      return str.frozen ? str : str.dup().freeze()
    key = str.encoding.id
    table = @frozen_strings[key]
    if table == nil
      table = {}
      @frozen_strings[key] = table
    entry = table[str.data]
    if entry == nil
      entry = str.frozen ? str : RbString.new(str.data, str.encoding, true)
      table[str.data] = entry
    entry

  -> literal_encoding(data, name)
    return RB_ENC_UTF8 if name == nil || name == "UTF-8"
    enc = @encodings.lookup(name)
    enc == RB_ENC_ASCII && !data.ascii?() ? RB_ENC_BINARY : enc

  -> literal_string(data, name, frozen, site)
    enc = literal_encoding(data, name)
    str = RbString.new(data, enc, frozen == true, nil)
    globals = @globals ## hash
    if globals["$DEBUG"] == true && site != nil && site.filename != nil
      str.created_at = site.filename + ":" + site.line.to_s
    str = intern_string(str) if frozen == true
    @space.record(str, site) if @space.tracing
    str.chilled = self if frozen == :chilled
    str

  -> eval_source(src, filename = "(eval)", is_main = false)
    begin
      ast = rb_parse(src, filename, @top_env.vars.keys, @symbols, 1, @source_encoding, @freeze_literals)
    rescue parse_error
      raise parse_error if parse_error.is_a?(RbSignal)
      raise_exc("SyntaxError", parse_error.to_s)
    @coverage.register(ast, src, filename) if @coverage.running
    eval_unit(ast, @top_env, filename, is_main)

  # A return from an ordinary block can unwind the live file that
  # created it. Each task already has its own set of active frames.
  -> eval_unit(ast, frame, path, is_main)
    @file_stack.push(path)
    prev_main = @is_main_eval
    @is_main_eval = is_main
    previous = frame.frame_id
    @next_frame_id += 1
    fid = @next_frame_id
    frame.frame_id = fid
    @active_frames[fid] = :file
    begin
      return eval_node(ast, frame)
    rescue e
      @errors.capture_trace(e.exc) if e.is_a?(RbSignal) && e.kind == :raise
      return e.val if e.is_a?(RbSignal) && e.kind == :return && e.target_id == fid
      raise e
    ensure
      @active_frames.delete(fid)
      frame.frame_id = previous
      @is_main_eval = prev_main
      @file_stack.pop()

  -> process_id
    return rb_current_pid(0) if @stream_output
    # The shell launched by capture is a direct child of this process.
    @globals["$$"] = capture("echo $PPID").strip.to_i if @globals["$$"] == nil
    @globals["$$"]

  -> report_failure(failure)
    if failure.is_a?(RbSignal) && failure.exc != nil
      exc = failure.exc
      return nil if class_of(exc).subclass_of?(@constants["SystemExit"])
      begin
        write_output(2, @errors.full_message(exc, [], RB_EMPTY_KW).data)
      rescue rendering_failure
        # An exception's custom formatting code can itself raise.
        write_output(2, exc.message + " (" + exc.exc_class + ")\n")
    else
      write_output(2, failure.to_s + "\n")

  -> run_at_exit(failure = nil)
    previous = @trace.root_label
    @trace.root_label = "block in <main>"
    current = failure
    begin
      begin
        @signals.deliver(0)
      rescue signal
        current = signal
        report_failure(signal)
      while @at_exit_blocks.size > 0
        @last_exc = current.is_a?(RbSignal) ? current.exc : nil
        b = @at_exit_blocks.pop
        begin
          call_proc(b, [])
        rescue signal
          current = signal
          report_failure(signal)
      report_failure(failure) if failure != nil
    ensure
      @tasks.shutdown()
      @finalizers.drain()
      @loader.extensions.close()
      @directories.close_all()
      @zstreams.close_all() if @zstreams != nil
      @trace.root_label = previous
    return 0 if current == nil
    if current.is_a?(RbSignal) && current.exc != nil && current.exc.ivars.has_key?("__signo__")
      @signals.terminate(current.exc.ivars["__signo__"])
    if current.is_a?(RbSignal) && current.exc != nil && class_of(current.exc).subclass_of?(@constants["SystemExit"])
      status = current.exc.ivars["__status__"]
      return status == nil ? 0 : status
    1

  # The main filename remains relative for __FILE__ even after chdir.
  -> source_path(file)
    file == @main_filename && @main_path != nil ? @main_path : file

  # Builtin frames can lack a lexical environment. Reuse the path
  # resolved when loading the script, even after a chdir or unlink.
  -> trace_path(file)
    return @top_env.real_path if file == @main_filename && @top_env.real_path != nil
    path = source_path(file)
    canonical = File.realpath(path)
    canonical == nil ? File.expand_path(path) : canonical

  -> eval_file(path, is_main = false, wrap = nil, source = nil)
    full = File.expand_path(path)
    @loader.missing(path) if !File.exists?(full)
    src = source == nil ? read_file(full) : source
    @loader.missing(path) if src == nil
    if is_main
      @main_filename = path
      @main_path = full
    ast = rb_parse_safe(src, is_main ? path : full)
    @coverage.register(ast, src, full) if @coverage.running
    frame = is_main ? @top_env : @loader.scope(wrap)
    # Resolve before Ruby code can unlink or retarget a symlink.
    frame.real_path = File.realpath(full)
    frame.trace_label = "<top (required)>" if !is_main
    eval_unit(ast, frame, full, is_main)

  -> rb_require(feat)
    if ["complex", "rational", "enumerator", "fiber", "thread", "ruby2_keywords", "set", "set.rb", "thread.rb", "ruby2_keywords.rb", "pathname.so", "complex.so", "rational.so", "enumerator.so", "fiber.so"].include?(feat)
      return false
    # The bundled bigdecimal gem implements power, sqrt, BigMath and
    # conversion utilities in Ruby. Supply its decimal arithmetic layer.
    return @loader.require("bigdecimal/decimal") if feat == "bigdecimal.so"
    if feat == "coverage" || feat == "coverage.so"
      return false if @constants.has_key?("Coverage")
      @constants["Coverage"] = @coverage.mod
      @c_object.constants["Coverage"] = @coverage.mod
      @loaded_features.push(RbString.new("coverage.so"))
      return true
    return @loader.require("cgi/escape_ext") if feat == "cgi/escape.so"
    if feat == "ripper" || feat == "ripper.so"
      return false if @constants.has_key?("Ripper")
      mod = RbRipper.new(self).install()
      @c_object.constants["Ripper"] = mod
      @constants["Ripper"] = mod
      @loaded_features.push(RbString.new("ripper.so"))
      return true
    if feat == "psych.so"
      if !@constants.has_key?("YamlNative")
        raise_exc("LoadError", "psych requires native POSIX support") if !rb_native_posix?()
        native = RbYAML.new(self).install()
        @c_object.constants["YamlNative"] = native
        @constants["YamlNative"] = native
      return @loader.require("psych/native")
    if feat == "fiddle.so"
      return false if @constants.has_key?("Fiddle")
      raise_exc("LoadError", "fiddle requires native POSIX support") if !rb_native_posix?()
      mod = RbFiddle.new(self).install()
      @c_object.constants["Fiddle"] = mod
      @constants["Fiddle"] = mod
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "syslog.so"
      return false if @constants.has_key?("SyslogNative")
      raise_exc("LoadError", "syslog requires native POSIX support") if !rb_native_posix?()
      native = RbModule.new("SyslogNative")
      owner = singleton_class_of(native)
      writer = ->(receiver, args, kw, block)
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 5
        ident = require_string(args[0], @top_env).data + rb_byte_string(0)
        opts = rb_to_int(args[1], @top_env)
        facility = rb_to_int(args[2], @top_env)
        priority = rb_to_int(args[3], @top_env)
        body = require_string(args[4], @top_env).data.gsub("%", "%%") + rb_byte_string(0)
        result = rb_syslog_write(wvalue_bits(ident), opts, facility, priority, wvalue_bits(body))
        raise_exc("NoMemoryError", "cannot copy syslog identity") if result < 0
        nil
      owner.methods["write"] = RbMethod.new("write", [[:splat, nil]], nil, nil, owner, writer)
      @c_object.constants["SyslogNative"] = native
      @constants["SyslogNative"] = native
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "objspace.so"
      return false if @space.extended
      @space.extended = true
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "etc.so"
      return false if @constants.has_key?("EtcNative")
      mod = RbEtc.new(self).install()
      @c_object.constants["EtcNative"] = mod
      @constants["EtcNative"] = mod
      if @etc_library != nil && File.file?(@etc_library)
        begin
          return @loader.evaluate(@etc_library)
        rescue error
          @constants.delete("EtcNative")
          @c_object.constants.delete("EtcNative")
          raise error
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "openssl.so"
      return false if @constants.has_key?("OpenSSLNative")
      mod = RbOpenSSL.new(self).install()
      @c_object.constants["OpenSSLNative"] = mod
      @constants["OpenSSLNative"] = mod
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "digest.so"
      return false if @constants.has_key?("DigestNative")
      native = RbModule.new("DigestNative")
      owner = singleton_class_of(native)
      implementation = ->(receiver, args, kw, block)
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
        data = require_string(args[1], @top_env).data
        algorithm = require_string(args[0], @top_env).data
        text = nil
        case algorithm
        when "MD5" then text = Digest.md5(data)
        when "SHA1" then text = Digest.sha1(data)
        when "SHA256" then text = Digest.sha256(data)
        when "SHA384" then text = Digest.sha384(data)
        when "SHA512" then text = Digest.sha512(data)
        else
          raise_exc("ArgumentError", "unknown digest algorithm")
        RbString.new(text, RB_ENC_ASCII)
      owner.methods["hexdigest"] = RbMethod.new("hexdigest", [[:splat, nil]], nil, nil, owner, implementation)
      @c_object.constants["DigestNative"] = native
      @constants["DigestNative"] = native
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "marshal.so"
      return false if @constants.has_key?("MarshalNative")
      @c_object.constants["MarshalNative"] = @marshal.install()
      @constants["MarshalNative"] = @c_object.constants["MarshalNative"]
      @loaded_features.push(RbString.new("marshal.so"))
      return true
    if feat == "socket.so"
      @loaded_features.each ->(loaded)
        return false if rb_to_s(loaded) == feat
      raise_exc("LoadError", "socket requires native IO") if !rb_native_posix?()
      @c_object.constants["SocketNative"] = RbSocketNative.new(self, @files).install()
      @constants["SocketNative"] = @c_object.constants["SocketNative"]
      @loaded_features.push(RbString.new(feat))
      return true
    if feat == "zlib.so"
      return false if @loaded_features.include?(RbString.new("zlib.so"))
      mod = RbZlib.new(self).install()
      @zstreams = RbZStreams.new(self, mod)
      @zstreams.install()
      @c_object.constants["Zlib"] = mod
      @constants["Zlib"] = mod
      @loaded_features.push(RbString.new("zlib.so"))
      return true
    if feat == "io/wait" || feat == "io/wait.so"
      @loaded_features.each ->(loaded)
        return false if rb_to_s(loaded) == "io/wait.so"
      @loaded_features.push(RbString.new("io/wait.so"))
      return true
    if feat == "io/nonblock" || feat == "io/nonblock.so"
      @loaded_features.each ->(loaded)
        return false if rb_to_s(loaded) == "io/nonblock.so"
      @loaded_features.push(RbString.new("io/nonblock.so"))
      return true
    if feat == "stringio" || feat == "stringio.so" || feat == "stringio.rb"
      @c_object.constants["StringIO"] = @c_stringio
      @constants["StringIO"] = @c_stringio
      i = 0
      while i < @loaded_features.size
        return false if rb_to_s(@loaded_features[i]) == "stringio.so"
        i += 1
      @loaded_features.push(RbString.new("stringio.so"))
      return true
    if feat == "rbconfig/sizeof" || feat == "rbconfig/sizeof.rb"
      rb_require("rbconfig")
      return false if @c_rbconfig.constants.has_key?("SIZEOF")
      sizes = RbHash.new(self)
      # Tungsten's native targets use the LP64 data model.
      ["void*", "long", "long long", "size_t", "double"].each ->(name) sizes.set(RbString.new(name), 8)
      ["float", "int"].each ->(name) sizes.set(RbString.new(name), 4)
      sizes.set(RbString.new("short"), 2)
      sizes.set(RbString.new("char"), 1)
      @c_rbconfig.constants["SIZEOF"] = sizes
      limits = RbHash.new(self)
      limits.set(RbString.new("FIXNUM_MAX"), RB_FIXNUM_MAX)
      limits.set(RbString.new("FIXNUM_MIN"), RB_FIXNUM_MIN)
      pairs = [["CHAR", 8], ["SHRT", 16], ["INT", 32], ["LONG", 64], ["LLONG", 64]]
      pairs.each ->(item)
        bit = 1 << (item[1] - 1)
        limits.set(RbString.new(item[0] + "_MIN"), 0 - bit)
        limits.set(RbString.new(item[0] + "_MAX"), bit - 1)
        limits.set(RbString.new("U" + item[0] + "_MAX"), (bit << 1) - 1)
      @c_rbconfig.constants["LIMITS"] = limits
      @loaded_features.push(RbString.new("rbconfig/sizeof.rb"))
      return true
    if feat == "rbconfig" || feat == "rbconfig.rb"
      @c_object.constants["RbConfig"] = @c_rbconfig
      @constants["RbConfig"] = @c_rbconfig
      return @loader.require("rbconfig")
    if feat == "json" || feat == "json.rb"
      @c_object.constants["JSON"] = @c_json
      @constants["JSON"] = @c_json
      i = 0
      while i < @loaded_features.size
        return false if rb_to_s(@loaded_features[i]) == "json.rb"
        i += 1
      @loaded_features.push(RbString.new("json.rb"))
      return true
    @loader.require(feat)

  -> declare_local(target, env)
    name = target.a
    if target.d == :declaration
      env.vars[name] = nil if !env.vars.has_key?(name)
    elsif !env.has?(name)
      env.vars[name] = nil

  -> hoist_locals_node(n, env)
    return nil if n == nil || !n.is_a?(RbNode)
    case n.kind
    when :assign
      if n.a.is_a?(RbNode)
        if n.a.kind == :var
          declare_local(n.a, env)
        elsif n.a.kind == :splat && n.a.a != nil && n.a.a.kind == :var
          declare_local(n.a.a, env)
      hoist_locals_node(n.b, env)
    when :compound_assign
      if n.b.is_a?(RbNode) && n.b.kind == :var
        declare_local(n.b, env)
      hoist_locals_node(n.c, env)
    when :multi_assign
      hoist_mlhs(n.a, env)
      hoist_locals_node(n.b, env)
    when :if
      hoist_locals_node(n.a, env)
      hoist_locals(n.b, env)
      hoist_locals(n.c, env) if n.c != nil
    when :while
      hoist_locals_node(n.a, env)
      hoist_locals(n.b, env)
    when :for
      hoist_mlhs(n.a, env)
      hoist_locals_node(n.b, env)
      hoist_locals(n.c, env)
    when :begin
      hoist_locals(n.a, env)
      if n.b != nil
        n.b.each ->(rc)
          declare_local(rc[1], env) if rc[1] != nil && rc[1].kind == :var
          hoist_locals(rc[2], env)
      hoist_locals(n.c, env) if n.c != nil
      hoist_locals(n.d, env) if n.d != nil
    when :case
      hoist_locals_node(n.a, env)
      n.b.each ->(w)
        w[0].each ->(v) hoist_locals_node(v, env)
        hoist_locals(w[1], env)
      hoist_locals(n.c, env) if n.c != nil
    when :case_in
      hoist_locals_node(n.a, env)
      n.b.each ->(arm)
        hoist_pat_vars(arm[0], env)
        hoist_locals(arm[2], env)
      hoist_locals(n.c, env) if n.c != nil
    when :pat_test
      hoist_locals_node(n.a, env)
      hoist_pat_vars(n.b, env)
    when :and, :or
      hoist_locals_node(n.a, env)
      hoist_locals_node(n.b, env)
    when :not
      hoist_locals_node(n.a, env)
    when :binary_op
      hoist_locals_node(n.b, env)
      hoist_locals_node(n.c, env)
    when :call, :safe_nav
      hoist_locals_node(n.a, env)
      if n.c != nil
        n.c[0].each ->(an) hoist_locals_node(an, env)
        n.c[1].each ->(kp) hoist_locals_node(kp[1], env)
    when :array
      n.a.each ->(el) hoist_locals_node(el, env)
    when :return, :break, :next
      hoist_locals_node(n.a, env)
    else
      nil

  -> hoist_mlhs(lhs, env)
    return nil if lhs == nil
    lhs.each ->(t)
      if t.is_a?(RbNode)
        if t.kind == :var
          declare_local(t, env)
        elsif t.kind == :splat && t.a != nil && t.a.kind == :var
          declare_local(t.a, env)
        elsif t.kind == :mlhs_group
          hoist_mlhs(t.a, env)

  -> hoist_pat_vars(pat, env)
    return nil if pat == nil || !pat.is_a?(RbNode)
    case pat.kind
    when :var
      env.vars[pat.a] = nil if pat.a != "_" && !env.has?(pat.a)
    when :pat_as
      hoist_pat_vars(pat.a, env)
      env.vars[pat.b] = nil if pat.b != "_" && !env.has?(pat.b)
    when :pat_alt
      pat.a.each ->(alt) hoist_pat_vars(alt, env)
    when :pat_array
      pat.a.each ->(el)
        if el.is_a?(RbNode) && el.kind == :splat
          env.vars[el.a] = nil if el.a.is_a?(String) && el.a != "_" && !env.has?(el.a)
        else
          hoist_pat_vars(el, env)
    when :pat_hash
      pat.a.each ->(p) hoist_pat_vars(p[1], env)
      env.vars[pat.b] = nil if pat.b.is_a?(String) && pat.b != "_" && !env.has?(pat.b)
    else
      nil

  -> hoist_locals(stmts, env)
    return nil if stmts == nil
    i = 0
    while i < stmts.size
      hoist_locals_node(stmts[i], env)
      i += 1
    nil

  -> class_body(site, body, env)
    if site.kind == :singleton_class
      env.trace_label = "singleton class"
    else
      prefix = site.kind == :class_def ? "<class:" : "<module:"
      env.trace_label = prefix + env.self_obj.name.split("::").last + ">"
    hoist_locals(body, env)
    @tracepoints.emit("class", site, env) if @tracing
    result = eval_stmts(body, env)
    @tracepoints.emit("end", site, env) if @tracing
    result

  -> eval_stmts(stmts, env)
    res = nil
    i = 0
    previous_line = nil
    while i < stmts.size
      if (@tracing || @coverage.running) && stmts[i].is_a?(RbNode) && stmts[i].line != previous_line
        previous_line = stmts[i].line
        @coverage.hit(stmts[i]) if @coverage.running
        @tracepoints.emit("line", stmts[i], env) if @tracing
      if i + 1 == stmts.size || !stmts[i].is_a?(RbNode) || stmts[i].kind != :defined
        res = eval_node(stmts[i], env)
      i += 1
    res

  -> autoload_scope(env)
    owner = env.get("__super_owner__")
    return owner if owner != nil && owner.attached == nil
    env.cref == nil || env.cref.size == 0 ? @c_object : env.cref.last

  -> resolve_const(nm, env)
    @names.lexical(nm, env)

  -> parse_rational_lit(raw, extra)
    is_f = extra[0]
    base = extra[1]
    if !is_f
      return RbRational.new(rb_parse_int(raw, base), 1)
    # Handle exact decimal & scientific notation (e.g. `1.0000000000000000001r`, `1e-3r`, `1.2e3r`)
    s = raw.downcase
    exp_val = 0
    ep = s.index("e")
    mant = s
    if ep != nil
      mant = s.slice(0, ep)
      exp_val = rb_parse_int(s.slice(ep + 1, s.size - ep - 1), 10)
    dot = mant.index(".")
    frac_len = 0
    num = 0
    if dot != nil
      frac_len = mant.size - dot - 1
      num = rb_parse_int(mant.gsub(".", ""), 10)
    else
      num = rb_parse_int(mant, 10)
    shift = exp_val - frac_len
    if shift >= 0
      return RbRational.new(num * rb_num_pow(10, shift), 1)
    RbRational.new(num, rb_num_pow(10, -shift))

  -> swap_task_context(context)
    old = [@reg_stack, @stack_top, @call_depth, @last_exc, @catch_tags, @active_frames, @file_stack, @inspecting, @trace.swap(context == nil ? nil : context[8])]
    if context == nil
      @reg_stack = Array.new(16384, nil)
      @stack_top = 0
      @call_depth = 0
      @last_exc = nil
      @catch_tags = []
      @active_frames = {}
      @file_stack = @file_stack.dup()
      @inspecting = {}
    else
      @reg_stack = context[0]
      @stack_top = context[1]
      @call_depth = context[2]
      @last_exc = context[3]
      @catch_tags = context[4]
      @active_frames = context[5]
      @file_stack = context[6]
      @inspecting = context[7]
    old

  -> eval_node(n, env)
    return nil if n == nil
    @tasks.tick() if @scheduling || @signals.armed
    if @max_steps > 0
      @steps += 1
      raise_exc("RuntimeError", "step limit exceeded") if @steps > @max_steps
    case n.kind
    when :program
      if n.d != nil && @globals["$VERBOSE"] != nil
        n.d.each ->(message)
          if message.is_a?(Array)
            @warning_handler.dispatch(message[0] + "\n") if @globals["$VERBOSE"] == true
          else
            @warning_handler.dispatch(message + "\n")
      if @is_main_eval && n.c != nil
        if @main_path != nil
          data_io = @files.attach(@c_file, "open", [RbString.new(@main_path), RbString.new("rb")], RB_EMPTY_KW, nil, env)
          call_method(data_io, "seek", [0 - n.c.size, 2], RB_EMPTY_KW, nil, env)
        else
          data_io = @string_streams.construct(@c_stringio, "new", [RbString.new(n.c)], RB_EMPTY_KW, nil, env)
        @c_object.constants["DATA"] = data_io
        @constants["DATA"] = data_io
      loop_input = @input_loop && @is_main_eval && env == @top_env
      @input_loop = false if loop_input
      # Run hoisted BEGIN { ... } hooks first (FIFO)
      has_begin = false
      n.a.each ->(st)
        if st.is_a?(RbNode) && st.kind == :begin_hook
          has_begin = true
          hoist_locals(st.a, env)
          eval_stmts(st.a, env)
      return input_program(n.a, env) if loop_input
      if !@tracing && !@coverage.running && @max_steps == 0 && env == @top_env && !has_begin
        seed = env.vars.size > 0 ? env.vars.keys : nil
        bc = rb_compile_stmts_bytecode(n.a, seed)
        if bc != nil
          return exec_bytecode(bc, env.self_obj, nil)
      hoist_locals(n.a, env)
      eval_stmts(n.a, env)
    when :begin_hook
      nil
    when :int
      n.a
    when :float
      n.a
    when :rational
      parse_rational_lit(n.a, n.b)
    when :complex
      is_f = n.b[0]
      is_r = n.b[1]
      base = n.b[2]
      im = is_r ? parse_rational_lit(n.a, [is_f, base]) : (is_f ? n.a.to_f : rb_parse_int(n.a, base))
      RbComplex.new(0, im)
    when :encoding
      n.a == nil ? RB_ENC_UTF8 : @encodings.lookup(n.a)
    when :string
      literal_string(n.a, n.c, n.b, n)
    when :string_interp
      sb = StringBuffer()
      encoding = n.c == nil ? RB_ENC_UTF8 : @encodings.lookup(n.c)
      ascii = true
      n.a.each ->(p)
        value = eval_node(p, env)
        if !value.is_a?(RbString) && lexical_method(value, "to_s", env) != nil
          converted = call_method(value, "to_s", [], RB_EMPTY_KW, nil, env)
          value = converted if converted.is_a?(RbString)
        part = rb_to_s(value)
        if value.is_a?(RbString) && part.size > 0 && encoding != value.encoding
          if !value.encoding.ascii_compatible?() || !encoding.ascii_compatible?()
            @text.compatible(RbString.new(sb.to_s, encoding), value)
            encoding = value.encoding
          elsif !part.ascii?()
            @text.compatible(RbString.new(sb.to_s, encoding), value) if !ascii
            encoding = value.encoding
        ascii = false if !part.ascii?()
        sb << part
      result = RbString.new(sb.to_s, encoding, n.b == true)
      @space.record(result, n, env) if @space.tracing
      result
    when :symbol
      @symbols.intern(n.a, n.b == nil ? RB_ENC_UTF8 : n.b)
    when :regex
      n.d = rb_make_regexp(n.a, n.b == nil ? "" : n.b, RB_ENC_UTF8, true) if n.d == nil
      n.d
    when :dregex
      return n.d if n.d != nil
      pat_s = eval_node(n.a, env)
      flags = n.b == nil ? "" : n.b
      rx = rb_make_regexp(rb_to_s(pat_s), flags, pat_s.is_a?(RbString) ? pat_s.encoding : RB_ENC_UTF8)
      n.d = rx if flags.include?("o")
      rx
    when :splat
      splat_values(eval_node(n.a, env), env).dup()
    when :bool
      n.a
    when :nil
      nil
    when :self
      env.self_obj
    when :var
      return env.get(n.a) if env.has?(n.a)
      return env.get("__it_val__") if n.a == "it" && env.has?("__it_val__")
      # Implicit zero-arg method call on self!
      call_at(n, env.self_obj, n.a, [], RB_EMPTY_KW, nil, env)
    when :ivar
      read_ivar(env.self_obj, n.a)
    when :cvar
      class_var(cvar_scope(env), "class_variable_get", n.a)
    when :gvar
      read_global(n.a, env)
    when :const_ref
      resolve_const(n.a, env)
    when :const_path
      @names.get(constant_receiver(n, env), n.b, env, true, true)
    when :array
      out = []
      n.a.each ->(el)
        if el.is_a?(RbNode) && el.kind == :splat
          splat_values(eval_node(el.a, env), env).each ->(x) out.push(x)
        else
          out.push(eval_node(el, env))
      @space.record(out, n, env) if @space.tracing
      out
    when :hash
      h = RbHash.new(self)
      # Evaluate consecutive pairs before invoking keys' hash and eql?
      # methods. A double splat starts a new group.
      pending = []
      n.a.each ->(p)
        if p[0] == nil
          h.insert_pairs(pending, 0, pending.size)
          pending = []
          sv = eval_node(p[1], env)
          sv = require_hash(sv, env) if sv != nil
          if sv.is_a?(RbHash)
            sv.entries.each ->(e) h.set(e[0], e[1])
        else
          pending.push(eval_node(p[0], env))
          pending.push(eval_node(p[1], env))
      h.insert_pairs(pending, 0, pending.size)
      @space.record(h, n, env) if @space.tracing
      h
    when :range
      return n.d if n.d != nil
      literal = make_range(eval_node(n.a, env), eval_node(n.b, env), n.c == true, env)
      if (n.a == nil || n.a.kind == :int) && (n.b == nil || n.b.kind == :int)
        n.d = literal
      literal
    when :assign
      if n.a.kind == :const_path
        base = n.a.a == nil ? @c_object : eval_node(n.a.a, env)
        return assign_constant(base, n.a, eval_node(n.b, env))
      val = eval_node(n.b, env)
      if n.a.kind == :splat
        arr = try_array(val, env, true)
        assign_target(n.a.a, arr == nil ? [val] : arr.dup(), env)
        return val
      assign_target(n.a, val, env)
    when :compound_assign
      op = n.a
      t = n.b
      if t.kind == :const_path
        base = constant_receiver(t, env)
        cur_v = nil
        if op != "||=" || @names.qualified_owner(base, t.b) != nil
          cur_v = @names.get(base, t.b, env, true, true)
        return cur_v if op == "||=" && rb_truthy?(cur_v)
        return cur_v if op == "&&=" && !rb_truthy?(cur_v)
        rhs = eval_node(n.c, env)
        if op != "||=" && op != "&&="
          rhs = eval_binop(op.slice(0, op.size - 1), cur_v, rhs, env, false, n)
        return @names.assign(base, t.b, rhs, t)
      if t.is_a?(RbNode) && (t.kind == :call || t.kind == :safe_nav)
        recv = t.a == nil ? env.self_obj : eval_node(t.a, env)
        return nil if t.kind == :safe_nav && recv == nil
        if t.b == "[]"
          idx_args = eval_pos_args(t.c[0], env)
          cur_v = call_method(recv, "[]", idx_args, RB_EMPTY_KW, nil, env)
          if op == "||="
            return cur_v if rb_truthy?(cur_v)
            nv = eval_node(n.c, env)
            call_method(recv, "[]=", idx_args + [nv], RB_EMPTY_KW, nil, env)
            return nv
          if op == "&&="
            return cur_v if !rb_truthy?(cur_v)
            nv = eval_node(n.c, env)
            call_method(recv, "[]=", idx_args + [nv], RB_EMPTY_KW, nil, env)
            return nv
          rhs = eval_node(n.c, env)
          bop = op.slice(0, op.size - 1)
          res = eval_binop(bop, cur_v, rhs, env, false, n)
          call_method(recv, "[]=", idx_args + [res], RB_EMPTY_KW, nil, env)
          return res
        else
          cur_v = call_method(recv, t.b, [], RB_EMPTY_KW, nil, env)
          if op == "||="
            return cur_v if rb_truthy?(cur_v)
            nv = eval_node(n.c, env)
            call_method(recv, t.b + "=", [nv], RB_EMPTY_KW, nil, env)
            return nv
          if op == "&&="
            return cur_v if !rb_truthy?(cur_v)
            nv = eval_node(n.c, env)
            call_method(recv, t.b + "=", [nv], RB_EMPTY_KW, nil, env)
            return nv
          rhs = eval_node(n.c, env)
          bop = op.slice(0, op.size - 1)
          res = eval_binop(bop, cur_v, rhs, env, false, n)
          call_method(recv, t.b + "=", [res], RB_EMPTY_KW, nil, env)
          return res
      if op == "||="
        cur_v = read_assign_target_or_nil(n.b, env)
        return cur_v if rb_truthy?(cur_v)
        return assign_target(n.b, eval_node(n.c, env), env)
      if op == "&&="
        cur_v = read_assign_target(n.b, env)
        return cur_v if !rb_truthy?(cur_v)
        return assign_target(n.b, eval_node(n.c, env), env)
      cur_v = read_assign_target(n.b, env)
      rhs = eval_node(n.c, env)
      bop = op.slice(0, op.size - 1)
      res = eval_binop(bop, cur_v, rhs, env, false, n)
      assign_target(n.b, res, env)
    when :multi_assign
      # Ruby evaluates LHS receivers left-to-right BEFORE evaluating RHS!
      pre_lhs = pre_eval_mlhs(n.a, env)
      rhs = eval_node(n.b, env)
      vals = try_array(rhs, env, true)
      vals = [rhs] if vals == nil
      assign_multi_pre(pre_lhs, vals, env)
      rhs
    when :and
      l = eval_node(n.a, env)
      rb_truthy?(l) ? eval_node(n.b, env) : l
    when :or
      l = eval_node(n.a, env)
      rb_truthy?(l) ? l : eval_node(n.b, env)
    when :not
      negate(eval_node(n.a, env), env)
    when :unary_op
      v = eval_node(n.b, env)
      if n.a == "!"
        return negate(v, env)
      if n.a == "-@"
        return rb_negate(v) if v.is_a?(Integer) || v.is_a?(Float)
        return RbRational.new(-v.num, v.den) if v.is_a?(RbRational)
        return RbComplex.new(rb_num_sub(0, v.real), rb_num_sub(0, v.imag)) if v.is_a?(RbComplex)
      if n.a == "+@"
        return v if v.is_a?(Integer) || v.is_a?(Float) || v.is_a?(RbRational) || v.is_a?(RbComplex)
        if v.is_a?(RbString) && !@tracing && env.activated == nil && wire_string?(v) && cached_lookup(@c_string, "+@") == nil
          return v.unary_plus()
      if n.a == "~" && v.is_a?(Integer)
        return -1 - v
      call_method(v, n.a, [], {}, nil, env)
    when :binary_op
      l = eval_node(n.b, env)
      r = eval_node(n.c, env)
      # Special Ruby rule: `/literal_with_named_captures/ =~ str` binds named captures as locals!
      if n.a == "=~" && n.b.kind == :regex && l.is_a?(RbRegexp) && r.is_a?(RbString)
        md = l.match_str(r.data, 0, r.encoding, @regexps.timeout)
        env.match_cell[0] = md
        if md != nil
          l.named_groups.each ->(gnm, gi) env.set(gnm, md.get_group(gnm))
          return md.begin_pos(0)
        l.named_groups.each ->(gnm, gi) env.set(gnm, nil)
        return nil
      result = eval_binop(n.a, l, r, env, false, n)
      @space.record(result, n, env) if @space.tracing && n.a == "+" && (result.is_a?(RbString) || result.is_a?(Array))
      result
    when :if
      condition = eval_cond(n.a, env)
      @coverage.branch(n, condition ? 0 : 1) if @coverage.running
      if condition
        eval_stmts(n.b, env)
      elsif n.c != nil
        eval_stmts(n.c, env)
      else
        nil
    when :case
      subj = n.a != nil ? eval_node(n.a, env) : nil
      i = 0
      while i < n.b.size
        w = n.b[i]
        matched = false
        j = 0
        while j < w[0].size
          test = w[0][j]
          if test.kind == :splat
            choices = splat_values(eval_node(test.a, env), env)
            k = 0
            while k < choices.size && !matched
              matched = rb_truthy?(n.a == nil ? choices[k] : eval_case_eq(choices[k], subj, env))
              k += 1
          else
            wv = eval_node(test, env)
            matched = rb_truthy?(n.a == nil ? wv : eval_case_eq(wv, subj, env))
          break if matched
          j += 1
        if matched
          @coverage.branch(n, i) if @coverage.running
          return eval_stmts(w[1], env)
        i += 1
      @coverage.branch(n, i) if @coverage.running
      n.c != nil ? eval_stmts(n.c, env) : nil
    when :case_in
      subj = eval_node(n.a, env)
      deconstructed = []
      i = 0
      while i < n.b.size
        arm = n.b[i]
        binds = {}
        if match_pattern(arm[0], subj, env, binds, deconstructed)
          binds.each ->(k, v) env.set(k, v)
          ok_g = true
          if arm[1] != nil
            gv = rb_truthy?(eval_node(arm[1][1], env))
            ok_g = arm[1][0] == :if ? gv : !gv
          if ok_g
            @coverage.branch(n, i) if @coverage.running
            return eval_stmts(arm[2], env)
        i += 1
      @coverage.branch(n, i) if @coverage.running
      return eval_stmts(n.c, env) if n.c != nil
      raise_exc("NoMatchingPatternError", rb_inspect(subj))
    when :pat_test
      subj = eval_node(n.a, env)
      binds = {}
      ok = match_pattern(n.b, subj, env, binds)
      if ok
        binds.each ->(k, v) env.set(k, v)
        return n.c == true ? nil : true
      return false if n.c != true
      raise_exc("NoMatchingPatternError", rb_inspect(subj))
    when :while, :for
      previous_break = env.break_id
      env.break_id = -1
      begin
        return eval_loop(n, env)
      ensure
        env.break_id = previous_break
    when :begin
      # Pre-declare rescue => var locals in enclosing scope (Ruby semantics: nil if rescue not entered)
      n.b.each ->(rc)
        declare_local(rc[1], env) if rc[1] != nil && rc[1].kind == :var
      res = nil
      while true
        do_retry = false
        rescued = false
        prev_exc = @last_exc
        begin
          res = eval_stmts(n.a, env)
        rescue sig
          if sig.is_a?(RbSignal) && sig.kind == :raise
            exc = sig.exc
            # Arithmetic and string helpers have no VM. Attach their native errors
            # to this VM's exception hierarchy before matching or exposing them.
            exc.klass = exception_class(exc.exc_class) if exc.klass == nil
            @errors.capture_trace(exc)
            @last_exc = exc
            ri = 0
            while ri < n.b.size
              rc = n.b[ri]
              klasses = rc[0]
              matches = klasses.size == 0 ? exc.klass.subclass_of?(@c_standard_error) : false
              if !matches && klasses.size > 0
                i = 0
                while i < klasses.size && !matches
                  kn = klasses[i]
                  candidates = kn.kind == :splat ? splat_values(eval_node(kn.a, env), env) : [eval_node(kn, env)]
                  j = 0
                  while j < candidates.size && !matches
                    kv = candidates[j]
                    raise_exc("TypeError", "class or module required for rescue clause") if !kv.is_a?(RbModule)
                    matches = rb_truthy?(eval_case_eq(kv, exc, env))
                    j += 1
                  i += 1
              if matches
                rescued = true
                assign_target(rc[1], exc, env) if rc[1] != nil
                begin
                  if @tracing
                    @tracepoints.emit("rescue", rc[2].size > 0 ? rc[2][0] : n, env, exc)
                  res = eval_stmts(rc[2], env)
                rescue rsig
                  if rsig.is_a?(RbSignal) && rsig.kind == :raise && rsig.exc.klass == nil
                    rsig.exc.klass = exception_class(rsig.exc.exc_class)
                    @errors.attach(rsig.exc, exc)
                  @last_exc = prev_exc
                  if rsig.is_a?(RbSignal) && rsig.kind == :retry
                    do_retry = true
                  else
                    if n.d != nil
                      @last_exc = rsig.exc if rsig.is_a?(RbSignal) && rsig.kind == :raise
                      begin
                        eval_stmts(n.d, env)
                      ensure
                        @last_exc = prev_exc
                    raise rsig
                @last_exc = prev_exc
                break
              ri += 1
            if !rescued
              begin
                eval_stmts(n.d, env) if n.d != nil
              ensure
                @last_exc = prev_exc
              raise sig
          else
            eval_stmts(n.d, env) if n.d != nil
            raise sig
        if do_retry
          next
        if !rescued && n.c != nil
          res = eval_stmts(n.c, env)
        eval_stmts(n.d, env) if n.d != nil
        break
      res
    when :return
      val = n.a != nil ? eval_node(n.a, env) : nil
      if !@active_frames.has_key?(env.frame_id)
        raise_exc("LocalJumpError", "unexpected return", nil, {"__reason__" => RbSym.new("return"), "__value__" => val})
      raise RbSignal.new(:return, val, env.frame_id, nil, n)
    when :break
      val = n.a != nil ? eval_node(n.a, env) : nil
      if env.break_id > 0
        raise_exc("LocalJumpError", "break from proc-closure", nil, {"__reason__" => RbSym.new("break"), "__value__" => val}) if !@active_frames.has_key?(env.break_id)
        raise RbSignal.new(:block_break, val, env.break_id)
      raise RbSignal.new(env.break_id < 0 ? :loop_break : :break, val, 0)
    when :next
      val = n.a != nil ? eval_node(n.a, env) : nil
      raise RbSignal.new(:next, val, 0)
    when :redo
      raise RbSignal.new(:redo, nil, 0)
    when :retry
      raise RbSignal.new(:retry, nil, 0)
    when :lambda
      pr = RbProc.new(n.a, n.b, env, env.self_obj, true, nil, env.frame_id)
      pr.site = n
      pr
    when :yield
      raise_exc("LocalJumpError", "no block given (yield)") if env.block == nil
      yargs = eval_pos_args(n.a, env)
      ykw = eval_call_kw(n.b, yargs, env, n.a)
      @trace.enter(n, "yield", env)
      begin
        if @wire != nil && yargs.size <= 1 && ykw.size == 0
          return yield_block(env.block, yargs)
        call_proc(env.block, yargs, ykw)
      rescue signal
        @errors.capture_trace(signal.exc) if signal.is_a?(RbSignal) && signal.kind == :raise
        raise signal
      ensure
        @trace.leave()
    when :defined
      eval_defined(n.a, env)
    when :alias
      an = n.a.is_a?(RbNode) ? rb_to_s(eval_node(n.a, env)) : n.a.to_s
      bn = n.b.is_a?(RbNode) ? rb_to_s(eval_node(n.b, env)) : n.b.to_s
      if an.starts_with?("$") && bn.starts_with?("$")
        target_g = @global_aliases.has_key?(bn) ? @global_aliases[bn] : bn
        @global_aliases[an] = target_g
        return nil
      cur_c = env.def_target != nil ? env.def_target : (env.cref != nil && env.cref.size > 0 ? env.cref[env.cref.size - 1] : @c_object)
      cur_c = singleton_class_of(env.self_obj) if cur_c == :immediate
      alias_entry(cur_c, an, bn, env, n)
    when :undef
      cur_c = env.def_target != nil ? env.def_target : (env.cref != nil && env.cref.size > 0 ? env.cref[env.cref.size - 1] : @c_object)
      cur_c = singleton_class_of(env.self_obj) if cur_c == :immediate
      n.a.each ->(raw_nm)
        unm = raw_nm.is_a?(RbNode) ? rb_to_s(eval_node(raw_nm, env)) : raw_nm.to_s
        undefine(cur_c, unm, env)
      nil
    when :method_def
      target_cls = nil
      if n.d != nil
        ro = eval_node(n.d, env)
        target_cls = singleton_class_of(ro)
      elsif env.def_target != nil
        target_cls = env.def_target == :immediate ? singleton_class_of(env.self_obj) : env.def_target
      elsif env.cref != nil && env.cref.size > 0
        target_cls = env.cref[env.cref.size - 1]
      else
        target_cls = @c_object
      if target_cls.frozen
        frozen_error(target_cls.attached == nil ? target_cls : target_cls.attached)
      rm = RbMethod.new(n.a, n.b, n.c, env, target_cls)
      rm.source_node = n
      @coverage.define_method(n, target_cls) if @coverage.running
      if n.d == nil
        rm.visibility = env.visibility[0]
        if RB_PRIVATE_DEFINITIONS.include?(n.a)
          rm.visibility = "private"
      if @warnings["performance"] && (target_cls == @c_integer || target_cls == @c_float) && ["+", "-", "*", "/", "%", "<", ">", "<=", ">=", "=="].include?(n.a)
        @warning_handler.dispatch("warning: Redefining '" + target_cls.name + "#" + n.a + "' disables interpreter and JIT optimizations\n", RbSym.new("performance"))
      target_cls.methods[n.a] = rm
      if n.d == nil && env.visibility[0] == "module_function"
        rm.visibility = "private"
        publish_module_method(target_cls, n.a, rm)
      @method_epoch += 1
      method_hook(target_cls, "method_added", n.a, env, n)
      @symbols.intern(n.a)
    when :class_def
      ns = resolve_const_parent(n.a, env)
      parent_m = ns[0]
      leaf = ns[1]
      sup = n.b != nil ? eval_node(n.b, env) : nil
      check_superclass(sup) if n.b != nil
      cls = nil
      @names.load(parent_m, leaf) if parent_m.autoloads.has_key?(leaf)
      if parent_m.constants.has_key?(leaf)
        existing = parent_m.constants[leaf]
        raise_exc("TypeError", leaf + " is not a class") if !existing.is_a?(RbClass)
        if sup != nil && existing.superclass != sup
          raise_exc("TypeError", "superclass mismatch for class " + leaf)
        cls = existing
      else
        full_nm = @names.path(parent_m, leaf)
        cls = RbClass.new(full_nm, sup == nil ? @c_object : sup)
        @names.assign(parent_m, leaf, cls, n)
        if lookup_method_on(cls.superclass, "inherited") != nil
          call_method(cls.superclass, "inherited", [cls], RB_EMPTY_KW, nil, env)
      nc = env.cref == nil ? [cls] : env.cref + [cls]
      cenv = RbEnv.new(nil, cls, nil, 0, nc)
      cenv.activated = env.activated
      cenv.real_path = env.real_path
      class_body(n, n.c, cenv)
    when :singleton_class
      obj = eval_node(n.a, env)
      sc = singleton_class_of(obj)
      nc = env.cref == nil ? [sc] : env.cref + [sc]
      cenv = RbEnv.new(nil, sc, nil, env.frame_id, nc)
      cenv.activated = env.activated
      cenv.real_path = env.real_path
      class_body(n, n.b, cenv)
    when :module_def
      ns = resolve_const_parent(n.a, env)
      parent_m = ns[0]
      leaf = ns[1]
      mod = nil
      @names.load(parent_m, leaf) if parent_m.autoloads.has_key?(leaf)
      if parent_m.constants.has_key?(leaf)
        existing = parent_m.constants[leaf]
        raise_exc("TypeError", leaf + " is not a module") if !existing.is_a?(RbModule) || existing.is_a?(RbClass)
        mod = existing
      else
        full_nm = @names.path(parent_m, leaf)
        mod = RbModule.new(full_nm)
        @names.assign(parent_m, leaf, mod, n)
      nc = env.cref == nil ? [mod] : env.cref + [mod]
      menv = RbEnv.new(nil, mod, nil, 0, nc)
      menv.activated = env.activated
      menv.real_path = env.real_path
      class_body(n, n.b, menv)
    when :end_hook
      key = wvalue_bits(n) ## int
      if !@end_hooks.has_key?(key)
        @end_hooks[key] = n
        eval_node(n.a, env)
      nil
    when :call, :safe_nav
      recv = n.a == nil ? env.self_obj : eval_node(n.a, env)
      return nil if n.kind == :safe_nav && recv == nil
      spec = n.c
      if @wire != nil && spec[3] != nil && spec[0].size == 0 && spec[1].size == 0 &&
         spec[2] == nil && @call_depth < 249 && !@tracing
        direct = @wire.literal(self, recv, n.b, spec[3], env)
        if direct != nil
          return direct if !direct.is_a?(RbBytecode)
          bn = spec[3]
          blk = RbProc.new(bn.a, bn.b, env, env.self_obj, false, nil, env.frame_id)
          blk.site = bn
          blk.bytecode = direct
          blk.bc_tried = true
          blk.batch_missed = true
          return call_at(n, recv, n.b, [], RB_EMPTY_KW, blk, env, true)
      has_fwd = false
      pos = spec[0] ## array
      index = 0
      while index < pos.size
        an = pos[index]
        has_fwd = true if an.is_a?(RbNode) && an.kind == :arg_forward
        index += 1
      args = eval_pos_args(spec[0], env)
      kw = eval_call_kw(spec[1], args, env, spec[0])
      if has_fwd && env.has?("__fwd_kw__")
        fkw = env.get("__fwd_kw__")
        if fkw != nil && fkw.size > 0
          kw = {} if kw == RB_EMPTY_KW
          fkw.each ->(fk, fv) kw[fk] = fv if !kw.has_key?(fk)
      blk = nil
      if spec[3] != nil
        bn = spec[3]
        blk = RbProc.new(bn.a, bn.b, env, env.self_obj, false, nil, env.frame_id)
        blk.site = bn
      elsif spec[2] != nil
        blk = block_argument(eval_node(spec[2], env), env)
      elsif has_fwd && env.has?("__fwd_blk__")
        blk = env.get("__fwd_blk__")
      res_c = call_at(n, recv, n.b, args, kw, blk, env, spec[3] != nil)
      n.d == :assign_ret && args.size > 0 ? args[args.size - 1] : res_c
    when :super
      return eval_super(n, env, env.block) if n.b == nil
      blk = RbProc.new(n.b.a, n.b.b, env, env.self_obj, false, nil, env.frame_id)
      blk.site = n.b
      enter_block(blk)
      begin
        return eval_super(n, env, blk)
      rescue signal
        return signal.val if signal.is_a?(RbSignal) && signal.kind == :block_break && signal.target_id == blk.break_id
        raise signal
      ensure
        @active_frames.delete(blk.break_id)
    else
      nil

  -> eval_loop(n, env)
    case n.kind
    when :while
      skip_condition = n.d == true
      while true
        if !skip_condition
          c = eval_cond(n.a, env)
          break if n.c == true ? c : !c
        skip_condition = false
        @coverage.branch(n, 0) if @coverage.running
        begin
          eval_stmts(n.b, env)
        rescue sig
          if sig.is_a?(RbSignal)
            return sig.val if sig.kind == :loop_break
            next if sig.kind == :next
            if sig.kind == :redo
              skip_condition = true
              next
          raise sig
      nil
    when :for
      coll = eval_node(n.b, env)
      for_vars = n.a
      for_body = n.c
      for_fn = ->(pargs, pkw)
        if for_vars.size == 1
          assign_target(for_vars[0], pargs.size > 0 ? pargs[0] : nil, env)
        else
          arr = (pargs.size == 1 && pargs[0].is_a?(Array)) ? pargs[0] : pargs
          assign_multi(for_vars, arr, env)
        res = nil
        while true
          done = true
          begin
            res = eval_stmts(for_body, env)
          rescue sig
            if sig.is_a?(RbSignal)
              if sig.kind == :next
                res = sig.val
              elsif sig.kind == :redo
                done = false
              else
                raise sig
            else
              raise sig
          break if done
        res
      for_blk = RbProc.new([], nil, env, env.self_obj, false, for_fn, env.frame_id)
      begin
        call_method(coll, "each", [], RB_EMPTY_KW, for_blk, env)
      rescue sig
        return sig.val if sig.is_a?(RbSignal) && sig.kind == :loop_break
        raise sig
      coll

  -> block_argument(value, env)
    return value if value == nil || value.is_a?(RbProc)
    return symbol_proc(value, env) if value.is_a?(RbSym)
    type = class_of(value).name
    if lexical_method(value, "to_proc", env) == nil && !has_builtin_method?(value, "to_proc")
      raise_exc("TypeError", "no implicit conversion of " + type + " into Proc")
    proc = call_method(value, "to_proc", [], RB_EMPTY_KW, nil, env)
    if !proc.is_a?(RbProc)
      raise_exc("TypeError", "can't convert " + type + " to Proc (" + type + "#to_proc gives " + class_of(proc).name + ")")
    proc

  # Repeated underscore parameters have distinct slots even though
  # references to the name always read the first one.
  -> parameter_slot(params, index)
    param = params[index]
    name = param[1]
    return "__destruct_" + index.to_s if param[0] == :destruct
    if name.is_a?(String) && name.starts_with?("_")
      i = 0
      while i < index
        return "__repeat_" + index.to_s if params[i][1] == name
        i += 1
    name

  # Bare super reads the method frame at the point of the call, even
  # inside a block that shadows one of its parameters.
  -> super_arguments(env)
    frame = env
    while frame != nil && !frame.vars.has_key?("__super_owner__")
      frame = frame.parent
    if frame == nil || frame.trace_body == nil
      raise_exc("NoMethodError", "super called outside of method")
    method = frame.trace_body
    if method.is_closure
      raise_exc("RuntimeError", "implicit argument passing of super from method defined by define_method() is not supported. Specify all arguments explicitly.")
    args = []
    kw = {}
    i = 0
    while i < method.params.size
      param = method.params[i]
      name = parameter_slot(method.params, i)
      value = frame.get(name)
      case param[0]
      when :req, :opt, :destruct
        args.push(value)
      when :splat
        if value.is_a?(Array)
          args = args + value
        else
          args.push(value)
      when :kw_req, :kw_opt, :kw
        kw[param[1]] = value
      when :kw_splat
        if name != :nil
          hash = require_hash(value, env)
          hash.entries.each ->(pair) keyword_entry(args, kw, pair[0], pair[1])
      when :forward
        args = args + frame.get("__fwd_args__")
        kw = frame.get("__fwd_kw__")
      i += 1
    if method.definition.ruby2_kw && args.size > 0 && args.last.is_a?(RbHash) && args.last.ruby2_kw
      forwarded = args.pop()
      forwarded.entries.each ->(pair) keyword_entry(args, kw, pair[0], pair[1])
    [args, kw]

  -> eval_super(n, env, blk)
    # Resolve next method in ancestor chain past current owner
    cur_m = env.get("__super_owner__")
    cur_nm = env.get("__super_name__")
    raise_exc("NoMethodError", "super called outside of method") if cur_m == nil
    args = []
    kw = RB_EMPTY_KW
    if n.a == nil
      bound = super_arguments(env)
      args = bound[0]
      kw = bound[1]
    else
      args = eval_pos_args(n.a[0], env)
      kw = eval_call_kw(n.a[1], args, env, n.a[0])
      if n.a[2] != nil
        blk = block_argument(eval_node(n.a[2], env), env)
      if n.a[0].size > 0 && n.a[0].last.kind == :arg_forward
        kw = env.get("__fwd_kw__")
        blk = env.get("__fwd_blk__") if n.a[2] == nil && n.b == nil
    dispatch_super(env, cur_m, cur_nm, args, kw, blk)

  -> dispatch_super(env, cur_m, cur_nm, args, kw, blk)
    # A class may inherit its first singleton method before it has
    # defined any of its own. Its eigenclass still participates in super.
    singleton_class_of(env.self_obj) if env.self_obj.is_a?(RbClass) && env.self_obj.singleton_cls == nil
    anc = nil
    if (env.self_obj.is_a?(RbObject) || env.self_obj.is_a?(RbModule)) && env.self_obj.singleton_cls != nil
      sanc = env.self_obj.singleton_cls.ancestors()
      anc = sanc.include?(cur_m) ? sanc : class_of(env.self_obj).ancestors()
    else
      anc = class_of(env.self_obj).ancestors()
    # A module can supply an unbound method even to an object whose
    # own ancestor chain excludes it. Its super starts at that chain.
    found_cur = cur_m != nil && !cur_m.is_a?(RbClass) && !anc.include?(cur_m)
    if cur_m != nil && cur_m.refined_type != nil
      anc = cur_m.refined_type.ancestors()
      found_cur = true
    i = 0
    while i < anc.size
      if found_cur
        m = anc[i].methods[cur_nm]
        return invoke_rb_method(m, env.self_obj, args, kw, blk, env) if m != nil
      found_cur = true if anc[i] == cur_m
      i += 1
    if found_cur && env.self_obj.is_a?(RbModule) && cur_m != @c_module && cur_m != @c_class
      result = dispatch_builtin(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if found_cur && cur_m != @c_basic_object && RB_BASIC_PUBLIC.include?(cur_nm)
      result = dispatch_kernel_object(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if found_cur && cur_m != @c_kernel && (RB_KERNEL_PUBLIC.include?(cur_nm) || cur_nm == "load" || cur_nm == "require" || cur_nm == "require_relative")
      result = dispatch_kernel_object(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if cur_m != nil && cur_m.refined_type != nil
      result = dispatch_builtin(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if env.self_obj.is_a?(Integer) || env.self_obj.is_a?(Float)
      result = dispatch_numeric(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if env.self_obj.is_a?(Array) && cur_m != @c_array
      result = dispatch_array(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if env.self_obj.is_a?(RbString) && cur_m != @c_string
      result = dispatch_string(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if env.self_obj.is_a?(RbHash) && cur_m != @c_hash
      result = dispatch_hash(env.self_obj, cur_nm, args, kw, blk, env)
      return result[1] if result[0]
    if cur_nm == "exception" && env.self_obj.is_a?(RbException)
      return @errors.dispatch(env.self_obj, "exception", args, env)[1]
    if env.self_obj.is_a?(RbObject) && env.self_obj.klass.subclass_of?(@c_io)
      return @files.initialize_io(env.self_obj, args, kw, env) if cur_nm == "initialize"
      if env.self_obj.ivars.has_key?("__file__")
        result = @files.dispatch(env.self_obj, cur_nm, args, env, kw, blk)
        return result[1] if result[0]
    if cur_nm == "initialize" && env.self_obj.is_a?(RbObject) && env.self_obj.klass.subclass_of?(@c_stringio)
      return @string_streams.init(env.self_obj, args, kw, env)
    if cur_nm == "initialize" && env.self_obj.is_a?(RbObject) && env.self_obj.klass.subclass_of?(@c_thread)
      return @tasks.initialize_thread(env.self_obj, args, blk)
    if cur_nm == "initialize" && env.self_obj.is_a?(RbException)
      return @errors.initialize_exception(env.self_obj, args, env)
    if cur_nm == "initialize" && found_cur && anc.include?(@c_basic_object) && cur_m != @c_basic_object
      count = args.size + (kw.size == 0 ? 0 : 1)
      raise_exc("ArgumentError", "wrong number of arguments (given " + count.to_s + ", expected 0)") if count > 0
      return nil
    if cur_nm == "initialize_dup" || cur_nm == "initialize_clone"
      return call_method(env.self_obj, "initialize_copy", args, RB_EMPTY_KW, nil, env)
    return env.self_obj if cur_nm == "initialize_copy"
    if cur_nm == "method_missing" && args.size > 0
      missing_method(env.self_obj, rb_to_s(args[0]))
    raise_exc("NoMethodError", "super: no superclass method `" + cur_nm.to_s + "'")

  # -n and -p wrap only the main body. Keep one local scope and one set
  # of flip-flops across records, and use the guest's gets and print.
  -> enable_input_loop
    @input_loop = true
    @kernel_private = @kernel_private + ["chop", "chomp"] if !@kernel_private.include?("chop")

  -> input_program(stmts, env)
    hoist_locals(stmts, env)
    while true
      line = call_method(@main_obj, "gets", [], RB_EMPTY_KW, nil, env)
      break if !rb_truthy?(line)
      if @globals["$-l"]
        line = call_method(line, "chomp", [], RB_EMPTY_KW, nil, env)
      @globals["$_"] = line
      if @globals["$-a"]
        fields = @globals["$;"]
        @globals["$F"] = call_method(line, "split", fields == nil ? [] : [fields], RB_EMPTY_KW, nil, env)
      again = true
      while again
        again = false
        begin
          eval_stmts(stmts, env)
          call_method(@main_obj, "print", [@globals["$_"]], RB_EMPTY_KW, nil, env) if @globals["$-p"]
        rescue sig
          raise sig if !sig.is_a?(RbSignal)
          return sig.val if sig.kind == :break
          again = sig.kind == :redo
          raise sig if !again && sig.kind != :next
    nil

  -> negate(value, env)
    method = lexical_method(value, "!", env)
    return !rb_truthy?(value) if method == nil
    invoke_rb_method(method, value, [], RB_EMPTY_KW, nil)

  -> range_endpoint(node, env)
    return node.a == @globals["$."] if node != nil && node.kind == :int
    eval_cond(node, env)

  -> eval_cond(n, env)
    return false if n == nil
    if n.kind == :regex || n.kind == :dregex
      return rb_truthy?(@regexps.match(eval_node(n, env), "=~", [@globals["$_"]], nil, env))
    if n.kind == :range
      fid = wvalue_bits(n) ## int
      st = @flipflops.has_key?(fid) && @flipflops[fid] == true
      if !st
        if range_endpoint(n.a, env)
          @flipflops[fid] = true
          if n.c != true
            # Inclusive `..`: check right side immediately too
            @flipflops[fid] = false if range_endpoint(n.b, env)
          return true
        return false
      else
        @flipflops[fid] = false if range_endpoint(n.b, env)
        return true
    if n.kind == :not || (n.kind == :unary_op && n.a == "!")
      operand = n.kind == :not ? n.a : n.b
      return !eval_cond(operand, env) if operand.kind == :range
      return rb_truthy?(negate(eval_node(operand, env), env))
    if n.kind == :and
      return eval_cond(n.a, env) && eval_cond(n.b, env)
    if n.kind == :or
      return eval_cond(n.a, env) || eval_cond(n.b, env)
    rb_truthy?(eval_node(n, env))

  -> splat_values(value, env)
    return value if value.is_a?(Array)
    return [] if value == nil
    return @ranges.array(value, env) if value.is_a?(RbRange)
    if lookup_method_on(value, "respond_to?") != nil
      return [value] if !rb_truthy?(call_method(value, "respond_to?", [@symbols.intern("to_a"), true], RB_EMPTY_KW, nil, env))
    if lookup_method_on(value, "to_a") != nil || value.is_a?(RbHash) || value.is_a?(RbEnumerator) || value.is_a?(RbMatchData)
      ary = call_method(value, "to_a", [], RB_EMPTY_KW, nil, env)
      return ary if ary.is_a?(Array)
      if ary != nil
        type = class_of(value).name
        raise_exc("TypeError", "can't convert " + type + " to Array (" + type + "#to_a gives " + class_of(ary).name + ")")
    return [value]

  -> eval_pos_args(arg_nodes, env)
    out = []
    i = 0
    while i < arg_nodes.size
      an = arg_nodes[i]
      if an.is_a?(RbNode) && an.kind == :splat
        splat_values(eval_node(an.a, env), env).each ->(x) out.push(x)
      elsif an.is_a?(RbNode) && an.kind == :arg_forward
        fa = env.get("__fwd_args__")
        raise_exc("SyntaxError", "unexpected ...") if fa == nil
        fa.each ->(x) out.push(x)
      else
        out.push(eval_node(an, env))
      i += 1
    out

  -> pre_eval_mlhs(lhs, env)
    out = []
    i = 0
    while i < lhs.size
      t = lhs[i]
      if t.is_a?(RbNode) && t.kind == :mlhs_group
        out.push([:group, pre_eval_mlhs(t.a, env)])
      elsif t.is_a?(RbNode) && t.kind == :splat
        if t.a != nil && t.a.is_a?(RbNode) && (t.a.kind == :call || t.a.kind == :safe_nav)
          out.push([:splat_pre, pre_eval_target(t.a, env)])
        else
          out.push([:splat, t.a])
      elsif t.is_a?(RbNode) && t.kind == :const_path
        out.push([:const_path, t.a == nil ? @c_object : eval_node(t.a, env), t])
      elsif t.is_a?(RbNode) && (t.kind == :call || t.kind == :safe_nav)
        out.push([:pre, pre_eval_target(t, env)])
      else
        out.push([:raw, t])
      i += 1
    out

  -> pre_eval_target(t, env)
    recv = t.a == nil ? env.self_obj : eval_node(t.a, env)
    if t.kind == :safe_nav && recv == nil
      return [:skip, nil, nil, nil]
    if t.b == "[]"
      idx_args = eval_pos_args(t.c[0], env)
      return [:idx, recv, idx_args, nil]
    [:attr, recv, t.b + "=", nil]

  -> assign_pre_item(item, val, env)
    k = item[0]
    if k == :raw
      assign_target(item[1], val, env)
    elsif k == :const_path
      assign_constant(item[1], item[2], val)
    elsif k == :group
      sub_vals = try_array(val, env, true)
      assign_multi_pre(item[1], sub_vals == nil ? [val] : sub_vals, env)
    elsif k == :pre
      p = item[1]
      if p[0] == :idx
        call_method(p[1], "[]=", p[2] + [val], RB_EMPTY_KW, nil, env)
      elsif p[0] == :attr
        call_method(p[1], p[2], [val], RB_EMPTY_KW, nil, env)
    elsif k == :splat
      assign_target(item[1], val.is_a?(Array) ? val : [val], env) if item[1] != nil
    elsif k == :splat_pre
      p = item[1]
      av = val.is_a?(Array) ? val : [val]
      if p[0] == :idx
        call_method(p[1], "[]=", p[2] + [av], RB_EMPTY_KW, nil, env)
      elsif p[0] == :attr
        call_method(p[1], p[2], [av], RB_EMPTY_KW, nil, env)
    nil

  -> assign_multi_pre(pre_lhs, vals, env)
    splat_i = -1
    si = 0
    while si < pre_lhs.size
      splat_i = si if pre_lhs[si][0] == :splat || pre_lhs[si][0] == :splat_pre
      si += 1
    if splat_i < 0
      i = 0
      while i < pre_lhs.size
        assign_pre_item(pre_lhs[i], i < vals.size ? vals[i] : nil, env)
        i += 1
    else
      post_n = pre_lhs.size - 1 - splat_i
      i = 0
      while i < splat_i
        assign_pre_item(pre_lhs[i], i < vals.size ? vals[i] : nil, env)
        i += 1
      mid_end = vals.size - post_n
      mid_end = splat_i if mid_end < splat_i
      mid = []
      k = splat_i
      while k < mid_end
        mid.push(vals[k])
        k += 1
      assign_pre_item(pre_lhs[splat_i], mid, env)
      j = 0
      while j < post_n
        vi = mid_end + j
        assign_pre_item(pre_lhs[splat_i + 1 + j], vi < vals.size ? vals[vi] : nil, env)
        j += 1
    nil

  # The fast path uses native symbol names. As soon as a non-symbol
  # key appears, keep the complete ordered list in a fresh guest Hash.
  # Only the callee knows whether that Hash is positional or keyword.
  -> keyword_entry(args, kw, key, value)
    if packed_keywords?(args)
      args.last.set(key, value)
    elsif key.is_a?(RbSym)
      kw[key.name] = value
    else
      packed = RbHash.new(self)
      kw.each ->(k, v) packed.set(@symbols.intern(k), v)
      kw.keys.each ->(k) kw.delete(k)
      packed.keyword_args = true
      packed.set(key, value)
      args.push(packed)

  -> packed_keywords?(args)
    args.size > 0 && args.last.is_a?(RbHash) && args.last.keyword_args

  -> eval_call_kw(kw_pairs, args_out, env, positional)
    # Only a trailing splat promotes a marked Hash back to keywords.
    if kw_pairs.size == 0
      if args_out.size > 0 && args_out.last.is_a?(RbHash) && args_out.last.ruby2_kw && positional.size > 0 && positional.last.kind == :splat
        forwarded = args_out.pop()
        keys = {}
        forwarded.entries.each ->(pair) keyword_entry(args_out, keys, pair[0], pair[1])
        return keys
      return RB_EMPTY_KW
    out = {}
    kw_pairs.each ->(kp)
      if kp[0] == nil
        hv = eval_node(kp[1], env)
        hv = require_hash(hv, env) if hv != nil
        if hv.is_a?(RbHash)
          hv.entries.each ->(e) keyword_entry(args_out, out, e[0], e[1])
      elsif kp[0].is_a?(String)
        val = eval_node(kp[1], env)
        if packed_keywords?(args_out)
          args_out.last.set(@symbols.intern(kp[0]), val)
        else
          out[kp[0]] = val
      else
        key = eval_node(kp[0], env)
        keyword_entry(args_out, out, key, eval_node(kp[1], env))
    out

  -> assign_multi(lhs, vals, env)
    splat_i = -1
    si = 0
    while si < lhs.size
      splat_i = si if lhs[si].is_a?(RbNode) && lhs[si].kind == :splat
      si += 1
    if splat_i < 0
      i = 0
      while i < lhs.size
        assign_target(lhs[i], i < vals.size ? vals[i] : nil, env)
        i += 1
    else
      post_n = lhs.size - 1 - splat_i
      i = 0
      while i < splat_i
        assign_target(lhs[i], i < vals.size ? vals[i] : nil, env)
        i += 1
      mid_end = vals.size - post_n
      mid_end = splat_i if mid_end < splat_i
      mid = []
      k = splat_i
      while k < mid_end
        mid.push(vals[k])
        k += 1
      assign_target(lhs[splat_i].a, mid, env) if lhs[splat_i].a != nil
      j = 0
      while j < post_n
        vi = mid_end + j
        assign_target(lhs[splat_i + 1 + j], vi < vals.size ? vals[vi] : nil, env)
        j += 1
    nil

  -> read_assign_target_or_nil(t, env)
    return env.get(t.a) if t.kind == :var
    return nil if t.kind == :gvar && eval_defined(t, env) == nil
    if t.kind == :const_ref
      return nil if eval_defined(t, env) == nil
      return eval_node(t, env)
    eval_node(t, env)

  # Resolve the namespace before the RHS but check its type on write.
  -> assign_constant(base, t, val)
    raise_exc("TypeError", rb_to_s(base) + " is not a class/module") if !base.is_a?(RbModule)
    @names.assign(base, t.b, val, t)

  -> constant_receiver(t, env)
    base = t.a == nil ? @c_object : eval_node(t.a, env)
    raise_exc("TypeError", rb_to_s(base) + " is not a class/module") if !base.is_a?(RbModule)
    base

  -> read_assign_target(t, env)
    return env.get(t.a) if t.kind == :var
    return eval_node(t, env)

  -> read_global(name, env)
    gnm = @global_aliases.has_key?(name) ? @global_aliases[name] : name
    return process_id() if gnm == "$$"
    if gnm == "$="
      builtin_warning("$= is no longer effective", env)
      return false
    if gnm == "$<" || gnm == "$FILENAME"
      argf = @names.get(@c_object, "ARGF", env)
      return argf if gnm == "$<"
      return call_method(argf, "filename", [], RB_EMPTY_KW, nil, env)
    return env.match_cell[0] if gnm == "$~"
    return (env.match_cell[0] == nil ? nil : env.match_cell[0].last_capture()) if gnm == "$+"
    return (env.match_cell[0] == nil ? nil : env.match_cell[0].get_group(0)) if gnm == "$&"
    return (env.match_cell[0] == nil ? nil : env.match_cell[0].pre_match()) if gnm == "$`"
    return (env.match_cell[0] == nil ? nil : env.match_cell[0].post_match()) if gnm == "$'"
    return @last_exc if gnm == "$!"
    return @last_exc == nil ? nil : @last_exc.backtrace if gnm == "$@"
    if gnm.size >= 2 && gnm.byte_at(1) >= 49 && gnm.byte_at(1) <= 57
      gi = gnm.slice(1, gnm.size - 1).to_i
      return env.match_cell[0] == nil ? nil : env.match_cell[0].get_group(gi)
    if @globals["$VERBOSE"] == true && !@globals.has_key?(gnm) && gnm.size > 1 && gnm.byte_at(1) >= 65
      builtin_warning("global variable '" + name + "' not initialized", env)
    return @loader.extensions.read_hook(gnm, env) if @loader.extensions.global_hooks.has_key?(gnm)
    @globals[gnm]

  # Only ordinary globals can be written without dispatch. Aliases and
  # hooks may change independently of the method epoch.
  -> wire_global?(name)
    return false if name.size < 2 || name.byte_at(1) < 97 || name.byte_at(1) > 122
    return false if name == "$stdout" || name == "$stderr"
    !@global_aliases.has_key?(name) && !@variable_traces.has_key?(name) &&
      !@loader.extensions.global_hooks.has_key?(name)

  -> write_global(name, val, env)
    gnm = @global_aliases.has_key?(name) ? @global_aliases[name] : name
    if gnm == "$~"
      raise_exc("TypeError", "wrong argument type " + class_of(val).name + " (expected MatchData)") if val != nil && !val.is_a?(RbMatchData)
      env.match_cell[0] = val
      return val
    @loader.extensions.write_hook(gnm, val, env) if @loader.extensions.global_hooks.has_key?(gnm)
    @globals[gnm] = global_value(name, gnm, val, env)
    if @variable_traces.has_key?(gnm) && !@tracing_globals.has_key?(gnm)
      @tracing_globals[gnm] = true
      begin
        @variable_traces[gnm].dup().each ->(handler)
          if handler.is_a?(RbString)
            dispatch_kernel_object(env.self_obj, "eval", [handler], RB_EMPTY_KW, nil, env)
          else
            call_method(handler, "call", [val], RB_EMPTY_KW, nil, env)
      ensure
        @tracing_globals.delete(gnm)
    val

  -> global_value(name, key, value, env)
    if rb_capture_variable?(key) || RB_READ_ONLY_GLOBALS.include?(key)
      raise_exc("NameError", name + " is a read-only variable", nil, {"__name__" => @symbols.intern(name)})
    case key
    when "$@"
      raise_exc("ArgumentError", "$! not set") if @last_exc == nil
      @errors.set_trace(@last_exc, value)
    when "$stdout", "$stderr"
      if !rb_truthy?(call_method(value, "respond_to?", [@symbols.intern("write")], RB_EMPTY_KW, nil, env))
        raise_exc("TypeError", key + " must have write method, " + class_of(value).name + " given")
    when "$/", "$\\", "$,", "$;"
      if value != nil
        if key != "$;" && !value.is_a?(RbString)
          raise_exc("TypeError", "value of " + name + " must be String")
        if key == "$/" && (!value.frozen || value.klass != nil || value.ivars.size > 0)
          value = RbString.new(value.data, value.encoding, true)
        if @warnings["deprecated"] && @globals["$VERBOSE"] != nil
          @warning_handler.dispatch("warning: non-nil '" + name + "' is deprecated\n", RbSym.new("deprecated"))
    when "$." then return rb_to_int(value, env)
    when "$VERBOSE", "$DEBUG" then return value == nil ? nil : rb_truthy?(value)
    when "$0" then return @processes.title([value], env)
    when "$="
      builtin_warning("$= is no longer effective", env)
      return false
    value

  -> assign_target(t, val, env)
    return val if t == nil
    return env.set(t, val) if t.is_a?(String)
    case t.kind
    when :var
      env.set(t.a, val)
    when :ivar
      write_ivar(env.self_obj, t.a, val, t, env, nil)
    when :cvar
      class_var(cvar_scope(env), "class_variable_set", t.a, val)
    when :gvar
      write_global(t.a, val, env)
    when :const_ref
      parent_m = env.cref != nil && env.cref.size > 0 ? env.cref[env.cref.size - 1] : @c_object
      @names.assign(parent_m, t.a, val, t)
    when :const_path
      @names.assign(constant_receiver(t, env), t.b, val, t)
    when :splat
      assign_target(t.a, val.is_a?(Array) ? val : [val], env) if t.a != nil
      val
    when :mlhs_group
      sub_vals = try_array(val, env, true)
      assign_multi(t.a, sub_vals == nil ? [val] : sub_vals, env)
      val
    when :call, :safe_nav
      recv = t.a == nil ? env.self_obj : eval_node(t.a, env)
      return nil if t.kind == :safe_nav && recv == nil
      if t.b == "[]"
        args = eval_pos_args(t.c[0], env)
        args.push(val)
        call_method(recv, "[]=", args, {}, nil, env)
      else
        call_method(recv, t.b + "=", [val], {}, nil, env)
      val
    else
      val

  -> resolve_const_parent(cname, env)
    parts = cname.split("::")
    if parts.size == 1
      pm = env.cref != nil && env.cref.size > 0 ? env.cref[env.cref.size - 1] : @c_object
      return [pm, parts[0]]
    cur = nil
    si = 0
    if parts[0] == ""
      cur = @c_object
      si = 1
    else
      p0 = parts[0]
      if p0 == "nil"
        raise_exc("TypeError", "nil is not a class/module")
      elsif p0 == "self"
        cur = env.self_obj
      elsif p0.starts_with?("@")
        cur = read_ivar(env.self_obj, p0)
      elsif p0.size > 0 && p0.byte_at(0) >= 65 && p0.byte_at(0) <= 90
        cur = resolve_const(p0, env)
      else
        cur = env.has?(p0) ? env.get(p0) : call_method(env.self_obj, p0, [], RB_EMPTY_KW, nil, env)
      raise_exc("TypeError", rb_inspect(cur) + " is not a class/module") if !cur.is_a?(RbModule)
      si = 1
    while si < parts.size - 1
      pn = parts[si]
      cur = @names.get(cur, pn, env, true, true)
      raise_exc("TypeError", rb_inspect(cur) + " is not a class/module") if !cur.is_a?(RbModule)
      si += 1
    leaf = parts[parts.size - 1]
    @names.private_error(cur, leaf) if cur.private_constants.has_key?(leaf)
    [cur, leaf]

  -> defined_method?(receiver, name, env, implicit)
    method = lexical_method(receiver, name, env)
    if method != nil
      return !method.undefined && (implicit || method.visibility == "public")
    if @kernel_private.include?(name) && implicit && class_of(receiver).subclass_of?(@c_kernel)
      return true
    return true if has_builtin_method?(receiver, name)
    hook = lookup_method_on(receiver, "respond_to_missing?")
    hook != nil && !hook.undefined && rb_truthy?(invoke_rb_method(hook, receiver, [@symbols.intern(name), implicit], RB_EMPTY_KW, nil))

  -> eval_defined(n, env)
    return nil if n == nil
    case n.kind
    when :nil then return RbString.new("nil", RB_ENC_UTF8, true)
    when :bool then return RbString.new(n.a == true ? "true" : "false", RB_ENC_UTF8, true)
    when :self then return RbString.new("self", RB_ENC_UTF8, true)
    when :var
      return RbString.new("local-variable", RB_ENC_UTF8, true) if env.has?(n.a)
      return RbString.new("method", RB_ENC_UTF8, true) if defined_method?(env.self_obj, n.a, env, true)
      return nil
    when :ivar
      return ivars_for(env.self_obj).has_key?(n.a) ? RbString.new("instance-variable", RB_ENC_UTF8, true) : nil
    when :cvar
      scope = cvar_scope(env, true)
      owner = scope == nil ? nil : scope.cvar_owner(n.a)
      return owner == nil ? nil : RbString.new("class variable", RB_ENC_UTF8, true)
    when :gvar
      gnm = @global_aliases.has_key?(n.a) ? @global_aliases[n.a] : n.a
      if gnm == "$!" || gnm == "$~"
        return RbString.new("global-variable", RB_ENC_UTF8, true)
      if gnm == "$+"
        matched = env.match_cell[0] != nil && env.match_cell[0].last_capture() != nil
        return matched ? RbString.new("global-variable", RB_ENC_UTF8, true) : nil
      if gnm == "$&" || gnm == "$`" || gnm == "$'"
        return env.match_cell[0] != nil ? RbString.new("global-variable", RB_ENC_UTF8, true) : nil
      if gnm.size >= 2 && gnm.byte_at(1) >= 49 && gnm.byte_at(1) <= 57
        gi = gnm.slice(1, gnm.size - 1).to_i
        return (env.match_cell[0] != nil && env.match_cell[0].get_group(gi) != nil) ? RbString.new("global-variable", RB_ENC_UTF8, true) : nil
      return @globals.has_key?(gnm) ? RbString.new("global-variable", RB_ENC_UTF8, true) : nil
    when :const_ref
      if env.cref != nil
        ci = env.cref.size - 1
        while ci >= 0
          break if ci == 0 && env.cref[ci] == @c_object && env.cref.size > 1
          return RbString.new("constant", RB_ENC_UTF8, true) if @names.defined_here?(env.cref[ci], n.a)
          ci -= 1
      if env.cref != nil && env.cref.size > 0
        anc = env.cref[env.cref.size - 1].ancestors()
        i = 0
        while i < anc.size
          return RbString.new("constant", RB_ENC_UTF8, true) if @names.defined_here?(anc[i], n.a)
          i += 1
        return nil if env.cref.last.is_a?(RbClass)
      return @names.owner(@c_object, n.a) != nil ? RbString.new("constant", RB_ENC_UTF8, true) : nil
    when :const_path
      if n.a == nil
        root_owner = @names.owner(@c_object, n.b)
        return root_owner != nil && !root_owner.private_constants.has_key?(n.b) ? RbString.new("constant", RB_ENC_UTF8, true) : nil
      return nil if eval_defined(n.a, env) == nil
      begin
        base = eval_node(n.a, env)
        found = base.is_a?(RbModule) ? @names.qualified_owner(base, n.b) : nil
        return found != nil && !found.private_constants.has_key?(n.b) ? RbString.new("constant", RB_ENC_UTF8, true) : nil
      rescue e
        raise e if !e.is_a?(RbSignal) || e.kind != :raise
        return nil
    when :assign, :compound_assign, :multi_assign
      return RbString.new("assignment", RB_ENC_UTF8, true)
    when :yield
      return env.block != nil ? RbString.new("yield", RB_ENC_UTF8, true) : nil
    when :super
      cur_m = env.get("__super_owner__")
      cur_nm = env.get("__super_name__")
      return nil if cur_m == nil || cur_nm == nil
      anc = class_of(env.self_obj).ancestors()
      found_cur = false
      i = 0
      while i < anc.size
        if found_cur && anc[i].methods.has_key?(cur_nm)
          return anc[i].methods[cur_nm].undefined ? nil : RbString.new("super", RB_ENC_UTF8, true)
        found_cur = true if anc[i] == cur_m
        i += 1
      return nil
    when :call, :safe_nav
      if n.a != nil
        return nil if eval_defined(n.a, env) == nil
      spec = n.c
      if spec != nil
        i = 0
        while i < spec[0].size
          an = spec[0][i]
          an = an.a if an.is_a?(RbNode) && an.kind == :splat
          return nil if an != nil && eval_defined(an, env) == nil
          i += 1
      begin
        recv = n.a == nil ? env.self_obj : eval_node(n.a, env)
        return nil if n.kind == :safe_nav && recv == nil
        return RbString.new("method", RB_ENC_UTF8, true) if defined_method?(recv, n.b, env, n.a == nil)
        return nil
      rescue e
        raise e if !e.is_a?(RbSignal) || e.kind != :raise
        return nil
    when :not, :unary_op
      operand = n.kind == :not ? n.a : n.b
      return nil if eval_defined(operand, env) == nil
      begin
        eval_node(operand, env)
        return RbString.new("method", RB_ENC_UTF8, true)
      rescue e
        raise e if !e.is_a?(RbSignal) || e.kind != :raise
        return nil
    when :binary_op
      return nil if eval_defined(n.b, env) == nil || eval_defined(n.c, env) == nil
      begin
        l = eval_node(n.b, env)
        return RbString.new("method", RB_ENC_UTF8, true) if lookup_method_on(l, n.a) != nil || has_builtin_method?(l, n.a)
        return nil
      rescue e
        raise e if !e.is_a?(RbSignal) || e.kind != :raise
        return nil
    when :array
      i = 0
      while i < n.a.size
        el = n.a[i]
        el = el.a if el.is_a?(RbNode) && el.kind == :splat
        return nil if el != nil && eval_defined(el, env) == nil
        i += 1
      return RbString.new("expression", RB_ENC_UTF8, true)
    when :stmts, :begin
      return RbString.new("expression", RB_ENC_UTF8, true) if n.a == nil || n.a.size == 0
      return eval_defined(n.a[n.a.size - 1], env)
    else
      return RbString.new("expression", RB_ENC_UTF8, true)

  # Pattern matching (Ruby 3.0-4.0)
  -> pattern_responds?(val, name, env)
    if lookup_method_on(val, "respond_to?") != nil
      return rb_truthy?(call_method(val, "respond_to?", [@symbols.intern(name)], RB_EMPTY_KW, nil, env))
    return true if lexical_method(val, name, env) != nil
    return true if name == "deconstruct" && val.is_a?(Array)
    return true if name == "deconstruct_keys" && val.is_a?(RbHash)
    rb_truthy?(call_method(val, "respond_to?", [@symbols.intern(name)], RB_EMPTY_KW, nil, env))

  # Only deconstruct on the case subject is shared between arms.
  # deconstruct_keys receives a different set of requested keys per arm.
  -> match_pattern(pat, val, env, binds, cache = nil)
    if (pat.kind == :pat_array || pat.kind == :pat_hash) && pat.c != nil
      return false if !rb_truthy?(eval_case_eq(eval_node(pat.c, env), val, env))
    case pat.kind
    when :var
      return true if pat.a == "_"
      binds[pat.a] = val
      true
    when :pat_pin
      pv = pat.a.kind == :var && binds.has_key?(pat.a.a) ? binds[pat.a.a] : eval_node(pat.a, env)
      rb_truthy?(eval_case_eq(pv, val, env))
    when :pat_alt
      pat.a.each ->(alt)
        sub = binds.dup()
        if match_pattern(alt, val, env, sub, cache)
          sub.each ->(k, v) binds[k] = v
          return true
      false
    when :pat_as
      return false if !match_pattern(pat.a, val, env, binds, cache)
      binds[pat.b] = val
      true
    when :pat_array
      arr = nil
      if cache != nil && cache.size > 0
        arr = cache[0]
      else
        if pattern_responds?(val, "deconstruct", env)
          arr = call_method(val, "deconstruct", [], RB_EMPTY_KW, nil, env)
          raise_exc("TypeError", "deconstruct must return Array") if !arr.is_a?(Array)
        cache.push(arr) if cache != nil
      return false if arr == nil
      pats = pat.a
      splat_indices = []
      i = 0
      while i < pats.size
        splat_indices.push(i) if pats[i].is_a?(RbNode) && pats[i].kind == :splat
        i += 1
      # Ruby 3.0+ Find Pattern: `[*pre, mid..., *post]` (2 splats: first & last)
      if splat_indices.size == 2 && splat_indices[0] == 0 && splat_indices[1] == pats.size - 1
        mid_pats = pats.slice(1, pats.size - 2)
        mlen = mid_pats.size
        return false if arr.size < mlen
        start = 0
        while start + mlen <= arr.size
          sub_binds = binds.dup()
          ok = true
          j = 0
          while j < mlen
            if !match_pattern(mid_pats[j], arr[start + j], env, sub_binds)
              ok = false
              break
            j += 1
          if ok
            pre_nm = pats[0].a
            post_nm = pats[pats.size - 1].a
            binds[pre_nm] = arr.slice(0, start).dup() if pre_nm.is_a?(String) && pre_nm != "_"
            sub_binds.each ->(k, v) binds[k] = v
            binds[post_nm] = arr.slice(start + mlen, arr.size - start - mlen).dup() if post_nm.is_a?(String) && post_nm != "_"
            return true
          start += 1
        return false
      si = splat_indices.size == 1 ? splat_indices[0] : -1
      if si < 0
        return false if arr.size != pats.size
        i = 0
        while i < pats.size
          return false if !match_pattern(pats[i], arr[i], env, binds)
          i += 1
        return true
      post = pats.size - 1 - si
      return false if arr.size < si + post
      i = 0
      while i < si
        return false if !match_pattern(pats[i], arr[i], env, binds)
        i += 1
      mid_end = arr.size - post
      mid = []
      k = si
      while k < mid_end
        mid.push(arr[k])
        k += 1
      binds[pats[si].a] = mid if pats[si].a.is_a?(String) && pats[si].a != "_"
      j = 0
      while j < post
        return false if !match_pattern(pats[si + 1 + j], arr[mid_end + j], env, binds)
        j += 1
      true
    when :pat_hash
      return false if !pattern_responds?(val, "deconstruct_keys", env)
      req_keys = nil
      if pat.b == nil || pat.b == "_"
        req_keys = pat.a.map ->(pp) @symbols.intern(pp[0])
      hv = call_method(val, "deconstruct_keys", [req_keys], RB_EMPTY_KW, nil, env)
      raise_exc("TypeError", "deconstruct_keys must return Hash") if !hv.is_a?(RbHash)
      return hv.size == 0 if pat.a.size == 0 && pat.b == nil
      used = {}
      i = 0
      while i < pat.a.size
        kstr = pat.a[i][0]
        ksym = RbSym.new(kstr)
        return false if !hv.has_key?(ksym)
        used[kstr] = true
        return false if !match_pattern(pat.a[i][1], hv.get(ksym), env, binds)
        i += 1
      if pat.b == :nil
        return false if hv.size != used.size
      elsif pat.b != nil && pat.b != "_"
        rest = RbHash.new(self)
        hv.entries.each ->(e)
          rest.set(e[0], e[1]) if !e[0].is_a?(RbSym) || !used.has_key?(e[0].name)
        binds[pat.b] = rest
      true
    else
      pv = eval_node(pat, env)
      rb_truthy?(eval_case_eq(pv, val, env))

  -> kind_of_module?(obj, mod)
    # Higher-order singleton classes are created lazily.
    if obj.is_a?(RbClass) && mod.is_a?(RbClass) && mod.attached != nil
      return singleton_class_of(obj).subclass_of?(mod)
    root = lookup_class(obj)
    root = @c_class if root == obj && obj.is_a?(RbClass)
    root.subclass_of?(mod)

  -> eval_case_eq(pat, val, env)
    if pat.is_a?(RbModule) && lexical_method(pat, "===", env) != nil
      return call_method(pat, "===", [val], RB_EMPTY_KW, nil, env)
    if pat.is_a?(RbObject) && (lookup_method_on(pat, "===") != nil || !class_of(pat).subclass_of?(@c_object))
      return call_method(pat, "===", [val], {}, nil, env)
    return kind_of_module?(val, pat) if pat.is_a?(RbModule)
    return @ranges.cover?(pat, val, env) if pat.is_a?(RbRange)
    if pat.is_a?(RbRegexp)
      if !val.is_a?(RbString) && !val.is_a?(RbSym)
        if lookup_method_on(val, "to_str") == nil
          env.match_cell[0] = nil
          return false
        val = require_string(val, env)
      md = pat.match_str(rb_to_s(val), 0, val.encoding, @regexps.timeout)
      env.match_cell[0] = md
      return md != nil
    if pat.is_a?(RbProc)
      return rb_truthy?(call_proc(pat, [val], {}))
    rb_identical?(pat, val) || rb_truthy?(eval_binop("==", pat, val, env))

  -> integer_bits(n, args, env)
    raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    pos = args[0]
    beginless = false
    if pos.is_a?(RbRange) && args.size == 1
      beginless = pos.lo == nil
      start = beginless ? 0 : rb_to_int(pos.lo, env)
      len = pos.hi == nil ? -1 : rb_to_int(pos.hi, env) - start + (pos.excl ? 0 : 1)
      len = -1 if len == 0 && !pos.excl
    else
      start = rb_to_int(pos, env)
      len = args.size == 1 ? 1 : rb_to_int(args[1], env)
    return 0 if len == 0 || (len > 0 && start <= -len)
    value = integer_shift(n, start, false, env)
    if len > 0 && (value < 0 || value.bit_length > len)
      value &= integer_shift(1, len, true, env) - 1
    if beginless && value != 0
      raise_exc("ArgumentError", 'The beginless range for Integer#[] results in infinity')
    value

  -> integer_shift(value, count, left, env)
    n = rb_to_int(count, env)
    n = -n if !left
    return value if n == 0 || value == 0
    if n < 0
      return value < 0 ? -1 : 0 if -n >= (value < 0 ? -value : value).bit_length
      return value >> -n
    raise_exc("RangeError", "shift width too big") if n > 0x7FFFFFFF
    value << n

  -> eval_binop(op, l, r, env, builtin = false, site = nil)
    if !builtin && env != nil && env.activated != nil
      refined = @refinements.find(lookup_class(l), op, env.activated)
      return invoke_rb_method(refined, l, [r], RB_EMPTY_KW, nil) if refined != nil
    if !builtin && ((l.is_a?(Integer) && cached_lookup(@c_integer, op) != nil) || (l.is_a?(Float) && cached_lookup(@c_float, op) != nil))
      return call_method(l, op, [r], RB_EMPTY_KW, nil, env)
    if !builtin && l.is_a?(RbString) && lookup_method_on(l, op) != nil
      return call_method(l, op, [r], RB_EMPTY_KW, nil, env)
    if !builtin && op == "<<" && l.is_a?(Array) && lookup_method_on(l, op) != nil
      return call_method(l, op, [r], RB_EMPTY_KW, nil, env)
    if l.is_a?(RbObject) && lookup_method_on(l, op) != nil
      return call_method(l, op, [r], RB_EMPTY_KW, nil, env)
    if op == "=="
      return call_method(l, op, [r], RB_EMPTY_KW, nil, env) if l.is_a?(RbException) || l.is_a?(Array) || (l.is_a?(RbObject) && l.klass == @c_process_status)
      return l.equal_range?(r, false, self) if l.is_a?(RbRange)
      if l.is_a?(RbString) && r.is_a?(RbObject) && lookup_method_on(r, "to_str") != nil
        return rb_truthy?(call_method(r, "==", [l], RB_EMPTY_KW, nil, env))
      if l.is_a?(RbObject) && class_of(l).subclass_of?(@c_comparable)
        return call_method(l, "==", [r], RB_EMPTY_KW, nil, env)
      if l.is_a?(RbComplex) && r.is_a?(RbObject) && @complex_methods.real?(r, env)
        return rb_eq?(l.imag, 0) && rb_truthy?(eval_binop("==", l.real, r, env))
      if (rb_step_number?(l) || l.is_a?(RbComplex)) && r.is_a?(RbObject) && lookup_method_on(r, "==") != nil
        return rb_truthy?(call_method(r, "==", [l], RB_EMPTY_KW, nil, env))
      if l.is_a?(Integer) && r.is_a?(RbObject) && r.klass == @c_process_status
        return l == r.ivars["__status_word__"]
      return rb_eq?(l, r)
    if op == "!="
      return !rb_truthy?(eval_binop("==", l, r, env))
    if op == "==="
      return eval_case_eq(l, r, env)
    if op == "<=>"
      return @arrays.compare(l, r, env) if l.is_a?(Array)
      c = rb_cmp(l, r)
      return c if c != nil
      return call_method(l, "<=>", [r], {}, nil, env)
    if op == "=~"
      if l.is_a?(RbRegexp)
        return call_method(l, "=~", [r], RB_EMPTY_KW, nil, env)
      if l.is_a?(RbString) || l.is_a?(RbSym)
        return call_method(l, "=~", [r], RB_EMPTY_KW, nil, env)
      return call_method(l, "=~", [r], RB_EMPTY_KW, nil, env) if l.is_a?(RbObject)
      return nil
    if op == "!~"
      return call_method(l, "!~", [r], RB_EMPTY_KW, nil, env)

    if l == nil || l == true || l == false
      return rb_truthy?(l) && rb_truthy?(r) if op == "&"
      return rb_truthy?(l) || rb_truthy?(r) if op == "|"
      return rb_truthy?(l) != rb_truthy?(r) if op == "^"
    if l.is_a?(Integer) && (op == "<<" || op == ">>")
      return integer_shift(l, r, op == "<<", env)
    if l.is_a?(Integer) && (op == "&" || op == "|" || op == "^") && rb_step_number?(r) && !r.is_a?(Integer)
      raise_exc("TypeError", class_of(r).name + " can't be coerced into Integer")
    # Numeric fast paths + coercion
    if (l.is_a?(Integer) || l.is_a?(Float) || l.is_a?(RbRational) || l.is_a?(RbComplex)) &&
       (r.is_a?(Integer) || r.is_a?(Float) || r.is_a?(RbRational) || r.is_a?(RbComplex))
      case op
      when "+" then return rb_num_add(l, r)
      when "-" then return rb_num_sub(l, r)
      when "*" then return rb_num_mul(l, r)
      when "/", "%"
        if l.is_a?(Integer) && r.is_a?(Integer)
          integer_zero_division(nil, nil, env, site, op) if r == 0 && site != nil
          return op == "/" ? rb_int_div(l, r) : rb_int_mod(l, r)
        return rb_num_div(l, r) if op == "/"
        return rb_div_parts(l, r)[1] if !l.is_a?(Float) && !r.is_a?(Float) && rb_step_number?(l) && rb_step_number?(r)
        return rb_float_mod(rb_to_f(l), rb_to_f(r), false)
      when "**" then return rb_num_pow(l, r)
      when "<", "<=", ">", ">="
        order = rb_cmp(l, r)
        return false if order == nil
        return op == "<" ? order < 0 : (op == "<=" ? order <= 0 : (op == ">" ? order > 0 : order >= 0))
      # A mixed block can leave native code here. A non-integer
      # receiver must use Ruby lookup, including method_missing.
      when "&" then return l & r if l.is_a?(Integer)
      when "|" then return l | r if l.is_a?(Integer)
      when "^" then return l ^ r if l.is_a?(Integer)

    # String & Array operators
    if l.is_a?(RbString)
      if op == "+"
        return join_strings(l, require_string(r, env))
      if op == "*"
        return @text.repeat(l, r, env)
      if op == "<<"
        l.check_mut!
        return append_string(l, r, false, env)
      if op == "<" || op == "<=" || op == ">" || op == ">="
        c = rb_cmp(l, r)
        comparison_error(l, r) if c == nil
        return op == "<" ? c < 0 : (op == "<=" ? c <= 0 : (op == ">" ? c > 0 : c >= 0))
      if op == "%"
        return string_format(l, r, env)
    if l.is_a?(Array)
      if op == "+" || op == "-" || op == "&" || op == "|" || op == "*"
        return call_method(l, op, [r], RB_EMPTY_KW, nil, env)
      if op == "<<"
        check_array_mutable(l)
        l.push(r)
        return l

    call_method(l, op, [r], {}, nil, env)

  -> convert_number(name, value, env)
    @numbers.convert(name, [value], RB_EMPTY_KW, env)

  -> string_format(fmt, value, env)
    vals = try_array(value, env)
    RbFormat.new(self, env, fmt, vals == nil ? [value] : vals).run()

  -> format_values(args, kw, env)
    raise_exc("ArgumentError", "too few arguments") if args.size == 0
    fmt = require_string(args[0], env)
    values = with_keyword_hash(args.slice(1, args.size - 1), kw)
    RbFormat.new(self, env, fmt, values).run()

  -> printf_to(io, args, kw, env)
    text = format_values(args, kw, env)
    call_method(io, "write", [text], RB_EMPTY_KW, nil, env)
    nil

  -> bind_params(params, args, kw, blk, target_env, def_env, check_arity = false)
    min_req = 0
    max_pos = 0
    has_splat = false
    has_fwd = false
    has_kw_any = false
    has_kw_splat = false
    has_kw_nil = false
    params.each ->(p)
      pk = p[0]
      if pk == :req || pk == :destruct
        min_req += 1
        max_pos += 1
      elsif pk == :opt
        target_env.vars[p[1]] = nil
        hoist_locals_node(p[2], target_env)
        max_pos += 1
      elsif pk == :splat
        has_splat = true
      elsif pk == :forward
        has_fwd = true
      elsif pk == :kw_req || pk == :kw_opt || pk == :kw
        target_env.vars[p[1]] = nil
        hoist_locals_node(p[2], target_env)
        has_kw_any = true
      elsif pk == :kw_splat
        if p[1] == :nil
          has_kw_nil = true
        else
          has_kw_splat = true
    packed = nil
    if packed_keywords?(args) && !has_fwd
      packed = args.last
      packed.keyword_args = false
      if has_kw_any || has_kw_splat || has_kw_nil
        args = args.slice(0, args.size - 1)
        named = {}
        packed.entries.each ->(pair)
          named[pair[0].name] = pair[1] if pair[0].is_a?(RbSym)
        kw.each ->(name, value)
          named[name] = value
          packed.set(@symbols.intern(name), value)
        kw = named
    if has_kw_nil && (kw.size > 0 || packed != nil)
      raise_exc("ArgumentError", "no keywords accepted")
    if !has_kw_any && !has_kw_splat && !has_fwd && kw.size > 0
      args = with_keyword_hash(args, kw)
      kw = RB_EMPTY_KW
    if check_arity && !has_fwd
      if args.size < min_req
        raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected " + min_req.to_s + (has_splat ? "+" : (max_pos > min_req ? ".." + max_pos.to_s : "")) + ")")
      if !has_splat && args.size > max_pos
        raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected " + min_req.to_s + (max_pos > min_req ? ".." + max_pos.to_s : "") + ")")
    # Ruby 3.4 implicit block parameter.
    if params.size == 0
      target_env.vars["__it_val__"] = args.size > 0 ? args[0] : nil
    # Reserve trailing required parameters before consuming optional
    # arguments, even when there is no rest parameter.
    optional_seen = false
    post_req = 0
    pi = 0
    while pi < params.size
      kind = params[pi][0]
      if kind == :splat || kind == :opt
        optional_seen = true
      elsif optional_seen && (kind == :req || kind == :destruct)
        post_req += 1
      pi += 1
    ai = 0
    used_kw = kw.size > 0 || packed != nil ? {} : nil
    if has_kw_any
      missing = []
      params.each ->(param)
        missing.push(":" + param[1]) if param[0] == :kw_req && !kw.has_key?(param[1])
      if missing.size > 0
        prefix = missing.size == 1 ? "missing keyword: " : "missing keywords: "
        raise_exc("ArgumentError", prefix + missing.join(", "))
    slot = 0
    params.each ->(p)
      pk = p[0]
      pnm = parameter_slot(params, slot)
      slot += 1
      pd = p[2]
      if pk == :forward
        target_env.vars["__fwd_args__"] = args.slice(ai, args.size - ai)
        target_env.vars["__fwd_kw__"] = kw
        target_env.vars["__fwd_blk__"] = blk
        ai = args.size
      elsif pk == :req
        target_env.vars[pnm] = ai < args.size ? args[ai] : nil
        ai += 1
      elsif pk == :opt
        avail = args.size - ai - post_req
        if avail > 0
          target_env.vars[pnm] = args[ai]
          ai += 1
        else
          target_env.vars[pnm] = eval_node(pd, target_env)
      elsif pk == :splat
        take = args.size - ai - post_req
        take = 0 if take < 0
        rest = take > 0 ? args.slice(ai, take) : []
        target_env.vars[pnm] = rest.dup()
        ai += take
      elsif pk == :kw_req
        target_env.vars[pnm] = kw[pnm]
        used_kw[pnm] = true
      elsif pk == :kw_opt || pk == :kw
        if kw.has_key?(pnm)
          target_env.vars[pnm] = kw[pnm]
          used_kw[pnm] = true
        else
          target_env.vars[pnm] = pd != nil ? eval_node(pd, target_env) : nil
      elsif pk == :kw_splat
        rh = RbHash.new(self)
        if packed != nil
          packed.entries.each ->(pair)
            key = pair[0]
            rh.set(key, pair[1]) if !key.is_a?(RbSym) || !used_kw.has_key?(key.name)
        else
          kw.each ->(k, v) rh.set(@symbols.intern(k), v) if used_kw == nil || !used_kw.has_key?(k)
        target_env.vars[pnm] = rh if pnm != :nil
      elsif pk == :block
        target_env.vars[pnm] = blk
      elsif pk == :block_local
        target_env.vars[pnm] = nil
      elsif pk == :trailing_comma
        nil
      elsif pk == :destruct
        av = ai < args.size ? args[ai] : nil
        ai += 1
        target_env.vars[pnm] = av
        hoist_mlhs(p[1], target_env)
        converted = try_array(av, target_env, true)
        assign_multi(p[1], converted == nil ? [av] : converted, target_env)
    if has_kw_any && !has_kw_splat && !has_fwd && used_kw != nil
      unknown = []
      if packed != nil
        packed.entries.each ->(pair)
          key = pair[0]
          unknown.push(rb_inspect(key)) if !key.is_a?(RbSym) || !used_kw.has_key?(key.name)
      else
        kw.keys.each ->(key)
          unknown.push(":" + key) if !used_kw.has_key?(key)
      if unknown.size > 0
        prefix = unknown.size == 1 ? "unknown keyword: " : "unknown keywords: "
        raise_exc("ArgumentError", prefix + unknown.join(", "))
    nil

  -> symbol_proc(sym, env)
    pr = RbProc.new([[:req, nil], [:splat, nil]], nil, env, env.self_obj, true)
    pr.symbol_name = sym.name
    pr

  -> proc_scope(procedure, fid, task_entry)
    pr = procedure ## RbProc
    outer = pr.env ## RbEnv
    penv = RbEnv.new(outer, pr.self_obj, outer.block, fid, outer.cref, outer.def_target, !task_entry)
    penv.break_id = pr.break_id if !pr.is_lambda
    penv.activated = pr.activated
    penv.visibility = outer.visibility if task_entry
    penv.trace_body = pr.definition
    penv.trace_proc = pr
    penv

  -> call_proc(pr, args, kw = {}, blk = nil, task_entry = false)
    raise_exc("LocalJumpError", "no block given") if pr == nil
    if pr.symbol_name != nil
      raise_exc("ArgumentError", "no receiver given") if args.size == 0
      return public_call(args[0], pr.symbol_name, args.slice(1, args.size - 1), kw, blk, pr.env)
    if pr.bound_method != nil
      return call_method(pr.bound_method, "call", args, kw, blk, pr.env)
    return pr.adapter.invoke(args, kw, blk) if pr.adapter != nil
    if pr.native_fn.is_a?(RbExtensionProc)
      return pr.native_fn.invoke(with_keyword_hash(args, kw), kw, blk)
    return pr.native_fn.call(args, kw) if pr.native_fn != nil
    raise_exc("SystemStackError", "stack level too deep") if @call_depth >= 250
    # Ordinary blocks need not call a hot method to become hot themselves.
    # Complex argument binding, lambdas and task roots stay on the AST.
    if @wire != nil && !task_entry && !pr.is_lambda && blk == nil && kw.size == 0 &&
       args.size <= 1 && pr.params.size == args.size && !packed_keywords?(args)
      if !pr.bc_tried
        pr.block_hits += 1
        warm_block(pr) if pr.block_hits >= 8
      if pr.bytecode != nil && !pr.bytecode.needs_scope && pr.activated == nil && wire_enabled?(pr.env)
        @wire.block_entries += 1
        if args.size == 1
          value = @wire.block_value(self, pr.bytecode, args[0])
          return value if value != nil
        return exec_bytecode(pr.bytecode, pr.self_obj, args.size == 0 ? nil : args[0], pr)
    @call_depth += 1
    fid = pr.def_frame_id
    if pr.is_lambda
      @next_frame_id += 1
      fid = @next_frame_id
      @active_frames[fid] = true
    penv = proc_scope(pr, fid, task_entry)
    # Ruby block auto-unpacking: only count positional params (:req/:opt/:destruct/:splat) + trailing comma!
    begin
      if !pr.is_lambda && args.size == 1
        pos_n = 0
        has_tc = false
        pr.params.each ->(pp)
          pk = pp[0]
          pos_n += 1 if pk == :req || pk == :opt || pk == :destruct || pk == :splat
          has_tc = true if pk == :trailing_comma
        if pos_n > 1 || has_tc
          expanded = try_array(args[0], pr.env, true)
          args = expanded if expanded != nil
      if pr.definition.ruby2_kw && (kw.size > 0 || packed_keywords?(args))
        args = with_keyword_hash(args, kw)
        args.last.ruby2_kw = true
        kw = RB_EMPTY_KW
      bind_params(pr.params, args, kw, blk, penv, pr.env, pr.is_lambda)
      hoist_locals(pr.body, penv)
      @tracepoints.emit("b_call", pr.site, penv) if @tracing
      while true
        begin
          result = eval_stmts(pr.body, penv)
          @tracepoints.emit("b_return", pr.site, penv, result) if @tracing
          return result
        rescue sig
          if sig.is_a?(RbSignal)
            if sig.kind == :next || (sig.kind == :break && pr.is_lambda)
              @tracepoints.emit("b_return", pr.site, penv, sig.val) if @tracing
              return sig.val
            if sig.kind == :return
              @tracepoints.emit("b_return", sig.trace_site, penv, sig.val) if @tracing
              return sig.val if pr.is_lambda && sig.target_id == fid
              raise_exc("LocalJumpError", "unexpected return", nil, {"__reason__" => RbSym.new("return"), "__value__" => sig.val}) if sig.target_id == 0 || !@active_frames.has_key?(sig.target_id)
            next if sig.kind == :redo
          raise sig
    ensure
      @active_frames.delete(fid) if pr.is_lambda
      @call_depth -= 1

  # One yielded value, no argument destructuring or non-local jumps.
  # An ordinary times block can ignore its index.
  -> iteration_bytecode(blk, promoted = false)
    return nil if @tracing || @coverage.running || blk == nil || blk.body == nil || @max_steps > 0
    return nil if blk.params.size != 1 && !(promoted && blk.params.size == 0)
    if !blk.bc_tried
      blk.bc_tried = true
      if @wire != nil && blk.activated == nil && blk.native_fn == nil
        blk.bytecode = @wire.block_code(blk, promoted && blk.env.block != nil)
      else
        blk.bytecode = rb_compile_block_bytecode(blk)
    blk.bytecode

  -> warm_block(procedure)
    blk = procedure ## RbProc
    return nil if blk.is_lambda || blk.adapter != nil || blk.bound_method != nil || blk.symbol_name != nil
    return nil if blk.env == nil || blk.activated != nil || !wire_enabled?(blk.env)
    bc = iteration_bytecode(blk, true) ## RbBytecode
    return nil if bc == nil || bc.needs_scope
    bc

  # A native call can promote a simple yield before the ordinary
  # invocation threshold. Both paths keep the lexical block frame.
  -> yield_block(procedure, args)
    pr = procedure ## RbProc
    return call_proc(pr, args) if pr.params == nil || pr.params.size != args.size || packed_keywords?(args)
    if pr.bytecode != nil && @call_depth < 250
      code = warm_block(pr)
      if code != nil
        @wire.yields += 1
        if args.size == 1
          value = @wire.block_value(self, code, args[0])
          return value if value != nil
        return exec_bytecode(code, pr.self_obj, args.size == 0 ? nil : args[0], pr)
    calls = @wire.calls
    result = call_proc(pr, args)
    warm_block(pr) if !pr.bc_tried && @wire.calls > calls
    result

  -> run_times(recv, blk, context)
    # Watch through the callee's warmup window. A tiny loop can
    # start returning natively well after its third invocation.
    batch = context ## RbWireBatch
    pr = blk ## RbProc
    calls = batch != nil && recv > 1 ? @wire.calls : nil
    limit = calls != nil ? @wire.warmup_limit : 0
    code = calls != nil && recv >= 32 ? warm_block(pr) : nil
    if calls != nil && recv >= 8 && recv < 32 && pr.params != nil && pr.params.size == 0 && @call_depth < 249
      short = warm_block(pr)
      if short != nil && short.copy_plan != nil && !pr.batch_missed && @wire.copy_batch?(self, short, pr.env, recv, nil)
        return [true, recv]
    if code != nil
      @wire.blocks += 1
      return [true, recv] if !pr.batch_missed && @call_depth < 249 && @wire.block_batch?(self, code, pr.env, 0, recv)
    i = 0
    while i < recv
      if @max_steps > 0
        @steps += 1
        raise_exc("RuntimeError", "step limit exceeded") if @steps > @max_steps
      begin
        batch.left = recv - i if batch != nil
        if calls != nil && i > 0
          if @wire.calls > calls
            if code == nil
              code = warm_block(pr)
              @wire.blocks += 1 if code != nil
            if code != nil && wire_enabled?(pr.env)
              if @call_depth < 249 && recv - i >= 32 && @wire.block_batch?(self, code, pr.env, i, recv)
                return [true, recv]
              if @call_depth < 250 && recv - i > 1 && @wire.reduce_times?(self, code, pr.env, pr.self_obj, recv - i)
                return [true, recv]
            calls = nil
          elsif i == limit
            calls = nil
        if code != nil && @call_depth < 250 && wire_enabled?(pr.env)
          exec_bytecode(code, pr.self_obj, i, pr)
        else
          call_proc(blk, [i])
      rescue sig
        return [true, sig.val] if sig.is_a?(RbSignal) && sig.kind == :break
        raise sig
      i += 1
    [true, recv]

  -> bytecode_scope(bc, recv)
    scope = RbEnv.new(nil, recv, nil, 0, bc.def_env == nil ? [bc.owner] : bc.def_env.cref)
    scope.real_path = bc.def_env.real_path if bc.def_env != nil
    scope.vars["__super_owner__"] = bc.owner
    scope.vars["__super_name__"] = bc.name
    scope.vars["__callee_name__"] = bc.callee
    scope

  -> reserve_registers(count)
    fp = @stack_top ## i64
    stk = @reg_stack ## array
    limit = fp + (count ## i64)
    raise_exc("SystemStackError", "stack level too deep") if limit > stk.size
    @stack_top = limit
    fp

  # Rescue regions handle raises within bytecode. Other nonlocal exits
  # unwind to the entry from the AST or a builtin, including reentry.
  -> exec_bytecode(code, recv, args, block = nil, method_env = nil)
    bc = code ## RbBytecode
    fp = reserve_registers(bc.frame_size) ## i64
    stk = @reg_stack ## array
    trace = @trace ## RbBacktrace
    depth = trace.depth
    names = bc.local_names ## array
    is_top = bc.def_env == nil && block == nil
    env = is_top ? @top_env : bc.def_env
    env = bytecode_scope(bc, recv) if !is_top && bc.needs_scope && method_env == nil
    env = method_env if method_env != nil
    arity = bc.arity ## i64
    i = 0 ## i64
    if block != nil
      # args holds the yielded index. Keep the lexical parent and trace
      # depth of a normal Ruby block even when a native guard fails.
      pr = block ## RbProc
      env = proc_scope(pr, pr.def_frame_id, false)
      stk[fp] = args if arity == 1
      i = arity
    elsif arity > 0
      values = args ## array
      while i < arity
        stk[fp + i] = values[i]
        i += 1
    # A whole native method can return before local initialization and
    # unwind setup. On a miss go straight to bytecode, without retrying.
    direct = block == nil && @wire != nil && bc.wire_direct && wire_enabled?(env)
    if direct
      native = @wire.invoke(self, bc, recv, fp)
      if native != nil
        @stack_top = fp
        return native
    while i < names.size
      stk[fp + i] = is_top ? env.vars[names[i]] : nil
      i += 1
    # Guest GC scans the entire active register window. A cold frame
    # may have left references above this frame's named locals.
    limit = bc.frame_size ## i64
    while i < limit
      stk[fp + i] = nil
      i += 1
    # A block's locals must remain visible to local_variables and to
    # observers that start tracing during the yield.
    expose = is_top || ((block != nil || method_env != nil) && names.size > 0)
    env.bind_registers(bc, stk, fp) if expose
    @call_depth += 1 if block != nil
    begin
      if block == nil
        if direct
          bc.rescue_table == nil ? dispatch_frame(bc, recv, fp, env, nil, 0, nil, false) : run_table(bc, recv, fp, env, false)
        else
          run_method_frame(bc, recv, fp, env, false)
      else
        result = dispatch_frame(bc, recv, fp, env, nil, 0, nil, false)
        @tracepoints.emit("b_return", pr.site, env, result) if @tracing
        result
    rescue signal
      if trace.depth > depth && signal.is_a?(RbSignal) && signal.kind == :raise
        @errors.capture_trace(signal.exc)
      raise signal
    ensure
      @stack_top = fp
      trace.unwind_to(depth) if trace.depth > depth
      env.release_registers(names) if expose
      @call_depth -= 1 if block != nil

  # Normal returns retire one frame. On a signal exec_bytecode captures
  # the entire call chain before restoring the register and trace depths.
  # Native callbacks are outside the chain of direct register frames.
  -> run_direct(code, recv, offset, site, caller)
    result = enter_direct(code, recv, offset, site, caller, nil, true)
    raise result if result.is_a?(RbSignal)
    result

  -> enter_direct(code, recv, offset, site, caller, caller_code, propagate)
    bc = code ## RbBytecode
    stk = @reg_stack ## array
    start = offset ## i64
    fp = @stack_top ## i64
    limit = bc.frame_size ## i64
    top = fp + limit
    raise_exc("SystemStackError", "stack level too deep") if top > stk.size
    # The caller has already checked tracing, coverage and the lookup
    # epoch. Only bypass a frame if neither instruction can call Ruby.
    if bc.return_guard && @basic_integer_ops && wvalue_bits(@integer_epoch) == wvalue_bits(@method_epoch) &&
       !@scheduling && !@signals.armed
      words = bc.instructions ## i64[]
      value = stk[start + words[1]]
      if value.is_a?(Integer) && (words[0] == RB_OP_JGE_IMM ? value < words[2] : value <= words[2])
        return stk[start + words[5]]
    @stack_top = top
    # A compiled method starting at PC zero reads only its arguments.
    # Account for its stack budget, but borrow the caller's argument slots
    # until a guard needs a real Ruby frame and backtrace.
    direct = @wire != nil && bc.wire_direct
    if direct && wire_enabled?(bc.def_env)
      native = @wire.invoke(self, bc, recv, start)
      if native != nil
        @stack_top = fp
        return native
    trace = @trace ## RbBacktrace
    trace.enter_frame(site, bc.callee, caller, caller_code)
    rb_prepare_registers(stk, fp, start, bc.arity, limit)
    scoped = bc.needs_scope
    env = scoped ? bytecode_scope(bc, recv) : bc.def_env
    if direct || @wire == nil || bc.wire_hits < 0
      if !scoped || bc.rescue_table == nil
        # Never redirect through an ensure or an inner rescue.
        result = dispatch_frame(bc, recv, fp, env, nil, 0, nil, scoped ? true : propagate)
      else
        result = run_table(bc, recv, fp, env, true)
    else
      result = run_method_frame(bc, recv, fp, env, true)
    trace.leave()
    @stack_top = fp
    result

  -> method_bytecode(method)
    m = method ## RbMethod
    if !m.bc_tried
      m.bc_tried = true
      m.bytecode = rb_compile_method_bytecode(m)
    m.bytecode

  # A site's receiver syntax and arity are fixed. Non-public explicit
  # sends must go through call_at for the caller-dependent access checks.
  -> direct_target(receiver, name, argc, explicit, allow_accessor = false)
    m = lookup_method_on(receiver, name)
    return nil if m == nil || m.undefined
    return nil if explicit && m.visibility != "public"
    # Generated accessors have native bodies. WIRE lowers both kinds.
    # The VM can read a field directly after the same lookup checks.
    if m.native_fn != nil
      return allow_accessor && m.attr_ivar != nil && m.params.size == argc ? m : nil
    code = method_bytecode(m)
    code != nil && code.arity == argc ? code : nil

  -> lookup_class(recv)
    if recv.is_a?(RbModule) || recv.is_a?(RbObject)
      return recv.singleton_cls if recv.singleton_cls != nil
      # Class methods can be inherited from a superclass's eigenclass.
      return recv if recv.is_a?(RbClass)
    elsif @singleton_map.size > 0
      sc = @singleton_map[wvalue_bits(recv) ## int]
      return sc if sc != nil
    class_of(recv)

  # A single [] or size site can see several builtin classes. These opcodes
  # use ic_cls as a mask of classes with a successful lookup this epoch.
  # Subclasses, singleton methods and refinements still need a per-call check.
  -> builtin_at(code, pc, receiver, owner, op, env)
    scope = env ## RbEnv
    return false if @tracing || (scope != nil && scope.activated != nil)
    if wvalue_bits(owner) == wvalue_bits(@c_array)
      return false if @array_classes.has_key?(rb_array_key(receiver))
      flag = 1
    else
      # Avoid boxing a tagged address for a lookup in an empty table.
      return false if @singleton_map.size > 0 && @singleton_map.has_key?(wvalue_bits(receiver) ## int)
      if wvalue_bits(owner) == wvalue_bits(@c_string)
        str = receiver ## RbString
        klass = str.klass
        flag = 2
      else
        h = receiver ## RbHash
        klass = h.klass
        flag = 4
      return false if klass != nil && wvalue_bits(klass) != wvalue_bits(owner)
    bc = code ## RbBytecode
    epochs = bc.ic_epoch ## i64[]
    owners = bc.ic_cls ## array
    mask = epochs[pc] == @method_epoch ? owners[pc] : 0
    return true if (mask & flag) != 0
    cls = owner ## RbClass
    return false if cls.lookup_method(op) != nil
    epochs[pc] = @method_epoch
    owners[pc] = mask | flag
    true

  # singleton_class_of records arrays in @array_classes too. Checking
  # the untagged key here avoids boxing a full WValue as a BigInt.
  -> wire_array?(key, writes)
    return false if @array_classes.has_key?(key)
    return false if writes && @frozen_arrays.has_key?(key)
    true

  # $LOAD_PATH has a singleton class even in a fresh VM. Native code
  # compares each row with it. If other arrays acquired classes,
  # check their identities before entering the loop.
  -> plain_array_rows?(items)
    return true if @array_classes.size == 1 && @array_classes.has_key?(rb_array_key(@load_path))
    rows = items ## array
    i = 0
    while i < rows.size
      return false if @array_classes.has_key?(rb_array_key(rows[i]))
      i += 1
    true

  -> plain_array_copies?
    @extra_ivars.size == 0 && @finalizers.pending.size == 0 && !@space.tracing && builtin_array_dup?()

  -> wire_string?(value)
    str = value ## RbString
    singletons = @singleton_map ## hash
    (str.klass == nil || wvalue_bits(str.klass) == wvalue_bits(@c_string)) &&
      !singletons.has_key?(wvalue_bits(str) ## int)

  -> wire_hash?(value, writes)
    return false if !value.is_a?(RbHash)
    h = value ## RbHash
    return false if h.identity || h.default_proc != nil || h.keyword_args
    return false if h.klass != nil && wvalue_bits(h.klass) != wvalue_bits(@c_hash)
    return false if @singleton_map.has_key?(wvalue_bits(h) ## int)
    !writes || (!h.frozen && h.iterations == 0)

  -> wire_enabled?(env)
    coverage = @coverage ## RbCoverage
    signals = @signals ## RbSignals
    scope = env ## RbEnv
    !@tracing && !coverage.running && !@scheduling && !signals.armed &&
      @max_steps == 0 && (scope == nil || scope.activated == nil)

  # Blocks and producers enter run_frame directly. Keep the optional
  # compiler out of the bytecode dispatch loop and its register allocation.
  -> run_method_frame(code, recv, fp, env, propagate)
    bc = code ## RbBytecode
    if @wire != nil && bc.wire_hits >= 0 && bc.def_env != nil && wire_enabled?(env)
      entry = bc.wire_entry
      run_frame(bc, recv, fp, env, nil, 0, entry) if entry > 0
      # A constructor may have changed tracing, scheduling or lookup.
      if !bc.wire_partial && (entry == 0 || wire_enabled?(env))
        native = @wire.invoke(self, bc, recv, fp)
        return native if native != nil
      return run_regions(bc, recv, fp, env, entry) if bc.wire_partial
      return run_frame(bc, recv, fp, env, nil, entry) if entry > 0
    return run_table(bc, recv, fp, env, propagate) if bc.needs_scope && bc.rescue_table != nil
    dispatch_frame(bc, recv, fp, env, nil, 0, nil, propagate)

  # Regions are disjoint and ordered. A prefix can return, reach an
  # entry or branch over several entries. After a miss the VM starts
  # at this loop, preserving any earlier regions and setup exactly once.
  -> run_regions(code, recv, fp, env, entry)
    bc = code ## RbBytecode
    regions = bc.wire_regions ## array
    pc = entry ## i64
    i = 0 ## i64
    while i < regions.size
      region = regions[i] ## RbWireRegion
      i += 1
      first = region.first ## i64
      next if pc > first || region.rejected
      if pc < first
        outcome = run_frame(bc, recv, fp, env, nil, pc, first)
        return outcome[0] if outcome.is_a?(Array)
        pc = outcome ## i64
        next if pc != first
      # Setup can change lookup or tracing, or re-enter this method.
      break if !wire_enabled?(env)
      if !region.rejected
        resume = @wire.invoke_region(self, bc, recv, fp, region, env)
        if resume != nil
          pc = resume ## i64
    run_frame(bc, recv, fp, env, nil, pc)

  # The integer fast path bypasses call_at. Materialize the operation
  # and its caller only on failure, including after a native side exit.
  -> integer_zero_division(code, recv, env, site, name)
    if code != nil && code.def_env != nil && env == code.def_env
      @trace.enter_frame(site, name, recv, code)
    else
      @trace.enter(site, name, env)
    primitive = RbEnv.new()
    primitive.vars["__super_owner__"] = @c_integer
    primitive.vars["__super_name__"] = name
    @trace.enter(site, nil, primitive)
    begin
      raise_exc("ZeroDivisionError", "divided by 0")
    ensure
      @trace.leave()
      @trace.leave()

  # One host boundary per uninterrupted run, even for a loop containing
  # many protected expressions. No interval search on normal dispatch.
  -> run_table(bc, recv, fp, env, propagate)
    cursor = RbRescueCursor.new(bc, env, fp)
    top = @stack_top
    depth = @trace.depth
    first = 0
    while true
      begin
        outcome = dispatch_frame(bc, recv, fp, env, nil, first, nil, cursor)
        return outcome if !outcome.is_a?(RbSignal)
      rescue signal
        raise signal if !signal.is_a?(RbSignal) || signal.kind != :raise
        @errors.capture_trace(signal.exc)
        @stack_top = top
        @trace.unwind_to(depth)
        outcome = signal
      region = bc.rescue_table[cursor.pc]
      if region != nil && outcome.kind == :raise
        outcome = dispatch_rescue(bc, recv, fp, env, region, outcome)
        cursor.signal.exc = nil if cursor.signal != nil && outcome != cursor.signal
        if outcome == :retry
          first = region.first
          next
        return outcome[0] if outcome.is_a?(Array)
        if outcome.is_a?(Integer)
          first = outcome
          next
      return outcome if propagate
      raise outcome

  -> dispatch_rescue(bc, recv, fp, env, region, signal)
    exc = signal.exc
    if exc.klass == nil
      exc.klass = exception_class(exc.exc_class)
      @errors.attach(exc, @last_exc)
    previous = @last_exc
    @last_exc = exc
    begin
      run_handler(bc, recv, fp, env, region, signal)
    ensure
      @last_exc = previous

  # Only the protected interval catches a raise. Lookup, handler and
  # else code can raise into an enclosing interval. Direct calls share
  # the register stack, so reset both stacks before invoking Ruby again.
  -> run_protected(bc, recv, fp, env, region)
    top = @stack_top
    depth = @trace.depth
    while true
      begin
        outcome = dispatch_frame(bc, recv, fp, env, nil, region.first, region.stop, true)
        return outcome if !outcome.is_a?(RbSignal)
      rescue signal
        raise signal if !signal.is_a?(RbSignal) || signal.kind != :raise
        @errors.capture_trace(signal.exc)
        @stack_top = top
        @trace.unwind_to(depth)
        outcome = signal
      raise outcome if outcome.kind != :raise
      result = dispatch_rescue(bc, recv, fp, env, region, outcome)
      return result if result != :retry

  # A normal ensure preserves the pending exit. A return, jump or
  # exception in the cleanup itself supersedes it. Keep $! visible
  # during cleanup even for exceptions raised in a handler or else.
  -> run_ensured(bc, recv, fp, env, region)
    top = @stack_top
    depth = @trace.depth
    begin
      outcome = run_protected(bc, recv, fp, env, region)
      if region.otherwise != nil && outcome == region.otherwise
        outcome = dispatch_frame(bc, recv, fp, env, nil, region.otherwise, region.cleanup, true)
    rescue signal
      raise signal if !signal.is_a?(RbSignal)
      @errors.capture_trace(signal.exc) if signal.kind == :raise
      @stack_top = top
      @trace.unwind_to(depth)
      outcome = signal
    previous = @last_exc
    @last_exc = outcome.exc if outcome.is_a?(RbSignal) && outcome.kind == :raise
    begin
      final = dispatch_frame(bc, recv, fp, env, nil, region.cleanup, region.after, true)
    ensure
      @last_exc = previous
    final == :completed ? outcome : final

  -> run_handler(bc, recv, fp, env, region, signal)
    exc = signal.exc
    handlers = region.handlers
    index = 0
    while index < handlers.size
      handler = handlers[index]
      index += 1
      names = handler.names
      matched = names.size == 0 && exc.klass.subclass_of?(@c_standard_error)
      i = 0
      while i < names.size && !matched
        klass = resolve_const(names[i], env)
        raise_exc("TypeError", "class or module required for rescue clause") if !klass.is_a?(RbModule)
        # Constant resolution is dynamic. Only cache the absence of a
        # custom === on the actual module selected this time.
        if handler.default_match?(self, klass, env)
          matched = kind_of_module?(exc, klass)
        else
          matched = rb_truthy?(call_method(klass, "===", [exc], RB_EMPTY_KW, nil, env))
        i += 1
      if matched
        @reg_stack[fp + handler.slot] = exc if handler.slot >= 0
        @tracepoints.emit("rescue", handler.site, env, exc) if @tracing
        return dispatch_frame(bc, recv, fp, env, nil, handler.first, handler.stop, true)
    signal

  # Preserve the original raise site while preparing the exception.
  # Direct frames carry this internal signal back as a result. Only
  # crossing out of a protected chain needs a host-language throw.
  -> protected_raise(site, name, args, env)
    previous = env.call_site
    env.call_site = site
    @trace.enter(site, name, env)
    begin
      exc = @errors.prepare(args, RB_EMPTY_KW, env, @last_exc)
      RbSignal.new(:raise, nil, 0, exc)
    ensure
      @trace.leave()
      env.call_site = previous

  # Direct register calls and rescue ranges can propagate a pending
  # signal as a result. Convert it to a host throw only on exceptional
  # exits at the AST, block, producer or native continuation boundary.
  -> run_frame(code, recv, fp, env, producer, first = 0, stop = nil)
    dispatch_frame(code, recv, fp, env, producer, first, stop, false)

  -> dispatch_frame(code, recv, fp, env, producer, first, stop, propagate)
    bc = code ## RbBytecode
    fp_i = fp ## i64
    stk = (producer == nil ? @reg_stack : producer.registers) ## array
    sites = bc.sites ## array
    coverage = @coverage ## RbCoverage
    signals = @signals ## RbSignals
    space = @space ## RbObjectSpace
    instructions = bc.instructions ## i64[]
    consts = bc.consts ## array
    names = bc.names ## array
    aux = bc.aux ## array
    ic_ep = bc.ic_epoch ## i64[]
    ic_cls = bc.ic_cls ## array
    ic_code = bc.ic_code ## array
    nops = bc.nops ## i64
    if stop != nil
      nops = stop ## i64
    pc = first ## i64
    pc = producer.pc if producer != nil
    # Keep warmup accounting local. Publish it only on a complete
    # bytecode return, never from a callback or a suspended producer.
    backedges = 0 ## i64
    # Match the same complete frames as the backedge count. A cache
    # hit is a cheap bytecode send. Changing receivers instead benefit
    # from the two-target cache on the WIRE path.
    profile = bc.wire_profile
    profile = nil if profile != nil && (stop != nil || bc.wire_partial || bc.wire_work >= RB_WIRE_HOT_TRIPS)
    cursor = propagate ## RbRescueCursor
    has_table = wvalue_bits(propagate) != wvalue_bits(true) && wvalue_bits(propagate) != wvalue_bits(false) &&
                cursor.fp == fp
    relay = propagate ? propagate : true
    while pc < nops
      cursor.pc = pc if has_table
      polling = signals.armed || @scheduling
      @tasks.tick() if polling
      # Calls and task switches can reopen Integer between instructions.
      # Refresh the same guard used by the arithmetic and branch opcodes.
      # The cache stores the epoch itself. Compare its tagged word without
      # invoking generic numeric equality on every dispatch.
      if wvalue_bits(@integer_epoch) != wvalue_bits(@method_epoch)
        @basic_integer_ops = @c_integer.methods.size == 0 && @c_integer.prepends.size == 0
        @integer_epoch = @method_epoch
      if producer != nil && @max_steps > 0
        @steps += 1
        raise_exc("RuntimeError", "step limit exceeded") if @steps > @max_steps
      word = pc * 4
      op = instructions[word] ## i64
      a = instructions[word + 1] ## i64
      b = instructions[word + 2] ## i64
      c = instructions[word + 3] ## i64
      case op
      when RB_OP_PROTECT
        region = bc.rescues[a] ## RbRescueRegion
        if region.cleanup == nil
          outcome = run_protected(bc, recv, fp, env, region)
        else
          outcome = run_ensured(bc, recv, fp, env, region)
        if outcome.is_a?(RbSignal)
          return outcome if propagate
          raise outcome
        if outcome.is_a?(Array)
          return stop == nil ? outcome[0] : outcome
        pc = outcome ## i64
      when RB_OP_END_ENSURE
        return :completed
      when RB_OP_RETRY
        return :retry
      when RB_OP_RET
        # A bounded run otherwise returns the next PC. Wrap even a
        # Ruby nil or integer so it cannot be mistaken for that PC.
        return [stk[fp_i + a]] if stop != nil
        # The batch estimate uses both completed warmup calls, even
        # when the first already crossed the work threshold.
        if backedges > 0 && @wire != nil && (bc.wire_hits >= 0 || bc.yield_variants != nil) &&
           (bc.wire_work < RB_WIRE_HOT_TRIPS || (bc.simple_loop && bc.wire_hits == 2))
          bc.wire_work += backedges
        return stk[fp_i + a]
      when RB_OP_ENV_GET
        captured = env ## RbEnv
        stk[fp_i + a] = captured.get(names[b])
        pc += 1
      when RB_OP_ENV_SET
        captured = env ## RbEnv
        captured.set(names[b], stk[fp_i + a])
        pc += 1
      when RB_OP_YIELD
        # A promoted lexical yield already has its sole argument in
        # the register window. Do not allocate an array on every trip.
        if producer == nil && c == 1 && @call_depth < 250
          pr = env.block ## RbProc
          item = stk[fp_i + b]
          if pr != nil && pr.bytecode != nil && pr.bytecode.arity == 1 && !pr.is_lambda &&
             pr.activated == nil && !pr.bytecode.needs_scope && wire_enabled?(pr.env) &&
             !(item.is_a?(RbHash) && item.keyword_args)
            @wire.yields += 1
            value = @wire.block_value(self, pr.bytecode, item)
            if value == nil
              # The scalar kernel cannot observe a caller. On fallback
              # expose the yield site, just like a call from the AST.
              @trace.enter(sites[pc], "yield", env)
              value = exec_bytecode(pr.bytecode, pr.self_obj, item, pr)
              @trace.leave()
            stk[fp_i + a] = value
            pc += 1
            next
        items = []
        k = 0
        while k < c
          items.push(stk[fp_i + b + k])
          k += 1
        return producer.suspend(pc + 1, a, items, false) if producer != nil
        raise_exc("LocalJumpError", "no block given (yield)") if env.block == nil
        @trace.enter(sites[pc], "yield", env)
        stk[fp_i + a] = yield_block(env.block, items)
        @trace.leave()
        pc += 1
      when RB_OP_MOV
        stk[fp_i + a] = stk[fp_i + b]
        pc += 1
      when RB_OP_INT
        stk[fp_i + a] = b
        pc += 1
      when RB_OP_CONST
        stk[fp_i + a] = consts[b]
        pc += 1
      when RB_OP_NIL
        stk[fp_i + a] = nil
        pc += 1
      when RB_OP_BOOL
        stk[fp_i + a] = (b != 0)
        pc += 1
      when RB_OP_SELF
        stk[fp_i + a] = recv
        pc += 1
      when RB_OP_ADD
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? rb_int_add(v1, v2) : eval_binop("+", v1, v2, env)
        if space.tracing
          value = stk[fp_i + a]
          space.record(value, sites[pc], env) if value.is_a?(RbString) || value.is_a?(Array)
        pc += 1
      when RB_OP_SUB
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? rb_int_sub(v1, v2) : eval_binop("-", v1, v2, env)
        pc += 1
      when RB_OP_MUL
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? rb_int_mul(v1, v2) : eval_binop("*", v1, v2, env)
        pc += 1
      when RB_OP_MUL_ADD, RB_OP_MUL_IMM_ADD
        v1 = stk[fp_i + b]
        v2 = op == RB_OP_MUL_IMM_ADD ? c : stk[fp_i + c]
        if @basic_integer_ops && v1.is_a?(Integer) && v2.is_a?(Integer)
          # Keep the promoting product. Even two inline operands can
          # overflow i64. Read the addends only after writing the product.
          product = rb_int_mul(v1, v2)
          stk[fp_i + a] = product
          if !polling
            dst = instructions[word + 5] ## i64
            add_op = instructions[word + 4] ## i64
            if add_op == RB_OP_ADD
              left = stk[fp_i + instructions[word + 6]]
              right = stk[fp_i + instructions[word + 7]]
              if left.is_a?(Integer) && right.is_a?(Integer)
                stk[fp_i + dst] = rb_int_add(left, right)
                pc += 2
                next
            else
              # Both ADD_IMM and an overlapping ADD_BRANCH start here.
              stk[fp_i + dst] = rb_int_add(product, instructions[word + 7])
              pc += 2
              next
        else
          stk[fp_i + a] = eval_binop("*", v1, v2, env)
        pc += 1
      when RB_OP_DIV, RB_OP_MOD
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        if v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)
          if v2 == 0
            if propagate.is_a?(RbRescueCursor) && cursor.redirect?(self, @constants["ZeroDivisionError"], stk, true)
              return cursor.carry(nil) if !has_table
              pc = cursor.pc
              next
            integer_zero_division(bc, recv, env, sites[pc], op == RB_OP_DIV ? "/" : "%")
          stk[fp_i + a] = op == RB_OP_DIV ? rb_int_div(v1, v2) : rb_int_mod(v1, v2)
        else
          stk[fp_i + a] = eval_binop(op == RB_OP_DIV ? "/" : "%", v1, v2, env, false, sites[pc])
        pc += 1
      when RB_OP_ADD_IMM, RB_OP_ADD_BRANCH
        v1 = stk[fp_i + b]
        if v1.is_a?(Integer) && @basic_integer_ops
          # An inline integer has 48 signed bits and immediates have at
          # most 31. The sum fits i64 and the register store promotes it.
          if v1.is_a?(BigInt)
            stk[fp_i + a] = rb_int_add(v1, c)
          else
            updated = (v1 ## i64) + c
            stk[fp_i + a] = updated
            if op == RB_OP_ADD_BRANCH && !polling
              test = instructions[word + 4] ## i64
              bound = instructions[word + 6] ## i64
              if test == RB_OP_JLT || test == RB_OP_JLE
                limit = stk[fp_i + bound]
                if !limit.is_a?(Integer) || limit.is_a?(BigInt)
                  pc += 1
                  next
                bound = limit ## i64
              jump = (test == RB_OP_JLT || test == RB_OP_JLT_IMM) ? updated < bound : updated <= bound
              backedges += 1 if jump && instructions[word + 7] <= pc + 1
              pc = jump ? instructions[word + 7] : pc + 2
              next
        else
          stk[fp_i + a] = eval_binop("+", v1, c, env)
        pc += 1
      when RB_OP_SUB_IMM
        v1 = stk[fp_i + b]
        if v1.is_a?(Integer) && @basic_integer_ops
          stk[fp_i + a] = v1.is_a?(BigInt) ? rb_int_sub(v1, c) : ((v1 ## i64) - c)
        else
          stk[fp_i + a] = eval_binop("-", v1, c, env)
        pc += 1
      when RB_OP_MUL_IMM
        v1 = stk[fp_i + b]
        stk[fp_i + a] = v1.is_a?(Integer) && @basic_integer_ops ? rb_int_mul(v1, c) : eval_binop("*", v1, c, env)
        pc += 1
      when RB_OP_MOD_IMM
        v1 = stk[fp_i + b]
        if v1.is_a?(Integer) && @basic_integer_ops
          if v1.is_a?(BigInt)
            stk[fp_i + a] = rb_int_mod(v1, c)
          else
            # The compiler only emits MOD_IMM for positive divisors.
            rem = (v1 ## i64) % c
            stk[fp_i + a] = rem < 0 ? (rem + c) : rem
        else
          stk[fp_i + a] = eval_binop("%", v1, c, env)
        pc += 1
      when RB_OP_LT
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? (v1 < v2) : eval_binop("<", v1, v2, env)
        pc += 1
      when RB_OP_LE
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? (v1 <= v2) : eval_binop("<=", v1, v2, env)
        pc += 1
      when RB_OP_GT
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? (v1 > v2) : eval_binop(">", v1, v2, env)
        pc += 1
      when RB_OP_GE
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? (v1 >= v2) : eval_binop(">=", v1, v2, env)
        pc += 1
      when RB_OP_EQ
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? (v1 == v2) : eval_binop("==", v1, v2, env)
        pc += 1
      when RB_OP_NEQ
        v1 = stk[fp_i + b]
        v2 = stk[fp_i + c]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)) ? (v1 != v2) : eval_binop("!=", v1, v2, env)
        pc += 1
      when RB_OP_LT_IMM
        v1 = stk[fp_i + b]
        stk[fp_i + a] = v1.is_a?(Integer) && @basic_integer_ops ? (v1 < c) : eval_binop("<", v1, c, env)
        pc += 1
      when RB_OP_LE_IMM
        v1 = stk[fp_i + b]
        stk[fp_i + a] = v1.is_a?(Integer) && @basic_integer_ops ? (v1 <= c) : eval_binop("<=", v1, c, env)
        pc += 1
      when RB_OP_EQ_IMM
        v1 = stk[fp_i + b]
        stk[fp_i + a] = v1.is_a?(Integer) && @basic_integer_ops ? (v1 == c) : eval_binop("==", v1, c, env)
        pc += 1
      when RB_OP_NOT
        v1 = stk[fp_i + b]
        stk[fp_i + a] = negate(v1, env)
        pc += 1
      when RB_OP_POS
        v1 = stk[fp_i + b]
        if v1.is_a?(RbString) && builtin_at(bc, pc, v1, @c_string, "+@", env)
          str = v1 ## RbString
          stk[fp_i + a] = str.unary_plus()
        else
          stk[fp_i + a] = call_method(v1, "+@", [], RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_NEG
        v1 = stk[fp_i + b]
        stk[fp_i + a] = (v1.is_a?(Integer) && @basic_integer_ops || v1.is_a?(Float) && @c_float.methods.size == 0 && @c_float.prepends.size == 0) ? rb_negate(v1) : call_method(v1, "-@", [], RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_BIT_AND, RB_OP_BIT_AND_IMM
        v1 = stk[fp_i + b]
        v2 = op == RB_OP_BIT_AND_IMM ? c : stk[fp_i + c]
        stk[fp_i + a] = @basic_integer_ops && v1.is_a?(Integer) && v2.is_a?(Integer) ? (v1 & v2) : eval_binop("&", v1, v2, env)
        pc += 1
      when RB_OP_BIT_OR, RB_OP_BIT_OR_IMM
        v1 = stk[fp_i + b]
        v2 = op == RB_OP_BIT_OR_IMM ? c : stk[fp_i + c]
        stk[fp_i + a] = @basic_integer_ops && v1.is_a?(Integer) && v2.is_a?(Integer) ? (v1 | v2) : eval_binop("|", v1, v2, env)
        pc += 1
      when RB_OP_BIT_XOR, RB_OP_BIT_XOR_IMM
        v1 = stk[fp_i + b]
        v2 = op == RB_OP_BIT_XOR_IMM ? c : stk[fp_i + c]
        stk[fp_i + a] = @basic_integer_ops && v1.is_a?(Integer) && v2.is_a?(Integer) ? (v1 ^ v2) : eval_binop("^", v1, v2, env)
        pc += 1
      when RB_OP_SHL, RB_OP_SHL_LITERAL
        left = stk[fp_i + b]
        writer = left.is_a?(RbString) && builtin_at(bc, pc, left, @c_string, "<<", env)
        if op == RB_OP_SHL_LITERAL
          lit = sites[pc] ## RbNode
          if writer && !space.tracing
            str = left ## RbString
            # A chilled receiver can run a Ruby warning hook before the write.
            if str.chilled == nil && str.encoding == literal_encoding(lit.a, lit.c)
              str.check_mut!
              stk[fp_i + a] = str.append_bytes(lit.a)
              pc += 1
              next
          right = literal_string(lit.a, lit.c, lit.b, lit)
        else
          right = stk[fp_i + c]
        if producer != nil && producer.yielder != nil && left == producer.yielder
          return producer.suspend(pc + 1, a, [right], true)
        if @wire != nil && left.is_a?(Array) && builtin_at(bc, pc, left, @c_array, "<<", env)
          check_array_mutable(left)
          ary = left ## array
          ary.push(right)
          stk[fp_i + a] = left
        elsif writer
          str = left ## RbString
          str.check_mut!
          stk[fp_i + a] = append_string(str, right, false, env)
        else
          stk[fp_i + a] = eval_binop("<<", left, right, env)
        pc += 1
      when RB_OP_SHR
        stk[fp_i + a] = eval_binop(">>", stk[fp_i + b], stk[fp_i + c], env)
        pc += 1
      when RB_OP_JMP
        backedges += 1 if a <= pc
        pc = a
      when RB_OP_JMP_FALSE
        v1 = stk[fp_i + a]
        dest = (v1 == nil || v1 == false) ? b : pc + 1
        backedges += 1 if dest <= pc
        pc = dest
      when RB_OP_JMP_TRUE
        v1 = stk[fp_i + a]
        dest = (v1 != nil && v1 != false) ? b : pc + 1
        backedges += 1 if dest <= pc
        pc = dest
      when RB_OP_JGE, RB_OP_JLT
        v1 = stk[fp_i + a]
        v2 = stk[fp_i + b]
        if v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)
          taken = v1 < v2
        else
          taken = rb_truthy?(eval_binop("<", v1, v2, env))
        if op == RB_OP_JLT ? taken : !taken
          backedges += 1 if c <= pc
          pc = c
          next
        pc += 1
      when RB_OP_JGT, RB_OP_JLE
        v1 = stk[fp_i + a]
        v2 = stk[fp_i + b]
        if v1.is_a?(Integer) && @basic_integer_ops && v2.is_a?(Integer)
          taken = v1 <= v2
        else
          taken = rb_truthy?(eval_binop("<=", v1, v2, env))
        if op == RB_OP_JLE ? taken : !taken
          backedges += 1 if c <= pc
          pc = c
          next
        pc += 1
      when RB_OP_JGE_IMM, RB_OP_JLT_IMM
        v1 = stk[fp_i + a]
        if v1.is_a?(Integer) && @basic_integer_ops
          taken = v1 < b
        else
          taken = rb_truthy?(eval_binop("<", v1, b, env))
        if op == RB_OP_JLT_IMM ? taken : !taken
          backedges += 1 if c <= pc
          pc = c
          next
        pc += 1
      when RB_OP_JGT_IMM, RB_OP_JLE_IMM
        v1 = stk[fp_i + a]
        if v1.is_a?(Integer) && @basic_integer_ops
          taken = v1 <= b
        else
          taken = rb_truthy?(eval_binop("<=", v1, b, env))
        if op == RB_OP_JLE_IMM ? taken : !taken
          backedges += 1 if c <= pc
          pc = c
          next
        pc += 1
      when RB_OP_CALL_SELF, RB_OP_SEND
        explicit = op == RB_OP_SEND
        if explicit
          spec = aux[pc] ## array
          receiver = stk[fp_i + b]
          name = names[c]
          base = fp_i + spec[0] ## i64
          argc = spec[1] ## i64
        else
          receiver = recv
          name = names[b]
          base = fp_i + c
          argc = aux[pc] ## i64

        # A plain dup has no Ruby callback or visible iterator frame.
        # Keep the inline cache below dedicated to method targets.
        if explicit && name == "dup" && argc == 0 && @wire != nil && producer == nil &&
           receiver.is_a?(Array) && receiver.size >= 256 && wire_enabled?(env) && !@space.tracing &&
           wire_array?(rb_array_key(receiver), false) && builtin_array_dup?()
          stk[fp_i + a] = duplicate_plain_array(receiver)
          pc += 1
          next

        # Recheck dynamic state on every hit. A call can enable tracing,
        # start coverage, reopen a class or add a singleton method.
        target = nil
        scope = env ## RbEnv
        if producer == nil && !@tracing && !coverage.running && (scope == nil || scope.activated == nil)
          if receiver.is_a?(RbObject)
            obj = receiver ## RbObject
            cls = obj.singleton_cls == nil ? obj.klass : obj.singleton_cls
          else
            cls = lookup_class(receiver)
            # A class with no eigenclass shares its key with its instances.
            cls = nil if wvalue_bits(cls) == wvalue_bits(receiver)
          if cls != nil
            if ic_ep[pc] == @method_epoch && wvalue_bits(ic_cls[pc]) == wvalue_bits(cls)
              target = ic_code[pc]
              profile[pc] += 1 if profile != nil
            else
              target = direct_target(receiver, name, argc, explicit, argc == 0)
              ic_ep[pc] = @method_epoch
              ic_cls[pc] = cls
              ic_code[pc] = target
        if target != nil && argc > 0
          last = stk[base + argc - 1]
          target = nil if !last.is_a?(Integer) && last.is_a?(RbHash) && last.keyword_args
        if target.is_a?(RbMethod)
          stk[fp_i + a] = read_ivar(receiver, target.attr_ivar)
        elsif target != nil
          deferred = wvalue_bits(env) == wvalue_bits(bc.def_env)
          value = enter_direct(target, receiver, base, sites[pc], deferred ? recv : env, deferred ? bc : nil,
                               relay)
          if !value.is_a?(Integer) && value.is_a?(RbSignal)
            if has_table && wvalue_bits(value) == wvalue_bits(cursor.signal) && value.exc == nil
              pc = cursor.pc
              next
            return value if propagate
            raise value
          stk[fp_i + a] = value
        else
          # Trace readers allocate their own Ruby views but cannot
          # call Ruby once lookup has ruled out an override. A negative
          # direct-target cache alone would also admit complex methods.
          if explicit && argc == 0 && producer == nil && !@tracing && !coverage.running && !space.tracing
            if receiver.is_a?(RbException) && (name == "backtrace" || name == "backtrace_locations") &&
               lexical_method(receiver, name, env) == nil
              error = receiver ## RbException
              stk[fp_i + a] = name == "backtrace" ? error.backtrace : error.locations
              pc += 1
              next
            if receiver.is_a?(Array) && (name == "first" || name == "last") && lexical_method(receiver, name, env) == nil
              array = receiver ## array
              stk[fp_i + a] = array.size == 0 ? nil : array[name == "first" ? 0 : array.size - 1]
              pc += 1
              next
            if receiver.is_a?(RbTraceLocation) && lexical_method(receiver, name, env) == nil
              pair = @trace.dispatch(receiver, name)
              if pair[0]
                stk[fp_i + a] = pair[1]
                pc += 1
                next
          raising = !explicit && (name == "raise" || name == "fail") && !@tracing &&
                    !coverage.running && lexical_method(receiver, name, env) == nil
          if raising && argc == 2 && env.activated == nil && stk[base + 1].is_a?(RbString) &&
             @errors.plain_constructor?(stk[base])
            if propagate.is_a?(RbRescueCursor) && cursor.redirect?(self, stk[base], stk, @basic_integer_ops)
              return cursor.carry(nil) if !has_table
              pc = cursor.pc
              next
            # The arguments already occupy adjacent registers. Preserve
            # the call site without allocating an argument array or scope.
            deferred = wvalue_bits(env) == wvalue_bits(bc.def_env)
            @trace.enter_frame(sites[pc], name, deferred ? recv : env, deferred ? bc : nil)
            exc = @errors.plain_raise(stk[base], stk[base + 1], @last_exc)
            @trace.leave()
            return cursor.carry(exc) if propagate.is_a?(RbRescueCursor)
            signal = RbSignal.new(:raise, nil, 0, exc)
            return signal if propagate
            raise signal
          args = []
          k = 0
          while k < argc
            args.push(stk[base + k])
            k += 1
          if explicit && producer != nil && producer.yielder != nil && receiver == producer.yielder && (name == "yield" || name == "<<")
            raise_exc("ArgumentError", "wrong number of arguments") if name == "<<" && argc != 1
            return producer.suspend(pc + 1, a, args, name == "<<")
          env = bytecode_scope(bc, recv) if env == bc.def_env && bc.def_env != nil
          if raising
            signal = protected_raise(sites[pc], name, args, env)
            return signal if propagate
            raise signal
          stk[fp_i + a] = call_at(sites[pc], receiver, name, args, RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_HASH_NEW
        profile[pc] += 1 if profile != nil
        literal_hash = RbHash.new(self)
        literal_hash.insert_pairs(stk, fp_i + b, c)
        @space.record(literal_hash, sites[pc], env) if @space.tracing
        stk[fp_i + a] = literal_hash
        pc += 1
      when RB_OP_ARRAY_NEW
        arr = []
        k = 0
        while k < c
          arr.push(stk[fp_i + b + k])
          k += 1
        @space.record(arr, bc.sites[pc], env) if @space.tracing
        stk[fp_i + a] = arr
        pc += 1
      when RB_OP_IDX_GET
        arr = stk[fp_i + b]
        idx = stk[fp_i + c]
        if arr.is_a?(Array) && idx.is_a?(Integer) && idx >= RB_FIXNUM_MIN && idx <= RB_FIXNUM_MAX && builtin_at(bc, pc, arr, @c_array, '[]', env)
          ii = idx ## i64
          ary = arr ## array
          asz = ary.size ## i64
          ii = asz + ii if ii < 0
          stk[fp_i + a] = (ii >= 0 && ii < asz) ? ary[ii] : nil
        elsif arr.is_a?(RbHash) && builtin_at(bc, pc, arr, @c_hash, '[]', env)
          stk[fp_i + a] = hash_read(arr, idx, env)
        else
          stk[fp_i + a] = call_method(arr, '[]', [idx], RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_IDX_SET
        arr = stk[fp_i + a]
        idx = stk[fp_i + b]
        val = stk[fp_i + c]
        # Leave growth, invalid offsets and coercion to the normal writer.
        if arr.is_a?(Array) && idx.is_a?(Integer) && idx >= -arr.size && idx < arr.size && builtin_at(bc, pc, arr, @c_array, '[]=', env)
          ary = arr ## array
          check_array_mutable(ary)
          ii = idx ## i64
          ii = (ary.size ## i64) + ii if ii < 0
          ary[ii] = val
        elsif arr.is_a?(RbHash) && !arr.frozen && builtin_at(bc, pc, arr, @c_hash, '[]=', env)
          h = arr ## RbHash
          h.set(idx, val)
        else
          call_method(arr, '[]=', [idx, val], RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_IVAR_GET
        stk[fp_i + a] = read_ivar(recv, names[b])
        pc += 1
      when RB_OP_IVAR_SET
        write_ivar(recv, names[a], stk[fp_i + b], sites[pc], env, bc)
        pc += 1
      when RB_OP_GVAR_GET
        stk[fp_i + a] = read_global(names[b], env)
        pc += 1
      when RB_OP_GVAR_SET
        write_global(names[b], stk[fp_i + a], env)
        pc += 1
      when RB_OP_STR_LIT
        literal = consts[b]
        stk[fp_i + a] = literal_string(literal[0], literal[1], c == 2 ? :chilled : c == 1, bc.sites[pc])
        pc += 1
      when RB_OP_CONST_GET
        stk[fp_i + a] = resolve_const(names[b], env)
        pc += 1
      when RB_OP_MATCH
        rx = stk[fp_i + b]
        sv = stk[fp_i + c]
        if rx.is_a?(RbRegexp) && sv.is_a?(RbString) && @c_regexp.methods.size == 0
          rmd = rx.match_str(sv.data, 0, sv.encoding, @regexps.timeout)
          env.match_cell[0] = rmd
          stk[fp_i + a] = rmd
        else
          stk[fp_i + a] = call_method(rx, "match", [sv], RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_TO_I
        v1 = stk[fp_i + b]
        if v1.is_a?(RbString) && builtin_at(bc, pc, v1, @c_string, "to_i", env)
          str = v1 ## RbString
          enc = str.encoding ## RbEncoding
          stk[fp_i + a] = enc.ascii_compatible?() ? rb_read_integer(str.data, 10, false) : call_method(v1, "to_i", [], RB_EMPTY_KW, nil, env)
        elsif v1.is_a?(Integer) && @basic_integer_ops
          stk[fp_i + a] = v1
        else
          stk[fp_i + a] = call_method(v1, "to_i", [], RB_EMPTY_KW, nil, env)
        pc += 1
      when RB_OP_SIZE
        v1 = stk[fp_i + b]
        if v1.is_a?(Array) && builtin_at(bc, pc, v1, @c_array, names[c], env)
          ary = v1 ## array
          stk[fp_i + a] = ary.size
        elsif v1.is_a?(RbString) && builtin_at(bc, pc, v1, @c_string, names[c], env)
          str = v1 ## RbString
          stk[fp_i + a] = str.char_length()
        elsif v1.is_a?(RbHash) && builtin_at(bc, pc, v1, @c_hash, names[c], env)
          h = v1 ## RbHash
          stk[fp_i + a] = h.size
        else
          stk[fp_i + a] = call_method(v1, names[c], [], RB_EMPTY_KW, nil, env)
        pc += 1
      else
        pc += 1
    stop == nil ? nil : pc

  -> eval_method_block(body, env)
    while true
      begin
        return eval_stmts(body, env)
      rescue sig
        if sig.is_a?(RbSignal)
          return sig.val if sig.kind == :break || sig.kind == :next
          next if sig.kind == :redo
        raise sig

  -> invoke_rb_method(m, recv, args, kw, blk, caller_env = nil)
    return m.native_fn.invoke(recv, args, kw, blk, caller_env) if m.native_fn.is_a?(RbExtensionMethod)
    return m.native_fn.call(recv, args, kw, blk) if m.native_fn != nil
    @coverage.call(m.source_node) if @coverage.running
    if !@tracing && !@coverage.running && kw.size == 0 && blk == nil && @max_steps == 0
      code = method_bytecode(m)
      if code != nil && args.size == code.arity && !packed_keywords?(args)
        return exec_bytecode(code, recv, args)
      if code == nil && @wire != nil && m.iterator_code != false && args.size == m.params.size &&
         @call_depth < 240 && !packed_keywords?(args) && wire_enabled?(m.def_env)
        m.iterator_hits += 1
        if m.iterator_hits >= 8
          result = @wire.iterator_entry(self, m, recv, args)
          return result if result != nil
    raise_exc("SystemStackError", "stack level too deep") if @call_depth >= 250
    # Pure yielding loops need no Ruby activation on a native hit.
    # A guard failure runs the original method with its lexical block.
    yielding = nil
    if @wire != nil && blk != nil && kw.size == 0 && args.size == m.params.size &&
       !m.is_closure && !packed_keywords?(args) && wire_enabled?(m.def_env)
      if m.yield_code == nil
        compiled = rb_compile_method_bytecode(m, false, true)
        m.yield_code = compiled == nil ? false : compiled
      yielding = m.yield_code
      if yielding
        @wire.yield_methods += 1
        if yielding.yield_variants != nil && yielding.wire_work >= 256 && @call_depth < 249
          value = @wire.invoke_yield(self, yielding, blk, args)
          return value == :nil_value ? nil : value if value != nil
    @call_depth += 1
    @next_frame_id += 1
    fid = @next_frame_id
    @active_frames[fid] = true
    cref = m.def_env != nil ? m.def_env.cref : [m.owner]
    implicit_block = m.is_closure && m.def_env != nil ? m.def_env.block : blk
    menv = RbEnv.new(m.is_closure ? m.def_env : nil, recv, implicit_block, fid, cref)
    menv.activated = m.activated
    menv.trace_body = m
    menv.eval_source = m.def_env != nil && m.def_env.eval_source
    menv.real_path = m.def_env.real_path if m.def_env != nil
    menv.def_target = m.def_env.def_target if m.def_env != nil
    menv.vars["__super_owner__"] = m.origin == nil ? m.owner : m.origin.owner
    menv.vars["__super_name__"] = m.name
    menv.vars["__callee_name__"] = m.callee
    begin
      if m.definition.ruby2_kw && (kw.size > 0 || packed_keywords?(args))
        args = with_keyword_hash(args, kw)
        args[args.size - 1].ruby2_kw = true
        kw = RB_EMPTY_KW
      if yielding
        res = exec_bytecode(yielding, recv, args, nil, menv)
      else
        bind_params(m.params, args, kw, blk, menv, m.def_env, true)
        hoist_locals(m.body, menv)
        @tracepoints.emit("call", m.source_node, menv) if @tracing
        res = m.is_closure ? eval_method_block(m.body, menv) : eval_stmts(m.body, menv)
      @tracepoints.emit("return", m.source_node, menv, res) if @tracing
      @active_frames.delete(fid)
      @call_depth -= 1
      return res
    rescue sig
      @active_frames.delete(fid)
      @call_depth -= 1
      if sig.is_a?(RbSignal) && sig.kind == :raise
        @errors.capture_trace(sig.exc)
      if sig.is_a?(RbSignal) && sig.kind == :return && sig.target_id == fid
        @tracepoints.emit("return", sig.trace_site, menv, sig.val) if @tracing
        return sig.val
      raise sig

  # Cache only the ordinary ancestor walk. Singleton selection, refinements,
  # visibility and method_missing still run in their original contexts.
  # A matching epoch, class and name validate even a nil result. The bits
  # select a slot only, so a collision or a new string can at most miss.
  -> cached_lookup(klass, name)
    slots = @lookup_cache ## array
    return klass.lookup_method(name) if slots == nil
    owner = wvalue_bits(klass) ## i64
    selector = wvalue_bits(name) ## i64
    index = (owner >> 4) ^ (owner >> 12) ^ (selector >> 4) ^ (selector >> 12) ^ (selector >> 20)
    i = ((index & 255) << 2) ## i64
    if wvalue_bits(slots[i]) == owner && wvalue_bits(slots[i + 1]) == wvalue_bits(@method_epoch) && slots[i + 2] == name
      return slots[i + 3]
    method = klass.lookup_method(name)
    slots[i] = klass
    slots[i + 1] = @method_epoch
    slots[i + 2] = name
    slots[i + 3] = method
    method

  -> lookup_method_on(recv, nm)
    # Ordinary instances keep their singleton class directly on the object.
    if recv.is_a?(RbObject) && recv.singleton_cls == nil && recv.klass != nil
      return cached_lookup(recv.klass, nm)
    if recv.is_a?(RbClass)
      cur = recv
      while cur != nil
        if cur.singleton_cls != nil
          sm = cur.singleton_cls.lookup_method(nm)
          return sm if sm != nil
        cur = cur.superclass
      return cached_lookup(@c_class, nm)
    if (recv.is_a?(RbObject) || recv.is_a?(RbModule)) && recv.singleton_cls != nil
      sm = recv.singleton_cls.lookup_method(nm)
      return sm if sm != nil
    elsif @singleton_map.size > 0
      oid = wvalue_bits(recv) ## int
      if @singleton_map.has_key?(oid)
        sm = @singleton_map[oid].lookup_method(nm)
        return sm if sm != nil
    cached_lookup(class_of(recv), nm)

  # Main Ruby method dispatch: user-defined methods -> builtin stdlib -> Tungsten bridge -> method_missing
  -> inherited_visibility(owner, name, original, kind)
    # A visibility change on a subclass must still see later redefinitions
    # on the parent. An alias, in contrast, keeps its original body.
    forward = ->(obj, args, kw, blk)
      method = original.owner.lookup_method(name)
      return invoke_missing(obj, name, args, kw, blk) if method == nil || method.undefined
      invoke_rb_method(method, obj, args, kw, blk)
    entry = RbMethod.new(name, original.params, nil, original.def_env, owner, forward)
    entry.visibility = kind
    entry.origin = original.origin == nil ? original : original.origin
    entry.source_node = original.source_node
    entry

  -> publish_module_method(owner, name, method)
    target = singleton_class_of(owner)
    copy = method.visible_as("public", target)
    copy.origin = nil
    target.methods[name] = copy

  -> method_hook(owner, event, name, env, site = nil)
    receiver = owner.attached == nil ? owner : owner.attached
    hook = owner.attached == nil ? event : "singleton_" + event
    callback = lookup_method_on(receiver, hook)
    if callback != nil && callback.undefined
      return invoke_missing(receiver, hook, [@symbols.intern(name)], RB_EMPTY_KW, nil)
    if callback != nil
      if site != nil
        return call_at(site, receiver, hook, [@symbols.intern(name)], RB_EMPTY_KW, nil, env)
      invoke_rb_method(callback, receiver, [@symbols.intern(name)], RB_EMPTY_KW, nil)

  -> lexical_method(recv, name, env)
    if env != nil && env.activated != nil
      root = lookup_class(recv)
      root = @c_class if recv.is_a?(RbClass) && root == recv
      found = @refinements.find(root, name, env.activated)
      return found if found != nil
    lookup_method_on(recv, name)

  # A break exits the call that received the literal block. Forwarding
  # through yield, &block or Proc#call keeps the original destination.
  -> enter_block(blk)
    @next_frame_id += 1
    blk.break_id = @next_frame_id
    @active_frames[blk.break_id] = true

  -> uses_implicit_block?(node)
    if node.is_a?(Array)
      node.each ->(item) return true if uses_implicit_block?(item)
      return false
    return false if !node.is_a?(RbNode)
    return true if node.kind == :yield || node.kind == :super
    return false if node.kind == :method_def || node.kind == :class_def || node.kind == :module_def || node.kind == :singleton_class
    uses_implicit_block?(node.a) || uses_implicit_block?(node.b) || uses_implicit_block?(node.c) || uses_implicit_block?(node.d)

  -> check_unused_block(method, env)
    return nil if method == nil || method.checked_block || method.native_fn != nil || method.is_closure
    site = method.source_node
    return nil if site == nil || site.kind != :method_def || site.filename == nil
    method.checked_block = true
    method.params.each ->(p) return nil if p[0] == :block || p[0] == :forward
    return nil if uses_implicit_block?(method.body) || uses_implicit_block?(method.params)
    label = method.name
    owner = method.owner
    if owner.attached == nil && !owner.name.starts_with?("#<")
      label = owner.name + "#" + label
    builtin_warning("the block passed to '" + label + "' defined at " + site.filename + ":" + site.line.to_s + " may be ignored", env)

  -> call_at(site, recv, nm, args, kw, blk, env, literal = false)
    return call_method(recv, nm, args, kw, blk, env) if site == nil || env == nil
    previous = env.call_site
    env.call_site = site
    @trace.enter(site, nm, env)
    enter_block(blk) if literal
    begin
      if blk != nil && (@globals["$VERBOSE"] == true || @warnings["strict_unused_block"])
        check_unused_block(lexical_method(recv, nm, env), env)
      if site.kind == :call && site.a != nil && site.a.kind != :self && site.b == nm
        method = lexical_method(recv, nm, env)
        if method != nil && method.visibility != "public"
          if method.visibility != "protected" || !class_of(env.self_obj).subclass_of?(method.owner)
            return public_call(recv, nm, args, kw, blk, env)
        # Reuse the visibility lookup, including a miss for builtin calls.
        return dispatch_resolved(method, recv, nm, args, kw, blk, env)
      return call_method(recv, nm, args, kw, blk, env)
    rescue signal
      if literal && signal.is_a?(RbSignal) && signal.kind == :block_break && signal.target_id == blk.break_id
        return signal.val
      if signal.is_a?(RbSignal) && signal.kind == :raise
        @errors.capture_trace(signal.exc)
        if @tracing && !signal.traced
          signal.traced = true
          @tracepoints.emit("raise", site, env, signal.exc)
      raise signal
    ensure
      @active_frames.delete(blk.break_id) if literal
      @trace.leave()
      env.call_site = previous

  -> call_method(recv, nm, args, kw, blk, env)
    # 1. Check singleton class & user-defined class/module MRO first (supports open classes & monkey-patching!)
    dispatch_resolved(lexical_method(recv, nm, env), recv, nm, args, kw, blk, env)

  -> dispatch_resolved(m, recv, nm, args, kw, blk, env)
    # A registered builtin retains the caller's environment and c_call
    # tracing. Aliases with a different name use their saved implementation.
    if m != nil && m.builtin_name != nm
      if blk != nil
        begin
          return invoke_rb_method(m, recv, args, kw, blk, env)
        rescue sig
          return sig.val if sig.is_a?(RbSignal) && sig.kind == :break
          raise sig
      return invoke_rb_method(m, recv, args, kw, blk, env)

    if @tracing && env != nil && env.call_site != nil
      @tracepoints.emit("c_call", env.call_site, env, nil, nm, recv)
      result = call_builtin(recv, nm, args, kw, blk, env)
      @tracepoints.emit("c_return", env.call_site, env, result, nm, recv) if @tracing
      return result
    call_builtin(recv, nm, args, kw, blk, env)

  -> call_builtin(recv, nm, args, kw, blk, env)
    if @wire != nil && nm == "dup" && blk == nil && args.size == 0 && kw.size == 0 &&
       recv.is_a?(Array) && recv.size >= 256 && wire_enabled?(env) && !@space.tracing &&
       wire_array?(rb_array_key(recv), false)
      return duplicate_plain_array(recv)

    # Dispatch has already ruled out an override of Array.new. Only a
    # plain fill with the builtin initializer can skip the empty array.
    if @wire != nil && nm == "new" && wvalue_bits(recv) == wvalue_bits(@c_array) &&
       blk == nil && kw.size == 0 && (args.size == 1 || args.size == 2) &&
       args[0].is_a?(Integer) && args[0] >= 32 && args[0] <= RB_WIRE_BUDGET &&
       !@space.tracing && wire_enabled?(env) && cached_lookup(@c_array, "initialize") == nil
      return Array.new(args[0], args.size == 2 ? args[1] : nil)

    # 2. Direct Tungsten interop module `Tungsten.<fn>(*args)` / `Tungsten.call(:fn, *args)`!
    if recv == @c_tungsten && bridge_method?(nm)
      return dispatch_tungsten_bridge(nm, args, kw, blk)

    # 3. Builtin dispatch by receiver class (catching :break when a block was given!)
    if blk != nil
      # Native iterators have a frame of their own between a yielded
      # block and its Ruby caller.
      site = env == nil ? nil : env.call_site
      if site != nil
        owner = nil
        if nm == "times" && recv.is_a?(Integer)
          owner = @c_integer
        elsif recv.is_a?(Array) && nm in ("each" "each_index" "reverse_each" "map" "map!" "collect" "collect!")
          owner = @c_array
        @trace.enter(site, owner != nil && nm == "collect" ? "map" : nm, nil, owner)
      begin
        res = dispatch_builtin(recv, nm, args, kw, blk, env)
        return res[1] if res[0]
      rescue sig
        return sig.val if sig.is_a?(RbSignal) && sig.kind == :break
        raise sig
      ensure
        @trace.leave() if site != nil
    else
      res = dispatch_builtin(recv, nm, args, kw, blk, env)
      if res[0]
        @finalizers.copy(recv, res[1]) if nm == "dup" || nm == "clone"
        return res[1]

    if RB_ENUM_METHODS.include?(nm) && lookup_class(recv).subclass_of?(@c_enumerable)
      return RbEnumerable.new(self, recv, nm, args, kw, blk, env).run(@lazy)

    # 3c. Comparable module fallback for any class that includes Comparable and defines #<=>
    if (nm == "<" || nm == "<=" || nm == ">" || nm == ">=" || nm == "==" || nm == "between?" || nm == "clamp") &&
       class_of(recv).subclass_of?(@c_comparable)
      return comparable_clamp(recv, args, env) if nm == "clamp"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != (nm == "between?" ? 2 : 1)
      return comparable_equal?(recv, args[0], env) if nm == "=="
      c = comparable_order(recv, args[0], env)
      return c >= 0 && comparable_order(recv, args[1], env) <= 0 if nm == "between?"
      return c < 0 if nm == "<"
      return c <= 0 if nm == "<="
      return c > 0 if nm == ">"
      return c >= 0 if nm == ">="

    # 4. method_missing hook
    site = env == nil ? nil : env.call_site
    bare = site != nil && site.kind == :var && site.a == nm
    invoke_missing(recv, nm, args, kw, blk, bare)

  -> public_call(recv, nm, args, kw, blk, env)
    m = lexical_method(recv, nm, env)
    if m != nil && m.visibility != "public"
      if lookup_method_on(recv, "method_missing") != nil
        return invoke_missing(recv, nm, args, kw, blk)
      msg = m.visibility + " method `" + nm + "' called for " + rb_inspect(recv)
      return missing_method(recv, nm, msg)
    call_method(recv, nm, args, kw, blk, env)

  -> invoke_missing(recv, nm, args, kw, blk, bare = false)
    mm = lookup_method_on(recv, "method_missing")
    if mm != nil && !mm.undefined
      return invoke_rb_method(mm, recv, [RbSym.new(nm)] + args, kw, blk)

    if bare
      return missing_method(recv, nm, "undefined local variable or method `" + nm + "' for " + rb_inspect(recv), "NameError")
    missing_method(recv, nm, nil, "NoMethodError", with_keyword_hash(args, kw))

  -> missing_method(recv, nm, msg = nil, kind = "NoMethodError", args = nil)
    if msg == nil
      msg = "undefined method `" + nm + "' for " + @errors.receiver_description(recv)
    exc = RbException.new(kind, msg, @constants[kind])
    exc.ivars["__args__"] = args if args != nil
    exc.ivars["__receiver__"] = recv
    exc.ivars["__name__"] = RbSym.new(nm)
    @errors.attach(exc, @last_exc)
    raise RbSignal.new(:raise, nil, 0, exc)

  -> bridge_method?(nm)
    nm == "call" || nm == "version" || nm == "methods" || nm == "registered" || @tungsten_fns.has_key?(nm)

  -> dispatch_tungsten_bridge(nm, args, kw, blk)
    if nm == "call"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
      fn_nm = rb_to_s(args[0])
      fn = @tungsten_fns[fn_nm]
      raise_exc("NameError", "no registered Tungsten function `" + fn_nm + "'") if fn == nil
      targs = []
      i = 1
      while i < args.size
        targs.push(rb_to_tungsten(args[i]))
        i += 1
      return rb_from_tungsten(fn.call(targs))
    if @tungsten_fns.has_key?(nm)
      targs = []
      args.each ->(a) targs.push(rb_to_tungsten(a))
      return rb_from_tungsten(@tungsten_fns[nm].call(targs))
    if nm == "version"
      return RbString.new("tungsten-ruby-bridge/1.0")
    if nm == "methods" || nm == "registered"
      out = []
      @tungsten_fns.each ->(k, v) out.push(RbSym.new(k))
      return out
    raise_exc("NoMethodError", "undefined Tungsten bridge method `" + nm + "'")

  -> check_superclass(sup)
    if !sup.is_a?(RbClass)
      raise_exc("TypeError", "superclass must be an instance of Class (given an instance of " + class_of(sup).name + ")")
    raise_exc("TypeError", "can't make subclass of Class") if sup == @c_class
    raise_exc("TypeError", "can't make subclass of singleton class") if sup.attached != nil
    raise_exc("TypeError", "can't inherit uninitialized class") if !sup.initialized

  -> allocate_class
    cls = RbClass.new("")
    cls.initialized = false
    cls.name = "#<Class:0x" + (wvalue_bits(cls) & 0xffffffffffff).to_s(16) + ">"
    cls

  -> initialize_class(cls, args, blk, env)
    raise_exc("TypeError", "already initialized class") if cls.initialized
    raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    sup = args.size > 0 ? args[0] : @c_object
    check_superclass(sup)
    cls.init_parent(sup)
    @method_epoch += 1
    if lookup_method_on(sup, "inherited") != nil
      call_method(sup, "inherited", [cls], RB_EMPTY_KW, nil, env)
    if blk != nil
      dispatch_builtin(cls, "class_eval", [], RB_EMPTY_KW, blk, env)
    cls

  -> unallocatable_class?(cls)
    cls == @c_true_class || cls == @c_false_class || cls == @c_nil_class ||
      cls == @c_integer || cls == @c_float || cls == @c_rational || cls == @c_complex ||
      cls == @c_symbol || cls == @c_sequence

  # A removed method reveals the inherited definition. An undefined one
  # masks it until a new definition replaces this entry.
  -> undefine(owner, name, env, allow_missing = false)
    raise_exc("FrozenError", "can't modify frozen module") if owner.frozen
    previous = alias_target(owner, name, env)
    if previous == nil || previous.undefined
      return nil if allow_missing
      kind = owner.is_a?(RbClass) ? "class" : "module"
      label = owner.attached.is_a?(RbModule) ? owner.attached.name : owner.name
      raise_exc("NameError", "undefined method `" + name + "' for " + kind + " `" + label + "'")
    fn = ->(receiver, args, kw, block)
      invoke_missing(receiver, name, args, kw, block)
    entry = RbMethod.new(name, [], nil, env, owner, fn)
    entry.undefined = true
    owner.methods[name] = entry
    @method_epoch += 1
    method_hook(owner, "method_undefined", name, env)

  -> method_name_arg(arg, env)
    return arg.name if arg.is_a?(RbSym)
    return arg.data if arg.is_a?(RbString)
    if lookup_method_on(arg, "to_str") == nil
      raise_exc("TypeError", rb_inspect(arg) + " is not a symbol nor a string")
    result = call_method(arg, "to_str", [], RB_EMPTY_KW, nil, env)
    if !result.is_a?(RbString)
      raise_exc("TypeError", "can't convert " + class_of(arg).name + " to String")
    result.data

  -> define_from_callable(owner, args, blk, env)
    raise_exc("FrozenError", "can't modify frozen module") if owner.frozen
    raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    key = method_name_arg(args[0], env)
    pr = args.size == 2 ? args[1] : blk
    raise_exc("ArgumentError", "tried to create Proc object without a block") if args.size == 1 && pr == nil
    visibility = env.self_obj == owner ? env.visibility[0] : "public"
    if pr.is_a?(RbProc)
      if pr.body == nil
        forward = ->(receiver, pos, keywords, block)
          call_proc(pr, pos, keywords, block)
        entry = RbMethod.new(key, pr.params, nil, pr.env, owner, forward, true)
      else
        entry = RbMethod.new(key, pr.params, pr.body, pr.env, owner, nil, true)
      entry.source_node = env.call_site
      entry.definition = pr.definition
    elsif pr.is_a?(RbObject) && (pr.klass == @c_unbound_method || pr.klass == @c_method)
      original = pr.ivars["__method__"]
      if original == nil
        source = pr.ivars["__receiver__"]
        source = class_of(source) if pr.klass == @c_method
        source = @c_kernel if pr.ivars["__name__"] == "instance_of?"
        original = alias_target(source, pr.ivars["__name__"], env)
      if original == nil || (original.owner.is_a?(RbClass) && !owner.subclass_of?(original.owner))
        if original != nil && original.owner.attached != nil
          raise_exc("TypeError", "can't bind singleton method to a different class")
        raise_exc("TypeError", "bind argument must be a subclass of " + (original == nil ? "the method owner" : original.owner.name))
      entry = original.visible_as(visibility, owner)
    else
      raise_exc("TypeError", "wrong argument type " + class_of(pr).name + " (expected Proc/Method/UnboundMethod)")
    entry.visibility = RB_PRIVATE_DEFINITIONS.include?(key) || visibility == "module_function" ? "private" : visibility
    owner.methods[key] = entry
    if visibility == "module_function"
      publish_module_method(owner, key, entry)
    @method_epoch += 1
    method_hook(owner, "method_added", key, env)
    @symbols.intern(key)

  -> alias_entry(owner, name, original, env, node = nil)
    raise_exc("FrozenError", "can't modify frozen module") if owner.frozen
    method = alias_target(owner, original, env)
    method = alias_target(@c_object, original, env) if method == nil && !owner.is_a?(RbClass)
    if method == nil || method.undefined
      @names.name_error(owner, original, "undefined method `" + original + "' for " + owner.name)
    kind = RB_PRIVATE_DEFINITIONS.include?(name) ? "private" : method.visibility
    owner.methods[name] = method.visible_as(kind, owner)
    owner.methods[name].callee = name
    @method_epoch += 1
    method_hook(owner, "method_added", name, env, node)
    @symbols.intern(name)

  # Aliases retain the original implementation even after an override.
  -> alias_target(owner, name, env)
    method = owner.lookup_method(name)
    return method if method != nil
    return alias_target(owner.refined_type, name, env) if owner.refined_type != nil
    # For singleton aliases the attached object determines which native
    # methods exist, including methods mixed in by Enumerable.
    sample = owner.attached == nil ? @main_obj : owner.attached
    sample = nil if owner == @c_nil_class
    enumerable = RB_ENUM_METHODS.include?(name) && owner.subclass_of?(@c_enumerable)
    private_native = (name == "initialize" || @basic_private.include?(name)) && owner.subclass_of?(@c_basic_object)
    private_native = private_native || @kernel_private.include?(name) && owner.subclass_of?(@c_kernel)
    if !private_native && !enumerable && !has_builtin_method?(sample, name) && builtin_arity(owner, name) == nil
      return alias_target(owner.superclass, name, env) if owner.is_a?(RbClass) && owner.superclass != nil
      return nil
    fn = ->(obj, args, kw, blk)
      call_builtin(obj, name, args, kw, blk, env)
    original = RbMethod.new(name, [], nil, env, owner, fn)
    original.builtin_name = name
    original.visibility = "private" if private_native
    original

  -> method_object(klass, target, name, method)
    result = RbObject.new(klass)
    result.ivars["__receiver__"] = target
    result.ivars["__name__"] = name
    result.ivars["__method__"] = method
    unbound = klass == @c_unbound_method
    owner = unbound ? target : class_of(target)
    # Aliases retain their definition across later method redefinitions.
    if method != nil && method.builtin_name == nil
      definition = wvalue_bits(method.origin == nil ? method : method.origin) ## int
      owner = method.owner
    else
      original = method == nil ? name : method.builtin_name
      if owner == @c_string || owner == @c_array || owner == @c_hash
        original = "size" if original == "length"
        original = "inspect" if original == "to_s" && owner != @c_string
      definition = RbSym.new(original)
    identity = wvalue_bits(unbound ? owner : target) ## int
    result.method_key = [unbound, identity, definition]
    result

  -> reflected_owner(target, name, bound, unbound)
    return bound.owner if bound != nil
    root = unbound ? target : class_of(target)
    if root == @c_module || root == @c_class
      return @c_module if RB_MODULE_VARIADIC.include?(name) || RB_MODULE_UNARY.include?(name)
    return @c_basic_object if RB_BASIC_PUBLIC.include?(name) && root == @c_object
    if (root == @c_object || root == @c_kernel || root == @c_module || root == @c_class) && (RB_KERNEL_PUBLIC.include?(name) || @kernel_private.include?(name))
      return @c_kernel
    root

  -> super_method(target, bound, unbound)
    return nil if bound == nil
    original = bound.origin == nil ? bound : bound.origin
    root = target
    if !unbound
      root = target.is_a?(RbModule) ? singleton_class_of(target) : lookup_class(target)
    chain = root.ancestors()
    passed = false
    i = 0
    while i < chain.size
      owner = chain[i]
      if passed && owner.methods.has_key?(original.name)
        entry = owner.methods[original.name]
        return nil if entry.undefined
        return method_object(@c_unbound_method, owner, original.name, entry) if unbound
        return method_object(@c_method, target, original.name, entry)
      passed = true if owner == original.owner
      i += 1
    nil

  -> builtin_arity(klass, name)
    return -1 if klass == @c_io && name == "write"
    if klass.is_a?(RbClass)
      return -1 if name == "initialize" && klass.subclass_of?(@c_exception)
      return 0 if (name == "status" || name == "success?") && klass.subclass_of?(@constants["SystemExit"])
      return -1 if name == "instance_exec" || name == "instance_eval" || name == "__send__"
      return 0 if name == "!" || name == "__id__"
      return 1 if name == "equal?" || name == "==" || name == "!="

    return RB_STRING_SIGNATURES[name] if klass == @c_string && RB_STRING_SIGNATURES.has_key?(name)
    return @string_streams.signatures[name] if klass == @c_stringio && @string_streams.supports?(name)
    if klass.is_a?(RbClass) && klass.subclass_of?(@c_io) && name == "initialize"
      return -1
    if klass == @c_kernel || (klass.is_a?(RbClass) && klass.subclass_of?(@c_object))
      return -2 if name == "respond_to?" || name == "define_singleton_method" || name == "public_send" || name == "send"
      return -1 if name == "methods" || name == "singleton_methods" || name == "public_methods" || name == "private_methods" || name == "protected_methods"
      return 0 if name == "singleton_class" || name == "hash" || name == "instance_variables"
      return 1 if name == "method" || name == "public_method" || name == "<=>" || name == "===" || name == "!~"
      return -1 if name == "extend" || name == "abort" || name == "exit" || name == "exit!" || name == "system"
      return 0 if name == "freeze" || name == "fork" || name == "tap" || name == "itself" || name == "then" || name == "yield_self"
    return -1 if name == "module_function" && klass == @c_module
    if klass == @c_class || klass == @c_module
      return 0 if name == "name"
      return 2 if name == "alias_method"
      return -1 if name == "constants"
      return 1 if RB_MODULE_UNARY.include?(name)
      return -1 if RB_MODULE_VARIADIC.include?(name)
    return -1 if name == "new" && klass.is_a?(RbClass) && klass.subclass_of?(@c_class)
    return 1 if name == "instance_of?" || name == "is_a?" || name == "kind_of?"
    return 0 if name == "to_s" || name == "inspect" || name == "class" || name == "object_id"
    return 1 if name == "<=>" && (klass == @c_integer || klass == @c_float || klass == @c_array || klass == @c_string)
    if klass == @c_integer || klass == @c_float
      return 1 if "+ - * / % ** < <= > >= == != ===".split(" ").include?(name)
      return 1 if klass == @c_integer && name in ("&" "|" "^" "<<" ">>")
      return 0 if name == "+@" || name == "-@"
    return -1 if klass == @c_array && name == "count"
    if klass == @c_string || klass == @c_array || klass == @c_hash
      return 0 if name == "size" || name == "length" || name == "empty?"

    return 0 if klass == @c_product && name == "each"
    return -1 if (klass == @c_chain || klass == @c_generator) && name == "each"
    if klass == @c_lazy && RB_LAZY_METHODS.include?(name)
      return -1 if name == "to_enum" || name == "enum_for" || name == "zip" || name == "with_index"
      return 1 if name == "drop" || name == "take" || name == "grep" || name == "grep_v"
      return 0
    if klass == @c_enumerator
      case name
      when "each", "with_index", "to_a", "entries" then return -1
      when "with_object", "each_with_object", "feed" then return 1
      when "next", "peek", "next_values", "peek_values", "size", "rewind", "each_with_index" then return 0
    nil

  -> parameter_names(params, strict)
    out = []
    params.each ->(entry)
      kind = entry[0]
      name = entry[1]
      if kind == :forward
        out.push([@symbols.intern("rest"), @symbols.intern("*")])
        out.push([@symbols.intern("keyrest"), @symbols.intern("**")])
        out.push([@symbols.intern("block"), @symbols.intern("&")])
      elsif kind != :block_local && kind != :trailing_comma
        tag = kind.to_s
        tag = strict ? "req" : "opt" if kind == :req || kind == :destruct
        name = nil if kind == :destruct
        tag = "rest" if kind == :splat
        tag = "key" if kind == :kw_opt
        tag = "keyreq" if kind == :kw_req
        if kind == :kw_splat
          tag = name == :nil ? "nokey" : "keyrest"
          name = nil if name == :nil
        pair = [@symbols.intern(tag)]
        pair.push(@symbols.intern(name)) if name != nil
        out.push(pair)
    out

  -> callable_arity(params, strict)
    optional_keywords = false
    required = 0
    optional = false
    keywords = false
    params.each ->(param)
      case param[0]
      when :req, :destruct then required += 1
      when :splat, :forward then optional = true
      when :kw_splat then optional_keywords = true if param[1] != :nil
      when :kw_req then keywords = true
      when :kw_opt, :kw then optional_keywords = true
      when :opt then optional = true if strict
    required += 1 if keywords
    optional = true if strict && optional_keywords && !keywords
    optional ? -required - 1 : required

  -> composition(klass, kind, sources, fn = nil)
    en = RbEnumerator.new()
    en.composition = RbComposition.new(self, klass, kind, sources, fn)
    en

  -> initialize_instance(obj, args, kw, blk, env)
    im = cached_lookup(class_of(obj), "initialize")
    if im == nil && (args.size > 0 || kw.size > 0)
      count = args.size + (kw.size == 0 ? 0 : 1)
      raise_exc("ArgumentError", "wrong number of arguments (given " + count.to_s + ", expected 0)")
    invoke_rb_method(im, obj, args, kw, blk, env) if im != nil

  -> new_instance(klass, args, kw, blk, env)
    obj = @space.track(RbObject.new(klass), env)
    initialize_instance(obj, args, kw, blk, env)
    obj

  -> dispatch_builtin(recv, nm, args, kw, blk, env, default_alloc = false)
    if recv.is_a?(RbObject) && (recv.klass == @space.weak_map || recv.klass == @space.weak_key_map)
      result = @space.weak(recv, nm, args, blk, env)
      return result if result[0]
    if nm == "garbage_collect" && (recv == @c_object_space || kind_of_module?(recv, @c_gc))
      return [true, @space.gc(nm, args, kw, env)]
    if recv == @tracepoints.klass || (recv.is_a?(RbObject) && recv.klass == @tracepoints.klass)
      traced = @tracepoints.dispatch(recv, nm, args, kw, blk, env)
      return traced if traced[0]
    if recv == @c_string && nm == "try_convert"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      val = args[0]
      return [true, val] if val.is_a?(RbString)
      return [true, nil] if lookup_method_on(val, "to_str") == nil
      converted = call_method(val, "to_str", [], RB_EMPTY_KW, nil, env)
      if converted != nil && !converted.is_a?(RbString)
        label = class_of(val).name
        raise_exc("TypeError", "can't convert " + label + " to String (" + label + "#to_str gives " + class_of(converted).name + ")")
      return [true, converted]
    if recv == @c_converter
      if nm == "new" || nm == "search_convpath"
        cv = rb_converter_create(self, args, kw, env)
        return [true, cv.convpath()] if nm == "search_convpath"
        obj = RbObject.new(@c_converter)
        obj.ivars["__converter__"] = cv
        return [true, obj]
      if nm == "asciicompat_encoding"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, rb_converter_ascii(self, args[0], env)]
    if recv.is_a?(RbObject) && recv.klass == @c_converter && RB_CONVERTER_OPS.include?(nm)
      converter = recv.ivars["__converter__"]
      raise_exc("TypeError", "uninitialized encoding converter") if converter == nil
      return [true, converter.dispatch(nm, args, kw, env)]
    if recv.is_a?(RbException) && recv.exc_class.starts_with?("Encoding::") && RB_CONVERTER_FIELDS.include?(nm)
      return [true, recv.ivars[nm]] if recv.ivars.has_key?(nm)
      return [true, nil] if nm == "incomplete_input?" && recv.exc_class == "Encoding::InvalidByteSequenceError"
    if recv == @c_complex && (nm == "rect" || nm == "rectangular" || nm == "polar")
      return [true, @complex_methods.construct(nm, args, env)]
    if recv.is_a?(RbModule)
      if nm == "import_methods" && recv.refined_type != nil
        args.each ->(mod)
          if !mod.is_a?(RbModule) || mod.is_a?(RbClass)
            raise_exc("TypeError", "wrong argument type " + class_of(mod).name + " (expected Module)")
        args.each ->(mod)
          if mod.includes.size > 0 || mod.prepends.size > 0
            builtin_warning(mod.name + " has ancestors, but Refinement#import_methods doesn't import their methods", env)
          if mod == @c_kernel || mod == @c_math
            raise_exc("ArgumentError", "Can't import method which is not defined with Ruby code: " + mod.name)
          mod.methods.each ->(key, method)
            if method.native_fn != nil
              raise_exc("ArgumentError", "Can't import method which is not defined with Ruby code: " + mod.name + "#" + key)
            imported = method.visible_as(method.visibility, recv)
            imported.origin = nil
            imported.activated = env.activated
            recv.methods[key] = imported
            @method_epoch += 1
        return [true, recv]
      if nm == "using"
        return [true, @refinements.using_module(recv, args, env)]
      if nm == "refine" && !recv.is_a?(RbClass)
        return [true, @refinements.define(recv, args, blk, env)]
      return [true, recv.refinements.dup()] if nm == "refinements"
      return [true, recv.refined_type] if nm == "target" && recv.refined_type != nil
      return [true, @refinements.used(env)] if nm == "used_refinements" && recv == @c_module
      if nm == "used_modules" && recv == @c_module
        return [true, @refinements.used_modules(env)]
    if recv == @c_random && random_class_method?(nm)
      return [true, @randoms.dispatch(recv, nm, args, env)]
    if (nm == "bsearch" && (recv.is_a?(Array) || recv.is_a?(RbRange))) || (nm == "bsearch_index" && recv.is_a?(Array))
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      return [true, RbBinarySearch.new(self, recv, nm, blk).run()]
    if nm == '[]' && recv.is_a?(RbClass) && recv.subclass_of?(@c_set)
      return [true, @sets.from_values(recv, args)]
    if nm == "to_set" && lookup_class(recv).subclass_of?(@c_enumerable)
      klass = @c_set
      constructor = [recv]
      if args.size > 0
        builtin_warning("Enumerable#to_set with a class argument is deprecated", env)
        klass = args[0]
        constructor += args.slice(1, args.size - 1)
      return [true, call_method(klass, "new", constructor, kw, blk, env)]
    if (nm == "chain" && lookup_class(recv).subclass_of?(@c_enumerable)) || (nm == "+" && recv.is_a?(RbEnumerator))
      raise_exc("ArgumentError", "wrong number of arguments") if nm == "+" && args.size != 1
      return [true, composition(@c_chain, "chain", [recv] + args)]
    if recv == @c_enumerator && nm == "produce"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      raise_exc("ArgumentError", "no block given") if blk == nil
      return [true, composition(recv, "produce", args, blk)]
    if recv == @c_enumerator && nm == "product"
      if kw.size > 0
        keys = kw.keys.map ->(k) ":" + k
        raise_exc("ArgumentError", (keys.size == 1 ? "unknown keyword: " : "unknown keywords: ") + keys.join(", "))
      en = composition(@c_product, "product", args)
      return [true, en] if blk == nil
      enum_each(en, [], kw, blk, env)
      return [true, nil]
    if recv.is_a?(RbObject) && (recv.klass == @c_generator || recv.klass == @c_yielder)
      if nm == "initialize"
        raise_exc("FrozenError", "can't modify frozen object") if recv.frozen
        fn = recv.klass == @c_generator && args.size == 1 ? args[0] : blk
        raise_exc("LocalJumpError", "no block given") if fn == nil
        raise_exc("TypeError", "expected Proc") if !fn.is_a?(RbProc)
        recv.ivars["__block__"] = fn
        return [true, recv]
      if nm == "each" && recv.klass == @c_generator
        raise_exc("LocalJumpError", "no block given") if blk == nil
        y = RbObject.new(@c_yielder)
        y.ivars["__block__"] = blk
        return [true, call_proc(recv.ivars["__block__"], [y] + args, kw)]
    if recv == @c_regexp && nm == "last_match"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      md = env.match_cell[0]
      return [true, args.size == 0 || md == nil ? md : @matches.group(md, args[0], env)]
    if recv.is_a?(RbEnumerator) && recv.lazy_op != nil
      if nm == "initialize" || RB_LAZY_METHODS.include?(nm) || (blk == nil && RB_LAZY_ENUMS.include?(nm))
        return [true, @lazy.build(recv, nm, args, blk, env)]
    if recv.is_a?(RbObject) && recv.klass == @c_yielder
      receiver = recv.ivars["__block__"]
      case nm
      when "yield", "<<"
        raise_exc("ArgumentError", "wrong number of arguments") if nm == "<<" && args.size != 1
        value = call_proc(receiver, args, kw)
        return [true, nm == "<<" ? recv : value]
      when "to_proc" then return [true, receiver]
    if recv == nil
      if nm == "rationalize"
        raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 0..1)") if args.size > 1
        return [true, RbRational.new(0, 1)]
      if nm == "to_r" || nm == "to_c" || nm == "to_i" || nm == "to_f" || nm == "to_a" || nm == "to_h"
        raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 0)") if args.size > 0
      case nm
      when "to_i" then return [true, 0]
      when "to_f" then return [true, ~0.0]
      when "to_a" then return [true, []]
      when "to_h" then return [true, RbHash.new(self)]
      when "to_r" then return [true, RbRational.new(0, 1)]
      when "to_c" then return [true, RbComplex.new(0, 0)]
    # --- Class / Module methods ---
    if recv.is_a?(RbClass)
      if !default_alloc && (nm == "allocate" || nm == "new") && @loader.extensions.has_allocators
        alloc = @loader.extensions.allocator(recv)
        if alloc != nil
          obj = @loader.extensions.allocate(recv, alloc, env)
          if nm == "new"
            initialize_instance(obj, args, kw, blk, env)
          return [true, obj]
      if nm == "subclasses" || nm == "attached_object" || nm == "superclass"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, recv.subclasses.dup().reverse()] if nm == "subclasses"
        if nm == "attached_object"
          raise_exc("TypeError", "'" + recv.name + "' is not a singleton class") if recv.attached == nil
          return [true, recv.attached]
        raise_exc("TypeError", "uninitialized class") if !recv.initialized
        return [true, recv.superclass]
      return [true, initialize_class(recv, args, blk, env)] if nm == "initialize"
      if nm == "allocate" || nm == "new"
        if recv == @trace.location
          return [false, nil] if nm == "new"
          raise_exc("TypeError", "allocator undefined for " + recv.name)
        raise_exc("TypeError", "can't instantiate uninitialized class") if !recv.initialized
        raise_exc("TypeError", "can't create instance of singleton class") if recv.attached != nil
        # Only the generic Class#new path below can set this flag.
        # Custom new methods and extension allocators already ran lookup.
        if nm == "new" && recv.ordinary_allocator && recv.struct_members == nil
          return [true, new_instance(recv, args, kw, blk, env)]
        if recv == @c_class
          cls = allocate_class()
          return [true, nm == "allocate" ? cls : initialize_class(cls, args, blk, env)]
      return [true, @symbols.all()] if recv == @c_symbol && nm == "all_symbols"
      if recv == @c_module && nm == "nesting"
        chain = env.cref
        return [true, []] if chain == nil || chain.size == 0
        start = chain[0] == @c_object ? 1 : 0
        return [true, chain.slice(start, chain.size - start).dup().reverse()]
      if nm == "new" && (recv == @c_mutex || recv == @sync_objects.condition || recv == @sync_objects.queue || recv == @sync_objects.bounded)
        return [true, @sync_objects.construct(recv, args, env)]
      if recv == @c_fiber || (nm == "new" && recv.subclass_of?(@c_fiber))
        fiber_result = @tasks.on_fiber_class(recv, nm, args, kw, blk, env)
        return fiber_result if fiber_result[0]
      if recv == @trace.backtrace && nm == "limit"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, @errors.backtrace_limit]
      if recv == @c_thread || ((nm == "new" || nm == "start" || nm == "fork") && recv.subclass_of?(@c_thread))
        task_result = @tasks.on_thread_class(recv, nm, args, kw, blk, env)
        return task_result if task_result[0]
      if (nm == "allocate" || nm == "new") && (recv.subclass_of?(@c_chain) || recv.subclass_of?(@c_product))
        kind = recv.subclass_of?(@c_chain) ? "chain" : "product"
        return [true, composition(recv, kind, nm == "allocate" ? nil : args)]
      if recv == @c_lazy && (nm == "allocate" || nm == "new")
        en = @lazy.stage(nil, "initialize", [], nil)
        return [true, nm == "new" ? @lazy.init(en, args, blk) : en]
      return @files.query("stat", args, env) if recv == @c_file_stat && nm == "new"
      if (nm == "foreach" || nm == "readlines") && recv.subclass_of?(@c_io)
        return [true, @files.file_lines(recv, nm, args, kw, blk, env)]
      if nm == "try_convert" && recv.subclass_of?(@c_io)
        return [true, @files.try_io(args[0], env)]
      if recv == @buffers.klass
        buffer_result = @buffers.construct(nm, args, blk, env)
        return buffer_result if buffer_result[0]
      if (nm == "new" || nm == "open" || nm == "allocate") && recv.subclass_of?(@c_stringio)
        return [true, @string_streams.construct(recv, nm, args, kw, blk, env)]
      if nm == "select" && recv.subclass_of?(@c_io)
        return [true, RbIOWait.new(self, @files, env).select(args)]
      if nm == "pipe" && recv.subclass_of?(@c_io)
        return [true, @files.pipe(recv, args, kw, blk, env)]
      if (nm == "new" || nm == "open" || nm == "for_fd" || nm == "sysopen") && recv.subclass_of?(@c_io)
        return [true, @files.attach(recv, nm, args, kw, blk, env)]
      if nm == "_load" && recv.subclass_of?(@c_time)
        return [true, @marshal.restore_time(recv, args[0], RbHash.new(self))]
      if (nm == "utc" || nm == "gm" || nm == "local" || nm == "mktime" || nm == "new" || nm == "now" || nm == "at") && recv.subclass_of?(@c_time)
        return [true, @clock.construct(recv, nm, args, kw, env)]
      if recv == @c_integer && (nm == "sqrt" || nm == "try_convert")
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, rb_integer_sqrt(rb_to_int(args[0], env))] if nm == "sqrt"
        return [true, rb_to_int(args[0], env, true)]
      if unallocatable_class?(recv)
        raise_exc("TypeError", "allocator undefined for " + recv.name) if nm == "allocate"
        return [false, nil] if nm == "new"
      if (nm == "new" || nm == "allocate" || nm == "try_convert" || nm == '[]') && recv.subclass_of?(@c_hash)
        return [true, hash_class_method(recv, nm, args, kw, blk, env)]
      if (nm == "new" || nm == "allocate" || nm == '[]') && recv.subclass_of?(@c_array)
        return [true, make_array(recv, nm, args, kw, blk, env)]
      if recv == @c_array && nm == "try_convert"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, try_array(args[0], env)]
      return [true, @errors.tty?()] if nm == "to_tty?" && recv.subclass_of?(@c_exception)
      if nm == "exception" && recv.subclass_of?(@c_exception)
        # The inherited Exception.exception calls initialize directly,
        # even if the subclass has its own singleton new.
        return [true, @errors.construct(recv, args, kw, blk, env)]
      if (nm == "new" || nm == "[]") && recv.struct_members != nil
        return [true, @records.construct(recv, args, kw, blk, env)]
      if (nm == "new" && recv.subclass_of?(@c_struct)) || (nm == "define" && recv == @c_data)
        return [true, @records.define_class(recv, args, kw, blk, env)]
      if (nm == "new" || nm == "allocate" || nm == "compile") && recv.subclass_of?(@c_regexp)
        return [true, @regexps.build(recv, args, kw, blk, env, nm == "allocate")]
      if nm == "allocate"
        raise_exc("TypeError", "allocator undefined for " + recv.name) if recv.subclass_of?(@c_proc)
        raise_exc("NoMethodError", "undefined method allocate for MatchData") if recv == @c_match_data
        return [true, RbException.new(recv.name, recv.name, recv)] if recv.subclass_of?(@c_exception)
        return [true, RbRange.new(nil, nil, false, recv, false)] if recv.subclass_of?(@c_range)
        return [true, RbEnumerator.new()] if recv == @c_enumerator
        return [true, RbString.new("", RB_ENC_BINARY, false, recv == @c_string ? nil : recv)] if recv.subclass_of?(@c_string)
        return [true, @space.track(RbObject.new(recv), env)]
      if nm == "new"
        if recv.is_a?(RbClass) && recv.subclass_of?(@c_module)
          mod = RbModule.new("")
          mod.module_class = recv
          mod.name = "#<Module:0x" + (wvalue_bits(mod) & 0xffffffffffff).to_s(16) + ">"
          if lookup_method_on(mod, "initialize") != nil
            call_method(mod, "initialize", args, kw, blk, env)
          elsif blk != nil
            dispatch_builtin(mod, "module_eval", [], RB_EMPTY_KW, blk, env)
          return [true, mod]
        if recv.subclass_of?(@c_proc)
          raise_exc("ArgumentError", "tried to create Proc object without a block") if blk == nil
          return [true, blk] if class_of(blk) == recv
          proc = @callables.copy(blk, false, RB_EMPTY_KW)
          proc.klass = recv
          init = cached_lookup(recv, "initialize")
          invoke_rb_method(init, proc, args, kw, blk) if init != nil
          return [true, proc]
        if recv.subclass_of?(@c_string)
          str = RbString.new("", RB_ENC_BINARY, false, recv == @c_string ? nil : recv)
          init = lookup_method_on(str, "initialize")
          if init == nil
            dispatch_string(str, "initialize", args, kw, blk, env)
          else
            invoke_rb_method(init, str, args, kw, blk)
          return [true, str]
        if recv.subclass_of?(@c_range)
          raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2 || args.size > 3
          return [true, make_range(args[0], args[1], args.size > 2 && rb_truthy?(args[2]), env, recv)]
        if recv == @c_enumerator
          return [true, initialize_enum(RbEnumerator.new(), args, blk)]
        if recv == @c_yielder || recv == @c_generator
          return dispatch_builtin(RbObject.new(recv), "initialize", args, kw, blk, env)
        if recv.subclass_of?(@c_exception)
          return [true, @errors.construct(recv, args, kw, blk, env)]
        recv.ordinary_allocator = true
        return [true, new_instance(recv, args, kw, blk, env)]
    if recv.is_a?(RbModule)
      if nm == "attr" || nm == "attr_reader" || nm == "attr_accessor" || nm == "attr_writer"
        return [true, define_attributes(recv, nm, args, env)]
      if nm == "const_missing"
        key = rb_to_s(args[0])
        @names.uninitialized(recv, key, env)
      return [true, nil] if nm == "const_added" || nm == "inherited" || nm == "method_added" || nm == "method_removed" || nm == "method_undefined"
      if recv == @c_kernel && (nm == "autoload" || nm == "autoload?")
        return [true, @names.dispatch(autoload_scope(env), nm, args, env)]
      if nm == "const_defined?" || nm == "const_get" || nm == "const_set" || nm == "const_source_location" ||
         nm == "remove_const" || nm == "private_constant" || nm == "public_constant" || nm == "autoload" || nm == "autoload?"
        return [true, @names.dispatch(recv, nm, args, env)]
      if nm == "include" || nm == "prepend"
        return [true, mixin(recv, nm, args, env)]
      if nm == "included_modules"
        modules = []
        recv.ancestors().each ->(m)
          modules.push(m) if m != recv && !m.is_a?(RbClass)
        return [true, modules]
      if nm == "alias_method"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
        key = @names.string_name(args[0], env)
        original_name = @names.string_name(args[1], env)
        return [true, alias_entry(recv, key, original_name, env)]
      if nm == "define_method"
        return [true, define_from_callable(recv, args, blk, env)]
      return [true, recv.ancestors()] if nm == "ancestors"
      if nm == "name"
        return [true, nil] if recv.name.starts_with?("#<") && recv.name.ends_with?(">")
        if recv.name_string == nil || recv.name_string.data != recv.name
          enc = recv.name.ascii?() ? RB_ENC_ASCII : RB_ENC_UTF8
          recv.name_string = RbString.new(recv.name, enc, true)
        return [true, recv.name_string]
      if nm == "private" || nm == "protected" || nm == "public" || nm == "module_function"
        raise_exc("TypeError", "module_function must be called for modules") if nm == "module_function" && recv.is_a?(RbClass)
        if args.size == 0
          env.visibility[0] = nm
          return [true, nil]
        selectors = args.size == 1 && args[0].is_a?(Array) ? args[0] : args
        selectors.each ->(selector)
          name = method_name_arg(selector, env)
          original = recv.methods[name]
          original = alias_target(recv, name, env) if original == nil
          original = alias_target(@c_object, name, env) if original == nil && !recv.is_a?(RbClass)
          if original == nil || original.undefined
            raise_exc("NameError", "undefined method `" + name + "' for " + recv.name)
          if nm == "module_function"
            recv.methods[name] = original.visible_as("private")
            publish_module_method(recv, name, original)
            method_hook(singleton_class_of(recv), "method_added", name, env)
          elsif original.visibility != nm
            if !recv.methods.has_key?(name) && original.owner != recv && original.builtin_name == nil
              recv.methods[name] = inherited_visibility(recv, name, original, nm)
              method_hook(recv, "method_added", name, env)
            else
              recv.methods[name] = original.visible_as(nm)
          @method_epoch += 1
        return [true, args.size == 1 ? args[0] : args]
      if nm == "ruby2_keywords"
        check_ivar_write(recv)
        raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
        args.each ->(a)
          name = method_name_arg(a, env)
          method = recv.lookup_method(name)
          if method == nil || method.undefined
            @names.name_error(recv, name, "undefined method '" + name + "' for " + recv.name)
          @callables.mark_keywords(method, env)
        return [true, nil]
      if nm == "private_class_method" || nm == "public_class_method"
        target = singleton_class_of(recv)
        mode = nm == "private_class_method" ? "private" : "public"
        call_method(target, mode, args, RB_EMPTY_KW, nil, env)
        return [true, recv]
      if nm == "deprecate_constant"
        return [true, @names.dispatch(recv, nm, args, env)]
      if nm == "singleton_class?"
        return [true, recv.attached != nil]
      if nm == "undefined_instance_methods"
        undefined = []
        recv.methods.each ->(name, entry) undefined.push(@symbols.intern(name)) if entry.undefined
        return [true, undefined]
      if nm == "set_temporary_name"
        return [true, @names.set_temporary(recv, args, env)]
      if nm == "class_variables"
        inc_inh = args.size == 0 || rb_truthy?(args[0])
        out = []
        seen = {}
        ms = inc_inh ? recv.ancestors() : [recv]
        ms.each ->(m)
          ks = m.cvars.keys
          ki = 0
          while ki < ks.size
            k = ks[ki]
            if !seen.has_key?(k)
              seen[k] = true
              out.push(RbSym.new(k))
            ki += 1
        return [true, out]
      if nm == "class_variable_defined?" || nm == "class_variable_get" || nm == "class_variable_set" || nm == "remove_class_variable"
        arity = nm == "class_variable_set" ? 2 : 1
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
        cvn = @names.string_name(args[0], env)
        if !cvn.starts_with?("@@") || !rb_symbol_literal?(cvn)
          @names.name_error(recv, cvn, "wrong class variable name " + cvn, args[0])
        return [true, class_var(recv, nm, cvn, arity == 2 ? args[1] : nil)]
      if recv == @c_math && RB_MATH_FUNCTIONS.include?(nm)
        return [true, @math.dispatch(nm, args, env)]
      if recv == @c_json
        if nm == "parse"
          return [true, rb_from_tungsten(JSON.parse(rb_to_s(args[0])))]
        if nm == "generate" || nm == "dump"
          return [true, RbString.new(JSON.encode(rb_to_tungsten(args[0])))]
      if recv == @c_encoding
        found = @encodings.dispatch(nm, args, env)
        return found if found[0]
      if nm == "class_eval" || nm == "module_eval"
        if blk != nil
          raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 0)") if args.size != 0
          cenv = RbEnv.new(blk.env, recv, blk.env.block, blk.def_frame_id, blk.env.cref, recv)
          cenv.break_id = blk.break_id
          cenv.match_cell = blk.env.match_cell
          cenv.activated = blk.activated
          bind_params(blk.params, [recv], RB_EMPTY_KW, nil, cenv, blk.env)
          hoist_locals(blk.body, cenv)
          return [true, eval_stmts(blk.body, cenv)]
        raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 1..3)") if args.size < 1 || args.size > 3
        source = require_string(args[0], env).data
        site = env.call_site
        fnm = "(eval)"
        if args.size > 1
          fnm = require_string(args[1], env).data
        elsif site != nil && site.filename != nil
          fnm = "(eval at " + site.filename + ":" + site.line.to_s + ")"
        scopes = env.cref == nil ? [recv] : env.cref + [recv]
        cenv = RbEnv.new(env, recv, nil, env.frame_id, scopes, recv)
        cenv.eval_source = true
        first = args.size > 2 ? rb_to_int(args[2], env) : 1
        ast = rb_parse_safe(source, fnm, first)
        @coverage.register(ast, source, fnm, first, true) if @coverage.running
        return [true, eval_node(ast, cenv)]
      if nm == "class_exec" || nm == "module_exec"
        if blk != nil
          cenv = RbEnv.new(blk.env, recv, blk.env.block, blk.def_frame_id, blk.env.cref, recv)
          cenv.break_id = blk.break_id
          cenv.match_cell = blk.env.match_cell
          bind_params(blk.params, args, kw, nil, cenv, blk.env)
          hoist_locals(blk.body, cenv)
          return [true, eval_stmts(blk.body, cenv)]
        raise_exc("LocalJumpError", "no block given")
      if nm == "constants"
        inc_inh = args.size == 0 || rb_truthy?(args[0])
        out = []
        seen = {}
        ms = inc_inh ? recv.ancestors() : [recv]
        if recv == @c_module && args.size == 0
          ms = env.cref == nil ? [@c_object] : env.cref
        mi = 0
        while mi < ms.size
          m = ms[mi]
          break if m == @c_object && recv != @c_object && !(recv == @c_module && args.size == 0)
          (m.constants.keys + m.autoloads.keys).each ->(k)
            if !seen.has_key?(k)
              seen[k] = true
              enc = m.constant_encodings[k]
              out.push(@symbols.intern(k, enc == nil ? RB_ENC_UTF8 : enc)) if !m.private_constants.has_key?(k)
          mi += 1
        return [true, out]
      if nm == "instance_method" || nm == "public_instance_method"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        name = method_name_arg(args[0], env)
        method = env.activated == nil ? nil : @refinements.find(recv, name, env.activated)
        method = recv.lookup_method(name) if method == nil
        if method != nil && method.visibility != "public" && nm == "public_instance_method"
          raise_exc("NameError", "method " + name + " is " + method.visibility)
        native = recv.subclass_of?(@c_kernel) && (RB_KERNEL_PUBLIC.include?(name) || (nm == "instance_method" && @kernel_private.include?(name)))
        if (method != nil && method.undefined) || (method == nil && !native && builtin_arity(recv, name) == nil)
          @names.name_error(recv, name, "undefined method " + name + " for " + recv.name)
        return [true, method_object(@c_unbound_method, recv, name, method)]
      if nm == "instance_methods" || nm == "public_instance_methods"
        inc_inh = args.size == 0 || rb_truthy?(args[0])
        out = []
        seen = {}
        ms = inc_inh ? recv.ancestors() : [recv]
        ms = ms + recv.refined_type.ancestors() if inc_inh && recv.refined_type != nil
        ms.each ->(m)
          if m == @c_proc
            ["==", "eql?", "call", "yield", "[]", "===", "binding", "arity", "lambda?", "curry", "parameters", "source_location", "<<", ">>", "to_proc", "ruby2_keywords"].each ->(selector)
              out.push(@symbols.intern(selector)) if !seen.has_key?(selector)
              seen[selector] = true
          if m == @c_basic_object
            RB_BASIC_PUBLIC.each ->(key)
              out.push(@symbols.intern(key)) if !seen.has_key?(key)
              seen[key] = true
          if m == @c_module
            (RB_MODULE_VARIADIC + RB_MODULE_UNARY + ["alias_method", "define_method", "name"]).each ->(method_name)
              seen[method_name] = true
              out.push(@symbols.intern(method_name))
          if m == @c_kernel
            RB_KERNEL_PUBLIC.each ->(key)
              if !seen.has_key?(key) && !m.methods.has_key?(key)
                out.push(@symbols.intern(key))
                seen[key] = true
          if m == @c_complex
            RB_COMPLEX_UNDEFINED.each ->(key)
              seen[key] = true if !m.methods.has_key?(key)
          if m == @c_numeric || m == @c_string || m == @c_stringio
            keys = m == @c_numeric ? RB_NUMERIC_ZERO + RB_NUMERIC_ONE + ["step"] : (m == @c_string ? RB_STRING_SIGNATURES.keys : @string_streams.signatures.keys)
            keys.each ->(key)
              if !seen.has_key?(key) && !m.methods.has_key?(key)
                seen[key] = true
                out.push(@symbols.intern(key))
          if m == @c_lazy
            RB_LAZY_METHODS.each ->(method_name)
              seen[method_name] = true
              out.push(RbSym.new(method_name))
          m.methods.each ->(k, v)
            if !seen.has_key?(k)
              seen[k] = true
              if !v.undefined && (v.visibility == "public" || (nm == "instance_methods" && v.visibility == "protected"))
                out.push(RbSym.new(k))
        return [true, out]
      if nm == "private_instance_methods" || nm == "protected_instance_methods"
        inc_inh = args.size == 0 || rb_truthy?(args[0])
        out = []
        kind = nm == "private_instance_methods" ? "private" : "protected"
        visible = {}
        owners = inc_inh ? recv.ancestors() : [recv]
        owners.each ->(owner)
          owner.methods.each ->(key, method)
            if !visible.has_key?(key)
              visible[key] = true
              out.push(RbSym.new(key)) if !method.undefined && method.visibility == kind
        if nm == "private_instance_methods" && (recv == @c_module || (inc_inh && recv.subclass_of?(@c_module)))
          "const_added private protected public module_function remove_const append_features prepend_features extend_object included extended prepended method_added method_removed method_undefined".split(" ").each ->(key)
            out.push(RbSym.new(key)) if !visible.has_key?(key) && !(recv == @c_class && key == "module_function")
        if nm == "private_instance_methods" && (recv == @c_math || (inc_inh && recv.subclass_of?(@c_math)))
          RB_MATH_FUNCTIONS.each ->(name) out.push(RbSym.new(name))
        if nm == "private_instance_methods" && (recv == @c_kernel || (inc_inh && recv.subclass_of?(@c_kernel)))
          @kernel_private.each ->(selector)
            out.push(RbSym.new(selector)) if !visible.has_key?(selector)
        if nm == "private_instance_methods" && (recv == @c_basic_object || (inc_inh && recv.is_a?(RbClass)))
          @basic_private.each ->(selector)
            out.push(RbSym.new(selector)) if !visible.has_key?(selector)
        if nm == "private_instance_methods" && recv.is_a?(RbClass)
          if !visible.has_key?("initialize") && (inc_inh || recv == @sync_objects.queue || recv == @sync_objects.bounded || recv == @c_basic_object || recv == @c_stringio || recv == @c_range || recv == @c_hash || recv == @c_string || recv == @c_array || recv.subclass_of?(@c_enumerator) || recv == @c_yielder || recv == @c_generator)
            out.push(RbSym.new("initialize"))
          out.push(RbSym.new("initialize_copy")) if recv == @c_product || recv == @c_chain
        return [true, out]
      if nm == "method_defined?" || nm == "public_method_defined?"
        mnm = @names.string_name(args[0], env)
        return [true, true] if recv == @c_kernel && (mnm == "to_enum" || mnm == "enum_for")
        inc_inh = args.size < 2 || rb_truthy?(args[1])
        found = inc_inh ? recv.lookup_method(mnm) : recv.methods[mnm]
        if found == nil && builtin_arity(recv, mnm) != nil
          return [true, true]
        return [true, found != nil && !found.undefined && (found.visibility == "public" || (nm == "method_defined?" && found.visibility == "protected"))]
      if nm == "private_method_defined?" || nm == "protected_method_defined?"
        which = nm == "private_method_defined?" ? "private_instance_methods" : "protected_instance_methods"
        names = call_method(recv, which, args.size > 1 ? [args[1]] : [], RB_EMPTY_KW, nil, env)
        return [true, names.include?(RbSym.new(@names.string_name(args[0], env)))]
      if nm == "undef_method"
        args.each ->(a)
          key = a.is_a?(RbSym) ? a.name : require_string(a, env).data
          undefine(recv, key, env)
        return [true, recv]
      if nm == "remove_method"
        args.each ->(a)
          key = a.is_a?(RbSym) ? a.name : require_string(a, env).data
          raise_exc("FrozenError", "can't modify frozen module") if recv.frozen
          if recv == @c_basic_object && @basic_private.include?(key) && !recv.methods.has_key?(key)
            @basic_private.delete(key)
          elsif !recv.methods.has_key?(key) || recv.methods[key].undefined
            raise_exc("NameError", "method `" + key + "' not defined in " + recv.name)
          recv.methods.delete(key)
          @method_epoch += 1
          method_hook(recv, "method_removed", key, env)
        return [true, recv]
      if nm == "include?"
        raise_exc("TypeError", "expected Module") if !args[0].is_a?(RbModule) || args[0].is_a?(RbClass)
        return [true, recv.subclass_of?(args[0]) && recv != args[0]]
      if nm == "<" || nm == "<=" || nm == ">" || nm == ">=" || nm == "<=>"
        o = args[0]
        if !o.is_a?(RbModule)
          return [true, nil] if nm == "<=>"
          raise_exc("TypeError", "compared with non class/module")
        if recv == o
          return [true, 0] if nm == "<=>"
          return [true, nm == "<=" || nm == ">="]
        if recv.subclass_of?(o)
          return [true, -1] if nm == "<=>"
          return [true, nm == "<" || nm == "<="]
        if o.subclass_of?(recv)
          return [true, 1] if nm == "<=>"
          return [true, nm == ">" || nm == ">="]
        return [true, nil]
      if (recv == @c_file || recv == @c_io) && (nm == "read" || nm == "binread" || nm == "write" || nm == "binwrite")
        return [true, @files.transfer(nm, args, kw, env)]
      if recv == @c_file || recv == @c_file_test
        case nm
        when "umask" then return [true, @files.umask(args, env)]
        when "truncate" then return [true, @files.truncate_file(nil, args, env)]
        when "stat", "lstat", "ftype", "size", "size?", "zero?", "empty?", "atime", "mtime", "ctime", "birthtime", "exist?", "exists?", "file?", "directory?", "symlink?", "identical?", "chardev?", "blockdev?", "socket?", "pipe?", "world_readable?", "world_writable?", "sticky?", "setuid?", "setgid?", "owned?", "grpowned?", "readable?", "readable_real?", "writable?", "writable_real?", "executable?", "executable_real?"
          return @files.query(nm, args, env)
        when "utime", "lutime", "chown", "lchown", "mkfifo"
          return [true, @files.update_metadata(nm, args, env)]
        when "delete", "unlink", "chmod", "lchmod", "symlink", "readlink", "link", "rename"
          return [true, @files.modify(nm, args, env)]
        when "path", "split", "dirname", "basename", "extname", "expand_path", "absolute_path", "absolute_path?", "realpath", "realdirpath", "join", "fnmatch", "fnmatch?"
          return [true, @files.path_method(nm, args, env)]
      if recv == @coverage.mod && RB_COVERAGE_METHODS.include?(nm)
        return [true, @coverage.dispatch(nm, args, kw, env)]
      if recv == @c_object_space
        if @space.extended && RB_SPACE_METHODS.include?(nm)
          return [true, @space.extension(nm, args, blk)]
        case nm
        when "define_finalizer", "undefine_finalizer" then return [true, @finalizers.update(nm, args, blk, env)]
        when "each_object" then return [true, @space.each_object(recv, args, blk, env)]
        when "_id2ref" then return [true, @space.id_to_ref(args, env)]
      if recv == @c_dir
        case nm
        when "glob", "[]" then return [true, @directories.glob(nm, args, kw, blk, env)]
        when "mkdir"
          return [true, @files.mkdir(args, env)]
        when "delete", "unlink", "rmdir"
          return [true, @directories.remove(args, env)]
        when "pwd", "getwd" then return [true, RbString.new(File.expand_path("."))]
        when "home" then return [true, @directories.home(args, env)]
        when "chdir", "fchdir" then return [true, @directories.change(args, nm == "fchdir", blk, env)]
        when "chroot"
          # Changing the host process root is never available to a guest.
          path = @files.path(args[0], env)
          raise_exc("Errno::EPERM", "Operation not permitted - " + path)
        when "exist?" then return [true, File.directory?(@files.path(args[0], env))]
        when "entries", "children", "open", "foreach", "each_child", "empty?", "for_fd"
          return [true, @directories.class_call(nm, args, kw, blk, env)]
      if nm == "popen" && recv.subclass_of?(@c_io)
        return [true, @processes.popen(recv, args, kw, blk, env)]
      if nm == "copy_stream" && recv.subclass_of?(@c_io)
        return [true, @files.copy_stream(args, env)]
      if recv == @c_signal
        if nm == "list"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
          return [true, @signals.list()]
        if nm == "signame"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
          return [true, @signals.name(rb_to_int(args[0], env))]
        return [true, @signals.trap(args, blk, env)] if nm == "trap"
      if recv == @c_process_status && nm == "wait"
        return [true, @processes.wait_for("status", args, env)]
      if recv == @c_process
        return [true, @process_stats.control(nm, args, env)] if RB_PROCESS_CONTROL.include?(nm)
        case nm
        when "daemon" then return [true, @processes.daemon(args)]
        when "setproctitle" then return [true, @processes.title(args, env)]
        when "warmup"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
          return [true, true]
        when "argv0", "pid", "ppid", "getpgrp", "last_status"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
          return [true, @processes.argv0] if nm == "argv0"
          return [true, process_id()] if nm == "pid"
          return [true, @globals["$?"]] if nm == "last_status"
          return [true, nm == "ppid" ? rb_parent_pid(0) : rb_group_id(0)]
        when "getpgid"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
          group = rb_group_id(rb_to_int(args[0], env))
          raise_exc("Errno::ESRCH", "No such process") if group == 0xffffffff
          return [true, group]
        when "fork", "_fork"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
          return [true, @processes.fork_child(nm == "_fork", blk)]
        when "kill" then return [true, @processes.signal(args, env)]
        when "wait", "waitpid", "wait2", "waitpid2", "waitall"
          return [true, @processes.wait_for(nm, args, env)]
        when "clock_gettime", "clock_getres"
          return [true, @process_stats.clock(args, nm == "clock_getres", env)]
        when "times"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
          return [true, @process_stats.times()]
        when "getrlimit", "detach"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
          return [true, @processes.detach(args[0], env)] if nm == "detach"
          return [true, @process_stats.limit(args[0], env)]
        when "euid", "uid", "gid", "egid", "groups"
          raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
          return [true, @files.identity(nm)]
      if recv == @c_gc && RB_GC_METHODS.include?(nm)
        return [true, @space.gc(nm, args, kw, env)]
      if recv == @space.profiler && RB_GC_PROFILER_METHODS.include?(nm)
        return [true, @space.profile(nm, args, env)]
      if recv == @c_hash
        case nm
        when "ruby2_keywords_hash?"
          raise_exc("TypeError", "wrong argument type (expected Hash)") if args.size == 0 || !args[0].is_a?(RbHash)
          return [true, args[0].ruby2_kw]
        when "ruby2_keywords_hash"
          raise_exc("TypeError", "no implicit conversion into Hash") if args.size == 0 || !args[0].is_a?(RbHash)
          nh = args[0].dup()
          nh.ruby2_kw = true
          return [true, nh]
      if recv == @c_warning
        case nm
        when "[]", "[]="
          raise_exc("TypeError", "category must be a Symbol") if !args[0].is_a?(RbSym)
          key = args[0].name
          raise_exc("ArgumentError", "unknown category: " + key) if !@warnings.has_key?(key)
          return [true, @warnings[key]] if nm == "[]"
          @warnings[key] = rb_truthy?(args[1])
          return [true, args[1]]
      if recv == @c_regexp
        case nm
        when "escape", "quote", "union", "linear_time?", "try_convert", "timeout", "timeout="
          return [true, @regexps.class_call(nm, args, kw, env)]
    if recv.is_a?(RbObject) && (recv.klass == @c_method || recv.klass == @c_unbound_method)
      target = recv.ivars["__receiver__"]
      name = recv.ivars["__name__"]
      bound = recv.ivars["__method__"]
      if recv.klass == @c_method
        return [true, @callables.compose(recv, nm, args, env)] if nm == "<<" || nm == ">>"
        if nm == "curry"
          pr = call_method(recv, "to_proc", [], RB_EMPTY_KW, nil, env)
          return [true, @callables.curry(pr, args, env)]
      case nm
      when "super_method"
        return [true, super_method(target, bound, recv.klass == @c_unbound_method)]
      when "inspect", "to_s"
        unbound = recv.klass == @c_unbound_method
        owner = reflected_owner(target, name, bound, unbound)
        return [true, @callables.describe_method(recv.klass.name, target, name, bound, owner, unbound)]
      when "original_name" then return [true, @symbols.intern(bound == nil ? name : bound.name)]
      when "source_location"
        return [true, nil] if bound == nil || bound.source_node == nil
        node = bound.source_node
        return [true, [RbString.new(node.filename), node.line]]
      when "parameters"
        if bound == nil || bound.builtin_name != nil
          arity = call_method(recv, "arity", [], RB_EMPTY_KW, nil, env)
          return [true, [[RbSym.new("rest")]]] if arity == nil || arity < 0
          formal = []
          arity.times -> formal.push([RbSym.new("req")])
          return [true, formal]
        return [true, parameter_names(bound.params, true)]
      when "unbind"
        return [false, nil] if recv.klass != @c_method
        return [true, method_object(@c_unbound_method, reflected_owner(target, name, bound, false), name, bound)]
      when "bind", "bind_call"
        return [false, nil] if recv.klass != @c_unbound_method
        raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || (nm == "bind" && args.size > 1)
        owner = reflected_owner(target, name, bound, true)
        if owner.is_a?(RbClass) && owner.attached != nil && args[0].is_a?(RbModule)
          singleton_class_of(args[0])
        if owner.is_a?(RbClass) && !lookup_class(args[0]).subclass_of?(owner) && !class_of(args[0]).subclass_of?(owner)
          raise_exc("TypeError", "bind argument must be an instance of " + target.name)
        obj = method_object(@c_method, args[0], name, bound)
        return [true, obj] if nm == "bind"
        return [true, call_method(obj, "call", args.slice(1, args.size - 1), kw, blk, env)]
      when "receiver" then return [true, target]
      when "name" then return [true, RbSym.new(name)]
      when "arity"
        return [true, callable_arity(bound.params, true)] if bound != nil
        owner = recv.klass == @c_method ? class_of(target) : target
        count = builtin_arity(owner, name)
        return [true, count == nil ? -1 : count]
      when "owner"
        return [true, reflected_owner(target, name, bound, recv.klass == @c_unbound_method)]
      when "call", "[]", "==="
        if bound != nil
          return [true, invoke_rb_method(bound, target, args, kw, blk)]
        # A bound native method retains the selected implementation,
        # including when a singleton method shadows it after binding.
        return [true, call_builtin(target, name, args, kw, blk, env)]
      when "to_proc"
        invoke = ->(pos, keywords)
          call_method(recv, "call", pos, keywords, nil, env)
        proc = RbProc.new(bound == nil ? [] : bound.params, nil, env, target, true, invoke, 0)
        proc.bound_method = recv
        proc.site = bound.source_node if bound != nil
        return [true, proc]
    if recv.is_a?(RbTraceLocation)
      location_result = @trace.dispatch(recv, nm)
      return location_result if location_result[0]
    if recv.is_a?(RbObject) && recv.klass == @tasks.group_class
      group_result = @tasks.on_group(recv, nm, args)
      return group_result if group_result[0]
    if recv.is_a?(RbObject) && recv.ivars.has_key?("__readers__")
      if recv.klass == @c_mutex
        sync_result = @sync_objects.on_mutex(recv, nm, args, blk)
      elsif recv.klass == @sync_objects.condition
        sync_result = @sync_objects.on_condition(recv, nm, args)
      else
        sync_result = @sync_objects.on_queue(recv, nm, args, kw, env)
      return sync_result if sync_result[0]
    if recv.is_a?(RbObject) && recv.ivars.has_key?("__task__")
      if recv.klass.subclass_of?(@c_fiber)
        task_result = @tasks.on_fiber(recv, nm, args, kw, env)
      else
        task_result = @tasks.on_thread(recv, nm, args, kw, blk, env)
      return task_result if task_result[0]
    if recv.is_a?(RbObject) && recv.time_value != nil
      return [true, @marshal.dump_time(recv.time_value)] if nm == "_dump"
      time_result = @clock.dispatch(recv, nm, args, env)
      return time_result if time_result[0]
    if recv.is_a?(RbObject) && recv.klass == @buffers.klass && recv.ivars.has_key?("__io_buffer__")
      buffer_result = @buffers.dispatch(recv, nm, args, blk, env)
      return buffer_result if buffer_result[0]
    if recv.is_a?(RbObject) && recv.klass == @c_file_stat
      stat_result = @files.stat_method(recv, nm, args, env)
      return stat_result if stat_result[0]
    if recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_stringio)
      stream_result = @string_streams.dispatch(recv, nm, args, kw, blk, env)
      return stream_result if stream_result[0]
    if recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_io) && !recv.ivars.has_key?("__file__") && !recv.ivars.has_key?("__fileno__")
      return [true, recv] if nm == "to_io"
      raise_exc("IOError", "uninitialized stream") if io_builtin?(recv, nm)
    if nm == "printf" && recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_io)
      return [true, printf_to(recv, args, kw, env)]
    if recv.is_a?(RbObject) && recv.ivars.has_key?("__file__")
      file_result = @files.dispatch(recv, nm, args, env, kw, blk)
      return file_result if file_result[0]
    elsif recv.is_a?(RbObject) && recv.klass == @c_io
      case nm
      when "external_encoding", "internal_encoding", "set_encoding"
        return [true, @files.stream_encoding(recv, nm, args, kw, env)]
      when "reopen" then return [true, @files.reopen_standard(recv, args, kw, env)]
      when "close"
        recv.ivars["__closed__"] = true
        return [true, nil]
      when "closed?" then return [true, recv.ivars["__closed__"] == true]
      when "puts", "print", "putc" then return [true, @files.output(recv, nm, args, env)]
      when "wait", "wait_writable", "wait_readable", "wait_priority"
        return [true, RbIOWait.new(self, @files, env).wait(recv, nm, args)]
      when "fileno", "to_i" then return [true, recv.ivars["__fileno__"]]
      when "stat" then return @files.query("stat", [recv], env)
      when "ungetc", "ungetbyte", "gets", "readline", "readlines", "read", "readpartial", "read_nonblock", "getc", "getbyte", "each_line", "each_byte", "each_char", "each_codepoint", "readbyte", "readchar", "eof", "eof?", "binmode", "binmode?"
        raise_exc("IOError", "not opened for reading") if recv.ivars["__fileno__"] != 0
        raise_exc("IOError", "closed stream") if recv.ivars["__closed__"]
        raise_exc("NotImplementedError", "native standard input unavailable") if !@stream_output
        reader = recv.ivars["__reader__"]
        if reader == nil
          reader = @files.duplicate_standard(recv, RbObject.new(@c_io), env)
          recv.ivars["__reader__"] = reader
        return @files.dispatch(reader, nm, args, env, kw, blk)
      when "tty?", "isatty" then return [true, false]  # VM streams are buffered
      when "flush" then return [true, recv]
      when "write", "<<", "syswrite"
        dest = recv.ivars["__redirect__"]
        return [true, call_method(dest, nm, args, kw, blk, env)] if dest != nil
        n = 0
        args.each ->(part)
          str = rb_to_s(part)
          write_output(recv.ivars["__fileno__"], str)
          n += str.size
        return [true, nm == "<<" ? recv : n]
      when "sync" then return [true, recv.ivars["@sync"] == true]
      when "sync="
        recv.ivars["@sync"] = rb_truthy?(args[0])
        return [true, args[0]]
    if recv == @c_env_obj && RB_ENV_METHODS.include?(nm)
      return [true, @environment.dispatch(nm, args, kw, blk, env)]
    if recv.is_a?(Integer) || recv.is_a?(Float) || recv.is_a?(RbRational) || recv.is_a?(RbComplex)
      if recv.is_a?(RbComplex)
        cm = @complex_methods.dispatch(recv, nm, args, env)
        return cm if cm[0]
      return [true, rb_cmp(recv, args[0])] if nm == "<=>" && args.size == 1 && rb_step_number?(args[0])
      r_num = dispatch_numeric(recv, nm, args, kw, blk, env)
      return r_num if r_num[0]
      generic = @numeric_methods.dispatch(recv, nm, args, kw, env)
      return generic if generic[0]
    elsif recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_numeric)
      generic = @numeric_methods.dispatch(recv, nm, args, kw, env)
      return generic if generic[0]
    if recv.is_a?(RbString)
      r_str = dispatch_string(recv, nm, args, kw, blk, env)
      return r_str if r_str[0]
    if recv.is_a?(Array)
      r_arr = dispatch_array(recv, nm, args, kw, blk, env)
      return r_arr if r_arr[0]
    if recv.is_a?(RbHash)
      r_hsh = dispatch_hash(recv, nm, args, kw, blk, env)
      return r_hsh if r_hsh[0]
    r_misc = dispatch_misc(recv, nm, args, kw, blk, env)
    return r_misc if r_misc[0]
    dispatch_kernel_object(recv, nm, args, kw, blk, env)

  -> rb_to_int(v, env, optional = false)
    if v.is_a?(RbComplex)
      raise_exc("RangeError", "can't convert " + v.to_s + " into Integer") if v.imag != 0
      return rb_to_int(v.real, env)
    return v if v.is_a?(Integer)
    if v.is_a?(Float)
      raise_exc("FloatDomainError", "NaN") if v != v
      raise_exc("FloatDomainError", "Infinity") if v == @c_float.constants["INFINITY"]
      raise_exc("FloatDomainError", "-Infinity") if v == -@c_float.constants["INFINITY"]
      return rb_truncate_float(v)
    return v.to_i if v.is_a?(RbRational)
    if v != nil && v != true && v != false && !v.is_a?(RbString) && !v.is_a?(RbSym)
      if lookup_method_on(v, "to_int") != nil || rb_truthy?(call_method(v, "respond_to?", [RbSym.new("to_int"), true], RB_EMPTY_KW, nil, env))
        iv = call_method(v, "to_int", [], RB_EMPTY_KW, nil, env)
        return iv if iv.is_a?(Integer) || (optional && iv == nil)
        raise_exc("TypeError", "can't convert " + class_of(v).name + " to Integer (" + class_of(v).name + "#to_int gives " + class_of(iv).name + ")")
    return nil if optional
    raise_exc("TypeError", "no implicit conversion of " + class_of(v).name + " into Integer")

  -> rb_to_long(v, env)
    num = rb_to_int(v, env)
    raise_exc("RangeError", "bignum too big to convert into long") if num.bit_length > 63
    num

  -> rb_to_ary(v, env)
    a = try_array(v, env)
    return a if a != nil
    raise_exc("TypeError", "no implicit conversion of " + class_of(v).name + " into Array")

  # Comparable#== can reach Kernel#<=>, which in turn asks ==. Only
  # suppress reentry for the exact same pair in the current execution.
  -> comparable_equal?(left, right, env)
    return true if rb_identical?(left, right)
    pairs = @tasks.current.comparisons
    i = 0
    while i < pairs.size
      return false if rb_identical?(left, pairs[i]) && rb_identical?(right, pairs[i + 1])
      i += 2
    pairs.push(left)
    pairs.push(right)
    begin
      c = call_method(left, "<=>", [right], RB_EMPTY_KW, nil, env)
      return c != nil && comparison_sign(c, env) == 0
    ensure
      pairs.pop()
      pairs.pop()

  -> comparison_error(a, b)
    label = class_of(b).name
    if b == nil || b == true || b == false || b.is_a?(Integer) || b.is_a?(Float) || b.is_a?(RbSym)
      label = rb_inspect(b)
    raise_exc("ArgumentError", "comparison of " + class_of(a).name + " with " + label + " failed")

  -> comparable_order(a, b, env)
    result = call_method(a, "<=>", [b], RB_EMPTY_KW, nil, env)
    comparison_error(a, b) if result == nil
    comparison_sign(result, env)

  -> comparable_clamp(recv, args, env)
    raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    lo = args[0]
    hi = nil
    if args.size == 1
      raise_exc("TypeError", "expected Range") if !lo.is_a?(RbRange)
      hi = lo.hi
      raise_exc("ArgumentError", "cannot clamp with an exclusive range") if hi != nil && lo.excl
      lo = lo.lo
    else
      hi = args[1]
    if lo != nil && hi != nil && comparable_order(lo, hi, env) > 0
      raise_exc("ArgumentError", "min argument must be less than or equal to max argument")
    if lo != nil
      order = comparable_order(recv, lo, env)
      return lo if order < 0
      return recv if order == 0
    return hi if hi != nil && comparable_order(recv, hi, env) > 0
    recv

  -> comparison_sign(c, env)
    raise_exc("ArgumentError", "comparison failed") if c == nil
    return c if c.is_a?(Integer)
    return 1 if rb_truthy?(eval_binop(">", c, 0, env))
    return -1 if rb_truthy?(eval_binop("<", c, 0, env))
    0

  -> rb_cmp_any(a, b, env)
    c = rb_cmp(a, b)
    return c if c != nil
    if lookup_method_on(a, "<=>") != nil
      return call_method(a, "<=>", [b], RB_EMPTY_KW, nil, env)
    raise_exc("NoMethodError", "undefined method <=>") if class_of(a) == @c_basic_object
    return 0 if rb_eq?(a, b)
    nil

  -> rb_join_array(arr, sep, seen, env)
    oid = wvalue_bits(arr) ## int
    raise_exc("ArgumentError", "recursive array join") if seen.has_key?(oid)
    seen[oid] = true
    buf = StringBuffer()
    first = nil
    i = 0
    while i < arr.size
      x = arr[i]
      part = x.is_a?(RbString) ? x : nil
      if part == nil && !x.is_a?(Array) && lookup_method_on(x, "to_str") != nil
        part = call_method(x, "to_str", [], RB_EMPTY_KW, nil, env)
        raise_exc("TypeError", "to_str must return String") if part != nil && !part.is_a?(RbString)
      if part == nil
        nested = try_array(x, env)
        if nested != nil
          part = rb_join_array(nested, sep, seen, env)
        else
          part = call_method(x, "to_s", [], RB_EMPTY_KW, nil, env)
          part = RbString.new(rb_object_label(x)) if !part.is_a?(RbString)
      pieces = i == 0 || sep == nil ? [part] : [sep, part]
      pieces.each ->(s)
        if first == nil || first.data.size == 0
          first = s
        elsif s.encoding != first.encoding
          compatible = rb_encoding_compatible(first, s)
          raise_exc("Encoding::CompatibilityError", "incompatible character encodings: " + first.encoding.name + " and " + s.encoding.name) if compatible == nil
          first = s if compatible == s.encoding && !s.data.ascii?()
        elsif first.data.ascii?() && !s.data.ascii?()
          first = s
        buf << s.data
      i += 1
    seen.delete(oid)
    RbString.new(buf.to_s, first == nil ? RB_ENC_ASCII : first.encoding)

  -> enum_yield_value(values)
    values.size == 0 ? nil : (values.size == 1 ? values[0] : values)

  -> initialize_enum(en, args, blk)
    raise_exc("FrozenError", "can't modify frozen Enumerator") if en.frozen
    raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    raise_exc("ArgumentError", "tried to create Proc object without a block") if blk == nil
    en.gen_proc = blk
    en.size_arg = args.size == 0 ? nil : args[0]
    en.idx = 0
    en.cursor = nil
    en.feed_set = false
    en.feed_value = nil
    en.items = nil
    en

  -> make_range(first, last, exclude, env, klass = nil)
    if first != nil && last != nil
      cmp = rb_cmp(first, last)
      cmp = 0 if cmp == nil && rb_eq?(first, last)
      if first.is_a?(RbObject)
        if lookup_method_on(first, "<=>") != nil || first.klass == @c_time
          cmp = call_method(first, "<=>", [last], RB_EMPTY_KW, nil, env)
        elsif rb_eq?(first, last)
          cmp = 0
      raise_exc("ArgumentError", "bad value for range") if cmp == nil
    RbRange.new(first, last, exclude, klass)

  -> run_sequence(seq, blk)
    count = seq.length
    i = 0
    while i < count
      if @max_steps > 0
        @steps += 1
        raise_exc("RuntimeError", "step limit exceeded") if @steps > @max_steps
      call_proc(blk, [seq.at(i)])
      i += 1

  -> step_sequence(recv, args, kw, blk, env, selector = "step")
    range = recv.is_a?(RbRange)
    raise_exc("ArgumentError", "wrong number of arguments") if args.size > (range ? 1 : 2)
    if range
      first = recv.lo
      last = recv.hi
      stride = args.size == 0 ? 1 : args[0]
      raise_exc("ArgumentError", "nil can't be coerced into Integer") if first == nil && last == nil && args.size > 0
    else
      raise_exc("ArgumentError", "to is given twice") if args.size > 0 && kw.has_key?("to")
      raise_exc("ArgumentError", "step is given twice") if args.size > 1 && kw.has_key?("by")
      first = recv
      last = args.size > 0 ? args[0] : kw["to"]
      stride = args.size > 1 ? args[1] : kw["by"]
      stride = 1 if stride == nil
    numeric = first == nil ? rb_step_number?(last) : rb_step_number?(first)
    if numeric && rb_step_number?(stride) && rb_num_eq?(stride, 0)
      raise_exc("ArgumentError", "step can't be 0")
    if !numeric || !rb_step_number?(stride) || (last != nil && !rb_step_number?(last))
      if blk == nil
        return RbEnumerator.new(nil, recv, "step", range ? args : [last, stride])
      raise_exc("ArgumentError", "invalid step") if !range
      return step_objects(recv, stride, blk, env)
    desc = ""
    if blk == nil
      parts = []
      args.each ->(arg) parts.push(rb_inspect(arg))
      kw.each ->(key, val) parts.push(key + ": " + rb_inspect(val))
      base = range ? "(" + recv.inspect + ")" : rb_inspect(recv)
      desc = "(" + base + "." + selector + (parts.size == 0 ? "" : "(" + parts.join(", ") + ")") + ")"
    seq = RbProgression.new(first, last, stride, range && recv.excl, desc)
    if blk == nil
      en = RbEnumerator.new(nil, recv, "step", args)
      en.sequence = seq
      return en
    run_sequence(seq, blk)
    recv

  # Ruby 3.4+ uses + for non-numeric progressions, except for the
  # traditional integer stride through successive strings and symbols.
  -> step_objects(range, stride, blk, env)
    cur = range.lo
    raise_exc("TypeError", "can't iterate from NilClass") if cur == nil
    successor = (cur.is_a?(RbString) || cur.is_a?(RbSym)) && stride.is_a?(Integer)
    raise_exc("ArgumentError", "step can't be negative") if successor && stride <= 0
    direction = nil
    initial = true
    while true
      if range.hi != nil
        c = rb_cmp(cur, range.hi)
        c = call_method(cur, "<=>", [range.hi], RB_EMPTY_KW, nil, env) if c == nil
        break if c == nil || (c == 0 && range.excl)
        if direction == nil
          direction = c > 0 ? -1 : 1
          break if successor && direction < 0
        break if c * direction > 0
      if range.hi != nil && c == 0
        call_proc(blk, [cur])
        break
      if successor
        call_proc(blk, [cur])
        i = 0
        while i < stride
          cur = call_method(cur, "succ", [], RB_EMPTY_KW, nil, env)
          i += 1
      else
        if initial && direction != nil
          nxt = eval_binop("+", cur, stride, env)
          movement = rb_cmp(cur, nxt)
          movement = call_method(cur, "<=>", [nxt], RB_EMPTY_KW, nil, env) if movement == nil
          break if movement * direction > 0
        else
          nxt = nil
        call_proc(blk, [cur])
        cur = nxt == nil ? eval_binop("+", cur, stride, env) : nxt
      initial = false
    range

  -> enum_size(en, env)
    return en.composition.size(env) if en.composition != nil
    return en.sequence.length if en.sequence != nil
    if en.meth_name == "step"
      return nil if en.recv_obj.is_a?(RbRange)
      raise_exc("ArgumentError", "invalid step")
    v = en.size_arg
    if v != nil
      return v if v.is_a?(Integer) || v.is_a?(Float)
      return call_proc(v, []) if v.is_a?(RbProc)
      return call_method(v, "call", [], RB_EMPTY_KW, nil, env)
    return @lazy.size(en, env) if en.lazy_op != nil
    return nil if en.explicit || en.gen_proc != nil
    obj = en.recv_obj
    op = en.meth_name
    if obj.is_a?(Array) && (op == "permutation" || op == "combination" || op == "repeated_permutation" || op == "repeated_combination")
      return @arrays.tuple_count(obj.size, op, en.enum_args, env)
    return nil if op == "bsearch" || op == "bsearch_index"
    if op == "each_slice" || op == "each_cons" || op == "cycle"
      return @lazy.size(@lazy.stage(obj, op, en.enum_args, nil), env)
    if RB_ENUM_SIZED.include?(op) && lookup_method_on(obj, "size") != nil
      return call_method(obj, "size", [], RB_EMPTY_KW, nil, env)
    return nil if op == "find" || op == "rindex" || op == "index" || op == "find_index" || op == "detect" || op == "drop_while" || op == "take_while"
    return Env.size() if obj == @c_env_obj
    return obj.size if obj.is_a?(RbHash) || obj.is_a?(Array)
    if obj.is_a?(Integer)
      return obj < 0 ? 0 : obj if en.meth_name == "times"
      if en.meth_name == "upto" || en.meth_name == "downto"
        other = en.enum_args[0]
        raise_exc("ArgumentError", "comparison of Integer with " + class_of(other).name + " failed") if !rb_step_number?(other)
        other = rb_to_f(other) if other.is_a?(RbRational)
        n = en.meth_name == "upto" ? other - obj + 1 : obj - other + 1
        return 0 if n < 0
        return n.is_a?(Float) && n != @c_float.constants["INFINITY"] ? n.floor : n
    return call_method(obj, "size", [], RB_EMPTY_KW, nil, env) if obj.is_a?(RbRange) || obj.is_a?(RbEnumerator)
    return en.items.size if obj == nil && en.items != nil
    nil

  -> enum_each(en, args, kw, blk, env)
    supplied = en.enum_args == nil ? args : en.enum_args + args
    if en.enum_kw != nil
      combined = en.enum_kw.dup()
      kw.each ->(key, val) combined[key] = val
      kw = combined
    if blk == nil
      return RbEnumerator.new(nil, en, "each", args) if !en.external?
      return en if args.size == 0
      copy = RbEnumerator.new(en.items, en.recv_obj, en.meth_name, supplied, en.gen_proc)
      copy.enum_kw = kw
      copy.lazy_op = en.lazy_op
      copy.lazy_args = en.lazy_args
      copy.lazy_fn = en.lazy_fn
      copy.explicit = true
      return copy
    return en.composition.each(en, supplied, kw, blk, env) if en.composition != nil
    return @lazy.each(en, supplied, kw, blk, env) if en.lazy_op != nil
    if en.sequence != nil
      run_sequence(en.sequence, blk)
      return en
    if en.gen_proc != nil
      y = RbObject.new(@c_yielder)
      y.ivars["__block__"] = blk
      return call_proc(en.gen_proc, [y] + supplied, kw)
    if en.recv_obj != nil
      return call_method(en.recv_obj, en.meth_name, supplied, kw, blk, env)
    raise_exc("ArgumentError", "uninitialized enumerator") if en.items == nil
    call_method(en.items, "each", supplied, kw, blk, env)

  -> enum_inspect(en, env)
    return en.sequence.description if en.sequence != nil
    prefix = "#<" + class_of(en).name + ": "
    oid = wvalue_bits(en) ## int
    return prefix + "...>" if @inspecting.has_key?(oid)
    @inspecting[oid] = true
    text = "uninitialized"
    begin
      if en.composition != nil
        inputs = en.composition.sources
        text = described_items(inputs, env) if inputs != nil
      elsif en.recv_obj != nil
        text = hash_inspect_item(en.recv_obj, env) + ":" + en.meth_name
        if en.enum_args != nil && en.enum_args.size > 0
          parts = en.enum_args.map ->(arg) hash_inspect_item(arg, env)
          text += "(" + parts.join(", ") + ")"
      elsif en.gen_proc != nil
        text = rb_object_label(en.gen_proc) + ":each"
      prefix + text + ">"
    ensure
      @inspecting.delete(oid)

  -> described_items(values, env)
    oid = wvalue_bits(values) ## int
    return '[...]' if @inspecting.has_key?(oid)
    @inspecting[oid] = true
    begin
      parts = values.map ->(x) x.is_a?(Array) ? described_items(x, env) : hash_inspect_item(x, env)
      '[' + parts.join(", ") + ']'
    ensure
      @inspecting.delete(oid)

  -> enum_collect(en, args, kw, env)
    values = []
    visit = ->(pargs, pkw)
      values.push(enum_yield_value(pargs))
      nil
    enum_each(en, args, kw, RbProc.new([], nil, env, en, false, visit, 0), env)
    values

  -> enum_pair(en, nm, args, blk, env)
    index = nm == "with_index" || nm == "each_with_index"
    raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1 || (!index && args.size == 0) || (nm == "each_with_index" && args.size > 0)
    extra = args.size == 0 ? nil : args[0]
    off = index && extra != nil ? rb_to_int(extra, env) : 0
    return RbEnumerator.new(nil, en, nm, index && args.size > 0 ? [off] : args) if blk == nil
    visit = ->(pargs, pkw)
      pair = [enum_yield_value(pargs), index ? off : extra]
      off += 1
      call_proc(blk, pair)
    ret = enum_each(en, [], RB_EMPTY_KW, RbProc.new([], nil, env, en, false, visit, 0), env)
    index ? ret : extra

  -> dispatch_numeric(recv, nm, args, kw, blk, env)
    if rb_step_number?(recv) && (nm == "round" || nm == "ceil" || nm == "floor" || nm == "truncate")
      return [true, @rounding.apply(recv, nm, args, kw, env)]
    if nm == "integer?"
      return [true, recv.is_a?(Integer)]
    if (nm == "div" || nm == "divmod" || nm == "ceildiv" || nm == "fdiv" || nm == "remainder") && rb_step_number?(recv)
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      y = args[0]
      if nm == "fdiv" && y.is_a?(RbComplex)
        return [true, rb_num_div(rb_to_f(recv), y)]
      if nm == "fdiv" && y.is_a?(RbObject) && y.klass.subclass_of?(@c_numeric) && lookup_method_on(y, "coerce") == nil
        return [true, rb_to_f(recv) / convert_number("Float", y, env)]
      if !rb_step_number?(y)
        if lookup_method_on(y, "coerce") == nil
          raise_exc("TypeError", class_of(y).name + " can't be coerced into " + class_of(recv).name)
        pair = call_method(y, "coerce", [recv], RB_EMPTY_KW, nil, env)
        raise_exc("TypeError", 'coerce must return [x, y]') if !pair.is_a?(Array) || pair.size != 2
        return [true, call_method(pair[0], nm, [pair[1]], RB_EMPTY_KW, nil, env)]
      if nm == "fdiv"
        return [true, rb_ratio_to_float(recv, y)] if recv.is_a?(Integer) && y.is_a?(Integer)
        return [true, rb_to_f(recv) / rb_to_f(y)]
      if nm == "ceildiv"
        return [true, -rb_div_parts(-recv, y)[0]]
      if nm == "div" && (recv.is_a?(Float) || y.is_a?(Float))
        raise_exc("ZeroDivisionError", "divided by 0") if rb_num_eq?(y, 0)
        parts = rb_float_ratio(rb_to_f(recv) / rb_to_f(y))
        return [true, rb_int_div(parts[0], parts[1])]
      dm = rb_div_parts(recv, y)
      return [true, dm] if nm == "divmod"
      return [true, dm[0]] if nm == "div"
      rem = dm[1]
      if !rb_num_eq?(rem, 0) && (rb_cmp(recv, 0) < 0) != (rb_cmp(y, 0) < 0)
        rem = rb_num_sub(rem, y)
      return [true, rem]
    if nm == "quo" && recv.is_a?(Float)
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, eval_binop("/", recv, args[0], env)]
    if nm == "quo" && rb_step_number?(recv)
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, eval_binop("/", recv.is_a?(Integer) ? RbRational.new(recv) : recv, args[0], env)]
    return [true, step_sequence(recv, args, kw, blk, env)] if nm == "step" && rb_step_number?(recv)
    if nm == "<=>" || nm == "<" || nm == "<=" || nm == ">" || nm == ">="
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      other = args[0]
      if rb_step_number?(recv) && rb_step_number?(other)
        return [true, eval_binop(nm, recv, other, env, true)]
      if nm == "<=>" && recv.is_a?(Float) && recv.abs == @c_float.constants["INFINITY"] && lookup_method_on(other, "infinite?") != nil
        inf = call_method(other, "infinite?", [], RB_EMPTY_KW, nil, env)
        sign = recv > ~0.0 ? 1 : -1
        return [true, inf == sign ? 0 : sign]
      if lookup_method_on(other, "coerce") != nil || (other.is_a?(RbObject) && rb_truthy?(call_method(other, "respond_to?", [RbSym.new("coerce"), true], RB_EMPTY_KW, nil, env)))
        operands = call_method(other, "coerce", [recv], RB_EMPTY_KW, nil, env)
        if operands != nil
          raise_exc("TypeError", 'coerce must return [x, y]') if !operands.is_a?(Array) || operands.size != 2
          return [true, eval_binop(nm, operands[0], operands[1], env)]
      return [true, nil] if nm == "<=>"
      raise_exc("ArgumentError", "comparison of " + class_of(recv).name + " with " + class_of(other).name + " failed")
    if nm == "modulo"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, eval_binop("%", recv, args[0], env)]
    if recv.is_a?(Integer) && (nm == "<<" || nm == ">>")
      return [true, integer_shift(recv, args[0], nm == "<<", env)]
    if nm == "+" || nm == "-" || nm == "*" || nm == "/" || nm == "%" || nm == "**" ||
       (recv.is_a?(Integer) && (nm == "&" || nm == "|" || nm == "^"))
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      arg = args[0]
      if arg.is_a?(Integer) || arg.is_a?(Float) || arg.is_a?(RbRational) || arg.is_a?(RbComplex)
        return [true, eval_binop(nm, recv, arg, env, true)]
      if lookup_method_on(arg, "coerce") != nil
        pair = call_method(arg, "coerce", [recv], RB_EMPTY_KW, nil, env)
        raise_exc("TypeError", "coerce must return an Array of two elements") if !pair.is_a?(Array) || pair.size != 2
        return [true, call_method(pair[0], nm, [pair[1]], RB_EMPTY_KW, nil, env)]
      raise_exc("TypeError", class_of(arg).name + " can't be coerced into " + class_of(recv).name)
    # --- Integer ---
    if recv.is_a?(Integer)
      case nm
      when "succ", "next" then return [true, recv + 1]
      when "pred" then return [true, recv - 1]
      when "bit_length" then return [true, recv.bit_length]
      when '[]' then return [true, integer_bits(recv, args, env)]
      when "allbits?", "anybits?", "nobits?"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        mask = rb_to_int(args[0], env)
        bits = recv & mask
        return [true, bits == mask] if nm == "allbits?"
        return [true, nm == "anybits?" ? bits != 0 : bits == 0]
      when "size"
        nbytes = ((recv < 0 ? -recv : recv).bit_length + 7) / 8
        return [true, nbytes < 8 ? 8 : nbytes]
      when "abs", "magnitude" then return [true, recv < 0 ? -recv : recv]
      when "ord", "+@", "numerator" then return [true, recv]
      when "-@" then return [true, -recv]
      when "denominator" then return [true, 1]
      when "even?" then return [true, (recv & 1) == 0]
      when "odd?" then return [true, (recv & 1) == 1]
      when "zero?" then return [true, recv == 0]
      when "positive?" then return [true, recv > 0]
      when "negative?" then return [true, recv < 0]
      when "to_i", "to_int" then return [true, recv]
      when "to_f" then return [true, recv.to_f]
      when "to_r", "rationalize"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > (nm == "to_r" ? 0 : 1)
        return [true, RbRational.new(recv, 1)]
      when "to_c" then return [true, RbComplex.new(recv, 0)]
      when "to_s", "inspect"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > (nm == "inspect" ? 0 : 1)
        radix = args.size == 0 ? 10 : rb_to_int(args[0], env)
        raise_exc("ArgumentError", "invalid radix " + radix.to_s) if radix < 2 || radix > 36
        return [true, RbString.new(recv.to_s(radix), RB_ENC_ASCII)]
      when "chr"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        enc = recv < 128 ? RB_ENC_ASCII : (recv < 256 ? RB_ENC_BINARY : @encodings.internal)
        enc = @encodings.find(args[0], env) if args.size == 1
        data = rb_character_bytes(recv, enc)
        if data == nil
          label = recv < -(1 << 62) || recv >= (1 << 62) ? "bignum" : recv.to_s
          raise_exc("RangeError", label + " out of char range")
        return [true, RbString.new(data, enc)]
      when "gcd", "lcm", "gcdlcm"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        b_i = args[0]
        raise_exc("TypeError", "not an integer") if !b_i.is_a?(Integer)
        g = rb_gcd(recv, b_i)
        return [true, g] if nm == "gcd"
        product = g == 0 ? 0 : (recv / g) * b_i
        multiple = product < 0 ? -product : product
        return [true, nm == "lcm" ? multiple : [g, multiple]]
      when "pow"
        if args.size == 2
          if !args[0].is_a?(Integer) || !args[1].is_a?(Integer)
            raise_exc("TypeError", "2nd argument not allowed unless all arguments are integers")
          exp_i = args[0]
          md = args[1]
          raise_exc("ZeroDivisionError", "divided by 0") if md == 0
          raise_exc("RangeError", "Integer#pow() 1st argument cannot be negative when 2nd argument is present") if exp_i < 0
          res = 1; b = rb_int_mod(recv, md); e = exp_i
          while e > 0
            res = rb_int_mod(res * b, md) if (e & 1) == 1
            b = rb_int_mod(b * b, md)
            e = e >> 1
          return [true, rb_int_mod(res, md)]
        return dispatch_numeric(recv, "**", args, kw, blk, env)
      when "digits"
        raise_exc("Math::DomainError", "out of domain") if recv < 0
        base = args.size > 0 ? rb_to_int(args[0], env) : 10
        raise_exc("ArgumentError", "invalid radix " + base.to_s) if base < 2
        return [true, [0]] if recv == 0
        out = []; v = recv
        while v > 0
          out.push(v % base); v = v / base
        return [true, out]
      when "times"
        return [true, RbEnumerator.new(nil, recv, nm, args)] if blk == nil
        return run_times(recv, blk, nil) if @wire == nil
        outer = @wire_batch
        @wire_batch = RbWireBatch.new(recv)
        begin
          return run_times(recv, blk, @wire_batch)
        ensure
          @wire_batch = outer
      when "upto"
        return [true, RbEnumerator.new(nil, recv, nm, args)] if blk == nil
        hi = args[0]
        i = recv
        while rb_truthy?(eval_binop("<=", i, hi, env))
          if @max_steps > 0
            @steps += 1
            raise_exc("RuntimeError", "step limit exceeded") if @steps > @max_steps
          begin
            call_proc(blk, [i])
          rescue sig
            return [true, sig.val] if sig.is_a?(RbSignal) && sig.kind == :break
            raise sig
          i += 1
        return [true, recv]
      when "downto"
        return [true, RbEnumerator.new(nil, recv, nm, args)] if blk == nil
        lo = args[0]
        i = recv
        while rb_truthy?(eval_binop(">=", i, lo, env))
          if @max_steps > 0
            @steps += 1
            raise_exc("RuntimeError", "step limit exceeded") if @steps > @max_steps
          begin
            call_proc(blk, [i])
          rescue sig
            return [true, sig.val] if sig.is_a?(RbSignal) && sig.kind == :break
            raise sig
          i -= 1
        return [true, recv]
      when "between?" then return [true, rb_cmp(recv, args[0]) >= 0 && rb_cmp(recv, args[1]) <= 0]
      when "clamp"
        v = recv
        v = args[0] if args[0] != nil && rb_cmp(v, args[0]) < 0
        v = args[1] if args[1] != nil && rb_cmp(v, args[1]) > 0
        return [true, v]
      when "coerce"
        o = args[0]
        return [true, [o, recv]] if o.is_a?(Integer)
        return [true, [convert_number("Float", o, env), recv.to_f]]

    # --- Float ---
    if recv.is_a?(Float)
      case nm
      when "next_float", "prev_float"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, rb_adjacent_float(recv, nm == "next_float" ? 1 : -1)]
      when "to_r" then return [true, RbRational.new(recv, 1)]
      when "abs", "magnitude"
        return [true, raw_bits_to_f64(raw_f64_to_bits(recv) & 0x7fffffffffffffff)]
      when "+@" then return [true, recv]
      when "-@" then return [true, rb_negate(recv)]
      when "positive?" then return [true, recv > ~0.0]
      when "negative?" then return [true, recv < ~0.0]
      when "angle", "arg", "phase"
        return [true, recv] if recv != recv
        return [true, (raw_f64_to_bits(recv) >> 63) == 0 ? 0 : @c_math.constants["PI"]]
      when "numerator", "denominator"
        if recv != recv || recv.abs == @c_float.constants["INFINITY"]
          return [true, nm == "numerator" ? recv : 1]
        ratio = RbRational.new(recv)
        return [true, nm == "numerator" ? ratio.num : ratio.den]
      when "to_s", "inspect"
        return [true, RbString.new(rb_float_text(recv), RB_ENC_ASCII)]
      when "coerce"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, [convert_number("Float", args[0], env), recv]]
      when "rationalize"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        return [true, rb_float_rationalize(recv, args)]
      when "to_i", "to_int" then return [true, rb_truncate_float(recv)]
      when "to_f" then return [true, recv]
      when "nan?" then return [true, recv != recv]
      when "infinite?"
        return [true, nil] if recv.abs != @c_float.constants["INFINITY"]
        return [true, recv < ~0.0 ? -1 : 1]
      when "finite?" then return [true, recv == recv && recv.abs != @c_float.constants["INFINITY"]]
      when "zero?" then return [true, recv == ~0.0]

    # --- Rational & Complex ---
    if recv.is_a?(RbRational)
      case nm
      when "coerce"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        value = args[0]
        if value.is_a?(RbComplex)
          if !value.imag.is_a?(Float) && rb_eq?(value.imag, 0)
            return [true, [call_method(value.real, "to_r", [], RB_EMPTY_KW, nil, env), recv]]
          return [true, [value, RbComplex.new(recv)]]
        return [true, [value, recv]] if value.is_a?(RbRational)
        return [true, [RbRational.new(value), recv]] if value.is_a?(Integer)
        return [true, [value, recv.to_f]] if value.is_a?(Float)
        raise_exc("TypeError", class_of(value).name + " can't be coerced into Rational")
      when "zero?" then return [true, recv.num == 0]
      when "positive?" then return [true, recv.num > 0]
      when "negative?" then return [true, recv.num < 0]
      when "-@" then return [true, RbRational.new(-recv.num, recv.den)]
      when "+@" then return [true, recv]
      when "numerator" then return [true, recv.num]
      when "denominator" then return [true, recv.den]
      when "to_f" then return [true, recv.to_f()]
      when "to_i" then return [true, recv.to_i()]
      when "rationalize"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        return [true, recv] if args.size == 0
        return [true, rb_rationalize_interval([recv.num.abs, recv.den], RbRational.new(args[0]), recv.num < 0)]
      when "to_r" then return [true, recv]
      when "abs", "magnitude" then return [true, RbRational.new(recv.num < 0 ? -recv.num : recv.num, recv.den)]
    [false, nil]

  # Carry across ASCII digits and letters while preserving punctuation.
  -> rb_string_succ(str)
    s = str.data
    return "" if s.size == 0
    chars = []
    scalars = []
    pos = 0
    while pos < s.size
      width = rb_char_width(s, pos, str.encoding)
      chars.push(s.slice(pos, width))
      code = str.encoding == RB_ENC_BINARY ? s.byte_at(pos) : rb_read_scalar(s, pos, str.encoding)[0]
      scalars.push(code)
      pos += width
    i = chars.size - 1
    carry = nil
    at = i
    carried_digit = false
    while i >= 0
      cp = scalars[i]
      if cp == nil
        i -= 1
        next
      base = 0
      base = 48 if cp >= 48 && cp <= 57
      base = 65 if cp >= 65 && cp <= 90
      base = 97 if cp >= 97 && cp <= 122
      if base > 0
        break if carry != nil && at > i + 1 && carried_digit != (base == 48)
        if cp != (base == 48 ? 57 : base + 25)
          chars[i] = Codepoint.new(cp + 1).to_s
          return chars.join("")
        chars[i] = Codepoint.new(base).to_s
        carry = base == 48 ? "1" : chars[i]
        carried_digit = base == 48
        at = i
      elsif cp >= 128 && str.encoding != RB_ENC_BINARY && Codepoint.new(cp).alnum?()
        digit = Codepoint.new(cp).digit?()
        offset = 1
        while offset <= 2 && cp + offset <= 0x10ffff
          candidate = Codepoint.new(cp + offset)
          if (digit ? candidate.digit?() : candidate.letter?()) && candidate.to_s.size == chars[i].size
            chars[i] = candidate.to_s
            return chars.join("")
          offset += 1
        first = cp
        while first > 128
          prev = Codepoint.new(first - 1)
          break if !(digit ? prev.digit?() : prev.letter?()) || prev.to_s.size != chars[i].size
          first -= 1
        if first < cp
          chars[i] = Codepoint.new(first).to_s
          carry = Codepoint.new(first + (digit ? 1 : 0)).to_s
          at = i
      i -= 1
    if carry != nil
      chars[at] = carry + chars[at]
    else
      # Without alphanumerics, carry through each character's encoded
      # range. Binary strings roll over at 255 rather than Unicode limits.
      last = chars.size - 1
      while last >= 0
        scalar = scalars[last]
        if scalar != nil
          following = rb_encoded_scalar(scalar + 1, str.encoding)
          if following != nil && following.size == chars[last].size
            chars[last] = following
            return chars.join("")
          start = 0
          if str.encoding == RB_ENC_UTF8
            width = chars[last].size
            start = width == 4 ? 65536 : (width == 3 ? 2048 : (width == 2 ? 128 : 0))
          chars[last] = rb_encoded_scalar(start, str.encoding)
        last -= 1
      chars.unshift(rb_encoded_scalar(1, str.encoding))
    chars.join("")

  -> kernel_convert(name, value, env)
    if name == "Hash"
      return RbHash.new(self) if value == nil || (value.is_a?(Array) && value.size == 0)
      return require_hash(value, env)
    if name == "Array"
      return [] if value == nil
      array = try_array(value, env)
      return array if array != nil
      if lookup_method_on(value, "to_a") != nil || has_builtin_method?(value, "to_a")
        array = call_method(value, "to_a", [], RB_EMPTY_KW, nil, env)
        return array if array.is_a?(Array)
        raise_exc("TypeError", "to_a must return Array") if array != nil
      return [value]
    return value if value.is_a?(RbString)
    if lookup_method_on(value, "to_str") != nil
      text = call_method(value, "to_str", [], RB_EMPTY_KW, nil, env)
      return text if text.is_a?(RbString)
      raise_exc("TypeError", "to_str must return String") if text != nil
    if lookup_method_on(value, "respond_to?") == nil || rb_truthy?(call_method(value, "respond_to?", [RbSym.new("to_s"), true], RB_EMPTY_KW, nil, env))
      begin
        text = call_method(value, "to_s", [], RB_EMPTY_KW, nil, env)
        return text if text.is_a?(RbString)
      rescue error
        raise error if !error.is_a?(RbSignal) || error.kind != :raise || error.exc.exc_class != "NoMethodError"
    raise_exc("TypeError", "can't convert " + class_of(value).name + " into String")

  -> require_string(value, env)
    return value if value.is_a?(RbString)
    if lookup_method_on(value, "to_str") != nil || (value.is_a?(RbObject) && rb_truthy?(call_method(value, "respond_to?", [RbSym.new("to_str"), true], RB_EMPTY_KW, nil, env)))
      x = call_method(value, "to_str", [], RB_EMPTY_KW, nil, env)
      return x if x.is_a?(RbString)
      raise_exc("TypeError", "can't convert " + class_of(value).name + " to String (" + class_of(value).name + "#to_str gives " + class_of(x).name + ")")
    label = value == nil || value == true || value == false ? rb_inspect(value) : class_of(value).name
    raise_exc("TypeError", "no implicit conversion of " + label + " into String")

  -> join_strings(a, b)
    enc = rb_encoding_compatible(a, b)
    if enc == nil
      raise_exc("Encoding::CompatibilityError", "incompatible character encodings: " + a.encoding.name + " and " + b.encoding.name)
    RbString.new(a.data + b.data, enc)

  # Append a string or codepoint to a checked, mutable receiver. Multiple
  # argument calls below stage their writes until every argument succeeds.
  -> append_string(receiver, item, raw, env)
    recv = receiver ## RbString
    enc = recv.encoding
    if item.is_a?(Integer)
      enc = RB_ENC_BINARY if !raw && enc == RB_ENC_ASCII && item >= 128 && item <= 255
      bytes = raw ? rb_byte_string(item & 255) : rb_character_bytes(item, enc)
      raise_exc("RangeError", item.to_s + " out of char range") if bytes == nil
    else
      if raw && !item.is_a?(RbString)
        raise_exc("TypeError", "wrong argument type " + class_of(item).name + " (expected String or Integer)")
      other = require_string(item, env) ## RbString
      enc = recv.encoding
      if !raw && enc != other.encoding
        enc = rb_encoding_compatible(recv, other)
        if enc == nil
          raise_exc("Encoding::CompatibilityError", "incompatible character encodings: " + recv.encoding.name + " and " + other.encoding.name)
      bytes = other.data
    recv.encoding = enc
    recv.append_bytes(bytes)

  -> concat_strings(recv, nm, args, env)
    recv.check_mut!
    raise_exc("ArgumentError", "wrong number of arguments") if nm == "<<" && args.size != 1
    return recv if args.size == 0
    if nm != "prepend"
      return append_string(recv, args[0], nm == "append_as_bytes", env) if args.size == 1
      result = RbString.new(recv.data, recv.encoding)
      args.each ->(item) append_string(result, item, nm == "append_as_bytes", env)
      recv.data = result.data
      recv.encoding = result.encoding
      return recv
    # Prepend in reverse argument order, preserving any references to self.
    result = recv
    i = args.size - 1
    while i >= 0
      result = join_strings(require_string(args[i], env), result)
      i -= 1
    recv.data = result.data
    recv.encoding = result.encoding
    recv

  # Resolve every selector to a half-open byte span. Byteslice and bytesplice take
  # byte indices. The regexp engine supplies codepoint offsets.
  -> string_span(recv, args, arity, bytes, writing, env)
    key = args[0]
    if !bytes && key.is_a?(RbRegexp)
      md = key.match_str(recv.data, 0, recv.encoding, @regexps.timeout)
      env.match_cell[0] = md
      if md == nil
        raise_exc("IndexError", "regexp not matched") if writing
        return nil
      group = arity == 1 ? 0 : args[1]
      if group.is_a?(RbString) || group.is_a?(RbSym)
        name = rb_to_s(group)
        group = key.capture_index(name, md.md)
        raise_exc("IndexError", "undefined group name reference: " + name) if group == nil
      else
        group = rb_to_long(group, env)
        group = md.md.size if group <= -md.md.size
      start = md.begin_pos(group)
      if start == nil
        raise_exc("IndexError", "regexp group not matched") if writing
        return nil
      return [md.byte_pos(start), md.byte_pos(md.end_pos(group))]
    if !bytes && arity == 1 && key.is_a?(RbString)
      start = recv.data.index(key.data)
      if start == nil
        raise_exc("IndexError", "string not matched") if writing
        return nil
      return [start, start + key.data.size]
    size = bytes ? recv.data.size : recv.char_length()
    if arity == 1 && key.is_a?(RbRange)
      lo = key.lo == nil ? 0 : rb_to_long(key.lo, env)
      lo += size if lo < 0
      if lo < 0 || lo > size
        raise_exc("RangeError", key.inspect() + " out of range") if writing
        return nil
      hi = size
      if key.hi != nil
        hi = rb_to_long(key.hi, env)
        hi += size if hi < 0
        hi += 1 if !key.excl
        hi = lo if hi < lo
    else
      idx = rb_to_long(key, env)
      length = arity == 1 ? 1 : rb_to_long(args[1], env)
      lo = idx < 0 ? size + idx : idx
      if lo < 0 || lo > size || length < 0
        raise_exc("IndexError", "negative length " + length.to_s) if writing && length < 0
        raise_exc("IndexError", "index " + idx.to_s + " out of string") if writing
        return nil
      return nil if !writing && arity == 1 && lo == size
      hi = lo + length
    hi = size if hi > size
    return [lo, hi] if bytes
    start = recv.byte_offset(lo)
    return [start, recv.byte_offset(hi - lo, start)]

  -> string_slice(recv, nm, args, env)
    writing = nm == '[]='
    arity = writing ? args.size - 1 : args.size
    raise_exc("ArgumentError", "wrong number of arguments") if arity < 1 || arity > 2
    recv.check_mut! if writing || nm == "slice!"
    span = string_span(recv, args, arity, nm == "byteslice", writing, env)
    return nil if span == nil
    start = span[0]
    stop = span[1]
    s = recv.data
    if writing
      rep = require_string(args[arity], env)
      enc = rb_encoding_compatible(recv, rep)
      raise_exc("Encoding::CompatibilityError", "incompatible character encodings") if enc == nil
      recv.check_mut!
      recv.data = s.slice(0, start) + rep.data + s.slice(stop, s.size - stop)
      recv.encoding = enc
      return args[arity]
    part = RbString.new(s.slice(start, stop - start), recv.encoding)
    if nm == "slice!"
      recv.check_mut!
      recv.data = s.slice(0, start) + s.slice(stop, s.size - stop)
    part

  -> dispatch_string(recv, nm, args, kw, blk, env)
    # --- Mutable Ruby String ---
    if recv.is_a?(RbString)
      return [true, recv.byte_size()] if nm == "bytesize"
      return [true, recv.byte_size() == 0] if nm == "empty?"
      s = recv.data
      case nm
      when "to_s", "to_str"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, recv.klass == nil ? recv : RbString.new(s, recv.encoding)]
      when "length", "size" then return [true, recv.char_length()]
      when "undump"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, @text.undump(recv)]
      when "crypt"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, @text.crypt(recv, require_string(args[0], env))]
      when "dump"
        dump = rb_inspect_string(s, recv.encoding, true)
        if !recv.encoding.ascii_compatible?()
          return [true, RbString.new(dump + '.force_encoding("' + recv.encoding.name + '")', RB_ENC_BINARY)]
        return [true, RbString.new(dump, recv.encoding)]
      when "*"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, @text.repeat(recv, args[0], env)]
      when "%"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, string_format(recv, args[0], env)]
      when "unpack", "unpack1"
        return [true, RbPack.new(self, env, nm, args, kw).unpack(recv, blk)]
      when "ljust", "rjust", "center"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
        width = rb_to_int(args[0], env)
        pad = args.size == 1 ? RbString.new(" ") : args[1]
        if !pad.is_a?(RbString) && lookup_method_on(pad, "to_str") != nil
          pad = call_method(pad, "to_str", [], RB_EMPTY_KW, nil, env)
        raise_exc("TypeError", "no implicit conversion into String") if !pad.is_a?(RbString)
        raise_exc("ArgumentError", "zero width padding") if pad.data.size == 0
        extra = width - recv.char_length()
        return [true, recv.dup()] if extra <= 0
        left = nm == "rjust" ? extra : (nm == "center" ? extra / 2 : 0)
        @text.compatible(recv, pad)
        out = StringBuffer()
        @text.pad(out, pad, left)
        out << s
        @text.pad(out, pad, extra - left)
        return [true, RbString.new(out.to_s, rb_encoding_compatible(recv, pad))]
      when "encoding" then return [true, recv.encoding]
      when "succ", "next" then return [true, RbString.new(rb_string_succ(recv), recv.encoding)]
      when "succ!", "next!"
        recv.check_mut!
        recv.data = rb_string_succ(recv)
        return [true, recv]
      when "index", "rindex", "byteindex", "byterindex"
        return [true, @text.search(recv, nm, args, env)]
      when "insert", "bytesplice"
        return [true, @text.splice(recv, nm, args, env)]
      when "force_encoding"
        recv.check_mut!
        enc = @encodings.find(args[0], env)
        recv.encoding = enc == nil ? RB_ENC_BINARY : enc
        return [true, recv]
      when "scrub", "scrub!"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        cleaned = rb_scrub(self, s, recv.encoding, args.size == 0 ? nil : args[0], blk, env)
        if nm == "scrub!"
          return [true, recv] if cleaned == s
          recv.check_mut!
          recv.data = cleaned
          return [true, recv]
        return [true, RbString.new(cleaned, recv.encoding)]
      when "encode", "encode!"
        recv.check_mut! if nm == "encode!"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
        enc = args.size > 0 ? rb_encoding_for_conversion(self, args[0], env) : @encodings.internal
        enc = recv.encoding if enc == nil
        src = args.size > 1 ? rb_encoding_for_conversion(self, args[1], env) : recv.encoding
        data = rb_transcode(self, s, src, enc, kw, env)
        if nm == "encode!"
          recv.data = data
          recv.encoding = enc
          return [true, recv]
        return [true, RbString.new(data, enc)]
      when "valid_encoding?" then return [true, rb_valid_bytes?(s, recv.encoding)]
      when "ascii_only?"
        return [true, false] if !recv.encoding.ascii_compatible?()
        i = 0
        while i < s.size
          return [true, false] if s.byte_at(i) >= 128
          i += 1
        return [true, true]
      when "frozen?" then return [true, recv.frozen]
      when "freeze"
        site = env == nil ? nil : env.call_site
        if site != nil && site.kind == :call && site.b == "freeze" && site.a != nil && site.a.kind == :string
          return [true, intern_string(recv)]
        return [true, recv.freeze()]
      when "dup", "clone"
        copy = recv.dup()
        if nm == "clone"
          sc = @singleton_map[wvalue_bits(recv) ## int]
          sc.copy_into(singleton_class_of(copy)) if sc != nil
          copy.chilled = recv.chilled
          copy.warning_source = recv.warning_source
        hook = nm == "dup" ? "initialize_dup" : "initialize_clone"
        hook = "initialize_copy" if lookup_method_on(copy, hook) == nil
        call_method(copy, hook, [recv], kw, nil, env) if lookup_method_on(copy, hook) != nil
        copy.freeze() if nm == "clone" && (kw["freeze"] == nil ? recv.frozen : kw["freeze"] == true)
        return [true, copy]
      when "+@" then return [true, recv.unary_plus()]
      when "-@", "dedup" then return [true, intern_string(recv)]
      when "<=>"
        other = args[0]
        return [true, rb_cmp(recv, other)] if other.is_a?(RbString)
        if lookup_method_on(other, "to_str") != nil
          return [true, rb_cmp(recv, require_string(other, env))]
        return [true, nil] if lookup_method_on(other, "<=>") == nil
        identity = wvalue_bits(other) ## int
        return [true, nil] if @string_comparisons.has_key?(identity)
        @string_comparisons[identity] = true
        begin
          cmp = call_method(other, "<=>", [recv], RB_EMPTY_KW, nil, env)
          return [true, cmp == nil ? nil : call_method(cmp, "-@", [], RB_EMPTY_KW, nil, env)]
        ensure
          @string_comparisons.delete(identity)
      when "b" then return [true, RbString.new(s, RB_ENC_BINARY, false)]
      when "upcase", "upcase!", "downcase", "downcase!", "capitalize", "capitalize!", "swapcase", "swapcase!"
        return [true, @text.change(recv, nm, args)]
      when "casecmp", "casecmp?"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, @text.cmp(recv, args[0], nm == "casecmp?", env)]
      when "==", "==="
        return [true, eval_binop("==", recv, args[0], env)]
      when "strip", "strip!", "lstrip", "lstrip!", "rstrip", "rstrip!", "chomp", "chomp!", "chop", "chop!"
        return [true, @text.trim(recv, nm, args, env)]
      when "reverse", "reverse!"
        recv.check_mut!() if nm == "reverse!"
        ch = []
        i = 0
        while i < s.size
          width = rb_char_width(s, i, recv.encoding)
          ch.push(s.slice(i, width))
          i += width
        rev_sb = StringBuffer()
        i = ch.size - 1
        while i >= 0
          rev_sb << ch[i]
          i -= 1
        if nm == "reverse!"
          recv.data = rev_sb.to_s
          return [true, recv]
        return [true, RbString.new(rev_sb.to_s, recv.encoding)]
      when "chars", "each_char", "bytes", "each_byte", "codepoints", "each_codepoint"
        if nm.starts_with?("each_") && blk == nil
          en = RbEnumerator.new(nil, recv, nm, args)
          en.size_arg = nm == "each_byte" ? s.size : recv.char_length()
          return [true, en]
        out = []
        bytes = nm == "bytes" || nm == "each_byte"
        codes = nm == "codepoints" || nm == "each_codepoint"
        i = 0
        while i < s.size
          width = 1
          if !bytes && recv.encoding != RB_ENC_BINARY
            if recv.encoding == RB_ENC_UTF8
              width = rb_utf8_width(s, i)
            elsif recv.encoding.name.starts_with?("UTF-16") || recv.encoding.name.starts_with?("UTF-32")
              width = rb_read_scalar(s, i, recv.encoding)[1]
            elsif s.byte_at(i) >= 128
              width = rb_multibyte_width(s, i, recv.encoding.name)
          raise_exc("ArgumentError", "invalid byte sequence in " + recv.encoding.name) if width == 0 && codes
          width = 1 if width == 0
          if bytes
            value = s.byte_at(i)
          elsif codes
            if recv.encoding == RB_ENC_UTF8 || !recv.encoding.ascii_compatible?()
              value = rb_read_scalar(s, i, recv.encoding)[0]
            else
              value = 0
              j = 0
              while j < width
                value = value * 256 + s.byte_at(i + j)
                j += 1
          else
            value = RbString.new(s.slice(i, width), recv.encoding)
          if blk == nil
            out.push(value)
          else
            call_proc(blk, [value])
            s = recv.data if bytes
          i += width
        return [true, blk == nil ? out : recv]
      when "grapheme_clusters", "each_grapheme_cluster"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, @text.graphemes(recv, nm, blk)]
      when "unicode_normalize", "unicode_normalize!", "unicode_normalized?"
        return [true, @text.normalize(recv, nm, args)]
      when "ord", "chr" then return [true, @text.first_char(recv, nm == "ord")]
      when "sum"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        bits = args.size == 0 ? 16 : rb_to_int(args[0], env)
        total = 0
        i = 0
        while i < s.size
          total += s.byte_at(i)
          i += 1
        return [true, bits <= 0 || bits >= total.bit_length ? total : total & ((1 << bits) - 1)]
      when "lines", "each_line" then return [true, @text.lines(recv, nm, args, kw, blk, env)]
      when "upto" then return [true, @text.upto(recv, args, blk, env)]
      when "split" then return [true, @text.split(recv, args, blk, env)]
      when "include?" then return [true, @text.search(recv, nm, args, env) != nil]
      when "start_with?", "end_with?", "delete_prefix", "delete_prefix!", "delete_suffix", "delete_suffix!"
        return [true, @text.affix(recv, nm, args, env)]
      when "partition", "rpartition"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, @text.partition(recv, args[0], nm == "rpartition", env)]
      when "=~"
        pattern = args[0]
        if pattern.is_a?(RbRegexp)
          md = pattern.match_str(s, 0, recv.encoding, @regexps.timeout)
          env.match_cell[0] = md
          return [true, md == nil ? nil : md.begin_pos(0)]
        raise_exc("TypeError", "type mismatch: String given") if pattern.is_a?(RbString)
        return [true, call_method(pattern, "=~", [recv], RB_EMPTY_KW, nil, env)]
      when "match", "match?"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 2
        rx = args[0]
        rx = rb_make_regexp(require_string(rx, env).data) if !rx.is_a?(RbRegexp)
        params = args.size == 1 ? [recv] : [recv, rb_to_int(args[1], env)]
        return [true, call_method(rx, nm, params, RB_EMPTY_KW, blk, env)]
      when "scan" then return [true, @text.scan(recv, args, blk, env)]
      when "gsub", "sub", "gsub!", "sub!"
        return [true, RbSubstitution.new(self, @text, recv, nm, env).run(args, blk)]
      when "tr", "tr!", "tr_s", "tr_s!", "delete", "delete!", "squeeze", "squeeze!", "count"
        return [true, @text.character_sets(recv, nm, args, env)]
      when "replace", "initialize_copy", "initialize"
        init = nm == "initialize"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1 || (!init && args.size == 0)
        return [true, recv] if args.size == 0 && kw.size == 0
        recv.check_mut!
        if args.size > 0
          value = require_string(args[0], env)
          recv.data = value.data
          recv.encoding = value.encoding
          recv.packed_refs = value.packed_refs
        if init
          recv.encoding = @encodings.find(kw["encoding"], env) if kw.has_key?("encoding")
          rb_to_int(kw["capacity"], env) if kw.has_key?("capacity")
        return [true, recv]
      when "clear"
        recv.check_mut!
        recv.data = ""
        recv.packed_refs = nil
        return [true, recv]
      when "+"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        return [true, join_strings(recv, require_string(args[0], env))]
      when "concat", "<<", "prepend", "append_as_bytes"
        return [true, concat_strings(recv, nm, args, env)]
      when '[]', "slice", "byteslice", "slice!", '[]='
        return [true, string_slice(recv, nm, args, env)]
      when "getbyte", "setbyte"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != (nm == "getbyte" ? 1 : 2)
        index = rb_to_long(args[0], env)
        i = index < 0 ? s.size + index : index
        if i < 0 || i >= s.size
          raise_exc("IndexError", "index " + index.to_s + " out of string") if nm == "setbyte"
          return [true, nil]
        return [true, s.byte_at(i)] if nm == "getbyte"
        num = rb_to_int(args[1], env)
        recv.check_mut!
        recv.data = s.slice(0, i) + rb_byte_string(num & 255) + s.slice(i + 1, s.size - i - 1)
        return [true, args[1]]
      when "to_i", "hex", "oct", "to_f"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > (nm == "to_i" ? 1 : 0)
        raise_exc("Encoding::CompatibilityError", "ASCII incompatible encoding: " + recv.encoding.name) if !recv.encoding.ascii_compatible?()
        return [true, rb_read_float(s, false)] if nm == "to_f"
        radix = args.size == 0 ? 10 : rb_to_int(args[0], env)
        raise_exc("ArgumentError", "invalid radix " + radix.to_s) if radix < 0
        radix = 16 if nm == "hex"
        radix = -8 if nm == "oct"
        return [true, rb_read_integer(s, radix, false)]
      when "to_sym", "intern"
        if !rb_valid_bytes?(s, recv.encoding)
          raise_exc("EncodingError", "invalid symbol in encoding " + recv.encoding.name + " :" + recv.inspect)
        return [true, @symbols.intern(s, recv.encoding)]
      when "to_r", "to_c"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
        return [true, @numbers.parse_part(recv, nm == "to_r", false)]
    [false, nil]

  -> dispatch_misc(recv, nm, args, kw, blk, env)
    # --- Encoding ---
    if recv.is_a?(RbEncoding)
      case nm
      when "name", "to_s" then return [true, RbString.new(recv.name)]
      when "names" then return [true, @encodings.names(recv)]
      when "ascii_compatible?" then return [true, recv.ascii_compatible?()]
      when "dummy?" then return [true, recv.dummy?()]
    if nm == "encoding" && (recv.is_a?(RbSym) || recv.is_a?(RbRegexp))
      return [true, rb_object_encoding(recv)]
    # --- Symbol ---
    if recv.is_a?(RbSym)
      case nm
      when "to_s", "id2name"
        text = RbString.new(recv.name, recv.encoding)
        text.chilled = self
        text.warning_source = recv
        return [true, text]
      when "name" then return [true, @symbols.frozen_name(recv)]
      when "to_sym", "intern" then return [true, recv]
      when "encoding" then return [true, recv.encoding]
      when "<=>" then return [true, rb_cmp(recv, args[0])]
      when "object_id", "__id__"
        entry = @symbols.intern(recv.name, recv.encoding)
        return [true, wvalue_bits(entry) ## int]
      when "casecmp", "casecmp?"
        return [true, nil] if !args[0].is_a?(RbSym)
        return [true, @text.cmp(@symbols.frozen_name(recv), @symbols.frozen_name(args[0]), nm == "casecmp?", env)]
      when "length", "size", "empty?", '[]', "slice", "match", "match?", "=~", "start_with?", "end_with?"
        return dispatch_string(@symbols.frozen_name(recv), nm, args, kw, blk, env)
      when "succ", "next", "upcase", "downcase", "capitalize", "swapcase"
        changed = dispatch_string(@symbols.frozen_name(recv), nm, args, kw, blk, env)[1]
        return [true, @symbols.intern(changed.data, changed.encoding)]
      when "to_proc" then return [true, symbol_proc(recv, env)]

    # --- Regexp & MatchData ---
    if recv.is_a?(RbRegexp)
      raise_exc("TypeError", "uninitialized Regexp") if recv.source == nil && nm != "inspect" && nm != "class"
      case nm
      when "dup", "clone"
        copy = RbRegexp.new(recv.source, recv.flags, recv.encoding)
        copy.fixed = recv.fixed
        copy.encoding = recv.encoding
        copy.klass = recv.klass
        copy.timeout = recv.timeout
        ivars_for(recv).each ->(key, value) write_ivar(copy, key, value)
        if nm == "clone"
          sc = @singleton_map[wvalue_bits(recv) ## int]
          sc.copy_into(singleton_class_of(copy)) if sc != nil
          copy.frozen = kw.has_key?("freeze") ? kw["freeze"] : recv.frozen
        return [true, copy]
      when "source" then return [true, RbString.new(recv.source, recv.encoding)]
      when "encoding" then return [true, recv.encoding]
      when "casefold?" then return [true, recv.flags.include?("i")]
      when "fixed_encoding?" then return [true, recv.fixed || recv.encoding != RB_ENC_ASCII]
      when "options" then return [true, recv.option_bits()]
      when "timeout" then return [true, recv.timeout]
      when "names"
        out = []
        recv.named_groups.each ->(k, v) out.push(RbString.new(k))
        return [true, out]
      when "named_captures"
        names = RbHash.new(self)
        recv.group_indices.each ->(key, slots) names.set(RbString.new(key), slots.dup())
        return [true, names]
      when "match", "match?", "=~", "~"
        return [true, @regexps.match(recv, nm, args, blk, env)]
    if recv.is_a?(RbMatchData)
      result = @matches.dispatch(recv, nm, args, kw, env)
      return result if result[0]

    # --- Proc / Lambda ---
    if recv.is_a?(RbProc)
      if recv.bound_method != nil && (nm == "arity" || nm == "parameters" || nm == "source_location")
        return [true, call_method(recv.bound_method, nm, args, kw, nil, env)]
      case nm
      when "call", '[]', "yield", "===" then return [true, call_proc(recv, args, kw, blk)]
      when "lambda?" then return [true, recv.is_lambda]
      when "arity" then return [true, callable_arity(recv.params, recv.is_lambda)]
      when "parameters"
        strict = kw["lambda"] == nil ? recv.is_lambda : rb_truthy?(kw["lambda"])
        return [true, parameter_names(recv.params, strict)]
      when "source_location"
        return [true, nil] if recv.site == nil
        return [true, [RbString.new(recv.site.filename), recv.site.line]]
      when "inspect", "to_s" then return [true, @callables.describe(recv)]
      when "dup", "clone" then return [true, @callables.copy(recv, nm == "clone", kw, env)]
      when "freeze"
        recv.frozen = true
        return [true, recv]
      when "frozen?" then return [true, recv.frozen]
      when "curry" then return [true, @callables.curry(recv, args, env)]
      when "<<", ">>" then return [true, @callables.compose(recv, nm, args, env)]
      when "ruby2_keywords" then return [true, @callables.mark_keywords(recv, env)]
      when "to_proc" then return [true, recv]
    if recv.is_a?(RbRange) || recv.is_a?(RbEnumerator) || recv.is_a?(RbBinding) || recv.is_a?(RbException) || (recv.is_a?(RbObject) && recv.klass == @c_process_status)
      return dispatch_range_enum_io(recv, nm, args, kw, blk, env)
    [false, nil]

  -> deprecated_constant(mod, key, env)
    if @warnings["deprecated"]
      builtin_warning("constant " + @names.path(mod, key) + " is deprecated", env)

  -> builtin_warning(text, env)
    if @globals["$VERBOSE"] != nil
      site = env.call_site
      location = site == nil || site.filename == nil ? "" : site.filename + ":" + site.line.to_s + ": "
      @warning_handler.dispatch(location + "warning: " + text + "\n")

  -> make_array(cls, nm, args, kw, blk, env)
    raise_exc("ArgumentError", "wrong number of arguments") if nm == "allocate" && args.size > 0
    if @wire != nil && nm == '[]' && cls == @c_array && args.size >= 32 && !@space.tracing && wire_enabled?(env)
      return @wire.copy_array(args)
    a = []
    if cls != @c_array
      @array_classes[rb_array_key(a)] = [a, cls]
    if nm == '[]'
      args.each ->(item) a.push(item)
    elsif nm == "new"
      init = lookup_method_on(a, "initialize")
      if init == nil
        initialize_array(a, args, blk, env)
      else
        invoke_rb_method(init, a, args, kw, blk)
    a

  -> try_array(value, env, destructure = false)
    return value if value.is_a?(Array)
    optional = false
    if destructure && lookup_method_on(value, "respond_to?") != nil
      return nil if !rb_truthy?(call_method(value, "respond_to?", [@symbols.intern("to_ary"), true], RB_EMPTY_KW, nil, env))
    elsif lookup_method_on(value, "to_ary") == nil
      if lookup_method_on(value, "respond_to?") != nil || lookup_method_on(value, "respond_to_missing?") != nil
        return nil if !rb_truthy?(call_method(value, "respond_to?", [RbSym.new("to_ary"), true], RB_EMPTY_KW, nil, env))
      elsif lookup_method_on(value, "method_missing") == nil
        return nil
      else
        optional = true
    previous = @last_exc
    begin
      a = call_method(value, "to_ary", [], RB_EMPTY_KW, nil, env)
    rescue sig
      if optional && sig.is_a?(RbSignal) && sig.kind == :raise && sig.exc.exc_class == "NoMethodError"
        fields = sig.exc.ivars
        if wvalue_bits(fields["__receiver__"]) == wvalue_bits(value) && rb_to_s(fields["__name__"]) == "to_ary"
          @last_exc = previous
          return nil
      raise sig
    return a if a == nil || a.is_a?(Array)
    raise_exc("TypeError", "can't convert " + class_of(value).name + " to Array (" + class_of(value).name + "#to_ary gives " + class_of(a).name + ")")

  -> initialize_array(a, args, blk, env)
    check_array_mutable(a)
    raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    if args.size == 0
      builtin_warning("given block not used", env) if blk != nil && @globals["$VERBOSE"] == true
      a.clear()
      return a
    if args.size == 1 && !args[0].is_a?(Integer)
      other = try_array(args[0], env)
      if other != nil
        return a if wvalue_bits(a) == wvalue_bits(other)
        detach_shared_array(a)
        a.clear()
        other.each ->(v) a.push(v)
        return a
    count = rb_to_int(args[0], env)
    raise_exc("ArgumentError", "negative array size") if count < 0
    raise_exc("ArgumentError", "array size too big") if count > RB_FIXNUM_MAX
    default = args.size == 2 ? args[1] : nil
    builtin_warning("block supersedes default value argument", env) if args.size == 2 && blk != nil
    detach_shared_array(a)
    a.clear()
    # A preallocated indexed destination has no per-element Ruby work.
    # Grow once and repeat the same object reference, as Array.new does.
    if blk == nil && @wire != nil && count >= 32 && count <= RB_WIRE_BUDGET && wire_enabled?(env)
      ary = a ## array
      ary[count - 1] = nil
      ary.fill(default) if default != nil
      return a
    i = 0
    while i < count
      v = blk == nil ? default : call_proc(blk, [i])
      a.push(v)
      i += 1
    a

  -> zip_array(recv, args, blk, env)
    columns = []
    args.each ->(arg)
      col = try_array(arg, env)
      if col == nil
        if lookup_method_on(arg, "each") == nil && !has_builtin_method?(arg, "each") && !arg.is_a?(RbEnumerator)
          raise_exc("TypeError", "wrong argument type " + class_of(arg).name + " (must respond to :each)")
        col = RbEnumerable.new(self, arg, "take", [recv.size], RB_EMPTY_KW, nil, env).run(@lazy)
      columns.push(col)
    out = []
    i = 0
    while i < recv.size
      row = [recv[i]]
      columns.each ->(col) row.push(i < col.size ? col[i] : nil)
      if blk == nil
        out.push(row)
      else
        call_proc(blk, [row])
      i += 1
    blk == nil ? out : nil

  -> check_array_mutable(arr)
    if @frozen_arrays.has_key?(rb_array_key(arr))
      check_ivar_write(arr)
    detach_shared_array(arr)

  # Conversion, comparison and block calls can publish a new copy
  # between a Ruby mutability check and the actual host write.
  -> detach_shared_array(arr)
    @wire.detach_array(arr) if @wire != nil && (raw_load_u8(rb_array_key(arr) & -16, 0) & 4) != 0

  # A send site can alternate between Array and user-defined receivers.
  # Keep the successful builtin lookup separate from its Ruby method IC.
  -> builtin_array_dup?
    return true if wvalue_bits(@array_dup_epoch) == wvalue_bits(@method_epoch)
    return false if @c_array.lookup_method("dup") != nil
    @array_dup_epoch = @method_epoch
    true

  -> duplicate_plain_array(recv)
    copy = @wire.duplicate_array(recv)
    copy_array_ivars(recv, copy)
    @finalizers.copy(recv, copy) if @finalizers.pending.size > 0
    copy

  -> copy_array_ivars(recv, copy)
    return nil if @extra_ivars.size == 0
    vars = ivars_for(recv)
    if vars.size > 0
      vars.each ->(key, val) write_ivar(copy, key, val)

  -> dispatch_array(recv, nm, args, kw, blk, env)
    # --- Array ---
    if recv.is_a?(Array)
      case nm
      when "push", "append", "pop", "shift", "unshift", "prepend", "replace", "clear", "concat", '[]=', "<<"
        check_array_mutable(recv)
      case nm
      when "initialize" then return [true, initialize_array(recv, args, blk, env)]
      when "<=>" then return [true, @arrays.compare(recv, args[0], env)]
      when "permutation", "combination", "repeated_permutation", "repeated_combination"
        return [true, @arrays.tuples(recv, nm, args, blk, env)]
      when "product" then return [true, @arrays.product(recv, args, blk, env)]
      when "sample", "shuffle", "shuffle!" then return [true, @randoms.array(recv, nm, args, kw, env)]
      when "inspect", "to_s"
        return [true, RbString.new(@arrays.inspect(recv, env), recv.size == 0 || !@encodings.external.ascii_compatible?() ? RB_ENC_ASCII : @encodings.external)]
      when "==", "eql?"
        other = args[0]
        return [true, rb_value_equal?(recv, other, nm == "eql?", nil, self)]
      when "assoc", "rassoc" then return [true, @arrays.assoc(recv, nm, args[0], env)]
      when "deconstruct", "to_ary" then return [true, recv]
      when "to_a" then return [true, class_of(recv) == @c_array ? recv : recv.dup()]
      when "dup", "clone"
        if @wire != nil && recv.size >= 256 && !@space.tracing && wire_enabled?(env) && wire_array?(rb_array_key(recv), false)
          cp = @wire.duplicate_array(recv)
        else
          cp = make_array(class_of(recv), '[]', recv, kw, nil, env)
        copy_array_ivars(recv, cp)
        if nm == "clone"
          sc = @singleton_map[wvalue_bits(recv) ## int]
          if sc != nil
            target = singleton_class_of(cp)
            sc.methods.each ->(key, val) target.methods[key] = val
            target.includes = sc.includes.dup()
            target.prepends = sc.prepends.dup()
          frozen = kw.has_key?("freeze") ? kw["freeze"] : @frozen_arrays.has_key?(rb_array_key(recv))
          @frozen_arrays[rb_array_key(cp)] = cp if frozen
        return [true, cp]
      when "at", "delete_at"
        @arrays.arity(args, 1, 1)
        i = rb_to_long(args[0], env)
        i += recv.size if i < 0
        return [true, nil] if i < 0 || i >= recv.size
        return [true, recv[i]] if nm == "at"
        check_array_mutable(recv)
        return [true, recv.delete_at(i)]
      when "+" then return [true, recv + rb_to_ary(args[0], env)]
      when "*"
        @arrays.arity(args, 1, 1)
        other = args[0]
        if other.is_a?(RbString) || lookup_method_on(other, "to_str") != nil
          return dispatch_array(recv, "join", [require_string(other, env)], kw, nil, env)
        count = rb_to_long(other, env)
        raise_exc("ArgumentError", "negative argument") if count < 0
        return [true, []] if recv.size == 0
        raise_exc("ArgumentError", "argument too big") if count > 0x0fffffffffffffff / recv.size
        out = []
        count.times -> recv.each ->(item) out.push(item)
        return [true, out]
      when "&", "|", "-", "union", "difference", "intersection", "intersect?"
        return [true, @arrays.sets(recv, nm, args, env)]
      when "rotate", "rotate!", "reverse", "reverse!" then return [true, @arrays.rotate(recv, nm, args, env)]
      when "sort!", "sort_by!"
        return [true, RbEnumerator.new(nil, recv, nm)] if nm == "sort_by!" && blk == nil
        check_array_mutable(recv)
        sorter = RbEnumerable.new(self, recv, nm == "sort!" ? "sort" : "sort_by", args, kw, blk, env)
        sorted = sorter.run(@lazy)
        return [true, sorter.interrupted ? sorted : @arrays.replace(recv, sorted)]
      when "pack"
        return [true, RbPack.new(self, env, nm, args, kw).pack(recv)]
      when "length", "size" then return [true, recv.size]
      when "count"
        return [true, recv.size] if args.size == 0 && blk == nil
      when "empty?" then return [true, recv.size == 0]
      when "first"
        return [true, recv.size == 0 ? nil : recv[0]] if args.size == 0
        nf = rb_to_long(args[0], env)
        raise_exc("ArgumentError", "negative array size") if nf < 0
        return [true, @arrays.copy_range(recv, 0, nf > recv.size ? recv.size : nf)]
      when "last"
        return [true, recv.size == 0 ? nil : recv[recv.size - 1]] if args.size == 0
        nl = rb_to_long(args[0], env)
        raise_exc("ArgumentError", "negative array size") if nl < 0
        k = nl > recv.size ? recv.size : nl
        return [true, @arrays.copy_range(recv, recv.size - k, k)]
      when "push", "append"
        args.each ->(a) recv.push(a)
        return [true, recv]
      when "delete"
        removed = false
        last = nil
        i = 0
        while i < recv.size
          if rb_truthy?(eval_binop("==", recv[i], args[0], env))
            check_array_mutable(recv)
            last = recv.delete_at(i)
            removed = true
          else
            i += 1
        return [true, call_proc(blk, [args[0]])] if !removed && blk != nil
        return [true, last]
      when "pop", "shift" then return [true, @arrays.pop(recv, nm, args, env)]
      when "unshift", "prepend"
        i = args.size - 1
        while i >= 0
          recv.unshift(args[i]); i -= 1
        return [true, recv]
      when "replace"
        other = rb_to_ary(args[0], env)
        cp = other.dup
        detach_shared_array(recv)
        recv.clear
        cp.each ->(x) recv.push(x)
        return [true, recv]
      when "clear"
        @arrays.arity(args, 0, 0)
        recv.clear
        return [true, recv]
      when "concat"
        more = []
        args.each ->(a) rb_to_ary(a, env).each ->(x) more.push(x)
        more.each ->(x) recv.push(x)
        return [true, recv]
      when '[]', "slice", "slice!" then return [true, @arrays.slice(recv, args, nm == "slice!", env)]
      when '[]=' then return [true, @arrays.set(recv, args, env)]
      when "insert" then return [true, @arrays.insert(recv, args, env)]
      when "fill" then return [true, @arrays.fill(recv, args, blk, env)]
      when "fetch_values", "values_at" then return [true, @arrays.values(recv, nm, args, blk, env)]
      when "fetch"
        @arrays.arity(args, 1, 2)
        builtin_warning("block supersedes default value argument", env) if args.size == 2 && blk != nil
        return [true, @arrays.fetch(recv, args[0], blk, env, args.size == 2 ? args[1] : nil, args.size == 2)]
      when "dig"
        return [true, dig_value(recv, args, env)]
      when "join"
        @arrays.arity(args, 0, 1)
        sep = args.size > 0 ? args[0] : nil
        if sep == nil && @globals["$,"] != nil
          builtin_warning("$, is set to non-nil value", env)
          sep = @globals["$,"]
        sep = require_string(sep, env) if sep != nil && recv.size > 0
        return [true, rb_join_array(recv, sep, {}, env)]
      when "flatten", "flatten!"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        check_array_mutable(recv) if nm == "flatten!"
        out = []
        d_lim = args.size == 1 ? rb_to_int(args[0], env) : -1
        changed = rb_flatten_into(recv, out, d_lim)
        return [true, out] if nm == "flatten"
        return [true, nil] if !changed
        check_array_mutable(recv)
        recv.clear()
        out.each ->(item) recv.push(item)
        return [true, recv]
      when "compact", "compact!"
        check_array_mutable(recv) if nm == "compact!"
        out = []; recv.each ->(x) out.push(x) if x != nil
        return [true, out] if nm == "compact"
        return [true, out.size == recv.size ? nil : @arrays.replace(recv, out)]
      when "uniq", "uniq!"
        check_array_mutable(recv) if nm == "uniq!"
        out = []
        seen = RbHash.new(self)
        i = 0
        while i < recv.size
          x = recv[i]
          i += 1
          key = blk == nil ? x : call_proc(blk, [x])
          if !seen.has_key?(key)
            seen.set(key, true)
            out.push(x)
        return [true, out] if nm == "uniq"
        return [true, out.size == recv.size ? nil : @arrays.replace(recv, out)]
      when "zip" then return [true, zip_array(recv, args, blk, env)]
      when "transpose"
        out = []
        width = nil
        recv.each ->(row)
          values = rb_to_ary(row, env)
          if width == nil
            width = values.size
            width.times -> out.push([])
          raise_exc("IndexError", "element size differs") if width != values.size
          j = 0
          while j < width
            out[j].push(values[j])
            j += 1
        return [true, out]
      when "index", "find_index", "rindex", "include?"
        return [true, @arrays.search(recv, nm, args, blk, env)]
      when "each", "each_index", "reverse_each"
        @arrays.arity(args, 0, 0)
        return [true, RbEnumerator.new(nil, recv, nm, args)] if blk == nil
        if @wire != nil && nm == "each" && recv.size >= 32 && @call_depth < 249
          code = warm_block(blk)
          if code != nil && code.arity == 1
            return [true, recv] if !blk.batch_missed && @wire.block_batch?(self, code, blk.env, 0, recv.size, recv)
            # Mutation can change both the next value and the loop bound.
            i = 0
            while i < recv.size
              item = recv[i]
              if wire_enabled?(blk.env) && !(item.is_a?(RbHash) && item.keyword_args)
                @wire.block_entries += 1
                exec_bytecode(code, blk.self_obj, item, blk)
              else
                call_proc(blk, [item])
              i += 1
            return [true, recv]
        if nm == "reverse_each"
          i = recv.size
          while i > 0
            i -= 1
            call_proc(blk, [recv[i]])
            i = recv.size if i > recv.size
        else
          i = 0
          while i < recv.size
            call_proc(blk, [nm == "each_index" ? i : recv[i]])
            i += 1
        return [true, recv]
      when "each_with_index"
        return [true, RbEnumerator.new(nil, recv, nm, args)] if blk == nil
        i = 0
        while i < recv.size
          begin
            call_proc(blk, [recv[i], i])
          rescue sig
            return [true, sig.val] if sig.is_a?(RbSignal) && sig.kind == :break
            raise sig
          i += 1
        return [true, recv]
      when "delete_if", "keep_if", "reject!", "select!", "filter!"
        return [true, @arrays.filter(recv, nm, blk)]
      when "map", "collect", "map!", "collect!", "filter_map", "select", "filter", "find_all", "reject"
        @arrays.arity(args, 0, 0)
        return [true, RbEnumerator.new(nil, recv, nm, args)] if blk == nil
        return transform_array(recv, nm, blk)
    [false, nil]

  # A compiled one-argument block cannot expose its registers. Reserve a
  # frame for the iteration, resetting block locals for each new yield.
  -> transform_array(receiver, nm, blk)
    recv = receiver ## array
    inplace = nm.ends_with?("!")
    check_array_mutable(recv) if inplace
    mapping = inplace || nm == "map" || nm == "collect" || nm == "filter_map"
    filter_map = nm == "filter_map"
    reject = nm == "reject"
    out = []
    bc = iteration_bytecode(blk) ## RbBytecode
    if @wire != nil && bc != nil && mapping && !blk.is_lambda && !blk.batch_missed && recv.size >= 256 &&
       @call_depth < 250 && wire_enabled?(blk.env)
      mapped = @wire.block_map(self, bc, recv, inplace)
      return [true, mapped] if mapped != nil
    trace = @trace ## RbBacktrace
    depth = trace.depth
    stk = @reg_stack ## array
    if bc != nil && recv.size > 0
      limit = bc.frame_size ## i64
      block_self = blk.self_obj
      # Reuse one lexical block scope across the iteration. A nested
      # call can capture this block even with no local variables.
      scope = proc_scope(blk, blk.def_frame_id, false)
      fp = reserve_registers(bc.frame_size) ## i64
    else
      bc = nil
    begin
      i = 0 ## i64
      while i < recv.size
        x = recv[i]
        if bc == nil
          value = call_proc(blk, [x])
        else
          stk[fp] = x
          j = 1 ## i64
          while j < limit
            stk[fp + j] = nil
            j += 1
          value = dispatch_frame(bc, block_self, fp, scope, nil, 0, nil, false)
        if inplace
          check_array_mutable(recv)
          while recv.size <= i
            recv.push(nil)
          recv[i] = value
        elsif mapping
          out.push(value) if !filter_map || rb_truthy?(value)
        elsif rb_truthy?(value) != reject
          out.push(x)
        i += 1
      return [true, inplace ? recv : out]
    rescue signal
      if trace.depth > depth && signal.is_a?(RbSignal) && signal.kind == :raise
        @errors.capture_trace(signal.exc)
      raise signal
    ensure
      @stack_top = fp if bc != nil
      trace.unwind_to(depth) if trace.depth > depth
  -> try_hash(obj, env)
    return obj if obj.is_a?(RbHash)
    return nil if lookup_method_on(obj, "to_hash") == nil
    converted = call_method(obj, "to_hash", [], RB_EMPTY_KW, nil, env)
    if converted != nil && !converted.is_a?(RbHash)
      raise_exc("TypeError", "can't convert " + class_of(obj).name + " to Hash (" + class_of(obj).name + "#to_hash gives " + class_of(converted).name + ")")
    converted

  -> require_hash(obj, env)
    h = try_hash(obj, env)
    raise_exc("TypeError", "no implicit conversion of " + class_of(obj).name + " into Hash") if h == nil
    h

  -> with_keyword_hash(args, kw)
    if packed_keywords?(args)
      args.last.keyword_args = false
      kw.each ->(name, value) args.last.set(@symbols.intern(name), value)
      return args
    return args if kw.size == 0
    tail = RbHash.new(self)
    kw.each ->(name, value) tail.set(RbSym.new(name), value)
    args + [tail]

  -> hash_class_method(cls, nm, args, kw, blk, env)
    if nm == "try_convert"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return try_hash(args[0], env)
    out = RbHash.new(self, cls)
    return out if nm == "allocate"
    if nm == "new"
      call_method(out, "initialize", args, kw, blk, env)
      return out
    args = with_keyword_hash(args, kw)
    if args.size == 1
      arg = args[0]
      other = try_hash(arg, env)
      if other != nil
        other.entries.each ->(pair) out.set(pair[0], pair[1])
        return out
      if arg.is_a?(Array) || lookup_method_on(arg, "to_ary") != nil
        rows = rb_to_ary(arg, env)
        rows.each ->(row)
          if !row.is_a?(Array) || row.size < 1 || row.size > 2
            raise_exc("ArgumentError", "invalid argument for Hash")
          out.set(row[0], row.size == 1 ? nil : row[1])
        return out
    raise_exc("ArgumentError", "odd number of arguments for Hash") if args.size % 2 != 0
    i = 0
    while i < args.size
      out.set(args[i], args[i + 1])
      i += 2
    out

  -> hash_inspect_item(value, env)
    inspected = call_method(value, "inspect", [], RB_EMPTY_KW, nil, env)
    if !inspected.is_a?(RbString)
      inspected = call_method(inspected, "to_s", [], RB_EMPTY_KW, nil, env)
    if !inspected.is_a?(RbString)
      return rb_object_label(inspected)
    if inspected.encoding.name.starts_with?("UTF-16") || inspected.encoding.name.starts_with?("UTF-32")
      # These encodings are not ASCII compatible. Inspect non-ASCII codepoints
      # using escapes so the result can be embedded in the surrounding string.
      text = StringBuffer()
      i = 0
      while i < inspected.data.size
        part = rb_read_scalar(inspected.data, i, inspected.encoding)
        cp = part[0] == nil ? 65533 : part[0]
        i += part[1]
        if cp < 128
          text << rb_byte_string(cp)
        elsif cp <= 65535
          hex = "0000" + cp.to_s(16).upcase
          text << "\\u" + hex.slice(hex.size - 4, 4)
        else
          text << "\\u{" + cp.to_s(16).upcase + "}"
      return text.to_s
    inspected.data

  -> rb_object_label(value)
    oid = wvalue_bits(value) ## int
    "#<" + class_of(value).name + ":0x" + (oid & 0xFFFFFFFFFFFF).to_s(16) + ">"

  -> hash_inspect(h, env)
    oid = wvalue_bits(h) ## int
    return "{...}" if @inspecting.has_key?(oid)
    @inspecting[oid] = true
    parts = []
    begin
      h.entries.each ->(pair)
        key = pair[0]
        if key.is_a?(RbSym)
          name = key.name
          if name.size == 0 || name.index("-") != nil || name.index(" ") != nil
            name = RbString.new(name).inspect()
          parts.push(name + ": " + hash_inspect_item(pair[1], env))
        else
          parts.push(hash_inspect_item(key, env) + " => " + hash_inspect_item(pair[1], env))
      "{" + parts.join(", ") + "}"
    ensure
      @inspecting.delete(oid)

  -> hash_fetch(h, key, blk, fallback = nil, has_fallback = false)
    idx = h.find_idx(key)
    return h.entries[idx][1] if idx >= 0
    return call_proc(blk, [key]) if blk != nil
    return fallback if has_fallback
    missing_key(h, key)

  -> missing_key(h, key)
    exc = RbException.new("KeyError", "key not found: " + rb_inspect(key), @constants["KeyError"])
    exc.ivars["@key"] = key
    exc.ivars["@receiver"] = h
    @errors.attach(exc, @last_exc)
    raise RbSignal.new(:raise, nil, 0, exc)

  -> dig_value(recv, args, env)
    raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    child = call_method(recv, '[]', [args[0]], RB_EMPTY_KW, nil, env)
    return child if child == nil || args.size == 1
    if !child.is_a?(Array) && !child.is_a?(RbHash) && lookup_method_on(child, "dig") == nil
      raise_exc("TypeError", class_of(child).name + " does not have #dig method")
    call_method(child, "dig", args.slice(1, args.size - 1), RB_EMPTY_KW, nil, env)

  # Deleting a key while iterating is legal. Iterate over a snapshot of pair
  # references and skip removed entries. Values of surviving pairs stay live.
  -> hash_iteration(h, nm, blk, env)
    if blk == nil
      items = nm == "each_key" ? h.keys() : (nm == "each_value" ? h.values() : h.entries)
      return RbEnumerator.new(items, h, nm)
    mapping = nm == "map" || nm == "collect"
    selecting = nm == "select" || nm == "filter" || nm == "reject"
    editing = nm == "delete_if" || nm == "keep_if" || nm == "select!" || nm == "filter!" || nm == "reject!"
    rejecting = nm == "delete_if" || nm == "reject!" || nm == "reject"
    if editing && h.frozen
      raise_exc("FrozenError", "can't modify frozen Hash: " + rb_inspect(h))
    out = mapping ? [] : h
    if selecting
      out = RbHash.new(self)
      out.compare_by_identity() if h.identity
    if mapping && lookup_method_on(h, "each") != nil
      visit = ->(values, kwargs)
        out.push(call_proc(blk, values, kwargs))
      call_method(h, "each", [], RB_EMPTY_KW, RbProc.new([], nil, env, h, false, visit, 0), env)
      return out
    size_before = h.size
    h.iterations += 1
    begin
      pairs = h.entries.dup
      i = 0
      while i < pairs.size
        pair = pairs[i]
        i += 1
        if h.size != size_before && !h.has_key?(pair[0])
          next
        if selecting || editing
          keep = rb_truthy?(call_proc(blk, [pair[0], pair[1]])) != rejecting
          if editing
            h.delete(pair[0]) if !keep
          elsif keep
            out.set(pair[0], pair[1])
        else
          item = nm == "each_key" ? pair[0] : (nm == "each_value" ? pair[1] : [pair[0], pair[1]])
          split = mapping && callable_arity(blk.params, blk.is_lambda) > 1
          value = call_proc(blk, split ? item : [item])
          out.push(value) if mapping
    ensure
      h.iterations -= 1
    return nil if editing && nm.ends_with?("!") && h.size == size_before
    out

  -> hash_transform(h, nm, args, blk, env)
    keys = nm == "transform_keys" || nm == "transform_keys!"
    bang = nm.ends_with?("!")
    raise_exc("ArgumentError", "wrong number of arguments") if args.size > (keys ? 1 : 0)
    if blk == nil && args.size == 0
      return RbEnumerator.new(keys ? h.keys() : h.values(), h, nm)
    raise_exc("FrozenError", "can't modify frozen Hash: " + rb_inspect(h)) if bang && h.frozen
    mapping = args.size > 0 ? require_hash(args[0], env) : nil
    out = bang ? h : RbHash.new(self)
    out.compare_by_identity() if !keys && h.identity && !bang
    # A newly transformed key can overwrite an unprocessed key. Preserve the
    # original values and don't erase the earlier result when that key's turn comes.
    written = RbHash.new(self) if keys && bang
    pairs = h.entries
    if keys && bang
      pairs = []
      h.entries.each ->(p) pairs.push([p[0], p[1]])
    pairs.each ->(pair)
      key = pair[0]
      val = pair[1]
      if keys
        idx = mapping == nil ? -1 : mapping.find_idx(key)
        replacement = idx >= 0 ? mapping.entries[idx][1] : (blk == nil ? key : call_proc(blk, [key]))
        if bang
          out.delete(key) if !written.has_key?(key)
          written.set(replacement, true)
        out.set(replacement, val)
      else
        out.set(key, call_proc(blk, [val]))
    out

  -> hash_read(receiver, key, env)
    recv = receiver ## RbHash
    idx = recv.find_idx(key)
    if idx >= 0
      entries = recv.entries ## array
      pair = entries[idx] ## array
      return pair[1]
    call_method(recv, "default", [key], RB_EMPTY_KW, nil, env)

  -> dispatch_hash(recv, nm, args, kw, blk, env)
    # --- Hash ---
    if recv.is_a?(RbHash)
      if nm == "initialize"
        kw.each ->(key, value)
          raise_exc("ArgumentError", "unknown keyword: :" + key) if key != "capacity"
          rb_to_int(value, env)
      else
        args = with_keyword_hash(args, kw)
      if recv.frozen
        case nm
        when '[]=', "store", "shift", "compact!", "delete", "rehash", "clear", "compare_by_identity", "default=", "default_proc=", "initialize", "merge!", "update", "replace"
          raise_exc("FrozenError", "can't modify frozen Hash: " + rb_inspect(recv))
      case nm
      when "initialize"
        if args.size > 1 || (args.size > 0 && blk != nil)
          raise_exc("ArgumentError", "wrong number of arguments")
        recv.default_val = args.size > 0 ? args[0] : nil
        recv.default_proc = blk
        return [true, recv]
      when "inspect", "to_s" then return [true, RbString.new(hash_inspect(recv, env))]
      when "deconstruct_keys"
        if args.size != 1
          raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 1)")
        return [true, recv]
      when "to_hash" then return [true, recv]
      when "to_h"
        if blk == nil
          return [true, recv] if class_of(recv) == @c_hash
          return [true, RbHash.new(self).replace(recv)]
        out = RbHash.new(self)
        recv.entries.each ->(pair)
          value = call_proc(blk, [pair[0], pair[1]])
          if !value.is_a?(Array) && lookup_method_on(value, "to_ary") == nil
            raise_exc("TypeError", "wrong element type " + class_of(value).name + " (expected array)")
          row = rb_to_ary(value, env)
          raise_exc("ArgumentError", "element has wrong array length (expected 2, was " + row.size.to_s + ")") if row.size != 2
          out.set(row[0], row[1])
        return [true, out]
      when "replace" then return [true, recv.replace(require_hash(args[0], env))]
      when "<", "<=", ">", ">="
        other = require_hash(args[0], env)
        proper = nm == "<" || nm == ">"
        return [true, (nm == "<" || nm == "<=") ? recv.subset?(other, proper) : other.subset?(recv, proper)]
      when "to_proc"
        getter = ->(values, kwargs)
          raise_exc("ArgumentError", "wrong number of arguments") if values.size != 1
          call_method(recv, '[]', values, RB_EMPTY_KW, nil, env)
        return [true, RbProc.new([[:req, "key", nil]], nil, env, recv, true, getter, 0)]
      when "default"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
        if recv.default_proc != nil && args.size == 1
          return [true, call_proc(recv.default_proc, [recv, args[0]])]
        return [true, recv.default_val]
      when "default="
        recv.default_proc = nil
        recv.default_val = args[0]
        return [true, args[0]]
      when "default_proc" then return [true, recv.default_proc]
      when "default_proc="
        pr = args[0]
        if pr != nil && !pr.is_a?(RbProc)
          if rb_truthy?(call_method(pr, "respond_to?", [RbSym.new("to_proc")], RB_EMPTY_KW, nil, env))
            pr = call_method(pr, "to_proc", [], RB_EMPTY_KW, nil, env)
          raise_exc("TypeError", "wrong default_proc type") if !pr.is_a?(RbProc)
        if pr != nil && pr.is_lambda && pr.params.size != 2
          raise_exc("TypeError", "default_proc takes two arguments")
        recv.default_val = nil
        recv.default_proc = pr
        return [true, args[0]]
      when "size", "length" then return [true, recv.size]
      when "empty?" then return [true, recv.size == 0]
      when '[]' then return [true, hash_read(recv, args[0], env)]
      when '[]=', "store" then return [true, recv.set(args[0], args[1])]
      when "fetch"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
        if args.size == 2 && blk != nil
          call_method(@globals["$stderr"], "write", [RbString.new("warning: block supersedes default value argument\n")], RB_EMPTY_KW, nil, env)
        return [true, hash_fetch(recv, args[0], blk, args.size > 1 ? args[1] : nil, args.size > 1)]
      when "fetch_values", "values_at"
        out = []
        args.each ->(key)
          out.push(nm == "fetch_values" ? hash_fetch(recv, key, blk) : call_method(recv, '[]', [key], RB_EMPTY_KW, nil, env))
        return [true, out]
      when "dig" then return [true, dig_value(recv, args, env)]
      when "key?", "has_key?", "include?", "member?" then return [true, recv.has_key?(args[0])]
      when "key", "value?", "has_value?", "assoc", "rassoc"
        test = nm == "value?" || nm == "has_value?"
        recv.entries.each ->(pair)
          obj = nm == "assoc" ? pair[0] : pair[1]
          if rb_truthy?(eval_binop("==", obj, args[0], env))
            return [true, true] if test
            return [true, nm == "key" ? pair[0] : [pair[0], pair[1]]]
        return [true, test ? false : nil]
      when "invert"
        out = RbHash.new(self)
        recv.entries.each ->(pair) out.set(pair[1], pair[0])
        return [true, out]
      when "shift"
        return [true, nil] if recv.size == 0
        pair = recv.entries[0]
        recv.delete_idx(0)
        return [true, pair]
      when "compact", "compact!"
        if nm == "compact"
          out = RbHash.new(self)
          out.default_val = recv.default_val
          out.default_proc = recv.default_proc
          out.compare_by_identity() if recv.identity
          recv.entries.each ->(pair) out.set(pair[0], pair[1]) if pair[1] != nil
          return [true, out]
        old_size = recv.size
        i = recv.size - 1
        while i >= 0
          recv.delete_idx(i) if recv.entries[i][1] == nil
          i -= 1
        return [true, old_size == recv.size ? nil : recv]
      when "except"
        out = RbHash.new(self)
        out.compare_by_identity() if recv.identity
        recv.copy_entries(out)
        args.each ->(key) out.delete(key)
        return [true, out]
      when "keys" then return [true, recv.keys()]
      when "values" then return [true, recv.values()]
      when "clear" then return [true, recv.clear()]
      when "rehash" then return [true, recv.rehash()]
      when "compare_by_identity" then return [true, recv.compare_by_identity()]
      when "compare_by_identity?" then return [true, recv.identity]
      when "dup", "clone"
        copy = recv.dup()
        copy.frozen = recv.frozen if nm == "clone"
        return [true, copy]
      when "delete"
        idx = recv.find_idx(args[0])
        return [true, recv.delete_idx(idx)] if idx >= 0
        return [true, blk == nil ? nil : call_proc(blk, [args[0]])]
      when "merge", "merge!", "update"
        out = nm == "merge" ? recv.dup() : recv
        args.each ->(arg)
          other = require_hash(arg, env)
          other.entries.each ->(pair)
            key = pair[0]
            val = pair[1]
            if blk != nil
              idx = out.find_idx(key)
              val = call_proc(blk, [key, out.entries[idx][1], val]) if idx >= 0
            out.set(key, val)
        return [true, out]
      when "each", "each_pair", "each_key", "each_value", "map", "collect", "select", "filter", "reject", "select!", "filter!", "reject!", "delete_if", "keep_if"
        return [true, hash_iteration(recv, nm, blk, env)]
      when "transform_keys", "transform_keys!", "transform_values", "transform_values!"
        return [true, hash_transform(recv, nm, args, blk, env)]
      when "slice"
        out = RbHash.new(self)
        out.compare_by_identity() if recv.identity
        args.each ->(k)
          idx = recv.find_idx(k)
          out.set(k, recv.entries[idx][1]) if idx >= 0
        return [true, out]
      when "to_a", "flatten", "sort"
        pairs = []
        recv.entries.each ->(p) pairs.push([p[0], p[1]])
        if nm == "flatten"
          out = []
          rb_flatten_into(pairs, out, args.size > 0 ? rb_to_int(args[0], env) : 1)
          return [true, out]
        return [true, nm == "sort" ? RbEnumerable.new(self, pairs, "sort", args, kw, blk, env).run(@lazy) : pairs]
    [false, nil]

  -> dispatch_range_enum_io(recv, nm, args, kw, blk, env)
    if recv.is_a?(RbRange)
      return @ranges.dispatch(recv, nm, args, kw, blk, env)

    # --- Enumerator ---
    if recv.is_a?(RbEnumerator)
      seq = recv.sequence
      if seq != nil
        case nm
        when "begin" then return [true, seq.start]
        when "end" then return [true, seq.limit]
        when "step" then return [true, seq.stride]
        when "exclude_end?" then return [true, seq.exclude]
        when "last"
          raise_exc("RangeError", "cannot get the last element of endless arithmetic sequence") if seq.limit == nil
          size = seq.length
          return [true, size == 0 ? nil : seq.at(size - 1)] if args.size == 0
          count = rb_to_int(args[0], env)
          raise_exc("ArgumentError", "negative array size") if count < 0
          result = []
          i = count >= size ? 0 : size - count
          while i < size
            result.push(seq.at(i))
            i += 1
          return [true, result]
      plan = recv.composition
      if plan != nil
        return [false, nil] if !recv.external? && RB_EXTERNAL_ITERATION.include?(nm)
        return [true, plan.initialize_enum(recv, args)] if nm == "initialize"
        return [true, plan.copy_from(recv, args[0])] if nm == "initialize_copy"
        plan.rewind(env) if nm == "rewind"
      case nm
      when "inspect" then return [true, RbString.new(enum_inspect(recv, env))]
      when "initialize" then return [true, initialize_enum(recv, args, blk)]
      when "size" then return [true, enum_size(recv, env)]
      when "each" then return [true, enum_each(recv, args, kw, blk, env)]
      when "to_a", "entries" then return [true, enum_collect(recv, args, kw, env)]
      when "with_index", "each_with_index", "each_with_object", "with_object"
        return [true, enum_pair(recv, nm, args, blk, env)]
      when "feed"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
        raise_exc("TypeError", "feed value already set") if recv.feed_set
        recv.feed_value = args[0]
        recv.feed_set = true
        return [true, nil]
      when "next", "peek", "next_values", "peek_values"
        recv.cursor = RbEnumCursor.new(self, recv, env) if recv.cursor == nil
        begin
          values = recv.cursor.pull(nm == "peek" || nm == "peek_values")
        rescue sig
          recv.cursor = nil
          raise sig
        if values == nil
          exc = RbException.new("StopIteration", "iteration reached an end", @constants["StopIteration"])
          exc.ivars["@result"] = recv.cursor.result
          @last_exc = exc
          raise RbSignal.new(:raise, nil, 0, exc)
        return [true, nm == "next_values" || nm == "peek_values" ? values.dup : enum_yield_value(values)]
      when "rewind"
        obj = recv.recv_obj
        if obj != nil && (lookup_method_on(obj, "rewind") != nil || obj.is_a?(RbEnumerator))
          call_method(obj, "rewind", [], RB_EMPTY_KW, nil, env)
        recv.cursor = nil
        recv.feed_set = false
        recv.feed_value = nil
        recv.idx = 0
        return [true, recv]

    # --- Binding ---
    if recv.is_a?(RbBinding)
      if nm == "irb"
        rb_require("irb")
        return [true, call_method(@constants["IRB"], "start_session", [recv], kw, blk, env)]
      if nm == "local_variable_get" || nm == "local_variable_set" || nm == "local_variable_defined?"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size != (nm == "local_variable_set" ? 2 : 1)
        ln = args[0].is_a?(RbSym) ? args[0].name : require_string(args[0], env).data
        if ln.size == 0 || ln.starts_with?("@") || !rb_symbol_literal?("@" + ln) || @names.valid_name?(ln)
          raise_exc("NameError", "wrong local variable name '" + ln + "'")
        return [true, recv.env.has?(ln)] if nm == "local_variable_defined?"
        return [true, recv.env.set(ln, args[1])] if nm == "local_variable_set"
        raise_exc("NameError", "local variable `" + ln + "' is not defined") if !recv.env.has?(ln)
        return [true, recv.env.get(ln)]
      case nm
      when "eval"
        raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 3
        values = [args[0], recv]
        values.push(args[1]) if args.size > 1
        values.push(args[2]) if args.size > 2
        return evaluate_source(recv, values, env)
      when "dup", "clone"
        # New eval locals on either binding must remain private to that copy.
        copy = RbBinding.new(recv.env, recv.site)
        recv.env = recv.env.eval_scope()
        copy.frozen = recv.frozen if nm == "clone"
        ivars_for(recv).each ->(key, value) ivars_for(copy, true)[key] = value
        return [true, copy]
      when "freeze"
        recv.frozen = true
        return [true, recv]
      when "frozen?" then return [true, recv.frozen]
      when "source_location"
        return [true, nil] if recv.site == nil
        return [true, [RbString.new(recv.site.filename), recv.site.line]]
      when "receiver" then return [true, recv.env.self_obj]
      when "local_variables" then return [true, recv.env.locals().keys.map ->(k) RbSym.new(k)]

    # --- Exception ---
    if recv.is_a?(RbException)
      return [true, @errors.initialize_exception(recv, args, env)] if nm == "initialize"
      if recv.exc_class == "NameError" || recv.exc_class == "NoMethodError" || recv.exc_class == "FrozenError"
        if nm == "receiver"
          raise_exc("ArgumentError", "no receiver is available") if !recv.ivars.has_key?("__receiver__")
          return [true, recv.ivars["__receiver__"]]
        return [true, recv.ivars["__args__"]] if nm == "args" && recv.exc_class == "NoMethodError"
        return [true, recv.ivars["__name__"]] if nm == "name"
      if recv.exc_class == "StopIteration" && nm == "result"
        return [true, recv.ivars["@result"]]
      if recv.exc_class == "KeyError" && (nm == "key" || nm == "receiver")
        return [true, recv.ivars["@" + nm]]
      return @errors.dispatch(recv, nm, args, env)
    if recv.is_a?(RbObject) && recv.klass == @c_process_status
      st_ec = recv.ivars["__exitstatus__"]
      signal = recv.ivars["__termsig__"]
      stop = recv.ivars["__stopsig__"]
      word = recv.ivars["__status_word__"]
      word = signal != nil ? signal : st_ec << 8 if word == nil
      case nm
      when "pid" then return [true, recv.ivars["__pid__"]]
      when "exitstatus" then return [true, st_ec]
      when "to_i" then return [true, word]
      when "success?" then return [true, st_ec == nil ? nil : st_ec == 0]
      when "exited?" then return [true, st_ec != nil]
      when "signaled?" then return [true, signal != nil]
      when "termsig" then return [true, signal]
      when "stopped?" then return [true, stop != nil]
      when "coredump?" then return [true, signal != nil && (word & 128) != 0]
      when "stopsig" then return [true, stop]
      when "=="
        other = args[0]
        if other.is_a?(RbObject) && other.klass == @c_process_status
          return [true, other.ivars["__status_word__"] == word]
        return [true, other == word]
    [false, nil]

  -> write_output(fd, text)
    if !@stream_output
      @out_buf << text
      return nil
    pos = 0
    while pos < text.size
      written = rb_write_fd(fd == 2 ? 2 : 1, wvalue_bits(text), pos, text.size - pos)
      raise_exc("Errno::EPIPE", "Broken pipe") if written <= 0
      pos += written
    nil

  # A receiver may support instance_eval without allowing the creation
  # of singleton methods. Defer that check until a definition is reached.
  -> instance_target(recv)
    return :immediate if recv.is_a?(Integer) || recv.is_a?(Float) || recv.is_a?(RbSym)
    return :immediate if recv.is_a?(RbString) && recv.frozen
    singleton_class_of(recv)

  -> evaluate_source(recv, args, env)
    raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 4
    source = require_string(args[0], env)
    context = args.size > 1 ? args[1] : nil
    if context != nil && !context.is_a?(RbBinding)
      raise_exc("TypeError", "wrong argument type " + class_of(context).name + " (expected binding)")
    target_env = context == nil ? env.eval_scope() : context.env
    target_env.self_obj = recv if context == nil
    site = env.call_site
    fnm = "(eval)"
    if args.size > 2
      fnm = require_string(args[2], env).data
    elsif site != nil && site.filename != nil
      fnm = "(eval at " + site.filename + ":" + site.line.to_s + ")"
    first_line = args.size > 3 ? rb_to_int(args[3], env) : 1
    ast = rb_parse_safe(source.data, fnm, first_line, target_env.locals(true), source.encoding.name, target_env.has?("__super_owner__"))
    @coverage.register(ast, source.data, fnm, first_line, true) if @coverage.running
    @tracepoints.emit("script_compiled", site, env, source) if @tracing
    old_eval = target_env.eval_source
    target_env.eval_source = true
    old_visibility = target_env.visibility
    target_env.visibility = old_visibility.dup()
    begin
      return [true, eval_node(ast, target_env)]
    rescue sig
      if sig.is_a?(RbSignal)
        if sig.kind == :retry
          raise_exc("SyntaxError", "Invalid retry")
        if sig.kind == :break
          raise_exc("LocalJumpError", "break from proc-closure")
        if sig.kind == :return && (@active_frames[sig.target_id] == :file || !@active_frames.has_key?(sig.target_id))
          raise_exc("LocalJumpError", "unexpected return")
      raise sig
    ensure
      target_env.eval_source = old_eval
      target_env.visibility = old_visibility

  -> dispatch_kernel_object(recv, nm, args, kw, blk, env)
    if nm == "spawn" && (recv == @c_process || recv == @c_kernel || class_of(recv).subclass_of?(@c_kernel))
      return [true, @processes.launch(args, kw, env)]
    if @stream_output && (nm == "system" || nm == "exec" || nm == "`")
      return [true, @processes.run(nm, args, kw, env)]
    # An explicit call that reaches Kernel has already tried methods
    # belonging to the receiver (including IO and container operations).
    if env != nil && recv != @c_kernel && !recv.is_a?(RbModule) && @kernel_private.include?(nm)
      site = env.call_site
      explicit = site != nil && site.kind == :call && site.a != nil && site.a.kind != :self
      if explicit && (site.b == nm || site.b == "public_send") && !(nm == "binding" && recv.is_a?(RbProc))
        # A subclass can publish an inherited Kernel builtin. Respect
        # the resolved visibility even when its implementation is native.
        method = lexical_method(recv, nm, env)
        if method == nil || method.builtin_name != nm || method.visibility == "private"
          return [false, nil] if nm == "select" && lookup_class(recv).subclass_of?(@c_enumerable)
          return [true, missing_method(recv, nm, "private method '" + nm + "' called for " + rb_inspect(recv))]
    # --- Kernel / Object universal methods ---
    case nm
    when "rand", "srand"
      return [false, nil] if !class_of(recv).subclass_of?(@c_kernel)
      return [true, @randoms.dispatch(nil, nm, args, env)]
    when "to_enum", "enum_for"
      name = args.size == 0 ? "each" : rb_to_s(args[0])
      rest = args.size < 2 ? [] : args.slice(1, args.size - 1)
      en = RbEnumerator.new(nil, recv, name, rest)
      en.size_arg = blk
      en.explicit = true
      return [true, en]
    when "puts", "print", "putc"
      args = with_keyword_hash(args, kw)
      if !@stream_output
        args.each ->(item) @stdout.push(rb_to_s(item))
        @stdout.push("") if args.size == 0 && nm == "puts"
      dest = @globals["$stdout"]
      # Kernel#print writes directly. Falling through to Kernel#print
      # again on a write-only destination would recurse indefinitely.
      if nm != "print" && lookup_method_on(dest, nm) != nil
        return [true, call_method(dest, nm, args, RB_EMPTY_KW, nil, env)]
      return [true, @files.output(dest, nm, args, env)]
    when "p"
      args = with_keyword_hash(args, kw)
      dest = @globals["$stdout"]
      args.each ->(a)
        xs = hash_inspect_item(a, env)
        @stdout.push(xs) if !@stream_output
        call_method(dest, "write", [RbString.new(xs + "\n")], RB_EMPTY_KW, nil, env)
      if dest.is_a?(RbObject) && dest.klass.subclass_of?(@c_file)
        call_method(dest, "flush", [], RB_EMPTY_KW, nil, env)
      return [true, args.size == 0 ? nil : (args.size == 1 ? args[0] : args)]
    when "raise", "fail"
      exc = @errors.prepare(args, kw, env, @last_exc)
      raise RbSignal.new(:raise, nil, 0, exc)
    when "lambda"
      raise_exc("ArgumentError", "tried to create Proc object without a block") if blk == nil
      return [true, blk] if blk.is_lambda
      site = env.call_site
      if site == nil || site.kind != :call || site.c[3] == nil
        raise_exc("ArgumentError", "the lambda method requires a literal block")
      pr = RbProc.new(blk.params, blk.body, blk.env, blk.self_obj, true, blk.native_fn, blk.def_frame_id)
      pr.site = blk.site
      return [true, pr]
    when "proc"
      raise_exc("ArgumentError", "tried to create Proc object without a block") if blk == nil
      return [true, blk]
    when "block_given?" then return [true, env.block != nil]
    when "Rational", "Complex" then return [true, @numbers.extended(nm, args, kw, env)]
    when "Integer", "Float" then return [true, @numbers.convert(nm, args, kw, env)]
    when "String", "Array", "Hash"
      values = with_keyword_hash(args, kw)
      raise_exc("ArgumentError", "wrong number of arguments") if values.size != 1
      return [true, kernel_convert(nm, values[0], env)]
    when "sprintf", "format" then return [true, format_values(args, kw, env)]
    when "printf"
      io = @globals["$stdout"]
      if args.size > 0 && !args[0].is_a?(RbString)
        io = args[0]
        args = args.slice(1, args.size - 1)
      return [true, printf_to(io, args, kw, env)]
    when "gets", "readline", "readlines"
      stream = @names.get(@c_object, "ARGF", env)
      return [true, call_method(stream, nm, args, kw, blk, env)]
    when "open"
      if args.size > 0 && lookup_method_on(args[0], "to_open") != nil
        stream = call_method(args[0], "to_open", args.slice(1, args.size - 1), kw, nil, env)
        return [true, stream] if blk == nil
        begin
          return [true, call_proc(blk, [stream])]
        ensure
          if has_builtin_method?(stream, "close") || lookup_method_on(stream, "close") != nil
            call_method(stream, "close", [], RB_EMPTY_KW, nil, env)
      if args.size > 0 && args[0].is_a?(Integer)
        raise_exc("TypeError", "no implicit conversion of Integer into String")
      return [true, @files.attach(@c_file, nm, args, kw, blk, env)]
    when "select"
      return [false, nil] if lookup_class(recv).subclass_of?(@c_enumerable)
      return [true, RbIOWait.new(self, @files, env).select(args)]
    when "test" then return [true, @files.test(args, env)]
    when "pp"
      rb_require("pp")
      method = lookup_method_on(recv, "pp")
      return [false, nil] if method == nil
      return [true, invoke_rb_method(method, recv, args, kw, blk)]
    when "chop", "chomp"
      return [false, nil] if !@kernel_private.include?(nm)
      line = @globals["$_"]
      raise_exc("TypeError", "$_ must be a String") if !line.is_a?(RbString)
      @globals["$_"] = call_builtin(line, nm, args, kw, nil, env)
      return [true, @globals["$_"]]
    when "global_variables"
      vars = @globals.keys
      @global_aliases.keys.each ->(key) vars.push(key) if !vars.include?(key)
      return [true, vars.map ->(key) @symbols.intern(key)]
    when "syscall" then return [true, @process_stats.syscall(args, env)]
    when "set_trace_func"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, @tracepoints.set_function(args[0])]
    when "trace_var", "untrace_var"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
      key = method_name_arg(args[0], env)
      raise_exc("NameError", "undefined global variable " + key) if !key.starts_with?("$")
      key = @global_aliases[key] if @global_aliases.has_key?(key)
      if nm == "trace_var"
        handler = args.size > 1 ? args[1] : blk
        raise_exc("ArgumentError", "tried to create Proc object without a block") if handler == nil && args.size == 1
        if handler != nil
          if !handler.is_a?(RbString) && !handler.is_a?(RbProc)
            handler = call_method(handler, "to_proc", [], RB_EMPTY_KW, nil, env)
          current = @variable_traces[key]
          @variable_traces[key] = current == nil ? [handler] : [handler] + current
          return [true, nil]
      current = @variable_traces.delete(key)
      return [true, []] if current == nil
      return [true, current] if args.size < 2 || args[1] == nil
      keep = []
      current.each ->(entry) keep.push(entry) if !rb_identical?(entry, args[1])
      @variable_traces[key] = keep if keep.size > 0
      return [true, nil]
    when "eval"
      return evaluate_source(recv, args, env)
    when "binding"
      if recv.is_a?(RbProc)
        raise_exc("ArgumentError", "Can't create Binding from C level Proc") if recv.symbol_name != nil || recv.adapter != nil
        return [true, RbBinding.new(RbEnv.new(nil, recv.self_obj))] if recv.bound_method != nil
        return [true, RbBinding.new(recv.env)]
      return [true, RbBinding.new(env, env.call_site)]
    when "exit", "exit!"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      st = nm == "exit!" ? 1 : 0
      if args.size == 1
        value = args[0]
        st = value == true ? 0 : (value == false ? 1 : rb_to_int(value, env))
      exit(st) if nm == "exit!" && @stream_output
      @errors.system_exit(st, RbString.new("exit"))
    when "trap" then return [true, @signals.trap(args, blk, env)]
    when "fork"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      return [true, @processes.fork_child(false, blk)]
    when "abort"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      message = RbString.new("exit")
      if args.size == 1
        message = require_string(args[0], env)
        call_method(@globals["$stderr"], "puts", [message], RB_EMPTY_KW, nil, env)
      @errors.system_exit(1, message)
    when "require", "require_relative", "load"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > (nm == "load" ? 2 : 1)
      feature = @files.path_string(args[0], env).data
      if nm == "load"
        return [true, @loader.load(feature, args.size == 2 ? args[1] : nil)]
      feature = @loader.relative(feature, env) if nm == "require_relative"
      return [true, rb_require(feature)]
    when "__method__", "__callee__"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 0
      method_name = env.get(nm == "__method__" ? "__super_name__" : "__callee_name__")
      return [true, method_name == nil ? nil : @symbols.intern(method_name)]
    when "__dir__"
      site = env.call_site
      cur_f = site != nil && site.filename != nil ? site.filename : @file_stack.last
      return [true, nil] if cur_f == nil || cur_f == "(eval)" || cur_f.starts_with?("(eval at ")
      cur_f = env.real_path != nil && !env.eval_source ? env.real_path : source_path(cur_f)
      if cur_f.starts_with?("/")
        resolved = File.realpath(cur_f)
        cur_f = resolved if resolved != nil
      sl = cur_f.rindex("/")
      return [true, RbString.new(sl == nil ? "." : (sl == 0 ? "/" : cur_f.slice(0, sl)))]
    when "at_exit"
      raise_exc("ArgumentError", "called without a block") if blk == nil
      @at_exit_blocks.push(blk)
      return [true, blk]
    when "caller", "caller_locations"
      return [true, @trace.read(nm, args, env)]
    when "singleton_class"
      return [true, singleton_class_of(recv)]
    when "object_id", "__id__"
      return [true, wvalue_bits(recv) ## int]
    when "using"
      return [true, @refinements.using_module(recv, args, env)] if recv.is_a?(RbObject) && recv.ivars["__is_main__"] == true
      return [false, nil]
    when "define_singleton_method"
      check_ivar_write(recv)
      return [true, define_from_callable(singleton_class_of(recv), args, blk, env)]
    when "instance_exec"
      raise_exc("LocalJumpError", "no block given") if blk == nil
      if blk != nil
        return [true, call_proc(blk, args, kw)] if blk.body == nil
        dt = instance_target(recv)
        ienv = RbEnv.new(blk.env, recv, blk.env.block, blk.def_frame_id, blk.env.cref, dt)
        ienv.break_id = blk.break_id
        ienv.match_cell = blk.env.match_cell
        ienv.activated = blk.activated
        bind_params(blk.params, args, kw, nil, ienv, blk.env)
        hoist_locals(blk.body, ienv)
        return [true, eval_stmts(blk.body, ienv)]
      return [true, nil]
    when "instance_variables"
      out = []
      ivars_for(recv).each ->(k, v) out.push(@symbols.intern(k)) if k.starts_with?("@")
      return [true, out]
    when "instance_variable_defined?", "instance_variable_get", "instance_variable_set", "remove_instance_variable"
      arity = nm == "instance_variable_set" ? 2 : 1
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != arity
      ivn = @names.string_name(args[0], env)
      if !ivn.starts_with?("@") || ivn.starts_with?("@@") || !rb_symbol_literal?(ivn)
        @names.name_error(recv, ivn, "`" + ivn + "' is not allowed as an instance variable name", args[0])
      return [true, write_ivar(recv, ivn, args[1])] if nm == "instance_variable_set"
      vars = ivars_for(recv)
      return [true, vars.has_key?(ivn)] if nm == "instance_variable_defined?"
      return [true, vars[ivn]] if nm == "instance_variable_get"
      check_ivar_write(recv)
      @names.name_error(recv, ivn, "instance variable " + ivn + " not defined") if !vars.has_key?(ivn)
      value = vars[ivn]
      vars.delete(ivn)
      return [true, value]
    when "sleep" then return [true, @tasks.sleep_args(args, env)]
    when "loop"
      if blk == nil
        en = RbEnumerator.new(nil, recv, "loop", [])
        en.size_arg = @c_float.constants["INFINITY"]
        return [true, en]
      while true
        begin
          call_proc(blk, [])
        rescue sig
          return [true, sig.val] if sig.is_a?(RbSignal) && sig.kind == :break
          return [true, sig.exc.ivars["@result"]] if sig.is_a?(RbSignal) && sig.kind == :raise && class_of(sig.exc).subclass_of?(@constants["StopIteration"])
          raise sig
    when "local_variables"
      return [true, env.locals().keys.map ->(k) RbSym.new(k)]
    when "`"
      cmd = rb_to_s(args[0])
      out = ""
      rc_st = 0
      begin
        out = capture(cmd + "; printf '\\n__RB_RC__:%d' $?")
        if out != nil
          mk = out.rindex("\n__RB_RC__:")
          if mk != nil
            rc_st = out.slice(mk + 11, out.size - mk - 11).strip.to_i
            out = out.slice(0, mk)
      rescue e
        out = ""
        rc_st = 127
      pst = RbObject.new(@c_process_status)
      pst.ivars["__exitstatus__"] = rc_st
      @globals["$?"] = pst
      return [true, RbString.new(out == nil ? "" : out)]
    when "system"
      cmd_s = ""
      if args.size > 1
        parts = []
        args.each ->(ca)
          cs = rb_to_s(ca)
          parts.push("'" + cs.gsub("'", "'\\''") + "'")
        cmd_s = parts.join(" ")
      else
        cmd_s = rb_to_s(args[0])
      r_bt = dispatch_kernel_object(recv, "`", [RbString.new(cmd_s)], RB_EMPTY_KW, nil, env)
      st_obj = @globals["$?"]
      ec = st_obj != nil ? st_obj.ivars["__exitstatus__"] : 1
      write_output(1, r_bt[1].data) if r_bt[1].is_a?(RbString)
      return [true, ec == 0]
    when "catch"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      tag = args.size > 0 ? args[0] : RbObject.new(@c_object)
      @catch_tags.push(tag)
      begin
        res = call_proc(blk, [tag])
        @catch_tags.pop
        return [true, res]
      rescue sig
        @catch_tags.pop
        if sig.is_a?(RbSignal) && sig.kind == :throw && rb_identical?(sig.exc, tag)
          return [true, sig.val]
        raise sig
    when "throw"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
      tag = args[0]
      val = args.size > 1 ? args[1] : nil
      found_tag = false
      ti = @catch_tags.size - 1
      while ti >= 0
        if rb_identical?(@catch_tags[ti], tag)
          found_tag = true
          break
        ti -= 1
      if !found_tag
        raise_exc("UncaughtThrowError", "uncaught throw " + rb_inspect(tag), nil, {"__tag__" => tag, "__value__" => val})
      raise RbSignal.new(:throw, val, 0, tag)
    when "instance_eval"
      if blk != nil
        if args.size != 0
          raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 0)")
        return [true, call_proc(blk, [recv])] if blk.body == nil
        dt = instance_target(recv)
        ienv = RbEnv.new(blk.env, recv, blk.env.block, blk.def_frame_id, blk.env.cref, dt)
        ienv.break_id = blk.break_id
        ienv.match_cell = blk.env.match_cell
        ienv.activated = blk.activated
        bind_params(blk.params, [recv], RB_EMPTY_KW, nil, ienv, blk.env)
        hoist_locals(blk.body, ienv)
        return [true, eval_stmts(blk.body, ienv)]
      if args.size == 0 || args.size > 3
        raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 1..3)")
      code = require_string(args[0], env)
      site = env.call_site
      fnm = "(eval)"
      if args.size > 1
        fnm = require_string(args[1], env).data
      elsif site != nil && site.filename != nil
        fnm = "(eval at " + site.filename + ":" + site.line.to_s + ")"
      line = args.size > 2 ? rb_to_int(args[2], env) : 1
      dt = instance_target(recv)
      scopes = env.cref == nil ? [] : env.cref.dup()
      scopes.push(class_of(recv))
      scopes.push(dt) if dt != :immediate
      ienv = RbEnv.new(env, recv, env.block, env.frame_id, scopes, dt)
      ienv.cvar_cref = env.cvar_cref
      ienv.eval_source = true
      ast = rb_parse_safe(code.data, fnm, line, env.locals(true), code.encoding.name, env.has?("__super_owner__"))
      @coverage.register(ast, code.data, fnm, line, true) if @coverage.running
      return [true, eval_node(ast, ienv)]
    when "dup", "clone"
      raise_exc("TypeError", "allocator undefined for " + recv.klass.name) if recv.is_a?(RbTraceLocation)
      flag = kw["freeze"]
      if flag != nil && flag != true && flag != false
        raise_exc("ArgumentError", "unexpected value for freeze: " + class_of(flag).name)
      if recv.is_a?(RbModule)
        raise_exc("TypeError", "can't copy singleton class") if recv.attached != nil
        if recv.is_a?(RbClass)
          raise_exc("TypeError", "can't copy the root class") if recv == @c_basic_object
          copy = RbClass.new("", recv.superclass)
          copy.initialized = recv.initialized
          copy.struct_members = recv.struct_members
          copy.keyword_init = recv.keyword_init
          copy.is_data_class = recv.is_data_class
        else
          copy = RbModule.new("")
        copy.name = "#<" + class_of(recv).name + ":0x" + (wvalue_bits(copy) & 0xffffffffffff).to_s(16) + ">"
        recv.copy_into(copy)
        recv.singleton_cls.copy_into(singleton_class_of(copy)) if recv.singleton_cls != nil
        hook = nm == "clone" ? "initialize_clone" : "initialize_dup"
        if lookup_method_on(copy, hook) != nil
          call_method(copy, hook, [recv], kw, nil, env)
        elsif lookup_method_on(copy, "initialize_copy") != nil
          call_method(copy, "initialize_copy", [recv], RB_EMPTY_KW, nil, env)
        copy.frozen = nm == "clone" && (flag == nil ? recv.frozen : flag)
        copy.singleton_cls.frozen = true if copy.frozen && copy.singleton_cls != nil
        return [true, copy]
      if recv.is_a?(RbObject)
        if recv.is_a?(RbException)
          copy = RbException.new(recv.exc_class, recv.message, recv.klass)
          copy.trace_data = recv.trace_views()
          copy.cause = recv.cause
        else
          copy = RbObject.new(recv.klass)
        copy.method_key = recv.method_key
        copy.time_value = recv.time_value
        copy.random_state = recv.random_state.copy() if recv.random_state != nil
        copy.members = recv.members.dup() if recv.members != nil
        recv.ivars.each ->(key, val) copy.ivars[key] = val
        if recv.ivars.has_key?("__file__")
          @files.duplicate(recv, copy)
        elsif @stream_output && recv.ivars.has_key?("__fileno__")
          @files.duplicate_standard(recv, copy, env)
        if nm == "clone" && recv.singleton_cls != nil
          original = recv.singleton_cls
          sc = singleton_class_of(copy)
          original.methods.each ->(key, val) sc.methods[key] = val
          original.constants.each ->(key, val) sc.constants[key] = val
          sc.includes = original.includes.dup
          sc.prepends = original.prepends.dup
        hook = nm == "clone" ? "initialize_clone" : "initialize_dup"
        if lookup_method_on(copy, hook) != nil
          call_method(copy, hook, [recv], kw, nil, env)
        elsif lookup_method_on(copy, "initialize_copy") != nil
          call_method(copy, "initialize_copy", [recv], RB_EMPTY_KW, nil, env)
        copy.frozen = nm == "clone" && (flag == nil ? recv.frozen : flag)
        copy.singleton_cls.frozen = true if copy.frozen && copy.singleton_cls != nil
        return [true, copy]
      return [true, recv.dup()] if recv.is_a?(RbString) || recv.is_a?(RbHash)
      return [true, recv.dup] if recv.is_a?(Array)
      return [true, recv]
    when "initialize_dup", "initialize_clone"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, call_method(recv, "initialize_copy", args, RB_EMPTY_KW, nil, env)]
    when "initialize_copy"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      return [true, recv] if rb_identical?(recv, args[0])
      check_ivar_write(recv)
      raise_exc("TypeError", "initialize_copy should take same class object") if class_of(recv) != class_of(args[0])
      return [true, recv]
    when "class" then return [true, class_of(recv)]
    when "is_a?", "kind_of?"
      raise_exc("TypeError", "class or module required") if !args[0].is_a?(RbModule)
      return [true, kind_of_module?(recv, args[0])]
    when "instance_of?"
      raise_exc("TypeError", "class or module required") if !args[0].is_a?(RbModule)
      return [true, class_of(recv) == args[0]]
    when "nil?" then return [true, recv == nil]
    when "to_s"
      if recv.is_a?(RbObject) && !recv.klass.subclass_of?(@c_object)
        return [false, nil]
      return [true, @true_s] if recv == true
      return [true, @false_s] if recv == false
      return [true, @nil_s] if recv == nil
      if recv.is_a?(RbObject) && !recv.is_a?(RbException) && recv != @main_obj
        return [true, RbString.new(rb_object_label(recv))]
      return [true, RbString.new(rb_to_s(recv))]
    when "inspect"
      if recv.is_a?(RbObject) && lookup_method_on(recv, "instance_variables_to_inspect") != nil
        list = call_method(recv, "instance_variables_to_inspect", [], RB_EMPTY_KW, nil, env)
        if list != nil && !list.is_a?(Array)
          raise_exc("TypeError", "Expected #instance_variables_to_inspect to return an Array or nil, but it returned " + class_of(list).name)
        return [true, RbString.new(recv.inspect_d(0, list))]
      return [true, RbString.new(rb_inspect(recv))]
    when "singleton_methods"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
      inherit = args.size == 0 || rb_truthy?(args[0])
      sc = recv.is_a?(RbClass) ? singleton_class_of(recv) : lookup_class(recv)
      return [true, []] if !sc.is_a?(RbClass) || sc.attached == nil
      names = []
      seen = {}
      # Stop before the first ordinary class, including its prepends.
      while sc != nil && sc.attached != nil
        chain = inherit ? sc.prepends + [sc] + sc.includes : [sc]
        chain.each ->(entry)
          sources = entry == sc ? [sc] : entry.ancestors()
          sources.each ->(mod)
            mod.methods.each ->(key, method)
              if !seen.has_key?(key)
                seen[key] = true
                if !method.undefined && method.visibility != "private"
                  names.push(@symbols.intern(key))
        break if !inherit
        sc = sc.superclass
      return [true, names]
    when "methods", "public_methods", "private_methods", "protected_methods"
      selector = nm == "methods" ? "instance_methods" : nm.slice(0, nm.size - 7) + "instance_methods"
      cls = class_of(recv)
      if recv.is_a?(RbObject) || recv.is_a?(RbModule)
        cls = singleton_class_of(recv)
      result = call_method(cls, selector, args, RB_EMPTY_KW, nil, env)
      if nm == "private_methods" && recv.is_a?(RbObject) && recv.ivars["__is_main__"] == true
        result.push(@symbols.intern("ruby2_keywords"))
      if nm != "methods" && args.size > 0 && !rb_truthy?(args[0]) && cls != class_of(recv)
        ancestor = cls.superclass
        while ancestor != nil && ancestor.attached != nil
          inherited = call_method(ancestor, selector, [false], RB_EMPTY_KW, nil, env)
          inherited.each ->(method) result.push(method) if !result.include?(method)
          ancestor = ancestor.superclass
        direct = call_method(class_of(recv), selector, args, RB_EMPTY_KW, nil, env)
        direct.each ->(method) result.push(method) if !result.include?(method)
      return [true, result]
    when "respond_to_missing?"
      return [true, false]
    when "respond_to?"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
      tn = method_name_arg(args[0], env)
      inc_all = args.size > 1 && rb_truthy?(args[1])
      found = lexical_method(recv, tn, env)
      if found != nil
        return [true, true] if !found.undefined && (found.visibility == "public" || inc_all)
      elsif @kernel_private.include?(tn) && class_of(recv).subclass_of?(@c_kernel)
        if inc_all || (recv.is_a?(RbModule) && has_builtin_method?(recv, tn))
          return [true, true]
        if tn == "select" && lookup_class(recv).subclass_of?(@c_enumerable)
          return [true, true]
        if (tn == "binding" && recv.is_a?(RbProc)) || (tn == "eval" && recv.is_a?(RbBinding))
          return [true, true]
        if recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_io) && has_builtin_method?(recv, tn)
          return [true, true]
      elsif has_builtin_method?(recv, tn)
        return [true, true]
      rm = lookup_method_on(recv, "respond_to_missing?")
      if rm != nil && !rm.undefined
        return [true, rb_truthy?(invoke_rb_method(rm, recv, [RbSym.new(tn), inc_all], RB_EMPTY_KW, nil))]
      return [true, false]
    when "method", "public_method", "singleton_method"
      raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      name = method_name_arg(args[0], env)
      method = lexical_method(recv, name, env)
      if nm == "singleton_method"
        attached = recv.is_a?(RbObject) || recv.is_a?(RbModule) ? recv.singleton_cls : @singleton_map[wvalue_bits(recv) ## int]
        own = false
        if attached != nil && method != nil
          chain = attached.ancestors()
          ai = 0
          while ai < chain.size && chain[ai] != attached.superclass
            own = true if chain[ai] == method.owner
            ai += 1
        raise_exc("NameError", "undefined singleton method " + name) if !own || method.undefined
      if method != nil && method.visibility != "public" && nm == "public_method"
        raise_exc("NameError", "method " + name + " is " + method.visibility)
      private_native = nm == "method" && @kernel_private.include?(name) && class_of(recv).subclass_of?(@c_kernel)
      if method == nil && !private_native && !has_builtin_method?(recv, name)
        fallback = lookup_method_on(recv, "respond_to_missing?")
        if fallback == nil || !rb_truthy?(invoke_rb_method(fallback, recv, [RbSym.new(name), nm == "method"], RB_EMPTY_KW, nil))
          raise_exc("NameError", "undefined method " + name + " for " + class_of(recv).name)
      return [true, method_object(@c_method, recv, name, method)]
    when "send", "__send__", "public_send"
      # Method-name coercion runs in public_send itself. Once lookup
      # succeeds the callee's frame takes its place.
      site = env.call_site
      trace_send = nm == "public_send" && site != nil
      @trace.enter(site, nm) if trace_send
      begin
        raise_exc("ArgumentError", "no method name given") if args.size == 0
        name = method_name_arg(args[0], env)
      ensure
        @trace.leave() if trace_send
      rest = args.slice(1, args.size - 1)
      return [true, public_call(recv, name, rest, kw, blk, env)] if nm == "public_send"
      return [true, call_method(recv, name, rest, kw, blk, env)]
    when "tap"
      raise_exc("LocalJumpError", "no block given (yield)") if blk == nil
      call_proc(blk, [recv])
      return [true, recv]
    when "then", "yield_self"
      return [true, blk != nil ? call_proc(blk, [recv]) : RbEnumerator.new([recv])]
    when "itself" then return [true, recv]
    when "extend"
      return [true, mixin(recv, nm, args, env)]
    when "freeze"
      attached = recv.is_a?(RbObject) || recv.is_a?(RbModule) ? recv.singleton_cls : @singleton_map[wvalue_bits(recv) ## int]
      attached.frozen = true if attached != nil
      @frozen_arrays[rb_array_key(recv)] = recv if recv.is_a?(Array)
      recv.frozen = true if recv.is_a?(RbObject) || recv.is_a?(RbModule) || recv.is_a?(RbString) || recv.is_a?(RbHash) || recv.is_a?(RbEnumerator) || recv.is_a?(RbRange) || recv.is_a?(RbRegexp)
      return [true, recv]
    when "frozen?"
      return [true, @frozen_arrays.has_key?(rb_array_key(recv))] if recv.is_a?(Array)
      return [true, recv.frozen] if recv.is_a?(RbObject) || recv.is_a?(RbModule) || recv.is_a?(RbString) || recv.is_a?(RbHash) || recv.is_a?(RbEnumerator) || recv.is_a?(RbRange) || recv.is_a?(RbRegexp)
      return [true, rb_step_number?(recv) || recv.is_a?(RbComplex) || recv.is_a?(RbSym) || recv == nil || recv == true || recv == false]
    when "<=>"
      return [false, nil] if !class_of(recv).subclass_of?(@c_object)
      same = rb_identical?(recv, args[0]) || rb_truthy?(eval_binop("==", recv, args[0], env))
      return [true, same ? 0 : nil]
    when "==="
      return [false, nil] if !class_of(recv).subclass_of?(@c_object)
      return [true, eval_case_eq(recv, args[0], env)]
    when "=="
      return [true, eval_binop("==", recv, args[0], env, true)] if rb_step_number?(recv) || recv.is_a?(RbComplex)
      return [false, nil] if recv.is_a?(RbObject) && class_of(recv).subclass_of?(@c_comparable)
      return [true, rb_eq?(recv, args[0])]
    when "!~"
      return [false, nil] if !class_of(recv).subclass_of?(@c_kernel)
      return [true, !rb_truthy?(call_method(recv, "=~", args, RB_EMPTY_KW, nil, env))]
    when "!" then return [true, !rb_truthy?(recv)]
    when "!=" then return [true, !rb_truthy?(eval_binop("==", recv, args[0], env))]
    when "eql?" then return [true, rb_eql?(recv, args[0])]
    when "equal?" then return [true, rb_identical?(recv, args[0])]
    when "hash"
      return [false, nil] if recv.is_a?(RbObject) && !lookup_class(recv).subclass_of?(@c_kernel)
      return [true, rb_hash_code(recv, nil, self, false)]
    when "autoload", "autoload?"
      return [true, @names.dispatch(autoload_scope(env), nm, args, env)]
    when "public", "private", "protected", "include", "define_method", "ruby2_keywords"
      if recv.is_a?(RbObject) && recv.ivars["__is_main__"] == true
        target = recv != @main_obj && env.def_target.is_a?(RbModule) ? env.def_target : @c_object
        return dispatch_builtin(target, nm, args, kw, blk, env)
      return [false, nil]
    else
      return [false, nil]

  # Native values such as Array have no Ruby header. Keep the receiver
  # alongside its fields to prevent identifier reuse during the VM lifetime.
  -> ivars_for(receiver, create = false)
    if receiver.is_a?(RbObject)
      obj = receiver ## RbObject
      return obj.ivars
    return receiver.ivars if rb_has_ivars?(receiver)
    key = wvalue_bits(receiver) ## int
    pair = @extra_ivars[key]
    if pair == nil
      return RB_EMPTY_KW if !create
      pair = [receiver, {}]
      @extra_ivars[key] = pair
    pair[1]

  -> read_ivar(receiver, name)
    if receiver.is_a?(RbObject)
      obj = receiver ## RbObject
      return obj.read_field(name)
    fields = ivars_for(receiver) ## hash
    fields[name]

  -> ivar_frozen?(receiver)
    if receiver.is_a?(RbObject)
      obj = receiver ## RbObject
      return obj.frozen
    receiver.unchill() if receiver.is_a?(RbString)
    rb_has_ivars?(receiver) ? receiver.frozen : dispatch_builtin(receiver, "frozen?", [], RB_EMPTY_KW, nil, nil)[1]

  -> check_ivar_write(receiver)
    frozen_error(receiver) if ivar_frozen?(receiver)

  -> frozen_error(receiver, description = nil, site = nil, env = nil)
    msg = "can't modify frozen " + class_of(receiver).name + ": " + (description == nil ? rb_inspect(receiver) : description)
    exc = RbException.new("FrozenError", msg, @constants["FrozenError"])
    exc.ivars["__receiver__"] = receiver
    @errors.attach(exc, @last_exc)
    # A direct assignment has no call frame of its own. Record the
    # offending source line before the enclosing method unwinds.
    if site != nil
      @trace.enter(site, nil, env)
      begin
        @errors.capture_trace(exc)
      ensure
        @trace.leave()
    raise RbSignal.new(:raise, nil, 0, exc)

  -> write_ivar(receiver, name, value, site = nil, env = nil, code = nil)
    if ivar_frozen?(receiver)
      scope = code != nil && env == code.def_env ? bytecode_scope(code, receiver) : env
      frozen_error(receiver, nil, site, scope)
    vars = ivars_for(receiver, true) ## hash
    vars[name] = value
    value

  -> define_attributes(owner, kind, args, env)
    reader = kind != "attr_writer"
    writer = kind == "attr_writer" || kind == "attr_accessor"
    if kind == "attr" && args.size == 2 && (args[1] == true || args[1] == false)
      builtin_warning("optional boolean argument is obsoleted", env) if @globals["$VERBOSE"] == true
      writer = args[1]
      args = [args[0]]
    out = []
    args.each ->(arg)
      text = arg.is_a?(RbSym) ? arg.name : require_string(arg, env).data
      if !rb_symbol_literal?("@" + text) || text.starts_with?("@")
        raise_exc("NameError", "invalid attribute name " + text)
      entries = []
      entries.push(make_attr_reader(text, owner)) if reader
      entries.push(make_attr_writer(text, owner)) if writer
      entries.each ->(entry)
        entry.visibility = env.visibility[0] == "module_function" ? "private" : env.visibility[0]
        entry.source_node = env.call_site
        owner.methods[entry.name] = entry
        @method_epoch += 1
        method_hook(owner, "method_added", entry.name, env)
        out.push(@symbols.intern(entry.name))
    out

  -> make_attr_reader(an, owner)
    ivar = "@" + an
    getter_fn = ->(r, aa, kk, bb)
      raise_exc("ArgumentError", "wrong number of arguments (given " + aa.size.to_s + ", expected 0)") if aa.size > 0
      read_ivar(r, ivar)
    m = RbMethod.new(an, [], nil, nil, owner, getter_fn)
    m.attr_ivar = ivar
    m

  -> make_attr_writer(an, owner)
    ivar = "@" + an
    setter_fn = ->(r, aa, kk, bb)
      raise_exc("ArgumentError", "wrong number of arguments (given " + aa.size.to_s + ", expected 1)") if aa.size != 1
      write_ivar(r, ivar, aa[0])
    m = RbMethod.new(an + "=", [[:req, nil]], nil, nil, owner, setter_fn)
    m.attr_ivar = ivar
    m

  -> random_class_method?(nm)
    nm == "new_seed" || nm == "rand" || nm == "srand" || nm == "random_number" || nm == "urandom" || nm == "bytes"

  -> io_builtin?(recv, nm)
    if recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_io)
      case nm
      when "size", "chmod", "lstat", "path", "to_path", "atime", "mtime", "ctime", "birthtime"
        return recv.klass.subclass_of?(@c_file)
      when "stat", "to_io", "getbyte", "binmode", "read", "write", "puts", "print", "printf", "close", "closed?", "fileno", "to_i", "flush", "<<", "pos", "tell", "seek", "pos=", "rewind", "gets", "readline", "lineno", "lineno=", "eof?", "eof", "sync", "sync=", "autoclose?", "autoclose=", "tty?", "isatty", "sysread", "syswrite"
        return true
    false

  -> has_builtin_method?(recv, nm)
    return true if @tracepoints.supports?(recv, nm)
    return true if recv == @c_string && nm == "try_convert"
    return true if recv == @c_converter && (nm == "search_convpath" || nm == "asciicompat_encoding")
    return true if recv.is_a?(RbObject) && recv.klass == @c_converter && RB_CONVERTER_OPS.include?(nm)
    return true if recv.is_a?(RbException) && recv.exc_class.starts_with?("Encoding::") && recv.ivars.has_key?(nm)
    if recv.is_a?(RbString)
      case nm
      when "crypt", "undump", "dedup", "upto", "each_grapheme_cluster", "grapheme_clusters", "unicode_normalize", "unicode_normalize!", "unicode_normalized?", "scrub", "scrub!", "index", "rindex", "byteindex", "byterindex", "bytesplice", "insert", "chr", "sum"
        return true
    return false if recv.is_a?(RbComplex) && RB_COMPLEX_UNDEFINED.include?(nm)
    return true if recv == @c_complex && (nm == "polar" || nm == "rect" || nm == "rectangular")
    return true if recv.is_a?(RbString) && (nm == "to_r" || nm == "to_c")
    if rb_step_number?(recv) || recv.is_a?(RbComplex) || (recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_numeric))
      return true if RB_NUMERIC_ONE.include?(nm) || RB_NUMERIC_ZERO.include?(nm)
      return true if (nm == "to_r" || nm == "to_i" || nm == "to_f" || nm == "rationalize") && (rb_step_number?(recv) || recv.is_a?(RbComplex))
    return true if recv == @coverage.mod && RB_COVERAGE_METHODS.include?(nm)
    return true if recv == @c_tungsten && bridge_method?(nm)
    return true if recv == @c_object_space && @space.extended && RB_SPACE_METHODS.include?(nm)
    return true if recv == @c_object_space && (nm == "define_finalizer" || nm == "undefine_finalizer" || nm == "each_object" || nm == "_id2ref" || nm == "garbage_collect")
    return true if recv == @space.profiler && RB_GC_PROFILER_METHODS.include?(nm)
    return true if recv == @c_gc && RB_GC_METHODS.include?(nm)
    return true if nm == "garbage_collect" && kind_of_module?(recv, @c_gc)
    if recv.is_a?(RbObject)
      return true if recv.klass == @space.weak_map && RB_WEAK_PAIRS.include?(nm)
      return true if recv.klass == @space.weak_key_map && RB_WEAK_KEYS.include?(nm)
    return true if recv == @c_data && nm == "define"
    if recv.is_a?(RbObject) && recv.time_value != nil
      case nm
      when "strftime", "iso8601", "xmlschema", "ctime", "asctime", "_dump", "year", "month", "mon", "mday", "day", "hour", "min", "sec", "yday", "wday", "nsec", "usec", "tv_sec", "tv_usec", "tv_nsec", "subsec", "zone", "utc_offset", "gmt_offset", "gmtoff", "isdst", "dst?", "utc?", "gmt?", "to_i", "to_r", "to_f", "to_a", "round", "ceil", "floor", "getutc", "getgm", "getlocal", "localtime", "gmtime", "utc", "deconstruct_keys"
        return true
    if recv.is_a?(RbClass) && recv.subclass_of?(@c_time)
      return true if nm == "_load" || nm == "at" || nm == "now" || nm == "utc" || nm == "gm" || nm == "local" || nm == "mktime"
    return true if recv.is_a?(RbObject) && recv.klass.subclass_of?(@c_stringio) && @string_streams.supports?(nm)
    return true if nm == "to_str" && recv.is_a?(RbString)
    return true if io_builtin?(recv, nm)
    return true if recv == @c_warning && (nm == "[]" || nm == "[]=" || nm == "warn")
    return true if recv.is_a?(RbModule) && (nm == "alias_method" || nm == "included_modules" || RB_MODULE_UNARY.include?(nm))
    return true if recv.is_a?(RbString) && (nm == "dump" || nm == "delete!" || nm == "tr!" || nm == "tr_s" || nm == "tr_s!" || nm == "squeeze!")
    return true if (recv == @c_random && random_class_method?(nm)) || (recv == @c_kernel && (nm == "rand" || nm == "srand"))
    return true if recv == nil && (nm == "rationalize" || nm == "to_c" || nm == "to_r" || nm == "to_a" || nm == "to_i" || nm == "to_f" || nm == "to_h")
    return lookup_class(recv).subclass_of?(@c_kernel) if nm == "hash" && recv.is_a?(RbObject)
    return true if nm == "define_singleton_method" || nm == "hash" || nm == "method" || nm == "public_method" || nm == "to_enum" || nm == "enum_for"
    return true if recv.is_a?(RbObject) && recv.klass == @c_yielder && (nm == "yield" || nm == "<<" || nm == "to_proc")
    if recv.is_a?(RbEnumerator) && builtin_arity(@c_enumerator, nm) != nil
      return recv.external? || !RB_EXTERNAL_ITERATION.include?(nm)
    return true if recv.is_a?(RbObject) && recv.klass == @c_method && (nm == "to_proc" || nm == "call" || nm == "name" || nm == "receiver" || nm == "owner")
    return true if recv == @c_process && RB_PROCESS_METHODS.include?(nm)
    return true if recv == @c_process_status && nm == "wait"
    return true if recv == @c_signal && (nm == "signame" || nm == "list" || nm == "trap")
    return true if recv == @c_kernel && @kernel_private.include?(nm) && !nm.starts_with?("initialize_") && nm != "respond_to_missing?"
    return true if nm == "__method__" || nm == "__callee__"
    return true if recv == @c_hash && (nm == "try_convert" || nm == '[]')
    return true if RB_KERNEL_PUBLIC.include?(nm) && class_of(recv).subclass_of?(@c_kernel)
    return true if nm == "class" || nm == "is_a?" || nm == "kind_of?" || nm == "instance_of?" || nm == "nil?" || nm == "to_s" || nm == "inspect" || nm == "respond_to?" || nm == "send" || nm == "public_send" || nm == "__send__" || nm == "dup" || nm == "clone" || nm == "freeze" || nm == "frozen?" || nm == "eql?" || nm == "equal?" || nm == "==" || nm == "!=" || nm == "===" || nm == "!" || nm == "object_id" || nm == "__id__" || nm == "singleton_class" || nm == "tap" || nm == "then" || nm == "yield_self" || nm == "itself" || nm == "extend" || nm == "instance_eval" || nm == "instance_exec" || nm == "instance_variables" || nm == "instance_variable_defined?" || nm == "instance_variable_get" || nm == "instance_variable_set" || nm == "remove_instance_variable"
    return true if recv.is_a?(RbBinding) && (nm == "eval" || nm == "irb")
    if recv.is_a?(RbClass)
      return false if nm == "new" && unallocatable_class?(recv)
      return true if nm == "new" || nm == "superclass" || nm == "allocate" || nm == "attached_object" || nm == "subclasses"
    if recv.is_a?(RbModule)
      return true if nm == "name" || nm == "ancestors" || nm == "include" || nm == "prepend" || nm == "include?" || nm == "attr_reader" || nm == "attr_writer" || nm == "attr_accessor" || nm == "alias_method" || nm == "define_method" || nm == "public" || nm == "private" || nm == "protected" || nm == "module_function" || nm == "const_get" || nm == "const_set" || nm == "const_defined?" || nm == "remove_const" || nm == "constants" || nm == "class_eval" || nm == "module_eval" || nm == "class_exec" || nm == "module_exec" || nm == "instance_methods" || nm == "public_instance_methods" || nm == "private_instance_methods" || nm == "protected_instance_methods" || nm == "method_defined?" || nm == "undef_method" || nm == "remove_method" || nm == "<" || nm == "<=" || nm == ">" || nm == ">=" || nm == "<=>"
      if recv == @c_file || recv == @c_file_test
        return true if nm == "expand_path" || nm == "absolute_path" || nm == "realpath" || nm == "join" || nm == "dirname" || nm == "basename" || nm == "extname" || nm == "exist?" || nm == "exists?" || nm == "file?" || nm == "directory?" || nm == "symlink?" || nm == "executable?" || nm == "executable_real?" || nm == "readable?" || nm == "writable?" || nm == "size" || nm == "size?" || nm == "read" || nm == "binread" || nm == "write" || nm == "binwrite" || nm == "delete" || nm == "unlink"
      if recv == @c_dir
        return true if nm == "pwd" || nm == "getwd" || nm == "exist?" || nm == "exists?" || nm == "entries" || nm == "children"
      if recv == @c_thread
        return true if nm == "ignore_deadlock" || nm == "ignore_deadlock=" || nm == "report_on_exception" || nm == "report_on_exception=" || nm == "current" || nm == "main" || nm == "list" || nm == "pass"
      return true if recv == @c_math && RB_MATH_FUNCTIONS.include?(nm)
      if recv == @c_json
        return true if nm == "parse" || nm == "generate" || nm == "dump"
    return true if recv.is_a?(RbString) && RB_STRING_SIGNATURES.has_key?(nm)
    if recv.is_a?(Array)
      return true if nm == "length" || nm == "size" || nm == "empty?" || nm == "push" || nm == "<<" || nm == "pop" || nm == "shift" || nm == "unshift" || nm == "first" || nm == "last" || nm == "[]" || nm == "[]=" || nm == "at" || nm == "fetch" || nm == "slice" || nm == "each" || nm == "each_with_index" || nm == "reverse_each" || nm == "map" || nm == "collect" || nm == "map!" || nm == "collect!" || nm == "select" || nm == "filter" || nm == "find_all" || nm == "reject" || nm == "find" || nm == "detect" || nm == "any?" || nm == "all?" || nm == "none?" || nm == "one?" || nm == "include?" || nm == "index" || nm == "rindex" || nm == "count" || nm == "inject" || nm == "reduce" || nm == "sum" || nm == "min" || nm == "max" || nm == "minmax" || nm == "sort" || nm == "sort!" || nm == "sort_by" || nm == "reverse" || nm == "reverse!" || nm == "uniq" || nm == "uniq!" || nm == "compact" || nm == "compact!" || nm == "flatten" || nm == "flatten!" || nm == "zip" || nm == "join" || nm == "concat" || nm == "+" || nm == "-" || nm == "*" || nm == "&" || nm == "|" || nm == "take" || nm == "drop" || nm == "delete" || nm == "delete_at" || nm == "delete_if" || nm == "keep_if" || nm == "clear" || nm == "replace" || nm == "insert" || nm == "rotate" || nm == "transpose" || nm == "product" || nm == "combination" || nm == "permutation" || nm == "group_by" || nm == "partition" || nm == "flat_map" || nm == "collect_concat" || nm == "each_slice" || nm == "each_cons" || nm == "to_a" || nm == "to_ary" || nm == "to_h" || nm == "pack" || nm == "fill" || nm == "sample" || nm == "shuffle" || nm == "assoc" || nm == "rassoc" || nm == "bsearch"
    if recv.is_a?(RbHash)
      return true if nm == "to_proc" || nm == "deconstruct_keys" || nm == "each_key" || nm == "each_value"
      return true if nm == "default" || nm == "default=" || nm == "default_proc" || nm == "default_proc="
      return true if nm == "compare_by_identity" || nm == "compare_by_identity?" || nm == "rehash"
      return true if nm == "length" || nm == "size" || nm == "empty?" || nm == "[]" || nm == "[]=" || nm == "store" || nm == "fetch" || nm == "delete" || nm == "key?" || nm == "has_key?" || nm == "include?" || nm == "member?" || nm == "value?" || nm == "has_value?" || nm == "keys" || nm == "values" || nm == "each" || nm == "each_pair" || nm == "each_key" || nm == "each_value" || nm == "map" || nm == "select" || nm == "filter" || nm == "reject" || nm == "merge" || nm == "merge!" || nm == "update" || nm == "invert" || nm == "to_a" || nm == "to_h" || nm == "to_hash" || nm == "clear" || nm == "replace" || nm == "dig" || nm == "slice" || nm == "except" || nm == "transform_keys" || nm == "transform_values" || nm == "default" || nm == "default=" || nm == "default_proc" || nm == "any?" || nm == "all?" || nm == "none?" || nm == "count" || nm == "first" || nm == "assoc" || nm == "rassoc" || nm == "flatten" || nm == "compact" || nm == "shift" || nm == "key" || nm == "values_at"
    if recv.is_a?(Integer) || recv.is_a?(Float)
      return true if nm == "+" || nm == "-" || nm == "*" || nm == "/" || nm == "%" || nm == "**" || nm == "<=>" || nm == "<" || nm == "<=" || nm == ">" || nm == ">=" || nm == "abs" || nm == "zero?" || nm == "positive?" || nm == "negative?" || nm == "to_i" || nm == "to_int" || nm == "to_f" || nm == "to_r" || nm == "to_c" || nm == "floor" || nm == "ceil" || nm == "round" || nm == "truncate" || nm == "divmod" || nm == "fdiv" || nm == "between?" || nm == "clamp" || nm == "nan?" || nm == "infinite?" || nm == "finite?" || nm == "even?" || nm == "odd?" || nm == "times" || nm == "upto" || nm == "downto" || nm == "step" || nm == "chr" || nm == "gcd" || nm == "lcm" || nm == "pow" || nm == "digits" || nm == "bit_length" || nm == "size" || nm == "next" || nm == "succ" || nm == "pred" || nm == "div" || nm == "modulo" || nm == "remainder" || nm == "integer?"
    if recv.is_a?(RbSym)
      return true if nm == "to_sym" || nm == "intern" || nm == "to_proc" || nm == "name" || nm == "id2name" || nm == "length" || nm == "size" || nm == "empty?" || nm == "upcase" || nm == "downcase" || nm == "capitalize" || nm == "swapcase" || nm == "start_with?" || nm == "end_with?" || nm == "match" || nm == "match?" || nm == "=~" || nm == "<=>" || nm == "[]" || nm == "slice"
    if recv.is_a?(RbProc)
      return true if nm == "call" || nm == "[]" || nm == "===" || nm == "yield" || nm == "arity" || nm == "lambda?" || nm == "to_proc" || nm == "curry" || nm == "parameters" || nm == "source_location" || nm == "<<" || nm == ">>"
    if recv.is_a?(RbRange)
      return true if nm == "hash" || nm == "bsearch" || nm == "overlap?" || nm == "reverse_each" || nm == "minmax" || nm == "%"
      return true if nm == "begin" || nm == "first" || nm == "end" || nm == "last" || nm == "exclude_end?" || nm == "each" || nm == "to_a" || nm == "include?" || nm == "member?" || nm == "cover?" || nm == "size" || nm == "count" || nm == "min" || nm == "max" || nm == "step" || nm == "map" || nm == "select" || nm == "reject" || nm == "any?" || nm == "all?" || nm == "inject" || nm == "reduce"
    if recv.is_a?(RbRegexp)
      return true if nm == "named_captures" || nm == "timeout" || nm == "match" || nm == "match?" || nm == "=~" || nm == "===" || nm == "source" || nm == "options" || nm == "casefold?" || nm == "names" || nm == "named_captures" || nm == "encoding"
    if recv.is_a?(RbMatchData)
      return true if nm == "match" || nm == "match_length" || nm == "deconstruct" || nm == "deconstruct_keys" || nm == "bytebegin" || nm == "byteend" || nm == "byteoffset"
      return true if nm == "[]" || nm == "to_a" || nm == "captures" || nm == "named_captures" || nm == "names" || nm == "string" || nm == "pre_match" || nm == "post_match" || nm == "begin" || nm == "end" || nm == "offset" || nm == "length" || nm == "size" || nm == "regexp" || nm == "values_at"
    if recv.is_a?(RbException)
      return true if nm == "message" || nm == "backtrace" || nm == "cause" || nm == "full_message" || nm == "exception" || nm == "set_backtrace"
    return true if recv == @c_env_obj && RB_ENV_METHODS.include?(nm)
    if class_of(recv).subclass_of?(@c_comparable)
      return true if nm == "<" || nm == "<=" || nm == ">" || nm == ">=" || nm == "==" || nm == "between?" || nm == "clamp"
    return true if (nm == "to_set" || nm == "chain" || RB_ENUM_METHODS.include?(nm)) && lookup_class(recv).subclass_of?(@c_enumerable)
    false

  -> rb_flatten_into(arr, out, depth, seen = nil)
    seen = {} if seen == nil
    oid = wvalue_bits(arr) ## int
    raise_exc("ArgumentError", "tried to flatten recursive array") if depth < 0 && seen.has_key?(oid)
    seen[oid] = true
    changed = false
    arr.each ->(x)
      sub = depth == 0 ? nil : try_array(x, @top_env)
      if sub != nil
        changed = true
        rb_flatten_into(sub, out, depth < 0 ? -1 : depth - 1, seen)
      else
        out.push(x)
    seen.delete(oid)
    changed

  -> rb_next_char(s, pos)
    pos += 1
    while pos < s.size && (s.byte_at(pos) & 0xC0) == 0x80
      pos += 1
    pos
