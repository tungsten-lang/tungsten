# Where Cinder spends work on ARM64

[Every positive gap](GAPS.md) · [All comparisons](regions.csv) · [Instructions and addresses](instructions.txt) · [Full function counts and SHA-256](symbols.csv) · [Results](README.md)

## How to read the comparisons

Start at a case in the [gap index](GAPS.md). In [the instruction listing](instructions.txt),
search for its suite, backend, caller and offset. The marked word gives the
linked instruction at that site. Each distinct window appears once.
For example, `results cinder _w:big_ops +0x28d0` is the call doing the
division. The full function comparison includes operands, branch targets,
and the little-endian instruction bytes in the Mach-O executable. An
eight-digit instruction word in the listing reads most significant digit first.
The [comparison script](regions.py) uses Cinder's symbol map and the distance
to the next Clang text symbol. It trims trailing padding. Counts include
internal padding and all alternatives in a function. A stack access is an
instruction with an SP or x29 memory operand. These are static counts, so
a difference of ten accesses need not mean ten spills on a hot path.

[Final samples](profiles.csv), [the 8 KiB pilot](profiles-before.csv) and
[the original pilot](profiles-initial.csv) were
collected separately from the timed runs. The [reader](inspect_code.py)
subtracts child counts, accounts for the image slide and keeps five
functions by self samples. The macOS sampler can group multiple PCs
together, especially with stripped symbols. The first PC in a group is a
representative location. The reported offset is the heaviest such location
or a static anchor when absent. Some programs finish before the sampler
records a stack. The index gives the final sample counts for the entire run
on each side, including zeroes. Earlier profiles help choose the function
when a final profile is empty. They never supply final addresses or counts.

A comparison uses the same function on both sides, usually a common
arithmetic kernel, plus an independent window at the timed caller. The
caller is also the selected function for inlined code or when the samples
give no reliable callee. A machine word match establishes what can be
excluded within that particular function. It leaves open input-dependent
branches, address placement, dispatch and other callees. The connections
to timings below are hypotheses except where a controlled change isolates
the effect.

## Limbs

* **Addition and subtraction.** At `_w:big_ops+0xbd8` Cinder calls
  `___w_bigint_plus_src`. It checks the previous temporary with
  `and / mov / cmp / b.ne` and then tests the same high bits with
  `mov #0xfffb / cmp … lsr #48 / b.ne`. The second comparison is
  redundant on this path. Clang at `+0xcd8` uses `asr / cmn #5 / b.ne`
  and branches to a shared release call at `+0xd34`. The same expansion
  appears around subtraction. Cinder's subtract method occupies 810
  instructions with 228 moves, Clang's 180 with 23. The corresponding
  add counts are 167 and 146. The large carry and borrow kernels have
  matching bytes. Look first at redundant tag checks, how much release
  logic gets inlined and which inputs stay live across calls.
* **Shifts.** A four-limb left shift enters the short section of
  `_w_bigint_shl_limb`. Cinder saves x19 through x28 and FP/LR.
  Clang initially saves x19/x20 and FP/LR. Clang pairs adjacent limb
  loads and stores with `ldp` and `stp`. Cinder uses separate loads and
  stores around the shifts. Compare the windows around `+0x10c` and
  `+0xc4`. This is a real difference in the short path. Larger cases
  use the same `__asm_bn_shl_groups` words. Their relative cost falls as the number of limbs grows. The independently timed cold increment uses the
  whole-word allocation path described [in the report](README.md).
* **XOR.** The four-limb wrapper checks the tags, lengths and aliasing
  before using the short vector path. The 960- and 1,024-bit cases share
  the 28-instruction `__bigint_bw_xor16`. The 1,088-bit control crosses
  into the 38-instruction `__bigint_bw_xor24`. Both kernels are identical
  across backends, as is the wide bitwise kernel. The caller and temporary
  lifetime work remain measurable at these sizes.
* **Fibonacci and factorial.** The former calls `_w_bigint_add_dest`
  (199 vs 143 instructions) to reuse a destination. The latter does
  repeated multiply and release in `_w:other`. Each exercises different
  widths over time. The isolated large-limb timings cannot account for
  all the time in these two workloads.

## Products

