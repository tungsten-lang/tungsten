# A range slice shares its elements with the array it was cut from, on every
# engine: a write to one shows in the other until the slice grows. A frozen
# slice is read-only, but still shows what is written to the array.

-> check(label, got, want)
  << (got.to_s == want ? "ok [label]" : "FAIL [label]: got [got], want [want]")

-> attempt()
  begin
    v = yield
    return "wrote [v]"
  rescue e: FrozenError
    return "FrozenError: [e.message]"

frozen = "FrozenError: can't modify frozen Array"

-> numbers(typed)
  return [1, 2, 3, 4, 5] if !typed
  a = i64[5]
  i = 0
  while i < 5
    a[i] = i + 1
    i += 1
  a

kinds = [false, true]
kinds.each -> (typed)
  k = typed ? "i64" : "boxed"

  # Both ways, and every kind of range.
  a = numbers(typed)
  s = a[1..3]
  a[2] = 30
  s[0] = 20
  s[2] += 40
  s[-2] *= 2
  check("[k] array", a, "\[1, 20, 60, 44, 5]")
  check("[k] slice", s, "\[20, 60, 44]")
  open = a[3..]
  open[1] = 50
  exclusive = a[0...2]
  exclusive[0] = 10
  negative = a[-3..-2]
  negative[0] = 33
  check("[k] other ranges", a, "\[10, 20, 33, 44, 50]")
  check("[k] first slice", s, "\[20, 33, 44]")

  # A slice of a slice shares with the array, also without the one between.
  inner = s[1..2]
  inner[0] = 300
  s.push(9)
  s[1] = 7
  inner[1] = 400
  a[2] += 1
  check("[k] slice of a slice", inner, "\[301, 400]")
  check("[k] array under it", a, "\[10, 20, 301, 400, 50]")
  check("[k] slice that grew", s, "\[20, 7, 44, 9]")

  # A slice that grows gets elements of its own; one that shrinks shares on.
  a = numbers(typed)
  pushed = a[1..3]
  pushed.push(6)
  pushed[0] = 0
  unshifted = a[1..3]
  unshifted.unshift(6)
  unshifted[1] = 0
  inserted = a[1..3]
  inserted.insert(1, 6)
  inserted[0] = 0
  check("[k] array after growing slices", a, "\[1, 2, 3, 4, 5]")
  check("[k] push", pushed, "\[0, 3, 4, 6]")
  check("[k] unshift", unshifted, "\[6, 0, 3, 4]")
  check("[k] insert", inserted, "\[0, 6, 3, 4]")
  s = a[1..3]
  check("[k] pop", s.pop, "4")
  s[1] = 30
  check("[k] shift", s.shift, "2")
  s[0] += 1
  check("[k] array after pop and shift", a, "\[1, 2, 31, 4, 5]")
  s = a[0..2]
  s.delete_at(0)
  check("[k] delete_at on slice", s, "\[2, 31]")
  check("[k] array after delete_at", a, "\[2, 31, 31, 4, 5]")
  s.clear
  check("[k] array after clear", a, "\[2, 31, 31, 4, 5]")

  # The array may grow and shrink; its slices stay with it.
  a = numbers(typed)
  s = a[2..4]
  i = 0
  while i < 100
    a.push(i)
    i += 1
  a[2] = 30
  s[1] = 40
  check("[k] array grew", a.size, "105")
  check("[k] slice of it", s, "\[30, 40, 5]")
  check("[k] array", a[3], "40")
  a = numbers(typed)
  s = a[2..4]
  a.pop
  check("[k] array popped", s, "\[3, 4, 5]")
  a.push(50)
  check("[k] array popped and pushed", s, "\[3, 4, 50]")
  a.shift
  a[1] = 30
  check("[k] array shifted", s, "\[30, 4, 50]")
  a.unshift(1)
  a.unshift(0)
  check("[k] array unshifted", s, "\[2, 30, 4]")

  # Methods that write in place.
  a = numbers(typed)
  s = a[1..3]
  s.map! -> (x) x * 10
  check("[k] map! on slice", a, "\[1, 20, 30, 40, 5]")
  a.map! -> (x) x + 1
  check("[k] map! on array", s, "\[21, 31, 41]")
  s.sort! -> (x, y) y <=> x
  check("[k] sort! on slice", a, "\[2, 41, 31, 21, 6]")
  a.sort!
  check("[k] sort! on array", s, "\[6, 21, 31]")
  s.rotate!
  check("[k] rotate!", a, "\[2, 21, 31, 6, 41]")
  s.fill(0)
  check("[k] fill", a, "\[2, 0, 0, 0, 41]")

  # Copies.
  a = numbers(typed)
  s = a[1..3]
  copy = s.dup
  copy[0] = 20
  check("[k] dup copies", s, "\[2, 3, 4]")

  # Read-only.
  s = a[1..3].freeze
  check("[k] frozen?", s.frozen?, "true")
  check("[k] array frozen?", a.frozen?, "false")
  check("[k] frozen set", attempt() -> s[0] = 9, frozen)
  check("[k] frozen +=", attempt() -> s[0] += 9, frozen)
  check("[k] frozen push", attempt() -> s.push(9), frozen)
  check("[k] frozen pop", attempt() -> s.pop, frozen)
  check("[k] frozen shift", attempt() -> s.shift, frozen)
  check("[k] frozen unshift", attempt() -> s.unshift(9), frozen)
  check("[k] frozen insert", attempt() -> s.insert(1, 9), frozen)
  check("[k] frozen delete_at", attempt() -> s.delete_at(1), frozen)
  check("[k] frozen clear", attempt() -> s.clear, frozen)
  check("[k] frozen fill", attempt() -> s.fill(9), frozen)
  check("[k] frozen sort!", attempt() -> s.sort!, frozen)
  check("[k] frozen rotate!", attempt() -> s.rotate!, frozen)
  mapped = attempt() ->
    s.map! -> (x) x + 1
  check("[k] frozen map!", mapped, frozen)
  check("[k] frozen slice", s, "\[2, 3, 4]")
  a[1] = 20
  a.push(6)
  a[2] = 30
  check("[k] array stays writable", s, "\[20, 30, 4]")
  part = s[1..2]
  check("[k] slice of a frozen slice", attempt() -> part[0] = 9, frozen)
  check("[k] and what it shows", part, "\[30, 4]")
  copy = s.dup
  copy[0] = 2
  check("[k] dup is writable", copy, "\[2, 30, 4]")

  # Freezing the array leaves the slices cut before alone.
  s = a[1..3]
  a.freeze
  check("[k] frozen array", attempt() -> a[0] = 9, frozen)
  check("[k] slice cut after", a[0..1].frozen?, "true")
  s[0] = 21
  check("[k] slice cut before", a, "\[1, 21, 30, 4, 5, 6]")

