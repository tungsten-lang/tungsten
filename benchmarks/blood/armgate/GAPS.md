# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 85 cases. In 51 of those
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
| idiv | +303.05% | 10/10 | different | `_w_try_iterate_indexed_mod` | different |
| inline | +150.60% | 16/20 | different | `_w_iterate_affine_i64` | different |
| callback | +117.05% | 16/20 | different | `_w:callback_loop [23d143c4]` | different |
| lcg | +66.84% | 7/10 | different | `_w_iterate_affine_i64` | different |
| scan | +52.74% | 7/10 | different | `_w_array_range_bit_sum` | different |
| rem-1024-63 | +52.37% | 6/10 | different | `__bdiv_fold_words` | same words |
| read-1024-1024 | +33.61% | 7/10 | different | `_w:big_ops` | different |
| square-65536-65536 | +33.23% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| factorial | +26.31% | 6/10 | different | `_w:other` | different |
| square-1024-1024 | +25.26% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| div-1024-992 | +23.44% | 6/10 | different | `__bigint_div_equal_raw` | same assembly |
| sub-1024-1024 | +22.58% | 6/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| pow5-16384-16384 | +20.50% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| format-1024-1024 | +19.78% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| alternating | +19.19% | 14/20 | different | `_w:receiver_loop` | different |
| div-4096-63 | +18.81% | 7/10 | different | `__bdiv_normalized_words` | same words |
| xor-256-256 | +17.93% | 7/10 | different | `_w_bigint_alloc_hot4_raw` | different |
| div-256-128 | +17.65% | 6/10 | different | `__bigint_div_42_exact` | same words |
| rem-65536-32768 | +16.42% | 6/10 | different | `__asm_bn_mul8` | same words |
| mul-2048-2048 | +15.40% | 8/10 | different | `__asm_bn_mul8` | same words |
| mul-1600-1600 | +15.35% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| shl-1024-1024 | +15.28% | 9/10 | different | `__asm_bn_shl_groups` | same words |
| parse-1024-1024 | +14.99% | 7/10 | different | `__asm_bn_mul_1` | same words |
| pow5-4096-4096 | +14.98% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| shl-256-256 | +14.90% | 7/10 | different | `_w_bigint_shl_limb` | different |
| square-1280-1280 | +13.04% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1792-1792 | +12.98% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-2048-2048 | +12.95% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1024-256 | +12.58% | 9/10 | different | `__asm_bn_mul4` | same words |
| dot | +11.73% | 6/10 | different | `_w:other` | different |
| rem-1024-512 | +11.46% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-16384-63 | +11.27% | 6/10 | different | `__asm_bn_mul_1` | same words |
| div-1024-63 | +11.20% | 8/10 | different | `__bdiv_normalized_words` | same words |
| mul-16384-16384 | +10.79% | 7/10 | different | `__asm_bn_mul8` | same words |
| rem-4096-2048 | +10.63% | 6/10 | different | `__asm_bn_addmul_1` | same words |
| sub-4096-4096 | +10.20% | 8/10 | different | `__asm_bn_sub_blocks` | same words |
| mul-1984-1984 | +10.16% | 7/10 | different | `__asm_bn_mul8` | same words |
| format-256-256 | +9.50% | 6/10 | different | `__bi_dec_write_tail` | different |
| square-1344-1344 | +9.26% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| closed | +8.62% | 11/20 | different | `_w:measure` | different |
| recursion | +8.33% | 6/10 | different | `_w:tree` | different |
| xor-1024-1024 | +7.53% | 6/10 | different | `___w_bigint_xor_src` | different |
| format-4096-4096 | +7.53% | 7/10 | different | `__asm_bn_mul_1` | same words |
| mul-1216-1216 | +7.42% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-4096-2048 | +7.23% | 6/10 | different | `__asm_bn_addmul_1` | same words |
| rem-16384-63 | +7.22% | 7/10 | different | `__bdiv_fold_words` | same words |
| div-16384-63 | +7.10% | 6/10 | different | `__bdiv_normalized_words` | same words |
| rem-16384-16352 | +6.59% | 6/10 | different | `_w:big_ops` | different |
| fib | +6.53% | 7/10 | different | `_w_bigint_add_dest` | different |
| div-4096-4064 | +6.39% | 7/10 | different | `__bigint_div_equal_raw` | same assembly |
| xor-4096-4096 | +6.33% | 7/10 | different | `__asm_bn_bitwise` | same words |
| mul-8192-8192 | +6.18% | 7/10 | different | `__asm_bn_mul8` | same words |
| parse-16384-16384 | +6.09% | 6/10 | different | `__asm_bn_mul_1` | same words |
| shl-4096-4096 | +5.48% | 6/10 | different | `__asm_bn_shl_groups` | same words |
| bits | +5.27% | 5/10 | different | `_w:other` | different |
| mul-1024-1024 | +4.99% | 6/10 | different | `__asm_bn_mul8` | same words |
| rem-4096-63 | +4.64% | 6/10 | different | `__bdiv_fold_words` | same words |
| shl-65536-65536 | +4.52% | 7/10 | different | `__asm_bn_shl_groups` | same words |
| parse-256-256 | +4.37% | 7/10 | different | `__bi_dec_parse_small` | different |
| div-1024-512 | +4.23% | 6/10 | different | `__asm_bn_submul_1` | same words |
| mul-1024-63 | +4.12% | 6/10 | different | `__asm_bn_mul_1` | same words |
| mul-1664-1664 | +3.94% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-32768-32768 | +3.64% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| append-23 | +3.56% | 12/20 | different | `_w_strbuf_try_fill` | different |
| append-6 | +3.40% | 11/20 | different | `_w_strbuf_try_fill` | different |
| div-16384-8192 | +3.26% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| select | +3.24% | 11/20 | different | `_w:measure` | different |
| mul-1472-1472 | +3.20% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| append-1 | +3.12% | 12/20 | different | `_w:measure` | different |
| square-8192-8192 | +2.94% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| mono | +2.83% | 12/20 | different | `_w:receiver_loop` | different |
| square-16384-16384 | +2.67% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| shl-16384-16384 | +2.31% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| pair-5 | +2.17% | 11/20 | different | `_w_strbuf_try_fill` | different |
| add-256-256 | +2.13% | 5/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| sub-256-256 | +1.95% | 6/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| read-16384-16384 | +1.60% | 5/10 | different | `_w:big_ops` | different |
| append-5 | +1.48% | 11/20 | different | `_w_strbuf_try_fill` | different |
| format-16384-16384 | +1.43% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-16384-4096 | +1.37% | 5/10 | different | `__asm_bn_mul8` | same words |
| add-16384-16384 | +1.36% | 6/10 | different | `__asm_bn_add_blocks` | same words |
| sub-16384-16384 | +1.33% | 6/10 | different | `__asm_bn_sub_blocks` | same words |
| pair-6 | +0.39% | 10/20 | different | `_w_strbuf_try_fill` | different |
| format-65536-65536 | +0.34% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
| float_fma | +0.09% | 6/10 | different | `_w:other` | different |
