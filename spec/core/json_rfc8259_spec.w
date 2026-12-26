# JSON.parse accepts the RFC 8259 grammar and nothing else.
#
# Regression: it returned the first value and ignored what followed (`1 2` was
# 1, `truex` was true), took `01`, `1.`, `"\x"` and raw control characters,
# dropped \u0000, and one method call per nesting level overflowed the native
# stack on a deeply nested document, which killed the process.
#
# Every rejection is a rescuable error that names the byte offset.
#
# `[` interpolates inside a Tungsten string, so arrays are written `\[...]`.
#
# Run: `bin/tungsten spec/core/json_rfc8259_spec.w`
#      `bin/tungsten run --interpret spec/core/json_rfc8259_spec.w`
#      `bin/tungsten --ruby spec/core/json_rfc8259_spec.w`

$failures = 0

-> fail(label, message)
  << "FAIL " + label + ": " + message
  $failures += 1

-> check(label, ok)
  fail(label, "is false") if !ok

# A string with exactly these bytes, valid UTF-8 or not.
-> bytes(data)
  ccall("w_string_from_byte_array", data)

NUL = "\0"
TAB = 9.chr
DEL = 127.chr
BOM = 0xFEFF.chr
REPLACEMENT = 0xFFFD.chr

# --- accepted: text, value ---------------------------------------------------
accepted = [
  # literals
  ["null", nil],
  ["true", true],
  ["false", false],
  # integers
  ["0", 0],
  ["-0", 0],
  ["7", 7],
  ["-7", -7],
  ["10", 10],
  ["12345678901234", 12345678901234],
  ["123456789012345", 123456789012345],
  ["9223372036854775807", 9223372036854775807],
  ["-9223372036854775808", -9223372036854775808],
  ["18446744073709551616", 18446744073709551616],
  ["123456789012345678901234567890", 123456789012345678901234567890],
  ["-123456789012345678901234567890", -123456789012345678901234567890],
  # fractions and exponents
  ["0.5", 0.5],
  ["-0.5", -0.5],
  ["0.0", 0.0],
  ["10.25", 10.25],
  ["0e0", ~0.0],
  ["1e5", ~100000.0],
  ["1E5", ~100000.0],
  ["1e+2", ~100.0],
  ["1e-2", ~0.01],
  ["1e02", ~100.0],
  ["-1.5e3", ~-1500.0],
  # strings
  ["\"\"", ""],
  ["\"abc\"", "abc"],
  ["\"a longer plain string\"", "a longer plain string"],
  ["\"é 東京 😀\"", "é 東京 😀"],
  ["\"a/b\"", "a/b"],
  ["\"a" + DEL + "b\"", "a" + DEL + "b"],
  ["\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"", "\"\\/" + 8.chr + 12.chr + "\n\r" + TAB],
  ["\"\\u0041\\u00e9\\u00E9\\u6771\"", "Aéé東"],
  ["\"\\u0000\"", NUL],
  ["\"a\\u0000b\"", "a" + NUL + "b"],
  ["\"longer than eight \\u0000 bytes\"", "longer than eight " + NUL + " bytes"],
  # a surrogate pair is one character; a surrogate alone is U+FFFD
  ["\"\\ud83d\\ude00\"", "😀"],
  ["\"\\uD83D\\uDE00!\"", "😀!"],
  ["\"\\ud83d\"", REPLACEMENT],
  ["\"\\ude00\"", REPLACEMENT],
  ["\"\\ud83dx\"", REPLACEMENT + "x"],
  ["\"\\ud83d\\n\"", REPLACEMENT + "\n"],
  ["\"\\ud83d\\u0041\"", REPLACEMENT + "A"],
  ["\"\\ud83d\\ud83d\\ude00\"", REPLACEMENT + "😀"],
  ["\"\\ude00\\ud83d\"", REPLACEMENT + REPLACEMENT],
  # arrays, objects and white space
  ["\[]", []],
  ["\[ \n]", []],
  ["\[1,2,3]", [1, 2, 3]],
  ["\[\[],\[\[]],{}]", [[], [[]], {}]],
  ["\[null,true,\"x\",\[1,{\"a\":\[2]}],3]", [nil, true, "x", [1, {"a" => [2]}], 3]],
  ["{}", {}],
  ["{ }", {}],
  ["{\"a\":1}", {"a" => 1}],
  ["{\"\":0}", {"" => 0}],
  ["{\"a\\u0000b\":1,\"ab\":2}", {"a" + NUL + "b" => 1, "ab" => 2}],
  ["{\"a\":{\"b\":{\"c\":\[]}},\"d\":{}}", {"a" => {"b" => {"c" => []}}, "d" => {}}],
  [" " + TAB + "\r\n{ \"a\" : \[ 1 , 2 ] , \"b\" : null } " + TAB + "\r\n", {"a" => [1, 2], "b" => nil}],
  [" 1 ", 1],
  ["\"x\"\n", "x"],
  # a repeated name keeps its first position and its last value
  ["{\"a\":1,\"a\":2}", {"a" => 2}]
]
accepted.each -> (row)
  begin
    got = JSON.parse(row[0])
    fail("accept " + row[0], "got " + got.to_s) if got != row[1] || type(got) != type(row[1])
  rescue e
    fail("accept " + row[0], e.to_s)

