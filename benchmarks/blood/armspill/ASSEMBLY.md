# Linked ARM64 code

[Report](README.md) · [Current symbols](symbols.csv) · [Prior symbols](../armfront/symbols.csv) · [Cinder gaps](GAPS.md)

## Stack traffic

The columns count instructions, including paired loads and stores once per instruction. Stack accesses use `sp` or `x29` as base. These counts include prologues and cold paths. They cannot tell how often a spill executes.

| Function | Build | Instructions | Stack accesses | Moves | Calls |
|---|---|---:|---:|---:|---:|
| `big_ops` | Prior Cinder | 8,770 | 2,296 | 1,205 | 499 |
| | Current Cinder | 7,988 | 1,307 | 1,412 | 499 |
| | Current Clang | 3,283 | 192 | 651 | 392 |
| `other` | Prior Cinder | 3,639 | 569 | 688 | 140 |
| | Current Cinder | 3,201 | 47 | 779 | 140 |
| | Current Clang | 1,743 | 16 | 404 | 109 |

After saving the frame pointer and link register, `big_ops` subtracts `0x170` from the stack pointer, down from `0xcd0`. In `other` the same instruction went from `0x4b0` to `0x180`. The [allocator](../../../bits/tungsten-cinder/lib/ll_parser.w) used to assign private slots to many values outside loops in large functions. Disjoint arms can now contribute to the weight of the same physical register candidate. The extra moves and the remaining 1,307 stack instructions in `big_ops` point to the next step. Inspect copies between assigned registers at call and join boundaries, including which side of the call really needs a saved register. Clang also emits substantially fewer calls and conditional branches.

## Division of values with equal limb counts

Both binaries enter `___w_bigint_div_src` and tail-branch to `_w:BigInt#/__ovl_BigInt`. Cinder can jump out again at +0x2c before opening a frame. This branch is word `17fc6f45`. Clang branches to the same [assembly kernel](../../../core/numeric/big_int/limb_kernels.w) from +0x80 and +0xdc. The symbol is `___wy_0731614c` at 0x100003f80 in Cinder and 0x100004540 in Clang. The two leaves have 33 instructions and three conditional branches each, down from 40 and seven. The slow tail needs a different PC-relative displacement.

```asm
9ac908ea  udiv x10, x7, x9
9b099d47  msub x7, x10, x9, x7
9bc87d4b  umulh x11, x10, x8
eb0b00ed  subs x13, x7, x11
54000142  b.hs +0x58
ab0905ac  adds x12, x13, x9, lsl #1
8b0909ae  add x14, x13, x9, lsl #2
d100114f  sub x15, x10, #4
d100094a  sub x10, x10, #2
9a8e218d  csel x13, x12, x14, hs
9a8f214a  csel x10, x10, x15, hs
eb0901ab  subs x11, x13, x9
9a8a354a  cinc x10, x10, hs
9a8d216d  csel x13, x11, x13, hs
```

For a divisor leading word `d >= 2^31`, a top-word quotient estimate is smaller than 2^33. The discarded fraction can require up to four corrections. A borrow implies the estimate is at least two, so doubling `d` fits in one word. A carry on the first addition chooses a correction of two or four. One comparison then backs off by one if needed. The result is accepted only for a corrected high residual between 2 and `d - 4` inclusive. Otherwise the exact path resolves the boundary using the original arguments. The [regression spec](../../../spec/numeric/bigint_div_prefix_spec.w) checks signs, exact multiples and the proof boundaries.

The four fixed 1,024-bit dividends need 3, 3, 2 and 3 corrections. The 4,096-bit case needs 2 throughout and the 16,384-bit case alternates between 1 and 2. The first prototype looped one step at a time and lost on 1,024 bits. [Different operands](prefixes.csv) check the final choice independently. The identical central instructions mean that further backend differences require looking at the caller, dispatch, layout and measurement variance.

## Worker-local addresses across an indirect yield

I compiled [the worker probe](../../../spec/compiler/worker_cache_spec.w) with the saved prior compiler and the current compiler against the same runtime sources. In both old IR modules each of the three dynamic calls had its own `llvm.threadlocal.address`. The actual machine code resolved the base once.

| Prior `Steal.run` | TLV resolver call | Saved base | Address computations before, at and after the yielding call |
|---|---|---|---|
| Cinder | +0x40 | `x28` at +0x44 | +0x78, +0x118, +0x1bc |
| Clang | +0x30 | `x20` at +0x34 | +0x5c, +0x80, +0xa4 |

Both registers survive a context switch. After a steal they can still identify the originating worker. This establishes the unsafe lifetime even if the lookup happens to return the expected method.

In the new binaries the three calls to `___w_current_.ic` appear at +0x60, +0x108 and +0x1b4 on Cinder, and +0x54, +0x70 and +0x98 on Clang. The helper resolves the worker's thread-local base and performs a volatile byte load. It costs 16 instructions on Cinder and eight on Clang, including a call to the resolver. The compiler takes this conservative approach throughout modules that spawn tasks or start the scheduler. Ordinary modules retain the hoistable intrinsic. The [IR check](../../../scripts/test-worker-cache.rb) exercises both compilation modes and a reusable buffer.
