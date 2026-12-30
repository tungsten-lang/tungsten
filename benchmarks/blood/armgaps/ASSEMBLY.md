# Linked ARM64 instructions

[Results](README.md) · [Executable hashes](binaries.csv)

These are excerpts of the release executables on Apple M3 Max, disassembled
with LLVM 23. Each row gives the virtual address, machine word and decoded
instruction. Branch destinations are absolute. Ellipses separate excerpts.
The Cinder names come from its symbol map. Clang names come from llvm-nm.
Both compilers received the same Tungsten source. The front end can choose
different IR for the two targets.

## Repeated XOR scan

Both backends use the range-sum transformation in
[core/runtime/arrays.w](../../../core/runtime/arrays.w). Previously Cinder
reloaded the array pointer and negated the mask width on every scalar word.
Now it broadcasts both loop invariants, uses four independent sums, and
handles eight words per iteration. Both versions below use paired loads
for the vector loop. Cinder interleaves each XOR, mask and add.

**Previous Cinder** `_w_array_range_bit_sum`

```asm
100151120  f94003e9  ldr        x9, [sp]
100151124  f875792e  ldr        x14, [x9, x21, lsl #3]
100151128  ca1401cd  eor        x13, x14, x20
10015112c  cb1303ee  neg        x14, x19
100151130  8a0e01af  and        x15, x13, x14
100151134  8b0f0339  add        x25, x25, x15
100151138  910006b5  add        x21, x21, #0x1
10015113c  eb1b02bf  cmp        x21, x27
100151140  54ffff0b  b.lt       0x100151120
```

**Cinder** `_w_array_range_bit_sum`

```asm
10014e650  aa1903eb  mov        x11, x25
10014e654  9e670160  fmov       d0, x11
10014e658  4e080d98  dup.2d     v24, x12
10014e65c  aa1303eb  mov        x11, x19
10014e660  cb0b03eb  neg        x11, x11
10014e664  4e080d77  dup.2d     v23, x11
10014e668  4f00e401  movi.16b   v1, #0x0
10014e66c  4f00e402  movi.16b   v2, #0x0
10014e670  4f00e403  movi.16b   v3, #0x0
10014e674  d343fd4b  lsr        x11, x10, #3
10014e678  b400024b  cbz        x11, 0x10014e6c0
...
10014e680  ad414530  ldp        q16, q17, [x9, #0x20]
10014e684  acc24d32  ldp        q18, q19, [x9], #0x40
10014e688  6e381e10  eor.16b    v16, v16, v24
10014e68c  4e371e10  and.16b    v16, v16, v23
10014e690  4ef08400  add.2d     v0, v0, v16
10014e694  6e381e31  eor.16b    v17, v17, v24
10014e698  4e371e31  and.16b    v17, v17, v23
10014e69c  4ef18421  add.2d     v1, v1, v17
10014e6a0  6e381e52  eor.16b    v18, v18, v24
10014e6a4  4e371e52  and.16b    v18, v18, v23
10014e6a8  4ef28442  add.2d     v2, v2, v18
10014e6ac  6e381e73  eor.16b    v19, v19, v24
10014e6b0  4e371e73  and.16b    v19, v19, v23
10014e6b4  4ef38463  add.2d     v3, v3, v19
10014e6b8  f100056b  subs       x11, x11, #0x1
10014e6bc  54fffe21  b.ne       0x10014e680
```

**Clang** `_w_array_range_bit_sum`

```asm
100123cc8  ad7f1dc6  ldp        q6, q7, [x14, #-0x20]
100123ccc  acc245d0  ldp        q16, q17, [x14], #0x40
100123cd0  6e221cc6  eor.16b    v6, v6, v2
100123cd4  6e221ce7  eor.16b    v7, v7, v2
100123cd8  6e221e10  eor.16b    v16, v16, v2
100123cdc  6e221e31  eor.16b    v17, v17, v2
100123ce0  4e201cc6  and.16b    v6, v6, v0
100123ce4  4e201ce7  and.16b    v7, v7, v0
100123ce8  4e201e10  and.16b    v16, v16, v0
100123cec  4e201e31  and.16b    v17, v17, v0
100123cf0  4ee184c1  add.2d     v1, v6, v1
100123cf4  4ee384e3  add.2d     v3, v7, v3
100123cf8  4ee48604  add.2d     v4, v16, v4
100123cfc  4ee58625  add.2d     v5, v17, v5
100123d00  f1002210  subs       x16, x16, #0x8
100123d04  54fffe21  b.ne       0x100123cc8
```

