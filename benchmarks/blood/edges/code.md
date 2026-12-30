# What changed in the release code

[Measurements](MEASUREMENTS.md) · [Findings and reproduction](README.md)

The excerpts below come from the linked ARM64 binaries on the M3 Max.
The first two columns give the address and instruction encoding. The
programs have separate address spaces.

## Decimal parsing and ownership

In the [generated parse loop](../build.rb#L18) the compiler sees a value loaded from
an array. The original call went through `w_method_call_pic_0`. The new
[guard](../../../compiler/lib/emitter/primitives.w#L1798) checks both the
string tag and the symbol bit. A plain String with the original zero-argument
`to_i` goes straight to `w_string_to_i_direct`. Other receivers still use
the two-way cache. A call with a radix retains ordinary dispatch.

```llvm
  %t556 = call i64 @__w_fast_to_i(i64 %t554, ptr %t556.ic)
  %t557 = load i64, ptr %vs.5, align 8
  %t558 = call i64 @__w_cast_i64_fast(i64 %t556)
  call void @__w_parsed_int_release(i64 %t554, i64 %t556)
  %t559 = and i64 %t558, 16777215
  %t560 = add i64 %t557, %t559
```

The last use of the boxed value is the cast. The
[ownership pass](../../../compiler/lib/ownership.w#L1626) uses the
receiver as evidence of a fresh parse. A user method can return an
existing BigInt, so its result never takes this release. An escaping
result is also excluded. The [structural test](../../../scripts/test-typed-raw-wire.sh)
checks this distinction in the emitted IR, including functions without
other arithmetic that allocates.

Blood's `std/bigint.blood` (`big_parse_mag`) validates two eight-digit
groups and folds their combined value into a base-10¹⁶ accumulator.
Tungsten accepts an integer prefix. The [validator](../../../core/runtime/strings.w#L2593)
now checks 16 bytes per trip and can check a final suffix with an
overlapping load entirely inside the string. It locates the first bad
byte on a failing block. The [decoder](../../../core/runtime/bigint_rt.w#L4599)
combines alternating decimal pairs in parallel, then uses 19 digits per
word. Five or more groups start with four multiply-adds in registers.
An ARM64 carry chain implements those steps, with a portable `u128`
implementation elsewhere. The ordinary limb multiplier handles the tail.
A recursive subproblem can start with zeros, so the seed still needs
normalization.

## Repeating array reads

The [loop planner](../../../bits/tungsten-cinder/lib/ll_opt.w#L887) keeps
the annotated getter and low-word cast together until it can analyze
the loop. For one unit-step induction variable and a mask of the form
`2^k - 1`, any run of a full period visits every index. With no other
memory operations or calls, Cinder can safely [decode that period](../../../bits/tungsten-cinder/lib/ll_a64_indexed.w#L599)
once. The fast path checks trip count, array layout, length and element
tags, accounts for the start offset and applies the BigInt sign view.
The original loop handles a short trip, an undersized array or any
unsupported conversion. Failed speculation performs no user conversion.

The following loop reads four decoded words from 32 bytes on the stack.
The maximum is 32 words, or 256 bytes. Both the normal exit and a failed
decode restore the stack pointer. No heap allocation is added.

```asm
100106b8c  92400423  and x3, x1, #0x3
100106b90  f8637be3  ldr x3, [sp, x3, lsl #3]
100106b94  92405c63  and x3, x3, #0xffffff
100106b98  8b030000  add x0, x0, x3
100106b9c  91000421  add x1, x1, #0x1
100106ba0  eb02003f  cmp x1, x2
100106ba4  54ffff4b  b.lt 0x100106b8c
100106ba8  910083ff  add sp, sp, #0x20
```

This benchmark measures a four-element cycle plus masking and summing.
Independent conversions and random lookups in large arrays need separate
measurements.

## Sparse switch

With four to twelve sufficiently spread-out keys in 0…63, the [emitter](../../../bits/tungsten-cinder/lib/ll_a64.w#L3542)
constructs a membership mask. The loop constant allocator can keep it
in a spare register. Here x27 holds the mask and the common miss jumps
directly to the original default edge, including its PHI copies.

```asm
1001028cc  934ffe6d  asr x13, x19, #15
1001028d0  d34015ae  ubfx x14, x13, #0, #6
1001028d4  9ace276a  lsr x10, x27, x14
1001028d8  360001ea  tbz w10, #0x0, 0x100102914
1001028dc  f10001df  cmp x14, #0x0
1001028e0  540001e0  b.eq 0x10010291c
1001028e4  f1001ddf  cmp x14, #0x7
1001028e8  540001e0  b.eq 0x100102924
```

ARM64 variable shifts use the low six bits of the count. A set bit
therefore leads to a full-width comparison. Dropping that check would
confuse 7 with 71 or −57. A separate trial replacing the cases with an
indexed table of constant results slowed the dependent recurrence,
so the emitted code uses a register test.

## Byte sieve

For an already marked byte, the [continue edge](../../../bits/tungsten-cinder/lib/ll_a64.w#L2062)
previously copied the count to another register, jumped to the latch
and copied it back. The compiler now checks that composing the two
sets of PHI copies leaves every carried value unchanged except for a
single increment. It repeats the header comparison on that edge.
The unmarked path still executes all stores and updates the count.

```asm
1001030d4  387b6a8d  ldrb w13, [x20, x27]
1001030d8  b40000ad  cbz x13, 0x1001030ec
1001030dc  9100077b  add x27, x27, #0x1
1001030e0  eb17037f  cmp x27, x23
1001030e4  54ffff8b  b.lt 0x1001030d4
```

## Four-limb left shift

The [four-limb path](../../../core/runtime/bigint_rt.w#L4372) reuses the
low word from the first output and the high word from computing the
carry. Clang loads both middle limbs together and stores a pair of
results. The larger vector loop remains available for long inputs.

```asm
1000cb1d8  a940ae8a  ldp x10, x11, [x20, #0x8]
1000cb1dc  9ac82529  lsr x9, x9, x8
1000cb1e0  9ad3214c  lsl x12, x10, x19
1000cb1e4  aa090189  orr x9, x12, x9
1000cb1e8  9ac8254a  lsr x10, x10, x8
1000cb1ec  9ad3216c  lsl x12, x11, x19
1000cb1f0  aa0a018a  orr x10, x12, x10
1000cb1f4  a901a809  stp x9, x10, [x0, #0x18]
```

## Product sign

An [intermediate run](before-product.csv) measured 19.135 → 20.395 ns
on Cinder for 256-bit multiplication. All 31 machine instructions of
the four-column multiply kernel were identical. After adjusting for
relocations, the dispatcher, general product helper and temporary release
also matched. The benchmark caller had different register assignments
and code layout. These comparisons alone cannot isolate the cause of a
1.26 ns difference.

One avoidable cost in both versions was the source expression
`(an < 0) != (bn < 0)` in the [general product helper](../../../core/numeric/big_int/mul_and_prime.w#L20).
Its IR boxed both comparisons for `__w_neq_fast`, with a fallback to
`w_neq` in the executable. XOR of the signed limb counts has the sign of
the product. An arithmetic shift turns that sign into a mask. The new
helper applies the mask to the total limb count before normalization.

```llvm
  %t19 = xor i64 %.an, %.bn
  %t20 = ashr i64 %t19, 63
  %t23 = xor i64 %t12, %t20
  %t25 = sub i64 %t23, %t20
```

```asm
1000fa768  ca1602ad  eor x13, x21, x22
1000fa76c  937ffdae  asr x14, x13, #63
1000fa770  ca0e038d  eor x13, x28, x14
1000fa774  cb0e01bb  sub x27, x13, x14
```

The linked Cinder helper shrank from 752 to 640 bytes including
alignment. The four-column multiply kernel remains byte-for-byte
identical. The [repeat](arithmetic-repeat.csv) compares the final build
against the same starting binaries.

## Dispatch and appends

The Cinder receiver loop occupies 800 bytes in both executables. After
normalizing target addresses, the instruction listings match. A hit in
the first way still skips the second.
Both ways still validate the selected entry before the indirect call.

```asm
100102464  c8dffc6b  ldar x11, [x3]
100102468  b260014a  orr x10, x10, #0x100000000
10010246c  eb0a017f  cmp x11, x10
100102470  540002a0  b.eq 0x1001024c4
100102474  9100606e  add x14, x3, #0x18
100102478  c8dffdcb  ldar x11, [x14]
10010247c  eb0a017f  cmp x11, x10
100102480  540001a1  b.ne 0x1001024b4
```

The alternating-byte loop still keeps the size in a register and
publishes each update. `strh` writes the chosen byte and trailing NUL.

```asm
10010220c  54000282  b.hs 0x10010225c
100102210  f9000856  str x22, [x2, #0x10]
100102214  7900007c  strh w28, [x3]
100102218  1400000b  b 0x100102244
10010221c  aa1403e0  mov x0, x20
100102220  927cec02  and x2, x0, #0xfffffffffffffff0
```

For an unobserved loop repeating a literal, the existing lowering already
emitted `w_strbuf_try_fill` and a scalar fallback. The [runtime](../../../core/runtime/strings.w#L2026)
now reserves space for the entire pattern when capacity is insufficient.
It checks the unsigned range and room for the terminator before growth,
limits growth to sources independent of the allocation, and keeps the
original buffer on allocation failure. A one-byte fill uses `memset`.
Longer patterns expand by copying non-overlapping prefixes. This changes
the growing-buffer workload without changing the alternating-byte loop.
