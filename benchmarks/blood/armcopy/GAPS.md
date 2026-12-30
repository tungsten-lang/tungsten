# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 110 cases. In 71 of those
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
| inline | +407.32% | 18/18 | different | `_w_iterate_affine_i64` | different |
| lcg | +253.04% | 10/10 | different | `_w_iterate_affine_i64` | different |
| callback | +150.90% | 20/20 | different | `_w:callback_loop [23d143c4]` | different |
| idiv | +31.03% | 9/10 | different | `_w_try_iterate_indexed_mod` | different |
| buffer | +29.05% | 6/10 | different | `_w:other` | different |
| shl-256-256 | +18.42% | 10/10 | different | `_w_bigint_shl_limb` | different |
| alternating | +15.89% | 20/20 | different | `_w:receiver_loop` | different |
| sub-1024-1024 | +13.87% | 10/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| rem-1024-512 | +13.67% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-1024-63 | +13.49% | 10/10 | different | `__bdiv_fold_words` | same words |
| parse-256-256 | +12.44% | 10/10 | different | `__bi_dec_parse_small` | different |
| add-256-256 | +11.88% | 10/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| shl-1024-1024 | +11.30% | 10/10 | different | `__asm_bn_shl_groups` | same words |
| mul-1024-256 | +10.91% | 9/10 | different | `__asm_bn_mul4` | same words |
| format-1024-1024 | +10.74% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| pow5-256-256 | +9.56% | 10/10 | different | `__asm_bn_mul4` | same words |
| square-1216-1216 | +9.15% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| div-16384-16352 | +8.93% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| shl-4096-4096 | +8.66% | 10/10 | different | `__asm_bn_shl_groups` | same words |
| format-256-256 | +8.23% | 10/10 | different | `__bi_dec_write_tail` | different |
| div-1024-992 | +8.06% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| mono | +7.89% | 19/20 | different | `_w:receiver_loop` | different |
| rem-65536-32768 | +7.57% | 7/10 | different | `__asm_bn_mul8` | same words |
| mul-1664-1664 | +6.91% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-4096-4064 | +6.82% | 9/10 | different | `__bigint_div_equal_raw` | same assembly |
| div-1024-63 | +6.71% | 10/10 | different | `__bdiv_normalized_words` | same words |
| rem-4096-4064 | +6.51% | 10/10 | different | `__asm_bn_submul_from_1` | same words |
| square-1344-1344 | +6.43% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| alternating-1 | +6.32% | 13/20 | different | `_w_strbuf_try_fill_pair` | different |
| mul-1408-1408 | +6.06% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-16384-4096 | +5.46% | 8/10 | different | `__asm_bn_mul8` | same words |
| square-1280-1280 | +5.45% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1600-1600 | +5.37% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1728-1728 | +5.32% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| parse-4096-4096 | +5.16% | 8/10 | different | `__asm_bn_mul_1` | same words |
| rem-256-128 | +5.13% | 10/10 | different | `__bigint_mod_42_exact` | same words |
| mul-2048-2048 | +5.08% | 10/10 | different | `__asm_bn_mul8` | same words |
| mul-1856-1856 | +4.96% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1024-1024 | +4.84% | 10/10 | different | `__asm_bn_mul8` | same words |
| append-5 | +4.83% | 11/20 | different | `_w_strbuf_try_fill` | different |
| xor-4096-4096 | +4.82% | 9/10 | different | `__asm_bn_bitwise` | same words |
| div-256-128 | +4.63% | 10/10 | different | `__bigint_div_42_exact` | same words |
| pow5-4096-4096 | +4.51% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| square-1024-1024 | +4.50% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| sub-4096-4096 | +4.48% | 10/10 | different | `__asm_bn_sub_blocks` | same words |
| mul-32768-32768 | +4.46% | 7/10 | different | `_w:big_ops` | different |
| mul-1920-1920 | +4.37% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-4096-2048 | +4.27% | 10/10 | different | `__asm_bn_addmul_1` | same words |
| mul-1984-1984 | +4.21% | 9/10 | different | `__asm_bn_mul8` | same words |
| sub-256-256 | +3.97% | 10/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| rem-16384-8192 | +3.89% | 9/10 | different | `__asm_bn_mul8` | same words |
| square-2048-2048 | +3.77% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| div-65536-32768 | +3.68% | 7/10 | different | `__asm_bn_mul8` | same words |
| parse-16384-16384 | +3.64% | 10/10 | different | `__asm_bn_mul_1` | same words |
| mul-4096-4096 | +3.54% | 10/10 | different | `__asm_bn_mul8` | same words |
| div-16384-8192 | +3.53% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| add-1024-1024 | +3.44% | 9/10 | different | `_w:big_ops` | different |
| mul-1792-1792 | +3.44% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| pow5-16384-16384 | +3.43% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| pair-6 | +3.31% | 11/20 | different | `_w_strbuf_try_fill` | different |
| format-4096-4096 | +3.31% | 9/10 | different | `__asm_bn_mul_1` | same words |
| div-4096-63 | +3.23% | 9/10 | different | `__bdiv_normalized_words` | same words |
| shl-16384-16384 | +3.21% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| append-1 | +3.13% | 12/20 | different | `_w_strbuf_try_fill` | different |
| pair-1 | +2.88% | 11/20 | different | `_w_strbuf_try_fill` | different |
| mul-1344-1344 | +2.86% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| parse-65536-65536 | +2.74% | 8/10 | different | `_w:big_ops` | different |
| parse-1024-1024 | +2.71% | 8/10 | different | `__asm_bn_mul_1` | same words |
| square-4096-4096 | +2.59% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| sub-16384-16384 | +2.52% | 10/10 | different | `__asm_bn_sub_blocks` | same words |
| mul-1472-1472 | +2.49% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-1024-992 | +2.34% | 9/10 | different | `__asm_bn_submul_from_1` | same words |
| mul-8192-8192 | +2.31% | 8/10 | different | `__asm_bn_mul8` | same words |
| mul-1280-1280 | +2.24% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| xor-256-256 | +2.20% | 10/10 | different | `_w_bigint_alloc_hot4_raw` | different |
| mul-16384-16384 | +2.16% | 9/10 | different | `__asm_bn_mul8` | same words |
| fib | +2.12% | 7/10 | different | `_w_bigint_add_dest` | different |
| square-16384-16384 | +1.95% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| rem-16384-16352 | +1.88% | 7/10 | different | `_w:big_ops` | different |
| square-32768-32768 | +1.78% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| square-65536-65536 | +1.69% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1216-1216 | +1.66% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| format-16384-16384 | +1.66% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| append-24 | +1.65% | 11/20 | different | `_w_strbuf_try_fill` | different |
| rem-4096-63 | +1.59% | 7/10 | different | `__bdiv_fold_words` | same words |
| mul-1536-1536 | +1.59% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| xor-16384-16384 | +1.52% | 8/10 | different | `__asm_bn_bitwise` | same words |
| add-16384-16384 | +1.35% | 8/10 | different | `__asm_bn_add_blocks` | same words |
| sub-65536-65536 | +1.29% | 5/10 | different | `__asm_bn_sub_blocks` | same words |
| append-10 | +1.27% | 12/20 | different | `_w_strbuf_try_fill` | different |
| div-16384-63 | +1.19% | 8/10 | different | `__bdiv_normalized_words` | same words |
| rem-4096-2048 | +1.18% | 6/10 | different | `__asm_bn_addmul_1` | same words |
| shl-65536-65536 | +1.08% | 6/10 | different | `__asm_bn_shl_groups` | same words |
| add-4096-4096 | +1.05% | 7/10 | different | `__asm_bn_add_blocks` | same words |
| pow5-1024-1024 | +0.89% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-4096-1024 | +0.87% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-8192-8192 | +0.86% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| factorial | +0.79% | 7/10 | different | `_w:other` | different |
| div-1024-512 | +0.78% | 6/10 | different | `__asm_bn_submul_1` | same words |
| float_fma | +0.69% | 6/10 | different | `_w:other` | different |
| append | +0.64% | 6/10 | different | `_w_strbuf_try_fill` | different |
| pair-24 | +0.55% | 11/20 | different | `_w_strbuf_try_fill` | different |
| xor-65536-65536 | +0.44% | 7/10 | different | `__asm_bn_bitwise` | same words |
| float_method | +0.34% | 6/10 | different | `_w:other` | different |
| read-16384-16384 | +0.20% | 5/10 | different | `_w:big_ops` | different |
| pair-10 | +0.19% | 10/20 | different | `_w_strbuf_try_fill` | different |
| bits | +0.19% | 6/10 | different | `_w:other` | different |
| square-256-256 | +0.02% | 6/10 | different | `__bigint_sqr4_exact` | same words |
| closed | +0.01% | 14/20 | different | `_w:measure` | different |
| call | +0.00% | 12/20 | different | `_w:measure` | different |