## Ordered dot product

Clang loads four pairs of vectors and adds the eight products in
source order. Cinder can group exact integer-valued products after checking
the seed, term count and every lane. The old loop used a horizontal add
per group. The new loop reduces its two accumulators once after the last
accepted group. A failed check jumps to that reduction with both pointers
still at the first rejected product. Scalar ordered addition resumes there.

**Previous Cinder** `_w:other`

```asm
100103d10  3dc00122  ldr        q2, [x9]
100103d14  3dc00183  ldr        q3, [x12]
100103d18  6e63dc42  fmul.2d    v2, v2, v3
100103d1c  4e618844  frintn.2d  v4, v2
100103d20  4e62e484  fcmeq.2d   v4, v4, v2
100103d24  6ee2ecc5  facgt.2d   v5, v6, v2
100103d28  4e251c84  and.16b    v4, v4, v5
...
100103dac  6e31a8e4  uminv.16b  b4, v7
100103db0  9e660090  fmov       x16, d4
100103db4  b4000110  cbz        x16, 0x100103dd4
100103db8  7e70d821  faddp.2d   d1, v1
100103dbc  1e612800  fadd       d0, d0, d1
100103dc0  91010129  add        x9, x9, #0x40
100103dc4  9101018c  add        x12, x12, #0x40
100103dc8  d100216b  sub        x11, x11, #0x8
100103dcc  f100217f  cmp        x11, #0x8
100103dd0  54fffa02  b.hs       0x100103d10
```

**Cinder** `_w:other`

```asm
100101768  ad400d22  ldp        q2, q3, [x9]
10010176c  ad404590  ldp        q16, q17, [x12]
100101770  6e70dc42  fmul.2d    v2, v2, v16
100101774  6e71dc63  fmul.2d    v3, v3, v17
100101778  ad411524  ldp        q4, q5, [x9, #0x20]
10010177c  ad414d92  ldp        q18, q19, [x12, #0x20]
100101780  6e72dc84  fmul.2d    v4, v4, v18
100101784  6e73dca5  fmul.2d    v5, v5, v19
100101788  4e618850  frintn.2d  v16, v2
10010178c  6ee2ec34  facgt.2d   v20, v1, v2
100101790  4e618871  frintn.2d  v17, v3
...
1001017d4  6e31aa10  uminv.16b  b16, v16
1001017d8  9e660210  fmov       x16, d16
1001017dc  b4000150  cbz        x16, 0x100101804
1001017e0  4e64d442  fadd.2d    v2, v2, v4
1001017e4  4e65d463  fadd.2d    v3, v3, v5
1001017e8  4e62d4c6  fadd.2d    v6, v6, v2
1001017ec  4e63d4e7  fadd.2d    v7, v7, v3
1001017f0  91010129  add        x9, x9, #0x40
1001017f4  9101018c  add        x12, x12, #0x40
1001017f8  d100216b  sub        x11, x11, #0x8
1001017fc  f100217f  cmp        x11, #0x8
100101800  54fffb42  b.hs       0x100101768
100101804  4e67d4c6  fadd.2d    v6, v6, v7
100101808  7e70d8c6  faddp.2d   d6, v6
10010180c  1e662800  fadd       d0, d0, d6
```

**Clang** `_w:other`

