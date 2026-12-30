# Linked ARM64 instructions

[Paired measurements](MEASUREMENTS.md) · [Interpretation](README.md) · [Binary fingerprints](binaries.csv)

The listings show the linked address, 32-bit instruction word, mnemonic
and operands from LLVM objdump. Ellipses mark omitted instructions.
“Previous” is the preceding working release. “Intermediate” is the
trial before the worker change. “Workers” includes that change and
still has a second null check on a wide allocation. Unqualified
listings are from the final build. All ran on the same M3 Max.

## Division before the frame

The old entry reserved 16 + 208 bytes and saved ten general registers.
Its successful short path called a worker and jumped to a common
restore. The new path tests equal widths and a lower bound with CMP
and CCMP, then tail-branches. The failure edge begins at the frame
save. Clang also puts the tests before the general case.

**Previous Cinder** `_w:BigInt#/__ovl_BigInt`

```asm
1000fca80  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000fca84  910003fd  mov        x29, sp
1000fca88  d10343ff  sub        sp, sp, #0xd0
1000fca8c  a90853f3  stp        x19, x20, [sp, #0x80]
1000fca90  a9095bf5  stp        x21, x22, [sp, #0x90]
1000fca94  a90a63f7  stp        x23, x24, [sp, #0xa0]
1000fca98  a90b6bf9  stp        x25, x26, [sp, #0xb0]
1000fca9c  a90c73fb  stp        x27, x28, [sp, #0xc0]
1000fcaa0  aa0003f3  mov        x19, x0
1000fcaa4  aa0103f6  mov        x22, x1
1000fcaa8  927cae75  and        x21, x19, #0xfffffffffff0
1000fcaac  b98006b4  ldrsw      x20, [x21, #0x4]
1000fcab0  927caedc  and        x28, x22, #0xfffffffffff0
1000fcab4  b9800798  ldrsw      x24, [x28, #0x4]
1000fcab8  eb18029f  cmp        x20, x24
1000fcabc  54000161  b.ne       0x1000fcae8
1000fcac0  f1000a9f  cmp        x20, #0x2
1000fcac4  5400012b  b.lt       0x1000fcae8
1000fcac8  ca16026d  eor        x13, x19, x22
1000fcacc  d34001ae  ubfx       x14, x13, #0, #1
1000fcad0  aa0e03e3  mov        x3, x14
1000fcad4  aa1403e2  mov        x2, x20
1000fcad8  aa1603e1  mov        x1, x22
1000fcadc  aa1303e0  mov        x0, x19
1000fcae0  97fc1d28  bl         0x100003f80
1000fcae4  140000a9  b          0x1000fcd88
...
1000fcd88  a94853f3  ldp        x19, x20, [sp, #0x80]
1000fcd8c  a9495bf5  ldp        x21, x22, [sp, #0x90]
1000fcd90  a94a63f7  ldp        x23, x24, [sp, #0xa0]
1000fcd94  a94b6bf9  ldp        x25, x26, [sp, #0xb0]
1000fcd98  a94c73fb  ldp        x27, x28, [sp, #0xc0]
1000fcd9c  910003bf  mov        sp, x29
1000fcda0  a8c17bfd  ldp        x29, x30, [sp], #0x10
1000fcda4  d65f03c0  ret
```

**Cinder** `_w:BigInt#/__ovl_BigInt`

```asm
1000fcb40  927cac09  and        x9, x0, #0xfffffffffff0
1000fcb44  b980052a  ldrsw      x10, [x9, #0x4]
1000fcb48  927cac2b  and        x11, x1, #0xfffffffffff0
1000fcb4c  b980056c  ldrsw      x12, [x11, #0x4]
1000fcb50  eb0c015f  cmp        x10, x12
1000fcb54  fa420948  ccmp       x10, #0x2, #0x8, eq
1000fcb58  540000cb  b.lt       0x1000fcb70
1000fcb5c  ca01000d  eor        x13, x0, x1
1000fcb60  924001ae  and        x14, x13, #0x1
1000fcb64  aa0a03e2  mov        x2, x10
1000fcb68  aa0e03e3  mov        x3, x14
1000fcb6c  17fc1d05  b          0x100003f80
1000fcb70  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000fcb74  910003fd  mov        x29, sp
1000fcb78  d10343ff  sub        sp, sp, #0xd0
1000fcb7c  a90853f3  stp        x19, x20, [sp, #0x80]
1000fcb80  a9095bf5  stp        x21, x22, [sp, #0x90]
```

