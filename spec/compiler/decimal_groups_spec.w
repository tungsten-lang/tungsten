# Round-trip the full value. Checking only a checksum of the low limb
# misses truncation of the intermediate products in the decimal parser.
-> parse_text(s) (String)
  s.to_i()

-> parse_dynamic(value)
  value.to_i()

+ SavedInteger
  -> new(@value)
  -> to_i
    @value + 0

+ SecondInteger
  ro :to_i
  -> new(@to_i)

-> read_conversion(receiver)
  word = receiver.to_i() ## i64
  word & 65535

# Short conversions use the same eight-digit reduction. A failed word
# must restart scalar scanning at its first byte, including for signs.
[7, 8, 9, 15, 16, 17, 18].each ->(n)
  sample = "192837465012345678".slice(0, n)
  raise "short conversion [n]" if parse_text(sample).to_s() != sample
  raise "short negative [n]" if parse_dynamic("-" + sample).to_s() != "-" + sample
  n.times ->(i)
    prefix = sample.slice(0, i)
    want = i == 0 ? "0" : prefix
    ["/", ":", "_"].each ->(bad)
      raise "short prefix [n] [i]" if parse_text(prefix + bad + ("9" * (n - i - 1))).to_s() != want

[18, 19, 20, 37, 38, 39, 57, 58, 75, 76, 77, 78, 79, 94, 95, 96, 309, 1216, 1217].each ->(n)
  digits = "9" * n
  raise "lost carries [n]" if parse_text(digits).to_s() != digits
  raise "negative group [n]" if parse_dynamic("  -000" + digits + "xyz").to_s() != "-" + digits
  raise "digit prefix [n]" if parse_dynamic("+" + digits + ".0").to_s() != digits

# Move each nonzero digit through the leading group and every position
# of four full groups. Identical digits would hide a transposed pair.
[77, 78, 95, 96].each ->(width)
  (width - 1).times ->(i)
    text = "8" + ("0" * i) + "7" + ("0" * (width - i - 2))
    raise "digit position [i]" if parse_text(text).to_s() != text

# Both sides of the four-limb boundary, including carry into word five.
edge = 1 << 256
[edge - 1, edge, edge + 1].each ->(number)
  text = number.to_s()
  raise "four words" if parse_dynamic(text) != number
  raise "padded decimal" if parse_text("0000" + text) != number
  raise "sign and whitespace" if parse_dynamic(" \t-" + text) != -number
  raise "trailing text" if parse_text(text + "x1") != number

# Move the partial group past the 16-word boundary. Distinct high
# and low halves expose swapped groups and carries lost in the tail.
block = "0071234567898765432"
[15, 16, 17, 18].each ->(groups)
  [1, 5, 18, 19].each ->(head)
    text = ("4" * head) + (block * (groups - 2)) + "9999999999999999999"
    raise "decimal groups [groups] [head]" if parse_text(text).to_s() != text
    raise "signed groups [groups] [head]" if parse_dynamic("-" + text + "!").to_s() != "-" + text

# The 127-word product with its reciprocal exactly fills the local
# workspace. Revisit smaller inputs after extending a cached reciprocal.
[1023, 1024, 1025, 8064, 8128, 8192, 1024, 8064].each ->(bits)
  boundary = 1 << bits
  [boundary - 1, boundary, boundary + 1].each ->(number)
    raise "binary carry [bits]" if parse_text(number.to_s()) != number

# A 1,024-word conversion splits a large scaled fraction into fixed
# groups. Cross this boundary in both directions with zero-filled
# interiors, distinct digit groups and a run of nines.
[19707, 19728, 19751, 19728].each ->(digits)
  middle = digits - 20
  text = "7" + ("0" * middle) + "1234567890123456789"
  raise "wide interior [digits]" if parse_text(text).to_s() != text
  nines = "9" * digits
  number = parse_text(nines)
  raise "wide nines [digits]" if (-number).to_s() != "-" + nines
  raise "wide carry [digits]" if (number + 1).to_s() != "1" + ("0" * digits)

# Fail on either side of each scanner boundary. A later run of digits
# must never become part of the prefix passed to the magnitude parser.
[7, 8, 15, 16, 17, 31, 32, 33, 47, 48, 63, 64, 65, 76, 77, 78].each ->(n)
  prefix = "6" * n
  raise "low byte [n]" if parse_text(prefix + "/123456789").to_s() != prefix
  raise "high byte [n]" if parse_dynamic(prefix + "x123456789").to_s() != prefix

# A low recursive part with an all-zero seed and a late nonzero group.
sparse = "8" + ("0" * 2499) + "123456789"
raise "interior zeros" if parse_text(sparse).to_s() != sparse
raise "invalid prefix" if parse_dynamic("  -Z123") != 0
raise "explicit base" if "ff".to_i(16) != 255
saved = (1 << 204) + 91
first = SavedInteger(saved)
second = SecondInteger(saved)
digits = ((1 << 259) + 33).to_s()
32.times ->
  raise "first fallback" if read_conversion(first) != 91
  raise "borrowed result" if read_conversion(second) != 91
  raise "parsed result" if read_conversion(digits) != 33
  raise "integer fallback" if read_conversion(44) != 44
  raise "overwrote alias" if second.to_i() != (1 << 204) + 91
<< "PASS decimal groups"

# At one dynamic call site a string conversion owns its result while
# another receiver can return the exact same heap value every time.
-> sum_conversions(items, n) (Array i64) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < n
    j = i & 3
    value = items[j].to_i()
    sum += (value ## i64) & 65535
    i += 1
  sum

items = [second, digits, first, "123456789012345678901234567890123456789012345678901234567890123456789012345678"]
last = 0
items[3].size().times ->(i)
  last = (last * 10 + items[3].byte_at(i) - 48) % 65536
raise "polymorphic integer conversion" if sum_conversions(items, 200) != 50 * (91 + 33 + 91 + last)
raise "retained integer changed" if second.to_i() != (1 << 204) + 91
<< "PASS guarded integer results"

# The first nonzero digit can be in either eight-byte word or the
# final three bytes. Alternate the precision at the same cache level.
[16, 23, 16, 31, 16].each ->(groups)
  [1, 2, 3, 4, 10, 11, 12, 18, 19].each ->(digits)
    text = ("7" * digits) + ("0030201002003004005" * groups)
    value = parse_text(text)
    raise "leading group [digits]" if value.to_s() != text
    raise "negative leading group [digits]" if (-value).to_s() != "-" + text
<< "PASS decimal head and precision reuse"
