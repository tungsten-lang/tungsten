# Dynamic receivers keep the same indexed call in the loop for packed
# arrays, views, boxed slots and hash lookup. Include both bounds.
-> show_reads(values)
  i = -2 ## i64
  while i <= 4
    << values[i]
    i += 1

words = u32[4]
words[0] = 17
words[1] = 2147483648
words[2] = 4294967295
words[3] = 23
show_reads(words)
show_reads(words.slice(1, 2))
bytes = u8[3]
bytes[0] = 255
bytes[1] = 0
bytes[2] = 128
show_reads(bytes)
show_reads(["one", "two", "three"])
show_reads([1, -5, 1234567890123456789])
show_reads({-1 => "minus", 0 => "zero", 2 => "two"})
show_reads(u32[0])