The small exact two- and four-limb products and squares have identical
words across backends. So do the fixed-width multiply, block and diagonal
kernels in the comparison. One-word products use `__asm_bn_mul_1`.
Medium equal-width products spend samples in `__asm_bn_mul_blocks8`
and the helpers that accumulate cross terms. Medium squares spend samples
in `__asm_bn_addmul_2s`. Unequal widths have additional split and
recombination work. The same helpers recur during exponentiation and
recursive multiplication.

Cinder's `_w_rt_bigint_mul_split_small` has 722 instructions, 279 moves
and 87 SP/FP accesses. Clang's has 130, 31 and 16. Some operations live
in different helpers in the two executables. Examine the call boundaries
and address setup before changing the shared multiplication loops.
A small per-call difference can compound up a recursive decomposition.
The largest operands also introduce allocator and cache effects.

### Moving one caller

[Turning machine IR on](machine-before.csv) initially slowed the 128-bit,
256-bit and 1,024-by-63-bit multiplies. In a separate diagnostic link, a
fixed 64-byte reservation surrounded `_w:big_ops`. Moving padding from one
side to the other shifted only that function. All other symbol entries
stayed fixed. The [normalized instruction count](caller-offsets.csv) was
8,897 at all eight positions after dropping padding and accounting for
relocations. The [24 shuffled rounds](caller-positions.csv) excluded a
warm-up and checked each answer.

| Operation | Entry mod 64 = 32 | 40 | 48 | 0 |
|---|---:|---:|---:|---:|
| 128 × 128, ns | 7.277 | 7.279 | 6.991 | 6.997 |
| 256 × 256, ns | 9.515 | 9.514 | 9.234 | 9.234 |
| 1,024 × 63, ns | 11.477 | 11.478 | 11.197 | 11.197 |
| 256 × 63, ns | 8.675 | 8.675 | 8.395 | 8.395 |

The last row tests an extra width. Moving the caller alone costs around
2.5–4.2% on these inputs. The production [M3 Max tuning](../../../bits/tungsten-cinder/lib/cpu.w)
aligns live Mach-O text atoms 12 KiB or longer to 64 bytes
under the normal alignment settings. Smaller functions retain their usual
floor. The [first trial](page-trial.csv) used 16 KiB. That placement
slowed integer rendering by 9.1% in a [30-round repeat](recheck-before.csv).
A [32 KiB trial](alignment-pairs.csv) recovered rendering and slowed
near-equal division. The [six-policy sweep](alignment-grid.csv) found
8 KiB with 64-byte alignment retained both. For example, the 8 KiB
policy took 3.07 ns per render and 4.34 ns per 1,024-bit quotient.
The 16 KiB policy took 3.35 and 4.34 ns. The 32 KiB policy took
3.07 and 4.62 ns.

A [longer resident buffer control](fill-small-before.csv) then exposed
an 8.27% loss on the 64-byte clear/fill/read loop with the 8 KiB policy.
That link lost 196 of 200 pairs. The [follow-up sweep](thresholds.csv)
therefore included this buffer case. Keeping 64-byte alignment and
raising the threshold to 12 KiB restored the small fill from 7.00 to
6.52 ns. The render and 1,024-bit quotient controls stayed at 3.07 and
4.34 ns. At 24 KiB the rendering loss returned. At 32 KiB division
slowed again. Among the tested thresholds, 12 KiB was the largest
that avoided all three effects. The release symbol maps matched the
12 KiB diagnostic maps on both programs.

See the [final on/off test](machine.csv) and [the linked changes](placement.csv).
The [placement comparison](placement.py) takes the 8 KiB and final build
directories as arguments. The resident loop, clear and size helpers
move by 192 bytes with identical machine words. The single-literal fill
helper differs in two call displacements. The corresponding arithmetic
dispatcher has 15 changed words. All branches normalize to the same
targets. This experiment cannot identify
a specific fetch or decode resource. It provides no evidence for extending
the policy to other CPUs.

## Division

**Nearly equal widths** have an especially clear split. For
16,384 by 16,352 bits the selected path estimates a single
quotient digit from the most significant limbs. Both use the same 40-instruction `__bigint_div_equal_raw`.
The first 39 words agree, including `udiv`, `msub`, `umulh` and the
subtract-with-borrow correction. The last branch reaches the same slow
function at a different displacement. Both normalized listings agree.
[Sampling](profiles.csv) can place time in the outer caller, the
division method and the raw helper. Grouped frames on this platform
can span multiple PCs. The result often fits an
immediate. The branch checking the previous temporary can exit early.
Cinder materializes a mask and tag after the call at `+0x28d0`.
At `+0x1bd8` Clang already has the high bits and executes `cmn x25,#5`.
Cinder's division method spans 195 instructions, Clang's 73.

