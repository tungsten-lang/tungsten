# What changed in the linked programs

[Results](README.md) · [Raw rounds and medians](MEASUREMENTS.md)

The listings use the release drivers on Apple ARM64. Each machine-code
line gives the address, instruction word and disassembly. Addresses are
specific to this link.

## Decimal groups

The [decoder](../../../core/runtime/bigint_rt.w#L4638) reads three
digits followed by two eight-digit chunks. Let these be H, M and L.
Previously it evaluated `(H × 10⁸ + M) × 10⁸ + L`. The middle chunk had to
be ready before the second multiply could begin. It now evaluates
`H × 10¹⁶ + M × 10⁸ + L`. Both products are independent. The largest
possible sum is 10¹⁹ − 1, below 2⁶⁴. The unsigned word type matters.

The 1,024-bit inputs have 309 digits. The [parser](../../../core/runtime/bigint_rt.w#L4743)
consumes the leading five digits and four full groups to seed the
magnitude. It then consumes twelve further 19-digit groups. The 256-bit
cases finish in the seed. Both use the same decoder. The prefix scanner,
seed multiply routine, carry handling and allocation policy are unchanged.

In the original LLVM IR, `%t9` is H and `%t13` is M. The dependency
runs from `%t13` through `%t14` to the multiplication in `%t15`.

```llvm
%t11 = mul i64 %t9, 100000000
%t12 = add i64 %.p, 3
%t13 = call i64 @__wy_d70a652b(i64 %t12)
%t14 = add i64 %t11, %t13
%t15 = mul i64 %t14, 100000000
```

The new IR allows the products to overlap.

```llvm
%t11 = mul i64 %t9, 10000000000000000
%t12 = add i64 %.p, 3
%t13 = call i64 @__wy_d70a652b(i64 %t12)
%t14 = mul i64 %t13, 100000000
%t15 = add i64 %t11, %t14
```

Clang previously emitted a multiply immediately dependent on the
multiply-add in the tail loop.

```asm
1000ccadc  9bab2929  umaddl x9, w9, w11, x10
1000ccae0  9b0b7d29  mul x9, x9, x11
```

The new code scales the prefix in x9 before decoding the middle
eight digits. The final multiply-add combines the two terms.

```asm
1000cc738  9bb62549  umaddl x9, w10, w22, x9
1000cc73c  9b197d29  mul x9, x9, x25
...
1000cc76c  d360fd4a  lsr x10, x10, #32
1000cc770  9bb42549  umaddl x9, w10, w20, x9
```

## Left shift

[Typed lowering](../../../compiler/lib/lowering/ops.w#L3277) emits the
following call in the timed loop. The second argument holds a tagged 13.
Ownership of the temporary result still ends after reading the low word.

```llvm
%t471 = or i64 0, u0xfffa00000000000d
%t472 = call i64 @w_bigint_shl(i64 %t469, i64 %t471)
%t473 = load i64, ptr %vs.5, align 8
%t474 = call i64 @__w_cast_i64_fast(i64 %t472)
call void @__w_int_temp_release(i64 1, i64 %t472, i64 %t469, i64 0, i64 0)
```

The [runtime directive](../../../core/runtime/bigint_rt.w#L4396)
changes the attributes on the exported wrapper and its internal
implementation from `inlinehint` to `alwaysinline`. The runtime is
compiled separately. The timed code still calls the public symbol, and
the shift amount is still a parameter. The original public symbol did
one more jump before entering the implementation.

```asm
100123ac4  17fea0a8  b 0x1000cbd64
```

Now the public symbol starts with the function prologue.

```asm
100123744  a9ba6ffc  stp x28, x27, [sp, #-0x60]!
100123748  a90167fa  stp x26, x25, [sp, #0x10]
10012374c  a9025ff8  stp x24, x23, [sp, #0x20]
100123750  a90357f6  stp x22, x21, [sp, #0x30]
```

At 1,024 bits the low limb is scalar. The 15 remaining pairs use
the existing eight-pair NEON loop. All 24 instruction words from
its first load through the loop branch match the original. The
four-limb case still uses scalar stores.

### Short ARM64 shifts

The first build with just the exported entry and decimal change
restored the 1,024-bit timings. Cinder took 1.9% more time on a
512-bit left shift over 40 paired rounds. Eight limbs leave seven
adjacent pairs after the low word. That fell just below the old
vector threshold. Two versions of a smaller block were tested.
A separate helper gave up part of the 1,024-bit gain, so the final
[routine](../../../core/runtime/bigint_rt.w#L1750) shares the setup
and checks the count once before the wide loop.

```asm
10008c090  f100205f  cmp x2, #0x8
10008c094  540003c3  b.lo 0x10008c10c
...
10008c10c  d1001046  sub x6, x2, #0x4
10008c110  ad400420  ldp q0, q1, [x1]
10008c114  ad4014a4  ldp q4, q5, [x5]
```

For n = 5, 6 or 7 pairs, x6 starts at n − 4. The two passes write
output indices 0…3 and n−4…n−1. In each pass the second input stream
starts one limb later, so the largest index read is n. The input has
n+1 limbs and the destination has n available. Each overlapping lane
computes the same value from the same two source limbs. All callers
write a fresh result. This reasoning also covers the [right shift
and whole-word offset cases](../../../core/runtime/bigint_rt.w#L4126)
tested with both signs. Other architectures retain the scalar fallback.

The older shift baseline also had the entry jump. The intervening
256-bit changes moved thread-local pool access ahead of the magnitude
loads and added the four-limb case. Removing the jump recovers time
without changing those paths. Timing alone cannot isolate the cost of
a single branch from the other effects of code placement.

The linked Clang driver's `__text` section went from 1,231,184 to
1,231,120 bytes. The Cinder driver's went from 2,140,200 to 2,140,520.

## Dispatch and byte writes

Comparing the starting and final Cinder symbol maps and disassemblies,
six of the 200 instruction words for `receiver_loop` changed to target
relocated code. After normalizing target addresses, the receiver loop
and all 288 instructions of the alternating-byte `measure` function
match. Repeated and paired literal tests also have relocated literal
addresses. On Clang the 128 receiver instructions and the 254, 376 and
398 instructions for alternating, repeated and paired appends match
after normalizing target addresses. These comparisons cover the caller
loops. The timings also include the functions they call.
