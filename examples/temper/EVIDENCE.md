# Temper · measurements and research notes

The film uses local results from an Apple M3 Max with macOS 27.3.1.
Tungsten programs were compiled with the clang backend and `--release`.
[Versions](capture/versions.txt) records the other tools. Tests ran on a
working computer. The short runs, shared caches, scheduling, thermal state
and the choice of implementations all affect the numbers.

## 00:08 · Units and models

The [energy](capture/energy.w), [distance](capture/trip.w) and [invalid
sum](capture/mismatch.w) examples have saved output beside them. The
[local Qwen4 35B-A3B interview](capture/opinion.json) includes the exact
prompt, settings and full response. Its concern about rounding is an
opinion on the examples it saw. Codex's line about physics, light and
strings is the editor's own observation while making this film. Neither
model ran an independent performance evaluation.

## 00:34 · Four loops, two sizes

I compared the tuned sources in [bench](bench) with the original
[Tungsten ports](bench/base) and pinned
[Blood and C kernels](https://github.com/anomalyco/blood-benchmarks/tree/0e90979cd3e180ba52350dc0aea21c9154237f90/benches/clbg-kernels).
[The harness](bench/race.rb) requires identical stdout and status from
all five executables at each size, including every PBM byte. It rotates
the order of nine timed launches per case. Times include startup and exit.
Each number below is a median in milliseconds. For Blood 0.0.23 I used
the better median of release and release with ThinLTO on each row.
Mandelbrot uses Tungsten strict math and C with FP contraction disabled.

| Kernel | Input | Original T | Tuned T | Blood | Blood time / tuned T |
| --- | ---: | ---: | ---: | ---: | ---: |
| N-body | 500,000 | 18.665 | 18.136 | 14.781 | 0.82× |
| N-body | 5,000,000 | 155.142 | 150.334 | 122.320 | 0.81× |
| Spectral norm | 1,000 | 30.319 | 20.659 | 29.452 | 1.43× |
| Spectral norm | 2,500 | 169.797 | 109.713 | 168.414 | 1.54× |
| Fannkuch redux | 9 | 19.187 | 7.945 | 16.083 | 2.02× |
| Fannkuch redux | 10 | 181.065 | 56.877 | 152.173 | 2.68× |
| Mandelbrot | 1,000 | 49.268 | 17.533 | 48.957 | 2.79× |
| Mandelbrot | 4,000 | 720.994 | 207.817 | 717.683 | 3.45× |

The geometric means of those four ratios are **1.60× small** and
**1.84× large**. Blood wins N-body at both sizes. The
[raw observations](capture/loops.json) also include the C reference.

All four are single-threaded. The improvements are in the programs.
[N-body](bench/optimize.rb) unrolls all ten pairs for the fixed five-body
system. [Spectral norm](bench/spectral_norm.w) caches the matrix and streams
rows for both passes, trading about 50 MB at n = 2,500 for fewer divisions.
[Fannkuch](bench/fannkuch_redux.w) packs positions into four-bit fields and
reverses prefixes with a byte swap and masks. [Mandelbrot](bench/mandelbrot.w)
rejects points inside the main cardioid or period-two bulb before iteration.
These are different algorithms or data layouts from the stock entries.
The ratios depend on that choice.

### Later N-body run for Parallax

The original timings above belong to the earlier cut. The [revised generator](bench/optimize.rb)
writes explicit multiply-add expressions, keeping all ten pairs and their order.
It also emits a standalone kernel for [the suite](../../benchmarks/suite/nbody.w),
which keeps its own distance and impulse arithmetic.

| Steps | Previous Tungsten | Revised Tungsten | Blood ThinLTO |
| ---: | ---: | ---: | ---: |
| 500,000 | 19.083 ms | 15.131 ms | 15.879 ms |
| 5,000,000 | 153.045 ms | 113.539 ms | 124.970 ms |

These [15-run medians](capture/nbody-release.json) include launch time on the
same M3 Max. Separately, the suite's internal timer fell from 15.477 to
11.565 ms at 500,000 steps over 31 runs, retaining the printed energy
`-0.1690965666661649`. All Tungsten timings used `--release` with clang.

The Parallax edit uses the [nine-run comparison](capture/nbody.json) with
both Blood builds, consistent with the original loop protocol. Run
`ruby bench/optimize.rb --check` to verify the generated files. After
building the release programs, `ruby bench/nbody_race.rb --check` compares
the printed energies at nine step counts. Omit `--check` to refresh the two
N-body timings while preserving the original capture.

## 00:40 · Integer arithmetic

[Raw timings](capture/big.json) and [harness](bench/big.rb). Inputs are
3 raised to floor(1000k/1585) and 7 raised to floor(1000k/2808). The sizes
are approximate. Each trial subtracts the time of a single product from
the time of N+1 products and divides by N to estimate the incremental cost.
Different repeat counts keep the slow cases practical. Five trials per size,
with the median shown below, in milliseconds per multiplication.

| Target bits per operand | Tungsten, parallel | GMP 6.3.0, one core | Blood, one core |
| ---: | ---: | ---: | ---: |
| 100,000 | 0.074 | 0.115 | 0.394 |
| 1,000,000 | 0.594 | 1.574 | 14.808 |
| 8,000,000 | 4.971 | 14.790 | 406.657 |

The 81.8× figure includes Tungsten's automatic parallelism. Timed binaries
consume the result via its bit length. In a separate [decimal check](bench/check-products.rb)
Tungsten, GMP and Blood each printed the complete product at all three sizes.
Every digit matched Ruby's Integer, including [all 4,815,869 digits of the
largest product](capture/products.json). The zoom uses the actual decimal
expansion of 2^136279841 − 1 from the original trailer capture.