# Nested arrays: the slice shares the rows, and freezing it freezes them.
rows = [[1, 2], [3, 4], [5, 6]]
s = rows[0..1]
s[0][0] = 10
s[1] = [30, 40]
check("nested", rows, "\[\[10, 2], \[30, 40], \[5, 6]]")
s.freeze
check("nested frozen row", attempt() -> rows[0][0] = 9, frozen)
check("nested row outside", attempt() -> rows[2][0] = 9, "wrote 9")
check("nested frozen?", rows[1].frozen?, "true")
rows[0] = [7]
check("nested new row", s, "\[\[7], \[30, 40]]")
table = {"row" => [1, 2]}
[table].freeze
check("array in a hash", attempt() -> table["row"][0] = 9, frozen)

# Typed parameters.
-> add_to_each(a, n, by) (i64[] i64 i64) i64
  i = 0 ## i64
  while i < n
    a[i] = a[i] + by
    i += 1
  i

-> set_first(a, v) (f64[] f64) f64
  a[0] = v
  v

a = numbers(true)
add_to_each(a[1..2], 2, 100)
check("typed parameter", a, "\[1, 102, 103, 4, 5]")
s = a[1..2].freeze
check("typed parameter, frozen", attempt() -> add_to_each(s, 2, 100), frozen)
check("typed parameter, nothing to write", attempt() -> add_to_each(s, 0, 100), "wrote 0")
check("typed parameter, unchanged", a, "\[1, 102, 103, 4, 5]")
f = f64[3]
set_first(f[1..2], ~2.5)
check("f64 parameter", f[1], "2.5")
s = f[1..2].freeze
check("f64 parameter, frozen", attempt() -> set_first(s, ~9.5), frozen)
f[2] = ~3.5
check("f64 slice", s, "\[2.5, 3.5]")

