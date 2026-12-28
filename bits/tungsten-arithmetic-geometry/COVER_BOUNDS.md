# Pair energy and four-coordinate covers

`use tungsten-arithmetic-geometry/cover_bounds` extends
[the full separator calculation](GROUPED_ROUNDING.md). Use
`CoverBounds.universal(s)` for the strengthened interval, with
the same return format as `GroupedRounding.universal(s)`.
The latter continues to give the volume bound. At $s=4$ they
return `[97,108,2/3]` and `[96,108,2/3]` respectively.

For two nonnegative exact masses with sum at most one,
`CoverBounds.energy(x,y)` returns an upper bound on the squared
$L^2$ norm of the indicator convolution and its loss against the
balanced bound. For $a=\min(x,y)$ and $b=\max(x,y)$ they are

$$a^2 b-a^3/3,\qquad (b-a)^2(b+5a)/12.$$

These add to $(a+b)^3/12$. The bound assumes normalized Haar
measure on a compact connected abelian group. The Satori module
`cover_energy` checks the algebra from the integral inequalities,
including the four-factor Cauchy step and the strict pair loss.
See `openai/rounding/correlated/further/round2/FOUR.md` in the
math checkout for the passage from arbitrary colorings to this
setting and the rigidity argument excluding equality.
