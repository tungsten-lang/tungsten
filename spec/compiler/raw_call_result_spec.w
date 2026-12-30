# spec: compiled -- ccall_nobox calls the runtime directly
# A 64-bit result of a direct call kept 48 bits when it went straight into a
# field, a list or a call. An address on ARM64 Linux needs 48 and a sign, so
# Regex#match? crashed there on a pattern of plain text.
+ Kept
  ro :word
  -> new(value)
    @word = ccall_nobox("w_to_i64", value) ## i64

-> same(a, b)
  a == b

wide = [187649988504288, 9223372036854775807, -9223372036854775807 - 1, -1, 140737488355327]
failed = 0
wide.each -> (value)
  results = [Kept.new(value).word, [ccall_nobox("w_to_i64", value)][0], "[ccall_nobox("w_to_i64", value)]".to_i]
  results.push(value + 1) if !same(ccall_nobox("w_to_i64", value), value)
  results.each -> (result)
    if result != value
      << "FAIL [value] became [result]"
      failed += 1
<< (failed == 0 ? "PASS raw call results" : "[failed] failures")
