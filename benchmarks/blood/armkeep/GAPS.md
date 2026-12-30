# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 100 cases. In 62 of those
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
| idiv | +312.61% | 10/10 | different | `_w_try_iterate_indexed_mod` | different |
| lcg | +304.26% | 10/10 | different | `_w_iterate_affine_i64` | different |
| inline | +250.60% | 18/18 | different | `_w_iterate_affine_i64` | different |
| callback | +135.40% | 20/20 | different | `_w:callback_loop [23d143c4]` | different |
| float_fma | +23.37% | 8/10 | different | `_w:other` | different |
| rem-1024-512 | +18.79% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| alternating | +16.20% | 20/20 | different | `_w:receiver_loop` | different |
| add-256-256 | +15.26% | 7/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| format-1024-1024 | +14.99% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| shl-256-256 | +14.24% | 8/10 | different | `_w_bigint_shl_limb` | different |
| pow5-256-256 | +13.13% | 9/10 | different | `__asm_bn_mul4` | same words |
| parse-256-256 | +10.98% | 9/10 | different | `__bi_dec_parse_small` | different |
| sub-1024-1024 | +10.25% | 8/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| div-16384-16352 | +10.23% | 8/10 | different | `__bigint_div_equal_raw` | same assembly |
| xor-1024-1024 | +10.13% | 8/10 | different | `___w_bigint_xor_src` | different |
| mul-65536-65536 | +10.04% | 7/10 | different | `__asm_bn_mul8` | same words |
| rem-1024-63 | +9.99% | 10/10 | different | `__bdiv_fold_words` | same words |
| pow5-4096-4096 | +8.70% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| square-1216-1216 | +7.93% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1024-256 | +7.87% | 7/10 | different | `__asm_bn_mul4` | same words |
| mono | +7.80% | 18/20 | different | `_w:receiver_loop` | different |
| div-4096-4064 | +7.56% | 7/10 | different | `__bigint_div_equal_raw` | same assembly |
| square-1280-1280 | +7.06% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| sub-256-256 | +6.81% | 9/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| rem-256-128 | +6.78% | 8/10 | different | `__bigint_mod_42_exact` | same words |
| square-1344-1344 | +6.72% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| div-16384-63 | +6.39% | 7/10 | different | `__bdiv_normalized_words` | same words |
| format-256-256 | +6.36% | 8/10 | different | `__bi_dec_write_tail` | different |
| div-1024-992 | +6.36% | 8/10 | different | `__bigint_div_equal_raw` | same assembly |
| add-1024-1024 | +6.24% | 8/10 | different | `_w:big_ops` | different |
| sub-16384-16384 | +6.24% | 7/10 | different | `__asm_bn_sub_blocks` | same words |
| square-2048-2048 | +6.05% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1024-1024 | +6.02% | 7/10 | different | `__asm_bn_mul8` | same words |
| pow5-16384-16384 | +6.02% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| rem-1024-992 | +5.92% | 5/10 | different | `__asm_bn_submul_from_1` | same words |
| mul-1792-1792 | +5.87% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-4096-63 | +5.70% | 6/10 | different | `__asm_bn_mul_1` | same words |
| div-16384-8192 | +5.69% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| xor-16384-16384 | +5.60% | 6/10 | different | `__asm_bn_bitwise` | same words |
| mul-1664-1664 | +5.58% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-1024-1024 | +5.48% | 8/10 | different | `__asm_bn_addmul_2s` | same words |
| xor-65536-65536 | +5.43% | 6/10 | different | `__asm_bn_bitwise` | same words |
| div-1024-63 | +5.28% | 7/10 | different | `__bdiv_normalized_words` | same words |
| mul-1472-1472 | +5.28% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-16384-16384 | +5.28% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| fib | +5.21% | 8/10 | different | `_w_bigint_add_dest` | different |
| mul-1600-1600 | +5.03% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| parse-1024-1024 | +4.95% | 8/10 | different | `__asm_bn_mul_1` | same words |
| parse-4096-4096 | +4.89% | 8/10 | different | `__asm_bn_mul_1` | same words |
| square-65536-65536 | +4.83% | 7/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1728-1728 | +4.80% | 7/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1984-1984 | +4.71% | 7/10 | different | `__asm_bn_mul8` | same words |
| sub-4096-4096 | +4.71% | 8/10 | different | `__asm_bn_sub_blocks` | same words |
| scan | +4.70% | 7/10 | different | `_w_array_range_bit_sum` | different |
| div-256-128 | +4.50% | 6/10 | different | `__bigint_div_42_exact` | same words |
| xor-256-256 | +4.37% | 6/10 | different | `_w_bigint_alloc_hot4_raw` | different |
| div-4096-63 | +4.19% | 7/10 | different | `__bdiv_normalized_words` | same words |
| mul-1408-1408 | +4.18% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-2048-2048 | +3.62% | 8/10 | different | `__asm_bn_mul8` | same words |
| append-40 | +3.60% | 13/20 | different | `_w_strbuf_try_fill` | different |
| mul-4096-1024 | +3.56% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| pair-40 | +3.53% | 12/20 | different | `_w_strbuf_try_fill_pair` | different |
| square-32768-32768 | +3.49% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| shl-4096-4096 | +3.14% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| factorial | +2.99% | 6/10 | different | `_w:other` | different |
| mul-1856-1856 | +2.90% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| read-16384-16384 | +2.78% | 6/10 | different | `_w:big_ops` | different |
| format-4096-4096 | +2.61% | 7/10 | different | `__asm_bn_mul_1` | same words |
| mul-128-128 | +2.58% | 7/10 | different | `_w:BigInt#*__ovl_BigInt` | different |
| mul-1536-1536 | +2.54% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1920-1920 | +2.53% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| pair-10 | +2.51% | 11/20 | different | `_w_strbuf_try_fill` | different |
| shl-16384-16384 | +2.50% | 5/10 | different | `__asm_bn_shl_groups` | same words |
| square-4096-4096 | +2.30% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| div-4096-2048 | +2.26% | 6/10 | different | `__asm_bn_addmul_1` | same words |
| append-23 | +2.09% | 12/20 | different | `_w_strbuf_try_fill` | different |
| div-1024-512 | +2.07% | 6/10 | different | `__asm_bn_submul_1` | same words |
| square-8192-8192 | +2.01% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| float | +1.84% | 7/10 | different | `_w:other` | different |
| shl-65536-65536 | +1.66% | 5/10 | different | `__asm_bn_shl_groups` | same words |
| mul-1280-1280 | +1.64% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1216-1216 | +1.43% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| append | +1.17% | 6/10 | different | `_w_strbuf_try_fill` | different |
| xor-4096-4096 | +1.05% | 5/10 | different | `__asm_bn_bitwise` | same words |
| append-5 | +1.03% | 12/20 | different | `_w_strbuf_try_fill` | different |
| rem-16384-16352 | +0.88% | 6/10 | different | `_w:big_ops` | different |
| pair-5 | +0.88% | 11/20 | different | `_w_strbuf_try_fill` | different |
| mul-4096-4096 | +0.68% | 6/10 | different | `__asm_bn_mul8` | same words |
| format-65536-65536 | +0.66% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-16384-16384 | +0.66% | 5/10 | different | `__asm_bn_mul8` | same words |
| format-16384-16384 | +0.66% | 5/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-256-256 | +0.53% | 6/10 | different | `__bigint_sqr4_exact` | same words |
| closed | +0.49% | 14/20 | different | `_w:measure` | different |
| parse-16384-16384 | +0.38% | 5/10 | different | `__asm_bn_mul_1` | same words |
| pair-23 | +0.36% | 11/20 | different | `_w_strbuf_try_fill` | different |
| rem-16384-8192 | +0.28% | 6/10 | different | `__asm_bn_mul8` | same words |
| div-65536-32768 | +0.27% | 5/10 | different | `__asm_bn_mul8` | same words |
| select | +0.18% | 14/20 | different | `_w:measure` | different |
| pair-24 | +0.16% | 10/20 | different | `_w_strbuf_try_fill` | different |
| float_method | +0.02% | 5/10 | different | `_w:other` | different |
