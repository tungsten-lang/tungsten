# Qwen4-35B-A3B NVFP4

Follow the [setup and CLI instructions](../../../README.md) to prepare
the checkpoint and launch the native runner. The importer honors
`OLLAMA_MODELS`. The prepared directory defaults to
`~/.cache/tungsten/qwen4-35b-a3b-nvfp4`. Set `QWEN4_DIR` to an absolute path
during preparation and inference to choose a different directory.

The index maps named tensors to symlinks into the Ollama store. Only
the packed tokenizer and index add substantial files, about 8 MiB together
for the tested checkpoint. If a different checkpoint replaces the tag,
prepare a fresh directory so the links all refer to the same revision.

## Text forward pass

[model.w](model.w) runs the 40-layer text decoder. Each block reads from
four 2,048-wide residual streams and injects the result through learned
gates. Three recurrent GatedDeltaNet layers alternate with one full
attention layer. Each feed-forward block routes to eight of 256 experts
and adds a gated shared expert. The second layer also consumes a hashed
bigram and trigram embedding.

[The Metal kernels](../../kernels/qwen4.metal) read dense MXFP8 projections
with one exponent per 32 weights. Expert and n-gram tensors use NVFP4 with
a scale per 16 weights and a global scale per expert or shard. Each token
gathers 16 n-gram rows from the memory-mapped shards. The other kernels
are shared with the Flash Next and Qwen 3.6 runners.

The chat template uses reasoning effort off and the decoder picks the
highest-scoring token. Independent requests share state only for identical
prompt prefixes. Full attention reads the populated KV prefix. The context limit
keeps the whole prefix inside the sparse indexer's selection budget.

The smoke test checks model loading, independent requests, UTF-8 input,
and recovery after an oversized prompt. It does not establish numerical
parity with Ollama at every layer.

## Prompt processing

