# ARM64 register choices, division and dispatch

[Results](README.md) · [Instruction counts](codegen.csv) · [Compiler build experiment](COMPILER.md)

## An outgoing argument is a useful destination

In [the call boundary spec](../../../spec/compiler/scalar_call_boundary_spec.w), `mix` calls `checked_word`, adds seven, shifts left by two and passes that value as the **second** argument of `combine_words`. Its first input stays live across a call. The function also adds one to the return value. The two excerpts below cover the same part of the linked Cinder function. Names are shortened.

With `-fno-machine-ir`, Cinder assigns homes for the intermediate results and then copies the values into their ABI registers.

```asm
bl      checked_word
mov     x13, x0
add     x14, x13, #7
lsl     x13, x14, #2
mov     x2, x19
mov     x1, x13
ldr     x0, [sp, #8]
bl      combine_words
mov     x14, x0
add     x0, x14, #1
```

With `-fmachine-ir`, the result in x0 feeds the next operation directly, and the intermediate stays in x1. The load restores a separate value that has to survive the call.

```asm
bl      checked_word
add     x1, x0, #7
lsl     x1, x1, #2
ldr     x0, [sp, #8]
mov     x2, x19
bl      combine_words
add     x0, x0, #1
```

The entire wrapper went from 21 instructions to 18, excluding alignment and the terminal trap. There is still room to improve the prologue and register allocation across calls.

[The machine IR](../../../bits/tungsten-cinder/lib/ll_a64_machine.w) selects up to six single-use integer operations inside one basic block. It represents live inputs, constants, stack reloads, data dependencies and last reads, then works backward from the ABI. A direct scalar call reads its outgoing registers and clobbers x0 through x17. The return edge needs x0. Live inputs keep their homes until their last read. If a preferred destination is unavailable, the allocator can use x9 through x11. It resolves simultaneous copies, including a swap with a second reader, before emitting any bytes.

This is a local pass at -O3. It respects instruction order. General loads and stores, control flow, indirect or variadic calls, stack arguments, special send stubs and unsupported forms end the opportunity. The existing emitter owns calls, relocations, frame teardown, unwind behavior and fallback. The [machine tests](../../../bits/tungsten-cinder/spec/machine_ir_spec.w) cover exact encodings, execution of a copy cycle on ARM64, scratch exhaustion, nonlocal uses, disabled optimization and guarded rejection.

### What changed in the actual executables

[The counter](codegen.rb) reads the final instructions using the Cinder symbol maps. For each workload both settings compile the very same LLVM IR. Static counts cover mapped text including runtime functions and exclude `nop` and `udf`. Stack counts count instructions with an explicit SP base, including pairs as one. They cannot distinguish spills from other stack accesses.

| Whole program | Disabled instructions | Enabled instructions | Moves removed | Change in SP loads | Change in SP stores | Change in conditional branches |
|---|---:|---:|---:|---:|---:|---:|
| Arithmetic | 526,963 | 526,760 | 205 | 0 | 0 | 0 |
| Flow | 512,756 | 512,559 | 199 | 0 | 0 | 0 |

For the hot object send inside `receiver_loop` the counter follows the linked control flow from argument staging through the call. These are instructions executed along specified paths, excluding the callee. The specialized emitter still handles this call. Both settings give the same paths.

| Path | Instructions | Register moves | Stack stores | Stack loads | Conditional branches |
|---|---:|---:|---:|---:|---:|
| First class hits | 19 | 2 | 0 | 0 | 4 |
| Second class hits | 22 | 2 | 0 | 0 | 5 |
| Both class keys miss | 19 | 4 | 0 | 0 | 3 |

The miss branches to a separate runtime lookup, which costs additional work. These counts describe the caller alone. They explain why the general machine pass can remove copies elsewhere without speeding up this particular site.

## Clang and Cinder make different choices for division

In the [quotient loop](../../../core/runtime/bigint_div_fft_gmp.w), the old helper received two bases, the full length, position, skip count, three divisor values, a first-row flag and a scratch pointer. Clang emitted three static calls to the digit routine in the previous release. The loop set up two arguments in memory on every iteration. This excerpt omits the branch addresses.

```asm
stp     xzr, x24, [sp]
mov     x0, x26
mov     x1, x22
mov     x2, x27
mov     x3, x28
mov     x4, x25
mov     x5, x19
mov     x6, x23
mov     x7, x20
bl      ___wy_f4e8111d
```

The new loop computes `skip = max(0, m - 2 - j)` and passes the active addresses and `row = vlen - skip`. The high word remains at `j + skip + row = j + vlen`. One call site handles the first digit and all subsequent digits, including the first few full-width rows. Normalization, the quotient estimate and its corrections retain their original semantics.

Clang inlined the digit in `___wy_b9bb33ab`. The caller now computes the two active bases and remaining length directly. The scratch words are still in thread-local storage.

