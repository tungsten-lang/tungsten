# LLVM IR and linked ARM64

[Measurements](MEASUREMENTS.md) · [Findings](README.md)

Excerpts from the measured release binaries. The first two columns are
the virtual address and the 32-bit instruction word from
`llvm-objdump -d`. Target annotations and immediate comments are omitted.
Addresses vary with linker layout. Use `CINDER_SYMBOL_MAP` to locate each
function and `TUNGSTEN_LL_DIR` to keep the corresponding input IR.

## Dynamic receiver

The [shared loop](../dispatch/flow.w#L29) sends `advance` to either of its
two parameters. The [emitter](../../../compiler/lib/emitter/artifact.w#L134)
reserves two consecutive 24-byte slots at this site. These are the actual
cache address calculation and call.

```llvm
  %t14.ic = getelementptr inbounds [24 x i8], ptr @.ic, i64 1440
  %t14 = call i64 @w_method_call_pic_1_any(i64 %t8, i64 %t12, i64 %t10, ptr %t14.ic)
```

[Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w#L3216) has already
checked the instance tag and non-null pointers at the start of this excerpt.
The instance class in `w10` forms a key with bit 32 set. A primary hit uses
the last indirect call, which returns directly to the continuation.
A class mismatch adds 24 to the original pointer and tries the second
way at a different indirect call site. Both probes verify arity and
reread the key after acquiring the target. A miss leaves `x3` unchanged
and materializes the literal selector in `x1` immediately before calling
`w_method_call_pic_1_any`.

```asm
100104100  7940012a  ldrh  w10, [x9]
100104104  c8dffc6b  ldar  x11, [x3]
100104108  b260014a  orr  x10, x10, #0x100000000
10010410c  eb0a017f  cmp  x11, x10
100104110  540002a0  b.eq  0x100104164
100104114  9100606e  add  x14, x3, #0x18
100104118  c8dffdcb  ldar  x11, [x14]
10010411c  eb0a017f  cmp  x11, x10
100104120  540001a1  b.ne  0x100104154
100104124  910021cc  add  x12, x14, #0x8
100104128  910041cd  add  x13, x14, #0x10
10010412c  88dffd8c  ldar  w12, [x12]
100104130  c8dffdb0  ldar  x16, [x13]
100104134  c8dffdcb  ldar  x11, [x14]
100104138  b40000f0  cbz  x16, 0x100104154
10010413c  eb0a017f  cmp  x11, x10
100104140  fa410980  ccmp  x12, #0x1, #0x0, eq
100104144  54000081  b.ne  0x100104154
100104148  aa0203e1  mov  x1, x2
10010414c  d63f0200  blr  x16
100104150  14000010  b  0x100104190
100104154  d2854581  mov  x1, #0x2a2c
100104158  f2ffff21  movk  x1, #0xfff9, lsl #48
10010415c  940021a1  bl  0x10010c7e0
100104160  1400000c  b  0x100104190
100104164  9100206c  add  x12, x3, #0x8
100104168  9100406d  add  x13, x3, #0x10
10010416c  88dffd8c  ldar  w12, [x12]
100104170  c8dffdb0  ldar  x16, [x13]
100104174  c8dffc6b  ldar  x11, [x3]
100104178  b4fffef0  cbz  x16, 0x100104154
10010417c  eb0a017f  cmp  x11, x10
100104180  fa410980  ccmp  x12, #0x1, #0x0, eq
100104184  54fffe81  b.ne  0x100104154
100104188  aa0203e1  mov  x1, x2
10010418c  d63f0200  blr  x16
100104190  aa0003f6  mov  x22, x0
```

The [runtime](../../../core/runtime/objects.w#L2019) keeps the existing
single-slot entry points. Its paired entry points use the same word offsets.
The alternate way takes over on a different nonzero primary key. More
receiver classes still have access to the overflow cache and full lookup.

## Loop constants

The [callback](../dispatch/flow.w#L11) uses the same two constants as the
Blood recurrence. Here is the arithmetic in Blood's emitted
`0022-shard_0.ll`.

```llvm
  %r_2 = mul i64 %r_1, 1664525
  %r_4 = add i64 %r_2, 1013904223
  %r_6 = and i64 %r_4, 2147483647
```

In the previous Cinder binary the backedge went to the first `mov`.
Every transition built both constants again.

```asm
1000ff4e8  d28cc1aa  mov  x10, #0x660d
1000ff4ec  f2a0032a  movk  x10, #0x19, lsl #16
1000ff4f0  d29e6beb  mov  x11, #0xf35f
1000ff4f4  f2a78dcb  movk  x11, #0x3c6e, lsl #16
1000ff4f8  9b0a2e8e  madd  x14, x20, x10, x11
1000ff4fc  d34079d4  ubfx  x20, x14, #0, #31
1000ff500  91000673  add  x19, x19, #0x1
1000ff504  eb15027f  cmp  x19, x21
1000ff508  54ffff0b  b.lt  0x1000ff4e8
```

The [register allocator](../../../bits/tungsten-cinder/lib/ll_a64.w#L413)
now materializes the words once, in spare preserved registers. The
following excerpt precedes the count check.

```asm
10010502c  d28cc1b7  mov  x23, #0x660d
100105030  f2a00337  movk  x23, #0x19, lsl #16
100105034  d29e6bf8  mov  x24, #0xf35f
100105038  f2a78dd8  movk  x24, #0x3c6e, lsl #16
```

The backedge now targets the multiply-add. This removes four of nine
instructions from each iteration. The next multiply still needs the
previous masked result, and the timings show no measurable speedup here.

```asm
100105060  9b17628e  madd  x14, x20, x23, x24
100105064  d34079d4  ubfx  x20, x14, #0, #31
100105068  91000673  add  x19, x19, #0x1
10010506c  eb15027f  cmp  x19, x21
100105070  54ffff8b  b.lt  0x100105060
```

## Five-byte append

The [counted loop](../../../compiler/lib/lowering/control_flow.w#L487)
gets a capacity and range guard in the runtime. Success advances the
index to the bound. Failure runs the original loop, including growth.

```llvm
  %t21 = call i64 @w_strbuf_try_fill(i64 %t5, i64 u0xfff906564636261a, i64 %t19, i64 %t1)
  %t22 = icmp ne i64 %t21, 0
  br i1 %t22, label %append.fast.11, label %append.slow.12
append.fast.11:
  store i64 %t1, ptr %vs.0, align 8
```

The [two-append control](../dispatch/append.rb) still has two calls in
the LLVM input. The literal encodes `abcde` directly in the tagged word.

```llvm
  %t21 = call i64 @w_strbuf_append(i64 %t6, i64 u0xfff906564636261a)
  %t23 = call i64 @w_strbuf_append(i64 %t6, i64 u0xfff906564636261a)
```

The [Cinder fast path](../../../bits/tungsten-cinder/lib/ll_a64.w#L3306)
loads size independently of capacity and stores the new size at the same
width and address before writing the payload. This gives the following
append a matching size load. The four-byte store uses the hoisted
`abcd` word. A final halfword writes `e` and the zero terminator. The
branch at the capacity check reaches the original growth call.

```asm
100103fcc  927cec02  and  x2, x0, #0xfffffffffffffff0
100103fd0  f9400443  ldr  x3, [x2, #0x8]
100103fd4  f9400844  ldr  x4, [x2, #0x10]
100103fd8  f9400c45  ldr  x5, [x2, #0x18]
100103fdc  91001486  add  x6, x4, #0x5
100103fe0  eb0500df  cmp  x6, x5
100103fe4  540000e2  b.hs  0x100104000
100103fe8  f9000846  str  x6, [x2, #0x10]
100103fec  8b040063  add  x3, x3, x4
100103ff0  b900007c  str  w28, [x3]
100103ff4  d2800ca7  mov  x7, #0x65
100103ff8  79000867  strh  w7, [x3, #0x4]
100103ffc  14000006  b  0x100104014
```

## Equal-width subtraction

Both backends received the same [16-limb kernel](../../../core/numeric/big_int/limb_kernels.w#L434).
The fixed kernel now inlines into its sole caller.

```llvm
define internal i64 @__wy_414c0681(i64 %rp, i64 %ap, i64 %bp) nounwind alwaysinline #0 {
```

Simply inlining it caused a new Cinder spill problem. The following
intermediate build had already staged the three arguments in `x0..x2`
but saved eight live registers and moved the arguments again. Eight
reloads followed the borrow chain.

```asm
1000fdbc4  f9005bf3  str  x19, [sp, #0xb0]
1000fdbc8  f9005ff4  str  x20, [sp, #0xb8]
1000fdbcc  f90063f5  str  x21, [sp, #0xc0]
1000fdbd0  f90067f6  str  x22, [sp, #0xc8]
1000fdbd4  f9006bf7  str  x23, [sp, #0xd0]
1000fdbd8  f9006ff8  str  x24, [sp, #0xd8]
1000fdbdc  f90073f9  str  x25, [sp, #0xe0]
1000fdbe0  f90077fa  str  x26, [sp, #0xe8]
1000fdbe4  aa0003f4  mov  x20, x0
1000fdbe8  aa0103f5  mov  x21, x1
1000fdbec  aa0203f6  mov  x22, x2
```

The [shared assembly validator](../../../bits/tungsten-cinder/lib/ll_a64.w#L5012)
accepts a straight-line template whose scratch writes are declared and
whose final result can reuse `x0`. Cinder can now enter directly with the
staged arguments. These are the first loads.

```asm
1000fd894  aa1703e0  mov  x0, x23
1000fd898  aa1803e1  mov  x1, x24
1000fd89c  aa1303e2  mov  x2, x19
1000fd8a0  a9401424  ldp  x4, x5, [x1]
1000fd8a4  a9411c26  ldp  x6, x7, [x1, #0x10]
1000fd8a8  a9402448  ldp  x8, x9, [x2]
1000fd8ac  a9412c4a  ldp  x10, x11, [x2, #0x10]
```

Cinder finishes the chain, checks the top limb and stores the signed size.
Zero still takes the trimming and demotion path.

```asm
1000fd934  fa0b00ef  sbcs  x15, x7, x11
1000fd938  a906340c  stp  x12, x13, [x0, #0x60]
1000fd93c  a9073c0e  stp  x14, x15, [x0, #0x70]
1000fd940  aa0f03e0  mov  x0, x15
1000fd944  aa0003fa  mov  x26, x0
1000fd948  f100035f  cmp  x26, #0x0
1000fd94c  9a9f07f9  cset  x25, ne
1000fd950  b4002a59  cbz  x25, 0x1000fde98
1000fd954  d10042ed  sub  x13, x23, #0x10
1000fd958  f100029f  cmp  x20, #0x0
1000fd95c  d2800209  mov  x9, #0x10
1000fd960  928001ea  mov  x10, #-0x10
1000fd964  9a8a012f  csel  x15, x9, x10, eq
1000fd968  b90005af  str  w15, [x13, #0x4]
```

Clang uses the same carry flags and stores. It uses fewer instructions
to branch on the top limb and form the signed size.

```asm
100017884  fa0b00ef  sbcs  x15, x7, x11
100017888  a906362c  stp  x12, x13, [x17, #0x60]
10001788c  a9073e2e  stp  x14, x15, [x17, #0x70]
100017890  aa0f03f1  mov  x17, x15
100017894  b4000131  cbz  x17, 0x1000178b8
100017898  b100067f  cmn  x19, #0x1
10001789c  52800208  mov  w8, #0x10
1000178a0  5a88c508  cneg  w8, w8, le
1000178a4  b9000608  str  w8, [x16, #0x4]
```

## Repeated remainder

The relevant change is inside the [reciprocal product](../../../core/runtime/bigint_div_fft_gmp.w#L3209).
The first multiply writes both words of row zero. Before row `i`, exactly
`i + 1` words are initialized. The add-multiply consumes those words and
sets the next word directly from its carry. This removes both the initial
clear and the carry-propagation loop over fresh words. The existing product
reservation covers the high product too. Small sequential products avoid
updating the thread-local parallel recursion depth. The
[reuse test](../../../spec/compiler/reciprocal_reuse_spec.w) exercises
scratch reuse and eviction on both sides of the size cutoffs.

## Addition and XOR controls

The same register checks let the four- and eight-limb addition kernels
inline. Cinder can set the carry in `x0` and pass it to the existing
size finisher without a separate call around the carry chain. Here is the
end of the four-limb addition.

```asm
1000fd248  ab08008c  adds  x12, x4, x8
1000fd24c  ba0900ad  adcs  x13, x5, x9
1000fd250  ba0a00ce  adcs  x14, x6, x10
1000fd254  ba0b00ef  adcs  x15, x7, x11
1000fd258  a900340c  stp  x12, x13, [x0]
1000fd25c  a9013c0e  stp  x14, x15, [x0, #0x10]
1000fd260  9a9f37e0  cset  x0, hs
1000fd264  aa0003fb  mov  x27, x0
1000fd268  aa1b03e1  mov  x1, x27
1000fd26c  aa1603e0  mov  x0, x22
1000fd270  94008724  bl  0x10011ef00
```

For the XOR control I compared Clang's linked entry point
`___w_bigint_xor_src`, [equal-width XOR](../../../core/numeric/big_int_bitwise.w#L1144)
and the `w_bigint_bitwise_wide_raw` wrapper with the starting binary.
All 155 disassembled instructions in those three symbols matched after
removing absolute branch destinations while retaining target labels and
relative offsets. This comparison does not cover every callee or show
that the surrounding loop runs at the same speed.
