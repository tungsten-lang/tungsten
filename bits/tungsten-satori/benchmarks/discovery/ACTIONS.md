# Learning a grammar of polynomial updates

An input to `discover-structure` describes one step. For example, these
are the only two definitions supplied for `glide`.

```text
-> glide.x (a x y : ℝ) : ℝ := x + a
-> glide.y (a x y : ℝ) : ℝ := y + a*x
```

Two steps, first b then a, give (x+a+b, y+(a+b)x+ab). Substituting
a+b for the single parameter misses ab. Satori introduces a second
coordinate for the independent constant shift in y. It finds two ways
to represent the resulting family.

| Coordinates | Action on (x,y) | Composition, right argument first |
| --- | --- | --- |
| Direct | (x+p, y+px+q) | (p+u, q+v+pu) |
| Logarithmic | (x+p, y+px+q+p²/2) | (p+u, q+v) |

The second form wins under the current weights. An original step is
encoded as (a, −a²/2). In the nearby `flow` input the original formula
already includes a²/2. There the prover can use a single additive parameter.

## What is learned

Each family consists of one to three real scalar definitions with suffixes
`.x`, `.y`, `.z` in that coordinate order. The last one to three arguments
are the state, one per component. The preceding one to three arguments
are the step parameters. Binder names can differ between components.
The input is limited to 48 definitions per file. No target law, basis,
number of generators or theorem statement is supplied.

1. Subtract the identity update. Sort terms by their parameter monomial
   and collect the entire vector of state polynomials multiplying it.
   Exact rational elimination retains independent vectors Gᵢ. This learns
   which terms must occur together and expresses the input in their span.
2. Form A(p,x) = x + Σ pᵢGᵢ(x) using independent coefficients. Expand
   A(p,A(q,x)) and project its displacement onto the current basis. Every
   nonzero residual introduces another generator. Recompose the enlarged
   family until it closes or exceeds a bound. The coefficients at closure
   give the ordered law C(p,q). The three-stage cascade requires three
   rounds because a new generator in the second round uses a generator
   from the first.
3. [DETOUR](../../lib/discovery/discovery_frontier.w) compares the closed family
   with up to three reductions. A projection tries to recover the original
   parameters when they occur as independent coordinates of the embedding.
   A translation solves for a two-sided unit of the bilinear part, or tries
   shifts from individual self-products. A logarithm tries to linearize
   doubling D(p) = C(p,p). At degree d, adding h to L changes the degree-d
   part of L(D) − 2L by (2ᵈ−2)h. The search cancels the residual and
   computes the inverse series through degree four.
4. The search charges one per parameter and a positive cost for each
   child obligation based on the number and degrees of its monomials.
   Associativity counts four uses of C. Identical obligations share a
   search label. Each surviving route must reproduce the input, act by
   the identity at the unit, satisfy both unit laws, compose correctly
   for independent p and q, and associate. All final tests use untruncated
   polynomial identities. A diagonal logarithm alone would miss the
   ordered term in `central`.
5. The winner is printed as definitions and ordinary Satori proofs.
   Additional checks try commutativity and a two-sided polynomial inverse.
   For bilinear products Satori proves both distributive laws. In dimension
   two it constructs a quadratic form from the determinant of left
   multiplication, and conjugation from its trace and the unit. It proves
   the conjugation identities and multiplicativity of the form. This
   construction also works for a degenerate form, as in `shear`.

The learned grammar is bounded to affine combinations of up to four
independent vector polynomials of state degree at most four. The
implementation limits input powers, expansion work and term counts.
An unsupported result can mean a budget was exhausted. Closure can
describe more updates than are reachable by finite words of original
steps. The certificate proves the embedding and action laws, without
asserting reachability, uniqueness or global minimality. The ambient
polynomial language, the form of the closure procedure and the available
coordinate changes are built into the search.

## Statement-only synthesis

The six [composition statements](composition.sat) ask for one to four
unknown functions over ℝ or ℚ. The first universal arguments are shared
function inputs, followed by one to three state variables. In up to four
equations the unknown functions occur linearly with coefficients that
are state polynomials. The same elimination routine solves all columns
jointly and recovers the parameter monomials from the observations.
It requires independent columns and rejects any leftover state term.
The ordinary proof search checks the resulting lambdas against the
complete statement, including additional constraints.

The [driver](run.rb) checks these 14 functions against reference formulas.
Separately it gives [12 families](actions.sat) to the generator, checks
the chosen dimensions and laws, audits the printed proofs and compares
every embedding, product and quadratic form with independent formulas.
[Nine unsupported families](bad_actions.sat) exercise degree growth,
the generator budget, a pole, a trivial action and malformed signatures.
