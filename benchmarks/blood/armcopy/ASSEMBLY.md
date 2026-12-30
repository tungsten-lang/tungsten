# Where the copies went

[Results](README.md) · [Raw instruction counts](copies.csv) · [Remaining Clang gaps](GAPS.md)

## Arguments, returns and live values

The [allocator](../../../bits/tungsten-cinder/lib/ll_a64.w) used to give up on
caller-saved homes for loops and functions with more than two incoming arguments.
The new pass records reads on the correct PHI edges and solves live-in sets
backwards. It reserves incoming argument registers and identifies which slots
overlap an ordinary call. Even a single value that survives the call disqualifies
its entire reused slot from volatile allocation. Other slots can live in
argument registers across blocks. Darwin's thread-local resolver preserves
x2 through x7. Integer loops reserve x2 through x6 for their own scratch work.

The allocator stages register arguments from highest to lowest. For example,
a slot read for arguments 1 and 4 cannot occupy x4 because another definition
of x4 could overwrite it before argument 1 reads it. The conservative path
handles unsupported calls and functions outside the analysis budget of
128 blocks, 32 logical slots and eight dataflow iterations.

In the linked arithmetic driver, one call to `_w_pow` used to go through
a callee-save register even though the value died at the call.

```asm
ldr  x15, [x13, x15, lsl #3]
mov  x19, x15
mov  x1, #5
movk x1, #0xfffa, lsl #48
mov  x0, x19
bl   _w_pow
```

The [machine IR](../../../bits/tungsten-cinder/lib/ll_a64_machine.w)
now accounts for the remaining uses of a result in the next call.

```asm
ldr  x15, [x13, x15, lsl #3]
mov  x0, x15
mov  x1, #5
movk x1, #0xfffa, lsl #48
bl   _w_pow
```

A one-use PHI feeding the next call's first argument can keep a direct return
in x0 across the incoming jump. Other edges materialize x0 on their own.
Repeated PHI uses, later arguments and unsafe predecessor shapes keep their
ordinary staging. At a spill, an immediate reload of exactly the same value
and register can be omitted. A label, intervening instruction or required
narrow extension invalidates that shortcut.

The [self-link regression](../../../scripts/test-cinder.sh) caught a
case where loop-local branch handling bypassed this rule. The inputs of
a call to the alignment helper shared a stack slot at a join. A branch
skipped the copy into x0 and the linker wrote 32 for a 56-byte Mach-O
library command. The shared edge test now considers the ABI destination
even when the logical slots are identical. The regression compiles Cinder
with Cinder and uses that program to link and execute a child.

## Linked AArch64 words

[The counter](copies.py) deduplicates symbol aliases and resets adjacency at
function boundaries. These are static counts in the entire arithmetic image.
The stack columns count 64-bit unsigned-offset transfers with SP as base.
They include genuine local accesses and exclude paired transfers. Some
adjacent transfers still need an entry point between them.

| Pattern | armspill | Current |
|---|---:|---:|
| MOV between X registers | 65,043 | 64,808 |
| LDR X from SP | 29,248 | 27,747 |
| STR X to SP | 15,726 | 15,560 |
| STR then LDR of identical register and stack slot | 1,386 | 134 |
| Adjacent inverse MOV | 142 | 97 |
| Functions up to 16 KiB spanning a page boundary | 100 | 47 |
| Executable bytes | 2,433,792 | 2,450,304 |

The big-operations driver alone lost all 117 of its adjacent reloads. Excluding
padding it fell from 7,988 instructions to 7,857. The limb shift helper saves
six nonvolatile GPRs in 48 bytes, down from ten in 80 bytes. The new saves
are scalar where the old ones were paired, so this reduction in register
pressure does not guarantee fewer instructions.

## Addition and byte fill

The 24-limb specialization previously exposed a long assembly sequence and
a separate finishing call in the shared add dispatcher. That raised the frame
cost even for 16 limbs. The [24-limb kernel](../../../core/numeric/big_int/limb_kernels.w)
now writes the final carry and signed length and returns the tagged result
directly, like the 16-limb kernel. In `_w:BigInt#+__ovl_BigInt`, non-padding
instructions went from 167 to 82 and the local stack reservation from 144 to
16 bytes.

