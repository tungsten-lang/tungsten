# All first digits on a prime outer orbit

Import `tungsten-arithmetic-geometry/phase_rows`. For odd
primes $3\le p\le4093$, `PhaseRows.digits(p)` gives the
$(p-1)/2$ coefficients of [PhaseOrbit](PHASE_ORBIT.md)
modulo $p$ in a typed array. Use `PhaseQuadratic.digit`
when only the order-two character is needed. PhaseRows
supports larger primes than the two-digit lift at the
cost of giving just the first residue at each index.

Write $c_j=(2j)![t^{2j}]\,t/\sinh t$, $C(Y)=\sum c_jY^j$.
The polynomial $B$ of returned coefficients satisfies
$B(Y C(Y)^2)=C(Y)$ modulo $Y^{(p-1)/2}$. By formal
inversion its coefficient at $i$ is
$[Y^i]C^{1-2i}/(1-2i)$. The algorithm finds the $c_j$
by multiplying back by $\sinh t/t$. At each $i$ use
$CA'=(1-2i)C'A$ through degree $i-1$ for $A=C^{1-2i}$.
None of the required denominators vanishes. The typed
kernel `compute` expects validated input. Time is cubic
and space linear in $p$. Unreduced sums are bounded by
$p^4$, including the weighted derivative sum.

Run `bin/tungsten bits/tungsten-arithmetic-geometry/spec/phase_rows_spec.w`.
