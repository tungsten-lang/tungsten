# Linked ARM64 instructions

These are offsets from the named symbol in the [measured binaries](binaries.csv).
The second column is the actual 32-bit instruction word. Branch targets
within a symbol are relative to its start.

## BigInt ownership after division

In `_w:big_ops`, the previous Cinder code tested the same high bits
twice. The equality on the first edge proves the second test on that
SSA word. The new code shifts and compares against −5 in three
instructions including the branch. The pointer and ownership checks
remain. Clang already has the signed tag in a register.

### Previous Cinder

```asm
+28d0  97fc196c  bl     ___w_bigint_div_src
+28d4  aa0003f7  mov    x23, x0
+28d8  92503e8d  and    x13, x20, #0xffff000000000000
+28dc  d2ffff6a  mov    x10, #-0x5000000000000
+28e0  eb0a01bf  cmp    x13, x10
+28e4  540308c1  b.ne   +0x89fc
+28e8  d29fff6a  mov    x10, #0xfffb
+28ec  eb54c15f  cmp    x10, x20, lsr #48
+28f0  540308a1  b.ne   +0x8a04
+28f4  927fba93  and    x19, x20, #0xfffffffffffe
```

### Cinder

```asm
+27b4  97fc1707  bl     ___w_bigint_div_src
+27b8  aa0003f7  mov    x23, x0
+27bc  9370fe89  asr    x9, x20, #48
+27c0  b100153f  cmn    x9, #0x5
+27c4  5402ffc1  b.ne   +0x87bc
+27c8  927fba93  and    x19, x20, #0xfffffffffffe
+27cc  f100227f  cmp    x19, #0x8
```

### Clang

```asm
+1bd8  97fe0366  bl     ___w_bigint_div_src
+1bdc  aa0003f8  mov    x24, x0
+1be0  b100173f  cmn    x25, #0x5
+1be4  54000241  b.ne   +0x1c2c
+1be8  1400000f  b      +0x1c24
+1bec  aa0003fb  mov    x27, x0
+1bf0  f9401fe1  ldr    x1, [sp, #0x38]
```

## Recurrence with an alternating XOR

For an even starting index, two successive iterations always apply
the XOR to the second result. Both calls are still executed in order.
The Cinder pair loop in `_w:measure` tests whether a second iteration
exists, leaving the original scalar loop to cover an odd tail.
Clang hoists the mask and rounds the bound once. Its pair loop has
fewer instructions, including fewer transfers through x0.

### Previous Cinder

```asm
+0120  97fffe98  bl     _w:advance_call
+0124  aa0003ed  mov    x13, x0
+0128  f240027f  tst    x19, #0x1
+012c  d28004a9  mov    x9, #0x25
+0130  9a9f112e  csel   x14, x9, xzr, ne
+0134  ca0e01a0  eor    x0, x13, x14
+0138  91000673  add    x19, x19, #0x1
+013c  eb17027f  cmp    x19, x23
+0140  54ffff0b  b.lt   +0x120
```

### Cinder

```asm
+0cd0  9100070d  add    x13, x24, #0x1
+0cd4  eb1701bf  cmp    x13, x23
+0cd8  5400042a  b.ge   +0xd5c
+0cdc  aa1503e0  mov    x0, x21
+0ce0  97fffb9c  bl     _w:advance_call
+0ce4  97fffb9b  bl     _w:advance_call
+0ce8  aa0003ee  mov    x14, x0
+0cec  d28004aa  mov    x10, #0x25
+0cf0  ca0a01d5  eor    x21, x14, x10
+0cf4  91000b18  add    x24, x24, #0x2
+0cf8  17fffff6  b      +0xcd0
```

### Clang

```asm
+0268  927ff696  and    x22, x20, #0x7ffffffffffffffe
+026c  528004b7  mov    w23, #0x25
+0270  97fffe83  bl     _w:advance_call
+0274  97fffe82  bl     _w:advance_call
+0278  ca170000  eor    x0, x0, x23
+027c  91000ab5  add    x21, x21, #0x2
+0280  eb1502df  cmp    x22, x21
+0284  54ffff61  b.ne   +0x270
+0288  3607f874  tbz    w20, #0x0, +0x194
```

## Reusing the normalized divisor prefix

The reciprocal in `__bdiv_mag_div_q_tri_cert` depends on the leading
two normalized words. Both must match. A changing divisor still runs
the full quotient algorithm. On a failed certificate the runtime
discards the trial result and falls back. Cinder reloads the expected
words from the stack while Clang keeps them in registers.

### Cinder

```asm
+043c  91088376  add    x22, x27, #0x220
+0440  9108e374  add    x20, x27, #0x238
+0444  f94002cd  ldr    x13, [x22]
+0448  f9403bea  ldr    x10, [sp, #0x70]
+044c  eb0a01bf  cmp    x13, x10
+0450  54000101  b.ne   +0x470
+0454  f94006ce  ldr    x14, [x22, #0x8]
+0458  f9403fea  ldr    x10, [sp, #0x78]
+045c  eb0a01df  cmp    x14, x10
+0460  54000081  b.ne   +0x470
+0464  f9400ace  ldr    x14, [x22, #0x10]
+0468  aa0e03f6  mov    x22, x14
+046c  14000024  b      +0x4fc
```

### Clang

```asm
+00cc  f94112e8  ldr    x8, [x23, #0x220]
+00d0  eb0c011f  cmp    x8, x12
+00d4  54001341  b.ne   +0x33c
+00d8  f94116e8  ldr    x8, [x23, #0x228]
+00dc  eb0b011f  cmp    x8, x11
+00e0  540012e1  b.ne   +0x33c
+00e4  f9411af3  ldr    x19, [x23, #0x230]
+00e8  140000b0  b      +0x3a8
```

