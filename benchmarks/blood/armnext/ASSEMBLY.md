# Linked ARM64 instructions

[Performance report](README.md) · [Measurements](MEASUREMENTS.md) · [Fingerprints](binaries.csv)

Excerpts from the final linked executables on the M3 Max, using LLVM objdump, Cinder symbol maps and llvm-nm. Each line gives the address, 32-bit instruction word and disassembly. Local branch offsets are relative to the symbol start. Ellipses mark gaps. Internal names depend on the build. The two Tungsten executables compile the same benchmark source and can receive different LLVM IR.

## Small exponents

The previous fifth power went through general exponentiation, constructing BigInts for the square and fourth power. The [short power worker](../../../core/runtime/bigint_rt.w) uses two disjoint scratch areas of 256 and 512 bytes for those intermediates. The second area starts at the ADD below. Both calls target the same squaring routine. The worker normalizes each length before using it. Only the final product goes to the BigInt allocator.

This trades stack for fewer object lifetimes. The stack adjustments below exclude the initial register saves. Cinder still reserves more space than Clang. Inputs above 16 limbs, one-word inputs, and exponents outside 3 through 5 remain on their other paths.

Cinder · `___wy_f9bb62e0`

```asm
1001cc4b8  d10f83ff  sub      sp, sp, #0x3e0
    ...
1001cc4f0  97fe6500  bl       ___wy_5c787824
    ...
1001cc514  910402d3  add      x19, x22, #0x100
    ...
1001cc524  97fe64f3  bl       ___wy_5c787824
```

Clang · `___wy_f9bb62e0`

```asm
1000ce8b4  d10c43ff  sub      sp, sp, #0x310
    ...
1000ce8d8  97ffd68e  bl       ___wy_5c787824
    ...
1000ce908  97ffd682  bl       ___wy_5c787824
```

## Decimal digits

The inlined digit loop reconstructed the same reciprocal twice for one 19-digit group. Strength reduction can introduce a constant after ordinary invariant motion. The [ARM64 allocator](../../../bits/tungsten-cinder/lib/ll_a64.w) now considers those UMULH operands when it selects saved registers. The output loop has its own live ranges. In Cinder, x23 is built once before the loop at offset 0x70. Clang chooses a different division sequence, also with register operands.

The converter also scans the initialized leading digits eight bytes at a time and borrows a complete thread-local prefix of powers on cache hits. Timing includes chunk generation and creation of the output string.

Previous Cinder · `___wy_e1bd532b`

```asm
1001aca2c  d299dfaa  mov      x10, #0xcefd
1001aca30  f2b08c2a  movk     x10, #0x8461, lsl #16
1001aca34  f2cee22a  movk     x10, #0x7711, lsl #32
1001aca38  f2f5798a  movk     x10, #0xabcc, lsl #48
1001aca3c  9bca7dee  umulh    x14, x15, x10
1001aca40  d35afdc8  lsr      x8, x14, #26
1001aca44  d299dfaa  mov      x10, #0xcefd
1001aca48  f2b08c2a  movk     x10, #0x8461, lsl #16
1001aca4c  f2cee22a  movk     x10, #0x7711, lsl #32
1001aca50  f2f5798a  movk     x10, #0xabcc, lsl #48
1001aca54  9bca7d0e  umulh    x14, x8, x10
```

Cinder · `___wy_179409ff`

```asm
1001f06b4  d299dfb7  mov      x23, #0xcefd
1001f06b8  f2b08c37  movk     x23, #0x8461, lsl #16
1001f06bc  f2cee237  movk     x23, #0x7711, lsl #32
1001f06c0  f2f57997  movk     x23, #0xabcc, lsl #48
    ...
1001f06f8  9bd77dcd  umulh    x13, x14, x23
1001f06fc  d35afdaf  lsr      x15, x13, #26
1001f0700  9bd77ded  umulh    x13, x15, x23
    ...
1001f0810  54fff70c  b.gt     0x70
```

Clang · `___wy_179409ff`

