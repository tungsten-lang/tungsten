# Tungsten strings are immutable UTF-8 byte sequences. `size` and `length`
# report bytes; `[]` indexes Unicode code points, using direct O(1) byte access
# when the representation's ASCII bit is set. `slice(start, length)` remains a
# raw byte slice for parsers and codecs.
#
# ASCII literals ('...') accept ASCII bytes only and have no escapes or
# interpolation. They use this same String class: ASCII is a content property
# (a flag every representation carries), so ASCII-only double-quoted and
# dynamically built strings share the same fast paths.
#
# Content views, from raw to rendered:
#
#   String
#   ├─ bytes       lazy StringBytes       O(1) size/[] raw byte reads
#   ├─ codepoints  lazy StringCodepoints  streams the UTF-8 decoder
#   ├─ characters  lazy StringCharacters  single-code-point Strings
#   ├─ graphemes   lazy StringGraphemes   UAX #29 extended clusters
#   └─ lines       lazy StringLines       trailing newlines included
#
# Unicode normalization (nfc/nfd/nfkc/nfkd) implements UAX #15 over
# generated Unicode 16.0.0 tables — see scripts/gen_unicode_tables.py, which
# validates the exact algorithms against Python's unicodedata before
# emitting runtime/unicode_tables.c. Grapheme clustering implements UAX #29
# (GB1-GB13 + GB9c Indic conjuncts), validated against the full UCD
# GraphemeBreakTest.
#
# Some graphemes are composed of multiple code points, and not every code
# point is a grapheme (combining marks, ZWJ). Grapheme is derived from the
# Greek γράφω gráphō ("write"); a glyph is the visual rendering of one.
#
# This file is autoloaded for virtually every program (the 0xF9 String/Symbol
# type-class registration), so bodies here stay dependency-light: methods
# reference only the lazy-view classes and the runtime via ccall — never
# heavyweight core classes.
#
# @author Erik Peterson
+ String
  # Strings and Symbols share runtime dispatch key 0xF9. String WValues
  # already have bit 0 clear; Symbol WValues use that bit as their only type
  # distinction. This is identity for every String storage mode and the exact
  # historical Symbol -> String conversion. Rope receivers are flattened at
  # the established dispatch boundary before this body runs.
  -> to_s
    wvalue_from_bits($value & -2)

  # String modes 0..5 store their byte count directly in bits 1..3. Modes 6
  # and 7 are slab/heap strings and are only constructed for non-empty data;
  # rope receivers are flattened before String type-class dispatch. Therefore
  # mode 0 is exactly the canonical empty string (and empty symbol) encoding.
  -> empty?
    ($value & 14) == 0

  # Preserve the runtime's canonical byte-count boundary, then reproduce
  # w_int exactly. The current result is u32-sized, but the full signed-i48
  # check keeps this source body correct if String storage grows later.
  -> size
    sv = $value ## i64
    if ((sv >> 48) & 0xFFFF) == 0xFFF9
      sm = (sv >> 1) & 7
      if sm <= 5
        return wvalue_from_bits((-1_688_849_860_263_936 | sm) ## i64)
      if sm == 6
        sc = (sv >> 28) & 63
        if sc != 0
          return wvalue_from_bits((-1_688_849_860_263_936 | sc) ## i64)
    n = ccall_nobox("w_string_byte_length", self) ## i64
    if n >= -140_737_488_355_328 && n <= 140_737_488_355_327
      tag = -1_688_849_860_263_936 ## i64  # 0xFFFA000000000000
      mask = 0xFFFFFFFFFFFF ## i64
      return wvalue_from_bits((tag | (n & mask)) ## i64)
    ccall("w_int", n)

  # Keep both aliases independently dispatchable. Forwarding length to size
  # would add another public method lookup to this leaf operation.
  -> length
    sv = $value ## i64
    if ((sv >> 48) & 0xFFFF) == 0xFFF9
      sm = (sv >> 1) & 7
      if sm <= 5
        return wvalue_from_bits((-1_688_849_860_263_936 | sm) ## i64)
      if sm == 6
        sc = (sv >> 28) & 63
        if sc != 0
          return wvalue_from_bits((-1_688_849_860_263_936 | sc) ## i64)
    n = ccall_nobox("w_string_byte_length", self) ## i64
    if n >= -140_737_488_355_328 && n <= 140_737_488_355_327
      tag = -1_688_849_860_263_936 ## i64  # 0xFFFA000000000000
      mask = 0xFFFFFFFFFFFF ## i64
      return wvalue_from_bits((tag | (n & mask)) ## i64)
    ccall("w_int", n)

  -> ord
    ord_v = ($value & -2) ## i64
    ord_mode = (ord_v >> 1) & 7
    if ord_mode == 0
      return 0
    tag = -1_688_849_860_263_936 ## i64  # 0xFFFA000000000000
    if ord_mode <= 5
      ord_b0 = (ord_v >> 4) & 0xFF
      ord_cp = ord_b0
      if ord_b0 >= 128
        if ord_b0 < 224
          ord_cp = (ord_b0 & 31) << 6
          if ord_mode > 1
            ord_cp = ord_cp | (((ord_v >> 12) & 0xFF) & 63)
        elsif ord_b0 < 240
          ord_cp = (ord_b0 & 15) << 12
          if ord_mode > 1
            ord_cp = ord_cp | ((((ord_v >> 12) & 0xFF) & 63) << 6)
            if ord_mode > 2
              ord_cp = ord_cp | (((ord_v >> 20) & 0xFF) & 63)
        else
          ord_cp = (ord_b0 & 7) << 18
          if ord_mode > 1
            ord_cp = ord_cp | ((((ord_v >> 12) & 0xFF) & 63) << 12)
            if ord_mode > 2
              ord_cp = ord_cp | ((((ord_v >> 20) & 0xFF) & 63) << 6)
              if ord_mode > 3
                ord_cp = ord_cp | (((ord_v >> 28) & 0xFF) & 63)
      return wvalue_from_bits((tag | ord_cp) ## i64)
    ord_n = ccall_nobox("w_string_byte_length", self) ## i64
    if ord_n == 0
      return 0
    ord_p = ccall_nobox("w_string_data_ptr", self) ## i64
    ord_b0 = raw_load_u8(ord_p, 0) ## i64
    ord_cp = ord_b0
    if ord_b0 >= 128
      if ord_b0 < 224
        ord_cp = (ord_b0 & 31) << 6
        if ord_n > 1
          ord_cp = ord_cp | ((raw_load_u8(ord_p, 1) ## i64) & 63)
      elsif ord_b0 < 240
        ord_cp = (ord_b0 & 15) << 12
        if ord_n > 1
          ord_cp = ord_cp | (((raw_load_u8(ord_p, 1) ## i64) & 63) << 6)
          if ord_n > 2
            ord_cp = ord_cp | ((raw_load_u8(ord_p, 2) ## i64) & 63)
      else
        ord_cp = (ord_b0 & 7) << 18
        if ord_n > 1
          ord_cp = ord_cp | (((raw_load_u8(ord_p, 1) ## i64) & 63) << 12)
          if ord_n > 2
            ord_cp = ord_cp | (((raw_load_u8(ord_p, 2) ## i64) & 63) << 6)
            if ord_n > 3
              ord_cp = ord_cp | ((raw_load_u8(ord_p, 3) ## i64) & 63)
    wvalue_from_bits((tag | ord_cp) ## i64)

  -> starts_with?(prefix)
    if ((prefix$value >> 48) & 0xFFFF) != 0xFFF9
      if type(prefix) == "Regex"
        return prefix.starts_with?(self)
      prefix = ccall("w_text_argument", prefix)
    sw_v = ($value & -2) ## i64
    sw_pv = (prefix$value & -2) ## i64
    sw_pmode = (sw_pv >> 1) & 7
    if sw_pmode == 0
      return true
    sw_mode = (sw_v >> 1) & 7
    if sw_mode <= 5
      if sw_pmode > sw_mode
        return false
      sw_mask = (1 << (8 * sw_pmode)) - 1
      return (((sw_v ^ sw_pv) >> 4) & sw_mask) == 0
    sw_n = ccall_nobox("w_string_byte_length", self) ## i64
    if sw_pmode <= 5
      if sw_pmode > sw_n
        return false
      sw_p = ccall_nobox("w_string_data_ptr", self) ## i64
      sw_i = 0 ## i64
      while sw_i < sw_pmode
        if (raw_load_u8(sw_p, sw_i) ## i64) != ((sw_pv >> (4 + 8 * sw_i)) & 0xFF)
          return false
        sw_i = sw_i + 1
      return true
    sw_pn = ccall_nobox("w_string_byte_length", prefix) ## i64
    if sw_pn > sw_n
      return false
    sw_p = ccall_nobox("w_string_data_ptr", self) ## i64
    sw_pp = ccall_nobox("w_string_data_ptr", prefix) ## i64
    sw_i = 0 ## i64
    while sw_i + 3 < sw_pn
      if raw_load_u8(sw_p, sw_i) != raw_load_u8(sw_pp, sw_i) || raw_load_u8(sw_p, sw_i + 1) != raw_load_u8(sw_pp, sw_i + 1) || raw_load_u8(sw_p, sw_i + 2) != raw_load_u8(sw_pp, sw_i + 2) || raw_load_u8(sw_p, sw_i + 3) != raw_load_u8(sw_pp, sw_i + 3)
        return false
      sw_i = sw_i + 4
    while sw_i < sw_pn
      if raw_load_u8(sw_p, sw_i) != raw_load_u8(sw_pp, sw_i)
        return false
      sw_i = sw_i + 1
    true

  -> ends_with?(suffix)
    if ((suffix$value >> 48) & 0xFFFF) != 0xFFF9
      suffix = ccall("w_text_argument", suffix)
    ew_v = ($value & -2) ## i64
    ew_sv = (suffix$value & -2) ## i64
    ew_smode = (ew_sv >> 1) & 7
    if ew_smode == 0
      return true
    ew_mode = (ew_v >> 1) & 7
    if ew_mode <= 5
      if ew_smode > ew_mode
        return false
      ew_mask = ((1 << (8 * ew_smode)) - 1) ## i64
      ew_sh = (4 + 8 * (ew_mode - ew_smode)) ## i64
      return (((ew_v >> ew_sh) ^ (ew_sv >> 4)) & ew_mask) == 0
    ew_n = ccall_nobox("w_string_byte_length", self) ## i64
    if ew_smode <= 5
      if ew_smode > ew_n
        return false
      ew_p = ccall_nobox("w_string_data_ptr", self) ## i64
      ew_off = ew_n - ew_smode
      ew_i = 0
      while ew_i < ew_smode
        if (raw_load_u8(ew_p, ew_off + ew_i) ## i64) != ((ew_sv >> (4 + 8 * ew_i)) & 0xFF)
          return false
        ew_i += 1
      return true
    ew_sn = ccall_nobox("w_string_byte_length", suffix) ## i64
    if ew_sn > ew_n
      return false
    ew_p = ccall_nobox("w_string_data_ptr", self) ## i64
    ew_sp = ccall_nobox("w_string_data_ptr", suffix) ## i64
    ew_off = ew_n - ew_sn
    ew_i = 0
    while ew_i < ew_sn
      if raw_load_u8(ew_p, ew_off + ew_i) != raw_load_u8(ew_sp, ew_i)
        return false
      ew_i += 1
    true

  # ASCII case transforms, ported from the former runtime IC handlers.
  # Inline-mode receivers (modes 0..5: length in bits 1..3, byte i at bits
  # 4+8i) transform entirely in registers — no allocation at all, where the
  # C handler malloc'd even for "a". Slab/heap receivers walk the raw bytes
  # into one u8[n+1] buffer whose storage the result String then steals
  # (w_string_take_byte_array), matching the C handler's single-buffer
  # cost. Multibyte UTF-8 (bytes >= 0x80) passes through untouched, and a
  # Symbol receiver yields a String (bit 0 cleared), byte-identical to the
  # former C loops.
  -> swapcase
    sw_v = ($value & -2) ## i64
    sw_mode = (sw_v >> 1) & 7
    if sw_mode <= 5
      sw_i = 0
      while sw_i < sw_mode
        sw_sh = 4 + 8 * sw_i
        sw_b = (sw_v >> sw_sh) & 0xFF
        if (sw_b >= 97 && sw_b <= 122) || (sw_b >= 65 && sw_b <= 90)
          sw_v = sw_v ^ (32 << sw_sh)
        sw_i += 1
      return wvalue_from_bits(sw_v)
    ccall("w_string_take_byte_array", self, -3)

  # First byte upcased, every later byte downcased — the former C handler's
  # exact ASCII semantics ("hello World" -> "Hello world").
  -> capitalize
    cp_v = ($value & -2) ## i64
    cp_mode = (cp_v >> 1) & 7
    if cp_mode <= 5
      cp_i = 0
      while cp_i < cp_mode
        cp_sh = 4 + 8 * cp_i
        cp_b = (cp_v >> cp_sh) & 0xFF
        if cp_i == 0 && cp_b >= 97 && cp_b <= 122
          cp_v = cp_v ^ (32 << cp_sh)
        elsif cp_i > 0 && cp_b >= 65 && cp_b <= 90
          cp_v = cp_v ^ (32 << cp_sh)
        cp_i += 1
      return wvalue_from_bits(cp_v)
    ccall("w_string_take_byte_array", self, -4)

  # Reverse by CODEPOINT (multibyte UTF-8 sequences keep their byte order),
  # ported from the former C IC handler. Inline receivers (<= 5 bytes)
  # rebuild the reversed payload directly in $value bits — no allocation;
  # slab/heap receivers walk raw bytes into one u8[n+1] buffer the result
  # steals. The lead byte gives each codepoint's length (0xF0+ = 4, 0xE0+ =
  # 3, 0xC0+ = 2, else 1), clamped to the remaining bytes exactly as the C
  # loop did, so malformed tails degrade identically.
  -> reverse
    rv_v = ($value & -2) ## i64
    rv_mode = (rv_v >> 1) & 7
    if rv_mode <= 5
      rv_res = 0 ## i64
      rv_i = 0
      rv_w = rv_mode
      while rv_i < rv_mode
        rv_b0 = (rv_v >> (4 + 8 * rv_i)) & 0xFF
        rv_clen = 1
        if rv_b0 >= 240
          rv_clen = 4
        elsif rv_b0 >= 224
          rv_clen = 3
        elsif rv_b0 >= 192
          rv_clen = 2
        if rv_clen > rv_mode - rv_i
          rv_clen = rv_mode - rv_i
        rv_w -= rv_clen
        rv_k = 0
        while rv_k < rv_clen
          rv_byte = (rv_v >> (4 + 8 * (rv_i + rv_k))) & 0xFF
          rv_res = rv_res | (rv_byte << (4 + 8 * (rv_w + rv_k)))
          rv_k += 1
        rv_i += rv_clen
      rv_base = (rv_v & -281474976710641) ## i64  # keep tag(48-63) + low nibble(0-3), clear payload
      return wvalue_from_bits((rv_base | rv_res) ## i64)
    # Slab/heap: delegate the codepoint walk to C, which reverses on a single
    # malloc + intern. Building a Tungsten u8[] here would add a WArray-header
    # allocation per call that pushes long strings over budget vs the former
    # handler; the inline fast path above already wins the common short case.
    ccall("w_string_reverse", self)

  # Split into an Array of single-codepoint Strings, ported from the former C
  # IC handler. Each codepoint is at most 4 bytes, so every element is built
  # directly as an inline-mode String in register bits (tag 0xFFF9 | len<<1 |
  # bytes) — no per-character heap allocation, where the C handler called
  # w_string per char. Source bytes come through one borrowed u8[] view
  # (w_string_bytes_view; inline receivers get an owned copy). Lead byte gives
  -> chars
    ccall("w_string_chars", self)

  # Lazy byte view: construction is O(1) and copies nothing. StringBytes is
  # an indexed Enumerable (`size`/`[]` are O(1) reads via byte_at), so
  # subscripting callers keep Array-shaped access without materializing an
  # Array; use to_a for a concrete Array. Multibyte UTF-8 yields its
  # individual bytes.
  -> bytes
    StringBytes.new(self)

  # Eager Array of raw byte values — StringBytes#to_a's native materializer
  # (the pre-view `bytes` body). Inline receivers (<= 5 bytes) read straight
  # from $value bits; slab/heap read through the raw data pointer. Each byte
  # pushes as an immediate Int.
  -> __bytes_array
    by_v = ($value & -2) ## i64
    by_mode = (by_v >> 1) & 7
    out = []
    if by_mode <= 5
      by_i = 0
      while by_i < by_mode
        out.push((by_v >> (4 + 8 * by_i)) & 0xFF)
        by_i += 1
      return out
    by_n = ccall_nobox("w_string_byte_length", self) ## i64
    by_p = ccall_nobox("w_string_data_ptr", self) ## i64
    by_i = 0
    while by_i < by_n
      out.push(raw_load_u8(by_p, by_i))
      by_i += 1
    out

  # Lazy code-point view (Ints). Streaming Enumerable: combinators consume
  # the UTF-8 decoder on demand; to_a materializes.
  -> codepoints
    StringCodepoints.new(self)

  # Lazy single-code-point String view. Streaming Enumerable; the eager
  # `chars` above remains for callers that want a concrete Array in one call.
  -> characters
    StringCharacters.new(self)

  # ASCII uppercase (a-z -> A-Z); bytes >= 0x80 pass through, so multibyte
  # UTF-8 is unchanged — the former C handler's w_string_ascii_case(_, 1)
  # semantics. Inline receivers flip case bits in $value (zero alloc); slab/
  # heap transform into one u8[n+1] buffer the result steals. Same shape as
  # swapcase, one-directional.
  -> upcase
    uc_v = ($value & -2) ## i64
    uc_mode = (uc_v >> 1) & 7
    if uc_mode <= 5
      uc_i = 0
      while uc_i < uc_mode
        uc_sh = 4 + 8 * uc_i
        uc_b = (uc_v >> uc_sh) & 0xFF
        if uc_b >= 97 && uc_b <= 122
          uc_v = uc_v ^ (32 << uc_sh)
        uc_i += 1
      return wvalue_from_bits(uc_v)
    ccall("w_string_take_byte_array", self, -1)

  # ASCII lowercase (A-Z -> a-z); mirror of upcase.
  -> downcase
    dc_v = ($value & -2) ## i64
    dc_mode = (dc_v >> 1) & 7
    if dc_mode <= 5
      dc_i = 0
      while dc_i < dc_mode
        dc_sh = 4 + 8 * dc_i
        dc_b = (dc_v >> dc_sh) & 0xFF
        if dc_b >= 65 && dc_b <= 90
          dc_v = dc_v ^ (32 << dc_sh)
        dc_i += 1
      return wvalue_from_bits(dc_v)
    ccall("w_string_take_byte_array", self, -2)

  # Padding / alignment. Width is measured in BYTES (like size), so these
  # align ASCII exactly — the dominant use (tables, columns, CLI output). A
  # multi-byte `pad` is repeated and then cut to the fill width, or shorter
  # where that would split a character, and
  # a receiver already at/over `width` is returned unchanged (Ruby semantics).
  -> __cut_at_character(bytes)
    cc_n = bytes
    while cc_n > 0 && cc_n < size && (byte_at(cc_n) & 0xC0) == 0x80
      cc_n -= 1
    slice(0, cc_n)

  -> lpad(width, pad = " ")
    pl_n = size
    if pl_n >= width
      return to_s
    pl_need = width - pl_n
    pl_pn = pad.size
    if pl_pn == 1
      return (pad * pl_need) + to_s
    pl_reps = (pl_need + pl_pn - 1) / pl_pn
    pl_fill = (pad * pl_reps).__cut_at_character(pl_need)
    pl_fill + to_s

  -> rpad(width, pad = " ")
    pr_n = size
    if pr_n >= width
      return to_s
    pr_need = width - pr_n
    pr_pn = pad.size
    if pr_pn == 1
      return to_s + (pad * pr_need)
    pr_reps = (pr_need + pr_pn - 1) / pr_pn
    pr_fill = (pad * pr_reps).__cut_at_character(pr_need)
    to_s + pr_fill

  # Ruby aliases: ljust pads on the right, rjust on the left.
  -> ljust(width, pad = " ")
    rpad(width, pad)

  -> rjust(width, pad = " ")
    lpad(width, pad)

  # Center within `width`; when the total padding is odd the extra byte goes
  # on the right, matching Ruby String#center.
  -> center(width, pad = " ")
    ce_n = size
    if ce_n >= width
      return to_s
    ce_total = width - ce_n
    ce_left = ce_total / 2
    ce_right = ce_total - ce_left
    ce_pn = pad.size
    if ce_pn == 1
      ce_rf = pad * ce_right
      if ce_left == 0
        return to_s + ce_rf
      ce_lf = ce_left == ce_right ? ce_rf : (pad * ce_left)
      return ce_lf + to_s + ce_rf
    ce_rreps = (ce_right + ce_pn - 1) / ce_pn
    ce_rf = (pad * ce_rreps).__cut_at_character(ce_right)
    if ce_left == 0
      return to_s + ce_rf
    ce_lf = ce_left == ce_right ? ce_rf : ce_rf.__cut_at_character(ce_left)
    ce_lf + to_s + ce_rf

  # Remove every character that appears in `set` (Ruby String#delete). `set`
  # is a character SET, not a substring — "hello".delete("lo") -> "he".
  # Codepoint-based, with a fast byte path when both strings are ASCII.
  -> delete(set)
    set = ccall("w_text_argument", set)
    if ascii? && set.ascii?
      return ccall("w_string_from_codes", self, set, -1)
    del_buf = StringBuffer(size)
    self.each_character -> (c)
      if !set.include?(c)
        del_buf << c
    del_buf.to_s

  # Collapse runs of the same character to one (Ruby String#squeeze):
  # "aaabbbcc" -> "abc".
  -> squeeze
    if ascii?
      return ccall("w_string_take_byte_array", self, -5)
    sq_buf = StringBuffer(size)
    sq_prev_c = nil
    self.each_character -> (c)
      if c != sq_prev_c
        sq_buf << c
      sq_prev_c = c
    sq_buf.to_s

  # Squeeze only runs of characters that appear in `set`
  # ("aaabbb".squeeze("a") -> "abbb").
  -> squeeze(set)
    set = ccall("w_text_argument", set)
    if ascii? && set.ascii?
      return ccall("w_string_from_codes", self, set, -2)
    sqs_buf = StringBuffer(size)
    sqs_prev_c = nil
    self.each_character -> (c)
      if !(c == sqs_prev_c && set.include?(c))
        sqs_buf << c
      sqs_prev_c = c
    sqs_buf.to_s

  # Translate characters: each character in `from` maps to the one at the same
  # position in `to`; a shorter `to` repeats its last character, an empty `to`
  # deletes (Ruby String#tr). Literal character lists only — the range (a-z)
  # and negation (^x) shorthands are not yet supported.
  -> tr(from, to)
    from = ccall("w_text_argument", from)
    to = ccall("w_text_argument", to)
    if ascii? && from.ascii? && to.ascii?
      return ccall("w_string_from_codes", self, from, to)
    tr_from = from.chars
    tr_to = to.chars
    tr_from_n = tr_from.size
    tr_to_n = tr_to.size
    tr_buf = StringBuffer(size)
    self.each_character -> (c)
      tr_idx = -1
      tr_fi = 0
      while tr_fi < tr_from_n
        if tr_from[tr_fi] == c
          tr_idx = tr_fi
          tr_fi = tr_from_n
        else
          tr_fi += 1
      if tr_idx < 0
        tr_buf << c
      elsif tr_to_n > 0
        tr_ti = tr_idx
        if tr_ti >= tr_to_n
          tr_ti = tr_to_n - 1
        tr_buf << tr_to[tr_ti]
    tr_buf.to_s

  # True when every byte is ASCII (< 0x80). Inline receivers derive it from
  # the payload high bits in-register (bits 11/19/27/35/43); slab, heap, and
  # rope representations carry a stored ASCII flag maintained by the runtime
  # constructors, read through one ccall.
  -> ascii?
    as_v = ($value & -2) ## i64
    as_mode = (as_v >> 1) & 7
    if as_mode <= 5
      return (as_v & 0x0000080808080800) == 0
    ccall_nobox("w_string_is_ascii", self) == 1

  # True for the empty string or all-ASCII-whitespace content (space and
  # \t \n \v \f \r, bytes 9-13). Any other byte — multibyte UTF-8 included —
  # is not blank.
  -> blank?
    bl_v = ($value & -2) ## i64
    bl_mode = (bl_v >> 1) & 7
    if bl_mode <= 5
      bl_i = 0
      while bl_i < bl_mode
        bl_b = (bl_v >> (4 + 8 * bl_i)) & 0xFF
        if bl_b != 32 && (bl_b < 9 || bl_b > 13)
          return false
        bl_i += 1
      return true
    bl_n = ccall_nobox("w_string_byte_length", self) ## i64
    bl_p = ccall_nobox("w_string_data_ptr", self) ## i64
    bl_i = 0
    while bl_i < bl_n
      bl_b = raw_load_u8(bl_p, bl_i) ## i64
      if bl_b != 32 && (bl_b < 9 || bl_b > 13)
        return false
      bl_i += 1
    true

  # O(1) byte accessor: the byte value (Int 0-255) at a byte offset, or nil
  # out of bounds. Negative indices count from the end. Bytes, not code
  # points — `[]` is the code-point subscript.
  -> byte_at(index)
    ba_v = ($value & -2) ## i64
    ba_mode = (ba_v >> 1) & 7
    ba_i = index
    if ba_mode <= 5
      if ba_i < 0
        ba_i += ba_mode
      if ba_i < 0 || ba_i >= ba_mode
        return nil
      # a typed shift count: mixing the raw bits with the boxed index boxed
      # ba_v itself (a BigInt per call)
      ba_sh = (4 + 8 * ba_i) ## i64
      return (ba_v >> ba_sh) & 0xFF
    ba_n = ccall_nobox("w_string_byte_length", self) ## i64
    if ba_i < 0
      ba_i += ba_n
    if ba_i < 0 || ba_i >= ba_n
      return nil
    ba_p = ccall_nobox("w_string_data_ptr", self) ## i64
    raw_load_u8(ba_p, ba_i)

  # Yield each byte (Int 0-255) in order; returns self. Without a block,
  # returns the lazy StringBytes view. Inline receivers read straight from
  # $value bits; slab/heap receivers stream through the raw data pointer.
  -> each_byte(&block)
    if !block?
      return StringBytes.new(self)
    eb_v = ($value & -2) ## i64
    eb_mode = (eb_v >> 1) & 7
    if eb_mode <= 5
      eb_i = 0
      while eb_i < eb_mode
        block((eb_v >> (4 + 8 * eb_i)) & 0xFF)
        eb_i += 1
      return self
    eb_n = ccall_nobox("w_string_byte_length", self) ## i64
    eb_p = ccall_nobox("w_string_data_ptr", self) ## i64
    eb_i = 0
    while eb_i < eb_n
      block(raw_load_u8(eb_p, eb_i))
      eb_i += 1
    self

  # Yield each Unicode code point (Int) in order; returns self. Without a
  # block, returns the lazy StringCodepoints view. The lead byte gives each
  # sequence's length (0xF0+ = 4, 0xE0+ = 3, 0xC0+ = 2, else 1), clamped to
  # the remaining bytes, so malformed tails degrade exactly like the
  # runtime's other UTF-8 walkers (see reverse).
  -> each_codepoint(&block)
    if !block?
      return StringCodepoints.new(self)
    ecp_v = ($value & -2) ## i64
    ecp_mode = (ecp_v >> 1) & 7
    if ecp_mode <= 5
      ecp_i = 0
      while ecp_i < ecp_mode
        ecp_b0 = (ecp_v >> (4 + 8 * ecp_i)) & 0xFF
        ecp_len = 1
        ecp_cp = ecp_b0
        if ecp_b0 >= 240
          ecp_len = 4
          ecp_cp = ecp_b0 & 7
        elsif ecp_b0 >= 224
          ecp_len = 3
          ecp_cp = ecp_b0 & 15
        elsif ecp_b0 >= 192
          ecp_len = 2
          ecp_cp = ecp_b0 & 31
        if ecp_len > ecp_mode - ecp_i
          ecp_len = ecp_mode - ecp_i
        ecp_k = 1
        while ecp_k < ecp_len
          ecp_cp = (ecp_cp << 6) | (((ecp_v >> (4 + 8 * (ecp_i + ecp_k))) & 0xFF) & 63)
          ecp_k += 1
        block(ecp_cp)
        ecp_i += ecp_len
      return self
    ecp_n = ccall_nobox("w_string_byte_length", self) ## i64
    ecp_p = ccall_nobox("w_string_data_ptr", self) ## i64
    if ccall_nobox("w_string_is_ascii", self) == 1
      ecp_i = 0
      while ecp_i < ecp_n
        block(raw_load_u8(ecp_p, ecp_i))
        ecp_i += 1
      return self
    ecp_i = 0
    while ecp_i < ecp_n
      ecp_b0 = raw_load_u8(ecp_p, ecp_i) ## i64
      ecp_len = 1
      ecp_cp = ecp_b0
      if ecp_b0 >= 240
        ecp_len = 4
        ecp_cp = ecp_b0 & 7
      elsif ecp_b0 >= 224
        ecp_len = 3
        ecp_cp = ecp_b0 & 15
      elsif ecp_b0 >= 192
        ecp_len = 2
        ecp_cp = ecp_b0 & 31
      if ecp_len > ecp_n - ecp_i
        ecp_len = ecp_n - ecp_i
      ecp_k = 1
      while ecp_k < ecp_len
        ecp_cp = (ecp_cp << 6) | ((raw_load_u8(ecp_p, ecp_i + ecp_k) ## i64) & 63)
        ecp_k += 1
      block(ecp_cp)
      ecp_i += ecp_len
    self

  # Yield each line in order, TRAILING NEWLINE INCLUDED (Ruby String#lines
  # semantics); a final unterminated line is yielded as-is. Returns self.
  # Without a block, returns the lazy StringLines view.
  -> each_line(&block)
    if !block?
      return StringLines.new(self)
    el_n = ccall_nobox("w_string_byte_length", self) ## i64
    el_start = 0
    while el_start < el_n
      el_nl = self.index("\n", el_start)
      if el_nl == nil
        block(self.slice(el_start, el_n - el_start))
        return self
      block(self.slice(el_start, el_nl - el_start + 1))
      el_start = el_nl + 1
    self

  # Eager Array of lines (trailing newlines included).
  -> lines
    ln_out = []
    self.each_line -> (l)
      ln_out.push(l)
    ln_out

  # Substring containment — the scaffold's alias for include?, kept as a
  # direct IC hop.
  -> contains?(sub)
    include?(sub)

  # Non-overlapping substring occurrence count.
  -> count(sub)
    ccall("w_string_count", self, sub)

  # Levenshtein edit distance between self and other, by code point.
  -> levenshtein(other)
    ccall("w_string_from_codes", self, other, -3)

  # Yield each character (a single-code-point String) in order; returns
  # self. Without a block, returns the lazy StringCharacters view. Each
  # character is 1..4 bytes and is constructed directly as an inline-mode
  # String in register bits without slice allocations.
  -> each_character(&block)
    if !block?
      return StringCharacters.new(self)
    ech_tag = -1_970_324_836_974_592 ## i64
    ech_v = ($value & -2) ## i64
    ech_mode = (ech_v >> 1) & 7
    if ech_mode <= 5
      ech_i = 0
      while ech_i < ech_mode
        ech_b0 = (ech_v >> (4 + 8 * ech_i)) & 0xFF
        ech_len = 1
        if ech_b0 >= 240
          ech_len = 4
        elsif ech_b0 >= 224
          ech_len = 3
        elsif ech_b0 >= 192
          ech_len = 2
        if ech_len > ech_mode - ech_i
          ech_len = ech_mode - ech_i
        ech_pay = 0 ## i64
        ech_k = 0
        while ech_k < ech_len
          ech_pay = ech_pay | (((ech_v >> (4 + 8 * (ech_i + ech_k))) & 0xFF) << (4 + 8 * ech_k))
          ech_k += 1
        block(wvalue_from_bits((ech_tag | (ech_len << 1) | ech_pay) ## i64))
        ech_i += ech_len
      return self
    ech_n = ccall_nobox("w_string_byte_length", self) ## i64
    ech_p = ccall_nobox("w_string_data_ptr", self) ## i64
    if ccall_nobox("w_string_is_ascii", self) == 1
      ech_base1 = (ech_tag | 2) ## i64
      ech_i = 0
      while ech_i < ech_n
        ech_b0 = raw_load_u8(ech_p, ech_i) ## i64
        block(wvalue_from_bits((ech_base1 | (ech_b0 << 4)) ## i64))
        ech_i += 1
      return self
    ech_i = 0
    while ech_i < ech_n
      ech_b0 = raw_load_u8(ech_p, ech_i) ## i64
      ech_len = 1
      if ech_b0 >= 240
        ech_len = 4
      elsif ech_b0 >= 224
        ech_len = 3
      elsif ech_b0 >= 192
        ech_len = 2
      if ech_len > ech_n - ech_i
        ech_len = ech_n - ech_i
      ech_pay = (ech_b0 << 4) ## i64
      ech_k = 1
      while ech_k < ech_len
        ech_bk = raw_load_u8(ech_p, ech_i + ech_k) ## i64
        ech_pay = ech_pay | (ech_bk << (4 + 8 * ech_k))
        ech_k += 1
      block(wvalue_from_bits((ech_tag | (ech_len << 1) | ech_pay) ## i64))
      ech_i += ech_len
    self

  # ---- Unicode normalization (UAX #15) --------------------------------

  # Canonical composition. ASCII receivers (flag-checked in the runtime)
  # and invalid UTF-8 return identity. When `version` (or active `Unicode.version`)
  # is older than 16.0.0, delegates to `Unicode.normalize` for exact historical
  # UAX #15 rules.
  -> nfc(version = nil)
    if version != nil
      return Unicode.normalize(self, :nfc, version)
    nf_form = 0 ## i64
    ccall("w_string_normalize", self, nf_form)

  # Canonical decomposition.
  -> nfd(version = nil)
    if version != nil
      return Unicode.normalize(self, :nfd, version)
    nf_form = 1 ## i64
    ccall("w_string_normalize", self, nf_form)

  # Compatibility composition.
  -> nfkc(version = nil)
    if version != nil
      return Unicode.normalize(self, :nfkc, version)
    nf_form = 2 ## i64
    ccall("w_string_normalize", self, nf_form)

  # Compatibility decomposition.
  -> nfkd(version = nil)
    if version != nil
      return Unicode.normalize(self, :nfkd, version)
    nf_form = 3 ## i64
    ccall("w_string_normalize", self, nf_form)

  # NFKC_Casefold (UAX #44 / D147 caseless identifier matching).
  -> nfkc_casefold(version = nil)
    Unicode.normalize(self, :nfkc_casefold, version)

  -> normalize(form = :c, version: nil)
    if version != nil
      return Unicode.normalize(self, form, version)
    case form
    when :c, :nfc
      nfc
    when :d, :nfd
      nfd
    when :kc, :nfkc
      nfkc
    when :kd, :nfkd
      nfkd
    when :nfkc_casefold, :kc_cf
      Unicode.normalize(self, :nfkc_casefold, nil)
    else
      Unicode.normalize(self, form, nil)

  -> normalized?(form = :c, version: nil)
    self == self.normalize(form, version: version)

  # Verify all code points are assigned in `version` (or active `Unicode.version`)
  # and return canonical NFC form.
  -> canonicalize(version = nil)
    Unicode.canonicalize(self, version)

  # Canonical equivalence: equal after NFC. `==` stays exact byte equality.
  -> canonically_equivalent?(other, version: nil)
    if version != nil
      return Unicode.canonically_equivalent?(self, other, version)
    nfc == other.nfc

  -> compat_equivalent?(other, version: nil)
    Unicode.compat_equivalent?(self, other, version)

  # UAX #15 §13 Stream-Safe Text Format (inserts U+034F CGJ after 30 non-starters).
  -> stream_safe(version = nil)
    Unicode.stream_safe(self, version)

  # Verify UTF-8 well-formedness and repertoire assignment for `version`.
  -> valid_unicode?(version = nil)
    Unicode.valid?(self, version)

  -> verify_unicode!(version = nil)
    Unicode.verify!(self, version)

  # Full Unicode case mapping & case folding (Unicode Standard §3.13, D144-D147).
  -> casefold
    Unicode.casefold(self)

  -> caseless_equal?(other, mode = :default, version: nil)
    Unicode.caseless_equal?(self, other, mode, version)

  # Case-insensitive comparison (Ruby `String#casecmp`, Unicode-aware via
  # `Unicode.casefold`). Returns `-1`, `0`, `1`, or `nil` if `other` is not
  # a String or Symbol.
  -> casecmp(other)
    cc_t = type(other)
    if cc_t != "String" && cc_t != "Symbol"
      return nil
    cc_a = Unicode.casefold(self)
    cc_b = Unicode.casefold(other.to_s())
    if cc_a < cc_b
      return -1
    if cc_a > cc_b
      return 1
    0

  # Unicode case-insensitive equality (`true`, `false`, or `nil` if `other`
  # is not a String or Symbol; Ruby `String#casecmp?` / D145 canonical caseless).
  -> casecmp?(other)
    ccq_t = type(other)
    if ccq_t != "String" && ccq_t != "Symbol"
      return nil
    Unicode.caseless_equal?(self, other.to_s(), :canonical)

  # Comparable range check: true when `min_val <= self && self <= max_val`.
  -> between?(min_val, max_val)
    bw_s = self.to_s()
    bw_s >= min_val.to_s() && bw_s <= max_val.to_s()

  # Clamp `self` to `[min_val, max_val]`.
  -> clamp(min_val, max_val)
    cl_s = self.to_s()
    cl_lo = min_val.to_s()
    cl_hi = max_val.to_s()
    if cl_lo > cl_hi
      raise ArgumentError.new("min argument must be smaller than or equal to max argument")
    if cl_s < cl_lo
      return cl_lo
    if cl_s > cl_hi
      return cl_hi
    cl_s

  -> unicode_upcase
    Unicode.upcase(self)

  -> unicode_downcase
    Unicode.downcase(self)

  -> unicode_titlecase
    Unicode.titlecase(self)

  # UAX #11 East Asian Width terminal column width.
  -> display_width(ambiguous = 1)
    Unicode.display_width(self, ambiguous)

  # UAX #9 Bidirectional Algorithm & UTS #39 Bidi security.
  -> bidi_direction
    Unicode.bidi_direction(self)

  -> bidi_safe?
    Unicode.bidi_safe?(self)

  # UAX #24 Script Property & UTS #39 mixed-script and confusable detection.
  -> scripts
    Unicode.scripts(self)

  -> mixed_script?
    Unicode.mixed_script?(self)

  -> confusable_skeleton
    Unicode.confusable_skeleton(self)

  -> confusable?(other)
    Unicode.confusable?(self, other)

  # UAX #29 Word & Sentence Segmentation, UAX #14 Line Breaking, UAX #31 Identifiers.
  -> words
    Unicode.words(self)

  -> unicode_words
    Unicode.words(self)

  -> sentences
    Unicode.sentences(self)

  -> line_breaks
    Unicode.line_breaks(self)

  -> valid_identifier?(version = nil)
    Unicode.valid_identifier?(self, version)

  # Underlying string encoding. Tungsten strings are always UTF-8 (with
  # single-quoted '...' ASCII literals sharing the same String class and the
  # runtime ASCII content flag).
  -> encoding
    "UTF-8"

  # Encode this String into a new ByteArray in the target encoding.
  -> encode(encoding = :utf8)
    en_n = self.size
    en_raw = ByteArray.new(en_n)
    en_i = 0
    while en_i < en_n
      en_raw[en_i] = self.byte_at(en_i)
      en_i += 1
    en_raw.transcode(:utf8, encoding)

  -> to_byte_array
    self.encode(:utf8)

  # Create a stateful chunked/streaming encoder targeting `encoding`.
  -> .stream_encoder(encoding = :utf8)
    StreamEncoder.new(encoding)

  # ---- Grapheme clusters (UAX #29) ------------------------------------

  # Yield each extended grapheme cluster (String) in order; returns self.
  # Without a block, returns the lazy StringGraphemes view. Combining
  # sequences, Hangul jamo runs, emoji ZWJ sequences, flags, and Indic
  # conjuncts each arrive as one cluster.
  -> each_grapheme(&block)
    if !block?
      return StringGraphemes.new(self)
    eg_n = ccall_nobox("w_string_byte_length", self) ## i64
    eg_i = 0 ## i64
    while eg_i < eg_n
      eg_e = ccall_nobox("w_string_grapheme_next", self, eg_i) ## i64
      block(self.slice(eg_i, eg_e - eg_i))
      eg_i = eg_e
    self

  # Lazy grapheme-cluster view. `chars`/`characters` walk code points;
  # graphemes cluster what a reader perceives as one character.
  -> graphemes(version = nil)
    if version != nil
      return Unicode.graphemes(self, version)
    StringGraphemes.new(self)

  # ---- Pattern scanning ------------------------------------------------

  # All non-overlapping matches, in order (Ruby String#scan). A String
  # pattern collects literal occurrences; a Regex pattern yields the match
  # text, or the captures Array when the pattern has groups. Empty matches
  # advance one code point. The body dispatches dynamically so this file
  # never autoloads the regex engine itself.
  -> scan(pattern)
    pat_t = type(pattern)
    if pat_t == "Regex"
      return (pattern ## Regex).scan_all(self)
    out = []
    sc_pat = ccall("w_text_argument", pattern)
    sc_len = sc_pat.size
    if sc_len == 0
      return out
    sc_i = 0
    loop
      sc_pos = self.index(sc_pat, sc_i)
      if sc_pos == nil
        break
      out.push(sc_pat)
      sc_i = sc_pos + sc_len
    out

  -> __replacement_text(value)
    return ccall("w_text_argument", value) if type(value) == "Closure"
    value.to_s()

  # Replace the first occurrence of `pattern` (a String or Regex) with `replacement`.
  -> sub(pattern, replacement)
    pat_t = type(pattern)
    if pat_t == "Regex"
      return (pattern ## Regex).sub(self, __replacement_text(replacement))
    sb_pat = ccall("w_text_argument", pattern)
    sb_rep = __replacement_text(replacement)
    sb_plen = sb_pat.size()
    if sb_plen == 0
      return sb_rep + self.to_s()
    sb_pos = self.index(sb_pat)
    if sb_pos == nil
      return self.to_s()
    sb_n = self.size()
    self.slice(0, sb_pos) + sb_rep + self.slice(sb_pos + sb_plen, sb_n - sb_pos - sb_plen)

  # ---- Prefix / suffix stripping, chomp, partitioning & indentation ----

  # Return a new String with leading `prefix` removed if present, or `self.to_s`
  # unchanged (Ruby `delete_prefix`, Python `removeprefix`, Rust `strip_prefix`).
  -> delete_prefix(prefix)
    dp_p = ccall("w_text_argument", prefix)
    dp_plen = dp_p.size()
    if dp_plen == 0
      return self.to_s()
    if self.starts_with?(dp_p)
      return self.slice(dp_plen, self.size() - dp_plen)
    self.to_s()

  -> remove_prefix(prefix)
    self.delete_prefix(prefix)

  -> strip_prefix(prefix)
    self.delete_prefix(prefix)

  # Return a new String with trailing `suffix` removed if present, or `self.to_s`
  # unchanged (Ruby `delete_suffix`, Python `removesuffix`, Rust `strip_suffix`).
  -> delete_suffix(suffix)
    ds_s = ccall("w_text_argument", suffix)
    ds_slen = ds_s.size()
    if ds_slen == 0
      return self.to_s()
    if self.ends_with?(ds_s)
      return self.slice(0, self.size() - ds_slen)
    self.to_s()

  -> remove_suffix(suffix)
    self.delete_suffix(suffix)

  -> strip_suffix(suffix)
    self.delete_suffix(suffix)

  # Remove trailing record separator `sep` (Ruby `String#chomp`).
  # When `sep == nil` (default), strips a single trailing `"\r\n"`, `"\n"`, or `"\r"`.
  # When `sep == ""`, strips all trailing runs of `"\r\n"` and `"\n"`.
  # Otherwise strips `sep` if the string ends with `sep`.
  -> chomp(sep = nil)
    ch_n = self.size()
    if ch_n == 0
      return self.to_s()
    if sep == nil
      ch_last = self.byte_at(ch_n - 1)
      if ch_last == 10
        if ch_n >= 2 && self.byte_at(ch_n - 2) == 13
          return self.slice(0, ch_n - 2)
        return self.slice(0, ch_n - 1)
      if ch_last == 13
        return self.slice(0, ch_n - 1)
      return self.to_s()
    ch_sep = ccall("w_text_argument", sep)
    if ch_sep.size() == 0
      ch_end = ch_n
      while ch_end > 0
        if self.byte_at(ch_end - 1) == 10
          ch_end -= 1
          if ch_end > 0 && self.byte_at(ch_end - 1) == 13
            ch_end -= 1
        else
          break
      return self.slice(0, ch_end)
    self.delete_suffix(ch_sep)

  # Split at the first occurrence of `sep` (String or Regex) into `[before, match, after]`.
  # If `sep` is not found, returns `[self.to_s, "", ""]`.
  -> partition(sep)
    pt_t = type(sep)
    if pt_t == "Regex"
      pt_m = (sep ## Regex).match_data_from(self, 0)
      if pt_m == nil
        return [self.to_s(), "", ""]
      return [pt_m.pre_match(), pt_m.match(), pt_m.post_match()]
    pt_sep = ccall("w_text_argument", sep)
    pt_len = pt_sep.size()
    if pt_len == 0
      return ["", "", self.to_s()]
    pt_pos = self.index(pt_sep)
    if pt_pos == nil
      return [self.to_s(), "", ""]
    pt_n = self.size()
    [self.slice(0, pt_pos), pt_sep, self.slice(pt_pos + pt_len, pt_n - pt_pos - pt_len)]

  # Split at the last occurrence of `sep` (String or Regex) into
  # `[before, match, after]`. If `sep` is not found, returns
  # `["", "", self.to_s]`.
  -> rpartition(sep)
    if type(sep) == "Regex"
      rp_m = (sep ## Regex).last_match_data(self)
      if rp_m == nil
        return ["", "", self.to_s()]
      return [rp_m.pre_match(), rp_m.match(), rp_m.post_match()]
    rp_sep = ccall("w_text_argument", sep)
    rp_len = rp_sep.size()
    if rp_len == 0
      return [self.to_s(), "", ""]
    rp_pos = self.rindex(rp_sep)
    if rp_pos == nil
      return ["", "", self.to_s()]
    rp_n = self.size()
    [self.slice(0, rp_pos), rp_sep, self.slice(rp_pos + rp_len, rp_n - rp_pos - rp_len)]

  # Split at the first occurrence of `sep` (String or Regex) into
  # `[before, after]`, or `nil` if `sep` is not found (Rust `str::split_once`).
  -> split_once(sep)
    if type(sep) == "Regex"
      so_m = (sep ## Regex).match_data_from(self, 0)
      return so_m == nil ? nil : [so_m.pre_match(), so_m.post_match()]
    so_sep = ccall("w_text_argument", sep)
    so_len = so_sep.size()
    if so_len == 0
      return ["", self.to_s()]
    so_pos = self.index(so_sep)
    if so_pos == nil
      return nil
    so_n = self.size()
    [self.slice(0, so_pos), self.slice(so_pos + so_len, so_n - so_pos - so_len)]

  # Split at the last occurrence of `sep` (String or Regex) into
  # `[before, after]`, or `nil` if `sep` is not found (Rust `str::rsplit_once`).
  -> rsplit_once(sep)
    if type(sep) == "Regex"
      ro_m = (sep ## Regex).last_match_data(self)
      return ro_m == nil ? nil : [ro_m.pre_match(), ro_m.post_match()]
    ro_sep = ccall("w_text_argument", sep)
    ro_len = ro_sep.size()
    if ro_len == 0
      return [self.to_s(), ""]
    ro_pos = self.rindex(ro_sep)
    if ro_pos == nil
      return nil
    ro_n = self.size()
    [self.slice(0, ro_pos), self.slice(ro_pos + ro_len, ro_n - ro_pos - ro_len)]

  # Convert all CRLF ("\r\n") and CR ("\r") line endings to LF ("\n").
  -> normalize_newlines
    nn_n = self.size()
    if nn_n == 0
      return self.to_s()
    if self.index("\r") == nil
      return self.to_s()
    self.gsub("\r\n", "\n").gsub("\r", "\n")

  -> lf
    self.normalize_newlines()

  # Indent each non-blank line by `amount` copies of `char` (default `" "`).
  # Negative `amount` removes up to `-amount` leading `char`s per line.
  -> indent(amount, char = " ")
    if amount == 0 || self.size() == 0
      return self.to_s()
    in_ch = char.to_s()
    if in_ch.size() == 0
      return self.to_s()
    in_lines = self.lines()
    in_n = in_lines.size()
    in_buf = StringBuffer(self.size() + (amount > 0 ? amount * in_n * in_ch.size() : 0))
    if amount > 0
      in_pad = in_ch * amount
      in_i = 0
      while in_i < in_n
        in_line = in_lines[in_i]
        if in_line == "\n" || in_line == "\r\n" || in_line.size() == 0
          in_buf << in_line
        else
          in_buf << in_pad
          in_buf << in_line
        in_i += 1
      return in_buf.to_s()
    in_rem = 0 - amount
    in_clen = in_ch.size()
    in_i = 0
    while in_i < in_n
      in_line = in_lines[in_i]
      in_k = 0
      while in_k < in_rem && in_line.starts_with?(in_ch)
        in_line = in_line.slice(in_clen, in_line.size() - in_clen)
        in_k += 1
      in_buf << in_line
      in_i += 1
    in_buf.to_s()

  # Strip the longest common leading whitespace margin across all non-blank
  # lines (Python `textwrap.dedent` / Ruby squiggly heredoc).
  -> dedent
    dd_n = self.size()
    if dd_n == 0
      return self.to_s()
    dd_lines = self.lines()
    dd_cnt = dd_lines.size()
    dd_min = -1
    dd_i = 0
    while dd_i < dd_cnt
      dd_line = dd_lines[dd_i]
      if !dd_line.blank?()
        dd_ln = dd_line.size()
        dd_lead = 0
        while dd_lead < dd_ln
          dd_b = dd_line.byte_at(dd_lead)
          if dd_b == 32 || dd_b == 9
            dd_lead += 1
          else
            break
        if dd_min < 0 || dd_lead < dd_min
          dd_min = dd_lead
      dd_i += 1
    if dd_min <= 0
      return self.to_s()
    dd_buf = StringBuffer(dd_n)
    dd_i = 0
    while dd_i < dd_cnt
      dd_line = dd_lines[dd_i]
      dd_ln = dd_line.size()
      dd_lead = 0
      while dd_lead < dd_min && dd_lead < dd_ln
        dd_b = dd_line.byte_at(dd_lead)
        if dd_b == 32 || dd_b == 9
          dd_lead += 1
        else
          break
      dd_buf << dd_line.slice(dd_lead, dd_ln - dd_lead)
      dd_i += 1
    dd_buf.to_s()

  # ---- Mathematical alphanumerics -------------------------------------

  # Replace ASCII letters (and digits, where the target block has them)
  # with their Mathematical Alphanumeric Symbols equivalents, including the
  # Letterlike Symbols exceptions (script H is U+210B, not the reserved
  # U+1D4A3 slot, and so on). Styles combine per the Unicode chart:
  # bold pairs with italic, script, fraktur, or sansserif; italic pairs
  # with sansserif; double_struck and monospace stand alone.
  -> astralize(bold: false, italic: false, script: false, fraktur: false, double_struck: false, sansserif: false, monospace: false)
    if italic && (script || fraktur || monospace || double_struck)
      raise "astralize: italic combines only with bold or sansserif"
    if bold && monospace
      raise "astralize: bold cannot combine with monospace"
    if bold && double_struck
      raise "astralize: bold cannot combine with double_struck"
    az_fams = 0
    if script
      az_fams += 1
    if fraktur
      az_fams += 1
    if double_struck
      az_fams += 1
    if sansserif
      az_fams += 1
    if monospace
      az_fams += 1
    if az_fams > 1
      raise "astralize: pick at most one of script, fraktur, double_struck, sansserif, monospace"
    az_style = 0
    if monospace
      az_style = 13
    elsif double_struck
      az_style = 8
    elsif script
      az_style = bold ? 5 : 4
    elsif fraktur
      az_style = bold ? 7 : 6
    elsif sansserif
      if bold && italic
        az_style = 12
      elsif bold
        az_style = 10
      elsif italic
        az_style = 11
      else
        az_style = 9
    elsif bold && italic
      az_style = 3
    elsif bold
      az_style = 1
    elsif italic
      az_style = 2
    if az_style == 0
      return to_s
    az_out = StringBuffer(size * 4)
    self.each_codepoint -> (cp)
      az_out << __astral_cp(cp, az_style).chr
    az_out.to_s

  # One code point through the astralize style map. Style ids: 1 bold,
  # 2 italic, 3 bold-italic, 4 script, 5 bold-script, 6 fraktur,
  # 7 bold-fraktur, 8 double-struck, 9 sans, 10 sans-bold, 11 sans-italic,
  # 12 sans-bold-italic, 13 monospace. The exception arms are exactly the
  # reserved holes in the U+1D400 block (verified against Unicode 16 names).
  -> __astral_cp(cp, style)
    if cp >= 65 && cp <= 90
      if style == 4
        case cp
        when 66
          return 0x212C
        when 69
          return 0x2130
        when 70
          return 0x2131
        when 72
          return 0x210B
        when 73
          return 0x2110
        when 76
          return 0x2112
        when 77
          return 0x2133
        when 82
          return 0x211B
      elsif style == 6
        case cp
        when 67
          return 0x212D
        when 72
          return 0x210C
        when 73
          return 0x2111
        when 82
          return 0x211C
        when 90
          return 0x2128
      elsif style == 8
        case cp
        when 67
          return 0x2102
        when 72
          return 0x210D
        when 78
          return 0x2115
        when 80
          return 0x2119
        when 81
          return 0x211A
        when 82
          return 0x211D
        when 90
          return 0x2124
      az_k = style == 7 ? 7 : (style == 8 ? 6 : (style - 1))
      return 0x1D400 + 52 * az_k + (cp - 65)
    if cp >= 97 && cp <= 122
      if style == 2 && cp == 104
        return 0x210E
      if style == 4
        case cp
        when 101
          return 0x212F
        when 103
          return 0x210A
        when 111
          return 0x2134
      az_k = style == 7 ? 7 : (style == 8 ? 6 : (style - 1))
      return 0x1D41A + 52 * az_k + (cp - 97)
    if cp >= 48 && cp <= 57
      if style == 1
        return 0x1D7CE + (cp - 48)
      if style == 8
        return 0x1D7D8 + (cp - 48)
      if style == 9
        return 0x1D7E2 + (cp - 48)
      if style == 10
        return 0x1D7EC + (cp - 48)
      if style == 13
        return 0x1D7F6 + (cp - 48)
    cp

  # ---- Inflections -----------------------------------------------------

  # snake_case (or kebab-case / spaced words) to CamelCase.
  -> camelize
    if ascii?
      return ccall("w_string_take_byte_array", self, -6)
    cm_buf = StringBuffer(size)
    cm_up = true
    self.each_character -> (c)
      if c == "_" || c == "-" || c == " "
        cm_up = true
      elsif cm_up
        cm_buf << c.upcase
        cm_up = false
      else
        cm_buf << c
    cm_buf.to_s

  # CamelCase to snake_case, splitting acronym runs at the last capital
  # ("HTTPServer" -> "http_server"); dashes normalize to underscores.
  -> underscore
    if ascii?
      return ccall("w_string_take_byte_array", self, -7)
    us_chars = self.chars
    us_buf = StringBuffer(size + 8)
    us_n = us_chars.size
    us_i = 0
    while us_i < us_n
      us_c = us_chars[us_i]
      us_o = us_c.ord
      if us_o >= 65 && us_o <= 90
        us_prev = 0
        if us_i > 0
          us_prev = us_chars[us_i - 1].ord
        us_next = 0
        if us_i + 1 < us_n
          us_next = us_chars[us_i + 1].ord
        us_prev_soft = (us_prev >= 97 && us_prev <= 122) || (us_prev >= 48 && us_prev <= 57)
        us_prev_upper = us_prev >= 65 && us_prev <= 90
        us_next_lower = us_next >= 97 && us_next <= 122
        if us_i > 0 && (us_prev_soft || (us_prev_upper && us_next_lower))
          us_buf << "_"
        us_buf << (us_o + 32).chr
      elsif us_c == "-"
        us_buf << "_"
      else
        us_buf << us_c
      us_i += 1
    us_buf.to_s

  # Alias for underscore (one dispatch hop; cosmetic spelling).
  -> snakecase
    underscore

  -> dasherize
    replace("_", "-")

  # "employee_salary" -> "Employee salary".
  -> humanize
    replace("_", " ").capitalize

  # ASCII approximation: NFKD-decompose, drop combining marks, fold the
  # common Latin letters with no decomposition (æ ø ß đ ħ ı ł œ þ ð ŧ),
  # normalize typographic punctuation, and substitute `replacement` for
  # whatever non-ASCII remains.
  -> transliterate(replacement = "?")
    tl_out = StringBuffer(size)
    nfkd.each_codepoint -> (cp)
      if cp < 128
        tl_out << cp.chr
      elsif (cp >= 0x300 && cp <= 0x36F) || (cp >= 0x1AB0 && cp <= 0x1AFF) || (cp >= 0x1DC0 && cp <= 0x1DFF) || (cp >= 0x20D0 && cp <= 0x20FF) || (cp >= 0xFE20 && cp <= 0xFE2F)
        tl_out << ""
      else
        tl_f = __translit_fold(cp)
        if tl_f == nil
          tl_out << replacement
        else
          tl_out << tl_f
    tl_out.to_s

  -> __translit_fold(cp)
    case cp
    when 0xC6
      "AE"
    when 0xE6
      "ae"
    when 0xD0
      "D"
    when 0xF0
      "d"
    when 0xD8
      "O"
    when 0xF8
      "o"
    when 0xDE
      "TH"
    when 0xFE
      "th"
    when 0xDF
      "ss"
    when 0x110
      "D"
    when 0x111
      "d"
    when 0x126
      "H"
    when 0x127
      "h"
    when 0x131
      "i"
    when 0x141
      "L"
    when 0x142
      "l"
    when 0x152
      "OE"
    when 0x153
      "oe"
    when 0x166
      "T"
    when 0x167
      "t"
    when 0x2018
      "'"
    when 0x2019
      "'"
    when 0x201C
      "\""
    when 0x201D
      "\""
    when 0x2013
      "-"
    when 0x2014
      "-"
    when 0x2026
      "..."
    when 0xAB
      "\""
    when 0xBB
      "\""
    else
      nil

  # URL slug: transliterate, lowercase, collapse every non-alphanumeric run
  # to one separator, and trim separators from both ends.
  -> parameterize(separator = "-")
    pa_src = transliterate("").downcase
    pa_out = StringBuffer(size)
    pa_pending = false
    pa_started = false
    pa_src.each_byte -> (b)
      if (b >= 97 && b <= 122) || (b >= 48 && b <= 57)
        if pa_pending && pa_started
          pa_out << separator
        pa_pending = false
        pa_started = true
        pa_out << b.chr
      else
        pa_pending = true
    pa_out.to_s

  # Scaffold-canonical case names (single delegation hop; downcase/upcase
  # remain the primary spellings).
  -> lowercase
    downcase

  -> uppercase
    upcase

  -> includes?(sub)
    include?(sub)

  # Compile a Regex that matches this string LITERALLY (metacharacters
  # escaped). Resolves Regex dynamically so this file does not trigger an
  # unconditional Regex autoload.
  -> to_regex
    rx_out = StringBuffer(size * 2)
    self.each_character -> (c)
      rx_o = c.ord
      if rx_o == 94 || rx_o == 36 || rx_o == 46 || rx_o == 124 || rx_o == 63 || rx_o == 42 || rx_o == 43 || rx_o == 40 || rx_o == 41 || rx_o == 91 || rx_o == 93 || rx_o == 123 || rx_o == 125 || rx_o == 92
        rx_out << "\\"
      rx_out << c
    ccall("w_class_by_name", "Regex").new(rx_out.to_s)

  # Resolve a registered class by name ("Array".constantize.new). Only
  # classes compiled into the running binary can resolve — an AOT program
  # has no runtime load path — so an unknown or unlinked name raises.
  -> constantize
    cz = ccall("w_class_by_name", self)
    if cz == nil
      raise "constantize: uninitialized or unlinked constant [self]"
    cz

  # Functional index write: the code point at `index` replaced by `value`,
  # returned as a mutable StringBuffer (the receiver is immutable — take
  # .to_s for a String, or keep editing the buffer). Negative indices count
  # from the end; out of range raises.
  -> []=(index, value)
    ia_n = 0
    self.each_codepoint -> (cp)
      ia_n += 1
    ia_i = index
    if ia_i < 0
      ia_i += ia_n
    if ia_i < 0 || ia_i >= ia_n
      raise "[]=: index [index] out of range for [ia_n]-code-point string"
    ia_out = StringBuffer(size + value.size)
    ia_k = 0
    self.each_character -> (c)
      if ia_k == ia_i
        ia_out << value
      else
        ia_out << c
      ia_k += 1
    ia_out

# ---- Native (runtime IC) surface --------------------------------------
# Dispatched by C handlers in w_ic_string_table (see
# scripts/check-core-dispatch-contracts.rb for the authoritative list):
#   [] << =~ append codes concat ends_with? gsub include? index lchs length
#   ltrim match? ord prepend repeat replace rindex rtrim size slice split
#   starts_with? strip to_d to_f to_i to_sym valid_utf8?
#
# ---- Operators ---------------------------------------------------------
# `a ≈ b` (canonical equivalence) is handled by the runtime approx-compare:
# w_approx_eq NFC-normalizes String/Symbol operands (see runtime.c), so the
# operator and canonically_equivalent? agree.
#
# ---- Wishlist ----------------------------------------------------------
# Declared in earlier designs, still unimplemented:
#   each_paragraph, indexes, seek, to_a/to_args/to_b/to_c/to_m/to_r,
#   trim(pattern), is Comparable/Printable/Debuggable conformances
