# ARM64 code generation

[Results](README.md) · [Measured loops](loops.csv) · [Matched IR](same-loops.csv) · [Whole functions](copies.csv) · [All 146 cases](regions.csv)

## What changed after the merge

The decimal-byte helper acquired a call to the exported `w_zero_division`. The Mach-O runtime importer required every out-of-line target to be local. That one public target disabled the imports for the complete slice, including the BigInt recycler. The merged arithmetic loop therefore makes an out-of-line release call. Its five stack references in [loops.csv](loops.csv) exclude work in the callee.

The importer now accepts a public function defined in that same text section through a hidden alias at the original address. It continues to reject unresolved calls and unexpected data bindings. The linked driver contains 13 runtime aliases. With imports restored, the allocator can see the guarded release paths.

## Guarded releases

A single stack slot can hold several SSA values on disjoint paths. A lifetime across a call can rule out caller-saved registers for the entire slot. The new pass splits a load or zero extension only when it can account for every use in a bounded single-entry region. It checks the temporaries already live on each branch. Only an unused x13, x14 or x15 can be borrowed. A join, a PHI use, an unaccounted read, a call across which the value is live, or an uncertain TLS lookup rules out that promotion. An ordinary direct call can take the value as its last use.

For large functions with loops, a PHI operand now carries the cost of the extra move needed to feed that edge from memory. The combined result keeps the new value in x27 through recycling and the previous buffer in x14. These are offsets in the final `_w:big_ops` function, following the wide-buffer branch.

```asm
0c58  bl    ___w_bigint_plus_src
0c5c  mov   x27, x0
...
502c  ldr   x14, [x25, #0x10]
5030  str   x19, [x25, #0x10]
5034  str   w21, [x25, #0x1c]
5038  cbz   x14, +0x4d08
503c  cmp   x14, x19
5040  b.eq  +0x4d08
5044  mov   x1, x14
5048  mov   x0, x25
504c  bl    ___cinder_rt.__wy_3727cc68
5050  mov   x13, x0
5054  mov   x21, x27
```

The one-word path also keeps the byte count in w15. The six remaining static stack accesses on the add cycle occur at offsets 0x998, 0x9a0, 0x9b4, 0x45f4, 0x4604 and 0x468c, outside the recycler.

### Isolating the allocator

The six binary arithmetic cycles have the same counts in each variant. The table counts the instructions in one such cycle, including its branch alternatives.

| Variant | Instructions | Moves | Stack references | Calls |
|---|---:|---:|---:|---:|
| Both allocator changes disabled | 255 | 32 | 44 | 13 |
| Path splitting only | 245 | 34 | 32 | 13 |
| PHI priority only | 252 | 55 | 18 | 13 |
| Both enabled | 242 | 57 | 6 | 13 |

The final allocation trades 38 stack accesses for 25 extra register moves on these cycles. It also changes allocation on the other paths of the driver. Against the build with both changes off, the final driver has 164 more single-register SP transfers in total. Across the entire executable, those transfers fell from 37,724 to 37,590.

The comparison above uses identical final IR, runtime and optimization flags. The separate [development sequence](loops.csv) includes the earlier import-only and field-address experiments. Restoring inlining increased the size of `_w:big_ops` from 4,384 to 8,204 words, including cold branches. Static single-register SP loads and stores across the entire function grew from 423 to 1,300, so these improvements apply specifically to the hot cycles. [Whole-image counts](same-ir.csv) isolate the effect of the allocator with inlining held constant.

## XOR widths

* At four limbs, the Clang fast path keeps the two paired loads, two vector XORs, paired store and upper-lane test. It moved from 0x10001b83c to 0x10001b8d4. The [22-round layout experiment](layout.csv) relinked the baseline with the wrappers and allocator together, wrappers alone or allocator roots alone, each with the recycler. None consistently helped all three widths. No new Clang order-file rule was selected.
* At exactly 16 limbs, four independent four-limb groups use known offsets. A zero top word still triggers normalization. The old Cinder vector path stopped assigning registers after 16 definitions or a call in the block. These groups have 24 vector definitions with short, disjoint lifetimes. The existing vector allocator can reuse registers and extract the high lane directly. With only the vector-selection predicate reverted on the same IR, the linked XOR function had 60 Q-register stack accesses and reserved 688 bytes below the frame pointer. The final code has zero such accesses and reserves 192 bytes.
* At 64 limbs, the AArch64 helper enters its 32-limb unrolled loop directly. After the final stores, `ext.16b v3, v3, v3, #8` and `fmov x0, d3` return the high word without waiting for a reload. Uneven lengths retain their prefix or overlapping-tail handling.

## Increment and fill

The M3 Max page-fit policy keeps a 1/64 aggregate padding budget and allows up to 12 KiB for a single eligible function. The cold caller used to straddle a 16 KiB boundary at 0x1000e2f80. Its final 0x32c0 bytes fit on the page beginning at 0x1000f4000. The runtime slice can now expose the immediate shift dispatcher. A known whole-word shift supplies the exact length directly. The cold arm materializes 65 words and a 0x310-byte allocation. The zero-trip control measures the common dispatch and seed work. A counted increment still uses the checked single-add path with the general carry and sharing fallback.

On M3 Max, a release build can inline a linked runtime fill for a single ASCII byte when 64 through 65,536 bytes fit. The receiver tag, signed bounds, available capacity and space for the terminator are checked first. Four paired NEON stores cover each 128-byte chunk. The tail may overlap within the newly appended region. Initial growth, multi-byte strings, larger fills and local replacements keep the existing implementation. A first fill of newly allocated memory and the repeated fill of a resident buffer measure different costs.

Run `ruby check.rb RELEASE_DIR CINDER_RESIDENT_EXE` from this directory to check the linked code and the same-IR loop counts.
