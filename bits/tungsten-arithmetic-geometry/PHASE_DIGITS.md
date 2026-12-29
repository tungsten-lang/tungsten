# Resolving repeated roots in consecutive node blocks

`PhaseDigits.unramified(h,p)` is a sufficient local test for
the integral critical points of the product on $h$ consecutive
nodes. Import `tungsten-arithmetic-geometry/phase_digits`.
Inputs are an integer $h\ge3$ and an odd prime $p\le2003$.
The result is false unless $p$ divides $h$ exactly once.
A false result leaves the question open.

For an affirmative result all the integral roots of the
derivative lift in unramified extensions at $p$. The test
assumes unit node spacing and is unchanged by translation
or rescaling by a local unit. It does not test transitivity
or certify global independence by itself.

Start at $n=h/p$. In each ordinary residue ball, rescaling
and removing the constant unit factors from outside the ball
reduces the derivative to the derivative on $n$ nodes. For
$n=ap+b$, the reduced product is $(X^p-X)^a B$ up to a unit,
where $B$ is the monic product for $1,\ldots,b$. Require
$b>0$. For $a=0$ check $B'$ squarefree. Otherwise require
$a,a+1$ nonzero modulo $p$ and check
$(X^p-X)B'-aB$ squarefree. This leaves only the ordinary
residue multiplicities to resolve. Their children have $a$
or $a+1$ nodes and account for exactly the appropriate
multiplicities since their sizes are units. Repeat on both
sizes. Each branch decreases strictly, and duplicate lengths
are processed once. Simple residual roots lift unramified.

The squarefreeness routine uses Euclidean remainders multiplied
by leading units. All stored coefficients are reduced, the
degree is below $2p$, and the input size is divided by $p$
before any arithmetic with it. Runtime depends on the number
of distinct block lengths and at most quadratic work in $p$
per length. For example `PhaseDigits.unramified(210,7)`
passes while `PhaseDigits.unramified(3422,29)` fails because
the five-node derivative has a repeated residue at 29.