```asm
1000ca550  9bce7c85  umulh    x5, x4, x14
1000ca554  d35afca5  lsr      x5, x5, #26
1000ca558  9bcf7c86  umulh    x6, x4, x15
```

## Alternating receiver classes

The old probe staged the runtime ABI before finding out whether it was needed. The [new probe](../../../bits/tungsten-cinder/lib/ll_a64.w) prepares x0 and x1 for a hit. The cache is already in x28 for a biased, fixed TLS site. For the second way, displacement loads use offsets 24, 32 and 40 where the target supports RCpc and RCpc-immo. Both ways check the publication key again, the target and the arity. They retain separate indirect call sites.

On a miss, the new code copies the argument out of x1 **before** materializing the selector. Dynamic cache pointers still need a null check. The receiver loop in the Clang executable calls the runtime helper. Its timing includes the surrounding boxing, conversion and loop code as well as dispatch.

Previous Cinder · `_w:receiver_loop`

```asm
100100500  aa1c03e3  mov      x3, x28
100100504  aa1303e2  mov      x2, x19
100100508  aa1703e0  mov      x0, x23
    ...
10010051c  b4000283  cbz      x3, 0x1ac
    ...
100100534  9100606e  add      x14, x3, #0x18
100100538  f8bfc1cb  ldapr    x11, [x14]
    ...
100100560  aa0203e1  mov      x1, x2
100100564  d63f0200  blr      x16
```

Cinder · `_w:receiver_loop`

```asm
1000ff730  aa1303e1  mov      x1, x19
1000ff734  aa1703e0  mov      x0, x23
    ...
1000ff74c  f8bfc38b  ldapr    x11, [x28]
    ...
1000ff75c  d941838b  ldapur   x11, [x28, #0x18]
1000ff760  eb0a017f  cmp      x11, x10
1000ff764  54000141  b.ne     0xfc
1000ff768  9942038c  ldapur   w12, [x28, #0x20]
1000ff76c  d9428390  ldapur   x16, [x28, #0x28]
1000ff770  d941838b  ldapur   x11, [x28, #0x18]
1000ff774  b40000d0  cbz      x16, 0xfc
1000ff778  eb0a017f  cmp      x11, x10
1000ff77c  fa410980  ccmp     x12, #0x1, #0x0, eq
1000ff780  54000061  b.ne     0xfc
1000ff784  d63f0200  blr      x16
1000ff788  1400000f  b        0x134
1000ff78c  aa1c03e3  mov      x3, x28
1000ff790  aa0103e2  mov      x2, x1
1000ff794  d28e6781  mov      x1, #0x733c
1000ff798  f2ffff21  movk     x1, #0xfff9, lsl #48
1000ff79c  94002391  bl       _w_method_call_pic_1_any
    ...
1000ff7c0  d63f0200  blr      x16
```

Clang · `_w:receiver_loop`

```asm
1000842f8  94025e70  bl       _w_method_call_pic_1_any
```

## Word multiplier

The old positive 16-by-1 wrapper spilled both operands and called the allocator and a kernel wrapper. Clang selected both pointers into saved registers before allocation. The [new wide arm](../../../core/numeric/big_int.w) tail-branches with the known length. It shares the hot allocation test and calls the limb kernel directly for wide positive products. Both orders are legal. Negative headers and sign overlays use the existing general path.

The new Cinder worker still spills one incoming operand. The remaining work includes keeping the selected source and multiplier in registers across TLS resolution. Earlier assumptions about the size of the wrapper alone would miss the eliminated calls.

Previous Cinder · `_w:__bigint_mul1_16_raw`

```asm
1000f9b80  f90003e0  str      x0, [sp]
1000f9b84  f90007e1  str      x1, [sp, #0x8]
1000f9b88  f94003e9  ldr      x9, [sp]
1000f9b8c  927fb92d  and      x13, x9, #0xfffffffffffe
1000f9b90  f94007e9  ldr      x9, [sp, #0x8]
1000f9b94  927fb92e  and      x14, x9, #0xfffffffffffe
    ...
1000f9bb0  94008880  bl       _w_bigint_alloc_hot32_raw
    ...
1000f9bdc  94008d31  bl       _w_bigint_mul1_16_kernel_raw
```