```asm
100085600  ad7f0500  ldp        q0, q1, [x8, #-0x20]
100085604  acc20d02  ldp        q2, q3, [x8], #0x40
100085608  ad7f1524  ldp        q4, q5, [x9, #-0x20]
10008560c  acc21d26  ldp        q6, q7, [x9], #0x40
100085610  6e64dc00  fmul.2d    v0, v0, v4
100085614  5e180404  mov        d4, v0[1]
100085618  6e65dc21  fmul.2d    v1, v1, v5
10008561c  5e180425  mov        d5, v1[1]
100085620  6e66dc42  fmul.2d    v2, v2, v6
100085624  5e180446  mov        d6, v2[1]
100085628  6e67dc63  fmul.2d    v3, v3, v7
10008562c  5e180467  mov        d7, v3[1]
100085630  1e602920  fadd       d0, d9, d0
100085634  1e642800  fadd       d0, d0, d4
100085638  1e612800  fadd       d0, d0, d1
10008563c  1e652800  fadd       d0, d0, d5
100085640  1e622800  fadd       d0, d0, d2
100085644  1e662800  fadd       d0, d0, d6
100085648  1e632800  fadd       d0, d0, d3
10008564c  1e672809  fadd       d9, d0, d7
100085650  f100214a  subs       x10, x10, #0x8
100085654  54fffd61  b.ne       0x100085600
```

## Multiplication by one word

The index is the sum of the two limb counts less two. A 16-limb
multiplicand used to reach the comparison against 17 after eight other
comparisons. Cinder now uses an unsigned range check and branches into a
local array of four-byte branches. Holes go to the normal default target.
Clang uses a byte table of offsets and a computed branch. The code for
small equal-width products tests the relative signs before this dispatch.

**Previous Cinder** `_w:BigInt#*__ovl_BigInt`

```asm
1000fda68  f1000dbf  cmp        x13, #0x3
1000fda6c  54000041  b.ne       0x1000fda74
1000fda70  14000044  b          0x1000fdb80
1000fda74  f10011bf  cmp        x13, #0x4
1000fda78  54000041  b.ne       0x1000fda80
1000fda7c  1400007a  b          0x1000fdc64
...
1000fdaa4  f10021bf  cmp        x13, #0x8
1000fdaa8  54000041  b.ne       0x1000fdab0
1000fdaac  1400018f  b          0x1000fe0e8
1000fdab0  f10025bf  cmp        x13, #0x9
1000fdab4  54000041  b.ne       0x1000fdabc
1000fdab8  140001e4  b          0x1000fe248
1000fdabc  f10045bf  cmp        x13, #0x11
1000fdac0  54000041  b.ne       0x1000fdac8
1000fdac4  14000232  b          0x1000fe38c
```

**Cinder** `_w:BigInt#*__ovl_BigInt`

```asm
1000fb3ac  8b1a032d  add        x13, x25, x26
1000fb3b0  d10009aa  sub        x10, x13, #0x2
1000fb3b4  f101015f  cmp        x10, #0x40
1000fb3b8  54000043  b.lo       0x1000fb3c0
1000fb3bc  14000066  b          0x1000fb554
1000fb3c0  1000006b  adr        x11, 0x1000fb3cc
1000fb3c4  8b0a096b  add        x11, x11, x10, lsl #2
1000fb3c8  d61f0160  br         x11
1000fb3cc  14000063  b          0x1000fb558
1000fb3d0  1400006e  b          0x1000fb588
1000fb3d4  140000a6  b          0x1000fb66c
1000fb3d8  140000e6  b          0x1000fb770
```

**Clang** `_w:BigInt#*__ovl_BigInt`

```asm
10001861c  0b080128  add        w8, w9, w8
100018620  51000908  sub        w8, w8, #0x2
100018624  7100fd1f  cmp        w8, #0x3f
100018628  54000328  b.hi       0x10001868c
10001862c  f0000949  adrp       x9, 0x100143000
100018630  91204129  add        x9, x9, #0x810
100018634  1000008a  adr        x10, 0x100018644
100018638  3868692b  ldrb       w11, [x9, x8]
10001863c  8b0b094a  add        x10, x10, x11, lsl #2
100018640  d61f0140  br         x10
100018644  1400f990  b          0x100056c84
```

## BigInt shift and temporary ownership

The caller has already checked the result tag. The old call passed a
witness count, the result, one live witness and two zero arguments.
The new two-argument helper checks both integer tags, nonzero heap payloads
and identity before the pool return. For this release the Cinder caller
branches to a 384-byte helper instead of the generic 1,008-byte routine.
Clang also calls a two-argument helper in the measured loop.