**Clang** `_w:BigInt#/__ovl_BigInt`

```asm
100018dd0  927cac0b  and        x11, x0, #0xfffffffffff0
100018dd4  b940056c  ldr        w12, [x11, #0x4]
100018dd8  93407d89  sxtw       x9, w12
100018ddc  927cac2a  and        x10, x1, #0xfffffffffff0
100018de0  b9400548  ldr        w8, [x10, #0x4]
100018de4  7100099f  cmp        w12, #0x2
100018de8  7a48a180  ccmp       w12, w8, #0x0, ge
100018dec  540002c0  b.eq       0x100018e44
100018df0  93407d0c  sxtw       x12, w8
...
100018e44  4a000028  eor        w8, w1, w0
100018e48  92400103  and        x3, x8, #0x1
100018e4c  aa0903e2  mov        x2, x9
100018e50  17ffac7c  b          0x100004040
```

## Counted addition

Compare the batch operand around the call to w_bigint_loop_add.
The original copy was stored and reloaded around BL. The new code
keeps that partial in a saved register and uses ASR and CCMN for the
tag check after comparing the old and new values. Falling through
avoids the release. Clang uses the same conditional comparison.

**Previous Cinder** `_w:other`

```asm
100102a38  b240bbea  mov        x10, #0x7fffffffffff
100102a3c  9a8a91c8  csel       x8, x14, x10, ls
100102a40  d280002a  mov        x10, #0x1
100102a44  f10001bf  cmp        x13, #0x0
100102a48  9a8a1109  csel       x9, x8, x10, ne
100102a4c  f901fbe9  str        x9, [sp, #0x3f0]
100102a50  f941fbe9  ldr        x9, [sp, #0x3f0]
100102a54  aa0903ed  mov        x13, x9
100102a58  f2ffff4d  movk       x13, #0xfffa, lsl #48
100102a5c  d2ffff42  mov        x2, #-0x6000000000000
100102a60  aa0d03e1  mov        x1, x13
100102a64  aa1403e0  mov        x0, x20
100102a68  94007812  bl         0x100120ab0
100102a6c  aa0003f8  mov        x24, x0
100102a70  f941fbea  ldr        x10, [sp, #0x3f0]
100102a74  8b0a0276  add        x22, x19, x10
100102a78  eb18029f  cmp        x20, x24
100102a7c  54000081  b.ne       0x100102a8c
100102a80  aa1603f3  mov        x19, x22
100102a84  aa1803f4  mov        x20, x24
100102a88  17ffffe0  b          0x100102a08
100102a8c  92503e8d  and        x13, x20, #0xffff000000000000
100102a90  d2ffff6a  mov        x10, #-0x5000000000000
100102a94  eb0a01bf  cmp        x13, x10
100102a98  9a9f17f5  cset       x21, eq
100102a9c  b4ffff35  cbz        x21, 0x100102a80
100102aa0  b4ffff15  cbz        x21, 0x100102a80
100102aa4  d2ffff4a  mov        x10, #-0x6000000000000
```

**Cinder** `_w:other`

```asm
100102b00  b240bbea  mov        x10, #0x7fffffffffff
100102b04  9a8a91c8  csel       x8, x14, x10, ls
100102b08  d280002a  mov        x10, #0x1
100102b0c  f10001bf  cmp        x13, #0x0
100102b10  9a8a1119  csel       x25, x8, x10, ne
100102b14  aa1903ed  mov        x13, x25
100102b18  f2ffff4d  movk       x13, #0xfffa, lsl #48
100102b1c  d2ffff42  mov        x2, #-0x6000000000000
100102b20  aa0d03e1  mov        x1, x13
100102b24  aa1a03e0  mov        x0, x26
100102b28  94007506  bl         0x10011ff40
100102b2c  aa0003f4  mov        x20, x0
100102b30  8b1902d3  add        x19, x22, x25
100102b34  eb14035f  cmp        x26, x20
100102b38  9370ff49  asr        x9, x26, #48
100102b3c  ba451920  ccmn       x9, #0x5, #0x0, ne
100102b40  54000080  b.eq       0x100102b50
100102b44  aa1303f6  mov        x22, x19
100102b48  aa1403fa  mov        x26, x20
100102b4c  17ffffe1  b          0x100102ad0
100102b50  14000001  b          0x100102b54
100102b54  d2ffff4a  mov        x10, #-0x6000000000000
```

**Clang** `_w:other`