In the [buffer helper](../../../core/runtime/strings.w), the growth and
general string paths now live out of line. A resident repeat of 32 through
64 identical bytes uses a 32-byte fill at each end. The overlap writes the
same byte, stays inside the destination and works at unaligned offsets. The
terminator and ASCII flag still follow the fill. Clang's linked helper in
the resident test fell from 361 to 63 instructions. Cinder's fell from 263
to 107. Calling the general memset implementation twice slowed the Cinder
trial, so its SIMD lowering now broadcasts the low byte with DUP and emits
a paired store of two Q registers for 32 bytes. The general path remains for
volatile operations and targets without SIMD.

## Increment with a runtime step

The ownership pass already turns a counted loop into one or more bounded
updates. A variable step used to go through the runtime even when the
accumulator was fresh. The [instruction selector](../../../bits/tungsten-cinder/lib/ll_a64_add.w)
now handles a variable positive inline integer when the compiler supplied
the inline-zero seed that excludes a borrowed accumulator. It checks the
pointer tag, sign alias, shared state and positive length. The low-word
store follows the carry test. Any miss still has x0, x1 and x2 available
for the runtime call.

```asm
asr  x9, x1, #47
cmn  x9, #12
b.ne slow
ubfx x11, x1, #0, #47
cbz  x11, slow
// Check the live flag, sharing and signed length before the low-word add.
ldr  x9, [x10, #16]
adds x9, x9, x11
b.hs slow
str  x9, [x10, #16]
```

In [256 matched rounds](increment-guard.csv) with the same module and
page policy, changing the call lowering reduced the median from 958 to
791 ns for the whole cold increment. Zero trips went from 791 to 750 ns.
The executable layout also changes with inlining. The zero-trip case
never executes the update and shows why these timings include more
than the direct cost of the call.

## Cold increment and placement

[This diagnostic sweep](placement.csv) relinked one intermediate module,
varying the small-function padding limit alone. At a zero limit the 500,000
step case took 1,708 ns and at 1,024 bytes it took 1,062 ns. The latter put
the shift and loop helpers on the same 16 KiB page as startup code.

A [second experiment](page.csv) read one byte from one of those functions
before timing in private copies. For each layout all three variants kept
the same helper addresses. These are medians in ns over 32 rounds.

| Layout | Steps | Touch preflight | Touch shift | Touch loop |
|---|---:|---:|---:|---:|
| Separate | 0 | 1,583 | 874 | 958 |
| Separate | 500,000 | 1,833 | 1,083 | 1,166 |
| Shared | 0 | 895.5 | 895.5 | 916 |
| Shared | 500,000 | 1,041 | 1,041 | 1,041 |

This isolates a large first-access cost. No hardware fault counts were
collected. Both armspill and the final release already share the page, so
this result alone cannot explain their much smaller difference. Production
code does no warmup. The [Mach-O linker](../../../bits/tungsten-cinder/lib/macho64_exec.w)
allows at most 1,024 bytes of padding for a crossing function of 64 through
4,096 bytes, within the existing target limit and total 1/64 text budget.
This is enabled by the M3 Max profile. The resulting image grew by 0.68%.

With [the final LLVM module](layout.csv) and large-function placement
held fixed, enabling the small-function rule reduced the median for the
batch from 1,500 to 791 ns across 256 pairs. Zero trips fell from 1,458 to
749 ns. Both controls change the placement of other functions too. These
figures and the separate dynamic-step comparison use different baselines
and cannot be added together.

## Clang placement checks

[These paired symbols](clang-paths.csv) compare the two Clang arithmetic
executables. Branch targets were normalized to names and local offsets.
The 3,283-instruction driver, 122-instruction multiply dispatcher, 10-instruction
two- and four-limb wrappers and both 21-instruction allocation helpers
have matching decoded assembly. The multiply dispatcher moved from
`0x100018b0c` to `0x100018b44`. Relative branches have different encoded
displacements, so the raw instruction bytes differ.

The four-limb subtraction helper still has the same 71 decoded instructions,
but the dispatcher changed from 180 to 179 instructions. These observations
leave both placement and the code around the helpers to investigate. They
do not establish a cause for the changes in the short arithmetic timings.
