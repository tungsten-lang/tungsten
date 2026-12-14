# Traveler tail/head overlap benchmark

`traveler_overlap.w` constructs 64 synthetic paths of 80 vertex IDs from overlapping windows of a deterministic 1,024-ID stream. It computes the longest suffix/prefix overlap for all 4,096 ordered traveler pairs and repeats the matrix 12 times. All three methods produced digest `441125848` and total overlap length `248088`.

| Method | Median CPU seconds across three runs |
| --- | ---: |
| Direct comparison of every length | 0.06 |
| KMP on every pair | 0.11 |
| One Aho–Corasick index for all path heads | 0.01 |

The KMP call preprocesses its pattern for each pair. The Aho–Corasick index is built once per repeated matrix. Times are native `--release` builds on this machine and include construction. These finite timings show that a shared index helps this overlapping batch. They do not establish an improvement to DETOUR's search complexity or a safe traveler merge rule.

From the repository root, run

```sh
bin/tungsten -o build/traveler_overlap --release benchmarks/pattern_search/traveler_overlap.w
for mode in 0 1 2; do
  echo "$mode" > build/pattern_search_mode
  /usr/bin/time -p build/traveler_overlap
done
```