Previous Clang · `_w:__bigint_mul1_16_raw`

```asm
100057bfc  9a890114  csel     x20, x8, x9, eq
100057c00  9a880135  csel     x21, x9, x8, eq
100057c04  940342ca  bl       _w_bigint_alloc_hot32_raw
    ...
100057c1c  94034575  bl       _w_bigint_mul1_16_kernel_raw
```

Cinder · `_w:BigInt#*__ovl_BigInt`

```asm
1000fb3dc  14008049  b        _w_bigint_mul1_wide_raw
```

Cinder · `_w_bigint_mul1_wide_raw`

```asm
10011b524  aa0003f3  mov      x19, x0
10011b528  f90003e1  str      x1, [sp]
10011b52c  aa0203f4  mov      x20, x2
    ...
10011b570  f9400ab7  ldr      x23, [x21, #0x10]
10011b574  b4000197  cbz      x23, 0xa4
    ...
10011b5d4  97ffc82b  bl       ___wy_eba19fab
```

Clang · `_w_bigint_mul1_wide_raw`

```asm
10012753c  f9400815  ldr      x21, [x0, #0x10]
100127540  b40000f5  cbz      x21, 0x60
    ...
100127588  97fd8ade  bl       ___wy_eba19fab
```

## Uneven XOR

For equal positive magnitudes of 9 through 16 limbs, the [M3 Max kernel](../../../core/numeric/big_int_bitwise.w) processes eight limbs at each end of the input. At 960 bits there is one overlapping limb. Both writes compute the same value from unchanged inputs and the output is fresh. The highest limb determines whether normalization is needed. The kernel reads exactly up to each input's end and does not depend on spare capacity. Outside that range the existing dispatch still applies.

The [variant experiment](variants.csv) held the shift implementation fixed and changed the XOR worker. In the inlined trial, Clang kept a narrow length, a widened length, and a result header address live around calls. The save set grew from 48 to 64 bytes, even on the four-word path. Outlining brought the dispatch frame down to 32 bytes at the expense of an extra frame for the larger operands. Cinder also had to spill and reload both input pointers in that worker.

The final version writes the length directly from w3 in the assembly leaf, while the private result is still unobservable. That lets Clang use one representation of the length in the caller and restores the 48-byte frame. This is an observation about generated code. The size of the timing swing cannot be attributed solely to one extra register pair, since these three builds also moved code.

Clang · `_w:__bigint_xor_raw`

```asm
10001b468  a9bd57f6  stp      x22, x21, [sp, #-0x30]!
10001b46c  a9014ff4  stp      x20, x19, [sp, #0x10]
10001b470  a9027bfd  stp      x29, x30, [sp, #0x20]
    ...
10001b528  94042dce  bl       _w_bigint_alloc_hot16_raw
10001b52c  aa0003f6  mov      x22, x0
10001b530  927fb800  and      x0, x0, #0xfffffffffffe
10001b534  91004281  add      x1, x20, #0x10
10001b538  91004262  add      x2, x19, #0x10
10001b53c  aa1503e3  mov      x3, x21
10001b540  97ffa320  bl       ___wy_8e04497a
10001b544  b4000360  cbz      x0, 0x148
10001b548  aa1603e0  mov      x0, x22
```

Cinder · `___wy_8e04497a`

```asm
100004110  b9000403  str      w3, [x0, #0x4]
100004114  d1002063  sub      x3, x3, #0x8
100004118  8b030c24  add      x4, x1, x3, lsl #3
10000411c  8b030c45  add      x5, x2, x3, lsl #3
100004120  8b030c06  add      x6, x0, x3, lsl #3
100004124  6e241c00  eor.16b  v0, v0, v4
    ...
100004134  ad008400  stp      q0, q1, [x0, #0x10]
100004138  ad018c02  stp      q2, q3, [x0, #0x30]
10000413c  ad400480  ldp      q0, q1, [x4]
100004140  ad4014a4  ldp      q4, q5, [x5]
    ...
10000415c  ad0084c0  stp      q0, q1, [x6, #0x10]
100004160  ad018cc2  stp      q2, q3, [x6, #0x30]
100004164  6e034063  ext.16b  v3, v3, v3, #0x8
100004168  9e660060  fmov     x0, d3
10000416c  d65f03c0  ret
```

