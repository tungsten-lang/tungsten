# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 111 cases. In 76 of those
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
| callback | +232.80% | 20/20 | different | `_w:callback_loop [23d143c4]` | different |
| inline | +175.30% | 18/20 | different | `_w_iterate_affine_i64` | different |
| lcg | +50.60% | 8/10 | different | `_w_iterate_affine_i64` | different |
| idiv | +39.43% | 8/10 | different | `_w_try_iterate_indexed_mod` | different |
| div-16384-16352 | +26.69% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| buffer | +25.30% | 6/10 | different | `_w:other` | different |
| div-4096-4064 | +18.79% | 9/10 | different | `__bigint_div_equal_raw` | same assembly |
| shl-256-256 | +18.71% | 10/10 | different | `_w_bigint_shl_limb` | different |
| format-1024-1024 | +17.91% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| shl-1024-1024 | +16.02% | 10/10 | different | `__asm_bn_shl_groups` | same words |
| alternating | +15.84% | 20/20 | different | `_w:receiver_loop` | different |
| div-1024-992 | +15.55% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| rem-1024-63 | +14.66% | 10/10 | different | `__bdiv_fold_words` | same words |
| parse-256-256 | +14.52% | 10/10 | different | `__bi_dec_parse_small` | different |
| rem-1024-512 | +13.38% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1024-256 | +13.28% | 10/10 | different | `__asm_bn_mul4` | same words |
| sub-1024-1024 | +12.56% | 9/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| pow5-256-256 | +12.04% | 10/10 | different | `__asm_bn_mul4` | same words |
| add-256-256 | +11.43% | 10/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| shl-4096-4096 | +11.31% | 9/10 | different | `__asm_bn_shl_groups` | same words |
| div-1024-63 | +9.61% | 10/10 | different | `__bdiv_normalized_words` | same words |
| sub-4096-4096 | +9.17% | 8/10 | different | `__asm_bn_sub_blocks` | same words |
| mul-1600-1600 | +8.94% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-1216-1216 | +8.58% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1664-1664 | +8.12% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mono | +7.95% | 16/20 | different | `_w:receiver_loop` | different |
| format-256-256 | +7.62% | 9/10 | different | `__bi_dec_write_tail` | different |
| add-1024-1024 | +7.34% | 10/10 | different | `_w:big_ops` | different |
| mul-1728-1728 | +6.97% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1344-1344 | +6.65% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1408-1408 | +6.63% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1856-1856 | +6.46% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| add-16384-16384 | +6.14% | 9/10 | different | `__asm_bn_add_blocks` | same words |
| rem-256-128 | +5.59% | 10/10 | different | `__bigint_mod_42_exact` | same words |
| scan | +5.42% | 9/10 | different | `_w_array_range_bit_sum` | different |
| format-16384-16384 | +5.03% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| append-6 | +4.97% | 12/20 | different | `_w_strbuf_try_fill` | different |
| square-1280-1280 | +4.89% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1984-1984 | +4.85% | 10/10 | different | `__asm_bn_mul8` | same words |
| square-2048-2048 | +4.81% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| div-256-128 | +4.49% | 7/10 | different | `__bigint_div_42_exact` | same words |
| format-4096-4096 | +4.48% | 7/10 | different | `__asm_bn_mul_1` | same words |
| mul-1216-1216 | +4.47% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-1024-1024 | +4.43% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1792-1792 | +4.30% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| xor-4096-4096 | +4.29% | 8/10 | different | `__asm_bn_bitwise` | same words |
| sub-16384-16384 | +4.25% | 10/10 | different | `__asm_bn_sub_blocks` | same words |
| square-1344-1344 | +4.24% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1920-1920 | +4.22% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| pair-6 | +4.19% | 14/20 | different | `_w_strbuf_try_fill` | different |
| mul-16384-4096 | +4.18% | 7/10 | different | `__asm_bn_mul8` | same words |
| add-4096-4096 | +4.18% | 9/10 | different | `__asm_bn_add_blocks` | same words |
| mul-2048-2048 | +4.12% | 9/10 | different | `__asm_bn_mul8` | same words |
| mul-1536-1536 | +4.07% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| parse-1024-1024 | +4.00% | 8/10 | different | `__asm_bn_mul_1` | same words |
| mul-1024-1024 | +3.96% | 8/10 | different | `__asm_bn_mul8` | same words |
| rem-4096-2048 | +3.90% | 7/10 | different | `__asm_bn_addmul_1` | same words |
| pair-24 | +3.80% | 11/20 | different | `_w_strbuf_try_fill` | different |
| pow5-4096-4096 | +3.69% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| div-4096-2048 | +3.54% | 9/10 | different | `__asm_bn_addmul_1` | same words |
| pow5-16384-16384 | +3.52% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1024-63 | +3.50% | 9/10 | different | `__asm_bn_mul_1` | same words |
| div-16384-8192 | +3.47% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-8192-8192 | +3.44% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| parse-4096-4096 | +3.27% | 6/10 | different | `__asm_bn_mul_1` | same words |
| mul-65536-65536 | +3.25% | 6/10 | different | `__asm_bn_mul8` | same words |
| parse-16384-16384 | +3.18% | 8/10 | different | `__asm_bn_mul_1` | same words |
| sub-256-256 | +3.10% | 8/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| mul-1472-1472 | +3.08% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-4096-63 | +2.94% | 10/10 | different | `__bdiv_normalized_words` | same words |
| rem-16384-8192 | +2.90% | 8/10 | different | `__asm_bn_mul8` | same words |
| format-65536-65536 | +2.72% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1280-1280 | +2.71% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| pow5-1024-1024 | +2.59% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-8192-8192 | +2.58% | 8/10 | different | `__asm_bn_mul8` | same words |
| div-1024-512 | +2.56% | 5/10 | different | `__asm_bn_submul_1` | same words |
| pair-10 | +2.37% | 11/20 | different | `_w_strbuf_try_fill` | different |
| square-16384-16384 | +2.32% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| xor-16384-16384 | +2.30% | 9/10 | different | `__asm_bn_bitwise` | same words |
| mul-4096-1024 | +2.25% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-4096-4096 | +2.19% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| div-65536-32768 | +2.14% | 7/10 | different | `__asm_bn_mul8` | same words |
| square-32768-32768 | +2.07% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| parse-65536-65536 | +1.99% | 6/10 | different | `_w:big_ops` | different |
| rem-4096-4064 | +1.92% | 6/10 | different | `__asm_bn_submul_from_1` | same words |
| fib | +1.84% | 7/10 | different | `_w_bigint_add_dest` | different |
| shl-16384-16384 | +1.68% | 6/10 | different | `__asm_bn_shl_groups` | same words |
| mul-4096-4096 | +1.65% | 6/10 | different | `__asm_bn_mul8` | same words |
| mul-16384-16384 | +1.64% | 8/10 | different | `__asm_bn_mul8` | same words |
| alternating-1 | +1.55% | 10/20 | different | `_w_strbuf_try_fill_pair` | different |
| rem-16384-16352 | +1.53% | 8/10 | different | `_w:big_ops` | different |
| shl-65536-65536 | +1.51% | 7/10 | different | `__asm_bn_shl_groups` | same words |
| rem-1024-992 | +1.51% | 8/10 | different | `__asm_bn_submul_from_1` | same words |
| append-1 | +1.50% | 11/20 | different | `_w_strbuf_try_fill` | different |
| float | +1.40% | 7/10 | different | `_w:other` | different |
| rem-4096-63 | +1.38% | 9/10 | different | `__bdiv_fold_words` | same words |
| mul-16384-63 | +1.27% | 6/10 | different | `__asm_bn_mul_1` | same words |
| square-65536-65536 | +1.26% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| add-65536-65536 | +1.14% | 6/10 | different | `__asm_bn_add_blocks` | same words |
| pair-40 | +1.11% | 11/20 | different | `_w_strbuf_try_fill_pair` | different |
| rem-65536-32768 | +0.96% | 6/10 | different | `__asm_bn_mul8` | same words |
| closed | +0.94% | 13/20 | different | `_w:measure` | different |
| mul-4096-63 | +0.84% | 5/10 | different | `__asm_bn_mul_1` | same words |
| div-16384-63 | +0.81% | 7/10 | different | `__bdiv_normalized_words` | same words |
| sub-65536-65536 | +0.49% | 6/10 | different | `__asm_bn_sub_blocks` | same words |
| dot | +0.32% | 6/10 | different | `_w:other` | different |
| select | +0.26% | 11/20 | different | `_w:measure` | different |
| float_fma | +0.10% | 8/10 | different | `_w:other` | different |
| square-256-256 | +0.08% | 6/10 | different | `__bigint_sqr4_exact` | same words |
| float_method | +0.06% | 6/10 | different | `_w:other` | different |
| sparse | +0.01% | 10/20 | different | `_w:measure` | different |