# --- rejected: text, byte offset, problem ------------------------------------
rejected = [
  # nothing to read
  ["", 0, "unexpected end of input"],
  [" " + TAB + "\r\n", 4, "unexpected end of input"],
  # input after the value
  ["1 2", 2, "unexpected input after the value"],
  ["\[1] x", 4, "unexpected input after the value"],
  ["{} {}", 3, "unexpected input after the value"],
  ["{}}", 2, "unexpected input after the value"],
  ["\[]]", 2, "unexpected input after the value"],
  ["\"a\" \"b\"", 4, "unexpected input after the value"],
  ["1,", 1, "unexpected input after the value"],
  ["1" + NUL, 1, "unexpected input after the value"],
  ["1 // no comments", 2, "unexpected input after the value"],
  ["truex", 4, "unexpected input after the value"],
  ["nullnull", 4, "unexpected input after the value"],
  # literals
  ["tru", 0, "invalid literal"],
  ["True", 0, "expected a value"],
  ["fals", 0, "invalid literal"],
  ["falsy", 0, "invalid literal"],
  ["nul", 0, "invalid literal"],
  ["nil", 0, "invalid literal"],
  ["NaN", 0, "expected a value"],
  ["Infinity", 0, "expected a value"],
  ["-Infinity", 1, "expected a digit after '-'"],
  ["undefined", 0, "expected a value"],
  # numbers
  ["01", 0, "leading zero in number"],
  ["-01", 1, "leading zero in number"],
  ["00", 0, "leading zero in number"],
  ["\[1,00000000000000000000]", 3, "leading zero in number"],
  ["1.", 2, "expected a digit after '.'"],
  ["1.e5", 2, "expected a digit after '.'"],
  ["\[1.]", 3, "expected a digit after '.'"],
  [".5", 0, "expected a value"],
  ["-.5", 1, "expected a digit after '-'"],
  ["+1", 0, "expected a value"],
  ["-", 1, "expected a digit after '-'"],
  ["--1", 1, "expected a digit after '-'"],
  ["1e", 2, "expected a digit in exponent"],
  ["1e+", 3, "expected a digit in exponent"],
  ["1E-x", 3, "expected a digit in exponent"],
  ["1e1.5", 3, "unexpected input after the value"],
  ["1.2.3", 3, "unexpected input after the value"],
  ["0x10", 1, "unexpected input after the value"],
  ["1_000", 1, "unexpected input after the value"],
  # strings
  ["\"abc", 0, "unterminated string"],
  ["\[\"abc]", 1, "unterminated string"],
  ["\"abc\\", 4, "unterminated string escape"],
  ["\"abc\\\"", 0, "unterminated string"],
  ["\"a\\x41\"", 2, "invalid string escape"],
  ["\"a longer string \\' here\"", 17, "invalid string escape"],
  ["\"\\U0041\"", 1, "invalid string escape"],
  ["\"\\u00g0\"", 1, "bad \\u escape"],
  ["\"\\u004\"", 1, "bad \\u escape"],
  ["\"\\u00", 1, "truncated \\u escape"],
  ["\"\\ud83d\\u00zz\"", 7, "bad \\u escape"],
  ["\"a" + TAB + "b\"", 2, "unescaped control character in string"],
  ["\"a\nb\"", 2, "unescaped control character in string"],
  ["\"" + NUL + "\"", 1, "unescaped control character in string"],
  ["\"" + 31.chr + "\"", 1, "unescaped control character in string"],
  ["\"after eight bytes" + TAB + "\"", 18, "unescaped control character in string"],
  ["\"\\n then" + TAB + "\"", 8, "unescaped control character in string"],
  ["{\"a" + TAB + "\":1}", 3, "unescaped control character in string"],
  ["'a'", 0, "expected a value"],
  # arrays
  ["\[", 1, "unexpected end of input"],
  ["\[1", 2, "unterminated array"],
  ["\[1,", 3, "unexpected end of input"],
  ["\[1,]", 3, "expected a value"],
  ["\[,1]", 1, "expected a value"],
  ["\[1,,2]", 3, "expected a value"],
  ["\[1 2]", 3, "expected ',' or ']' in array"],
  ["\[1}", 2, "expected ',' or ']' in array"],
  ["\[1:2]", 2, "expected ',' or ']' in array"],
  ["\[truex]", 5, "expected ',' or ']' in array"],
  ["]", 0, "expected a value"],
  # objects
  ["{", 1, "unterminated object"],
  ["{\"a\"", 4, "unterminated object"],
  ["{\"a\":", 5, "unexpected end of input"],
  ["{\"a\":1", 6, "unterminated object"],
  ["{\"a\":1,", 7, "unterminated object"],
  ["{\"a\":1,}", 7, "expected a string key in object"],
  ["{,\"a\":1}", 1, "expected a string key in object"],
  ["{a:1}", 1, "expected a string key in object"],
  ["{1:2}", 1, "expected a string key in object"],
  ["{\"a\" 1}", 5, "expected ':' in object"],
  ["{\"a\",1}", 4, "expected ':' in object"],
  ["{\"a\":}", 5, "expected a value"],
  ["{\"a\":1 \"b\":2}", 7, "expected ',' or '}' in object"],
  ["{\"a\":1]", 6, "expected ',' or '}' in object"],
  ["{\"a\":\[1}", 7, "expected ',' or ']' in array"],
  # white space is only space, tab, newline and carriage return
  [12.chr + "1", 0, "expected a value"],
  [11.chr + "1", 0, "expected a value"],
  ["1" + 12.chr, 1, "unexpected input after the value"],
  [0xA0.chr + "1", 0, "expected a value"],
  ["\[1," + 0x2003.chr + "2]", 3, "expected a value"],
  ["é", 0, "expected a value"],
  [BOM + "1", 0, "unexpected byte order mark"],
  [BOM, 0, "unexpected byte order mark"],
  # not UTF-8: a stray byte, a cut-off character, overlong forms, an encoded
  # surrogate, a code point past U+10FFFF
  [bytes(« 22 FF 22 »), 1, "invalid UTF-8"],
  [bytes(« 22 61 80 22 »), 2, "invalid UTF-8"],
  [bytes(« 22 61 C3 22 »), 2, "invalid UTF-8"],
  [bytes(« 22 C3 A9 E6 9D 22 »), 3, "invalid UTF-8"],
  [bytes(« 22 F0 9F 98 »), 1, "invalid UTF-8"],
  [bytes(« 22 C0 80 22 »), 1, "invalid UTF-8"],
  [bytes(« 22 E0 80 80 22 »), 1, "invalid UTF-8"],
  [bytes(« 22 F0 80 80 80 22 »), 1, "invalid UTF-8"],
  [bytes(« 22 ED A0 80 22 »), 1, "invalid UTF-8"],
  [bytes(« 22 F4 90 80 80 22 »), 1, "invalid UTF-8"],
  [bytes(« 22 F5 80 80 80 22 »), 1, "invalid UTF-8"],
  [bytes(« 5B 31 5D FF »), 3, "invalid UTF-8"]
]
rejected.each -> (row)
  want = "JSON.parse: " + row[2] + " at byte " + row[1].to_s
  begin
    fail("reject " + row[0], "got " + JSON.parse(row[0]).to_s)
  rescue e
    fail("reject " + row[0], "got \"" + e.to_s + "\", want \"" + want + "\"") if e.to_s != want