**Remainder** still has to produce the residual limbs. Near equal widths
run the same subtract-multiply code. A 63-bit divisor uses a normalized
word loop for quotient and a fold for remainder. The bodies of these loops
match, with greater overhead at 1,024 bits than at 16,384. The exact
256-by-128 quotient and residue sequences match byte for byte too.

**Half-width divisors** take other branches. The 1,024-by-512 quotient
uses the specialized triangular path. The remainder still pays for
product and correction work. At larger sizes the sampled kernels include
add-multiply and block multiplication. Compare the callers at
`+0x28d0 / +0x1bd8` and `+0x2db8 / +0x2030`. The dispatch, workspaces
and surrounding control flow differ even when an inner kernel matches.
The quotient optimization from the previous release is still in place.

## Decimal

For 256-bit parsing the 38-word seed routine is identical, including
ten high multiplies. The `_w_string_to_i_direct` wrapper has 38 instructions
with eight stack references and two calls for Cinder, versus 19 with
neither for Clang. The shared validation helper
`__str_decimal_integer` spans 177 versus 114 instructions. For each
32-byte group Cinder loads individual words and masks the high bits
of the digit tests. Clang uses two paired loads at `+0x60` and `+0x6c`,
ORs the intermediates and tests their high bits once. The conversion
routine `__bi_dec_parse_small` has 113 versus 42 moves. Larger inputs
spend more time multiplying chunks.
The comparison includes creation and release of each result.

The 256-bit formatting samples point to `__bi_dec_chunks_small`
(235 vs 116 instructions) and `__bi_dec_write_tail` (112 vs 86).
Cinder computes an address for offset 11, stores the packed bytes,
computes the next address and moves the pointer and counter. Clang uses
`stur x4,[x0,#0xb]` and advances x0 directly. Compare `+0x17c` and
`+0x134`. The same tail writer shows up beside shared multiplication
kernels at 1,024 bits. This is a candidate for folded addressing and
reducing live temporaries.

The separate integer `render` program consumes only the length and first
byte. Cinder inlines the decimal width decision into `_w:other`, including
jumps from `+0x1774` toward `+0x380c` and `+0x2518`. Clang keeps
calls to `_w_decimal_width_i64` and `_w_decimal_byte_i64` together at
`+0x11b0`. This case is particularly sensitive to the placement of the
caller. The [repeat](recheck.csv) checks its timing independently.

## Calls

* **Straight and alternating closure bodies.** Both `advance_call`
  functions are seven instructions. One uses 64-bit multiply-add and a
  bit-field extract, the other 32-bit arithmetic and a mask. The larger
  difference is the loop in `closed`. At `_w:measure+0x120` Cinder calls
  once, moves x0, tests parity, materializes 37, selects it or zero, XORs
  and advances by one. At `+0x270` Clang calls twice back-to-back,
  XORs once with a constant already in x23 and advances by two. The
  remainder handles an odd count. Clang eliminated the parity decision
  by unrolling the two phases. The simple call and capturing callback
  controls separate that effect from the cost of the callee.
* **Receivers.** Cinder's `_w:receiver_loop` has 187 instructions and 21
  conditional branches. Clang's has 132 and 13. Cinder performs two
  guarded probes inline, including the method-key recheck before the
  indirect call. Clang calls `_w_method_call_pic_1_any`, a 29-instruction
  helper with no stack accesses, and can tail-branch through the hit.
  Cinder also has a standalone fallback, so comparing the sizes of the
  standalone helpers alone would exaggerate the work on the hit path.
  [Decoded hit paths](codegen.csv) show no stack accesses and two moves
  in either Cinder hit. The residual cost is a good reason to examine
  argument setup and the return through the backedge. Keep the acquire
  and recheck protocol when optimizing this.
* **Select and switches.** Compare `+0x200` and `+0x5f0` for select.
  Both use `tst / csel / madd`. Cinder materializes the two alternatives
  inside the loop and uses `add / cmp / b.lt`. Clang moves them out and
  uses `subs / b.ne`. The loop-carried multiply limits the measurable
  benefit. The other switch controls have their own `flow-4` and
  `flow-25` windows. Their branch and table choices depend on key spacing.
  Compare the [4-bit](flow-4.csv), [15-bit](repeat-15.csv) and
  [25-bit](flow-25.csv) runs separately.

