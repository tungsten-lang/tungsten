# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 109 cases. In 70 of those
the selected function contains identical linked instructions on both backends.
The selection follows the [prior profiling study](../armreuse/regions.csv).
This is a static comparison of the current executables. The function
executing most often may have changed. A shared kernel leaves the calls,
checks, allocation paths, alignment and the timing harness to investigate.
The table includes results below the timer resolution of a single operation
and cases where the compiler removed the loop.

The comparison covers each function in full after removing trailing padding.
Same assembly allows addresses of named branches to differ. All other
operands must match. The round count shows how often Cinder took longer.
The caller column and the function column can refer to the same symbol.

| Workload | Gap | Slower rounds | Caller | Function on path | Function match |
|---|---:|---:|---|---|---|
| idiv | +549.64% | 10/10 | different | `_w_try_iterate_indexed_mod` | different |
| inline | +304.88% | 15/16 | different | `_w_iterate_affine_i64` | different |
| lcg | +175.90% | 9/10 | different | `_w_iterate_affine_i64` | different |
| callback | +91.60% | 20/20 | different | `_w:callback_loop [23d143c4]` | different |
| div-16384-16352 | +36.38% | 9/10 | different | `__bigint_div_equal_raw` | same assembly |
| div-4096-4064 | +35.34% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| div-1024-992 | +33.67% | 9/10 | different | `__bigint_div_equal_raw` | same assembly |
| div-65536-32768 | +25.10% | 8/10 | different | `__asm_bn_mul8` | same words |
| buffer | +22.75% | 6/10 | different | `_w:other` | different |
| shl-256-256 | +17.39% | 10/10 | different | `_w_bigint_shl_limb` | different |
| mul-1024-256 | +15.98% | 9/10 | different | `__asm_bn_mul4` | same words |
| xor-1024-1024 | +14.34% | 8/10 | different | `___w_bigint_xor_src` | different |
| rem-1024-512 | +12.84% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| format-1024-1024 | +12.50% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-32768-32768 | +12.10% | 8/10 | different | `_w:big_ops` | different |
| rem-1024-63 | +11.49% | 10/10 | different | `__bdiv_fold_words` | same words |
| add-256-256 | +11.21% | 9/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| alternating | +10.61% | 20/20 | different | `_w:receiver_loop` | different |
| mul-1664-1664 | +10.34% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-1216-1216 | +10.19% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| pow5-256-256 | +10.13% | 9/10 | different | `__asm_bn_mul4` | same words |
| shl-1024-1024 | +9.19% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| parse-256-256 | +8.93% | 9/10 | different | `__bi_dec_parse_small` | different |
| shl-4096-4096 | +8.74% | 9/10 | different | `__asm_bn_shl_groups` | same words |
| format-256-256 | +8.26% | 10/10 | different | `__bi_dec_write_tail` | different |
| sub-1024-1024 | +8.09% | 8/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| sub-4096-4096 | +7.94% | 9/10 | different | `__asm_bn_sub_blocks` | same words |
| mono | +7.84% | 17/20 | different | `_w:receiver_loop` | different |
| div-1024-63 | +7.77% | 8/10 | different | `__bdiv_normalized_words` | same words |
| append-6 | +7.18% | 12/20 | different | `_w_strbuf_try_fill` | different |
| square-1280-1280 | +6.75% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1920-1920 | +6.65% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1408-1408 | +6.48% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-32768-32768 | +6.38% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| xor-4096-4096 | +6.36% | 8/10 | different | `__asm_bn_bitwise` | same words |
| mul-1216-1216 | +6.34% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| pow5-4096-4096 | +6.18% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| square-1024-1024 | +5.83% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| rem-16384-63 | +5.54% | 8/10 | different | `__bdiv_fold_words` | same words |
| div-16384-8192 | +5.50% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-65536-32768 | +5.35% | 7/10 | different | `__asm_bn_mul8` | same words |
| parse-1024-1024 | +5.32% | 9/10 | different | `__asm_bn_mul_1` | same words |
| mul-2048-2048 | +5.28% | 8/10 | different | `__asm_bn_mul8` | same words |
| shl-16384-16384 | +5.24% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| parse-65536-65536 | +5.18% | 7/10 | different | `_w:big_ops` | different |
| square-1344-1344 | +5.16% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| parse-4096-4096 | +5.06% | 8/10 | different | `__asm_bn_mul_1` | same words |
| parse-16384-16384 | +5.05% | 6/10 | different | `__asm_bn_mul_1` | same words |
| pair-6 | +4.92% | 11/20 | different | `_w_strbuf_try_fill` | different |
| sub-65536-65536 | +4.92% | 7/10 | different | `__asm_bn_sub_blocks` | same words |
| format-65536-65536 | +4.91% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
| shl-65536-65536 | +4.84% | 7/10 | different | `__asm_bn_shl_groups` | same words |
| mul-4096-4096 | +4.83% | 8/10 | different | `__asm_bn_mul8` | same words |
| mul-1024-1024 | +4.81% | 7/10 | different | `__asm_bn_mul8` | same words |
| pow5-1024-1024 | +4.66% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-2048-2048 | +4.64% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1472-1472 | +4.58% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| sub-256-256 | +4.51% | 9/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| div-1024-512 | +4.37% | 7/10 | different | `__asm_bn_submul_1` | same words |
| square-256-256 | +4.35% | 9/10 | different | `__bigint_sqr4_exact` | same words |
| mul-1792-1792 | +4.34% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-1024-992 | +4.08% | 6/10 | different | `__asm_bn_submul_from_1` | same words |
| mul-1984-1984 | +4.00% | 9/10 | different | `__asm_bn_mul8` | same words |
| div-16384-63 | +3.96% | 8/10 | different | `__bdiv_normalized_words` | same words |
| pair-10 | +3.94% | 14/20 | different | `_w_strbuf_try_fill` | different |
| div-4096-2048 | +3.67% | 8/10 | different | `__asm_bn_addmul_1` | same words |
| mul-1280-1280 | +3.41% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-16384-16384 | +3.40% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1344-1344 | +3.22% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1600-1600 | +3.19% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| add-65536-65536 | +3.13% | 6/10 | different | `__asm_bn_add_blocks` | same words |
| rem-256-128 | +3.12% | 7/10 | different | `__bigint_mod_42_exact` | same words |
| sub-16384-16384 | +3.03% | 8/10 | different | `__asm_bn_sub_blocks` | same words |
| format-4096-4096 | +2.98% | 8/10 | different | `__asm_bn_mul_1` | same words |
| mul-1728-1728 | +2.97% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| add-1024-1024 | +2.93% | 6/10 | different | `_w:big_ops` | different |
| mul-16384-4096 | +2.89% | 9/10 | different | `__asm_bn_mul8` | same words |
| pair-23 | +2.78% | 11/20 | different | `_w_strbuf_try_fill` | different |
| append-40 | +2.71% | 14/20 | different | `_w_strbuf_try_fill` | different |
| mul-1856-1856 | +2.70% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| scan | +2.54% | 7/10 | different | `_w_array_range_bit_sum` | different |
| rem-4096-2048 | +2.44% | 8/10 | different | `__asm_bn_addmul_1` | same words |
| div-256-128 | +2.43% | 6/10 | different | `__bigint_div_42_exact` | same words |
| append-23 | +2.35% | 10/20 | different | `_w_strbuf_try_fill` | different |
| mul-1536-1536 | +2.29% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| append | +2.26% | 6/10 | different | `_w_strbuf_try_fill` | different |
| div-4096-63 | +2.10% | 7/10 | different | `__bdiv_normalized_words` | same words |
| mul-128-128 | +2.10% | 7/10 | different | `_w:BigInt#*__ovl_BigInt` | different |
| xor-65536-65536 | +2.02% | 7/10 | different | `__asm_bn_bitwise` | same words |
| square-8192-8192 | +2.02% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| format-16384-16384 | +1.96% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| dot | +1.83% | 7/10 | different | `_w:other` | different |
| rem-4096-4064 | +1.68% | 8/10 | different | `__asm_bn_submul_from_1` | same words |
| square-4096-4096 | +1.49% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| rem-16384-8192 | +1.47% | 7/10 | different | `__asm_bn_mul8` | same words |
| fib | +1.45% | 7/10 | different | `_w_bigint_add_dest` | different |
| alternating-1 | +1.18% | 12/20 | different | `_w_strbuf_try_fill_pair` | different |
| pair-5 | +1.16% | 11/20 | different | `_w_strbuf_try_fill` | different |
| mul-16384-16384 | +1.05% | 6/10 | different | `__asm_bn_mul8` | same words |
| mul-1024-63 | +0.84% | 6/10 | different | `__asm_bn_mul_1` | same words |
| append-10 | +0.81% | 11/20 | different | `_w_strbuf_try_fill` | different |
| select | +0.69% | 11/20 | different | `_w:measure` | different |
| mul-8192-8192 | +0.57% | 5/10 | different | `__asm_bn_mul8` | same words |
| rem-16384-16352 | +0.54% | 6/10 | different | `_w:big_ops` | different |
| float | +0.38% | 9/10 | different | `_w:other` | different |
| rem-4096-63 | +0.29% | 5/10 | different | `__bdiv_fold_words` | same words |
| read-16384-16384 | +0.19% | 8/10 | different | `_w:big_ops` | different |
| float_fma | +0.16% | 8/10 | different | `_w:other` | different |
| mul-4096-1024 | +0.10% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