```asm
100086094  9a993108  csel       x8, x8, x25, lo
100086098  b1000d3f  cmn        x9, #0x3
10008609c  fa580340  ccmp       x26, x24, #0x0, eq
1000860a0  9a9f051c  csinc      x28, x8, xzr, eq
1000860a4  aa180381  orr        x1, x28, x24
1000860a8  aa1403e0  mov        x0, x20
1000860ac  d2ffff42  mov        x2, #-0x6000000000000
1000860b0  940293fe  bl         0x10012b0a8
1000860b4  8b150395  add        x21, x28, x21
1000860b8  eb00029f  cmp        x20, x0
1000860bc  9370fe88  asr        x8, x20, #48
1000860c0  ba451900  ccmn       x8, #0x5, #0x0, ne
1000860c4  54fffd81  b.ne       0x100086074
1000860c8  9371fc08  asr        x8, x0, #49
1000860cc  d343fc09  lsr        x9, x0, #3
```

## Scalar receiver result

The noinline advance_call is still present. Its local definition
bounds the result. After removing the unnecessary range branch,
Cinder can replace the high halfword of x0 in place and return.
Clang also packs the call result in the ABI return register.

**Previous Cinder** `_w:FirstStep#advance`

```asm
1001001f0  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1001001f4  910003fd  mov        x29, sp
1001001f8  d10183ff  sub        sp, sp, #0x60
1001001fc  f90023f3  str        x19, [sp, #0x40]
100100200  f90027f4  str        x20, [sp, #0x48]
100100204  f9002bf5  str        x21, [sp, #0x50]
100100208  aa0003f4  mov        x20, x0
10010020c  aa0103f3  mov        x19, x1
100100210  d370fe75  lsr        x21, x19, #48
100100214  d29fff4a  mov        x10, #0xfffa
100100218  eb0a02bf  cmp        x21, x10
...
100100284  aa1403e0  mov        x0, x20
100100288  97ffffd2  bl         0x1001001d0
10010028c  aa0003f3  mov        x19, x0
100100290  9340be6e  sbfx       x14, x19, #0, #48
100100294  eb1301df  cmp        x14, x19
100100298  54000081  b.ne       0x1001002a8
10010029c  aa1303e0  mov        x0, x19
1001002a0  f2ffff40  movk       x0, #0xfffa, lsl #48
1001002a4  14000008  b          0x1001002c4
1001002a8  aa1303e0  mov        x0, x19
```

**Cinder** `_w:FirstStep#advance`

```asm
100100250  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
100100254  910003fd  mov        x29, sp
100100258  aa0003e3  mov        x3, x0
10010025c  aa0103e2  mov        x2, x1
100100260  d370fc44  lsr        x4, x2, #48
100100264  d29fff4a  mov        x10, #0xfffa
100100268  eb0a009f  cmp        x4, x10
10010026c  54000081  b.ne       0x10010027c
100100270  9340bc4e  sbfx       x14, x2, #0, #48
100100274  aa0e03e3  mov        x3, x14
100100278  14000017  b          0x1001002d4
...
1001002d4  aa0303e0  mov        x0, x3
1001002d8  97ffffd6  bl         0x100100230
1001002dc  f2ffff40  movk       x0, #0xfffa, lsl #48
1001002e0  a8c17bfd  ldp        x29, x30, [sp], #0x10
1001002e4  d65f03c0  ret
```

**Clang** `_w:FirstStep#advance`

```asm
100084270  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
100084274  d370fc29  lsr        x9, x1, #48
100084278  529fff48  mov        w8, #0xfffa
10008427c  eb08013f  cmp        x9, x8
100084280  540000e1  b.ne       0x10008429c
100084284  9340bc20  sbfx       x0, x1, #0, #48
100084288  97fffff3  bl         0x100084254
10008428c  d2ffff48  mov        x8, #-0x6000000000000
100084290  aa080000  orr        x0, x0, x8
100084294  a8c17bfd  ldp        x29, x30, [sp], #0x10
100084298  d65f03c0  ret
```

## Equal-width subtraction

The six sorted cases use a midpoint test. For sixteen limbs, a
top-limb comparison feeds equality and unsigned ordering. Cinder no
longer repeats the compare on the fallthrough. Clang keeps a separate
worker for this width and restores the dispatch frame before entering it.

**Previous Cinder** `_w:BigInt#-__ovl_BigInt`

