# Refuting bounded floating-point inequalities in DIMACS

The `float_bound` search recognizes a small system of binary32 dot
products inside a Boolean circuit. Wassat only needs a subset of the
constraints to contradict each other. It reads the original clauses
and runs its own SAT queries in the same process. The input to the
solver contains no arithmetic description.

This path needs fast mode, unlimited conflicts and
`WASSAT_LONG_SEARCH=1`. Set `WASSAT_FLOAT_BOUND=0` to disable it.
It returns a decision and is disabled when writing a proof. A missing
wire, a rejected layout, an inconclusive query or a nonpositive margin
leaves the original problem for the remaining searches.

## Recover a candidate system

[The decoder](../lib/float_circuit.w) groups clauses by the first
variable. For each output it enumerates the assignments of up to four
fanins. Each assignment has to force exactly one output polarity.
A traversal checks acyclicity and reachability. Starting at the required
root, propagate a literal only if every allowed tuple agrees on it.

The current recognizer tries a contiguous group of 32 bits per input
and groups of 107 multiplier and 215 adder bits per term. It supports
up to seven inputs and sixteen rows. The order of these ports is a
restriction on which circuits it can solve. It supplies no evidence of
what the bits mean.

Two SAT probes on the product cones assign either one or distinct
powers of two to the inputs. The observed product words suggest
coefficients and a permutation of the columns. Evaluating individual
guards suggests signs and, by binary search, a nonzero comparison
threshold for each row. Wassat can weaken a threshold outwards to make
the final implication easier. It must still prove that implication.

## Establish the arithmetic of each required row

Every SAT query works on a projection of the input. It can drop clauses
and simplify on propagated literals. Thus any original solution would
satisfy the projection. Fresh gates define total Boolean functions, so
every assignment to the original wires extends to their outputs.

1. Prove that each input magnitude is at most the binary32 encoding of
   ten. This excludes infinities and NaNs. For a finite value write
   its magnitude as `M · 2^(E−23)`, where `E = max(e,1)−127` and the
   top bit of the 24-bit significand M is set exactly when the biased
   exponent e is nonzero.
2. [Check the multipliers](../lib/float_products.w). Evaluate every
   exponent-only gate on all e from 0 to 130. Retain only constants,
   the hidden bit and its complement. Starting from these and the 23
   fraction bits, compile the reachable gates into Boolean selects.
   A sample proposes signed wires for the bits of `M · m`. Compare
   each candidate with the corresponding bit of the integer product
   over **all 16,777,216 significands**, packing 64 assignments into
   one machine word. Each bit needs a surviving wire or a verified
   constant zero.
3. [Build reference words](../lib/float_words.w) for the products and
   sequential sums. For each proposed auxiliary bit, ask Wassat for
   an assignment where it differs from the reference. Only UNSAT
   permits installing the equality for later checks. The same rule
   applies to a violation of the final comparison. A finite range
   lemma is used only after checking the corresponding normalization,
   shift, significand and overflow fields.

## Bound the rounding error

A coefficient has magnitude `m · 2^(k−24)` with a 24-bit normalized m
and −20 ≤ k ≤ 0. Hence each product has magnitude at most 10. Its exact
48-bit integer product has scale `2^(E+k−47)`.

For addition, E is the larger unbiased exponent. The larger significand
is multiplied by eight. The smaller is multiplied by four, shifted right
by the exponent gap capped at 26, then given a low bit indicating any
discarded ones. At scale `2^(E−26)` this costs at most two integer units,
including at the cap. Each aligned magnitude is below 2^27, so a signed
29-bit sum suffices. Inductively, after j terms the magnitude is at most
`j · (10 + 2^−20 + 2^−16)`. For j ≤ 7 this stays below 71 and E ≤ 6.

Shifting the leading one to the high bit subtracts the same number
of places from E+k for a product or E+2 for a sum. The normal result
retains 24 bits and rounds to nearest with ties to even, incrementing
the exponent on carry. A half unit in the last place costs at most
2^−21 for a product and 2^−18 for a sum. A zero significand yields
zero. Below exponent −126 the subnormal shift keeps both magnitudes
below 2^−125, even on a carry. These estimates justify both the finite
range lemma (no overflow, biased exponent at most 133) and the error
allowances of 2^−20 per product and 2^−16 per addition.

## Check a contradiction using integers

Orient each established row as `a · x + c ≤ d · (2^−20 + 2^−16)`
for d terms. [The combination search](../lib/float_bound.w) uses
floating-point elimination on sets of d+1 rows to propose nonnegative
integer weights w. The deciding check uses signed 64-bit integers.

Scale coefficients and constants by 2^30 and truncate toward zero.
Call the weighted sum of the integer coefficients A and the weighted
constant C. Accept only if

```text
C − 10 · sum(abs(A)) > sum(w) · (d · (1024 + 16384 + 10) + 1)
```

The left side is a lower bound throughout the input box. The right
side pays for rounding, up to ten units per truncated coefficient and
one for the constant. Imperfect cancellation is safe. At most eight
weights, each at most 2^20, multiply entries of magnitude at most
2^31. Even after the factor of ten and the sum over seven columns,
the calculation fits in a signed 64-bit word.

## Guarded binary32 words

The [guarded decoder](../lib/float_guards.w) handles a second encoding.
The output is the last literal of each defining clause. Wide conjunctions
require all the binary implications and the matching reverse implication.
For small gates the decoder enumerates the allowed polarities on every
fanin tuple. Two binary clauses can also identify a literal with another
literal or its complement. Only a topologically ordered set of the
resulting definitions enters the exhaustive product check.

The guards themselves suggest a word layout. The two clauses for a mux
select different conjunctions of bit equalities. The common variables of
these two arms suggest the destination bits. Propagating powers of two
with the comparisons relaxed proposes a column and scale for each product.
Propagating small positive inputs suggests which way the comparison goes.
A row with a shared product can be skipped. Skipping a constraint weakens
the system and may prevent a contradiction.

The local SAT queries drop whole clauses outside the selected cone and
retain distinct identifiers for all original variables inside it. Each
query checks the proposed word against the reference computation. The
guarded encoding starts accumulation at negative zero. This affects
the sign and intermediate total when the first product is subnormal.
The error estimate and final integer check apply to either initial zero.

### Independent replay

Set `WASSAT_FLOAT_WITNESS=1` to write the selected input pins, variable
ranges, products, comparison ports and weights as DIMACS comments on
standard output. The witness is optional and is only emitted after a
successful guarded refutation. It is a structural certificate, separate
from DRAT. A build of Wassat needs no external SMT library.

The [independent checker](../competition/check_guarded_float.cpp) uses
the Z3 C++ library for bit-vector implications. Build it with Z3 on
the compiler's include and library paths.

```sh
WASSAT_LONG_SEARCH=1 WASSAT_FLOAT_WITNESS=1 \
  wassat input.cnf --sequential --fast > witness.txt
c++ -O3 -std=c++17 competition/check_guarded_float.cpp -lz3 -o check_guarded_float
./check_guarded_float input.cnf witness.txt
```

The checker rebuilds aliases from strongly connected components in the
binary implication graph. It verifies the selected raw wires on every
24-bit significand and checks the full bounded exponent range before
using an implicit bit. It then checks each arithmetic operation and
threshold on the retained original clauses. The final calculation uses
exact coefficients at scale 2^44, signed 128-bit integers, and a
conservative error allowance of 2^-15 per term.
