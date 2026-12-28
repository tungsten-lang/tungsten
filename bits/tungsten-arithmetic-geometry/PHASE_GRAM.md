# Exact rational tests for one-sided half phases

`use tungsten-arithmetic-geometry/phase_gram` supplies the
linear algebra for a vector of totally real algebraic frequencies.
Form the normalized trace matrix $T_{ij}=t(z_i z_j)$, including
$z_0=1$. Here $t$ is the average of the conjugates. The client
must certify these moments. `PhaseGram.new(T)` checks shape,
symmetry, exact entries and normalization. It cannot check that
the supplied moments are correct for the intended frequencies.

* `parity()` finds a row-space vector with odd denominators,
  an even leading numerator and odd remaining numerators.
  Clearing denominators gives the integer witness. Gauss–Jordan
  elimination picks a pivot of least 2-adic valuation among all
  remaining entries, detected by an even denominator in a ratio.
  The reduced basis therefore has odd denominators. Pivot columns
  form an identity matrix, so residues on those columns determine
  all others. This works even when clearing the input denominators
  and reducing immediately modulo two would lose rank.
* `direction()` finds a row-space vector with entries at least
  one for $K_{ij}=T_{ij}-T_{0i}T_{0j}$, $i,j>0$. It tries every
  full-rank set of pivot columns and sets those coordinates to
  one. Given any feasible vector, if the tight columns have
  insufficient rank, choose a nonzero row-space displacement
  vanishing on them. Pick the sign that decreases a slack
  coordinate and move to the first new tight constraint. The
  tight rank increases. Hence this finite search is complete,
  though exponential in the worst case. Use small matrices.

Each method returns an empty array exactly when its test fails.
Both must succeed to approach the half vector strictly from one
side. See `openai/rounding/correlated/further/round4/GRAM.md`
in the math checkout for the proof.

```text
use tungsten-arithmetic-geometry/phase_gram
# sqrt(2), sqrt(3), sqrt(2)+2*sqrt(3)
g = PhaseGram.new([[1,0,0,0],[0,2,0,2],[0,0,3,6],[0,2,6,14]])
<< g.direction()   # entries 1, 1, 3
<< g.parity()      # nonempty
```
