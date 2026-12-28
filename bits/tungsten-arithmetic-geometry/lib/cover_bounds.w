# Equalities and deficits in the full separator problem. The volume
# computation remains available unchanged in GroupedRounding.
use tungsten-arithmetic-geometry/grouped_rounding

+ CoverBounds
  # [unrestricted lower bound, constructive upper bound, slice density].
  # Only four coordinates use the strict rigidity theorem.
  -> .universal(s)
    raw = GroupedRounding.universal(s)
    if s == 4 then return [raw[0]+1,raw[1],raw[2]]
    raw

  # Upper bound on the integral of the squared convolution of two
  # indicators of measures x and y on a compact connected abelian
  # group, and its deficit from the balanced pair bound.
  -> .energy(x,y)
    a = ScaleRounding.exact(x)
    b = ScaleRounding.exact(y)
    if b < a
      first = a
      a = b
      b = first
    if a < 0 || a+b > 1 then raise "pair masses must be nonnegative and sum to at most one"
    [a*a*b-a*a*a / 3,(b-a)**2*(b+5*a) / 12]