# Bytes.
b = u8[4]
s = b[1..2]
s[0] = 7
b[2] = 8
check("u8", s[0] + s[1], "15")
check("u8 array", b[1], "7")
s.freeze
check("u8 frozen", attempt() -> s[0] = 9, frozen)

# A range held in a variable cuts the same slices as a literal.
-> pick(x, r)
  x[r]

-> window(from, n)
  from...from + n

-> from_local(r)
  a = i64[5]
  a[1] = 11
  a[2] = 12
  a[r]

+ Signal
  -> new(@samples, @span)
    @tail = -2..-1

  -> cut(r)
    @samples[r]

  -> spanned
    @samples[@span]

  -> tail
    @samples[@tail]

SPAN = 1..2
SAMPLES = i64[4]
-> spanned
  SAMPLES[SPAN]

r = 1..3
exclusive = 1...3
negative = -3..-2
beyond = 7..9
reversed = 3..1
kinds.each -> (typed)
  k = typed ? "i64" : "boxed"
  a = numbers(typed)
  s = a[r]
  s[0] = 20
  a[2] = 30
  check("[k] variable", s, "\[20, 30, 4]")
  check("[k] variable, array", a, "\[1, 20, 30, 4, 5]")
  check("[k] variable, exclusive", a[exclusive], "\[20, 30]")
  check("[k] variable, negative", a[negative], "\[30, 4]")
  check("[k] variable, beyond the end", a[beyond] == nil, "true")
  check("[k] variable, reversed", a[reversed], "\[]")
  check("[k] variable, of a slice", a[r][exclusive], "\[30, 4]")
  check("[k] branch", a[typed ? 0..1 : 1..2].size, "2")
  either = 2
  check("[k] number at first", a[either], "30")
  either = 0..1 if typed
  check("[k] number or range", a[either], typed ? "\[1, 20]" : "30")
  check("[k] function", a[window(1, 2)], "\[20, 30]")
  s = pick(a, r)
  s[2] = 40
  check("[k] parameter", a, "\[1, 20, 30, 40, 5]")
  check("[k] parameter, number", pick(a, 4), "5")
  signal = Signal.new(a, 0..1)
  s = signal.cut(3..4)
  s[1] = 50
  check("[k] method", a, "\[1, 20, 30, 40, 50]")
  check("[k] method, number", signal.cut(4), "50")
  check("[k] instance variable", signal.spanned, "\[1, 20]")
  check("[k] instance variable, negative", signal.tail, "\[40, 50]")

  s = a[r].freeze
  check("[k] variable, frozen", attempt() -> s[0] = 9, frozen)
  check("[k] variable, frozen push", attempt() -> s.push(9), frozen)
  a[1] = 21
  check("[k] variable, array stays writable", s, "\[21, 30, 40]")
  s = pick(a, exclusive).freeze
  check("[k] parameter, frozen", attempt() -> s[0] = 9, frozen)
  check("[k] array frozen?", a.frozen?, "false")

check("local array", from_local(1..2), "\[11, 12]")
check("local array, number", from_local(2), "12")
SAMPLES[2] = 5
check("top-level names", spanned(), "\[0, 5]")
spans = [0..1, 2...4]
check("ranges in an array", spans.map(-> (x) pick([1, 2, 3, 4], x)), "\[\[1, 2], \[3, 4]]")
check("range as a key", {1..3 => "x"}.size, "1")

# Bounds that do not fit into a packed value.
far = i64[600004]
far[600001] = 5
r = 600000..600002
check("far range", far[r], "\[0, 5, 0]")
check("far range, parameter", pick(far, r), "\[0, 5, 0]")
r = 600000...600002
check("far range, exclusive", far[r], "\[0, 5]")
check("far range, beyond the end", numbers(true)[r] == nil, "true")

b = u8[4]
r = 1..2
s = b[r]
s[0] = 7
check("u8 variable", b[1], "7")
check("u8 variable, size", s.size, "2")

exclusive = 1...3
negative = -3..-1
check("string", "hello"[r], "el")
check("string, exclusive", "hello"[exclusive], "el")
check("string, parameter", pick("hello", negative), "llo")
check("string, several bytes", pick("héllo", r), "él")
check("string, long", pick("a string that is not packed", 2..7), "string")
