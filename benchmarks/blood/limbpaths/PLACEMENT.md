# Does placement explain the five losses?

The best evidence is for **Cinder's cold increment**. Moving only the
callers to the two historical offsets reproduced a 7.72% penalty, in
the same direction as the [original 9.44%](../byteshift/README.md).
For the other four cases, the corresponding changes were all below
0.6% in magnitude. Positions of the callees, cache behavior and changes
elsewhere in the program remain possible contributors.

## Controlled experiment

I built the same pre-change release 16 times per backend, moving the
bodies of the two benchmark entry functions by 0, 8, …, 120 bytes. Each
function got 128 bytes of NOPs split between the start and the end. Entry
NOPs run once, before the first clock read. The rest are after control
leaves the function. No padding executes inside the timed work. Within
each backend the total size, addresses of other functions, and input
data stayed fixed across the sweep. The experiment uses the starting
checkout including its newer runtime changes.

* [Initial sweep](placement.csv) ran 13 rounds at each position. Spread
  is the slowest position's median divided by the fastest median, minus
  one. Selecting extremes overstates the effect when the host is noisy.
* [Independent repeat](placement-repeat.csv) compared those two selected
  positions again over 40 paired rounds in alternating order.
* [Historical offsets](placement-history.csv) used another 40 rounds to
  recreate the two releases' call-site addresses modulo 128. History is
  byteshift relative to oddwidths. Both repeat columns report medians
  of paired changes. Counts give rounds with a positive change out of 40.

| Case | Backend | Spread | Repeat | Positive | History | Positive |
|---|---|---:|---:|---:|---:|---:|
| increment | Clang | 19.03% | +14.15% | 36 | -8.60% | 9 |
| increment | Cinder | 16.30% | +10.99% | 30 | +7.72% | 28 |
| shl-4096-4096 | Clang | 8.92% | +0.32% | 24 | +0.10% | 23 |
| shl-4096-4096 | Cinder | 5.53% | -0.26% | 16 | -0.51% | 17 |
| square-256-256 | Clang | 10.02% | +3.65% | 38 | -0.14% | 16 |
| square-256-256 | Cinder | 6.63% | -0.79% | 14 | +0.06% | 22 |
| xor-1088-1088 | Clang | 12.06% | -0.43% | 18 | +0.28% | 22 |
| xor-1088-1088 | Cinder | 5.20% | -0.43% | 15 | +0.23% | 26 |
| xor-960-960 | Clang | 7.64% | +0.75% | 22 | +0.58% | 23 |
| xor-960-960 | Cinder | 5.72% | +0.63% | 23 | +0.08% | 22 |

Clang's square was sensitive to the selected pair, but the historical
pair had essentially equal times. No single preferred alignment emerged.
The implementation removes instructions and branches. It introduces no
benchmark-specific padding or target offsets.

## How the positions were checked

The release disassembly places the Cinder calls for the seed shift
and the checked loop update 216 bytes later in byteshift. The latter
moves from offset 96 to 56 modulo 128. The same two Clang call sites
move by 272 bytes. The arithmetic calls move by 208 bytes in Cinder
and 272 in Clang. The [addresses](addresses.csv) are the first real
instructions after the prefix. The following prefix sizes match the
two sets of call-site residues in this build.

| Entry | Backend | Earlier prefix | Previous prefix |
|---|---|---:|---:|
| other, increment | Cinder | 104 | 64 |
| big_ops, arithmetic | Cinder | 96 | 48 |
| Both entries | Clang | 112 | 0 |

For Cinder, a scratch copy of the AArch64 emitter inserted pairs of
NOPs before emitting the prologue and after emitting the epilogue.
It recompiled the same saved LLVM IR with native CPU, optimization level
3 and LTO. For Clang, I captured the release shards and link command,
used the same optimization flags to emit assembly for the shard holding
both functions, then assembled and relinked after adding the NOPs at
the entry labels and function ends. All internal alignment directives
were at most eight bytes. I verified the offsets, instruction counts and
mnemonic sequences with llvm-objdump, accounting for the padding. The
Cinder symbol map and llvm-nm supplied the function boundaries.

The drivers use the same four operands and Ruby reference arithmetic
as [run.rb](../run.rb). The sweep used 360,000 squares or XORs and
225,000 shifts per sample. The repeats used 630,000 and 355,000.
Increment used 500,000 source iterations every time. The drivers checked
the full four-result run before timing and each timed checksum. All
results include shared-host noise. A 128-byte sweep cannot isolate page
placement, branch history, or the effects of independently moving callees.

## Follow-up on four-word XOR

The first full comparison exposed a 256-bit Clang XOR cost. The
[30-round repeat](early-controls.csv) measured 7.714 ns against
6.713 ns in byteshift. The [four-word code](xor4-functions.csv) had the same operations,
but the raw dispatch function moved from offset 124 to 44 modulo 128 and
the four-word allocator moved from 0 to 120. Register choices in the
surrounding arithmetic loop also changed.

I ran the [same 16 Clang positions](xor4-grid.csv) at this width, adding
the saved release, starting checkout and first candidate to the randomized
order. Each of 20 rounds used 1.2 million operations per binary. Medians
ranged from 6.662 to 6.741 ns across the 16 positions. The starting
checkout took 6.738 ns and the first candidate took 7.742 ns. Moving the
caller alone couldn't reproduce the loss. Placement of the callees
remains a possible contributor.

* [Outlining the 16-word result](outline16.csv) reduced the work in the
  four-word entry. It also cost 18.76% at 1,024 bits on Cinder and 3.93%
  on Clang. This trial used a scratch copy of the core sources, which
  also changed the linked layout.
* [Inlining the raw entry](inline.csv) removed a branch on Cinder.
  Clang emitted the same four-byte tail branch at the sharded boundary.
  Its 256-bit time still increased by 14.77% relative to byteshift.
* [Checking positive equal sizes once](width.csv) shortened Clang's
  raw entry from 356 to 348 bytes at the same address. The allocator
  also kept its offset. The two fixed paths share the guard, with one
  comparison per width. This recovered the short XOR cost while keeping
  both fixed widths in the fast path.
* [Returning the high lane](lane.csv) from the last vector also removed
  the 16-word kernel's load from the preceding paired store. The small
  difference between the last two trials at 1,024 bits is inconclusive.

The [original controls](controls.csv) and [both](xor.csv) [width
repeats](confirm-xor.csv) used the first strict build with these changes.
After the concurrent Cinder change, [the rebuild](newtree-controls.csv)
measured −2.48% for Clang and −0.12% for Cinder at 256 bits.
All trial percentages compare with byteshift in the same round.