```asm
bic     x8, x19, x19, asr #63
add     x9, x8, x21
add     x23, x16, x9, lsl #3
ldr     x9, [sp, #0x68]
add     x26, x9, x8, lsl #3
sub     x28, x3, x8
ldr     x8, [x22, #0x3c00]
ldr     x20, [x22, #0x3c08]
sub     x25, x28, #2
ldr     x24, [x23, x25, lsl #3]
```

Cinder retained one static call and supplied all eight arguments in registers. Three inputs still come from the caller's frame. The callee spills x7 and saves ten callee-saved registers. This is a useful example for extending register allocation across a loop and a call.

```asm
mov     x7, x24
mov     x6, x21
ldr     x5, [sp, #0x58]
ldr     x4, [sp, #0x78]
ldr     x3, [sp, #0x70]
mov     x2, x23
mov     x1, x22
mov     x0, x27
bl      ___wy_31092cfa
```

Forcing inlining in an intermediate build helped Clang and hurt Cinder. The common source leaves this choice to each backend. See the [launch scan](launch.csv) for the separate test of stack placement. Changing launch arguments changes the initial stack layout. It does not move the on-disk entry points.

## A cache layout sensitivity on Clang

The first rebuild moved `w_method_call_pic_1_any` from `0x10011bcb8` to `0x10011bcd4`. The receiver loop stayed at `0x100084238`, the two callees stayed put, and the lookup used the same operations. Alternating classes slowed from 2.52 to 2.94 ns per call. This suggests layout sensitivity. Several parts of the executable changed, so these addresses alone cannot establish a specific processor effect.

The old probe tested the first key against zero and against the desired key, then joined the second probe and compared the selected key again. The new [one-argument helper](../../../core/runtime/objects.w) jumps from the first equality directly to the arity and pointer loads. It probes a second slot only on a nonempty miss at a paired site. It still reads the key again after loading the payload, preserving the atomic validation.

```asm
ldapr   x8, [x3]
cmp     x8, x9
b.eq    payload
cbz     x8, slow
add     x8, x3, #24
ldapur  x10, [x3, #24]
mov     x3, x8
cmp     x10, x9
b.ne    slow
payload:
ldapur  w8, [x3, #8]
ldapur  x4, [x3, #16]
```

For a separate Cinder placement check, four arithmetic entry points each moved by 0 to 56 bytes in steps of eight. The linker experiment traded leading and trailing padding within a fixed budget. [Entry offsets](offsets.csv) record the addresses and the number of unrelated symbols that moved. The largest spread across the eight medians in [24 randomized rounds](positions.csv) was under 1%. The shifts were simultaneous, so this experiment tests sensitivity to those layouts as a group. No measured offset is baked into the compiler.

## Why the small multiplication results changed

The first version of machine IR increased time by 3.92% on the 128-bit product, 3.07% on the 256-bit product and 2.56% on the 1,024-by-63-bit product in [30 on/off rounds](unfused.csv). Comparing linked instructions showed the fixed-width workers and their dispatcher had the same operations. Two formatting calls elsewhere in the large arithmetic caller had changed. The normal peephole used to fold two shifts into an extraction, while the new pass successfully forwarded the result to x0 but missed the fold.

| Disabled | Initial machine pass | Final machine pass |
|---|---|---|
| `sbfx x14, x19, #0, #48` | `lsl x0, x19, #16` | `sbfx x0, x19, #0, #48` |
| `mov x0, x14` | `asr x0, x0, #16` | |
| `bl w_int_to_s_fast` | `bl w_int_to_s_fast` | `bl w_int_to_s_fast` |

Those instructions are outside the timed multiply. The experiment therefore moved the entry points independently. Each link reserved the same total space and traded eight bytes of trailing for leading space at a time. Inside each sweep the target instructions matched after normalizing internal addresses, branch relocations and filler. No other mapped entry moved. The spread is the maximum median divided by the minimum median, minus one.

| Move only | 128-bit product | 256-bit product | 1,024 by 63 bits | 256-bit square |
|---|---:|---:|---:|---:|
| [Multiply dispatcher](dispatch-positions.csv) | 0.21% | 0.17% | 0.11% | 0.23% |
| [Arithmetic caller](caller-positions.csv) | 8.02% | 6.11% | 5.06% | 0.10% |

The two sweeps used the initial machine pass. The [dispatcher](dispatch-offsets.csv) and [caller](caller-offsets.csv) offsets give the corresponding linked addresses. The ordering of the fast and slow positions repeats on a held-out 256-by-63-bit product. This identifies caller placement as a real source of variation for this particular loop. The measurements do not identify which processor resource caused the difference. The corrected pass folds equal, adjacent, single-use shifts and assigns the destination once. It does not recognize the benchmark, insert padding or mandate a particular offset.
