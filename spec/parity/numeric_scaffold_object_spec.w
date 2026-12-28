# An object made by `new` on a numeric class holds no number. It equals itself
# only, is unordered, and has a text; each of these used to recurse until the
# stack ran out.
made = Int.new
<< made == made
<< made == 1
<< made != 1
<< 1 == made
<< made < 1
<< made > 1
<< (made <=> 1) == nil
<< Integer.new == 1
<< Float.new == ~1.0
<< Float.new.to_s
<< "text [Float.new]"
<< (3 <=> 4)
<< (~2.5 <=> 1)
<< (1/3 <=> 1/2)

# The word of an Instant converts back.
start = wvalue_from_bits((-2251799813685248) ## i64)
<< type(start)
<< start == Instant.from_millis(0)
