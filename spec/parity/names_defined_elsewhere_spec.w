# Names that are defined, but not above the line that reads them or not in the
# reader's own scope. None of them is an undefined name.
#
# Cross-engine parity spec (scripts/parity.sh).

# Assigned later in the loop body: the value of the previous pass.
i = 0
while i < 3
  if i > 0
    << "previous = [previous]"
  previous = i * 2
  i += 1

-> last_square(n)
  k = 0
  while k < n
    if k > 0
      << "square = [square]"
    square = k * k
    k += 1
  square
<< last_square(3)

# A top-level name read in a function defined above its assignment.
-> show_limit
  << "limit = [limit]"
limit = 7
show_limit()

# Implicit self: a method and an accessor of the class, or of its parent.
+ Vessel
  ro :level

  -> new
    @level = 4

  -> spare
    level * 2

+ Tank < Vessel
  -> show
    << "tank [level] [spare]"
Tank.new.show

# Block implicits, a block parameter and a captured name.
offset = 10
<< [1, 2].map -> item * 2
<< [1, 2].map(-> (x) x + offset)

# The same implicit name inside a collection or a nested statement.
pairs = []
[[1, 2], [3, 4]].each -> pairs.push([item[1], item[0]])
<< pairs
pairs = []
[5, 6].each -> pairs.push({n: item})
<< pairs[0][:n] + pairs[1][:n]
[1, 2].each ->
  case
  when item > 1
    << "big"
  else
    << "small"
[1, 0].each ->
  begin
    << 10 / item
  rescue e
    << e.message

[[1, 2]].each ->
  a, b = item
  << b - a

# self outside a class.
<< self == nil

# A unit as a bare value, and a constant.
<< (3 km | m)
<< (3 kilometers | m)
<< (π > ~3.14)