**Previous Cinder** `_w:big_ops`

```asm
100109a7c  d2800004  mov        x4, #0x0
100109a80  d2800003  mov        x3, #0x0
100109a84  aa1303e2  mov        x2, x19
100109a88  aa1803e1  mov        x1, x24
100109a8c  d2800020  mov        x0, #0x1
100109a90  94003254  bl         0x1001163e0
100109a94  d3405ead  ubfx       x13, x21, #0, #24
100109a98  8b0d0294  add        x20, x20, x13
```

**Cinder** `_w:big_ops`

```asm
1001071bc  92503f0d  and        x13, x24, #0xffff000000000000
1001071c0  d2ffff6a  mov        x10, #-0x5000000000000
1001071c4  eb0a01bf  cmp        x13, x10
1001071c8  54000081  b.ne       0x1001071d8
1001071cc  aa1303e1  mov        x1, x19
1001071d0  aa1803e0  mov        x0, x24
1001071d4  940018e7  bl         0x10010d570
1001071d8  d3405ead  ubfx       x13, x21, #0, #24
1001071dc  8b0d0294  add        x20, x20, x13
```

**Clang** `_w:big_ops`

```asm
1000893b8  94028602  bl         0x10012abc0
1000893bc  d370fc0a  lsr        x10, x0, #48
1000893c0  eb1a015f  cmp        x10, x26
1000893c4  54000101  b.ne       0x1000893e4
1000893c8  9340bc19  sbfx       x25, x0, #0, #48
1000893cc  9370fc08  asr        x8, x0, #48
1000893d0  b100151f  cmn        x8, #0x5
1000893d4  54fffbe1  b.ne       0x100089350
1000893d8  aa1803e1  mov        x1, x24
1000893dc  97ffecef  bl         0x100084798
1000893e0  17ffffdc  b          0x100089350
```

## Equal-width division

For equal positive stored sizes of at least two limbs the signs come
from the two overlays. Both dispatchers call the same short quotient
algorithm. Cinder still saves ten general registers in addition to the
frame pointer and link register. Clang has a frameless fast path with a
conditional comparison and a tail branch. The remaining timing difference
also includes the caller, boxing and disposal of the previous result.

**Cinder** `_w:BigInt#/__ovl_BigInt`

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

**Clang** `_w:BigInt#/__ovl_BigInt`

```asm
100018de0  927cac0b  and        x11, x0, #0xfffffffffff0
100018de4  b940056c  ldr        w12, [x11, #0x4]
100018de8  93407d89  sxtw       x9, w12
100018dec  927cac2a  and        x10, x1, #0xfffffffffff0
100018df0  b9400548  ldr        w8, [x10, #0x4]
100018df4  7100099f  cmp        w12, #0x2
100018df8  7a48a180  ccmp       w12, w8, #0x0, ge
100018dfc  540002c0  b.eq       0x100018e54
...
100018e54  4a000028  eor        w8, w1, w0
100018e58  92400103  and        x3, x8, #0x1
100018e5c  aa0903e2  mov        x2, x9
100018e60  17ffac78  b          0x100004040
```

## Sparse switch

Deferring the state mask also puts a nonempty exit between the
switch and its arms in the block list. Cinder moves the exit after the
latch so a miss falls straight through to the multiply-add. The hit path
still checks the full key. This is the original shift-by-15 input.

**Previous Cinder** `_w:measure`

```asm
100102ef0  d34f526e  ubfx       x14, x19, #15, #6
100102ef4  9ace276a  lsr        x10, x27, x14
100102ef8  3700014a  tbnz       w10, #0x0, 0x100102f20
100102efc  d2800a75  mov        x21, #0x53
100102f00  9b1a566e  madd       x14, x19, x26, x21
100102f04  d34079d3  ubfx       x19, x14, #0, #31
100102f08  91000694  add        x20, x20, #0x1
100102f0c  eb16029f  cmp        x20, x22
100102f10  54ffff0b  b.lt       0x100102ef0
100102f14  14000281  b          0x100103918
```

