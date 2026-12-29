# The order-two digit

Use `use tungsten-arithmetic-geometry/phase_quadratic` and
`PhaseQuadratic.digit(p)` for a prime $7\le p\le200000$ with
$p\equiv3\bmod4$. Invalid input raises. The return value is the
least nonnegative residue of
$$2[Y^{(p+1)/4}]\sqrt{C(Y)},\qquad
 C(Y)=\sum_{j\ge0}(2j)![t^{2j}]\frac{t}{\sinh t}\,Y^j.$$
The square root has constant term one. This coefficient
is the order-two term of the expansion in [PhaseOrbit](PHASE_ORBIT.md).
A zero says only that this first-digit test is inconclusive.

The implementation inverts the series for $\sinh(t)/t$,
rescales by the factorials, then takes a formal square root.
One field inversion gives the largest reciprocal factorial
and the others follow by descent. All required factorials
have index below $p$. The algorithm uses $O(p^2)$ field
operations and $O(p)$ storage. The upper limit keeps each
unreduced inner sum below $50000\cdot200000^2$, within
signed 64-bit arithmetic. Use `digit` as the checked entry
point. The typed kernel `evaluate` assumes validated input.

Run `bin/tungsten bits/tungsten-arithmetic-geometry/spec/phase_quadratic_spec.w`.
The regression values include 10 at 11 and 36 at 43.