```asm
1000f9aa4  eb18033f  cmp        x25, x24
1000f9aa8  54000281  b.ne       0x1000f9af8
1000f9aac  f1000b3f  cmp        x25, #0x2
1000f9ab0  54000041  b.ne       0x1000f9ab8
1000f9ab4  1400003e  b          0x1000f9bac
1000f9ab8  f1000f3f  cmp        x25, #0x3
1000f9abc  54000041  b.ne       0x1000f9ac4
1000f9ac0  1400003f  b          0x1000f9bbc
1000f9ac4  f100133f  cmp        x25, #0x4
1000f9ac8  54000041  b.ne       0x1000f9ad0
1000f9acc  1400004b  b          0x1000f9bf8
1000f9ad0  f100233f  cmp        x25, #0x8
1000f9ad4  54000041  b.ne       0x1000f9adc
1000f9ad8  1400005f  b          0x1000f9c54
1000f9adc  f100433f  cmp        x25, #0x10
1000f9ae0  54000041  b.ne       0x1000f9ae8
...
1000f9ca0  f9403f34  ldr        x20, [x25, #0x78]
1000f9ca4  f9403f13  ldr        x19, [x24, #0x78]
1000f9ca8  eb13029f  cmp        x20, x19
1000f9cac  54004e80  b.eq       0x1000fa67c
1000f9cb0  eb13029f  cmp        x20, x19
1000f9cb4  d2800029  mov        x9, #0x1
1000f9cb8  9280000a  mov        x10, #-0x1
1000f9cbc  9a8a812e  csel       x14, x9, x10, hi
1000f9cc0  aa0e03f5  mov        x21, x14
1000f9cc4  b4001575  cbz        x21, 0x1000f9f70
1000f9cc8  140000af  b          0x1000f9f84
```

**Cinder** `_w:BigInt#-__ovl_BigInt`

```asm
1000fb1a4  eb18033f  cmp        x25, x24
1000fb1a8  54000201  b.ne       0x1000fb1e8
1000fb1ac  f100233f  cmp        x25, #0x8
1000fb1b0  54000128  b.hi       0x1000fb1d4
1000fb1b4  54000c20  b.eq       0x1000fb338
1000fb1b8  f1000b3f  cmp        x25, #0x2
1000fb1bc  540006e0  b.eq       0x1000fb298
1000fb1c0  f1000f3f  cmp        x25, #0x3
1000fb1c4  54000720  b.eq       0x1000fb2a8
1000fb1c8  f100133f  cmp        x25, #0x4
1000fb1cc  540008a0  b.eq       0x1000fb2e0
1000fb1d0  1400000e  b          0x1000fb208
1000fb1d4  f100433f  cmp        x25, #0x10
1000fb1d8  54000cc0  b.eq       0x1000fb370
1000fb1dc  f100633f  cmp        x25, #0x18
1000fb1e0  54000e40  b.eq       0x1000fb3a8
...
1000fb380  f9403f34  ldr        x20, [x25, #0x78]
1000fb384  f9403f13  ldr        x19, [x24, #0x78]
1000fb388  eb13029f  cmp        x20, x19
1000fb38c  54004ce0  b.eq       0x1000fbd28
1000fb390  d2800029  mov        x9, #0x1
1000fb394  9280000a  mov        x10, #-0x1
1000fb398  9a8a812e  csel       x14, x9, x10, hi
1000fb39c  aa0e03f5  mov        x21, x14
1000fb3a0  b4001555  cbz        x21, 0x1000fb648
1000fb3a4  140000ae  b          0x1000fb65c
1000fb3a8  927fbaad  and        x13, x21, #0xfffffffffffe
```

**Clang** `_w:BigInt#-__ovl_BigInt`

```asm
100018368  f100205f  cmp        x2, #0x8
10001836c  54000220  b.eq       0x1000183b0
100018370  f100405f  cmp        x2, #0x10
100018374  54000680  b.eq       0x100018444
100018378  f100605f  cmp        x2, #0x18
...
100018444  a9447bfd  ldp        x29, x30, [sp, #0x40]
100018448  a9434ff4  ldp        x20, x19, [sp, #0x30]
10001844c  a94257f6  ldp        x22, x21, [sp, #0x20]
100018450  a9415ff8  ldp        x24, x23, [sp, #0x10]
100018454  a8c567fa  ldp        x26, x25, [sp], #0x50
100018458  17fffca2  b          0x1000176e0
```

## Squaring and multiplication

Identical inputs select the square path. The new Cinder table
contains worker branches directly. Distinct inputs continue at the
load of the second length. Both compilers use conditional negation
for the relative sign and magnitude before the fixed-size tests.

