# Recovering bounded dot products from DIMACS

This optional Wassat benchmark driver takes a single DIMACS file.
It infers a candidate system of binary32 inequalities, generates its
bit-vector encoding, and checks both an arithmetic contradiction and
the required Boolean implication from the input. It reads no original
SMT input, stored assignments, instance IDs or expected verdicts.

Wassat solves the two product probes and the local implications.
The driver checks each local UNSAT proof with drat-trim and the
arithmetic with exact fractions. The trusted components include
the STP front end and CNF exporter, the recognition and circuit code
here, and the error argument below. The local proofs do not form an
end-to-end DRAT file for the input. The regular Wassat binary has no
dependency on this experiment.

## Running the experiment

Use Python 3.11 or later, a C++17 compiler, a release build of Wassat
and drat-trim. Build the `stp_simple` target of
[STP 2.1.2](https://github.com/stp/stp/tree/9c22ea1682eed439577fb1ebc89dd1047d365d7f)
as a CNF-only exporter. In `tools/stp/main_common.cpp`, just after
`create_and_parse_options(argc, argv)`, set both flags.

```cpp
bm->UserFlags.output_CNF_flag = true;
bm->UserFlags.exit_after_CNF = true;
```

In `lib/ToSat/AIG/ToCNFAIG.cpp`, inside `fill_node_to_var`, report the
primary bit indices before the call to `nodeToVars.insert`. The driver
checks that the resulting input pairing is a bijection. STP's internal
indices are zero-based.

```cpp
cerr << "PIN " << n.GetName() << " " << width;
for (unsigned k = 0; k < v.size(); ++k) cerr << " " << (v[k] + 1);
cerr << std::endl;
```

Our macOS build used `-DNO_BOOST=ON`, C++11 and
`-fwrapv -fno-strict-aliasing` for the old ABC C sources. STP links
MiniSat as a build dependency. It stops after writing `output_0.cnf`.
Use a fresh directory for each invocation. The script takes paths
to executables and creates the directory named by `--work`.

```sh
cd bits/tungsten-wassat/benchmarks/affine_miter
python3 -m unittest discover
c++ -std=c++17 -O3 circuit.cpp -o /tmp/compare-circuits
python3 run.py "$CNF" --work "$NEW_DIRECTORY" \
  --exporter "$STP_SIMPLE" --circuit /tmp/compare-circuits \
  --wassat "$WASSAT" --checker "$DRAT_TRIM"
```

The log includes hashes of the input, tools, generated SMT, export, local queries and
proofs. The local query and proof files are reused after each check.
Gate numbering and query counts can vary across STP invocations.
Only the final success line represents a decision. The driver declines
an unsupported encoding, an inconclusive query or an unverified proof.

## Inferring a candidate

The proposal step targets the Griggio-style straight-line binary32
encoding. Its layout has 32 input bits per column. Each product has
107 auxiliary bits, each addition 215 after eliminating the final
32-bit result word. The driver infers the shape from the free input
count and declines ambiguous shapes. The proposed word layout follows
the order of alignment, product and rounding temporaries in the export.

* Hold the inputs at +1, then at distinct powers of two. Wassat solves
  the product cones with these assumptions. The high 24 bits of each
  normalized product give the significand. Changes in the exponents
  identify which input feeds each multiplier.
* Evaluate the sign guards with a zero accumulator and a nonzero
  product. Vary the last sum on each sign branch and binary-search
  for adjacent words where a comparison changes value.
* Generate an SMT-LIB formula from these candidates and read it back
  in a fresh process. All probe assignments are discarded. A bad guess
  must still pass the full implication check before it could contribute
  to a decision.

## Boolean implication

1. Read each CNF as an asserted circuit. A non-unit clause starts with
   its output literal. For every assignment of up to four input bits,
   the clauses must force exactly one output polarity. Require an
   acyclic graph, a single asserted root and no other constraints
   except consistent units on unused variables.
2. Pair primary wires by the proposed word layout. This proposes a
   way to extend every assignment of the first circuit to the second.
   Only the implication from the original root to the exported root
   is needed. Hash-cons matching functions, including polarity,
   repeated operands and disjoint-support factorizations.
3. Find dense windows of 31 consecutive input bits. At their outgoing
   edges, specialize the upper eight bits in all 256 ways. For each
   choice, compare functions of the remaining 23 bits in blocks of
   4,096 assignments. Signatures nominate candidates. All equalities
   and complements used in the rewrite survive exhaustive checking.
4. Before that rewrite, check primary output requirements by reverse
   unit propagation. The same primary IDs are retained through the
   rewrite. For every remaining right conjunct missing on the left,
   export its cone and a subset of left conjuncts selected by input
   overlap. Assert those left conjuncts and negate the target. UNSAT
   on this weaker problem suffices. Require a fresh sequential Wassat
   proof and check it independently.

Together the checks show that a model of the original would extend to
a model of the export. This direction matters because the circuits
have different numbers of internal wires.

## Arithmetic bound

`arithmetic.py` recognizes the straight-line Griggio binary32 encoding
of at most seven bounded inputs. It ignores the expected SMT status.
It looks up every required operation in the expression graph and checks
the two asserted guards for each conditional definition. It checks the
bounds, signs, significands, normalization, rounding and final
comparisons. Unused constraints can only strengthen the input.

Both bounds restrict each input to the finite interval [-10, 10].
Write a finite input as a signed integer significand M times
2^(E−23), with E = max(exponent field, 1) − 127. A recognized
coefficient has magnitude m times 2^(k−24), with a 24-bit m and
−20 ≤ k ≤ 0. Thus each product has magnitude at most 10. The full
48-bit product M·m is exact at scale 2^(E+k−47).

Each adder aligns the smaller operand to the larger exponent E. The
larger significand is shifted left three places. The smaller is shifted
left two places, shifted right by the exponent difference capped at
26, then given one sticky bit. At scale 2^(E−26) this introduces at
most two integer units of error, even when the difference exceeds 26.
The signed 29-bit sum cannot overflow because each aligned magnitude
is less than 2^27. With seven terms and the allowances below every
partial sum has magnitude below 71, so E ≤ 6.

For either operation the leading-bit search shifts the magnitude to
the high bit. Subtracting that shift from E+k for a product or E+2
for a sum preserves the scale. A normal result keeps 24 bits, rounds
by the guard bit and the disjunction of sticky and low retained bit,
and increments the exponent on carry. The error is at most half a
quantum, at most 2^−21 for products and 2^−18 for sums. A zero
significand encodes zero. Below exponent −126 the extra right shift
and zero exponent field keep both magnitudes below 2^−125, which
also covers an underflow carry. No exponent reaches overflow.

Allow 2^−20 per product and 2^−16 per addition, covering alignment,
underflow and rounding. For each row write the exact affine form as
a·x + c ≤ allowance. Enumerate small subsets of rows and use rational
elimination to find nonnegative weights summing to one. Recheck that
every variable cancels exactly. If the weighted constant exceeds the
allowance, no assignment satisfies the recognized constraints.