**Cinder** `_w:measure`

```asm
1001009e0  eb17029f  cmp        x20, x23
1001009e4  5400044a  b.ge       0x100100a6c
1001009e8  d34f526e  ubfx       x14, x19, #15, #6
1001009ec  9ace276a  lsr        x10, x27, x14
1001009f0  3700010a  tbnz       w10, #0x0, 0x100100a10
1001009f4  d2800a76  mov        x22, #0x53
1001009f8  9b1a5a73  madd       x19, x19, x26, x22
1001009fc  91000694  add        x20, x20, #0x1
100100a00  eb17029f  cmp        x20, x23
100100a04  54ffff2b  b.lt       0x1001009e8
```

**Clang** `_w:measure`

```asm
100084c64  d34ffc0b  lsr        x11, x0, #15
100084c68  9acb254b  lsr        x11, x10, x11
100084c6c  370000cb  tbnz       w11, #0x0, 0x100084c84
100084c70  52800a6c  mov        w12, #0x53
100084c74  9b093000  madd       x0, x0, x9, x12
100084c78  f1000694  subs       x20, x20, #0x1
100084c7c  54ffff41  b.ne       0x100084c64
```

## Two-way method cache

Cinder probes inline. Clang enters a runtime helper. The client
acquires the publication key, arity and method pointer and checks the
key again. On this CPU LDAPUR can directly address the payload fields.
A generic target still uses LDAR with explicit address calculations.
The callee also contributes to the residual gap. For example, Cinder
checks the range of the noinline result before boxing it. Clang can
prove it fits from the callee’s mask.

**Previous Cinder** `_w:receiver_loop`

```asm
100102a64  9100606e  add        x14, x3, #0x18
100102a68  c8dffdcb  ldar       x11, [x14]
100102a6c  eb0a017f  cmp        x11, x10
100102a70  540001a1  b.ne       0x100102aa4
100102a74  910021cc  add        x12, x14, #0x8
100102a78  910041cd  add        x13, x14, #0x10
100102a7c  88dffd8c  ldar       w12, [x12]
100102a80  c8dffdb0  ldar       x16, [x13]
100102a84  c8dffdcb  ldar       x11, [x14]
```

**Cinder** `_w:receiver_loop`

```asm
100100544  f8bfc06b  ldapr      x11, [x3]
100100548  b260014a  orr        x10, x10, #0x100000000
10010054c  eb0a017f  cmp        x11, x10
100100550  54000260  b.eq       0x10010059c
100100554  9100606e  add        x14, x3, #0x18
100100558  f8bfc1cb  ldapr      x11, [x14]
10010055c  eb0a017f  cmp        x11, x10
100100560  54000161  b.ne       0x10010058c
100100564  994081cc  ldapur     w12, [x14, #0x8]
100100568  d94101d0  ldapur     x16, [x14, #0x10]
10010056c  f8bfc1cb  ldapr      x11, [x14]
100100570  b40000f0  cbz        x16, 0x10010058c
100100574  eb0a017f  cmp        x11, x10
100100578  fa410980  ccmp       x12, #0x1, #0x0, eq
10010057c  54000081  b.ne       0x10010058c
100100580  aa0203e1  mov        x1, x2
100100584  d63f0200  blr        x16
```

**Clang** `_w_method_call_pic_1_any`

```asm
10011d55c  f8bfc069  ldapr      x9, [x3]
10011d560  b40000a9  cbz        x9, 0x10011d574
10011d564  eb08013f  cmp        x9, x8
10011d568  54000060  b.eq       0x10011d574
10011d56c  d9418069  ldapur     x9, [x3, #0x18]
10011d570  91006063  add        x3, x3, #0x18
10011d574  eb08013f  cmp        x9, x8
10011d578  54000161  b.ne       0x10011d5a4
10011d57c  99408069  ldapur     w9, [x3, #0x8]
10011d580  d9410064  ldapur     x4, [x3, #0x10]
10011d584  7100053f  cmp        w9, #0x1
10011d588  540000e1  b.ne       0x10011d5a4
10011d58c  b40000c4  cbz        x4, 0x10011d5a4
10011d590  f8bfc069  ldapr      x9, [x3]
10011d594  eb08013f  cmp        x9, x8
10011d598  54000061  b.ne       0x10011d5a4
10011d59c  aa0203e1  mov        x1, x2
10011d5a0  d61f0080  br         x4
```