**Previous Cinder** `_w:BigInt#*__ovl_BigInt`

```asm
1000fa770  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000fa774  910003fd  mov        x29, sp
1000fa778  d104c3ff  sub        sp, sp, #0x130
1000fa77c  a90953f3  stp        x19, x20, [sp, #0x90]
1000fa780  a90a5bf5  stp        x21, x22, [sp, #0xa0]
1000fa784  a90b63f7  stp        x23, x24, [sp, #0xb0]
1000fa788  a90c6bf9  stp        x25, x26, [sp, #0xc0]
1000fa78c  a90d73fb  stp        x27, x28, [sp, #0xd0]
1000fa790  aa0003f4  mov        x20, x0
1000fa794  aa0103f6  mov        x22, x1
1000fa798  927cae8d  and        x13, x20, #0xfffffffffff0
1000fa79c  b98005b9  ldrsw      x25, [x13, #0x4]
1000fa7a0  eb16029f  cmp        x20, x22
1000fa7a4  54000201  b.ne       0x1000fa7e4
1000fa7a8  d100072a  sub        x10, x25, #0x1
1000fa7ac  f100215f  cmp        x10, #0x8
1000fa7b0  54000043  b.lo       0x1000fa7b8
1000fa7b4  14000022  b          0x1000fa83c
1000fa7b8  1000006b  adr        x11, 0x1000fa7c4
1000fa7bc  8b0a096b  add        x11, x11, x10, lsl #2
1000fa7c0  d61f0160  br         x11
1000fa7c4  14000022  b          0x1000fa84c
1000fa7c8  1400002d  b          0x1000fa87c
1000fa7cc  14000030  b          0x1000fa88c
1000fa7d0  14000084  b          0x1000fa9e0
1000fa7d4  14000087  b          0x1000fa9f0
1000fa7d8  14000134  b          0x1000faca8
1000fa7dc  14000142  b          0x1000face4
1000fa7e0  14000150  b          0x1000fad20
...
1000fa87c  940086bd  bl         0x10011c370
1000fa880  aa1403e1  mov        x1, x20
1000fa884  97fc230f  bl         0x1000034c0
1000fa888  140005c0  b          0x1000fbf88
```

**Cinder** `_w:BigInt#*__ovl_BigInt`

```asm
1000fbe20  927cac07  and        x7, x0, #0xfffffffffff0
1000fbe24  b98004e2  ldrsw      x2, [x7, #0x4]
1000fbe28  eb01001f  cmp        x0, x1
1000fbe2c  540001e1  b.ne       0x1000fbe68
1000fbe30  d100044a  sub        x10, x2, #0x1
1000fbe34  f100215f  cmp        x10, #0x8
1000fbe38  54000342  b.hs       0x1000fbea0
1000fbe3c  1000006b  adr        x11, 0x1000fbe48
1000fbe40  8b0a096b  add        x11, x11, x10, lsl #2
1000fbe44  d61f0160  br         x11
1000fbe48  17fff1da  b          0x1000f85b0
1000fbe4c  17fff1f1  b          0x1000f8610
1000fbe50  17fff1f8  b          0x1000f8630
1000fbe54  17fff24f  b          0x1000f8790
1000fbe58  17fff256  b          0x1000f87b0
1000fbe5c  17fff309  b          0x1000f8a80
1000fbe60  17fff324  b          0x1000f8af0
1000fbe64  17fff347  b          0x1000f8b80
1000fbe68  927cac27  and        x7, x1, #0xfffffffffff0
1000fbe6c  b98004e3  ldrsw      x3, [x7, #0x4]
1000fbe70  ca010007  eor        x7, x0, x1
1000fbe74  f24000ff  tst        x7, #0x1
1000fbe78  da830468  cneg       x8, x3, ne
1000fbe7c  eb08005f  cmp        x2, x8
1000fbe80  54000161  b.ne       0x1000fbeac
1000fbe84  f100005f  cmp        x2, #0x0
1000fbe88  da82a444  cneg       x4, x2, lt
1000fbe8c  f100089f  cmp        x4, #0x2
1000fbe90  54000180  b.eq       0x1000fbec0
1000fbe94  f100109f  cmp        x4, #0x4
1000fbe98  540000a1  b.ne       0x1000fbeac
1000fbe9c  17fff4d9  b          0x1000f9200
1000fbea0  14008a84  b          0x10011e8b0
```

