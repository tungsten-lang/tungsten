# Half phases of reflected critical points

`use tungsten-arithmetic-geometry/phase_parity` loads a sufficient
test for a simultaneous one-sided limit. Suppose
$\alpha_j\in(j,j+1)$ are the critical points of $\prod_{i=1}^h(x-i)$.
For $2j<h$ put $\theta_j=\alpha_j$ in odd dimensions and
$\theta_j=2\alpha_j$ in even dimensions.

`PhaseParity.certificate(h)` returns `[test, prime, witness]`
when it certifies that $\{k\theta_j\}$ simultaneously approach
$1/2$ from below along an unbounded sequence of positive integers
$k$. Empty output is inconclusive. The implementation accepts
integer dimensions 4 through 32766 to bound intermediate products.
The proofs of the tests themselves have no such cutoff.

| Test | Dimension | Witness |
|---|---|---|
| `flip` | $p+1$ | $j$ with $2^j\equiv-1\bmod p$ |
| `constant` | $p-1$ | Nonzero $V'(0)/p$ modulo $p$ for the polynomial on odd squares |
| `parity` | $p$ | Odd number of pairs of roots reducing to 1 modulo 2 |
| `power` | $p$ | Odd part of $p-1$ is 1 |
| `series` | $p$ | A nonzero coefficient in an inverse power modulo $p$ |

For the last test write $p-1=2^e q$ with $q$ odd. Reverse the
derivative of the product on $-(p-1)/2,\ldots,(p-1)/2$, obtaining
$p A(Y^2)+aY^{p-1}$ with $A(0)=1$ and $\deg A<(p-1)/2$.
`PhaseParity.coefficient(p)` returns $q$ and the residue of
$[W^{(q+1)/2}] A(W)^{-q}$. It uses $A C'=-q A'C$ and the original
coefficients modulo $p^2$. Its time is quadratic in the worst case.
The auxiliary prime tests require odd primes through 32767,
at least 5 for `coefficient` and `constant`.

```text
use tungsten-arithmetic-geometry/phase_parity
<< PhaseParity.certificate(7)    # [series, 7, 5]
<< PhaseParity.certificate(8)    # [] (other arguments work here)
<< PhaseParity.certificate(102)  # [flip, 101, 50]
```

See `openai/rounding/correlated/further/round2/GALOIS.md` in
the math checkout for the number-theoretic proof, the broader
multi-prime test and an independent certificate verifier.
The library supplies witnesses. Field theory, simultaneous
approximation and the analytic error estimates are written proofs.