**Cinder** `_w:FirstStep#advance`

```asm
100100284  aa1403e0  mov        x0, x20
100100288  97ffffd2  bl         0x1001001d0
10010028c  aa0003f3  mov        x19, x0
100100290  9340be6e  sbfx       x14, x19, #0, #48
100100294  eb1301df  cmp        x14, x19
100100298  54000081  b.ne       0x1001002a8
10010029c  aa1303e0  mov        x0, x19
1001002a0  f2ffff40  movk       x0, #0xfffa, lsl #48
1001002a4  14000008  b          0x1001002c4
```

**Clang** `_w:FirstStep#advance`

```asm
100084284  9340bc20  sbfx       x0, x1, #0, #48
100084288  97fffff3  bl         0x100084254
10008428c  d2ffff48  mov        x8, #-0x6000000000000
100084290  aa080000  orr        x0, x0, x8
100084294  a8c17bfd  ldp        x29, x30, [sp], #0x10
100084298  d65f03c0  ret
```

## Counted BigInt update

Both backends still batch the increments and call the update routine.
The Cinder caller previously sent the first three guards to three
separate copies of the same moves. The first jump spanned 7,808 bytes.
The new caller falls through to the moves for an unchanged object.
The other guards can branch back to those same moves. Clang keeps the
batch size in x28 and combines two guards with CCMN. Cinder still
spills the batch size around the call.

**Previous Cinder** `_w:other`

```asm
100104ff0  940078b0  bl         0x1001232b0
100104ff4  aa0003f8  mov        x24, x0
100104ff8  f9420fea  ldr        x10, [sp, #0x418]
100104ffc  8b0a0276  add        x22, x19, x10
100105000  eb18029f  cmp        x20, x24
100105004  5400f400  b.eq       0x100106e84
100105008  92503e8d  and        x13, x20, #0xffff000000000000
10010500c  d2ffff6a  mov        x10, #-0x5000000000000
100105010  eb0a01bf  cmp        x13, x10
100105014  9a9f17f5  cset       x21, eq
100105018  b400f3d5  cbz        x21, 0x100106e90
10010501c  b400f415  cbz        x21, 0x100106e9c
...
100106e84  aa1603f3  mov        x19, x22
100106e88  aa1803f4  mov        x20, x24
100106e8c  17fff841  b          0x100104f90
100106e90  aa1603f3  mov        x19, x22
100106e94  aa1803f4  mov        x20, x24
100106e98  17fff83e  b          0x100104f90
100106e9c  aa1603f3  mov        x19, x22
100106ea0  aa1803f4  mov        x20, x24
100106ea4  17fff83b  b          0x100104f90
```

**Cinder** `_w:other`

```asm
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
```

**Clang** `_w:other`

```asm
1000860a0  9a9f051c  csinc      x28, x8, xzr, eq
1000860a4  aa180381  orr        x1, x28, x24
1000860a8  aa1403e0  mov        x0, x20
1000860ac  d2ffff42  mov        x2, #-0x6000000000000
1000860b0  940293ee  bl         0x10012b068
1000860b4  8b150395  add        x21, x28, x21
1000860b8  eb00029f  cmp        x20, x0
1000860bc  9370fe88  asr        x8, x20, #48
1000860c0  ba451900  ccmn       x8, #0x5, #0x0, ne
1000860c4  54fffd81  b.ne       0x100086074
```

## Cold increment layout

The [cold repeats](cold-repeat.csv) time the setup, including the shift
that constructs the initial value. To check whether the Clang build
introduced more work, I compared the linked instruction words between
the [two releases](binaries.csv). The first row covers offsets 0x17dc
through 0x1894 inclusive in `_w:other`. The other rows cover entire
functions. The last column counts differences in the encoded words.