## Short shift in `_w_bigint_shl_limb`

The new Cinder path pairs two source words, matching Clang on that load.
Clang also pairs the stores. Cinder still issues separate stores here.
The group kernel for multiples of eight words is selected separately.

### Previous Cinder

```asm
+0104  f940066f  ldr    x15, [x19, #0x8]
+0108  f9400a6e  ldr    x14, [x19, #0x10]
+010c  4b1403e8  neg    w8, w20
+0110  9ac825a7  lsr    x7, x13, x8
+0114  9ad421ed  lsl    x13, x15, x20
+0118  aa0d00e6  orr    x6, x7, x13
+011c  f9000ec6  str    x6, [x22, #0x18]
+0120  9ac825ed  lsr    x13, x15, x8
+0124  9ad421cf  lsl    x15, x14, x20
+0128  aa0f01a6  orr    x6, x13, x15
```

### Cinder

```asm
+0104  a940ba6f  ldp    x15, x14, [x19, #0x8]
+0108  4b1403e8  neg    w8, w20
+010c  9ac825a7  lsr    x7, x13, x8
+0110  9ad421ed  lsl    x13, x15, x20
+0114  aa0d00e6  orr    x6, x7, x13
+0118  f9000ec6  str    x6, [x22, #0x18]
+011c  9ac825ed  lsr    x13, x15, x8
+0120  9ad421cf  lsl    x15, x14, x20
+0124  aa0f01a6  orr    x6, x13, x15
+0128  f90012c6  str    x6, [x22, #0x20]
```

### Clang

```asm
+00ec  a940b04b  ldp    x11, x12, [x2, #0x8]
+00f0  9ac9254a  lsr    x10, x10, x9
+00f4  9ac4216d  lsl    x13, x11, x4
+00f8  aa0a01aa  orr    x10, x13, x10
+00fc  9ac9256b  lsr    x11, x11, x9
+0100  9ac4218d  lsl    x13, x12, x4
+0104  aa0b01ab  orr    x11, x13, x11
+0108  a901ae6a  stp    x10, x11, [x19, #0x18]
+010c  9ac92589  lsr    x9, x12, x9
+0110  9ac42108  lsl    x8, x8, x4
```

## Nearly equal operands

Both backends use the 40-instruction `__bigint_div_equal_raw` helper for
the one-word estimate. The first 39 machine words agree. The final jump
to the exact fallback has the same target name at different distances.
Here are the estimate and the last four instructions. In particular, the
short quotient reciprocal change does not affect this path.

### Cinder

```asm
+0014  a94024a8  ldp    x8, x9, [x5]
+0018  d35ffd2a  lsr    x10, x9, #31
+001c  b400040a  cbz    x10, +0x9c
+0020  9ac908ea  udiv   x10, x7, x9
+0024  9b099d47  msub   x7, x10, x9, x7
+0028  9bc87d4b  umulh  x11, x10, x8
+002c  9b087d4c  mul    x12, x10, x8
+0030  eb0c00c6  subs   x6, x6, x12
+0034  fa0b00e7  sbcs   x7, x7, x11
+0038  540001c2  b.hs   +0x70
```


```asm
+0090  d2ffff4b  mov    x11, #-0x6000000000000
+0094  aa0b0000  orr    x0, x0, x11
+0098  d65f03c0  ret
+009c  1405d54d  b      _w_rt_bigint_div_equal_slow
```

### Clang

```asm
+0014  a94024a8  ldp    x8, x9, [x5]
+0018  d35ffd2a  lsr    x10, x9, #31
+001c  b400040a  cbz    x10, +0x9c
+0020  9ac908ea  udiv   x10, x7, x9
+0024  9b099d47  msub   x7, x10, x9, x7
+0028  9bc87d4b  umulh  x11, x10, x8
+002c  9b087d4c  mul    x12, x10, x8
+0030  eb0c00c6  subs   x6, x6, x12
+0034  fa0b00e7  sbcs   x7, x7, x11
+0038  540001c2  b.hs   +0x70
```


```asm
+0090  d2ffff4b  mov    x11, #-0x6000000000000
+0094  aa0b0000  orr    x0, x0, x11
+0098  d65f03c0  ret
+009c  14049de4  b      _w_rt_bigint_div_equal_slow
```

## Clang dispatch placement

The fast path of `w_method_call_pic_1_any` has the same instructions
through the indirect branch to the cached method. The last jump takes
the slow path. The linker changes where these instructions sit in
relation to their caller. See the [placement control](dispatch-layout.csv).

### Previous Clang

Helper at `0x10011bc98`, caller at `0x100084238`.

```asm
+0050  7100051f  cmp    w8, #0x1
+0054  540000e1  b.ne   +0x70
+0058  b40000c4  cbz    x4, +0x70
+005c  f8bfc068  ldapr  x8, [x3]
+0060  eb09011f  cmp    x8, x9
+0064  54000061  b.ne   +0x70
+0068  aa0203e1  mov    x1, x2
+006c  d61f0080  br     x4
+0070  17fe21a6  b      ___wy_d4bd7c1b
```

### Clang

Helper at `0x1000006d8`, caller at `0x100084610`.

```asm
+0050  7100051f  cmp    w8, #0x1
+0054  540000e1  b.ne   +0x70
+0058  b40000c4  cbz    x4, +0x70
+005c  f8bfc068  ldapr  x8, [x3]
+0060  eb09011f  cmp    x8, x9
+0064  54000061  b.ne   +0x70
+0068  aa0203e1  mov    x1, x2
+006c  d61f0080  br     x4
+0070  14028fb6  b      ___wy_674985f7
```
