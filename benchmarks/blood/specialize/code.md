# Generated code for the measured loops

[Measurements and method](README.md) · [Original code and analysis](../dispatch/PRIMITIVES.md)

These are excerpts from the emitted LLVM IR and final ARM64 executables on the M3 Max. Each assembly line includes its address and the instruction word. Symbol addends and disassembler comments are omitted. The addresses apply only to this build.

## Passed callback

The original [callback_loop](../dispatch/flow.w#L11) took a tagged closure as its third parameter. The generic function remains available to dynamic callers.

```llvm
define internal i64 @__wy_b40187d9(i64 %.count, i64 %.initial, i64 %.step) #0 {
while.body.1:
  %t5 = load i64, ptr %vs.1, align 8
  %t6 = call i64 @__w_int_fast(i64 %t5)
  %t8.ic = getelementptr inbounds [24 x i8], ptr @.ic, i64 3407
  %t8 = call i64 @w_method_call_cached_1_any(i64 %.step, i64 u0xfff90006c6c61638, i64 %t6, ptr %t8.ic)
  %t9 = call i64 @__w_cast_i64_fast(i64 %t8)
  store i64 %t9, ptr %vs.1, align 8
  %t10 = load i64, ptr %vs.2, align 8
  %t11 = add i64 %t10, 1
  store i64 %t11, ptr %vs.2, align 8
  br label %while.cond.0
```

The stateless instance takes only the count and initial state. The one direct call in each new loop is to `advance_inline`. The captured variant gets one extra integer, consumed by the XOR.

```llvm
define internal i64 @__wy_ae1bd146(i64 %.count, i64 %.initial) #0 {
while.body.1:
  %t5 = load i64, ptr %vs.1, align 8
  %t6 = call i64 @__wy_fbf0604a(i64 %t5)
  store i64 %t6, ptr %vs.1, align 8
  %t7 = load i64, ptr %vs.2, align 8
  %t8 = add i64 %t7, 1
  store i64 %t8, ptr %vs.2, align 8
  br label %while.cond.0
```

```llvm
define internal i64 @__wy_395acab9(i64 %.count, i64 %.initial, i64 %.__capture.1.0) #0 {
while.body.1:
  %t5 = load i64, ptr %vs.1, align 8
  %t6 = call i64 @__wy_fbf0604a(i64 %t5)
  %t7 = xor i64 %t6, %.__capture.1.0
  store i64 %t7, ptr %vs.1, align 8
  %t8 = load i64, ptr %vs.2, align 8
  %t9 = add i64 %t8, 1
  store i64 %t9, ptr %vs.2, align 8
  br label %while.cond.0
```

Cinder folded both direct calls. Here are the two complete backedges. The first four instructions still build the constants on every iteration. [Blood](../dispatch/flow-code.txt) keeps them in registers across iterations and combines the decrement and comparison. Both loops depend on the previous multiply and mask.

```asm
1000ff4e8: d28cc1aa mov x10, #0x660d
1000ff4ec: f2a0032a movk x10, #0x19, lsl #16
1000ff4f0: d29e6beb mov x11, #0xf35f
1000ff4f4: f2a78dcb movk x11, #0x3c6e, lsl #16
1000ff4f8: 9b0a2e8e madd x14, x20, x10, x11
1000ff4fc: d34079d4 ubfx x20, x14, #0, #31
1000ff500: 91000673 add x19, x19, #0x1
1000ff504: eb15027f cmp x19, x21
1000ff508: 54ffff0b b.lt 0x1000ff4e8
```

```asm
1000ff6b0: d28cc1aa mov x10, #0x660d
1000ff6b4: f2a0032a movk x10, #0x19, lsl #16
1000ff6b8: d29e6beb mov x11, #0xf35f
1000ff6bc: f2a78dcb movk x11, #0x3c6e, lsl #16
1000ff6c0: 9b0a2e8e madd x14, x20, x10, x11
1000ff6c4: d34079cd ubfx x13, x14, #0, #31
1000ff6c8: ca1601b4 eor x20, x13, x22
1000ff6cc: 91000673 add x19, x19, #0x1
1000ff6d0: eb15027f cmp x19, x21
1000ff6d4: 54fffeeb b.lt 0x1000ff6b0
```

## Short string append

The [runtime source](../../../core/runtime/strings.w#L2009) is unchanged. These are the size and capacity test and stores after the string tag and length checks. Cinder uses scalar loads. The Clang build pairs the two field loads. Both use direct integer arithmetic, preserve the zero terminator and still have a branch for insufficient room.

### LLVM IR

The original capacity test included tagging, a generic add, comparison and temporary release. The new loads feed an integer add and signed comparison.

```llvm
if.end.8:
  %t10.bp = inttoptr i64 %t0 to ptr
  %t10.gep = getelementptr i8, ptr %t10.bp, i64 16
  %t10 = load i64, ptr %t10.gep, align 8
  %t11 = call i64 @__w_int_fast(i64 %t10)
  %t14 = or i64 0, u0xfffa000000000008
  %t15 = call i64 @__w_add_fast(i64 %t11, i64 %t14)
  %t17.bp = inttoptr i64 %t0 to ptr
  %t17.gep = getelementptr i8, ptr %t17.bp, i64 24
  %t17 = load i64, ptr %t17.gep, align 8
  %t18 = call i64 @__w_int_fast(i64 %t17)
  %t19 = call i64 @__w_lt_fast(i64 %t15, i64 %t18), !range !{i64 1, i64 3}
  call void @__w_int_temp_release(i64 1, i64 %t15, i64 %t11, i64 0, i64 0)
  %t20 = icmp ugt i64 %t19, 1
  br i1 %t20, label %if.then.9, label %if.end.11
```

```llvm
if.end.8:
  %t10.bp = inttoptr i64 %t0 to ptr
  %t10.gep = getelementptr i8, ptr %t10.bp, i64 16
  %t10 = load i64, ptr %t10.gep, align 8
  %t12 = add i64 %t10, 8
  %t14.bp = inttoptr i64 %t0 to ptr
  %t14.gep = getelementptr i8, ptr %t14.bp, i64 24
  %t14 = load i64, ptr %t14.gep, align 8
  %t15 = icmp slt i64 %t12, %t14
  br i1 %t15, label %if.then.9, label %if.end.11
```

### Cinder

```asm
100125e38: 91004298 add x24, x20, #0x10
100125e3c: f9400317 ldr x23, [x24]
100125e40: 910022ed add x13, x23, #0x8
100125e44: f9400e8f ldr x15, [x20, #0x18]
100125e48: eb0f01bf cmp x13, x15
100125e4c: 54fffe8a b.ge 0x100125e1c
100125e50: 9100228d add x13, x20, #0x8
100125e54: f94001ae ldr x14, [x13]
100125e58: 8b1701cf add x15, x14, x23
100125e5c: d344fe6e lsr x14, x19, #4
100125e60: f90001ee str x14, [x15]
100125e64: 8b1602e8 add x8, x23, x22
100125e68: f9000308 str x8, [x24]
100125e6c: f94001ae ldr x14, [x13]
100125e70: 382869df strb wzr, [x14, x8]
```

### Clang

```asm
100119f80: 927cec08 and x8, x0, #0xfffffffffffffff0
100119f84: a9412d0a ldp x10, x11, [x8, #0x10]
100119f88: 9100214c add x12, x10, #0x8
100119f8c: eb0b019f cmp x12, x11
100119f90: 5400020a b.ge 0x100119fd0
100119f94: f940050b ldr x11, [x8, #0x8]
100119f98: d344fc2c lsr x12, x1, #4
100119f9c: f82a696c str x12, [x11, x10]
100119fa0: 8b090149 add x9, x10, x9
100119fa4: f9000909 str x9, [x8, #0x10]
100119fa8: f940050a ldr x10, [x8, #0x8]
100119fac: 3829695f strb wzr, [x10, x9]
```

## Sieve

Cinder first compares 2 with the limit. The taken exit at `1001024a4` skips both header reads. The join sign-extends the start and adds it to the data pointer once. The repeated original test keeps the loop's exit values valid even if the loop runs zero times. The setup still uses stack slots.

```asm
100100be8: d2800049 mov x9, #0x2
100100bec: eb17013f cmp x9, x23
100100bf0: 5400c5aa b.ge 0x1001024a4
100100bf4: f9402bea ldr x10, [sp, #0x50]
100100bf8: f9400149 ldr x9, [x10]
100100bfc: f901c7e9 str x9, [sp, #0x388]
100100c00: f94033ea ldr x10, [sp, #0x60]
100100c04: b9400149 ldr w9, [x10]
100100c08: f901cbe9 str x9, [sp, #0x390]
100100c0c: f941c7e9 ldr x9, [sp, #0x388]
100100c10: b94393ea ldr w10, [sp, #0x390]
100100c14: f9002fe9 str x9, [sp, #0x58]
100100c18: f90037ea str x10, [sp, #0x68]
100100c1c: 14000591 b 0x100102260
```

```asm
1001024a4: d2800009 mov x9, #0x0
1001024a8: d280000a mov x10, #0x0
1001024ac: f9002fe9 str x9, [sp, #0x58]
1001024b0: f90037ea str x10, [sp, #0x68]
1001024b4: 17ffff6b b 0x100102260
```

```asm
100102260: f94037e9 ldr x9, [sp, #0x68]
100102264: 93407d2d sxtw x13, w9
100102268: f9402fe9 ldr x9, [sp, #0x58]
10010226c: 8b0d0134 add x20, x9, x13
100102270: d280005b mov x27, #0x2
100102274: d2800016 mov x22, #0x0
100102278: eb17037f cmp x27, x23
10010227c: 54fe7ccb b.lt 0x1000ff214
100102280: 17fffaef b 0x100100e3c
```

Both levels use the same base in `x20`. The inner marking loop at `1000ff244` has five instructions, down from [eight](../dispatch/sieve-code.txt). It still materializes 1 on every mark. The outer nonzero case branches to a separate copy and jump.

```asm
1000ff214: 387b6a8d ldrb w13, [x20, x27]
1000ff218: b501878d cbnz x13, 0x100102308
1000ff21c: 910006d3 add x19, x22, #0x1
1000ff220: 9b1b7f6d mul x13, x27, x27
1000ff224: aa0d03f6 mov x22, x13
1000ff228: eb1702df cmp x22, x23
1000ff22c: 540000cb b.lt 0x1000ff244
1000ff230: 9100077b add x27, x27, #0x1
1000ff234: aa1303f6 mov x22, x19
1000ff238: eb17037f cmp x27, x23
1000ff23c: 54fffecb b.lt 0x1000ff214
1000ff240: 140006ff b 0x100100e3c
1000ff244: d280002b mov x11, #0x1
1000ff248: 38366a8b strb w11, [x20, x22]
1000ff24c: 8b1b02d6 add x22, x22, x27
1000ff250: eb1702df cmp x22, x23
1000ff254: 54ffff8b b.lt 0x1000ff244
```

```asm
100102308: aa1603f3 mov x19, x22
10010230c: 17fff3c9 b 0x1000ff230
```

## Result size in Clang

A first build with field promotion left the size store in `w_bigint_seal_raw` and a reload in the normalization helper. The two snippets show the tail call followed by the callee's entry. The [separate ten-round test](normalization.csv) isolates the change in the inlining directive.

```asm
100125b20: 927fb800 and x0, x0, #0xfffffffffffe
100125b24: b9000401 str w1, [x0, #0x4]
100125b28: 17fe814b b 0x1000c6054
```

```asm
1000c6054: a9be4ff4 stp x20, x19, [sp, #-0x20]!
1000c6058: a9017bfd stp x29, x30, [sp, #0x10]
1000c605c: aa0003e1 mov x1, x0
1000c6060: b9400413 ldr w19, [x0, #0x4]
1000c6064: 34000113 cbz w19, 0x1000c6084
1000c6068: 7100027f cmp w19, #0x0
```

With [normalization inlined](../../../core/runtime/bigint_rt.w#L548) the size test uses the incoming register and sign-extends it, as it did in the original baseline. The wrapper still branches to the combined routine.

```asm
1001298ec: 17fe75d3 b 0x1000c7038
```

```asm
1000c7038: a9be4ff4 stp x20, x19, [sp, #-0x20]!
1000c703c: a9017bfd stp x29, x30, [sp, #0x10]
1000c7040: 927fb809 and x9, x0, #0xfffffffffffe
1000c7044: b9000521 str w1, [x9, #0x4]
1000c7048: d3607c28 lsl x8, x1, #32
1000c704c: b4000128 cbz x8, 0x1000c7070
1000c7050: 93407c33 sxtw x19, w1
1000c7054: f100027f cmp x19, #0x0
1000c7058: da93566a cneg x10, x19, mi
```