| Code | Previous address | Current address | Words | Changed words |
|---|---|---|---:|---|
| Clang increment caller | 0x10008677c | 0x100086044 | 47 | 4 BL |
| Clang `_w_bigint_loop_add` | 0x10012b1e8 | 0x10012b068 | 70 | 2 B, 1 BL |
| Clang `_w_bit_shl` | 0x10012aaec | 0x10012a96c | 148 | 1 B, 5 BL |
| Cinder `_w_bigint_loop_add` | 0x1001232b0 | 0x100120ab0 | 196 | 5 BL, 2 ADRP |
| Cinder `_w_bit_shl` | 0x100122610 | 0x10011fe10 | 300 | 7 BL, 2 ADRP |

The four calls in the Clang caller still target the shift, batched
update, release and integer conversion. Only the PC-relative offsets
changed. Both backends retain the same offsets modulo 64 for the two
helpers. Cinder's shift now spans the 16 KiB boundary at 0x100120000.
The timing includes allocation and calls beyond these excerpts, so this
comparison leaves layout and first-use effects as possible causes.

## 1,024-bit subtraction

The six supported widths fall below the minimum for an indexed
table. Cinder compares against 2, 3, 4, 8 and 16 limbs in sequence.
It then reads the most significant words and compares them twice.
Clang first partitions the range at 7. On the 16-limb path it restores
the saved registers and tail-branches to the fixed-width worker.
This is a remaining cost in Cinder.

**Cinder** `_w:BigInt#-__ovl_BigInt`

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
1000f9ae4  1400006b  b          0x1000f9c90
...
1000f9c90  927fbaad  and        x13, x21, #0xfffffffffffe
1000f9c94  910041b9  add        x25, x13, #0x10
1000f9c98  927fbacd  and        x13, x22, #0xfffffffffffe
1000f9c9c  910041b8  add        x24, x13, #0x10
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
```

**Clang** `_w:BigInt#-__ovl_BigInt`

```asm
100018308  eb08005f  cmp        x2, x8
10001830c  540001e1  b.ne       0x100018348
100018310  f1001c5f  cmp        x2, #0x7
100018314  540002ac  b.gt       0x100018368
...
100018368  f100205f  cmp        x2, #0x8
10001836c  54000220  b.eq       0x1000183b0
100018370  f100405f  cmp        x2, #0x10
100018374  54000680  b.eq       0x100018444
...
100018444  a9447bfd  ldp        x29, x30, [sp, #0x40]
100018448  a9434ff4  ldp        x20, x19, [sp, #0x30]
10001844c  a94257f6  ldp        x22, x21, [sp, #0x20]
100018450  a9415ff8  ldp        x24, x23, [sp, #0x10]
100018454  a8c567fa  ldp        x26, x25, [sp], #0x50
100018458  17fffca2  b          0x1000176e0
```

## Folded integer recurrence

The [runtime helper](../../../core/runtime/objects.w) composes
the recurrence in logarithmic time. Thirty million source steps
need only 25 iterations of this loop. Cinder uses a frame, seven
callee-saved registers and a branch on the low bit. Clang needs
no frame and uses a conditional select and a second multiply-add.
The timer includes code outside this helper, including dispatch
and the first access to the code on this invocation.

**Cinder** `_w_iterate_affine_i64`

```asm
100118260  a9bf7bfd  stp        x29, x30, [sp, #-0x10]!
100118264  910003fd  mov        x29, sp
100118268  d10243ff  sub        sp, sp, #0x90
10011826c  f9002bf3  str        x19, [sp, #0x50]
100118270  f9002ff4  str        x20, [sp, #0x58]
100118274  f90033f5  str        x21, [sp, #0x60]
100118278  f90037f6  str        x22, [sp, #0x68]
10011827c  f9003bf7  str        x23, [sp, #0x70]
100118280  f9003ff8  str        x24, [sp, #0x78]
100118284  f90043f9  str        x25, [sp, #0x80]
...
1001182b0  b40001d4  cbz        x20, 0x1001182e8
1001182b4  f240029f  tst        x20, #0x1
1001182b8  540001c0  b.eq       0x1001182f0
1001182bc  9b16566e  madd       x14, x19, x22, x21
1001182c0  8a1801d7  and        x23, x14, x24
1001182c4  d341fe94  lsr        x20, x20, #1
1001182c8  9100066d  add        x13, x19, #0x1
1001182cc  9b157dae  mul        x14, x13, x21
1001182d0  8a1801d5  and        x21, x14, x24
1001182d4  9b137e6e  mul        x14, x19, x19
1001182d8  8a1801d3  and        x19, x14, x24
1001182dc  aa1703f6  mov        x22, x23
1001182e0  f100029f  cmp        x20, #0x0
1001182e4  54fffe81  b.ne       0x1001182b4
1001182e8  aa1603e0  mov        x0, x22
1001182ec  14000003  b          0x1001182f8
1001182f0  aa1603f7  mov        x23, x22
1001182f4  17fffff4  b          0x1001182c4
```

