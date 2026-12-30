# Sensitivity to the input integers

Each sample uses a different divisor and four dividends. The digits are the number of corrections needed for each high-word quotient estimate in order. A ratio above one favors the new Cinder build. Each cell is the median of 12 paired before / after ratios from the [raw data](seeds.csv).

| Sample | 512 / 480 corrections | 512 % 480 | 512 / 480 | 4,096 / 4,064 corrections | 4,096 % 4,064 |
|---:|:---:|---:|---:|:---:|---:|
| 0 | `2112` | 1.632× | 2.112× | `2222` | 0.947× |
| 1 | `2222` | 1.064× | 0.984× | `0001` | 1.025× |
| 2 | `0111` | 1.311× | 1.399× | `0000` | 1.010× |
| 3 | `0011` | 1.689× | 1.910× | `0111` | 0.966× |
| 4 | `3213` | 1.569× | 1.608× | `1111` | 0.949× |
| 5 | `2212` | 1.299× | 1.527× | `2222` | 0.944× |
| 6 | `0000` | 1.066× | 0.999× | `1001` | 1.161× |
| 7 | `2323` | 1.580× | 1.054× | `1111` | 0.948× |
| 8 | `0000` | 1.067× | 0.999× | `3233` | 1.051× |
| 9 | `3333` | 1.066× | 0.989× | `1011` | 0.983× |
| 10 | `0101` | 1.557× | 1.004× | `1211` | 1.044× |
| 11 | `2221` | 1.332× | 1.524× | `1011` | 0.973× |
| 12 | `2221` | 1.324× | 1.528× | `1011` | 0.976× |
| 13 | `3222` | 1.330× | 1.558× | `1111` | 0.956× |
| 14 | `2122` | 1.326× | 1.547× | `1110` | 0.975× |
| 15 | `2221` | 1.321× | 1.527× | `0000` | 0.997× |
| **Median** | | **1.325×** | **1.526×** | | **0.975×** |

For a dividend width of *n* bits, the Ruby input generator uses seed `107 + n + sample`. It sets the upper two bits of each dividend to `11` and the upper two of the odd divisor to `10`. For each dividend, divide its leading limb by the leading limb of the divisor using integer division. Subtract the exact quotient to obtain the correction count. The leading limbs come from shifting both operands right by *n* − 64 bits. Sample zero uses the standard inputs.
