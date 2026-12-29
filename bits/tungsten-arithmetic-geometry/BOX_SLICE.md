# Exact sections of four intervals

Use `tungsten-arithmetic-geometry/box_slice`. For four integer
widths, `BoxSlice.six(a,b,c,d,t)` returns six times the measure
in the first three coordinates of the section where the four
coordinates sum to `t`. Subtract the lower endpoints from the
target before calling. To work on a circle, enumerate the relevant
lifts separately. For intervals in units of 1/P, divide the result
by $6P^3$.

Start with the simplex of nonnegative first three coordinates of
sum at most $t$. Inclusion-exclusion for each violated upper
bound translates such a simplex and gives the alternating sum of
positive-part cubes over subsets of the four widths. The last
subset vanishes. Reflection around the box center exchanges
$t$ with the sum of widths minus $t$. For example, the central
section of the unit box returns 4, for volume 2/3.

Widths must be in 0 through 1,000,000. Empty and degenerate
sections return zero. A nonempty section of reflected depth
above 1,000,000 raises. These limits keep individual cubes at
most $10^{18}$ and the signed partial sums between $-7\cdot10^{18}$
and $7\cdot10^{18}$ in i64. The spec covers reflection, unequal
widths, endpoints, a plateau, and the arithmetic guards.