**Clang** `_w_iterate_affine_i64`

```asm
1001235b0  eb010048  subs       x8, x2, x1
1001235b4  fa40c904  ccmp       x8, #0x0, #0x4, gt
1001235b8  54000160  b.eq       0x1001235e4
1001235bc  9b031009  madd       x9, x0, x3, x4
1001235c0  8a050129  and        x9, x9, x5
1001235c4  f240011f  tst        x8, #0x1
1001235c8  9a890000  csel       x0, x0, x9, eq
1001235cc  d341fd08  lsr        x8, x8, #1
1001235d0  9b031089  madd       x9, x4, x3, x4
1001235d4  8a050124  and        x4, x9, x5
1001235d8  9b037c69  mul        x9, x3, x3
1001235dc  8a050123  and        x3, x9, x5
1001235e0  b5fffee8  cbnz       x8, 0x1001235bc
1001235e4  d65f03c0  ret
```

## Cold entry into the folded loop

Both the trial and the final Cinder driver use the same 192 bytes
for the arithmetic helper above. In the trial, the first clock call and
the branch at 0x1001037c8 lie on one 16 KiB page. The two register
moves at 0x10010488c lie on the next page. In the final driver, both
the direct hit and the slower equality check reach the same local
pair of moves. This removes a code-page crossing from the timed path.
The rest of the driver moved too, so this comparison cannot isolate
the cost of a page fault.

**Trial Cinder** `_w:other`

```asm
1001037b0  94005910  bl         0x100119bf0
1001037b4  aa0003fb  mov        x27, x0
1001037b8  d286d8ca  mov        x10, #0x36c6
1001037bc  f2a0ceca  movk       x10, #0x676, lsl #16
1001037c0  f2ffff2a  movk       x10, #0xfff9, lsl #48
1001037c4  eb0a02bf  cmp        x21, x10
1001037c8  54008620  b.eq       0x10010488c
...
1001037ec  94003279  bl         0x1001101d0
1001037f0  aa0003ed  mov        x13, x0
1001037f4  f10009bf  cmp        x13, #0x2
1001037f8  54008500  b.eq       0x100104898
...
10010488c  d2800015  mov        x21, #0x0
100104890  aa1603f7  mov        x23, x22
100104894  17fff1b9  b          0x100100f78
100104898  d2800015  mov        x21, #0x0
10010489c  aa1603f7  mov        x23, x22
1001048a0  17fff1b6  b          0x100100f78
```

**Cinder** `_w:other`

```asm
100103918  940058d2  bl         0x100119c60
10010391c  aa0003fb  mov        x27, x0
100103920  d286d8ca  mov        x10, #0x36c6
100103924  f2a0ceca  movk       x10, #0x676, lsl #16
100103928  f2ffff2a  movk       x10, #0xfff9, lsl #48
10010392c  eb0a02bf  cmp        x21, x10
100103930  54000081  b.ne       0x100103940
100103934  d2800015  mov        x21, #0x0
100103938  aa1603f7  mov        x23, x22
10010393c  17fff5cf  b          0x100101078
...
100103960  9400324c  bl         0x100110290
100103964  aa0003ed  mov        x13, x0
100103968  f10009bf  cmp        x13, #0x2
10010396c  54fffe40  b.eq       0x100103934
100103970  17fffcb0  b          0x100102c30
```
