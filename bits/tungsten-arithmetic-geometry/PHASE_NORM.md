# A square test for centered critical roots

Use `use tungsten-arithmetic-geometry/phase_norm`.
`PhaseNorm.reject(q,p)` takes integers $2\le q\le10^{12}$ and
an odd prime $p\le4093$. A true result proves that
$$q\sum_{j=1}^q(2j-1)^{-2}$$
is a nonsquare in the rationals. False is inconclusive.

This expression has the square class of the product of the
$q-1$ critical points of the degree $q$ monic polynomial
on $(2j-1)^2$. Compare the constant and leading coefficients
of the derivative. Consequently rejection witnesses some
sign reversal of the product of their chosen square roots.

Put $u=p^e\le2q-1$ maximal, allowing $u=1$. Multiplying
the reciprocal sum by $u^2$ and reducing modulo $p^2$
leaves just the first $m$ odd reciprocal squares, where
$m$ counts odd multiples of $u$ in the original range.
All their denominators are units. For a unit sum use the
parity of $v_p(q)$ and the quadratic character of the
product of unit parts. For valuation one only an even
$v_p(q)$ gives a rejection. Higher valuations are skipped.

`PhaseNorm.residues(p)` prepares this test for repeated
use. Index $1\le m\le(p-1)/2$ gives the quadratic character
$1$ or $-1$ for a unit, $2$ for valuation one and $0$ for
higher valuation. Other indices are unused. The typed
kernel `table` assumes validated input. Append a reciprocal
square $1/d$ to $a/b$ by updating to $(da+b)/(db)$ modulo
$p^2$. The denominator is a unit square and the numerators
before reduction are bounded by $p^4+p^2$. Time and space
for the table are linear in $p$.

Run `bin/tungsten bits/tungsten-arithmetic-geometry/spec/phase_norm_spec.w`.
