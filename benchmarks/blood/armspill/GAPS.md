# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 113 cases. In 74 of those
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
| lcg | +954.22% | 9/9 | different | `_w_iterate_affine_i64` | different |
| idiv | +266.40% | 10/10 | different | `_w_try_iterate_indexed_mod` | different |
| callback | +80.29% | 18/19 | different | `_w:callback_loop [23d143c4]` | different |
| bytes | +68.77% | 10/10 | different | `_w_string_byte_sum` | different |
| inline | +50.60% | 17/20 | different | `_w_iterate_affine_i64` | different |
| shl-256-256 | +18.66% | 9/10 | different | `_w_bigint_shl_limb` | different |
| rem-1024-63 | +17.86% | 10/10 | different | `__bdiv_fold_words` | same words |
| add-256-256 | +15.30% | 10/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| alternating | +14.89% | 19/20 | different | `_w:receiver_loop` | different |
| parse-256-256 | +13.37% | 10/10 | different | `__bi_dec_parse_small` | different |
| add-1024-1024 | +12.92% | 9/10 | different | `_w:big_ops` | different |
| shl-1024-1024 | +12.53% | 10/10 | different | `__asm_bn_shl_groups` | same words |
| format-1024-1024 | +12.48% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-1024-512 | +12.20% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| sub-1024-1024 | +12.12% | 9/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| mul-1024-256 | +12.01% | 9/10 | different | `__asm_bn_mul4` | same words |
| shl-4096-4096 | +10.65% | 10/10 | different | `__asm_bn_shl_groups` | same words |
| square-1216-1216 | +9.35% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| pow5-256-256 | +8.48% | 8/10 | different | `__asm_bn_mul4` | same words |
| div-1024-63 | +8.39% | 10/10 | different | `__bdiv_normalized_words` | same words |
| mul-32768-32768 | +8.27% | 7/10 | different | `_w:big_ops` | different |
| mono | +8.05% | 19/20 | different | `_w:receiver_loop` | different |
| mul-1664-1664 | +7.40% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-4096-4064 | +7.35% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| format-256-256 | +7.35% | 10/10 | different | `__bi_dec_write_tail` | different |
| div-16384-16352 | +7.33% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| rem-65536-32768 | +7.33% | 7/10 | different | `__asm_bn_mul8` | same words |
| mul-1024-1024 | +7.26% | 9/10 | different | `__asm_bn_mul8` | same words |
| sub-256-256 | +7.19% | 8/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| mul-16384-4096 | +6.74% | 9/10 | different | `__asm_bn_mul8` | same words |
| pair-1 | +6.40% | 13/20 | different | `_w_strbuf_try_fill` | different |
| div-1024-992 | +6.18% | 9/10 | different | `__bigint_div_equal_raw` | same assembly |
| shl-16384-16384 | +6.18% | 9/10 | different | `__asm_bn_shl_groups` | same words |
| mul-1600-1600 | +5.91% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1408-1408 | +5.89% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-2048-2048 | +5.83% | 8/10 | different | `__asm_bn_mul8` | same words |
| rem-256-128 | +5.65% | 9/10 | different | `__bigint_mod_42_exact` | same words |
| square-1024-1024 | +5.62% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| square-1280-1280 | +5.56% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| div-256-128 | +5.50% | 7/10 | different | `__bigint_div_42_exact` | same words |
| mul-1984-1984 | +5.50% | 9/10 | different | `__asm_bn_mul8` | same words |
| mul-1920-1920 | +5.47% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1728-1728 | +5.10% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| xor-4096-4096 | +5.07% | 10/10 | different | `__asm_bn_bitwise` | same words |
| square-1344-1344 | +4.97% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-8192-8192 | +4.94% | 10/10 | different | `__asm_bn_mul8` | same words |
| sub-4096-4096 | +4.85% | 9/10 | different | `__asm_bn_sub_blocks` | same words |
| add-4096-4096 | +4.77% | 9/10 | different | `__asm_bn_add_blocks` | same words |
| rem-4096-4064 | +4.62% | 7/10 | different | `__asm_bn_submul_from_1` | same words |
| mul-1856-1856 | +4.60% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| parse-65536-65536 | +4.38% | 9/10 | different | `_w:big_ops` | different |
| mul-1792-1792 | +4.36% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-16384-16384 | +4.34% | 8/10 | different | `__asm_bn_mul8` | same words |
| parse-1024-1024 | +4.23% | 10/10 | different | `__asm_bn_mul_1` | same words |
| append | +4.09% | 7/10 | different | `_w_strbuf_try_fill` | different |
| pow5-4096-4096 | +4.09% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| div-4096-2048 | +4.03% | 10/10 | different | `__asm_bn_addmul_1` | same words |
| mul-4096-4096 | +3.91% | 10/10 | different | `__asm_bn_mul8` | same words |
| mul-1216-1216 | +3.89% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-16384-8192 | +3.64% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-4096-63 | +3.64% | 9/10 | different | `__bdiv_normalized_words` | same words |
| square-2048-2048 | +3.59% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| format-16384-16384 | +3.46% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-4096-2048 | +3.38% | 8/10 | different | `__asm_bn_addmul_1` | same words |
| parse-16384-16384 | +3.32% | 9/10 | different | `__asm_bn_mul_1` | same words |
| add-16384-16384 | +3.31% | 8/10 | different | `__asm_bn_add_blocks` | same words |
| sub-16384-16384 | +3.25% | 9/10 | different | `__asm_bn_sub_blocks` | same words |
| mul-1536-1536 | +3.24% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| parse-4096-4096 | +3.24% | 8/10 | different | `__asm_bn_mul_1` | same words |
| scan | +3.15% | 8/10 | different | `_w_array_range_bit_sum` | different |
| rem-1024-992 | +3.13% | 8/10 | different | `__asm_bn_submul_from_1` | same words |
| pow5-16384-16384 | +3.06% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| format-4096-4096 | +3.04% | 9/10 | different | `__asm_bn_mul_1` | same words |
| rem-16384-8192 | +2.97% | 7/10 | different | `__asm_bn_mul8` | same words |
| mul-1280-1280 | +2.92% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-65536-65536 | +2.86% | 5/10 | different | `__asm_bn_addmul_2s` | same words |
| div-65536-32768 | +2.64% | 6/10 | different | `__asm_bn_mul8` | same words |
| pow5-1024-1024 | +2.61% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-4096-4096 | +2.52% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1344-1344 | +2.29% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| xor-16384-16384 | +2.06% | 9/10 | different | `__asm_bn_bitwise` | same words |
| factorial | +2.03% | 7/10 | different | `_w:other` | different |
| square-32768-32768 | +2.01% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| rem-4096-63 | +1.90% | 8/10 | different | `__bdiv_fold_words` | same words |
| rem-16384-16352 | +1.89% | 8/10 | different | `_w:big_ops` | different |
| fib | +1.85% | 8/10 | different | `_w_bigint_add_dest` | different |
| xor-256-256 | +1.77% | 7/10 | different | `_w_bigint_alloc_hot4_raw` | different |
| div-16384-63 | +1.74% | 6/10 | different | `__bdiv_normalized_words` | same words |
| mul-4096-1024 | +1.73% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| sub-65536-65536 | +1.69% | 7/10 | different | `__asm_bn_sub_blocks` | same words |
| pair-10 | +1.61% | 13/20 | different | `_w_strbuf_try_fill` | different |
| square-8192-8192 | +1.59% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-16384-63 | +1.58% | 8/10 | different | `__asm_bn_mul_1` | same words |
| square-16384-16384 | +1.56% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| div-1024-512 | +1.53% | 9/10 | different | `__asm_bn_submul_1` | same words |
| mul-1024-63 | +1.46% | 8/10 | different | `__asm_bn_mul_1` | same words |
| pair-23 | +1.34% | 13/20 | different | `_w_strbuf_try_fill` | different |
| mul-4096-63 | +1.11% | 8/10 | different | `__asm_bn_mul_1` | same words |
| dot | +0.95% | 8/10 | different | `_w:other` | different |
| rem-16384-63 | +0.95% | 8/10 | different | `__bdiv_fold_words` | same words |
| xor-65536-65536 | +0.85% | 7/10 | different | `__asm_bn_bitwise` | same words |
| read-16384-16384 | +0.82% | 6/10 | different | `_w:big_ops` | different |
| float_fma | +0.70% | 8/10 | different | `_w:other` | different |
| shl-65536-65536 | +0.68% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| append-24 | +0.53% | 11/20 | different | `_w_strbuf_try_fill` | different |
| float_method | +0.31% | 7/10 | different | `_w:other` | different |
| square-256-256 | +0.29% | 7/10 | different | `__bigint_sqr4_exact` | same words |
| bits | +0.25% | 7/10 | different | `_w:other` | different |
| call | +0.23% | 13/20 | different | `_w:measure` | different |
| append-6 | +0.12% | 10/20 | different | `_w_strbuf_try_fill` | different |
| float | +0.09% | 5/10 | different | `_w:other` | different |
| select | +0.06% | 11/20 | different | `_w:measure` | different |
| closed | +0.02% | 11/20 | different | `_w:measure` | different |
