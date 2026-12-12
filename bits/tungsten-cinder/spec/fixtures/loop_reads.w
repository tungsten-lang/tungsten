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

# Integer context lowers dynamic indexing to w_index_raw_i64. Exercise
# immediate and heap strings, negative results and an array fallback.
-> mix_reads(values, keys)
  i = 0 ## i64
  acc = 0 ## i64
  while i < keys.size()
    acc = acc ^ values[keys[i]]
    i += 1
  << acc

mix_reads({1 => -12, 9 => 70000, 10 => 0}, [9, 1, 10])
mix_reads({"x" => 11, "a longer string" => -3}, ["x", "a longer string"])
mix_reads([4, 5, 9], [2, -2, 0])
