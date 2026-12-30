# Decimal and arithmetic code generation

[Results](README.md) · [Measurements](MEASUREMENTS.md)

The listings below come from the final `match.w`, receiver and alternating
append executables. Each instruction has its address and ARM64 machine
word. Addresses can move between links. The LLVM snippet comes from the
Tungsten compiler's output before Clang or Cinder optimizations.

## Decimal conversion

[Blood's decimal reader](https://github.com/anomalyco/blood/blob/0d07ddcf89721ce27cff19f8a346029fc0f28937/std/bigint.blood#L389-L436)
checks and decodes two eight-byte words per full iteration, then scales
the magnitude by 10¹⁶. It must reject malformed input. Tungsten's
`String#to_i` instead accepts a decimal prefix. That makes finding
the first invalid byte part of the contract.

The [direct conversion](../../../core/runtime/strings.w#L2711) checks
the representation, length and leading byte. An ordinary digit-led heap
string goes directly to the decimal scanner. Short strings, ropes, signs,
whitespace and explicit radix handling retain the existing representation
and prefix logic. The [scanner](../../../core/runtime/strings.w#L2600)
tests four eight-byte words together, then narrows to 16, eight and
individual bytes on failure or at the end. All loads stay in the string.

The benchmark's four inputs have 77, 78, 78 and 78 digits. After a
one- or two-digit head, each has four groups of 19 digits. They fit
exactly in the existing five-group seed, without further multiword
multiply steps. This is why the short-input cost is sensitive to
scanning and digit conversion.

In the [decoder](../../../core/runtime/bigint_rt.w#L4602), each masked
byte holds a digit. Multiplying by 2561 adds ten times the preceding
byte to each byte. A pair is at most 99, so no carry spills into the
next pair. Two masks extract alternating pairs. The high 32 bits of
the weighted sum give the eight-digit number. The low 32 bits sum to
at most 9,999 and cannot carry into the answer.

```asm
10016eb18  f94001cf  ldr x15, [x14]
10016eb1c  9200cde8  and x8, x15, #0xf0f0f0f0f0f0f0f
10016eb20  d281402a  mov x10, #0xa01
10016eb24  9b0a7d0f  mul x15, x8, x10
10016eb28  d348fde8  lsr x8, x15, #8
10016eb2c  92001d07  and x7, x8, #0xff000000ff
10016eb30  d358fde8  lsr x8, x15, #24
10016eb34  92001d0f  and x15, x8, #0xff000000ff
10016eb38  d2800c8a  mov x10, #0x64
10016eb3c  f2c8480a  movk x10, #0x4240, lsl #32
10016eb40  f2e001ea  movk x10, #0xf, lsl #48
10016eb44  9b0a7ce8  mul x8, x7, x10
10016eb48  d280002a  mov x10, #0x1
10016eb4c  f2c4e20a  movk x10, #0x2710, lsl #32
10016eb50  9b0a21ef  madd x15, x15, x10, x8
10016eb54  d360fde8  lsr x8, x15, #32
```

## Arithmetic

A BigInt stores a signed 32-bit length. Bit zero on a view can reverse
that sign. The [shared helper](../../../core/numeric/big_int/limb_kernels.w#L1325)
keeps both possibilities unboxed. The negation takes place after
sign extension to 64 bits.

```llvm
  %view = and i64 %value, 1
  %flipped = icmp ne i64 %view, 0
  %negated = sub i64 0, %size
  %effective = select i1 %flipped, i64 %negated, i64 %size
  ret i64 %effective
```

[Cinder](../../../bits/tungsten-cinder/lib/ll_a64.w#L1918) recognizes
the single-use negation between a comparison and its select. It consumes
the comparison flags directly when the alternatives are exactly a value
and its negation. If another instruction reads the negation, the
instruction must stay. Reversing the arms reverses the condition.
The linked add dispatcher now tests both view bits without a branch.

```asm
1000fb4f8  927cae6d  and x13, x19, #0xfffffffffff0
1000fb4fc  b98005ae  ldrsw x14, [x13, #0x4]
1000fb500  f240027f  tst x19, #0x1
1000fb504  da8e05d5  cneg x21, x14, ne
1000fb508  927cae8d  and x13, x20, #0xfffffffffff0
1000fb50c  b98005af  ldrsw x15, [x13, #0x4]
1000fb510  f240029f  tst x20, #0x1
1000fb514  da8f05f6  cneg x22, x15, ne
```

Clang's original add dispatcher saved three register pairs to preserve
a live result across the separate 24-word kernel call.

```asm
100018234  a9bd57f6  stp x22, x21, [sp, #-0x30]!
100018238  a9014ff4  stp x20, x19, [sp, #0x10]
10001823c  a9027bfd  stp x29, x30, [sp, #0x20]
```

Inlining that [carry chain](../../../core/numeric/big_int/limb_kernels.w#L405)
leaves two saved pairs. This applies to the small widths too.

```asm
100018230  a9be4ff4  stp x20, x19, [sp, #-0x20]!
100018234  a9017bfd  stp x29, x30, [sp, #0x10]
100018238  927cac08  and x8, x0, #0xfffffffffff0
10001823c  b9800508  ldrsw x8, [x8, #0x4]
100018240  f240001f  tst x0, #0x1
100018244  da880502  cneg x2, x8, ne
100018248  927cac28  and x8, x1, #0xfffffffffff0
10001824c  b9800508  ldrsw x8, [x8, #0x4]
100018250  f240003f  tst x1, #0x1
100018254  da880503  cneg x3, x8, ne
```

The four- and eight-word add leaves now use header-relative paired
loads and stores, as the 16-word kernel already did. The end of the
four-word kernel writes the carry even when it is zero, then sets the
length to four or five. The result remains in `x0`. The allocator and
recycler are unchanged.

```asm
1000035dc  ab08008c  adds x12, x4, x8
1000035e0  ba0900ad  adcs x13, x5, x9
1000035e4  ba0a00ce  adcs x14, x6, x10
1000035e8  ba0b00ef  adcs x15, x7, x11
1000035ec  a901346c  stp x12, x13, [x3, #0x10]
1000035f0  a9023c6e  stp x14, x15, [x3, #0x20]
1000035f4  9a9f37e4  cset x4, hs
1000035f8  f9001864  str x4, [x3, #0x30]
1000035fc  91001084  add x4, x4, #0x4
100003600  b9000464  str w4, [x3, #0x4]
100003604  d65f03c0  ret
```

The [four-word subtraction](../../../core/numeric/big_int/limb_kernels.w#L1188)
uses the unsigned high-word comparison directly to select the operands.
On a tie it compares the remaining three words and returns zero before
allocation if they also match. If a borrow clears the high result word,
the usual trim and demotion step still runs.

The [shift kernel](../../../core/runtime/bigint_rt.w#L1748) advances by
`((n - 1) & 7) + 1` on the first vector block. Here `n` is the number
of adjacent-word pairs and is at least eight. The remaining count is
a multiple of eight. The signed result length is stored before the
funnel, so it need not stay live across the vector call.

## Dispatch and one-byte appends

After normalizing PC-relative targets, the 200 instructions in the
Cinder receiver loop and the 288 in the alternating-byte measurement
function match their starting counterparts. On a first-way hit the
receiver loop bypasses the second lookup.

```asm
100102444  c8dffc6b  ldar x11, [x3]
100102448  b260014a  orr x10, x10, #0x100000000
10010244c  eb0a017f  cmp x11, x10
100102450  540002a0  b.eq 0x1001024a4
100102454  9100606e  add x14, x3, #0x18
100102458  c8dffdcb  ldar x11, [x14]
10010245c  eb0a017f  cmp x11, x10
100102460  540001a1  b.ne 0x100102494
```

Alternating bytes exercise individual stores. The loop checks capacity,
publishes the new length and stores a byte and trailing NUL with `strh`.
Repeating the same literal can use a bulk fill, so it is timed separately.

```asm
100102180  8b160063  add x3, x3, x22
100102184  910006d6  add x22, x22, #0x1
100102188  eb1702df  cmp x22, x23
10010218c  54000282  b.hs 0x1001021dc
100102190  f9000856  str x22, [x2, #0x10]
100102194  7900007c  strh w28, [x3]
100102198  1400000b  b 0x1001021c4
```
