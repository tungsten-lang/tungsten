# A coefficient is a quantity until the name is in scope.
symbolic = 3x
<< symbolic.to_s()
x = 2
y = 3
<< 3x
<< 12x²
<< xy
<< xy²
<< (xy)²
<< 4xy²
<< 4x*y
<< 6x/y
<< 3x**2
<< 3.5x
<< x + 3y - 2x
<< 2kg
<< 5m²
<< xy² - (xy)²
xy = xy + 1
<< xy
<< xy²
<< 3xy
xy = 5
<< 2xy²

-> compact_product(a, b)
  ab² + 3ab

-> exact_name(a, b, ab)
  ab² + 3ab

<< compact_product(3, 4)
<< exact_name(3, 4, 5)
<< 3x + 4y

# Products with multiple powered factors and Unicode names.
<< x²y
<< 3x²y
α = 2
β = 5
<< αβ²
<< 3αβ²
<< 4α
<< 2x² + 3y - 1
<< "[3x] [xy²]"

-> two_targets(x, y)
  xy, yx = 7, 8
  xy + yx

<< two_targets(3, 5)

# Keep explicit units available in scopes with matching variables.
m = 4
<< 3m
<< 3 m
<< 3 x
<< 3x/2
<< 3x*2
<< 3x**y
<< symbolic.to_s()
