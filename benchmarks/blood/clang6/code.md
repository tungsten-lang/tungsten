# From WIRE to ARM64

[Measurements](MEASUREMENTS.md) · [Results](README.md)

## BigInt shifts

A negative BigInt can have a negative stored length or share a positive
magnitude with the sign bit in its reference flipped. The old typed
entry first negated the stored length for a sign view and then took
its absolute value to address the top limb. The [new entry](../../../core/runtime/bigint_rt.w#L4398)
takes the absolute value of the stored length directly. It combines the
stored sign mask with the view bit for the output header. Both paths
borrow the source. A shift of four limbs still uses the two endpoints
and two middle words directly.

These excerpts show the dependency chain from the memory load to the
limb count. Each line shows the linked address, instruction word and
ARM64 assembly. The first excerpt is from the starting Clang binary.

```asm
1001237e4  b980052a  ldrsw x10, [x9, #0x4]
1001237e8  f240001f  tst x0, #0x1
1001237ec  da8a0559  cneg x25, x10, ne
1001237f0  f100033f  cmp x25, #0x0
1001237f4  da995736  cneg x22, x25, mi
```

The final binary drops one conditional negation on this path.

```asm
100123ce4  b9800539  ldrsw x25, [x9, #0x4]
100123ce8  f100033f  cmp x25, #0x0
100123cec  da995736  cneg x22, x25, mi
```

The [ARM64 funnel](../../../core/runtime/bigint_rt.w#L1744) writes one
word for each adjacent pair of limbs. For a 576-bit operand there are
nine limbs and eight pairs. The previous implementation entered the
general loop with a trip count of one. The new first block handles five
through eight pairs in one pass. It computes four words at offset zero
and four at `pairs - 4`. Any overlapping stores write the same
value to a fresh result. Every vector load stays within the source.
Longer inputs start at `pairs - 8` and work back by eight pairs while
the offset is positive. The last block always covers pairs zero through
seven. A 16-limb input, for instance, writes pairs 7 through 14, then 0
through 7. Both calculations of pair 7 use the same two input words.
The initial
subtraction sets the flags for the short case and gives the offset of
the first vector load in the long case. The same operation
handles right shifts with the complementary shift count.

## Repeated reads of boxed integers

[WIRE](../../../compiler/lib/wire.w#L1014) recognizes a read of
`xs[i & mask]` followed by an integer conversion in a unit-step loop.
It accepts powers of two from 2 to 32, unescaped slots and a straight-line
body with integer arithmetic. A write to the array, an extra use of the
boxed result, another call, an unstable bound or a skipped iteration
prevents this transformation. The original scalar loop remains available.

The [runtime guard](../../../core/runtime/arrays.w#L1734) checks that the
loop covers the entire period and the boxed array contains enough integer
elements. It uses the actual start offset of the array. After a successful
guard the loop loads low words from stack storage, up to 256 bytes per
eligible loop. If a tag fails, the partial decode is discarded. The fast
loop exits through the original test so all updated locals reach later code.

On the positive BigInt inputs the original code took 34 instructions
per iteration. The array tag, storage kind, bounds and element load
took 14, the immediate-integer test took three, the BigInt tag and sign
conversion took 12 and the checksum and back edge took five. That is
a static count along the taken path. The new one-time guard is inside
the measured interval. The `big_ops` prologue changes from
`sub sp, sp, #0xa0` to `sub sp, sp, #0xc0`, a 32-byte increase for
the four decoded words.

The [release driver](../build.rb) reads four repeating inputs. The new
LLVM IR first calls `w_array_try_decode_period`. The fast loop indexes a
stack array with `getelementptr i64`. In the linked Clang executable the
guard precedes the loop. Seven instructions remain on the back edge.

```asm
100088694  940254b5  bl 0x10011d968
100088698  b40003e0  cbz x0, 0x100088714
1000886ac  9240050a  and x10, x8, #0x3
1000886b0  f86a7a6a  ldr x10, [x19, x10, lsl #3]
1000886b4  92405d4a  and x10, x10, #0xffffff
1000886b8  8b160156  add x22, x10, x22
1000886bc  91000508  add x8, x8, #0x1
1000886c0  eb08013f  cmp x9, x8
1000886c4  54ffff41  b.ne 0x1000886ac
```

## Sparse switches

For [small sparse integer cases](../../../compiler/lib/lowering/control_flow.w#L2492)
in the range 0 through 63, a single word contains one bit per case.
A clear bit sends execution straight to the default. The shift count
is masked so LLVM never shifts by 64 or more. The full switch still
checks possible matches, including keys that alias modulo 64.

The [flow driver](../dispatch/flow.w) uses seven keys. LLVM hoists
`0x2000202000801081` and turns the possible matches into a table lookup.
A miss selects 83 before the multiply-add. The input in this particular
driver is already bounded, so the hardware shift masks the count.

```asm
100086e0c  d2821029  mov x9, #0x1081
100086e10  f2a01009  movk x9, #0x80, lsl #16
100086e14  f2c40409  movk x9, #0x2020, lsl #32
100086e18  f2e40009  movk x9, #0x2000, lsl #48
100086e24  d34ffc0b  lsr x11, x0, #15
100086e28  9acb252b  lsr x11, x9, x11
100086e2c  370000eb  tbnz w11, #0x0, 0x100086e48
100086e30  52800a6b  mov w11, #0x53
100086e34  1b082c0b  madd w11, w0, w8, w11
100086e38  92407960  and x0, x11, #0x7fffffff
100086e3c  f1000694  subs x20, x20, #0x1
100086e40  54ffff21  b.ne 0x100086e24
```

ARM64 Cinder already recognizes both patterns during instruction
selection. Applying the extra WIRE loop there increased per-iteration
work. The [driver](../../../compiler/lib/driver/ir.w#L696) selects the
lowering and the [Core cache key](../../../compiler/lib/lowering/core_cache.w#L329)
distinguishes those choices.

## Literal writes

[Lowering](../../../compiler/lib/lowering/control_flow.w#L484) accepts
a counted loop with an unobserved StringBuffer, literal writes and no
other work. A parity branch on the induction variable gives a two-literal
pattern. Adjacent writes can use two separate static strings if combining
them would overflow one literal. The [runtime](../../../core/runtime/strings.w#L2041)
copies both into a stack seed, rotates it for odd starting indices,
reserves space with checked arithmetic, repeats the pattern and writes
any final prefix. It updates the length, ASCII flag and trailing zero.
A failed guard goes through the normal append operations. The one-literal
path keeps its own entry and skips construction of the two-part seed.
For two identical bytes the [shared repeat helper](../../../core/runtime/strings.w#L2011)
uses the same bulk fill as for one byte, including when that byte is zero.

The two [append drivers](../dispatch/append.rb) pass the mode in x5
and call the helper once before the fallback. The first excerpt is for
adjacent 40-byte literals. The second is for alternating bytes.

```asm
100086544  d2800005  mov x5, #0x0
100086548  940234cf  bl 0x100113884
10008654c  f10006df  cmp x22, #0x1
100086550  fa40a800  ccmp x0, #0x0, #0x0, ge
100086554  54000be1  b.ne 0x1000866d0
```

```asm
100086454  52800025  mov w5, #0x1
100086458  9402333b  bl 0x100113144
10008645c  f10006bf  cmp x21, #0x1
100086460  fa40a800  ccmp x0, #0x0, #0x0, ge
100086464  54000141  b.ne 0x10008648c
```

### Keeping single-byte appends fast

After sharing the reservation and fill logic, the Clang build gained
a call from `w_strbuf_try_fill` to the new helper. The single-literal
case always has zero tail bytes. The two-literal case always owns the
pattern. [Inlining the helper](../../../core/runtime/strings.w#L2063)
lets Clang specialize both entries and removes the extra call.
A [three-way control](inline.csv) rotated all six orders of the Clang
binaries for 120 rounds. Each process wrote the same one-byte literal
into a reserved buffer. The numbers below are total microseconds per
buffer and median percentage changes within each round.

| Writes | Original | Shared | Inlined | Inlined vs shared | Inlined vs original |
|---|---:|---:|---:|---:|---:|
| 400,000 | 21.312 | 22.125 | 20.938 | −4.18% | −1.58% |
| 4 million | 217.687 | 218.395 | 213.020 | −1.14% | −0.91% |

To repeat this experiment, use the previous build, a build omitting
the `Tungsten.alwaysinline!` directive on `__strbuf_fill_bytes`, and
the inlined build. Pass the three paths to their `append/clang`
executables to [inline.rb](inline.rb) in that order. The CSV uses
indices 0 through 2 in this same order and stores elapsed nanoseconds.
This separate comparison is excluded from the main suite and the
pooled controls.
