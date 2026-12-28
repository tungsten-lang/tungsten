# Critical points at the prime two

`use tungsten-arithmetic-geometry/dyadic_critical` loads the local
count for the derivative of a product on an odd number of consecutive
integers. Use centered nodes $-r,\ldots,r$, $h=2r+1$. All methods
require odd integer lengths from 3 to 2147483647. The length bound
keeps integer arithmetic small.

* `DyadicCritical.counts(h)` returns the numbers of **roots** in
  unramified quadratic, unramified quartic and ramified quadratic
  orbits over the 2-adic rationals, in that order. Divide by the
  corresponding degree to get the numbers of irreducible factors.
* `DyadicCritical.depth(h)` returns $v_2(\lfloor(h+1)/4\rfloor)$.
  The first pair at a half-integral distance from the integers
  generating a ramified quadratic field by a square root of a unit
  occurs at that depth. It consists of opposite roots.
* `DyadicCritical.prime_witness(h)` returns `[h,depth]` for primes
  and `[]` for composites. For primes, 1 and one signed root per
  opposite pair are linearly independent over the rationals.
  For a composite the same implication requires a separate
  irreducibility proof for the polynomial on the squared roots.
  No claim of dependence follows from an empty result.

## Algorithm

At an odd parent of size $m>1$ take the even child of size
$n=2\lfloor(m+1)/4\rfloor=2^a q$ with $q$ odd. Its equal splits
yield $2^a$ odd children of size $q$, alongside the odd sibling
of size $m-n$. Between these odd levels there are $2^a$ roots.
Of these, $2^{1+\lfloor a/2\rfloor}$ belong to unramified quartics
for even $a$ or ramified quadratics for odd $a$. All others belong
to unramified quadratics. The recursion visits only one copy of
each group of identical children and multiplies by its multiplicity.

For the proof, including the cancellation that isolates the
distinguished pair, see the companion math repository,
`openai/rounding/correlated/further/round3/PRIMES.md`.
`local.w` there verifies the counts directly from coefficients.
The existing `PhaseParity.certificate` and its witness format
are unchanged.
