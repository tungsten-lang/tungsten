# What changed in the linked ARM64 code

[Results](README.md) · [Timings and raw data](MEASUREMENTS.md)

These are excerpts from the release binaries on the M3 Max. Each code
block gives the instruction address, its 32-bit encoding and the operation.
Branch targets have descriptive names. Each program has its own address space.

## Dynamic calls

The [receiver loop](../dispatch/flow.w#L29) still contains one dynamic send.
The LLVM IR addresses a pair of 24-byte entries starting at slot 1440.

```llvm
%t14.ic = getelementptr inbounds [24 x i8], ptr @.ic, i64 1440
%t14 = call i64 @w_method_call_pic_1_any(i64 %t8, i64 %t12, i64 %t10, ptr %t14.ic)
```

The original loop formed the address on every trip.

```asm
1001040d8  9140238d  add  x13, x28, #8, lsl #12
1001040dc  911c01ad  add  x13, x13, #0x700
1001040e0  aa0d03e3  mov  x3, x13
```

[Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w#L476) now adds
`1440 × 24 = 0x8700` once, when it gets the thread-local base. This
reuses the reserved register. Other sites are relative to that biased
base, including earlier slots at negative offsets.

```asm
100101900  aa0003fc  mov  x28, x0
100101904  9140239c  add  x28, x28, #8, lsl #12
100101908  911c039c  add  x28, x28, #0x700
```

In the loop, a 48-bit integer payload can take its tag directly with
`movk`. That instruction overwrites the bits that the old mask cleared.
Narrower payloads and pointers still require masks. For the receiver,
the [cache probe](../../../bits/tungsten-cinder/lib/ll_a64.w#L3258)
uses a conditional compare to reject an invalid tag and a null pointer
with one branch.

```asm
100101944  f2ffff53  movk x19, #0xfffa, lsl #48
...
100101a00  aa1c03e3  mov  x3, x28
100101a04  aa1303e2  mov  x2, x19
100101a08  aa1703e0  mov  x0, x23
100101a0c  d1001009  sub  x9, x0, #4
100101a10  f2504d3f  tst  x9, #0xffff00000000000f
100101a14  fa400924  ccmp x9, #0, #4, eq
100101a18  540002e0  b.eq miss
100101a1c  b40002c3  cbz  x3, miss
100101a20  7940012a  ldrh w10, [x9]
100101a24  c8dffc6b  ldar x11, [x3]
100101a28  b260014a  orr  x10, x10, #0x100000000
100101a2c  eb0a017f  cmp  x11, x10
100101a30  540002a0  b.eq primary
100101a34  9100606e  add  x14, x3, #24
100101a38  c8dffdcb  ldar x11, [x14]
```

The primary hit skips the second slot. Both hits retain acquire loads,
the key recheck, arity and non-null checks. They have separate indirect
branches so two receiver classes can train different branch targets.

```asm
100101a6c  d63f0200  blr  x16             // secondary
...
100101a8c  88dffd8c  ldar w12, [x12]     // primary arity
100101a90  c8dffdb0  ldar x16, [x13]     // function
100101a94  c8dffc6b  ldar x11, [x3]      // key again
100101a98  b4fffef0  cbz  x16, miss
100101a9c  eb0a017f  cmp  x11, x10
100101aa0  fa410980  ccmp x12, #1, #0, eq
100101aa4  54fffe81  b.ne miss
100101aa8  aa0203e1  mov  x1, x2
100101aac  d63f0200  blr  x16             // primary
```

## Three ways to append one byte

Two adjacent writes of `"a"` give this [lowering](../../../compiler/lib/lowering/control_flow.w#L487)
a two-byte repeating pattern. The LLVM IR contains a checked fill of
`"aa"` and both original calls on the fallback path.

```llvm
%t11 = call i64 @w_strbuf_try_fill(i64 %t6, i64 u0xfff9000000061614, i64 %t9, i64 %t1)
...
%t16 = call i64 @w_strbuf_append(i64 %t6, i64 u0xfff9000000000612)
%t18 = call i64 @w_strbuf_append(i64 %t6, i64 u0xfff9000000000612)
```

The [scalar control](scalar.rb) substitutes a failed guard in a temporary
copy of this IR. This measures the original loop on the same source inputs.
It is excluded from the cross-language count.

In the unmodified alternating-byte program each trip chooses one literal.
[Register allocation](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w#L788)
keeps size and capacity in two otherwise idle preserved registers when every
effect is a literal append to the same invariant buffer. A diamond can have
a preheader emitted after the loop. Cinder now checks each potential backedge
independently, keeping only complete regions with a single entry.

```asm
100101944  aa1403e0  mov  x0, x20
100101948  927cec02  and  x2, x0, #0xfffffffffffffff0
10010194c  f9400443  ldr  x3, [x2, #8]
100101950  8b160063  add  x3, x3, x22
100101954  910006d6  add  x22, x22, #1
100101958  eb1702df  cmp  x22, x23
10010195c  54000282  b.hs slow
100101960  f9000856  str  x22, [x2, #16]
100101964  7900007c  strh w28, [x3]
```

The halfword contains the byte and trailing zero. Each write publishes
the new size. Zero initial capacity forces the first executed append to
call the runtime, avoiding reads on untaken paths. First use and growth
both reload the two fields together.

```asm
1001019b4  94006eff  bl   w_strbuf_append
1001019b8  927cec02  and  x2, x0, #0xfffffffffffffff0
1001019bc  a9415c56  ldp  x22, x23, [x2, #16]
```

Clang selected the literal with `csel` and called the runtime on each
trip. A separate experiment inlined just the ASCII capacity check, byte
store and size update into both arms of the emitted IR. Clang emitted an
`ldp` of size and capacity on every trip, a parity branch and two distinct
stores. In a 30-round test of those two relinks, the inlined version took
2.12 ns against 1.44 ns with the call. These experimental binaries are
excluded from the release tables. The [runtime](../../../core/runtime/strings.w#L2050)
itself can now write a byte and terminator even if only two bytes remain.

## BigInt reads and multiplication

The read test indexes a four-element array with `i & 3`. Cinder
[proves the index nonnegative](../../../bits/tungsten-cinder/lib/ll_opt.w#L2231).
The array representation and upper-bound checks remain. For the value
loaded from the array, an ordinary AND preserves the preceding compare's
flags, letting [CCMP](../../../bits/tungsten-cinder/lib/ll_a64.w#L1957)
test the pointer without materializing two booleans.

```asm
10010617c  d3400693  ubfx x19, x20, #0, #2
...
1001061b4  394002cd  ldrb w13, [x22]
1001061b8  f10105bf  cmp  x13, #0x41
1001061bc  54fffee1  b.ne slow
1001061c0  b98002ee  ldrsw x14, [x23]
1001061c4  eb0e027f  cmp  x19, x14
1001061c8  54fffe82  b.hs slow
...
1001061fc  eb0a031f  cmp  x24, x10
100106200  927db275  and  x21, x19, #0xfffffffffff8
100106204  fa400aa4  ccmp x21, #0, #4, eq
```

For a four-limb multiplier the [shared assembly](../../../core/runtime/bigint_rt.w#L2141)
keeps four product columns in registers. Each trip reads one limb and
writes one completed limb. The low-half carry is saved before the
high-half additions begin. These are selected instructions from the
21-instruction loop.

```asm
10010f218  f8408429  ldr   x9, [x1], #8
10010f21c  9b097d8a  mul   x10, x12, x9
10010f220  9b097dab  mul   x11, x13, x9
10010f224  ab0a0084  adds  x4, x4, x10
...
10010f238  9bc97d8a  umulh x10, x12, x9
10010f23c  ba0b00e7  adcs  x7, x7, x11
10010f240  9bc97dab  umulh x11, x13, x9
10010f244  9a1f03e8  adc   x8, xzr, xzr
10010f248  f8008404  str   x4, [x0], #8
10010f24c  ab0a00a4  adds  x4, x5, x10
...
10010f260  9a0b0107  adc   x7, x8, x11
10010f264  f1000463  subs  x3, x3, #1
10010f268  54fffd81  b.ne  loop
```

All 31 instruction words from entry through return match between Cinder
at `0x10010f200` and Clang at `0x10008bfc0`. The end-to-end difference
comes from outside this shared kernel. Both programs still index the
operands, dispatch by size, manage result storage and observe the result.

## Short left shifts

The first release build made the 1,024-bit shift slower, even though
the linked shift routine matched the baseline after accounting for
relocations. The caller had changed. The exact source of the timing
difference was unresolved. The [revised path](../../../core/runtime/bigint_rt.w#L4356)
checks the shift range 1 through 63 with one unsigned compare and computes
the magnitude from the sign mask. The same mask restores the sign after
shifting, including for a borrowed negative view.

```asm
10016d32c  d100068d  sub  x13, x20, #1
10016d330  f100fdbf  cmp  x13, #63
10016d334  54000282  b.hs fallback
...
10016d350  937ffdb9  asr  x25, x13, #63
10016d354  ca1901a8  eor  x8, x13, x25
10016d358  cb19011a  sub  x26, x8, x25
10016d35c  d1000b48  sub  x8, x26, #2
```

The guard also proves that the result has at least two limbs and fits
a signed 32-bit count after a possible carry. It can use the existing
multi-limb allocator directly. The size of Cinder's `w_bigint_shl` fell
from 1,088 to 880 bytes, including the fallback paths.
