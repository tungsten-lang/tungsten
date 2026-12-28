# Rounding positive scales exactly

`use tungsten-arithmetic-geometry/scale_rounding`. Use integers and
`Rational` inputs. Indexing starts at zero. The functions reject approximate
inputs, invalid grids and empty open intervals. They never take a floating
logarithm.

```text
use tungsten-arithmetic-geometry/scale_rounding
<< ScaleRounding.first_power(3,81,true)                  # 5
<< ScaleRounding.nearest([2,3,9],6)                      # [0,1]
<< ScaleRounding.slope_interval([0,1,1,2])              # [1/3,1] (open)
band = RoundingInterval.new(Rational.new(87,16),Rational.new(136,25))
<< band.settled_pair(400)                                # [2175,2176]
<< band.settled_count                                    # 220
<< ScaleRounding.optimal_phases([2,3])                   # [5/18,[1/3,2/3]]
```

## Thresholds and observations

* `first_power(b,t,strict=false)` searches for the least nonnegative
  exponent with $b^n\ge t$, or $b^n>t$ in strict mode. Requires $b>1,t>0$.
  Exponential bracketing and bisection take $O(\log(n+2))$ exact power
  comparisons. Integer sizes can grow linearly in $n$.
* `nearest(grid,t2)` returns all indices minimizing $|\log(x/t)|$ for
  $t=\sqrt{t2}>0$. The grid must increase strictly through positive
  values. A switch between $x<y$ occurs exactly at $t^2=xy$. The full
  grid is validated even after a match. Linear time.
* `slope_interval(ticks)` assumes consecutive integer times and at least
  two integer observations $N_i$. It returns the two *excluded* endpoints
  of all $s$ such that some common $c$ gives $N_i=\lfloor is+c\rfloor$.
  Returns `nil` if impossible. The same slopes work with ceilings and a
  possibly different phase. The interval is the intersection, over $j>i$,
  of $((N_j-N_i-1)/(j-i),(N_j-N_i+1)/(j-i))$. Indeed the residuals
  $N_i-is$ must have diameter below one, and their maximum works as $c$.
  Quadratic time, constant extra space apart from big integers.

## Uncertainty about a slope

For an open interval $(A,B)$, `crossings(h)` counts integers strictly
between $hA$ and $hB$ for $h\ge1$. If none occur, `settled_pair(h)`
returns the common pair $[\lfloor hs\rfloor,\lceil hs\rceil]$ for every
admissible $s$. Otherwise it returns `nil`. `settled_count` counts **all**
such positive lengths. Put $N=\lfloor1/(B-A)\rfloor$. Beyond $N$ there
is always a crossing. Through $N$ there can be at most one, so the count is
$2N+F(N,A)+F(N,-B)$ where `RoundingInterval.floor_sum(n,x)` computes
$F(n,x)=\sum_{k=1}^n\lfloor kx\rfloor$. Two Euclidean descents suffice.
The number of divisions is logarithmic in the input denominators.

## Choosing a distribution over shifted grids

On a log circle of circumference $\log B$, each phase chooses a grid
$zB^{\mathbb Z}$. Round down and measure the expected ratio of output
to input, minimized over inputs (infimum). For distinct phases in
circular order let $g_i>1$ be ratios across successive gaps, including
the wrap. Then $B=\prod g_i$. Set $c=1-1/B$.

* `optimal_phases(ratios)` returns $[L,w]$ where
  $L=c/\sum_i(g_i-1)$ and $w_i=L(g_i-1)/c$ is the probability at the
  **start** of gap $i$. This is the unique optimum for those positions.
* `can_retain(B,probabilities,L)` solves the inverse decision problem.
  Given positive probabilities summing to one, can some placement
  guarantee $L>0$? The test is $\prod_i(1+cw_i/L)\ge B$. Optimal
  placements may have irrational ratios. This test remains exact.
  Both routines use a linear number of rational operations.

To see both bounds, write $R_i$ for retention just before phase $i$.
Across a jump and the following gap, $g_iR_{i+1}=R_i+cw_i$.
Summing gives $\sum_i(g_i-1)R_{i+1}=c$. Multiplying gives
$\prod_i(1+cw_i/R_i)=B$. Each bound is tight by taking all $R_i$
equal. The recurrence has a unique cyclic solution since its
one-turn contraction is $1/B$.

Satori's `import scale_rounding` provides the arithmetic lemmas
`cell`, `block`, `phase`, `crossing`, `gap`, `prefer_left`,
`phase_budget`, `equalize`, `dual_step`, `tail_step` and `paired_square`, each prefixed
by `scale_rounding.`. The spec illustrates the interface and reports
dependencies. These lemmas do not certify the Tungsten implementation.
