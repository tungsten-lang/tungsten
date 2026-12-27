# Several arguments passed to a one-parameter method build that parameter from
# the receiver's own class, when its constructor takes that many:
# p.distance(2, 3, 4) is p.distance(Point.new(2, 3, 4)).
+ Point
  -> new(@x, @y, @z) ro

  -> to(other)
    "[@x],[@y],[@z] to [other.x],[other.y],[other.z]"

+ Corner < Point
  -> name
    "corner"

+ Trail
  -> new(@start, @finish) ro

  -> add(*stops)
    stops.size

p = Point(3, 4, 5)
<< p.to(Point(0, 0, 0))
<< p.to(2, 3, 4)
<< Corner.new(1, 1, 1).to(7, 8, 9)
[p, Corner.new(6, 6, 6)].each -> (from)
  << from.to(1, 2, 3)

# A `*rest` parameter takes every argument itself.
<< Trail.new(1, 2).add(8, 9)

# No constructor takes two arguments here, so the call is an error.
begin
  [p].each -> (from)
    << from.to(1, 2)
rescue e
  << "two arguments rejected"
