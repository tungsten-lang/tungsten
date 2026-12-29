# Covers of the zero section by cyclic intervals

Import `tungsten-arithmetic-geometry/cyclic_sections`. Start
with `g = CyclicSections.new(m,b,a,c)`, where $2\le m\le256$,
$0<b<m$ and $a,c$ are residues from 0 through $m-1$.

`g.add([i,j,k,l],u,v)` adds $m$ boxes, one per residue $t$.
Their first three lower endpoints are $(t,at+u,ct+v)$ and
the fourth makes their sum $b+1$ modulo $m$. All intervals
proceed in the positive direction starting at their lower
endpoint. Both shifts must be residues. All four lengths
are in $[1,m]$ and sum to at most $m+2$. The sum of the
four offsets within a box is at most $m-2$, so every box
avoids the forbidden sum $b$.

The return value counts newly covered tuples at sum zero.
`g.colors` includes all boxes added, even duplicates.
`g.missed()` counts the remaining tuples out of $m^3$.
A value of zero proves coverage. One can use a different
list of lengths at each call.

For example, these six additions cover all 4096 tuples.
```
g = CyclicSections.new(16,8,1,2)
[0,59,102,127,213,170].each -> (r)
  g.add([4,4,5,5],r / 16,r%16)
if g.missed() != 0 then raise "incomplete"
```

For an offset triple $(x,y,z)$ the fourth offset must be
$m-1-b-x-y-z$. The valid triples project to
$(y+u-ax,z+v-cx)$, which labels a whole orbit of size $m$
on the zero section. A Boolean table of $m^2$ entries
therefore suffices. Each call visits at most $ijk$ triples.
The typed kernel `mark` assumes validated arguments.

`g.multiplier(d)` accepts a positive integer and returns
the least $r$ in $[1,m-1]$ with $-rd=b\bmod m$, or $-1$
when none exists. Given a full cover and such an $r$,
multiply coordinates in $(1/d)\mathbb Z$ by $rd$ and
reduce modulo $m$. The pulled back colors preserve the
separation of sum zero from sum $-1$.

Run `bin/tungsten bits/tungsten-arithmetic-geometry/spec/cyclic_sections_spec.w`.
