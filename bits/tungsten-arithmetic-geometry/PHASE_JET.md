# Three blocks of critical polynomial coefficients

`use tungsten-arithmetic-geometry/phase_jet` adds a necessary
condition for a nonzero trace obstruction in dimension $h=p-1$.
It complements [the two low coefficients](PHASE_NEIGHBOR.md).
For a prime $23\le p\le32767$ put
$$V(W)=\prod_{1\le j<p,\ j\text{ odd}} (W-j^2),\quad
 c_j=[W^j]V'(W),\quad N=\lfloor p/4\rfloor-\lfloor p/6\rfloor.$$

* `PhaseJet.interval_size(p)` returns $N$. A short Bernoulli
  sum implies that at least one of the first $N$ coefficients
  has valuation exactly one.
* `PhaseJet.degrees(p,c)` takes the first
  $\max(N,3\lfloor(N-1)/2\rfloor)$ coefficients, constant
  first, as signed integers or representatives modulo $p^4$.
  It returns the surviving even degrees $2u\ge6$ for a
  hypothetical nonzero trace factor. An empty list certifies
  the sharp nearest-root phase formula **if the coefficients
  are correct**. A surviving degree is inconclusive. Invalid
  inputs such as a violation of the interval bound raise.
* `PhaseJet.admissible(p,z0,z1,z2)` tests whether there exist
  $A,B,U$ in $\mathbb F_p[W]/(W^u)$ with
  $(Z_0,Z_1,Z_2)=(U(A^2-WB^2),2UA,U)$. Each input is a
  nonempty array of the same length $u$, least degree first,
  with entries in $0,\ldots,p-1$. This algebraic test works
  for any odd prime through 32767. Divide out the common
  power of $W$ from $Z_2$, requiring the other blocks to be
  divisible by it. In the shortened ring with $Z_2$ a unit,
  the discriminant must be $W$ times a square. It suffices
  to check its first nonzero term. The all-zero triple passes.

`degrees` uses these blocks with $Z_i$ taken from coefficients
$c_{iu+j}/p^{3-i}$ reduced modulo $p$, for $0\le j<u$.
It checks all needed divisibilities. The arithmetic fits in
signed 64 bits after reducing inputs, since $2p^4<2^{63}$
through the cap. The discriminant calculation uses $O(u^2)$
operations in the worst case for one candidate. The early
first-digit tests usually leave no candidates.

See `openai/rounding/correlated/further/round5/JETS.md`
in the math checkout for the proof, `blocks.w` for an
exhaustive small-ring comparison, and `interval.w` for
independent prime checks. The unit tests use deliberately
synthetic arrays to exercise obstructions beyond the first
nonzero digit.