## 00:54 · Satori and UnstableMaths

The [Gauss proof](capture/gauss.sat) defines triangular numbers recursively.
[The proof output](capture/gauss.out) records the arithmetic and ring oracles
used by `auto`. The animation shows why two copies fit an n by n+1 rectangle.

The following is a snapshot of the local UnstableMaths research index
as of 12 December 2026. Those sources live on the network volume. The
inventory lists **748 manuscripts in 379 active families**, plus 375
individual explorers. These are counts of research artifacts. The project
tracks partial and negative results as well as completed arguments.

- **Borsuk, family 156.** For the nine-dimensional projector set X, a checked
  obstruction rules out ten labels. An exact eleven-cell cover supplies the
  upper bound, so b(X) = 11. The three-line Satori formulation delegates the
  obstruction to a SAT certificate checked by the kernel. The project reports
  about four seconds for the LRAT check. This is a result about that set.
- **Saxl tensor squares, family 205.**
  The compact source gives positive multiplicity for all 60,490 deficit-two
  targets in degrees 24 through 200.
- **Foulkes, family 210.**
  The two-row comparison covers 120 composite powers from 81 through 226.
  Together with the prime cases it gives the third-part-two classification
  for 10 ≤ a ≤ 226 and every b > a. The unrestricted question remains open.

These research results are summaries of the project records. The film
does not independently rerun the full research archive.

## 01:08 · Matrix multiplication

For 10 × 16 by 16 × 17 over GF(2), one verified construction uses 1,694
scalar multiplications, 1,026 fewer than the usual 2,720. This is one of
[186 block constructions](../../benchmarks/matmul/metaflip/BLOCK_COMPOSITION_RECORDS.md)
with an [independent coefficient audit](../../benchmarks/matmul/metaflip/block_composition_independent_audit.tsv).
These are counts of multiplications only. Additions and memory traffic can
change the ranking of actual runtimes.

The [September MetaFlip search and prior-art audit](../../bits/tungsten-metaflip/tools/RECORD-HUNT-2026-09-26.md)
reported 795 shapes ahead of the four reference tables. Literature and
composition checks superseded 87 and matched another 112, leaving **596
candidate improvements**. The audit is incomplete. Exactness, novelty and
optimality are different questions here.

## 01:14 · HTTP/1.1

[Logs for every trial](capture/http.json) and [harness](bench/http.rb).
Tungsten Hammer used its default native C engine, two workers, 32 persistent
loopback connections, one outstanding request per socket and no TLS. One
second of warm-up preceded three three-second trials. Each server had to
return 200 and the same 12-byte body. The figures are median requests/s.

| Server | Hammer |
| --- | ---: |
| Forge max handler | 187,610 |
| Bun | 186,590 |
| Deno | 182,520 |
| Rust std | 166,400 |
| Go net/http | 158,380 |
| Node.js | 135,430 |
| Forge router | 106,490 |