## Literal left shifts

The [lowerer](../../../compiler/lib/lowering/ops.w) selects the new entry only for a statically typed shift with a literal count from 1 to 63 and the original operator. The receiver can still have demoted to an immediate. The LLVM IR of the arithmetic driver contains both the generic entry and the two literal calls.

```llvm
  %t149 = call i64 @w_bigint_shl(i64 %.__self, i64 %.other)
  %t465 = call i64 @w_bigint_shl_limb(i64 %t462, i64 %t464)
  %t478 = call i64 @w_bigint_shl_limb(i64 %t475, i64 %t477)
```

The old general symbol spanned 1,024 bytes on Cinder and 924 on Clang. The literal entry spans 528 and 364 respectively, including any trailing alignment. That comparison excludes outlined workers. The carry goes to its own word first, which shortens its lifetime. Four words use scalar shifts, with both endpoints in registers. Multiples of eight still use the M3 Max vector worker. Its steady state uses overlapping loads, variable vector shifts and ORs. Trials with extra lane shuffles and with more carry loads in the first group both lost ground.

The previous Clang entry saved six register pairs. With pool refill on a separate return path, two remain. In Cinder the length's sign is applied after the hot-slot test so the successful path no longer stores that temporary on the stack. Cinder still saves ten general registers in addition to the frame record. Further register allocation work has room to help here.

Previous Clang · `_w_bigint_shl`

```asm
10012ac00  a9ba6ffc  stp      x28, x27, [sp, #-0x60]!
10012ac04  a90167fa  stp      x26, x25, [sp, #0x10]
10012ac08  a9025ff8  stp      x24, x23, [sp, #0x20]
10012ac0c  a90357f6  stp      x22, x21, [sp, #0x30]
10012ac10  a9044ff4  stp      x20, x19, [sp, #0x40]
10012ac14  a9057bfd  stp      x29, x30, [sp, #0x50]
```

Cinder · `_w_bigint_shl_limb`

```asm
10011d5d8  f9400b16  ldr      x22, [x24, #0x10]
10011d5dc  b4000596  cbz      x22, 0x16c
    ...
10011d5e8  eb1a01df  cmp      x14, x26
10011d5ec  54000502  b.hs     0x16c
10011d5f0  f9000b1f  str      xzr, [x24, #0x10]
10011d5f4  ca1b034d  eor      x13, x26, x27
10011d5f8  cb1b01ae  sub      x14, x13, x27
10011d5fc  b90006ce  str      w14, [x22, #0x4]
10011d600  b4000079  cbz      x25, 0xec
10011d604  910042cd  add      x13, x22, #0x10
10011d608  f83579b9  str      x25, [x13, x21, lsl #3]
10011d60c  f10012bf  cmp      x21, #0x4
    ...
10011d6a8  94013f8e  bl       ___wy_13678cbe
    ...
10011d6e4  97ffc0f7  bl       ___wy_bd073c7a
```

Clang · `_w_bigint_shl_limb`

```asm
100128da4  a9be4ff4  stp      x20, x19, [sp, #-0x20]!
100128da8  a9017bfd  stp      x29, x30, [sp, #0x10]
    ...
100128e40  f9400813  ldr      x19, [x0, #0x10]
100128e44  b4000413  cbz      x19, 0x120
100128e48  b9401c0a  ldr      w10, [x0, #0x1c]
100128e4c  cb01014a  sub      x10, x10, x1
100128e50  eb01015f  cmp      x10, x1
100128e54  54000382  b.hs     0x120
100128e58  f900081f  str      xzr, [x0, #0x10]
100128e5c  4a05002a  eor      w10, w1, w5
100128e60  4b05014a  sub      w10, w10, w5
100128e64  b900066a  str      w10, [x19, #0x4]
100128e68  b4000066  cbz      x6, 0xd0
100128e6c  8b090269  add      x9, x19, x9
100128e70  f9000926  str      x6, [x9, #0x10]
100128e74  f100107f  cmp      x3, #0x4
    ...
100128ecc  17fe81d5  b        ___wy_13678cbe
    ...
100128ef4  97fd8593  bl       ___wy_bd073c7a
```