## Literals

The caller identifies a recognized fill for every literal width. Single
literals and adjacent pairs fitting the literal representation call
`_w_strbuf_try_fill`. Two 40-byte literals and the alternating case
use `_w_strbuf_try_fill_pair`. The paired one-byte case can use a single
fill of two identical bytes. The direct byte path checks capacity, calls
`memset`, terminates the string and updates its size. For wider patterns
[the runtime](../../../core/runtime/strings.w) builds or repeats a seed
and handles the final partial copy. The source append count is a
throughput denominator. A timing of 0.06 ns per append describes one
bulk operation over many bytes.

Cinder's single-fill helper has 265 instructions and 55 moves. Clang's
has 361 and 34. Paired helpers have 333 and 380 instructions. Clang
uses more paired loads/stores. Total size includes all fallback arms.
The [long byte](long-byte.csv) and [long five-byte](five.csv) repeats
hold the linked code fixed while increasing the write length tenfold.
A change in an individual width can reflect the destination alignment
or allocator. The [resident control](resident.csv) reuses memory and
exercises two direct fill sites. The timed calls to
`_w_strbuf_try_fill` are at `_w:measure+0x80` and `+0x124`. Its 64-byte row emphasizes the clear,
guards and size call, while 400,000 bytes emphasizes memory throughput.

## Short runs

The largest raw percentages include loops that the frontend simplifies.
For the affine recurrence used by `lcg` and `inline`, Clang's
`_w_iterate_affine_i64` spans 14 instructions with a conditional select
and no stack access. Cinder's spans 48, saves registers and branches on
the low bit during repeated squaring. The noncapturing callback
specialization reaches this arithmetic too. `idiv` uses the indexed
modular recurrence helper. A difference of one approximately 42 ns
timer tick has a large percentage effect at these durations. The numbers
describe elapsed time for the whole folded calculation. The read-only
BigInt controls perform selection and accumulation without the arithmetic
and temporary release exercised by the other rows.

## Other loops

* **Floating point.** The regular and FMA controls run the same
  Tungsten binary with different Blood controls. The frontend can stop
  repeating a period once its state has stabilized. The remaining
  `fmadd` at `_w:other+0x21c` follows a `mov / movk / fmov` sequence
  materializing the multiplier in Cinder. Clang puts it before the
  loop at `+0x114` and uses d1 at `+0x13c`. The method-conversion
  case has a separate branch. Strict ordering matters to the dot
  product, which includes a mutation before each inner reduction.
* **Array scan.** The repeated XOR sum becomes a call to
  `_w_array_range_bit_sum`. Cinder spills and immediately reloads
  the result after `+0x9d8`. Its helper has 31 SP/FP memory instructions
  and Clang's has zero. The gather, update and hash workloads use
  different address-dependent loops. Their indexed loads and stores
  appear at the individual sites in the listing. The same applies to
  sieve marking. The hash timing covers the mixed lookup workload.
* **Bytes and buffers.** Both can reuse the sum of one invariant input.
  Cinder's buffer loop has independent vector dot accumulators, a
  horizontal reduction and a scalar tail. Inspect the `udot` and
  `addv` window at `+0x15fc`. A timer tick on a folded 8 KiB input
  does not predict how a mutable buffer performs.
* **Scalar recurrences and recursion.** The bit recurrence retains a
  dependence through its shifts and XOR. Collatz also has
  input-dependent branches. The recursion case uses an ordinary
  function with real calls. The comparison records its full body
  separately from the surrounding scalar dispatcher.
* **Counted increment.** The main increment control uses
  `_w_bigint_loop_add` (104 vs 70 instructions, 21 vs eight moves).
  In `_w_bit_shl` the fresh result now uses a regular allocation and a
  prefix clear. Clang shifts the bit count right by three and calls its
  zeroing stub at `+0x184`. Cinder uses a byte count in x2 with zero
  in w1. The repeated fresh case calls `_w_bigint_add_small_mut` at
  `+0x5c` and `+0x134` in the two versions of `_w:fresh`. Borrowed
  operands and carries call `_w_bigint_loop_add` from `_w:borrowed`
  and exercise different copy and propagation paths. The small-add
  helper has 55 instructions and 15 moves on Cinder, 20 instructions
  and one move on Clang. The repeated batch results
  isolate steady-state cost from first-use TLS and heap initialization.