With the same connections and two threads, wrk measured **186,148** on the
fast handler. The gap between that handler and Bun is small. The
[fast path](bench/forge_max.w) mirrors the four-worker `Socket.serve_http`
handler from the Forge command. The [router](bench/forge.w) exercises the
Forge bit. [Rust](bench/hello.rs) is a small GET-only thread-per-connection
fixture. [Go](bench/hello.go) uses net/http. [Bun, Deno and Node](bench/hello.js)
use their own built-in servers. These handlers have different scheduling,
response headers and protocol coverage. The test measures the whole local
client/server pair, with no attempt to rank programming languages.

## 01:22 · Three Unix ports

[Observations](capture/ports.json) and [tests](bench/ports.rb). All use
regular files and the C locale. The fixtures cover 96 comparisons of output
and status, followed by a check of each timed fixture. The larger files
contain 262,144 lines and 17,036,608 bytes each. Eleven process launches,
median elapsed milliseconds, warm filesystem cache.

| Operation | macOS | Tungsten | Ratio |
| --- | ---: | ---: | ---: |
| grep -Fc, fixed phrase | 107.324 | 8.583 | 12.50× |
| diff -q, equal | 8.835 | 5.438 | 1.62× |
| diff -q, change at 75% | 6.685 | 4.474 | 1.49× |
| wc -l | 17.389 | 4.575 | 3.80× |

[grep](bench/grep.w) counts lines containing a single nonempty literal,
using a skip table. [diff](bench/diff.w) tests file equality and prints
the brief diagnostic. [wc](bench/wc.w) counts LF bytes eight at a time.
Each implements only the named operation. The options are implicit.
They take paths, with the search string first for grep.

## 01:44 · Encoding

[Commands and samples](capture/video.json), [quality check](capture/video-quality.log)
and [harness](bench/encode.rb). Six 3840 × 2160 RGBA frames of the filament
from the earlier cut repeated to 120 frames at 60 fps. Both paths target
100 Mb/s HEVC Main 10, BT.709, GOP 48, on the same VideoToolbox hardware.
One warm-up and five measured runs include startup, input, colour conversion,
encoding and MP4 finalization. Tungsten reads the mapped frames directly.

| Encoder path | Median frames/s |
| --- | ---: |
| Tungsten | 84.95 |
| FFmpeg 9.1, fast bilinear | 83.96 |
| FFmpeg 9.1, default scaling | 83.37 |

The 1.2% lead over the faster FFmpeg setting is within overlapping timing
ranges. First-cycle SSIM against the reference was 0.991174 for Tungsten and
0.992357 for FFmpeg with default scaling. The outputs differ in size and
quality. This one test cannot establish a general speed or quality lead.

The [media bridge](../../core/runtime/bridges_quartz_media.w) now uses the
actual mapping layout and packs RGB into three 16-bit lanes for the left-sited
4:2:0 chroma filter. Adjacent outputs reuse a column. The old mapping path
failed before producing a valid time, so there is no speedup claim against
that build. The [focused suite](capture/media.log) passed 50 checks.
[Clean HEAD](capture/baseline.log) and [the isolated patch](capture/after.log)
both reported matching stage 1 and stage 2 LLVM IR.

## Refresh the measurements

Run from this directory on an idle Mac. These commands replace the relevant
captures. The build expects a local Blood compiler with its standard store,
Homebrew GMP, Go, Rust and the regular Tungsten checkout. For HTTP, install
the named runtimes, Hammer and wrk. The FFmpeg race uses the VideoToolbox
build. The final edit retimes the opening, so this command takes a fresh
six-frame sample of the same filament scene.

```sh
./bench/build.sh
ruby bench/race.rb
ruby bench/big.rb
ruby bench/check-products.rb
ruby bench/ports.rb
ruby bench/http.rb
FILM_SCALE=2 work/film frames "$PWD/work/pixels.rgba" 3.3 3.4
ruby bench/encode.rb
ruby bench/labels.rb
```

The optional [model interview](bench/opinion.rb) needs the indicated Qwen
model in the local Ollama library. A new answer requires re-editing the
quotation. Review the program labels, hardware, sizes and comparative prose
before rendering a new set of numbers.
