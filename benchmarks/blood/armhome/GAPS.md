# Cinder gaps on ARM64

[All functions](symbols.csv) · [All 146 cases](regions.csv) · [Selected instructions](ASSEMBLY.md) · [Timings](MEASUREMENTS.md)

Cinder had a higher paired median time in 114 cases. In 72 of those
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
| lcg | +407.32% | 10/10 | different | `_w_iterate_affine_i64` | different |
| inline | +175.90% | 15/18 | different | `_w_iterate_affine_i64` | different |
| callback | +118.30% | 18/20 | different | `_w:callback_loop [23d143c4]` | different |
| buffer | +32.80% | 7/10 | different | `_w:other` | different |
| idiv | +31.03% | 7/10 | different | `_w_try_iterate_indexed_mod` | different |
| shl-256-256 | +18.44% | 10/10 | different | `_w_bigint_shl_limb` | different |
| alternating | +15.58% | 20/20 | different | `_w:receiver_loop` | different |
| sub-1024-1024 | +13.39% | 10/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| parse-256-256 | +13.33% | 10/10 | different | `__bi_dec_parse_small` | different |
| rem-1024-512 | +12.37% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-1024-63 | +12.25% | 9/10 | different | `__bdiv_fold_words` | same words |
| mul-1024-256 | +11.86% | 10/10 | different | `__asm_bn_mul4` | same words |
| add-256-256 | +11.64% | 10/10 | different | `_w:BigInt#+__ovl_BigInt` | different |
| shl-1024-1024 | +11.10% | 9/10 | different | `__asm_bn_shl_groups` | same words |
| pow5-256-256 | +11.06% | 10/10 | different | `__asm_bn_mul4` | same words |
| format-1024-1024 | +10.91% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| square-1216-1216 | +10.41% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| div-65536-32768 | +9.75% | 9/10 | different | `__asm_bn_mul8` | same words |
| sub-256-256 | +9.46% | 10/10 | different | `_w:BigInt#-__ovl_BigInt` | different |
| shl-4096-4096 | +8.71% | 10/10 | different | `__asm_bn_shl_groups` | same words |
| mul-1664-1664 | +8.33% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mono | +7.96% | 20/20 | different | `_w:receiver_loop` | different |
| mul-32768-32768 | +7.76% | 8/10 | different | `_w:big_ops` | different |
| div-1024-63 | +7.69% | 10/10 | different | `__bdiv_normalized_words` | same words |
| mul-1408-1408 | +7.28% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| format-256-256 | +7.23% | 10/10 | different | `__bi_dec_write_tail` | different |
| sub-4096-4096 | +6.94% | 10/10 | different | `__asm_bn_sub_blocks` | same words |
| alternating-1 | +6.88% | 13/20 | different | `_w_strbuf_try_fill_pair` | different |
| div-4096-4064 | +6.62% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| mul-1024-1024 | +6.50% | 10/10 | different | `__asm_bn_mul8` | same words |
| square-1280-1280 | +6.31% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| square-1024-1024 | +6.21% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| parse-65536-65536 | +6.09% | 10/10 | different | `_w:big_ops` | different |
| div-1024-992 | +6.00% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| div-16384-16352 | +5.82% | 10/10 | different | `__bigint_div_equal_raw` | same assembly |
| append-6 | +5.59% | 14/20 | different | `_w_strbuf_try_fill` | different |
| parse-4096-4096 | +5.50% | 10/10 | different | `__asm_bn_mul_1` | same words |
| square-1344-1344 | +5.37% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1984-1984 | +5.34% | 10/10 | different | `__asm_bn_mul8` | same words |
| rem-256-128 | +5.23% | 10/10 | different | `__bigint_mod_42_exact` | same words |
| mul-1728-1728 | +5.17% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| div-256-128 | +5.09% | 10/10 | different | `__bigint_div_42_exact` | same words |
| mul-1600-1600 | +5.04% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| pair-23 | +5.00% | 13/20 | different | `_w_strbuf_try_fill` | different |
| square-2048-2048 | +4.97% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1216-1216 | +4.93% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| pair-10 | +4.75% | 14/20 | different | `_w_strbuf_try_fill` | different |
| mul-16384-4096 | +4.57% | 9/10 | different | `__asm_bn_mul8` | same words |
| mul-1920-1920 | +4.32% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1792-1792 | +4.32% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-1856-1856 | +4.25% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| append-1 | +4.23% | 15/20 | different | `_w_strbuf_try_fill` | different |
| add-1024-1024 | +4.21% | 10/10 | different | `_w:big_ops` | different |
| pair-40 | +3.95% | 15/20 | different | `_w_strbuf_try_fill_pair` | different |
| mul-2048-2048 | +3.94% | 10/10 | different | `__asm_bn_mul8` | same words |
| rem-1024-992 | +3.76% | 9/10 | different | `__asm_bn_submul_from_1` | same words |
| mul-1344-1344 | +3.75% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| pow5-4096-4096 | +3.71% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| div-16384-8192 | +3.67% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| append | +3.61% | 6/10 | different | `_w_strbuf_try_fill` | different |
| mul-1472-1472 | +3.51% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-4096-4096 | +3.49% | 10/10 | different | `__asm_bn_mul8` | same words |
| div-4096-2048 | +3.33% | 9/10 | different | `__asm_bn_addmul_1` | same words |
| div-4096-63 | +3.31% | 10/10 | different | `__bdiv_normalized_words` | same words |
| append-24 | +3.21% | 12/20 | different | `_w_strbuf_try_fill` | different |
| parse-16384-16384 | +3.07% | 9/10 | different | `__asm_bn_mul_1` | same words |
| mul-16384-16384 | +3.07% | 10/10 | different | `__asm_bn_mul8` | same words |
| format-4096-4096 | +3.03% | 10/10 | different | `__asm_bn_mul_1` | same words |
| sub-16384-16384 | +3.01% | 10/10 | different | `__asm_bn_sub_blocks` | same words |
| pow5-16384-16384 | +2.76% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| mul-1536-1536 | +2.65% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| shl-16384-16384 | +2.62% | 8/10 | different | `__asm_bn_shl_groups` | same words |
| square-32768-32768 | +2.61% | 9/10 | different | `__asm_bn_addmul_2s` | same words |
| sub-65536-65536 | +2.58% | 6/10 | different | `__asm_bn_sub_blocks` | same words |
| parse-1024-1024 | +2.55% | 10/10 | different | `__asm_bn_mul_1` | same words |
| square-16384-16384 | +2.55% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| rem-16384-8192 | +2.51% | 10/10 | different | `__asm_bn_mul8` | same words |
| square-4096-4096 | +2.47% | 10/10 | different | `__asm_bn_addmul_2s` | same words |
| pair-6 | +2.41% | 11/20 | different | `_w_strbuf_try_fill` | different |
| mul-8192-8192 | +2.29% | 8/10 | different | `__asm_bn_mul8` | same words |
| xor-4096-4096 | +2.23% | 10/10 | different | `__asm_bn_bitwise` | same words |
| format-16384-16384 | +2.19% | 9/10 | different | `__asm_bn_mul_blocks8` | same words |
| add-65536-65536 | +2.17% | 6/10 | different | `__asm_bn_add_blocks` | same words |
| mul-1280-1280 | +2.12% | 10/10 | different | `__asm_bn_mul_blocks8` | same words |
| add-4096-4096 | +1.97% | 10/10 | different | `__asm_bn_add_blocks` | same words |
| append-23 | +1.92% | 11/20 | different | `_w_strbuf_try_fill` | different |
| rem-4096-4064 | +1.83% | 9/10 | different | `__asm_bn_submul_from_1` | same words |
| mul-65536-65536 | +1.69% | 6/10 | different | `__asm_bn_mul8` | same words |
| rem-65536-32768 | +1.66% | 6/10 | different | `__asm_bn_mul8` | same words |
| fib | +1.61% | 10/10 | different | `_w_bigint_add_dest` | different |
| format-65536-65536 | +1.60% | 6/10 | different | `__asm_bn_mul_blocks8` | same words |
| rem-4096-63 | +1.44% | 10/10 | different | `__bdiv_fold_words` | same words |
| rem-4096-2048 | +1.32% | 8/10 | different | `__asm_bn_addmul_1` | same words |
| add-16384-16384 | +1.19% | 8/10 | different | `__asm_bn_add_blocks` | same words |
| square-8192-8192 | +1.18% | 6/10 | different | `__asm_bn_addmul_2s` | same words |
| pair-5 | +1.15% | 10/20 | different | `_w_strbuf_try_fill` | different |
| rem-16384-16352 | +1.11% | 8/10 | different | `_w:big_ops` | different |
| div-16384-63 | +1.07% | 10/10 | different | `__bdiv_normalized_words` | same words |
| xor-65536-65536 | +0.95% | 7/10 | different | `__asm_bn_bitwise` | same words |
| xor-256-256 | +0.86% | 6/10 | different | `_w_bigint_alloc_hot4_raw` | different |
| pow5-1024-1024 | +0.85% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| mul-4096-1024 | +0.74% | 8/10 | different | `__asm_bn_mul_blocks8` | same words |
| pair-24 | +0.64% | 11/20 | different | `_w_strbuf_try_fill` | different |
| float | +0.61% | 8/10 | different | `_w:other` | different |
| shl-65536-65536 | +0.40% | 6/10 | different | `__asm_bn_shl_groups` | same words |
| call | +0.25% | 12/20 | different | `_w:measure` | different |
| read-4096-4096 | +0.23% | 6/10 | different | `_w:big_ops` | different |
| xor-16384-16384 | +0.20% | 5/10 | different | `__asm_bn_bitwise` | same words |
| sparse | +0.19% | 11/20 | different | `_w:measure` | different |
| factorial | +0.14% | 5/10 | different | `_w:other` | different |
| read-16384-16384 | +0.13% | 5/10 | different | `_w:big_ops` | different |
| mul-4096-63 | +0.12% | 5/10 | different | `__asm_bn_mul_1` | same words |
| float_fma | +0.11% | 7/10 | different | `_w:other` | different |
| bits | +0.05% | 7/10 | different | `_w:other` | different |