[Ollama's MLX forward pass](https://github.com/ollama/ollama/blob/v0.40.21/mlxrunner/model/qwen4_exp/qwen4_exp.go#L194-L250)
keeps prompt rows together and submits groups of layers early during
decode. Its [expert projections](https://github.com/ollama/ollama/blob/v0.40.21/mlxrunner/model/qwen4_exp/moe.go#L117-L152)
use quantized gathers and sort assignments at 64 or more rows.

Tungsten runs each layer over up to 64 consecutive prompt tokens by
default. The [matrix kernels](../../kernels/qwen4_mm.metal) multiply
a block of activations by the transposed packed weight matrix. Each SIMD
group accumulates eight token rows by four output channels, reusing both
activations and weights. At 32 tokens or more, the two expert
projections visit the same expert's weights together. They write directly
to the original slots so the final sum stays in routing order. Each
attention query sees only its causal prefix. GatedDeltaNet updates its
state in time order and writes one final state per chunk. Only the last
row of the prompt needs the vocabulary projection.

`QWEN4_PREFILL` sets the chunk size from 1 to 128. Use `QWEN4_PREFILL=1`
for the previous token-at-a-time behavior with tuned decode kernels.
`QWEN4_SCALAR=1` also disables batching. Choose the dense projection
implementation with `QWEN4_GEMM`.

| Setting | Behavior |
| --- | --- |
| `tile` (default) | MXFP8 and BF16 rectangular tiles preserve the original FP32 reduction order. |
| `rows` | Previous [single-output-row kernels](../../kernels/qwen4_prefill.metal), useful for comparisons. |
| `mma` | Experimental 32×32 threadgroup tiles with hardware 8×8 SIMD matrix operations. FP32 addition order changes. Small projections use the exact fallback. |

### Prompt-prefix reuse

`llama serve qwen4` reuses prompt state across calls in the same process.
A single `llama run` exits after one request. Set `QWEN4_CACHE=0` to
disable the cache. Batching must be enabled for caching.

The runner matches token IDs including the template and restores the
longest complete matching snapshot. A matching fragment of a longer key
can guide placement of a new checkpoint. It cannot authorize a restore.
Snapshots cover prompt input only. Each holds the active convolution
and recurrent state, bigram and trigram history, populated attention
keys and values, and the final residual. A full hit recomputes the
vocabulary scores and generates the reply anew.

Four least-recently-used slots are allocated lazily, with a maximum of
572.5 MiB of Metal buffer capacity per model. The process retains prompt
IDs and activations in memory until eviction or exit. No cache files are
written. Use separate processes or disable reuse when requests require
isolation.

## Metal tuning and verification

The default runner uses the M3 Max schedules in `Qwen4.plans`. The
[projection kernels](../../kernels/qwen4_mv.metal) specialize the input
width and rows per SIMD group. The [fused kernels](../../kernels/qwen4_fused.metal)
combine the bottleneck and injection projections, pair BF16 matrices
that share an input, and reduce synchronization in attention and routing.
The single Metal queue receives five layers at a time so the host can encode
the next group while the GPU works. Set `QWEN4_SCALAR=1` to use the original
single-row projection kernels, separate operations and single submission.

Run from the Tungsten checkout after preparing the weights. Only the
kernel test can run without a checkpoint.

```sh
export BIT_HOME="$PWD/bits"
build_dir=$(mktemp -d)
bin/tungsten -o "$build_dir/check" --release "$PWD/bits/tungsten-llama/tests/qwen4_kernels.w"
bin/tungsten -o "$build_dir/state" --release "$PWD/bits/tungsten-llama/tests/qwen4_prefill.w"
bin/tungsten -o "$build_dir/tune" --release "$PWD/scripts/bench/autotune_qwen4.w"
bin/tungsten -o "$build_dir/bench" --release "$PWD/scripts/bench/qwen4_bench.w"
scripts/bench/perf_lock.sh "$build_dir/check"
scripts/bench/perf_lock.sh "$build_dir/state"
scripts/bench/perf_lock.sh ruby bits/tungsten-llama/tests/qwen4_smoke.rb
scripts/bench/perf_lock.sh "$build_dir/tune" > "$build_dir/tuning.jsonl"
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --prefill
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --ollama
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --prefix --ollama
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --latency --ollama
```

The tuner compares 16 matrix shapes on real weights. It sweeps one, two
and four rows per SIMD group with 32, 64, 128 and 256 threads per group
where the dimensions permit. Each candidate must match every reference
output bit on a deterministic input and the first sampled layer. The
tuner then interleaves seven timing passes over a set of layers. Each
JSON line includes median GPU microseconds per dispatch and the rejected
schedules. A label such as `2x64` means two rows and 64 threads.
The tuner reports recommendations without editing the model. To retune,
compare the results across sweeps, edit `plans`, rebuild, and rerun the
token comparison. The fused kernel tests cover all BF16 pairs, the MXFP8
bottleneck and injection, tied routing scores, and attention at nine
lengths from one through 2,048.

The [state test](../../../tests/qwen4_prefill.w) checks all recurrent
and convolution state, all populated K/V rows and all 248,320 logits at
3, 65, 79 and 137 tokens against individual steps. Run it at the default
chunk size with the default `tile` kernel. It also checks a changed suffix,
truncation to an intermediate checkpoint, a full hit, continuation after
a hit, and eviction. The kernel test requires exact tile results and
checks the optional MMA path with a numeric tolerance.

The default comparison disables caching and runs one model at a time.
It discards a 64-token warm-up and measures three prompts twice each
(45–50 input tokens, 128 generated tokens). It checks every native
output ID, including the warm-up. Use `--reverse` to run the tuned model first. With `--prefill`, serial and
batched prompt processing alternate within one loaded model and use the
same tuned decoder. Add `--ollama` to send the local server the raw chat template,
a 2,048-token window and temperature zero. The last request asks Ollama
to release this model.

First-token time starts before tokenization in Tungsten and before the
HTTP request in Ollama. Decode rate divides 127 by the seconds from the
first to last token or streamed text fragment. Ollama's separate eval
rate uses its own reported token count and duration. The API can buffer
text or reuse prompt prefixes. The comparison checks token identity
between the native paths only.

### Matrix and prefix benchmark on M3 Max, 64 GiB, 2026-12-14

`--prefix` runs the previous row kernels, the new tiled kernels without
reuse, and the tiled kernels with caching. Each run starts with a
64-token warm-up. The timed requests generate 128 tokens each. There are
three different questions with a common chat template, three questions
about the same passage after a priming request, and one exact repeat.
Each group uses its own medians. Add `--reverse` to reverse the native
run order. Ollama runs separately with the same prompts and budget.

| Configuration | Different questions | Shared passage | Exact repeat |
| --- | ---: | ---: | ---: |
| Previous row kernels | 524 ms | 1,406 ms | 1,177 ms |
| Matrix tiles, cache off | 302 ms | 889 ms | 871 ms |
| Matrix tiles, cache on | 244 ms | 184 ms | 10 ms |
| Ollama stream | 692.9 ms | 4,484.4 ms | 459.6 ms |

Times above are to the first token. Native cache hits for the three
different questions were 0, 16 and 16 tokens (the common chat template).
The three follow-ups each reused 128 tokens and the repeat reused all
155. All 1,088 generated IDs matched across the three native paths,
including the warm-up and priming requests.

| Configuration | Different questions | Shared passage | Exact repeat |
| --- | ---: | ---: | ---: |
| Previous row kernels | 30.55 / 4.681 | 34.36 / 4.997 | 40.58 / 4.307 |
| Matrix tiles, cache off | 43.94 / 3.173 | 44.91 / 3.717 | 44.86 / 3.702 |
| Matrix tiles, cache on | 46.30 / 2.987 | 45.42 / 2.977 | 45.32 / 2.812 |
| Ollama stream | 6.62 / 19.863 | 3.07 / 45.907 | 2.65 / 48.377 |

The second table reports **decode tokens/s and total seconds**. The
native paths use the same single-token decoder. The one-minute system
load rose above 500 during the Ollama measurements. That makes the
128-token run unsuitable for ranking the engines. Changes in decode
speed also reflect load, even between the native runs. Ollama's times
include local streaming overhead. All nine prompt lengths matched.

For a shorter comparison, `--latency --ollama` runs only the cached
native path and Ollama. All nine requests, including the warm-up,
generate 16 tokens each. The table shows time to first token in ms.
Each entry gives **Tungsten / Ollama**. The exact repeat is a single
observation per run.

| Run | Different questions | Shared passage | Exact repeat |
| --- | ---: | ---: | ---: |
| A | 232 / 923.2 | 173 / 777.4 | 4 / 336.6 |
| B | 224 / 542.6 | 262 / 2,712.5 | 6 / 343.4 |

The one-minute load average fell from 184 to 118 during run A.
It started at 123 and ended at 109 during run B. The shared-passage
times for Ollama in B ranged from 298 to 3,184 ms. Both engines ran
under contention.
The short runs check first-token latency only.

### Interleaved first-token check

To isolate the prefill work, a separate test kept one model resident
and rotated which of the three native configurations went first on each
prompt. Three passes used the same nine prompts. Each pass began with an
empty prefix cache. Only the cached path read or wrote checkpoints.
Timing included tokenization and stopped after the first token. The
warm-up and priming requests were excluded from the medians.

| Configuration | Different questions (9) | Shared passage (9) | Exact repeat (3) |
| --- | ---: | ---: | ---: |
| Previous row kernels | 364 ms | 1,103 ms | 1,116 ms |
| Matrix tiles, cache off | 297 ms | 903 ms | 912 ms |
| Matrix tiles, cache on | 240 ms | 215 ms | 7 ms |

Tiling beat the previous kernels in all 21 timed pairs. Caching improved
on tiling alone in all nine follow-ups and three repeats, and in six of
nine different questions. Saving a new checkpoint costs time on a miss.
All 81 first-token IDs matched the previous executable, including the
warm-ups and primes.

The tile sweep compared six shapes from 4×2 to 16×4. The 8×4 tile with
64 threads gave the lowest median for 50 and 157 tokens in the final
sweep. The optional matrix instructions produced small score changes
on the same inputs. In a separate replay against the previous executable,
all 1,088 greedy output IDs still matched. Keep the exact tiles as the
default because a score difference can change the selected token.

### Earlier prompt benchmark before matrix tiles and caching

The prompt sweep tested 4, 8 and 16 positions per SIMD group with
chunks of 32, 64 and 128 tokens. Among these nine settings, 16 positions
and 64 tokens gave the lowest medians for both 50-token and 99-token
inputs (369 and 692 ms across three timed passes). A separate alternating
test on 99 tokens reduced the median from 709 to 691 ms by ordering the
expert work. Measurements are for the prepared NVFP4 model with warm
weights.

Paired runs alternated which prompt path went first. Both paths used the
same decoder in the same process. Each row summarizes six timed requests
for 128 output tokens.

| Run | Prompt processing | First token | Decode tokens/s | Total |
| --- | --- | ---: | ---: | ---: |
| A | Serial | 1,076 ms | 40.22 | 4.171 s |
| A | Batched | 391.5 ms | 36.56 | 3.873 s |
| B (reverse order) | Serial | 961.5 ms | 44.97 | 3.804 s |
| B (reverse order) | Batched | 374 ms | 44.74 | 3.224 s |

Batching cut median time to first token by 61–64% and total time by
7–15%. All 768 measured token IDs and the 64 warm-up IDs matched
in both paired runs and in a replay against the previous executable.

Separate runs on the same prompts measured 364 ms to first token and
45.24 tokens/s for the installed release, 1,123.5 ms and 37.27 tokens/s
for the previous release, and 173.1 ms and 40.63 tokens/s for Ollama.
Load changed substantially during the work. The paired runs isolate
the prompt improvement more reliably than the separate runs compare
engines.

### Earlier decode benchmarks on the same Mac, before batching

Two sweeps of the final projection kernels determined the schedules by
mean of the two per-sweep medians. A verification sweep checked 175
candidates across 16 shapes. It rejected 35 for bit differences, including
one-row MXFP8 variants with unrolled loops. All chosen schedules
passed. The BF16 single-matrix candidates offered little gain, so the
runner keeps the shared BF16 kernel for the query projection.

On the initial six-request workload, decode medians progressed from
27.2 tokens/s (original) to 35.9 (specialized matrix products), 38.9
(paired projections and fused bottleneck), then 39.9 (attention and
routing). Pre-recording the dispatch list measured 30.3 and was dropped.
Submitting five layers at a time won five of six alternating pairs against
submitting all forty at once. All measured native token sequences matched.
The SHA-256 of the 768 measured token IDs in prompt order, encoded as
little-endian unsigned 32-bit integers, was
`e623ed104b472121f0675f7fb9809ed889bb51540447cb3ccd233304417bbb35`.

The following runs used identical short prompts and greedy generation.
Each cell gives the warm median **decode tokens/s · first token in seconds · total seconds**.
Other workloads remained active on the Mac. The lock serialized these measurements, and machine load varied substantially
between processes. The one-minute load average exceeded 200 during
the last Ollama run. Treat the last two rows as measurements under
contention. They are unsuitable for ranking the engines on an idle Mac.

| Measurement | Tungsten reference | Tungsten optimized | Ollama stream |
| --- | ---: | ---: | ---: |
| Initial development run through attention and routing | 27.2 · 1.67 · 6.38 | 39.9 · 1.09 · 4.34 | 56.6 · 0.13 · 2.38 |
| Release, tuned then scalar control | 18.7 · 2.47 · 9.28 | 24.8 · 1.74 · 6.88 | 14.2 · 0.39 · 9.87 |
| Original executable then release | 17.5 · 2.62 · 9.95 | 27.6 · 1.45 · 6.13 | 8.2 · 0.57 · 16.01 |

The first row predates the five-layer submissions and K/V pairing. The
later rows test the five-layer scheduling policy. The cross-engine ranking
changed with machine load. The earlier single Ollama CLI measurement
of 28.63 eval tokens/s used a different workload.