# --- every proper prefix of a document is an error ---------------------------
document = "{\"k\\u00e9y\":\[1,-2.5e+3,true,false,null,\"s\\n\"],\"o\":{\"p\":\[{}]}}"
size = 0
while size < document.size
  begin
    fail("prefix " + size.to_s, "got " + JSON.parse(document.slice(0, size)).to_s)
  rescue e
    check("prefix " + size.to_s + " names its position", e.to_s.include?(" at byte "))
  size += 1
check("the whole document parses", JSON.parse(document)["o"]["p"].size == 1)

# --- a repeated name ---------------------------------------------------------
repeated = JSON.parse("{\"a\":1,\"b\":2,\"a\":3}")
check("a repeated name keeps its place", repeated.keys == ["a", "b"])
check("a repeated name takes its last value", repeated["a"] == 3)

# --- numbers beyond a double -------------------------------------------------
check("an overflowing number is infinite", JSON.parse("1e400") > ~1e308)
check("an underflowing number is zero", JSON.parse("1e-400") == ~0.0)

# --- every control character round-trips through its escape ------------------
code = 0
while code < 32
  text = "x" + (code == 0 ? NUL : code.chr) + "y"
  check("control " + code.to_s + " round-trips", JSON.parse(JSON.encode(text)) == text)
  code += 1

# --- nesting is limited by memory, not by the native stack -------------------
# (json_deep_nesting_spec.w goes deeper, compiled only)
DEPTH = 10_000

-> depth_of(value)
  depth = 0
  while value != nil
    value = value.is_a?(Hash) ? value["a"] : value[0]
    depth += 1
  depth

check("deep arrays", depth_of(JSON.parse("\[" * DEPTH + "null" + "]" * DEPTH)) == DEPTH)
check("deep objects", depth_of(JSON.parse("{\"a\":" * DEPTH + "null" + "}" * DEPTH)) == DEPTH)
check("deep mixture", depth_of(JSON.parse("\[{\"a\":" * DEPTH + "null" + "}]" * DEPTH)) == 2 * DEPTH)
begin
  JSON.parse("\[" * DEPTH)
  fail("deep unterminated arrays", "accepted")
rescue e
  check("deep unterminated arrays", e.to_s == "JSON.parse: unexpected end of input at byte " + DEPTH.to_s)

exit(1) if $failures > 0
<< "PASS json rfc 8259"
