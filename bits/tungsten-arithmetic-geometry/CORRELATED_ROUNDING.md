# Correlated rounding

`use tungsten-arithmetic-geometry/correlated_rounding` loads the exact
routines below. They use integers and `Rational` values and reject
approximate scalar inputs. For a single clock or a multiplicative
grid, see [scale rounding](SCALE_ROUNDING.md).

## Residues of one integer

Write $R_{d,a}(n)=\{(n+a)/d\}$ with $d$ a positive integer, $a$ an
integer, and braces denoting fractional part. Take $n$ uniform over a
complete common period. Two residues are generally dependent even
when their shifts differ.

```text
use tungsten-arithmetic-geometry/correlated_rounding
<< CorrelatedRounding.covariance(2,0,2,1)       # -1/16
<< CorrelatedRounding.moments([[2,0,1],[2,1,1]])  # [2,1/2,0]
```

* `residue(x,m)` returns the representative in $[0,m)$ for either sign.
* `covariance(d,a,e,b)` returns the exact covariance of $R_{d,a}$
  and $R_{e,b}$. For $g=\gcd(d,e)$ and $r=(b-a)\bmod g$, it equals
  $(g^2-1-6r(g-r))/(12de)$. Indeed conditioning on the common
  residue modulo $g$ leaves independent quotient digits. The
  conditional means have centered numerators $2u+1-g$ and
  $2((u+r)\bmod g)+1-g$ over $2d,2e$. Summing their product on
  either side of the wrap gives the formula.
* `moments([[d,a,w],...])` returns the lcm of denominators and the
  mean and variance of $\sum wR_{d,a}$. Weights can have either
  sign. The empty result is `[1,0,0]`. The lcm is a period, possibly
  larger than necessary. Work is quadratic in the number of terms
  and independent of the period length apart from integer bit costs.
  Zero variance certifies that the sum is constant at every phase.
  The formula makes no probabilistic prediction for a restricted
  phase distribution.

## Cyclic subsets

`cyclic_bounds(q,k,multiplicity=0)` returns two variance bounds for
$\sum_{i\in I}R_{q,-i}$ where $I$ is a $k$-subset of a cycle of
length $q$. The first is the exact minimum over all such sets,
$(1-M^{-2})/12$ with $M=q/\gcd(q,k)$. Equal spacing up to integer
rounding attains it. The second is a lower bound if each nonzero
difference occurs at least $\lambda$ times among ordered pairs in
$I$. Check that hypothesis separately. The routine rejects impossible
sizes, including $k(k-1)<\lambda(q-1)$. For example,
`cyclic_bounds(31,6,1)` gives `[80/961,400/961]`.

For a window of length $h$, its random count $X$ has mean $u=hk/q$
and variance at least both $\{u\}(1-\{u\})$ by integrality and
$u+\lambda h(h-1)/q-u^2$ by counting pairs. Complementary lengths
give equal variances. The second bound is stronger at the shorter
length by the size inequality. Sum the best bounds for $1\le h<q$
and divide by $2q$ to bound the target variance, since differences
of the residue sum are exactly $u-X$. This takes $O(q)$ steps for
positive $\lambda$ and only a gcd and arithmetic otherwise.

## Optimal cyclic shifts

`cyclic_extrema(values,k)` takes a nonincreasing exact profile of
length $q>0$ and returns `[marks,low,high]`. For the indicated
$k$ positions $I$, the cyclic sum $\sum_{i\in I} v_{(n-i)\bmod q}$
has minimum `low` and maximum `high`. This simultaneously maximizes
the minimum and minimizes the maximum over every $k$-subset.
For example, `cyclic_extrema([16,8,4,2,1],2)` gives `[[3,0],5,20]`.

Count the marks in each window of length $h$ ending at $n$.
Summation by parts weights these counts by the successive profile
drops. For any subset the cumulative discrepancy attains a minimum
and maximum, giving one endpoint with every count at most
$\lfloor hk/q\rfloor$ and another with every count at least
$\lceil hk/q\rceil$. The marks given by increments of
$\lfloor hk/q\rfloor$ stay between those bounds everywhere.
One pass computes both extremal sums.

## Quantizing a vector of sum zero

`project(xs,modulus)` takes $s\ge2$ coordinates of sum zero and a
positive integer modulus $K$. It returns `[key,point,residual]` with
$x=y+r$, $y=P k$ where $P$ subtracts the coordinate mean and $k$
is integral. The point minimizes squared distance over all projected
integer points. Among ties it maximizes $r_0$.

```text
<< CorrelatedRounding.project([1,-1,0],2)  # [[0,1,1],[1,-1,0],[0,0,0]]
```

Writing $a=(s-1)/(2s)$, every $|r_i|\le a$, with $r_0>-a$ and
$r_i<a$ for $i>0$. These strict inequalities survive selecting
different coordinates from different vectors. To see this, moving
$k_i$ by $\pm1$ changes the squared norm of $r$ by
$1-1/s\mp2r_i$. A tie that increases $r_0$ was excluded.
Existence follows by fixing $k_{s-1}=0$ and observing that bounded
loss bounds every difference $k_i-k_{s-1}$.

In particular $x-k$ has spread strictly below one. Up to a common
integer translation, the only candidates come from rounding up the
largest $j$ fractional parts for $0\le j<s$. The implementation scans
these cuts in $O(s^2)$ arithmetic operations and $O(s)$ live storage.
No tie between identical fractional parts can be split at a minimum,
as that would give spread one.

The key is the sum of a canonical integer lift in $[0,s)$, followed
by its first $s-1$ residues modulo $K$. Two keys agree precisely
when the two projected points differ by $K$ times an integer vector
of sum zero. There are $s K^{s-1}$ possible keys. For example, on a
zero-sum plane this gives a hexagonal quantizer with $3K^2$ keys.

## Correlated polynomial controls

`polynomial_range(lower,upper,limit,start=0)` accepts coefficient
bounds in ascending order and returns an enclosure of
$\sum_{i\ge j} c_i t^{i-j}$ for $0\le t\le$ `limit` and
$j=$ `start`. A Horner step maps $[a,b]$ into
$[\min(0,a)\,\mathrm{limit},\max(0,b)\,\mathrm{limit}]$ before
adding a coefficient interval. The empty suffix gives zero.
Use `start=1` for $(f(t)-f(0))/t$, including its extension to zero.
This can prove strict separation from an extreme value at zero.

When the same uncertainty occurs repeatedly, first express the
polynomial as a convex combination of control polynomials. For
paired errors $\eta,-\eta$, use the three quadratic Bernstein
controls for $(\eta,-\eta^2)$ on $[-1/2,1/2]$, namely
$(-1/2,-1/4),(0,1/4),(1/2,-1/4)$. Enclose **each** control
polynomial before taking the outer range.

Satori's `import correlated_rounding` supplies `joint.ramps`,
`joint.wrapped`, `joint.conditional`, `joint.move`, `joint.cell`,
`joint.mixed`, `joint.scale` and `joint.edge`, plus `joint.row`,
`joint.pairs`, `joint.dispersion` and `joint.complement` for cyclic
windows. `joint.abel` is summation by parts. The prelude proves
the corresponding arithmetic statements. The spec tests the
executable algorithms separately.
