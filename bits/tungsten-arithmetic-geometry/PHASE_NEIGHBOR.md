# Two tests at the neighbors of an odd prime

`use tungsten-arithmetic-geometry/phase_neighbor` extends the
one-sided half-phase tests in [PHASE_PARITY](PHASE_PARITY.md).
The functions take **the prime**, with a cap of 3,000,000.
They return sufficient witnesses. Failure is inconclusive.

* In dimension $p-1$, `PhaseNeighbor.digits(p)` for $p\ge7$
  returns the two digits of $V'(0)/p$ modulo $p^2$ (low first)
  and $V''(0)/p$ modulo $p$, where $V(W)=\prod(W-j^2)$ for
  positive odd $j<p$. Any nonzero digit suffices. The product
  loop has constant storage, with coefficients split in base
  $p$ so all arithmetic fits signed 64 bits even at the cap.
  `PhaseNeighbor.certifies(p)` checks the digits and also
  accepts the separate boundary case $p=5$.
* In dimension $p+1$, `PhaseNeighbor.plus_order(p)` for $p\ge3$
  returns the order of two if it is even or equal to $(p-1)/2$,
  and zero otherwise. It uses successive doublings.

```text
use tungsten-arithmetic-geometry/phase_neighbor
<< PhaseNeighbor.digits(16843)    # [0, 1690, 13840]
<< PhaseNeighbor.plus_order(7)    # 3
<< PhaseNeighbor.plus_order(31)   # 0
```

The reason is that a rational irreducible factor of the signed
critical polynomial distinct from its reflection must be monic
in primitive normalization, and these two factors cannot exhaust
the polynomial. See `openai/rounding/correlated/further/round4/NEIGHBOR.md`
in the math checkout for the written proof and independent checks.
