# Offsets here are known independently of the search library's byte view.
-> check_ascii_index(text, needle, expected)
  if PatternSearch.kmp_index(text, needle) != expected
    raise "KMP expected offset [expected]"
  if PatternSearch.boyer_moore_index(text, needle) != expected
    raise "Boyer-Moore expected offset [expected]"

check_ascii_index('', '', 0)
check_ascii_index('abc', 'B', nil)
check_ascii_index('ababa', "ba", 1)
check_ascii_index("ababa", 'ba', 1)
check_ascii_index('line\nnext', '\n', 4)
check_ascii_index('line\nnext', "\n", nil)
check_ascii_index("éabc", 'abc', 2)
raise "ASCII borders" if PatternSearch.overlap_lengths('ababa', 'aba') != [3, 1]

index = AhoCorasick.new(['aba', "ba"])
raise "ASCII matches" if index.matches('ababa') != [[0, 0], [1, 1], [2, 0], [3, 1]]
raise "ASCII overlaps" if index.longest_overlaps('ababa') != [[0, 3], [1, 2]]
raise "UTF-8 byte offsets" if index.matches("éaba") != [[2, 0], [3, 1]]

# A match across the join of two runtime strings.
joined = ('x' * 40) + ("y" * 40)
check_ascii_index(joined, 'xxyy', 38)
raise "ASCII join" if AhoCorasick.new(['xxyy']).matches(joined) != [[38, 0]]

# Both spellings must contribute one byte before the search starts.
nul = "\0"
raise "missing NUL byte" if nul.size != 1 || nul.bytes[0] != 0
raise "missing Unicode-escaped NUL" if "a\u0000b" != "a\0b"
check_ascii_index("a\0b", "\u0000b", 1)
raise "embedded NUL" if AhoCorasick.new([nul, 'b']).matches("a\0b") != [[1, 0], [2, 1]]

# ASCII in code order makes each offset equal to its byte, including NUL and DEL.
chars = [nul]
ascii = nul
code = 1
while code < 128
  chars.push(code.chr)
  ascii = ascii + chars[code]
  code += 1
raise "incomplete ASCII input" if ascii.size != 128
bytes = ascii.bytes
hits = AhoCorasick.new(chars).matches(ascii)
raise "ASCII match count" if hits.size != 128
code = 0
while code < 128
  raise "unexpected ASCII byte [code]" if bytes[code] != code
  check_ascii_index(ascii, chars[code], code)
  raise "ASCII match at [code]" if hits[code] != [code, code]
  code += 1
<< "PASS pattern search on all 128 ASCII bytes"
