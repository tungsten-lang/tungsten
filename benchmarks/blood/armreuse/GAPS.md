# Every positive Cinder gap

[Analysis](ASSEMBLY.md) · [Linked words and disassembly](instructions.txt) · [Hashes and counts](symbols.csv) · [All cases](regions.csv) · [Stack samples](profiles.csv)

Of 146 main pairs, 111 have a positive median Cinder overhead relative to Clang.
In 74 of those cases the entire selected function has the same machine words.
The table includes sub-percent differences. The win count for Clang is the number
of strictly slower Cinder measurements over rounds with positive Clang times.
A split count offers little evidence that one implementation is consistently faster.
[Additional control comparisons](MEASUREMENTS.md#control-comparisons) cover
the repeat runs, other switch spacings, increment batches and reused buffers.

The two site columns are offsets within the caller, in hexadecimal. Use them
with the suite and backend in [the disassembly](instructions.txt). The word
comparison covers the selected function in full after trimming trailing padding.
Evidence states whether that function appeared in the final profiles, only in a
pilot, or was chosen by static analysis.
For a side with no samples we also use [earlier profiles](profiles-before.csv)
and [the first pilot](profiles-initial.csv) to guide selection, then inspect the final linked code. For short runs without
profiles the function comes from the static call path.
For each side the sample count includes all sampled main-thread frames after
subtracting child weights. An exact code match still allows different layout,
different paths through a function and different callers.

| Case | Cinder overhead | Clang wins | Samples C / Clang | Cinder site | Clang site | Compared function | Same words | Evidence |
|---|---:|---:|---:|---|---|---|---|---|
| [callback](ASSEMBLY.md#short-runs) | 69.11% | 19/20 | 0 / 0 | 0xa8c | 0x2e8 | `_w:callback_loop [23d143c4]` | no | static |
| [lcg](ASSEMBLY.md#short-runs) | 50.60% | 8/8 | 0 / 0 | 0x88 | 0x9c | `_w_iterate_affine_i64` | no | static |
| [inline](ASSEMBLY.md#short-runs) | 50.00% | 17/20 | 0 / 0 | 0x98 | 0x11c | `_w_iterate_affine_i64` | no | static |
| [div-16384-16352](ASSEMBLY.md#division) | 25.13% | 10/10 | 163 / 120 | 0x28d0 | 0x1bd8 | `__bigint_div_equal_raw` | no | final |
| [div-4096-4064](ASSEMBLY.md#division) | 18.83% | 10/10 | 166 / 127 | 0x28d0 | 0x1bd8 | `__bigint_div_equal_raw` | no | final |
| [shl-256-256](ASSEMBLY.md#limbs) | 18.58% | 10/10 | 164 / 126 | 0x34f0 | 0x2ffc | `_w_bigint_shl_limb` | no | final |
| [alternating](ASSEMBLY.md#calls) | 16.45% | 20/20 | 460 / 389 | 0xb44 | 0x860 | `_w:receiver_loop` | no | final |
| [format-1024-1024](ASSEMBLY.md#decimal) | 15.88% | 10/10 | 0 / 132 | 0x44a8 | 0x2638 | `__asm_bn_mul_blocks8` | yes | final |
| [parse-256-256](ASSEMBLY.md#decimal) | 14.51% | 10/10 | 0 / 0 | 0x3d5c | 0x232c | `__bi_dec_parse_small` | no | pilot |
| [idiv](ASSEMBLY.md#short-runs) | 14.43% | 7/10 | 0 / 0 | 0x168 | 0x234 | `_w_try_iterate_indexed_mod` | no | static |
| [pow5-256-256](ASSEMBLY.md#products) | 14.29% | 10/10 | 0 / 0 | 0x3928 | 0x328c | `__asm_bn_mul4` | yes | pilot |
| [rem-1024-512](ASSEMBLY.md#division) | 14.07% | 10/10 | 0 / 0 | 0x2db8 | 0x2030 | `__asm_bn_mul_blocks8` | yes | pilot |
| [rem-1024-63](ASSEMBLY.md#division) | 13.33% | 10/10 | 169 / 0 | 0x2db8 | 0x2030 | `__bdiv_fold_words` | yes | final |
| [square-1216-1216](ASSEMBLY.md#products) | 13.25% | 10/10 | 165 / 135 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [div-1024-992](ASSEMBLY.md#division) | 12.89% | 10/10 | 0 / 23 | 0x28d0 | 0x1bd8 | `__bigint_div_equal_raw` | no | final |
| [sub-1024-1024](ASSEMBLY.md#limbs) | 12.85% | 9/10 | 159 / 138 | 0x10c0 | 0x10d0 | `_w:BigInt#-__ovl_BigInt` | no | final |
| [mul-1024-256](ASSEMBLY.md#products) | 12.55% | 10/10 | 163 / 138 | 0x15a8 | 0x8a0 | `__asm_bn_mul4` | yes | final |
| [shl-1024-1024](ASSEMBLY.md#limbs) | 11.92% | 9/10 | 167 / 141 | 0x34f0 | 0x2ffc | `__asm_bn_shl_groups` | yes | final |
| [add-256-256](ASSEMBLY.md#limbs) | 11.60% | 10/10 | 0 / 139 | 0xbd8 | 0xcd8 | `_w:BigInt#+__ovl_BigInt` | no | final |
| [closed](ASSEMBLY.md#calls) | 11.24% | 20/20 | 173 / 146 | 0x120 | 0x270 | `_w:measure` | no | final |
| [shl-4096-4096](ASSEMBLY.md#limbs) | 10.99% | 10/10 | 0 / 0 | 0x34f0 | 0x2ffc | `__asm_bn_shl_groups` | yes | pilot |
| [rem-65536-32768](ASSEMBLY.md#division) | 10.26% | 10/10 | 0 / 0 | 0x2db8 | 0x2030 | `__asm_bn_mul8` | yes | pilot |
| [div-1024-63](ASSEMBLY.md#division) | 9.28% | 10/10 | 0 / 145 | 0x28d0 | 0x1bd8 | `__bdiv_normalized_words` | yes | final |
| [append-6](ASSEMBLY.md#literals) | 8.57% | 16/20 | 0 / 0 | 0x2d8 | 0x11c | `_w_strbuf_try_fill` | no | static |
| [append-24](ASSEMBLY.md#literals) | 8.33% | 13/20 | 0 / 0 | 0x500 | 0x240 | `_w_strbuf_try_fill` | no | static |
| [format-256-256](ASSEMBLY.md#decimal) | 8.32% | 10/10 | 168 / 150 | 0x44a8 | 0x2638 | `__bi_dec_write_tail` | no | final |
| [sub-256-256](ASSEMBLY.md#limbs) | 8.25% | 10/10 | 0 / 143 | 0x10c0 | 0x10d0 | `_w:BigInt#-__ovl_BigInt` | no | final |
| [mul-32768-32768](ASSEMBLY.md#products) | 8.03% | 9/10 | 0 / 0 | 0x15a8 | 0x8a0 | `_w:big_ops` | no | static |
| [append](ASSEMBLY.md#literals) | 7.97% | 7/10 | 0 / 0 | 0x17ac | 0x1a48 | `_w_strbuf_try_fill` | no | static |
| [format-4096-4096](ASSEMBLY.md#decimal) | 7.97% | 10/10 | 230 / 0 | 0x44a8 | 0x2638 | `__asm_bn_mul_1` | yes | final |
| [mono](ASSEMBLY.md#calls) | 7.89% | 20/20 | 388 / 355 | 0xb04 | 0x80c | `_w:receiver_loop` | no | final |
| [square-256-256](ASSEMBLY.md#products) | 7.40% | 10/10 | 0 / 0 | 0x1780 | 0x15b4 | `__bigint_sqr4_exact` | yes | pilot |
| [mul-1664-1664](ASSEMBLY.md#products) | 6.99% | 10/10 | 165 / 145 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [add-1024-1024](ASSEMBLY.md#limbs) | 6.93% | 10/10 | 0 / 0 | 0xbd8 | 0xcd8 | `_w:big_ops` | no | static |
| [pair-6](ASSEMBLY.md#literals) | 6.83% | 13/20 | 0 / 0 | 0x3cc | 0x130 | `_w_strbuf_try_fill` | no | static |
| [rem-256-128](ASSEMBLY.md#division) | 6.61% | 10/10 | 0 / 0 | 0x2db8 | 0x2030 | `__bigint_mod_42_exact` | yes | pilot |
| [mul-1600-1600](ASSEMBLY.md#products) | 6.58% | 10/10 | 167 / 0 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [pair-10](ASSEMBLY.md#literals) | 6.40% | 13/20 | 0 / 0 | 0x4dc | 0x24c | `_w_strbuf_try_fill` | no | static |
| [xor-256-256](ASSEMBLY.md#limbs) | 6.39% | 10/10 | 0 / 151 | 0x32a8 | 0x2b88 | `_w_bigint_alloc_hot4_raw` | no | final |
| [square-1280-1280](ASSEMBLY.md#products) | 6.39% | 10/10 | 267 / 0 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [div-256-128](ASSEMBLY.md#division) | 6.35% | 10/10 | 160 / 0 | 0x28d0 | 0x1bd8 | `__bigint_div_42_exact` | yes | final |
| [square-1024-1024](ASSEMBLY.md#products) | 5.98% | 10/10 | 0 / 0 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | pilot |
| [rem-1024-992](ASSEMBLY.md#division) | 5.77% | 10/10 | 0 / 153 | 0x2db8 | 0x2030 | `__asm_bn_submul_from_1` | yes | final |
| [square-2048-2048](ASSEMBLY.md#products) | 5.50% | 10/10 | 63 / 0 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [rem-4096-4064](ASSEMBLY.md#division) | 5.30% | 10/10 | 62 / 0 | 0x2db8 | 0x2030 | `__asm_bn_submul_from_1` | yes | final |
| [mul-1984-1984](ASSEMBLY.md#products) | 4.98% | 10/10 | 167 / 0 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | final |
| [shl-16384-16384](ASSEMBLY.md#limbs) | 4.93% | 8/10 | 164 / 158 | 0x34f0 | 0x2ffc | `__asm_bn_shl_groups` | yes | final |
| [pow5-4096-4096](ASSEMBLY.md#products) | 4.91% | 10/10 | 0 / 0 | 0x3928 | 0x328c | `__asm_bn_addmul_2s` | yes | pilot |
| [mul-1728-1728](ASSEMBLY.md#products) | 4.86% | 10/10 | 164 / 152 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [mul-1856-1856](ASSEMBLY.md#products) | 4.84% | 8/10 | 165 / 151 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [div-4096-63](ASSEMBLY.md#division) | 4.82% | 10/10 | 162 / 154 | 0x28d0 | 0x1bd8 | `__bdiv_normalized_words` | yes | final |
| [parse-4096-4096](ASSEMBLY.md#decimal) | 4.71% | 10/10 | 0 / 0 | 0x3d5c | 0x232c | `__asm_bn_mul_1` | yes | pilot |
| [xor-4096-4096](ASSEMBLY.md#limbs) | 4.56% | 9/10 | 0 / 0 | 0x32a8 | 0x2b88 | `__asm_bn_bitwise` | yes | pilot |
| [mul-1920-1920](ASSEMBLY.md#products) | 4.50% | 9/10 | 0 / 157 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [square-1344-1344](ASSEMBLY.md#products) | 4.28% | 10/10 | 0 / 149 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [sub-4096-4096](ASSEMBLY.md#limbs) | 4.20% | 9/10 | 0 / 0 | 0x10c0 | 0x10d0 | `__asm_bn_sub_blocks` | yes | pilot |
| [mul-1024-1024](ASSEMBLY.md#products) | 4.00% | 10/10 | 167 / 149 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | final |
| [mul-1792-1792](ASSEMBLY.md#products) | 3.98% | 10/10 | 164 / 155 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [div-4096-2048](ASSEMBLY.md#division) | 3.88% | 10/10 | 0 / 0 | 0x28d0 | 0x1bd8 | `__asm_bn_addmul_1` | yes | pilot |
| [parse-1024-1024](ASSEMBLY.md#decimal) | 3.85% | 9/10 | 161 / 156 | 0x3d5c | 0x232c | `__asm_bn_mul_1` | yes | final |
| [mul-1408-1408](ASSEMBLY.md#products) | 3.71% | 10/10 | 168 / 148 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [mul-1216-1216](ASSEMBLY.md#products) | 3.58% | 9/10 | 0 / 153 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [mul-4096-4096](ASSEMBLY.md#products) | 3.31% | 9/10 | 0 / 0 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | pilot |
| [mul-1472-1472](ASSEMBLY.md#products) | 3.28% | 8/10 | 163 / 156 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [pair-5](ASSEMBLY.md#literals) | 3.27% | 13/20 | 0 / 0 | 0x2dc | 0x2ec | `_w_strbuf_try_fill` | no | static |
| [div-16384-8192](ASSEMBLY.md#division) | 3.15% | 10/10 | 0 / 239 | 0x28d0 | 0x1bd8 | `__asm_bn_mul_blocks8` | yes | final |
| [parse-16384-16384](ASSEMBLY.md#decimal) | 3.12% | 9/10 | 169 / 0 | 0x3d5c | 0x232c | `__asm_bn_mul_1` | yes | final |
| [rem-16384-8192](ASSEMBLY.md#division) | 3.07% | 8/10 | 0 / 156 | 0x2db8 | 0x2030 | `__asm_bn_mul8` | yes | final |
| [mul-8192-8192](ASSEMBLY.md#products) | 2.86% | 8/10 | 0 / 157 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | final |
| [pow5-16384-16384](ASSEMBLY.md#products) | 2.76% | 9/10 | 0 / 147 | 0x3928 | 0x328c | `__asm_bn_addmul_2s` | yes | final |
| [mul-16384-4096](ASSEMBLY.md#products) | 2.70% | 9/10 | 0 / 155 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | final |
| [rem-4096-2048](ASSEMBLY.md#division) | 2.51% | 8/10 | 0 / 0 | 0x2db8 | 0x2030 | `__asm_bn_addmul_1` | yes | pilot |
| [format-16384-16384](ASSEMBLY.md#decimal) | 2.50% | 10/10 | 164 / 0 | 0x44a8 | 0x2638 | `__asm_bn_mul_blocks8` | yes | final |
| [square-4096-4096](ASSEMBLY.md#products) | 2.44% | 7/10 | 161 / 158 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [mul-1344-1344](ASSEMBLY.md#products) | 2.36% | 7/10 | 5 / 173 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [parse-65536-65536](ASSEMBLY.md#decimal) | 2.30% | 9/10 | 0 / 0 | 0x3d5c | 0x232c | `_w:big_ops` | no | static |
| [scan](ASSEMBLY.md#other-loops) | 2.19% | 6/10 | 0 / 0 | 0x9d8 | 0x7f4 | `_w_array_range_bit_sum` | no | static |
| [mul-16384-16384](ASSEMBLY.md#products) | 2.18% | 9/10 | 139 / 158 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | final |
| [square-8192-8192](ASSEMBLY.md#products) | 2.17% | 6/10 | 165 / 0 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [fib](ASSEMBLY.md#limbs) | 2.13% | 8/10 | 0 / 0 | 0x189c | 0x1538 | `_w_bigint_add_dest` | no | static |
| [square-16384-16384](ASSEMBLY.md#products) | 2.10% | 8/10 | 0 / 159 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [sub-16384-16384](ASSEMBLY.md#limbs) | 2.00% | 7/10 | 0 / 157 | 0x10c0 | 0x10d0 | `__asm_bn_sub_blocks` | yes | final |
| [mul-1024-63](ASSEMBLY.md#products) | 2.00% | 9/10 | 162 / 163 | 0x15a8 | 0x8a0 | `__asm_bn_mul_1` | yes | final |
| [shl-65536-65536](ASSEMBLY.md#limbs) | 1.96% | 7/10 | 164 / 161 | 0x34f0 | 0x2ffc | `__asm_bn_shl_groups` | yes | final |
| [rem-16384-16352](ASSEMBLY.md#division) | 1.86% | 10/10 | 0 / 0 | 0x2db8 | 0x2030 | `_w:big_ops` | no | static |
| [add-16384-16384](ASSEMBLY.md#limbs) | 1.85% | 7/10 | 0 / 164 | 0xbd8 | 0xcd8 | `__asm_bn_add_blocks` | yes | final |
| [rem-16384-63](ASSEMBLY.md#division) | 1.82% | 9/10 | 0 / 0 | 0x2db8 | 0x2030 | `__bdiv_fold_words` | yes | pilot |
| [format-65536-65536](ASSEMBLY.md#decimal) | 1.77% | 7/10 | 0 / 0 | 0x44a8 | 0x2638 | `__asm_bn_mul_blocks8` | yes | pilot |
| [mul-1280-1280](ASSEMBLY.md#products) | 1.75% | 8/10 | 164 / 157 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [square-32768-32768](ASSEMBLY.md#products) | 1.61% | 9/10 | 38 / 0 | 0x1780 | 0x15b4 | `__asm_bn_addmul_2s` | yes | final |
| [div-16384-63](ASSEMBLY.md#division) | 1.59% | 9/10 | 157 / 161 | 0x28d0 | 0x1bd8 | `__bdiv_normalized_words` | yes | final |
| [div-65536-32768](ASSEMBLY.md#division) | 1.54% | 5/10 | 0 / 0 | 0x28d0 | 0x1bd8 | `__asm_bn_mul8` | yes | pilot |
| [xor-16384-16384](ASSEMBLY.md#limbs) | 1.51% | 8/10 | 165 / 161 | 0x32a8 | 0x2b88 | `__asm_bn_bitwise` | yes | final |
| [pair-24](ASSEMBLY.md#literals) | 1.32% | 10/20 | 0 / 0 | 0x6fc | 0x29c | `_w_strbuf_try_fill` | no | static |
| [mul-4096-1024](ASSEMBLY.md#products) | 1.26% | 7/10 | 168 / 168 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | final |
| [mul-2048-2048](ASSEMBLY.md#products) | 1.24% | 7/10 | 0 / 45 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | final |
| [add-4096-4096](ASSEMBLY.md#limbs) | 1.23% | 5/10 | 176 / 0 | 0xbd8 | 0xcd8 | `__asm_bn_add_blocks` | yes | final |
| [mul-4096-63](ASSEMBLY.md#products) | 1.21% | 7/10 | 0 / 0 | 0x15a8 | 0x8a0 | `__asm_bn_mul_1` | yes | pilot |
| [factorial](ASSEMBLY.md#limbs) | 1.08% | 8/10 | 0 / 0 | 0x2718 | 0x167c | `_w:other` | no | static |
| [mul-256-256](ASSEMBLY.md#products) | 0.63% | 6/10 | 164 / 0 | 0x15a8 | 0x8a0 | `__bigint_mul4_exact` | yes | final |
| [append-10](ASSEMBLY.md#literals) | 0.62% | 11/20 | 0 / 0 | 0x390 | 0x1fc | `_w_strbuf_try_fill` | no | static |
| [bits](ASSEMBLY.md#other-loops) | 0.59% | 5/10 | 89 / 86 | 0x134 | 0x1e0 | `_w:other` | no | final |
| [rem-4096-63](ASSEMBLY.md#division) | 0.58% | 5/10 | 167 / 0 | 0x2db8 | 0x2030 | `__bdiv_fold_words` | yes | final |
| [mul-1536-1536](ASSEMBLY.md#products) | 0.56% | 6/10 | 0 / 0 | 0x15a8 | 0x8a0 | `__asm_bn_mul_blocks8` | yes | static |
| [mul-16384-63](ASSEMBLY.md#products) | 0.44% | 7/10 | 163 / 164 | 0x15a8 | 0x8a0 | `__asm_bn_mul_1` | yes | final |
| [float](ASSEMBLY.md#other-loops) | 0.19% | 6/10 | 0 / 0 | 0x21c | 0x13c | `_w:other` | no | static |
| [select](ASSEMBLY.md#calls) | 0.16% | 12/20 | 175 / 177 | 0x200 | 0x5f0 | `_w:measure` | no | final |
| [float_method](ASSEMBLY.md#other-loops) | 0.07% | 6/10 | 0 / 0 | 0x2c8 | 0x308 | `_w:other` | no | static |
| [pow5-1024-1024](ASSEMBLY.md#products) | 0.04% | 5/10 | 0 / 165 | 0x3928 | 0x328c | `__asm_bn_mul_blocks8` | yes | final |
| [mul-65536-65536](ASSEMBLY.md#products) | 0.02% | 5/10 | 0 / 0 | 0x15a8 | 0x8a0 | `__asm_bn_mul8` | yes | pilot |
| [call](ASSEMBLY.md#calls) | <0.01% | 10/20 | 118 / 122 | 0xe0 | 0x188 | `_w:measure` | no | final |