**Clang** `_w:BigInt#*__ovl_BigInt`

```asm
100018584  927cac08  and        x8, x0, #0xfffffffffff0
100018588  b9800508  ldrsw      x8, [x8, #0x4]
10001858c  eb01001f  cmp        x0, x1
100018590  54000161  b.ne       0x1000185bc
100018594  7100111f  cmp        w8, #0x4
100018598  5400056c  b.gt       0x100018644
10001859c  7100091f  cmp        w8, #0x2
1000185a0  5400076c  b.gt       0x10001868c
1000185a4  7100051f  cmp        w8, #0x1
1000185a8  54000980  b.eq       0x1000186d8
1000185ac  7100091f  cmp        w8, #0x2
1000185b0  54000a41  b.ne       0x1000186f8
1000185b4  aa0003e1  mov        x1, x0
1000185b8  1400f9ba  b          0x100056ca0
1000185bc  927cac29  and        x9, x1, #0xfffffffffff0
1000185c0  b9800529  ldrsw      x9, [x9, #0x4]
1000185c4  4a00002a  eor        w10, w1, w0
1000185c8  f240015f  tst        x10, #0x1
1000185cc  da89052a  cneg       x10, x9, ne
1000185d0  eb08015f  cmp        x10, x8
1000185d4  54000101  b.ne       0x1000185f4
1000185d8  f100011f  cmp        x8, #0x0
1000185dc  da88550a  cneg       x10, x8, mi
1000185e0  f100115f  cmp        x10, #0x4
1000185e4  540006c0  b.eq       0x1000186bc
1000185e8  f100095f  cmp        x10, #0x2
1000185ec  54000041  b.ne       0x1000185f4
1000185f0  1400fc21  b          0x100057674
```

## Fresh and borrowed batches

The fresh driver passes a raw partial to w_bigint_add_small_mut.
Cinder can now prove its witnesses are integers. The conditional call
to w_int_result_seal disappears along with the empty tag guard.
In the worker the allocation and carry fallback now has its own call.
Its hot entry saves only the frame and link registers. These listings
come from the separate inc-cinder binaries.

**Previous Cinder** `_w:fresh`

```asm
100100098  b240bbea  mov        x10, #0x7fffffffffff
10010009c  eb0a02ff  cmp        x23, x10
1001000a0  54000ba8  b.hi       0x1c4
1001000a4  aa1703f5  mov        x21, x23
1001000a8  aa1503e1  mov        x1, x21
1001000ac  aa1303e0  mov        x0, x19
1001000b0  940049ec  bl         _w_bigint_add_small_mut
1001000b4  aa0003f7  mov        x23, x0
1001000b8  92503eed  and        x13, x23, #0xffff000000000000
1001000bc  d2ffff6a  mov        x10, #-0x5000000000000
1001000c0  eb0a01bf  cmp        x13, x10
1001000c4  540000a1  b.ne       0x88
1001000c8  aa1303e2  mov        x2, x19
1001000cc  aa1303e1  mov        x1, x19
1001000d0  aa1703e0  mov        x0, x23
1001000d4  9400196b  bl         _w_int_result_seal
1001000d8  aa1703e0  mov        x0, x23
1001000dc  14000058  b          0x1ec
```

**Previous Cinder** `_w_bigint_add_small_mut`

```asm
100112860  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
100112864  910003fd  mov        x29, sp
100112868  d100c3ff  sub        sp, sp, #0x30
10011286c  f90003f3  str        x19, [sp]
100112870  f90007f4  str        x20, [sp, #0x8]
100112874  f9000bf5  str        x21, [sp, #0x10]
100112878  f9000ff6  str        x22, [sp, #0x18]
10011287c  f90013f7  str        x23, [sp, #0x20]
100112880  f90017f8  str        x24, [sp, #0x28]
100112884  aa0003f5  mov        x21, x0
100112888  aa0103f4  mov        x20, x1
10011288c  d370fead  lsr        x13, x21, #48
100112890  d29fff6a  mov        x10, #0xfffb
100112894  eb0a01bf  cmp        x13, x10
100112898  54000661  b.ne       0x104
10011289c  14000029  b          0xe0
1001128a0  927fbab3  and        x19, x21, #0xfffffffffffe
1001128a4  b9800676  ldrsw      x22, [x19, #0x4]
1001128a8  f10002df  cmp        x22, #0x0
1001128ac  540005cd  b.le       0x104
1001128b0  9100426d  add        x13, x19, #0x10
1001128b4  f94001ae  ldr        x14, [x13]
1001128b8  ab1401d7  adds       x23, x14, x20
1001128bc  9a9f37ed  cset       x13, hs
1001128c0  d280002a  mov        x10, #0x1
```

