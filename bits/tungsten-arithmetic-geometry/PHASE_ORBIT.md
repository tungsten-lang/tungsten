# Two local digits of the critical orbit

Import `tungsten-arithmetic-geometry/phase_orbit` and call
`PhaseOrbit.coefficients(p)` for an odd prime through 199.
The entries are the canonical residues modulo $p^2$ of the
coefficients of $f$ in the basis $1,T,\ldots,T^{k-1}$ with
$k=(p-1)/2$ and $T^k=p$. For instance at 11 the entries are
`[23,40,99,98,32]`. The third vanishes modulo 11 only.

The defining equation is $g=1$ modulo $T$,
$\sum c_m T^m g^{2m}=0$, $f=1/g$, where $c_m$ is the
coefficient of $t^{2m}/(2m)!$ in $t/\sinh t$. The derivative
in $g$ is one modulo $T$. Subtracting the residual adds at
least one digit of precision each time. Verify both the last
residual and the multiplicative inverse. Only $m\le2k$ can
contribute, since $c_m$ is integral at $p$ unless $m$ is a
positive multiple of $k$, and always has valuation at least
$-1$.

At $n=2p^2$ centered odd nodes the normalized even power
sums equal $c_m$ modulo $p^2$ for $p\ge5$ by expanding
$\sinh(nt)/(n\sinh t)$. The direct calculation uses the
positive half by symmetry. The base case $p=3$ has $k=1$,
and the same precision follows directly in degrees 0, 2, 4.
Each scaled coefficient includes the carry for $T^k=p$.
The range bound keeps the largest moment multiplication
below $p^8<2^{63}$ and a product coefficient accumulator
below $(1+p)kp^4$. Storage is linear in $p$.

For an even node count $h$ divisible by $p$ use the first
digit. If $p^2$ divides $h$ use both. A nonvanishing entry
gives one modular constraint on rational relations between
critical points. Concluding full independence from all entries
being nonzero also requires transitivity on reflected pairs.
The routine checks neither the global group nor these proof
hypotheses. See the outer orbit proof in round 6 of the
correlated rounding notes in the math repository.
