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
mix_reads({"another long key" => ~-9.75}, ["another long key", "long missing key"])
mix_reads([4, 5, 9], [2, -2, 0])
mix_reads([0, -17, ~3.5, 81].slice(1, 3), [0, 1, 3, 2])

# Immediate integers 12, 16, 17 and 23 all start at slot 7 in an
# eight-slot hash. Probe across the wrap, a deletion and an empty slot.
collisions = {}
collisions[12] = -140737488355328
collisions[16] = 817
collisions[17] = 140737488355327
mix_reads(collisions, [12, 17, 16, 23])
collisions.delete(16)
mix_reads(collisions, [17, 16, 23])
collisions[23] = ~-19.75
mix_reads(collisions, [17, 23])
mix_reads({:one => -27, :two => 8, "two" => 3}, [:one, :two, "two", :miss])

# Use the same assignment site for views, boxed arrays, packed floats
# and fallback paths. A negative index writes the last slot first.
-> fill_slots(dest, source)
  i = -1
  while i < 3
    dest[i] = source[i]
    i += 1
  << dest[0]
  << dest[1]
  << dest[2]
  << dest[3]

input = [~1.00000006, ~-0.0, 7, ~-3.125]
singles = f32[6]
singles[0] = ~42.0
singles[5] = ~99.0
fill_slots(singles.slice(1, 4), input)
<< singles[0]
<< singles[5]
fill_slots(f64[4], input)
fill_slots([0, 1, 2, 3], ["A", "B", "C", "D"])
fill_slots([0], [8, 9, 10, 11])
fill_slots({3 => "end"}, [7, 8, 9, 10])

# Alternate two classes at the same three call sites. Repeated receivers
# give cache hits, and each change must preserve the name and arguments.
+ ReadLeft
  ro :value
  -> new(@value)
    nil
  -> shift_by(x)
    @value + x
  -> combine(x, y)
    @value + 10 * x + y

+ ReadRight
  ro :value
  -> new(@value)
    nil
  -> shift_by(x)
    @value - x
  -> combine(x, y)
    @value - 10 * x - y

-> show_record(items, index)
  item = items[index]
  << item.value
  << item.shift_by(3)
  << item.combine(2, 7)

left = ReadLeft.new(100)
right = ReadRight.new(200)
records = [left, right, right, left, left]
i = 0
while i < records.size()
  show_record(records, i)
  i += 1
show_record(records, -1)

# Exercise the same call sites before and after an instance populates
# a method cache. Array views keep their own starting offset.
+ CustomReader
  -> get(key)
    700 + key
  -> [](key)
    900 + key

-> show_keyed_read(values, key)
  << values.get(key)
  << values[key]

mixed = [11, "twelve", left, 14, "fifteen"]
show_keyed_read(mixed, 1)
show_keyed_read(mixed.slice(1, 3), 2)
show_keyed_read(CustomReader.new(), 2)
show_keyed_read(mixed, 3)
show_keyed_read(mixed, -1)
show_keyed_read(mixed, 5)
show_keyed_read(bytes, 2)
