# A signed cycle test for rational independence

`use tungsten-arithmetic-geometry/phase_support`

```text
v = PhaseSupport.initial(5)
v = PhaseSupport.keep(5,v,[1,-4])
v = PhaseSupport.keep(5,v,[1,1,-3])
```

Start from `initial(r)` for $1\le r\le4096$. Feed each
returned list to `keep(r,list,cycles)` for an element of
the same signed permutation group on $r$ pairs. The cycle
lengths have absolute sum $r$, with a negative sign when
one turn exchanges the two signed representatives. The
example leaves just `[4,2]` after the first call and no
candidates after the second. An empty result certifies
rational independence of 1 and all the coordinates **if**
the entries are irrational, and the supplied permutations
come from rational automorphisms acting on them as specified.
The helper does not establish either hypothesis. A nonempty
list is inconclusive. The returned list need not be sorted.

Take the images of the entries modulo the rationals. Link
two that occur together in a minimal dependence. The union
of translates of any nonsingleton connected component is
invariant, say of size $n$. Each component in this union
has the same size, with a common prime divisor $d$.
An element fixing the pairs in this union individually has
constant sign on each component. Otherwise subtracting
the signed image of a minimal dependence gives a strictly
smaller dependence.

Thus some selection of cycles has total length $n$ and
after raising to the least common multiple of **selected**
lengths, a multiple of $d$ entries are negated. These come
from exactly the negative cycles with maximal selected
2-part. The code filters the pairs `[n,d]` by subset sums
for each possible maximal 2-part. At that cut the negative
cycles contribute to `flip`. Smaller cycles and the remaining
positive cycles contribute to `plain`. If the flipped length
is zero, `marked` enforces that at least one positive cycle
attained the cut. The descending sums use each cycle once.
The code checks the degree and cycle bounds. Always obtain
the starting list via `initial`, since a truncated list can
omit valid candidates.

Run `bin/tungsten bits/tungsten-arithmetic-geometry/spec/phase_support_spec.w`.
