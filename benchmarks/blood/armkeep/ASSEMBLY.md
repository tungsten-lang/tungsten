# What changed in the linked ARM64 code

[Results](README.md) · [Reproduction](REPRODUCE.md) · [All kernels](regions.csv) · [Static checks](check.rb)

## Division with equal limb counts

The dividend and divisor have different bit widths but occupy the same number of 64-bit limbs. In the [previous build](../armpath/README.md), the wrapper at `_w:BigInt#/__ovl_BigInt` began with a frame and saved x19 through x22. It tested the lengths separately, copied both arguments back and called the same quotient routine at offset 0x5c. A successful call still had to return through the epilogue.

The guarded tail planner had rejected the scratch location x8 for a value needed only on the slow edge. On this scalar signature there is no indirect result. Incoming arguments occupy at most x0 through x7 and the guard uses x9 through x15. Accepting x8 lets the wrapper defer the whole frame until the guard fails. This is the final fast path, with offsets from 0x1000e6260.

```asm
0000  and   x9, x0, #0xfffffffffff0
0004  ldrsw x10, [x9, #4]
0008  and   x11, x1, #0xfffffffffff0
000c  ldrsw x12, [x11, #4]
0010  cmp   x10, x12
0014  ccmp  x10, #2, #8, eq
0018  b.lt  +0x30
001c  eor   x13, x0, x1
0020  and   x14, x13, #1
0024  mov   x2, x10
0028  mov   x3, x14
002c  b     ___wy_0731614c
0030  stp   x29, x30, [sp, #-16]!
```

The quotient routine at 0x100004100 has the same 33 instructions after normalizing named branch targets. In the [48-round experiment](cross-div.csv) the tail change alone reduced the 16,384 by 16,352 case by 20.03%. The 1,024 by 512 control takes a different path. The wrapper grew from 193 to 197 instructions excluding padding because some work moved to the slow path.

## Stack traffic across calls

[loops.csv](loops.csv) counts instructions on cycles in each timed arm of the arithmetic driver, including blocks laid out after the end timer. It excludes work in callees. A count of six means six distinct instructions on those paths. A single iteration may visit only some of them.

| Driver arm | armpath | Tail guard | Saved words | Address sinking | Final |
|---|---:|---:|---:|---:|---:|
| Add, subtract, multiply, divide, remainder, XOR, each | 6 | 6 | 0 | 0 | 0 |
| Square, shift, fifth power, format, each | 4 | 4 | 0 | 0 | 0 |
| Parse | 4 | 4 | 1 | 0 | 0 |
| Read control | 4 | 4 | 2 | 2 | 2 |

The extra register bank is enabled for Mach-O at O3 on M3 Max with loops, calls and a full saved integer bank. Floating-point values get first choice of d8 through d15. The ABI preserves the low 64 bits, so a tagged pointer or integer can cross calls in those bits unchanged. The allocator requires a weighted score of at least 64 and skips inline assembly and whole-vector allocation. Integer moves use FMOV, including the narrow W/S form for 32-bit reads. Region entry, exit and machine instruction selection all honor the same mapping.

In the division arm, one stack load at +0x2420 became `fmov x9, d12` at +0x2318. The header check now reads `ldrb w14, [x22, #1]` without reloading a derived address. The fast read can compute an address at its only use when a fallback call rejoins through a two-input PHI. Ordinary streams still keep their hoisted base. The resulting arithmetic arms each have 239 instructions on cycles, down from 242, with 13 call sites in both versions. The read control still stores and retrieves the indexed four-entry operand table.

```asm
0678  str x13, [sp, x17, lsl #3]
068c  ldr x3,  [sp, x3, lsl #3]
```

The [whole-function scan](copies.csv) counts single-register SP loads and stores, including setup and cold paths. In `_w:big_ops` it fell from 1,051 loads and 249 stores to 17 of each. FMOV instructions rose from 24 to 1,158 in the same function. Across all 1,872 mapped functions the single-register count fell from 37,590 to 26,800. Callee saves, frame setup and real stack objects still exist.

## Register transfers on the rendering path

