# Projected rounding with different periods

`use tungsten-arithmetic-geometry/grouped_rounding` loads an exact
extension of [correlated rounding](CORRELATED_ROUNDING.md).

`GroupedRounding.project(xs,periods)` returns the key, nearest
projected integer point and signed residual. The coordinates must
be exact and sum to zero. The periods are positive integers with
one entry per coordinate, at least two entries. Two keys coincide
exactly when their projected points differ by a multiple of the
corresponding period in **each** coordinate.

For $s$ coordinates lift a projected point to the unique integer
vector with sum $t$ in $[0,s)$. Record $t$ followed by the lift's
coordinate residues. Integer differences imply identical fractions
$t/s$, hence identical sums. With a fixed sum the residues are subject
to one congruence modulo $g=\gcd(p_1,\ldots,p_s)$. It is sufficient
by Bézout. Thus `GroupedRounding.count(periods)` is $s\prod_i p_i/g$.
The final residue need not follow from the others.

```text
use tungsten-arithmetic-geometry/grouped_rounding
<< GroupedRounding.count([4,6,12])                   # 432
<< GroupedRounding.separator([1,-1],[6,6])[1]       # 12
```

`separator(totals,weights)` returns `[key,count]` for the following
problem. Each point has $s$ group totals summing to zero. Group $j$
is split into positive integer shares $c_i$ summing to $w_j$.
Selecting a different point for each share, form the sum of
$c_i/w_j$ times the corresponding total. A common key prevents
this sum from being $+1$ or $-1$.

The method scales the totals by $(s-1)/2$ and uses
$p_j=(s-1)w_j$. Each projected share differs from its value at a
fixed point of that color by a multiple of $s-1$. In each group
the residuals average within the original strict or weak coordinate
bounds. The mixed residual sum therefore lies strictly between
$\pm(s-1)/2$. This excludes both targets.

The companion Satori module `phase_tail` concerns sharp bounds on
a different kind of correlated error. For sample index $n$, assume
$(n+2)|f(n)-g(n)|\le B$, $g(n)\le M$ and $g$ returns above every
$t<M$ at arbitrarily large indices. `phase.alternatives` proves
that the supremum of $f$ is $M$ or an actual sample value.
`phase.sandwich` and `phase.finite_tests` supply a certified
finite-prefix criterion at arbitrary positive tolerance. The
statements do not assume that $f$ converges.

## Bounds for the full separator problem

`GroupedRounding.universal(s)` returns `[lower, upper, density]`.
The domain consists of **all** real zero-sum vectors of length $s$.
One may use a different vector of the same color at each coordinate,
with repetitions, and the selected entries must never sum to $-1$.
The lower bound does not automatically apply to a restricted image
or to geometric copies.

The density is the central slice coefficient

$$d_s=\frac{\sum_{0\le j<s/2}(-1)^j\binom sj(s/2-j)^{s-1}}{(s-1)!}.$$

The count is between $\lceil s^{s-1}/d_s\rceil$ and $s(s-1)^{s-1}$.
The first four intervals are $[2,2],[12,12],[96,108],[1044,1280]$.
See `openai/rounding/correlated/further/UNIVERSAL.md` in the math
checkout for the proof and `universal.w` there for an independent
check using integer convolutions and finite differences.

The Satori module also provides `phase.inward`, which excludes the
lower extreme near a recurrent peak when the next coefficient has
a strict sign, and `phase.truncated`, the exact prefix comparison
once the tail is bounded.
