# A top-level variable that starts as a literal reads as its current value in
# functions, wherever the later assignment is nested.

in_elsif = 1
in_condition = 1
in_when = 1
in_when_else = 1
in_hash = 1
in_rescue = 1
in_ensure = 1
in_ternary = 1
in_unless = 1
in_interpolation = 1
in_block = 1
in_with = 1

-> show
  << "elsif [in_elsif] condition [in_condition]"
  << "when [in_when] else [in_when_else]"
  << "hash [in_hash] ternary [in_ternary] unless [in_unless]"
  << "rescue [in_rescue] ensure [in_ensure]"
  << "interpolation [in_interpolation] block [in_block] with [in_with]"

n = 5
if n == 1
  nil
elsif n == 5
  in_elsif = 2
if n == 1
  nil
elsif (in_condition = 2) == 1
  nil
case n
when 5
  in_when = 2
case n
when 1
  nil
else
  in_when_else = 2
h = {k: (in_hash = 2)}
begin
  raise "x"
rescue err
  in_rescue = 2
begin
  nil
ensure
  in_ensure = 2
y = n == 5 ? (in_ternary = 2) : 0
unless n == 1
  in_unless = 2
<< "[in_interpolation = 2]"
[1].each -> (x)
  in_block = 2
with q in [1]
  in_with = 2
show()