Moving the running sum between banks on each trip slowed the integer renderer. In the [branch experiment](adjacent.csv), eliminating more branches left this cost in place. The [accumulator experiment](accumulator.csv) showed that keeping the sum in its saved register recovered it. In these two experiments `current` means the intermediate build before that change. The column `dsum` contains the selected implementation.

```asm
// Intermediate build
fmov x9, d13
add  x9, x9, x13
fmov d13, x9

// Final build
fmov   d0, x13
add.2d v13, v13, v0
```

The two 64-bit lanes add independently with integer wraparound. Only the low lane is live. The new term can transfer while the previous sum is pending. The selector requires the destination to reuse an input's saved slot and respects any temporary assignment to an integer register in a loop region.

The decimal parser and its direct entry point have the same 506 and 29 instructions respectively after normalizing destinations. The parser moved from 0x1001c8000 to 0x1001c4eb0. The caller also changed, so the [intermediate comparison](parse.csv) cannot isolate placement alone.

## Cold increment

The counted increment already collapses to a checked batched addition. The cold benchmark includes construction of the 4,096-bit-shifted seed and selection of the operation inside `_w:other`. This made the repeated slow-path representation checks visible.

The optimizer recognizes an unsigned interval combined with a tag test on the same input. To skip a repeated predicate it proves that all words satisfying the intervening equality are outside the interval and disagree with the tag on a known bit. It rejects wrapping intervals, escaping intermediates and unexpected predecessors. The calls on the slow path keep their original order. Six duplicate checks disappear, reducing the combined checks from eleven to five. Both releases fit this caller within one 16 KiB page. The non-padding instruction count falls from 3,240 to 3,168.

## One ASCII byte

In the [placement experiment](layout.csv), grouping the helpers, moving only the fill routine and grouping the clock with the fillers all measured slightly slower on the short run. The chosen implementation leaves the link order alone. On the M3 Max Clang target, a one-byte ASCII literal can inline the buffer checks. The inlined path keeps the existing prefix and ASCII state, requires room for a terminator and leaves growth or unexpected values to `w_strbuf_try_fill`. Cinder keeps its own bounded paired stores.

The linked Clang caller checks the positive count and tag first. For the benchmark's letter a, it then reaches the following code. The Mach-O indirect symbol at 0x100138d10 is `_memset`.

```asm
01b8  ldp   x25, x8, [x24, #16]
01bc  sub   x8, x8, x25
01c0  cmp   x8, #1
01c4  ccmp  x22, x8, #2, ge
01c8  b.hs  +0x2c0
01cc  ldr   x8, [x24, #8]
01d0  add   x23, x8, x25
01d4  mov   x0, x23
01d8  mov   w1, #0x61
01dc  mov   x2, x22
01e0  bl    _memset
01e4  strb  wzr, [x23, x22]
01e8  add   x8, x25, x22
01ec  str   x8, [x24, #16]
```

Both releases ultimately perform a bulk fill. Removing a helper call saves little compared with first writes to hundreds of kilobytes. [Repeated resident writes](resident.csv) provide a second view of that cost. The preliminary [literal trial](special.csv) and [resident trial](special-res.csv) used experimental IR. The primary tables use source-built releases.

## Preserving sparse loop alignment

The sparse loop in the flow caller starts at offset 0x300. Both candidates emit the same eight instructions from the key extraction through the default backedge. The earlier caller started at 0x1000ee210, so the loop missed its 32-byte boundary by 16 bytes. The Mach-O linker preserves 64-byte input boundaries when it strips dead code. The compiler now requests that alignment for an eligible M3 Max function containing the rotated sparse body. The serial writer and the parallel worker record carry this choice. Other functions retain their ordinary eight-byte input requirement.

The final caller starts at 0x1000ee240. Its sparse loop starts at 0x1000ee540. The [linked check](check.rb) finds the six-bit extraction at each tested shift and verifies the absolute address. The [timing trial](sparse.csv) used 96 rounds for each sparse input and 48 for the dense controls. The final release and the trial have matching linked caller instructions.