**Cinder** `_w:fresh`

```asm
100100368  b240bbea  mov        x10, #0x7fffffffffff
10010036c  eb0a02ff  cmp        x23, x10
100100370  54000aa8  b.hi       0x1a4
100100374  aa1703f5  mov        x21, x23
100100378  aa1503e1  mov        x1, x21
10010037c  aa1303e0  mov        x0, x19
100100380  94004924  bl         _w_bigint_add_small_mut
100100384  aa0003f7  mov        x23, x0
100100388  aa1703e0  mov        x0, x23
10010038c  14000058  b          0x1cc
```

**Cinder** `_w_bigint_add_small_mut`

```asm
100112810  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
100112814  910003fd  mov        x29, sp
100112818  aa0003e2  mov        x2, x0
10011281c  aa0103e6  mov        x6, x1
100112820  d370fc4d  lsr        x13, x2, #48
100112824  d29fff6a  mov        x10, #0xfffb
100112828  eb0a01bf  cmp        x13, x10
10011282c  540000e1  b.ne       0x38
100112830  f240005f  tst        x2, #0x1
100112834  540000a1  b.ne       0x38
100112838  927fb843  and        x3, x2, #0xfffffffffffe
10011283c  b9800467  ldrsw      x7, [x3, #0x4]
100112840  f10000ff  cmp        x7, #0x0
100112844  540000ec  b.gt       0x50
100112848  aa0603e1  mov        x1, x6
10011284c  aa0203e0  mov        x0, x2
100112850  940147fc  bl         ___wy_c296c57c
100112854  aa0003e2  mov        x2, x0
100112858  aa0203e0  mov        x0, x2
10011285c  14000024  b          0xdc
100112860  3940046d  ldrb       w13, [x3, #0x1]
100112864  b5ffff2d  cbnz       x13, 0x38
100112868  9100406d  add        x13, x3, #0x10
10011286c  f94001ae  ldr        x14, [x13]
100112870  ab0601c5  adds       x5, x14, x6
```

## Two-call workers

In the intermediate build the dispatcher could jump to each
worker, but the worker still called an allocator and then made a
second ordinary call. The final worker saves the incoming arguments
together and reloads them in their outgoing positions. The allocator
returns in x0. After restoring the frame and link registers the worker
branches to the kernel. An unused second input does not need a home.
The square and product paths use the same lowering.

**Intermediate Cinder** `_w:__bigint_mul2_raw`

```asm
1000f91c0  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000f91c4  910003fd  mov        x29, sp
1000f91c8  d10083ff  sub        sp, sp, #0x20
1000f91cc  f90003e0  str        x0, [sp]
1000f91d0  f90007e1  str        x1, [sp, #0x8]
1000f91d4  940089a7  bl         _w_bigint_alloc_hot4_raw
1000f91d8  f94007e2  ldr        x2, [sp, #0x8]
1000f91dc  f94003e1  ldr        x1, [sp]
1000f91e0  97fc28d8  bl         ___wy_356ecde0
1000f91e4  910003bf  mov        sp, x29
1000f91e8  a8c17bfd  ldp        x29, x30, [sp], #0x10
1000f91ec  d65f03c0  ret
```

**Intermediate Cinder** `_w:__bigint_sqr4_raw`

```asm
1000f8770  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000f8774  910003fd  mov        x29, sp
1000f8778  d10043ff  sub        sp, sp, #0x10
1000f877c  f90003e0  str        x0, [sp]
1000f8780  f90007e1  str        x1, [sp, #0x8]
1000f8784  94008c9f  bl         _w_bigint_alloc_hot8_raw
1000f8788  f94003e1  ldr        x1, [sp]
1000f878c  97fc2bed  bl         ___wy_147344de
1000f8790  910003bf  mov        sp, x29
1000f8794  a8c17bfd  ldp        x29, x30, [sp], #0x10
1000f8798  d65f03c0  ret
```

**Cinder** `_w:__bigint_mul2_raw`

```asm
1000f91e0  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000f91e4  910003fd  mov        x29, sp
1000f91e8  a9bf07e0  stp        x0, x1, [sp, #-0x10]!
1000f91ec  940089c5  bl         _w_bigint_alloc_hot4_raw
1000f91f0  a8c10be1  ldp        x1, x2, [sp], #0x10
1000f91f4  a8c17bfd  ldp        x29, x30, [sp], #0x10
1000f91f8  17fc28d2  b          ___wy_356ecde0
```