## Repeated short literals

Both previous Clang releases placed the caller at `0x100084190`. The fill helper moved from `0x100118b90` to `0x100118bd0`. Both spans and both decoded instruction listings were unchanged after resolving branch targets. That comparison supplies no evidence of a change in either entry's offset within a 64-byte line.

The [current helper](../../../core/runtime/strings.w) handles a one-byte inline string or two identical inline bytes with sufficient space before constructing a generic view. The call at offset 0xa0 goes through the memset stub. The following byte store maintains the terminator. Growth, a mixed pair and other string representations retain the regular checks. The benchmark reserves outside its timer. It includes the first writes to the pages.

Clang · `_w_strbuf_try_fill`

```asm
100117358  d3410c2a  ubfx     x10, x1, #1, #3
10011735c  d344fc21  lsr      x1, x1, #4
100117360  d3442d15  ubfx     x21, x8, #4, #8
100117364  f100054b  subs     x11, x10, #0x1
100117368  540000a0  b.eq     0x6c
    ...
10011738c  9acb250c  lsr      x12, x8, x11
100117390  eb0c013f  cmp      x9, x12
100117394  ba419904  ccmn     x8, #0x1, #0x4, ls
100117398  540002ad  b.le     0xdc
10011739c  9acb2133  lsl      x19, x9, x11
    ...
1001173ac  aa1303e2  mov      x2, x19
1001173b0  94005348  bl       0x14dc0
1001173b4  38336a9f  strb     wzr, [x20, x19]
1001173b8  8b1302c8  add      x8, x22, x19
1001173bc  f9000b08  str      x8, [x24, #0x10]
1001173c0  f101febf  cmp      x21, #0x7f
1001173c4  54000089  b.ls     0xc4
```

## Stack arguments during division

The [quotient digit worker](../../../core/runtime/bigint_div_fft_gmp.w) takes the two adjacent remainder limbs in one scratch area. Previously the caller passed a flag and two addresses on the stack. The pair at sp + 8 in the caller corresponds to sp + 0x78 after the callee reserves 0x70 bytes. While sp is always aligned to 16 bytes, a 16-byte access at sp + 8 can cross a page boundary.

Passing the flag and just the first pointer moves the pair to sp. The callee now derives the second pointer with an eight-byte displacement. These instructions establish the change in alignment. The [launch experiment](launch.csv) varies the arguments' storage size while holding each binary and its numerical inputs fixed. It cannot directly observe a hardware stall or the absolute stack address.

Before the stack change · Clang · `___wy_e433c28a`

```asm
1000d3578  a900abf5  stp      x21, x10, [sp, #0x8]
1000d357c  52800028  mov      w8, #0x1
1000d3580  f90003e8  str      x8, [sp]
    ...
1000d3614  a900a3f5  stp      x21, x8, [sp, #0x8]
```

Before the stack change · Clang · `___wy_6604d7c8`

```asm
1000d2c54  d101c3ff  sub      sp, sp, #0x70
    ...
1000d2c78  a947e7fa  ldp      x26, x25, [sp, #0x78]
1000d2c7c  f9403be9  ldr      x9, [sp, #0x70]
1000d2c80  f9400348  ldr      x8, [x26]
```

Clang · `___wy_2f055ab5`

```asm
1000d35a4  a90063e8  stp      x8, x24, [sp]
    ...
1000d3630  a90063ff  stp      xzr, x24, [sp]
```

Clang · `___wy_f4e8111d`

```asm
1000d2c54  d101c3ff  sub      sp, sp, #0x70
    ...
1000d2c78  a94767e9  ldp      x9, x25, [sp, #0x70]
1000d2c7c  a9406b28  ldp      x8, x26, [x25]
```