**Cinder** `_w:__bigint_sqr4_raw`

```asm
1000f8790  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
1000f8794  910003fd  mov        x29, sp
1000f8798  a9bf7fe0  stp        x0, xzr, [sp, #-0x10]!
1000f879c  94008cbd  bl         _w_bigint_alloc_hot8_raw
1000f87a0  a8c17fe1  ldp        x1, xzr, [sp], #0x10
1000f87a4  a8c17bfd  ldp        x29, x30, [sp], #0x10
1000f87a8  17fc2be6  b          ___wy_147344de
```

## Reusing a wide allocation

The first CBZ rejects an empty slot and B.HS rejects a capacity
outside the allowed interval. After clearing the slot, the workers
build branches around the allocator with a second test of the same
pointer. In the final build a hit falls through to pointer arithmetic.
Branch targets below are relative to the start of the function.

**Workers Cinder** `_w_bigint_xor_wide_raw`

```asm
100167744  f9400ad3  ldr        x19, [x22, #0x10]
100167748  b4001453  cbz        x19, 0x2d0
10016774c  b9401ecd  ldr        w13, [x22, #0x1c]
100167750  cb1701ae  sub        x14, x13, x23
100167754  eb1701df  cmp        x14, x23
100167758  54001402  b.hs       0x2d8
10016775c  f9000adf  str        xzr, [x22, #0x10]
100167760  aa1303f6  mov        x22, x19
100167764  b5000256  cbnz       x22, 0xac
100167768  d3407aed  ubfx       x13, x23, #0, #31
```

**Final Cinder** `_w_bigint_xor_wide_raw`

```asm
100167514  f9400ad3  ldr        x19, [x22, #0x10]
100167518  b4000a93  cbz        x19, 0x198
10016751c  b9401ecd  ldr        w13, [x22, #0x1c]
100167520  cb1701ae  sub        x14, x13, x23
100167524  eb1701df  cmp        x14, x23
100167528  54000a02  b.hs       0x198
10016752c  f9000adf  str        xzr, [x22, #0x10]
100167530  aa1303f6  mov        x22, x19
100167534  910042cd  add        x13, x22, #0x10
100167538  d2800044  mov        x4, #0x2
```

## Sparse switch placement

The 33 instruction words from the bit extraction through the final
branch to the multiply-add matched the previous release before
alignment. The loop had moved 48 bytes earlier. Aligning the rotated
body to a 32-byte offset within its function moved it forward by
24 bytes. The conditional backedge skips the padding. The listing
shows the bit-25 variant with function-relative jump targets.

**Previous Cinder** `_w:measure`

```asm
1001009e8  d3597a6e  ubfx       x14, x19, #25, #6
1001009ec  9ace276a  lsr        x10, x27, x14
1001009f0  3700010a  tbnz       w10, #0x0, 0x320
1001009f4  d2800a76  mov        x22, #0x53
1001009f8  9b1a5a73  madd       x19, x19, x26, x22
1001009fc  91000694  add        x20, x20, #0x1
100100a00  eb17029f  cmp        x20, x23
100100a04  54ffff2b  b.lt       0x2f8
```

**Before alignment Cinder** `_w:measure`

```asm
1001009b8  d3597a6e  ubfx       x14, x19, #25, #6
1001009bc  9ace276a  lsr        x10, x27, x14
1001009c0  3700010a  tbnz       w10, #0x0, 0x310
1001009c4  d2800a76  mov        x22, #0x53
1001009c8  9b1a5a73  madd       x19, x19, x26, x22
1001009cc  91000694  add        x20, x20, #0x1
1001009d0  eb17029f  cmp        x20, x23
1001009d4  54ffff2b  b.lt       0x2e8
```

**Final Cinder** `_w:measure`

```asm
1001009d0  d3597a6e  ubfx       x14, x19, #25, #6
1001009d4  9ace276a  lsr        x10, x27, x14
1001009d8  3700014a  tbnz       w10, #0x0, 0x330
1001009dc  d2800a76  mov        x22, #0x53
1001009e0  9b1a5a73  madd       x19, x19, x26, x22
1001009e4  91000694  add        x20, x20, #0x1
1001009e8  eb17029f  cmp        x20, x23
1001009ec  54ffff2b  b.lt       0x300
```
